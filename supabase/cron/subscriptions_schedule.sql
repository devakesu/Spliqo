-- ============================================================================
-- Supabase pg_cron + pg_net Schedule for Spliqo Subscriptions Engine
--
-- Schedule: '30 3 * * *' UTC == 09:00 AM IST daily.
-- Security: Reads `spliqo_backend_url` and `spliqo_cron_shared_secret` from
--           Supabase Vault (`vault.decrypted_secrets`). Never hardcode secrets!
--
-- Setup (run once in Supabase SQL Editor with Vault secrets populated):
--   SELECT vault.create_secret('https://api.spliqo.example', 'spliqo_backend_url');
--   SELECT vault.create_secret('<32+ byte random secret>', 'spliqo_cron_shared_secret');
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- Idempotently replace the daily subscriptions job
SELECT cron.unschedule(jobid)
FROM cron.job
WHERE jobname = 'spliqo-process-subscriptions';

SELECT cron.schedule(
  'spliqo-process-subscriptions',
  '30 3 * * *',
  $$
  SELECT net.http_post(
    url := rtrim(
      (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'spliqo_backend_url' LIMIT 1),
      '/'
    ) || '/internal/cron/process-subscriptions',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || (
        SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'spliqo_cron_shared_secret' LIMIT 1
      )
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 15000
  );
  $$
);
