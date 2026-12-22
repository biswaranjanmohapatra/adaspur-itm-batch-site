import { Link, Navigate } from 'react-router-dom';
import { AlertCircle, Loader2 } from 'lucide-react';
import { useAuth } from '@/contexts/AuthContext';
import { initialAuthRedirect } from '@/integrations/supabase/client';

/**
 * Landing page for email confirmation links. The Supabase client reads the
 * session from the URL on start-up; this page waits for that and then sends
 * the student on, or explains why the link did not work.
 */
export default function AuthCallback() {
  const { session, isLoading } = useAuth();

  if (initialAuthRedirect.type === 'recovery') {
    return <Navigate to="/reset-password" replace />;
  }

  if (isLoading) {
    return (
      <main className="flex min-h-screen items-center justify-center bg-[#0a0a12] p-4 text-gray-300">
        <p role="status" className="flex items-center gap-2 text-sm">
          <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" /> Confirming your email…
        </p>
      </main>
    );
  }

  if (session) {
    return <Navigate to="/dashboard" replace />;
  }

  const expired = initialAuthRedirect.errorCode === 'otp_expired';
  return (
    <main className="flex min-h-screen items-center justify-center bg-[#0a0a12] p-4 text-gray-200">
      <section className="w-full max-w-md rounded-xl border border-gray-700/60 bg-[#12121c] p-6 shadow-2xl sm:p-8">
        <div className="mb-6 flex h-11 w-11 items-center justify-center rounded-full bg-red-500/10 text-red-400">
          <AlertCircle aria-hidden="true" />
        </div>
        <h1 className="text-2xl font-semibold text-amber-400">We couldn't confirm your email</h1>
        <p role="alert" className="mt-3 text-sm leading-6 text-gray-400">
          {expired
            ? 'This confirmation link has expired or was already used.'
            : initialAuthRedirect.errorDescription ?? 'This link is invalid or incomplete.'}{' '}
          If your email is already confirmed, simply sign in. Otherwise, try to sign in and use “Resend confirmation email”.
        </p>
        <Link to="/login" className="mt-6 inline-block text-sm text-amber-400 hover:text-amber-300">Go to sign in</Link>
      </section>
    </main>
  );
}
