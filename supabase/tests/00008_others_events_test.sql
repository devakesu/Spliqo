-- ============================================================================
-- pgTAP Tests: Phase 4 Others (Events, Tickets, Casual Purchases, Split Payers)
-- Run with: supabase test db
-- ============================================================================

BEGIN;
SELECT plan(22);

-- Fixture UUIDs
-- Host/Organizer: 11111111-1111-1111-1111-111111111111
-- Member B:       22222222-2222-2222-2222-222222222222
-- Outsider C:     33333333-3333-3333-3333-333333333333
-- Member D:       44444444-4444-4444-4444-444444444444

INSERT INTO auth.users (id, email) VALUES
  ('11111111-1111-1111-1111-111111111111', 'org@spliqo.test'),
  ('22222222-2222-2222-2222-222222222222', 'memberb@spliqo.test'),
  ('33333333-3333-3333-3333-333333333333', 'outsider@spliqo.test'),
  ('44444444-4444-4444-4444-444444444444', 'memberd@spliqo.test')
ON CONFLICT (id) DO NOTHING;

-- 1. Verify RLS + FORCE RLS on all 6 new tables
SELECT ok(
  (SELECT count(*) = 6
   FROM pg_class c
   JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relname IN (
       'events', 'event_members', 'event_invites',
       'event_settlements', 'session_payers', 'session_transfers'
     )
     AND c.relrowsecurity = true
     AND c.relforcerowsecurity = true),
  'All Phase 4 tables have RLS enabled and forced'
);

-- 2. Verify no FOR ALL policies exist on new tables
SELECT ok(
  (SELECT count(*) = 0
   FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename IN (
       'events', 'event_members', 'event_invites',
       'event_settlements', 'session_payers', 'session_transfers'
     )
     AND cmd = 'ALL'),
  'No FOR ALL policies exist on Phase 4 tables'
);

-- 3. Verify event_invites has zero privileges for anon/authenticated
SELECT ok(
  NOT has_table_privilege('anon', 'public.event_invites', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.event_invites', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.event_invites', 'INSERT'),
  'event_invites is completely inaccessible to anon and authenticated'
);

-- 4. Verify event_members excludes phone_number_bidx from authenticated SELECT
SELECT ok(
  has_column_privilege('authenticated', 'public.event_members', 'display_name', 'SELECT')
  AND NOT has_column_privilege('authenticated', 'public.event_members', 'phone_number_bidx', 'SELECT'),
  'event_members column grant exposes display_name and hides phone_number_bidx'
);

-- 5. Seed event, members, settlements, and sessions as postgres
INSERT INTO public.events (id, title, icon_key, created_by, status, simplify_debts)
VALUES ('aaaaaaaa-0000-0000-0000-000000000001', 'Munnar Trip', 'trip',
        '11111111-1111-1111-1111-111111111111', 'open', true);

INSERT INTO public.event_members (id, event_id, user_id, role, display_name) VALUES
  ('bbbbbbbb-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001',
   '11111111-1111-1111-1111-111111111111', 'host', 'Organizer'),
  ('bbbbbbbb-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000001',
   '22222222-2222-2222-2222-222222222222', 'participant', 'Member B'),
  ('bbbbbbbb-0000-0000-0000-000000000004', 'aaaaaaaa-0000-0000-0000-000000000001',
   '44444444-4444-4444-4444-444444444444', 'participant', 'Member D');

INSERT INTO public.event_settlements (
  id, event_id, from_member_id, to_member_id, from_user_id, to_user_id,
  from_name, to_name, amount_paise, pay_status
) VALUES (
  'cccccccc-0000-0000-0000-000000000001',
  'aaaaaaaa-0000-0000-0000-000000000001',
  'bbbbbbbb-0000-0000-0000-000000000002',
  'bbbbbbbb-0000-0000-0000-000000000001',
  '22222222-2222-2222-2222-222222222222',
  '11111111-1111-1111-1111-111111111111',
  'Member B', 'Organizer', 50000, 'unpaid'
);

-- 6. Check self-settlement constraint
SELECT throws_ok(
  $$INSERT INTO public.event_settlements (
      event_id, from_member_id, to_member_id, from_name, to_name, amount_paise
    ) VALUES (
      'aaaaaaaa-0000-0000-0000-000000000001',
      'bbbbbbbb-0000-0000-0000-000000000001',
      'bbbbbbbb-0000-0000-0000-000000000001',
      'Organizer', 'Organizer', 1000
    )$$,
  '23514',
  NULL,
  'event_settlements rejects from_member_id = to_member_id'
);

-- 7. Check other_purchase session creation + bill_items isolation
INSERT INTO public.sessions (
  id, host_id, title, category, event_id,
  subtotal_paise, total_paise, status, expires_at
) VALUES (
  'dddddddd-0000-0000-0000-000000000001',
  '11111111-1111-1111-1111-111111111111',
  'Blinkit Snacks', 'other_purchase',
  'aaaaaaaa-0000-0000-0000-000000000001',
  50000, 50000, 'draft', now() + interval '30 days'
);

SELECT lives_ok(
  $$INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('dddddddd-0000-0000-0000-000000000001', 0, 'Chips Share', 50000, 'casual_share')$$,
  'other_purchase accepts casual_share bill item'
);

SELECT throws_ok(
  $$INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('dddddddd-0000-0000-0000-000000000001', 1, 'Ticket', 1000, 'event_ticket')$$,
  'P0011',
  NULL,
  'other_purchase rejects event_ticket item_kind'
);

