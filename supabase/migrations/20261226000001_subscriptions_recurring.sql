-- ============================================================================
-- Migration: 20261226000001_subscriptions_recurring.sql
-- Spliqo Engineering Standards: Sections 2.3, 3.3, 4.1, 8.1-8.8, 12.1 & 23.5
--
-- Phase 3: Subscriptions (Fixed & Variable Recurring) — Template -> Spawned
-- Session pattern:
-- 1. Enums: amount_mode, cadence_type, split_rule, subscription_nudge_kind.
-- 2. Table public.recurring_templates (Backend-write; RLS SELECT for host and
--    active members).
-- 3. Table public.recurring_template_payout_methods (Backend-only FLE store;
--    ZERO grants to anon/authenticated).
-- 4. Table public.recurring_members (Backend-write; column-level SELECT for
--    members excluding phone_number_bidx; soft-deactivated via is_active).
-- 5. Extend public.sessions (category 'subscription', template_id, cycle_key,
--    UNIQUE (template_id, cycle_key), draft zero-amount allowance for variable
--    subscription drafts) and public.bill_items (item_kind 'subscription_cycle').
-- 6. Update trg_guard_bill_item_category() and trg_guard_session_status_transition()
--    for strict subscription isolation and draft -> finalized variable transitions.
-- 7. Table public.subscription_nudges (Backend-write; idempotent automated nudges).
-- 8. Helper public.is_template_member(), per-command RLS policies TO authenticated,
--    and least-privilege grants + per-command policies TO spliqo_api.
--
-- Compensating rollback plan:
--   - DROP TABLE IF EXISTS public.subscription_nudges;
--   - DROP TABLE IF EXISTS public.recurring_members;
--   - DROP TABLE IF EXISTS public.recurring_template_payout_methods;
--   - Restore trg_guard_session_status_transition() from 20261225000002.
--   - Restore trg_guard_bill_item_category() from 20261225000001.
--   - DELETE FROM public.sessions WHERE category = 'subscription';
--   - ALTER TABLE public.sessions
--       DROP CONSTRAINT IF EXISTS sessions_template_cycle_pair_chk,
--       DROP CONSTRAINT IF EXISTS uq_sessions_template_cycle,
--       DROP CONSTRAINT IF EXISTS sessions_subtotal_paise_chk,
--       DROP CONSTRAINT IF EXISTS sessions_total_paise_chk,
--       DROP COLUMN IF EXISTS cycle_key,
--       DROP COLUMN IF EXISTS template_id;
--   - Restore subtotal_paise >= 1, total_paise BETWEEN 1 AND 10000000,
--     sessions_category_chk, and bill_items_item_kind_chk.
--   - DROP FUNCTION IF EXISTS public.is_template_member(uuid);
--   - DROP TABLE IF EXISTS public.recurring_templates;
--   - DROP TYPE IF EXISTS public.subscription_nudge_kind;
--   - DROP TYPE IF EXISTS public.split_rule;
--   - DROP TYPE IF EXISTS public.cadence_type;
--   - DROP TYPE IF EXISTS public.amount_mode;
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Enums
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'amount_mode' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.amount_mode AS ENUM ('fixed', 'variable');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'cadence_type' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.cadence_type AS ENUM ('monthly', 'bimonthly', 'quarterly', 'yearly');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'split_rule' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.split_rule AS ENUM ('equal', 'weight', 'fixed_paise');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'subscription_nudge_kind' AND typnamespace = 'public'::regnamespace) THEN
    CREATE TYPE public.subscription_nudge_kind AS ENUM (
      'cycle_created',
      'variable_bill_due',
      'day_3',
      'day_7',
      'manual_host'
    );
  END IF;
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Table: public.recurring_templates
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.recurring_templates (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  host_id              uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  title                text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 80),
  icon_key             text NOT NULL DEFAULT 'subscription' CHECK (
                         icon_key IN (
                           'streaming', 'music', 'wifi', 'rent',
                           'electricity', 'water', 'gas', 'maid',
                           'cloud', 'gym', 'subscription'
                         )
                       ),
  mode                 public.amount_mode NOT NULL,
  split_rule           public.split_rule NOT NULL DEFAULT 'equal',
  default_amount_paise bigint,
  cadence              public.cadence_type NOT NULL DEFAULT 'monthly',
  billing_day          smallint NOT NULL CHECK (billing_day BETWEEN 1 AND 31),
  next_run_date        date NOT NULL,
  is_active            boolean NOT NULL DEFAULT true,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  -- MONEY: Fixed templates always carry integer paise in range; variable templates carry NULL.
  CONSTRAINT recurring_templates_amount_mode_chk CHECK (
    (mode = 'fixed' AND default_amount_paise BETWEEN 1 AND 10000000)
    OR (mode = 'variable' AND default_amount_paise IS NULL)
  ),
  CONSTRAINT recurring_templates_variable_no_fixed_paise_chk CHECK (
    NOT (mode = 'variable' AND split_rule = 'fixed_paise')
  )
);

