-- ============================================================================
-- Migration: 20261221000002_session_payout_methods.sql
-- Spliqo Engineering Standards: Sections 8.1–8.4 & 11.2–11.3
-- Backend-only FLE-encrypted table storing the single payout method
-- (1 UPI ID or 1 UPI mobile number) chosen by the host when finalizing a session.
-- ============================================================================

CREATE TYPE public.payout_method_type AS ENUM ('upi_id', 'upi_phone');

CREATE TABLE public.session_payout_methods (
  session_id      uuid PRIMARY KEY REFERENCES public.sessions(id) ON DELETE CASCADE,
  method_type     public.payout_method_type NOT NULL,
  value_encrypted bytea NOT NULL,
  value_bidx      text NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.session_payout_methods OWNER TO postgres;
ALTER TABLE public.session_payout_methods ENABLE ROW LEVEL SECURITY;
ALTER TABLE ONLY public.session_payout_methods FORCE ROW LEVEL SECURITY;

REVOKE ALL ON public.session_payout_methods FROM PUBLIC, anon, authenticated;

CREATE TRIGGER trg_session_payout_methods_updated_at
  BEFORE UPDATE ON public.session_payout_methods
  FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

COMMENT ON TABLE public.session_payout_methods IS
  'Backend-only FLE-encrypted single payout method selected by the host at session finalisation (AAD: session_id:host_id).';
