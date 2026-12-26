-- ============================================================================
-- Migration: 20261226000002_subscriptions_draft_and_invites.sql
-- Spliqo Engineering Standards: Sections 2.3, 5.6, 8.1-8.8 & 12.1
--
-- Phase 3 follow-up:
-- 1. Add `is_draft boolean NOT NULL DEFAULT false` to public.recurring_templates
--    so hosts can auto-save/resume incomplete subscription drafts without the
--    daily cron ever picking them up.
-- 2. Relax `recurring_templates_amount_mode_chk` strictly for `is_draft = true`
--    (published non-draft Fixed templates still require default_amount_paise
--    BETWEEN 1 AND 10000000; Variable templates still require NULL).
-- 3. Create Backend-only `public.recurring_template_invites` for QR code and
--    invite-link joining (256-bit random tokens stored strictly as SHA-256 hash).
-- 4. Update `recurring_templates_due_idx` to exclude drafts.
--
-- Compensating rollback plan:
--   - DROP TABLE IF EXISTS public.recurring_template_invites;
--   - DELETE FROM public.recurring_templates WHERE is_draft = true;
--   - DROP INDEX IF EXISTS public.recurring_templates_due_idx;
--   - Restore original recurring_templates_amount_mode_chk and due index.
--   - ALTER TABLE public.recurring_templates DROP COLUMN IF EXISTS is_draft;
-- ============================================================================

-- 1. Draft flag on recurring_templates
ALTER TABLE public.recurring_templates
  ADD COLUMN IF NOT EXISTS is_draft boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN public.recurring_templates.is_draft IS
  'When true, template is an editable draft excluded from daily cron spawning until published.';

-- 2. Update amount_mode check constraint to allow incomplete amount while draft
ALTER TABLE public.recurring_templates
  DROP CONSTRAINT IF EXISTS recurring_templates_amount_mode_chk;

ALTER TABLE public.recurring_templates
  ADD CONSTRAINT recurring_templates_amount_mode_chk CHECK (
    (is_draft = true AND (default_amount_paise IS NULL OR default_amount_paise BETWEEN 1 AND 10000000))
    OR (
      is_draft = false
      AND (
        (mode = 'fixed' AND default_amount_paise BETWEEN 1 AND 10000000)
        OR (mode = 'variable' AND default_amount_paise IS NULL)
      )
    )
  );

-- 3. Update due index so cron skips drafts
DROP INDEX IF EXISTS public.recurring_templates_due_idx;
CREATE INDEX recurring_templates_due_idx
  ON public.recurring_templates (is_active, next_run_date)
  WHERE is_active = true AND is_draft = false;

-- 4. Backend-only invite tokens for recurring templates (mirrors session_invites)
CREATE TABLE IF NOT EXISTS public.recurring_template_invites (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  template_id uuid NOT NULL REFERENCES public.recurring_templates(id) ON DELETE CASCADE,
  token_hash  text NOT NULL UNIQUE,
  created_by  uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  expires_at  timestamptz NOT NULL,
  is_revoked  boolean NOT NULL DEFAULT false,
  created_at  timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.recurring_template_invites IS
  'Backend-only hashed invite tokens for joining recurring subscription templates via QR or link.';

ALTER TABLE public.recurring_template_invites OWNER TO postgres;
ALTER TABLE public.recurring_template_invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.recurring_template_invites FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.recurring_template_invites FROM PUBLIC, anon, authenticated;

CREATE INDEX IF NOT EXISTS recurring_template_invites_template_idx
  ON public.recurring_template_invites (template_id);
CREATE INDEX IF NOT EXISTS recurring_template_invites_hash_idx
  ON public.recurring_template_invites (token_hash);

-- 5. Least-privilege grants & per-command RLS policies for spliqo_api
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spliqo_api') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.recurring_template_invites TO spliqo_api;

    DROP POLICY IF EXISTS spliqo_api_recurring_template_invites_select ON public.recurring_template_invites;
    CREATE POLICY spliqo_api_recurring_template_invites_select ON public.recurring_template_invites
      FOR SELECT TO spliqo_api USING (true);

    DROP POLICY IF EXISTS spliqo_api_recurring_template_invites_insert ON public.recurring_template_invites;
    CREATE POLICY spliqo_api_recurring_template_invites_insert ON public.recurring_template_invites
      FOR INSERT TO spliqo_api WITH CHECK (true);

    DROP POLICY IF EXISTS spliqo_api_recurring_template_invites_update ON public.recurring_template_invites;
    CREATE POLICY spliqo_api_recurring_template_invites_update ON public.recurring_template_invites
      FOR UPDATE TO spliqo_api USING (true) WITH CHECK (true);

    DROP POLICY IF EXISTS spliqo_api_recurring_template_invites_delete ON public.recurring_template_invites;
    CREATE POLICY spliqo_api_recurring_template_invites_delete ON public.recurring_template_invites
      FOR DELETE TO spliqo_api USING (true);
  END IF;
END;
$$;
