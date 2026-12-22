export type AuthOperation = 'login' | 'registration' | 'password reset' | 'password update' | 'resend';

type ErrorDetails = {
  message?: unknown;
  status?: unknown;
  code?: unknown;
  name?: unknown;
};

function getErrorDetails(error: unknown): ErrorDetails {
  if (typeof error === 'object' && error !== null) {
    return error as ErrorDetails;
  }
  return { message: error };
}

/**
 * Turns a Supabase Auth / PostgREST error into a message that is safe and useful
 * to show to a student. Unknown errors are logged so they are never silently hidden.
 */
export function getAuthErrorMessage(error: unknown, operation: AuthOperation): string {
  const details = getErrorDetails(error);
  const message = typeof details.message === 'string' ? details.message : '';
  const normalized = message.toLowerCase();
  const code = typeof details.code === 'string' ? details.code : '';
  const status = typeof details.status === 'number' ? details.status : 0;

  // Network / connectivity problems.
  if (
    details.name === 'AuthRetryableFetchError' ||
    /failed to fetch|networkerror|network request failed|load failed|timeout|internet connection/.test(normalized)
  ) {
    return 'Connection problem. Check your internet connection and try again.';
  }

  if (code === 'over_email_send_rate_limit' || code === 'over_request_rate_limit' || status === 429 || /rate limit|too many requests|security purposes/.test(normalized)) {
    return 'Too many attempts. Please wait a minute and try again.';
  }

  // Supabase's built-in email sender only delivers to the project team's own
  // addresses until a custom SMTP server is configured; other failures to send
  // the confirmation or reset email surface the same way.
  if (
    code === 'email_address_not_authorized' ||
    /email address not authorized|error sending (confirmation|recovery|magic link|invite)? ?e?mail/.test(normalized)
  ) {
    return 'We could not send the email right now. Please try again later or contact your batch administrator.';
  }

  if (code === 'invalid_credentials' || /invalid login credentials|invalid credentials/.test(normalized)) {
    return 'Email or password is incorrect.';
  }

  if (code === 'email_not_confirmed' || /email not confirmed/.test(normalized)) {
    return 'Please confirm your email using the link we sent before signing in.';
  }

  if (code === 'user_already_exists' || code === 'email_exists' || /already registered|user already exists/.test(normalized)) {
    return 'This email is already registered. Please sign in instead.';
  }

  if (code === 'weak_password' || /password should be|password is too weak|weak password/.test(normalized)) {
    return message || 'Password is too weak. Use at least 8 characters with letters and numbers.';
  }

  if (code === 'same_password' || /should be different from the old password/.test(normalized)) {
    return 'Your new password must be different from your current password.';
  }

  if (code === 'email_address_invalid' || /email address .* is invalid|unable to validate email address/.test(normalized)) {
    return 'Please enter a valid email address.';
  }

  if (code === 'signup_disabled' || /signups not allowed/.test(normalized)) {
    return 'New registrations are currently disabled. Please contact your batch administrator.';
  }

  if (code === 'session_not_found' || code === 'session_expired' || /auth session missing|session.*expired/.test(normalized)) {
    return 'Your reset link has expired or was already used. Please request a new one.';
  }

  if (code === '23505' || /registered_students_registration_number_key|duplicate key/.test(normalized)) {
    return 'This registration number is already registered. Please contact your batch administrator.';
  }

  // Supabase Auth returns this generic message whenever the signup database
  // trigger rejects the student details (duplicate registration number, invalid
  // registration number or mobile number).
  if ((code === 'unexpected_failure' && operation === 'registration') || /database error saving new user/.test(normalized)) {
    return 'We could not create your student record. Check that your registration number is correct and not already registered, and that your mobile number is valid.';
  }

  console.error(`Unexpected Supabase error during ${operation}`, error);

  if (status >= 500) {
    return 'The authentication service is temporarily unavailable. Please try again shortly.';
  }

  switch (operation) {
    case 'login':
      return 'We could not sign you in. Check your details and try again.';
    case 'registration':
      return 'We could not complete registration. Check your details and try again.';
    case 'password update':
      return 'We could not update your password. Please request a new reset link and try again.';
    case 'resend':
      return 'We could not resend the confirmation email. Please try again shortly.';
    default:
      return 'We could not send the reset email. Please try again.';
  }
}
