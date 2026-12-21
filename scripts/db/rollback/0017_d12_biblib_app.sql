-- Vuelta atrás de 0017 (D12): deja `biblib` como en 0016 y retira biblib_app y biblib_user.
--
-- NO es una migración (no está en drizzle/ ni en el journal). Solo para el «nivel 2» de docs/operacion/usuario-de-base.md,
-- con la app ANTERIOR ya desplegada y SUPABASE_DB_URL otra vez como postgres: con este SQL aplicado, el código de 0017
-- deja de funcionar. Generado a partir de drizzle/0017_d12_biblib_app.sql (mismo orden, `biblib.request_uid()` →
-- `auth.uid()`); las cuatro funciones quedan idénticas a las de 0015. Lo ejecuta el dueño como postgres en una sola
-- transacción: si algo falla, no cambia nada.
--
--   psql "<URL administrativa>" -v ON_ERROR_STOP=1 --single-transaction -f scripts/db/rollback/0017_d12_biblib_app.sql
--
-- Comprobado en local (tests/scripts/app-role.test.mjs no lo ejecuta; ver docs/operacion/usuario-de-base.md): tras
-- aplicarlo, db:status informa 0017 pendiente y el manifest de 0016 sin drift; volver a migrar deja 0017 como antes.

-- 1. Políticas de cliente: solo authenticated y auth.uid(), como en 0016. Las cuatro de `shelves` vuelven además a su
--    forma anterior (`user_id = auth.uid()`), que 0017 reescribió al alinear el esquema con lib/db/schema.ts.
ALTER POLICY "account_lifecycle_select_own" ON "biblib"."account_lifecycle" TO authenticated USING ((select auth.uid() = "biblib"."account_lifecycle"."user_id"));
ALTER POLICY "bibliographic_evidence_select_own" ON "biblib"."bibliographic_evidence" TO authenticated USING ("biblib"."bibliographic_evidence"."user_id" = (select auth.uid()));
ALTER POLICY "bibliographic_evidence_insert_own" ON "biblib"."bibliographic_evidence" TO authenticated WITH CHECK ("biblib"."bibliographic_evidence"."user_id" = (select auth.uid()));
ALTER POLICY "bibliographic_evidence_update_own" ON "biblib"."bibliographic_evidence" TO authenticated USING ("biblib"."bibliographic_evidence"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."bibliographic_evidence"."user_id" = (select auth.uid()));
ALTER POLICY "bibliographic_evidence_delete_own" ON "biblib"."bibliographic_evidence" TO authenticated USING ("biblib"."bibliographic_evidence"."user_id" = (select auth.uid()));
ALTER POLICY "bibliographic_evidence_insert_active" ON "biblib"."bibliographic_evidence" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "bibliographic_evidence_update_active" ON "biblib"."bibliographic_evidence" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "bibliographic_evidence_delete_active" ON "biblib"."bibliographic_evidence" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "catalogue_private_cache_select_own" ON "biblib"."catalogue_private_cache" TO authenticated USING ((select auth.uid() = "biblib"."catalogue_private_cache"."owner_id"));
ALTER POLICY "catalogue_private_cache_delete_own" ON "biblib"."catalogue_private_cache" TO authenticated USING ((select auth.uid() = "biblib"."catalogue_private_cache"."owner_id"));
ALTER POLICY "catalogue_private_cache_delete_active" ON "biblib"."catalogue_private_cache" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "copies_select_own" ON "biblib"."copies" TO authenticated USING ("biblib"."copies"."user_id" = (select auth.uid()));
ALTER POLICY "copies_insert_own" ON "biblib"."copies" TO authenticated WITH CHECK ("biblib"."copies"."user_id" = (select auth.uid()));
ALTER POLICY "copies_update_own" ON "biblib"."copies" TO authenticated USING ("biblib"."copies"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."copies"."user_id" = (select auth.uid()));
ALTER POLICY "copies_delete_own" ON "biblib"."copies" TO authenticated USING ("biblib"."copies"."user_id" = (select auth.uid()));
ALTER POLICY "copies_insert_active" ON "biblib"."copies" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "copies_update_active" ON "biblib"."copies" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "copies_delete_active" ON "biblib"."copies" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "copy_annotations_select_own" ON "biblib"."copy_annotations" TO authenticated USING ("biblib"."copy_annotations"."user_id" = (select auth.uid()));
ALTER POLICY "copy_annotations_insert_own" ON "biblib"."copy_annotations" TO authenticated WITH CHECK ("biblib"."copy_annotations"."user_id" = (select auth.uid()));
ALTER POLICY "copy_annotations_update_own" ON "biblib"."copy_annotations" TO authenticated USING ("biblib"."copy_annotations"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."copy_annotations"."user_id" = (select auth.uid()));
ALTER POLICY "copy_annotations_delete_own" ON "biblib"."copy_annotations" TO authenticated USING ("biblib"."copy_annotations"."user_id" = (select auth.uid()));
ALTER POLICY "copy_annotations_insert_active" ON "biblib"."copy_annotations" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "copy_annotations_update_active" ON "biblib"."copy_annotations" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "copy_annotations_delete_active" ON "biblib"."copy_annotations" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "copy_locations_select_own" ON "biblib"."copy_locations" TO authenticated USING ("biblib"."copy_locations"."user_id" = (select auth.uid()));
ALTER POLICY "copy_locations_insert_own" ON "biblib"."copy_locations" TO authenticated WITH CHECK ("biblib"."copy_locations"."user_id" = (select auth.uid()));
ALTER POLICY "copy_locations_update_own" ON "biblib"."copy_locations" TO authenticated USING ("biblib"."copy_locations"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."copy_locations"."user_id" = (select auth.uid()));
ALTER POLICY "copy_locations_delete_own" ON "biblib"."copy_locations" TO authenticated USING ("biblib"."copy_locations"."user_id" = (select auth.uid()));
ALTER POLICY "copy_locations_insert_active" ON "biblib"."copy_locations" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "copy_locations_update_active" ON "biblib"."copy_locations" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "copy_locations_delete_active" ON "biblib"."copy_locations" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "copy_tags_select_own" ON "biblib"."copy_tags" TO authenticated USING ("biblib"."copy_tags"."user_id" = (select auth.uid()));
ALTER POLICY "copy_tags_insert_own" ON "biblib"."copy_tags" TO authenticated WITH CHECK ("biblib"."copy_tags"."user_id" = (select auth.uid()));
ALTER POLICY "copy_tags_delete_own" ON "biblib"."copy_tags" TO authenticated USING ("biblib"."copy_tags"."user_id" = (select auth.uid()));
ALTER POLICY "copy_tags_insert_active" ON "biblib"."copy_tags" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "copy_tags_delete_active" ON "biblib"."copy_tags" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "cover_assets_select_own" ON "biblib"."cover_assets" TO authenticated USING ((select auth.uid() = "biblib"."cover_assets"."user_id"));
ALTER POLICY "csv_mapping_profiles_select_own" ON "biblib"."csv_mapping_profiles" TO authenticated USING ("biblib"."csv_mapping_profiles"."user_id" = (select auth.uid()));
ALTER POLICY "csv_mapping_profiles_insert_own" ON "biblib"."csv_mapping_profiles" TO authenticated WITH CHECK ("biblib"."csv_mapping_profiles"."user_id" = (select auth.uid()));
ALTER POLICY "csv_mapping_profiles_update_own" ON "biblib"."csv_mapping_profiles" TO authenticated USING ("biblib"."csv_mapping_profiles"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."csv_mapping_profiles"."user_id" = (select auth.uid()));
ALTER POLICY "csv_mapping_profiles_delete_own" ON "biblib"."csv_mapping_profiles" TO authenticated USING ("biblib"."csv_mapping_profiles"."user_id" = (select auth.uid()));
ALTER POLICY "csv_mapping_profiles_insert_active" ON "biblib"."csv_mapping_profiles" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "csv_mapping_profiles_update_active" ON "biblib"."csv_mapping_profiles" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "csv_mapping_profiles_delete_active" ON "biblib"."csv_mapping_profiles" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "editions_select_own" ON "biblib"."editions" TO authenticated USING ("biblib"."editions"."user_id" = (select auth.uid()));
ALTER POLICY "editions_insert_own" ON "biblib"."editions" TO authenticated WITH CHECK ("biblib"."editions"."user_id" = (select auth.uid()));
ALTER POLICY "editions_update_own" ON "biblib"."editions" TO authenticated USING ("biblib"."editions"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."editions"."user_id" = (select auth.uid()));
ALTER POLICY "editions_delete_own" ON "biblib"."editions" TO authenticated USING ("biblib"."editions"."user_id" = (select auth.uid()));
ALTER POLICY "editions_insert_active" ON "biblib"."editions" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "editions_update_active" ON "biblib"."editions" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "editions_delete_active" ON "biblib"."editions" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "import_previews_select_own" ON "biblib"."import_previews" TO authenticated USING ((select auth.uid() = "biblib"."import_previews"."user_id"));
ALTER POLICY "import_previews_insert_own" ON "biblib"."import_previews" TO authenticated WITH CHECK ((select auth.uid() = "biblib"."import_previews"."user_id"));
ALTER POLICY "import_previews_delete_own" ON "biblib"."import_previews" TO authenticated USING ((select auth.uid() = "biblib"."import_previews"."user_id"));
ALTER POLICY "import_previews_insert_active" ON "biblib"."import_previews" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "import_previews_delete_active" ON "biblib"."import_previews" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "import_session_chunks_select_own" ON "biblib"."import_session_chunks" TO authenticated USING ((select auth.uid() = "biblib"."import_session_chunks"."user_id"));
ALTER POLICY "import_session_chunks_insert_own" ON "biblib"."import_session_chunks" TO authenticated WITH CHECK ((select auth.uid() = "biblib"."import_session_chunks"."user_id"));
ALTER POLICY "import_session_chunks_delete_own" ON "biblib"."import_session_chunks" TO authenticated USING ((select auth.uid() = "biblib"."import_session_chunks"."user_id"));
ALTER POLICY "import_session_chunks_insert_active" ON "biblib"."import_session_chunks" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "import_session_chunks_delete_active" ON "biblib"."import_session_chunks" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "import_session_parts_select_own" ON "biblib"."import_session_parts" TO authenticated USING ((select auth.uid() = "biblib"."import_session_parts"."user_id"));
ALTER POLICY "import_session_parts_insert_own" ON "biblib"."import_session_parts" TO authenticated WITH CHECK ((select auth.uid() = "biblib"."import_session_parts"."user_id"));
ALTER POLICY "import_session_parts_update_own" ON "biblib"."import_session_parts" TO authenticated USING ((select auth.uid() = "biblib"."import_session_parts"."user_id")) WITH CHECK ((select auth.uid() = "biblib"."import_session_parts"."user_id"));
ALTER POLICY "import_session_parts_delete_own" ON "biblib"."import_session_parts" TO authenticated USING ((select auth.uid() = "biblib"."import_session_parts"."user_id"));
ALTER POLICY "import_session_parts_insert_active" ON "biblib"."import_session_parts" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "import_session_parts_update_active" ON "biblib"."import_session_parts" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "import_session_parts_delete_active" ON "biblib"."import_session_parts" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "import_session_rows_select_own" ON "biblib"."import_session_rows" TO authenticated USING ((select auth.uid() = "biblib"."import_session_rows"."user_id"));
ALTER POLICY "import_session_rows_insert_own" ON "biblib"."import_session_rows" TO authenticated WITH CHECK ((select auth.uid() = "biblib"."import_session_rows"."user_id"));
ALTER POLICY "import_session_rows_delete_own" ON "biblib"."import_session_rows" TO authenticated USING ((select auth.uid() = "biblib"."import_session_rows"."user_id"));
ALTER POLICY "import_session_rows_insert_active" ON "biblib"."import_session_rows" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "import_session_rows_delete_active" ON "biblib"."import_session_rows" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "import_sessions_select_own" ON "biblib"."import_sessions" TO authenticated USING ((select auth.uid() = "biblib"."import_sessions"."user_id"));
ALTER POLICY "import_sessions_insert_own" ON "biblib"."import_sessions" TO authenticated WITH CHECK ((select auth.uid() = "biblib"."import_sessions"."user_id"));
ALTER POLICY "import_sessions_update_own" ON "biblib"."import_sessions" TO authenticated USING ((select auth.uid() = "biblib"."import_sessions"."user_id")) WITH CHECK ((select auth.uid() = "biblib"."import_sessions"."user_id"));
ALTER POLICY "import_sessions_delete_own" ON "biblib"."import_sessions" TO authenticated USING ((select auth.uid() = "biblib"."import_sessions"."user_id"));
ALTER POLICY "import_sessions_insert_active" ON "biblib"."import_sessions" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "import_sessions_update_active" ON "biblib"."import_sessions" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "import_sessions_delete_active" ON "biblib"."import_sessions" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "library_job_items_select_own" ON "biblib"."library_job_items" TO authenticated USING ((select auth.uid() = "biblib"."library_job_items"."user_id"));
ALTER POLICY "library_jobs_select_own" ON "biblib"."library_jobs" TO authenticated USING ((select auth.uid() = "biblib"."library_jobs"."user_id"));
ALTER POLICY "library_operations_select_own" ON "biblib"."library_operations" TO authenticated USING ((select auth.uid() = "biblib"."library_operations"."user_id"));
ALTER POLICY "library_operations_insert_own" ON "biblib"."library_operations" TO authenticated WITH CHECK ((select auth.uid() = "biblib"."library_operations"."user_id"));
ALTER POLICY "library_operations_insert_active" ON "biblib"."library_operations" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "library_snapshot_chunks_select_own" ON "biblib"."library_snapshot_chunks" TO authenticated USING ((select auth.uid() = "biblib"."library_snapshot_chunks"."user_id"));
ALTER POLICY "library_snapshots_select_own" ON "biblib"."library_snapshots" TO authenticated USING ((select auth.uid() = "biblib"."library_snapshots"."user_id"));
ALTER POLICY "library_state_select_own" ON "biblib"."library_state" TO authenticated USING ((select auth.uid() = "biblib"."library_state"."user_id"));
ALTER POLICY "loans_select_own" ON "biblib"."loans" TO authenticated USING ("biblib"."loans"."user_id" = (select auth.uid()));
ALTER POLICY "loans_insert_own" ON "biblib"."loans" TO authenticated WITH CHECK ("biblib"."loans"."user_id" = (select auth.uid()));
ALTER POLICY "loans_update_own" ON "biblib"."loans" TO authenticated USING ("biblib"."loans"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."loans"."user_id" = (select auth.uid()));
ALTER POLICY "loans_delete_own" ON "biblib"."loans" TO authenticated USING ("biblib"."loans"."user_id" = (select auth.uid()));
ALTER POLICY "loans_insert_active" ON "biblib"."loans" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "loans_update_active" ON "biblib"."loans" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "loans_delete_active" ON "biblib"."loans" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "locations_select_own" ON "biblib"."locations" TO authenticated USING ("biblib"."locations"."user_id" = (select auth.uid()));
ALTER POLICY "locations_insert_own" ON "biblib"."locations" TO authenticated WITH CHECK ("biblib"."locations"."user_id" = (select auth.uid()));
ALTER POLICY "locations_update_own" ON "biblib"."locations" TO authenticated USING ("biblib"."locations"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."locations"."user_id" = (select auth.uid()));
ALTER POLICY "locations_delete_own" ON "biblib"."locations" TO authenticated USING ("biblib"."locations"."user_id" = (select auth.uid()));
ALTER POLICY "locations_insert_active" ON "biblib"."locations" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "locations_update_active" ON "biblib"."locations" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "locations_delete_active" ON "biblib"."locations" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "media_assets_select_own" ON "biblib"."media_assets" TO authenticated USING ("biblib"."media_assets"."user_id" = (select auth.uid()));
ALTER POLICY "model_migration_report_select_own" ON "biblib"."model_migration_report" TO authenticated USING ("biblib"."model_migration_report"."user_id" = (select auth.uid()));
ALTER POLICY "profiles_select_own" ON "biblib"."profiles" TO authenticated USING ("biblib"."profiles"."user_id" = (select auth.uid()));
ALTER POLICY "profiles_insert_own" ON "biblib"."profiles" TO authenticated WITH CHECK ("biblib"."profiles"."user_id" = (select auth.uid()));
ALTER POLICY "profiles_update_own" ON "biblib"."profiles" TO authenticated USING ("biblib"."profiles"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."profiles"."user_id" = (select auth.uid()));
ALTER POLICY "profiles_delete_own" ON "biblib"."profiles" TO authenticated USING ("biblib"."profiles"."user_id" = (select auth.uid()));
ALTER POLICY "profiles_insert_active" ON "biblib"."profiles" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "profiles_update_active" ON "biblib"."profiles" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "profiles_delete_active" ON "biblib"."profiles" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "reading_cycles_select_own" ON "biblib"."reading_cycles" TO authenticated USING ("biblib"."reading_cycles"."user_id" = (select auth.uid()));
ALTER POLICY "reading_cycles_insert_own" ON "biblib"."reading_cycles" TO authenticated WITH CHECK ("biblib"."reading_cycles"."user_id" = (select auth.uid()));
ALTER POLICY "reading_cycles_update_own" ON "biblib"."reading_cycles" TO authenticated USING ("biblib"."reading_cycles"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."reading_cycles"."user_id" = (select auth.uid()));
ALTER POLICY "reading_cycles_delete_own" ON "biblib"."reading_cycles" TO authenticated USING ("biblib"."reading_cycles"."user_id" = (select auth.uid()));
ALTER POLICY "reading_cycles_insert_active" ON "biblib"."reading_cycles" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "reading_cycles_update_active" ON "biblib"."reading_cycles" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "reading_cycles_delete_active" ON "biblib"."reading_cycles" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "reading_entries_select_own" ON "biblib"."reading_entries" TO authenticated USING ("biblib"."reading_entries"."user_id" = (select auth.uid()));
ALTER POLICY "reading_entries_insert_own" ON "biblib"."reading_entries" TO authenticated WITH CHECK ("biblib"."reading_entries"."user_id" = (select auth.uid()));
ALTER POLICY "reading_entries_update_own" ON "biblib"."reading_entries" TO authenticated USING ("biblib"."reading_entries"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."reading_entries"."user_id" = (select auth.uid()));
ALTER POLICY "reading_entries_delete_own" ON "biblib"."reading_entries" TO authenticated USING ("biblib"."reading_entries"."user_id" = (select auth.uid()));
ALTER POLICY "reading_entries_insert_active" ON "biblib"."reading_entries" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "reading_entries_update_active" ON "biblib"."reading_entries" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "reading_entries_delete_active" ON "biblib"."reading_entries" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "review_decisions_select_own" ON "biblib"."review_decisions" TO authenticated USING ("biblib"."review_decisions"."user_id" = (select auth.uid()));
ALTER POLICY "review_decisions_insert_own" ON "biblib"."review_decisions" TO authenticated WITH CHECK ("biblib"."review_decisions"."user_id" = (select auth.uid()));
ALTER POLICY "review_decisions_insert_active" ON "biblib"."review_decisions" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "review_issues_select_own" ON "biblib"."review_issues" TO authenticated USING ("biblib"."review_issues"."user_id" = (select auth.uid()));
ALTER POLICY "review_issues_insert_own" ON "biblib"."review_issues" TO authenticated WITH CHECK ("biblib"."review_issues"."user_id" = (select auth.uid()));
ALTER POLICY "review_issues_update_own" ON "biblib"."review_issues" TO authenticated USING ("biblib"."review_issues"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."review_issues"."user_id" = (select auth.uid()));
ALTER POLICY "review_issues_delete_own" ON "biblib"."review_issues" TO authenticated USING ("biblib"."review_issues"."user_id" = (select auth.uid()));
ALTER POLICY "review_issues_insert_active" ON "biblib"."review_issues" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "review_issues_update_active" ON "biblib"."review_issues" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "review_issues_delete_active" ON "biblib"."review_issues" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "saved_book_views_select_own" ON "biblib"."saved_book_views" TO authenticated USING ((select auth.uid() = "biblib"."saved_book_views"."user_id"));
ALTER POLICY "saved_book_views_insert_own" ON "biblib"."saved_book_views" TO authenticated WITH CHECK ((select auth.uid() = "biblib"."saved_book_views"."user_id"));
ALTER POLICY "saved_book_views_update_own" ON "biblib"."saved_book_views" TO authenticated USING ((select auth.uid() = "biblib"."saved_book_views"."user_id")) WITH CHECK ((select auth.uid() = "biblib"."saved_book_views"."user_id"));
ALTER POLICY "saved_book_views_delete_own" ON "biblib"."saved_book_views" TO authenticated USING ((select auth.uid() = "biblib"."saved_book_views"."user_id"));
ALTER POLICY "saved_book_views_insert_active" ON "biblib"."saved_book_views" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "saved_book_views_update_active" ON "biblib"."saved_book_views" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "saved_book_views_delete_active" ON "biblib"."saved_book_views" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "series_select_own" ON "biblib"."series" TO authenticated USING ("biblib"."series"."user_id" = (select auth.uid()));
ALTER POLICY "series_insert_own" ON "biblib"."series" TO authenticated WITH CHECK ("biblib"."series"."user_id" = (select auth.uid()));
ALTER POLICY "series_update_own" ON "biblib"."series" TO authenticated USING ("biblib"."series"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."series"."user_id" = (select auth.uid()));
ALTER POLICY "series_delete_own" ON "biblib"."series" TO authenticated USING ("biblib"."series"."user_id" = (select auth.uid()));
ALTER POLICY "series_insert_active" ON "biblib"."series" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "series_update_active" ON "biblib"."series" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "series_delete_active" ON "biblib"."series" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "series_editions_select_own" ON "biblib"."series_editions" TO authenticated USING ("biblib"."series_editions"."user_id" = (select auth.uid()));
ALTER POLICY "series_editions_insert_own" ON "biblib"."series_editions" TO authenticated WITH CHECK ("biblib"."series_editions"."user_id" = (select auth.uid()));
ALTER POLICY "series_editions_update_own" ON "biblib"."series_editions" TO authenticated USING ("biblib"."series_editions"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."series_editions"."user_id" = (select auth.uid()));
ALTER POLICY "series_editions_delete_own" ON "biblib"."series_editions" TO authenticated USING ("biblib"."series_editions"."user_id" = (select auth.uid()));
ALTER POLICY "series_editions_insert_active" ON "biblib"."series_editions" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "series_editions_update_active" ON "biblib"."series_editions" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "series_editions_delete_active" ON "biblib"."series_editions" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "shelves_select_own" ON "biblib"."shelves" TO authenticated USING (user_id = auth.uid());
ALTER POLICY "shelves_insert_own" ON "biblib"."shelves" TO authenticated WITH CHECK (user_id = auth.uid());
ALTER POLICY "shelves_update_own" ON "biblib"."shelves" TO authenticated USING ((user_id = auth.uid()) AND (NOT is_default)) WITH CHECK ((user_id = auth.uid()) AND (NOT is_default));
ALTER POLICY "shelves_delete_own" ON "biblib"."shelves" TO authenticated USING ((user_id = auth.uid()) AND (NOT is_default));
ALTER POLICY "shelves_insert_active" ON "biblib"."shelves" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "shelves_update_active" ON "biblib"."shelves" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "shelves_delete_active" ON "biblib"."shelves" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "tags_select_own" ON "biblib"."tags" TO authenticated USING ("biblib"."tags"."user_id" = (select auth.uid()));
ALTER POLICY "tags_insert_own" ON "biblib"."tags" TO authenticated WITH CHECK ("biblib"."tags"."user_id" = (select auth.uid()));
ALTER POLICY "tags_update_own" ON "biblib"."tags" TO authenticated USING ("biblib"."tags"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."tags"."user_id" = (select auth.uid()));
ALTER POLICY "tags_delete_own" ON "biblib"."tags" TO authenticated USING ("biblib"."tags"."user_id" = (select auth.uid()));
ALTER POLICY "tags_insert_active" ON "biblib"."tags" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "tags_update_active" ON "biblib"."tags" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "tags_delete_active" ON "biblib"."tags" TO authenticated USING ((select biblib.account_write_allowed()));
ALTER POLICY "works_select_own" ON "biblib"."works" TO authenticated USING ("biblib"."works"."user_id" = (select auth.uid()));
ALTER POLICY "works_insert_own" ON "biblib"."works" TO authenticated WITH CHECK ("biblib"."works"."user_id" = (select auth.uid()));
ALTER POLICY "works_update_own" ON "biblib"."works" TO authenticated USING ("biblib"."works"."user_id" = (select auth.uid())) WITH CHECK ("biblib"."works"."user_id" = (select auth.uid()));
ALTER POLICY "works_delete_own" ON "biblib"."works" TO authenticated USING ("biblib"."works"."user_id" = (select auth.uid()));
ALTER POLICY "works_insert_active" ON "biblib"."works" TO authenticated WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "works_update_active" ON "biblib"."works" TO authenticated USING ((select biblib.account_write_allowed())) WITH CHECK ((select biblib.account_write_allowed()));
ALTER POLICY "works_delete_active" ON "biblib"."works" TO authenticated USING ((select biblib.account_write_allowed()));

