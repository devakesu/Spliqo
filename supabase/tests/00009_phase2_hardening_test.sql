-- ============================================================================
-- pgTAP Tests: 00009_phase2_hardening_test.sql
-- Verifies catalog-wide security invariants (STANDARDS.md §8.6.6) and all
-- Phase 2 hardening fixes (dual-write closure, immutability triggers, bounds,
-- invite limits, RLS helper, and spliqo_api role timeouts).
-- ============================================================================

BEGIN;
SELECT plan(25);

-- ----------------------------------------------------------------------------
-- 1. Catalog-wide security invariants (STANDARDS.md §8.6.6)
-- ----------------------------------------------------------------------------
SELECT is(
  (SELECT count(*)::int
     FROM pg_class c
     JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND NOT (c.relrowsecurity AND c.relforcerowsecurity)),
  0,
  'Every public table has RLS enabled and forced'
);

SELECT is(
  (SELECT count(*)::int
     FROM pg_class c
     JOIN pg_namespace n ON n.oid = c.relnamespace
     JOIN pg_roles r ON r.oid = c.relowner
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND r.rolname <> 'postgres'),
  0,
  'Every public table is owned by postgres'
);

SELECT is(
  (SELECT count(*)::int
     FROM pg_policies
    WHERE schemaname = 'public'
      AND cmd = 'ALL'),
  0,
  'No FOR ALL policies exist in public schema'
);

SELECT is(
  (SELECT count(*)::int
     FROM pg_proc p
     JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prosecdef = true
      AND NOT EXISTS (
        SELECT 1
          FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) AS cfg
         WHERE cfg LIKE 'search_path=%public%pg_temp%'
      )),
  0,
  'Every SECURITY DEFINER function pins search_path with public and pg_temp'
);

SELECT is(
  (SELECT count(*)::int
     FROM pg_class c
     JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND (
        has_table_privilege('anon', c.oid, 'SELECT')
        OR has_table_privilege('anon', c.oid, 'INSERT')
        OR has_table_privilege('anon', c.oid, 'UPDATE')
        OR has_table_privilege('anon', c.oid, 'DELETE')
      )),
  0,
  'anon has zero table privileges in public schema'
);

-- ----------------------------------------------------------------------------
-- 2. spliqo_api role timeouts
-- ----------------------------------------------------------------------------
SELECT ok(
  EXISTS (
    SELECT 1
      FROM pg_db_role_setting s
      JOIN pg_roles r ON r.oid = s.setrole
     WHERE r.rolname = 'spliqo_api'
       AND 'statement_timeout=15s' = ANY(s.setconfig)
       AND 'lock_timeout=5s' = ANY(s.setconfig)
       AND 'idle_in_transaction_session_timeout=30s' = ANY(s.setconfig)
  ),
  'spliqo_api role has statement_timeout, lock_timeout, and idle_in_transaction_session_timeout configured'
);

-- ----------------------------------------------------------------------------
-- 3. Seed fixtures
-- ----------------------------------------------------------------------------
INSERT INTO auth.users (id, email)
VALUES
  ('00000000-0000-0000-0000-00000000p201'::uuid, 'p2host@test.local'),
  ('00000000-0000-0000-0000-00000000p202'::uuid, 'p2guest@test.local'),
  ('00000000-0000-0000-0000-00000000p203'::uuid, 'p2other@test.local')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.sessions (
  id, host_id, title, currency, subtotal_paise, total_paise, status, expires_at
) VALUES (
  '10000000-0000-0000-0000-00000000p201'::uuid,
  '00000000-0000-0000-0000-00000000p201'::uuid,
  'Phase 2 Session',
  'INR',
  10000,
  10000,
  'finalized',
  now() + interval '7 days'
);

INSERT INTO public.session_participants (id, session_id, user_id, role, display_name, selection_completed_at)
VALUES
  ('20000000-0000-0000-0000-00000000p201'::uuid, '10000000-0000-0000-0000-00000000p201'::uuid, '00000000-0000-0000-0000-00000000p201'::uuid, 'host', 'Host P2', now()),
  ('20000000-0000-0000-0000-00000000p202'::uuid, '10000000-0000-0000-0000-00000000p201'::uuid, '00000000-0000-0000-0000-00000000p202'::uuid, 'participant', 'Guest P2', now()),
  ('20000000-0000-0000-0000-00000000p203'::uuid, '10000000-0000-0000-0000-00000000p201'::uuid, '00000000-0000-0000-0000-00000000p203'::uuid, 'participant', 'Other P2', now());

INSERT INTO public.participant_settlements (participant_id, session_id, final_amount_paise, pay_preference, pay_status)
VALUES
  ('20000000-0000-0000-0000-00000000p201'::uuid, '10000000-0000-0000-0000-00000000p201'::uuid, 5000, 'undecided', 'paid'),
  ('20000000-0000-0000-0000-00000000p202'::uuid, '10000000-0000-0000-0000-00000000p201'::uuid, 5000, 'pay_to_host', 'unpaid');

