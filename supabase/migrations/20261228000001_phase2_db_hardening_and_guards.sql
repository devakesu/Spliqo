-- ============================================================================
-- Migration: 20261228000001_phase2_db_hardening_and_guards.sql
-- Spliqo Engineering Standards: Sections 2.1, 4.1, 7.2, 8.1-8.8 & 16.1
--
-- Phase 2 Database, RLS, Concurrency & Data-Leak Hardening (forward-only):
-- 1. Lock down default privileges in schema public (Section 8.1).
-- 2. Close dual-write path on public.user_profiles (Backend-only writes, Section 2.1).
-- 3. Add missing CHECK parity constraints (money bounds, non-blank/control-char-free
--    strings, non-negative revision, invite use_count <= max_uses, non-null capped
--    participant_settlements.final_amount_paise).
-- 4. Add append-only immutability trigger on public.audit_log (P0019).
-- 5. Strengthen trg_guard_participant_settlement() (immutable final_amount_paise /
--    session_id / participant_id on UPDATE while preserving override_cycle_payer).
-- 6. Add guard triggers on public.event_settlements (P0016) and
--    public.session_transfers (P0013) enforcing parent status, lock order,
--    immutable amounts/parties, and no paid -> unpaid regression.
-- 7. Add created_at immutability trigger across core tables (Section 8.3.5).
-- 8. Add SECURITY DEFINER helper public.is_participant_owner(uuid, uuid) and
--    replace inline session_participants subqueries in RLS policies (Section 8.3.4).
-- 9. Set defense-in-depth role timeouts on spliqo_api (Section 8.7).
-- 10. Drop duplicate/redundant indexes and add missing open-session expiry &
--     audit_log timestamp indexes (Section 16.1.2).
--
-- Compensating rollback plan:
--   - Drop newly created indexes; optionally recreate dropped duplicate indexes.
--   - Drop created_at triggers and trg_guard_created_at_immutable().
--   - Drop trg_guard_session_transfer(), trg_guard_event_settlement(),
--     trg_guard_audit_log_append_only().
--   - Restore trg_guard_participant_settlement() from 20261225000002.
--   - Restore participant_settlements_select / subscription_nudges_select_recipient_or_host
--     and drop public.is_participant_owner(uuid, uuid).
--   - Drop newly added CHECK constraints.
--   - Restore GRANT UPDATE (display_name) and user_profiles_update_self policy if desired.
--   - Reset spliqo_api role timeouts.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Default Privileges (Section 8.1)
-- ----------------------------------------------------------------------------
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON FUNCTIONS FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 1b. Explicit REVOKE ALL + minimal re-grants on the 5 core tables (Section 8.1 & 8.3)
-- Closes default-privilege inheritance on fresh Supabase deployments.
-- ----------------------------------------------------------------------------
REVOKE ALL ON public.sessions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.sessions TO authenticated;

REVOKE ALL ON public.bill_items FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.bill_items TO authenticated;

REVOKE ALL ON public.session_participants FROM PUBLIC, anon, authenticated;
-- SECURITY: Column-level SELECT strictly excludes Backend-only phone_number_bidx.
GRANT SELECT (
  id, session_id, user_id, role, display_name,
  selection_completed_at, joined_at, accepted_at
) ON public.session_participants TO authenticated;

REVOKE ALL ON public.item_claims FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT (session_id, item_id, participant_id, source), DELETE
  ON public.item_claims TO authenticated;

REVOKE ALL ON public.participant_settlements FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.participant_settlements TO authenticated;

-- ----------------------------------------------------------------------------
-- 2. Close Dual-Write Path on public.user_profiles (Section 2.1)
-- ----------------------------------------------------------------------------
REVOKE UPDATE ON public.user_profiles FROM authenticated;
DROP POLICY IF EXISTS user_profiles_update_self ON public.user_profiles;

-- ----------------------------------------------------------------------------
-- 3. Server-Side Validation & Money Bounds Parity Constraints (Sections 4.1, 7.2)
-- ----------------------------------------------------------------------------
ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_revision_nonneg_chk;
ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_revision_nonneg_chk
  CHECK (revision >= 0);

ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_money_bounds_chk;
ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_money_bounds_chk
  CHECK (
    subtotal_paise <= 10000000
    AND tax_paise <= 10000000
    AND service_charge_paise <= 10000000
    AND discount_paise <= 10000000
  );

ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_title_clean_chk;
ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_title_clean_chk
  CHECK (btrim(title) <> '' AND title !~ E'[\\x00-\\x1F\\x7F]');

