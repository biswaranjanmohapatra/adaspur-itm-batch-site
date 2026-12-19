import { Check, Circle, Clock } from 'lucide-react';
import { cn } from '@/lib/utils';

export const STATUSES = [
  { value: 'pending', label: 'Pending', icon: Circle, active: 'bg-muted text-foreground' },
  { value: 'attempted', label: 'Attempted', icon: Clock, active: 'bg-amber-500 text-white' },
  { value: 'solved', label: 'Solved', icon: Check, active: 'bg-emerald-600 text-white' },
];

export default function StatusPicker({ value = 'pending', onChange, disabled, size = 'md', className }) {
  return (
    <div role="radiogroup" aria-label="Problem status" className={cn('inline-flex rounded-lg border bg-background p-0.5', className)}>
      {STATUSES.map(({ value: v, label, icon: Icon, active }) => {
        const selected = v === value;
        return (
          <button
            key={v}
            type="button"
            role="radio"
            aria-checked={selected}
            disabled={disabled}
            onClick={() => !selected && onChange?.(v)}
            className={cn(
              'inline-flex items-center gap-1 rounded-md font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-60',
              size === 'sm' ? 'px-2 py-1 text-xs' : 'px-3 py-1.5 text-sm',
              selected ? active : 'text-muted-foreground hover:bg-muted/60',
            )}
          >
            <Icon className={size === 'sm' ? 'h-3 w-3' : 'h-3.5 w-3.5'} aria-hidden />
            <span className={size === 'sm' ? 'hidden sm:inline' : ''}>{label}</span>
          </button>
        );
      })}
    </div>
  );
}
