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
