-- ============================================================================
-- Migration: 20261226000003_subscriptions_realtime.sql
-- Spliqo Engineering Standards: Sections 8.1 & 9 (Realtime invalidation hints)
--
-- Idempotently adds public.recurring_templates and public.recurring_members to
-- the supabase_realtime publication so host and member clients receive live
-- invalidation hints when someone joins via QR/link, leaves, pauses, or updates
-- a recurring subscription (including Draft -> Active transitions).
--
-- Note: public.sessions and public.participant_settlements are already in
-- supabase_realtime (see 20261220000001_active_room_realtime_and_guards.sql).
-- Row-level SELECT policies (recurring_templates_select_member and
-- recurring_members_select_member) restrict events strictly to authorized users.
--
-- Compensating rollback plan:
--   - ALTER PUBLICATION supabase_realtime DROP TABLE public.recurring_members;
--   - ALTER PUBLICATION supabase_realtime DROP TABLE public.recurring_templates;
-- ============================================================================

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    IF NOT EXISTS (
      SELECT 1
      FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'recurring_templates'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.recurring_templates;
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'recurring_members'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.recurring_members;
    END IF;
  END IF;
END;
$$;
