// Web Push helpers shared by the reminder Edge Functions (Deno).
// VAPID keys come only from Edge Function secrets, never from the repository.
import webpush from 'npm:web-push@3.6.7';

let configured = false;

export function configureWebPush() {
  if (configured) return;
  const publicKey = Deno.env.get('VAPID_PUBLIC_KEY');
  const privateKey = Deno.env.get('VAPID_PRIVATE_KEY');
  const subject = Deno.env.get('VAPID_SUBJECT') ?? 'mailto:admin@example.com';
  if (!publicKey || !privateKey) {
    throw new Error('VAPID_PUBLIC_KEY and VAPID_PRIVATE_KEY Edge Function secrets are not set');
  }
  webpush.setVapidDetails(subject, publicKey, privateKey);
  configured = true;
}

/**
 * Sends one notification to every push subscription of a user.
 * Expired subscriptions (404/410) are deleted; other failures are counted.
 */
export async function sendToUser(admin, userId, message) {
  configureWebPush();
  const { data: subs, error } = await admin
    .from('push_subscriptions')
    .select('id, endpoint, p256dh, auth')
    .eq('user_id', userId);
  if (error) throw error;

  const result = { subscriptions: subs.length, delivered: 0, removed: 0, failed: 0, errors: [] };
  const payload = JSON.stringify(message);

  await Promise.all(subs.map(async (sub) => {
    try {
      await webpush.sendNotification(
        { endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } },
        payload,
        { TTL: 60 * 60 * 6, urgency: 'normal', topic: message.tag?.slice(0, 32) },
      );
      result.delivered += 1;
      await admin.from('push_subscriptions')
        .update({ last_success_at: new Date().toISOString(), failure_count: 0 })
        .eq('id', sub.id);
    } catch (err) {
      const status = err?.statusCode;
      if (status === 404 || status === 410) {
        result.removed += 1;
        await admin.from('push_subscriptions').delete().eq('id', sub.id);
      } else {
        result.failed += 1;
        result.errors.push(`${status ?? 'error'}: ${String(err?.body || err?.message || err).slice(0, 200)}`);
        const { data: row } = await admin.from('push_subscriptions').select('failure_count').eq('id', sub.id).maybeSingle();
        await admin.from('push_subscriptions')
          .update({ failure_count: (row?.failure_count ?? 0) + 1 })
          .eq('id', sub.id);
      }
    }
  }));

  return result;
}

export const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

export function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

export function safeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

export function greeting(time) {
  const hour = Number(String(time).slice(0, 2));
  if (hour < 12) return 'Good morning!';
  if (hour < 17) return 'Good afternoon!';
  return 'Good evening!';
}
