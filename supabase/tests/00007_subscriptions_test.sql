-- ============================================================================
-- pgTAP Test: 00007_subscriptions_test.sql
-- Spliqo Engineering Standards: Sections 2.3, 3.3, 4.1, 8 & 21.1
--
-- Tests Subscriptions (Fixed & Variable Recurring) schema, enums, integer-only
-- CHECK constraints, UNIQUE (template_id, cycle_key), category isolation,
-- draft -> finalized variable transition, RLS allow/deny, column-level
-- phone_number_bidx protection, Backend-only payout method denial, and
-- spliqo_api least-privilege grants.
-- ============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap;

SELECT plan(24);

-- 1. Tables and columns exist
SELECT has_table('public', 'recurring_templates', 'Table public.recurring_templates exists');
SELECT has_table('public', 'recurring_template_payout_methods', 'Table public.recurring_template_payout_methods exists');
SELECT has_table('public', 'recurring_members', 'Table public.recurring_members exists');
SELECT has_table('public', 'subscription_nudges', 'Table public.subscription_nudges exists');
SELECT has_column('public', 'sessions', 'template_id', 'Column sessions.template_id exists');
SELECT has_column('public', 'sessions', 'cycle_key', 'Column sessions.cycle_key exists');

-- Setup test users
INSERT INTO auth.users (id, email)
VALUES
  ('00000000-0000-0000-0000-000000000301', 'sub_host@test.com'),
  ('00000000-0000-0000-0000-000000000302', 'sub_member@test.com'),
  ('00000000-0000-0000-0000-000000000303', 'sub_outsider@test.com')
ON CONFLICT (id) DO NOTHING;

-- 2. Mode / default_amount_paise / split_rule CHECK constraints
SELECT lives_ok(
  $$
    INSERT INTO public.recurring_templates (
      id, host_id, title, icon_key, mode, split_rule, default_amount_paise,
      cadence, billing_day, next_run_date
    ) VALUES
      (
        '70000000-0000-0000-0000-000000000001',
        '00000000-0000-0000-0000-000000000301',
        'Netflix 4K', 'streaming', 'fixed', 'equal', 64900,
        'monthly', 31, '2026-12-31'
      ),
      (
        '70000000-0000-0000-0000-000000000002',
        '00000000-0000-0000-0000-000000000301',
        'KSEB Electricity', 'electricity', 'variable', 'weight', NULL,
        'bimonthly', 5, '2027-01-05'
      );
  $$,
  'Valid fixed and variable recurring templates accepted'
);

SELECT throws_ok(
  $$
    INSERT INTO public.recurring_templates (
      host_id, title, mode, split_rule, default_amount_paise, billing_day, next_run_date
    ) VALUES (
      '00000000-0000-0000-0000-000000000301',
      'Bad Fixed', 'fixed', 'equal', NULL, 1, '2027-01-01'
    );
  $$,
  '23514',
  NULL,
  'Fixed template rejects NULL default_amount_paise'
);

SELECT throws_ok(
  $$
    INSERT INTO public.recurring_templates (
      host_id, title, mode, split_rule, default_amount_paise, billing_day, next_run_date
    ) VALUES (
      '00000000-0000-0000-0000-000000000301',
      'Bad Variable', 'variable', 'fixed_paise', NULL, 1, '2027-01-01'
    );
  $$,
  '23514',
  NULL,
  'Variable template rejects fixed_paise split rule'
);

-- 3. recurring_members constraints & phone blind index
INSERT INTO public.recurring_members (
  template_id, user_id, role, display_name, rule, share_value, is_active
) VALUES
  ('70000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000301', 'host', 'Host', 'equal', 1, true),
  ('70000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000302', 'participant', 'Member', 'equal', 1, true);

SELECT throws_ok(
  $$
    INSERT INTO public.recurring_members (
      template_id, user_id, role, display_name, rule, share_value, is_active
    ) VALUES (
      '70000000-0000-0000-0000-000000000002', NULL, 'participant', 'ZeroWt', 'weight', 0, true
    );
  $$,
  '23514',
  NULL,
  'Weight rule rejects zero share_value'
);

-- 4. Spawned session uniqueness & variable zero-amount draft
INSERT INTO public.sessions (
  id, host_id, title, category, template_id, cycle_key,
  subtotal_paise, tax_paise, service_charge_paise, discount_paise, round_off_paise,
  total_paise, status, expires_at
) VALUES
  (
    '80000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000301',
    'Netflix 4K (2026-12)', 'subscription',
    '70000000-0000-0000-0000-000000000001', '2026-12',
    64900, 0, 0, 0, 0, 64900, 'finalized', now() + interval '30 days'
  ),
  (
    '80000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000301',
    'KSEB Electricity (2027-01)', 'subscription',
    '70000000-0000-0000-0000-000000000002', '2027-01',
    0, 0, 0, 0, 0, 0, 'draft', now() + interval '30 days'
  ),
  (
    '80000000-0000-0000-0000-000000000003',
    '00000000-0000-0000-0000-000000000301',
    'Food Dinner', 'food', NULL, NULL,
    10000, 0, 0, 0, 0, 10000, 'draft', now() + interval '30 days'
  );

