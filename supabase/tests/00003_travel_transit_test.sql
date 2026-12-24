-- ============================================================================
-- pgTAP Test: 00003_travel_transit_test.sql
-- Spliqo Engineering Standards: Sections 2.3, 8 & 21.1
-- Tests Travel (Bus / Metro / Train) schema, placeholder RLS isolation,
-- shared_fee claim guard, and composite FK enforcement on session_invites.
-- ============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap;

SELECT plan(21);

-- 1. Columns exist
SELECT has_column('public', 'sessions', 'category', 'Column sessions.category exists');
SELECT has_column('public', 'bill_items', 'item_kind', 'Column bill_items.item_kind exists');
SELECT has_column('public', 'session_participants', 'phone_number_bidx', 'Column session_participants.phone_number_bidx exists');
SELECT has_column('public', 'session_participants', 'accepted_at', 'Column session_participants.accepted_at exists');
SELECT has_column('public', 'session_invites', 'target_item_id', 'Column session_invites.target_item_id exists');
SELECT has_column('public', 'session_invites', 'target_participant_id', 'Column session_invites.target_participant_id exists');
SELECT has_column('public', 'session_invites', 'max_uses', 'Column session_invites.max_uses exists');
SELECT has_column('public', 'session_invites', 'use_count', 'Column session_invites.use_count exists');

-- Setup test users & two isolated sessions
INSERT INTO auth.users (id, email)
VALUES
  ('00000000-0000-0000-0000-000000000101', 'travel_host@test.com'),
  ('00000000-0000-0000-0000-000000000102', 'travel_guest@test.com')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.sessions (
  id, host_id, title, category, subtotal_paise, tax_paise, service_charge_paise,
  discount_paise, round_off_paise, total_paise, status, expires_at
) VALUES
  (
    '20000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000101',
    'Vande Bharat Trip', 'travel_transit',
    69270, 0, 850, 0, 0, 70120, 'active', now() + interval '7 days'
  ),
  (
    '20000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000101',
    'Other Session', 'food',
    10000, 0, 0, 0, 0, 10000, 'active', now() + interval '7 days'
  );

-- 2. Check constraints on sessions.category and bill_items.item_kind
SELECT throws_ok(
  $$
    INSERT INTO public.sessions (
      id, host_id, title, category, subtotal_paise, total_paise, status, expires_at
    ) VALUES (
      '20000000-0000-0000-0000-000000000099',
      '00000000-0000-0000-0000-000000000101',
      'Bad Category', 'flights', 1000, 1000, 'draft', now() + interval '1 day'
    );
  $$,
  '23514',
  NULL,
  'Invalid sessions.category fails CHECK constraint'
);

INSERT INTO public.bill_items (id, session_id, position, name, price_paise, item_kind)
VALUES
  ('30000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', 0, 'Ticket 1', 45000, 'ticket'),
  ('30000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001', 1, 'Ticket 2', 22500, 'ticket'),
  ('30000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000001', 2, 'Convenience Fee', 1770, 'shared_fee'),
  ('30000000-0000-0000-0000-000000000010', '20000000-0000-0000-0000-000000000002', 0, 'Dosa', 10000, 'standard');

SELECT throws_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('20000000-0000-0000-0000-000000000001', 9, 'Bad Kind', 500, 'tip');
  $$,
  '23514',
  NULL,
  'Invalid bill_items.item_kind fails CHECK constraint'
);

-- 3. Multiple NULL user_id placeholders allowed; host with NULL user_id rejected
SELECT lives_ok(
  $$
    INSERT INTO public.session_participants (id, session_id, user_id, role, display_name, selection_completed_at)
    VALUES
      ('40000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000101', 'host', 'Host', NULL),
      ('40000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001', NULL, 'participant', 'Karthik R', now()),
      ('40000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000001', NULL, 'participant', 'Abhirami L', now());
  $$,
  'Multiple placeholder participants (user_id IS NULL) allowed in one session'
);

