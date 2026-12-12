import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import type { AuthError, Session, User } from '@supabase/supabase-js';
import { supabase } from '@/integrations/supabase/client';
import type { Tables } from '@/integrations/supabase/types';
import { getAuthErrorMessage } from '@/lib/authErrors';
import { authCallbackUrl, normalizeEmail } from '@/lib/authHelpers';
import { normalizeRegistrationNumber } from '@/lib/registrationValidation';

export type StudentInfo = Tables<'registered_students'>;

export interface SignUpInput {
  email: string;
  password: string;
  registrationNumber: string;
  studentName: string;
  mobileNumber: string;
}

export interface SignUpResult {
  /** User-facing error message, or null on success. */
  error: string | null;
  /** True when Supabase requires the user to click the emailed link before signing in. */
  needsEmailConfirmation: boolean;
}

interface AuthContextType {
  user: User | null;
  session: Session | null;
  studentInfo: StudentInfo | null;
  isAdmin: boolean;
  /** True until the stored session (if any) has been restored on page load. */
  isLoading: boolean;
  /** True while the signed-in user's student record and roles are being fetched. */
  profileLoading: boolean;
  /** User-facing message when the student record or roles could not be loaded. */
  profileError: string | null;
  signIn: (email: string, password: string) => Promise<{ error: AuthError | null }>;
  signUp: (input: SignUpInput) => Promise<SignUpResult>;
  resendConfirmation: (email: string) => Promise<{ error: string | null }>;
  signOut: () => Promise<void>;
  refreshProfile: () => Promise<void>;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [studentInfo, setStudentInfo] = useState<StudentInfo | null>(null);
  const [isAdmin, setIsAdmin] = useState(false);
  // The user id whose student record/roles are currently loaded. While it differs
  // from the signed-in user, the profile counts as loading, so there is never a
  // render where a fresh session is paired with stale "not admin" data.
  const [profileLoadedFor, setProfileLoadedFor] = useState<string | null>(null);
  const [profileError, setProfileError] = useState<string | null>(null);

  const user = session?.user ?? null;
  const userId = user?.id ?? null;
  const profileLoading = userId !== null && profileLoadedFor !== userId;

  // Restore the persisted session and follow every later auth change (sign-in,
  // sign-out, token refresh, recovery). The callback must stay synchronous:
  // calling Supabase from inside it can deadlock the auth client.
  useEffect(() => {
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      setSession(nextSession);
      setIsLoading(false);
    });
    return () => subscription.unsubscribe();
  }, []);

  const loadProfile = useCallback(async (id: string) => {
    setProfileError(null);
    const [studentResult, roleResult] = await Promise.all([
      supabase.from('registered_students').select('*').eq('user_id', id).maybeSingle(),
      supabase.from('user_roles').select('role').eq('user_id', id),
    ]);

    if (studentResult.error || roleResult.error) {
      console.error('Failed to load student profile', studentResult.error ?? roleResult.error);
      setProfileError('We could not load your student record. Please refresh the page or try again later.');
    }
    setStudentInfo(studentResult.data ?? null);
    setIsAdmin((roleResult.data ?? []).some((row) => row.role === 'admin'));
    setProfileLoadedFor(id);
  }, []);

  useEffect(() => {
    if (!userId) {
      setStudentInfo(null);
      setIsAdmin(false);
      setProfileError(null);
      setProfileLoadedFor(null);
      return;
    }
    void loadProfile(userId);
  }, [userId, loadProfile]);

  const refreshProfile = useCallback(async () => {
    if (!userId) return;
    setProfileLoadedFor(null);
    await loadProfile(userId);
  }, [userId, loadProfile]);

  const signIn = useCallback(async (email: string, password: string) => {
    const { error } = await supabase.auth.signInWithPassword({
      email: normalizeEmail(email),
      password,
    });
    return { error };
  }, []);

  const signUp = useCallback(async (input: SignUpInput): Promise<SignUpResult> => {
    const registrationNumber = normalizeRegistrationNumber(input.registrationNumber);

    // Friendly early check. The database trigger still enforces uniqueness atomically.
    const { data: available, error: availabilityError } = await supabase.rpc(
      'is_registration_number_available',
      { _registration_number: registrationNumber },
    );
    if (!availabilityError && available === false) {
      return {
        error: 'This registration number is already registered. If it is yours, sign in or reset your password, or contact your batch administrator.',
        needsEmailConfirmation: false,
      };
    }

    // The student record and student role are created by a trusted database
    // trigger from this metadata, in the same transaction as the auth user.
    const { data, error } = await supabase.auth.signUp({
      email: normalizeEmail(input.email),
      password: input.password,
      options: {
        emailRedirectTo: authCallbackUrl(),
        data: {
          registration_number: registrationNumber,
          student_name: input.studentName.trim(),
          mobile_number: input.mobileNumber.trim(),
        },
      },
    });

    if (error) {
      return { error: getAuthErrorMessage(error, 'registration'), needsEmailConfirmation: false };
    }

    // With email confirmation enabled, Supabase hides whether an email is taken by
    // returning a user without identities instead of an error.
    if (data.user && (data.user.identities?.length ?? 0) === 0) {
      return {
        error: 'This email is already registered. Please sign in, or use "Forgot password" if you cannot remember it.',
        needsEmailConfirmation: false,
      };
    }

    return { error: null, needsEmailConfirmation: !data.session };
  }, []);

  const resendConfirmation = useCallback(async (email: string) => {
    const { error } = await supabase.auth.resend({
      type: 'signup',
      email: normalizeEmail(email),
      options: { emailRedirectTo: authCallbackUrl() },
    });
    return { error: error ? getAuthErrorMessage(error, 'resend') : null };
  }, []);

  const signOut = useCallback(async () => {
    const { error } = await supabase.auth.signOut();
    if (error) {
      // The server call failed (e.g. offline); still clear the local session so
      // the user is not left signed in on this device.
      await supabase.auth.signOut({ scope: 'local' });
      console.error('Sign-out request failed', error);
    }
    // Clear immediately so a navigation made right after sign-out never sees
    // the old session (the auth listener would otherwise update it a tick later).
    setSession(null);
  }, []);

  const value = useMemo<AuthContextType>(
    () => ({
      user,
      session,
      studentInfo,
      isAdmin,
      isLoading,
      profileLoading,
      profileError,
      signIn,
      signUp,
      resendConfirmation,
      signOut,
      refreshProfile,
    }),
    [user, session, studentInfo, isAdmin, isLoading, profileLoading, profileError, signIn, signUp, resendConfirmation, signOut, refreshProfile],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth() {
  const context = useContext(AuthContext);
  if (context === undefined) {
    throw new Error('useAuth must be used within an AuthProvider');
  }
  return context;
}
