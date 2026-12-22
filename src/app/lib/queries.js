import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { useAuth } from '@/contexts/AuthContext';
import { DEFAULT_TIMEZONE } from './dates';

// All planner data lives in Supabase (row-level security limits every query
// to the signed-in user). Query keys start with the user id so cached data
// never leaks between accounts on a shared device.

const DAY = 24 * 60 * 60 * 1000;

export const DEFAULT_PREFERENCES = {
  notifications_enabled: false,
  dsa_enabled: true,
  dsa_time: '08:00:00',
  dsa_days: [0, 1, 2, 3, 4, 5, 6],
  claude_enabled: true,
  claude_time: '19:00:00',
  claude_days: [0, 1, 2, 3, 4, 5, 6],
  timezone: DEFAULT_TIMEZONE,
  daily_dsa_target: 2,
};

function unwrap({ data, error }) {
  if (error) throw new Error(error.message);
  return data;
}

function useUserId() {
  const { user } = useAuth();
  return user?.id ?? null;
}

export const keys = {
  problems: ['dsa-problems'],
  prompts: ['claude-prompts'],
  progress: (uid) => [uid, 'dsa-progress'],
  todayDsa: (uid) => [uid, 'today-dsa'],
  todayPrompt: (uid) => [uid, 'today-prompt'],
  dsaHistory: (uid) => [uid, 'dsa-history'],
  promptHistory: (uid) => [uid, 'prompt-history'],
  stats: (uid) => [uid, 'stats'],
  prefs: (uid) => [uid, 'notification-preferences'],
  dispatches: (uid) => [uid, 'reminder-dispatches'],
  devices: (uid) => [uid, 'push-devices'],
};

// ---------------------------------------------------------------- catalogue

/** The Striver A2Z sheet, in order. Changes only with a new migration. */
export function useProblems() {
  return useQuery({
    queryKey: keys.problems,
    staleTime: DAY,
    queryFn: async () => unwrap(
      await supabase
        .from('dsa_problems')
        .select('id, step_no, step_title, lecture_no, lecture_title, title, difficulty, primary_url, leetcode_url, gfg_url, codingninjas_url, codeforces_url, youtube_url')
        .order('id'),
    ),
  });
}

export function usePrompts() {
  return useQuery({
    queryKey: keys.prompts,
    staleTime: DAY,
    queryFn: async () => unwrap(
      await supabase.from('claude_prompts').select('id, slug, category, title, objective, prompt').order('id'),
    ),
  });
}

/** Map of id -> row for a catalogue query. */
export function indexById(rows) {
  const map = new Map();
  (rows || []).forEach((row) => map.set(row.id, row));
  return map;
}

// ---------------------------------------------------------------- user data

export function useProgress() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.progress(uid),
    enabled: Boolean(uid),
    queryFn: async () => unwrap(
      await supabase.from('dsa_progress').select('problem_id, status, solved_at, updated_at'),
    ),
  });
}

/** Today's assigned problems (assigned on first request each day, server-side). */
export function useTodayDsa() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.todayDsa(uid),
    enabled: Boolean(uid),
    queryFn: async () => unwrap(await supabase.rpc('get_today_dsa')),
  });
}

export function useTodayPrompt() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.todayPrompt(uid),
    enabled: Boolean(uid),
    queryFn: async () => {
      const rows = unwrap(await supabase.rpc('get_today_prompt'));
      return rows?.[0] ?? null;
    },
  });
}

export function useDsaHistory() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.dsaHistory(uid),
    enabled: Boolean(uid),
    queryFn: async () => unwrap(
      await supabase
        .from('dsa_daily_assignments')
        .select('assigned_on, position, problem_id')
        .order('assigned_on', { ascending: false })
        .order('position')
        .limit(400),
    ),
  });
}

export function usePromptHistory() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.promptHistory(uid),
    enabled: Boolean(uid),
    queryFn: async () => unwrap(
      await supabase
        .from('claude_prompt_history')
        .select('assigned_on, prompt_id, completed_at')
        .order('assigned_on', { ascending: false })
        .limit(365),
    ),
  });
}

export function useStats() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.stats(uid),
    enabled: Boolean(uid),
    queryFn: async () => unwrap(await supabase.rpc('get_productivity_stats')),
  });
}

export function usePreferences() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.prefs(uid),
    enabled: Boolean(uid),
    queryFn: async () => {
      const row = unwrap(
        await supabase.from('notification_preferences').select('*').eq('user_id', uid).maybeSingle(),
      );
      return { ...DEFAULT_PREFERENCES, ...(row || {}), saved: Boolean(row) };
    },
  });
}

export function useReminderDispatches() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.dispatches(uid),
    enabled: Boolean(uid),
    queryFn: async () => unwrap(
      await supabase
        .from('reminder_dispatches')
        .select('kind, local_date, scheduled_time, status, delivered_count, created_at')
        .order('created_at', { ascending: false })
        .limit(10),
    ),
  });
}

/** Devices subscribed to push for this account. */
export function usePushDevices() {
  const uid = useUserId();
  return useQuery({
    queryKey: keys.devices(uid),
    enabled: Boolean(uid),
    queryFn: async () => unwrap(
      await supabase.from('push_subscriptions').select('id, endpoint, user_agent, created_at, last_success_at'),
    ),
  });
}

// ---------------------------------------------------------------- mutations

