import { supabase } from '@/integrations/supabase/client';
import { isIOS, isStandalone } from './pwa';

// Web Push: the browser subscribes with the server's public VAPID key, the
// subscription is stored in Supabase, and the scheduled Edge Function
// (send-daily-reminders) delivers reminders even when the app is closed.
const VAPID_PUBLIC_KEY = (import.meta.env.VITE_VAPID_PUBLIC_KEY || '').trim();

export function pushConfigured() {
  return VAPID_PUBLIC_KEY.length > 0;
}

export function pushSupported() {
  return (
    typeof window !== 'undefined' &&
    'serviceWorker' in navigator &&
    'PushManager' in window &&
    'Notification' in window
  );
}

/** Why push cannot be used here, or null when it can. */
export function pushUnavailableReason() {
  if (!pushConfigured()) {
    return 'Push reminders are not configured on this site yet (missing VITE_VAPID_PUBLIC_KEY). See docs/NOTIFICATIONS.md.';
  }
  if (isIOS() && !isStandalone()) {
    return 'On iPhone and iPad, install the app first (Share → Add to Home Screen), then open it from the Home Screen to turn on reminders.';
  }
  if (!pushSupported()) {
    return 'This browser does not support push notifications. Try Chrome, Edge, Firefox or Samsung Internet.';
  }
  return null;
}

export function notificationPermission() {
  return typeof Notification === 'undefined' ? 'unsupported' : Notification.permission;
}

function urlBase64ToUint8Array(base64) {
  const padding = '='.repeat((4 - (base64.length % 4)) % 4);
  const raw = atob((base64 + padding).replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from(raw, (c) => c.charCodeAt(0));
}

function withTimeout(promise, ms, message) {
  let timer;
  return Promise.race([
    promise,
    new Promise((_, reject) => { timer = setTimeout(() => reject(new Error(message)), ms); }),
  ]).finally(() => clearTimeout(timer));
}

async function serviceWorkerRegistration() {
  // In development the service worker is disabled; push needs a production build.
  const reg = await Promise.race([
    navigator.serviceWorker.ready,
    new Promise((_, reject) => setTimeout(() => reject(new Error(
      'The app’s service worker is not running. Reload the page and try again.',
    )), 10000)),
  ]);
  return reg;
}

function keyMatches(subscription) {
  const current = subscription.options?.applicationServerKey;
  if (!current) return true;
  const expected = urlBase64ToUint8Array(VAPID_PUBLIC_KEY);
  const actual = new Uint8Array(current);
  return actual.length === expected.length && actual.every((b, i) => b === expected[i]);
}

async function saveSubscription(subscription) {
  const json = subscription.toJSON();
  const { error } = await supabase.rpc('register_push_subscription', {
    p_endpoint: json.endpoint,
    p_p256dh: json.keys?.p256dh,
    p_auth: json.keys?.auth,
    p_user_agent: navigator.userAgent.slice(0, 300),
  });
  if (error) throw new Error(`Could not save this device for reminders: ${error.message}`);
}

/**
 * Asks for notification permission (must be called from a click), subscribes
 * this device and stores the subscription. Returns the permission state.
 */
export async function enablePushOnThisDevice() {
  const reason = pushUnavailableReason();
  if (reason) throw new Error(reason);

  let permission = Notification.permission;
  if (permission === 'default') {
    permission = await Notification.requestPermission();
  }
  if (permission !== 'granted') {
    return permission;
  }

  const reg = await serviceWorkerRegistration();
  let subscription = await reg.pushManager.getSubscription();
  if (subscription && !keyMatches(subscription)) {
    await subscription.unsubscribe();
    subscription = null;
  }
  if (!subscription) {
    // If the browser's push service is unreachable (offline, firewall), Chrome
    // keeps retrying without settling; give up with a clear message instead.
    subscription = await withTimeout(
      reg.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: urlBase64ToUint8Array(VAPID_PUBLIC_KEY),
      }),
      30000,
      'Could not reach your browser’s push service. Check your internet connection (or network firewall) and try again.',
    );
  }
  await saveSubscription(subscription);
  return 'granted';
}

/** Unsubscribes this device and removes it from the database. */
export async function disablePushOnThisDevice() {
  if (!pushSupported()) return;
  const reg = await navigator.serviceWorker.getRegistration();
  const subscription = await reg?.pushManager.getSubscription();
  if (!subscription) return;
  const endpoint = subscription.endpoint;
  await subscription.unsubscribe().catch(() => {});
  await supabase.from('push_subscriptions').delete().eq('endpoint', endpoint);
}

/** Is this device currently subscribed? */
export async function hasDeviceSubscription() {
  if (!pushSupported()) return false;
  const reg = await navigator.serviceWorker.getRegistration();
  return Boolean(await reg?.pushManager.getSubscription());
}

/**
 * Re-registers an existing subscription (it may have been rotated by the
 * browser, or created while signed in as someone else). Safe to call on load.
 */
export async function syncPushSubscription() {
  if (!pushConfigured() || !pushSupported() || Notification.permission !== 'granted') return false;
  const reg = await navigator.serviceWorker.getRegistration();
  const subscription = await reg?.pushManager.getSubscription();
  if (!subscription) return false;
  if (!keyMatches(subscription)) {
    await subscription.unsubscribe().catch(() => {});
    return false;
  }
  await saveSubscription(subscription);
  return true;
}

/** Sends a real push to every device of the signed-in user. */
export async function sendTestNotification() {
  const { data, error } = await supabase.functions.invoke('send-test-notification', { body: {} });
  if (error) {
    let message = error.message;
    try {
      const body = await error.context?.json?.();
      if (body?.error) message = body.error;
    } catch {
      /* keep the generic message */
    }
    throw new Error(message);
  }
  return data;
}
