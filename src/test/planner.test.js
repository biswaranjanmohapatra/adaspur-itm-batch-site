import { describe, expect, it, vi } from 'vitest';

vi.mock('@/integrations/supabase/client', () => ({ supabase: {} }));
vi.mock('@/contexts/AuthContext', () => ({ useAuth: () => ({ user: null }) }));

const { addDays, formatTime, localDateKey, nextOccurrence, describeOccurrence } = await import('@/app/lib/dates');
const { isPlannerQuery, keys, summariseProgress, failed } = await import('@/app/lib/queries');

const ALL_DAYS = [0, 1, 2, 3, 4, 5, 6];

describe('planner dates (Asia/Kolkata)', () => {
  it('uses the IST calendar day, not UTC', () => {
    // 20:00 UTC on 19 Dec is 01:30 IST on 20 Dec.
    expect(localDateKey(new Date('2026-12-19T20:00:00Z'))).toBe('2026-12-20');
    expect(localDateKey(new Date('2026-12-19T18:00:00Z'))).toBe('2026-12-19');
  });

  it('formats reminder times', () => {
    expect(formatTime('08:00:00')).toBe('8:00 AM');
    expect(formatTime('19:00')).toBe('7:00 PM');
    expect(formatTime('00:15')).toBe('12:15 AM');
    expect(formatTime('12:00')).toBe('12:00 PM');
  });

  it('adds days across month and year boundaries', () => {
    expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
    expect(addDays('2026-03-01', -1)).toBe('2026-02-28');
  });

  it('finds the next reminder later today or tomorrow', () => {
    const morning = new Date('2026-12-19T01:00:00Z'); // 06:30 IST, Saturday
    expect(nextOccurrence('08:00:00', ALL_DAYS, 'Asia/Kolkata', morning)).toMatchObject({ dateKey: '2026-12-19', isToday: true });
    const evening = new Date('2026-12-19T15:00:00Z'); // 20:30 IST
    expect(nextOccurrence('19:00:00', ALL_DAYS, 'Asia/Kolkata', evening)).toMatchObject({ dateKey: '2026-12-20', isTomorrow: true });
  });

  it('skips weekdays that are switched off', () => {
    const satEvening = new Date('2026-12-19T15:00:00Z'); // Saturday 20:30 IST
    // Weekdays only: next is Monday 21 Dec.
    expect(nextOccurrence('08:00', [1, 2, 3, 4, 5], 'Asia/Kolkata', satEvening).dateKey).toBe('2026-12-21');
    expect(nextOccurrence('08:00', [], 'Asia/Kolkata', satEvening)).toBeNull();
    expect(describeOccurrence(null)).toBe('Off');
  });
});

describe('planner cache rules', () => {
  it('persists only planner queries for offline use', () => {
    expect(isPlannerQuery(keys.problems)).toBe(true);
    expect(isPlannerQuery(keys.prompts)).toBe(true);
    expect(isPlannerQuery(keys.todayDsa('user-1'))).toBe(true);
    expect(isPlannerQuery(keys.prefs('user-1'))).toBe(true);
    expect(isPlannerQuery(['admin-students'])).toBe(false);
    expect(isPlannerQuery(['user-1', 'something-else'])).toBe(false);
  });

  it('summarises progress', () => {
    const s = summariseProgress([
      { problem_id: 1, status: 'solved' },
      { problem_id: 2, status: 'attempted' },
      { problem_id: 3, status: 'pending' },
    ]);
    expect(s.solved).toBe(1);
    expect(s.attempted).toBe(1);
    expect(s.byProblem.get(2).status).toBe('attempted');
  });

  it('shows cached data instead of an error after a failed refetch', () => {
    expect(failed({ isError: true, data: undefined })).toBe(true);
    expect(failed({ isError: true, data: [] })).toBe(false);
    expect(failed({ isError: true, data: null })).toBe(false);
  });
});