-- 2. Políticas del ejecutor de trabajos (solo biblib_app).
DROP POLICY "library_job_items_runner_select" ON "biblib"."library_job_items";
DROP POLICY "library_job_items_runner_insert" ON "biblib"."library_job_items";
DROP POLICY "library_job_items_runner_update" ON "biblib"."library_job_items";
DROP POLICY "library_jobs_runner_select" ON "biblib"."library_jobs";
DROP POLICY "library_jobs_runner_update" ON "biblib"."library_jobs";

-- 3. Funciones SECURITY INVOKER de lectura y préstamos (0015), con auth.uid().
CREATE OR REPLACE FUNCTION "biblib"."reading_cycle_start"(p_copy_id uuid, p_started_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
  owner_id uuid := auth.uid();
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
CREATE OR REPLACE FUNCTION "biblib"."reading_cycle_close"(p_cycle_id uuid, p_expected_version uuid, p_status text, p_finished_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
  owner_id uuid := auth.uid();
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
CREATE OR REPLACE FUNCTION "biblib"."loan_open"(p_copy_id uuid, p_borrower_label text, p_loaned_on date, p_due_on date, p_note text) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
  owner_id uuid := auth.uid();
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
CREATE OR REPLACE FUNCTION "biblib"."loan_return"(p_loan_id uuid, p_expected_version uuid, p_returned_on date) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
  owner_id uuid := auth.uid();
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

-- 4. Privilegios de los dos roles en biblib (0017 no concede nada fuera).
REVOKE ALL ON ALL TABLES IN SCHEMA biblib FROM biblib_app, biblib_user;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA biblib FROM biblib_app, biblib_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA biblib FROM biblib_app, biblib_user;
REVOKE ALL ON SCHEMA biblib FROM biblib_app, biblib_user;

-- 5. biblib.request_uid(): ya no la usa ninguna política ni función.
DROP FUNCTION biblib.request_uid();

-- 6. Roles. DROP ROLE quita también sus pertenencias; falla (y revierte todo) si a alguno le queda algo concedido.
DROP ROLE biblib_app;
DROP ROLE biblib_user;

-- 7. Ledger: 0017 vuelve a estar pendiente (created_at = `when` de 0017 en drizzle/meta/_journal.json).
DELETE FROM biblib_migrations.__drizzle_migrations WHERE created_at = 1797866821530;
