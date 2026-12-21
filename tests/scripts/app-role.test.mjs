import assert from "node:assert/strict"
import { describe, test } from "node:test"
import { appDatabaseUrl, appEnv, APP_DB_ROLE, localAppPassword } from "../../scripts/db/environment.mjs"
import { appUrl, parseArgs, PROJECT, redact, run, saveToVercel, scramVerifier, SHARED_POOLER } from "../../scripts/db/app-role-remote.mjs"
import { enableLocalAppLogin } from "../../scripts/db/app-role.mjs"
import { citesD12Roles, d12RolesSql } from "../../scripts/db/d12-roles.mjs"
import { BiblibError, EXIT } from "../../scripts/lib/exit-codes.mjs"

// D12 (0017): contraseña de biblib_app en local (derivada del stack) y en remoto (generada, nunca mostrada).

const REF = "kkzohjnctbcdcqmqauhf"
const ADMIN_LOCAL = "postgresql://postgres:postgres@127.0.0.1:55332/postgres"

describe("usuario de la app en local", () => {
  test("la URL local de la app es la del stack con biblib_app y una contraseña que solo vale en ese stack", () => {
    const url = new URL(appDatabaseUrl(ADMIN_LOCAL))
    assert.equal(url.username, APP_DB_ROLE)
    assert.match(url.password, /^[0-9a-f]{64}$/)
    assert.equal(url.password, localAppPassword(ADMIN_LOCAL))
    assert.equal(`${url.hostname}:${url.port}${url.pathname}`, "127.0.0.1:55332/postgres")
    assert.notEqual(localAppPassword(ADMIN_LOCAL), localAppPassword(ADMIN_LOCAL.replace("55332", "55342")))
    assert.throws(() => appDatabaseUrl("postgresql://postgres.ref:x@aws-0-eu-west-2.pooler.supabase.com:5432/postgres"), BiblibError)
  })

  test("el proceso de Next local conecta como biblib_app; el de un objetivo remoto, con lo que inyecte Vercel", () => {
    const local = { target: "local", env: () => ({ SUPABASE_DB_URL: ADMIN_LOCAL }) }
    assert.equal(new URL(appEnv(local).SUPABASE_DB_URL).username, APP_DB_ROLE)
    const prod = { target: "prod", env: () => ({ SUPABASE_DB_URL: "postgresql://biblib_app.ref:s@aws-0-eu-west-2.pooler.supabase.com:6543/postgres" }) }
    assert.equal(appEnv(prod).SUPABASE_DB_URL, prod.env().SUPABASE_DB_URL)
  })

  test("db:migrate:local da login a biblib_app solo si existe y está limpio", async () => {
    const calls = []
    const fake = (row) => Object.assign(async () => (row ? [row] : []), { unsafe: async (text) => { calls.push(text) } })
    assert.equal(await enableLocalAppLogin(fake(null), ADMIN_LOCAL), false)
    const clean = { rolsuper: false, rolbypassrls: false, rolinherit: false, rolcreaterole: false, rolcreatedb: false, rolreplication: false }
    assert.equal(await enableLocalAppLogin(fake(clean), ADMIN_LOCAL), true)
    assert.deepEqual(calls, [`alter role biblib_app login password '${localAppPassword(ADMIN_LOCAL)}'`])
    await assert.rejects(enableLocalAppLogin(fake({ ...clean, rolbypassrls: true }), ADMIN_LOCAL), (error) => error.code === EXIT.HISTORY_DIVERGED)
  })
})

