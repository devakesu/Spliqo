-- ============================================================================
-- Migration: 20261225000003_spliqo_api_role_and_grants.sql
-- Spliqo Engineering Standards: Sections 8.1, 8.6 & 8.8
--
-- Creates the least-privilege backend database role `spliqo_api` (NOLOGIN by
-- default; login credentials are provisioned strictly out-of-band via the
-- secret store / deployment automation, never hardcoded in migrations).
--
-- Access model:
--   - FastAPI enforces full JWT verification, per-session authorization, and
--     input validation in the service layer (Section 6.3).
--   - `spliqo_api` receives explicit table grants only on application tables.
--   - `public.audit_log` is strictly append-only (INSERT + SELECT only; zero
--     UPDATE or DELETE privileges).
--   - Explicit per-command RLS policies (`TO spliqo_api`, never `FOR ALL`).
--
-- Compensating rollback plan:
--   - DROP all `spliqo_api_*` policies created below.
--   - REVOKE ALL PRIVILEGES ON ALL TABLES/SEQUENCES IN SCHEMA public FROM spliqo_api;
--   - REVOKE USAGE ON SCHEMA public FROM spliqo_api;
--   - DROP ROLE IF EXISTS spliqo_api;
-- ============================================================================

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spliqo_api') THEN
    CREATE ROLE spliqo_api
      NOLOGIN
      NOSUPERUSER
      NOCREATEDB
      NOCREATEROLE
      NOINHERIT
      NOREPLICATION;
  END IF;
END;
$$;

REVOKE ALL ON SCHEMA public FROM spliqo_api;
GRANT USAGE ON SCHEMA public TO spliqo_api;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO spliqo_api;

-- Read/write application tables (explicit grants only)
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
  public.user_profiles,
  public.user_payout_profiles,
  public.sessions,
  public.bill_items,
  public.session_participants,
  public.item_claims,
  public.participant_settlements,
  public.session_payout_methods,
  public.session_invites,
  public.ride_details,
  public.ride_stops,
  public.idempotency_keys
TO spliqo_api;

-- Append-only audit log: INSERT + SELECT only (never UPDATE or DELETE)
REVOKE ALL ON TABLE public.audit_log FROM spliqo_api;
GRANT SELECT, INSERT ON TABLE public.audit_log TO spliqo_api;

-- Explicit per-command RLS policies for spliqo_api (never FOR ALL)
DO $$
DECLARE
  v_table text;
  v_rw_tables text[] := ARRAY[
    'user_profiles',
    'user_payout_profiles',
    'sessions',
    'bill_items',
    'session_participants',
    'item_claims',
    'participant_settlements',
    'session_payout_methods',
    'session_invites',
    'ride_details',
    'ride_stops',
    'idempotency_keys'
  ];
BEGIN
  FOREACH v_table IN ARRAY v_rw_tables LOOP
    EXECUTE format('DROP POLICY IF EXISTS spliqo_api_%I_select ON public.%I', v_table, v_table);
    EXECUTE format(
      'CREATE POLICY spliqo_api_%I_select ON public.%I FOR SELECT TO spliqo_api USING (true)',
      v_table, v_table
    );

    EXECUTE format('DROP POLICY IF EXISTS spliqo_api_%I_insert ON public.%I', v_table, v_table);
    EXECUTE format(
      'CREATE POLICY spliqo_api_%I_insert ON public.%I FOR INSERT TO spliqo_api WITH CHECK (true)',
      v_table, v_table
    );

    EXECUTE format('DROP POLICY IF EXISTS spliqo_api_%I_update ON public.%I', v_table, v_table);
    EXECUTE format(
      'CREATE POLICY spliqo_api_%I_update ON public.%I FOR UPDATE TO spliqo_api USING (true) WITH CHECK (true)',
      v_table, v_table
    );

    EXECUTE format('DROP POLICY IF EXISTS spliqo_api_%I_delete ON public.%I', v_table, v_table);
    EXECUTE format(
      'CREATE POLICY spliqo_api_%I_delete ON public.%I FOR DELETE TO spliqo_api USING (true)',
      v_table, v_table
    );
  END LOOP;
END;
$$;

-- Append-only policies on public.audit_log (SELECT + INSERT only)
DROP POLICY IF EXISTS spliqo_api_audit_log_select ON public.audit_log;
CREATE POLICY spliqo_api_audit_log_select ON public.audit_log
  FOR SELECT TO spliqo_api
  USING (true);

DROP POLICY IF EXISTS spliqo_api_audit_log_insert ON public.audit_log;
CREATE POLICY spliqo_api_audit_log_insert ON public.audit_log
  FOR INSERT TO spliqo_api
  WITH CHECK (true);
