import { cn } from '@/lib/utils';

const STYLES = {
  Easy: 'bg-emerald-100 text-emerald-800 dark:bg-emerald-500/15 dark:text-emerald-300',
  Medium: 'bg-amber-100 text-amber-800 dark:bg-amber-500/15 dark:text-amber-300',
  Hard: 'bg-red-100 text-red-800 dark:bg-red-500/15 dark:text-red-300',
};

export default function DifficultyBadge({ difficulty, className }) {
  return (
    <span className={cn('inline-flex items-center rounded-full px-2 py-0.5 text-xs font-semibold', STYLES[difficulty], className)}>
      {difficulty}
    </span>
  );
}