SELECT throws_ok(
  $$
    INSERT INTO public.sessions (
      host_id, title, category, template_id, cycle_key,
      subtotal_paise, total_paise, status, expires_at
    ) VALUES (
      '00000000-0000-0000-0000-000000000301',
      'Duplicate Cycle', 'subscription',
      '70000000-0000-0000-0000-000000000001', '2026-12',
      64900, 64900, 'finalized', now() + interval '30 days'
    );
  $$,
  '23505',
  NULL,
  'UNIQUE (template_id, cycle_key) prevents duplicate cycle billing'
);

SELECT lives_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('80000000-0000-0000-0000-000000000001', 0, 'Netflix 4K (2026-12)', 64900, 'subscription_cycle');
  $$,
  'subscription session accepts subscription_cycle item_kind'
);

SELECT throws_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('80000000-0000-0000-0000-000000000001', 1, 'Pizza', 1000, 'standard');
  $$,
  'P0011',
  NULL,
  'subscription session rejects standard item_kind'
);

SELECT throws_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('80000000-0000-0000-0000-000000000003', 0, 'Sub', 1000, 'subscription_cycle');
  $$,
  'P0011',
  NULL,
  'food session rejects subscription_cycle item_kind'
);

-- 5. Status transition guards
SELECT throws_ok(
  $$
    UPDATE public.sessions
    SET status = 'finalized'
    WHERE id = '80000000-0000-0000-0000-000000000002';
  $$,
  'P0014',
  NULL,
  'Variable subscription draft with 0 total cannot finalize'
);

SELECT lives_ok(
  $$
    UPDATE public.sessions
    SET subtotal_paise = 240000, total_paise = 240000, status = 'finalized'
    WHERE id = '80000000-0000-0000-0000-000000000002';
  $$,
  'Variable subscription draft with positive total transitions draft -> finalized'
);

SELECT throws_ok(
  $$
    UPDATE public.sessions
    SET status = 'finalized'
    WHERE id = '80000000-0000-0000-0000-000000000003';
  $$,
  'P0003',
  NULL,
  'Food session still rejects direct draft -> finalized'
);

-- Insert Backend-only template payout method
INSERT INTO public.recurring_template_payout_methods (
  template_id, method_type, value_encrypted, value_bidx
) VALUES (
  '70000000-0000-0000-0000-000000000001', 'upi_id', '\x010203'::bytea, repeat('a', 64)
);

-- 6. RLS & column-level privilege tests
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-0000-0000-000000000302"}';

SELECT results_eq(
  $$ SELECT count(*)::int FROM public.recurring_templates WHERE id = '70000000-0000-0000-0000-000000000001' $$,
  ARRAY[1],
  'Active member can SELECT own template'
);

SELECT results_eq(
  $$ SELECT count(*)::int FROM public.recurring_templates WHERE id = '70000000-0000-0000-0000-000000000002' $$,
  ARRAY[0],
  'Non-member cannot SELECT foreign template'
);

SELECT throws_ok(
  $$ SELECT phone_number_bidx FROM public.recurring_members $$,
  '42501',
  NULL,
  'authenticated denied SELECT on phone_number_bidx'
);

SELECT throws_ok(
  $$ SELECT * FROM public.recurring_template_payout_methods $$,
  '42501',
  NULL,
  'authenticated denied SELECT on recurring_template_payout_methods'
);

SELECT throws_ok(
  $$
    INSERT INTO public.recurring_templates (
      host_id, title, mode, default_amount_paise, billing_day, next_run_date
    ) VALUES (
      '00000000-0000-0000-0000-000000000302', 'Evil', 'fixed', 100, 1, '2027-01-01'
    );
  $$,
  '42501',
  NULL,
  'authenticated denied INSERT on recurring_templates'
);

SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-0000-0000-000000000303"}';
SELECT results_eq(
  $$ SELECT count(*)::int FROM public.recurring_templates $$,
  ARRAY[0],
  'Outsider sees zero templates'
);

RESET ROLE;

-- 7. anon denied
SET LOCAL ROLE anon;
SELECT throws_ok(
  $$ SELECT * FROM public.recurring_templates $$,
  '42501',
  NULL,
  'anon denied SELECT on recurring_templates'
);
RESET ROLE;

-- 8. spliqo_api role grants
SELECT ok(
  has_table_privilege('spliqo_api', 'public.recurring_templates', 'SELECT, INSERT, UPDATE, DELETE'),
  'spliqo_api has CRUD privileges on recurring_templates'
);

SELECT * FROM finish();
ROLLBACK;
