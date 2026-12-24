-- ============================================================================
-- Migration: 20261224000002_placeholder_phone_bidx.sql
-- Spliqo Engineering Standards: Sections 8.2, 8.5, 8.6 & 18.5
--
-- Adds a nullable Backend-only HMAC blind index column `phone_number_bidx` on
-- public.session_participants so non-Spliqo contact placeholders can be matched
-- and auto-linked when that friend later saves/verifies their phone number on
-- Spliqo, WITHOUT storing plaintext phone numbers.
--
-- SECURITY: Existing column-level GRANT SELECT on public.session_participants
-- covers only (id, session_id, user_id, role, display_name,
-- selection_completed_at, joined_at). `authenticated` and `anon` have ZERO
-- access to phone_number_bidx.
--
-- Compensating rollback plan:
--   DROP INDEX IF EXISTS public.session_participants_phone_bidx_idx;
--   ALTER TABLE public.session_participants DROP COLUMN IF EXISTS phone_number_bidx;
-- ============================================================================

ALTER TABLE public.session_participants
  ADD COLUMN IF NOT EXISTS phone_number_bidx text;

CREATE INDEX IF NOT EXISTS session_participants_phone_bidx_idx
  ON public.session_participants (phone_number_bidx)
  WHERE user_id IS NULL AND phone_number_bidx IS NOT NULL;

COMMENT ON COLUMN public.session_participants.phone_number_bidx IS
  'Backend-only HMAC blind index of a placeholder participant''s normalized phone number for auto-linking when they join Spliqo. Cleared upon linking; never granted to authenticated/anon.';
