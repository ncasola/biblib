import { spawnSync } from "node:child_process"
import { createHash, createHmac, pbkdf2Sync, randomBytes } from "node:crypto"
import { createInterface } from "node:readline/promises"
import { pathToFileURL } from "node:url"
import postgres from "postgres"
import { BiblibError, EXIT } from "../lib/exit-codes.mjs"
import { APP_DB_ROLE } from "./environment.mjs"
import { withRemoteEnvFile } from "./remote-env.mjs"
import { connectRemote, describeRemote, remoteConnectionError } from "./remote-preflight.mjs"

// pnpm db:app-role:prod --expect-project <ref> [--dry-run] [--yes] — D12 (migración 0017).
//
// Da contraseña a biblib_app y la guarda en Vercel como SUPABASE_DB_URL (Production) sin que nadie la vea:
//   1. conecta con la conexión administrativa de la promoción (postgres, TLS verify-full; docs/promocion.md) y comprueba
//      que 0017 ya creó biblib_app sin atributos de más ni pertenencias ajenas;
//   2. genera la contraseña en memoria (32 bytes aleatorios, hexadecimal) y calcula aquí su verificador SCRAM-SHA-256:
//      el `alter role` solo lleva el verificador, así que la contraseña en claro no llega a los registros de Postgres;
//   3. construye la URL de la app con el pooler en modo transacción (6543) y la prueba: entra como biblib_app, cambia
//      a biblib_user y no ve Auth;
//   4. solo entonces la guarda en Vercel: `vercel env add` recibe el valor por stdin, nunca por argumentos.
// Nunca imprime la contraseña, el verificador ni la URL. Nunca toca la contraseña de postgres (lección 101).

export const PROJECT = Object.freeze({ vercelProject: "biblib", vercelScope: "team_mW8wFMlcqw1C54K8mvn8ECLy", variable: "SUPABASE_DB_URL", environment: "production" })
// Pooler del proyecto compartido (lección 102: siempre el pooler; el host directo solo tiene IPv6).
export const SHARED_POOLER = "aws-0-eu-west-2.pooler.supabase.com"
const POOLER_HOST = /^[a-z0-9-]+\.pooler\.supabase\.com$/
const usage = "Uso: db:app-role:prod --expect-project <ref> [--dry-run] [--yes]."
const fail = (code, phase, message) => { throw new BiblibError(code, phase, message) }

export function parseArgs(argv) {
  const options = { target: "prod", expectProject: null, dryRun: false, yes: false }
  const seen = new Set()
  for (let i = 0; i < argv.length; i++) {
    const flag = argv[i]
    if (seen.has(flag)) fail(EXIT.INVALID_ARGS, "argumentos", usage)
    seen.add(flag)
    if (i === 0 && flag === "prod") continue
    if (flag === "--expect-project" && /^[a-z0-9]{6,40}$/.test(argv[i + 1] ?? "")) options.expectProject = argv[++i]
    else if (flag === "--dry-run") options.dryRun = true
    else if (flag === "--yes") options.yes = true
    else fail(EXIT.INVALID_ARGS, "argumentos", usage)
  }
  if (!options.expectProject) fail(EXIT.INVALID_ARGS, "argumentos", usage)
  return options
}

/** Contraseña nueva: 64 caracteres hexadecimales, sin nada que escapar en la URL ni en SQL. */
export const newPassword = () => randomBytes(32).toString("hex")

/**
 * Verificador SCRAM-SHA-256 de Postgres (RFC 5802/7677), el mismo formato que guarda `pg_authid`. Copia del núcleo
 * de despliegue de la plataforma (scripts/deploy/base.mjs § verificadorScram).
 */
export function scramVerifier(password, { salt = randomBytes(16), iterations = 4096 } = {}) {
  const salted = pbkdf2Sync(password, salt, iterations, 32, "sha256")
  const hmac = (text) => createHmac("sha256", salted).update(text).digest()
  const stored = createHash("sha256").update(hmac("Client Key")).digest("base64")
  return `SCRAM-SHA-256$${iterations}:${salt.toString("base64")}$${stored}:${hmac("Server Key").toString("base64")}`
}

/** URL de la app: pooler en modo transacción, usuario biblib_app.<ref>, TLS obligatorio. */
export function appUrl({ ref, password, pooler }) {
  if (!POOLER_HOST.test(pooler)) fail(EXIT.INVALID_ARGS, "pooler", "El host de la app debe ser el pooler de Supabase (<región>.pooler.supabase.com).")
  return `postgresql://${APP_DB_ROLE}.${ref}:${password}@${pooler}:6543/postgres?sslmode=require`
}

