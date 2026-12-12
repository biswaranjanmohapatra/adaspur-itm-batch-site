/** Where Supabase sends users after they click an email confirmation link. */
export function authCallbackUrl() {
  return `${window.location.origin}/auth/callback`;
}

export function normalizeEmail(email: string) {
  return email.trim().toLowerCase();
}
