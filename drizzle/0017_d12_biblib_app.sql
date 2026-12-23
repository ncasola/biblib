-- 0017 · D12: usuarios de base de datos propios de BibLib (`biblib_app` y `biblib_user`).
--
-- Por qué: la app conectaba con Drizzle como `postgres`, que abre TODOS los esquemas del proyecto Supabase compartido
-- (las otras webs, Auth, Storage, Vault) y se salta la RLS. Al cambiar la contraseña de `postgres`, BibLib dejó de
-- conectar. Como AVIVACAN, DosisCalc, Tasator, Adoración y Árbol (D12), la app pasa a un usuario propio con lo justo
-- en `biblib` y nada fuera.
--
--   biblib_app   Usuario de conexión de la app (`SUPABASE_DB_URL` en Vercel). Se crea SIN login: la contraseña se
--                le pone fuera de las migraciones (`alter role biblib_app login password '<verificador SCRAM>'`,
--                docs/operacion/usuario-de-base.md). Sin persona solo puede: ejecutar las funciones de servidor
--                (SECURITY DEFINER) del ejecutor de trabajos, de la coordinación del catálogo y de la purga de
--                portadas, y llevar los trabajos en curso (library_jobs, library_job_items).
--   biblib_user  Rol de sesión. La app cambia a él en cada transacción con la persona en los claims
--                (`set_config('role', 'biblib_user', true)`, lib/db/client.ts). En `biblib` tiene exactamente lo
--                mismo que `authenticated` (privilegios, funciones y las 178 políticas) y nada fuera. NOLOGIN.
--
-- `postgres` no puede conceder USAGE en `auth` (es de supabase_admin), así que `auth.uid()` no está al alcance de
-- `biblib_user` (lección 3 de la plataforma). Las políticas y las cuatro funciones SECURITY INVOKER que lo usaban pasan
-- a `biblib.request_uid()`, con el mismo cuerpo que `auth.uid()`: para `authenticated` (Storage) no cambia nada.
--
-- Los dos: NOINHERIT, NOBYPASSRLS, sin superusuario, CREATEROLE, CREATEDB ni REPLICATION. `biblib_user` no pertenece
-- a ningún rol; `biblib_app` solo a `biblib_user` (SET sin INHERIT: sin cambiar de rol no hereda nada). Ninguno
-- pertenece a anon, authenticated, service_role, postgres ni authenticator. Si alguien los creó de otra forma, la
-- migración falla sin tocar nada.
--
-- `postgres` (quien migra y las herramientas de operación) también puede cambiar a `biblib_user` sin heredarlo, para
-- que un proceso que todavía conecte como `postgres` aplique la misma RLS que la app en lugar de fallar.
--
-- No toca datos. Vuelta atrás: docs/operacion/usuario-de-base.md («Volver atrás»).
DO $roles$
DECLARE
  r record;
  n text;
BEGIN
  FOREACH n IN ARRAY ARRAY['biblib_app', 'biblib_user'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = n) THEN
      EXECUTE format('CREATE ROLE %I NOLOGIN NOINHERIT NOBYPASSRLS NOCREATEDB NOCREATEROLE NOREPLICATION', n);
    END IF;
    SELECT rolsuper, rolbypassrls, rolcreaterole, rolcreatedb, rolinherit, rolreplication INTO r FROM pg_roles WHERE rolname = n;
    IF r.rolsuper OR r.rolbypassrls OR r.rolcreaterole OR r.rolcreatedb OR r.rolreplication THEN
      RAISE EXCEPTION '% no puede ser superusuario, saltarse la RLS, replicar ni crear roles o bases (D12).', n;
    END IF;
    IF r.rolinherit THEN
      EXECUTE format('ALTER ROLE %I NOINHERIT', n);
    END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM pg_auth_members m JOIN pg_roles u ON u.oid = m.member WHERE u.rolname = 'biblib_user') THEN
    RAISE EXCEPTION 'biblib_user no puede pertenecer a ningún rol (D12).';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_auth_members m JOIN pg_roles u ON u.oid = m.member JOIN pg_roles g ON g.oid = m.roleid
    WHERE u.rolname = 'biblib_app' AND (g.rolname <> 'biblib_user' OR m.admin_option)
  ) THEN
    RAISE EXCEPTION 'biblib_app solo puede cambiar a biblib_user, sin administrarlo (D12).';
  END IF;
  -- Desde Postgres 16 la pertenencia lleva sus propias opciones; en 15, NOINHERIT del miembro ya impide heredar.
  IF current_setting('server_version_num')::integer >= 160000 THEN
    EXECUTE 'GRANT biblib_user TO biblib_app WITH INHERIT FALSE, SET TRUE';
    EXECUTE 'GRANT biblib_user TO postgres WITH INHERIT FALSE, SET TRUE';
  ELSE
    EXECUTE 'GRANT biblib_user TO biblib_app';
    EXECUTE 'GRANT biblib_user TO postgres';
  END IF;
