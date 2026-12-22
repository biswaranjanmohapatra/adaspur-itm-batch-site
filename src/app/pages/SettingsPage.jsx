import { useCallback, useEffect, useState } from 'react';
import {
  Bell, BellRing, Code2, Laptop, Moon, Palette, Send, Smartphone, Sparkles, Sun, Target,
} from 'lucide-react';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Switch } from '@/components/ui/switch';
import { Label } from '@/components/ui/label';
import { cn } from '@/lib/utils';
import InstallAppButton from '../components/InstallAppButton';
import { ErrorState, Loading, PageHeader, Panel } from '../components/common';
import { DEFAULT_TIMEZONE, WEEKDAYS, describeOccurrence, formatDateKey, formatTime, nextOccurrence } from '../lib/dates';
import {
  disablePushOnThisDevice, enablePushOnThisDevice, hasDeviceSubscription, notificationPermission,
  pushUnavailableReason, sendTestNotification,
} from '../lib/push';
import { failed, usePreferences, usePushDevices, useReminderDispatches, useSavePreferences } from '../lib/queries';
import { useTheme } from '../lib/theme';

const TIMEZONES = ['Asia/Kolkata', 'Asia/Dubai', 'Asia/Singapore', 'Asia/Tokyo', 'Europe/London', 'Europe/Berlin', 'America/New_York', 'America/Chicago', 'America/Los_Angeles', 'Australia/Sydney', 'UTC'];

const DISPATCH_LABELS = {
  sent: 'Delivered',
  skipped: 'Skipped (already done)',
  failed: 'Failed',
  no_subscriptions: 'No device subscribed',
  sending: 'Sending',
};

function DayPicker({ value, onChange, disabled, label }) {
  return (
    <div className="flex flex-wrap gap-1.5" role="group" aria-label={label}>
      {WEEKDAYS.map((d, i) => {
        const on = value.includes(i);
        return (
          <button
            key={d}
            type="button"
            disabled={disabled}
            aria-pressed={on}
            onClick={() => onChange(on ? value.filter((x) => x !== i) : [...value, i].sort())}
            className={cn(
              'h-9 w-11 rounded-md border text-xs font-medium transition-colors disabled:opacity-50',
              on ? 'border-primary bg-primary text-primary-foreground' : 'bg-background text-muted-foreground hover:bg-muted',
            )}
          >
            {d}
          </button>
        );
      })}
    </div>
  );
}

function ReminderEditor({ kind, title, icon: Icon, description, prefs, save, masterOn }) {
  const enabledKey = `${kind}_enabled`;
  const timeKey = `${kind}_time`;
  const daysKey = `${kind}_days`;
  const [time, setTime] = useState(prefs[timeKey].slice(0, 5));
  useEffect(() => setTime(prefs[timeKey].slice(0, 5)), [prefs, timeKey]);
  const enabled = prefs[enabledKey];
  const next = nextOccurrence(prefs[timeKey], prefs[daysKey], prefs.timezone);

  const commitTime = () => {
    if (!/^\d{2}:\d{2}$/.test(time) || `${time}:00` === prefs[timeKey]) return;
    save({ [timeKey]: `${time}:00` }, `${title} reminder set for ${formatTime(time)}`);
  };

  return (
    <div className="rounded-xl border p-4" data-testid={`reminder-${kind}`}>
      <div className="flex items-start justify-between gap-3">
        <div>
          <p className="flex items-center gap-2 font-medium"><Icon className="h-4 w-4 text-primary" aria-hidden /> {title}</p>
          <p className="mt-0.5 text-sm text-muted-foreground">{description}</p>
        </div>
        <Switch
          checked={enabled}
          onCheckedChange={(v) => save({ [enabledKey]: v }, `${title} reminder ${v ? 'on' : 'off'}`)}
          aria-label={`${title} reminder`}
        />
      </div>
      <div className={cn('mt-4 grid gap-4 sm:grid-cols-[auto,1fr] sm:items-end', !enabled && 'opacity-60')}>
        <div>
          <Label htmlFor={`${kind}-time`} className="text-xs">Time</Label>
          <input
            id={`${kind}-time`}
            type="time"
            value={time}
            disabled={!enabled}
            onChange={(e) => setTime(e.target.value)}
            onBlur={commitTime}
            onKeyDown={(e) => e.key === 'Enter' && commitTime()}
            className="mt-1 block h-10 rounded-md border bg-background px-3 text-sm"
          />
        </div>
        <div>
          <p className="mb-1 text-xs font-medium">Days</p>
          <DayPicker
            label={`${title} reminder days`}
            value={prefs[daysKey]}
            disabled={!enabled}
            onChange={(days) => save({ [daysKey]: days })}
          />
        </div>
      </div>
      <p className="mt-3 text-xs text-muted-foreground">
        Next: {enabled && masterOn ? describeOccurrence(next) : 'Off'}
      </p>
    </div>
  );
}

