-- ============================================================================
-- Migration: 20261206000001_multi_upi_payout_profiles.sql
-- Spliqo Engineering Standards: Section 7, Section 8, Section 12
-- Upgrade public.user_payout_profiles to support up to 5 ordered active
-- FLE-encrypted UPI VPAs per user with DB-level uniqueness and limit guards.
-- ============================================================================

-- 1. Drop single-active-row constraint
DROP INDEX IF EXISTS public.user_payout_profiles_user_active_idx;

-- 2. Add explicit 0-based display/priority position (0 = primary, max 4 => 5 IDs)
ALTER TABLE public.user_payout_profiles
  ADD COLUMN IF NOT EXISTS position integer NOT NULL DEFAULT 0
  CONSTRAINT user_payout_profiles_position_chk CHECK (position BETWEEN 0 AND 4);

-- 3. Enforce unique active position and unique active VPA blind index per user
CREATE UNIQUE INDEX IF NOT EXISTS user_payout_profiles_user_active_pos_idx
  ON public.user_payout_profiles (user_id, position)
  WHERE is_active = true;

CREATE UNIQUE INDEX IF NOT EXISTS user_payout_profiles_user_active_bidx_idx
  ON public.user_payout_profiles (user_id, upi_id_bidx)
  WHERE is_active = true;

-- 4. Defense-in-depth trigger: enforce <= 5 active payout UPI IDs per user
CREATE OR REPLACE FUNCTION public.trg_guard_user_payout_profile_limit()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_active_count integer;
BEGIN
  IF NEW.is_active IS DISTINCT FROM true THEN
    RETURN NEW;
  END IF;

  SELECT count(*)::integer
    INTO v_active_count
    FROM public.user_payout_profiles upp
   WHERE upp.user_id = NEW.user_id
     AND upp.is_active = true
     AND upp.id <> NEW.id;

  IF v_active_count >= 5 THEN
    RAISE EXCEPTION 'payout_upi_limit_exceeded' USING ERRCODE = 'P0004';
  END IF;

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_user_payout_profile_limit() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_user_payout_profile_limit() FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION public.trg_guard_user_payout_profile_limit() IS
  'Guard trigger enforcing max 5 active payout UPI IDs per user on public.user_payout_profiles.';

DROP TRIGGER IF EXISTS user_payout_profiles_limit_trg ON public.user_payout_profiles;
CREATE TRIGGER user_payout_profiles_limit_trg
  BEFORE INSERT OR UPDATE ON public.user_payout_profiles
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_user_payout_profile_limit();