COMMENT ON TABLE public.recurring_templates IS
  'Blueprint for Fixed and Variable recurring splits. Spawns standard public.sessions rows per billing cycle.';

ALTER TABLE public.recurring_templates OWNER TO postgres;
ALTER TABLE public.recurring_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.recurring_templates FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.recurring_templates FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.recurring_templates TO authenticated;

CREATE INDEX IF NOT EXISTS recurring_templates_host_idx
  ON public.recurring_templates (host_id, is_active);
CREATE INDEX IF NOT EXISTS recurring_templates_due_idx
  ON public.recurring_templates (is_active, next_run_date)
  WHERE is_active = true;

DROP TRIGGER IF EXISTS trg_recurring_templates_updated_at ON public.recurring_templates;
CREATE TRIGGER trg_recurring_templates_updated_at
  BEFORE UPDATE ON public.recurring_templates
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- ----------------------------------------------------------------------------
-- 3. Table: public.recurring_template_payout_methods (Backend-only FLE store)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.recurring_template_payout_methods (
  template_id     uuid PRIMARY KEY REFERENCES public.recurring_templates(id) ON DELETE CASCADE,
  method_type     text NOT NULL CHECK (method_type IN ('upi_id', 'upi_phone')),
  value_encrypted bytea NOT NULL,
  value_bidx      text NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.recurring_template_payout_methods IS
  'Backend-only FLE-encrypted default payout method for a recurring template. Re-encrypted per cycle on spawn.';

ALTER TABLE public.recurring_template_payout_methods OWNER TO postgres;
ALTER TABLE public.recurring_template_payout_methods ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.recurring_template_payout_methods FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.recurring_template_payout_methods FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_recurring_template_payout_methods_updated_at ON public.recurring_template_payout_methods;
CREATE TRIGGER trg_recurring_template_payout_methods_updated_at
  BEFORE UPDATE ON public.recurring_template_payout_methods
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- ----------------------------------------------------------------------------
-- 4. Table: public.recurring_members (Backend-write; soft-deactivate on churn)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.recurring_members (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  template_id       uuid NOT NULL REFERENCES public.recurring_templates(id) ON DELETE CASCADE,
  user_id           uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  role              public.participant_role NOT NULL DEFAULT 'participant',
  display_name      text NOT NULL CHECK (char_length(display_name) BETWEEN 1 AND 40),
  -- SECURITY: Blind index only; plaintext phone numbers are never stored (STANDARDS.md §12).
  phone_number_bidx text,
  rule              public.split_rule NOT NULL DEFAULT 'equal',
  -- MONEY: Integer-only weight or exact paise (zero floats/NUMERIC).
  share_value       bigint NOT NULL DEFAULT 1,
  is_active         boolean NOT NULL DEFAULT true,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT recurring_members_host_requires_user_chk
    CHECK (role <> 'host' OR user_id IS NOT NULL),
  CONSTRAINT recurring_members_share_value_chk CHECK (
    (rule = 'equal' AND share_value = 1)
    OR (rule = 'weight' AND share_value BETWEEN 1 AND 100000)
    OR (rule = 'fixed_paise' AND share_value BETWEEN 0 AND 10000000)
  )
);

COMMENT ON TABLE public.recurring_members IS
  'Template membership & split rules. Members are soft-deactivated (is_active = false) on churn so history remains intact.';

ALTER TABLE public.recurring_members OWNER TO postgres;
ALTER TABLE public.recurring_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.recurring_members FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.recurring_members FROM PUBLIC, anon, authenticated;
-- SECURITY: Column-level SELECT excludes Backend-only phone_number_bidx.
GRANT SELECT (
  id, template_id, user_id, role, display_name, rule, share_value, is_active, created_at, updated_at
) ON public.recurring_members TO authenticated;

CREATE UNIQUE INDEX IF NOT EXISTS recurring_members_one_active_host_key
  ON public.recurring_members (template_id)
  WHERE role = 'host' AND is_active = true;
CREATE UNIQUE INDEX IF NOT EXISTS recurring_members_template_user_active_uq
  ON public.recurring_members (template_id, user_id)
  WHERE user_id IS NOT NULL AND is_active = true;
CREATE UNIQUE INDEX IF NOT EXISTS recurring_members_template_phone_active_uq
  ON public.recurring_members (template_id, phone_number_bidx)
  WHERE user_id IS NULL AND phone_number_bidx IS NOT NULL AND is_active = true;

CREATE INDEX IF NOT EXISTS recurring_members_template_active_idx
  ON public.recurring_members (template_id, is_active);
CREATE INDEX IF NOT EXISTS recurring_members_user_idx
  ON public.recurring_members (user_id)
  WHERE user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS recurring_members_phone_bidx_idx
  ON public.recurring_members (phone_number_bidx)
  WHERE user_id IS NULL AND phone_number_bidx IS NOT NULL;

DROP TRIGGER IF EXISTS trg_recurring_members_updated_at ON public.recurring_members;
CREATE TRIGGER trg_recurring_members_updated_at
  BEFORE UPDATE ON public.recurring_members
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- ----------------------------------------------------------------------------
-- 5. Extend public.sessions & public.bill_items for spawned subscription cycles
-- ----------------------------------------------------------------------------
ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_category_chk;
ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_category_chk
  CHECK (category IN ('food', 'travel_transit', 'travel_ride', 'subscription'));

-- Safely replace existing inline subtotal_paise / total_paise CHECK constraints
-- so variable subscription drafts may start at 0 until the host enters the bill.
DO $$
DECLARE
  v_conname text;
BEGIN
  FOR v_conname IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_attribute a
      ON a.attrelid = c.conrelid
     AND a.attnum = ANY(c.conkey)
    WHERE c.conrelid = 'public.sessions'::regclass
      AND c.contype = 'c'
      AND array_length(c.conkey, 1) = 1
      AND a.attname IN ('subtotal_paise', 'total_paise')
  LOOP
    EXECUTE format('ALTER TABLE public.sessions DROP CONSTRAINT IF EXISTS %I', v_conname);
  END LOOP;
END;
$$;

ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_subtotal_paise_chk CHECK (
    subtotal_paise >= 1
    OR (category = 'subscription' AND status = 'draft' AND subtotal_paise = 0)
  );

ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_total_paise_chk CHECK (
    total_paise BETWEEN 1 AND 10000000
    OR (category = 'subscription' AND status = 'draft' AND total_paise = 0)
  );

ALTER TABLE public.sessions
  ADD COLUMN IF NOT EXISTS template_id uuid REFERENCES public.recurring_templates(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS cycle_key text;

ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_cycle_key_len_chk;
ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_cycle_key_len_chk
  CHECK (cycle_key IS NULL OR char_length(cycle_key) BETWEEN 4 AND 24);

ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS uq_sessions_template_cycle;
ALTER TABLE public.sessions
  ADD CONSTRAINT uq_sessions_template_cycle UNIQUE (template_id, cycle_key);

ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_template_cycle_pair_chk;
ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_template_cycle_pair_chk CHECK (
    (template_id IS NULL AND cycle_key IS NULL)
    OR (template_id IS NOT NULL AND cycle_key IS NOT NULL AND category = 'subscription')
  );

CREATE INDEX IF NOT EXISTS sessions_template_id_idx
  ON public.sessions (template_id, created_at DESC)
  WHERE template_id IS NOT NULL;

GRANT SELECT (template_id, cycle_key) ON public.sessions TO authenticated;

COMMENT ON COLUMN public.sessions.template_id IS
  'Optional link back to public.recurring_templates for spawned subscription cycles.';
COMMENT ON COLUMN public.sessions.cycle_key IS
  'Unique cycle identifier per template (e.g. 2026-12, 2026-Q4, 2026) enforcing cron idempotency.';

-- Extend bill_items.item_kind for subscription cycles
ALTER TABLE public.bill_items
  DROP CONSTRAINT IF EXISTS bill_items_item_kind_chk;
ALTER TABLE public.bill_items
  ADD CONSTRAINT bill_items_item_kind_chk
  CHECK (item_kind IN ('standard', 'ticket', 'shared_fee', 'leg', 'subscription_cycle'));

-- Update bill item category guard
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

  RETURN NEW;
END;
$$;

ALTER FUNCTION public.trg_guard_bill_item_category() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_bill_item_category() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_bill_item_category() IS
  'Enforces strict DB isolation: food->standard, travel_transit->ticket/shared_fee, travel_ride->leg, subscription->subscription_cycle.';

-- Update session status transition guard to allow subscription draft -> finalized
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
  ELSIF OLD.status = 'draft' AND NEW.status = 'finalized' AND NEW.category = 'subscription' THEN
    -- MONEY: Variable subscription cycle requires a positive integer total before finalisation.
    IF NEW.total_paise NOT BETWEEN 1 AND 10000000 THEN
      RAISE EXCEPTION 'invalid_subscription_amount' USING ERRCODE = 'P0014';
    END IF;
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

ALTER FUNCTION public.trg_guard_session_status_transition() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_session_status_transition() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_session_status_transition() IS
  'Enforces legal session status transitions, including draft -> finalized for variable subscription cycles.';

-- ----------------------------------------------------------------------------
-- 6. Table: public.subscription_nudges (idempotent automated reminders)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.subscription_nudges (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id     uuid NOT NULL REFERENCES public.sessions(id) ON DELETE CASCADE,
  participant_id uuid NOT NULL,
  nudge_kind     public.subscription_nudge_kind NOT NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (session_id, participant_id)
    REFERENCES public.session_participants (session_id, id) ON DELETE CASCADE
);

COMMENT ON TABLE public.subscription_nudges IS
  'Tracks idempotent automated reminders (cycle_created, variable_bill_due, day_3, day_7) and manual host nudges.';

ALTER TABLE public.subscription_nudges OWNER TO postgres;
ALTER TABLE public.subscription_nudges ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.subscription_nudges FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.subscription_nudges FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.subscription_nudges TO authenticated;

CREATE UNIQUE INDEX IF NOT EXISTS uq_subscription_nudges_auto_once
  ON public.subscription_nudges (session_id, participant_id, nudge_kind)
  WHERE nudge_kind <> 'manual_host';
CREATE INDEX IF NOT EXISTS subscription_nudges_session_participant_idx
  ON public.subscription_nudges (session_id, participant_id);

-- ----------------------------------------------------------------------------
-- 7. Helper function & per-command RLS policies (TO authenticated)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_template_member(p_template_id uuid)
RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.recurring_templates rt
    WHERE rt.id = p_template_id
      AND rt.host_id = (select auth.uid())
  ) OR EXISTS (
    SELECT 1
    FROM public.recurring_members rm
    WHERE rm.template_id = p_template_id
      AND rm.user_id = (select auth.uid())
      AND rm.is_active = true
  );
$$;

ALTER FUNCTION public.is_template_member(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.is_template_member(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_template_member(uuid) TO authenticated;
COMMENT ON FUNCTION public.is_template_member(uuid) IS
  'Returns true when auth.uid() is the template host or an active recurring member.';

DROP POLICY IF EXISTS recurring_templates_select_member ON public.recurring_templates;
CREATE POLICY recurring_templates_select_member ON public.recurring_templates
  FOR SELECT TO authenticated
  USING ( public.is_template_member(id) );

DROP POLICY IF EXISTS recurring_members_select_member ON public.recurring_members;
CREATE POLICY recurring_members_select_member ON public.recurring_members
  FOR SELECT TO authenticated
  USING ( public.is_template_member(template_id) );

DROP POLICY IF EXISTS subscription_nudges_select_recipient_or_host ON public.subscription_nudges;
CREATE POLICY subscription_nudges_select_recipient_or_host ON public.subscription_nudges
  FOR SELECT TO authenticated
  USING (
    public.is_session_host(session_id)
    OR EXISTS (
      SELECT 1
      FROM public.session_participants sp
      WHERE sp.session_id = subscription_nudges.session_id
        AND sp.id = subscription_nudges.participant_id
        AND sp.user_id = (select auth.uid())
    )
  );

-- ----------------------------------------------------------------------------
-- 8. Least-privilege grants & per-command RLS policies for spliqo_api
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  v_table text;
  v_sub_tables text[] := ARRAY[
    'recurring_templates',
    'recurring_template_payout_methods',
    'recurring_members',
    'subscription_nudges'
  ];
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spliqo_api') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
      public.recurring_templates,
      public.recurring_template_payout_methods,
      public.recurring_members,
      public.subscription_nudges
    TO spliqo_api;

    FOREACH v_table IN ARRAY v_sub_tables LOOP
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
