-- ============================================================================
-- Migration: 20261224000001_travel_transit_and_placeholders.sql
-- Spliqo Engineering Standards: Sections 2.3, 8.2, 8.4, 8.5, 8.6, 8.7 & §25
--
-- Phase 2: Travel (Bus / Metro / Train) schema additions:
-- 1. public.sessions.category ('food' | 'travel_transit', default 'food')
-- 2. public.bill_items.item_kind ('standard' | 'ticket' | 'shared_fee', default 'standard')
-- 3. Nullable public.session_participants.user_id for named placeholder participants
--    (host-added from contacts/manual name entry; host role still requires user_id).
-- 4. Slot-specific invite columns on public.session_invites (target_item_id,
--    target_participant_id, max_uses, use_count) with composite session-scoped FKs.
-- 5. Updated trg_guard_item_claim() blocking direct-path self INSERT/DELETE on
--    item_kind = 'shared_fee' rows while preserving cascade-delete safety.
--
-- Compensating rollback plan:
--   - Restore trg_guard_item_claim() from 20261220000001_active_room_realtime_and_guards.sql
--   - DROP INDEX IF EXISTS public.session_invites_target_item_idx;
--   - ALTER TABLE public.session_invites DROP COLUMN IF EXISTS use_count,
--       DROP COLUMN IF EXISTS max_uses, DROP COLUMN IF EXISTS target_participant_id,
--       DROP COLUMN IF EXISTS target_item_id;
--   - DELETE FROM public.session_participants WHERE user_id IS NULL;
--   - ALTER TABLE public.session_participants
--       DROP CONSTRAINT IF EXISTS session_participants_host_requires_user_chk,
--       ALTER COLUMN user_id SET NOT NULL;
--   - ALTER TABLE public.bill_items DROP CONSTRAINT IF EXISTS bill_items_item_kind_chk,
--       DROP COLUMN IF EXISTS item_kind;
--   - ALTER TABLE public.sessions DROP CONSTRAINT IF EXISTS sessions_category_chk,
--       DROP COLUMN IF EXISTS category;
-- ============================================================================

-- 1. Session category ('food' or 'travel_transit')
ALTER TABLE public.sessions
  ADD COLUMN IF NOT EXISTS category text NOT NULL DEFAULT 'food';

ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_category_chk;

ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_category_chk CHECK (category IN ('food', 'travel_transit'));

COMMENT ON COLUMN public.sessions.category IS
  'Split flow category: food (default) or travel_transit (Bus / Metro / Train).';

-- 2. Bill item kind ('standard', 'ticket', or 'shared_fee')
ALTER TABLE public.bill_items
  ADD COLUMN IF NOT EXISTS item_kind text NOT NULL DEFAULT 'standard';

ALTER TABLE public.bill_items
  DROP CONSTRAINT IF EXISTS bill_items_item_kind_chk;

ALTER TABLE public.bill_items
  ADD CONSTRAINT bill_items_item_kind_chk CHECK (item_kind IN ('standard', 'ticket', 'shared_fee'));

COMMENT ON COLUMN public.bill_items.item_kind IS
  'Line item classification: standard (food), ticket (individual travel ticket), or shared_fee (flat fee split equally).';

-- 3. Nullable user_id for named placeholder participants
--    SECURITY: UNIQUE (session_id, user_id) permits multiple NULLs while enforcing
--    uniqueness per authenticated user. Existing RLS helpers filter
--    sp.user_id = (select auth.uid()), which evaluates to NULL/false for placeholders,
--    so placeholder rows never grant RLS read/write access.
ALTER TABLE public.session_participants
  ALTER COLUMN user_id DROP NOT NULL;

ALTER TABLE public.session_participants
  DROP CONSTRAINT IF EXISTS session_participants_host_requires_user_chk;

ALTER TABLE public.session_participants
  ADD CONSTRAINT session_participants_host_requires_user_chk
  CHECK (role <> 'host' OR user_id IS NOT NULL);

