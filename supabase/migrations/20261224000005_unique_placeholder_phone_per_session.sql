-- ============================================================================
-- Migration: 20261224000005_unique_placeholder_phone_per_session.sql
-- Spliqo Engineering Standards: Section 8.2 & 8.7
--
-- Enforces per-session uniqueness for host-added placeholder phone blind
-- indexes so concurrent or repeated contact additions cannot create duplicate
-- placeholder rows for the same phone number inside a single session.
--
-- Note: If an existing dev database already contains duplicate placeholder
-- rows for the same (session_id, phone_number_bidx), remove duplicates before
-- applying this index.
--
-- Compensating rollback plan:
--   DROP INDEX IF EXISTS public.session_participants_session_phone_bidx_uq;
-- ============================================================================

CREATE UNIQUE INDEX IF NOT EXISTS session_participants_session_phone_bidx_uq
  ON public.session_participants (session_id, phone_number_bidx)
  WHERE user_id IS NULL AND phone_number_bidx IS NOT NULL;