describe("contraseña de biblib_app en producción (db:app-role:prod)", () => {
  test("el verificador SCRAM-SHA-256 es el mismo que calcula Postgres", () => {
    // Generado por Postgres 17 (pg_authid) para 'biblib-prueba-scram'.
    const postgres = "SCRAM-SHA-256$4096:rLRpkSP4yyXPc1uGQVhYfQ==$FWpQ5Obb2TcbAVZMh27AiakTQu3FLIrU515t0dTX/ls=:ZJD+eJVLreOaOUN37RPFwjI1Gy52R2SsNOdqC5PAMxY="
    assert.equal(scramVerifier("biblib-prueba-scram", { salt: Buffer.from("rLRpkSP4yyXPc1uGQVhYfQ==", "base64") }), postgres)
    assert.notEqual(scramVerifier("x"), scramVerifier("x"), "cada verificador lleva su sal")
  })

  test("la URL de la app usa el pooler en modo transacción con TLS y rechaza el host directo", () => {
    const url = new URL(appUrl({ ref: REF, password: "a".repeat(64), pooler: SHARED_POOLER }))
    assert.equal(url.username, `${APP_DB_ROLE}.${REF}`)
    assert.equal(url.port, "6543")
    assert.equal(url.searchParams.get("sslmode"), "require")
    assert.throws(() => appUrl({ ref: REF, password: "a", pooler: `db.${REF}.supabase.co` }), BiblibError)
  })

  test("argumentos: exige el proyecto esperado y no admite URLs ni contraseñas", () => {
    assert.deepEqual(parseArgs(["--expect-project", REF, "--dry-run"]), { target: "prod", expectProject: REF, dryRun: true, yes: false })
    assert.throws(() => parseArgs([]), BiblibError)
    assert.throws(() => parseArgs(["--expect-project", "postgresql://postgres:x@host/postgres"]), BiblibError)
    assert.throws(() => parseArgs(["--expect-project", REF, "--password", "x"]), BiblibError)
  })

  test("Vercel recibe el valor por stdin, como secreto y solo en Production", () => {
    const calls = []
    const saved = saveToVercel("postgresql://valor-secreto", { run: (args, options = {}) => { calls.push({ args, input: options.input }); return { status: 0, stderr: "" } } })
    assert.deepEqual(saved, { removed: true, added: true, stderr: "" })
    assert.deepEqual(calls[0], { args: ["env", "rm", PROJECT.variable, "production", "--yes"], input: undefined })
    assert.deepEqual(calls[1], { args: ["env", "add", PROJECT.variable, "--environment", "production", "--sensitive", "--yes"], input: "postgresql://valor-secreto" })
    assert.ok(calls.every((call) => !call.args.some((arg) => arg.includes("valor-secreto"))))
  })

  const remote = { project: REF, descriptor: { host: "aws-0-eu-west-2.pooler.supabase.com" } }
  const cleanRole = { login: false, excessive: false, foreign_member: false, session_role: true }
  function harness({ role = cleanRole, probe = async () => null, saved = { removed: true, added: true, stderr: "" }, answers = ["s", "s"] } = {}) {
    const output = [], statements = [], stored = []
    const admin = Object.assign(async () => (role ? [role] : []), { unsafe: async (text) => { statements.push(text) }, end: async () => {} })
    const deps = {
      env: {}, out: { write: (text) => output.push(text) }, describe: () => remote, connectAdmin: () => admin,
      newPassword: () => "f".repeat(64), probe, sleep: async () => {}, attempts: 2,
      save: (url) => { stored.push(url); return saved }, ask: async () => answers.shift(),
    }
    return { deps, output, statements, stored }
  }

  test("pone el verificador, prueba la URL y la guarda sin mostrar la contraseña", async () => {
    const h = harness()
    assert.equal(await run(["--expect-project", REF], h.deps), EXIT.OK)
    assert.equal(h.statements.length, 1)
    assert.match(h.statements[0], /^alter role biblib_app with login password 'SCRAM-SHA-256\$4096:[^']+'$/)
    assert.ok(!h.statements[0].includes("f".repeat(64)), "el ALTER ROLE no lleva la contraseña en claro")
    assert.equal(h.stored.length, 1)
    assert.equal(new URL(h.stored[0]).username, `biblib_app.${REF}`)
    const printed = h.output.join("")
    assert.ok(!printed.includes("f".repeat(64)) && !printed.includes("SCRAM-SHA-256$") && !printed.includes("postgresql://"), "la salida no lleva secretos")
  })

  test("en simulación no cambia nada", async () => {
    const h = harness()
    assert.equal(await run(["--expect-project", REF, "--dry-run"], h.deps), EXIT.OK)
    assert.deepEqual([h.statements, h.stored], [[], []])
  })

  test("sin 0017, con atributos de más o con pertenencias ajenas no da contraseña", async () => {
    await assert.rejects(run(["--expect-project", REF], harness({ role: null }).deps), (error) => error.code === EXIT.MISSING_REQUIREMENT)
    for (const role of [{ ...cleanRole, excessive: true }, { ...cleanRole, foreign_member: true }, { ...cleanRole, session_role: false }]) {
      const h = harness({ role })
      await assert.rejects(run(["--expect-project", REF], h.deps), (error) => error.code === EXIT.HISTORY_DIVERGED)
      assert.deepEqual(h.statements, [])
    }
  })

  test("si la URL no pasa la prueba no se guarda en Vercel", async () => {
    const h = harness({ probe: async () => "La conexión de prueba entró como postgres, no como biblib_app." })
    await assert.rejects(run(["--expect-project", REF], h.deps), (error) => error.code === EXIT.VERIFICATION_FAILED)
    assert.deepEqual(h.stored, [])
  })

  test("si no se confirma, no se guarda; un error de Vercel no muestra secretos", async () => {
    const declined = harness({ answers: ["n"] })
    assert.equal(await run(["--expect-project", REF], declined.deps), EXIT.OK)
    assert.deepEqual(declined.stored, [])
    const url = `postgresql://biblib_app.${REF}:${"f".repeat(64)}@aws-0-eu-west-2.pooler.supabase.com:6543/postgres?sslmode=require`
    const failing = harness({ saved: { removed: true, added: false, stderr: `Error: no se pudo guardar ${url}` } })
    await assert.rejects(run(["--expect-project", REF], failing.deps), (error) => error.code === EXIT.SERVICE_UNAVAILABLE && !error.message.includes("f".repeat(64)) && !error.message.includes("postgresql://"))
    assert.equal(redact(`a ${url} b`, [url]), "a [oculto] b")
  })
})

describe("roles de D12 al restaurar", () => {
  test("se crean con el bloque de 0017, sin login y antes del volcado que los cita", () => {
    const sql = d12RolesSql()
    assert.match(sql, /^DO \$roles\$/)
    assert.match(sql, /CREATE ROLE %I NOLOGIN NOINHERIT NOBYPASSRLS/)
    assert.match(sql, /GRANT biblib_user TO biblib_app WITH INHERIT FALSE, SET TRUE/)
    assert.doesNotMatch(sql, /\bLOGIN PASSWORD\b|request_uid|POLICY/i)
    assert.equal(citesD12Roles('CREATE POLICY "x" ON "biblib"."books" TO "authenticated", "biblib_user" USING (true);'), true)
    assert.equal(citesD12Roles('GRANT SELECT ON TABLE "biblib"."library_jobs" TO "biblib_app";'), true)
    assert.equal(citesD12Roles('CREATE POLICY "x" ON "biblib"."books" TO "authenticated" USING (true);'), false)
  })
})
