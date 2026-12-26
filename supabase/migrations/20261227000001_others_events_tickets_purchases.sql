-- ============================================================================
-- Migration: 20261227000001_others_events_tickets_purchases.sql
-- Spliqo Engineering Standards: Sections 2.3, 3.3, 4.1, 8.1-8.8, 12.1 & 23.5
--
-- Phase 4: "Others" Category ("Events, Tickets, Purchases, etc")
-- 1. Enum: public.event_status ('open', 'settling', 'settled', 'cancelled').
-- 2. Table public.events (Multi-Expense Event containers; Backend-write; RLS
--    SELECT for active event members and organizer).
-- 3. Table public.event_members (Backend-write; column-level SELECT excluding
--    phone_number_bidx; soft-deactivated via is_active).
-- 4. Table public.event_invites (Backend-only; ZERO grants to anon/authenticated).
-- 5. Table public.event_settlements (Backend-write; RLS SELECT for organizer,
--    debtor, or payee).
-- 6. Table public.session_payers (Split Payment at Checkout; Backend-write;
--    RLS SELECT for session members).
-- 7. Table public.session_transfers (Standalone multi-payer transfers;
--    Backend-write; RLS SELECT for host, debtor, or payee).
-- 8. Extend public.sessions (category 'other_purchase', 'other_ticket',
--    nullable event_id FK, event-not-subscription check) and public.bill_items
--    (item_kind 'casual_share', 'event_ticket', 'addon').
-- 9. Update guard triggers: trg_guard_bill_item_category(),
--    trg_guard_session_status_transition(), and add
--    trg_guard_event_status_transition(), trg_guard_event_session_link().
-- 10. Helpers: is_event_member(uuid), is_event_organizer(uuid).
-- 11. Least-privilege grants & per-command policies for spliqo_api.
-- 12. Idempotently add Realtime invalidation tables to supabase_realtime.
--
-- Compensating rollback plan:
--   - Remove tables from supabase_realtime publication.
--   - DROP TRIGGER IF EXISTS trg_sessions_guard_event_link ON public.sessions;
--   - DROP FUNCTION IF EXISTS public.trg_guard_event_session_link();
--   - DROP TABLE IF EXISTS public.session_transfers;
--   - DROP TABLE IF EXISTS public.session_payers;
--   - DROP TABLE IF EXISTS public.event_settlements;
--   - DROP TABLE IF EXISTS public.event_invites;
--   - DROP TABLE IF EXISTS public.event_members;
--   - Restore trg_guard_session_status_transition() and
--     trg_guard_bill_item_category() from 20261226000001.
--   - ALTER TABLE public.sessions
--       DROP CONSTRAINT IF EXISTS sessions_event_not_subscription_chk,
--       DROP COLUMN IF EXISTS event_id;
--   - Restore sessions_category_chk and bill_items_item_kind_chk from 20261226000001.
--   - DROP FUNCTION IF EXISTS public.is_event_organizer(uuid);
--   - DROP FUNCTION IF EXISTS public.is_event_member(uuid);
--   - DROP TABLE IF EXISTS public.events;
--   - DROP TYPE IF EXISTS public.event_status;
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Enum: public.event_status
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_type
    WHERE typname = 'event_status'
      AND typnamespace = 'public'::regnamespace
  ) THEN
    CREATE TYPE public.event_status AS ENUM ('open', 'settling', 'settled', 'cancelled');
  END IF;
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Table: public.events
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.events (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title          text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 80),
  icon_key       text NOT NULL DEFAULT 'event' CHECK (
                   icon_key IN (
                     'trip', 'birthday', 'fest', 'outing', 'party', 'office', 'event'
                   )
                 ),
  created_by     uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  status         public.event_status NOT NULL DEFAULT 'open',
  simplify_debts boolean NOT NULL DEFAULT true,
  settled_at     timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.events IS
  'Finite-lifetime container grouping multiple sessions (Food, Travel, Tickets, Casual Purchases) for consolidated batch settlement.';

ALTER TABLE public.events OWNER TO postgres;
ALTER TABLE public.events ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.events TO authenticated;

CREATE INDEX IF NOT EXISTS events_created_by_status_idx
  ON public.events (created_by, status);
CREATE INDEX IF NOT EXISTS events_status_updated_idx
  ON public.events (status, updated_at DESC);

