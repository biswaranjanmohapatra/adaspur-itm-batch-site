# Daily planner: PWA and push reminder setup

The planner at `/app` (Striver A2Z DSA, Claude prompt of the day, streaks and
reminders) needs a one-time setup on Supabase and Vercel before reminders work
in production. Nothing secret is stored in git. Every key below goes into
Supabase secrets, the Supabase Vault or Vercel environment variables.

## How reminders work

```
pg_cron (every 5 min) ──HTTP──▶ Edge Function send-daily-reminders ──Web Push──▶ browser push service ──▶ service worker ──▶ notification
          (Postgres)            (checks x-cron-secret, finds due users)          (FCM / Mozilla / Apple)     (src/sw.js)
```

1. In **Settings → Notifications**, the browser asks for notification permission.
   It then subscribes to push with the public VAPID key, and the subscription is
   saved in `push_subscriptions` through the `register_push_subscription` RPC.
2. Every 5 minutes, `pg_cron` calls the `send-daily-reminders` Edge Function.
   The function asks `due_reminders()` which users have reached their reminder
   time today, in their own time zone (default Asia/Kolkata). It then:
   - claims each reminder in `reminder_dispatches`, so it is never sent twice;
   - skips the reminder when that day's work is already done;
   - sends the push, signed with the private VAPID key.
3. The service worker shows the notification even when no tab is open.
   Clicking it opens `/app/dsa` or `/app/prompts`.

A reminder can arrive up to about 5 minutes after the chosen time. If the server
misses a run, it still sends the reminder for up to 2 hours after that time.
Defaults are Striver DSA at 8:00 AM and Claude at 7:00 PM, every day. Users
change these in Settings.

## One-time setup