-- 8. Check other_ticket category isolation
INSERT INTO public.sessions (
  id, host_id, title, category,
  subtotal_paise, total_paise, status, expires_at
) VALUES (
  'dddddddd-0000-0000-0000-000000000002',
  '11111111-1111-1111-1111-111111111111',
  'Coldplay Concert', 'other_ticket',
  100000, 100000, 'draft', now() + interval '30 days'
);

SELECT lives_ok(
  $$INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('dddddddd-0000-0000-0000-000000000002', 0, 'Gold Ticket', 80000, 'event_ticket'),
           ('dddddddd-0000-0000-0000-000000000002', 1, 'Popcorn Tub', 15000, 'addon'),
           ('dddddddd-0000-0000-0000-000000000002', 2, 'Convenience Fee', 5000, 'shared_fee')$$,
  'other_ticket accepts event_ticket, addon, and shared_fee items'
);

SELECT throws_ok(
  $$INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('dddddddd-0000-0000-0000-000000000002', 3, 'Bad Item', 1000, 'casual_share')$$,
  'P0011',
  NULL,
  'other_ticket rejects casual_share item_kind'
);

-- 9. Check subscription cannot link to event
SELECT throws_ok(
  $$INSERT INTO public.sessions (
      host_id, title, category, event_id,
      subtotal_paise, total_paise, status, expires_at
    ) VALUES (
      '11111111-1111-1111-1111-111111111111',
      'Netflix', 'subscription',
      'aaaaaaaa-0000-0000-0000-000000000001',
      19900, 19900, 'draft', now() + interval '30 days'
    )$$,
  '23514',
  NULL,
  'subscription sessions cannot be linked to an event'
);

-- 10. Check other_purchase draft -> finalized transition
SELECT lives_ok(
  $$UPDATE public.sessions SET status = 'finalized'
    WHERE id = 'dddddddd-0000-0000-0000-000000000001'$$,
  'other_purchase allows draft -> finalized transition'
);

-- 11. Check event status transition guard (open -> settling allowed, settled -> open blocked)
SELECT lives_ok(
  $$UPDATE public.events SET status = 'settling'
    WHERE id = 'aaaaaaaa-0000-0000-0000-000000000001'$$,
  'events allows open -> settling'
);

-- 12. Linking a session to a non-open event is blocked
SELECT throws_ok(
  $$UPDATE public.sessions SET event_id = 'aaaaaaaa-0000-0000-0000-000000000001'
    WHERE id = 'dddddddd-0000-0000-0000-000000000002'$$,
  'P0018',
  NULL,
  'cannot attach a session to a settling event'
);

-- 13. Reopening a settling event with non-unpaid settlement is blocked
UPDATE public.event_settlements SET pay_status = 'pending'
  WHERE id = 'cccccccc-0000-0000-0000-000000000001';

SELECT throws_ok(
  $$UPDATE public.events SET status = 'open'
    WHERE id = 'aaaaaaaa-0000-0000-0000-000000000001'$$,
  'P0016',
  NULL,
  'cannot reopen event when a settlement is pending'
);

-- 14. Transitions out of settled are blocked
SELECT lives_ok(
  $$UPDATE public.events SET status = 'settled'
    WHERE id = 'aaaaaaaa-0000-0000-0000-000000000001'$$,
  'events allows settling -> settled'
);

SELECT throws_ok(
  $$UPDATE public.events SET status = 'open'
    WHERE id = 'aaaaaaaa-0000-0000-0000-000000000001'$$,
  'P0017',
  NULL,
  'events blocks transition out of settled'
);

-- 15. RLS: Member B can see event and own settlement; Member D cannot see B->Org settlement; Outsider sees nothing
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" = '22222222-2222-2222-2222-222222222222';
SELECT is((SELECT count(*)::int FROM public.events WHERE id = 'aaaaaaaa-0000-0000-0000-000000000001'), 1,
          'Member B can SELECT their event');
SELECT is((SELECT count(*)::int FROM public.event_settlements WHERE id = 'cccccccc-0000-0000-0000-000000000001'), 1,
          'Debtor Member B can SELECT their own event_settlement');

SET LOCAL "request.jwt.claim.sub" = '44444444-4444-4444-4444-444444444444';
SELECT is((SELECT count(*)::int FROM public.event_settlements WHERE id = 'cccccccc-0000-0000-0000-000000000001'), 0,
          'Uninvolved Member D cannot SELECT another pair event_settlement');

SET LOCAL "request.jwt.claim.sub" = '33333333-3333-3333-3333-333333333333';
SELECT is((SELECT count(*)::int FROM public.events WHERE id = 'aaaaaaaa-0000-0000-0000-000000000001'), 0,
          'Outsider cannot SELECT event');
SELECT is((SELECT count(*)::int FROM public.event_members WHERE event_id = 'aaaaaaaa-0000-0000-0000-000000000001'), 0,
          'Outsider cannot SELECT event_members');

-- 16. Authenticated cannot INSERT into events
SELECT throws_ok(
  $$INSERT INTO public.events (title, created_by)
    VALUES ('Hack', '33333333-3333-3333-3333-333333333333')$$,
  '42501',
  NULL,
  'authenticated cannot directly INSERT into events'
);

SELECT * FROM finish();
ROLLBACK;
