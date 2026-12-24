-- ============================================================================
-- pgTAP Test: 00004_travel_ride_test.sql
-- Spliqo Engineering Standards: Sections 2.3, 8 & 21.1
-- Tests Travel Ride (Auto / Taxi / Self-Drive Fuel) schema, category guards,
-- stop distance checks, RLS member allow / non-member deny, and write denial.
-- ============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap;

SELECT plan(18);

-- 1. Tables and columns exist
SELECT has_table('public', 'ride_details', 'Table public.ride_details exists');
SELECT has_table('public', 'ride_stops', 'Table public.ride_stops exists');
SELECT has_column('public', 'ride_details', 'vehicle_type', 'Column ride_details.vehicle_type exists');
SELECT has_column('public', 'ride_details', 'distance_mode', 'Column ride_details.distance_mode exists');
SELECT has_column('public', 'ride_stops', 'distance_from_prev_meters', 'Column ride_stops.distance_from_prev_meters exists');

-- Setup test users & isolated sessions
INSERT INTO auth.users (id, email)
VALUES
  ('00000000-0000-0000-0000-000000000201', 'ride_host@test.com'),
  ('00000000-0000-0000-0000-000000000202', 'ride_member@test.com'),
  ('00000000-0000-0000-0000-000000000203', 'ride_outsider@test.com')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.sessions (
  id, host_id, title, category, subtotal_paise, tax_paise, service_charge_paise,
  discount_paise, round_off_paise, total_paise, status, expires_at
) VALUES
  (
    '50000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000201',
    'Indiranagar → Airport', 'travel_ride',
    20000, 0, 0, 0, 0, 20000, 'active', now() + interval '7 days'
  ),
  (
    '50000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000201',
    'Food Dinner', 'food',
    10000, 0, 0, 0, 0, 10000, 'active', now() + interval '7 days'
  );

INSERT INTO public.session_participants (id, session_id, user_id, role, display_name, accepted_at)
VALUES
  ('60000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000201', 'host', 'Host', now()),
  ('60000000-0000-0000-0000-000000000002', '50000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000202', 'participant', 'Rider', now());

-- 2. Category / item_kind isolation triggers
SELECT lives_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES
      ('50000000-0000-0000-0000-000000000001', 0, 'Stop A → Stop B', 8000, 'leg'),
      ('50000000-0000-0000-0000-000000000001', 1, 'Stop B → Stop C', 12000, 'leg');
  $$,
  'travel_ride session accepts leg bill_items'
);

SELECT throws_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('50000000-0000-0000-0000-000000000001', 2, 'Ticket', 1000, 'ticket');
  $$,
  'P0011',
  NULL,
  'travel_ride rejects ticket item_kind'
);

SELECT throws_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('50000000-0000-0000-0000-000000000001', 3, 'Dish', 1000, 'standard');
  $$,
  'P0011',
  NULL,
  'travel_ride rejects standard item_kind'
);

SELECT throws_ok(
  $$
    INSERT INTO public.bill_items (session_id, position, name, price_paise, item_kind)
    VALUES ('50000000-0000-0000-0000-000000000002', 0, 'Leg', 1000, 'leg');
  $$,
  'P0011',
  NULL,
  'food rejects leg item_kind'
);

-- 3. ride_details guard trigger & constraints
SELECT throws_ok(
  $$
    INSERT INTO public.ride_details (session_id, vehicle_type, distance_mode, base_fare_paise)
    VALUES ('50000000-0000-0000-0000-000000000002', 'auto', 'manual', 10000);
  $$,
  'P0012',
  NULL,
  'ride_details rejects non-travel_ride session'
);

SELECT lives_ok(
  $$
    INSERT INTO public.ride_details (session_id, vehicle_type, distance_mode, base_fare_paise, fuel_paise, tolls_paise, other_charges_paise)
    VALUES ('50000000-0000-0000-0000-000000000001', 'auto', 'manual', 20000, 0, 0, 0);
  $$,
  'ride_details accepts valid travel_ride session'
);

-- 4. ride_stops distance / stop_order CHECK constraints
SELECT throws_ok(
  $$
    INSERT INTO public.ride_stops (session_id, stop_order, label, distance_from_prev_meters, distance_source)
    VALUES ('50000000-0000-0000-0000-000000000001', 0, 'Stop A', 1000, 'manual');
  $$,
  '23514',
  NULL,
  'stop_order 0 cannot have distance_from_prev_meters'
);

SELECT throws_ok(
  $$
    INSERT INTO public.ride_stops (session_id, stop_order, label, distance_from_prev_meters, distance_source)
    VALUES ('50000000-0000-0000-0000-000000000001', 1, 'Stop B', NULL, 'manual');
  $$,
  '23514',
  NULL,
  'stop_order > 0 requires distance_from_prev_meters'
);

SELECT lives_ok(
  $$
    INSERT INTO public.ride_stops (session_id, stop_order, label, latitude_e6, longitude_e6, distance_from_prev_meters, distance_source)
    VALUES
      ('50000000-0000-0000-0000-000000000001', 0, 'Stop A', 12971599, 77594566, NULL, NULL),
      ('50000000-0000-0000-0000-000000000001', 1, 'Stop B', 13000000, 77600000, 4000, 'manual'),
      ('50000000-0000-0000-0000-000000000001', 2, 'Stop C', 13100000, 77650000, 6000, 'manual');
  $$,
  'Valid ordered ride_stops inserted'
);

-- 5. RLS allow for member, deny for outsider, deny authenticated writes
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-0000-0000-000000000202", "role": "authenticated"}';

SELECT is(
  (SELECT count(*)::int FROM public.ride_details WHERE session_id = '50000000-0000-0000-0000-000000000001'),
  1,
  'Session member can read ride_details'
);

SELECT is(
  (SELECT count(*)::int FROM public.ride_stops WHERE session_id = '50000000-0000-0000-0000-000000000001'),
  3,
  'Session member can read ride_stops'
);

SELECT throws_ok(
  $$
    UPDATE public.ride_details SET base_fare_paise = 1 WHERE session_id = '50000000-0000-0000-0000-000000000001';
  $$,
  '42501',
  NULL,
  'authenticated role cannot UPDATE ride_details'
);

SELECT throws_ok(
  $$
    INSERT INTO public.ride_stops (session_id, stop_order, label, distance_from_prev_meters, distance_source)
    VALUES ('50000000-0000-0000-0000-000000000001', 3, 'Stop D', 1000, 'manual');
  $$,
  '42501',
  NULL,
  'authenticated role cannot INSERT ride_stops'
);

SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-0000-0000-000000000203", "role": "authenticated"}';

SELECT is(
  (SELECT count(*)::int FROM public.ride_details WHERE session_id = '50000000-0000-0000-0000-000000000001'),
  0,
  'Non-member cannot read ride_details'
);

SELECT is(
  (SELECT count(*)::int FROM public.ride_stops WHERE session_id = '50000000-0000-0000-0000-000000000001'),
  0,
  'Non-member cannot read ride_stops'
);

SELECT * FROM finish();
ROLLBACK;