INSERT INTO public.audit_log (id, actor_id, action, resource_type, resource_id)
VALUES (
  '30000000-0000-0000-0000-00000000p201'::uuid,
  '00000000-0000-0000-0000-00000000p201'::uuid,
  'test_event',
  'session',
  '10000000-0000-0000-0000-00000000p201'::uuid
);

-- ----------------------------------------------------------------------------
-- 4. Validation & immutability assertions
-- ----------------------------------------------------------------------------
SELECT throws_ok(
  $$UPDATE public.audit_log SET action = 'tampered' WHERE id = '30000000-0000-0000-0000-00000000p201'::uuid$$,
  'P0019',
  'audit_log_immutable',
  'audit_log rejects UPDATE'
);

SELECT throws_ok(
  $$DELETE FROM public.audit_log WHERE id = '30000000-0000-0000-0000-00000000p201'::uuid$$,
  'P0019',
  'audit_log_immutable',
  'audit_log rejects DELETE'
);

SELECT throws_ok(
  $$UPDATE public.participant_settlements
       SET final_amount_paise = 100
     WHERE participant_id = '20000000-0000-0000-0000-00000000p202'::uuid$$,
  'P0013',
  'final_amount_immutable',
  'participant_settlements rejects mutating final_amount_paise'
);

SELECT throws_ok(
  $$INSERT INTO public.participant_settlements (participant_id, session_id, final_amount_paise)
    VALUES ('20000000-0000-0000-0000-00000000p203'::uuid, '10000000-0000-0000-0000-00000000p201'::uuid, 10000001)$$,
  '23514',
  NULL,
  'participant_settlements rejects final_amount_paise above cap'
);

SELECT throws_ok(
  $$UPDATE public.sessions
       SET created_at = now() - interval '10 days'
     WHERE id = '10000000-0000-0000-0000-00000000p201'::uuid$$,
  'P0019',
  'created_at_immutable',
  'sessions.created_at is immutable'
);

SELECT throws_ok(
  $$INSERT INTO public.sessions (host_id, title, subtotal_paise, total_paise, expires_at)
    VALUES ('00000000-0000-0000-0000-00000000p201'::uuid, '   ', 100, 100, now() + interval '1 day')$$,
  '23514',
  NULL,
  'sessions rejects whitespace-only title'
);

SELECT throws_ok(
  $$INSERT INTO public.sessions (host_id, title, subtotal_paise, total_paise, expires_at)
    VALUES ('00000000-0000-0000-0000-00000000p201'::uuid, E'Bad\nTitle', 100, 100, now() + interval '1 day')$$,
  '23514',
  NULL,
  'sessions rejects control characters in title'
);

SELECT throws_ok(
  $$INSERT INTO public.sessions (host_id, title, subtotal_paise, total_paise, revision, expires_at)
    VALUES ('00000000-0000-0000-0000-00000000p201'::uuid, 'Neg Rev', 100, 100, -1, now() + interval '1 day')$$,
  '23514',
  NULL,
  'sessions rejects negative revision'
);

SELECT throws_ok(
  $$INSERT INTO public.sessions (host_id, title, subtotal_paise, discount_paise, total_paise, expires_at)
    VALUES ('00000000-0000-0000-0000-00000000p201'::uuid, 'Over Cap', 10000001, 1, 10000000, now() + interval '1 day')$$,
  '23514',
  NULL,
  'sessions rejects subtotal_paise above cap'
);

SELECT throws_ok(
  $$INSERT INTO public.session_invites (session_id, token_hash, created_by, expires_at, max_uses, use_count)
    VALUES ('10000000-0000-0000-0000-00000000p201'::uuid, 'hash_over_cap', '00000000-0000-0000-0000-00000000p201'::uuid, now() + interval '1 day', 1, 2)$$,
  '23514',
  NULL,
  'session_invites rejects use_count > max_uses'
);

-- Event settlements & session transfers guard triggers
INSERT INTO public.events (id, title, icon_key, created_by, status)
VALUES ('40000000-0000-0000-0000-00000000p201'::uuid, 'P2 Event', 'trip', '00000000-0000-0000-0000-00000000p201'::uuid, 'settling');

INSERT INTO public.event_members (id, event_id, user_id, role, display_name) VALUES
  ('50000000-0000-0000-0000-00000000p201'::uuid, '40000000-0000-0000-0000-00000000p201'::uuid, '00000000-0000-0000-0000-00000000p201'::uuid, 'host', 'Host'),
  ('50000000-0000-0000-0000-00000000p202'::uuid, '40000000-0000-0000-0000-00000000p201'::uuid, '00000000-0000-0000-0000-00000000p202'::uuid, 'participant', 'Guest');

