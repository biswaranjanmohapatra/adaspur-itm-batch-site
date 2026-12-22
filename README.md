# B.Sc ITM 2021-2024 – Adaspur batch site

Tribute site and student portal for the B.Sc ITM batches of Udayanath
Autonomous College of Science & Technology, Adaspur.

Built with Vite, React, TypeScript, Tailwind CSS, shadcn/ui and Supabase
(Auth + Postgres with row-level security).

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

## Deployment

Any static host works (Vercel, Netlify, Cloudflare Pages, …):

- Build command: `npm run build`, output directory: `dist`
- Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` in the host's environment settings
- Configure SPA fallback so every path serves `index.html` (needed for `/login`, `/dashboard`, `/reset-password`, `/auth/callback`, … to survive a page refresh). On Vercel, `vercel.json` already does this.
- Add the deployed domain to Supabase → Authentication → URL Configuration
