-- ============================================================================
-- Migration: 20261226000004_subscriptions_ended_at.sql
-- Spliqo Engineering Standards: Sections 8.1-8.8 & 12.1
--
-- Adds soft-end support (`ended_at timestamptz`) to public.recurring_templates
-- so a host can permanently stop a subscription (stopping future cron spawns,
-- revoking active invite links, and removing it from active plan lists) without
-- deleting historical cycles or unpaid settlement ledgers.
--
-- Compensating rollback plan:
--   - DROP INDEX IF EXISTS public.recurring_templates_due_idx;
--   - Recreate recurring_templates_due_idx without ended_at predicate.
--   - ALTER TABLE public.recurring_templates
--       DROP CONSTRAINT IF EXISTS recurring_templates_ended_inactive_chk,
--       DROP COLUMN IF EXISTS ended_at;
-- ============================================================================

ALTER TABLE public.recurring_templates
  ADD COLUMN IF NOT EXISTS ended_at timestamptz;

COMMENT ON COLUMN public.recurring_templates.ended_at IS
  'Timestamp when host permanently ended the subscription. Past cycles and unpaid settlements remain intact.';

ALTER TABLE public.recurring_templates
  DROP CONSTRAINT IF EXISTS recurring_templates_ended_inactive_chk;

ALTER TABLE public.recurring_templates
  ADD CONSTRAINT recurring_templates_ended_inactive_chk
  CHECK (ended_at IS NULL OR (is_active = false AND is_draft = false));

DROP INDEX IF EXISTS public.recurring_templates_due_idx;
CREATE INDEX recurring_templates_due_idx
  ON public.recurring_templates (is_active, next_run_date)
  WHERE is_active = true AND is_draft = false AND ended_at IS NULL;
