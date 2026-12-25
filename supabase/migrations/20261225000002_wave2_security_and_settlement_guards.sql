-- ============================================================================
-- Migration: 20261225000002_wave2_security_and_settlement_guards.sql
-- Spliqo Engineering Standards: Sections 3.3, 3.6, 8.2, 8.3, 8.4 & 8.7
--
-- 1. Backend-only public.idempotency_keys table for replay-safe mutations
--    (create draft, parse, finalize, payment mark pending, confirm payment).
-- 2. public.trg_guard_participant_settlement() guard trigger enforcing that
--    settlement rows can only be updated while the parent session is finalized
--    and preventing invalid (pay_preference, pay_status) combinations.
-- 3. Updates public.trg_guard_session_status_transition() so host and
--    zero-balance (auto-paid) settlement rows do not block reopening from
--    finalized -> reviewing.
--
-- Compensating rollback plan:
--   DROP TRIGGER IF EXISTS participant_settlements_guard_trg ON public.participant_settlements;
--   DROP FUNCTION IF EXISTS public.trg_guard_participant_settlement();
--   DROP TABLE IF EXISTS public.idempotency_keys;
--   (Restore prior trg_guard_session_status_transition() from 20261118000003.)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Backend-only idempotency store (Section 8.7)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.idempotency_keys (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id        uuid NOT NULL,
  idempotency_key text NOT NULL CHECK (char_length(idempotency_key) BETWEEN 1 AND 128),
  endpoint        text NOT NULL CHECK (char_length(endpoint) BETWEEN 1 AND 120),
  request_hash    text NOT NULL CHECK (char_length(request_hash) = 64),
  status_code     integer NOT NULL CHECK (status_code BETWEEN 100 AND 599),
  response_body   jsonb NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT idempotency_keys_actor_key_endpoint_uq
    UNIQUE (actor_id, idempotency_key, endpoint)
);

CREATE INDEX IF NOT EXISTS idempotency_keys_created_at_idx
  ON public.idempotency_keys (created_at);

COMMENT ON TABLE public.idempotency_keys IS
  'Backend-only replay store for mutating endpoints accepting Idempotency-Key.';

ALTER TABLE public.idempotency_keys OWNER TO postgres;
ALTER TABLE public.idempotency_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.idempotency_keys FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.idempotency_keys FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 2. Settlement guard trigger (Section 3.6 & 8.7)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_guard_participant_settlement()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_status public.session_status;
BEGIN
  -- Lock order: sessions -> participant_settlements (Section 8.7)
  SELECT s.status INTO v_status
    FROM public.sessions s
    WHERE s.id = NEW.session_id
    FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'settlement_session_not_found' USING ERRCODE = 'P0013';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF v_status NOT IN ('reviewing', 'finalized') THEN
      RAISE EXCEPTION 'settlement_session_not_finalized' USING ERRCODE = 'P0013';
    END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    IF v_status <> 'finalized' THEN
      RAISE EXCEPTION 'settlement_session_not_finalized' USING ERRCODE = 'P0013';
    END IF;
  END IF;

  IF NEW.pay_status = 'pending'
     AND NEW.pay_preference NOT IN ('pay_to_host', 'pay_restaurant') THEN
    RAISE EXCEPTION 'invalid_settlement_state' USING ERRCODE = 'P0013';
  END IF;

  RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.trg_guard_participant_settlement() IS
  'Guards participant_settlements writes: requires reviewing/finalized session on INSERT, finalized on UPDATE, and valid pending payment preference.';

ALTER FUNCTION public.trg_guard_participant_settlement() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_participant_settlement() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS participant_settlements_guard_trg ON public.participant_settlements;
CREATE TRIGGER participant_settlements_guard_trg
  BEFORE INSERT OR UPDATE ON public.participant_settlements
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_participant_settlement();

-- ----------------------------------------------------------------------------
-- 3. Session state machine guard (exclude host & zero-balance auto-paid rows)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_guard_session_status_transition()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_unpaid_count integer;
BEGIN
  IF OLD.status = NEW.status THEN
    RETURN NEW;
  END IF;

  IF OLD.status = 'draft' AND NEW.status IN ('active', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'active' AND NEW.status IN ('reviewing', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'reviewing' AND NEW.status IN ('active', 'finalized', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'finalized' AND NEW.status = 'reviewing' THEN
    -- SECURITY/MONEY: Only non-host payable rows that left 'unpaid' block reopen.
    SELECT count(*) INTO v_unpaid_count
      FROM public.participant_settlements ps
      JOIN public.session_participants sp ON sp.id = ps.participant_id
      WHERE ps.session_id = NEW.id
        AND sp.role <> 'host'
        AND COALESCE(ps.final_amount_paise, 0) > 0
        AND ps.pay_status <> 'unpaid';
    IF v_unpaid_count > 0 THEN
      RAISE EXCEPTION 'cannot_reopen_settlement_in_progress' USING ERRCODE = 'P0002';
    END IF;
    RETURN NEW;
  ELSE
    RAISE EXCEPTION 'illegal_status_transition: % to %', OLD.status, NEW.status
      USING ERRCODE = 'P0003';
  END IF;
END;
$$;

COMMENT ON FUNCTION public.trg_guard_session_status_transition() IS
  'Enforces legal session status transitions and allows reopen when only host or zero-balance rows are marked paid.';

ALTER FUNCTION public.trg_guard_session_status_transition() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_session_status_transition() FROM PUBLIC, anon, authenticated;
