-- ============================================================================
-- Migration: 20261220000001_active_room_realtime_and_guards.sql
-- Spliqo Engineering Standards: Section 8.4, 8.5, 8.6, 8.7 & Section 9
--
-- 1. Idempotently adds core session tables to the supabase_realtime publication.
-- 2. Updates complete_my_selection() with solo-host safeguard so a host finishing
--    while still alone (1 participant) keeps the room 'active' for late joiners.
-- 3. Updates trg_guard_item_claim() so cascading DELETEs on item_claims succeed
--    when a parent participant row is deleted by an authorized Backend
--    leave/remove operation.
--
-- Compensating rollback plan:
--   - Restore complete_my_selection() from 20261118000003_functions_triggers_and_rls.sql
--   - Restore trg_guard_item_claim() from 20261219000002_session_delete_guard.sql
--   - Optionally remove tables from supabase_realtime publication if required.
-- ============================================================================

-- ============================================================================
-- 1. Realtime Publication (idempotent, static table checks)
-- ============================================================================

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'sessions'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.sessions;
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'session_participants'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.session_participants;
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'item_claims'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.item_claims;
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'participant_settlements'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.participant_settlements;
    END IF;
  END IF;
END;
$$;

-- ============================================================================
-- 2. Direct-path Stored RPC: complete_my_selection (with solo-host safeguard)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.complete_my_selection(p_session_id uuid)
RETURNS jsonb
  LANGUAGE plpgsql SECURITY DEFINER
  SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_user_id      uuid;
  v_session      public.sessions;
  v_participant  public.session_participants;
  v_total        integer;
  v_incomplete   integer;
BEGIN
  -- 1. Authenticate
  v_user_id := (select auth.uid());
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'unauthenticated' USING ERRCODE = 'P0004';
  END IF;

  IF p_session_id IS NULL THEN
    RAISE EXCEPTION 'session_not_found' USING ERRCODE = 'P0005';
  END IF;

  -- 2. Global lock order: sessions -> session_participants -> item_claims (Section 8.7)
  SELECT * INTO v_session FROM public.sessions
    WHERE id = p_session_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'session_not_found' USING ERRCODE = 'P0005';
  END IF;

  IF v_session.status <> 'active' THEN
    RAISE EXCEPTION 'session_not_active' USING ERRCODE = 'P0006';
  END IF;

  -- 3. Authorize caller membership and lock participant row FOR UPDATE
  SELECT * INTO v_participant FROM public.session_participants
    WHERE session_id = p_session_id AND user_id = v_user_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_a_participant' USING ERRCODE = 'P0007';
  END IF;

  IF v_participant.selection_completed_at IS NOT NULL THEN
    RAISE EXCEPTION 'already_completed' USING ERRCODE = 'P0008';
  END IF;

  -- 4. Mark completed
  UPDATE public.session_participants
    SET selection_completed_at = now()
    WHERE id = v_participant.id;

  -- 5. Count total and incomplete participants under the session lock
  SELECT count(*), count(*) FILTER (WHERE selection_completed_at IS NULL)
    INTO v_total, v_incomplete
    FROM public.session_participants
    WHERE session_id = p_session_id;

  -- 6. Solo-host safeguard: only auto-advance when at least 2 participants exist
  --    and everyone has finished, so a host finishing early does not lock out joiners.
  IF v_total > 1 AND v_incomplete = 0 THEN
    UPDATE public.sessions
      SET status = 'reviewing',
          revision = revision + 1,
          updated_at = now()
      WHERE id = p_session_id;
    v_session.status := 'reviewing';
  END IF;

  RETURN jsonb_build_object(
    'participant_id', v_participant.id,
    'session_status', v_session.status,
    'all_completed', (v_total > 1 AND v_incomplete = 0),
    'participant_count', v_total
  );
END;
$$;

ALTER FUNCTION public.complete_my_selection(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.complete_my_selection(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_my_selection(uuid) TO authenticated;
COMMENT ON FUNCTION public.complete_my_selection(uuid) IS
  'Direct-path RPC for authenticated session members to freeze their own item selections and auto-advance active->reviewing when participant_count > 1 and all participants have completed.';

-- ============================================================================
-- 3. Concurrency Guard Trigger on item_claims (allow participant cascade delete)
-- ============================================================================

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
  IF NOT FOUND AND TG_OP = 'DELETE' THEN
    -- SECURITY: authenticated has zero DELETE grant on session_participants;
    -- this branch runs only during authorized Backend leave/remove cascades.
    RETURN v_row;
  END IF;

  IF v_status IS DISTINCT FROM 'active' OR v_done IS NOT NULL THEN
    RAISE EXCEPTION 'selection_locked' USING ERRCODE = 'P0001';
  END IF;
  RETURN v_row;
END;
$$;

ALTER FUNCTION public.trg_guard_item_claim() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.trg_guard_item_claim() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.trg_guard_item_claim() IS
  'Guard trigger serializing self-claim INSERT/DELETE against selection completion and room lock while allowing authorized session/participant cascade deletes.';
