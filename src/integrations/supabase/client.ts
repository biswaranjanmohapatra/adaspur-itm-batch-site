import { createClient } from '@supabase/supabase-js';
import type { Database } from './types';

/**
 * The one and only Supabase client for the browser.
 *
 * Import it everywhere as:
 *   import { supabase } from '@/integrations/supabase/client';
 *
 * Configuration comes exclusively from environment variables (see .env.example).
 * Only the public anon key may be used here; the service-role key must never
 * reach frontend code.
 */
const SUPABASE_URL = import.meta.env.VITE_SUPABASE_URL?.trim() ?? '';
const SUPABASE_ANON_KEY = import.meta.env.VITE_SUPABASE_ANON_KEY?.trim() ?? '';

function describeConfigProblem(): string | null {
  const missing = [
    !SUPABASE_URL && 'VITE_SUPABASE_URL',
    !SUPABASE_ANON_KEY && 'VITE_SUPABASE_ANON_KEY',
  ].filter(Boolean);
  if (missing.length > 0) {
    return `Missing environment variable${missing.length > 1 ? 's' : ''}: ${missing.join(', ')}. Copy .env.example to .env and fill in your Supabase project's URL and anon key.`;
  }
  try {
    const parsed = new URL(SUPABASE_URL);
    if (parsed.protocol !== 'https:' && parsed.hostname !== 'localhost' && parsed.hostname !== '127.0.0.1') {
      return 'VITE_SUPABASE_URL must be an https:// URL.';
    }
  } catch {
    return 'VITE_SUPABASE_URL is not a valid URL.';
  }
  return null;
}

export interface AuthRedirectInfo {
  /** 'signup', 'recovery', 'magiclink', 'email_change', ... when the page was opened from an auth email link. */
  type: string | null;
  /** Human-readable error when the link was invalid or expired. */
  errorDescription: string | null;
  errorCode: string | null;
}

/**
 * Supabase consumes and then removes the tokens in the URL while it starts up,
 * so record what kind of email link (if any) opened this page before that happens.
 */
function readAuthRedirect(): AuthRedirectInfo {
  if (typeof window === 'undefined') return { type: null, errorDescription: null, errorCode: null };
  const hash = new URLSearchParams(window.location.hash.replace(/^#/, ''));
  const query = new URLSearchParams(window.location.search);
  const get = (key: string) => hash.get(key) ?? query.get(key);
  return {
    type: get('type'),
    errorDescription: get('error_description'),
    errorCode: get('error_code') ?? get('error'),
  };
}

export const initialAuthRedirect = readAuthRedirect();

/** Non-null when the app cannot talk to Supabase because configuration is missing or invalid. */
export const supabaseConfigError = describeConfigProblem();

export const supabase = createClient<Database>(
  // Placeholders keep module loading from throwing; the app renders a
  // configuration error screen instead of calling Supabase when misconfigured.
  supabaseConfigError ? 'http://localhost:54321' : SUPABASE_URL,
  supabaseConfigError ? 'missing-anon-key' : SUPABASE_ANON_KEY,
  {
    auth: {
      storage: typeof window !== 'undefined' ? window.localStorage : undefined,
      persistSession: true,
      autoRefreshToken: true,
      // Picks up the session from email-confirmation and password-recovery links.
      detectSessionInUrl: true,
      // Implicit flow lets confirmation/recovery links work even when they are
      // opened in a different browser or device from the one that requested them.
      flowType: 'implicit',
    },
  },
);
