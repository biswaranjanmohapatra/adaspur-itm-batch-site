-- ONE-PASTE SETUP for a NEW, EMPTY Supabase project: student sign-in and student profiles.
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

-- ======================================================================
-- supabase/migrations/20261222000000_student_profiles.sql
-- ======================================================================
-- Student profiles: quote, photo and LinkedIn link, shown to batch mates.
--
-- Safe to run on the existing database and on a fresh project: every statement
-- is idempotent. Nothing is dropped or deleted; the only data change fills in a
-- random quote for students who do not have one yet.
--
--  * registered_students gains quote, photo_path and linkedin_url.
--  * New students get a random quote automatically at signup.
--  * get_batch_profiles(batch) lists the public profile fields (never email or
--    mobile number) of one batch, for signed-in members of that batch and admins.
--  * update_my_profile(...) lets a student change only their own quote, photo
--    and LinkedIn link.
--  * Storage bucket "student-photos": public read, each student may write only
--    inside the folder named after their own user id.

-- ---------------------------------------------------------------------------
-- 1. Columns and their rules
-- ---------------------------------------------------------------------------
ALTER TABLE public.registered_students ADD COLUMN IF NOT EXISTS quote text;
ALTER TABLE public.registered_students ADD COLUMN IF NOT EXISTS photo_path text;
ALTER TABLE public.registered_students ADD COLUMN IF NOT EXISTS linkedin_url text;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'registered_students_quote_length') THEN
    ALTER TABLE public.registered_students
      ADD CONSTRAINT registered_students_quote_length CHECK (quote IS NULL OR char_length(quote) BETWEEN 1 AND 200);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'registered_students_linkedin_url_format') THEN
    ALTER TABLE public.registered_students
      ADD CONSTRAINT registered_students_linkedin_url_format CHECK (
        linkedin_url IS NULL OR linkedin_url ~ '^https://([a-z]{2,3}\.)?linkedin\.com/in/[A-Za-z0-9_%-]{3,100}/?$'
      );
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'registered_students_photo_path_format') THEN
    ALTER TABLE public.registered_students
      ADD CONSTRAINT registered_students_photo_path_format CHECK (
        photo_path IS NULL OR photo_path ~ '^[0-9a-f-]{36}/[A-Za-z0-9._-]{1,100}$'
      );
  END IF;
END
$$;

-- ---------------------------------------------------------------------------
-- 2. Random quotes
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.random_student_quote()
RETURNS text
LANGUAGE sql
VOLATILE
SET search_path = public
AS $$
  SELECT (ARRAY[
    'Small steps every day add up to big journeys.',
    'Curious minds build bright futures.',
    'Code, learn, repeat — and enjoy every bug along the way.',
    'Dream big, start small, keep going.',
    'Friends made here are memories kept forever.',
    'Every expert was once a beginner.',
    'Turning coffee and curiosity into ideas.',
    'Learning today, leading tomorrow.',
    'Making every semester count.',
    'Hard work in silence, success makes the noise.',
    'Building skills, one project at a time.',
    'Stay humble, stay hungry, keep learning.',
    'A good laugh and a good friend fix most things.',
    'Progress over perfection, always.',
    'Here for the knowledge, staying for the friendships.',
    'Ideas are just the beginning; effort makes them real.',
    'Chasing goals and collecting memories.',
    'Mistakes are proof that I am trying.',
    'Today''s practice is tomorrow''s confidence.',
    'Bringing good vibes to every class.',
    'One more chapter, one more step forward.',
    'Keep calm and debug on.',
    'Great things take time — and teamwork.',
    'Writing my own story, one day at a time.',
    'Learning never exhausts the mind.',
    'Turning challenges into chances.',
    'Logic gets you from A to B; imagination takes you everywhere.',
    'Proud of where I come from, excited for where I am going.',
    'Believe in the process.',
    'Simple, focused and always improving.'
  ])[1 + floor(random() * 30)::int]
$$;

REVOKE ALL ON FUNCTION public.random_student_quote() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.random_student_quote() TO authenticated, service_role;

UPDATE public.registered_students
SET quote = public.random_student_quote()
WHERE quote IS NULL;

