-- ============================================================================
-- Migration: 20261221000001_settlement_preferences_v2.sql
-- Spliqo Engineering Standards: Sections 3.2, 3.6, 8.2 & 8.4
-- Replaces pay_preference ('undecided', 'pay_to_host', 'pay_restaurant', 'pay_later')
-- and pay_status ('unpaid', 'pending', 'paid'), adds pay_later partial index,
-- and updates trg_guard_session_status_transition() to exclude the host's
-- pre-paid settlement row when checking finalized -> reviewing.
-- ============================================================================

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_enum e
    JOIN pg_type t ON t.oid = e.enumtypid
    JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public'
      AND t.typname = 'pay_preference'
      AND e.enumlabel IN ('self_pay', 'host_pays')
  ) THEN
    CREATE TYPE public.pay_preference_v2 AS ENUM (
      'undecided',
      'pay_to_host',
      'pay_restaurant',
      'pay_later'
    );

    ALTER TABLE public.participant_settlements
      ALTER COLUMN pay_preference DROP DEFAULT;

    ALTER TABLE public.participant_settlements
      ALTER COLUMN pay_preference TYPE public.pay_preference_v2
      USING (
        CASE pay_preference::text
          WHEN 'self_pay' THEN 'pay_to_host'::public.pay_preference_v2
          WHEN 'host_pays' THEN 'pay_later'::public.pay_preference_v2
          ELSE 'undecided'::public.pay_preference_v2
        END
      );

    ALTER TABLE public.participant_settlements
      ALTER COLUMN pay_preference SET DEFAULT 'undecided'::public.pay_preference_v2;

    DROP TYPE public.pay_preference;
    ALTER TYPE public.pay_preference_v2 RENAME TO pay_preference;
  END IF;
END;
$$;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_enum e
    JOIN pg_type t ON t.oid = e.enumtypid
    JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public'
      AND t.typname = 'pay_status'
      AND e.enumlabel = 'waived'
  ) THEN
    CREATE TYPE public.pay_status_v2 AS ENUM (
      'unpaid',
      'pending',
      'paid'
    );

    ALTER TABLE public.participant_settlements
      ALTER COLUMN pay_status DROP DEFAULT;

    ALTER TABLE public.participant_settlements
      ALTER COLUMN pay_status TYPE public.pay_status_v2
      USING (
        CASE pay_status::text
          WHEN 'waived' THEN 'paid'::public.pay_status_v2
          ELSE pay_status::text::public.pay_status_v2
        END
      );

    ALTER TABLE public.participant_settlements
      ALTER COLUMN pay_status SET DEFAULT 'unpaid'::public.pay_status_v2;

    DROP TYPE public.pay_status;
    ALTER TYPE public.pay_status_v2 RENAME TO pay_status;
  END IF;
END;
$$;

-- Partial index for future Activity / Pending Payments queries.
CREATE INDEX IF NOT EXISTS participant_settlements_pay_later_idx
  ON public.participant_settlements (session_id, participant_id)
  WHERE pay_preference = 'pay_later' AND pay_status = 'unpaid';

-- Update state transition guard so finalized -> reviewing ignores the host's
-- pre-paid settlement row and checks only non-host settlement activity.
CREATE OR REPLACE FUNCTION public.trg_guard_session_status_transition()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_active_count integer;
BEGIN
  IF OLD.status = NEW.status THEN
    RETURN NEW;
  END IF;

  -- Legal transitions:
  -- draft -> active
  -- active -> reviewing
  -- reviewing -> active
  -- reviewing -> finalized
  -- finalized -> reviewing (only if no non-host settlement has left unpaid)
  -- draft, active, reviewing -> cancelled
  IF OLD.status = 'draft' AND NEW.status IN ('active', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'active' AND NEW.status IN ('reviewing', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'reviewing' AND NEW.status IN ('active', 'finalized', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'finalized' AND NEW.status = 'reviewing' THEN
    SELECT count(*) INTO v_active_count
      FROM public.participant_settlements ps
      JOIN public.session_participants sp ON sp.id = ps.participant_id
      WHERE ps.session_id = NEW.id
        AND sp.role <> 'host'
        AND ps.pay_status <> 'unpaid';
    IF v_active_count > 0 THEN
      RAISE EXCEPTION 'cannot_reopen_settlement_in_progress' USING ERRCODE = 'P0002';
    END IF;
    RETURN NEW;
  ELSE
    RAISE EXCEPTION 'illegal_status_transition: % to %', OLD.status, NEW.status
      USING ERRCODE = 'P0003';
  END IF;
END;
$$;

ALTER FUNCTION public.trg_guard_session_status_transition() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_session_status_transition() FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION public.trg_guard_session_status_transition() IS
  'Enforces the session state machine (STANDARDS.md §3.3); finalized -> reviewing checks non-host settlement rows only.';
