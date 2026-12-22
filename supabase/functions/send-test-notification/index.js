// Lets a signed-in user send a real push notification to their own devices,
// to confirm notifications work. Requires a valid user JWT.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { corsHeaders, json, sendToUser } from '../_shared/push.js';

const admin = createClient(Deno.env.get('SUPABASE_URL'), Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'), {
  auth: { persistSession: false, autoRefreshToken: false },
});

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405);

  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  const { data: userData, error: userError } = await admin.auth.getUser(token);
  if (userError || !userData?.user) return json({ error: 'Sign in again to send a test notification.' }, 401);

  try {
    const result = await sendToUser(admin, userData.user.id, {
      title: 'Notifications are working',
      body: 'This is a test from your ITM daily planner. Your Striver and Claude reminders will arrive like this.',
      url: '/app/settings',
      tag: 'test-notification',
      kind: 'test',
    });
    if (result.subscriptions === 0) {
      return json({ error: 'No device is subscribed yet. Turn on notifications on this device first.', ...result }, 400);
    }
    return json(result, result.delivered > 0 ? 200 : 502);
  } catch (err) {
    console.error('test notification failed', err);
    return json({ error: String(err?.message ?? err) }, 500);
  }
});
