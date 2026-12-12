-- Student signup trigger, registration-number availability check and access hardening.
--
-- Safe to run on the existing database AND on a fresh Supabase project:
-- every statement is idempotent, nothing is dropped except obsolete policies,
-- and no rows are deleted or modified.
--
-- This supersedes drizzle/migrations/0000_reliable_student_signup_and_api_grants.sql,
-- which was only applied through Lovable's own migration tool and was therefore
-- missing from a standard `supabase db push`.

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
