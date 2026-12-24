-- ============================================================================
-- Migration: 20261225000001_travel_ride_shared_segments.sql
-- Spliqo Engineering Standards: Sections 2.3, 8.2, 8.3, 8.4, 8.6 & 8.7
--
-- Phase 2 Travel — Auto / Taxi / Self-Drive Fuel Split (Shared Segment Method):
-- 1. Extend public.sessions.category CHECK to allow 'travel_ride'.
-- 2. Extend public.bill_items.item_kind CHECK to allow 'leg'.
-- 3. Update trg_guard_bill_item_category() to enforce strict isolation:
--      food           -> ('standard')
--      travel_transit -> ('ticket', 'shared_fee')
--      travel_ride    -> ('leg')
-- 4. Create public.ride_details (1:1 with travel_ride sessions, Backend-write,
--    RLS SELECT for session members) + category guard trigger (ERRCODE P0012).
-- 5. Create public.ride_stops (ordered stops 0..14 with integer microdegree
--    coordinates and leg distance meters, Backend-write, RLS SELECT for members).
--
-- Compensating rollback plan:
--   - DROP TABLE IF EXISTS public.ride_stops;
--   - DROP TABLE IF EXISTS public.ride_details;
--   - DROP FUNCTION IF EXISTS public.trg_guard_ride_details_category();
--   - Restore trg_guard_bill_item_category() from
--     20261224000003_travel_participant_flow_and_category_isolation.sql
--   - Restore bill_items_item_kind_chk CHECK (item_kind IN ('standard', 'ticket', 'shared_fee'))
--   - Restore sessions_category_chk CHECK (category IN ('food', 'travel_transit'))
-- ============================================================================

-- 1. Extend sessions.category to include 'travel_ride'
ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_category_chk;

ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_category_chk
  CHECK (category IN ('food', 'travel_transit', 'travel_ride'));

COMMENT ON COLUMN public.sessions.category IS
  'Split flow category: food (default), travel_transit (Bus / Metro / Train), or travel_ride (Auto / Taxi / Self-Drive Fuel).';

-- 2. Extend bill_items.item_kind to include 'leg'
ALTER TABLE public.bill_items
  DROP CONSTRAINT IF EXISTS bill_items_item_kind_chk;

ALTER TABLE public.bill_items
  ADD CONSTRAINT bill_items_item_kind_chk
  CHECK (item_kind IN ('standard', 'ticket', 'shared_fee', 'leg'));

COMMENT ON COLUMN public.bill_items.item_kind IS
  'Line item classification: standard (food), ticket (individual travel ticket), shared_fee (flat fee split equally), or leg (shared-vehicle route segment).';

-- 3. Enforce strict category/item_kind isolation across food, travel_transit, and travel_ride
CREATE OR REPLACE FUNCTION public.trg_guard_bill_item_category()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_category text;
BEGIN
  SELECT s.category INTO v_category
    FROM public.sessions s
    WHERE s.id = NEW.session_id;

  IF NOT FOUND THEN
    RETURN NEW; -- Let FK constraint handle missing session
  END IF;

  IF v_category = 'food' AND NEW.item_kind <> 'standard' THEN
    RAISE EXCEPTION 'invalid_item_kind_for_category' USING ERRCODE = 'P0011';
  END IF;

  IF v_category = 'travel_transit' AND NEW.item_kind NOT IN ('ticket', 'shared_fee') THEN
    RAISE EXCEPTION 'invalid_item_kind_for_category' USING ERRCODE = 'P0011';
  END IF;

  IF v_category = 'travel_ride' AND NEW.item_kind <> 'leg' THEN
    RAISE EXCEPTION 'invalid_item_kind_for_category' USING ERRCODE = 'P0011';
  END IF;

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_bill_item_category() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_bill_item_category() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_bill_item_category() IS
  'Enforces strict DB isolation: food accepts only standard, travel_transit accepts ticket/shared_fee, and travel_ride accepts only leg items.';

