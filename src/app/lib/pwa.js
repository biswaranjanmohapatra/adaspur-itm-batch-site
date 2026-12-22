import { useEffect, useState } from 'react';

// Chrome/Edge/Android fire `beforeinstallprompt` once, possibly before React
// mounts, so it is captured as soon as this module loads (imported from main).
let deferredPrompt = null;
let installed = false;
const listeners = new Set();
const notify = () => listeners.forEach((fn) => fn());

if (typeof window !== 'undefined') {
  window.addEventListener('beforeinstallprompt', (event) => {
    event.preventDefault();
    deferredPrompt = event;
    notify();
  });
  window.addEventListener('appinstalled', () => {
    deferredPrompt = null;
    installed = true;
    notify();
  });
}

export function isStandalone() {
  if (typeof window === 'undefined') return false;
  return (
    window.matchMedia?.('(display-mode: standalone)').matches ||
    window.matchMedia?.('(display-mode: window-controls-overlay)').matches ||
    window.navigator.standalone === true
  );
}

export function isIOS() {
  if (typeof navigator === 'undefined') return false;
  return /iphone|ipad|ipod/i.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
}

/**
 * { canInstall, isInstalled, needsManualInstall, install }
 * needsManualInstall: iOS Safari has no install prompt; users add the app via
 * Share -> Add to Home Screen.
 */
export function useInstallPrompt() {
  const [, force] = useState(0);
  useEffect(() => {
    const fn = () => force((n) => n + 1);
    listeners.add(fn);
    const mql = window.matchMedia?.('(display-mode: standalone)');
    mql?.addEventListener?.('change', fn);
    return () => {
      listeners.delete(fn);
      mql?.removeEventListener?.('change', fn);
    };
  }, []);

  const isInstalled = installed || isStandalone();
  return {
    canInstall: Boolean(deferredPrompt) && !isInstalled,
    isInstalled,
    needsManualInstall: !isInstalled && !deferredPrompt && isIOS(),
    async install() {
      if (!deferredPrompt) return 'unavailable';
      const prompt = deferredPrompt;
      deferredPrompt = null;
      await prompt.prompt();
      const choice = await prompt.userChoice;
      notify();
      return choice?.outcome ?? 'dismissed';
    },
  };
}

export function useOnlineStatus() {
  const [online, setOnline] = useState(() => (typeof navigator === 'undefined' ? true : navigator.onLine));
  useEffect(() => {
    const on = () => setOnline(true);
    const off = () => setOnline(false);
    window.addEventListener('online', on);
    window.addEventListener('offline', off);
    return () => {
      window.removeEventListener('online', on);
      window.removeEventListener('offline', off);
    };
  }, []);
  return online;
}