/** Quita de un texto cualquier secreto conocido antes de mostrarlo. */
export function redact(text, secrets) {
  let out = String(text ?? "")
  // De más largo a más corto: la URL contiene la contraseña.
  for (const secret of secrets.filter(Boolean).sort((a, b) => b.length - a.length)) out = out.split(secret).join("[oculto]")
  return out
}

/** Estado de biblib_app en el destino: tiene que existir (0017) y estar limpio. */
export async function appRoleState(sql) {
  const [role] = await sql`select rolcanlogin as login, rolsuper or rolbypassrls or rolinherit or rolcreaterole or rolcreatedb or rolreplication as excessive,
      exists (select 1 from pg_auth_members m join pg_roles g on g.oid = m.roleid where m.member = r.oid and g.rolname <> 'biblib_user') as foreign_member,
      exists (select 1 from pg_roles u where u.rolname = 'biblib_user') as session_role
    from pg_roles r where r.rolname = ${APP_DB_ROLE}`
  return role ?? null
}

/** Prueba la URL de la app como la usará Vercel. Devuelve null si todo es correcto o el motivo. */
export async function probeAppUrl(url, { connect = (u) => postgres(u, { max: 1, prepare: false, ssl: "require", connect_timeout: 10, idle_timeout: 5, onnotice: () => {} }) } = {}) {
  const sql = connect(url)
  try {
    const [row] = await sql.begin(async (tx) => {
      const [who] = await tx`select current_user::text as role, has_schema_privilege('auth', 'USAGE') as auth, has_table_privilege('biblib.library_jobs', 'SELECT') as jobs`
      await tx`select set_config('role', 'biblib_user', true)`
      const [session] = await tx`select current_user::text as role, biblib.request_uid() is null as anonymous, has_schema_privilege('auth', 'USAGE') as auth`
      return [{ who, session }]
    })
    if (row.who.role !== APP_DB_ROLE) return `La conexión de prueba entró como ${row.who.role.replace(/[^a-z0-9_]/gi, "")}, no como ${APP_DB_ROLE}.`
    if (row.who.auth || row.session.auth) return "El usuario de la app tiene acceso al esquema auth (D12)."
    if (!row.who.jobs) return "biblib_app no lee los trabajos: falta aplicar 0017."
    if (row.session.role !== "biblib_user" || !row.session.anonymous) return "biblib_app no puede actuar como biblib_user."
    return null
  } finally {
    await sql.end({ timeout: 5 }).catch(() => {})
  }
}

/** `vercel …` sin shell en Linux/macOS; en Windows `vercel` es un .cmd y necesita shell (argumentos fijos, sin valores). */
export function vercel(args, { input, platform = process.platform } = {}) {
  const scoped = [...args, "--project", PROJECT.vercelProject, "--scope", PROJECT.vercelScope]
  const result = platform === "win32"
    ? spawnSync(`vercel ${scoped.map((arg) => `"${arg}"`).join(" ")}`, { input, shell: true, windowsHide: true, encoding: "utf8", stdio: ["pipe", "pipe", "pipe"] })
    : spawnSync("vercel", scoped, { input, encoding: "utf8", stdio: ["pipe", "pipe", "pipe"] })
  return { status: result.status ?? 1, stderr: String(result.stderr ?? "") }
}

/** Sustituye la variable de Production: quita la actual de ese entorno y añade la nueva como secreto por stdin. */
export function saveToVercel(url, { run = vercel } = {}) {
  const removed = run(["env", "rm", PROJECT.variable, PROJECT.environment, "--yes"])
  // Sin variable previa en Production `rm` falla: no es un error para añadir la nueva.
  const added = run(["env", "add", PROJECT.variable, "--environment", PROJECT.environment, "--sensitive", "--yes"], { input: url })
  return { removed: removed.status === 0, added: added.status === 0, stderr: added.stderr }
}

async function confirm(question, { ask }) {
  const answer = await ask(`${question} [s/N] `)
  return /^s(í|i)?$/i.test(String(answer).trim())
}

