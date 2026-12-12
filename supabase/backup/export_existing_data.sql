-- READ-ONLY backup / inspection queries for the CURRENTLY connected Supabase project.
--
-- Run these in the SQL Editor of the existing project BEFORE switching projects.
-- Nothing here modifies data. Use the editor's "Download CSV" button on each
-- result to keep a copy. Store the CSVs privately: they contain student emails
-- and mobile numbers.

-- 1. Which project / database am I connected to?
SELECT current_database() AS database, now() AS exported_at, version();

-- 2. Tables, row counts and RLS status in the public schema.
SELECT c.relname AS table_name,
       c.relrowsecurity AS rls_enabled,
       (xpath('/row/cnt/text()', query_to_xml(format('SELECT count(*) AS cnt FROM public.%I', c.relname), false, true, '')))[1]::text::int AS row_count
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'r'
ORDER BY 1;

-- 3. Policies currently in force.
SELECT tablename, policyname, cmd, roles, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
ORDER BY tablename, policyname;

-- 4. Is the signup trigger installed? (Expected: create_student_after_auth_signup)
SELECT tgname, tgenabled
FROM pg_trigger
WHERE tgrelid = 'auth.users'::regclass AND NOT tgisinternal;

-- 5. Data exports (download each result as CSV).
SELECT * FROM public.registered_students ORDER BY created_at;
SELECT * FROM public.user_roles ORDER BY role, user_id;
SELECT * FROM public.batch_messages ORDER BY created_at;

-- 6. Auth users summary (no password hashes or tokens).
SELECT id, email, email_confirmed_at, created_at, last_sign_in_at,
       raw_user_meta_data ->> 'registration_number' AS signup_registration_number
FROM auth.users
ORDER BY created_at;

-- 7. Accounts left half-created by the old browser-side signup
--    (auth user exists but has no student record or no role).
SELECT u.id, u.email, u.email_confirmed_at, u.created_at,
       (s.id IS NOT NULL) AS has_student_record,
       EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id = u.id) AS has_role
FROM auth.users u
LEFT JOIN public.registered_students s ON s.user_id = u.id
WHERE s.id IS NULL
   OR NOT EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id = u.id)
ORDER BY u.created_at;
