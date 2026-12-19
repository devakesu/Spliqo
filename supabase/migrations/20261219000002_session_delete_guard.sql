-- ============================================================================
-- Migration: 20261219000002_session_delete_guard.sql
-- Spliqo Engineering Standards: Section 3.3, Section 8
-- Enforce that only 'draft' and 'active' sessions may be permanently deleted,
-- and allow cascading DELETEs on public.item_claims when the parent session
-- row is already gone inside the same DELETE transaction.
--
-- Compensating rollback plan:
--   DROP TRIGGER IF EXISTS sessions_delete_guard_trg ON public.sessions;
--   DROP FUNCTION IF EXISTS public.trg_guard_session_delete();
--   (Restore previous public.trg_guard_item_claim() from 20261118000003.)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.trg_guard_session_delete()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
  IF OLD.status NOT IN ('draft', 'active') THEN
    RAISE EXCEPTION 'cannot_delete_session_in_status: %', OLD.status
      USING ERRCODE = 'P0004';
  END IF;
  RETURN OLD;
END;
$$;

ALTER FUNCTION public.trg_guard_session_delete() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_session_delete() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS sessions_delete_guard_trg ON public.sessions;
CREATE TRIGGER sessions_delete_guard_trg
  BEFORE DELETE ON public.sessions
  FOR EACH ROW EXECUTE FUNCTION public.trg_guard_session_delete();

CREATE OR REPLACE FUNCTION public.trg_guard_item_claim()
RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_row     public.item_claims;
  v_status  public.session_status;
  v_done    timestamptz;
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

  IF v_status IS DISTINCT FROM 'active' OR v_done IS NOT NULL THEN
    RAISE EXCEPTION 'selection_locked' USING ERRCODE = 'P0001';
  END IF;
  RETURN v_row;
END;
$$;

ALTER FUNCTION public.trg_guard_item_claim() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_item_claim() FROM PUBLIC, anon, authenticated;
