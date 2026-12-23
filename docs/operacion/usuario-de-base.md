# Usuario de base de datos de BibLib (D12)

BibLib conecta con Postgres con un usuario propio, `biblib_app`, que no ve nada fuera de su esquema. Es la decisión D12 de la plataforma: cada web del Supabase compartido tiene su `<app>_app` con permisos mínimos en su esquema, y un cambio de la contraseña de `postgres` no la deja sin servicio.

Hasta la migración `0017_d12_biblib_app`, la app conectaba como `postgres`. Ese rol abre todos los esquemas del proyecto (las otras webs, Auth, Storage, Vault) y se salta la RLS. Cuando cambió la contraseña de `postgres`, biblib.es pasó a mostrar «No se pudo cargar tu biblioteca» (`28P01 password authentication failed for user "postgres"`).

## Qué crea 0017

| Rol | Login | Para qué | Qué puede |
| --- | --- | --- | --- |
| `biblib_app` | Sí, con contraseña puesta fuera de las migraciones | Usuario de conexión de la app (`SUPABASE_DB_URL`) | `USAGE` en `biblib`. Sin persona: `EXECUTE` en las 12 funciones de servidor (SECURITY DEFINER) del ejecutor de trabajos (`library_job_claim`, `_renew`, `_fence`), de la coordinación del catálogo (`catalogue_*`) y de la purga de portadas (`cover_asset_purge_*`); `SELECT`/`UPDATE` en `library_jobs` y `SELECT`/`INSERT`/`UPDATE` en `library_job_items`, con políticas `*_runner_*` que solo dejan tocar trabajos en curso. Puede cambiar a `biblib_user` (SET sin INHERIT). |
| `biblib_user` | No | Rol de sesión: la app cambia a él en cada transacción con la persona en los claims | En `biblib`, exactamente lo mismo que `authenticated` (privilegios de tabla y vista, funciones y las 178 políticas, que pasan a ser `TO authenticated, biblib_user`). Nada fuera. |

Los dos son `NOINHERIT`, `NOBYPASSRLS`, sin superusuario, `CREATEROLE`, `CREATEDB` ni `REPLICATION`. Ninguno pertenece a `anon`, `authenticated`, `service_role`, `postgres` ni `authenticator`. Si ya existieran con otros atributos o pertenencias, la migración falla sin tocar nada.

`postgres` no puede conceder `USAGE` en `auth`, que es de `supabase_admin` (lección 3 de la plataforma). Por eso `biblib_user` no puede llamar a `auth.uid()`. Las políticas y las cuatro funciones SECURITY INVOKER que lo usaban (`reading_cycle_start`, `reading_cycle_close`, `loan_open`, `loan_return`) pasan a `biblib.request_uid()`, que tiene el mismo cuerpo que `auth.uid()`. Para `authenticated` (Storage) no cambia nada.

`postgres` también puede cambiar a `biblib_user` sin heredarlo, para que una herramienta que todavía conecte como `postgres` aplique la misma RLS que la app.

## Cómo conecta cada parte

| Parte | Conexión | Rol efectivo |
| --- | --- | --- |
| Acciones y páginas (`lib/db/client.ts`, `withRlsContext`) | `SUPABASE_DB_URL` | `biblib_user` dentro de cada transacción (`set_config('role', 'biblib_user', true)` y claims de la persona) |
| Ejecutor de trabajos (`lib/jobs`): reclamar, renovar y cerrar | `SUPABASE_DB_URL` | `biblib_app` (funciones definer y políticas `*_runner_*`) |
| Ejecutor de trabajos: leer y escribir datos de la persona | `SUPABASE_DB_URL` | `biblib_user` con los claims del dueño del trabajo (`asOwner`). Si la transacción escribió como el dueño, el `COMMIT` también es suyo: el disparador diferido `editions_require_copy` (0010, SECURITY INVOKER) se ejecuta entonces y `biblib_app` no lee `editions` |
| Coordinación del catálogo y purga de portadas | `SUPABASE_DB_URL` | `biblib_app` (solo funciones definer) |
| Programador `pg_cron` (`0016`) | Dentro de Postgres | El de `pg_cron` (`postgres`); llama a `/api/internal/jobs/run` con el token del Vault |
| Migraciones, `db:status`, `db:backup`, borrado de cuentas | URL administrativa (`.biblib/remote/prod.env`, nunca la de Vercel) | `postgres` |