INSERT INTO public.event_settlements (
  id, event_id, from_member_id, to_member_id, from_user_id, to_user_id, from_name, to_name, amount_paise, pay_status
) VALUES (
  '60000000-0000-0000-0000-00000000p201'::uuid,
  '40000000-0000-0000-0000-00000000p201'::uuid,
  '50000000-0000-0000-0000-00000000p202'::uuid,
  '50000000-0000-0000-0000-00000000p201'::uuid,
  '00000000-0000-0000-0000-00000000p202'::uuid,
  '00000000-0000-0000-0000-00000000p201'::uuid,
  'Guest', 'Host', 2500, 'paid'
);

SELECT throws_ok(
  $$UPDATE public.event_settlements SET amount_paise = 999 WHERE id = '60000000-0000-0000-0000-00000000p201'::uuid$$,
  'P0016',
  'event_settlement_amount_immutable',
  'event_settlements rejects mutating amount_paise'
);

SELECT throws_ok(
  $$UPDATE public.event_settlements SET pay_status = 'unpaid' WHERE id = '60000000-0000-0000-0000-00000000p201'::uuid$$,
  'P0016',
  'event_settlement_already_paid',
  'event_settlements rejects paid -> unpaid regression'
);

INSERT INTO public.event_invites (event_id, created_by, token_hash, expires_at, max_uses, use_count)
VALUES ('40000000-0000-0000-0000-00000000p201'::uuid, '00000000-0000-0000-0000-00000000p201'::uuid, 'ev_hash_ok', now() + interval '1 day', 1, 1);

SELECT throws_ok(
  $$INSERT INTO public.event_invites (event_id, created_by, token_hash, expires_at, max_uses, use_count)
    VALUES ('40000000-0000-0000-0000-00000000p201'::uuid, '00000000-0000-0000-0000-00000000p201'::uuid, 'ev_hash_over', now() + interval '1 day', 1, 2)$$,
  '23514',
  NULL,
  'event_invites rejects use_count > max_uses'
);

INSERT INTO public.session_transfers (
  id, session_id, from_participant_id, to_participant_id, from_user_id, to_user_id, from_name, to_name, amount_paise, pay_status
) VALUES (
  '70000000-0000-0000-0000-00000000p201'::uuid,
  '10000000-0000-0000-0000-00000000p201'::uuid,
  '20000000-0000-0000-0000-00000000p202'::uuid,
  '20000000-0000-0000-0000-00000000p201'::uuid,
  '00000000-0000-0000-0000-00000000p202'::uuid,
  '00000000-0000-0000-0000-00000000p201'::uuid,
  'Guest P2', 'Host P2', 1200, 'paid'
);

SELECT throws_ok(
  $$UPDATE public.session_transfers SET amount_paise = 500 WHERE id = '70000000-0000-0000-0000-00000000p201'::uuid$$,
  'P0013',
  'session_transfer_amount_immutable',
  'session_transfers rejects mutating amount_paise'
);

SELECT throws_ok(
  $$UPDATE public.session_transfers SET pay_status = 'unpaid' WHERE id = '70000000-0000-0000-0000-00000000p201'::uuid$$,
  'P0013',
  'session_transfer_already_paid',
  'session_transfers rejects paid -> unpaid regression'
);

-- ----------------------------------------------------------------------------
-- 5. Dual-write closure & is_participant_owner RLS helper
-- ----------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" = '00000000-0000-0000-0000-00000000p202';

SELECT throws_ok(
  $$UPDATE public.user_profiles SET display_name = 'Direct Hack' WHERE id = '00000000-0000-0000-0000-00000000p202'::uuid$$,
  '42501',
  NULL,
  'authenticated cannot directly UPDATE user_profiles'
);

SELECT is(
  (SELECT count(*)::int FROM public.participant_settlements WHERE participant_id = '20000000-0000-0000-0000-00000000p202'::uuid),
  1,
  'is_participant_owner allows participant to read own settlement'
);

SET LOCAL "request.jwt.claim.sub" = '00000000-0000-0000-0000-00000000p203';

SELECT is(
  (SELECT count(*)::int FROM public.participant_settlements WHERE participant_id = '20000000-0000-0000-0000-00000000p202'::uuid),
  0,
  'is_participant_owner denies other session member reading another settlement'
);

SELECT ok(
  has_column_privilege('authenticated', 'public.session_participants', 'accepted_at', 'SELECT')
  AND NOT has_column_privilege('authenticated', 'public.session_participants', 'phone_number_bidx', 'SELECT'),
  'session_participants exposes accepted_at and hides phone_number_bidx from authenticated'
);

SELECT * FROM finish();
ROLLBACK;
