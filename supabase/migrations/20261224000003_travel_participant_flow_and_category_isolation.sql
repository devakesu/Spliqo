-- ============================================================================
-- Migration: 20261224000003_travel_participant_flow_and_category_isolation.sql
-- Spliqo Engineering Standards: Sections 2.3, 8.2, 8.3, 8.4, 8.6 & 8.7
--
-- Adds participant invitation acceptance tracking and strict DB-level isolation
-- between `food` and `travel_transit` sessions:
-- 1. public.session_participants.accepted_at timestamptz (NULL = invited by host
--    via contacts/phone match and not yet accepted; non-NULL = accepted/joined).
--    Backfills existing rows so live Food splits remain unaffected.
-- 2. Composite index on public.sessions (category, status, updated_at DESC).
-- 3. Immutable session category trigger (ERRCODE P0010).
-- 4. Bill item category/item_kind isolation trigger (ERRCODE P0011).
--
-- Compensating rollback plan:
--   - DROP TRIGGER IF EXISTS bill_items_category_guard_trg ON public.bill_items;
--   - DROP FUNCTION IF EXISTS public.trg_guard_bill_item_category();
--   - DROP TRIGGER IF EXISTS sessions_category_immutable_trg ON public.sessions;
--   - DROP FUNCTION IF EXISTS public.trg_guard_session_category_immutable();
--   - DROP INDEX IF EXISTS public.sessions_category_status_updated_idx;
--   - REVOKE SELECT (accepted_at) ON public.session_participants FROM authenticated;
--   - ALTER TABLE public.session_participants DROP COLUMN IF EXISTS accepted_at;
-- ============================================================================

-- 1. Invitation acceptance timestamp on session_participants
ALTER TABLE public.session_participants
  ADD COLUMN IF NOT EXISTS accepted_at timestamptz;

UPDATE public.session_participants
SET accepted_at = COALESCE(joined_at, now())
WHERE accepted_at IS NULL
  AND (role = 'host' OR user_id IS NOT NULL);

-- SECURITY: Column-level SELECT only; phone_number_bidx remains Backend-only.
GRANT SELECT (accepted_at) ON public.session_participants TO authenticated;

COMMENT ON COLUMN public.session_participants.accepted_at IS
  'Timestamp when the participant accepted the split invitation or joined directly via QR/link. NULL means added by host (e.g., via contacts) and not yet accepted.';

-- 2. Index for category-scoped session queries
CREATE INDEX IF NOT EXISTS sessions_category_status_updated_idx
  ON public.sessions (category, status, updated_at DESC);

-- 3. Prevent changing a session category after creation (strict food/travel isolation)
CREATE OR REPLACE FUNCTION public.trg_guard_session_category_immutable()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
  IF NEW.category IS DISTINCT FROM OLD.category THEN
    RAISE EXCEPTION 'category_immutable' USING ERRCODE = 'P0010';
  END IF;
  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_session_category_immutable() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_session_category_immutable() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_session_category_immutable() IS
  'Prevents changing public.sessions.category after creation so food and travel_transit sessions stay strictly isolated.';

DROP TRIGGER IF EXISTS sessions_category_immutable_trg ON public.sessions;
CREATE TRIGGER sessions_category_immutable_trg
  BEFORE UPDATE ON public.sessions
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_session_category_immutable();

-- 4. Enforce bill_items.item_kind matches parent sessions.category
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

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_bill_item_category() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_bill_item_category() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_bill_item_category() IS
  'Enforces strict DB isolation: food sessions accept only standard bill items, while travel_transit sessions accept only ticket and shared_fee items.';

DROP TRIGGER IF EXISTS bill_items_category_guard_trg ON public.bill_items;
CREATE TRIGGER bill_items_category_guard_trg
  BEFORE INSERT OR UPDATE ON public.bill_items
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_bill_item_category();