ALTER TABLE public.bill_items
  DROP CONSTRAINT IF EXISTS bill_items_name_clean_chk;
ALTER TABLE public.bill_items
  ADD CONSTRAINT bill_items_name_clean_chk
  CHECK (btrim(name) <> '' AND name !~ E'[\\x00-\\x1F\\x7F]');

ALTER TABLE public.session_participants
  DROP CONSTRAINT IF EXISTS session_participants_display_name_clean_chk;
ALTER TABLE public.session_participants
  ADD CONSTRAINT session_participants_display_name_clean_chk
  CHECK (btrim(display_name) <> '' AND display_name !~ E'[\\x00-\\x1F\\x7F]');

ALTER TABLE public.user_profiles
  DROP CONSTRAINT IF EXISTS user_profiles_display_name_clean_chk;
ALTER TABLE public.user_profiles
  ADD CONSTRAINT user_profiles_display_name_clean_chk
  CHECK (btrim(display_name) <> '' AND display_name !~ E'[\\x00-\\x1F\\x7F]');

ALTER TABLE public.participant_settlements
  DROP CONSTRAINT IF EXISTS participant_settlements_amount_cap_chk;
ALTER TABLE public.participant_settlements
  ADD CONSTRAINT participant_settlements_amount_cap_chk
  CHECK (final_amount_paise IS NOT NULL AND final_amount_paise BETWEEN 0 AND 10000000);

ALTER TABLE public.session_invites
  DROP CONSTRAINT IF EXISTS session_invites_use_within_max_chk;
ALTER TABLE public.session_invites
  ADD CONSTRAINT session_invites_use_within_max_chk
  CHECK (max_uses IS NULL OR use_count <= max_uses);

ALTER TABLE public.event_invites
  DROP CONSTRAINT IF EXISTS event_invites_use_within_max_chk;
ALTER TABLE public.event_invites
  ADD CONSTRAINT event_invites_use_within_max_chk
  CHECK (max_uses IS NULL OR use_count <= max_uses);

-- ----------------------------------------------------------------------------
-- 4. Append-Only Audit Log Guard (Section 8.8)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_guard_audit_log_append_only()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
  RAISE EXCEPTION 'audit_log_immutable' USING ERRCODE = 'P0019';
END;
$$;

ALTER FUNCTION public.trg_guard_audit_log_append_only() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_audit_log_append_only() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_audit_log_append_only() IS
  'Enforces strict append-only semantics on public.audit_log by blocking UPDATE and DELETE.';

DROP TRIGGER IF EXISTS audit_log_append_only_trg ON public.audit_log;
CREATE TRIGGER audit_log_append_only_trg
  BEFORE UPDATE OR DELETE ON public.audit_log
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_audit_log_append_only();

-- ----------------------------------------------------------------------------
-- 5. Strengthen participant_settlements Guard Trigger (Sections 3.6 & 8.7)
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
    -- MONEY: Finalized liabilities and ownership keys are immutable on UPDATE.
    -- Note: pay_status paid -> unpaid remains allowed solely so subscription
    -- override_cycle_payer can rotate the pre-paid host row before payment begins.
    IF NEW.final_amount_paise IS DISTINCT FROM OLD.final_amount_paise
       OR NEW.session_id IS DISTINCT FROM OLD.session_id
       OR NEW.participant_id IS DISTINCT FROM OLD.participant_id THEN
      RAISE EXCEPTION 'final_amount_immutable' USING ERRCODE = 'P0013';
    END IF;
  END IF;

  IF NEW.pay_status = 'pending'
     AND NEW.pay_preference NOT IN ('pay_to_host', 'pay_restaurant') THEN
    RAISE EXCEPTION 'invalid_settlement_state' USING ERRCODE = 'P0013';
  END IF;

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_participant_settlement() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_participant_settlement() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_participant_settlement() IS
  'Guards participant_settlements writes: enforces parent status, immutable final_amount_paise/keys on UPDATE, and valid pending preference.';