END;
$roles$;
--> statement-breakpoint
-- El mismo cuerpo que auth.uid() de Supabase: la persona de los claims de la petición o de la transacción.
CREATE OR REPLACE FUNCTION "biblib"."request_uid"() RETURNS uuid
LANGUAGE sql STABLE SET search_path = '' AS $$
  SELECT coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;
--> statement-breakpoint
REVOKE ALL ON FUNCTION "biblib"."request_uid"() FROM PUBLIC;
--> statement-breakpoint
GRANT EXECUTE ON FUNCTION "biblib"."request_uid"() TO authenticated, biblib_user;
--> statement-breakpoint
GRANT USAGE ON SCHEMA biblib TO biblib_app, biblib_user;
--> statement-breakpoint
-- biblib_user = authenticated dentro de biblib: los mismos privilegios de tabla, vista y secuencia y el mismo EXECUTE
-- explícito en funciones (las que siguen abiertas a PUBLIC le llegan igual que a authenticated). El manifest de
-- objetos (scripts/db/objects-manifest.mjs) comprueba la paridad después de cada migración.
DO $mirror$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT c.oid::regclass AS rel, a.privilege_type AS privilege
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace CROSS JOIN LATERAL aclexplode(c.relacl) a
    WHERE n.nspname = 'biblib' AND c.relkind IN ('r', 'p', 'v', 'm', 'S') AND a.grantee = 'authenticated'::regrole
  LOOP
    EXECUTE format('GRANT %s ON %s TO biblib_user', r.privilege, r.rel);
  END LOOP;
  FOR r IN
    SELECT p.oid::regprocedure AS fn
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace CROSS JOIN LATERAL aclexplode(p.proacl) a
    WHERE n.nspname = 'biblib' AND a.grantee = 'authenticated'::regrole AND a.privilege_type = 'EXECUTE'
  LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO biblib_user', r.fn);
  END LOOP;
END;
$mirror$;
--> statement-breakpoint
-- Funciones de servidor que la app llama sin persona (todas SECURITY DEFINER y cerradas a PUBLIC y authenticated):
-- ejecutor de trabajos (lib/jobs/repository.ts), coordinación del catálogo (lib/bibliographic-catalog/gateway.ts) y
-- purga de portadas (lib/assets/repository.ts). Las de eliminación de cuentas, instantáneas y purgas siguen siendo
-- solo del operador (postgres).
GRANT EXECUTE ON FUNCTION
  "biblib"."library_job_claim"(uuid, uuid, integer),
  "biblib"."library_job_renew"(uuid, uuid, bigint, integer),
  "biblib"."library_job_fence"(uuid, uuid, bigint),
  "biblib"."catalogue_reserve"(text, text, uuid, text, integer, integer, integer, integer),
  "biblib"."catalogue_release"(uuid, bigint, integer),
  "biblib"."catalogue_begin"(text, text, text, integer, text, text, boolean, integer, bigint),
  "biblib"."catalogue_complete"(text, text, text, integer, text, text, bigint, text, jsonb, jsonb, integer),
  "biblib"."catalogue_private_get"(uuid, text, text, text, integer, text, text),
  "biblib"."catalogue_private_put"(uuid, text, text, text, integer, text, text, text, jsonb, integer),
  "biblib"."catalogue_invalidate"(text, text, integer),
  "biblib"."cover_asset_purge_candidates"(uuid, integer, integer),
  "biblib"."cover_asset_purge_confirm"(uuid, uuid[], integer)
