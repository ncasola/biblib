// D12 · Roles de BibLib (`biblib_app`, `biblib_user`) para restauraciones.
//
// Los roles son del clúster: `pg_dump --schema biblib` vuelca los privilegios y las políticas que los citan, pero no los
// roles ni sus pertenencias. Antes de cargar un volcado posterior a 0017 en una base que no los tenga (la copia
// desechable del ensayo de db:backup, un stack local recién creado), se crean con el mismo bloque de la migración:
// mismos atributos, mismas pertenencias, mismas comprobaciones. Nunca les da login.

import { readFileSync } from "node:fs"
import path from "node:path"
import { MIGRATIONS_DIR } from "./journal-guard.mjs"

export const D12_MIGRATION = "0017_d12_biblib_app"

/** El primer bloque de 0017 (`DO $roles$ … $roles$;`): crea y comprueba los dos roles. Idempotente. */
export function d12RolesSql(dir = MIGRATIONS_DIR) {
  const [first] = readFileSync(path.join(dir, `${D12_MIGRATION}.sql`), "utf8").split("--> statement-breakpoint")
  const start = first.search(/^DO \$roles\$/m)
  if (start < 0 || !/\n\$roles\$;\s*$/.test(first)) throw new Error(`${D12_MIGRATION}.sql ya no empieza por el bloque de roles.`)
  // Sin la cabecera de comentarios de la migración: solo el bloque.
  return first.slice(start)
}

/** Si un volcado de dominio cita los roles de D12 (es posterior a 0017). */
export const citesD12Roles = (dump) => /\bbiblib_(?:app|user)\b/.test(dump)
