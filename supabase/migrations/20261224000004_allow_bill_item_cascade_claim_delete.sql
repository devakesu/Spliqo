-- ============================================================================
-- Migration: 20261224000004_allow_bill_item_cascade_claim_delete.sql
-- Spliqo Engineering Standards: Section 8.4, 8.6 & 8.7
--
-- Fixes `selection_locked` RaiseError during authorized Backend draft updates
-- (`PUT /v1/sessions/{id}/draft` on active travel_transit sessions) when
-- replacing `public.bill_items` triggers ON DELETE CASCADE on `item_claims`
-- rows where `source = 'self'` and `selection_completed_at IS NOT NULL`.
--
-- Compensating rollback plan:
--   - Restore trg_guard_item_claim() from
--     20261224000001_travel_transit_and_placeholders.sql.
-- ============================================================================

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

  -- Check parent bill_item before selection_locked so authorized Backend
  -- DELETE FROM public.bill_items cascades cleanly (authenticated has zero
  -- DELETE grant on public.bill_items).
  SELECT bi.item_kind INTO v_item_kind
    FROM public.bill_items bi
    WHERE bi.session_id = v_row.session_id AND bi.id = v_row.item_id;
  IF NOT FOUND AND TG_OP = 'DELETE' THEN
    -- SECURITY: authenticated has zero DELETE grant on bill_items;
    -- this branch runs only during authorized Backend draft item replacement.
    RETURN v_row;
  END IF;

  IF v_status IS DISTINCT FROM 'active' OR v_done IS NOT NULL THEN
    RAISE EXCEPTION 'selection_locked' USING ERRCODE = 'P0001';
  END IF;

  -- Block direct-path self claims/unclaims on shared_fee items (Backend manages them).
  IF v_item_kind = 'shared_fee' THEN
    RAISE EXCEPTION 'shared_fee_not_self_claimable' USING ERRCODE = 'P0009';
  END IF;

  RETURN v_row;
END;
$$;

ALTER FUNCTION public.trg_guard_item_claim() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_item_claim() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_item_claim() IS
  'Guard trigger serializing self-claim INSERT/DELETE against selection completion, room lock, and shared_fee items while allowing authorized session, participant, and bill_item cascade deletes.';
