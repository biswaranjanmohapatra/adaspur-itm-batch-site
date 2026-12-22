-- ONE-PASTE SETUP for a NEW, EMPTY Supabase project: student sign-in only.
-- Generated from supabase/migrations (in order). Contains no data and deletes nothing.
--
-- How to use:
--   1. Supabase Dashboard -> SQL Editor -> New query
--   2. Paste this whole file -> Run   (run it ONCE, on the new empty project)
--   3. Authentication -> URL Configuration:
--        Site URL:       https://unc-itm.vercel.app
--        Redirect URLs:  https://unc-itm.vercel.app/**
--   4. Authentication -> Sign In / Providers -> Email: keep "Confirm email" ON.
--   5. Put the project URL and Publishable key into Vercel as
--      VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY, then redeploy.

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