DROP TRIGGER IF EXISTS trg_events_updated_at ON public.events;
CREATE TRIGGER trg_events_updated_at
  BEFORE UPDATE ON public.events
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- ----------------------------------------------------------------------------
-- 3. Table: public.event_members
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.event_members (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id          uuid NOT NULL REFERENCES public.events(id) ON DELETE CASCADE,
  user_id           uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  role              public.participant_role NOT NULL DEFAULT 'participant',
  display_name      text NOT NULL CHECK (char_length(display_name) BETWEEN 1 AND 40),
  -- SECURITY: Blind index only; plaintext phone numbers are never stored (STANDARDS.md §12).
  phone_number_bidx text,
  is_active         boolean NOT NULL DEFAULT true,
  joined_at         timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (event_id, id),
  CONSTRAINT event_members_host_requires_user_chk
    CHECK (role <> 'host' OR user_id IS NOT NULL)
);

COMMENT ON TABLE public.event_members IS
  'Members participating in a multi-expense event container. Soft-deactivated via is_active so ledgers remain consistent.';

ALTER TABLE public.event_members OWNER TO postgres;
ALTER TABLE public.event_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.event_members FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.event_members FROM PUBLIC, anon, authenticated;
-- SECURITY: Column-level SELECT excludes Backend-only phone_number_bidx.
GRANT SELECT (
  id, event_id, user_id, role, display_name, is_active, joined_at, updated_at
) ON public.event_members TO authenticated;

CREATE UNIQUE INDEX IF NOT EXISTS event_members_one_active_host_key
  ON public.event_members (event_id)
  WHERE role = 'host' AND is_active = true;
CREATE UNIQUE INDEX IF NOT EXISTS event_members_event_user_active_uq
  ON public.event_members (event_id, user_id)
  WHERE user_id IS NOT NULL AND is_active = true;
CREATE UNIQUE INDEX IF NOT EXISTS event_members_event_phone_active_uq
  ON public.event_members (event_id, phone_number_bidx)
  WHERE user_id IS NULL AND phone_number_bidx IS NOT NULL AND is_active = true;

CREATE INDEX IF NOT EXISTS event_members_event_active_idx
  ON public.event_members (event_id, is_active);
CREATE INDEX IF NOT EXISTS event_members_user_idx
  ON public.event_members (user_id)
  WHERE user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS event_members_phone_bidx_idx
  ON public.event_members (phone_number_bidx)
  WHERE user_id IS NULL AND phone_number_bidx IS NOT NULL;

