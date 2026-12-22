-- ONE-PASTE SETUP for a NEW, EMPTY Supabase project (generated from supabase/migrations, in order).
-- Paste into Dashboard -> SQL Editor -> New query -> Run. Safe to re-run: every statement is idempotent.

-- ======================================================================
-- supabase/migrations/20260122063028_eb01bf26-8e3c-4ba6-914f-0b944dab2ef7.sql
-- ======================================================================

-- Create enum for user roles
CREATE TYPE public.app_role AS ENUM ('admin', 'student');

-- Create registered_students table
CREATE TABLE public.registered_students (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID REFERENCES auth.users(id) ON DELETE CASCADE,
  registration_number TEXT UNIQUE NOT NULL,
  student_name TEXT NOT NULL,
  batch_id TEXT NOT NULL,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL,
  updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL
);

-- Create user_roles table for admin access
CREATE TABLE public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID REFERENCES auth.users(id) ON DELETE CASCADE NOT NULL,
  role app_role NOT NULL,
  UNIQUE (user_id, role)
);

-- Create batch_messages table for batch-specific messages
CREATE TABLE public.batch_messages (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id TEXT NOT NULL,
  title TEXT NOT NULL,
  content TEXT NOT NULL,
  created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL,
  updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL
);

-- Enable RLS on all tables
ALTER TABLE public.registered_students ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.batch_messages ENABLE ROW LEVEL SECURITY;

-- Security definer function to check user role
CREATE OR REPLACE FUNCTION public.has_role(_user_id UUID, _role app_role)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role = _role
  )
$$;

-- Security definer function to get user's batch_id
CREATE OR REPLACE FUNCTION public.get_user_batch_id(_user_id UUID)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT batch_id
  FROM public.registered_students
  WHERE user_id = _user_id
  LIMIT 1
$$;

-- RLS Policies for registered_students
CREATE POLICY "Users can view their own registration"
  ON public.registered_students FOR SELECT
  USING (auth.uid() = user_id OR public.has_role(auth.uid(), 'admin'));

CREATE POLICY "Admins can insert registrations"
  ON public.registered_students FOR INSERT
  WITH CHECK (public.has_role(auth.uid(), 'admin'));

CREATE POLICY "Admins can update registrations"
  ON public.registered_students FOR UPDATE
  USING (public.has_role(auth.uid(), 'admin'));

CREATE POLICY "Admins can delete registrations"
  ON public.registered_students FOR DELETE
  USING (public.has_role(auth.uid(), 'admin'));

-- RLS Policies for user_roles
CREATE POLICY "Users can view their own roles"
  ON public.user_roles FOR SELECT
  USING (auth.uid() = user_id OR public.has_role(auth.uid(), 'admin'));

CREATE POLICY "Admins can manage roles"
  ON public.user_roles FOR ALL
  USING (public.has_role(auth.uid(), 'admin'));

-- RLS Policies for batch_messages
CREATE POLICY "Users can view messages for their batch"
  ON public.batch_messages FOR SELECT
  USING (
    batch_id = public.get_user_batch_id(auth.uid()) 
    OR public.has_role(auth.uid(), 'admin')
  );

CREATE POLICY "Admins can insert messages"
  ON public.batch_messages FOR INSERT
  WITH CHECK (public.has_role(auth.uid(), 'admin'));

CREATE POLICY "Admins can update messages"
  ON public.batch_messages FOR UPDATE
  USING (public.has_role(auth.uid(), 'admin'));

CREATE POLICY "Admins can delete messages"
  ON public.batch_messages FOR DELETE
  USING (public.has_role(auth.uid(), 'admin'));

-- Update timestamp trigger
CREATE OR REPLACE FUNCTION public.update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = public;

CREATE TRIGGER update_registered_students_updated_at
  BEFORE UPDATE ON public.registered_students
  FOR EACH ROW
  EXECUTE FUNCTION public.update_updated_at_column();

CREATE TRIGGER update_batch_messages_updated_at
  BEFORE UPDATE ON public.batch_messages
  FOR EACH ROW
  EXECUTE FUNCTION public.update_updated_at_column();

-- ======================================================================
-- supabase/migrations/20260122063523_bb88e911-032c-4f1e-815a-1b176507f446.sql
-- ======================================================================

-- Allow users to insert their own registration during signup
CREATE POLICY "Users can insert their own registration"
  ON public.registered_students FOR INSERT
  WITH CHECK (auth.uid() = user_id);

-- Allow users to insert their own role during signup
CREATE POLICY "Users can insert their own role"
  ON public.user_roles FOR INSERT
  WITH CHECK (auth.uid() = user_id AND role = 'student');

-- ======================================================================
-- supabase/migrations/20260122064617_9354bdda-ba1c-44d4-917a-4a48b58dd358.sql
-- ======================================================================
-- Add email column to registered_students for login lookup
ALTER TABLE public.registered_students ADD COLUMN IF NOT EXISTS email TEXT;

-- Create index for email lookup during login
CREATE INDEX IF NOT EXISTS idx_registered_students_email ON public.registered_students(email);

-- Create index for registration number lookup
CREATE INDEX IF NOT EXISTS idx_registered_students_registration_number ON public.registered_students(registration_number);
-- ======================================================================
-- supabase/migrations/20260122140420_f76a558c-08f4-4ebd-954e-cd872e1e1d97.sql
-- ======================================================================
-- Add mobile_number column to registered_students table
ALTER TABLE public.registered_students
ADD COLUMN mobile_number text;
-- ======================================================================
-- supabase/migrations/20261212000000_student_signup_trigger_and_hardening.sql
-- ======================================================================
-- Student signup trigger, registration-number availability check and access hardening.
--
-- Safe to run on the existing database AND on a fresh Supabase project:
-- every statement is idempotent, nothing is dropped except obsolete policies,
-- and no rows are deleted or modified.
--
-- This supersedes the earlier drizzle migration
-- 0000_reliable_student_signup_and_api_grants.sql, which was applied outside the
-- Supabase CLI and was therefore missing from a standard `supabase db push`.

-- ---------------------------------------------------------------------------
-- 1. Create the student record + student role atomically with the auth user.
--    Runs inside the same transaction as the INSERT into auth.users, so it works
--    whether or not email confirmation returns a browser session.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_student_for_new_auth_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_registration_number text;
  v_student_name text;
  v_mobile_number text;
  v_batch_id text;
  v_roll_number integer;
BEGIN
  v_registration_number := upper(btrim(coalesce(NEW.raw_user_meta_data ->> 'registration_number', '')));
  v_student_name := btrim(coalesce(NEW.raw_user_meta_data ->> 'student_name', ''));
  v_mobile_number := btrim(coalesce(NEW.raw_user_meta_data ->> 'mobile_number', ''));

  IF NEW.email IS NULL OR btrim(NEW.email) = '' THEN
    RAISE EXCEPTION 'A valid email address is required.' USING ERRCODE = '23514';
  END IF;

  IF v_student_name = '' OR length(v_student_name) > 120 THEN
    RAISE EXCEPTION 'A student name is required.' USING ERRCODE = '23514';
  END IF;

  IF v_registration_number !~ '^UNITM(21|22|23|24|25)[0-9]{4}$' THEN
    RAISE EXCEPTION 'Registration number is invalid.' USING ERRCODE = '23514';
  END IF;

  v_roll_number := right(v_registration_number, 4)::integer;
  IF v_roll_number < 1 OR v_roll_number > 30 THEN
    RAISE EXCEPTION 'Registration number is outside the allowed student range.' USING ERRCODE = '23514';
  END IF;

  v_batch_id := CASE left(v_registration_number, 7)
    WHEN 'UNITM21' THEN '2021-2024'
    WHEN 'UNITM22' THEN '2022-2025'
    WHEN 'UNITM23' THEN '2023-2026'
    WHEN 'UNITM24' THEN '2024-2027'
    WHEN 'UNITM25' THEN '2025-2028'
  END;

  IF v_mobile_number !~ '^[6-9][0-9]{9}$' THEN
    RAISE EXCEPTION 'A valid 10-digit mobile number is required.' USING ERRCODE = '23514';
  END IF;

  INSERT INTO public.registered_students (
    user_id, registration_number, student_name, batch_id, email, mobile_number
  ) VALUES (
    NEW.id, v_registration_number, v_student_name, v_batch_id, lower(btrim(NEW.email)), v_mobile_number
  );

  INSERT INTO public.user_roles (user_id, role)
  VALUES (NEW.id, 'student'::public.app_role)
  ON CONFLICT (user_id, role) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS create_student_after_auth_signup ON auth.users;
CREATE TRIGGER create_student_after_auth_signup
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.create_student_for_new_auth_user();

REVOKE ALL ON FUNCTION public.create_student_for_new_auth_user() FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Friendly pre-check used by the registration form. Returns only a boolean
--    for a single, format-valid registration number; it never exposes names,
--    emails or any other row data. The trigger above remains the real guard.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_registration_number_available(_registration_number text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT NOT EXISTS (
    SELECT 1
    FROM public.registered_students
    WHERE registration_number = upper(btrim(_registration_number))
  )
$$;

REVOKE ALL ON FUNCTION public.is_registration_number_available(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_registration_number_available(text) TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Browsers no longer write student/role rows themselves: the trigger does.
--    Removing these policies stops a signed-in user from inserting extra
--    registrations for themselves.
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "Users can insert their own registration" ON public.registered_students;
DROP POLICY IF EXISTS "Users can insert their own role" ON public.user_roles;

-- ---------------------------------------------------------------------------
-- 4. Grants. RLS (left ENABLED on every table) decides which rows each user
--    sees; grants decide which roles may reach the tables through the Data API
--    at all. Anonymous visitors get no table access.
-- ---------------------------------------------------------------------------
ALTER TABLE public.registered_students ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.batch_messages ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.registered_students FROM anon;
REVOKE ALL ON public.user_roles FROM anon;
REVOKE ALL ON public.batch_messages FROM anon;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.registered_students TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_roles TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.batch_messages TO authenticated;
-- Supabase's default privileges also hand out TRUNCATE (which bypasses RLS),
-- TRIGGER and REFERENCES; the app never needs them.
REVOKE TRUNCATE, TRIGGER, REFERENCES ON public.registered_students FROM authenticated;
REVOKE TRUNCATE, TRIGGER, REFERENCES ON public.user_roles FROM authenticated;
REVOKE TRUNCATE, TRIGGER, REFERENCES ON public.batch_messages FROM authenticated;
GRANT ALL ON public.registered_students TO service_role;
GRANT ALL ON public.user_roles TO service_role;
GRANT ALL ON public.batch_messages TO service_role;

-- Helper functions used inside RLS policies: callable by signed-in users only.
REVOKE ALL ON FUNCTION public.has_role(uuid, public.app_role) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_user_batch_id(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_batch_id(uuid) TO authenticated, service_role;

-- ======================================================================
-- supabase/migrations/20261219000000_productivity_app.sql
-- ======================================================================
-- Daily productivity app: Striver A2Z DSA tracker, Claude daily prompts,
-- notification preferences, Web Push subscriptions and reminder dispatch log.
--
-- Additive only: no existing table, policy or row is changed or removed.
-- Every user-owned table has RLS enabled and is scoped to auth.uid().
-- All dates are "local dates" in the user's time zone (default Asia/Kolkata).

-- ---------------------------------------------------------------------------
-- Reference data (seeded by the next migration, read-only for users)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.dsa_problems (
  id integer PRIMARY KEY,                -- position in the A2Z sheet (1 = first problem)
  step_no smallint NOT NULL,
  step_title text NOT NULL,
  lecture_no smallint NOT NULL,
  lecture_title text NOT NULL,
  title text NOT NULL,
  difficulty text NOT NULL CHECK (difficulty IN ('Easy', 'Medium', 'Hard')),
  primary_url text,
  leetcode_url text,
  gfg_url text,
  codingninjas_url text,
  codeforces_url text,
  youtube_url text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.claude_prompts (
  id integer PRIMARY KEY,
  slug text NOT NULL UNIQUE,
  category text NOT NULL,
  title text NOT NULL,
  objective text NOT NULL,
  prompt text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS claude_prompts_category_idx ON public.claude_prompts (category) WHERE is_active;

-- ---------------------------------------------------------------------------
-- Per-user data
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.notification_preferences (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  notifications_enabled boolean NOT NULL DEFAULT false,
  dsa_enabled boolean NOT NULL DEFAULT true,
  dsa_time time NOT NULL DEFAULT '08:00',
  dsa_days smallint[] NOT NULL DEFAULT '{0,1,2,3,4,5,6}',  -- 0 = Sunday … 6 = Saturday
  claude_enabled boolean NOT NULL DEFAULT true,
  claude_time time NOT NULL DEFAULT '19:00',
  claude_days smallint[] NOT NULL DEFAULT '{0,1,2,3,4,5,6}',
  timezone text NOT NULL DEFAULT 'Asia/Kolkata',
  daily_dsa_target smallint NOT NULL DEFAULT 2 CHECK (daily_dsa_target BETWEEN 1 AND 5),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT notification_preferences_days_valid CHECK (
    dsa_days <@ '{0,1,2,3,4,5,6}'::smallint[] AND claude_days <@ '{0,1,2,3,4,5,6}'::smallint[]
  ),
  CONSTRAINT notification_preferences_timezone_valid CHECK (now() AT TIME ZONE timezone IS NOT NULL)
);

CREATE TABLE IF NOT EXISTS public.dsa_progress (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  problem_id integer NOT NULL REFERENCES public.dsa_problems(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'attempted', 'solved')),
  solved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, problem_id)
);
CREATE INDEX IF NOT EXISTS dsa_progress_solved_idx ON public.dsa_progress (user_id, solved_at) WHERE status = 'solved';

CREATE TABLE IF NOT EXISTS public.dsa_daily_assignments (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  assigned_on date NOT NULL,
  problem_id integer NOT NULL REFERENCES public.dsa_problems(id) ON DELETE CASCADE,
  position smallint NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, assigned_on, problem_id)
);

CREATE TABLE IF NOT EXISTS public.claude_prompt_history (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  assigned_on date NOT NULL,
  prompt_id integer NOT NULL REFERENCES public.claude_prompts(id) ON DELETE CASCADE,
  completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, assigned_on)
);
CREATE INDEX IF NOT EXISTS claude_prompt_history_prompt_idx ON public.claude_prompt_history (user_id, prompt_id);

CREATE TABLE IF NOT EXISTS public.push_subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  endpoint text NOT NULL UNIQUE,
  p256dh text NOT NULL,
  auth text NOT NULL,
  user_agent text,
  created_at timestamptz NOT NULL DEFAULT now(),
  last_success_at timestamptz,
  failure_count integer NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS push_subscriptions_user_idx ON public.push_subscriptions (user_id);

-- One row per user, reminder kind and local day: claims the send (so a reminder
-- can never go out twice) and records the outcome.
CREATE TABLE IF NOT EXISTS public.reminder_dispatches (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('dsa', 'claude')),
  local_date date NOT NULL,
  scheduled_time time NOT NULL,
  status text NOT NULL DEFAULT 'sending' CHECK (status IN ('sending', 'sent', 'skipped', 'failed', 'no_subscriptions')),
  delivered_count integer NOT NULL DEFAULT 0,
  error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  UNIQUE (user_id, kind, local_date)
);

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
-- Server-controlled timestamps: solved_at drives streaks, so the browser
-- cannot backdate or forge it.
CREATE OR REPLACE FUNCTION public.dsa_progress_set_timestamps()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.updated_at := now();
  IF NEW.status = 'solved' THEN
    IF TG_OP = 'UPDATE' AND OLD.status = 'solved' THEN
      NEW.solved_at := OLD.solved_at;
    ELSE
      NEW.solved_at := now();
    END IF;
  ELSE
    NEW.solved_at := NULL;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    NEW.created_at := OLD.created_at;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS dsa_progress_timestamps ON public.dsa_progress;
CREATE TRIGGER dsa_progress_timestamps
  BEFORE INSERT OR UPDATE ON public.dsa_progress
  FOR EACH ROW EXECUTE FUNCTION public.dsa_progress_set_timestamps();

DROP TRIGGER IF EXISTS update_notification_preferences_updated_at ON public.notification_preferences;
CREATE TRIGGER update_notification_preferences_updated_at
  BEFORE UPDATE ON public.notification_preferences
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

-- Completion time is set by the server; the browser only says "done" or "not done".
CREATE OR REPLACE FUNCTION public.claude_prompt_history_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.completed_at IS NOT NULL AND OLD.completed_at IS NULL THEN
    NEW.completed_at := now();
  ELSIF NEW.completed_at IS NOT NULL THEN
    NEW.completed_at := OLD.completed_at;
  END IF;
  NEW.user_id := OLD.user_id;
  NEW.assigned_on := OLD.assigned_on;
  NEW.prompt_id := OLD.prompt_id;
  NEW.created_at := OLD.created_at;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS claude_prompt_history_guard ON public.claude_prompt_history;
CREATE TRIGGER claude_prompt_history_guard
  BEFORE UPDATE ON public.claude_prompt_history
  FOR EACH ROW EXECUTE FUNCTION public.claude_prompt_history_guard();

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------
ALTER TABLE public.dsa_problems ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.claude_prompts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dsa_progress ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dsa_daily_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.claude_prompt_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reminder_dispatches ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Signed-in users can read DSA problems" ON public.dsa_problems;
CREATE POLICY "Signed-in users can read DSA problems"
  ON public.dsa_problems FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "Signed-in users can read active prompts" ON public.claude_prompts;
CREATE POLICY "Signed-in users can read active prompts"
  ON public.claude_prompts FOR SELECT TO authenticated USING (is_active);

DROP POLICY IF EXISTS "Users manage their notification preferences" ON public.notification_preferences;
CREATE POLICY "Users manage their notification preferences"
  ON public.notification_preferences FOR ALL TO authenticated
  USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "Users manage their DSA progress" ON public.dsa_progress;
CREATE POLICY "Users manage their DSA progress"
  ON public.dsa_progress FOR ALL TO authenticated
  USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "Users read their DSA assignments" ON public.dsa_daily_assignments;
CREATE POLICY "Users read their DSA assignments"
  ON public.dsa_daily_assignments FOR SELECT TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Users read their prompt history" ON public.claude_prompt_history;
CREATE POLICY "Users read their prompt history"
  ON public.claude_prompt_history FOR SELECT TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Users complete their prompts" ON public.claude_prompt_history;
CREATE POLICY "Users complete their prompts"
  ON public.claude_prompt_history FOR UPDATE TO authenticated
  USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "Users read their push subscriptions" ON public.push_subscriptions;
CREATE POLICY "Users read their push subscriptions"
  ON public.push_subscriptions FOR SELECT TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Users remove their push subscriptions" ON public.push_subscriptions;
CREATE POLICY "Users remove their push subscriptions"
  ON public.push_subscriptions FOR DELETE TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Users read their reminder history" ON public.reminder_dispatches;
CREATE POLICY "Users read their reminder history"
  ON public.reminder_dispatches FOR SELECT TO authenticated
  USING (user_id = auth.uid());

-- Grants: anon gets nothing; signed-in users get only what the app needs.
REVOKE ALL ON public.dsa_problems, public.claude_prompts, public.notification_preferences,
  public.dsa_progress, public.dsa_daily_assignments, public.claude_prompt_history,
  public.push_subscriptions, public.reminder_dispatches FROM anon, authenticated;

GRANT SELECT ON public.dsa_problems, public.claude_prompts TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.notification_preferences TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.dsa_progress TO authenticated;
GRANT SELECT ON public.dsa_daily_assignments TO authenticated;
GRANT SELECT ON public.claude_prompt_history TO authenticated;
GRANT UPDATE (completed_at) ON public.claude_prompt_history TO authenticated;
GRANT SELECT, DELETE ON public.push_subscriptions TO authenticated;
GRANT SELECT ON public.reminder_dispatches TO authenticated;

