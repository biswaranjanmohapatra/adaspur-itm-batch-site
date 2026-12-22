import { ExternalLink, Youtube } from 'lucide-react';
import { toast } from 'sonner';
import DifficultyBadge from './DifficultyBadge';
import StatusPicker from './StatusPicker';
import { useSetProblemStatus } from '../lib/queries';

export function problemLinks(problem) {
  return [
    problem.leetcode_url && { label: 'LeetCode', href: problem.leetcode_url },
    problem.codeforces_url && { label: 'Codeforces', href: problem.codeforces_url },
    problem.gfg_url && { label: 'GeeksforGeeks', href: problem.gfg_url },
    problem.codingninjas_url && { label: 'Coding Ninjas', href: problem.codingninjas_url },
    !problem.leetcode_url && !problem.gfg_url && !problem.codingninjas_url && problem.primary_url && { label: 'Open problem', href: problem.primary_url },
  ].filter(Boolean);
}

export default function ProblemCard({ problem, status = 'pending', index }) {
  const setStatus = useSetProblemStatus();
  if (!problem) return null;
  const links = problemLinks(problem);

  const change = (next) => setStatus.mutate(
    { problemId: problem.id, status: next },
    {
      onSuccess: () => {
        if (next === 'solved') toast.success(`Solved: ${problem.title}`);
      },
      onError: (err) => toast.error(`Could not update the problem: ${err.message}`),
    },
  );

  return (
    <article
      data-testid="problem-card"
      className={`rounded-xl border bg-card p-4 shadow-sm transition-shadow hover:shadow-md ${status === 'solved' ? 'border-emerald-500/40' : ''}`}
    >
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0 flex-1">
          <p className="text-xs font-medium uppercase tracking-wide text-muted-foreground">
            {index != null && <span>Problem {index} · </span>}#{problem.id} of the A2Z sheet
          </p>
          <h3 className="mt-1 font-sans text-lg font-semibold leading-snug">{problem.title}</h3>
          <p className="mt-1 text-sm text-muted-foreground">
            Step {problem.step_no}: {problem.step_title} · {problem.lecture_title}
          </p>
        </div>
        <DifficultyBadge difficulty={problem.difficulty} />
      </div>

      <div className="mt-3 flex flex-wrap gap-2">
        {links.map((link) => (
          <a
            key={link.label}
            href={link.href}
            target="_blank"
            rel="noopener noreferrer"
            className="inline-flex items-center gap-1 rounded-md border px-2.5 py-1 text-sm font-medium text-primary hover:bg-muted"
          >
            {link.label} <ExternalLink className="h-3.5 w-3.5" aria-hidden />
          </a>
        ))}
        {problem.youtube_url && (
          <a
            href={problem.youtube_url}
            target="_blank"
            rel="noopener noreferrer"
            className="inline-flex items-center gap-1 rounded-md border px-2.5 py-1 text-sm text-muted-foreground hover:bg-muted"
          >
            <Youtube className="h-4 w-4" aria-hidden /> Video
          </a>
        )}
        {links.length === 0 && !problem.youtube_url && (
          <span className="text-sm text-muted-foreground">Theory topic: study it from the sheet’s lecture.</span>
        )}
      </div>

      <div className="mt-4 flex items-center justify-between gap-2">
        <StatusPicker value={status} onChange={change} disabled={setStatus.isPending} />
      </div>
    </article>
  );
}