DROP TRIGGER IF EXISTS trg_event_members_updated_at ON public.event_members;
CREATE TRIGGER trg_event_members_updated_at
  BEFORE UPDATE ON public.event_members
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- ----------------------------------------------------------------------------
-- 4. Table: public.event_invites (Backend-only; zero client grants)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.event_invites (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id   uuid NOT NULL REFERENCES public.events(id) ON DELETE CASCADE,
  created_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  -- SECURITY: Only SHA-256 hash of 256-bit cryptographic invite token is persisted.
  token_hash text NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  max_uses   integer CHECK (max_uses IS NULL OR max_uses >= 1),
  use_count  integer NOT NULL DEFAULT 0 CHECK (use_count >= 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.event_invites IS
  'Backend-only hashed invite tokens for joining a multi-expense event container.';

ALTER TABLE public.event_invites OWNER TO postgres;
ALTER TABLE public.event_invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.event_invites FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.event_invites FROM PUBLIC, anon, authenticated;

CREATE INDEX IF NOT EXISTS event_invites_event_idx
  ON public.event_invites (event_id);

-- ----------------------------------------------------------------------------
-- 5. Table: public.event_settlements (Simplified or pairwise event transfers)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.event_settlements (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id          uuid NOT NULL REFERENCES public.events(id) ON DELETE CASCADE,
  from_member_id    uuid NOT NULL,
  to_member_id      uuid NOT NULL,
  from_user_id      uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  to_user_id        uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  from_name         text NOT NULL CHECK (char_length(from_name) BETWEEN 1 AND 40),
  to_name           text NOT NULL CHECK (char_length(to_name) BETWEEN 1 AND 40),
  -- MONEY: Integer paise only; max event total is 500,000,000 paise (Rs 50,00,000).
  amount_paise      bigint NOT NULL CHECK (amount_paise BETWEEN 1 AND 500000000),
  pay_status        public.pay_status NOT NULL DEFAULT 'unpaid',
  marked_pending_at timestamptz,
  confirmed_at      timestamptz,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT event_settlements_distinct_members_chk
    CHECK (from_member_id <> to_member_id),
  FOREIGN KEY (event_id, from_member_id)
    REFERENCES public.event_members (event_id, id) ON DELETE CASCADE,
  FOREIGN KEY (event_id, to_member_id)
    REFERENCES public.event_members (event_id, id) ON DELETE CASCADE
);

COMMENT ON TABLE public.event_settlements IS
  'Finalized simplified or pairwise transfers generated when an event transitions from open to settling.';

ALTER TABLE public.event_settlements OWNER TO postgres;
ALTER TABLE public.event_settlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.event_settlements FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.event_settlements FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.event_settlements TO authenticated;

CREATE INDEX IF NOT EXISTS event_settlements_event_status_idx
  ON public.event_settlements (event_id, pay_status);
CREATE INDEX IF NOT EXISTS event_settlements_from_user_idx
  ON public.event_settlements (from_user_id)
  WHERE from_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS event_settlements_to_user_idx
  ON public.event_settlements (to_user_id)
  WHERE to_user_id IS NOT NULL;

DROP TRIGGER IF EXISTS trg_event_settlements_updated_at ON public.event_settlements;
CREATE TRIGGER trg_event_settlements_updated_at
  BEFORE UPDATE ON public.event_settlements
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- ----------------------------------------------------------------------------
-- 6. Table: public.session_payers (Split Payment at Checkout)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.session_payers (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id     uuid NOT NULL REFERENCES public.sessions(id) ON DELETE CASCADE,
  participant_id uuid NOT NULL,
  -- MONEY: Integer paise paid upfront at checkout; sum validated against sessions.total_paise.
  paid_paise     bigint NOT NULL CHECK (paid_paise BETWEEN 0 AND 10000000),
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (session_id, participant_id),
  FOREIGN KEY (session_id, participant_id)
    REFERENCES public.session_participants (session_id, id) ON DELETE CASCADE
);

COMMENT ON TABLE public.session_payers IS
  'Tracks who paid upfront (and how much in integer paise) when multiple participants split payment at checkout.';

ALTER TABLE public.session_payers OWNER TO postgres;
ALTER TABLE public.session_payers ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.session_payers FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.session_payers FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.session_payers TO authenticated;

CREATE INDEX IF NOT EXISTS session_payers_session_idx
  ON public.session_payers (session_id);
CREATE INDEX IF NOT EXISTS session_payers_participant_idx
  ON public.session_payers (participant_id);

DROP TRIGGER IF EXISTS trg_session_payers_updated_at ON public.session_payers;
CREATE TRIGGER trg_session_payers_updated_at
  BEFORE UPDATE ON public.session_payers
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- ----------------------------------------------------------------------------
-- 7. Table: public.session_transfers (Standalone multi-payer settlements)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.session_transfers (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id          uuid NOT NULL REFERENCES public.sessions(id) ON DELETE CASCADE,
  from_participant_id uuid NOT NULL,
  to_participant_id   uuid NOT NULL,
  from_user_id        uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  to_user_id          uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  from_name           text NOT NULL CHECK (char_length(from_name) BETWEEN 1 AND 40),
  to_name             text NOT NULL CHECK (char_length(to_name) BETWEEN 1 AND 40),
  amount_paise        bigint NOT NULL CHECK (amount_paise BETWEEN 1 AND 10000000),
  pay_status          public.pay_status NOT NULL DEFAULT 'unpaid',
  marked_pending_at   timestamptz,
  confirmed_at        timestamptz,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT session_transfers_distinct_participants_chk
    CHECK (from_participant_id <> to_participant_id),
  FOREIGN KEY (session_id, from_participant_id)
    REFERENCES public.session_participants (session_id, id) ON DELETE CASCADE,
  FOREIGN KEY (session_id, to_participant_id)
    REFERENCES public.session_participants (session_id, id) ON DELETE CASCADE
);

COMMENT ON TABLE public.session_transfers IS
  'Simplified transfers generated for standalone sessions with multiple payers or a non-host sole payer.';

ALTER TABLE public.session_transfers OWNER TO postgres;
ALTER TABLE public.session_transfers ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.session_transfers FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.session_transfers FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.session_transfers TO authenticated;

CREATE INDEX IF NOT EXISTS session_transfers_session_status_idx
  ON public.session_transfers (session_id, pay_status);
CREATE INDEX IF NOT EXISTS session_transfers_from_user_idx
  ON public.session_transfers (from_user_id)
  WHERE from_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS session_transfers_to_user_idx
  ON public.session_transfers (to_user_id)
  WHERE to_user_id IS NOT NULL;

DROP TRIGGER IF EXISTS trg_session_transfers_updated_at ON public.session_transfers;
CREATE TRIGGER trg_session_transfers_updated_at
  BEFORE UPDATE ON public.session_transfers
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- ----------------------------------------------------------------------------
-- 8. Extend public.sessions & public.bill_items
-- ----------------------------------------------------------------------------
ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_category_chk;
ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_category_chk
  CHECK (
    category IN (
      'food',
      'travel_transit',
      'travel_ride',
      'subscription',
      'other_purchase',
      'other_ticket'
    )
  );

ALTER TABLE public.sessions
  ADD COLUMN IF NOT EXISTS event_id uuid REFERENCES public.events(id) ON DELETE SET NULL;

ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_event_not_subscription_chk;
ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_event_not_subscription_chk
  CHECK (NOT (event_id IS NOT NULL AND category = 'subscription'));

CREATE INDEX IF NOT EXISTS sessions_event_id_idx
  ON public.sessions (event_id, created_at DESC)
  WHERE event_id IS NOT NULL;

GRANT SELECT (event_id) ON public.sessions TO authenticated;

COMMENT ON COLUMN public.sessions.event_id IS
  'Optional link to public.events for batch settlement. When set, per-session UPI prompts are suppressed.';

ALTER TABLE public.bill_items
  DROP CONSTRAINT IF EXISTS bill_items_item_kind_chk;
ALTER TABLE public.bill_items
  ADD CONSTRAINT bill_items_item_kind_chk
  CHECK (
    item_kind IN (
      'standard',
      'ticket',
      'shared_fee',
      'leg',
      'subscription_cycle',
      'casual_share',
      'event_ticket',
      'addon'
    )
  );

-- ----------------------------------------------------------------------------
-- 9. Guard Triggers
-- ----------------------------------------------------------------------------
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

  IF v_category = 'subscription' AND NEW.item_kind <> 'subscription_cycle' THEN
    RAISE EXCEPTION 'invalid_item_kind_for_category' USING ERRCODE = 'P0011';
  END IF;

  IF v_category = 'other_purchase' AND NEW.item_kind NOT IN ('standard', 'casual_share') THEN
    RAISE EXCEPTION 'invalid_item_kind_for_category' USING ERRCODE = 'P0011';
  END IF;

  IF v_category = 'other_ticket' AND NEW.item_kind NOT IN ('event_ticket', 'addon', 'shared_fee') THEN
    RAISE EXCEPTION 'invalid_item_kind_for_category' USING ERRCODE = 'P0011';
  END IF;

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_bill_item_category() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_bill_item_category() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_bill_item_category() IS
  'Enforces strict DB isolation of bill_items.item_kind per session category including other_purchase and other_ticket.';

CREATE OR REPLACE FUNCTION public.trg_guard_session_status_transition()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_unpaid_count   integer;
  v_transfer_count integer;
  v_event_status   public.event_status;
BEGIN
  IF OLD.status = NEW.status THEN
    RETURN NEW;
  END IF;

  IF OLD.status = 'draft' AND NEW.status IN ('active', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'draft'
    AND NEW.status = 'finalized'
    AND NEW.category IN ('subscription', 'other_purchase') THEN
    -- MONEY: Variable subscription or quick split requires a positive integer total.
    IF NEW.total_paise NOT BETWEEN 1 AND 10000000 THEN
      RAISE EXCEPTION 'invalid_session_amount' USING ERRCODE = 'P0014';
    END IF;
    RETURN NEW;
  ELSIF OLD.status = 'active' AND NEW.status IN ('reviewing', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'reviewing' AND NEW.status IN ('active', 'finalized', 'cancelled') THEN
    RETURN NEW;
  ELSIF OLD.status = 'finalized' AND NEW.status = 'reviewing' THEN
    IF NEW.event_id IS NOT NULL THEN
      SELECT e.status INTO v_event_status
        FROM public.events e
        WHERE e.id = NEW.event_id;
      IF v_event_status IS DISTINCT FROM 'open' THEN
        RAISE EXCEPTION 'cannot_reopen_event_not_open' USING ERRCODE = 'P0015';
      END IF;
    END IF;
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
    SELECT count(*) INTO v_transfer_count
      FROM public.session_transfers st
      WHERE st.session_id = NEW.id
        AND st.pay_status <> 'unpaid';
    IF v_transfer_count > 0 THEN
      RAISE EXCEPTION 'cannot_reopen_transfers_in_progress' USING ERRCODE = 'P0002';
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
  'Enforces legal session status transitions, including draft -> finalized for subscription and other_purchase, and event/transfer reopen guards.';

CREATE OR REPLACE FUNCTION public.trg_guard_event_status_transition()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_non_unpaid_count integer;
BEGIN
  IF OLD.status = NEW.status THEN
    RETURN NEW;
  END IF;

  IF OLD.status = 'open' AND NEW.status IN ('settling', 'cancelled', 'settled') THEN
    -- 'open' -> 'settled' is allowed only when zero transfers are needed (checked in Backend).
    RETURN NEW;
  ELSIF OLD.status = 'settling' AND NEW.status = 'settled' THEN
    RETURN NEW;
  ELSIF OLD.status = 'settling' AND NEW.status = 'open' THEN
    SELECT count(*) INTO v_non_unpaid_count
      FROM public.event_settlements es
      WHERE es.event_id = NEW.id
        AND es.pay_status <> 'unpaid';
    IF v_non_unpaid_count > 0 THEN
      RAISE EXCEPTION 'cannot_reopen_event_settlement_in_progress' USING ERRCODE = 'P0016';
    END IF;
    RETURN NEW;
  ELSE
    RAISE EXCEPTION 'illegal_event_status_transition: % to %', OLD.status, NEW.status
      USING ERRCODE = 'P0017';
  END IF;
END;
$$;

ALTER FUNCTION public.trg_guard_event_status_transition() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_event_status_transition() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_event_status_transition() IS
  'Enforces legal event status transitions: open -> (settling, cancelled, settled), settling -> (settled, open if all unpaid).';

DROP TRIGGER IF EXISTS trg_events_guard_status ON public.events;
CREATE TRIGGER trg_events_guard_status
  BEFORE UPDATE OF status ON public.events
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_event_status_transition();

CREATE OR REPLACE FUNCTION public.trg_guard_event_session_link()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_status public.event_status;
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.event_id IS NOT DISTINCT FROM NEW.event_id THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' AND OLD.event_id IS NOT NULL THEN
    SELECT e.status INTO v_status
      FROM public.events e
      WHERE e.id = OLD.event_id;
    IF v_status IS DISTINCT FROM 'open' THEN
      RAISE EXCEPTION 'cannot_modify_closed_event_session' USING ERRCODE = 'P0018';
    END IF;
  END IF;

  IF NEW.event_id IS NOT NULL THEN
    SELECT e.status INTO v_status
      FROM public.events e
      WHERE e.id = NEW.event_id;
    IF NOT FOUND OR v_status <> 'open' THEN
      RAISE EXCEPTION 'event_not_open' USING ERRCODE = 'P0018';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_event_session_link() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_event_session_link() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_event_session_link() IS
  'Ensures sessions can only be attached to or detached from events in open status.';

DROP TRIGGER IF EXISTS trg_sessions_guard_event_link ON public.sessions;
CREATE TRIGGER trg_sessions_guard_event_link
  BEFORE INSERT OR UPDATE OF event_id ON public.sessions
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_event_session_link();

-- ----------------------------------------------------------------------------
-- 10. Helpers & Per-Command RLS Policies (TO authenticated)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_event_organizer(p_event_id uuid)
RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.events e
    WHERE e.id = p_event_id
      AND e.created_by = (select auth.uid())
  );
$$;

ALTER FUNCTION public.is_event_organizer(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.is_event_organizer(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_event_organizer(uuid) TO authenticated;
COMMENT ON FUNCTION public.is_event_organizer(uuid) IS
  'Returns true when auth.uid() is the organizer (created_by) of the given event.';

CREATE OR REPLACE FUNCTION public.is_event_member(p_event_id uuid)
RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.events e
    WHERE e.id = p_event_id
      AND e.created_by = (select auth.uid())
  ) OR EXISTS (
    SELECT 1
    FROM public.event_members em
    WHERE em.event_id = p_event_id
      AND em.user_id = (select auth.uid())
      AND em.is_active = true
  );
$$;

ALTER FUNCTION public.is_event_member(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.is_event_member(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_event_member(uuid) TO authenticated;
COMMENT ON FUNCTION public.is_event_member(uuid) IS
  'Returns true when auth.uid() is the organizer or an active member of the event.';

DROP POLICY IF EXISTS events_select_member ON public.events;
CREATE POLICY events_select_member ON public.events
  FOR SELECT TO authenticated
  USING ( public.is_event_member(id) );

DROP POLICY IF EXISTS event_members_select_member ON public.event_members;
CREATE POLICY event_members_select_member ON public.event_members
  FOR SELECT TO authenticated
  USING ( public.is_event_member(event_id) );

DROP POLICY IF EXISTS event_settlements_select_involved_or_organizer ON public.event_settlements;
CREATE POLICY event_settlements_select_involved_or_organizer ON public.event_settlements
  FOR SELECT TO authenticated
  USING (
    public.is_event_organizer(event_id)
    OR from_user_id = (select auth.uid())
    OR to_user_id = (select auth.uid())
  );

DROP POLICY IF EXISTS session_payers_select_member ON public.session_payers;
CREATE POLICY session_payers_select_member ON public.session_payers
  FOR SELECT TO authenticated
  USING ( public.is_session_member(session_id) );

DROP POLICY IF EXISTS session_transfers_select_involved_or_host ON public.session_transfers;
CREATE POLICY session_transfers_select_involved_or_host ON public.session_transfers
  FOR SELECT TO authenticated
  USING (
    public.is_session_host(session_id)
    OR from_user_id = (select auth.uid())
    OR to_user_id = (select auth.uid())
  );

-- ----------------------------------------------------------------------------
-- 11. Least-privilege grants & per-command RLS policies for spliqo_api
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  v_table text;
  v_tables text[] := ARRAY[
    'events',
    'event_members',
    'event_invites',
    'event_settlements',
    'session_payers',
    'session_transfers'
  ];
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spliqo_api') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
      public.events,
      public.event_members,
      public.event_invites,
      public.event_settlements,
      public.session_payers,
      public.session_transfers
    TO spliqo_api;

    FOREACH v_table IN ARRAY v_tables LOOP
      EXECUTE format('DROP POLICY IF EXISTS spliqo_api_%I_select ON public.%I', v_table, v_table);
      EXECUTE format(
        'CREATE POLICY spliqo_api_%I_select ON public.%I FOR SELECT TO spliqo_api USING (true)',
        v_table, v_table
      );

      EXECUTE format('DROP POLICY IF EXISTS spliqo_api_%I_insert ON public.%I', v_table, v_table);
      EXECUTE format(
        'CREATE POLICY spliqo_api_%I_insert ON public.%I FOR INSERT TO spliqo_api WITH CHECK (true)',
        v_table, v_table
      );

      EXECUTE format('DROP POLICY IF EXISTS spliqo_api_%I_update ON public.%I', v_table, v_table);
      EXECUTE format(
        'CREATE POLICY spliqo_api_%I_update ON public.%I FOR UPDATE TO spliqo_api USING (true) WITH CHECK (true)',
        v_table, v_table
      );

      EXECUTE format('DROP POLICY IF EXISTS spliqo_api_%I_delete ON public.%I', v_table, v_table);
      EXECUTE format(
        'CREATE POLICY spliqo_api_%I_delete ON public.%I FOR DELETE TO spliqo_api USING (true)',
        v_table, v_table
      );
    END LOOP;
  END IF;
END;
$$;

-- ----------------------------------------------------------------------------
-- 12. Realtime publication (invalidation hints only; RLS filters subscribers)
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  v_rt_table text;
  v_rt_tables text[] := ARRAY[
    'events',
    'event_members',
    'event_settlements',
    'session_payers',
    'session_transfers'
  ];
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH v_rt_table IN ARRAY v_rt_tables LOOP
      IF NOT EXISTS (
        SELECT 1
        FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = v_rt_table
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', v_rt_table);
      END IF;
    END LOOP;
  END IF;
END;
$$;