-- ----------------------------------------------------------------------------
-- 6. Guard Triggers on event_settlements & session_transfers (Section 8.7)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_guard_event_settlement()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_status public.event_status;
BEGIN
  -- Global lock order: events -> event_settlements (Section 8.7)
  SELECT e.status INTO v_status
    FROM public.events e
    WHERE e.id = NEW.event_id
    FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'event_settlement_event_not_found' USING ERRCODE = 'P0016';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF v_status NOT IN ('open', 'settling') THEN
      RAISE EXCEPTION 'event_settlement_event_not_open' USING ERRCODE = 'P0016';
    END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    IF v_status <> 'settling' THEN
      RAISE EXCEPTION 'event_settlement_event_not_settling' USING ERRCODE = 'P0016';
    END IF;
    -- MONEY: Event transfer parties and amounts are immutable once created.
    IF NEW.event_id IS DISTINCT FROM OLD.event_id
       OR NEW.from_member_id IS DISTINCT FROM OLD.from_member_id
       OR NEW.to_member_id IS DISTINCT FROM OLD.to_member_id
       OR NEW.amount_paise IS DISTINCT FROM OLD.amount_paise THEN
      RAISE EXCEPTION 'event_settlement_amount_immutable' USING ERRCODE = 'P0016';
    END IF;
    IF OLD.pay_status = 'paid' AND NEW.pay_status <> 'paid' THEN
      RAISE EXCEPTION 'event_settlement_already_paid' USING ERRCODE = 'P0016';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_event_settlement() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_event_settlement() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_event_settlement() IS
  'Guards event_settlements writes: enforces event status under FOR SHARE lock, immutable parties/amounts, and prevents paid -> unpaid regression.';

DROP TRIGGER IF EXISTS event_settlements_guard_trg ON public.event_settlements;
CREATE TRIGGER event_settlements_guard_trg
  BEFORE INSERT OR UPDATE ON public.event_settlements
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_event_settlement();

CREATE OR REPLACE FUNCTION public.trg_guard_session_transfer()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_status public.session_status;
BEGIN
  -- Global lock order: sessions -> session_transfers (Section 8.7)
  SELECT s.status INTO v_status
    FROM public.sessions s
    WHERE s.id = NEW.session_id
    FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'session_transfer_session_not_found' USING ERRCODE = 'P0013';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF v_status NOT IN ('draft', 'reviewing', 'finalized') THEN
      RAISE EXCEPTION 'session_transfer_invalid_status' USING ERRCODE = 'P0013';
    END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    IF v_status <> 'finalized' THEN
      RAISE EXCEPTION 'session_transfer_session_not_finalized' USING ERRCODE = 'P0013';
    END IF;
    -- MONEY: Transfer parties and amounts are immutable once created.
    IF NEW.session_id IS DISTINCT FROM OLD.session_id
       OR NEW.from_participant_id IS DISTINCT FROM OLD.from_participant_id
       OR NEW.to_participant_id IS DISTINCT FROM OLD.to_participant_id
       OR NEW.amount_paise IS DISTINCT FROM OLD.amount_paise THEN
      RAISE EXCEPTION 'session_transfer_amount_immutable' USING ERRCODE = 'P0013';
    END IF;
    IF OLD.pay_status = 'paid' AND NEW.pay_status <> 'paid' THEN
      RAISE EXCEPTION 'session_transfer_already_paid' USING ERRCODE = 'P0013';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_session_transfer() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_session_transfer() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_session_transfer() IS
  'Guards session_transfers writes: enforces session status under FOR SHARE lock, immutable parties/amounts, and prevents paid -> unpaid regression.';

DROP TRIGGER IF EXISTS session_transfers_guard_trg ON public.session_transfers;
CREATE TRIGGER session_transfers_guard_trg
  BEFORE INSERT OR UPDATE ON public.session_transfers
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_session_transfer();

-- ----------------------------------------------------------------------------
-- 7. created_at Immutability Triggers (Section 8.3.5)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_guard_created_at_immutable()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
  IF NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'created_at_immutable' USING ERRCODE = 'P0019';
  END IF;
  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_created_at_immutable() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_created_at_immutable() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_created_at_immutable() IS
  'Prevents modifying created_at timestamps on UPDATE across core application tables.';