SELECT throws_ok(
  $$
    INSERT INTO public.session_participants (session_id, user_id, role, display_name)
    VALUES ('20000000-0000-0000-0000-000000000002', NULL, 'host', 'Invalid Host');
  $$,
  '23514',
  NULL,
  'Host role with NULL user_id fails CHECK constraint'
);

-- 4. Composite FK rejects cross-session target_item_id and target_participant_id
SELECT throws_ok(
  $$
    INSERT INTO public.session_invites (session_id, token_hash, created_by, expires_at, target_item_id)
    VALUES (
      '20000000-0000-0000-0000-000000000001',
      'hash_cross_item',
      '00000000-0000-0000-0000-000000000101',
      now() + interval '1 day',
      '30000000-0000-0000-0000-000000000010'
    );
  $$,
  '23503',
  NULL,
  'Cross-session target_item_id rejected by composite FK'
);

SELECT throws_ok(
  $$
    INSERT INTO public.session_invites (session_id, token_hash, created_by, expires_at, target_participant_id)
    VALUES (
      '20000000-0000-0000-0000-000000000002',
      'hash_cross_participant',
      '00000000-0000-0000-0000-000000000101',
      now() + interval '1 day',
      '40000000-0000-0000-0000-000000000002'
    );
  $$,
  '23503',
  NULL,
  'Cross-session target_participant_id rejected by composite FK'
);

-- 5. Direct-path self claim guard on shared_fee items and placeholder rows
SET LOCAL role = authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000101","role":"authenticated"}', true);

SELECT is(
  public.is_open_participant(
    '20000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000002'
  ),
  false,
  'Placeholder participant is never considered an open self-claim participant'
);

SELECT throws_ok(
  $$
    INSERT INTO public.item_claims (session_id, item_id, participant_id, source)
    VALUES (
      '20000000-0000-0000-0000-000000000001',
      '30000000-0000-0000-0000-000000000003',
      '40000000-0000-0000-0000-000000000001',
      'self'
    );
  $$,
  'P0009',
  NULL,
  'Direct-path self claim on shared_fee item is blocked by guard trigger'
);

SELECT lives_ok(
  $$
    INSERT INTO public.item_claims (session_id, item_id, participant_id, source)
    VALUES (
      '20000000-0000-0000-0000-000000000001',
      '30000000-0000-0000-0000-000000000001',
      '40000000-0000-0000-0000-000000000001',
      'self'
    );
  $$,
  'Direct-path self claim on ticket item succeeds for active open host'
);

-- 6. accepted_at column grant allows authenticated SELECT; phone_number_bidx remains denied
SELECT lives_ok(
  $$ SELECT accepted_at FROM public.session_participants WHERE session_id = '20000000-0000-0000-0000-000000000001'; $$,
  'authenticated role can SELECT session_participants.accepted_at'
);

SELECT throws_ok(
  $$ SELECT phone_number_bidx FROM public.session_participants WHERE session_id = '20000000-0000-0000-0000-000000000001'; $$,
  '42501',
  NULL,
  'authenticated role cannot SELECT Backend-only session_participants.phone_number_bidx'
);

-- 7. Strict category isolation triggers (P0010 & P0011)
RESET role;

SELECT throws_ok(
  $$
    UPDATE public.sessions
    SET category = 'food'
    WHERE id = '20000000-0000-0000-0000-000000000001';
  $$,
  'P0010',
  NULL,
  'Changing sessions.category after creation is rejected'
);

SELECT throws_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('20000000-0000-0000-0000-000000000002', 5, 'Bad Ticket In Food', 5000, 'ticket');
  $$,
  'P0011',
  NULL,
  'Inserting ticket item into food session is rejected'
);

SELECT throws_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('20000000-0000-0000-0000-000000000001', 5, 'Bad Standard In Travel', 5000, 'standard');
  $$,
  'P0011',
  NULL,
  'Inserting standard item into travel_transit session is rejected'
);

SELECT * FROM finish();

ROLLBACK;