You need the [Supabase CLI](https://supabase.com/docs/guides/cli) (`npx supabase …` works),
access to the Supabase project, and access to the Vercel project.

### 1. Generate a VAPID key pair

```bash
npx web-push generate-vapid-keys
```

This prints a **Public Key** and a **Private Key**.
- The public key is not secret. It goes to the browser.
- The private key must only ever go into Supabase secrets.

Keep both somewhere safe, for example a password manager. If you change them
later, every device has to subscribe again. The app does this automatically
the next time it is opened.

### 2. Apply the database migrations

```bash
npx supabase login
```

```bash
npx supabase link --project-ref <your-project-ref>
```

```bash
npx supabase db push
```

This applies three migrations, in addition to the earlier ones:
- `20261219000000_productivity_app.sql`: the tables, row-level security and RPCs.
- `20261219000100_seed_dsa_problems_and_prompts.sql`: the 455 A2Z problems and
  55 Claude prompts. It upserts rows and never deletes any.
- `20261219000200_reminder_cron.sql`: enables `pg_cron` and `pg_net` and schedules the job.

None of them drops or rewrites existing tables or data.

If `pg_cron` or `pg_net` cannot be created, enable them under
**Dashboard → Database → Extensions**, then run `npx supabase db push` again.

### 3. Set the Edge Function secrets

Create a random secret that the cron job uses to authenticate:

```bash
openssl rand -hex 32
```

Then store the secrets. Use your own values, and set `VAPID_SUBJECT` to a
contact address you control:

```bash
npx supabase secrets set VAPID_PUBLIC_KEY=<public key> VAPID_PRIVATE_KEY=<private key> VAPID_SUBJECT=mailto:<your-email> CRON_SECRET=<random secret>
```

`SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are provided to Edge Functions
automatically. Never put the service-role key in Vercel or in any `VITE_` variable.

### 4. Deploy the Edge Functions

```bash
npx supabase functions deploy send-daily-reminders --no-verify-jwt
```

```bash
npx supabase functions deploy send-test-notification
```

- `send-daily-reminders` is called by the database, not by a user. It
  authenticates with the `x-cron-secret` header instead of a JWT, which is why
  it is deployed with `--no-verify-jwt`.
- `send-test-notification` requires the signed-in user's JWT, and only sends to
  that user's own devices.

### 5. Store the cron job's Vault secrets

In **Dashboard → SQL Editor**, run the following. Use your project URL, and the
same random secret as `CRON_SECRET` in step 3:

```sql
select vault.create_secret('https://<your-project-ref>.supabase.co', 'project_url');
select vault.create_secret('<random secret from step 3>', 'reminder_cron_secret');
```

The job does nothing until both secrets exist. To change a value later:

```sql
select vault.update_secret((select id from vault.secrets where name = 'reminder_cron_secret'), '<new value>');
```

### 6. Configure Vercel

In **Vercel → Project → Settings → Environment Variables**, add these for
**Production** and **Preview**:

| Name | Value |
| --- | --- |
| `VITE_SUPABASE_URL` | `https://<your-project-ref>.supabase.co` |
| `VITE_SUPABASE_ANON_KEY` | the project's anon / publishable key |
| `VITE_VAPID_PUBLIC_KEY` | the VAPID **public** key from step 1 |

Then redeploy, because Vite bakes these values in at build time. Without the
first two variables, the site shows a configuration error page. Without the
third, the planner works, but Settings explains that reminders are not
configured.

Also add your production domain under **Supabase → Authentication → URL
Configuration** (Site URL and Redirect URLs), as described in
[SUPABASE_SETUP.md](./SUPABASE_SETUP.md).

`vercel.json` already does two things:
- Serves the single-page app for deep links such as `/app/dsa`.
- Sends `sw.js`, `index.html` and the manifest without long-term caching, so
  updates reach users.

### 7. Check it works

1. Open the site, sign in, go to **Daily Planner → Settings** and switch on **Daily reminders**. Allow notifications when asked.
2. Click **Send test notification**. A notification should appear within a few seconds.
3. Set a reminder time a few minutes from now. Within 5 minutes of that time you should get the reminder, even with the app closed.
4. To see what the server did:

   ```sql
   select * from cron.job_run_details where jobid = (select jobid from cron.job where jobname = 'send-daily-reminders') order by start_time desc limit 5;
   select id, status_code, left(content, 200) from net._http_response order by created desc limit 5;
   select kind, local_date, scheduled_time, status, delivered_count, error from reminder_dispatches order by created_at desc limit 20;
   ```

   Users can also see their own recent deliveries at the bottom of the Settings page.

## Platform notes

| Platform | Install | Reminders when the app is closed |
| --- | --- | --- |
| Android: Chrome, Edge, Samsung Internet | **Install App** button, or browser menu → *Install app* | Yes |
| Windows / macOS / Linux: Chrome, Edge | **Install App** button, or the install icon in the address bar | Yes, while the browser is running in the background (on Windows, Chrome's *Continue running background apps when Google Chrome is closed* setting) |
| iPhone / iPad (iOS 16.4+) | Safari → Share → **Add to Home Screen** | Yes, but only from the installed Home Screen app. Enable reminders from inside it |
| Firefox (desktop) | Cannot install web apps | Yes, while Firefox is running |

If a user blocked notifications, the browser does not ask again. Settings shows
how to re-allow them from the browser's site settings.

## Local development

`npm run dev` does not register the service worker, so push and offline mode
are off there. Use a production build instead:

```bash
npm run build
```

```bash
npx vite preview --port 8080
```

For the Edge Functions, run `npx supabase start` and `npx supabase functions serve`.
Put the VAPID keys and `CRON_SECRET` in `supabase/functions/.env`, which is
ignored by git. In the local database, create the two Vault secrets with
`project_url` set to the functions URL your database container can reach.

## Troubleshooting

- **"Push reminders are not configured on this site yet"**: `VITE_VAPID_PUBLIC_KEY` is missing in the build. Set it in Vercel and redeploy.
- **"Could not reach your browser's push service"**: the device cannot reach its push service (FCM for Chrome, Mozilla for Firefox, Apple for Safari). A network firewall or VPN may be blocking it.
- **Test works but scheduled reminders never arrive**: check step 5 (the Vault secrets) and `cron.job_run_details`. A `401` in `net._http_response` means `reminder_cron_secret` does not match `CRON_SECRET`.
- **`reminder_dispatches.status = 'skipped'`**: that day's work was already done, so no reminder was needed.
- **`no_subscriptions`**: the user switched reminders on, but no device is subscribed any more. Expired subscriptions are removed automatically when the push service reports them gone.