-- 4. Table: public.ride_details (Backend-write only; RLS SELECT for session members)
CREATE TABLE IF NOT EXISTS public.ride_details (
  session_id          uuid PRIMARY KEY REFERENCES public.sessions(id) ON DELETE CASCADE,
  vehicle_type        text NOT NULL CHECK (vehicle_type IN ('auto', 'taxi', 'self_drive')),
  distance_mode       text NOT NULL CHECK (distance_mode IN ('auto_route', 'manual', 'equal_legs')),
  base_fare_paise     bigint NOT NULL DEFAULT 0 CHECK (base_fare_paise BETWEEN 0 AND 10000000),
  fuel_paise          bigint NOT NULL DEFAULT 0 CHECK (fuel_paise BETWEEN 0 AND 10000000),
  tolls_paise         bigint NOT NULL DEFAULT 0 CHECK (tolls_paise BETWEEN 0 AND 10000000),
  other_charges_paise bigint NOT NULL DEFAULT 0 CHECK (other_charges_paise BETWEEN 0 AND 10000000),
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.ride_details OWNER TO postgres;
ALTER TABLE public.ride_details ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.ride_details FORCE ROW LEVEL SECURITY;

REVOKE ALL ON public.ride_details FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.ride_details TO authenticated;

DROP TRIGGER IF EXISTS trg_ride_details_updated_at ON public.ride_details;
CREATE TRIGGER trg_ride_details_updated_at
  BEFORE UPDATE ON public.ride_details
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

DROP POLICY IF EXISTS ride_details_select_member ON public.ride_details;
CREATE POLICY ride_details_select_member ON public.ride_details
  FOR SELECT TO authenticated
  USING ( public.is_session_member(session_id) );

-- Guard trigger: ride_details can only attach to travel_ride sessions
CREATE OR REPLACE FUNCTION public.trg_guard_ride_details_category()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_category text;
BEGIN
  SELECT s.category INTO v_category
    FROM public.sessions s
    WHERE s.id = NEW.session_id;

  IF NOT FOUND THEN
    RETURN NEW; -- Let FK constraint handle missing session
  END IF;

  IF v_category <> 'travel_ride' THEN
    RAISE EXCEPTION 'ride_details_requires_travel_ride_category' USING ERRCODE = 'P0012';
  END IF;

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_ride_details_category() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_ride_details_category() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_ride_details_category() IS
  'Ensures ride_details rows belong exclusively to travel_ride sessions.';

DROP TRIGGER IF EXISTS ride_details_category_guard_trg ON public.ride_details;
CREATE TRIGGER ride_details_category_guard_trg
  BEFORE INSERT OR UPDATE ON public.ride_details
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_ride_details_category();

-- 5. Table: public.ride_stops (Backend-write only; RLS SELECT for session members)
CREATE TABLE IF NOT EXISTS public.ride_stops (
  id                        uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id                uuid NOT NULL REFERENCES public.ride_details(session_id) ON DELETE CASCADE,
  stop_order                integer NOT NULL CHECK (stop_order BETWEEN 0 AND 14),
  label                     text NOT NULL CHECK (char_length(label) BETWEEN 1 AND 80),
  latitude_e6               integer CHECK (latitude_e6 IS NULL OR latitude_e6 BETWEEN -90000000 AND 90000000),
  longitude_e6              integer CHECK (longitude_e6 IS NULL OR longitude_e6 BETWEEN -180000000 AND 180000000),
  distance_from_prev_meters integer,
  distance_source           text,
  created_at                timestamptz NOT NULL DEFAULT now(),
  UNIQUE (session_id, stop_order),
  UNIQUE (session_id, id),
  CONSTRAINT ride_stops_distance_matches_order_chk CHECK (
    (stop_order = 0 AND distance_from_prev_meters IS NULL AND distance_source IS NULL)
    OR (
      stop_order > 0
      AND distance_from_prev_meters IS NOT NULL
      AND distance_from_prev_meters BETWEEN 1 AND 50000000
      AND distance_source IS NOT NULL
      AND distance_source IN ('osrm', 'manual', 'equal')
    )
  )
);

ALTER TABLE public.ride_stops OWNER TO postgres;
ALTER TABLE public.ride_stops ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.ride_stops FORCE ROW LEVEL SECURITY;

REVOKE ALL ON public.ride_stops FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.ride_stops TO authenticated;

CREATE INDEX IF NOT EXISTS ride_stops_session_idx
  ON public.ride_stops (session_id, stop_order);

DROP POLICY IF EXISTS ride_stops_select_member ON public.ride_stops;
CREATE POLICY ride_stops_select_member ON public.ride_stops
  FOR SELECT TO authenticated
  USING ( public.is_session_member(session_id) );
