# B.Sc ITM 2021-2024 – Adaspur batch site

Tribute site and student portal for the B.Sc ITM batches of Udayanath
Autonomous College of Science & Technology, Adaspur.

Built with Vite, React, TypeScript (planner code in JavaScript/JSX), Tailwind
CSS, shadcn/ui and Supabase (Auth, Postgres with row-level security, Edge
Functions, pg_cron). Installable as a Progressive Web App.

## Getting started

Requires Node.js 18+.

```bash
npm install
```

```bash
cp .env.example .env
```

Fill in `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` (Supabase Dashboard →
Project Settings → API), then:

```bash
npm run dev
```

The site runs at <http://localhost:8080>.

## Scripts

| Command | What it does |
| --- | --- |
| `npm run dev` | Development server |
| `npm run build` | Production build into `dist/` |
| `npm run preview` | Serve the production build |
| `npm test` | Unit tests (Vitest) |
| `npm run lint` | ESLint |

## Authentication

- Registration with registration number, name, mobile number, email, password
- Email confirmation (with resend), login, logout, persistent sessions
- Forgot password / reset password via emailed link
- Protected `/dashboard` and admin-only `/admin`

The student record and student role are created by a database trigger from
the signup details, in the same transaction as the account, so registration
works whether or not email confirmation is enabled.

Supabase project setup, dashboard settings and data migration are described in
[docs/SUPABASE_SETUP.md](docs/SUPABASE_SETUP.md).

## Daily planner (PWA)

Signed-in students get a daily study planner at `/app` that can be installed
as an app on Android, Windows, macOS, Linux and iOS:

- **Striver A2Z DSA**: the full 455-problem sheet in order, 1–5 problems a day (default 2).
  Each problem shows its topic, difficulty and links (LeetCode where the sheet has one,
  otherwise GeeksforGeeks or Coding Ninjas, plus a video). You mark it Solved, Attempted
  or Pending. Solved problems are never assigned again, and unsolved ones carry over.
  There is a daily streak, a sheet browser with progress per step, and a review tab.
- **Claude Prompt of the Day**: 55 MCA-placement prompts in 11 rotating categories,
  with no recent repeats. Copy Prompt, Open Claude, Mark Completed, history and a
  library.
- **Dashboard**: today's problems and prompt, task completion, streak, weekly chart,
  totals and upcoming reminders.
- **Reminders**: Web Push sent by the server (pg_cron → Edge Function), so they arrive
  when the app is closed. Times and weekdays are set separately for Striver (default
  8:00 AM) and Claude (default 7:00 PM), Asia/Kolkata.
- **Offline**: the app shell and your last synced data open without a connection.
  When a new version is deployed, an **Update** banner appears.
- Dark and light mode, a sidebar on desktop and bottom navigation on mobile.

Reminders need a one-time setup (VAPID keys, Edge Functions, Vault secrets, Vercel
variables): see [docs/NOTIFICATIONS.md](docs/NOTIFICATIONS.md).

The problem list and prompts are seeded by a migration generated from
`scripts/data/*.json`:

```bash
node scripts/generate-seed-migration.mjs
```

## Deployment

Any static host works (Vercel, Netlify, Cloudflare Pages, …):

- Build command: `npm run build`, output directory: `dist`
- Set `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` and `VITE_VAPID_PUBLIC_KEY` in the host's environment settings
- Configure SPA fallback so every path serves `index.html` (needed for `/app/...`, `/reset-password`, `/auth/callback`, …). On Vercel, `vercel.json` already does this.
- Serve `/sw.js` without long-term caching (`vercel.json` sets this)
- Add the deployed domain to Supabase → Authentication → URL Configuration
