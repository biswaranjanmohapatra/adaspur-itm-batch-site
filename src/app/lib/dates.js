// Date helpers. Every "day" in the planner is a calendar day in the user's
// reminder time zone (Asia/Kolkata by default), matching the database.

export const DEFAULT_TIMEZONE = 'Asia/Kolkata';
export const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/** Wall-clock parts of `date` in `timeZone`. */
export function zonedParts(date = new Date(), timeZone = DEFAULT_TIMEZONE) {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    weekday: 'short',
    hourCycle: 'h23',
  }).formatToParts(date);
  const get = (type) => parts.find((p) => p.type === type)?.value;
  return {
    year: Number(get('year')),
    month: Number(get('month')),
    day: Number(get('day')),
    hour: Number(get('hour')),
    minute: Number(get('minute')),
    weekday: WEEKDAYS.indexOf(get('weekday')),
  };
}

/** 'YYYY-MM-DD' for today in `timeZone`. */
export function localDateKey(date = new Date(), timeZone = DEFAULT_TIMEZONE) {
  const p = zonedParts(date, timeZone);
  return `${p.year}-${String(p.month).padStart(2, '0')}-${String(p.day).padStart(2, '0')}`;
}

/** Adds days to a 'YYYY-MM-DD' key. */
export function addDays(dateKey, days) {
  const d = new Date(`${dateKey}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

export function weekdayOf(dateKey) {
  return new Date(`${dateKey}T00:00:00Z`).getUTCDay();
}

/** "08:00:00" | "08:00" -> "8:00 AM" */
export function formatTime(time) {
  if (!time) return '';
  const [h, m] = time.split(':').map(Number);
  const suffix = h >= 12 ? 'PM' : 'AM';
  const hour = h % 12 === 0 ? 12 : h % 12;
  return `${hour}:${String(m).padStart(2, '0')} ${suffix}`;
}

/** "2026-12-19" -> "Sat, 19 Dec" */
export function formatDateKey(dateKey, opts = { weekday: 'short', day: 'numeric', month: 'short' }) {
  if (!dateKey) return '';
  return new Date(`${dateKey}T00:00:00Z`).toLocaleDateString('en-IN', { ...opts, timeZone: 'UTC' });
}

export function formatTimestamp(ts, timeZone = DEFAULT_TIMEZONE) {
  if (!ts) return '';
  return new Date(ts).toLocaleString('en-IN', {
    timeZone,
    day: 'numeric',
    month: 'short',
    hour: 'numeric',
    minute: '2-digit',
  });
}

/**
 * Next time a daily reminder fires: { dateKey, time, isToday, isTomorrow } or
 * null when no weekday is selected. Mirrors the server's due_reminders(): a
 * reminder counts as already handled today once its time has passed.
 */
export function nextOccurrence(time, days, timeZone = DEFAULT_TIMEZONE, now = new Date()) {
  if (!time || !days || days.length === 0) return null;
  const [h, m] = time.split(':').map(Number);
  const p = zonedParts(now, timeZone);
  const todayKey = localDateKey(now, timeZone);
  const minutesNow = p.hour * 60 + p.minute;
  for (let offset = 0; offset < 8; offset += 1) {
    const key = addDays(todayKey, offset);
    if (!days.includes(weekdayOf(key))) continue;
    if (offset === 0 && h * 60 + m <= minutesNow) continue;
    return { dateKey: key, time, isToday: offset === 0, isTomorrow: offset === 1 };
  }
  return null;
}

export function describeOccurrence(occ) {
  if (!occ) return 'Off';
  const when = occ.isToday ? 'Today' : occ.isTomorrow ? 'Tomorrow' : formatDateKey(occ.dateKey);
  return `${when}, ${formatTime(occ.time)}`;
}