GRANT ALL ON public.dsa_problems, public.claude_prompts, public.notification_preferences,
  public.dsa_progress, public.dsa_daily_assignments, public.claude_prompt_history,
  public.push_subscriptions, public.reminder_dispatches TO service_role;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.user_timezone(p_user uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT coalesce((SELECT timezone FROM public.notification_preferences WHERE user_id = p_user), 'Asia/Kolkata')
$$;

CREATE OR REPLACE FUNCTION public.user_local_date(p_user uuid)
RETURNS date
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT (now() AT TIME ZONE public.user_timezone(p_user))::date
$$;

-- Picks today's problems: the next N problems in sheet order that the user has
-- not solved. Unsolved problems therefore carry over, and solved problems are
-- never assigned again. Idempotent per user and day.
CREATE OR REPLACE FUNCTION public.assign_daily_dsa_for(p_user uuid, p_date date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target smallint;
  v_existing integer;
  v_last_position integer;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('dsa:' || p_user::text, 0));

  SELECT coalesce((SELECT daily_dsa_target FROM public.notification_preferences WHERE user_id = p_user), 2)
    INTO v_target;

  SELECT count(*), coalesce(max(position), 0) INTO v_existing, v_last_position
  FROM public.dsa_daily_assignments WHERE user_id = p_user AND assigned_on = p_date;

  -- A day's list is never shrunk or reshuffled; raising the target tops it up.
  IF v_existing >= v_target THEN
    RETURN;
  END IF;

  INSERT INTO public.dsa_daily_assignments (user_id, assigned_on, problem_id, position)
  SELECT p_user, p_date, p.id, v_last_position + row_number() OVER (ORDER BY p.id)
  FROM public.dsa_problems p
  WHERE NOT EXISTS (
    SELECT 1 FROM public.dsa_progress g
    WHERE g.user_id = p_user AND g.problem_id = p.id AND g.status = 'solved'
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.dsa_daily_assignments a
    WHERE a.user_id = p_user AND a.assigned_on = p_date AND a.problem_id = p.id
  )
  ORDER BY p.id
  LIMIT v_target - v_existing
  ON CONFLICT DO NOTHING;
END;
$$;

-- Rotates categories day by day and avoids prompts the user saw recently.
CREATE OR REPLACE FUNCTION public.assign_daily_prompt_for(p_user uuid, p_date date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_categories text[];
  v_category text;
  v_prompt integer;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('prompt:' || p_user::text, 0));

  IF EXISTS (SELECT 1 FROM public.claude_prompt_history WHERE user_id = p_user AND assigned_on = p_date) THEN
    RETURN;
  END IF;

  SELECT array_agg(category ORDER BY first_id)
    INTO v_categories
  FROM (SELECT category, min(id) AS first_id FROM public.claude_prompts WHERE is_active GROUP BY category) c;

  IF v_categories IS NULL THEN
    RETURN;
  END IF;

  v_category := v_categories[1 + ((p_date - date '2026-01-01') % array_length(v_categories, 1) + array_length(v_categories, 1)) % array_length(v_categories, 1)];

  -- Prefer prompts in today's category the user has never had, then the one
  -- they had longest ago. Prompts used in the last 60 days are skipped while
  -- any alternative exists anywhere in the library.
  SELECT p.id INTO v_prompt
  FROM public.claude_prompts p
  LEFT JOIN LATERAL (
    SELECT max(h.assigned_on) AS last_used
    FROM public.claude_prompt_history h
    WHERE h.user_id = p_user AND h.prompt_id = p.id
  ) u ON true
  WHERE p.is_active
  ORDER BY
    (u.last_used IS NOT NULL AND u.last_used > p_date - 60),  -- recently used last
    (p.category <> v_category),                               -- today's category first
    u.last_used NULLS FIRST,
    p.id
  LIMIT 1;

  IF v_prompt IS NOT NULL THEN
    INSERT INTO public.claude_prompt_history (user_id, assigned_on, prompt_id)
    VALUES (p_user, p_date, v_prompt)
    ON CONFLICT DO NOTHING;
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- RPCs called by the app (always for the signed-in user)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_today_dsa()
RETURNS TABLE (
  assigned_on date,
  "position" smallint,
  problem_id integer,
  status text,
  solved_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_date date;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not signed in' USING ERRCODE = '28000';
  END IF;
  v_date := public.user_local_date(v_user);
  PERFORM public.assign_daily_dsa_for(v_user, v_date);

  RETURN QUERY
  SELECT a.assigned_on, a.position, a.problem_id, coalesce(g.status, 'pending'), g.solved_at
  FROM public.dsa_daily_assignments a
  LEFT JOIN public.dsa_progress g ON g.user_id = a.user_id AND g.problem_id = a.problem_id
  WHERE a.user_id = v_user AND a.assigned_on = v_date
  ORDER BY a.position;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_today_prompt()
RETURNS TABLE (
  assigned_on date,
  prompt_id integer,
  completed_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_date date;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not signed in' USING ERRCODE = '28000';
  END IF;
  v_date := public.user_local_date(v_user);
  PERFORM public.assign_daily_prompt_for(v_user, v_date);

  RETURN QUERY
  SELECT h.assigned_on, h.prompt_id, h.completed_at
  FROM public.claude_prompt_history h
  WHERE h.user_id = v_user AND h.assigned_on = v_date;
END;
$$;

-- Streak = consecutive local days (ending today, or yesterday if nothing is
-- solved yet today) with at least one problem solved.
CREATE OR REPLACE FUNCTION public.get_productivity_stats()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_tz text;
  v_today date;
  v_days date[];
  v_current integer := 0;
  v_longest integer := 0;
  v_run integer := 0;
  v_prev date;
  v_day date;
  v_result jsonb;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not signed in' USING ERRCODE = '28000';
  END IF;
  v_tz := public.user_timezone(v_user);
  v_today := (now() AT TIME ZONE v_tz)::date;

  SELECT array_agg(d ORDER BY d) INTO v_days
  FROM (
    SELECT DISTINCT (solved_at AT TIME ZONE v_tz)::date AS d
    FROM public.dsa_progress
    WHERE user_id = v_user AND status = 'solved' AND solved_at IS NOT NULL
  ) s;

  IF v_days IS NOT NULL THEN
    FOREACH v_day IN ARRAY v_days LOOP
      IF v_prev IS NOT NULL AND v_day = v_prev + 1 THEN
        v_run := v_run + 1;
      ELSE
        v_run := 1;
      END IF;
      v_longest := greatest(v_longest, v_run);
      v_prev := v_day;
    END LOOP;
    IF v_prev >= v_today - 1 THEN
      v_current := v_run;
    END IF;
  END IF;

  SELECT jsonb_build_object(
    'today', v_today,
    'timezone', v_tz,
    'current_streak', v_current,
    'longest_streak', v_longest,
    'total_problems', (SELECT count(*) FROM public.dsa_problems),
    'total_solved', (SELECT count(*) FROM public.dsa_progress WHERE user_id = v_user AND status = 'solved'),
    'total_attempted', (SELECT count(*) FROM public.dsa_progress WHERE user_id = v_user AND status = 'attempted'),
    'total_prompts_completed', (SELECT count(*) FROM public.claude_prompt_history WHERE user_id = v_user AND completed_at IS NOT NULL),
    'week', (
      SELECT jsonb_agg(jsonb_build_object(
        'date', d::date,
        'solved', (SELECT count(*) FROM public.dsa_progress p
                   WHERE p.user_id = v_user AND p.status = 'solved'
                     AND (p.solved_at AT TIME ZONE v_tz)::date = d::date),
        'prompt_completed', EXISTS (SELECT 1 FROM public.claude_prompt_history h
                   WHERE h.user_id = v_user AND h.completed_at IS NOT NULL
                     AND (h.completed_at AT TIME ZONE v_tz)::date = d::date)
      ) ORDER BY d)
      FROM generate_series(v_today - 6, v_today, interval '1 day') AS d
    )
  ) INTO v_result;

  RETURN v_result;
END;
$$;

-- A browser's push endpoint belongs to whoever enabled notifications on it
-- most recently, so registering moves it to the current user.
CREATE OR REPLACE FUNCTION public.register_push_subscription(
  p_endpoint text, p_p256dh text, p_auth text, p_user_agent text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_id uuid;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not signed in' USING ERRCODE = '28000';
  END IF;
  IF p_endpoint IS NULL OR p_endpoint !~ '^https://' OR length(p_endpoint) > 2048
     OR coalesce(p_p256dh, '') = '' OR coalesce(p_auth, '') = '' THEN
    RAISE EXCEPTION 'Invalid push subscription' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent)
  VALUES (v_user, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 300))
  ON CONFLICT (endpoint) DO UPDATE
    SET user_id = EXCLUDED.user_id, p256dh = EXCLUDED.p256dh, auth = EXCLUDED.auth,
        user_agent = EXCLUDED.user_agent, failure_count = 0, created_at = now()
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- Reminder scheduling (service role only)
-- ---------------------------------------------------------------------------
-- Reminders whose local time has arrived (within a 2-hour catch-up window),
-- on an enabled weekday, not yet dispatched today, for users with at least
-- one push subscription.
CREATE OR REPLACE FUNCTION public.due_reminders(p_now timestamptz DEFAULT now())
RETURNS TABLE (user_id uuid, kind text, local_date date, scheduled_time time)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH prefs AS (
    SELECT np.*, (p_now AT TIME ZONE np.timezone) AS local_ts
    FROM public.notification_preferences np
    WHERE np.notifications_enabled
      AND EXISTS (SELECT 1 FROM public.push_subscriptions s WHERE s.user_id = np.user_id)
  ),
  candidates AS (
    SELECT user_id, 'dsa'::text AS kind, local_ts, dsa_time AS t, dsa_days AS days FROM prefs WHERE dsa_enabled
    UNION ALL
    SELECT user_id, 'claude', local_ts, claude_time, claude_days FROM prefs WHERE claude_enabled
  )
  SELECT c.user_id, c.kind, c.local_ts::date, c.t
  FROM candidates c
  WHERE extract(dow FROM c.local_ts)::smallint = ANY (c.days)
    AND c.local_ts::time >= c.t
    AND c.local_ts < c.local_ts::date + c.t + interval '2 hours'
    AND NOT EXISTS (
      SELECT 1 FROM public.reminder_dispatches d
      WHERE d.user_id = c.user_id AND d.kind = c.kind AND d.local_date = c.local_ts::date
    )
$$;

-- Function privileges: internal helpers are server-only; RPCs need a signed-in user.
REVOKE ALL ON FUNCTION public.user_timezone(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.user_local_date(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.assign_daily_dsa_for(uuid, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.assign_daily_prompt_for(uuid, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.due_reminders(timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.user_timezone(uuid), public.user_local_date(uuid),
  public.assign_daily_dsa_for(uuid, date), public.assign_daily_prompt_for(uuid, date),
  public.due_reminders(timestamptz) TO service_role;

REVOKE ALL ON FUNCTION public.get_today_dsa() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_today_prompt() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_productivity_stats() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.register_push_subscription(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_today_dsa(), public.get_today_prompt(),
  public.get_productivity_stats(), public.register_push_subscription(text, text, text, text)
  TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.dsa_progress_set_timestamps() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claude_prompt_history_guard() FROM PUBLIC, anon, authenticated;

-- ======================================================================
-- supabase/migrations/20261219000100_seed_dsa_problems_and_prompts.sql
-- ======================================================================
-- GENERATED by scripts/generate-seed-migration.mjs. Do not edit by hand.
-- Striver A2Z DSA sheet (455 problems, in sheet order) and the
-- Claude daily prompt library (55 prompts). Upserts by id; never
-- deletes, so user progress and history are preserved.

INSERT INTO public.dsa_problems (id, step_no, step_title, lecture_no, lecture_title, title, difficulty, primary_url, leetcode_url, gfg_url, codingninjas_url, codeforces_url, youtube_url) VALUES
(1, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'Input Output', 'Easy', 'https://www.geeksforgeeks.org/problems/c-input-output2432/1', NULL, 'https://www.geeksforgeeks.org/problems/c-input-output2432/1', 'https://www.codingninjas.com/studio/problems/find-character-case_58513', NULL, 'https://youtu.be/EAR7De6Goz4?t=250'),
(2, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'Cpp Basics', 'Easy', 'https://www.geeksforgeeks.org/problems/c-basic-data-types3128/1', NULL, 'https://www.geeksforgeeks.org/problems/c-basic-data-types3128/1', 'https://www.codingninjas.com/studio/problems/data-type_8357232', NULL, 'https://youtu.be/EAR7De6Goz4?t=2415'),
(3, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'If ElseIf', 'Easy', 'https://practice.geeksforgeeks.org/problems/java-if-else-decision-making0924/0', NULL, 'https://practice.geeksforgeeks.org/problems/java-if-else-decision-making0924/0', 'https://www.codingninjas.com/studio/problems/if-else-decision-making_8357235', NULL, 'https://youtu.be/EAR7De6Goz4?t=1259'),
(4, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'Switch Case', 'Easy', 'https://practice.geeksforgeeks.org/problems/java-switch-case-statement3529/1', NULL, 'https://practice.geeksforgeeks.org/problems/java-switch-case-statement3529/1', 'https://www.codingninjas.com/studio/problems/switch-case-statement_8357244', NULL, 'https://youtu.be/EAR7De6Goz4'),
(5, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'What are arrays, strings?', 'Easy', 'https://youtu.be/EAR7De6Goz4?t=2415', NULL, NULL, NULL, NULL, 'https://youtu.be/EAR7De6Goz4?t=2415'),
(6, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'For loops', 'Easy', 'https://www.codingninjas.com/studio/problems/nth-fibonacci-number_74156', NULL, NULL, 'https://www.codingninjas.com/studio/problems/nth-fibonacci-number_74156', NULL, 'https://youtu.be/EAR7De6Goz4?t=3096'),
(7, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'While loops', 'Easy', 'https://practice.geeksforgeeks.org/problems/while-loop-printtable-java/1', NULL, 'https://practice.geeksforgeeks.org/problems/while-loop-printtable-java/1', 'https://www.codingninjas.com/studio/problems/sum-of-even-odd_624650', NULL, 'https://youtu.be/EAR7De6Goz4?t=3459'),
(8, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'Functions (Pass by Reference and Value)', 'Easy', 'https://www.geeksforgeeks.org/problems/pass-by-reference-and-value/1', NULL, 'https://www.geeksforgeeks.org/problems/pass-by-reference-and-value/1', 'https://www.codingninjas.com/codestudio/problems/fa-1-ece_4606261', NULL, 'https://youtu.be/EAR7De6Goz4?t=3677'),
(9, 1, 'Learn the basics', 1, 'Things to Know in C++/Java/Python or any language', 'Theory with examples', 'Easy', 'https://youtu.be/FPu9Uld7W-E', NULL, NULL, NULL, NULL, 'https://youtu.be/FPu9Uld7W-E'),
(10, 1, 'Learn the basics', 2, 'Build-up Logical Thinking', 'Easy and Medium', 'Easy', 'https://www.youtube.com/watch?v=tNm_NNSB3_w&list=PLgUwDviBIf0oF6QL8m22w1hIDC1vJ_BHz&index=3', NULL, NULL, NULL, NULL, 'https://www.youtube.com/watch?v=tNm_NNSB3_w&list=PLgUwDviBIf0oF6QL8m22w1hIDC1vJ_BHz&index=3'),
(11, 1, 'Learn the basics', 3, 'Learn STL/Java-Collections or similar thing in your language', 'STL', 'Easy', 'https://www.youtube.com/watch?v=RRVYpIET_RU', NULL, 'https://www.youtube.com/watch?v=RRVYpIET_RU', NULL, NULL, 'https://www.youtube.com/watch?v=RRVYpIET_RU'),
(12, 1, 'Learn the basics', 3, 'Learn STL/Java-Collections or similar thing in your language', 'Java Collections', 'Easy', NULL, NULL, NULL, NULL, NULL, NULL),
(13, 1, 'Learn the basics', 4, 'Know Basic Maths', 'Count all Digits of a Number', 'Easy', 'https://practice.geeksforgeeks.org/problems/count-digits5716/1', NULL, 'https://practice.geeksforgeeks.org/problems/count-digits5716/1', 'https://www.codingninjas.com/codestudio/problems/count-digits_8416387', NULL, 'https://youtu.be/1xNbjMdbjug'),
(14, 1, 'Learn the basics', 4, 'Know Basic Maths', 'Reverse a number', 'Easy', 'https://leetcode.com/problems/reverse-integer/', 'https://leetcode.com/problems/reverse-integer/', 'https://www.geeksforgeeks.org/problems/reverse-digit0316/1', 'https://www.naukri.com/code360/problems/reverse-of-a-number_624652', NULL, 'https://youtu.be/1xNbjMdbjug?t=930'),
(15, 1, 'Learn the basics', 4, 'Know Basic Maths', 'Palindrome Number', 'Easy', 'https://leetcode.com/problems/palindrome-number/', 'https://leetcode.com/problems/palindrome-number/', 'https://practice.geeksforgeeks.org/problems/palindrome0746/1', 'https://www.codingninjas.com/studio/problems/palindrome-number_624662', NULL, 'https://youtu.be/1xNbjMdbjug?t=1230'),
(16, 1, 'Learn the basics', 4, 'Know Basic Maths', 'GCD of Two Numbers', 'Easy', 'https://practice.geeksforgeeks.org/problems/lcm-and-gcd4516/1', NULL, 'https://practice.geeksforgeeks.org/problems/lcm-and-gcd4516/1', 'https://www.codingninjas.com/codestudio/problems/hcf-and-lcm_840448', NULL, 'https://youtu.be/1xNbjMdbjug?t=2684'),
(17, 1, 'Learn the basics', 4, 'Know Basic Maths', 'Check if the Number is Armstrong', 'Easy', 'https://leetcode.com/problems/armstrong-number/', 'https://leetcode.com/problems/armstrong-number/', 'https://practice.geeksforgeeks.org/problems/armstrong-numbers2727/1', 'https://www.codingninjas.com/studio/problems/check-armstrong_589', NULL, 'https://youtu.be/1xNbjMdbjug?t=1418'),
(18, 1, 'Learn the basics', 4, 'Know Basic Maths', 'Print all Divisors', 'Easy', 'https://practice.geeksforgeeks.org/problems/sum-of-all-divisors-from-1-to-n4738/1', NULL, 'https://practice.geeksforgeeks.org/problems/sum-of-all-divisors-from-1-to-n4738/1', 'https://www.codingninjas.com/studio/problems/sum-of-all-divisors_8360720', NULL, 'https://youtu.be/1xNbjMdbjug?t=1580'),
(19, 1, 'Learn the basics', 4, 'Know Basic Maths', 'Check for Prime Number', 'Easy', 'https://www.geeksforgeeks.org/problems/prime-number2314/1', NULL, 'https://www.geeksforgeeks.org/problems/prime-number2314/1', 'https://www.codingninjas.com/studio/problems/check-prime_624934', NULL, 'https://youtu.be/1xNbjMdbjug?t=2381'),
(20, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Understand recursion by print something N times', 'Easy', 'https://www.geeksforgeeks.org/problems/print-1-to-n-without-using-loops-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/print-1-to-n-without-using-loops-1587115620/1', 'https://www.codingninjas.com/codestudio/problems/print-1-to-n_628290', NULL, 'https://www.youtube.com/watch?v=yVdKa8dnKiE&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9'),
(21, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Print name N times using recursion', 'Easy', 'https://www.geeksforgeeks.org/problems/print-gfg-n-times/1', NULL, 'https://www.geeksforgeeks.org/problems/print-gfg-n-times/1', 'https://www.codingninjas.com/studio/problems/-print-n-times_8380707', NULL, 'https://www.youtube.com/watch?v=un6PLygfXrA&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=2'),
(22, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Print 1 to N using Recursion', 'Easy', 'https://practice.geeksforgeeks.org/problems/print-1-to-n-without-using-loops-1587115620/1', NULL, 'https://practice.geeksforgeeks.org/problems/print-1-to-n-without-using-loops-1587115620/1', 'https://www.codingninjas.com/codestudio/problems/print-1-to-n_628290', NULL, 'https://www.youtube.com/watch?v=un6PLygfXrA&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=2'),
(23, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Print N to 1 using Recursion', 'Easy', 'https://www.geeksforgeeks.org/problems/print-n-to-1-without-loop/1', NULL, 'https://www.geeksforgeeks.org/problems/print-n-to-1-without-loop/1', 'https://www.codingninjas.com/studio/problems/n-to-1-without-loop_8357243', NULL, 'https://www.youtube.com/watch?v=un6PLygfXrA&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=2'),
(24, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Sum of First N Numbers', 'Easy', 'https://practice.geeksforgeeks.org/problems/sum-of-first-n-terms5843/1', NULL, 'https://practice.geeksforgeeks.org/problems/sum-of-first-n-terms5843/1', 'https://www.codingninjas.com/studio/problems/sum-of-first-n-numbers_8876068', NULL, 'https://www.youtube.com/watch?v=69ZCDFy-OUo&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=3'),
(25, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Factorial of a given number', 'Easy', 'https://practice.geeksforgeeks.org/problems/find-all-factorial-numbers-less-than-or-equal-to-n3548/0', NULL, 'https://practice.geeksforgeeks.org/problems/find-all-factorial-numbers-less-than-or-equal-to-n3548/0', 'https://www.codingninjas.com/studio/problems/factorial-numbers-not-greater-than-n_8365435', NULL, 'https://www.youtube.com/watch?v=69ZCDFy-OUo&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=3'),
(26, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Reverse an array', 'Easy', 'https://practice.geeksforgeeks.org/problems/reverse-an-array/0', NULL, 'https://practice.geeksforgeeks.org/problems/reverse-an-array/0', 'https://www.codingninjas.com/studio/problems/reverse-an-array_8365444', NULL, 'https://www.youtube.com/watch?v=twuC1F6gLI8&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=4'),
(27, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Check if String is Palindrome or Not', 'Easy', 'https://leetcode.com/problems/valid-palindrome/', 'https://leetcode.com/problems/valid-palindrome/', 'https://practice.geeksforgeeks.org/problems/palindrome-string0817/1', 'https://www.codingninjas.com/studio/problems/check-palindrome-recursive_624386', NULL, 'https://www.youtube.com/watch?v=twuC1F6gLI8&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=4'),
(28, 1, 'Learn the basics', 5, 'Learn Basic Recursion', 'Fibonacci Number', 'Easy', 'https://leetcode.com/problems/fibonacci-number/', 'https://leetcode.com/problems/fibonacci-number/', 'https://www.geeksforgeeks.org/problems/print-first-n-fibonacci-numbers1002/1', 'https://www.codingninjas.com/studio/problems/print-fibonacci-series_7421617', NULL, 'https://www.youtube.com/watch?v=kvRjNm4rVBE&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=5'),
(29, 1, 'Learn the basics', 6, 'Learn Basic Hashing', 'Basic Hashing', 'Easy', 'https://www.youtube.com/watch?v=KEs5UyBJ39g', NULL, NULL, NULL, NULL, 'https://www.youtube.com/watch?v=KEs5UyBJ39g'),
(30, 1, 'Learn the basics', 6, 'Learn Basic Hashing', 'Counting Frequencies of Array Elements', 'Easy', 'https://practice.geeksforgeeks.org/problems/frequency-of-array-elements-1587115620/0', NULL, 'https://practice.geeksforgeeks.org/problems/frequency-of-array-elements-1587115620/0', 'https://www.codingninjas.com/studio/problems/count-frequency-in-a-range_8365446', NULL, NULL),
(31, 1, 'Learn the basics', 6, 'Learn Basic Hashing', 'Highest Occurring Element in an Array', 'Easy', 'https://leetcode.com/problems/frequency-of-the-most-frequent-element/', 'https://leetcode.com/problems/frequency-of-the-most-frequent-element/', 'https://www.geeksforgeeks.org/problems/top-k-frequent-elements-in-array/1', 'https://www.codingninjas.com/studio/problems/k-most-occurrent-numbers_625382', NULL, NULL),
(32, 2, 'Learn Important Sorting Techniques', 1, 'Sorting-I', 'Selection Sort', 'Easy', 'https://www.geeksforgeeks.org/problems/selection-sort/1', NULL, 'https://www.geeksforgeeks.org/problems/selection-sort/1', 'https://www.codingninjas.com/studio/problems/selection-sort_624469', NULL, 'https://youtu.be/HGk_ypEuS24?t=167'),
(33, 2, 'Learn Important Sorting Techniques', 1, 'Sorting-I', 'Bubble Sort', 'Easy', 'https://www.geeksforgeeks.org/problems/bubble-sort/1', NULL, 'https://www.geeksforgeeks.org/problems/bubble-sort/1', 'https://www.codingninjas.com/studio/problems/bubble-sort_624380', NULL, 'https://youtu.be/HGk_ypEuS24?t=1061'),
(34, 2, 'Learn Important Sorting Techniques', 1, 'Sorting-I', 'Insertion Sorting', 'Easy', 'https://www.geeksforgeeks.org/problems/insertion-sort/0', NULL, 'https://www.geeksforgeeks.org/problems/insertion-sort/0', 'https://www.codingninjas.com/studio/problems/insertion-sort_624381', NULL, 'https://youtu.be/HGk_ypEuS24?t=1900'),
(35, 2, 'Learn Important Sorting Techniques', 2, 'Sorting-II', 'Merge Sorting', 'Medium', 'https://www.geeksforgeeks.org/problems/merge-sort/1', NULL, 'https://www.geeksforgeeks.org/problems/merge-sort/1', 'https://www.codingninjas.com/studio/problems/merge-sort_5846', NULL, 'https://youtu.be/ogjf7ORKfd8'),
(36, 2, 'Learn Important Sorting Techniques', 2, 'Sorting-II', 'Recursive Bubble Sort', 'Easy', 'https://www.geeksforgeeks.org/problems/bubble-sort/1', NULL, 'https://www.geeksforgeeks.org/problems/bubble-sort/1', 'https://www.codingninjas.com/studio/problems/bubble-sort_624380', NULL, NULL),
(37, 2, 'Learn Important Sorting Techniques', 2, 'Sorting-II', 'Recursive Insertion Sort', 'Easy', 'https://www.geeksforgeeks.org/problems/insertion-sort/1', NULL, 'https://www.geeksforgeeks.org/problems/insertion-sort/1', 'https://www.codingninjas.com/studio/problems/insertion-sort_624381', NULL, NULL),
(38, 2, 'Learn Important Sorting Techniques', 2, 'Sorting-II', 'Quick Sorting', 'Easy', 'https://www.geeksforgeeks.org/problems/quick-sort/1', NULL, 'https://www.geeksforgeeks.org/problems/quick-sort/1', 'https://www.codingninjas.com/studio/problems/quick-sort_5844', NULL, 'https://youtu.be/WIrA4YexLRQ'),
(39, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Largest Element', 'Easy', 'https://www.geeksforgeeks.org/problems/largest-element-in-array4009/0', NULL, 'https://www.geeksforgeeks.org/problems/largest-element-in-array4009/0', 'https://www.codingninjas.com/codestudio/problems/largest-element-in-the-array-largest-element-in-the-array_5026279', NULL, 'https://youtu.be/37E9ckMDdTk?t=526'),
(40, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Second Largest Element', 'Easy', 'https://www.geeksforgeeks.org/problems/second-largest3735/1', NULL, 'https://www.geeksforgeeks.org/problems/second-largest3735/1', 'https://www.codingninjas.com/codestudio/problems/ninja-and-the-second-order-elements_6581960', NULL, 'https://youtu.be/37E9ckMDdTk?t=810'),
(41, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Check if the Array is Sorted II', 'Easy', 'https://leetcode.com/problems/check-if-array-is-sorted-and-rotated/', 'https://leetcode.com/problems/check-if-array-is-sorted-and-rotated/', 'https://www.geeksforgeeks.org/problems/check-if-an-array-is-sorted0701/1', 'https://www.codingninjas.com/codestudio/problems/ninja-and-the-sorted-check_6581957', NULL, 'https://youtu.be/37E9ckMDdTk?t=17224'),
(42, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Remove duplicates from Sorted array', 'Easy', 'https://leetcode.com/problems/remove-duplicates-from-sorted-array/', 'https://leetcode.com/problems/remove-duplicates-from-sorted-array/', 'https://www.geeksforgeeks.org/problems/remove-duplicate-elements-from-sorted-array/1', 'https://www.codingninjas.com/codestudio/problems/remove-duplicates-from-sorted-array_1102307', NULL, 'https://youtu.be/37E9ckMDdTk?t=1887'),
(43, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Left Rotate Array by One', 'Easy', 'https://leetcode.com/problems/rotate-array/', 'https://leetcode.com/problems/rotate-array/', 'https://www.geeksforgeeks.org/problems/quick-left-rotation3806/1', 'https://www.codingninjas.com/codestudio/problems/left-rotate-an-array-by-one_5026278', NULL, 'https://youtu.be/wvcQg43_V8U?t=61'),
(44, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Left Rotate Array by K Places', 'Easy', 'https://leetcode.com/problems/rotate-array/', 'https://leetcode.com/problems/rotate-array/', 'https://www.geeksforgeeks.org/problems/reversal-algorithm5340/1', 'https://www.codingninjas.com/codestudio/problems/rotate-array_1230543', NULL, 'https://youtu.be/wvcQg43_V8U?t=485'),
(45, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Move Zeros to End', 'Easy', 'https://leetcode.com/problems/move-zeroes/', 'https://leetcode.com/problems/move-zeroes/', 'https://www.geeksforgeeks.org/problems/move-all-zeroes-to-end-of-array0751/1', 'https://www.codingninjas.com/codestudio/problems/ninja-and-the-zero-s_6581958', NULL, 'https://youtu.be/wvcQg43_V8U?t=1633'),
(46, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Linear Search', 'Easy', 'https://www.geeksforgeeks.org/problems/search-an-element-in-an-array-1587115621/1', NULL, 'https://www.geeksforgeeks.org/problems/search-an-element-in-an-array-1587115621/1', 'https://www.codingninjas.com/codestudio/problems/linear-search_6922070', NULL, 'https://youtu.be/wvcQg43_V8U?t=2465'),
(47, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Union of two sorted arrays', 'Easy', 'https://www.geeksforgeeks.org/problems/union-of-two-sorted-arrays-1587115621/1', NULL, 'https://www.geeksforgeeks.org/problems/union-of-two-sorted-arrays-1587115621/1', 'https://www.codingninjas.com/codestudio/problems/sorted-array_6613259', NULL, 'https://youtu.be/wvcQg43_V8U?t=2584'),
(48, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Find missing number', 'Easy', 'https://leetcode.com/problems/missing-number/', 'https://leetcode.com/problems/missing-number/', 'https://www.geeksforgeeks.org/problems/missing-number-in-array1416/1', 'https://www.naukri.com/code360/problems/missing-number_6680467', NULL, NULL),
(49, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Maximum Consecutive Ones', 'Easy', 'https://leetcode.com/problems/max-consecutive-ones/', 'https://leetcode.com/problems/max-consecutive-ones/', 'https://www.geeksforgeeks.org/problems/max-consecutive-one/1', 'https://www.naukri.com/code360/problems/maximum-consecutive-ones_3843993', NULL, 'https://youtu.be/bYWLJb3vCWY?t=1124'),
(50, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Find the number that appears once, and other numbers twice.', 'Medium', 'https://leetcode.com/problems/single-number/', 'https://leetcode.com/problems/single-number/', 'https://www.geeksforgeeks.org/problems/element-appearing-once2552/0', 'https://www.codingninjas.com/codestudio/problems/find-the-single-element_6680465', NULL, 'https://youtu.be/bYWLJb3vCWY?t=1369'),
(51, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Longest subarray with given sum K(positives)', 'Medium', 'https://practice.geeksforgeeks.org/problems/longest-sub-array-with-sum-k0809/1', NULL, 'https://practice.geeksforgeeks.org/problems/longest-sub-array-with-sum-k0809/1', 'https://www.codingninjas.com/codestudio/problems/longest-subarray-with-sum-k_6682399', NULL, 'https://www.youtube.com/watch?v=frf7qxiN2qU&feature=youtu.be'),
(52, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 1, 'Easy', 'Longest subarray with sum K', 'Medium', 'https://practice.geeksforgeeks.org/problems/longest-sub-array-with-sum-k0809/1', NULL, 'https://practice.geeksforgeeks.org/problems/longest-sub-array-with-sum-k0809/1', 'https://www.codingninjas.com/studio/problems/longest-subarray-with-sum-k_5713505', NULL, 'https://youtu.be/frf7qxiN2qU'),
(53, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Two Sum', 'Easy', 'https://leetcode.com/problems/two-sum/', 'https://leetcode.com/problems/two-sum/', 'https://www.geeksforgeeks.org/problems/find-all-pairs-whose-sum-is-x5808/1', 'https://www.naukri.com/code360/problems/two-sum_839653', NULL, 'https://youtu.be/UXDSeD9mN-k'),
(54, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Sort an array of 0''s 1''s and 2''s', 'Medium', 'https://leetcode.com/problems/sort-colors/', 'https://leetcode.com/problems/sort-colors/', 'https://www.geeksforgeeks.org/problems/sort-an-array-of-0s-1s-and-2s4231/1', 'https://www.codingninjas.com/codestudio/problems/sort-an-array-of-0s-1s-and-2s_892977', NULL, 'https://youtu.be/tp8JIuCXBaU'),
(55, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Majority Element-I', 'Easy', 'https://leetcode.com/problems/majority-element/', 'https://leetcode.com/problems/majority-element/', 'https://www.geeksforgeeks.org/problems/majority-element-1587115620/1', 'https://www.codingninjas.com/codestudio/problems/majority-element_6783241', NULL, 'https://youtu.be/nP_ns3uSh80'),
(56, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Kadane''s Algorithm, maximum subarray sum', 'Medium', 'https://leetcode.com/problems/maximum-subarray/', 'https://leetcode.com/problems/maximum-subarray/', 'https://www.geeksforgeeks.org/problems/kadanes-algorithm-1587115620/0', 'https://www.codingninjas.com/codestudio/problems/maximum-subarray-sum_630526', NULL, 'https://youtu.be/AHZpyENo7k4?si=QJpof4R1hHokm1hw'),
(57, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Print subarray with maximum subarray sum (extended version of above problem)', 'Medium', 'https://youtu.be/AHZpyENo7k4', NULL, NULL, NULL, NULL, 'https://youtu.be/AHZpyENo7k4'),
(58, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Stock Buy and Sell', 'Medium', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock/', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock/', 'https://www.geeksforgeeks.org/problems/buy-stock-2/1', 'https://www.codingninjas.com/codestudio/problems/best-time-to-buy-and-sell-stock_6194560', NULL, 'https://youtu.be/excAOvwF_Wk'),
(59, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Rearrange array elements by sign', 'Medium', 'https://leetcode.com/problems/rearrange-array-elements-by-sign/', 'https://leetcode.com/problems/rearrange-array-elements-by-sign/', 'https://www.geeksforgeeks.org/problems/array-of-alternate-ve-and-ve-nos1401/1', 'https://www.codingninjas.com/codestudio/problems/alternate-numbers_6783445', NULL, 'https://youtu.be/h4aBagy4Uok'),
(60, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Next Permutation', 'Medium', 'https://leetcode.com/problems/next-permutation/', 'https://leetcode.com/problems/next-permutation/', 'https://www.geeksforgeeks.org/problems/next-permutation5226/1', 'https://www.codingninjas.com/codestudio/problems/next-greater-permutation_6929564', NULL, 'https://youtu.be/JDOXKqF60RQ'),
(61, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Leaders in an Array', 'Medium', 'https://www.geeksforgeeks.org/problems/leaders-in-an-array-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/leaders-in-an-array-1587115620/1', 'https://www.codingninjas.com/codestudio/problems/superior-elements_6783446', NULL, 'https://youtu.be/cHrH9CQ8pmY'),
(62, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Longest Consecutive Sequence in an Array', 'Medium', 'https://leetcode.com/problems/longest-consecutive-sequence/', 'https://leetcode.com/problems/longest-consecutive-sequence/', 'https://www.geeksforgeeks.org/problems/longest-consecutive-subsequence2449/0', 'https://www.codingninjas.com/codestudio/problems/longest-successive-elements_6811740', NULL, 'https://youtu.be/oO5uLE7EUlM'),
(63, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Set Matrix Zeroes', 'Medium', 'https://leetcode.com/problems/set-matrix-zeroes/', 'https://leetcode.com/problems/set-matrix-zeroes/', 'https://www.geeksforgeeks.org/problems/set-matrix-zeroes/1', 'https://www.codingninjas.com/codestudio/problems/zero-matrix_1171153', NULL, 'https://youtu.be/N0MgLvceX7M'),
(64, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Rotate matrix by 90 degrees', 'Medium', 'https://leetcode.com/problems/rotate-image/', 'https://leetcode.com/problems/rotate-image/', 'https://www.geeksforgeeks.org/problems/rotate-by-90-degree-1587115621/1', 'https://www.codingninjas.com/codestudio/problems/rotate-the-matrix_6825090', NULL, 'https://youtu.be/Z0R2u6gd3GU'),
(65, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Print the matrix in spiral manner', 'Medium', 'https://leetcode.com/problems/spiral-matrix/', 'https://leetcode.com/problems/spiral-matrix/', 'https://www.geeksforgeeks.org/problems/spiral-matrix--141631/1', 'https://www.codingninjas.com/codestudio/problems/spiral-matrix_6922069', NULL, 'https://youtu.be/3Zv-s9UUrFM'),
(66, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 2, 'Medium', 'Count subarrays with given sum', 'Medium', 'https://leetcode.com/problems/subarray-sum-equals-k/', 'https://leetcode.com/problems/subarray-sum-equals-k/', 'https://www.geeksforgeeks.org/problems/subarrays-with-sum-k/1', 'https://www.codingninjas.com/studio/problems/subarray-sums-i_1467103', NULL, 'https://www.youtube.com/watch?v=xvNwoz-ufXA&list=PLgUwDviBIf0oF6QL8m22w1hIDC1vJ_BHz&index=32'),
(67, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Pascal''s Triangle I', 'Easy', 'https://leetcode.com/problems/pascals-triangle/', 'https://leetcode.com/problems/pascals-triangle/', 'https://www.geeksforgeeks.org/problems/pascal-triangle0652/1', 'https://www.codingninjas.com/codestudio/problems/print-pascal-s-triangle_6917910', NULL, 'https://youtu.be/bR7mQgwQ_o8'),
(68, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Majority Element-II', 'Hard', 'https://leetcode.com/problems/majority-element-ii/', 'https://leetcode.com/problems/majority-element-ii/', NULL, 'https://www.codingninjas.com/codestudio/problems/majority-element_6915220', NULL, 'https://youtu.be/vwZj1K0e9U8'),
(69, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', '3 Sum', 'Medium', 'https://leetcode.com/problems/3sum/', 'https://leetcode.com/problems/3sum/', 'https://www.geeksforgeeks.org/problems/three-sum/1', 'https://www.codingninjas.com/codestudio/problems/three-sum_6922132', NULL, 'https://youtu.be/DhFh8Kw7ymk'),
(70, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', '4 Sum', 'Medium', 'https://leetcode.com/problems/4sum/', 'https://leetcode.com/problems/4sum/', 'https://www.geeksforgeeks.org/problems/find-all-four-sum-numbers1732/1', 'https://www.codingninjas.com/codestudio/problems/4sum_5713771', NULL, 'https://youtu.be/eD95WRfh81c'),
(71, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Largest Subarray with Sum 0', 'Medium', 'https://www.geeksforgeeks.org/problems/largest-subarray-with-0-sum/1', NULL, 'https://www.geeksforgeeks.org/problems/largest-subarray-with-0-sum/1', 'https://www.codingninjas.com/codestudio/problems/longest-subarray-with-zero-sum_6783450', NULL, 'https://www.youtube.com/watch?v=xmguZ6GbatA&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=23'),
(72, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Count subarrays with given xor K', 'Hard', 'https://www.geeksforgeeks.org/problems/count-subarray-with-given-xor/1', NULL, 'https://www.geeksforgeeks.org/problems/count-subarray-with-given-xor/1', 'https://www.codingninjas.com/codestudio/problems/subarrays-with-xor-k_6826258', NULL, 'https://youtu.be/eZr-6p0B7ME'),
(73, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Merge Overlapping Subintervals', 'Medium', 'https://leetcode.com/problems/merge-intervals/', 'https://leetcode.com/problems/merge-intervals/', 'https://www.geeksforgeeks.org/problems/overlapping-intervals--170633/1', 'https://www.codingninjas.com/codestudio/problems/merge-all-overlapping-intervals_6783452', NULL, 'https://youtu.be/IexN60k62jo'),
(74, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Merge two sorted arrays without extra space', 'Medium', 'https://leetcode.com/problems/merge-sorted-array/', 'https://leetcode.com/problems/merge-sorted-array/', 'https://www.geeksforgeeks.org/problems/merge-two-sorted-arrays-1587115620/1', 'https://www.codingninjas.com/codestudio/problems/merge-two-sorted-arrays-without-extra-space_6898839', NULL, 'https://youtu.be/n7uwj04E0I4'),
(75, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Find the repeating and missing number', 'Hard', 'https://www.geeksforgeeks.org/problems/find-missing-and-repeating2512/1', NULL, 'https://www.geeksforgeeks.org/problems/find-missing-and-repeating2512/1', 'https://www.codingninjas.com/codestudio/problems/missing-and-repeating-numbers_6828164', NULL, 'https://youtu.be/2D0D8HE6uak'),
(76, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Count Inversions', 'Hard', 'https://www.geeksforgeeks.org/problems/inversion-of-array-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/inversion-of-array-1587115620/1', 'https://www.codingninjas.com/codestudio/problems/number-of-inversions_6840276', NULL, 'https://youtu.be/AseUmwVNaoY'),
(77, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Reverse Pairs', 'Hard', 'https://leetcode.com/problems/reverse-pairs/', 'https://leetcode.com/problems/reverse-pairs/', 'https://www.geeksforgeeks.org/problems/count-reverse-pairs/1', 'https://www.naukri.com/code360/problems/reverse-pairs_1112652', NULL, 'https://youtu.be/0e4bZaP3MDI'),
(78, 3, 'Solve Problems on Arrays [Easy -> Medium -> Hard]', 3, 'Hard', 'Maximum Product Subarray in an Array', 'Hard', 'https://leetcode.com/problems/maximum-product-subarray/', 'https://leetcode.com/problems/maximum-product-subarray/', 'https://www.geeksforgeeks.org/problems/maximum-product-subarray3604/0', 'https://www.codingninjas.com/codestudio/problems/subarray-with-maximum-product_6890008', NULL, 'https://www.youtube.com/watch?v=hnswaLJvr6g'),
(79, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Search X in sorted array', 'Easy', 'https://leetcode.com/problems/binary-search/', 'https://leetcode.com/problems/binary-search/', 'https://www.geeksforgeeks.org/problems/binary-search-1587115620/1', 'https://www.codingninjas.com/codestudio/problems/binary-search_972', NULL, 'https://youtu.be/MHf6awe89xw'),
(80, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Lower Bound', 'Easy', 'https://www.geeksforgeeks.org/problems/floor-in-a-sorted-array-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/floor-in-a-sorted-array-1587115620/1', 'https://www.codingninjas.com/codestudio/problems/lower-bound_8165382', NULL, 'https://youtu.be/6zhGS79oQ4k'),
(81, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Upper Bound', 'Easy', 'https://www.geeksforgeeks.org/problems/ceil-in-a-sorted-array/1', NULL, 'https://www.geeksforgeeks.org/problems/ceil-in-a-sorted-array/1', 'https://www.codingninjas.com/studio/problems/implement-upper-bound_8165383', NULL, 'https://youtu.be/6zhGS79oQ4k'),
(82, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Search insert position', 'Easy', 'https://leetcode.com/problems/search-insert-position/', 'https://leetcode.com/problems/search-insert-position/', 'https://www.geeksforgeeks.org/problems/search-insert-position-of-k-in-a-sorted-array/1', 'https://www.codingninjas.com/codestudio/problems/algorithm-to-find-best-insert-position-in-sorted-array_839813', NULL, 'https://youtu.be/6zhGS79oQ4k'),
(83, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Floor and Ceil in Sorted Array', 'Easy', 'https://www.geeksforgeeks.org/problems/ceil-the-floor2802/1', NULL, 'https://www.geeksforgeeks.org/problems/ceil-the-floor2802/1', 'https://www.codingninjas.com/studio/problems/ceiling-in-a-sorted-array_1825401', NULL, 'https://www.youtube.com/watch?v=6zhGS79oQ4k&list=PLgUwDviBIf0pMFMWuuvDNMAkoQFi-h0ZF&index=3'),
(84, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'First and last occurrence', 'Easy', 'https://leetcode.com/problems/find-first-and-last-position-of-element-in-sorted-array/', 'https://leetcode.com/problems/find-first-and-last-position-of-element-in-sorted-array/', 'https://www.geeksforgeeks.org/problems/first-and-last-occurrences-of-x3116/1', 'https://www.codingninjas.com/codestudio/problems/first-and-last-position-of-an-element-in-sorted-array_1082549', NULL, 'https://youtu.be/hjR1IYVx9lY'),
(85, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Count Occurrences in a Sorted Array', 'Easy', 'https://www.geeksforgeeks.org/problems/number-of-occurrence2259/1', NULL, 'https://www.geeksforgeeks.org/problems/number-of-occurrence2259/1', 'https://www.codingninjas.com/codestudio/problems/occurrence-of-x-in-a-sorted-array_630456', NULL, 'https://youtu.be/hjR1IYVx9lY'),
(86, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Search in rotated sorted array-I', 'Medium', 'https://leetcode.com/problems/search-in-rotated-sorted-array/', 'https://leetcode.com/problems/search-in-rotated-sorted-array/', 'https://www.geeksforgeeks.org/problems/search-in-a-rotated-array4618/1', 'https://www.codingninjas.com/codestudio/problems/search-in-rotated-sorted-array_1082554', NULL, 'https://www.youtube.com/watch?v=r3pMQ8-Ad5s&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=64'),
(87, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Search in rotated sorted array-II', 'Hard', 'https://leetcode.com/problems/search-in-rotated-sorted-array-ii/', 'https://leetcode.com/problems/search-in-rotated-sorted-array-ii/', 'https://www.geeksforgeeks.org/problems/search-in-rotated-array-2/1', 'https://www.codingninjas.com/codestudio/problems/search-in-a-rotated-sorted-array-ii_7449547', NULL, 'https://youtu.be/w2G2W8l__pc'),
(88, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Find minimum in Rotated Sorted Array', 'Easy', 'https://leetcode.com/problems/find-minimum-in-rotated-sorted-array/', 'https://leetcode.com/problems/find-minimum-in-rotated-sorted-array/', 'https://www.geeksforgeeks.org/problems/minimum-element-in-a-sorted-and-rotated-array3611/1', 'https://www.codingninjas.com/codestudio/problems/rotated-array_1093219', NULL, 'https://youtu.be/nhEMDKMB44g'),
(89, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Find out how many times the array is rotated', 'Easy', 'https://www.geeksforgeeks.org/problems/rotation4723/1', NULL, 'https://www.geeksforgeeks.org/problems/rotation4723/1', 'https://www.codingninjas.com/codestudio/problems/rotation_7449070', NULL, 'https://youtu.be/jtSiWTPLwd0'),
(90, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Single element in a Sorted Array', 'Medium', 'https://leetcode.com/problems/single-element-in-a-sorted-array/', 'https://leetcode.com/problems/single-element-in-a-sorted-array/', 'https://www.geeksforgeeks.org/problems/find-the-element-that-appears-once-in-sorted-array0624/1', 'https://www.codingninjas.com/codestudio/problems/unique-element-in-sorted-array_1112654', NULL, 'https://youtu.be/AZOmHuHadxQ'),
(91, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 1, 'BS on 1D Arrays', 'Find peak element', 'Medium', 'https://leetcode.com/problems/find-peak-element/', 'https://leetcode.com/problems/find-peak-element/', 'https://www.geeksforgeeks.org/problems/peak-element/1', 'https://www.codingninjas.com/codestudio/problems/find-peak-element_1081482', NULL, 'https://youtu.be/cXxmbemS6XM'),
(92, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Find square root of a number', 'Medium', 'https://www.geeksforgeeks.org/problems/square-root/0', NULL, 'https://www.geeksforgeeks.org/problems/square-root/0', 'https://www.codingninjas.com/codestudio/problems/square-root-integral_893351', NULL, 'https://youtu.be/Bsv3FPUX_BA'),
(93, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Find Nth root of a number', 'Medium', 'https://www.geeksforgeeks.org/problems/find-nth-root-of-m5843/1', NULL, 'https://www.geeksforgeeks.org/problems/find-nth-root-of-m5843/1', 'https://www.codingninjas.com/codestudio/problems/nth-root-of-m_1062679', NULL, 'https://www.youtube.com/watch?v=WjpswYrS2nY&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=62'),
(94, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Koko eating bananas', 'Medium', 'https://leetcode.com/problems/koko-eating-bananas/', 'https://leetcode.com/problems/koko-eating-bananas/', 'https://www.geeksforgeeks.org/problems/koko-eating-bananas/1', 'https://www.codingninjas.com/codestudio/problems/minimum-rate-to-eat-bananas_7449064', NULL, 'https://youtu.be/qyfekrNni90'),
(95, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Minimum days to make M bouquets', 'Medium', 'https://leetcode.com/problems/minimum-number-of-days-to-make-m-bouquets/', 'https://leetcode.com/problems/minimum-number-of-days-to-make-m-bouquets/', 'https://www.geeksforgeeks.org/problems/minimum-days-to-make-m-bouquets/1', 'https://www.codingninjas.com/codestudio/problems/rose-garden_2248080', NULL, 'https://youtu.be/TXAuxeYBTdg'),
(96, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Find the smallest divisor', 'Medium', 'https://leetcode.com/problems/find-the-smallest-divisor-given-a-threshold/', 'https://leetcode.com/problems/find-the-smallest-divisor-given-a-threshold/', 'https://www.geeksforgeeks.org/problems/smallest-divisor/1', 'https://www.codingninjas.com/codestudio/problems/smallest-divisor-with-the-given-limit_1755882', NULL, 'https://youtu.be/UvBKTVaG6U8'),
(97, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Capacity to Ship Packages Within D Days', 'Medium', 'https://leetcode.com/problems/capacity-to-ship-packages-within-d-days/', 'https://leetcode.com/problems/capacity-to-ship-packages-within-d-days/', 'https://www.geeksforgeeks.org/problems/capacity-to-ship-packages-within-d-days/1', 'https://www.codingninjas.com/codestudio/problems/capacity-to-ship-packages-within-d-days_1229379', NULL, 'https://youtu.be/MG-Ac4TAvTY'),
(98, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Kth Missing Positive Number', 'Medium', 'https://leetcode.com/problems/kth-missing-positive-number/', 'https://leetcode.com/problems/kth-missing-positive-number/', 'https://www.geeksforgeeks.org/problems/k-th-missing-element3635/1', 'https://www.codingninjas.com/codestudio/problems/kth-missing-element_893215', NULL, 'https://youtu.be/uZ0N_hZpyps'),
(99, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Aggressive Cows', 'Hard', 'https://www.geeksforgeeks.org/problems/aggressive-cows/1', NULL, 'https://www.geeksforgeeks.org/problems/aggressive-cows/1', 'https://www.codingninjas.com/codestudio/problems/aggressive-cows_1082559', NULL, 'https://youtu.be/R_Mfw4ew-Vo'),
(100, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Book Allocation Problem', 'Hard', 'https://www.geeksforgeeks.org/problems/allocate-minimum-number-of-pages0937/1', NULL, 'https://www.geeksforgeeks.org/problems/allocate-minimum-number-of-pages0937/1', 'https://www.codingninjas.com/codestudio/problems/allocate-books_1090540', NULL, 'https://www.youtube.com/watch?v=gYmWHvRHu-s&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=69'),
(101, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Split array - largest sum', 'Hard', 'https://leetcode.com/problems/split-array-largest-sum/', 'https://leetcode.com/problems/split-array-largest-sum/', 'https://www.geeksforgeeks.org/problems/split-array-largest-sum--141634/1', 'https://www.codingninjas.com/codestudio/problems/largest-subarray-sum-minimized_7461751', NULL, 'https://www.youtube.com/watch?v=thUd_WJn6wk&list=PLgUwDviBIf0pMFMWuuvDNMAkoQFi-h0ZF&index=20'),
(102, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Painter''s Partition', 'Medium', 'https://www.codingninjas.com/studio/problems/painter-s-partition-problem_1089557', NULL, NULL, 'https://www.codingninjas.com/studio/problems/painter-s-partition-problem_1089557', NULL, 'https://www.youtube.com/watch?v=thUd_WJn6wk&list=PLgUwDviBIf0pMFMWuuvDNMAkoQFi-h0ZF&index=20'),
(103, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Minimize Max Distance to Gas Station', 'Hard', 'https://leetcode.com/problems/minimize-max-distance-to-gas-station/', 'https://leetcode.com/problems/minimize-max-distance-to-gas-station/', 'https://www.geeksforgeeks.org/problems/minimize-max-distance-to-gas-station/1', 'https://www.codingninjas.com/codestudio/problems/minimise-max-distance_7541449', NULL, 'https://www.youtube.com/watch?v=kMSBvlZ-_HA&list=PLgUwDviBIf0pMFMWuuvDNMAkoQFi-h0ZF&index=21'),
(104, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Median of 2 sorted arrays', 'Hard', 'https://leetcode.com/problems/median-of-two-sorted-arrays/', 'https://leetcode.com/problems/median-of-two-sorted-arrays/', 'https://www.geeksforgeeks.org/problems/median-of-2-sorted-arrays-of-different-sizes/1', 'https://www.codingninjas.com/codestudio/problems/median-of-two-sorted-arrays_985294', NULL, 'https://www.youtube.com/watch?v=NTop3VTjmxk&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=65'),
(105, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 2, 'BS on Answers', 'Kth element of 2 sorted arrays', 'Medium', 'https://www.geeksforgeeks.org/problems/k-th-element-of-two-sorted-array1317/1', NULL, 'https://www.geeksforgeeks.org/problems/k-th-element-of-two-sorted-array1317/1', 'https://www.codingninjas.com/codestudio/problems/k-th-element-of-2-sorted-array_1164159', NULL, 'https://youtu.be/D1oDwWCq50g'),
(106, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 3, 'BS on 2D Arrays', 'Find row with maximum 1''s', 'Easy', 'https://www.geeksforgeeks.org/problems/row-with-max-1s0023/1', NULL, 'https://www.geeksforgeeks.org/problems/row-with-max-1s0023/1', 'https://www.codingninjas.com/codestudio/problems/row-of-a-matrix-with-maximum-ones_982768', NULL, 'https://youtu.be/SCz-1TtYxDI'),
(107, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 3, 'BS on 2D Arrays', 'Search in a 2D matrix', 'Hard', 'https://leetcode.com/problems/search-a-2d-matrix/', 'https://leetcode.com/problems/search-a-2d-matrix/', 'https://www.geeksforgeeks.org/problems/search-in-a-matrix17201720/1', 'https://www.codingninjas.com/codestudio/problems/search-in-a-2d-matrix_980531', NULL, 'https://youtu.be/ZYpYur0znng'),
(108, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 3, 'BS on 2D Arrays', 'Search in 2D matrix - II', 'Hard', 'https://leetcode.com/problems/search-a-2d-matrix-ii/', 'https://leetcode.com/problems/search-a-2d-matrix-ii/', 'https://www.geeksforgeeks.org/problems/search-in-a-matrix17201720/1', 'https://www.codingninjas.com/codestudio/problems/search-in-a-sorted-2d-matrix_6917532', NULL, 'https://youtu.be/9ZbB397jU4k'),
(109, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 3, 'BS on 2D Arrays', 'Find Peak Element - II', 'Medium', 'https://leetcode.com/problems/find-a-peak-element-ii/', 'https://leetcode.com/problems/find-a-peak-element-ii/', 'https://www.geeksforgeeks.org/problems/find-the-peak-element-in-a-2d-matrix/1', 'https://www.codingninjas.com/codestudio/problems/find-peak-element_7449073', NULL, 'https://youtu.be/nGGp5XBzC4g?si=WCop5C6Azj5gAELH'),
(110, 4, 'Binary Search [1D, 2D Arrays, Search Space]', 3, 'BS on 2D Arrays', 'Matrix Median', 'Hard', 'https://www.geeksforgeeks.org/problems/median-in-a-row-wise-sorted-matrix1527/1', NULL, 'https://www.geeksforgeeks.org/problems/median-in-a-row-wise-sorted-matrix1527/1', 'https://www.codingninjas.com/codestudio/problems/median-of-a-row-wise-sorted-matrix_1115473', NULL, 'https://youtu.be/Q9wXgdxJq48?si=ScI_0uzJh7yg8nrX'),
(111, 5, 'Strings [Basic and Medium]', 1, 'Basic and Easy String Problems', 'Remove Outermost Parentheses', 'Medium', 'https://leetcode.com/problems/remove-outermost-parentheses/', 'https://leetcode.com/problems/remove-outermost-parentheses/', 'https://www.geeksforgeeks.org/problems/outermost-parentheses/1', 'https://www.codingninjas.com/codestudio/problems/maximum-nesting-depth-of-the-parentheses_8144741', NULL, NULL),
(112, 5, 'Strings [Basic and Medium]', 1, 'Basic and Easy String Problems', 'Reverse words in a given string / Palindrome Check', 'Medium', 'https://leetcode.com/problems/reverse-words-in-a-string/', 'https://leetcode.com/problems/reverse-words-in-a-string/', 'https://www.geeksforgeeks.org/problems/reverse-words-in-a-given-string5459/1', 'https://www.codingninjas.com/studio/problems/reverse-words-in-a-string_696444', NULL, NULL),
(113, 5, 'Strings [Basic and Medium]', 1, 'Basic and Easy String Problems', 'Largest Odd Number in a String', 'Easy', 'https://leetcode.com/problems/largest-odd-number-in-string/', 'https://leetcode.com/problems/largest-odd-number-in-string/', 'https://www.geeksforgeeks.org/problems/largest-odd-number-in-string/1', NULL, NULL, NULL),
(114, 5, 'Strings [Basic and Medium]', 1, 'Basic and Easy String Problems', 'Longest Common Prefix', 'Easy', 'https://leetcode.com/problems/longest-common-prefix/', 'https://leetcode.com/problems/longest-common-prefix/', 'https://www.geeksforgeeks.org/problems/longest-common-prefix-in-an-array5129/1', 'https://www.codingninjas.com/studio/problems/longest-common-prefix_628874', NULL, NULL),
(115, 5, 'Strings [Basic and Medium]', 1, 'Basic and Easy String Problems', 'Isomorphic String', 'Easy', 'https://leetcode.com/problems/isomorphic-strings/', 'https://leetcode.com/problems/isomorphic-strings/', 'https://www.geeksforgeeks.org/problems/isomorphic-strings-1587115620/1', 'https://www.codingninjas.com/studio/problems/isomorphic-strings-_1117636', NULL, NULL),
(116, 5, 'Strings [Basic and Medium]', 1, 'Basic and Easy String Problems', 'Rotate String', 'Easy', 'https://leetcode.com/problems/rotate-string/', 'https://leetcode.com/problems/rotate-string/', 'https://www.geeksforgeeks.org/problems/check-if-strings-are-rotations-of-each-other-or-not-1587115620/1', 'https://www.codingninjas.com/studio/problems/check-if-one-string-is-a-rotation-of-another-string_1115683', NULL, NULL),
(117, 5, 'Strings [Basic and Medium]', 1, 'Basic and Easy String Problems', 'Check if two strings are anagram of each other', 'Easy', 'https://leetcode.com/problems/valid-anagram/', 'https://leetcode.com/problems/valid-anagram/', 'https://www.geeksforgeeks.org/problems/anagram-1587115620/1', 'https://www.codingninjas.com/studio/problems/anagram-pairs_626517', NULL, NULL),
(118, 5, 'Strings [Basic and Medium]', 2, 'Medium String Problems', 'Sort Characters by Frequency', 'Easy', 'https://leetcode.com/problems/sort-characters-by-frequency/', 'https://leetcode.com/problems/sort-characters-by-frequency/', 'https://www.geeksforgeeks.org/problems/sorting-elements-of-an-array-by-frequency/0', 'https://www.codingninjas.com/studio/problems/sorting-characters-by-frequency_1263699', NULL, NULL),
(119, 5, 'Strings [Basic and Medium]', 2, 'Medium String Problems', 'Maximum Nesting Depth of the Parentheses', 'Medium', 'https://leetcode.com/problems/maximum-nesting-depth-of-the-parentheses/', 'https://leetcode.com/problems/maximum-nesting-depth-of-the-parentheses/', 'https://www.geeksforgeeks.org/problems/maximum-nesting-depth-of-the-parentheses/1', 'https://www.naukri.com/code360/problems/maximum-nesting-depth-of-the-parentheses_8144741', NULL, NULL),
(120, 5, 'Strings [Basic and Medium]', 2, 'Medium String Problems', 'Roman to Integer', 'Medium', 'https://leetcode.com/problems/roman-to-integer/', 'https://leetcode.com/problems/roman-to-integer/', 'https://www.geeksforgeeks.org/problems/roman-number-to-integer3201/1', 'https://www.codingninjas.com/studio/problems/roman-numeral-to-integer_981308', NULL, NULL),
(121, 5, 'Strings [Basic and Medium]', 2, 'Medium String Problems', 'String to Integer (atoi)', 'Medium', 'https://leetcode.com/problems/string-to-integer-atoi/', 'https://leetcode.com/problems/string-to-integer-atoi/', 'https://www.geeksforgeeks.org/problems/implement-atoi/1', 'https://www.codingninjas.com/studio/problems/implement-atoi-function_981270', NULL, NULL),
(122, 5, 'Strings [Basic and Medium]', 2, 'Medium String Problems', 'Count Number of Substrings', 'Easy', 'https://www.geeksforgeeks.org/problems/count-number-of-substrings4528/1', NULL, 'https://www.geeksforgeeks.org/problems/count-number-of-substrings4528/1', 'https://www.codingninjas.com/studio/problems/count-with-k-different-characters_1214627', NULL, NULL),
(123, 5, 'Strings [Basic and Medium]', 2, 'Medium String Problems', 'Longest Palindromic Substring', 'Medium', 'https://leetcode.com/problems/longest-palindromic-substring/', 'https://leetcode.com/problems/longest-palindromic-substring/', 'https://www.geeksforgeeks.org/problems/longest-palindrome-in-a-string3411/1', 'https://www.naukri.com/code360/problems/longest-palindromic-substring_758900', NULL, NULL),
(124, 5, 'Strings [Basic and Medium]', 2, 'Medium String Problems', 'Sum of Beauty of All Substrings', 'Medium', 'https://leetcode.com/problems/sum-of-beauty-of-all-substrings/', 'https://leetcode.com/problems/sum-of-beauty-of-all-substrings/', 'https://www.geeksforgeeks.org/problems/sum-of-beauty-of-all-substrings-1662962118/1%5C', 'https://www.codingninjas.com/studio/problems/sum-of-beauty-of-all-substrings_8143656', NULL, NULL),
(125, 5, 'Strings [Basic and Medium]', 2, 'Medium String Problems', 'Reverse every word in a string', 'Medium', 'https://leetcode.com/problems/reverse-words-in-a-string/', 'https://leetcode.com/problems/reverse-words-in-a-string/', 'https://practice.geeksforgeeks.org/problems/reverse-words-in-a-given-string5459/1', 'https://www.codingninjas.com/codestudio/problems/reverse-words_7037425', NULL, NULL),
(126, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 1, 'Learn 1D LinkedList', 'Introduction to Singly LinkedList', 'Easy', 'https://www.geeksforgeeks.org/problems/introduction-to-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/introduction-to-linked-list/1', 'https://www.codingninjas.com/studio/problems/introduction-to-linked-list_8144737', NULL, 'https://youtu.be/Nq7ok-OyEpg?si=9PR1o8OPRWil7fRA'),
(127, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 1, 'Learn 1D LinkedList', 'Insertion at the head of Linked List', 'Easy', 'https://www.geeksforgeeks.org/problems/linked-list-insertion-1587115620/0', NULL, 'https://www.geeksforgeeks.org/problems/linked-list-insertion-1587115620/0', 'https://www.codingninjas.com/studio/problems/insert-node-at-the-beginning_8144739', NULL, 'https://youtu.be/VaECK03Dz-g?si=vHSwdf9jhE05adKM&t=1934'),
(128, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 1, 'Learn 1D LinkedList', 'Deletion of the head of LL', 'Easy', 'https://leetcode.com/problems/delete-node-in-a-linked-list/', 'https://leetcode.com/problems/delete-node-in-a-linked-list/', 'https://www.geeksforgeeks.org/problems/delete-a-node-in-single-linked-list/1', 'https://www.codingninjas.com/studio/problems/delete-node-of-linked-list_8160463', NULL, 'https://youtu.be/VaECK03Dz-g?si=CRaBHbOo2bHFbOT5'),
(129, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 1, 'Learn 1D LinkedList', 'Find the length of the Linked List', 'Easy', 'https://www.geeksforgeeks.org/problems/count-nodes-of-linked-list/0', NULL, 'https://www.geeksforgeeks.org/problems/count-nodes-of-linked-list/0', 'https://www.codingninjas.com/studio/problems/count-nodes-of-linked-list_5884', NULL, 'https://youtu.be/Nq7ok-OyEpg?si=xqQbukLfo2oZ6C6s&t=2240'),
(130, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 1, 'Learn 1D LinkedList', 'Search in Linked List', 'Medium', 'https://www.geeksforgeeks.org/problems/search-in-linked-list-1664434326/1', NULL, 'https://www.geeksforgeeks.org/problems/search-in-linked-list-1664434326/1', 'https://www.codingninjas.com/studio/problems/search-in-a-linked-list_975381', NULL, 'https://youtu.be/Nq7ok-OyEpg?si=WNXcIaXZ_B6cNq0s&t=2524'),
(131, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 2, 'Learn Doubly LinkedList', 'Introduction to Doubly LL', 'Easy', 'https://www.geeksforgeeks.org/problems/introduction-to-doubly-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/introduction-to-doubly-linked-list/1', 'https://www.codingninjas.com/studio/problems/introduction-to-doubly-linked-list_8160413', NULL, 'https://youtu.be/0eKMU10uEDI?si=uDnoj_C5ghEpNLvP'),
(132, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 2, 'Learn Doubly LinkedList', 'Insert node before head in Doubly Linked List', 'Easy', 'https://www.geeksforgeeks.org/problems/insert-a-node-in-doubly-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/insert-a-node-in-doubly-linked-list/1', 'https://www.codingninjas.com/studio/problems/insert-at-end-of-doubly-linked-list_8160464', NULL, 'https://youtu.be/0eKMU10uEDI?si=J5a0pQTosimcO_aA&t=2684'),
(133, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 2, 'Learn Doubly LinkedList', 'Delete head of Doubly Linked List', 'Easy', 'https://www.geeksforgeeks.org/problems/delete-node-in-doubly-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/delete-node-in-doubly-linked-list/1', 'https://www.codingninjas.com/studio/problems/delete-last-node-of-a-doubly-linked-list_8160469', NULL, 'https://youtu.be/0eKMU10uEDI?si=sE7jqrW46lfRHVLd&t=853'),
(134, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 2, 'Learn Doubly LinkedList', 'Reverse a Doubly Linked List', 'Medium', 'https://www.geeksforgeeks.org/problems/reverse-a-doubly-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/reverse-a-doubly-linked-list/1', 'https://www.codingninjas.com/studio/problems/reverse-a-doubly-linked-list_1116098', NULL, 'https://youtu.be/u3WUW2qe6ww?si=96Wwlju72IvmzkxE'),
(135, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Middle of a LinkedList [TortoiseHare Method]', 'Easy', 'https://leetcode.com/problems/middle-of-the-linked-list/', 'https://leetcode.com/problems/middle-of-the-linked-list/', 'https://www.geeksforgeeks.org/problems/finding-middle-element-in-a-linked-list/1', 'https://www.codingninjas.com/studio/problems/middle-of-linked-list_973250', NULL, 'https://youtu.be/7LjQ57RqgEc?si=ir_rRDio38rhamU_'),
(136, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Reverse a LinkedList [Iterative]', 'Medium', 'https://leetcode.com/problems/reverse-linked-list/', 'https://leetcode.com/problems/reverse-linked-list/', 'https://www.geeksforgeeks.org/problems/reverse-a-linked-list/1', 'https://www.codingninjas.com/studio/problems/reverse-linked-list_920513', NULL, 'https://youtu.be/D2vI2DNJGd8?si=RCaLSx01qR21IBdh'),
(137, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Reverse a LL', 'Medium', 'https://leetcode.com/problems/reverse-linked-list/', 'https://leetcode.com/problems/reverse-linked-list/', 'https://www.geeksforgeeks.org/problems/reverse-a-linked-list/1', 'https://www.codingninjas.com/studio/problems/reverse-linked-list_920513', NULL, 'https://youtu.be/D2vI2DNJGd8?si=RCaLSx01qR21IBdh'),
(138, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Detect a loop in LL', 'Medium', 'https://leetcode.com/problems/linked-list-cycle/', 'https://leetcode.com/problems/linked-list-cycle/', 'https://www.geeksforgeeks.org/problems/detect-loop-in-linked-list/1', 'https://www.codingninjas.com/studio/problems/cycle-detection-in-a-singly-linked-list_628974', NULL, 'https://youtu.be/wiOo4DC5GGA?si=zagt6O6tFXc4_3cx'),
(139, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Find the starting point in LL', 'Medium', 'https://leetcode.com/problems/linked-list-cycle-ii/', 'https://leetcode.com/problems/linked-list-cycle-ii/', NULL, 'https://www.codingninjas.com/studio/problems/linked-list-cycle-ii_1112628', NULL, 'https://youtu.be/2Kd0KKmmHFc?si=7UreDPRjRvapeVB0'),
(140, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Length of loop in LL', 'Medium', 'https://www.geeksforgeeks.org/problems/find-length-of-loop/1', NULL, 'https://www.geeksforgeeks.org/problems/find-length-of-loop/1', 'https://www.codingninjas.com/studio/problems/find-length-of-loop_8160455', NULL, 'https://youtu.be/I4g1qbkTPus?si=ONktpqewvx57T8pF'),
(141, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Check if LL is palindrome or not', 'Medium', 'https://leetcode.com/problems/palindrome-linked-list/', 'https://leetcode.com/problems/palindrome-linked-list/', 'https://www.geeksforgeeks.org/problems/check-if-linked-list-is-pallindrome/1', 'https://www.codingninjas.com/studio/problems/check-if-linked-list-is-palindrome_985248', NULL, 'https://youtu.be/lRY_G-u_8jk?si=BpM8hRYvXSYyjl-G'),
(142, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Segregate odd and even nodes in Linked List', 'Medium', 'https://leetcode.com/problems/odd-even-linked-list/', 'https://leetcode.com/problems/odd-even-linked-list/', 'https://www.geeksforgeeks.org/problems/segregate-even-and-odd-nodes-in-a-linked-list5035/1', 'https://www.codingninjas.com/studio/problems/segregate-even-and-odd-nodes-in-a-linked-list_1116100', NULL, 'https://youtu.be/qf6qp7GzD5Q?si=JozAyXUdT8EJMSCQ'),
(143, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Remove Nth node from the back of the LL', 'Medium', 'https://leetcode.com/problems/remove-nth-node-from-end-of-list/', 'https://leetcode.com/problems/remove-nth-node-from-end-of-list/', 'https://www.geeksforgeeks.org/problems/nth-node-from-end-of-linked-list/1', 'https://www.codingninjas.com/studio/problems/delete-kth-node-from-end_799912', NULL, 'https://youtu.be/3kMKYQ2wNIU?si=DtFDnPU7z9HMz_GM'),
(144, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Delete the middle node in LL', 'Medium', 'https://leetcode.com/problems/delete-the-middle-node-of-a-linked-list/', 'https://leetcode.com/problems/delete-the-middle-node-of-a-linked-list/', 'https://www.geeksforgeeks.org/problems/delete-middle-of-linked-list/1', 'https://www.codingninjas.com/studio/problems/delete-middle-node_763267', NULL, 'https://youtu.be/ePpV-_pfOeI?si=Au9GsZkVO57j6SiN'),
(145, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Sort LL', 'Hard', 'https://leetcode.com/problems/sort-list/', 'https://leetcode.com/problems/sort-list/', 'https://www.geeksforgeeks.org/problems/linked-list-that-is-sorted-alternatingly/1', 'https://www.codingninjas.com/studio/problems/sort-linked-list_625193', NULL, 'https://youtu.be/8ocB7a_c-Cc?si=Gv-Y8q8-WyARoV35'),
(146, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Sort a Linked List of 0''s 1''s and 2''s', 'Medium', 'https://www.geeksforgeeks.org/problems/given-a-linked-list-of-0s-1s-and-2s-sort-it/1', NULL, 'https://www.geeksforgeeks.org/problems/given-a-linked-list-of-0s-1s-and-2s-sort-it/1', 'https://www.codingninjas.com/studio/problems/sort-linked-list-of-0s-1s-2s_1071937', NULL, 'https://youtu.be/gRII7LhdJWc?si=l3qRC7w3NhY7OAqw'),
(147, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Find the intersection point of Y LL', 'Medium', 'https://leetcode.com/problems/intersection-of-two-linked-lists/', 'https://leetcode.com/problems/intersection-of-two-linked-lists/', 'https://www.geeksforgeeks.org/problems/intersection-point-in-y-shapped-linked-lists/1', 'https://www.codingninjas.com/studio/problems/-intersection-of-two-linked-lists_630457', NULL, 'https://youtu.be/0DYoPz2Tpt4?si=L-uJs5yXUxj4VJM2'),
(148, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Add one to a number represented by LL', 'Medium', 'https://www.geeksforgeeks.org/problems/add-1-to-a-number-represented-as-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/add-1-to-a-number-represented-as-linked-list/1', 'https://www.codingninjas.com/studio/problems/add-one-to-a-number-represented-as-linked-list_920557', NULL, 'https://youtu.be/aXQWhbvT3w0?si=uRgU9S4r5cVmnUy7'),
(149, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 3, 'Medium Problems of LL', 'Add two numbers in Linked List', 'Medium', 'https://leetcode.com/problems/add-two-numbers/', 'https://leetcode.com/problems/add-two-numbers/', 'https://www.geeksforgeeks.org/problems/add-two-numbers-represented-by-linked-lists/1', 'https://www.codingninjas.com/studio/problems/add-two-numbers_1170520', NULL, 'https://www.youtube.com/watch?v=LBVsXSMOIk4&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=32'),
(150, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 4, 'Medium Problems of DLL', 'Delete all occurrences of a key in DLL', 'Hard', 'https://www.geeksforgeeks.org/problems/delete-all-occurrences-of-a-given-key-in-a-doubly-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/delete-all-occurrences-of-a-given-key-in-a-doubly-linked-list/1', 'https://www.codingninjas.com/studio/problems/delete-all-occurrences-of-a-given-key-in-a-doubly-linked-list_8160461', NULL, 'https://youtu.be/Mh0NH_SD92k?si=tCYshBRi1upMqSVz'),
(151, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 4, 'Medium Problems of DLL', 'Find Pairs with Given Sum in Doubly Linked List', 'Medium', 'https://practice.geeksforgeeks.org/problems/find-pairs-with-given-sum-in-doubly-linked-list/1', NULL, 'https://practice.geeksforgeeks.org/problems/find-pairs-with-given-sum-in-doubly-linked-list/1', 'https://www.codingninjas.com/studio/problems/find-pairs-with-given-sum-in-doubly-linked-list_1164172', NULL, 'https://youtu.be/YitR4dQsddE?si=iZAC259hdngV_OxC'),
(152, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 4, 'Medium Problems of DLL', 'Remove duplicates from sorted DLL', 'Hard', 'https://www.geeksforgeeks.org/problems/remove-duplicates-from-a-sorted-doubly-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/remove-duplicates-from-a-sorted-doubly-linked-list/1', 'https://www.codingninjas.com/studio/problems/remove-duplicates-from-a-sorted-doubly-linked-list_2420283', NULL, 'https://youtu.be/YJKVTnOJXSY?si=AsZoNUoewetsBjr0'),
(153, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 5, 'Hard Problems of LL', 'Reverse LL in group of given size K', 'Hard', 'https://leetcode.com/problems/reverse-nodes-in-k-group/', 'https://leetcode.com/problems/reverse-nodes-in-k-group/', 'https://practice.geeksforgeeks.org/problems/reverse-a-linked-list-in-groups-of-given-size/1', 'https://www.codingninjas.com/studio/problems/reverse-list-in-k-groups_983644', NULL, 'https://youtu.be/lIar1skcQYI?si=_jFghHKX4eaK36a1'),
(154, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 5, 'Hard Problems of LL', 'Rotate a LL', 'Hard', 'https://leetcode.com/problems/rotate-list/description/', 'https://leetcode.com/problems/rotate-list/description/', 'https://www.geeksforgeeks.org/problems/rotate-a-linked-list/1', 'https://www.codingninjas.com/studio/problems/rotate-linked-list_920454', NULL, 'https://youtu.be/uT7YI7XbTY8?si=ZaChW3a68c_v54Is'),
(155, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 5, 'Hard Problems of LL', 'Flattening of LL', 'Hard', 'https://www.geeksforgeeks.org/problems/flattening-a-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/flattening-a-linked-list/1', 'https://www.codingninjas.com/studio/problems/flatten-a-linked-list_1112655', NULL, 'https://youtu.be/ykelywHJWLg?si=InMg9MmTHzY22NSR'),
(156, 6, 'Learn LinkedList [Single LL, Double LL, Medium, Hard Problems]', 5, 'Hard Problems of LL', 'Clone a LL with random and next pointer', 'Hard', 'https://leetcode.com/problems/copy-list-with-random-pointer/', 'https://leetcode.com/problems/copy-list-with-random-pointer/', 'https://www.geeksforgeeks.org/problems/clone-a-linked-list-with-next-and-random-pointer/1', 'https://www.codingninjas.com/studio/problems/clone-a-linked-list-with-random-pointers_983604', NULL, 'https://youtu.be/q570bKdrnlw?si=epZtpWvtNwuTf23o'),
(157, 7, 'Recursion [PatternWise]', 1, 'Get a Strong Hold', 'Recursive Implementation of atoi()', 'Medium', 'https://leetcode.com/problems/string-to-integer-atoi/', 'https://leetcode.com/problems/string-to-integer-atoi/', 'https://www.geeksforgeeks.org/problems/implement-atoi/1', 'https://www.codingninjas.com/studio/problems/implement-atoi-function_981270', NULL, NULL),
(158, 7, 'Recursion [PatternWise]', 1, 'Get a Strong Hold', 'Pow(x, n)', 'Easy', 'https://leetcode.com/problems/powx-n/', 'https://leetcode.com/problems/powx-n/', 'https://www.geeksforgeeks.org/problems/power-of-numbers-1587115620/1', 'https://www.codingninjas.com/studio/problems/find-x-raised-to-power-n-_626560', NULL, 'https://youtu.be/l0YC3876qxg'),
(159, 7, 'Recursion [PatternWise]', 1, 'Get a Strong Hold', 'Count Good Numbers', 'Medium', 'https://leetcode.com/problems/count-good-numbers/', 'https://leetcode.com/problems/count-good-numbers/', 'https://www.geeksforgeeks.org/problems/good-numbers4629/1', 'https://www.codingninjas.com/studio/problems/good-numbers_625508', NULL, NULL),
(160, 7, 'Recursion [PatternWise]', 1, 'Get a Strong Hold', 'Sort a stack using recursion', 'Medium', 'https://www.geeksforgeeks.org/problems/sort-a-stack/1', NULL, 'https://www.geeksforgeeks.org/problems/sort-a-stack/1', 'https://www.codingninjas.com/codestudio/problems/sort-stack_1229505', NULL, NULL),
(161, 7, 'Recursion [PatternWise]', 1, 'Get a Strong Hold', 'Reverse a Stack', 'Medium', 'https://www.geeksforgeeks.org/problems/reverse-a-stack/1', NULL, 'https://www.geeksforgeeks.org/problems/reverse-a-stack/1', 'https://www.codingninjas.com/studio/problems/reverse-stack-using-recursion_631875', NULL, NULL),
(162, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Generate Binary Strings Without Consecutive 1s', 'Medium', 'https://www.geeksforgeeks.org/dsa/generate-binary-strings-without-consecutive-1s/', NULL, 'https://www.geeksforgeeks.org/dsa/generate-binary-strings-without-consecutive-1s/', 'https://www.codingninjas.com/studio/problems/-binary-strings-with-no-consecutive-1s._893001', NULL, NULL),
(163, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Generate Parentheses', 'Medium', 'https://leetcode.com/problems/generate-parentheses/', 'https://leetcode.com/problems/generate-parentheses/', 'https://www.geeksforgeeks.org/problems/generate-all-possible-parentheses/1', 'https://www.codingninjas.com/studio/problems/generate-all-parenthesis_920445', NULL, NULL),
(164, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Power Set', 'Medium', 'https://leetcode.com/problems/subsets/', 'https://leetcode.com/problems/subsets/', 'https://www.geeksforgeeks.org/problems/power-set4302/1', 'https://www.codingninjas.com/studio/problems/print-subsequences_8416366', NULL, 'https://www.youtube.com/watch?v=b7AYbpM5YrE&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=67'),
(165, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Learn All Patterns of Subsequences (Theory)', 'Easy', 'https://www.geeksforgeeks.org/problems/better-string/1', NULL, 'https://www.geeksforgeeks.org/problems/better-string/1', 'https://www.codingninjas.com/codestudio/problems/more-subsequence_8842355', NULL, 'https://www.youtube.com/watch?v=eQCS_v3bw0Q&list=PLgUwDviBIf0rGlzIn_7rsaR2FQ5e6ZOL9&index=7'),
(166, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Count all subsequences with sum K', 'Easy', 'https://www.geeksforgeeks.org/problems/perfect-sum-problem5633/1', NULL, 'https://www.geeksforgeeks.org/problems/perfect-sum-problem5633/1', 'https://www.codingninjas.com/studio/problems/subarrays-with-sum-%E2%80%98k''_6922076', NULL, NULL),
(167, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Check if there exists a subsequence with sum K', 'Easy', 'https://www.codingninjas.com/studio/problems/subset-sum_630213', NULL, NULL, 'https://www.codingninjas.com/studio/problems/subset-sum_630213', NULL, NULL),
(168, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Combination Sum', 'Medium', 'https://leetcode.com/problems/combination-sum/', 'https://leetcode.com/problems/combination-sum/', 'https://www.geeksforgeeks.org/problems/combination-sum-1587115620/1', 'https://www.codingninjas.com/studio/problems/combination-sum_981296', NULL, 'https://www.youtube.com/watch?v=OyZFFqQtu98&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=49'),
(169, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Combination Sum II', 'Medium', 'https://leetcode.com/problems/combination-sum-ii/', 'https://leetcode.com/problems/combination-sum-ii/', 'https://www.geeksforgeeks.org/problems/combination-sum-ii/1', 'https://www.codingninjas.com/studio/problems/combination-sum-ii_1112622', NULL, 'https://www.youtube.com/watch?v=G1fRTGRxXU8&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=50'),
(170, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Subsets I', 'Medium', 'https://www.geeksforgeeks.org/problems/subset-sums2234/1', NULL, 'https://www.geeksforgeeks.org/problems/subset-sums2234/1', 'https://www.codingninjas.com/studio/problems/subset-sum_3843086', NULL, 'https://www.youtube.com/watch?v=rYkfBRtMJr8&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=52'),
(171, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Subsets II', 'Medium', 'https://leetcode.com/problems/subsets-ii/', 'https://leetcode.com/problems/subsets-ii/', 'https://www.geeksforgeeks.org/problems/subset-sum-ii/1', 'https://www.codingninjas.com/studio/problems/get-all-unique-subsets_624393', NULL, 'https://www.youtube.com/watch?v=RIn3gOkbhQE&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=53'),
(172, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Combination Sum III', 'Medium', 'https://leetcode.com/problems/combination-sum-iii/', 'https://leetcode.com/problems/combination-sum-iii/', NULL, 'https://www.codingninjas.com/studio/problems/combination-sum-iii_5038357', NULL, NULL),
(173, 7, 'Recursion [PatternWise]', 2, 'Subsequences Pattern', 'Letter Combinations of a Phone Number', 'Hard', 'https://leetcode.com/problems/letter-combinations-of-a-phone-number/', 'https://leetcode.com/problems/letter-combinations-of-a-phone-number/', 'https://www.geeksforgeeks.org/problems/possible-words-from-phone-digits-1587115620/1', 'https://www.codingninjas.com/studio/problems/letter-phone_626178', NULL, NULL),
(174, 7, 'Recursion [PatternWise]', 3, 'Trying out all Combos / Hard', 'Palindrome partitioning', 'Hard', 'https://leetcode.com/problems/palindrome-partitioning/', 'https://leetcode.com/problems/palindrome-partitioning/', 'https://www.geeksforgeeks.org/problems/palindromic-patitioning4845/1', 'https://www.codingninjas.com/studio/problems/palindrome-partitioning_626181', NULL, 'https://www.youtube.com/watch?v=WBgsABoClE0'),
(175, 7, 'Recursion [PatternWise]', 3, 'Trying out all Combos / Hard', 'Word Search', 'Hard', 'https://leetcode.com/problems/word-search/', 'https://leetcode.com/problems/word-search/', 'https://www.geeksforgeeks.org/problems/word-search/1', NULL, NULL, NULL),
(176, 7, 'Recursion [PatternWise]', 3, 'Trying out all Combos / Hard', 'N Queen', 'Hard', 'https://leetcode.com/problems/n-queens/', 'https://leetcode.com/problems/n-queens/', 'https://www.geeksforgeeks.org/problems/n-queen-problem0315/1', 'https://www.codingninjas.com/studio/problems/n-queens_696453', NULL, 'https://www.youtube.com/watch?v=i05Ju7AftcM&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=57'),
(177, 7, 'Recursion [PatternWise]', 3, 'Trying out all Combos / Hard', 'Rat in a Maze', 'Hard', 'https://www.geeksforgeeks.org/problems/rat-in-a-maze-problem/1', NULL, 'https://www.geeksforgeeks.org/problems/rat-in-a-maze-problem/1', 'https://www.codingninjas.com/studio/problems/rat-in-a-maze-_8842357', NULL, 'https://www.youtube.com/watch?v=bLGZhJlt4y0&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=60'),
(178, 7, 'Recursion [PatternWise]', 3, 'Trying out all Combos / Hard', 'Word Break', 'Medium', 'https://leetcode.com/problems/word-break/', 'https://leetcode.com/problems/word-break/', 'https://www.geeksforgeeks.org/problems/word-break1352/1', 'https://www.naukri.com/code360/problems/word-break_1094901', NULL, NULL),
(179, 7, 'Recursion [PatternWise]', 3, 'Trying out all Combos / Hard', 'M Coloring Problem', 'Hard', 'https://www.geeksforgeeks.org/problems/m-coloring-problem-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/m-coloring-problem-1587115620/1', 'https://www.codingninjas.com/studio/problems/m-coloring-problem_981273', NULL, 'https://www.youtube.com/watch?v=wuVwUK25Rfc&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=59'),
(180, 7, 'Recursion [PatternWise]', 3, 'Trying out all Combos / Hard', 'Sudoku Solver', 'Hard', 'https://leetcode.com/problems/sudoku-solver/', 'https://leetcode.com/problems/sudoku-solver/', 'https://www.geeksforgeeks.org/problems/solve-the-sudoku-1587115621/1', 'https://www.codingninjas.com/studio/problems/sudoku-solver_8416969', NULL, 'https://www.youtube.com/watch?v=FWAIf_EVUKE&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=58'),
(181, 7, 'Recursion [PatternWise]', 3, 'Trying out all Combos / Hard', 'Expression Add Operators', 'Hard', 'https://leetcode.com/problems/expression-add-operators/', 'https://leetcode.com/problems/expression-add-operators/', 'https://www.geeksforgeeks.org/problems/expression-add-operators/1', 'https://www.naukri.com/code360/problems/expression-add-operators_21394501', NULL, NULL),
(182, 8, 'Bit Manipulation [Concepts & Problems]', 1, 'Learn Bit Manipulation', 'Introduction to Bits and Tricks', 'Easy', 'https://www.geeksforgeeks.org/problems/bit-manipulation-1666686020/1', NULL, 'https://www.geeksforgeeks.org/problems/bit-manipulation-1666686020/1', 'https://www.codingninjas.com/studio/problems/bit-manipulation_8142533', NULL, 'https://youtu.be/qQd-ViW7bfk?si=QtdNaRhHmZb08Mr8'),
(183, 8, 'Bit Manipulation [Concepts & Problems]', 1, 'Learn Bit Manipulation', 'Check if the i-th bit is Set or Not', 'Easy', 'https://practice.geeksforgeeks.org/problems/check-whether-k-th-bit-is-set-or-not-1587115620/1', NULL, 'https://practice.geeksforgeeks.org/problems/check-whether-k-th-bit-is-set-or-not-1587115620/1', 'https://www.codingninjas.com/studio/problems/check-whether-k-th-bit-is-set-or-not_5026446', NULL, 'https://youtu.be/nttpF8kwgd4?si=x9o8PsYaA2XVZ9rV'),
(184, 8, 'Bit Manipulation [Concepts & Problems]', 1, 'Learn Bit Manipulation', 'Check if a Number is Odd or Not', 'Easy', 'https://practice.geeksforgeeks.org/problems/odd-or-even3618/1', NULL, 'https://practice.geeksforgeeks.org/problems/odd-or-even3618/1', 'https://www.codingninjas.com/codestudio/problems/odd-even_7993579', NULL, 'https://youtu.be/nttpF8kwgd4?si=x9o8PsYaA2XVZ9rV'),
(185, 8, 'Bit Manipulation [Concepts & Problems]', 1, 'Learn Bit Manipulation', 'Check if a Number is Power of 2 or Not', 'Easy', 'https://leetcode.com/problems/power-of-two/', 'https://leetcode.com/problems/power-of-two/', 'https://practice.geeksforgeeks.org/problems/power-of-2-1587115620/1', 'https://www.codingninjas.com/studio/problems/power-of-two_893061', NULL, 'https://youtu.be/nttpF8kwgd4?si=x9o8PsYaA2XVZ9rV'),
(186, 8, 'Bit Manipulation [Concepts & Problems]', 1, 'Learn Bit Manipulation', 'Count the Number of Set Bits', 'Easy', 'https://practice.geeksforgeeks.org/problems/count-total-set-bits-1587115620/1', NULL, 'https://practice.geeksforgeeks.org/problems/count-total-set-bits-1587115620/1', 'https://www.codingninjas.com/studio/problems/count-total-set-bits_784', NULL, 'https://youtu.be/nttpF8kwgd4?si=x9o8PsYaA2XVZ9rV'),
(187, 8, 'Bit Manipulation [Concepts & Problems]', 1, 'Learn Bit Manipulation', 'Set/Unset the rightmost unset bit', 'Easy', 'https://practice.geeksforgeeks.org/problems/set-the-rightmost-unset-bit4436/1', NULL, 'https://practice.geeksforgeeks.org/problems/set-the-rightmost-unset-bit4436/1', 'https://www.codingninjas.com/studio/problems/set-the-rightmost-unset-bit_8160456', NULL, 'https://youtu.be/nttpF8kwgd4?si=x9o8PsYaA2XVZ9rV'),
(188, 8, 'Bit Manipulation [Concepts & Problems]', 1, 'Learn Bit Manipulation', 'Swap Two Numbers', 'Easy', 'https://practice.geeksforgeeks.org/problems/swap-two-numbers3844/1', NULL, 'https://practice.geeksforgeeks.org/problems/swap-two-numbers3844/1', 'https://www.codingninjas.com/studio/problems/swap-two-numbers_1380853', NULL, 'https://youtu.be/nttpF8kwgd4?si=x9o8PsYaA2XVZ9rV'),
(189, 8, 'Bit Manipulation [Concepts & Problems]', 1, 'Learn Bit Manipulation', 'Divide two numbers without multiplication and division', 'Medium', 'https://leetcode.com/problems/divide-two-integers/', 'https://leetcode.com/problems/divide-two-integers/', 'https://practice.geeksforgeeks.org/problems/division-without-using-multiplication-division-and-mod-operator/0', 'https://www.codingninjas.com/studio/problems/-divide-two-integers_1112617', NULL, 'https://youtu.be/pBD4B1tzgVc?si=G9c5pEE-RrzeU6sz'),
(190, 8, 'Bit Manipulation [Concepts & Problems]', 2, 'Interview Problems', 'Minimum Bit Flips to Convert Number', 'Medium', 'https://leetcode.com/problems/minimum-bit-flips-to-convert-number/', 'https://leetcode.com/problems/minimum-bit-flips-to-convert-number/', 'https://practice.geeksforgeeks.org/problems/bit-difference-1587115620/1', 'https://www.codingninjas.com/studio/problems/flip-bits_8160405', NULL, 'https://youtu.be/OOdrmcfZXd8?si=rnkRVz1UiVBKWC69'),
(191, 8, 'Bit Manipulation [Concepts & Problems]', 2, 'Interview Problems', 'Single Number - I', 'Medium', 'https://leetcode.com/problems/single-number/', 'https://leetcode.com/problems/single-number/', 'https://practice.geeksforgeeks.org/problems/find-the-odd-occurence4820/1', 'https://www.codingninjas.com/studio/problems/one-odd-occurring_4606074', NULL, 'https://youtu.be/bYWLJb3vCWY?t=1369'),
(192, 8, 'Bit Manipulation [Concepts & Problems]', 2, 'Interview Problems', 'Power Set Bit Manipulation', 'Medium', 'https://leetcode.com/problems/subsets/', 'https://leetcode.com/problems/subsets/', 'https://practice.geeksforgeeks.org/problems/power-set4302/1', 'https://www.codingninjas.com/studio/problems/subsequences-of-string_985087', NULL, 'https://youtu.be/LqKaUv1G3_I?si=UXU_T5OsHiokPRvP'),
(193, 8, 'Bit Manipulation [Concepts & Problems]', 2, 'Interview Problems', 'XOR of numbers in a given range', 'Medium', 'https://www.geeksforgeeks.org/problems/find-xor-of-numbers-from-l-to-r/1', NULL, 'https://www.geeksforgeeks.org/problems/find-xor-of-numbers-from-l-to-r/1', 'https://www.codingninjas.com/studio/problems/l-to-r-xor_8160412', NULL, 'https://youtu.be/WqGb7159h7Q?si=uGUEbNUUaIN_6Vvr'),
(194, 8, 'Bit Manipulation [Concepts & Problems]', 2, 'Interview Problems', 'Single Number - III', 'Medium', 'https://practice.geeksforgeeks.org/problems/two-numbers-with-odd-occurrences5846/1', NULL, 'https://practice.geeksforgeeks.org/problems/two-numbers-with-odd-occurrences5846/1', 'https://www.codingninjas.com/studio/problems/two-numbers-with-odd-occurrences_8160466', NULL, 'https://youtu.be/UA5JnV1J2sI?si=VFBRJyb3boZvx_r1'),
(195, 8, 'Bit Manipulation [Concepts & Problems]', 3, 'Advanced Maths', 'Print Prime Factors of a Number', 'Hard', 'https://leetcode.com/problems/count-primes/description/', 'https://leetcode.com/problems/count-primes/description/', 'https://www.geeksforgeeks.org/problems/prime-factors5052/1', 'https://www.codingninjas.com/studio/problems/prime-factorisation_1760849', NULL, 'https://youtu.be/LT7XhVdeRyg?si=6HkjQokJRPTFai21'),
(196, 8, 'Bit Manipulation [Concepts & Problems]', 3, 'Advanced Maths', 'Divisors of a Number', 'Easy', 'https://practice.geeksforgeeks.org/problems/all-divisors-of-a-number/1', NULL, 'https://practice.geeksforgeeks.org/problems/all-divisors-of-a-number/1', 'https://www.codingninjas.com/studio/problems/print-all-divisors-of-a-number_1164188', NULL, 'https://youtu.be/1xNbjMdbjug?t=1580'),
(197, 8, 'Bit Manipulation [Concepts & Problems]', 3, 'Advanced Maths', 'Count primes in range L to R', 'Hard', 'https://www.geeksforgeeks.org/problems/find-prime-numbers-in-a-range4718/1', NULL, 'https://www.geeksforgeeks.org/problems/find-prime-numbers-in-a-range4718/1', NULL, NULL, 'https://youtu.be/os82DjD2-MA?si=BBEu7_45pXaRlv4M'),
(198, 8, 'Bit Manipulation [Concepts & Problems]', 3, 'Advanced Maths', 'Prime factorisation of a Number', 'Hard', 'https://www.geeksforgeeks.org/problems/prime-factorization-using-sieve/1', NULL, 'https://www.geeksforgeeks.org/problems/prime-factorization-using-sieve/1', 'https://www.codingninjas.com/studio/problems/prime-factorisation_1760849', NULL, 'https://youtu.be/LT7XhVdeRyg?si=6HkjQokJRPTFai21'),
(199, 8, 'Bit Manipulation [Concepts & Problems]', 3, 'Advanced Maths', 'Pow(x,n)', 'Easy', 'https://leetcode.com/problems/powx-n/', 'https://leetcode.com/problems/powx-n/', 'https://practice.geeksforgeeks.org/problems/power-of-numbers-1587115620/1', 'https://www.codingninjas.com/studio/problems/power-of-numbers_8157729', NULL, 'https://youtu.be/l0YC3876qxg'),
(200, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 1, 'Learning', 'Implement Stack using Arrays', 'Easy', 'https://www.geeksforgeeks.org/problems/implement-stack-using-array/1', NULL, 'https://www.geeksforgeeks.org/problems/implement-stack-using-array/1', 'https://www.codingninjas.com/studio/problems/stack-implementation-using-array_3210209', NULL, 'https://youtu.be/tqQ5fTamIN4?si=ofLt8Zt1ZvhikZ6w'),
(201, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 1, 'Learning', 'Implement Queue using Arrays', 'Easy', 'https://www.geeksforgeeks.org/problems/implement-queue-using-array/1', NULL, 'https://www.geeksforgeeks.org/problems/implement-queue-using-array/1', 'https://www.codingninjas.com/codestudio/problems/implement-queue-using-arrays_8390825', NULL, 'https://youtu.be/tqQ5fTamIN4?si=ofLt8Zt1ZvhikZ6w'),
(202, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 1, 'Learning', 'Implement Stack using Queue', 'Easy', 'https://leetcode.com/problems/implement-stack-using-queues/', 'https://leetcode.com/problems/implement-stack-using-queues/', 'https://www.geeksforgeeks.org/problems/stack-using-two-queues/1', 'https://www.codingninjas.com/studio/problems/stack-using-queue_795152', NULL, 'https://youtu.be/tqQ5fTamIN4?si=ofLt8Zt1ZvhikZ6w'),
(203, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 1, 'Learning', 'Implement Queue using Stack', 'Easy', 'https://leetcode.com/problems/implement-queue-using-stacks/', 'https://leetcode.com/problems/implement-queue-using-stacks/', 'https://www.geeksforgeeks.org/problems/queue-using-stack/1', 'https://www.codingninjas.com/studio/problems/day-25-:-queue-using-stack_799482', NULL, 'https://youtu.be/tqQ5fTamIN4?si=ofLt8Zt1ZvhikZ6w'),
(204, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 1, 'Learning', 'Implement stack using Linkedlist', 'Easy', 'https://www.geeksforgeeks.org/problems/implement-stack-using-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/implement-stack-using-linked-list/1', 'https://www.codingninjas.com/studio/problems/implement-stack-with-linked-list_1279905', NULL, 'https://youtu.be/tqQ5fTamIN4?si=ofLt8Zt1ZvhikZ6w'),
(205, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 1, 'Learning', 'Implement queue using Linkedlist', 'Easy', 'https://www.geeksforgeeks.org/problems/implement-queue-using-linked-list/1', NULL, 'https://www.geeksforgeeks.org/problems/implement-queue-using-linked-list/1', 'https://www.codingninjas.com/codestudio/problems/implement-queue-using-linked-list_8161235', NULL, 'https://youtu.be/tqQ5fTamIN4?si=ofLt8Zt1ZvhikZ6w'),
(206, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 1, 'Learning', 'Balanced Paranthesis', 'Easy', 'https://leetcode.com/problems/valid-parentheses/', 'https://leetcode.com/problems/valid-parentheses/', 'https://www.geeksforgeeks.org/problems/parenthesis-checker2744/1', 'https://www.codingninjas.com/studio/problems/valid-parentheses_795104', NULL, 'https://youtu.be/xwjS0iZhw4I?si=UoyKpFn4Q3nf5h2R'),
(207, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 1, 'Learning', 'Implement Min Stack', 'Hard', 'https://leetcode.com/problems/min-stack/', 'https://leetcode.com/problems/min-stack/', 'https://www.geeksforgeeks.org/problems/get-minimum-element-from-stack/1', 'https://www.codingninjas.com/studio/problems/min-stack_3843991', NULL, 'https://youtu.be/NdDIaH91P0g?si=4_Jbsq5trFvfSdUY'),
(208, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 2, 'Prefix, Infix, PostFix Conversion Problems', 'Infix to Postfix Conversion', 'Medium', 'https://www.geeksforgeeks.org/problems/infix-to-postfix-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/infix-to-postfix-1587115620/1', 'https://www.codingninjas.com/studio/problems/day-23-:-infix-to-postfix-_1382146', NULL, 'https://youtu.be/4pIc9UBHJtk?si=ryeVvQWpCgwbTQrh'),
(209, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 2, 'Prefix, Infix, PostFix Conversion Problems', 'Prefix to Infix Conversion', 'Medium', 'https://www.geeksforgeeks.org/problems/prefix-to-infix-conversion/1', NULL, 'https://www.geeksforgeeks.org/problems/prefix-to-infix-conversion/1', 'https://www.codingninjas.com/studio/problems/prefix-to-infix_1215000', NULL, 'https://youtu.be/4pIc9UBHJtk?si=ryeVvQWpCgwbTQrh'),
(210, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 2, 'Prefix, Infix, PostFix Conversion Problems', 'Prefix to Postfix Conversion', 'Medium', 'https://www.geeksforgeeks.org/problems/prefix-to-postfix-conversion/1', NULL, 'https://www.geeksforgeeks.org/problems/prefix-to-postfix-conversion/1', 'https://www.codingninjas.com/codestudio/problems/convert-prefix-to-postfix_8391014', NULL, 'https://youtu.be/4pIc9UBHJtk?si=0pWtyDC1GhbiYP3P'),
(211, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 2, 'Prefix, Infix, PostFix Conversion Problems', 'Postfix to Prefix Conversion', 'Medium', 'https://www.geeksforgeeks.org/problems/postfix-to-prefix-conversion/1', NULL, 'https://www.geeksforgeeks.org/problems/postfix-to-prefix-conversion/1', 'https://www.codingninjas.com/studio/problems/postfix-to-prefix_1788455', NULL, 'https://youtu.be/4pIc9UBHJtk?si=0pWtyDC1GhbiYP3P'),
(212, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 2, 'Prefix, Infix, PostFix Conversion Problems', 'Postfix to Infix Conversion', 'Easy', 'https://www.geeksforgeeks.org/problems/postfix-to-infix-conversion/1', NULL, 'https://www.geeksforgeeks.org/problems/postfix-to-infix-conversion/1', 'https://www.codingninjas.com/codestudio/problems/postfix-to-infix_8382386', NULL, 'https://youtu.be/4pIc9UBHJtk?si=0pWtyDC1GhbiYP3P'),
(213, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 2, 'Prefix, Infix, PostFix Conversion Problems', 'Infix to Prefix Conversion', 'Medium', 'https://www.geeksforgeeks.org/problems/infix-to-prefix-notation/1', NULL, 'https://www.geeksforgeeks.org/problems/infix-to-prefix-notation/1', NULL, NULL, 'https://youtu.be/4pIc9UBHJtk?si=0pWtyDC1GhbiYP3P'),
(214, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Next Greater Element', 'Medium', 'https://leetcode.com/problems/next-greater-element-i/', 'https://leetcode.com/problems/next-greater-element-i/', 'https://www.geeksforgeeks.org/problems/next-larger-element-1587115620/1', 'https://www.codingninjas.com/studio/problems/next-greater-element_670312', NULL, 'https://youtu.be/e7XQLtOQM3I?si=QdcHpTtx6gAHsext'),
(215, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Next Greater Element - 2', 'Medium', 'https://leetcode.com/problems/next-greater-element-ii/', 'https://leetcode.com/problems/next-greater-element-ii/', 'https://www.geeksforgeeks.org/problems/next-greater-element/1', 'https://www.codingninjas.com/studio/problems/next-greater-element-ii_6212757', NULL, 'https://youtu.be/7PrncD7v9YQ?si=UkBc7eVy9HGlBpeW'),
(216, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Next Smaller Element', 'Medium', 'https://www.geeksforgeeks.org/problems/immediate-smaller-element1142/1', NULL, 'https://www.geeksforgeeks.org/problems/immediate-smaller-element1142/1', 'https://www.codingninjas.com/studio/problems/immediate-smaller-element-_1062597', NULL, NULL),
(217, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Number of Greater Elements to the Right', 'Easy', 'https://www.geeksforgeeks.org/problems/number-of-nges-to-the-right/1', NULL, 'https://www.geeksforgeeks.org/problems/number-of-nges-to-the-right/1', 'https://www.codingninjas.com/studio/problems/count-of-greater-elements-to-the-right_8365436', NULL, NULL),
(218, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Trapping Rainwater', 'Hard', 'https://leetcode.com/problems/trapping-rain-water/', 'https://leetcode.com/problems/trapping-rain-water/', 'https://www.geeksforgeeks.org/problems/trapping-rain-water-1587115621/1', 'https://www.codingninjas.com/studio/problems/trapping-rain-water_630519', NULL, 'https://youtu.be/1_5VuquLbXg?si=NFG6df318_6OtGvg'),
(219, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Sum of Subarray Minimums', 'Medium', 'https://leetcode.com/problems/sum-of-subarray-minimums/', 'https://leetcode.com/problems/sum-of-subarray-minimums/', 'https://www.geeksforgeeks.org/problems/sum-of-subarray-minimum/1', 'https://www.codingninjas.com/codestudio/problems/sum-of-subarray-minimums_8365431', NULL, 'https://youtu.be/v0e8p9JCgRc?si=XAU7ekECgS5nboRw'),
(220, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Asteroid Collision', 'Medium', 'https://leetcode.com/problems/asteroid-collision/', 'https://leetcode.com/problems/asteroid-collision/', 'https://www.geeksforgeeks.org/problems/opposite-sign-pair-reduction/1', 'https://www.naukri.com/code360/problems/asteroid-collision_977232', NULL, 'https://youtu.be/_eYGqw_VDR4?si=YyxibcHq800RqgIQ'),
(221, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Sum of Subarray Ranges', 'Medium', 'https://leetcode.com/problems/sum-of-subarray-ranges/', 'https://leetcode.com/problems/sum-of-subarray-ranges/', 'https://www.geeksforgeeks.org/problems/sum-of-subarray-ranges/1', 'https://www.naukri.com/code360/problems/subarray-range-sum_8365419', NULL, 'https://youtu.be/gIrMptNPf5M?si=Q_GHuBvzZVs27X_U'),
(222, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Remove K Digits', 'Medium', 'https://leetcode.com/problems/remove-k-digits/', 'https://leetcode.com/problems/remove-k-digits/', 'https://practice.geeksforgeeks.org/problems/remove-k-digits/1', 'https://www.naukri.com/code360/problems/remove-k-digits_1461221', NULL, 'https://youtu.be/jmbuRzYPGrg?si=WN387gwQ7aXWkUao'),
(223, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Largest rectangle in a histogram', 'Hard', 'https://leetcode.com/problems/largest-rectangle-in-histogram/', 'https://leetcode.com/problems/largest-rectangle-in-histogram/', 'https://www.geeksforgeeks.org/problems/maximum-rectangular-area-in-a-histogram-1587115620/1', 'https://www.naukri.com/code360/problems/largest-rectangle-in-a-histogram_1058184', NULL, 'https://youtu.be/Bzat9vgD0fs?si=DiBlLejXcr6EJoyB'),
(224, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 3, 'Monotonic Stack/Queue Problems [VVV. Imp]', 'Maximum Rectangles', 'Hard', 'https://leetcode.com/problems/maximal-rectangle/', 'https://leetcode.com/problems/maximal-rectangle/', 'https://www.geeksforgeeks.org/problems/max-rectangle/1', 'https://www.naukri.com/code360/problems/maximum-size-rectangle-sub-matrix-with-all-1-s_893017', NULL, 'https://youtu.be/tOylVCugy9k'),
(225, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 4, 'Implementation Problems', 'Sliding Window Maximum', 'Hard', 'https://leetcode.com/problems/sliding-window-maximum/', 'https://leetcode.com/problems/sliding-window-maximum/', 'https://www.geeksforgeeks.org/problems/maximum-of-all-subarrays-of-size-k3101/1', 'https://www.codingninjas.com/studio/problems/sliding-maximum-_701652', NULL, 'https://youtu.be/NwBvene4Imo?si=eU1PY-bcQfk5wdog'),
(226, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 4, 'Implementation Problems', 'Stock span problem', 'Hard', 'https://leetcode.com/problems/online-stock-span/', 'https://leetcode.com/problems/online-stock-span/', 'https://www.geeksforgeeks.org/problems/stock-span-problem-1587115621/1', 'https://www.codingninjas.com/studio/problems/stock-span_5243295', NULL, 'https://youtu.be/eay-zoSRkVc?si=deNNe5i38BOAntha'),
(227, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 4, 'Implementation Problems', 'Celebrity Problem', 'Hard', 'https://leetcode.com/accounts/login/?next=/problems/find-the-celebrity/', 'https://leetcode.com/accounts/login/?next=/problems/find-the-celebrity/', 'https://www.geeksforgeeks.org/problems/the-celebrity-problem/1', 'https://www.codingninjas.com/studio/problems/the-celebrity-problem_982769', NULL, 'https://youtu.be/cEadsbTeze4?si=olXYfOs7l-SEn2zl'),
(228, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 4, 'Implementation Problems', 'LRU Cache', 'Medium', 'https://leetcode.com/problems/lru-cache/description/', 'https://leetcode.com/problems/lru-cache/description/', 'https://www.geeksforgeeks.org/problems/lru-cache/1', 'https://www.naukri.com/code360/problems/lru-cache-implementation_670276', NULL, 'https://youtu.be/z9bJUPxzFOw'),
(229, 9, 'Stack and Queues [Learning, Pre-In-Post-fix, Monotonic Stack, Implementation]', 4, 'Implementation Problems', 'LFU Cache', 'Hard', 'https://leetcode.com/problems/lfu-cache/', 'https://leetcode.com/problems/lfu-cache/', 'https://www.geeksforgeeks.org/problems/lfu-cache-1665050355/1', 'https://www.naukri.com/code360/problems/lfucache_3114758', NULL, 'https://www.youtube.com/watch?v=0PSB9y8ehbk&list=PLgUwDviBIf0p4ozDR_kJJkONnb1wdx2Ma&index=79'),
(230, 10, 'Sliding Window & Two Pointer Combined Problems', 1, 'Medium Problems', 'Longest Substring Without Repeating Characters', 'Medium', 'https://leetcode.com/problems/longest-substring-without-repeating-characters/', 'https://leetcode.com/problems/longest-substring-without-repeating-characters/', 'https://www.geeksforgeeks.org/problems/length-of-the-longest-substring3036/1', 'https://www.codingninjas.com/studio/problems/longest-substring-without-repeating-characters_630418', NULL, 'https://youtu.be/-zSxTJkcdAo?si=I2zfR-vlDMg0zU9z'),
(231, 10, 'Sliding Window & Two Pointer Combined Problems', 1, 'Medium Problems', 'Max Consecutive Ones III', 'Medium', 'https://leetcode.com/problems/max-consecutive-ones-iii/', 'https://leetcode.com/problems/max-consecutive-ones-iii/', 'https://www.geeksforgeeks.org/problems/longest-consecutive-1s-1587115620/1', 'https://www.codingninjas.com/studio/problems/maximum-consecutive-ones_892994', NULL, 'https://youtu.be/3E4JBHSLpYk?si=SoOW64pP6otEKxBw'),
(232, 10, 'Sliding Window & Two Pointer Combined Problems', 1, 'Medium Problems', 'Fruit Into Baskets', 'Medium', 'https://leetcode.com/problems/fruit-into-baskets/description/', 'https://leetcode.com/problems/fruit-into-baskets/description/', 'https://www.geeksforgeeks.org/problems/fruit-into-baskets-1663137462/1', 'https://www.codingninjas.com/studio/problems/fruits-and-baskets_985356', NULL, 'https://youtu.be/e3bs0uA1NhQ?si=gR8pO62u-nJeFAXk'),
(233, 10, 'Sliding Window & Two Pointer Combined Problems', 1, 'Medium Problems', 'Longest Repeating Character Replacement', 'Hard', 'https://leetcode.com/problems/longest-repeating-character-replacement/', 'https://leetcode.com/problems/longest-repeating-character-replacement/', 'https://www.geeksforgeeks.org/problems/longest-repeating-character-replacement/1', 'https://www.codingninjas.com/studio/problems/longest-repeating-substring_980523', NULL, 'https://youtu.be/_eNhaDCr6P0?si=pBWcEjozF5poom0p'),
(234, 10, 'Sliding Window & Two Pointer Combined Problems', 1, 'Medium Problems', 'Binary Subarrays With Sum', 'Hard', 'https://leetcode.com/problems/binary-subarrays-with-sum/', 'https://leetcode.com/problems/binary-subarrays-with-sum/', 'https://www.geeksforgeeks.org/problems/binary-subarray-with-sum/1', 'https://www.codingninjas.com/studio/problems/count-substrings-with-k-ones_3128698', NULL, 'https://youtu.be/XnMdNUkX6VM?si=Nyt8EveeLUg8lmty'),
(235, 10, 'Sliding Window & Two Pointer Combined Problems', 1, 'Medium Problems', 'Count number of Nice subarrays', 'Hard', 'https://leetcode.com/problems/count-number-of-nice-subarrays/', 'https://leetcode.com/problems/count-number-of-nice-subarrays/', 'https://www.geeksforgeeks.org/problems/count-subarray-with-k-odds/1', 'https://www.codingninjas.com/studio/problems/count-distinct-subarrays-with-at-most-k-odd-elements_1069335', NULL, 'https://youtu.be/j_QOv9OT9Og?si=Oq5-5hyFkzVSOZpP'),
(236, 10, 'Sliding Window & Two Pointer Combined Problems', 1, 'Medium Problems', 'Number of Substrings Containing All Three Characters', 'Hard', 'https://leetcode.com/problems/number-of-substrings-containing-all-three-characters/', 'https://leetcode.com/problems/number-of-substrings-containing-all-three-characters/', 'https://www.geeksforgeeks.org/problems/count-substring/1', 'https://www.codingninjas.com/studio/problems/count-substring-with-abc_8160465', NULL, 'https://youtu.be/xtqN4qlgr8s?si=kuaLHVOLXhh5Z2tW'),
(237, 10, 'Sliding Window & Two Pointer Combined Problems', 1, 'Medium Problems', 'Maximum Points You Can Obtain from Cards', 'Medium', 'https://leetcode.com/problems/maximum-points-you-can-obtain-from-cards/', 'https://leetcode.com/problems/maximum-points-you-can-obtain-from-cards/', 'https://www.geeksforgeeks.org/problems/maximum-point-you-can-obtain-from-cards/1', 'https://www.codingninjas.com/codestudio/problems/maximum-points-from-cards_8391016', NULL, 'https://youtu.be/pBWCOCS636U?si=-X64rY67noxvOwrG'),
(238, 10, 'Sliding Window & Two Pointer Combined Problems', 2, 'Hard Problems', 'Longest Substring With At Most K Distinct Characters', 'Hard', 'https://leetcode.com/problems/longest-substring-with-at-most-k-distinct-characters/', 'https://leetcode.com/problems/longest-substring-with-at-most-k-distinct-characters/', 'https://www.geeksforgeeks.org/problems/longest-k-unique-characters-substring0853/1', 'https://www.codingninjas.com/studio/problems/longest-substring-with-at-most-k-distinct-characters_2221410', NULL, 'https://youtu.be/teM9ZsVRQyc?si=Kh0_u6aCkkBU3Q33'),
(239, 10, 'Sliding Window & Two Pointer Combined Problems', 2, 'Hard Problems', 'Subarrays with K Different Integers', 'Medium', 'https://leetcode.com/problems/subarrays-with-k-different-integers/', 'https://leetcode.com/problems/subarrays-with-k-different-integers/', 'https://www.geeksforgeeks.org/problems/subarrays-with-k-different-integers/1', 'https://www.codingninjas.com/studio/problems/subarrays-with-at-most-%E2%80%98k%E2%80%99-distinct-values_1473804', NULL, 'https://youtu.be/7wYGbV_LsX4?si=KWa48RgLDCvdNqRb'),
(240, 10, 'Sliding Window & Two Pointer Combined Problems', 2, 'Hard Problems', 'Minimum Window Substring', 'Hard', 'https://leetcode.com/problems/minimum-window-substring/', 'https://leetcode.com/problems/minimum-window-substring/', 'https://practice.geeksforgeeks.org/problems/smallest-window-in-a-string-containing-all-the-characters-of-another-string-1587115621/1', 'https://www.codingninjas.com/studio/problems/minimum-window-substring_1215004', NULL, 'https://youtu.be/WJaij9ffOIY?si=-xnsWIH84zWU0ICd'),
(241, 10, 'Sliding Window & Two Pointer Combined Problems', 2, 'Hard Problems', 'Minimum Window Subsequence', 'Hard', 'https://leetcode.com/problems/minimum-window-subsequence/', 'https://leetcode.com/problems/minimum-window-subsequence/', 'https://www.geeksforgeeks.org/problems/minimum-window-subsequence/1', 'https://www.codingninjas.com/studio/problems/minimum-window-subsequence_2181133', NULL, NULL),
(242, 11, 'Heaps [Learning, Medium, Hard Problems]', 1, 'Learning', 'Heaps (Theory Video)', 'Easy', 'https://www.geeksforgeeks.org/problems/implementation-of-priority-queue-using-binary-heap/1', NULL, 'https://www.geeksforgeeks.org/problems/implementation-of-priority-queue-using-binary-heap/1', 'https://www.codingninjas.com/studio/problems/implement-a-priority-queue-_1743878', NULL, NULL),
(243, 11, 'Heaps [Learning, Medium, Hard Problems]', 1, 'Learning', 'Implement Min Heap', 'Medium', 'https://www.geeksforgeeks.org/problems/operations-on-binary-min-heap/1', NULL, 'https://www.geeksforgeeks.org/problems/operations-on-binary-min-heap/1', 'https://www.codingninjas.com/studio/problems/min-heap-implementation_5480527', NULL, NULL),
(244, 11, 'Heaps [Learning, Medium, Hard Problems]', 1, 'Learning', 'Check if an array represents a min heap', 'Medium', 'https://www.geeksforgeeks.org/problems/does-array-represent-heap4345/1', NULL, 'https://www.geeksforgeeks.org/problems/does-array-represent-heap4345/1', NULL, NULL, NULL),
(245, 11, 'Heaps [Learning, Medium, Hard Problems]', 1, 'Learning', 'Convert Min Heap to Max Heap', 'Medium', 'https://www.geeksforgeeks.org/dsa/convert-min-heap-to-max-heap/', NULL, 'https://www.geeksforgeeks.org/dsa/convert-min-heap-to-max-heap/', 'https://www.codingninjas.com/codestudio/problems/convert-min-heap-to-max-heap_1381084', NULL, NULL),
(246, 11, 'Heaps [Learning, Medium, Hard Problems]', 2, 'Medium Problems', 'K-th Largest element in an array', 'Medium', 'https://leetcode.com/problems/kth-largest-element-in-an-array/', 'https://leetcode.com/problems/kth-largest-element-in-an-array/', 'https://www.geeksforgeeks.org/problems/k-largest-elements4206/1', 'https://www.codingninjas.com/codestudio/problems/k-largest-elements_796005', NULL, NULL),
(247, 11, 'Heaps [Learning, Medium, Hard Problems]', 2, 'Medium Problems', 'Kth smallest element in an array [use priority queue]', 'Medium', 'https://www.geeksforgeeks.org/problems/kth-smallest-element5635/1', NULL, 'https://www.geeksforgeeks.org/problems/kth-smallest-element5635/1', 'https://www.naukri.com/code360/problems/kth-smallest-and-largest-element-of-array_1115488', NULL, NULL),
(248, 11, 'Heaps [Learning, Medium, Hard Problems]', 2, 'Medium Problems', 'Sort K sorted array', 'Easy', 'https://www.geeksforgeeks.org/problems/k-sorted-array1610/1', NULL, 'https://www.geeksforgeeks.org/problems/k-sorted-array1610/1', NULL, NULL, NULL),
(249, 11, 'Heaps [Learning, Medium, Hard Problems]', 2, 'Medium Problems', 'Merge K sorted Lists', 'Hard', 'https://leetcode.com/problems/merge-k-sorted-lists/', 'https://leetcode.com/problems/merge-k-sorted-lists/', 'https://www.geeksforgeeks.org/problems/merge-k-sorted-linked-lists/1', 'https://www.codingninjas.com/studio/problems/merge-k-sorted-lists_992772', NULL, 'https://www.youtube.com/watch?v=1zktEppsdig'),
(250, 11, 'Heaps [Learning, Medium, Hard Problems]', 2, 'Medium Problems', 'Replace Elements by Their Rank', 'Easy', 'https://www.geeksforgeeks.org/problems/replace-elements-by-its-rank-in-the-array/1', NULL, 'https://www.geeksforgeeks.org/problems/replace-elements-by-its-rank-in-the-array/1', 'https://www.codingninjas.com/studio/problems/replace-each-element-of-array-with-its-corresponding-rank_975384', NULL, NULL),
(251, 11, 'Heaps [Learning, Medium, Hard Problems]', 2, 'Medium Problems', 'Task Scheduler', 'Medium', 'https://leetcode.com/problems/task-scheduler/', 'https://leetcode.com/problems/task-scheduler/', 'https://www.geeksforgeeks.org/problems/task-scheduler/1', 'https://www.codingninjas.com/studio/problems/task-scheduler_1070424', NULL, NULL),
(252, 11, 'Heaps [Learning, Medium, Hard Problems]', 2, 'Medium Problems', 'Hand of Straights', 'Medium', 'https://leetcode.com/problems/hand-of-straights/', 'https://leetcode.com/problems/hand-of-straights/', NULL, 'https://www.codingninjas.com/studio/problems/groups-in-ninja-land._1459215', NULL, NULL),
(253, 11, 'Heaps [Learning, Medium, Hard Problems]', 3, 'Hard Problems', 'Design Twitter', 'Medium', 'https://leetcode.com/problems/design-twitter/', 'https://leetcode.com/problems/design-twitter/', 'https://practice.geeksforgeeks.org/problems/design-twitter/1', 'https://www.codingninjas.com/codestudio/problems/design-twitter_8380711', NULL, NULL),
(254, 11, 'Heaps [Learning, Medium, Hard Problems]', 3, 'Hard Problems', 'Minimum Cost to Connect Sticks', 'Medium', 'https://practice.geeksforgeeks.org/problems/minimum-cost-of-ropes-1587115620/1', NULL, 'https://practice.geeksforgeeks.org/problems/minimum-cost-of-ropes-1587115620/1', 'https://www.codingninjas.com/studio/problems/connect-n-ropes-with-minimum-cost_625783', NULL, NULL),
(255, 11, 'Heaps [Learning, Medium, Hard Problems]', 3, 'Hard Problems', 'Kth largest element in a stream of running integers', 'Hard', 'https://leetcode.com/problems/kth-largest-element-in-a-stream/', 'https://leetcode.com/problems/kth-largest-element-in-a-stream/', 'https://www.geeksforgeeks.org/problems/kth-largest-element-in-a-stream2220/1', 'https://www.codingninjas.com/studio/problems/kth-largest-element-in-a-stream_800301', NULL, NULL),
(256, 11, 'Heaps [Learning, Medium, Hard Problems]', 3, 'Hard Problems', 'Maximum Sum Combination', 'Hard', 'https://www.geeksforgeeks.org/problems/maximum-sum-combination/1', NULL, 'https://www.geeksforgeeks.org/problems/maximum-sum-combination/1', NULL, NULL, NULL),
(257, 11, 'Heaps [Learning, Medium, Hard Problems]', 3, 'Hard Problems', 'Find Median from Data Stream', 'Hard', 'https://leetcode.com/problems/find-median-from-data-stream/', 'https://leetcode.com/problems/find-median-from-data-stream/', 'https://www.geeksforgeeks.org/problems/find-median-in-a-stream-1587115620/1', 'https://www.codingninjas.com/studio/problems/median-in-a-stream_975268', NULL, NULL),
(258, 11, 'Heaps [Learning, Medium, Hard Problems]', 3, 'Hard Problems', 'Top K Frequent Elements', 'Medium', 'https://leetcode.com/problems/top-k-frequent-elements/', 'https://leetcode.com/problems/top-k-frequent-elements/', 'https://www.geeksforgeeks.org/problems/top-k-frequent-elements-in-array/1', 'https://www.codingninjas.com/studio/problems/k-most-frequent-elements_3167808', NULL, NULL),
(259, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 1, 'Easy Problems', 'Assign Cookies', 'Easy', 'https://leetcode.com/problems/assign-cookies/', 'https://leetcode.com/problems/assign-cookies/', 'https://www.geeksforgeeks.org/problems/assign-cookies/1', 'https://www.codingninjas.com/codestudio/problems/assign-cookies_8390826', NULL, 'https://youtu.be/DIX2p7vb9co?si=GofAIDimue-Av0Fi'),
(260, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 1, 'Easy Problems', 'Fractional Knapsack', 'Medium', 'https://www.geeksforgeeks.org/problems/fractional-knapsack-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/fractional-knapsack-1587115620/1', 'https://www.codingninjas.com/studio/problems/fractional-knapsack_975286', NULL, 'https://youtu.be/1ibsQrnuEEg?si=8R2By3wpHo0zZVHE'),
(261, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 1, 'Easy Problems', 'Minimum coins', 'Hard', 'https://www.geeksforgeeks.org/problems/-minimum-number-of-coins4426/1', NULL, 'https://www.geeksforgeeks.org/problems/-minimum-number-of-coins4426/1', 'https://www.codingninjas.com/studio/problems/find-minimum-number-of-coins_975277', NULL, 'https://www.youtube.com/watch?v=myPeWb3Y68A'),
(262, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 1, 'Easy Problems', 'Lemonade Change', 'Easy', 'https://leetcode.com/problems/lemonade-change/', 'https://leetcode.com/problems/lemonade-change/', 'https://www.geeksforgeeks.org/problems/lemonade-change/1', 'https://www.codingninjas.com/codestudio/problems/lemonade-change_8224112', NULL, 'https://youtu.be/n_tmibEhO6Q?si=q1NW8MfPy0QU6fIl'),
(263, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 1, 'Easy Problems', 'Valid Paranthesis Checker', 'Hard', 'https://leetcode.com/problems/valid-parenthesis-string/', 'https://leetcode.com/problems/valid-parenthesis-string/', NULL, NULL, NULL, 'https://youtu.be/cHT6sG_hUZI?si=XRHeyh7jOaLaTy3g'),
(264, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'N meetings in one room', 'Medium', 'https://www.geeksforgeeks.org/problems/n-meetings-in-one-room-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/n-meetings-in-one-room-1587115620/1', 'https://www.codingninjas.com/studio/problems/maximum-meetings_1062658', NULL, 'https://youtu.be/mKfhTotEguk?si=2RELeq18mpmIIN3Q'),
(265, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Jump Game - I', 'Easy', 'https://leetcode.com/problems/jump-game/', 'https://leetcode.com/problems/jump-game/', 'https://www.geeksforgeeks.org/problems/jump-game/1', 'https://www.codingninjas.com/studio/problems/jump-game_3164697', NULL, 'https://youtu.be/tZAa_jJ3SwQ?si=voKd7n9VTLDRRNzJ'),
(266, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Jump Game II', 'Medium', 'https://leetcode.com/problems/jump-game-ii/', 'https://leetcode.com/problems/jump-game-ii/', 'https://www.geeksforgeeks.org/problems/minimum-number-of-jumps-1587115620/1', 'https://www.codingninjas.com/studio/problems/jump-game_893178', NULL, 'https://youtu.be/7SBVnw7GSTk?si=9uUouBELh9K3m2jZ'),
(267, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Minimum number of platforms required for a railway', 'Medium', 'https://www.geeksforgeeks.org/problems/minimum-platforms-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/minimum-platforms-1587115620/1', 'https://www.codingninjas.com/studio/problems/minimum-number-of-platforms_799400', NULL, 'https://youtu.be/AsGzwR_FWok?si=165acXU_dtqOHuo9'),
(268, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Job sequencing Problem', 'Medium', 'https://www.geeksforgeeks.org/problems/job-sequencing-problem-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/job-sequencing-problem-1587115620/1', 'https://www.codingninjas.com/studio/problems/job-sequencing-problem_1169460', NULL, 'https://youtu.be/QbwltemZbRg?si=wvcemJ5BLPlTRmkG'),
(269, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Candy', 'Hard', 'https://leetcode.com/problems/candy/', 'https://leetcode.com/problems/candy/', 'https://www.geeksforgeeks.org/problems/candy/1', 'https://www.codingninjas.com/studio/problems/candies_893290', NULL, 'https://youtu.be/IIqVFvKE6RY?si=EjmuXZJNLQLUkEd7'),
(270, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Shortest Job First', 'Medium', 'https://www.geeksforgeeks.org/problems/shortest-job-first/1', NULL, 'https://www.geeksforgeeks.org/problems/shortest-job-first/1', 'https://www.codingninjas.com/studio/problems/sjf_1172165', NULL, 'https://youtu.be/3-QbX1iDbXs?si=IH8QZUblr01F7UoQ'),
(271, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Program for Least Recently Used (LRU) Page Replacement Algorithm', 'Medium', 'https://www.geeksforgeeks.org/problems/page-faults-in-lru5603/1', NULL, 'https://www.geeksforgeeks.org/problems/page-faults-in-lru5603/1', NULL, NULL, NULL),
(272, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Insert Interval', 'Medium', 'https://leetcode.com/problems/insert-interval/', 'https://leetcode.com/problems/insert-interval/', 'https://www.geeksforgeeks.org/problems/insert-interval-1666733333/1', 'https://www.codingninjas.com/studio/problems/-insert-interval_285893', NULL, 'https://youtu.be/xxRE-46OCC8?si=a7aPuIw16zDx2lAa'),
(273, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Merge Intervals', 'Medium', 'https://leetcode.com/problems/merge-intervals/', 'https://leetcode.com/problems/merge-intervals/', 'https://www.geeksforgeeks.org/problems/overlapping-intervals--170633/1', 'https://www.codingninjas.com/studio/problems/merge-intervals_699917', NULL, 'https://www.youtube.com/watch?v=2JzRBPFYbKE&list=PLgUwDviBIf0rPG3Ictpu74YWBQ1CaBkm2&index=6'),
(274, 12, 'Greedy Algorithms [Easy, Medium/Hard]', 2, 'Medium/Hard', 'Non-overlapping Intervals', 'Medium', 'https://leetcode.com/problems/non-overlapping-intervals/', 'https://leetcode.com/problems/non-overlapping-intervals/', 'https://www.geeksforgeeks.org/problems/non-overlapping-intervals/1', 'https://www.codingninjas.com/studio/problems/non-overlapping-intervals_3169341', NULL, 'https://youtu.be/HDHQ8lAWakY?si=JVtLqboGdpUTOVjf'),
(275, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Introduction to Trees', 'Easy', 'https://www.geeksforgeeks.org/problems/introduction-to-trees/1', NULL, 'https://www.geeksforgeeks.org/problems/introduction-to-trees/1', 'https://www.codingninjas.com/studio/problems/number-of-nodes_8162204', NULL, 'https://youtu.be/_ANrF3FJm7I'),
(276, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Introduction', 'Easy', 'https://www.geeksforgeeks.org/problems/binary-tree-representation/1', NULL, 'https://www.geeksforgeeks.org/problems/binary-tree-representation/1', 'https://www.codingninjas.com/codestudio/problems/create-binary-tree_8360671', NULL, 'https://youtu.be/_ANrF3FJm7I'),
(277, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Binary Tree Representation in Java', 'Easy', 'https://www.geeksforgeeks.org/problems/binary-tree-representation/1', NULL, 'https://www.geeksforgeeks.org/problems/binary-tree-representation/1', 'https://www.codingninjas.com/codestudio/problems/create-binary-tree_8360671', NULL, 'https://youtu.be/hyLyW7rP24I'),
(278, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Pre, Post, Inorder in one traversal', 'Easy', 'https://www.codingninjas.com/codestudio/problems/tree-traversal_981269', NULL, NULL, 'https://www.codingninjas.com/codestudio/problems/tree-traversal_981269', NULL, 'https://youtu.be/ySp2epYvgTE'),
(279, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Preorder Traversal', 'Easy', 'https://leetcode.com/problems/binary-tree-preorder-traversal/', 'https://leetcode.com/problems/binary-tree-preorder-traversal/', 'https://www.geeksforgeeks.org/problems/preorder-traversal/1', 'https://www.codingninjas.com/studio/problems/preorder-binary-tree_5948', NULL, 'https://youtu.be/RlUu72JrOCQ'),
(280, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Inorder Traversal of Binary Tree', 'Easy', 'https://leetcode.com/problems/binary-tree-inorder-traversal/', 'https://leetcode.com/problems/binary-tree-inorder-traversal/', 'https://www.geeksforgeeks.org/problems/inorder-traversal/1', 'https://www.codingninjas.com/studio/problems/inorder-traversal_3839605', NULL, 'https://youtu.be/Z_NEgBgbRVI'),
(281, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Postorder Traversal', 'Easy', 'https://leetcode.com/problems/binary-tree-postorder-traversal/', 'https://leetcode.com/problems/binary-tree-postorder-traversal/', 'https://www.geeksforgeeks.org/problems/postorder-traversal/1', 'https://www.codingninjas.com/studio/problems/postorder-traversal_2035933', NULL, 'https://youtu.be/2YBhNLodD8Q'),
(282, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Level Order Traversal', 'Easy', 'https://leetcode.com/problems/binary-tree-level-order-traversal/', 'https://leetcode.com/problems/binary-tree-level-order-traversal/', 'https://practice.geeksforgeeks.org/problems/level-order-traversal/1', NULL, NULL, 'https://youtu.be/EoAsWbO7sqg'),
(283, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Iterative Preorder Traversal of Binary Tree', 'Easy', 'https://leetcode.com/problems/binary-tree-preorder-traversal/', 'https://leetcode.com/problems/binary-tree-preorder-traversal/', 'https://www.geeksforgeeks.org/problems/preorder-traversal/1', 'https://www.codingninjas.com/studio/problems/preorder-binary-tree_5948', NULL, 'https://youtu.be/Bfqd8BsPVuw'),
(284, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Iterative Inorder Traversal of Binary Tree', 'Easy', 'https://leetcode.com/problems/binary-tree-inorder-traversal/', 'https://leetcode.com/problems/binary-tree-inorder-traversal/', 'https://www.geeksforgeeks.org/problems/inorder-traversal/1', 'https://www.codingninjas.com/studio/problems/inorder-traversal_3839605', NULL, 'https://youtu.be/lxTGsVXjwvM'),
(285, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Post-order Traversal of Binary Tree using 2 stack', 'Easy', 'https://leetcode.com/problems/binary-tree-postorder-traversal/', 'https://leetcode.com/problems/binary-tree-postorder-traversal/', 'https://www.geeksforgeeks.org/problems/postorder-traversal/1', 'https://www.codingninjas.com/studio/problems/postorder-traversal_2035933', NULL, 'https://youtu.be/2YBhNLodD8Q'),
(286, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Post-order Traversal of Binary Tree using 1 stack', 'Easy', 'https://leetcode.com/problems/binary-tree-postorder-traversal/', 'https://leetcode.com/problems/binary-tree-postorder-traversal/', 'https://www.geeksforgeeks.org/problems/postorder-traversal/1', 'https://www.codingninjas.com/studio/problems/postorder-traversal_2035933', NULL, 'https://youtu.be/NzIGLLwZBS8'),
(287, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 1, 'Traversals', 'Preorder, Inorder, and Postorder Traversal in one Traversal', 'Easy', 'https://www.geeksforgeeks.org/problems/postorder-traversal-iterative/1', NULL, 'https://www.geeksforgeeks.org/problems/postorder-traversal-iterative/1', 'https://www.codingninjas.com/studio/problems/tree-traversals_981269', NULL, 'https://youtu.be/ySp2epYvgTE'),
(288, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Maximum Depth in BT', 'Medium', 'https://leetcode.com/problems/maximum-depth-of-binary-tree/', 'https://leetcode.com/problems/maximum-depth-of-binary-tree/', 'https://www.geeksforgeeks.org/problems/height-of-binary-tree/1', 'https://www.codingninjas.com/studio/problems/height-of-binary-tree_4609628', NULL, 'https://youtu.be/eD3tmO66aBA'),
(289, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Check for balanced binary tree', 'Medium', 'https://leetcode.com/problems/balanced-binary-tree/', 'https://leetcode.com/problems/balanced-binary-tree/', 'https://www.geeksforgeeks.org/problems/check-for-balanced-tree/1', 'https://www.codingninjas.com/studio/problems/is-height-balanced-binary-tree_975497', NULL, 'https://youtu.be/Yt50Jfbd8Po'),
(290, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Diameter of Binary Tree', 'Easy', 'https://leetcode.com/problems/diameter-of-binary-tree/', 'https://leetcode.com/problems/diameter-of-binary-tree/', 'https://www.geeksforgeeks.org/problems/diameter-of-binary-tree/1', 'https://www.codingninjas.com/studio/problems/diameter-of-binary-tree_920552', NULL, 'https://youtu.be/Rezetez59Nk'),
(291, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Maximum path sum', 'Medium', 'https://leetcode.com/problems/binary-tree-maximum-path-sum/', 'https://leetcode.com/problems/binary-tree-maximum-path-sum/', 'https://www.geeksforgeeks.org/problems/maximum-path-sum-from-any-node/1', 'https://www.codingninjas.com/studio/problems/maximum-sum-path-of-a-binary-tree._1214968', NULL, 'https://youtu.be/WszrfSwMz58'),
(292, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Check if two trees are identical or not', 'Medium', 'https://leetcode.com/problems/same-tree/', 'https://leetcode.com/problems/same-tree/', 'https://www.geeksforgeeks.org/problems/determine-if-two-trees-are-identical/1', 'https://www.codingninjas.com/studio/problems/check-identical-trees_799364', NULL, 'https://youtu.be/BhuvF_-PWS0'),
(293, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Zig Zag or Spiral Traversal', 'Medium', 'https://leetcode.com/problems/binary-tree-zigzag-level-order-traversal/', 'https://leetcode.com/problems/binary-tree-zigzag-level-order-traversal/', 'https://www.geeksforgeeks.org/problems/zigzag-tree-traversal/1', 'https://www.codingninjas.com/studio/problems/zigzag-binary-tree-traversal_920532', NULL, 'https://youtu.be/3OXWEdlIGl4'),
(294, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Boundary Traversal', 'Medium', 'https://leetcode.com/problems/boundary-of-binary-tree/', 'https://leetcode.com/problems/boundary-of-binary-tree/', 'https://www.geeksforgeeks.org/problems/boundary-traversal-of-binary-tree/0', 'https://www.codingninjas.com/studio/problems/boundary-traversal-of-binary-tree_790725', NULL, 'https://youtu.be/0ca1nvR0be4'),
(295, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Vertical Order Traversal', 'Medium', 'https://leetcode.com/problems/vertical-order-traversal-of-a-binary-tree/', 'https://leetcode.com/problems/vertical-order-traversal-of-a-binary-tree/', 'https://www.geeksforgeeks.org/problems/print-a-binary-tree-in-vertical-order/0', 'https://www.codingninjas.com/studio/problems/vertical-order-traversal_3622711', NULL, 'https://youtu.be/q_a6lpbKJdw'),
(296, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Top View of BT', 'Medium', 'https://www.geeksforgeeks.org/problems/top-view-of-binary-tree/1', NULL, 'https://www.geeksforgeeks.org/problems/top-view-of-binary-tree/1', 'https://www.codingninjas.com/studio/problems/top-view-of-binary-tree_799401', NULL, 'https://youtu.be/Et9OCDNvJ78'),
(297, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Bottom view of BT', 'Medium', 'https://www.geeksforgeeks.org/problems/bottom-view-of-binary-tree/1', NULL, 'https://www.geeksforgeeks.org/problems/bottom-view-of-binary-tree/1', 'https://www.codingninjas.com/studio/problems/bottom-view-of-binary-tree_893110', NULL, 'https://youtu.be/0FtVY6I4pB8'),
(298, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Right/Left View of Binary Tree', 'Medium', 'https://leetcode.com/problems/binary-tree-right-side-view/', 'https://leetcode.com/problems/binary-tree-right-side-view/', 'https://www.geeksforgeeks.org/problems/left-view-of-binary-tree/1', 'https://www.codingninjas.com/studio/problems/left-view-of-binary-tree_625707', NULL, 'https://youtu.be/KV4mRzTjlAk'),
(299, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 2, 'Medium Problems', 'Symmetric Binary Tree', 'Medium', 'https://leetcode.com/problems/symmetric-tree/', 'https://leetcode.com/problems/symmetric-tree/', 'https://www.geeksforgeeks.org/problems/symmetric-tree/1', 'https://www.codingninjas.com/studio/problems/symmetric-tree_981177', NULL, 'https://youtu.be/nKggiEpBE'),
(300, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Print root to leaf path in BT', 'Medium', 'https://www.geeksforgeeks.org/problems/root-to-leaf-paths/1', NULL, 'https://www.geeksforgeeks.org/problems/root-to-leaf-paths/1', 'https://www.codingninjas.com/studio/problems/all-root-to-leaf-paths-in-binary-tree._983599', NULL, 'https://youtu.be/fmflMqVOC7k'),
(301, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'LCA in BT', 'Hard', 'https://leetcode.com/problems/lowest-common-ancestor-of-a-binary-tree/', 'https://leetcode.com/problems/lowest-common-ancestor-of-a-binary-tree/', 'https://www.geeksforgeeks.org/problems/lowest-common-ancestor-in-a-binary-tree/1', 'https://www.codingninjas.com/studio/problems/lca-of-binary-tree_920541', NULL, 'https://youtu.be/_-QHfMDde90'),
(302, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Maximum Width of BT', 'Medium', 'https://leetcode.com/problems/maximum-width-of-binary-tree/', 'https://leetcode.com/problems/maximum-width-of-binary-tree/', 'https://www.geeksforgeeks.org/problems/maximum-width-of-tree/1', 'https://www.codingninjas.com/studio/problems/maximum-width-in-binary-tree_763671', NULL, 'https://youtu.be/ZbybYvcVLks'),
(303, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Children Sum Property in Binary Tree', 'Medium', 'https://www.geeksforgeeks.org/problems/children-sum-parent/1', NULL, 'https://www.geeksforgeeks.org/problems/children-sum-parent/1', 'https://www.codingninjas.com/studio/problems/children-sum-property_8357239', NULL, 'https://youtu.be/fnmisPM6cVo'),
(304, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Print all nodes at a distance of K in BT', 'Hard', 'https://leetcode.com/problems/all-nodes-distance-k-in-binary-tree/', 'https://leetcode.com/problems/all-nodes-distance-k-in-binary-tree/', 'https://www.geeksforgeeks.org/problems/nodes-at-given-distance-in-binary-tree/1', 'https://www.codingninjas.com/studio/problems/print-nodes-at-distance-k-from-a-given-node_842560', NULL, 'https://youtu.be/i9ORlEy6EsI'),
(305, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Minimum time taken to burn the BT from a given Node', 'Hard', 'https://www.geeksforgeeks.org/problems/burning-tree/1', NULL, 'https://www.geeksforgeeks.org/problems/burning-tree/1', 'https://www.codingninjas.com/studio/problems/time-to-burn-tree_1469067', NULL, 'https://youtu.be/2r5wLmQfD6g'),
(306, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Count total nodes in a complete BT', 'Easy', 'https://leetcode.com/problems/count-complete-tree-nodes/', 'https://leetcode.com/problems/count-complete-tree-nodes/', 'https://www.geeksforgeeks.org/problems/count-number-of-nodes-in-a-binary-tree/1', 'https://www.codingninjas.com/studio/problems/nodes-in-complete-binary-tree_1281151', NULL, 'https://youtu.be/u-yWemKGWO0'),
(307, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Requirements needed to construct a unique BT', 'Medium', 'https://www.codingninjas.com/studio/problems/unique-binary-tree_8180906', NULL, NULL, 'https://www.codingninjas.com/studio/problems/unique-binary-tree_8180906', NULL, 'https://youtu.be/9GMECGQgWrQ'),
(308, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Construct a BT from Preorder and Inorder', 'Hard', 'https://leetcode.com/problems/construct-binary-tree-from-preorder-and-inorder-traversal/', 'https://leetcode.com/problems/construct-binary-tree-from-preorder-and-inorder-traversal/', 'https://www.geeksforgeeks.org/problems/construct-tree-1/1', 'https://www.codingninjas.com/studio/problems/construct-binary-tree-from-inorder-and-preorder-traversal_920539', NULL, 'https://youtu.be/aZNaLrVebKQ'),
(309, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Construct the Binary Tree from Postorder and Inorder Traversal', 'Hard', 'https://leetcode.com/problems/construct-binary-tree-from-inorder-and-postorder-traversal/', 'https://leetcode.com/problems/construct-binary-tree-from-inorder-and-postorder-traversal/', 'https://www.geeksforgeeks.org/problems/tree-from-postorder-and-inorder/1', 'https://www.codingninjas.com/studio/problems/construct-binary-tree-from-inorder-and-postorder-traversal_1266106', NULL, 'https://youtu.be/LgLRTaEMRVc'),
(310, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Serialize and De-serialize BT', 'Hard', 'https://leetcode.com/problems/serialize-and-deserialize-binary-tree/', 'https://leetcode.com/problems/serialize-and-deserialize-binary-tree/', 'https://www.geeksforgeeks.org/problems/serialize-and-deserialize-a-binary-tree/1', 'https://www.codingninjas.com/studio/problems/serialize-and-deserialize-binary-tree_920328', NULL, 'https://youtu.be/-YbXySKJsX8'),
(311, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Morris Preorder Traversal of a Binary Tree', 'Hard', 'https://leetcode.com/problems/binary-tree-preorder-traversal/', 'https://leetcode.com/problems/binary-tree-preorder-traversal/', 'https://www.geeksforgeeks.org/problems/preorder-traversal/1', 'https://www.codingninjas.com/studio/problems/preorder-binary-tree_5948', NULL, 'https://youtu.be/80Zug6D1_r4'),
(312, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Morris Inorder Traversal of a Binary Tree', 'Hard', 'https://leetcode.com/problems/binary-tree-inorder-traversal/', 'https://leetcode.com/problems/binary-tree-inorder-traversal/', 'https://www.geeksforgeeks.org/problems/inorder-traversal/1', 'https://www.codingninjas.com/studio/problems/inorder-traversal_3839605', NULL, 'https://youtu.be/80Zug6D1_r4'),
(313, 13, 'Binary Trees [Traversals, Medium and Hard Problems]', 3, 'Hard Problems', 'Flatten Binary Tree to Linked List', 'Medium', 'https://leetcode.com/problems/flatten-binary-tree-to-linked-list/', 'https://leetcode.com/problems/flatten-binary-tree-to-linked-list/', 'https://www.geeksforgeeks.org/problems/flatten-binary-tree-to-linked-list/1', 'https://www.codingninjas.com/studio/problems/flatten-binary-tree-to-linked-list_1112615', NULL, 'https://youtu.be/sWf7k1x9XR4'),
(314, 14, 'Binary Search Trees [Concept and Problems]', 1, 'Concepts', 'Introduction to BST', 'Easy', 'https://www.geeksforgeeks.org/problems/binary-search-trees/1', NULL, 'https://www.geeksforgeeks.org/problems/binary-search-trees/1', 'https://www.codingninjas.com/studio/problems/binary-search-trees_8160443', NULL, 'https://youtu.be/p7-9UvDQZ3w'),
(315, 14, 'Binary Search Trees [Concept and Problems]', 1, 'Concepts', 'Search in a Binary Search Tree', 'Easy', 'https://leetcode.com/problems/search-in-a-binary-search-tree/', 'https://leetcode.com/problems/search-in-a-binary-search-tree/', 'https://practice.geeksforgeeks.org/problems/search-a-node-in-bst/1', 'https://www.codingninjas.com/studio/problems/search-in-bst_1402878', NULL, 'https://youtu.be/KcNt6v_56cc'),
(316, 14, 'Binary Search Trees [Concept and Problems]', 1, 'Concepts', 'Find Min/Max in BST', 'Easy', 'https://practice.geeksforgeeks.org/problems/minimum-element-in-bst/1', NULL, 'https://practice.geeksforgeeks.org/problems/minimum-element-in-bst/1', 'https://www.codingninjas.com/studio/problems/minimum-element-in-bst_8160462', NULL, NULL),
(317, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Floor and Ceil in a BST', 'Easy', 'https://practice.geeksforgeeks.org/problems/implementing-ceil-in-bst/1', NULL, 'https://practice.geeksforgeeks.org/problems/implementing-ceil-in-bst/1', 'https://www.codingninjas.com/studio/problems/ceil-from-bst_920464', NULL, 'https://www.youtube.com/watch?v=xm_W1ub-K-w&list=PLgUwDviBIf0q8Hkd7bK2Bpryj2xVJk8Vk&index=43'),
(318, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Floor in a Binary Search Tree', 'Easy', 'https://www.geeksforgeeks.org/problems/floor-in-bst/1', NULL, 'https://www.geeksforgeeks.org/problems/floor-in-bst/1', 'https://www.codingninjas.com/codestudio/problems/floor-from-bst_625868', NULL, 'https://youtu.be/xm_W1ub-K-w'),
(319, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Insert a given node in BST', 'Medium', 'https://leetcode.com/problems/insert-into-a-binary-search-tree/', 'https://leetcode.com/problems/insert-into-a-binary-search-tree/', 'https://practice.geeksforgeeks.org/problems/insert-a-node-in-a-bst/1', 'https://www.codingninjas.com/studio/problems/insert-into-a-binary-search-tree_1279913', NULL, 'https://youtu.be/FiFiNvM29ps'),
(320, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Delete a node in BST', 'Medium', 'https://leetcode.com/problems/delete-node-in-a-bst/', 'https://leetcode.com/problems/delete-node-in-a-bst/', 'https://practice.geeksforgeeks.org/problems/delete-a-node-from-bst/1', 'https://www.codingninjas.com/studio/problems/delete-node-in-bst_920381', NULL, 'https://youtu.be/kouxiP_H5WE'),
(321, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Kth Smallest and Largest element in BST', 'Medium', 'https://leetcode.com/problems/kth-smallest-element-in-a-bst/', 'https://leetcode.com/problems/kth-smallest-element-in-a-bst/', 'https://practice.geeksforgeeks.org/problems/find-k-th-smallest-element-in-bst/1', 'https://www.codingninjas.com/studio/problems/kth-smallest-node-in-bst_920441', NULL, 'https://youtu.be/9TJYWh0adfk'),
(322, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Check if a tree is a BST or not', 'Medium', 'https://leetcode.com/problems/validate-binary-search-tree/', 'https://leetcode.com/problems/validate-binary-search-tree/', 'https://www.geeksforgeeks.org/problems/check-for-bst/1', 'https://www.codingninjas.com/studio/problems/check-bst_5975', NULL, 'https://youtu.be/f-sj7I5oXEI'),
(323, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'LCA in BST', 'Medium', 'https://leetcode.com/problems/lowest-common-ancestor-of-a-binary-search-tree/', 'https://leetcode.com/problems/lowest-common-ancestor-of-a-binary-search-tree/', 'https://practice.geeksforgeeks.org/problems/lowest-common-ancestor-in-a-bst/1', NULL, NULL, 'https://youtu.be/cX_kPV_foZc'),
(324, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Construct a BST from a preorder traversal', 'Medium', 'https://leetcode.com/problems/construct-binary-search-tree-from-preorder-traversal/', 'https://leetcode.com/problems/construct-binary-search-tree-from-preorder-traversal/', 'https://practice.geeksforgeeks.org/problems/preorder-to-postorder4423/1', 'https://www.codingninjas.com/studio/problems/construct-bst-from-preorder-traversal_2689307', NULL, 'https://youtu.be/UmJT3j26t1I'),
(325, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Inorder Successor/Predecessor in BST', 'Medium', 'https://leetcode.com/problems/inorder-successor-in-bst/', 'https://leetcode.com/problems/inorder-successor-in-bst/', 'https://practice.geeksforgeeks.org/problems/predecessor-and-successor/1', 'https://www.codingninjas.com/studio/problems/predecessor-and-successor-in-bst_893049', NULL, 'https://youtu.be/SXKAD2svfmI'),
(326, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'BST-Iterator', 'Hard', 'https://leetcode.com/problems/binary-search-tree-iterator/', 'https://leetcode.com/problems/binary-search-tree-iterator/', NULL, NULL, NULL, 'https://youtu.be/D2jMcmxU4bs'),
(327, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Merge 2 BST''s', 'Hard', 'https://leetcode.com/problems/merge-bsts-to-create-single-bst/description/', 'https://leetcode.com/problems/merge-bsts-to-create-single-bst/description/', 'https://practice.geeksforgeeks.org/problems/merge-two-bst-s/1', 'https://www.codingninjas.com/studio/problems/merge-two-bsts_920474', NULL, NULL),
(328, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Two Sum In BST | Check if there exists a pair with Sum K', 'Hard', 'https://leetcode.com/problems/two-sum-iv-input-is-a-bst/', 'https://youtu.be/ssL3sHwPeb4', NULL, 'https://leetcode.com/problems/two-sum-iv-input-is-a-bst/', NULL, NULL),
(329, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Correct BST with two nodes swapped', 'Hard', 'https://leetcode.com/problems/recover-binary-search-tree/', 'https://leetcode.com/problems/recover-binary-search-tree/', 'https://www.geeksforgeeks.org/problems/fixed-two-nodes-of-a-bst/1', 'https://www.codingninjas.com/studio/problems/fix-bst_873137', NULL, 'https://youtu.be/ZWGW7FminDM'),
(330, 14, 'Binary Search Trees [Concept and Problems]', 2, 'Practice Problems', 'Largest BST in Binary Tree', 'Hard', 'https://leetcode.com/problems/maximum-sum-bst-in-binary-tree/', 'https://leetcode.com/problems/maximum-sum-bst-in-binary-tree/', 'https://practice.geeksforgeeks.org/problems/largest-bst/1', 'https://www.codingninjas.com/studio/problems/size-of-largest-bst-in-binary-tree_893103', NULL, 'https://youtu.be/X0oXMdtUDwo'),
(331, 15, 'Graphs [Concepts & Problems]', 1, 'Learning', 'Introduction to Graph', 'Easy', 'https://www.geeksforgeeks.org/problems/graph-and-vertices/1', NULL, 'https://www.geeksforgeeks.org/problems/graph-and-vertices/1', 'https://www.codingninjas.com/studio/problems/counting-graphs_8357237', NULL, 'https://www.youtube.com/watch?v=M3_pLsDdeuU'),
(332, 15, 'Graphs [Concepts & Problems]', 1, 'Learning', 'Graph Representation | C++', 'Easy', 'https://www.geeksforgeeks.org/problems/print-adjacency-list-1587115620/1', 'https://youtu.be/3oI-34aPMWM', NULL, NULL, NULL, NULL),
(333, 15, 'Graphs [Concepts & Problems]', 1, 'Learning', 'Graph Representation | Java', 'Easy', 'https://www.geeksforgeeks.org/problems/print-adjacency-list-1587115620/1', 'https://youtu.be/3oI-34aPMWM', NULL, NULL, NULL, NULL),
(334, 15, 'Graphs [Concepts & Problems]', 1, 'Learning', 'Connected Components', 'Medium', 'https://leetcode.com/problems/number-of-connected-components-in-an-undirected-graph/', 'https://leetcode.com/problems/number-of-connected-components-in-an-undirected-graph/', 'https://www.geeksforgeeks.org/problems/number-of-provinces/1', 'https://www.codingninjas.com/studio/problems/find-the-number-of-states_1377943', NULL, 'https://youtu.be/lea-Wl_uWXY'),
(335, 15, 'Graphs [Concepts & Problems]', 1, 'Learning', 'Traversal Techniques', 'Medium', 'https://practice.geeksforgeeks.org/problems/bfs-traversal-of-graph/1', NULL, 'https://practice.geeksforgeeks.org/problems/bfs-traversal-of-graph/1', 'https://www.codingninjas.com/studio/problems/bfs-in-graph_973002', NULL, 'https://www.youtube.com/watch?v=-tgVpUgsQ5k&t=900s'),
(336, 15, 'Graphs [Concepts & Problems]', 1, 'Learning', 'DFS', 'Medium', 'https://practice.geeksforgeeks.org/problems/depth-first-traversal-for-a-graph/1', NULL, 'https://practice.geeksforgeeks.org/problems/depth-first-traversal-for-a-graph/1', 'https://www.codingninjas.com/studio/problems/dfs-traversal_630462', NULL, 'https://youtu.be/Qzf1a--rhp8'),
(337, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Number of provinces', 'Medium', 'https://leetcode.com/problems/number-of-provinces/', 'https://leetcode.com/problems/number-of-provinces/', 'https://practice.geeksforgeeks.org/problems/number-of-provinces/1', 'https://www.codingninjas.com/studio/problems/find-the-number-of-states_1377943', NULL, 'https://youtu.be/ACzkVtewUYA'),
(338, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Connected Components Problem in Matrix', 'Medium', 'https://www.geeksforgeeks.org/problems/number-of-provinces/1', NULL, 'https://www.geeksforgeeks.org/problems/number-of-provinces/1', 'https://www.codingninjas.com/studio/problems/find-the-number-of-states_1377943', NULL, NULL),
(339, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Rotten Oranges', 'Medium', 'https://leetcode.com/problems/rotting-oranges/', 'https://leetcode.com/problems/rotting-oranges/', 'https://www.geeksforgeeks.org/problems/rotten-oranges2536/1', 'https://www.codingninjas.com/studio/problems/rotting-oranges_701655', NULL, 'https://www.youtube.com/watch?v=yf3oUhkvqA0'),
(340, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Flood fill algorithm', 'Medium', 'https://leetcode.com/problems/flood-fill/', 'https://leetcode.com/problems/flood-fill/', 'https://practice.geeksforgeeks.org/problems/flood-fill-algorithm1856/1', 'https://www.codingninjas.com/studio/problems/flood-fill-_1082141', NULL, NULL),
(341, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Cycle Detection in Undirected Graph (bfs)', 'Hard', 'https://practice.geeksforgeeks.org/problems/detect-cycle-in-an-undirected-graph/1', NULL, 'https://practice.geeksforgeeks.org/problems/detect-cycle-in-an-undirected-graph/1', 'https://www.codingninjas.com/studio/problems/detect-cycle-in-an-undirected-graph-_758967', NULL, 'https://youtu.be/BPlrALf1LDU'),
(342, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Detect a cycle in an undirected graph', 'Hard', 'https://practice.geeksforgeeks.org/problems/detect-cycle-in-an-undirected-graph/1', NULL, 'https://practice.geeksforgeeks.org/problems/detect-cycle-in-an-undirected-graph/1', 'https://www.codingninjas.com/studio/problems/detect-cycle-in-an-undirected-graph-_758967', NULL, 'https://youtu.be/zQ3zgFypzX4'),
(343, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Distance of nearest cell having one', 'Medium', 'https://leetcode.com/problems/01-matrix/', 'https://leetcode.com/problems/01-matrix/', 'https://practice.geeksforgeeks.org/problems/distance-of-nearest-cell-having-1-1587115620/1', 'https://www.codingninjas.com/studio/problems/distance-of-nearest-cell-having-1-in-a-binary-matrix_1169913', NULL, 'https://youtu.be/edXdVwkYHF8'),
(344, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Surrounded Regions', 'Medium', 'https://leetcode.com/problems/surrounded-regions/', 'https://leetcode.com/problems/surrounded-regions/', 'https://www.geeksforgeeks.org/problems/replace-os-with-xs0052/1', 'https://www.codingninjas.com/studio/problems/replace-%E2%80%98o%E2%80%99-with-%E2%80%98x%E2%80%99_630517', NULL, 'https://youtu.be/BtdgAys4yMk'),
(345, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Number of enclaves', 'Medium', 'https://leetcode.com/problems/number-of-enclaves/description/', 'https://leetcode.com/problems/number-of-enclaves/description/', 'https://practice.geeksforgeeks.org/problems/number-of-enclaves/1', 'https://www.codingninjas.com/studio/problems/matrix-traps_8365440', NULL, 'https://youtu.be/rxKcepXQgU4'),
(346, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Word ladder I', 'Hard', 'https://leetcode.com/problems/word-ladder/', 'https://leetcode.com/problems/word-ladder/', 'https://practice.geeksforgeeks.org/problems/word-ladder/1', 'https://www.codingninjas.com/studio/problems/word-ladder_1102319', NULL, 'https://youtu.be/tRPda0rcf8E'),
(347, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Word ladder II', 'Hard', 'https://leetcode.com/problems/word-ladder-ii/', 'https://leetcode.com/problems/word-ladder-ii/', 'https://practice.geeksforgeeks.org/problems/word-ladder-ii/1', 'https://www.codingninjas.com/codestudio/problems/shortest-transition-paths_8391015', NULL, 'https://youtu.be/AD4SFl7tu7I?si=EpcJQTWm2YeURvEG'),
(348, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Number of islands', 'Medium', 'https://leetcode.com/problems/number-of-islands/', 'https://leetcode.com/problems/number-of-islands/', 'https://practice.geeksforgeeks.org/problems/number-of-distinct-islands/1', 'https://www.codingninjas.com/studio/problems/distinct-islands_630460', NULL, 'https://www.youtube.com/watch?v=muncqlKJrH0&list=PLgUwDviBIf0oE3gA41TKO2H5bHpPd7fzn&index=8'),
(349, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Bipartite Graph (DFS)', 'Hard', 'https://leetcode.com/problems/is-graph-bipartite/', 'https://leetcode.com/problems/is-graph-bipartite/', 'https://practice.geeksforgeeks.org/problems/bipartite-graph/1', 'https://www.codingninjas.com/studio/problems/check-bipartite-graph-_920551', NULL, 'https://youtu.be/KG5YFfR0j8A'),
(350, 15, 'Graphs [Concepts & Problems]', 2, 'Problems on BFS/DFS', 'Cycle Detection in Directed Graph (DFS)', 'Hard', 'https://practice.geeksforgeeks.org/problems/detect-cycle-in-a-directed-graph/1', NULL, 'https://practice.geeksforgeeks.org/problems/detect-cycle-in-a-directed-graph/1', 'https://www.codingninjas.com/studio/problems/detect-cycle-in-a-directed-graph-_920545', NULL, 'https://youtu.be/9twcmtQj4DU'),
(351, 15, 'Graphs [Concepts & Problems]', 3, 'Topo Sort and Problems', 'Topo Sort', 'Hard', 'https://practice.geeksforgeeks.org/problems/topological-sort/1', NULL, 'https://practice.geeksforgeeks.org/problems/topological-sort/1', 'https://www.codingninjas.com/studio/problems/topological-sorting_973003', NULL, 'https://youtu.be/5lZ0iJMrUMk'),
(352, 15, 'Graphs [Concepts & Problems]', 3, 'Topo Sort and Problems', 'Topological sort or Kahn''s algorithm', 'Hard', 'https://www.geeksforgeeks.org/problems/topological-sort/1', NULL, 'https://www.geeksforgeeks.org/problems/topological-sort/1', 'https://www.codingninjas.com/studio/problems/topological-sorting_973003', NULL, 'https://youtu.be/73sneFXuTEg'),
(353, 15, 'Graphs [Concepts & Problems]', 3, 'Topo Sort and Problems', 'Detect a cycle in a directed graph', 'Hard', 'https://practice.geeksforgeeks.org/problems/detect-cycle-in-a-directed-graph/1', NULL, 'https://practice.geeksforgeeks.org/problems/detect-cycle-in-a-directed-graph/1', 'https://www.codingninjas.com/studio/problems/detect-cycle-in-a-directed-graph_1062626', NULL, 'https://youtu.be/iTBaI90lpDQ'),
(354, 15, 'Graphs [Concepts & Problems]', 3, 'Topo Sort and Problems', 'Course Schedule I', 'Hard', 'https://leetcode.com/problems/course-schedule/', 'https://leetcode.com/problems/course-schedule/', 'https://www.geeksforgeeks.org/problems/course-schedule-i/1', 'https://www.naukri.com/code360/problems/course-schedule_985288', NULL, 'https://youtu.be/WAOfKpxYHR8'),
(355, 15, 'Graphs [Concepts & Problems]', 3, 'Topo Sort and Problems', 'Course Schedule II', 'Medium', 'https://leetcode.com/problems/course-schedule-ii/', 'https://leetcode.com/problems/course-schedule-ii/', 'https://www.geeksforgeeks.org/problems/course-schedule/1', 'https://www.codingninjas.com/studio/problems/course-schedule-ii_1069243', NULL, 'https://youtu.be/WAOfKpxYHR8'),
(356, 15, 'Graphs [Concepts & Problems]', 3, 'Topo Sort and Problems', 'Find eventual safe states', 'Hard', 'https://leetcode.com/problems/find-eventual-safe-states/', 'https://leetcode.com/problems/find-eventual-safe-states/', 'https://practice.geeksforgeeks.org/problems/eventual-safe-states/1', 'https://www.codingninjas.com/studio/problems/safe-nodes-in-the-graph_1376703', NULL, 'https://youtu.be/2gtg3VsDGyc'),
(357, 15, 'Graphs [Concepts & Problems]', 3, 'Topo Sort and Problems', 'Alien Dictionary', 'Hard', 'https://leetcode.com/problems/alien-dictionary/solution/', 'https://leetcode.com/problems/alien-dictionary/solution/', 'https://practice.geeksforgeeks.org/problems/alien-dictionary/1', 'https://www.codingninjas.com/studio/problems/alien-dictionary_630423', NULL, 'https://youtu.be/U3N_je7tWAs'),
(358, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Shortest path in undirected graph with unit weights', 'Hard', 'https://www.geeksforgeeks.org/problems/shortest-path-in-undirected-graph-having-unit-distance/1', NULL, 'https://www.geeksforgeeks.org/problems/shortest-path-in-undirected-graph-having-unit-distance/1', 'https://www.codingninjas.com/codestudio/problems/single-source-shortest-path_8416371', NULL, 'https://www.youtube.com/watch?v=C4gxoTaI71U&list=PLgUwDviBIf0oE3gA41TKO2H5bHpPd7fzn&index=28'),
(359, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Shortest path in DAG', 'Hard', 'https://www.geeksforgeeks.org/problems/shortest-path-in-undirected-graph/1', NULL, 'https://www.geeksforgeeks.org/problems/shortest-path-in-undirected-graph/1', 'https://www.codingninjas.com/codestudio/problems/shortest-path-in-dag_8381897', NULL, 'https://www.youtube.com/watch?v=ZUFQfFaU-8U&list=PLgUwDviBIf0oE3gA41TKO2H5bHpPd7fzn&index=27'),
(360, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Djisktra''s Algorithm', 'Hard', 'https://practice.geeksforgeeks.org/problems/implementing-dijkstra-set-1-adjacency-matrix/1', NULL, 'https://practice.geeksforgeeks.org/problems/implementing-dijkstra-set-1-adjacency-matrix/1', 'https://www.codingninjas.com/studio/problems/dijkstra''s-shortest-path_985358', NULL, 'https://www.youtube.com/watch?v=rp1SMw7HSO8&list=PLgUwDviBIf0oE3gA41TKO2H5bHpPd7fzn&index=35'),
(361, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Why priority Queue is used in Djisktra''s Algorithm', 'Hard', 'https://www.geeksforgeeks.org/problems/implementing-dijkstra-set-1-adjacency-matrix/1', NULL, 'https://www.geeksforgeeks.org/problems/implementing-dijkstra-set-1-adjacency-matrix/1', 'https://www.codingninjas.com/studio/problems/dijkstra''s-shortest-path_985358', NULL, 'https://www.youtube.com/watch?v=3dINsjyfooY'),
(362, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Shortest Distance in a Binary Maze', 'Hard', 'https://leetcode.com/problems/shortest-path-in-binary-matrix/', 'https://leetcode.com/problems/shortest-path-in-binary-matrix/', 'https://www.geeksforgeeks.org/problems/shortest-path-in-a-binary-maze-1655453161/1', 'https://www.codingninjas.com/studio/problems/shortest-path-in-a-binary-maze_893065', NULL, 'https://www.youtube.com/watch?v=U5Mw4eyUmw4&list=PLgUwDviBIf0oE3gA41TKO2H5bHpPd7fzn&index=36'),
(363, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Path with minimum effort', 'Hard', 'https://leetcode.com/problems/path-with-minimum-effort/', 'https://leetcode.com/problems/path-with-minimum-effort/', 'https://www.geeksforgeeks.org/problems/path-with-minimum-effort/1', 'https://www.codingninjas.com/studio/problems/path-with-minimum-effort_1380958', NULL, 'https://youtu.be/0ytpZyiZFhA'),
(364, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Cheapest flight within K stops', 'Hard', 'https://leetcode.com/problems/cheapest-flights-within-k-stops/', 'https://leetcode.com/problems/cheapest-flights-within-k-stops/', 'https://www.geeksforgeeks.org/problems/cheapest-flights-within-k-stops/1', 'https://www.codingninjas.com/studio/problems/saving-money_1171195', NULL, 'https://youtu.be/9XybHVqTHcQ'),
(365, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Network Delay Time', 'Medium', 'https://leetcode.com/problems/network-delay-time/', 'https://leetcode.com/problems/network-delay-time/', 'https://www.geeksforgeeks.org/problems/alex-travelling/1', 'https://www.codingninjas.com/studio/problems/network-delay-time_1382215', NULL, NULL),
(366, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Number of ways to arrive at destination', 'Hard', 'https://leetcode.com/problems/number-of-ways-to-arrive-at-destination/', 'https://leetcode.com/problems/number-of-ways-to-arrive-at-destination/', 'https://practice.geeksforgeeks.org/problems/number-of-ways-to-arrive-at-destination/1', 'https://www.codingninjas.com/studio/problems/number-of-ways_8360639', NULL, 'https://youtu.be/_-0mx0SmYxA'),
(367, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Minimum multiplications to reach end', 'Hard', 'https://www.geeksforgeeks.org/problems/minimum-multiplications-to-reach-end/1', NULL, 'https://www.geeksforgeeks.org/problems/minimum-multiplications-to-reach-end/1', 'https://www.codingninjas.com/studio/problems/minimum-operations_8360665', NULL, 'https://www.youtube.com/watch?v=_BvEJ3VIDWw&list=PLgUwDviBIf0oE3gA41TKO2H5bHpPd7fzn&index=39'),
(368, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Bellman Ford Algorithm', 'Hard', 'https://practice.geeksforgeeks.org/problems/distance-from-the-source-bellman-ford-algorithm/1', NULL, 'https://practice.geeksforgeeks.org/problems/distance-from-the-source-bellman-ford-algorithm/1', 'https://www.codingninjas.com/studio/problems/bellman-ford_2041977', NULL, 'https://youtu.be/0vVofAhAYjc'),
(369, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Floyd warshall algorithm', 'Hard', 'https://practice.geeksforgeeks.org/problems/implementing-floyd-warshall2042/1', NULL, 'https://practice.geeksforgeeks.org/problems/implementing-floyd-warshall2042/1', 'https://www.codingninjas.com/studio/problems/floyd-warshall_2041979', NULL, 'https://www.youtube.com/watch?v=YbY8cVwWAvw&list=PLgUwDviBIf0oE3gA41TKO2H5bHpPd7fzn&index=42'),
(370, 15, 'Graphs [Concepts & Problems]', 4, 'Shortest Path Algorithms and Problems', 'Find the city with the smallest number of neighbors', 'Hard', 'https://leetcode.com/problems/find-the-city-with-the-smallest-number-of-neighbors-at-a-threshold-distance/', 'https://leetcode.com/problems/find-the-city-with-the-smallest-number-of-neighbors-at-a-threshold-distance/', 'https://practice.geeksforgeeks.org/problems/city-with-the-smallest-number-of-neighbors-at-a-threshold-distance/0/', 'https://www.codingninjas.com/studio/problems/find-the-city-with-the-smallest-number-of-neighbors-at-a-threshold-distance_1264289', NULL, 'https://www.youtube.com/watch?v=PwMVNSJ5SLI&list=PLgUwDviBIf0oE3gA41TKO2H5bHpPd7fzn&index=43'),
(371, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'MST theory', 'Easy', 'https://practice.geeksforgeeks.org/problems/minimum-spanning-tree/1', NULL, 'https://practice.geeksforgeeks.org/problems/minimum-spanning-tree/1', 'https://www.codingninjas.com/studio/problems/minimum-spanning-tree_631769', NULL, 'https://youtu.be/ZSPjZuZWCME'),
(372, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Prim''s Algorithm', 'Hard', 'https://practice.geeksforgeeks.org/problems/minimum-spanning-tree/1', NULL, 'https://practice.geeksforgeeks.org/problems/minimum-spanning-tree/1', 'https://www.codingninjas.com/studio/problems/minimum-spanning-tree_631769', NULL, 'https://youtu.be/mJcZjjKzeqk'),
(373, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Disjoint Set', 'Hard', 'https://www.geeksforgeeks.org/problems/disjoint-set-union-find/1', NULL, 'https://www.geeksforgeeks.org/problems/disjoint-set-union-find/1', NULL, NULL, 'https://youtu.be/aBxjDBC4M1U'),
(374, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Find the MST weight', 'Hard', 'https://www.geeksforgeeks.org/problems/minimum-spanning-tree/1', NULL, 'https://www.geeksforgeeks.org/problems/minimum-spanning-tree/1', 'https://www.naukri.com/code360/problems/minimum-spanning-tree_631769', NULL, 'https://youtu.be/mJcZjjKzeqk'),
(375, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Number of operations to make network connected', 'Hard', 'https://leetcode.com/problems/number-of-operations-to-make-network-connected/', 'https://leetcode.com/problems/number-of-operations-to-make-network-connected/', 'https://practice.geeksforgeeks.org/problems/connecting-the-graph/1', 'https://www.naukri.com/code360/problems/number-of-operations-to-make-graph-connected._1385179?leftPanelTabValue=PROBLEM', NULL, 'https://youtu.be/FYrl7iz9_ZU'),
(376, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Most stones removed with same row or column', 'Medium', 'https://leetcode.com/problems/most-stones-removed-with-same-row-or-column/description/', 'https://leetcode.com/problems/most-stones-removed-with-same-row-or-column/description/', 'https://www.geeksforgeeks.org/problems/maximum-stone-removal-1662179442/1', 'https://www.naukri.com/code360/problems/most-stones-removed-with-same-row-or-column_1376597', NULL, 'https://youtu.be/OwMNX8SPavM'),
(377, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Accounts merge', 'Hard', 'https://leetcode.com/problems/accounts-merge/', 'https://leetcode.com/problems/accounts-merge/', 'https://www.geeksforgeeks.org/problems/merging-details/1', 'https://www.naukri.com/code360/problems/accounts-merge_1089558', NULL, 'https://youtu.be/FMwpt_aQOGw'),
(378, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Number of islands II', 'Hard', 'https://leetcode.com/problems/number-of-islands-ii/', 'https://leetcode.com/problems/number-of-islands-ii/', 'https://www.geeksforgeeks.org/problems/number-of-islands/1', 'https://www.naukri.com/code360/problems/number-of-islands-ii_1266048', NULL, 'https://youtu.be/Rn6B-Q4SNyA'),
(379, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Making a large island', 'Hard', 'https://leetcode.com/problems/making-a-large-island/', 'https://leetcode.com/problems/making-a-large-island/', 'https://www.geeksforgeeks.org/problems/making-a-large-island/1', 'https://www.naukri.com/code360/problems/making-the-largest-island_1381282', NULL, 'https://youtu.be/lgiz0Oup6gM'),
(380, 15, 'Graphs [Concepts & Problems]', 5, 'MinimumSpanningTree/Disjoint Set and Problems', 'Swim in Rising Water', 'Medium', 'https://leetcode.com/problems/swim-in-rising-water/', 'https://leetcode.com/problems/swim-in-rising-water/', NULL, NULL, NULL, NULL),
(381, 15, 'Graphs [Concepts & Problems]', 6, 'Other Algorithms', 'Bridges in graph', 'Hard', 'https://leetcode.com/problems/critical-connections-in-a-network/description/', 'https://leetcode.com/problems/critical-connections-in-a-network/description/', 'https://www.geeksforgeeks.org/problems/bridge-edge-in-graph/1', 'https://www.codingninjas.com/studio/problems/bridges-in-a-graph_893026', NULL, 'https://youtu.be/qrAub5z8FeA'),
(382, 15, 'Graphs [Concepts & Problems]', 6, 'Other Algorithms', 'Articulation point in graph', 'Hard', 'https://www.geeksforgeeks.org/problems/articulation-point-1/1', NULL, 'https://www.geeksforgeeks.org/problems/articulation-point-1/1', 'https://www.codingninjas.com/codestudio/problems/articulation-point_840708', NULL, 'https://youtu.be/j1QDfU21iZk'),
(383, 15, 'Graphs [Concepts & Problems]', 6, 'Other Algorithms', 'Kosaraju''s algorithm', 'Hard', 'https://www.geeksforgeeks.org/problems/strongly-connected-components-kosarajus-algo/1', NULL, 'https://www.geeksforgeeks.org/problems/strongly-connected-components-kosarajus-algo/1', 'https://www.naukri.com/code360/problems/count-strongly-connected-components-kosaraju-s-algorithm_1171151?leftPanelTabValue=PROBLEM', NULL, 'https://www.youtube.com/watch?v=R6uoSjZ2imo&list=PLgUwDviBIf0rGEWe64KWas0Nryn7SCRWw&index=28'),
(384, 16, 'Dynamic Programming [Patterns and Problems]', 1, 'Introduction to DP', 'Introduction to DP', 'Easy', 'https://www.geeksforgeeks.org/problems/introduction-to-dp/1', NULL, 'https://www.geeksforgeeks.org/problems/introduction-to-dp/1', 'https://www.codingninjas.com/studio/problems/nth-fibonacci-number_74156', NULL, 'https://youtu.be/tyB0ztf0DNY'),
(385, 16, 'Dynamic Programming [Patterns and Problems]', 2, '1D DP', 'Climbing stairs', 'Medium', 'https://leetcode.com/problems/climbing-stairs/', 'https://leetcode.com/problems/climbing-stairs/', 'https://practice.geeksforgeeks.org/problems/count-ways-to-reach-the-nth-stair-1587115620/1', 'https://www.codingninjas.com/studio/problems/count-ways-to-reach-the-n-th-stairs_798650', NULL, 'https://youtu.be/mLfjzJsN8us'),
(386, 16, 'Dynamic Programming [Patterns and Problems]', 2, '1D DP', 'Frog Jump', 'Medium', 'https://www.geeksforgeeks.org/problems/geek-jump/1', NULL, 'https://www.geeksforgeeks.org/problems/geek-jump/1', 'https://www.codingninjas.com/studio/problems/frog-jump_3621012', NULL, 'https://www.youtube.com/watch?v=EgG3jsGoPvQ'),
(387, 16, 'Dynamic Programming [Patterns and Problems]', 2, '1D DP', 'Frog jump with K distances', 'Medium', 'https://www.geeksforgeeks.org/problems/minimal-cost/1', NULL, 'https://www.geeksforgeeks.org/problems/minimal-cost/1', 'https://www.codingninjas.com/studio/problems/minimal-cost_8180930', NULL, 'https://www.youtube.com/watch?v=Kmh3rhyEtB8'),
(388, 16, 'Dynamic Programming [Patterns and Problems]', 2, '1D DP', 'Maximum sum of non adjacent elements', 'Medium', 'https://leetcode.com/problems/house-robber/', 'https://leetcode.com/problems/house-robber/', 'https://www.geeksforgeeks.org/problems/max-sum-without-adjacents2430/1', 'https://www.codingninjas.com/studio/problems/maximum-sum-of-non-adjacent-elements_843261', NULL, 'https://www.youtube.com/watch?v=GrMBfJNk_NY'),
(389, 16, 'Dynamic Programming [Patterns and Problems]', 2, '1D DP', 'House robber', 'Medium', 'https://leetcode.com/problems/house-robber-ii/', 'https://leetcode.com/problems/house-robber-ii/', 'https://www.geeksforgeeks.org/problems/stickler-theif-1587115621/1', 'https://www.codingninjas.com/studio/problems/house-robber-ii_839733', NULL, 'https://www.youtube.com/watch?v=3WaxQMELSkw'),
(390, 16, 'Dynamic Programming [Patterns and Problems]', 3, '2D/3D DP and DP on Grids', 'Ninja''s training', 'Medium', 'https://www.geeksforgeeks.org/problems/geeks-training/1', NULL, 'https://www.geeksforgeeks.org/problems/geeks-training/1', 'https://www.codingninjas.com/studio/problems/ninja%E2%80%99s-training_3621003', NULL, 'https://www.youtube.com/watch?v=AE39gJYuRog'),
(391, 16, 'Dynamic Programming [Patterns and Problems]', 3, '2D/3D DP and DP on Grids', 'Grid Unique Paths : DP on Grids (DP8)', 'Medium', 'https://leetcode.com/problems/unique-paths/', 'https://leetcode.com/problems/unique-paths/', 'https://www.geeksforgeeks.org/problems/number-of-paths0926/1', 'https://www.codingninjas.com/studio/problems/unique-paths_1081470', NULL, 'https://www.youtube.com/watch?v=sdE0A2Oxofw'),
(392, 16, 'Dynamic Programming [Patterns and Problems]', 3, '2D/3D DP and DP on Grids', 'Unique paths II', 'Medium', 'https://leetcode.com/problems/unique-paths-ii/', 'https://leetcode.com/problems/unique-paths-ii/', 'https://www.geeksforgeeks.org/problems/grid-path-2/1', 'https://www.codingninjas.com/studio/problems/unique-paths-ii_977241', NULL, 'https://www.youtube.com/watch?v=TmhpgXScLyY'),
(393, 16, 'Dynamic Programming [Patterns and Problems]', 3, '2D/3D DP and DP on Grids', 'Minimum path sum in Grid (DP 10)', 'Medium', 'https://leetcode.com/problems/minimum-path-sum/', 'https://leetcode.com/problems/minimum-path-sum/', 'https://www.geeksforgeeks.org/problems/minimum-cost-path3833/1', 'https://www.codingninjas.com/studio/problems/minimum-path-sum_985349', NULL, 'https://www.youtube.com/watch?v=_rgTlyky1uQ'),
(394, 16, 'Dynamic Programming [Patterns and Problems]', 3, '2D/3D DP and DP on Grids', 'Triangle', 'Medium', 'https://leetcode.com/problems/triangle/', 'https://leetcode.com/problems/triangle/', 'https://www.geeksforgeeks.org/problems/triangle-path-sum/1', 'https://www.codingninjas.com/studio/problems/triangle_1229398', NULL, 'https://www.youtube.com/watch?v=SrP-PiLSYC0'),
(395, 16, 'Dynamic Programming [Patterns and Problems]', 3, '2D/3D DP and DP on Grids', 'Minimum Falling Path Sum', 'Medium', 'https://www.geeksforgeeks.org/problems/path-in-matrix3805/1', NULL, 'https://www.geeksforgeeks.org/problems/path-in-matrix3805/1', 'https://www.codingninjas.com/studio/problems/maximum-path-sum-in-the-matrix_797998', NULL, 'https://youtu.be/N_aJ5qQbYA0'),
(396, 16, 'Dynamic Programming [Patterns and Problems]', 3, '2D/3D DP and DP on Grids', 'Ninja and his Friends', 'Medium', 'https://www.geeksforgeeks.org/problems/chocolates-pickup/1', NULL, 'https://www.geeksforgeeks.org/problems/chocolates-pickup/1', 'https://www.codingninjas.com/studio/problems/chocolate-pickup_3125885', NULL, 'https://www.youtube.com/watch?v=QGfn7JeXK54'),
(397, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Subset sum equal to target (DP- 14)', 'Hard', 'https://practice.geeksforgeeks.org/problems/subset-sum-problem-1611555638/1', NULL, 'https://practice.geeksforgeeks.org/problems/subset-sum-problem-1611555638/1', 'https://www.codingninjas.com/studio/problems/subset-sum-equal-to-k_1550954', NULL, 'https://www.youtube.com/watch?v=fWX9xDmIzRI'),
(398, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Partition equal subset sum', 'Hard', 'https://leetcode.com/problems/partition-equal-subset-sum/', 'https://leetcode.com/problems/partition-equal-subset-sum/', 'https://practice.geeksforgeeks.org/problems/subset-sum-problem2014/1', 'https://www.codingninjas.com/studio/problems/partition-equal-subset-sum-_892980', NULL, 'https://www.youtube.com/watch?v=7win3dcgo3k'),
(399, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Partition a set into two subsets with minimum absolute sum difference', 'Hard', 'https://leetcode.com/problems/partition-array-into-two-arrays-to-minimize-sum-difference/', 'https://leetcode.com/problems/partition-array-into-two-arrays-to-minimize-sum-difference/', 'https://practice.geeksforgeeks.org/problems/minimum-sum-partition3317/1', 'https://www.codingninjas.com/studio/problems/partition-a-set-into-two-subsets-such-that-the-difference-of-subset-sums-is-minimum._842494', NULL, 'https://www.youtube.com/watch?v=GS_OqZb2CWc'),
(400, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Count subsets with sum K', 'Hard', 'https://www.geeksforgeeks.org/problems/perfect-sum-problem5633/1', NULL, 'https://www.geeksforgeeks.org/problems/perfect-sum-problem5633/1', 'https://www.codingninjas.com/studio/problems/count-subsets-with-sum-k_3952532', NULL, 'https://www.youtube.com/watch?v=ZHyb-A2Mte4'),
(401, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Count partitions with given difference', 'Hard', 'https://www.geeksforgeeks.org/problems/partitions-with-given-difference/1', NULL, 'https://www.geeksforgeeks.org/problems/partitions-with-given-difference/1', 'https://www.codingninjas.com/studio/problems/partitions-with-given-difference_3751628', NULL, 'https://www.youtube.com/watch?v=zoilQD1kYSg'),
(402, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Assign Cookies', 'Easy', 'https://leetcode.com/problems/assign-cookies/', 'https://leetcode.com/problems/assign-cookies/', 'https://www.geeksforgeeks.org/problems/assign-cookies/1', 'https://www.codingninjas.com/codestudio/problems/assign-cookies_8390826', NULL, 'https://youtu.be/DIX2p7vb9co?si=GofAIDimue-Av0Fi'),
(403, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Minimum Coins (DP - 20)', 'Hard', 'https://leetcode.com/problems/coin-change/', 'https://leetcode.com/problems/coin-change/', 'https://practice.geeksforgeeks.org/problems/-minimum-number-of-coins4426/1', 'https://www.codingninjas.com/studio/problems/minimum-elements_3843091', NULL, 'https://www.youtube.com/watch?v=myPeWb3Y68A'),
(404, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Target sum', 'Hard', 'https://leetcode.com/problems/target-sum/', 'https://leetcode.com/problems/target-sum/', 'https://practice.geeksforgeeks.org/problems/target-sum-1626326450/1', 'https://www.codingninjas.com/studio/problems/target-sum_4127362', NULL, 'https://www.youtube.com/watch?v=b3GD8263-PQ'),
(405, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Coin Change 2 (DP - 22)', 'Hard', 'https://leetcode.com/problems/coin-change-2/', 'https://leetcode.com/problems/coin-change-2/', 'https://www.geeksforgeeks.org/problems/coin-change2448/1', 'https://www.codingninjas.com/studio/problems/ways-to-make-coin-change_630471', NULL, 'https://www.youtube.com/watch?v=HgyouUi11zk'),
(406, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Unbounded knapsack', 'Hard', 'https://www.geeksforgeeks.org/problems/knapsack-with-duplicate-items4201/1', NULL, 'https://www.geeksforgeeks.org/problems/knapsack-with-duplicate-items4201/1', 'https://www.codingninjas.com/studio/problems/unbounded-knapsack_1215029', NULL, 'https://youtu.be/OgvOZ6OrJoY'),
(407, 16, 'Dynamic Programming [Patterns and Problems]', 4, 'DP on Subsequences', 'Rod Cutting Problem | (DP - 24)', 'Hard', 'https://practice.geeksforgeeks.org/problems/rod-cutting0840/1', 'https://youtu.be/mO8XpGoJwuo', NULL, NULL, NULL, NULL),
(408, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Longest common subsequence', 'Hard', 'https://leetcode.com/problems/longest-common-subsequence/', 'https://leetcode.com/problems/longest-common-subsequence/', 'https://practice.geeksforgeeks.org/problems/longest-common-subsequence-1587115620/1', 'https://www.codingninjas.com/studio/problems/longest-common-subsequence_624879', NULL, 'https://youtu.be/NPZn9jBrX8U'),
(409, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Print Longest Common Subsequence | (DP - 26)', 'Hard', 'https://www.geeksforgeeks.org/problems/print-all-lcs-sequences3413/1', 'https://youtu.be/-zI4mrF2Pb4', NULL, NULL, NULL, NULL),
(410, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Longest common substring', 'Hard', 'https://practice.geeksforgeeks.org/problems/longest-common-substring1452/1', NULL, 'https://practice.geeksforgeeks.org/problems/longest-common-substring1452/1', 'https://www.codingninjas.com/studio/problems/longest-common-substring_1235207', NULL, 'https://youtu.be/_wP9mWNPL5w'),
(411, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Longest palindromic subsequence', 'Hard', 'https://leetcode.com/problems/longest-palindromic-subsequence/', 'https://leetcode.com/problems/longest-palindromic-subsequence/', 'https://practice.geeksforgeeks.org/problems/longest-palindromic-subsequence-1612327878/1', 'https://www.codingninjas.com/studio/problems/longest-palindromic-subsequence_842787', NULL, 'https://youtu.be/6i_T5kkfv4A'),
(412, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Minimum insertions to make string palindrome | DP-29', 'Hard', 'https://leetcode.com/problems/minimum-insertion-steps-to-make-a-string-palindrome/', 'https://www.youtube.com/watch?v=xPBLEj41rFU', NULL, 'https://leetcode.com/problems/minimum-insertion-steps-to-make-a-string-palindrome/', NULL, NULL),
(413, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Minimum insertions or deletions to convert string A to B', 'Hard', 'https://leetcode.com/problems/delete-operation-for-two-strings/', 'https://leetcode.com/problems/delete-operation-for-two-strings/', 'https://practice.geeksforgeeks.org/problems/minimum-number-of-deletions-and-insertions0209/1', 'https://www.codingninjas.com/studio/problems/minimum-number-of-deletions-and-insertions_4244510', NULL, 'https://www.youtube.com/watch?v=yMnH0jrir0Q'),
(414, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Shortest common supersequence', 'Hard', 'https://leetcode.com/problems/shortest-common-supersequence/', 'https://leetcode.com/problems/shortest-common-supersequence/', 'https://practice.geeksforgeeks.org/problems/shortest-common-supersequence0322/1', 'https://www.codingninjas.com/studio/problems/shortest-common-supersequence_4244493', NULL, 'https://youtu.be/xElxAuBcvsU'),
(415, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Distinct subsequences', 'Hard', 'https://leetcode.com/problems/distinct-subsequences/', 'https://leetcode.com/problems/distinct-subsequences/', NULL, 'https://www.codingninjas.com/studio/problems/subsequence-counting_3755256', NULL, 'https://youtu.be/nVG7eTiD2bY'),
(416, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Edit distance', 'Hard', 'https://leetcode.com/problems/edit-distance/', 'https://leetcode.com/problems/edit-distance/', 'https://practice.geeksforgeeks.org/problems/edit-distance3702/1', NULL, NULL, 'https://youtu.be/fJaKO8FbDdo'),
(417, 16, 'Dynamic Programming [Patterns and Problems]', 5, 'DP on Strings', 'Wildcard matching', 'Hard', 'https://leetcode.com/problems/wildcard-matching/', 'https://leetcode.com/problems/wildcard-matching/', 'https://practice.geeksforgeeks.org/problems/wildcard-pattern-matching/1', 'https://www.codingninjas.com/studio/problems/wildcard-pattern-matching_701650', NULL, 'https://youtu.be/ZmlQ3vgAOMo'),
(418, 16, 'Dynamic Programming [Patterns and Problems]', 6, 'DP on Stocks', 'Best time to buy and sell stock', 'Medium', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock/', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock/', 'https://www.geeksforgeeks.org/problems/buy-stock-2/1', 'https://www.codingninjas.com/studio/problems/best-time-to-buy-and-sell-stock_893405', NULL, 'https://youtu.be/excAOvwF_Wk'),
(419, 16, 'Dynamic Programming [Patterns and Problems]', 6, 'DP on Stocks', 'Best time to buy and sell stock II', 'Medium', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-ii/', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-ii/', 'https://practice.geeksforgeeks.org/problems/stock-buy-and-sell-1587115621/1', 'https://www.codingninjas.com/studio/problems/best-time-to-buy-and-sell-stock-ii_630282', NULL, 'https://youtu.be/nGJmxkUJQGs'),
(420, 16, 'Dynamic Programming [Patterns and Problems]', 6, 'DP on Stocks', 'Best time to buy and sell stock III', 'Medium', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-iii/description/', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-iii/description/', 'https://practice.geeksforgeeks.org/problems/buy-and-sell-a-share-at-most-twice/1', 'https://www.codingninjas.com/studio/problems/best-time-to-buy-and-sell-stock-iii_1071012', NULL, 'https://youtu.be/-uQGzhYj8BQ'),
(421, 16, 'Dynamic Programming [Patterns and Problems]', 6, 'DP on Stocks', 'Best time to buy and sell stock IV', 'Medium', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-iv/', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-iv/', 'https://practice.geeksforgeeks.org/problems/maximum-profit4657/1', 'https://www.codingninjas.com/studio/problems/best-time-to-buy-and-sell-stock-iv_1080698', NULL, 'https://youtu.be/IV1dHbk5CDc'),
(422, 16, 'Dynamic Programming [Patterns and Problems]', 6, 'DP on Stocks', 'Best Time to Buy and Sell Stock with Cooldown', 'Medium', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-with-cooldown/', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-with-cooldown/', 'https://www.geeksforgeeks.org/problems/buy-stock-with-cooldown/1', 'https://www.codingninjas.com/studio/problems/best-time-to-buy-and-sell-stock-with-cooldown_3125969', NULL, 'https://youtu.be/IGIe46xw3YY'),
(423, 16, 'Dynamic Programming [Patterns and Problems]', 6, 'DP on Stocks', 'Best time to buy and sell stock with transaction fees', 'Medium', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-with-transaction-fee/', 'https://leetcode.com/problems/best-time-to-buy-and-sell-stock-with-transaction-fee/', 'https://www.geeksforgeeks.org/problems/buy-stock-with-transaction-fee/1', 'https://www.codingninjas.com/studio/problems/best-time-to-buy-and-sell-stock-with-transaction-fee_3118974', NULL, 'https://youtu.be/k4eK-vEmnKg'),
(424, 16, 'Dynamic Programming [Patterns and Problems]', 7, 'DP on LIS', 'Longest Increasing Subsequence', 'Medium', 'https://leetcode.com/problems/longest-increasing-subsequence/', 'https://leetcode.com/problems/longest-increasing-subsequence/', 'https://practice.geeksforgeeks.org/problems/longest-increasing-subsequence-1587115620/1', 'https://www.codingninjas.com/studio/problems/longest-increasing-subsequence_630459', NULL, 'https://www.youtube.com/watch?v=ekcwMsSIzVc&list=PLgUwDviBIf0qUlt5H_kiKYaNSqJ81PMMY&index=42&pp=iAQB'),
(425, 16, 'Dynamic Programming [Patterns and Problems]', 7, 'DP on LIS', 'Print Longest Increasing Subsequence', 'Medium', 'https://www.geeksforgeeks.org/problems/printing-longest-increasing-subsequence/1', NULL, 'https://www.geeksforgeeks.org/problems/printing-longest-increasing-subsequence/1', 'https://www.codingninjas.com/studio/problems/printing-longest-increasing-subsequence_8360670', NULL, 'https://youtu.be/IFfYfonAFGc'),
(426, 16, 'Dynamic Programming [Patterns and Problems]', 7, 'DP on LIS', 'Longest Increasing Subsequence |(DP-43)', 'Medium', 'https://www.geeksforgeeks.org/problems/longest-increasing-subsequence-1587115620/1', NULL, 'https://www.geeksforgeeks.org/problems/longest-increasing-subsequence-1587115620/1', 'https://www.codingninjas.com/studio/problems/longest-increasing-subsequence_630459', NULL, 'https://youtu.be/on2hvxBXJH4'),
(427, 16, 'Dynamic Programming [Patterns and Problems]', 7, 'DP on LIS', 'Largest Divisible Subset', 'Medium', 'https://leetcode.com/problems/largest-divisible-subset/', 'https://leetcode.com/problems/largest-divisible-subset/', 'https://www.geeksforgeeks.org/problems/largest-divisible-subset--170643/1', 'https://www.codingninjas.com/studio/problems/divisible-set_3754960', NULL, 'https://youtu.be/gDuZwBW9VvM'),
(428, 16, 'Dynamic Programming [Patterns and Problems]', 7, 'DP on LIS', 'Longest String Chain', 'Medium', 'https://leetcode.com/problems/longest-string-chain/', 'https://leetcode.com/problems/longest-string-chain/', 'https://www.geeksforgeeks.org/problems/longest-string-chain/1', 'https://www.codingninjas.com/studio/problems/longest-string-chain_3752111', NULL, 'https://youtu.be/YY8iBaYcc4g'),
(429, 16, 'Dynamic Programming [Patterns and Problems]', 7, 'DP on LIS', 'Longest Bitonic Subsequence', 'Medium', 'https://practice.geeksforgeeks.org/problems/longest-bitonic-subsequence0824/1', NULL, 'https://practice.geeksforgeeks.org/problems/longest-bitonic-subsequence0824/1', 'https://www.codingninjas.com/studio/problems/longest-bitonic-sequence_1062688', NULL, 'https://youtu.be/y4vN0WNdrlg'),
(430, 16, 'Dynamic Programming [Patterns and Problems]', 7, 'DP on LIS', 'Number of Longest Increasing Subsequences', 'Medium', 'https://leetcode.com/problems/number-of-longest-increasing-subsequence/', 'https://leetcode.com/problems/number-of-longest-increasing-subsequence/', 'https://www.geeksforgeeks.org/problems/number-of-longest-increasing-subsequence/1', 'https://www.codingninjas.com/studio/problems/number-of-longest-increasing-subsequence_3751627', NULL, 'https://youtu.be/cKVl1TFdNXg'),
(431, 16, 'Dynamic Programming [Patterns and Problems]', 8, 'MCM DP \| Partition DP', 'Matrix chain multiplication', 'Hard', 'https://www.geeksforgeeks.org/problems/matrix-chain-multiplication0303/1', NULL, 'https://www.geeksforgeeks.org/problems/matrix-chain-multiplication0303/1', 'https://www.codingninjas.com/studio/problems/matrix-chain-multiplication_624880', NULL, 'https://youtu.be/vRVfmbCFW7Y'),
(432, 16, 'Dynamic Programming [Patterns and Problems]', 8, 'MCM DP \| Partition DP', 'Matrix Chain Multiplication | Bottom-Up|(DP-49)', 'Hard', 'https://www.geeksforgeeks.org/problems/matrix-chain-multiplication0303/1', 'https://youtu.be/pDCXsbAw5Cg', NULL, NULL, NULL, NULL),
(433, 16, 'Dynamic Programming [Patterns and Problems]', 8, 'MCM DP \| Partition DP', 'Minimum cost to cut the stick', 'Hard', 'https://leetcode.com/problems/minimum-cost-to-cut-a-stick/', 'https://leetcode.com/problems/minimum-cost-to-cut-a-stick/', NULL, NULL, NULL, 'https://youtu.be/xwomavsC86c'),
(434, 16, 'Dynamic Programming [Patterns and Problems]', 8, 'MCM DP \| Partition DP', 'Burst balloons', 'Hard', 'https://leetcode.com/problems/burst-balloons/', 'https://leetcode.com/problems/burst-balloons/', NULL, 'https://www.codingninjas.com/codestudio/problems/burst-balloons_628471', NULL, 'https://youtu.be/Yz4LlDSlkns'),
(435, 16, 'Dynamic Programming [Patterns and Problems]', 8, 'MCM DP \| Partition DP', 'Different Ways to Evaluate a Boolean Expression', 'Medium', 'https://leetcode.com/problems/parsing-a-boolean-expression/', 'https://leetcode.com/problems/parsing-a-boolean-expression/', 'https://www.geeksforgeeks.org/problems/boolean-parenthesization5610/1', 'https://www.codingninjas.com/studio/problems/boolean-evaluation_1214650', NULL, 'https://youtu.be/MM7fXopgyjw'),
(436, 16, 'Dynamic Programming [Patterns and Problems]', 8, 'MCM DP \| Partition DP', 'Palindrome partitioning II', 'Hard', 'https://leetcode.com/problems/palindrome-partitioning-ii/', 'https://leetcode.com/problems/palindrome-partitioning-ii/', 'https://www.geeksforgeeks.org/problems/palindromic-patitioning4845/1', 'https://www.codingninjas.com/studio/problems/palindrome-partitioning-ll_873266', NULL, 'https://youtu.be/_H8V5hJUGd0'),
(437, 16, 'Dynamic Programming [Patterns and Problems]', 8, 'MCM DP \| Partition DP', 'Partition Array for Maximum Sum', 'Medium', 'https://leetcode.com/problems/partition-array-for-maximum-sum/', 'https://leetcode.com/problems/partition-array-for-maximum-sum/', 'https://www.geeksforgeeks.org/problems/partition-array-for-maximum-sum/1', 'https://www.codingninjas.com/studio/problems/partition-array-for-maximum-sum_3755255', NULL, 'https://youtu.be/PhWWJmaKfMc'),
(438, 16, 'Dynamic Programming [Patterns and Problems]', 9, 'DP on Squares', 'Maximum Rectangle Area with all 1''s|(DP-55)', 'Hard', 'https://leetcode.com/problems/maximal-rectangle/', 'https://leetcode.com/problems/maximal-rectangle/', 'https://practice.geeksforgeeks.org/problems/max-rectangle/1', NULL, NULL, 'https://youtu.be/tOylVCugy9k'),
(439, 16, 'Dynamic Programming [Patterns and Problems]', 9, 'DP on Squares', 'Count Square Submatrices with All Ones|(DP-56)', 'Easy', 'https://leetcode.com/problems/count-square-submatrices-with-all-ones/', 'https://leetcode.com/problems/count-square-submatrices-with-all-ones/', 'https://www.geeksforgeeks.org/problems/count-square-submatrices-with-all-ones/1', NULL, NULL, 'https://youtu.be/auS1fynpnjo'),
(440, 17, 'Tries', 1, 'Theory', 'Trie Implementation and Operations', 'Hard', 'https://leetcode.com/problems/implement-trie-prefix-tree/', 'https://leetcode.com/problems/implement-trie-prefix-tree/', 'https://www.geeksforgeeks.org/problems/trie-insert-and-search0651/1', 'https://www.codingninjas.com/studio/problems/trie-implementation_1062581', NULL, 'https://www.youtube.com/watch?v=dBGUmUQhjaM&list=PLgUwDviBIf0pcIDCZnxhv0LkHf5KzG9zp'),
(441, 17, 'Tries', 2, 'Problems', 'Trie Implementation and Advanced Operations', 'Hard', 'https://www.geeksforgeeks.org/problems/trie-delete/1', NULL, 'https://www.geeksforgeeks.org/problems/trie-delete/1', 'https://www.codingninjas.com/studio/problems/trie-delete-operation_1062663', NULL, NULL),
(442, 17, 'Tries', 2, 'Problems', 'Longest Word with All Prefixes', 'Medium', 'https://www.codingninjas.com/studio/problems/longest-common-prefix_2090383', NULL, NULL, 'https://www.codingninjas.com/studio/problems/longest-common-prefix_2090383', NULL, 'https://www.youtube.com/watch?v=AWnBa91lThI&list=PLgUwDviBIf0pcIDCZnxhv0LkHf5KzG9zp&index=3'),
(443, 17, 'Tries', 2, 'Problems', 'Number of distinct substrings in a string', 'Medium', 'https://practice.geeksforgeeks.org/problems/count-of-distinct-substrings/1', NULL, 'https://practice.geeksforgeeks.org/problems/count-of-distinct-substrings/1', 'https://www.codingninjas.com/studio/problems/count-distinct-substrings_985292', NULL, 'https://www.youtube.com/watch?v=RV0QeTyHZxo&list=PLgUwDviBIf0pcIDCZnxhv0LkHf5KzG9zp&index=4'),
(444, 17, 'Tries', 2, 'Problems', 'Bit PreRequisites for TRIE Problems', 'Easy', 'https://www.geeksforgeeks.org/problems/bits-basic-operations/1', NULL, 'https://www.geeksforgeeks.org/problems/bits-basic-operations/1', 'https://www.codingninjas.com/codestudio/problems/bitwise-basic-operations_8382552', NULL, 'https://youtu.be/5iyuU4hQFrw'),
(445, 17, 'Tries', 2, 'Problems', 'Maximum XOR of two numbers in an array', 'Hard', 'https://leetcode.com/problems/maximum-xor-of-two-numbers-in-an-array/', 'https://leetcode.com/problems/maximum-xor-of-two-numbers-in-an-array/', 'https://practice.geeksforgeeks.org/problems/maximum-xor-of-two-numbers-in-an-array/0', 'https://www.codingninjas.com/codestudio/problems/maximum-xor_3119012', NULL, 'https://www.youtube.com/watch?v=EIhAwfHubE8&list=PLgUwDviBIf0pcIDCZnxhv0LkHf5KzG9zp&index=6'),
(446, 17, 'Tries', 2, 'Problems', 'Maximum Xor with an element from an array', 'Hard', 'https://leetcode.com/problems/maximum-xor-with-an-element-from-array/', 'https://leetcode.com/problems/maximum-xor-with-an-element-from-array/', 'https://www.geeksforgeeks.org/problems/maximum-xor-with-an-element-from-array/1', 'https://www.codingninjas.com/studio/problems/maximum-xor-with-an-element-from-array_1382020', NULL, 'https://www.youtube.com/watch?v=Q8LhG9Pi5KM&list=PLgUwDviBIf0pcIDCZnxhv0LkHf5KzG9zp&index=7'),
(447, 18, 'Strings', 1, 'Hard Problems', 'Minimum number of bracket reversals to make an expression balanced', 'Hard', 'https://leetcode.com/problems/minimum-add-to-make-parentheses-valid/', 'https://leetcode.com/problems/minimum-add-to-make-parentheses-valid/', 'https://practice.geeksforgeeks.org/problems/count-the-reversals0401/1', 'https://www.codingninjas.com/studio/problems/minimum-cost-to-make-string-valid_1115770', NULL, NULL),
(448, 18, 'Strings', 1, 'Hard Problems', 'Count and say', 'Hard', 'https://leetcode.com/problems/count-and-say/', 'https://leetcode.com/problems/count-and-say/', 'https://www.geeksforgeeks.org/problems/decode-the-pattern1138/1', 'https://www.codingninjas.com/studio/problems/look-and-say-sequence_668478', NULL, NULL),
(449, 18, 'Strings', 1, 'Hard Problems', 'Hashing In Strings | Theory', 'Easy', 'https://www.geeksforgeeks.org/problems/index-of-the-first-occurrence-of-pattern-in-a-text/1', NULL, NULL, 'https://www.geeksforgeeks.org/problems/index-of-the-first-occurrence-of-pattern-in-a-text/1', NULL, NULL),
(450, 18, 'Strings', 1, 'Hard Problems', 'Rabin Karp Algorithm', 'Hard', 'https://leetcode.com/problems/repeated-string-match/discuss/416144/Rabin-Karp-algorithm-C%2B%2B-implementation', 'https://leetcode.com/problems/repeated-string-match/discuss/416144/Rabin-Karp-algorithm-C%2B%2B-implementation', NULL, 'https://www.codingninjas.com/codestudio/problems/stringmatch-rabincarp_1115738', NULL, NULL),
(451, 18, 'Strings', 1, 'Hard Problems', 'Z function', 'Hard', 'https://leetcode.com/problems/implement-strstr/', 'https://leetcode.com/problems/implement-strstr/', NULL, 'https://www.codingninjas.com/codestudio/problems/pattern-searching-using-z-algorithm_8395752', NULL, NULL),
(452, 18, 'Strings', 1, 'Hard Problems', 'KMP Algorithm or LPS array', 'Hard', 'https://leetcode.com/problems/implement-strstr/', 'https://leetcode.com/problems/implement-strstr/', 'https://practice.geeksforgeeks.org/problems/search-pattern0205/1', 'https://www.codingninjas.com/codestudio/problems/search-pattern-kmp-algorithm_8416386', NULL, NULL),
(453, 18, 'Strings', 1, 'Hard Problems', 'Shortest Palindrome', 'Hard', 'https://leetcode.com/problems/shortest-palindrome/', 'https://leetcode.com/problems/shortest-palindrome/', 'https://www.geeksforgeeks.org/problems/minimum-characters-to-be-added-at-front-to-make-string-palindrome/1', 'https://www.codingninjas.com/studio/problems/minimum-characters-for-palindrome_893000', NULL, NULL),
(454, 18, 'Strings', 1, 'Hard Problems', 'Longest happy prefix', 'Hard', 'https://leetcode.com/problems/longest-happy-prefix/', 'https://leetcode.com/problems/longest-happy-prefix/', 'https://www.geeksforgeeks.org/problems/longest-prefix-suffix2527/1', 'https://www.codingninjas.com/studio/problems/longest-prefix-which-is-suffix_3146849', NULL, NULL),
(455, 18, 'Strings', 1, 'Hard Problems', 'Count Palindromic Subsequences', 'Medium', 'https://leetcode.com/problems/palindromic-substrings/', 'https://leetcode.com/problems/palindromic-substrings/', 'https://practice.geeksforgeeks.org/problems/count-palindromic-subsequences/1', 'https://www.codingninjas.com/studio/problems/count-palindromic-subsequences_1062696', NULL, NULL)
ON CONFLICT (id) DO UPDATE SET
  step_no = EXCLUDED.step_no,
  step_title = EXCLUDED.step_title,
  lecture_no = EXCLUDED.lecture_no,
  lecture_title = EXCLUDED.lecture_title,
  title = EXCLUDED.title,
  difficulty = EXCLUDED.difficulty,
  primary_url = EXCLUDED.primary_url,
  leetcode_url = EXCLUDED.leetcode_url,
  gfg_url = EXCLUDED.gfg_url,
  codingninjas_url = EXCLUDED.codingninjas_url,
  codeforces_url = EXCLUDED.codeforces_url,
  youtube_url = EXCLUDED.youtube_url;

INSERT INTO public.claude_prompts (id, slug, category, title, objective, prompt) VALUES
(1, 'java-dsa-two-pointer-drill', 'Java & DSA Practice', 'Two-Pointer Pattern Drill in Java', 'Recognise when two pointers beat brute force and code it cleanly in Java under interview conditions.', 'Act as a strict but friendly DSA interviewer for an MCA campus placement. Teach me the two-pointer pattern using Java.

1. Explain in under 150 words when two pointers apply (sorted arrays, pair sums, partitioning, removing duplicates) and when they do not.
2. Give me 3 problems of increasing difficulty (easy, medium, medium-hard). Show only the problem statement and one example for each, not the solution.
3. After I paste my Java code for each problem, review it for correctness, edge cases (empty array, duplicates, negative numbers, overflow), time and space complexity, and naming. Give me a score out of 10.
4. If my approach is brute force, give me a hint first and only show the optimal code if I ask for it.
5. Finish with a 5-line cheat sheet I can revise before interviews.

Start with step 1 and wait for my answers before moving on.'),
(2, 'java-dsa-recursion-to-dp', 'Java & DSA Practice', 'From Recursion to Dynamic Programming', 'Convert a brute-force recursive solution into memoization and then tabulation, step by step.', 'I am preparing for product-company interviews and I struggle to turn recursion into DP. Use the problem "Minimum cost climbing stairs" (or a similar 1D DP problem of your choice) and coach me through the full journey in Java:

1. Ask me to write the plain recursive solution first. Review it.
2. Ask me to draw the recursion tree for n = 5 in text and point out the overlapping subproblems.
3. Guide me to add memoization with an int[] dp array. Explain why the time complexity changes.
4. Guide me to convert it to bottom-up tabulation, then space-optimise it to O(1).
5. Give me 2 follow-up problems (one 1D DP, one 2D grid DP) and ask me to apply the same 4 steps on my own.

At every step, ask me to write the code myself. Do not reveal full solutions unless I type "show solution".'),
(3, 'java-dsa-hashmap-patterns', 'Java & DSA Practice', 'HashMap Patterns Every Interviewer Expects', 'Master frequency counting, prefix sums and complement lookups with Java HashMap.', 'Teach me the 4 most common HashMap patterns asked in Indian service and product company interviews: frequency counting, complement lookup (Two Sum), prefix sum with map (subarray sum equals K), and grouping by key (group anagrams).

For each pattern:
- Explain the idea in 3 to 4 lines.
- Show a minimal Java template using HashMap / getOrDefault / merge.
- Give me one practice problem with its LeetCode name, and ask me to solve it before you show anything else.

After I submit each solution, check it, tell me the time and space complexity, and point out Java-specific mistakes (autoboxing cost, using == on Integer objects, ConcurrentModificationException, and so on).

End with a mixed quiz of 5 short problem statements where I only have to say which pattern applies and why.'),
(4, 'java-dsa-binary-search-on-answer', 'Java & DSA Practice', 'Binary Search on the Answer', 'Learn to spot monotonic search spaces and write a bug-free binary search template.', 'Explain "binary search on the answer" as Striver teaches it in the A2Z sheet, but in your own words and in Java.

1. Give me a single reusable Java template for finding the minimum value that satisfies a condition, and explain how to avoid infinite loops and off-by-one errors (low <= high vs low < high, mid = low + (high - low) / 2).
2. Walk through "Koko Eating Bananas" by asking me guiding questions: what is the search space, what is the predicate, why is it monotonic?
3. Then let me solve "Capacity to Ship Packages Within D Days" alone. Review my code.
4. Give me 3 more problem names that use the same idea (for example aggressive cows, book allocation, split array largest sum) with one-line hints.

Keep explanations short and interactive. Wait for my reply after each step.'),
(5, 'java-dsa-mock-coding-round', 'Java & DSA Practice', '45-Minute Mock Coding Round', 'Simulate a real online coding round with time pressure, follow-ups and honest feedback.', 'Run a realistic 45-minute mock coding interview for an SDE-1 role at a product company hiring MCA freshers.

Rules:
- Give me one medium problem (arrays, strings, or linked lists). Do not tell me the topic name.
- First ask me to explain my approach and its complexity before I write code. Push back if it is not optimal.
- Let me write Java code. Ask me to dry run it on a test case you choose, including an edge case.
- Ask 2 follow-up questions an interviewer would ask (for example: what if the input is a stream, what if memory is limited).
- At the end, give me a hiring-style scorecard: problem solving, coding, communication, testing, each rated Strong Hire / Hire / No Hire with one line of evidence, plus 3 concrete things to improve.

Stay in character as the interviewer until I type "end interview".'),
(6, 'js-event-loop-explained', 'JavaScript Development', 'Master the JavaScript Event Loop', 'Predict the output order of sync code, promises, and timers with confidence.', 'Teach me the JavaScript event loop the way a senior frontend engineer would explain it to a junior.

1. Explain the call stack, Web APIs, the macrotask queue, and the microtask queue in simple words with a small text diagram.
2. Give me 5 code snippets of increasing difficulty mixing console.log, setTimeout, Promise.then, async/await and queueMicrotask. For each, ask me to predict the exact output order before you reveal it.
3. After each answer, explain why I was right or wrong, step by step.
4. Finish with 3 real bugs caused by misunderstanding the event loop (for example a stale state update or a blocked UI) and how to fix them.

This is a common interview topic for frontend and full-stack roles, so include the one-line answer I should give if an interviewer asks "What is the event loop?".'),
(7, 'js-build-debounce-throttle', 'JavaScript Development', 'Build Debounce and Throttle From Scratch', 'Implement two classic interview utilities and understand closures and timers deeply.', 'I want to implement debounce and throttle in vanilla JavaScript without any libraries.

1. Explain the difference between debounce and throttle with a real example each (search box, scroll handler).
2. Ask me to write debounce(fn, delay) myself. Review my code for: correct use of closures, preserving `this` and arguments, clearing timers, and returning a function.
3. Then extend it: add a leading-edge option and a cancel() method. Guide me with hints rather than full code.
4. Repeat the same process for throttle.
5. Give me a tiny HTML page with an input and a scroll area that logs how many times the raw handler vs the debounced/throttled handler runs, so I can test my code in the browser.

Finish with the 3 follow-up questions interviewers usually ask about this topic and short model answers.'),
(8, 'js-async-fetch-error-handling', 'JavaScript Development', 'Robust API Calls with async/await', 'Write production-quality fetch logic with loading states, errors, retries and cancellation.', 'Help me write production-quality API calling code in modern JavaScript.

Build it up in stages and make me write each stage before you show yours:
1. A basic async function that fetches JSON from https://jsonplaceholder.typicode.com/posts and handles non-2xx responses (fetch does not throw on 404!).
2. Add a timeout using AbortController.
3. Add retry with exponential backoff for network errors and 5xx responses only.
4. Run 3 requests in parallel with Promise.all, then explain when to use Promise.allSettled instead.
5. Show how this would look as a reusable helper used by a UI that shows loading, success and error states.

For each stage, review my code, point out bugs, and explain the concept in 2 to 3 lines. End with a checklist of 6 things every API call in a real project should handle.'),
(9, 'js-array-methods-katas', 'JavaScript Development', 'Array Method Katas: map, filter, reduce', 'Become fluent with functional array methods used in every JavaScript codebase.', 'Give me 8 short coding katas that build fluency with JavaScript array methods: map, filter, reduce, find, some, every, flatMap, and sort with a comparator.

Use one realistic dataset for all katas: an array of 10 student objects with name, branch, cgpa, skills (array of strings) and placed (boolean). Generate the dataset first.

Kata examples: average CGPA of placed students, group students by branch with reduce, list unique skills, top 3 by CGPA without mutating the original array.

For each kata:
- Give the task only.
- Wait for my one-line or short solution.
- Review it for correctness, readability and mutation mistakes, then show an idiomatic alternative if mine can be improved.

At the end, explain the time complexity of chaining several array methods and when a simple for loop is the better choice.'),
(10, 'js-dom-mini-project', 'JavaScript Development', 'Vanilla JS Mini Project: Expense Tracker', 'Practise DOM manipulation, events and localStorage by building a small working app.', 'Guide me to build a small expense tracker in plain HTML, CSS and JavaScript (no frameworks), as if you were my mentor during an internship.

Features: add an expense (title, amount, category, date), list expenses, delete an expense, filter by category, show the total, and persist everything in localStorage.

How to guide me:
1. First help me plan the data structure and the functions I need (render, add, remove, save, load).
2. Then give me one small task at a time. After I paste my code, review it and point out issues such as innerHTML injection risks, missing input validation, and event listeners added repeatedly.
3. Teach event delegation when we implement delete.
4. At the end, suggest 3 improvements I can add on my own (monthly chart, CSV export, edit expense) and how to present this project on my resume in one strong bullet point.'),
(11, 'react-hooks-deep-dive', 'React Development', 'useState, useEffect and useRef Deep Dive', 'Avoid the most common hook bugs: stale closures, missing dependencies and infinite loops.', 'Act as a senior React developer reviewing my understanding of hooks.

1. Show me 5 short buggy React components, one at a time. Each should contain one classic mistake: a stale closure in setInterval, a missing useEffect dependency, an infinite render loop, mutating state directly, and using useEffect where a derived value is enough.
2. For each component, ask me to find and fix the bug before you explain it.
3. After each, explain the rule behind the fix in 2 to 3 lines.
4. Then explain when to reach for useRef vs useState, and useMemo/useCallback vs not memoizing at all.

Finish with a one-page "hooks rules" cheat sheet and 3 interview questions about hooks with crisp model answers.'),
(12, 'react-custom-hook-data-fetching', 'React Development', 'Build a Reusable useFetch Hook', 'Design a custom hook with loading, error and cancellation, and learn when to use a library instead.', 'Help me build a custom React hook called useFetch(url) step by step.

Requirements: return { data, error, isLoading, refetch }, cancel the request when the component unmounts or the url changes (AbortController), ignore out-of-order responses, and avoid setting state after unmount.

Process:
1. Ask me to write a first version. Review it.
2. Show me a race-condition scenario (fast typing in a search box) and ask me to fix it.
3. Add a simple in-memory cache keyed by url.
4. Then compare my hook with TanStack Query: what would it give me for free (caching, retries, background refetch, deduplication)?
5. Give me a small demo component that uses the hook with a loading skeleton and an error state with a retry button.

Keep the code in plain JavaScript (JSX), not TypeScript.'),
(13, 'react-performance-audit', 'React Development', 'React Performance Audit', 'Find and fix unnecessary re-renders and slow lists in a React app.', 'Teach me how to audit and improve React performance like a professional.

1. Explain what causes a component to re-render, in 5 bullet points.
2. Show me how to use React DevTools Profiler to find slow components (what to click, what the flame graph means).
3. Give me a sample component tree with a parent holding a search input and a list of 2,000 items that re-renders on every keystroke. Ask me to propose fixes.
4. Review my fixes and explain the trade-offs of React.memo, useMemo, useCallback, moving state down, useDeferredValue, and list virtualization.
5. Give me a checklist I can apply to my own projects before deploying.

Use plain JavaScript (JSX). Keep each explanation short and practical.'),
(14, 'react-forms-validation', 'React Development', 'Accessible Forms with Validation in React', 'Build forms with clear validation, good UX and accessibility, as real products need.', 'Guide me to build a student registration form in React with: name, email, phone (10-digit Indian mobile), password with strength rules, confirm password, and a branch dropdown.

Teach me in this order, asking me to code each part first:
1. A controlled-input version with useState and manual validation on submit.
2. Showing field-level errors only after a field is touched, and disabling submit while submitting.
3. Accessibility: label/htmlFor, aria-invalid, aria-describedby for error text, focus moving to the first invalid field.
4. Refactor using react-hook-form with a zod schema and compare the code size and re-renders.
5. Common security mistakes: trusting client-side validation only, logging passwords, exposing API keys.

Review my code at each step and suggest improvements. Use JavaScript (JSX).'),
(15, 'react-project-architecture', 'React Development', 'Structure a Real React Project', 'Organise folders, state, routing and API calls the way production teams do.', 'I have built small React apps but my projects get messy. Act as a tech lead and help me design the architecture for a medium-sized app: a placement preparation portal with authentication, a dashboard, a problem tracker, and a profile page.

Cover:
1. A folder structure (feature-based vs type-based) with reasons.
2. Routing with protected routes using React Router.
3. Where state should live: local state, context, a server-state library, URL params.
4. An API layer pattern so components never call fetch directly.
5. Environment variables and secrets: what can and cannot go into a Vite frontend.
6. Error boundaries, loading states and a 404 page.

Ask me about my current project first, then tailor the advice to it. End with a refactoring plan of 5 small steps I can do this week.'),
(16, 'sql-joins-practice', 'SQL Practice', 'SQL Joins Practice on a Placement Database', 'Write INNER, LEFT, SELF and anti joins correctly on realistic tables.', 'Create a small placement database for SQL practice with these tables: students(id, name, branch, cgpa, batch_year), companies(id, name, package_lpa, type), applications(student_id, company_id, status, applied_on). Give me the CREATE TABLE and INSERT statements (about 10 students, 5 companies, 20 applications) that work in PostgreSQL and MySQL.

Then give me 8 questions of increasing difficulty, one at a time:
- students with their applied companies (INNER JOIN)
- students who never applied anywhere (LEFT JOIN / NOT EXISTS)
- companies with zero selections
- students who applied to more than 2 companies
- the highest package offered to each student
- pairs of students from the same branch (SELF JOIN)

Wait for my query each time, check it, explain any mistakes, and show an alternative way to write it. End with a summary of when to use JOIN vs EXISTS vs IN.'),
(17, 'sql-window-functions', 'SQL Practice', 'Window Functions: RANK, ROW_NUMBER and LAG', 'Solve top-N per group and running-total questions that interviewers love.', 'Teach me SQL window functions with an interview focus.

1. Explain OVER, PARTITION BY and ORDER BY in window functions in under 120 words.
2. Using an employees(id, name, department, salary, joined_on) table (generate 12 sample rows), ask me to write queries for:
   - the second highest salary in each department (compare RANK, DENSE_RANK and ROW_NUMBER results)
   - a running total of salaries by joining date
   - the salary difference from the previous hire in the same department (LAG)
   - the top 2 earners per department
3. After each query I write, show the expected output table and explain mistakes.
4. Show how the "Nth highest salary" question can be solved without window functions too.

End with 3 classic interview SQL questions for me to solve on my own, with answers hidden until I ask.'),
(18, 'sql-group-by-having', 'SQL Practice', 'GROUP BY, HAVING and Aggregation Traps', 'Avoid the common mistakes freshers make with aggregation and NULLs.', 'Give me a focused SQL practice session on aggregation.

Use an orders(order_id, customer_id, city, amount, order_date, status) table. Generate 15 sample rows including some NULL amounts and cancelled orders.

Ask me these, one at a time, and check my answers:
1. Total and average order amount per city.
2. Cities with more than 3 orders (HAVING vs WHERE).
3. Customers whose total spend is above the overall average.
4. Monthly revenue for delivered orders only.
5. Why COUNT(*), COUNT(amount) and COUNT(DISTINCT customer_id) give different numbers.

After each answer, point out traps such as selecting non-grouped columns, AVG ignoring NULLs, and filtering aggregates in WHERE. Finish with the logical order of execution of a SELECT statement and a mnemonic to remember it.'),
(19, 'sql-design-normalize', 'SQL Practice', 'Design and Normalize a Schema', 'Turn a messy requirement into a normalised schema with keys and constraints.', 'Act as a database design interviewer. Give me a requirement for a small college library system (members, books, copies, borrowing, fines).

1. Ask me to list the entities, attributes and relationships with cardinalities.
2. Ask me to write CREATE TABLE statements with primary keys, foreign keys, NOT NULL, UNIQUE and CHECK constraints.
3. Show me an unnormalised table with repeating groups and ask me to normalise it to 1NF, 2NF and 3NF, explaining each step.
4. Ask me to write 3 queries on my schema (overdue books, most borrowed book, members with unpaid fines).
5. Discuss indexes: which columns I should index and why.

Review everything I write and correct me clearly. End with 5 one-line DBMS viva questions on normalization with answers.'),
(20, 'sql-interview-mixed-set', 'SQL Practice', 'Mixed SQL Interview Set (Timed)', 'Practise a realistic set of SQL questions under a time limit.', 'Run a 30-minute timed SQL round like the ones in service-company and analyst interviews.

Give me a single schema with 3 related tables (choose an e-commerce or hospital domain) with sample data. Then give me 6 questions mixing joins, subqueries, GROUP BY, window functions, string/date functions and CASE WHEN.

Rules:
- Show all 6 questions at once with a suggested time for each.
- I will answer them in order. Do not hint unless I type "hint".
- After I submit all answers, grade each one (correct / partially correct / wrong), show a correct query, and explain the key idea.
- Give me an overall score and the 2 SQL topics I should revise next, with one resource suggestion for each.

Start by showing the schema and sample data.'),
(21, 'oop-four-pillars-java', 'Core Java & OOP', 'The Four Pillars of OOP with Real Java Code', 'Explain encapsulation, inheritance, polymorphism and abstraction with code, not definitions.', 'Interviewers often say "Explain OOP with a real example" and I give textbook definitions. Fix that.

1. Design a small Java domain with me: a payment system with UPI, card and net-banking payments.
2. Use it to demonstrate each pillar with code: encapsulation (private fields, validation in setters), inheritance, runtime polymorphism (method overriding), compile-time polymorphism (overloading), and abstraction (abstract class vs interface).
3. After each pillar, ask me a tricky question (for example: can we override static methods? Why are fields not polymorphic?) and evaluate my answer.
4. Show me how to explain all four pillars in a 60-second spoken answer using this example.

End with 5 rapid-fire OOP questions asked in TCS, Infosys and Accenture interviews, with model answers.'),
(22, 'java-collections-internals', 'Core Java & OOP', 'Java Collections Internals', 'Understand how ArrayList, HashMap and HashSet work inside and answer internals questions.', 'Explain Java Collections internals for interview preparation:

1. ArrayList: how it grows, the amortised cost of add, and when to use LinkedList instead.
2. HashMap: hashing, buckets, collision handling, treeification in Java 8, load factor and resizing. Include a text diagram.
3. Why equals() and hashCode() must be overridden together. Ask me to write both for a Student class and review them.
4. HashSet vs TreeSet vs LinkedHashSet, and HashMap vs Hashtable vs ConcurrentHashMap.
5. Fail-fast vs fail-safe iterators, with a ConcurrentModificationException example.

After each section, ask me one interview-style question and grade my answer. Finish with a comparison table of the main collections (ordering, nulls allowed, thread safety, typical complexity).'),
(23, 'java-exceptions-best-practices', 'Core Java & OOP', 'Exception Handling Done Right', 'Use checked and unchecked exceptions, try-with-resources and custom exceptions correctly.', 'Teach me Java exception handling with a focus on writing clean code and answering interview questions.

1. Explain the exception hierarchy (Throwable, Error, Exception, RuntimeException) with a small diagram.
2. Checked vs unchecked exceptions: when should a method throw each? Give real examples.
3. Show me 4 bad snippets (empty catch block, catching Exception everywhere, losing the original cause, returning from finally) and ask me to fix each.
4. Teach try-with-resources by having me rewrite a file-reading method that uses finally.
5. Ask me to design a custom exception for a bank withdrawal (InsufficientBalanceException) and review my design.

End with the 6 most asked exception-handling interview questions with short answers, including "final vs finally vs finalize".'),
(24, 'java-multithreading-basics', 'Core Java & OOP', 'Multithreading Basics Without the Fear', 'Understand threads, synchronization and the executor framework well enough for interviews.', 'Multithreading scares me. Teach it to me gently with Java examples.

1. Thread vs Runnable vs Callable: show minimal examples of each.
2. Show a race condition with two threads incrementing a shared counter, and ask me to predict the output. Then fix it with synchronized, then with AtomicInteger, and explain the difference.
3. Explain deadlock with a small code example and ask me how to prevent it.
4. Introduce ExecutorService and CompletableFuture with a practical example: fetching 3 pieces of data in parallel and combining the results.
5. Explain volatile and the happens-before relationship in simple terms.

After each step, ask me one question to check my understanding. Finish with a list of 8 multithreading interview questions ranked by how often they are asked.'),
(25, 'java-solid-design-principles', 'Core Java & OOP', 'SOLID Principles by Refactoring Code', 'Learn SOLID by refactoring a badly designed Java class, not by memorising definitions.', 'Give me a single badly designed Java class of about 60 lines: a ReportGenerator that fetches data from a database, formats it as PDF or Excel using if-else, emails it, and logs everything.

Then coach me through refactoring it, one SOLID principle at a time:
- S: split responsibilities
- O: add a new report format without modifying existing code
- L: show a subclass that breaks substitutability and fix it
- I: split a fat interface
- D: inject dependencies through the constructor

For each principle, ask me to describe the change and write the code first, then review it. Finish by showing the final class diagram in text, plus a 45-second answer I can give when asked "What are SOLID principles?" in an interview.'),
(26, 'dbms-transactions-acid', 'DBMS, OS & Computer Networks', 'DBMS: Transactions, ACID and Isolation Levels', 'Explain ACID properties and isolation anomalies with concrete examples.', 'Teach me DBMS transactions for placement interviews.

1. Explain each ACID property with a bank transfer example.
2. Explain dirty reads, non-repeatable reads and phantom reads with a two-transaction timeline for each.
3. Map the 4 isolation levels to the anomalies they prevent in a table.
4. Explain locking vs MVCC at a high level and what PostgreSQL/MySQL use by default.
5. Explain conflict serializability with a small schedule and ask me to check whether a given schedule is serializable using a precedence graph.

After each topic, ask me one viva-style question and correct my answer. End with 10 rapid-fire DBMS questions (keys, normalization, indexing, transactions) with one-line answers for revision.'),
(27, 'os-process-thread-scheduling', 'DBMS, OS & Computer Networks', 'OS: Processes, Threads and CPU Scheduling', 'Solve scheduling numericals and explain process concepts clearly.', 'Help me prepare Operating Systems for MCA placements and technical interviews.

1. Process vs thread vs program, the process states diagram, and what a context switch costs.
2. Give me a set of 4 processes with arrival and burst times. Ask me to compute waiting time and turnaround time for FCFS, SJF (non-preemptive), SRTF and Round Robin (quantum 2) using Gantt charts in text. Check my answers.
3. Explain starvation and aging, and which algorithms suffer from it.
4. Explain the producer-consumer problem with semaphores in pseudocode.
5. Explain the 4 necessary conditions for deadlock and the Banker''s algorithm with one small example I solve myself.

Keep explanations exam-focused and concise. End with 8 commonly asked OS interview questions with model answers.'),
(28, 'os-memory-management', 'DBMS, OS & Computer Networks', 'OS: Memory Management and Paging', 'Understand paging, virtual memory and page replacement, including numericals.', 'Teach me memory management in operating systems with a mix of theory and numericals.

1. Logical vs physical addresses, paging vs segmentation, and internal vs external fragmentation.
2. A paging numerical: given page size and logical address size, compute the number of pages, the page table size and the address split. Let me solve it first.
3. TLB: explain the effective memory access time formula and give me one numerical.
4. Page replacement: give me a reference string and 3 frames, and ask me to count page faults for FIFO, LRU and Optimal. Then explain Belady''s anomaly with an example.
5. Thrashing: what it is and how working sets help.

Check each answer I give and explain mistakes step by step. Finish with a one-page summary I can revise the night before an exam or interview.'),
(29, 'cn-what-happens-url', 'DBMS, OS & Computer Networks', 'CN: What Happens When You Type a URL?', 'Give a structured, layer-by-layer answer to the most famous networking interview question.', '"What happens when you type google.com in the browser and press Enter?" is asked in almost every interview. Help me build an excellent answer.

1. Walk through the steps: URL parsing, browser cache, DNS resolution (recursive vs iterative), TCP three-way handshake, TLS handshake, HTTP request/response, rendering.
2. Map each step to the OSI and TCP/IP layers.
3. Ask me questions in between: why does DNS use UDP? What is the difference between HTTP/1.1, HTTP/2 and HTTP/3? What do ARP and DHCP do on a local network?
4. Help me prepare a 2-minute spoken version and a 30-second short version of the answer.
5. Give me 8 follow-up questions interviewers ask on this topic (TCP vs UDP, ports, status codes, cookies vs sessions, CDN) with crisp answers.

Evaluate my answers honestly and help me sound structured, not memorised.'),
(30, 'cn-subnetting-practice', 'DBMS, OS & Computer Networks', 'CN: Subnetting and IP Addressing Practice', 'Solve subnetting questions quickly and accurately for aptitude and technical rounds.', 'Teach me IP addressing and subnetting for placement exams.

1. Explain IPv4 classes, private IP ranges, CIDR notation and the subnet mask in simple terms.
2. Teach me a quick method to find the network address, broadcast address and number of usable hosts for any CIDR block.
3. Give me 6 practice questions of increasing difficulty (for example: 192.168.10.77/27, splitting a /24 into 6 subnets, VLSM for departments of different sizes). Let me answer each one before you show the solution.
4. Explain IPv6 basics and why NAT exists.

Check my answers and show the binary working only when I get one wrong. End with a shortcut table for /24 to /30 (block size, hosts, mask).'),
(31, 'aptitude-percentages-profit', 'Aptitude & Reasoning', 'Quantitative Aptitude: Percentages, Profit and Loss', 'Build speed on high-frequency quant topics used in TCS NQT, Infosys and AMCAT tests.', 'Act as my aptitude trainer for campus placement tests (TCS NQT, Infosys, Wipro, AMCAT).

1. Teach me the 6 most useful shortcuts for percentages and profit and loss (successive percentage change, percentage-to-fraction table, marked price and discount, false weights, and so on), each with one worked example.
2. Give me 10 questions of increasing difficulty, one at a time. I will answer with just the number.
3. If I am wrong, show the fastest method, not the longest one, and tell me the trap I fell into.
4. Track my score and time-consuming question types.
5. At the end, give me a summary of my weak areas and 5 more questions targeting them.

Aim for questions that should be solvable in under 60 seconds each.'),
(32, 'aptitude-time-work-speed', 'Aptitude & Reasoning', 'Time and Work, Time Speed and Distance', 'Master the LCM method and relative speed for fast, accurate answers.', 'Teach me Time and Work and Time, Speed and Distance for placement aptitude tests.

Part 1: Time and Work
- Explain the LCM (total work units) method with one example.
- Give me 5 questions (pipes and cisterns, people joining or leaving midway, efficiency ratios), one at a time.

Part 2: Time, Speed and Distance
- Explain relative speed, trains crossing poles and platforms, boats and streams, and average speed with one formula each.
- Give me 5 questions, one at a time.

For each wrong answer, show the quickest method and the common mistake. Track my accuracy. End with a formula sheet that fits on one screen and 3 bonus hard questions.'),
(33, 'reasoning-puzzles-arrangements', 'Aptitude & Reasoning', 'Logical Reasoning: Seating Arrangements and Puzzles', 'Learn a systematic approach to arrangement puzzles that appear in every placement test.', 'Help me get good at seating arrangement and scheduling puzzles for placement tests.

1. Teach me a systematic method: read all clues, place the definite clues first, create cases for uncertain clues, eliminate cases.
2. Give me one linear arrangement puzzle (6 people), one circular arrangement puzzle (8 people facing the centre), and one floor/day scheduling puzzle, each with 4 to 5 questions.
3. For each puzzle, let me attempt it and send my answers. Then show the solution grid in text and explain which clue unlocks the puzzle.
4. Teach me tricks for left/right confusion in circular arrangements when people face outside.

Track how long I take and suggest a target time for each puzzle type in real tests.'),
(34, 'reasoning-coding-blood-relations', 'Aptitude & Reasoning', 'Coding-Decoding, Blood Relations and Directions', 'Clear the easy-marks sections of reasoning quickly and without silly mistakes.', 'Give me a rapid practice session on three easy-scoring reasoning topics: coding-decoding, blood relations and direction sense.

For each topic:
1. Teach the core technique in under 80 words (letter positions and reverse alphabet table, family tree symbols, direction diagram).
2. Give me 5 questions, one at a time, mixing easy and tricky ones.
3. When I answer, tell me immediately if I am right. If I am wrong, show the diagram or working in text.

At the end, give me my accuracy per topic and a list of the patterns I keep missing. Then give me a 10-question mixed test with a 10-minute suggested time limit, and grade it when I submit my answers.'),
(35, 'aptitude-data-interpretation', 'Aptitude & Reasoning', 'Data Interpretation Speed Practice', 'Read tables and charts quickly and use approximation to save time.', 'Train me on Data Interpretation for placement and bank-style aptitude tests.

1. Teach me approximation techniques: rounding, percentage change shortcuts, and comparing fractions without dividing.
2. Create a table showing the sales of 5 products over 4 years, and ask me 5 questions on it (growth rate, ratio, average, percentage share, maximum change).
3. Create a pie chart described in text (budget allocation percentages) and a bar chart described in text, with 4 questions each.
4. For each wrong answer, show how to get the answer in under 45 seconds using approximation.

Track my score and time, and tell me which question types I should skip in a real test to save time.'),
(36, 'resume-review-mca', 'Resume & Interview Preparation', 'Resume Review for an MCA Fresher', 'Get a recruiter-style review and rewrite weak bullets into impact-driven ones.', 'Act as a technical recruiter who screens hundreds of MCA fresher resumes for software developer roles. I will paste my resume text below.

Please:
1. Give me a 10-second first impression: would you shortlist it? Why or why not?
2. Review each section (summary, education, skills, projects, internships, certifications, achievements) and point out what to cut, what to move, and what is missing.
3. Rewrite my project and internship bullets using the formula: action verb + what I built + technology + measurable result. If I have no numbers, ask me questions to find them.
4. Check ATS-friendliness: formatting, keywords for Java/full-stack roles, and file format.
5. Suggest a one-page layout order that fits a fresher.

Ask me clarifying questions where needed instead of inventing achievements.

My resume:
[paste your resume here]'),
(37, 'interview-tell-me-about-yourself', 'Resume & Interview Preparation', 'Nail "Tell Me About Yourself"', 'Craft a confident 60 to 90 second introduction tailored to software roles.', 'Help me prepare a strong answer to "Tell me about yourself" for MCA campus interviews.

1. First, ask me 6 questions about my background: education, strongest technical skills, best project, internship or freelance work, achievements, and why I want this role.
2. Using my answers, write a 60 to 90 second spoken introduction with the structure: present, past, future, and why this company.
3. Write two versions: one for a service company (TCS, Infosys, Wipro) and one for a product or startup role.
4. Point out anything that sounds memorised or generic and suggest more natural phrasing.
5. Then act as an interviewer and ask me 3 follow-up questions based on my introduction, and give feedback on my answers.

Keep the language simple and confident, suitable for an Indian fresher.'),
(38, 'interview-hr-behavioral-star', 'Resume & Interview Preparation', 'HR and Behavioural Questions with the STAR Method', 'Prepare honest, structured stories for the most common HR questions.', 'Prepare me for the HR round using the STAR method (Situation, Task, Action, Result).

1. Explain STAR in 4 lines with one example.
2. Ask me the following questions one at a time: strengths and weaknesses, a time I handled a conflict in a team, a time I failed, why I chose MCA, where I see myself in 5 years, am I willing to relocate or work in shifts, and why I want to join this company.
3. For each answer I type, evaluate it for structure, honesty, specificity and length, then suggest an improved version that still sounds like me.
4. Warn me about red-flag answers (badmouthing a previous team, saying I have no weaknesses, salary-first answers).
5. Give me 5 smart questions I can ask the interviewer at the end.

End with a one-page HR prep sheet built from my improved answers.'),
(39, 'interview-project-deep-dive', 'Resume & Interview Preparation', 'Defend Your Project in a Technical Interview', 'Explain your main project''s architecture, decisions and trade-offs confidently.', 'Interviewers always grill MCA freshers on their final-year or personal project. Help me prepare.

I will describe my project briefly. Then:
1. Help me build a 2-minute explanation: the problem, users, features, tech stack, architecture (frontend, backend, database, hosting), and my specific contribution.
2. Draw the architecture as a simple text diagram.
3. Act as an interviewer and ask me 10 deep questions one at a time: why this tech stack, how authentication works, database schema choices, how you handled errors, security issues, what happens with 10,000 users, what you would do differently, testing, deployment, and the hardest bug you fixed.
4. Grade each answer and tell me how to improve it.
5. Point out any gaps in my project that I should fix before interviews.

My project: [describe your project in 4 to 5 lines]'),
(40, 'interview-company-specific-prep', 'Resume & Interview Preparation', 'Company-Specific Placement Prep Plan', 'Build a focused 2-week plan for a specific company''s hiring process.', 'I have a placement drive coming up. Help me create a focused preparation plan.

Company: [company name]
Role: [role, e.g. Associate Software Engineer]
Days left: [number]

1. Describe the typical recruitment process for this kind of company and role for MCA freshers (online assessment sections, coding round, technical interview, HR). Tell me clearly if you are unsure about current details, and suggest how I can verify them (company careers page, recent candidate experiences).
2. Create a day-by-day plan covering aptitude, coding (with specific DSA topics), core CS subjects, and interview practice, with about 3 to 4 hours per day.
3. List the 15 most important technical questions to prepare for this type of role.
4. Give me a mock test outline I can attempt 2 days before the drive.
5. Add a final-day checklist (documents, resume copies, laptop setup for online tests, sleep).

Keep the plan realistic for someone who is also attending classes.'),
(41, 'project-fullstack-plan', 'Real-World Project Development', 'Plan a Resume-Worthy Full-Stack Project', 'Turn a project idea into a scoped plan with features, schema, API and milestones.', 'Act as a senior engineer mentoring me on a portfolio project that will stand out in MCA placements.

1. Suggest 5 project ideas that solve real problems for students or local businesses in India (not another to-do app). For each, give the target users and why it is impressive to recruiters.
2. After I pick one, help me define the MVP: user stories, must-have vs nice-to-have features.
3. Design the database schema (tables, keys, relationships) and the REST API endpoints (method, path, request, response).
4. Recommend a tech stack I can realistically finish with (for example React + Node/Express or Spring Boot + PostgreSQL/Supabase), plus free hosting options.
5. Break the work into 4 weekly milestones with a checklist each.
6. Tell me what to include in the README and how to describe the project on my resume.

Ask me about my current skills before recommending the stack.'),
(42, 'project-rest-api-spring-boot', 'Real-World Project Development', 'Build a REST API with Spring Boot', 'Create a clean, layered CRUD API with validation and error handling.', 'Guide me step by step to build a REST API with Spring Boot for a "Placement Drive Tracker": companies, drives, and student applications.

Work in small steps and ask me to write the code for each before reviewing it:
1. Project setup with Spring Initializr (which dependencies and why).
2. Entity classes with JPA annotations and relationships.
3. Repository, service and controller layers, and why the layers matter.
4. DTOs and validation with @Valid, @NotBlank, @Email and so on.
5. Global exception handling with @ControllerAdvice and proper HTTP status codes.
6. Pagination and sorting on the list endpoint.
7. Testing the API with Postman or curl, plus one unit test with JUnit and Mockito.

Explain each concept briefly, as interviewers ask about these annotations. End with how to deploy it on a free platform and connect a hosted PostgreSQL database.'),
(43, 'project-auth-security', 'Real-World Project Development', 'Add Secure Authentication to Your App', 'Understand sessions vs JWT, password hashing and common web vulnerabilities.', 'Teach me how authentication should be done properly in a web project, so I can implement it and explain it in interviews.

1. Sessions vs JWT: how each works, where tokens should be stored, and the trade-offs.
2. Password storage: why bcrypt or argon2, what salting is, and why we never encrypt or log passwords.
3. Email verification and password reset flows: draw the sequence of steps in text.
4. The OWASP Top 10 risks most relevant to student projects: SQL injection, XSS, broken access control, secrets in frontend code. For each, show a vulnerable snippet and the fix.
5. Authorization: role-based access and checking ownership on the server (row-level security as one example).

After each section, ask me one question to check my understanding. End with a security checklist I can run against my own project before putting it on my resume.'),
(44, 'project-deploy-ci', 'Real-World Project Development', 'Deploy Your Project with CI/CD', 'Put a project online with automated builds, environment variables and a custom domain.', 'Help me deploy my web project professionally, the way a junior developer would at a real company.

My stack: [e.g. React frontend + Node/Spring backend + PostgreSQL]

1. Recommend free or low-cost hosting for each part and explain why.
2. Walk me through environment variables: what goes in .env, what must never be committed, and how to set variables in the hosting dashboard.
3. Set up a GitHub Actions workflow that installs dependencies, runs lint and tests, and builds on every pull request. Show me the YAML and explain each step.
4. Explain preview deployments vs production deployments.
5. Cover a custom domain, HTTPS, and basic monitoring (uptime check, error logging).
6. Give me a pre-launch checklist (SPA routing fallback, CORS, database migrations, backups).

Ask me questions about my project first and tailor the steps to it.'),
(45, 'project-system-design-intro', 'Real-World Project Development', 'Beginner System Design: URL Shortener', 'Learn basic system design vocabulary through one classic design exercise.', 'Introduce me to system design through the classic "Design a URL shortener" question, pitched at fresher level.

1. Ask me to list functional and non-functional requirements first, then fill in what I miss.
2. Help me estimate scale roughly (requests per second, storage per year) with simple maths.
3. Discuss the API design and the database schema.
4. Explain how short codes are generated: base62 encoding, hashing and collisions, a counter-based approach.
5. Add caching, a load balancer, and database replication, and explain why each is needed, using simple text diagrams.
6. Discuss analytics (click counts) and link expiry.

Let me propose a solution at each step before you explain. End with 10 system design terms every fresher should be able to define in one line (CDN, sharding, CAP theorem, rate limiting, and so on).'),
(46, 'github-profile-readme', 'GitHub & Open Source', 'Make Your GitHub Profile Recruiter-Ready', 'Improve your profile README, pinned repositories and project READMEs.', 'Recruiters often check GitHub profiles of freshers. Help me make mine strong.

1. Give me a checklist for a good GitHub profile: photo, bio, profile README, pinned repositories, contribution activity, and organised repositories.
2. Write a clean profile README for me (no gimmicky widgets overload) after asking about my skills, projects and goals.
3. Give me a README template for a project repository with sections: overview, demo link and screenshots, features, tech stack, architecture, setup instructions, environment variables (.env.example), and what I learned.
4. Review one of my repository READMEs if I paste it, and suggest improvements.
5. Tell me which 4 to 6 repositories I should pin and how to clean up or archive weak ones.

Keep it honest: no fake contribution streaks or copied projects.'),
(47, 'github-git-workflow', 'GitHub & Open Source', 'Git Workflow Like a Professional', 'Use branches, meaningful commits, pull requests and conflict resolution confidently.', 'Teach me a professional Git workflow through hands-on practice in my terminal.

1. Give me a sequence of commands to create a practice repository, then guide me through: feature branches, staging selectively with git add -p, writing good commit messages (with examples of bad vs good), and pushing to GitHub.
2. Deliberately create a merge conflict with me (I will edit the same line on two branches) and walk me through resolving it.
3. Explain merge vs rebase, and when not to rebase.
4. Teach me how to undo mistakes safely: git restore, git revert, git reset (soft/mixed/hard), and git reflog to recover lost commits.
5. Explain the pull request process: description, review comments, and squash merge.

After each step, ask me to paste my terminal output so you can check I did it right. End with the 10 Git interview questions freshers get asked.'),
(48, 'opensource-first-contribution', 'GitHub & Open Source', 'Make Your First Open-Source Contribution', 'Find a suitable project and open a genuine, useful first pull request.', 'I want to make my first real open-source contribution, not a spam PR. Guide me end to end.

1. Explain how to find beginner-friendly projects: "good first issue" labels, projects I already use, documentation improvements, and how to judge whether a project is active (recent commits, responsive maintainers).
2. Help me choose based on my skills: [list your skills, e.g. Java, JavaScript, React].
3. Walk me through: reading CONTRIBUTING.md, forking, cloning, setting the upstream remote, creating a branch, running the project locally, and running its tests.
4. Help me write a clear issue comment asking to work on something, and later a good PR description.
5. Explain how to respond politely to review feedback and keep my fork in sync.
6. Tell me how to mention open-source work on my resume honestly.

Warn me about etiquette mistakes that annoy maintainers.'),
(49, 'github-actions-ci-basics', 'GitHub & Open Source', 'Automate Your Repository with GitHub Actions', 'Write a CI workflow that lints, tests and builds your project on every push.', 'Teach me GitHub Actions by setting up CI for one of my own repositories.

My project: [e.g. a React app with npm, or a Java Maven project]

1. Explain workflows, jobs, steps, runners and triggers in simple terms.
2. Help me write a .github/workflows/ci.yml that runs on push and pull_request, sets up the right language version, caches dependencies, runs lint, runs tests and builds the project. Explain every line.
3. Add a status badge to my README.
4. Show me how to use repository secrets safely and why secrets should never be printed in logs.
5. Add one useful automation: for example labelling PRs, or running the workflow on a schedule.
6. Help me debug a failing workflow when I paste the error log.

Keep it practical and minimal, so I understand everything I commit.'),
(50, 'opensource-code-reading', 'GitHub & Open Source', 'Learn to Read a Large Codebase', 'Develop a repeatable method for understanding unfamiliar code quickly.', 'Reading other people''s code is a key skill for internships and open source. Teach me a repeatable method.

1. Give me a step-by-step approach: start from the README and the entry point, run the project, trace one feature end to end, use search (grep or IDE "find usages"), read the tests, and draw a module map.
2. Pick a well-known, beginner-friendly open-source repository in [Java / JavaScript / React] and give me a guided 1-hour exploration plan for it with specific questions to answer (where is the routing? how is state managed? how are errors handled?).
3. Ask me to report my findings, then correct and deepen my understanding.
4. Teach me how to use git log, git blame and pull request history to understand why code is the way it is.
5. Show me how to take useful notes while reading code.

End with 3 small, realistic contribution ideas I could find using this method.'),
(51, 'productivity-weekly-study-plan', 'Productivity & Learning', 'Build a Realistic Weekly Study Plan', 'Balance DSA, core subjects, projects and college with a plan you can actually follow.', 'Act as my placement preparation coach. Help me build a realistic weekly study plan.

First ask me: my college timetable, hours available on weekdays and weekends, my current level in DSA, core subjects (DBMS, OS, CN, OOP), aptitude and projects, my target companies, and my placement date.

Then:
1. Create a weekly timetable with specific time blocks (for example: 7:00-8:00 Striver DSA problems, evening revision), including breaks and one rest half-day.
2. Set measurable weekly targets (number of DSA problems, topics, mock tests).
3. Add a weekly review ritual: what to track, how to adjust.
4. Plan for bad days: a minimum 30-minute version of the plan.
5. Suggest how to use spaced repetition for revising solved problems and theory.

Keep it sustainable rather than heroic.'),
(52, 'productivity-active-recall-notes', 'Productivity & Learning', 'Active Recall and Spaced Repetition for CS Subjects', 'Study smarter by turning notes into questions and reviewing them at the right intervals.', 'Teach me evidence-based study techniques and apply them to one subject right now.

1. Explain active recall, spaced repetition and interleaving in simple words, and why rereading notes and highlighting do not work well.
2. Take this topic from my syllabus: [e.g. DBMS normalization / OS deadlocks / Java OOP]. Turn it into 15 flashcard-style questions of mixed difficulty (definition, comparison, "why" questions, small problems).
3. Quiz me on 5 of them now, one at a time, and grade my answers.
4. Give me a simple spaced repetition schedule (day 1, 3, 7, 14, 30) and show how to track it in a notebook, a spreadsheet or Anki.
5. Show me how to apply the same method to DSA: re-solving problems from memory after a few days.

End with a 10-minute daily review routine I can follow.'),
(53, 'productivity-learn-new-tech-fast', 'Productivity & Learning', 'Learn a New Technology in 7 Days', 'Use a structured, project-based approach to pick up a new tool quickly.', 'I want to learn [technology, e.g. Spring Boot / TypeScript / Docker / Next.js] in 7 days, alongside college.

Create a 7-day project-based learning plan:
1. Day 0: what prerequisites I need and how to check them quickly.
2. Days 1 to 6: each day has one concept block (about 45 minutes), one hands-on exercise, and one checkpoint question to confirm I understood.
3. The whole week builds towards one small but real mini project that I can push to GitHub.
4. Recommend official documentation sections over random videos, and tell me exactly which sections to read each day.
5. Day 7: a revision quiz of 10 questions, a code review of my mini project, and 5 interview questions about this technology.

Each day, I will report what I did. Adjust the plan based on my progress, and keep me accountable.'),
(54, 'productivity-focus-system', 'Productivity & Learning', 'Design a Distraction-Free Focus System', 'Beat procrastination with a practical focus routine tailored to you.', 'I lose a lot of time to my phone and procrastination. Help me design a focus system that suits me.

1. Ask me 5 questions about my habits: when I feel most focused, my biggest distractions, how long I can concentrate, and my study environment.
2. Based on my answers, recommend a focus method (Pomodoro, 52/17, time-blocking or deep-work blocks) and explain why it fits me.
3. Give me a concrete setup: phone settings (focus mode, app limits), a browser blocker plan, a desk setup, and a pre-study ritual.
4. Help me write a daily shutdown routine: review what I did, plan tomorrow''s top 3 tasks.
5. Suggest a simple way to track focused hours and DSA problems each day, and how to recover after a bad day without guilt.

Be practical and non-judgemental. End with a 7-day challenge to build the habit.'),
(55, 'productivity-mock-test-review', 'Productivity & Learning', 'Learn From Every Mock Test', 'Analyse mock test mistakes systematically so scores actually improve.', 'I take mock tests (aptitude and coding) but my scores are not improving. Teach me how to review them properly.

1. Give me an error-log template with columns: question topic, my answer, correct answer, type of mistake (concept gap, calculation slip, misread question, time pressure, guessed), and the fix.
2. I will paste the questions I got wrong in my latest mock test: [paste questions and your answers]. Classify each mistake and explain the correct approach.
3. Find patterns across my mistakes and tell me the top 3 things to fix.
4. Create a targeted practice set of 8 questions based on my weak areas.
5. Give me a test-taking strategy: attempt order, when to skip, and how to manage time in sections with negative marking.

Repeat this review process for every mock test I share.')
ON CONFLICT (id) DO UPDATE SET
  slug = EXCLUDED.slug,
  category = EXCLUDED.category,
  title = EXCLUDED.title,
  objective = EXCLUDED.objective,
  prompt = EXCLUDED.prompt,
  is_active = true;

-- ======================================================================
-- supabase/migrations/20261219000200_reminder_cron.sql
-- ======================================================================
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
