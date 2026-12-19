// Called every 5 minutes by pg_cron (see supabase/migrations/*_reminder_cron.sql).
// Finds reminders whose local time has arrived, claims each one exactly once
// in reminder_dispatches, and delivers it with Web Push.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { greeting, json, safeEqual, sendToUser } from '../_shared/push.js';

const admin = createClient(Deno.env.get('SUPABASE_URL'), Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'), {
  auth: { persistSession: false, autoRefreshToken: false },
});

function joinTitles(titles) {
  if (titles.length <= 1) return titles[0] ?? '';
  return `${titles.slice(0, -1).join(', ')} and ${titles[titles.length - 1]}`;
}

async function buildDsaMessage(reminder) {
  const { error: assignError } = await admin.rpc('assign_daily_dsa_for', { p_user: reminder.user_id, p_date: reminder.local_date });
  if (assignError) throw assignError;
  const { data, error } = await admin
    .from('dsa_daily_assignments')
    .select('position, problem_id, dsa_problems(title)')
    .eq('user_id', reminder.user_id)
    .eq('assigned_on', reminder.local_date)
    .order('position');
  if (error) throw error;
  const ids = data.map((row) => row.problem_id);
  const { data: solved } = ids.length
    ? await admin.from('dsa_progress').select('problem_id').eq('user_id', reminder.user_id).eq('status', 'solved').in('problem_id', ids)
    : { data: [] };
  const solvedIds = new Set((solved ?? []).map((row) => row.problem_id));
  const pending = data.filter((row) => !solvedIds.has(row.problem_id)).map((row) => row.dsa_problems?.title).filter(Boolean);
  if (pending.length === 0) return null; // already done for today, nothing to nag about

  return {
    title: 'Striver DSA – today\'s challenge',
    body: `${greeting(reminder.scheduled_time)} Your Striver DSA problem${pending.length > 1 ? 's are' : ' is'} waiting: ${joinTitles(pending)}. Complete today's challenge.`,
    url: '/app/dsa',
    tag: `dsa-${reminder.local_date}`,
    kind: 'dsa',
  };
}

async function buildClaudeMessage(reminder) {
  const { error: assignError } = await admin.rpc('assign_daily_prompt_for', { p_user: reminder.user_id, p_date: reminder.local_date });
  if (assignError) throw assignError;
  const { data, error } = await admin
    .from('claude_prompt_history')
    .select('completed_at, claude_prompts(title, category)')
    .eq('user_id', reminder.user_id)
    .eq('assigned_on', reminder.local_date)
    .maybeSingle();
  if (error) throw error;
  if (!data || data.completed_at) return null;

  return {
    title: 'Claude Prompt of the Day',
    body: `Your Claude Prompt of the Day is ready! Learn something new today: ${data.claude_prompts?.title ?? 'open the app to see it'}.`,
    url: '/app/prompts',
    tag: `claude-${reminder.local_date}`,
    kind: 'claude',
  };
}

async function finish(id, fields) {
  await admin.from('reminder_dispatches').update({ ...fields, finished_at: new Date().toISOString() }).eq('id', id);
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405);

  const secret = Deno.env.get('CRON_SECRET');
  if (!secret) return json({ error: 'CRON_SECRET is not configured' }, 500);
  if (!safeEqual(req.headers.get('x-cron-secret') ?? '', secret)) return json({ error: 'Unauthorized' }, 401);

  const body = await req.json().catch(() => ({}));
  // `now` lets an operator (who already holds the cron secret) replay a time for testing.
  const { data: due, error } = await admin.rpc('due_reminders', body?.now ? { p_now: body.now } : {});
  if (error) return json({ error: error.message }, 500);

  const summary = { due: due.length, sent: 0, skipped: 0, failed: 0, no_subscriptions: 0, already_claimed: 0 };

  for (const reminder of due) {
    const { data: claim, error: claimError } = await admin
      .from('reminder_dispatches')
      .insert({
        user_id: reminder.user_id,
        kind: reminder.kind,
        local_date: reminder.local_date,
        scheduled_time: reminder.scheduled_time,
      })
      .select('id')
      .single();
    if (claimError) {
      if (claimError.code === '23505') { summary.already_claimed += 1; continue; }
      summary.failed += 1;
      console.error('claim failed', claimError);
      continue;
    }

    try {
      const message = reminder.kind === 'dsa' ? await buildDsaMessage(reminder) : await buildClaudeMessage(reminder);
      if (!message) {
        summary.skipped += 1;
        await finish(claim.id, { status: 'skipped' });
        continue;
      }
      const result = await sendToUser(admin, reminder.user_id, message);
      if (result.subscriptions === 0 || (result.delivered === 0 && result.failed === 0)) {
        summary.no_subscriptions += 1;
        await finish(claim.id, { status: 'no_subscriptions' });
      } else if (result.delivered > 0) {
        summary.sent += 1;
        await finish(claim.id, { status: 'sent', delivered_count: result.delivered, error: result.errors.join('; ') || null });
      } else {
        summary.failed += 1;
        await finish(claim.id, { status: 'failed', error: result.errors.join('; ').slice(0, 1000) });
      }
    } catch (err) {
      summary.failed += 1;
      console.error('reminder failed', err);
      await finish(claim.id, { status: 'failed', error: String(err?.message ?? err).slice(0, 1000) });
    }
  }

  return json(summary);
});
