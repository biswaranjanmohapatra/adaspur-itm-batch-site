import { useCallback, useEffect, useState } from 'react';

// Dark / light mode for the planner. The public batch site keeps its own
// (light) look, so the `dark` class is only applied while the planner is open.
const STORAGE_KEY = 'itm-daily-theme';
const listeners = new Set();

export function getThemePreference() {
  try {
    const value = localStorage.getItem(STORAGE_KEY);
    return value === 'light' || value === 'dark' ? value : 'system';
  } catch {
    return 'system';
  }
}

function systemPrefersDark() {
  return typeof window !== 'undefined' && window.matchMedia?.('(prefers-color-scheme: dark)').matches;
}

export function resolveTheme(pref) {
  if (pref === 'system') return systemPrefersDark() ? 'dark' : 'light';
  return pref;
}

export function setThemePreference(pref) {
  try {
    if (pref === 'system') localStorage.removeItem(STORAGE_KEY);
    else localStorage.setItem(STORAGE_KEY, pref);
  } catch {
    /* storage unavailable: keep the choice for this visit only */
  }
  listeners.forEach((fn) => fn(pref));
}

export function useTheme() {
  const [preference, setPreference] = useState(getThemePreference);
  const [resolved, setResolved] = useState(() => resolveTheme(getThemePreference()));

  useEffect(() => {
    const onChange = (pref) => {
      setPreference(pref);
      setResolved(resolveTheme(pref));
    };
    listeners.add(onChange);
    const mql = window.matchMedia?.('(prefers-color-scheme: dark)');
    const onSystem = () => setResolved(resolveTheme(getThemePreference()));
    mql?.addEventListener?.('change', onSystem);
    return () => {
      listeners.delete(onChange);
      mql?.removeEventListener?.('change', onSystem);
    };
  }, []);

  const setTheme = useCallback((pref) => setThemePreference(pref), []);
  const toggle = useCallback(() => setThemePreference(resolved === 'dark' ? 'light' : 'dark'), [resolved]);

  return { preference, resolved, setTheme, toggle };
}

/** Applies the theme to <html> while mounted (used by the planner layout). */
export function useApplyTheme(resolved) {
  useEffect(() => {
    const root = document.documentElement;
    root.classList.toggle('dark', resolved === 'dark');
    const meta = document.querySelector('meta[name="theme-color"]');
    const previous = meta?.getAttribute('content');
    meta?.setAttribute('content', resolved === 'dark' ? '#111827' : '#0f2a4f');
    return () => {
      root.classList.remove('dark');
      if (meta && previous) meta.setAttribute('content', previous);
    };
  }, [resolved]);
}