export async function run(argv = process.argv.slice(2), deps = {}) {
  const out = deps.out ?? process.stdout
  const say = (line) => out.write(`${line}\n`)
  const options = parseArgs(argv)
  const env = deps.env ?? withRemoteEnvFile(options.target)
  const remote = (deps.describe ?? describeRemote)(options.target, { env, expectProject: options.expectProject })
  const pooler = POOLER_HOST.test(remote.descriptor.host) ? remote.descriptor.host : SHARED_POOLER
  say(`Usuario de la app · ${remote.project} · ${APP_DB_ROLE} → ${PROJECT.variable} (${PROJECT.environment}) · pooler ${pooler}:6543`)
  const admin = (deps.connectAdmin ?? ((r) => connectRemote(r, { applicationName: "biblib-app-role" })))(remote)
  let password = null, verifier = null, url = null
  try {
    const state = await appRoleState(admin)
    if (!state) fail(EXIT.MISSING_REQUIREMENT, "rol", `${APP_DB_ROLE} no existe: aplica antes la migración 0017 (db:plan:prod y db:migrate:prod).`)
    if (state.excessive || state.foreign_member || !state.session_role) fail(EXIT.HISTORY_DIVERGED, "rol", `${APP_DB_ROLE} tiene atributos o pertenencias de más (D12): no se le da contraseña.`)
    say(`[ok] ${APP_DB_ROLE} existe, sin atributos de más${state.login ? " y ya tenía login: se cambia su contraseña" : ""}.`)
    if (options.dryRun) {
      say("[simulación] Generaría la contraseña en memoria, pondría su verificador SCRAM con ALTER ROLE, probaría la URL y la guardaría en Vercel por stdin.")
      return EXIT.OK
    }
    if (state.login && !options.yes && !(await confirm(`${APP_DB_ROLE} ya tiene contraseña. Si la app la está usando, dejará de conectar hasta que se guarde la nueva. ¿Seguir?`, { ask: deps.ask }))) {
      say("No se ha cambiado nada.")
      return EXIT.OK
    }
    password = (deps.newPassword ?? newPassword)()
    verifier = scramVerifier(password)
    if (!/^SCRAM-SHA-256\$4096:[A-Za-z0-9+/=]+\$[A-Za-z0-9+/=]+:[A-Za-z0-9+/=]+$/.test(verifier)) fail(EXIT.VERIFICATION_FAILED, "rol", "El verificador SCRAM no tiene el formato esperado.")
    // ALTER ROLE no admite parámetros; el verificador solo tiene base64, `$` y `:`, sin comillas.
    await admin.unsafe(`alter role ${APP_DB_ROLE} with login password '${verifier}'`)
    say(`[ok] ${APP_DB_ROLE} tiene contraseña nueva (solo su verificador SCRAM ha llegado a la base).`)
    url = appUrl({ ref: remote.project, password, pooler })
    let problem = "sin probar"
    for (let attempt = 1; attempt <= (deps.attempts ?? 6) && problem; attempt++) {
      try { problem = await (deps.probe ?? probeAppUrl)(url) } catch (error) {
        problem = `No conecta (${String(error?.code ?? "sin código").replace(/[^A-Z0-9_]/gi, "")}). 28P01: el pooler aún no ve la contraseña; se reintenta.`
        if (attempt < (deps.attempts ?? 6)) await (deps.sleep ?? ((ms) => new Promise((resolve) => setTimeout(resolve, ms))))(5_000)
      }
    }
    if (problem) fail(EXIT.VERIFICATION_FAILED, "prueba", `${problem} No se guarda en Vercel; ${APP_DB_ROLE} conserva la contraseña nueva, que nadie conoce.`)
    say(`[ok] La URL conecta como ${APP_DB_ROLE}, cambia a biblib_user y no ve Auth.`)
    if (!options.yes && !(await confirm(`¿Guardo ${PROJECT.variable} en Vercel (${PROJECT.environment}) sustituyendo la actual?`, { ask: deps.ask }))) {
      say(`No se ha guardado en Vercel. ${APP_DB_ROLE} conserva la contraseña nueva, que nadie conoce: vuelve a lanzar el comando cuando quieras guardarla.`)
      return EXIT.OK
    }
    const saved = (deps.save ?? saveToVercel)(url)
    if (!saved.added) fail(EXIT.SERVICE_UNAVAILABLE, "vercel", `vercel env add falló: ${redact(saved.stderr, [url, password, verifier]).trim().split("\n").slice(-2).join(" ")}`)
    say(`[ok] ${PROJECT.variable} guardada en Vercel (${PROJECT.environment}) como secreto${saved.removed ? ", en lugar de la anterior" : ""}. Falta desplegar para que la use.`)
    return EXIT.OK
  } catch (error) {
    const wrapped = error instanceof BiblibError ? error : remoteConnectionError(error, "rol")
    wrapped.message = redact(wrapped.message, [url, password, verifier])
    throw wrapped
  } finally {
    password = verifier = url = null
    await admin.end({ timeout: 5 }).catch(() => {})
  }
}

export async function main(argv = process.argv.slice(2)) {
  const rl = createInterface({ input: process.stdin, output: process.stdout })
  try {
    return await run(argv, { ask: (question) => rl.question(question) })
  } catch (error) {
    const code = error instanceof BiblibError ? error.code : EXIT.SERVICE_UNAVAILABLE
    console.error(`Error (${code}): ${error instanceof BiblibError ? error.message : "fallo inesperado (detalle oculto para no mostrar secretos)."}`)
    return code
  } finally {
    rl.close()
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) process.exitCode = await main()
