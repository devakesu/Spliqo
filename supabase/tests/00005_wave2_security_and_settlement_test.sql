-- ============================================================================
-- pgTAP Tests: 00005_wave2_security_and_settlement_test.sql
-- Verifies:
--   1. public.idempotency_keys has ENABLE + FORCE RLS and denies anon/authenticated
--   2. participant_settlements_guard_trg blocks non-finalized UPDATE and
--      invalid (pay_later, pending) state
--   3. finalized -> reviewing reopen succeeds when only host and 0-balance rows
--      are marked paid, and fails when a payable guest is pending/paid
-- ============================================================================

BEGIN;
SELECT plan(8);

SELECT has_table('public', 'idempotency_keys', 'idempotency_keys table exists');

SELECT ok(
  (SELECT relrowsecurity AND relforcerowsecurity
     FROM pg_class c
     JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'idempotency_keys'),
  'idempotency_keys has RLS and FORCE RLS enabled'
);

SELECT ok(
  NOT has_table_privilege('anon', 'public.idempotency_keys', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.idempotency_keys', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.idempotency_keys', 'INSERT'),
  'anon and authenticated have no grants on idempotency_keys'
);

SELECT has_function(
  'public',
  'trg_guard_participant_settlement',
  ARRAY[]::text[],
  'trg_guard_participant_settlement function exists'
);

-- Seed test users & finalized session
INSERT INTO auth.users (id, email)
VALUES
  ('00000000-0000-0000-0000-00000000a201'::uuid, 'w2host@test.local'),
  ('00000000-0000-0000-0000-00000000a202'::uuid, 'w2guest@test.local'),
  ('00000000-0000-0000-0000-00000000a203'::uuid, 'w2zero@test.local');

INSERT INTO public.sessions (
  id, host_id, title, currency, subtotal_paise, total_paise, status, expires_at
) VALUES (
  '10000000-0000-0000-0000-00000000a201'::uuid,
  '00000000-0000-0000-0000-00000000a201'::uuid,
  'Wave 2 Test',
  'INR',
  10000,
  10000,
  'finalized',
  now() + interval '7 days'
);

INSERT INTO public.session_participants (id, session_id, user_id, role, display_name, selection_completed_at)
VALUES
  ('20000000-0000-0000-0000-00000000a201'::uuid, '10000000-0000-0000-0000-00000000a201'::uuid, '00000000-0000-0000-0000-00000000a201'::uuid, 'host', 'Host', now()),
  ('20000000-0000-0000-0000-00000000a202'::uuid, '10000000-0000-0000-0000-00000000a201'::uuid, '00000000-0000-0000-0000-00000000a202'::uuid, 'participant', 'Guest', now()),
  ('20000000-0000-0000-0000-00000000a203'::uuid, '10000000-0000-0000-0000-00000000a201'::uuid, '00000000-0000-0000-0000-00000000a203'::uuid, 'participant', 'ZeroGuest', now());

INSERT INTO public.participant_settlements (participant_id, session_id, final_amount_paise, pay_preference, pay_status)
VALUES
  ('20000000-0000-0000-0000-00000000a201'::uuid, '10000000-0000-0000-0000-00000000a201'::uuid, 5000, 'undecided', 'paid'),
  ('20000000-0000-0000-0000-00000000a202'::uuid, '10000000-0000-0000-0000-00000000a201'::uuid, 5000, 'pay_later', 'unpaid'),
  ('20000000-0000-0000-0000-00000000a203'::uuid, '10000000-0000-0000-0000-00000000a201'::uuid, 0, 'undecided', 'paid');

-- Invalid (pay_later, pending) rejected
SELECT throws_ok(
  $$ UPDATE public.participant_settlements
       SET pay_status = 'pending'
     WHERE participant_id = '20000000-0000-0000-0000-00000000a202'::uuid $$,
  'P0013',
  'invalid_settlement_state',
  'cannot mark pay_later settlement as pending'
);

-- Reopen succeeds when only host and 0-balance rows are marked paid
SELECT lives_ok(
  $$ UPDATE public.sessions
       SET status = 'reviewing'
     WHERE id = '10000000-0000-0000-0000-00000000a201'::uuid $$,
  'reopen allowed when only host and 0-balance rows are paid'
);

-- Updating settlement while session is reviewing is rejected
SELECT throws_ok(
  $$ UPDATE public.participant_settlements
       SET pay_preference = 'pay_to_host'
     WHERE participant_id = '20000000-0000-0000-0000-00000000a202'::uuid $$,
  'P0013',
  'settlement_session_not_finalized',
  'settlement update blocked when session is not finalized'
);

-- Re-finalize and verify payable guest pending blocks reopen
UPDATE public.sessions SET status = 'finalized'
  WHERE id = '10000000-0000-0000-0000-00000000a201'::uuid;
UPDATE public.participant_settlements
  SET pay_preference = 'pay_to_host', pay_status = 'pending'
  WHERE participant_id = '20000000-0000-0000-0000-00000000a202'::uuid;

SELECT throws_ok(
  $$ UPDATE public.sessions
       SET status = 'reviewing'
     WHERE id = '10000000-0000-0000-0000-00000000a201'::uuid $$,
  'P0002',
  'cannot_reopen_settlement_in_progress',
  'reopen blocked when payable guest is pending'
);

SELECT * FROM finish();
ROLLBACK;