-- ---------------------------------------------------------------------------
-- 3. Signup trigger: same checks as before, plus a random quote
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
    user_id, registration_number, student_name, batch_id, email, mobile_number, quote
  ) VALUES (
    NEW.id, v_registration_number, v_student_name, v_batch_id, lower(btrim(NEW.email)), v_mobile_number,
    public.random_student_quote()
  );

  INSERT INTO public.user_roles (user_id, role)
  VALUES (NEW.id, 'student'::public.app_role)
  ON CONFLICT (user_id, role) DO NOTHING;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.create_student_for_new_auth_user() FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. Batch list: public profile fields only, for members of that batch
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_batch_profiles(_batch_id text)
RETURNS TABLE (
  registration_number text,
  student_name text,
  quote text,
  photo_path text,
  linkedin_url text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT s.registration_number, s.student_name, s.quote, s.photo_path, s.linkedin_url
  FROM public.registered_students s
  WHERE s.batch_id = _batch_id
    AND auth.uid() IS NOT NULL
    AND (
      _batch_id = public.get_user_batch_id(auth.uid())
      OR public.has_role(auth.uid(), 'admin')
    )
  ORDER BY s.registration_number
$$;

REVOKE ALL ON FUNCTION public.get_batch_profiles(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_batch_profiles(text) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 5. Students edit only their own quote, photo and LinkedIn link
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_my_profile(
  _quote text,
  _linkedin_url text,
  _photo_path text
)
RETURNS public.registered_students
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_quote text := nullif(btrim(coalesce(_quote, '')), '');
  v_linkedin text := nullif(btrim(coalesce(_linkedin_url, '')), '');
  v_photo text := nullif(btrim(coalesce(_photo_path, '')), '');
  v_row public.registered_students;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'You must be signed in.' USING ERRCODE = '42501';
  END IF;

  IF v_quote IS NOT NULL AND char_length(v_quote) > 200 THEN
    RAISE EXCEPTION 'Your quote can be at most 200 characters.' USING ERRCODE = '23514';
  END IF;

  IF v_linkedin IS NOT NULL
     AND v_linkedin !~ '^https://([a-z]{2,3}\.)?linkedin\.com/in/[A-Za-z0-9_%-]{3,100}/?$' THEN
    RAISE EXCEPTION 'Enter a LinkedIn profile link like https://www.linkedin.com/in/your-name' USING ERRCODE = '23514';
  END IF;

  IF v_photo IS NOT NULL AND v_photo NOT LIKE v_uid::text || '/%' THEN
    RAISE EXCEPTION 'You can only use a photo you uploaded yourself.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.registered_students
  SET quote = coalesce(v_quote, public.random_student_quote()),
      linkedin_url = v_linkedin,
      photo_path = v_photo,
      updated_at = now()
  WHERE user_id = v_uid
  RETURNING * INTO v_row;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No student record is linked to your account.' USING ERRCODE = 'P0002';
  END IF;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.update_my_profile(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_my_profile(text, text, text) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. Photo storage
-- ---------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('student-photos', 'student-photos', true, 2097152, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE
SET public = EXCLUDED.public,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS "Students read their own photo files" ON storage.objects;
CREATE POLICY "Students read their own photo files"
  ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'student-photos' AND (storage.foldername(name))[1] = auth.uid()::text);

DROP POLICY IF EXISTS "Students upload their own photo" ON storage.objects;
CREATE POLICY "Students upload their own photo"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'student-photos' AND (storage.foldername(name))[1] = auth.uid()::text);

DROP POLICY IF EXISTS "Students update their own photo" ON storage.objects;
CREATE POLICY "Students update their own photo"
  ON storage.objects FOR UPDATE TO authenticated
  USING (bucket_id = 'student-photos' AND (storage.foldername(name))[1] = auth.uid()::text)
  WITH CHECK (bucket_id = 'student-photos' AND (storage.foldername(name))[1] = auth.uid()::text);

DROP POLICY IF EXISTS "Students delete their own photo" ON storage.objects;
CREATE POLICY "Students delete their own photo"
  ON storage.objects FOR DELETE TO authenticated
  USING (bucket_id = 'student-photos' AND (storage.foldername(name))[1] = auth.uid()::text);