-- 4. Slot-specific invite bindings on Backend-only public.session_invites
ALTER TABLE public.session_invites
  ADD COLUMN IF NOT EXISTS target_item_id uuid,
  ADD COLUMN IF NOT EXISTS target_participant_id uuid,
  ADD COLUMN IF NOT EXISTS max_uses integer,
  ADD COLUMN IF NOT EXISTS use_count integer NOT NULL DEFAULT 0;

ALTER TABLE public.session_invites
  DROP CONSTRAINT IF EXISTS session_invites_max_uses_chk;

ALTER TABLE public.session_invites
  ADD CONSTRAINT session_invites_max_uses_chk
  CHECK (max_uses IS NULL OR max_uses >= 1);

ALTER TABLE public.session_invites
  DROP CONSTRAINT IF EXISTS session_invites_use_count_chk;

ALTER TABLE public.session_invites
  ADD CONSTRAINT session_invites_use_count_chk
  CHECK (use_count >= 0);

ALTER TABLE public.session_invites
  DROP CONSTRAINT IF EXISTS session_invites_target_item_fk;

ALTER TABLE public.session_invites
  ADD CONSTRAINT session_invites_target_item_fk
  FOREIGN KEY (session_id, target_item_id)
  REFERENCES public.bill_items (session_id, id) ON DELETE CASCADE;

ALTER TABLE public.session_invites
  DROP CONSTRAINT IF EXISTS session_invites_target_participant_fk;

ALTER TABLE public.session_invites
  ADD CONSTRAINT session_invites_target_participant_fk
  FOREIGN KEY (session_id, target_participant_id)
  REFERENCES public.session_participants (session_id, id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS session_invites_target_item_idx
  ON public.session_invites (session_id, target_item_id)
  WHERE target_item_id IS NOT NULL;

-- 5. Guard trigger on item_claims: block direct-path self edits on shared_fee items
CREATE OR REPLACE FUNCTION public.trg_guard_item_claim()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_row       public.item_claims;
  v_status    public.session_status;
  v_done      timestamptz;
  v_item_kind text;
BEGIN
  v_row := CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  IF v_row.source <> 'self' THEN
    RETURN v_row; -- host_assigned rows are written by the Backend
  END IF;

  -- Lock order: sessions -> session_participants (Section 8.7)
  SELECT s.status INTO v_status
    FROM public.sessions s WHERE s.id = v_row.session_id FOR SHARE;
  IF NOT FOUND AND TG_OP = 'DELETE' THEN
    -- Parent session was already deleted via authorized DELETE ON public.sessions cascade.
    RETURN v_row;
  END IF;

  SELECT sp.selection_completed_at INTO v_done
    FROM public.session_participants sp WHERE sp.id = v_row.participant_id FOR SHARE;
  IF NOT FOUND AND TG_OP = 'DELETE' THEN
    -- SECURITY: authenticated has zero DELETE grant on session_participants;
    -- this branch runs only during authorized Backend leave/remove cascades.
    RETURN v_row;
  END IF;

  IF v_status IS DISTINCT FROM 'active' OR v_done IS NOT NULL THEN
    RAISE EXCEPTION 'selection_locked' USING ERRCODE = 'P0001';
  END IF;

  -- Block direct-path self claims/unclaims on shared_fee items (Backend manages them).
  SELECT bi.item_kind INTO v_item_kind
    FROM public.bill_items bi
    WHERE bi.session_id = v_row.session_id AND bi.id = v_row.item_id;
  IF v_item_kind = 'shared_fee' THEN
    RAISE EXCEPTION 'shared_fee_not_self_claimable' USING ERRCODE = 'P0009';
  END IF;

  RETURN v_row;
END;
$$;

ALTER FUNCTION public.trg_guard_item_claim() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_item_claim() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_item_claim() IS
  'Guard trigger serializing self-claim INSERT/DELETE against selection completion, room lock, and shared_fee items while allowing authorized session/participant cascade deletes.';

-- 6. Explicit SELECT grant confirmation for new columns (table-level already active)
GRANT SELECT ON public.sessions TO authenticated;
GRANT SELECT ON public.bill_items TO authenticated;