/** Marks a problem Solved / Attempted / Pending (optimistic). */
export function useSetProblemStatus() {
  const uid = useUserId();
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async ({ problemId, status }) => unwrap(
      await supabase
        .from('dsa_progress')
        .upsert({ user_id: uid, problem_id: problemId, status }, { onConflict: 'user_id,problem_id' })
        .select('problem_id, status, solved_at, updated_at')
        .single(),
    ),
    onMutate: async ({ problemId, status }) => {
      await Promise.all([
        qc.cancelQueries({ queryKey: keys.progress(uid) }),
        qc.cancelQueries({ queryKey: keys.todayDsa(uid) }),
      ]);
      const prevProgress = qc.getQueryData(keys.progress(uid));
      const prevToday = qc.getQueryData(keys.todayDsa(uid));
      const now = new Date().toISOString();
      qc.setQueryData(keys.progress(uid), (rows = []) => {
        const others = rows.filter((r) => r.problem_id !== problemId);
        const old = rows.find((r) => r.problem_id === problemId);
        const solvedAt = status === 'solved' ? (old?.status === 'solved' ? old.solved_at : now) : null;
        return [...others, { problem_id: problemId, status, solved_at: solvedAt, updated_at: now }];
      });
      qc.setQueryData(keys.todayDsa(uid), (rows) => rows?.map((r) => (
        r.problem_id === problemId
          ? { ...r, status, solved_at: status === 'solved' ? (r.solved_at || now) : null }
          : r
      )));
      return { prevProgress, prevToday };
    },
    onError: (_err, _vars, ctx) => {
      if (ctx?.prevProgress) qc.setQueryData(keys.progress(uid), ctx.prevProgress);
      if (ctx?.prevToday) qc.setQueryData(keys.todayDsa(uid), ctx.prevToday);
    },
    onSettled: () => {
      qc.invalidateQueries({ queryKey: keys.progress(uid) });
      qc.invalidateQueries({ queryKey: keys.todayDsa(uid) });
      qc.invalidateQueries({ queryKey: keys.stats(uid) });
    },
  });
}

/** Marks a day's Claude prompt completed or not (server sets the time). */
export function useSetPromptCompleted() {
  const uid = useUserId();
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async ({ assignedOn, completed }) => unwrap(
      await supabase
        .from('claude_prompt_history')
        .update({ completed_at: completed ? new Date().toISOString() : null })
        .eq('user_id', uid)
        .eq('assigned_on', assignedOn)
        .select('assigned_on, prompt_id, completed_at')
        .single(),
    ),
    onMutate: async ({ assignedOn, completed }) => {
      await qc.cancelQueries({ queryKey: keys.todayPrompt(uid) });
      const prevToday = qc.getQueryData(keys.todayPrompt(uid));
      const prevHistory = qc.getQueryData(keys.promptHistory(uid));
      const value = completed ? new Date().toISOString() : null;
      qc.setQueryData(keys.todayPrompt(uid), (row) => (
        row && row.assigned_on === assignedOn ? { ...row, completed_at: value } : row
      ));
      qc.setQueryData(keys.promptHistory(uid), (rows) => rows?.map((r) => (
        r.assigned_on === assignedOn ? { ...r, completed_at: value } : r
      )));
      return { prevToday, prevHistory };
    },
    onError: (_err, _vars, ctx) => {
      if (ctx?.prevToday !== undefined) qc.setQueryData(keys.todayPrompt(uid), ctx.prevToday);
      if (ctx?.prevHistory) qc.setQueryData(keys.promptHistory(uid), ctx.prevHistory);
    },
    onSettled: () => {
      qc.invalidateQueries({ queryKey: keys.todayPrompt(uid) });
      qc.invalidateQueries({ queryKey: keys.promptHistory(uid) });
      qc.invalidateQueries({ queryKey: keys.stats(uid) });
    },
  });
}

const PREF_FIELDS = Object.keys(DEFAULT_PREFERENCES);

/** Saves notification preferences (creates the row on first save). */
export function useSavePreferences() {
  const uid = useUserId();
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (changes) => {
      const current = qc.getQueryData(keys.prefs(uid)) || DEFAULT_PREFERENCES;
      const row = { user_id: uid };
      PREF_FIELDS.forEach((field) => {
        row[field] = field in changes ? changes[field] : current[field];
      });
      const saved = unwrap(
        await supabase.from('notification_preferences').upsert(row, { onConflict: 'user_id' }).select('*').single(),
      );
      return { ...DEFAULT_PREFERENCES, ...saved, saved: true };
    },
    onSuccess: (saved, changes) => {
      qc.setQueryData(keys.prefs(uid), saved);
      // The daily target / time zone change what "today" contains.
      if ('daily_dsa_target' in changes || 'timezone' in changes) {
        qc.invalidateQueries({ queryKey: keys.todayDsa(uid) });
        qc.invalidateQueries({ queryKey: keys.todayPrompt(uid) });
        qc.invalidateQueries({ queryKey: keys.stats(uid) });
      }
    },
  });
}

/** Builds progress lookups used by several pages. */
export function summariseProgress(progressRows) {
  const byProblem = new Map();
  let solved = 0;
  let attempted = 0;
  (progressRows || []).forEach((row) => {
    byProblem.set(row.problem_id, row);
    if (row.status === 'solved') solved += 1;
    else if (row.status === 'attempted') attempted += 1;
  });
  return { byProblem, solved, attempted };
}

// ---------------------------------------------------------------- offline cache

const USER_SCOPED = new Set(Object.keys(keys).filter((k) => k !== 'problems' && k !== 'prompts').map((k) => keys[k]('x')[1]));

/** Only planner data is kept on the device for offline use (not admin data). */
export function isPlannerQuery(queryKey) {
  if (!Array.isArray(queryKey)) return false;
  if (queryKey[0] === keys.problems[0] || queryKey[0] === keys.prompts[0]) return true;
  return typeof queryKey[0] === 'string' && USER_SCOPED.has(queryKey[1]);
}

/** True when a query failed and has no cached data to show instead. */
export function failed(query) {
  return query.isError && query.data === undefined;
}