En Vercel, `SUPABASE_DB_URL` (Production) queda así:

```text
postgresql://biblib_app.<ref>:<contraseña>@aws-0-eu-west-2.pooler.supabase.com:6543/postgres?sslmode=require
```

Usa el pooler en modo transacción (6543), igual que las otras webs (lección 102: el host directo solo tiene IPv6). El cliente ya usa `prepare: false`.

`BIBLIB_JOBS_RUNNER_SECRET` está definida en Production, así que el token del ejecutor no depende de esta URL y el programador de `0016` sigue funcionando tras el cambio. Si se borrara, el token pasaría a derivarse de la URL nueva y habría que reinstalar el del Vault.

En local, `db:migrate:local` (y con él `bootstrap` y `reset`) y `db:restore:local` dan login a `biblib_app` con una contraseña derivada de la URL administrativa del stack (`scripts/db/app-role.mjs`). Los procesos de Next, los workers de las pruebas de integración y `jobs:run:local` conectan como `biblib_app`, así que las pruebas usan los permisos de producción y no los de `postgres`.

## Aplicarlo en producción

Hace falta la autorización del dueño. Todo se lanza desde un checkout limpio del commit fusionado y nada imprime secretos.

1. **Conexión administrativa.** El dueño escribe a mano en `.biblib/remote/prod.env` la URL de `postgres` con su contraseña actual (pooler en modo sesión: `postgresql://postgres.<ref>:<contraseña>@aws-0-eu-west-2.pooler.supabase.com:5432/postgres`), con `SUPABASE_DB_SSLMODE=verify-full` ([promoción](../promocion.md#archivo-privado-del-destino-biblibremoteobjetivoenv)). `db:remote-env:prod` no sirve: la variable de Vercel es secreta y, después de este cambio, ya no es la administrativa.
2. **Estado, respaldo y plan.**

   ```text
   pnpm db:status:prod --expect-project <ref>
   pnpm db:backup:prod --expect-project <ref>
   pnpm db:plan:prod --out prod-0017.json --expect-project <ref>
   ```

   El plan debe tener un único pendiente, `0017_d12_biblib_app`, que no toca datos.
3. **Migración.**

   ```text
   pnpm db:migrate:prod --plan .biblib/plans/prod-0017.json --expect-project <ref> --expect-plan <planHash> --backup-receipt <recibo>
   ```

   La app desplegada sigue igual: sus conexiones (como `postgres`, con la contraseña antigua) ya fallaban.
4. **Contraseña y Vercel.**

   ```text
   pnpm db:app-role:prod --expect-project <ref> --dry-run
   pnpm db:app-role:prod --expect-project <ref>
   ```

   El script (`scripts/db/app-role-remote.mjs`) comprueba que `biblib_app` existe y está limpio. Genera la contraseña en memoria (32 bytes aleatorios en hexadecimal) y calcula aquí su verificador SCRAM-SHA-256. Después ejecuta `alter role biblib_app with login password '<verificador>'`, así que la contraseña en claro no llega a la base ni a sus registros. A continuación prueba la URL nueva con reintentos, mientras el pooler no ve la contraseña: debe entrar como `biblib_app`, poder pasar a `biblib_user`, leer los trabajos y no ver `auth`. Si la prueba falla, no toca Vercel. Si pasa, pide confirmación y ejecuta `vercel env rm SUPABASE_DB_URL production --yes` y `vercel env add SUPABASE_DB_URL --environment production --sensitive --yes`, con el valor por stdin (`--project biblib --scope <equipo>`). Nunca muestra la contraseña, el verificador ni la URL.

   Con la CLI 65, si la variable comparte registro con Preview y Development, `env rm … production` solo le quita Production; las otras dos conservan su valor antiguo, que no funciona. Para quitarla también de ahí: `vercel env rm SUPABASE_DB_URL preview --yes` y `… development --yes`.
5. **Despliegue.** Hay que desplegar el código de este cambio con la variable nueva. Fusionar la PR en `main` lanza el despliegue de producción. Si la PR ya estaba fusionada, basta con volver a desplegar la última producción (`vercel redeploy <url> --target production` o «Redeploy» en el panel). No sirve un «Instant Rollback» a un despliegue anterior: conserva la variable antigua.
6. **Comprobación.** Mira la lista de [Comprobarlo](#comprobarlo).

La contraseña no se guarda en ningún otro sitio. Para cambiarla basta con repetir el paso 4 y volver a desplegar.

## Comprobarlo

- `pnpm db:status:prod --expect-project <ref>` → `up-to-date`, sin drift. El manifest incluye las comprobaciones `d12.*`: atributos de los roles, pertenencias, nada fuera de `biblib`, paridad de `biblib_user` con `authenticated` y lo concedido a `biblib_app`.
- Consultas de solo lectura como `postgres`:

  ```sql
  select rolname, rolcanlogin, rolinherit, rolbypassrls, rolsuper from pg_roles where rolname like 'biblib\_%';
  select r.rolname as rol, m.rolname as miembro from pg_auth_members a
    join pg_roles r on r.oid = a.roleid join pg_roles m on m.oid = a.member
    where 'biblib_app' in (r.rolname, m.rolname) or 'biblib_user' in (r.rolname, m.rolname);
  select grantee, table_schema, count(*) from information_schema.role_table_grants
    where grantee in ('biblib_app', 'biblib_user') group by 1, 2;   -- solo biblib
  select has_schema_privilege('biblib_app', 'auth', 'USAGE'), has_schema_privilege('biblib_user', 'auth', 'USAGE');   -- false, false
  ```

- Que la app funciona: abrir biblib.es con una cuenta y ver la biblioteca. En los registros de Vercel no debe aparecer `28P01` ni `42501`.
- Que el programador de trabajos sigue funcionando: `select status, return_message from cron.job_run_details where jobid = (select jobid from cron.job where jobname = 'library_job_dispatch') order by start_time desc limit 3;`.

## Volver atrás

**Nivel 1, solo la app (lo normal).** `0017` es compatible con el código anterior: las políticas siguen siendo para `authenticated` y `biblib.request_uid()` equivale a `auth.uid()`. Si el código nuevo falla, se revierte la PR y se despliega. Ese código conecta como `postgres`, así que `SUPABASE_DB_URL` de Production tendría que volver a ser una URL de `postgres` con su contraseña actual: el mismo estado que antes del cambio. La base se queda con `0017`.

**Nivel 2, también la base.** Solo si hay que retirar los roles. Primero el nivel 1. Después, como `postgres` y en una transacción:

```text
psql "<URL administrativa>" -v ON_ERROR_STOP=1 --single-transaction -f scripts/db/rollback/0017_d12_biblib_app.sql
```

`scripts/db/rollback/0017_d12_biblib_app.sql` está generado a partir de `0017`, con los mismos objetos en el mismo orden. Devuelve las 178 políticas a `TO authenticated` con `auth.uid()` (las cuatro de `shelves`, en su forma anterior), quita las cinco políticas del ejecutor y restaura las cuatro funciones de `0015`. Además retira lo concedido a los dos roles y `biblib.request_uid()`, borra los roles y quita la fila de `0017` del ledger. Si algo falla, no cambia nada.

Se ha ensayado en local: tras aplicarlo, `db:status:local` informa `0017` pendiente, el manifest de `0016` queda sin drift y los hechos de catálogo son los de `tests/fixtures/migrations/objects-0016.json`. Volver a migrar deja `0017` como antes. No es una migración ni está en el journal.

Ninguno de los dos niveles toca la contraseña de `postgres` ni nada de las otras webs.
