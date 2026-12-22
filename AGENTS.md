# Architecture decisions

- Use Supabase Auth for email/password identity and keep passwords exclusively in managed Auth; create the student profile and student role atomically from validated signup metadata in a trusted database trigger (`create_student_for_new_auth_user`), because email confirmation may leave the browser without a session.
- Keep student records and authorization roles in the existing `registered_students` and `user_roles` tables with row-level security; reuse these records for batch access instead of introducing parallel profile or credential storage.
- Keep password recovery on public React routes and only change a password from a validated Auth recovery session, because recovery links must remain usable without normal sign-in.
- Use the single Supabase client in `src/integrations/supabase/client.ts`, configured only from `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`; never ship the service-role key to the browser.
- Apply all database changes as idempotent SQL files in `supabase/migrations/` (Supabase CLI), never by editing data from the browser or disabling RLS.
- Show batch mates through the `get_batch_profiles` RPC and let students edit only their own quote, photo and LinkedIn link through `update_my_profile`; keep photos in the `student-photos` Storage bucket under the student's own user-id folder, and never expose email addresses or mobile numbers to other students.
