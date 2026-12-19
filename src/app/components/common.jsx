import { AlertTriangle, Loader2 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { cn } from '@/lib/utils';

export function PageHeader({ title, description, actions }) {
  return (
    <div className="mb-6 flex flex-wrap items-end justify-between gap-3">
      <div>
        <h1 className="font-serif text-2xl font-bold md:text-3xl">{title}</h1>
        {description && <p className="mt-1 text-sm text-muted-foreground md:text-base">{description}</p>}
      </div>
      {actions}
    </div>
  );
}

export function Panel({ title, icon: Icon, action, children, className, id }) {
  return (
    <section id={id} className={cn('rounded-2xl border bg-card p-4 shadow-sm md:p-5', className)}>
      {(title || action) && (
        <div className="mb-4 flex items-center justify-between gap-2">
          <h2 className="flex items-center gap-2 font-sans text-base font-semibold">
            {Icon && <Icon className="h-5 w-5 text-primary" aria-hidden />}
            {title}
          </h2>
          {action}
        </div>
      )}
      {children}
    </section>
  );
}

export function StatTile({ label, value, hint, icon: Icon, tone = 'primary', testId }) {
  const tones = {
    primary: 'bg-primary/10 text-primary',
    gold: 'bg-secondary/20 text-amber-700 dark:text-secondary',
    green: 'bg-emerald-500/10 text-emerald-600 dark:text-emerald-400',
    orange: 'bg-orange-500/10 text-orange-600 dark:text-orange-400',
  };
  return (
    <div className="rounded-2xl border bg-card p-4 shadow-sm" data-testid={testId}>
      <div className="flex items-center gap-3">
        {Icon && (
          <span className={cn('inline-flex h-10 w-10 items-center justify-center rounded-xl', tones[tone])}>
            <Icon className="h-5 w-5" aria-hidden />
          </span>
        )}
        <div className="min-w-0">
          <p className="text-xs font-medium uppercase tracking-wide text-muted-foreground">{label}</p>
          <p className="text-2xl font-bold tabular-nums leading-tight">{value}</p>
        </div>
      </div>
      {hint && <p className="mt-2 text-xs text-muted-foreground">{hint}</p>}
    </div>
  );
}

export function Loading({ label = 'Loading…', className }) {
  if (typeof navigator !== 'undefined' && !navigator.onLine) {
    label = 'You are offline. This section will load when you reconnect.';
  }
  return (
    <div className={cn('flex items-center justify-center gap-2 py-10 text-sm text-muted-foreground', className)} role="status">
      <Loader2 className="h-5 w-5 animate-spin" aria-hidden /> {label}
    </div>
  );
}

export function ErrorState({ error, onRetry }) {
  const offline = typeof navigator !== 'undefined' && !navigator.onLine;
  return (
    <div className="flex flex-col items-center gap-3 rounded-xl border border-destructive/30 bg-destructive/5 p-6 text-center" role="alert">
      <AlertTriangle className="h-6 w-6 text-destructive" aria-hidden />
      <p className="text-sm">
        {offline
          ? 'You are offline and this data has not been saved on this device yet.'
          : `Something went wrong: ${error?.message || 'unknown error'}`}
      </p>
      {onRetry && <Button size="sm" variant="outline" onClick={onRetry}>Try again</Button>}
    </div>
  );
}

export function ProgressBar({ value, className, label }) {
  const pct = Math.max(0, Math.min(100, value || 0));
  return (
    <div className={cn('h-2 w-full overflow-hidden rounded-full bg-muted', className)} role="progressbar" aria-valuenow={Math.round(pct)} aria-valuemin={0} aria-valuemax={100} aria-label={label}>
      <div className="h-full rounded-full bg-primary transition-all duration-700 ease-out" style={{ width: `${pct}%` }} />
    </div>
  );
}

/** 0.2 -> "0.2%", 37.4 -> "37%": small progress stays visible. */
export function formatPercent(pct) {
  if (!pct) return '0%';
  if (pct < 10) return `${Math.max(0.1, Math.round(pct * 10) / 10)}%`;
  return `${Math.round(pct)}%`;
}