export default function SettingsPage() {
  const prefsQuery = usePreferences();
  const savePrefs = useSavePreferences();
  const devices = usePushDevices();
  const dispatches = useReminderDispatches();
  const { preference: themePref, setTheme } = useTheme();
  const [permission, setPermission] = useState(notificationPermission);
  const [deviceSubscribed, setDeviceSubscribed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [testing, setTesting] = useState(false);
  const unavailable = pushUnavailableReason();

  const refreshDevice = useCallback(async () => {
    setPermission(notificationPermission());
    setDeviceSubscribed(await hasDeviceSubscription().catch(() => false));
    devices.refetch();
  }, [devices]);

  useEffect(() => {
    hasDeviceSubscription().then(setDeviceSubscribed).catch(() => setDeviceSubscribed(false));
    let status;
    navigator.permissions?.query({ name: 'notifications' }).then((s) => {
      status = s;
      s.onchange = () => setPermission(notificationPermission());
    }).catch(() => {});
    return () => { if (status) status.onchange = null; };
  }, []);

  const save = (changes, message) => savePrefs.mutate(changes, {
    onSuccess: () => message && toast.success(message),
    onError: (err) => toast.error(`Could not save: ${err.message}`),
  });

  const turnOn = async () => {
    setBusy(true);
    try {
      const result = await enablePushOnThisDevice();
      if (result === 'granted') {
        await savePrefs.mutateAsync({ notifications_enabled: true });
        toast.success('Notifications are on for this device.');
      } else if (result === 'denied') {
        toast.error('Notifications are blocked for this site. Allow them in your browser’s site settings, then try again.');
      } else {
        toast.info('Notification permission was not granted.');
      }
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
      refreshDevice();
    }
  };

  const turnOff = async () => {
    setBusy(true);
    try {
      await savePrefs.mutateAsync({ notifications_enabled: false });
      await disablePushOnThisDevice();
      toast.success('Reminders turned off.');
    } catch (err) {
      toast.error(err.message);
    } finally {
      setBusy(false);
      refreshDevice();
    }
  };

  const test = async () => {
    setTesting(true);
    try {
      const result = await sendTestNotification();
      toast.success(`Test notification sent to ${result.delivered} device${result.delivered === 1 ? '' : 's'}.`);
      devices.refetch();
    } catch (err) {
      toast.error(`Test failed: ${err.message}`);
    } finally {
      setTesting(false);
    }
  };

  if (prefsQuery.isPending) return <Loading />;
  if (failed(prefsQuery)) return <ErrorState error={prefsQuery.error} onRetry={prefsQuery.refetch} />;
  const prefs = prefsQuery.data;
  const masterOn = prefs.notifications_enabled;
  const timezones = TIMEZONES.includes(prefs.timezone) ? TIMEZONES : [prefs.timezone, ...TIMEZONES];
  const deviceCount = devices.data?.length ?? 0;

  return (
    <div className="space-y-6">
      <PageHeader title="Settings" description="Reminders, daily goals, appearance and app installation." />

      <Panel title="Notifications" icon={Bell} id="notifications">
        <div className="flex items-start justify-between gap-4">
          <div>
            <p className="font-medium">Daily reminders</p>
            <p className="text-sm text-muted-foreground">
              Push notifications for your Striver problem and Claude prompt, delivered by the server at your chosen times, even when the app is closed.
            </p>
          </div>
          <Switch
            checked={masterOn}
            disabled={busy || (!masterOn && Boolean(unavailable))}
            onCheckedChange={(v) => (v ? turnOn() : turnOff())}
            aria-label="Daily reminders"
            data-testid="notifications-master"
          />
        </div>

        <div className="mt-4 space-y-2 text-sm">
          {unavailable && <p className="rounded-lg bg-amber-500/10 p-3 text-amber-800 dark:text-amber-300" role="note">{unavailable}</p>}
          {!unavailable && permission === 'denied' && (
            <p className="rounded-lg bg-destructive/10 p-3" role="note">
              Notifications are blocked for this site. Click the lock icon next to the address (or open the app’s settings on your phone), set Notifications to <b>Allow</b>, then turn reminders on again.
            </p>
          )}
          {masterOn && !unavailable && !deviceSubscribed && permission !== 'denied' && (
            <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg bg-muted p-3">
              <span>Reminders are on for your account, but this device is not receiving them.</span>
              <Button size="sm" onClick={turnOn} disabled={busy}><Smartphone className="mr-2 h-4 w-4" />Enable on this device</Button>
            </div>
          )}
          <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-muted-foreground" data-testid="push-status">
            <span>Permission: <b className="text-foreground">{permission}</b></span>
            <span>This device: <b className="text-foreground">{deviceSubscribed ? 'subscribed' : 'not subscribed'}</b></span>
            <span>Devices on your account: <b className="text-foreground">{deviceCount}</b></span>
          </div>
          <Button size="sm" variant="outline" onClick={test} disabled={testing || deviceCount === 0} className="mt-2">
            <Send className="mr-2 h-4 w-4" /> {testing ? 'Sending…' : 'Send test notification'}
          </Button>
        </div>
      </Panel>

      <Panel title="Reminder schedule" icon={BellRing}>
        <div className={cn('space-y-4', !masterOn && 'opacity-80')}>
          {!masterOn && <p className="text-sm text-muted-foreground">Turn on daily reminders above for these to be sent. You can set them up first.</p>}
          <ReminderEditor kind="dsa" title="Striver DSA" icon={Code2} masterOn={masterOn}
            description="“Good morning! Your Striver DSA problem is waiting.” Skipped if today’s problems are already solved."
            prefs={prefs} save={save} />
          <ReminderEditor kind="claude" title="Claude prompt" icon={Sparkles} masterOn={masterOn}
            description="“Your Claude Prompt of the Day is ready!” Skipped if you already completed it."
            prefs={prefs} save={save} />
          <div>
            <Label htmlFor="timezone" className="text-xs">Time zone</Label>
            <select
              id="timezone"
              value={prefs.timezone}
              onChange={(e) => save({ timezone: e.target.value }, 'Time zone saved')}
              className="mt-1 block h-10 w-full max-w-xs rounded-md border bg-background px-3 text-sm"
            >
              {timezones.map((tz) => <option key={tz} value={tz}>{tz.replace('_', ' ')}{tz === DEFAULT_TIMEZONE ? ' (IST)' : ''}</option>)}
            </select>
            <p className="mt-1 text-xs text-muted-foreground">Also decides when your “day” starts for streaks and daily tasks.</p>
          </div>
        </div>
      </Panel>

      <Panel title="Daily goal" icon={Target}>
        <Label htmlFor="target" className="text-sm">Striver problems per day</Label>
        <select
          id="target"
          value={prefs.daily_dsa_target}
          onChange={(e) => save({ daily_dsa_target: Number(e.target.value) }, 'Daily goal saved')}
          className="mt-1 block h-10 w-32 rounded-md border bg-background px-3 text-sm"
        >
          {[1, 2, 3, 4, 5].map((n) => <option key={n} value={n}>{n}</option>)}
        </select>
        <p className="mt-1 text-xs text-muted-foreground">Raising it adds problems to today; lowering it applies from tomorrow.</p>
      </Panel>

      <Panel title="Appearance" icon={Palette}>
        <div className="inline-flex rounded-lg border p-1" role="radiogroup" aria-label="Theme">
          {[
            { value: 'light', label: 'Light', icon: Sun },
            { value: 'dark', label: 'Dark', icon: Moon },
            { value: 'system', label: 'System', icon: Laptop },
          ].map(({ value, label, icon: Icon }) => (
            <button
              key={value}
              type="button"
              role="radio"
              aria-checked={themePref === value}
              onClick={() => setTheme(value)}
              className={cn(
                'inline-flex items-center gap-2 rounded-md px-3 py-1.5 text-sm font-medium transition-colors',
                themePref === value ? 'bg-primary text-primary-foreground' : 'text-muted-foreground hover:bg-muted',
              )}
            >
              <Icon className="h-4 w-4" aria-hidden /> {label}
            </button>
          ))}
        </div>
      </Panel>

      <Panel title="Install the app" icon={Smartphone}>
        <p className="mb-3 text-sm text-muted-foreground">
          Install ITM Daily on your phone or computer to open it like an app, use it offline and receive reminders reliably.
        </p>
        <InstallAppButton showStatus size="default" />
      </Panel>

      <Panel title="Recent reminders" icon={Bell}>
        {dispatches.isPending ? <Loading /> : failed(dispatches) ? <ErrorState error={dispatches.error} onRetry={dispatches.refetch} /> : (
          dispatches.data.length === 0 ? (
            <p className="text-sm text-muted-foreground">No reminders have been sent yet.</p>
          ) : (
            <ul className="divide-y text-sm">
              {dispatches.data.map((d) => (
                <li key={`${d.kind}-${d.local_date}`} className="flex flex-wrap justify-between gap-2 py-2">
                  <span>{d.kind === 'dsa' ? 'Striver DSA' : 'Claude prompt'} · {formatDateKey(d.local_date)} {formatTime(d.scheduled_time)}</span>
                  <span className="text-muted-foreground">
                    {DISPATCH_LABELS[d.status] ?? d.status}{d.status === 'sent' ? ` (${d.delivered_count})` : ''}
                  </span>
                </li>
              ))}
            </ul>
          )
        )}
      </Panel>
    </div>
  );
}
