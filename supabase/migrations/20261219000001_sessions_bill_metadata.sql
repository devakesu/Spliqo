-- ============================================================================
-- Migration: 20261219000001_sessions_bill_metadata.sql
-- Spliqo Engineering Standards: Section 7, Section 8
-- Store arbitrary extracted/editable receipt metadata (invoice no, GSTIN,
-- date/time, payment method, branch/table info, etc.) as bounded key-value JSONB
-- on public.sessions.
--
-- Compensating rollback plan:
--   ALTER TABLE public.sessions DROP CONSTRAINT IF EXISTS sessions_bill_metadata_object_chk;
--   ALTER TABLE public.sessions DROP COLUMN IF EXISTS bill_metadata;
-- ============================================================================

ALTER TABLE public.sessions
  ADD COLUMN IF NOT EXISTS bill_metadata jsonb NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE public.sessions
  DROP CONSTRAINT IF EXISTS sessions_bill_metadata_object_chk;

ALTER TABLE public.sessions
  ADD CONSTRAINT sessions_bill_metadata_object_chk CHECK (
    jsonb_typeof(bill_metadata) = 'object'
    AND octet_length(bill_metadata::text) <= 8192
  );

COMMENT ON COLUMN public.sessions.bill_metadata IS
  'Bounded key-value JSONB object of non-monetary receipt metadata (e.g., invoice no, GSTIN, date/time, payment method). Backend-write only; readable by session members via existing sessions RLS policy.';