DROP TRIGGER IF EXISTS sessions_created_at_immutable_trg ON public.sessions;
CREATE TRIGGER sessions_created_at_immutable_trg
  BEFORE UPDATE ON public.sessions
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_created_at_immutable();

DROP TRIGGER IF EXISTS user_profiles_created_at_immutable_trg ON public.user_profiles;
CREATE TRIGGER user_profiles_created_at_immutable_trg
  BEFORE UPDATE ON public.user_profiles
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_created_at_immutable();

DROP TRIGGER IF EXISTS user_payout_profiles_created_at_immutable_trg ON public.user_payout_profiles;
CREATE TRIGGER user_payout_profiles_created_at_immutable_trg
  BEFORE UPDATE ON public.user_payout_profiles
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_created_at_immutable();

DROP TRIGGER IF EXISTS events_created_at_immutable_trg ON public.events;
CREATE TRIGGER events_created_at_immutable_trg
  BEFORE UPDATE ON public.events
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_created_at_immutable();

DROP TRIGGER IF EXISTS recurring_templates_created_at_immutable_trg ON public.recurring_templates;
CREATE TRIGGER recurring_templates_created_at_immutable_trg
  BEFORE UPDATE ON public.recurring_templates
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_created_at_immutable();

DROP TRIGGER IF EXISTS event_settlements_created_at_immutable_trg ON public.event_settlements;
CREATE TRIGGER event_settlements_created_at_immutable_trg
  BEFORE UPDATE ON public.event_settlements
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_created_at_immutable();

DROP TRIGGER IF EXISTS session_transfers_created_at_immutable_trg ON public.session_transfers;
CREATE TRIGGER session_transfers_created_at_immutable_trg
  BEFORE UPDATE ON public.session_transfers
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_created_at_immutable();

-- ----------------------------------------------------------------------------
-- 8. Non-Recursive SECURITY DEFINER Helper for RLS Policies (Section 8.3.4)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_participant_owner(p_session_id uuid, p_participant_id uuid)
RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.session_participants sp
    WHERE sp.session_id = p_session_id
      AND sp.id = p_participant_id
      AND sp.user_id = (select auth.uid())
  );
$$;

ALTER FUNCTION public.is_participant_owner(uuid, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.is_participant_owner(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_participant_owner(uuid, uuid) TO authenticated;
COMMENT ON FUNCTION public.is_participant_owner(uuid, uuid) IS
  'Returns true when auth.uid() owns the given participant row inside the specified session (non-recursive RLS helper).';

DROP POLICY IF EXISTS participant_settlements_select ON public.participant_settlements;
CREATE POLICY participant_settlements_select ON public.participant_settlements
  FOR SELECT TO authenticated
  USING (
    public.is_participant_owner(session_id, participant_id)
    OR public.is_session_host(session_id)
  );

DROP POLICY IF EXISTS subscription_nudges_select_recipient_or_host ON public.subscription_nudges;
CREATE POLICY subscription_nudges_select_recipient_or_host ON public.subscription_nudges
  FOR SELECT TO authenticated
  USING (
    public.is_participant_owner(session_id, participant_id)
    OR public.is_session_host(session_id)
  );

-- ----------------------------------------------------------------------------
-- 9. Defense-in-Depth Timeouts on spliqo_api Role (Section 8.7)
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spliqo_api') THEN
    ALTER ROLE spliqo_api SET statement_timeout = '15s';
    ALTER ROLE spliqo_api SET lock_timeout = '5s';
    ALTER ROLE spliqo_api SET idle_in_transaction_session_timeout = '30s';
  END IF;
END;
$$;

-- ----------------------------------------------------------------------------
-- 10. Index Hygiene (Section 16.1.2)
-- ----------------------------------------------------------------------------
DROP INDEX IF EXISTS public.session_invites_hash_idx;
DROP INDEX IF EXISTS public.recurring_template_invites_hash_idx;
DROP INDEX IF EXISTS public.session_payers_session_idx;

CREATE INDEX IF NOT EXISTS sessions_expires_at_open_idx
  ON public.sessions (expires_at)
  WHERE status IN ('draft', 'active', 'reviewing');

CREATE INDEX IF NOT EXISTS audit_log_created_at_idx
  ON public.audit_log (created_at DESC);
