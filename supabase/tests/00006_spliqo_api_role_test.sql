-- ============================================================================
-- pgTAP Test: 00006_spliqo_api_role_test.sql
-- Verifies least-privilege `spliqo_api` role, append-only audit_log grants,
-- and table grants for core + Wave 2 backend-only tables.
-- ============================================================================

BEGIN;
SELECT plan(13);

SELECT has_role('spliqo_api', 'spliqo_api role exists');

SELECT is(
  (SELECT rolsuper FROM pg_roles WHERE rolname = 'spliqo_api'),
  false,
  'spliqo_api is not a superuser'
);

SELECT is(
  (SELECT rolbypassrls FROM pg_roles WHERE rolname = 'spliqo_api'),
  false,
  'spliqo_api does not bypass RLS'
);

SELECT is(has_table_privilege('spliqo_api', 'public.audit_log', 'SELECT'), true, 'spliqo_api can SELECT audit_log');
SELECT is(has_table_privilege('spliqo_api', 'public.audit_log', 'INSERT'), true, 'spliqo_api can INSERT audit_log');
SELECT is(has_table_privilege('spliqo_api', 'public.audit_log', 'UPDATE'), false, 'spliqo_api cannot UPDATE audit_log');
SELECT is(has_table_privilege('spliqo_api', 'public.audit_log', 'DELETE'), false, 'spliqo_api cannot DELETE audit_log');

SELECT is(has_table_privilege('spliqo_api', 'public.sessions', 'SELECT'), true, 'spliqo_api can SELECT sessions');
SELECT is(has_table_privilege('spliqo_api', 'public.sessions', 'INSERT'), true, 'spliqo_api can INSERT sessions');
SELECT is(has_table_privilege('spliqo_api', 'public.sessions', 'UPDATE'), true, 'spliqo_api can UPDATE sessions');
SELECT is(has_table_privilege('spliqo_api', 'public.sessions', 'DELETE'), true, 'spliqo_api can DELETE sessions');

SELECT is(has_table_privilege('spliqo_api', 'public.idempotency_keys', 'SELECT'), true, 'spliqo_api can SELECT idempotency_keys');
SELECT is(has_table_privilege('spliqo_api', 'public.idempotency_keys', 'INSERT'), true, 'spliqo_api can INSERT idempotency_keys');

SELECT * FROM finish();
ROLLBACK;
