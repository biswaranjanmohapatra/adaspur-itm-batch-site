import { FormEvent, useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { ArrowLeft, Eye, EyeOff, KeyRound, Loader2 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { initialAuthRedirect, supabase } from '@/integrations/supabase/client';
import { useAuth } from '@/contexts/AuthContext';
import { getAuthErrorMessage } from '@/lib/authErrors';
import { MIN_PASSWORD_LENGTH, validateNewPassword } from '@/lib/passwordPolicy';

/**
 * Public page reached from the password-reset email. A password can only be
 * changed here from a validated Supabase recovery session, never from a normal
 * signed-in session.
 */
export default function ResetPassword() {
  const navigate = useNavigate();
  const { session, isLoading, signOut } = useAuth();
  const [recoveryEvent, setRecoveryEvent] = useState(false);
  const [password, setPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    const { data: { subscription } } = supabase.auth.onAuthStateChange((event) => {
      if (event === 'PASSWORD_RECOVERY') setRecoveryEvent(true);
    });
    return () => subscription.unsubscribe();
  }, []);

  const openedFromRecoveryLink = initialAuthRedirect.type === 'recovery' || recoveryEvent;
  const linkError = initialAuthRedirect.errorDescription;
  const recoveryReady = !isLoading && !!session && openedFromRecoveryLink;

  const handleSubmit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    setError('');
    const validationError = validateNewPassword(password, confirmPassword);
    if (validationError) {
      setError(validationError);
      return;
    }

    setLoading(true);
    try {
      const { error: updateError } = await supabase.auth.updateUser({ password });
      if (updateError) {
        setError(getAuthErrorMessage(updateError, 'password update'));
        return;
      }
      await signOut();
      navigate('/login', { replace: true, state: { message: 'Password updated. Sign in with your new password.' } });
    } catch (caught) {
      setError(getAuthErrorMessage(caught, 'password update'));
    } finally {
      setLoading(false);
    }
  };

  const inputClass = 'border-gray-700 bg-[#1a1a28] pr-10 text-gray-100';

  return (
    <main className="flex min-h-screen items-center justify-center bg-[#0a0a12] p-4 text-gray-200">
      <section className="w-full max-w-md rounded-xl border border-gray-700/60 bg-[#12121c] p-6 shadow-2xl sm:p-8">
        <div className="mb-6 flex h-11 w-11 items-center justify-center rounded-full bg-amber-500/10 text-amber-400"><KeyRound aria-hidden="true" /></div>
        <h1 className="text-2xl font-semibold text-amber-400">Choose a new password</h1>
        {isLoading ? (
          <p role="status" className="mt-4 flex items-center gap-2 text-sm text-gray-400">
            <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" /> Checking your reset link…
          </p>
        ) : !recoveryReady ? (
          <div className="mt-4 space-y-5">
            <p role="alert" className="text-sm leading-6 text-gray-400">
              {linkError
                ? 'This password reset link is invalid or has expired. Reset links can only be used once.'
                : 'This page needs a valid password reset link from your email.'}
            </p>
            <Link to="/forgot-password" className="text-sm text-amber-400 hover:text-amber-300">Request a new link</Link>
          </div>
        ) : (
          <form onSubmit={handleSubmit} className="mt-6 space-y-4" noValidate>
            {error && <p role="alert" className="rounded-md border border-red-500/30 bg-red-500/10 p-3 text-sm text-red-300">{error}</p>}
            <div className="space-y-2">
              <Label htmlFor="new-password" className="text-gray-300">New password</Label>
              <div className="relative">
                <Input id="new-password" type={showPassword ? 'text' : 'password'} autoComplete="new-password" required minLength={MIN_PASSWORD_LENGTH} placeholder={`At least ${MIN_PASSWORD_LENGTH} characters, letters and numbers`} value={password} onChange={(event) => setPassword(event.target.value)} className={inputClass} />
                <button type="button" onClick={() => setShowPassword(!showPassword)} aria-label={showPassword ? 'Hide password' : 'Show password'} className="absolute right-3 top-1/2 -translate-y-1/2 text-gray-500 transition-colors hover:text-gray-300">
                  {showPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                </button>
              </div>
            </div>
            <div className="space-y-2">
              <Label htmlFor="confirm-new-password" className="text-gray-300">Confirm new password</Label>
              <Input id="confirm-new-password" type={showPassword ? 'text' : 'password'} autoComplete="new-password" required minLength={MIN_PASSWORD_LENGTH} value={confirmPassword} onChange={(event) => setConfirmPassword(event.target.value)} className={inputClass} />
            </div>
            <Button type="submit" disabled={loading} className="w-full bg-amber-500 text-gray-950 hover:bg-amber-400">
              {loading ? <><Loader2 className="mr-2 h-4 w-4 animate-spin" aria-hidden="true" />Updating…</> : 'Update password'}
            </Button>
          </form>
        )}
        <Link to="/login" className="mt-6 inline-flex items-center gap-2 text-sm text-gray-400 transition-colors hover:text-amber-400">
          <ArrowLeft aria-hidden="true" className="h-4 w-4" /> Back to sign in
        </Link>
      </section>
    </main>
  );
}
