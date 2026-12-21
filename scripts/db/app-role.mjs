// D12 · Login LOCAL de biblib_app (lo ejecuta db:migrate:local, y con él bootstrap y reset, tras aplicar el plan).
//
// La migración 0017 crea biblib_app SIN login: en remoto la contraseña la pone el dueño fuera de las migraciones
// (docs/operacion/usuario-de-base.md). En los stacks locales la app conecta exactamente como en producción —como
// biblib_app, que cambia a biblib_user por persona— para que las pruebas usen sus permisos y no los de postgres. La
// contraseña se deriva de la URL administrativa del stack (environment.mjs § localAppPassword): solo vale en ese stack
// y nunca sale de la máquina. Idempotente.

import { APP_DB_ROLE, localAppPassword } from "./environment.mjs"
import { BiblibError, EXIT } from "../lib/exit-codes.mjs"

const HEX = /^[0-9a-f]{64}$/

/** Da login local a biblib_app y comprueba que sigue sin atributos de más. `false` si la base aún no tiene 0017. */
export async function enableLocalAppLogin(sql, adminUrl) {
  const [role] = await sql`select rolsuper, rolbypassrls, rolinherit, rolcreaterole, rolcreatedb, rolreplication
    from pg_roles where rolname = ${APP_DB_ROLE}`
  if (!role) return false
  if (role.rolsuper || role.rolbypassrls || role.rolinherit || role.rolcreaterole || role.rolcreatedb || role.rolreplication) {
    throw new BiblibError(EXIT.HISTORY_DIVERGED, "migración", `${APP_DB_ROLE} tiene atributos de más (D12): no se le da login.`)
  }
  const password = localAppPassword(adminUrl)
  if (!HEX.test(password)) throw new BiblibError(EXIT.INVALID_ARGS, "migración", `La contraseña local de ${APP_DB_ROLE} no tiene el formato esperado.`)
  // ALTER ROLE no admite parámetros; la contraseña es hexadecimal comprobada, sin comillas que escapar.
  await sql.unsafe(`alter role ${APP_DB_ROLE} login password '${password}'`)
  return true
}
