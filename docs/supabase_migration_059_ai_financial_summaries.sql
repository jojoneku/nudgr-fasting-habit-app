-- =============================================================================
-- Nudgr — Supabase Migration 059
-- Change: ai-financial-summaries (SyncDomain.financialSummary)
-- Run once in the Supabase SQL editor for your project.
--
-- Schema is provider-agnostic so both on-device summaries (synced up from
-- mobile) and any future scheduled Cloud backup job (EventBridge / cron) can
-- upsert into the exact same table using schema_version = 1.
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.ai_financial_summaries (
  user_id        UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  cadence        TEXT NOT NULL CHECK (cadence IN ('daily', 'weekly', 'monthly', 'quarterly', 'yearly')),
  period_key     TEXT NOT NULL,
  schema_version INT NOT NULL DEFAULT 1,
  period_start   DATE NOT NULL,
  period_end     DATE NOT NULL,
  facts_json     JSONB NOT NULL,
  analysis_json  JSONB NOT NULL,
  source         TEXT NOT NULL CHECK (source IN ('onDevice', 'cloud', 'cloudBatch', 'deterministic')),
  model_id       TEXT,
  generated_at   TIMESTAMPTZ NOT NULL,
  read_at        TIMESTAMPTZ,
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, cadence, period_key)
);

GRANT ALL ON public.ai_financial_summaries TO authenticated;

ALTER TABLE public.ai_financial_summaries ENABLE ROW LEVEL SECURITY;

CREATE POLICY "user_owns_row" ON public.ai_financial_summaries
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

CREATE INDEX IF NOT EXISTS idx_ai_financial_summaries_user_generated
  ON public.ai_financial_summaries (user_id, generated_at DESC);