TO biblib_app;
--> statement-breakpoint
-- Trabajos en curso: el ejecutor lee el trabajo y sus elementos, crea los de portadas y cierra el paso. Sin DELETE.
GRANT SELECT, UPDATE ON "biblib"."library_jobs" TO biblib_app;
--> statement-breakpoint
GRANT SELECT, INSERT, UPDATE ON "biblib"."library_job_items" TO biblib_app;
--> statement-breakpoint
-- Lectura y préstamos (0015): las cuatro funciones SECURITY INVOKER leen la persona con biblib.request_uid(). Mismo
-- cuerpo por lo demás; CREATE OR REPLACE conserva sus permisos.
CREATE OR REPLACE FUNCTION "biblib"."reading_cycle_start"(p_copy_id uuid, p_started_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
  owner_id uuid := biblib.request_uid();
  found_cycle biblib.reading_cycles%ROWTYPE;
  next_number integer;
BEGIN
  IF owner_id IS NULL THEN
    RAISE EXCEPTION 'reading_cycle_start requiere una sesión' USING ERRCODE = '42501';
  END IF;
  PERFORM biblib.account_write_allowed();
  PERFORM pg_advisory_xact_lock(hashtextextended(format('biblib.%s:%s:%s', 'reading_cycles', owner_id, p_copy_id), 0));
  IF NOT EXISTS (SELECT 1 FROM biblib.copies AS c WHERE c.user_id = owner_id AND c.id = p_copy_id) THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;
  SELECT * INTO found_cycle FROM biblib.reading_cycles AS r WHERE r.user_id = owner_id AND r.copy_id = p_copy_id AND r.status IN ('reading', 'paused');
  IF FOUND THEN
    RETURN jsonb_build_object('status', 'open', 'cycle_id', found_cycle.id, 'cycle_number', found_cycle.cycle_number, 'version', found_cycle.version);
  END IF;
  SELECT coalesce(max(r.cycle_number), 0) + 1 INTO next_number FROM biblib.reading_cycles AS r WHERE r.user_id = owner_id AND r.copy_id = p_copy_id;
  INSERT INTO biblib.reading_cycles (user_id, copy_id, cycle_number, status, started_at)
  VALUES (owner_id, p_copy_id, next_number, 'reading', p_started_at)
  RETURNING * INTO found_cycle;
  RETURN jsonb_build_object('status', 'started', 'cycle_id', found_cycle.id, 'cycle_number', found_cycle.cycle_number, 'version', found_cycle.version);
END;
$$;
--> statement-breakpoint
CREATE OR REPLACE FUNCTION "biblib"."reading_cycle_close"(p_cycle_id uuid, p_expected_version uuid, p_status text, p_finished_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
  owner_id uuid := biblib.request_uid();
  found_cycle biblib.reading_cycles%ROWTYPE;
BEGIN
  IF owner_id IS NULL THEN
    RAISE EXCEPTION 'reading_cycle_close requiere una sesión' USING ERRCODE = '42501';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('finished', 'abandoned') THEN
    RAISE EXCEPTION 'Estado de cierre no válido' USING ERRCODE = '22023';
  END IF;
  PERFORM biblib.account_write_allowed();
  SELECT * INTO found_cycle FROM biblib.reading_cycles AS r WHERE r.user_id = owner_id AND r.id = p_cycle_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;
  IF found_cycle.status IN ('finished', 'abandoned') THEN
    RETURN jsonb_build_object('status', 'already_closed', 'cycle_status', found_cycle.status, 'finished_at', found_cycle.finished_at, 'version', found_cycle.version);
  END IF;
  IF found_cycle.version IS DISTINCT FROM p_expected_version THEN
    RETURN jsonb_build_object('status', 'conflict', 'version', found_cycle.version);
  END IF;
  UPDATE biblib.reading_cycles AS r SET status = p_status, finished_at = p_finished_at, updated_at = clock_timestamp()
  WHERE r.user_id = owner_id AND r.id = p_cycle_id
  RETURNING * INTO found_cycle;
  RETURN jsonb_build_object('status', 'closed', 'version', found_cycle.version);
END;
$$;
--> statement-breakpoint
CREATE OR REPLACE FUNCTION "biblib"."loan_open"(p_copy_id uuid, p_borrower_label text, p_loaned_on date, p_due_on date, p_note text) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
  owner_id uuid := biblib.request_uid();
  found_loan biblib.loans%ROWTYPE;
BEGIN
  IF owner_id IS NULL THEN
    RAISE EXCEPTION 'loan_open requiere una sesión' USING ERRCODE = '42501';
  END IF;
  PERFORM biblib.account_write_allowed();
  PERFORM pg_advisory_xact_lock(hashtextextended(format('biblib.%s:%s:%s', 'loans', owner_id, p_copy_id), 0));
  IF NOT EXISTS (SELECT 1 FROM biblib.copies AS c WHERE c.user_id = owner_id AND c.id = p_copy_id) THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;
  SELECT * INTO found_loan FROM biblib.loans AS l WHERE l.user_id = owner_id AND l.copy_id = p_copy_id AND l.returned_on IS NULL;
  IF FOUND THEN
    RETURN jsonb_build_object('status', 'active', 'loan_id', found_loan.id, 'borrower_label', found_loan.borrower_label, 'loaned_on', found_loan.loaned_on, 'version', found_loan.version);
  END IF;
  INSERT INTO biblib.loans (user_id, copy_id, borrower_label, loaned_on, due_on, note)
  VALUES (owner_id, p_copy_id, p_borrower_label, p_loaned_on, p_due_on, p_note)
  RETURNING * INTO found_loan;
  RETURN jsonb_build_object('status', 'opened', 'loan_id', found_loan.id, 'version', found_loan.version);
END;
$$;
--> statement-breakpoint
CREATE OR REPLACE FUNCTION "biblib"."loan_return"(p_loan_id uuid, p_expected_version uuid, p_returned_on date) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
  owner_id uuid := biblib.request_uid();
  found_loan biblib.loans%ROWTYPE;
BEGIN
  IF owner_id IS NULL THEN
    RAISE EXCEPTION 'loan_return requiere una sesión' USING ERRCODE = '42501';
  END IF;
  IF p_returned_on IS NULL THEN
    RAISE EXCEPTION 'La devolución exige una fecha' USING ERRCODE = '22023';
  END IF;
  PERFORM biblib.account_write_allowed();
  SELECT * INTO found_loan FROM biblib.loans AS l WHERE l.user_id = owner_id AND l.id = p_loan_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;
  IF found_loan.returned_on IS NOT NULL THEN
    RETURN jsonb_build_object('status', 'already_returned', 'returned_on', found_loan.returned_on, 'version', found_loan.version);
  END IF;
  IF found_loan.version IS DISTINCT FROM p_expected_version THEN
    RETURN jsonb_build_object('status', 'conflict', 'version', found_loan.version);
  END IF;
  UPDATE biblib.loans AS l SET returned_on = p_returned_on, updated_at = clock_timestamp()
  WHERE l.user_id = owner_id AND l.id = p_loan_id
  RETURNING * INTO found_loan;
  RETURN jsonb_build_object('status', 'returned', 'version', found_loan.version);
END;
$$;
--> statement-breakpoint
-- Políticas de cliente (lib/db/schema.ts): también para biblib_user, y la persona con biblib.request_uid().
ALTER POLICY "account_lifecycle_select_own" ON "biblib"."account_lifecycle" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."account_lifecycle"."user_id"));
--> statement-breakpoint
ALTER POLICY "bibliographic_evidence_select_own" ON "biblib"."bibliographic_evidence" TO authenticated, biblib_user USING ("biblib"."bibliographic_evidence"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "bibliographic_evidence_insert_own" ON "biblib"."bibliographic_evidence" TO authenticated, biblib_user WITH CHECK ("biblib"."bibliographic_evidence"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "bibliographic_evidence_update_own" ON "biblib"."bibliographic_evidence" TO authenticated, biblib_user USING ("biblib"."bibliographic_evidence"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."bibliographic_evidence"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "bibliographic_evidence_delete_own" ON "biblib"."bibliographic_evidence" TO authenticated, biblib_user USING ("biblib"."bibliographic_evidence"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "bibliographic_evidence_insert_active" ON "biblib"."bibliographic_evidence" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "bibliographic_evidence_update_active" ON "biblib"."bibliographic_evidence" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "bibliographic_evidence_delete_active" ON "biblib"."bibliographic_evidence" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "catalogue_private_cache_select_own" ON "biblib"."catalogue_private_cache" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."catalogue_private_cache"."owner_id"));
--> statement-breakpoint
ALTER POLICY "catalogue_private_cache_delete_own" ON "biblib"."catalogue_private_cache" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."catalogue_private_cache"."owner_id"));
--> statement-breakpoint
ALTER POLICY "catalogue_private_cache_delete_active" ON "biblib"."catalogue_private_cache" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copies_select_own" ON "biblib"."copies" TO authenticated, biblib_user USING ("biblib"."copies"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copies_insert_own" ON "biblib"."copies" TO authenticated, biblib_user WITH CHECK ("biblib"."copies"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copies_update_own" ON "biblib"."copies" TO authenticated, biblib_user USING ("biblib"."copies"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."copies"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copies_delete_own" ON "biblib"."copies" TO authenticated, biblib_user USING ("biblib"."copies"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copies_insert_active" ON "biblib"."copies" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copies_update_active" ON "biblib"."copies" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copies_delete_active" ON "biblib"."copies" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copy_annotations_select_own" ON "biblib"."copy_annotations" TO authenticated, biblib_user USING ("biblib"."copy_annotations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_annotations_insert_own" ON "biblib"."copy_annotations" TO authenticated, biblib_user WITH CHECK ("biblib"."copy_annotations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_annotations_update_own" ON "biblib"."copy_annotations" TO authenticated, biblib_user USING ("biblib"."copy_annotations"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."copy_annotations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_annotations_delete_own" ON "biblib"."copy_annotations" TO authenticated, biblib_user USING ("biblib"."copy_annotations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_annotations_insert_active" ON "biblib"."copy_annotations" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copy_annotations_update_active" ON "biblib"."copy_annotations" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copy_annotations_delete_active" ON "biblib"."copy_annotations" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copy_locations_select_own" ON "biblib"."copy_locations" TO authenticated, biblib_user USING ("biblib"."copy_locations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_locations_insert_own" ON "biblib"."copy_locations" TO authenticated, biblib_user WITH CHECK ("biblib"."copy_locations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_locations_update_own" ON "biblib"."copy_locations" TO authenticated, biblib_user USING ("biblib"."copy_locations"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."copy_locations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_locations_delete_own" ON "biblib"."copy_locations" TO authenticated, biblib_user USING ("biblib"."copy_locations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_locations_insert_active" ON "biblib"."copy_locations" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copy_locations_update_active" ON "biblib"."copy_locations" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copy_locations_delete_active" ON "biblib"."copy_locations" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copy_tags_select_own" ON "biblib"."copy_tags" TO authenticated, biblib_user USING ("biblib"."copy_tags"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_tags_insert_own" ON "biblib"."copy_tags" TO authenticated, biblib_user WITH CHECK ("biblib"."copy_tags"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_tags_delete_own" ON "biblib"."copy_tags" TO authenticated, biblib_user USING ("biblib"."copy_tags"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "copy_tags_insert_active" ON "biblib"."copy_tags" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "copy_tags_delete_active" ON "biblib"."copy_tags" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "cover_assets_select_own" ON "biblib"."cover_assets" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."cover_assets"."user_id"));
--> statement-breakpoint
ALTER POLICY "csv_mapping_profiles_select_own" ON "biblib"."csv_mapping_profiles" TO authenticated, biblib_user USING ("biblib"."csv_mapping_profiles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "csv_mapping_profiles_insert_own" ON "biblib"."csv_mapping_profiles" TO authenticated, biblib_user WITH CHECK ("biblib"."csv_mapping_profiles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "csv_mapping_profiles_update_own" ON "biblib"."csv_mapping_profiles" TO authenticated, biblib_user USING ("biblib"."csv_mapping_profiles"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."csv_mapping_profiles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "csv_mapping_profiles_delete_own" ON "biblib"."csv_mapping_profiles" TO authenticated, biblib_user USING ("biblib"."csv_mapping_profiles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "csv_mapping_profiles_insert_active" ON "biblib"."csv_mapping_profiles" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "csv_mapping_profiles_update_active" ON "biblib"."csv_mapping_profiles" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "csv_mapping_profiles_delete_active" ON "biblib"."csv_mapping_profiles" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "editions_select_own" ON "biblib"."editions" TO authenticated, biblib_user USING ("biblib"."editions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "editions_insert_own" ON "biblib"."editions" TO authenticated, biblib_user WITH CHECK ("biblib"."editions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "editions_update_own" ON "biblib"."editions" TO authenticated, biblib_user USING ("biblib"."editions"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."editions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "editions_delete_own" ON "biblib"."editions" TO authenticated, biblib_user USING ("biblib"."editions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "editions_insert_active" ON "biblib"."editions" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "editions_update_active" ON "biblib"."editions" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "editions_delete_active" ON "biblib"."editions" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_previews_select_own" ON "biblib"."import_previews" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_previews"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_previews_insert_own" ON "biblib"."import_previews" TO authenticated, biblib_user WITH CHECK ((select biblib.request_uid() = "biblib"."import_previews"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_previews_delete_own" ON "biblib"."import_previews" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_previews"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_previews_insert_active" ON "biblib"."import_previews" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_previews_delete_active" ON "biblib"."import_previews" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_session_chunks_select_own" ON "biblib"."import_session_chunks" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_session_chunks"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_chunks_insert_own" ON "biblib"."import_session_chunks" TO authenticated, biblib_user WITH CHECK ((select biblib.request_uid() = "biblib"."import_session_chunks"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_chunks_delete_own" ON "biblib"."import_session_chunks" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_session_chunks"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_chunks_insert_active" ON "biblib"."import_session_chunks" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_session_chunks_delete_active" ON "biblib"."import_session_chunks" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_session_parts_select_own" ON "biblib"."import_session_parts" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_session_parts"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_parts_insert_own" ON "biblib"."import_session_parts" TO authenticated, biblib_user WITH CHECK ((select biblib.request_uid() = "biblib"."import_session_parts"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_parts_update_own" ON "biblib"."import_session_parts" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_session_parts"."user_id")) WITH CHECK ((select biblib.request_uid() = "biblib"."import_session_parts"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_parts_delete_own" ON "biblib"."import_session_parts" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_session_parts"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_parts_insert_active" ON "biblib"."import_session_parts" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_session_parts_update_active" ON "biblib"."import_session_parts" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_session_parts_delete_active" ON "biblib"."import_session_parts" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_session_rows_select_own" ON "biblib"."import_session_rows" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_session_rows"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_rows_insert_own" ON "biblib"."import_session_rows" TO authenticated, biblib_user WITH CHECK ((select biblib.request_uid() = "biblib"."import_session_rows"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_rows_delete_own" ON "biblib"."import_session_rows" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_session_rows"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_session_rows_insert_active" ON "biblib"."import_session_rows" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_session_rows_delete_active" ON "biblib"."import_session_rows" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_sessions_select_own" ON "biblib"."import_sessions" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_sessions"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_sessions_insert_own" ON "biblib"."import_sessions" TO authenticated, biblib_user WITH CHECK ((select biblib.request_uid() = "biblib"."import_sessions"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_sessions_update_own" ON "biblib"."import_sessions" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_sessions"."user_id")) WITH CHECK ((select biblib.request_uid() = "biblib"."import_sessions"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_sessions_delete_own" ON "biblib"."import_sessions" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."import_sessions"."user_id"));
--> statement-breakpoint
ALTER POLICY "import_sessions_insert_active" ON "biblib"."import_sessions" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_sessions_update_active" ON "biblib"."import_sessions" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "import_sessions_delete_active" ON "biblib"."import_sessions" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "library_job_items_select_own" ON "biblib"."library_job_items" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."library_job_items"."user_id"));
--> statement-breakpoint
ALTER POLICY "library_jobs_select_own" ON "biblib"."library_jobs" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."library_jobs"."user_id"));
--> statement-breakpoint
ALTER POLICY "library_operations_select_own" ON "biblib"."library_operations" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."library_operations"."user_id"));
--> statement-breakpoint
ALTER POLICY "library_operations_insert_own" ON "biblib"."library_operations" TO authenticated, biblib_user WITH CHECK ((select biblib.request_uid() = "biblib"."library_operations"."user_id"));
--> statement-breakpoint
ALTER POLICY "library_operations_insert_active" ON "biblib"."library_operations" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "library_snapshot_chunks_select_own" ON "biblib"."library_snapshot_chunks" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."library_snapshot_chunks"."user_id"));
--> statement-breakpoint
ALTER POLICY "library_snapshots_select_own" ON "biblib"."library_snapshots" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."library_snapshots"."user_id"));
--> statement-breakpoint
ALTER POLICY "library_state_select_own" ON "biblib"."library_state" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."library_state"."user_id"));
--> statement-breakpoint
ALTER POLICY "loans_select_own" ON "biblib"."loans" TO authenticated, biblib_user USING ("biblib"."loans"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "loans_insert_own" ON "biblib"."loans" TO authenticated, biblib_user WITH CHECK ("biblib"."loans"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "loans_update_own" ON "biblib"."loans" TO authenticated, biblib_user USING ("biblib"."loans"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."loans"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "loans_delete_own" ON "biblib"."loans" TO authenticated, biblib_user USING ("biblib"."loans"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "loans_insert_active" ON "biblib"."loans" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "loans_update_active" ON "biblib"."loans" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "loans_delete_active" ON "biblib"."loans" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "locations_select_own" ON "biblib"."locations" TO authenticated, biblib_user USING ("biblib"."locations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "locations_insert_own" ON "biblib"."locations" TO authenticated, biblib_user WITH CHECK ("biblib"."locations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "locations_update_own" ON "biblib"."locations" TO authenticated, biblib_user USING ("biblib"."locations"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."locations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "locations_delete_own" ON "biblib"."locations" TO authenticated, biblib_user USING ("biblib"."locations"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "locations_insert_active" ON "biblib"."locations" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "locations_update_active" ON "biblib"."locations" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "locations_delete_active" ON "biblib"."locations" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "media_assets_select_own" ON "biblib"."media_assets" TO authenticated, biblib_user USING ("biblib"."media_assets"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "model_migration_report_select_own" ON "biblib"."model_migration_report" TO authenticated, biblib_user USING ("biblib"."model_migration_report"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "profiles_select_own" ON "biblib"."profiles" TO authenticated, biblib_user USING ("biblib"."profiles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "profiles_insert_own" ON "biblib"."profiles" TO authenticated, biblib_user WITH CHECK ("biblib"."profiles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "profiles_update_own" ON "biblib"."profiles" TO authenticated, biblib_user USING ("biblib"."profiles"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."profiles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "profiles_delete_own" ON "biblib"."profiles" TO authenticated, biblib_user USING ("biblib"."profiles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "profiles_insert_active" ON "biblib"."profiles" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "profiles_update_active" ON "biblib"."profiles" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "profiles_delete_active" ON "biblib"."profiles" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "reading_cycles_select_own" ON "biblib"."reading_cycles" TO authenticated, biblib_user USING ("biblib"."reading_cycles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "reading_cycles_insert_own" ON "biblib"."reading_cycles" TO authenticated, biblib_user WITH CHECK ("biblib"."reading_cycles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "reading_cycles_update_own" ON "biblib"."reading_cycles" TO authenticated, biblib_user USING ("biblib"."reading_cycles"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."reading_cycles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "reading_cycles_delete_own" ON "biblib"."reading_cycles" TO authenticated, biblib_user USING ("biblib"."reading_cycles"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "reading_cycles_insert_active" ON "biblib"."reading_cycles" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "reading_cycles_update_active" ON "biblib"."reading_cycles" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "reading_cycles_delete_active" ON "biblib"."reading_cycles" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "reading_entries_select_own" ON "biblib"."reading_entries" TO authenticated, biblib_user USING ("biblib"."reading_entries"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "reading_entries_insert_own" ON "biblib"."reading_entries" TO authenticated, biblib_user WITH CHECK ("biblib"."reading_entries"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "reading_entries_update_own" ON "biblib"."reading_entries" TO authenticated, biblib_user USING ("biblib"."reading_entries"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."reading_entries"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "reading_entries_delete_own" ON "biblib"."reading_entries" TO authenticated, biblib_user USING ("biblib"."reading_entries"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "reading_entries_insert_active" ON "biblib"."reading_entries" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "reading_entries_update_active" ON "biblib"."reading_entries" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "reading_entries_delete_active" ON "biblib"."reading_entries" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "review_decisions_select_own" ON "biblib"."review_decisions" TO authenticated, biblib_user USING ("biblib"."review_decisions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "review_decisions_insert_own" ON "biblib"."review_decisions" TO authenticated, biblib_user WITH CHECK ("biblib"."review_decisions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "review_decisions_insert_active" ON "biblib"."review_decisions" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "review_issues_select_own" ON "biblib"."review_issues" TO authenticated, biblib_user USING ("biblib"."review_issues"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "review_issues_insert_own" ON "biblib"."review_issues" TO authenticated, biblib_user WITH CHECK ("biblib"."review_issues"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "review_issues_update_own" ON "biblib"."review_issues" TO authenticated, biblib_user USING ("biblib"."review_issues"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."review_issues"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "review_issues_delete_own" ON "biblib"."review_issues" TO authenticated, biblib_user USING ("biblib"."review_issues"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "review_issues_insert_active" ON "biblib"."review_issues" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "review_issues_update_active" ON "biblib"."review_issues" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "review_issues_delete_active" ON "biblib"."review_issues" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "saved_book_views_select_own" ON "biblib"."saved_book_views" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."saved_book_views"."user_id"));
--> statement-breakpoint
ALTER POLICY "saved_book_views_insert_own" ON "biblib"."saved_book_views" TO authenticated, biblib_user WITH CHECK ((select biblib.request_uid() = "biblib"."saved_book_views"."user_id"));
--> statement-breakpoint
ALTER POLICY "saved_book_views_update_own" ON "biblib"."saved_book_views" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."saved_book_views"."user_id")) WITH CHECK ((select biblib.request_uid() = "biblib"."saved_book_views"."user_id"));
--> statement-breakpoint
ALTER POLICY "saved_book_views_delete_own" ON "biblib"."saved_book_views" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."saved_book_views"."user_id"));
--> statement-breakpoint
ALTER POLICY "saved_book_views_insert_active" ON "biblib"."saved_book_views" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "saved_book_views_update_active" ON "biblib"."saved_book_views" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "saved_book_views_delete_active" ON "biblib"."saved_book_views" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "series_select_own" ON "biblib"."series" TO authenticated, biblib_user USING ("biblib"."series"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "series_insert_own" ON "biblib"."series" TO authenticated, biblib_user WITH CHECK ("biblib"."series"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "series_update_own" ON "biblib"."series" TO authenticated, biblib_user USING ("biblib"."series"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."series"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "series_delete_own" ON "biblib"."series" TO authenticated, biblib_user USING ("biblib"."series"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "series_insert_active" ON "biblib"."series" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "series_update_active" ON "biblib"."series" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "series_delete_active" ON "biblib"."series" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "series_editions_select_own" ON "biblib"."series_editions" TO authenticated, biblib_user USING ("biblib"."series_editions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "series_editions_insert_own" ON "biblib"."series_editions" TO authenticated, biblib_user WITH CHECK ("biblib"."series_editions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "series_editions_update_own" ON "biblib"."series_editions" TO authenticated, biblib_user USING ("biblib"."series_editions"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."series_editions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "series_editions_delete_own" ON "biblib"."series_editions" TO authenticated, biblib_user USING ("biblib"."series_editions"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "series_editions_insert_active" ON "biblib"."series_editions" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "series_editions_update_active" ON "biblib"."series_editions" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "series_editions_delete_active" ON "biblib"."series_editions" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "shelves_select_own" ON "biblib"."shelves" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."shelves"."user_id"));
--> statement-breakpoint
ALTER POLICY "shelves_insert_own" ON "biblib"."shelves" TO authenticated, biblib_user WITH CHECK ((select biblib.request_uid() = "biblib"."shelves"."user_id"));
--> statement-breakpoint
ALTER POLICY "shelves_update_own" ON "biblib"."shelves" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."shelves"."user_id") and not "biblib"."shelves"."is_default") WITH CHECK ((select biblib.request_uid() = "biblib"."shelves"."user_id") and not "biblib"."shelves"."is_default");
--> statement-breakpoint
ALTER POLICY "shelves_delete_own" ON "biblib"."shelves" TO authenticated, biblib_user USING ((select biblib.request_uid() = "biblib"."shelves"."user_id") and not "biblib"."shelves"."is_default");
--> statement-breakpoint
ALTER POLICY "shelves_insert_active" ON "biblib"."shelves" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "shelves_update_active" ON "biblib"."shelves" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "shelves_delete_active" ON "biblib"."shelves" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "tags_select_own" ON "biblib"."tags" TO authenticated, biblib_user USING ("biblib"."tags"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "tags_insert_own" ON "biblib"."tags" TO authenticated, biblib_user WITH CHECK ("biblib"."tags"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "tags_update_own" ON "biblib"."tags" TO authenticated, biblib_user USING ("biblib"."tags"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."tags"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "tags_delete_own" ON "biblib"."tags" TO authenticated, biblib_user USING ("biblib"."tags"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "tags_insert_active" ON "biblib"."tags" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "tags_update_active" ON "biblib"."tags" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "tags_delete_active" ON "biblib"."tags" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "works_select_own" ON "biblib"."works" TO authenticated, biblib_user USING ("biblib"."works"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "works_insert_own" ON "biblib"."works" TO authenticated, biblib_user WITH CHECK ("biblib"."works"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "works_update_own" ON "biblib"."works" TO authenticated, biblib_user USING ("biblib"."works"."user_id" = (select biblib.request_uid())) WITH CHECK ("biblib"."works"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "works_delete_own" ON "biblib"."works" TO authenticated, biblib_user USING ("biblib"."works"."user_id" = (select biblib.request_uid()));
--> statement-breakpoint
ALTER POLICY "works_insert_active" ON "biblib"."works" TO authenticated, biblib_user WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "works_update_active" ON "biblib"."works" TO authenticated, biblib_user USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
--> statement-breakpoint
ALTER POLICY "works_delete_active" ON "biblib"."works" TO authenticated, biblib_user USING ((select biblib.account_write_allowed()));
--> statement-breakpoint
-- Políticas del ejecutor de trabajos (lib/db/schema.ts).
CREATE POLICY "library_job_items_runner_select" ON "biblib"."library_job_items" AS PERMISSIVE FOR SELECT TO "biblib_app" USING (true);
--> statement-breakpoint
CREATE POLICY "library_job_items_runner_insert" ON "biblib"."library_job_items" AS PERMISSIVE FOR INSERT TO "biblib_app" WITH CHECK (exists (select 1 from biblib.library_jobs as j where j.id = "biblib"."library_job_items"."job_id" and j.user_id = "biblib"."library_job_items"."user_id" and j.state = 'running'));
--> statement-breakpoint
CREATE POLICY "library_job_items_runner_update" ON "biblib"."library_job_items" AS PERMISSIVE FOR UPDATE TO "biblib_app" USING (exists (select 1 from biblib.library_jobs as j where j.id = "biblib"."library_job_items"."job_id" and j.user_id = "biblib"."library_job_items"."user_id" and j.state = 'running')) WITH CHECK (exists (select 1 from biblib.library_jobs as j where j.id = "biblib"."library_job_items"."job_id" and j.user_id = "biblib"."library_job_items"."user_id" and j.state = 'running'));
--> statement-breakpoint
CREATE POLICY "library_jobs_runner_select" ON "biblib"."library_jobs" AS PERMISSIVE FOR SELECT TO "biblib_app" USING (true);
--> statement-breakpoint
CREATE POLICY "library_jobs_runner_update" ON "biblib"."library_jobs" AS PERMISSIVE FOR UPDATE TO "biblib_app" USING ("biblib"."library_jobs"."state" = 'running') WITH CHECK (true);
