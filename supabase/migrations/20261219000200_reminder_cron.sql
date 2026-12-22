-- Runs the reminder sender every 5 minutes, server side, so daily reminders
-- arrive even when no browser tab is open.
--
-- The job reads two Vault secrets at run time; nothing secret lives in git:
--   project_url           e.g. https://<project-ref>.supabase.co
--   reminder_cron_secret  same value as the CRON_SECRET Edge Function secret
-- Until both exist the job does nothing. See docs/NOTIFICATIONS.md.

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

SELECT cron.schedule(
  'send-daily-reminders',
  '*/5 * * * *',
  $job$
  SELECT net.http_post(
    url := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'project_url')
           || '/functions/v1/send-daily-reminders',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'reminder_cron_secret')
    ),
    body := jsonb_build_object('source', 'pg_cron'),
    timeout_milliseconds := 30000
  )
  WHERE EXISTS (SELECT 1 FROM vault.decrypted_secrets WHERE name = 'project_url')
    AND EXISTS (SELECT 1 FROM vault.decrypted_secrets WHERE name = 'reminder_cron_secret');
  $job$
);
