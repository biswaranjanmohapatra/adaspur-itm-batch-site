import { useEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import { useRegisterSW } from 'virtual:pwa-register/react';
import { RefreshCw, X } from 'lucide-react';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { syncPushSubscription } from '../lib/push';

const UPDATE_CHECK_MS = 60 * 60 * 1000;

/**
 * Registers the service worker, offers updates ("A new version is ready")
 * instead of swapping code under the user, and routes notification clicks
 * that land in an already-open window.
 */
export default function UpdatePrompt() {
  const navigate = useNavigate();
  const {
    needRefresh: [needRefresh, setNeedRefresh],
    offlineReady: [offlineReady, setOfflineReady],
    updateServiceWorker,
  } = useRegisterSW({
    onRegisteredSW(swUrl, registration) {
      if (!registration) return;
      setInterval(async () => {
        if (registration.installing || !navigator.onLine) return;
        try {
          const resp = await fetch(swUrl, { cache: 'no-store', headers: { 'cache-control': 'no-cache' } });
          if (resp.status === 200) await registration.update();
        } catch {
          /* offline: try again next hour */
        }
      }, UPDATE_CHECK_MS);
    },
    onRegisterError(error) {
      console.warn('[pwa] service worker registration failed', error);
    },
  });

  useEffect(() => {
    if (offlineReady) {
      toast.success('App ready to work offline');
      setOfflineReady(false);
    }
  }, [offlineReady, setOfflineReady]);

  useEffect(() => {
    if (!('serviceWorker' in navigator)) return undefined;
    const onMessage = (event) => {
      const data = event.data || {};
      if (data.type === 'NAVIGATE' && data.url) {
        const url = new URL(data.url, window.location.origin);
        if (url.origin === window.location.origin) navigate(url.pathname + url.search + url.hash);
      } else if (data.type === 'PUSH_SUBSCRIPTION_CHANGED') {
        syncPushSubscription().catch(() => {});
      }
    };
    navigator.serviceWorker.addEventListener('message', onMessage);
    return () => navigator.serviceWorker.removeEventListener('message', onMessage);
  }, [navigate]);

  if (!needRefresh) return null;

  return (
    <div
      role="status"
      className="fixed inset-x-3 bottom-20 z-[100] mx-auto flex max-w-md items-center gap-3 rounded-xl border bg-card p-3 text-card-foreground shadow-lg md:bottom-6"
    >
      <RefreshCw className="h-5 w-5 shrink-0 text-primary" aria-hidden />
      <p className="flex-1 text-sm">A new version of the app is ready.</p>
      <Button size="sm" onClick={() => updateServiceWorker(true)}>Update</Button>
      <Button size="icon" variant="ghost" aria-label="Later" onClick={() => setNeedRefresh(false)}>
        <X className="h-4 w-4" />
      </Button>
    </div>
  );
}
