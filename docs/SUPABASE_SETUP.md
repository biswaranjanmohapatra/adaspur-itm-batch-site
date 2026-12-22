# Supabase setup and migration guide

This site uses **Supabase Auth** (email + password) and **Supabase Postgres** with
row-level security. All database changes live in `supabase/migrations/` and are
applied with the Supabase CLI.

## 1. Back up the current project first

The site was previously connected to the hosted database project
`kvqcmjvbtkonpgkrloyh`. Before changing anything:

1. Open that project's SQL editor (in its hosting dashboard, or the Supabase
   dashboard if you have access).
2. Run the read-only queries in `supabase/backup/export_existing_data.sql` one
   at a time and download each result as CSV. Keep the CSVs private (they
   contain student emails and mobile numbers).
3. If you can get the database connection string, also take a full dump:

   ```bash
   supabase db dump --db-url "$OLD_DB_URL" -f backup_schema.sql
   ```

   ```bash
   supabase db dump --db-url "$OLD_DB_URL" --data-only -f backup_data.sql
   ```

   ```bash
   supabase db dump --db-url "$OLD_DB_URL" --data-only --schema auth -f backup_auth.sql
   ```

Nothing in this repository deletes data.

## 2. Create (or choose) the Supabase project you own

1. Create a project at <https://supabase.com/dashboard> (pick the region closest
   to your students, e.g. Mumbai `ap-south-1`).
2. Create the tables. Either way works; pick one.

   **Without installing anything (recommended):** open the project's
   **SQL Editor → New query**, paste the whole of
   [`supabase/setup/full_setup.sql`](../supabase/setup/full_setup.sql) and click
   **Run**. That file is all of `supabase/migrations/` in order. Run it once, on
   the new empty project.

   **Or with the Supabase CLI**, link and apply the migrations:

   ```bash
   npx supabase login
   ```

   ```bash
   npx supabase link --project-ref YOUR_PROJECT_REF
   ```

   ```bash
   npx supabase db push
   ```

   This creates `registered_students`, `user_roles`, `batch_messages`, the RLS
   policies and the signup trigger. The last migration is idempotent, so it is
   also safe to push to the old project if you keep using it.

## 3. Dashboard settings (Authentication)

Put the project URL and the **Publishable key** (Project Settings → API Keys,
`sb_publishable_…`; the legacy `anon` key also works) into Vercel as
`VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`, then redeploy. Never use the
`sb_secret_…` / `service_role` key there.

| Where | Setting | Value |
| --- | --- | --- |
| Authentication → Sign In / Providers → Email | Enable email provider | On |
| | Confirm email | **On** |
| | Minimum password length | **8** |
| | Password requirements | **Letters and digits** |
| Authentication → URL Configuration | Site URL | `https://YOUR-DOMAIN` |
| | Redirect URLs | `https://YOUR-DOMAIN/**` and `http://localhost:8080/**` (add any preview domain too) |
| Authentication → Emails → SMTP | Custom SMTP | **Required** before students can register: without it Supabase only emails the project team's own addresses (others fail with "Email address not authorized") and at most 2 emails per hour |
| Authentication → Attack protection | Leaked password protection | On (if your plan offers it) |
| Authentication → Sign In / Providers | Anonymous sign-ins | Off |

The app sends users back to:

- `/auth/callback` after clicking the email-confirmation link
- `/reset-password` after clicking the password-reset link

Both must be covered by the Redirect URLs list, otherwise Supabase falls back to
the Site URL.

## 4. Frontend environment variables

Copy `.env.example` to `.env` (local) or set these in your hosting provider:

```
VITE_SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co
VITE_SUPABASE_ANON_KEY=<Project Settings → API → anon / publishable key>
```

Never put the `service_role` / secret key in a `VITE_` variable.

## 5. Moving existing students to a new project

Pick one:

**A. Keep accounts and passwords (needs a database connection string for the
old project).** Restore `backup_auth.sql` (auth users and identities) and then
the public data from `backup_data.sql` into the new project, *before* any
student signs up there. Restoring auth data does not fire the signup trigger,
so the student rows come from the public-data dump. Test with one account first.

**B. Students re-register (works without database access).** Import only the
`batch_messages` CSV (set `created_by` to empty). Ask students to register again
on the new site; the trigger recreates their student record and role. Then
re-grant admin access (see below). Do not import `registered_students` rows in
this case: the unique registration number would block their re-registration.

## 6. Granting admin access

After the admin has registered and confirmed their email, run in the SQL editor:

```sql
INSERT INTO public.user_roles (user_id, role)
SELECT id, 'admin' FROM auth.users WHERE email = 'admin@example.com'
ON CONFLICT DO NOTHING;
```

## 7. Accounts broken by the old signup flow

Query 7 in `supabase/backup/export_existing_data.sql` lists auth users with no
student record (the old browser-side insert failed whenever email confirmation
was on). Those students can sign in but see a "no student record linked"
notice. Either delete those auth users from *Authentication → Users* so they can
register again (only with your approval and after backing up), or insert their
`registered_students` row manually from the details they provide.

## Local development with a full local stack

Requires Docker.

```bash
npx supabase start
```

Use the printed API URL and anon key in `.env.local`. Emails (confirmation,
reset) are caught by Mailpit at <http://127.0.0.1:54324>.

## Custom SMTP (required for student sign-up emails)

Supabase's built-in sender refuses every address that is not a member of your
Supabase organization's team, and sends at most 2 emails an hour. Verification
and password-reset emails to students therefore need your own sender. Free
options include Resend and Brevo.

1. Create an account with the email service and copy its SMTP settings: host,
   port, username and password (or API key used as the password).
2. Supabase → **Authentication → Emails → SMTP Settings** → enable
   **Custom SMTP**, paste the settings, set a sender address and name such as
   `no-reply@yourdomain` / "ITM Batch", and save.
3. Supabase raises the email limit to 30 an hour when you enable it in the
   dashboard; change it under **Authentication → Rate Limits** if needed.

## Student profiles (quote, photo, LinkedIn)

Migration `20261222000000_student_profiles.sql` adds:

- `quote`, `photo_path` and `linkedin_url` on `registered_students`. Every new
  student gets a random quote at signup; existing students without one get one
  when the migration runs.
- `get_batch_profiles(batch_id)`: the name, registration number, quote, photo and
  LinkedIn link of everyone registered in a batch, for signed-in members of that
  batch and admins. It never returns email addresses or mobile numbers.
- `update_my_profile(quote, linkedin_url, photo_path)`: a student changes only
  their own quote, photo and LinkedIn link.
- Storage bucket `student-photos`: publicly readable (photos appear on cards);
  each student can only upload, replace or delete files in the folder named after
  their own user id. JPG/PNG/WebP up to 2 MB (the site resizes large photos).

**Already set up a project with `full_setup.sql` before this was added?** Paste
[`supabase/setup/02_student_profiles.sql`](../supabase/setup/02_student_profiles.sql)
into the SQL Editor and click **Run**. It is safe to run more than once. A new,
empty project only needs `full_setup.sql`, which now includes it.

