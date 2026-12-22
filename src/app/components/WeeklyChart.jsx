import { formatDateKey } from '../lib/dates';

/** Seven-day bars: problems solved per day, with a dot when the prompt was done. */
export default function WeeklyChart({ week = [], today }) {
  const max = Math.max(2, ...week.map((d) => d.solved || 0));
  return (
    <div className="flex items-end gap-2" role="img" aria-label="Problems solved in the last 7 days">
      {week.map((d) => {
        const height = Math.round(((d.solved || 0) / max) * 100);
        const isToday = d.date === today;
        return (
          <div key={d.date} className="flex flex-1 flex-col items-center gap-1">
            <span className="h-4 text-xs font-semibold tabular-nums">{d.solved || ''}</span>
            <div className="flex h-28 w-full items-end">
              <div
                className={`w-full rounded-t-md transition-all duration-700 ${d.solved ? 'bg-primary' : 'bg-muted'}`}
                style={{ height: `${Math.max(height, 4)}%` }}
                title={`${d.solved || 0} solved${d.prompt_completed ? ', prompt completed' : ''}`}
              />
            </div>
            <span
              className={`h-1.5 w-1.5 rounded-full ${d.prompt_completed ? 'bg-secondary' : 'bg-transparent'}`}
              aria-hidden
            />
            <span className={`text-[11px] ${isToday ? 'font-bold text-foreground' : 'text-muted-foreground'}`}>
              {isToday ? 'Today' : formatDateKey(d.date, { weekday: 'short' })}
            </span>
          </div>
        );
      })}
    </div>
  );
}
