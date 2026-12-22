import { describe, expect, it, vi } from 'vitest';
import { getAuthErrorMessage } from '@/lib/authErrors';
import { validateNewPassword } from '@/lib/passwordPolicy';

describe('getAuthErrorMessage', () => {
  it('maps invalid credentials', () => {
    expect(getAuthErrorMessage({ code: 'invalid_credentials', message: 'Invalid login credentials', status: 400 }, 'login'))
      .toBe('Email or password is incorrect.');
  });

  it('maps unconfirmed email', () => {
    expect(getAuthErrorMessage({ code: 'email_not_confirmed', message: 'Email not confirmed', status: 400 }, 'login'))
      .toMatch(/confirm your email/);
  });

  it('explains signup trigger rejections instead of claiming an outage', () => {
    const message = getAuthErrorMessage({ code: 'unexpected_failure', message: 'Database error saving new user', status: 500 }, 'registration');
    expect(message).toMatch(/registration number/);
    expect(message).not.toMatch(/temporarily unavailable/);
  });

  it('maps existing users', () => {
    expect(getAuthErrorMessage({ code: 'user_already_exists', status: 422 }, 'registration')).toMatch(/already registered/);
  });

  it('maps network failures', () => {
    expect(getAuthErrorMessage({ name: 'AuthRetryableFetchError', message: 'Failed to fetch' }, 'login')).toMatch(/Connection problem/);
  });

  it('maps rate limits', () => {
    expect(getAuthErrorMessage({ status: 429, message: 'For security purposes, you can only request this after 30 seconds.' }, 'password reset'))
      .toMatch(/Too many attempts/);
  });

  it('logs unknown errors rather than hiding them', () => {
    const spy = vi.spyOn(console, 'error').mockImplementation(() => {});
    expect(getAuthErrorMessage({ message: 'something odd', status: 400 }, 'login')).toMatch(/could not sign you in/);
    expect(spy).toHaveBeenCalled();
    spy.mockRestore();
  });
});

describe('validateNewPassword', () => {
  it('requires 8+ characters with letters and digits, matching confirmation', () => {
    expect(validateNewPassword('short1', 'short1')).toMatch(/at least 8/);
    expect(validateNewPassword('lettersonly', 'lettersonly')).toMatch(/letter and one number/);
    expect(validateNewPassword('12345678', '12345678')).toMatch(/letter and one number/);
    expect(validateNewPassword('Passw0rd123', 'Passw0rd124')).toMatch(/do not match/);
    expect(validateNewPassword('Passw0rd123', 'Passw0rd123')).toBeNull();
  });
  it('explains when Supabase cannot send the confirmation email', () => {
    const expected = /could not send the email/;
    expect(getAuthErrorMessage({ code: 'email_address_not_authorized', status: 400, message: 'Email address not authorized' }, 'registration')).toMatch(expected);
    expect(getAuthErrorMessage({ status: 500, message: 'Error sending confirmation email' }, 'registration')).toMatch(expected);
    expect(getAuthErrorMessage({ status: 500, message: 'Error sending recovery email' }, 'password reset')).toMatch(expected);
  });
});
