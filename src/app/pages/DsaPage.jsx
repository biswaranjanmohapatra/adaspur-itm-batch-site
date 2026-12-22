import { useMemo, useState } from 'react';
import { ChevronRight, Code2, ExternalLink, History, ListTree, Search } from 'lucide-react';
import { toast } from 'sonner';
import { Input } from '@/components/ui/input';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import DifficultyBadge from '../components/DifficultyBadge';
import ProblemCard, { problemLinks } from '../components/ProblemCard';
import ProgressRing from '../components/ProgressRing';
import StatusPicker from '../components/StatusPicker';
import { ErrorState, Loading, PageHeader, Panel, ProgressBar, formatPercent } from '../components/common';
import { formatDateKey, formatTimestamp } from '../lib/dates';
import {
  failed, indexById, useDsaHistory, usePreferences, useProblems, useProgress, useSetProblemStatus, useStats, useTodayDsa,
  summariseProgress,
} from '../lib/queries';

function ProblemRow({ problem, progress, showStep = false }) {
  const setStatus = useSetProblemStatus();
  const status = progress?.status || 'pending';
  const link = problemLinks(problem)[0];
  return (
    <li className="flex flex-wrap items-center gap-x-3 gap-y-2 py-2.5" data-testid="problem-row">
      <span className="w-9 shrink-0 text-xs tabular-nums text-muted-foreground">#{problem.id}</span>
      <div className="min-w-0 flex-1">
        {link ? (
          <a href={link.href} target="_blank" rel="noopener noreferrer" className="inline-flex items-center gap-1 text-sm font-medium hover:text-primary hover:underline">
            {problem.title} <ExternalLink className="h-3 w-3 opacity-60" aria-hidden />
          </a>
        ) : (
          <span className="text-sm font-medium">{problem.title}</span>
        )}
        <p className="text-xs text-muted-foreground">
          {showStep ? `Step ${problem.step_no} · ` : ''}{problem.lecture_title}
          {link ? ` · ${link.label}` : ''}
          {status === 'solved' && progress?.solved_at ? ` · solved ${formatTimestamp(progress.solved_at)}` : ''}
        </p>
      </div>
      <DifficultyBadge difficulty={problem.difficulty} />
      <StatusPicker
        size="sm"
        value={status}
        disabled={setStatus.isPending}
        onChange={(next) => setStatus.mutate(
          { problemId: problem.id, status: next },
          { onError: (err) => toast.error(`Could not update: ${err.message}`) },
        )}
      />
    </li>
  );
}

function TodayTab({ problemById }) {
  const today = useTodayDsa();
  const prefs = usePreferences();
  if (today.isPending) return <Loading />;
  if (failed(today)) return <ErrorState error={today.error} onRetry={today.refetch} />;
  const rows = today.data || [];
  const solved = rows.filter((r) => r.status === 'solved').length;
  return (
    <div className="space-y-4">
      <Panel>
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <p className="font-semibold">{solved} of {rows.length} solved today</p>
            <p className="text-sm text-muted-foreground">
              Daily goal: {prefs.data?.daily_dsa_target ?? 2} problem{(prefs.data?.daily_dsa_target ?? 2) === 1 ? '' : 's'} (change it in Settings).
              Unsolved problems carry over to tomorrow; solved ones are never assigned again.
            </p>
          </div>
          <ProgressBar value={rows.length ? (solved / rows.length) * 100 : 0} className="max-w-xs" label="Today’s problems" />
        </div>
      </Panel>
      {rows.length === 0 ? (
        <p className="py-6 text-center text-sm text-muted-foreground">🎉 Every problem in the sheet is solved.</p>
      ) : rows.map((r, i) => (
        <ProblemCard key={r.problem_id} problem={problemById.get(r.problem_id)} status={r.status} index={i + 1} />
      ))}
    </div>
  );
}

function SheetTab({ problems, byProblem }) {
  const [query, setQuery] = useState('');
  const [status, setStatus] = useState('all');
  const [difficulty, setDifficulty] = useState('all');
  const filtering = query.trim() !== '' || status !== 'all' || difficulty !== 'all';

  const steps = useMemo(() => {
    const q = query.trim().toLowerCase();
    const groups = new Map();
    problems.forEach((p) => {
      const st = byProblem.get(p.id)?.status || 'pending';
      if (!groups.has(p.step_no)) groups.set(p.step_no, { step_no: p.step_no, title: p.step_title, all: [], shown: [] });
      const g = groups.get(p.step_no);
      g.all.push(p);
      if (status !== 'all' && st !== status) return;
      if (difficulty !== 'all' && p.difficulty !== difficulty) return;
      if (q && !`${p.title} ${p.lecture_title} ${p.step_title}`.toLowerCase().includes(q)) return;
      g.shown.push(p);
    });
    return [...groups.values()];
  }, [problems, byProblem, query, status, difficulty]);

  const select = 'h-10 rounded-md border bg-background px-3 text-sm';
  return (
    <div className="space-y-4">
      <div className="flex flex-col gap-2 sm:flex-row">
        <div className="relative flex-1">
          <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" aria-hidden />
          <Input value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search problems or topics" className="pl-9" aria-label="Search problems" />
        </div>
        <select aria-label="Filter by status" className={select} value={status} onChange={(e) => setStatus(e.target.value)}>
          <option value="all">All statuses</option>
          <option value="pending">Pending</option>
          <option value="attempted">Attempted</option>
          <option value="solved">Solved</option>
        </select>
        <select aria-label="Filter by difficulty" className={select} value={difficulty} onChange={(e) => setDifficulty(e.target.value)}>
          <option value="all">All levels</option>
          <option>Easy</option>
          <option>Medium</option>
          <option>Hard</option>
        </select>
      </div>

      {steps.map((g) => {
        if (filtering && g.shown.length === 0) return null;
        const solved = g.all.filter((p) => byProblem.get(p.id)?.status === 'solved').length;
        return (
          <details key={g.step_no} open={filtering} className="group rounded-2xl border bg-card shadow-sm">
            <summary className="flex cursor-pointer list-none items-center gap-3 p-4">
              <ChevronRight className="h-4 w-4 shrink-0 transition-transform group-open:rotate-90" aria-hidden />
              <div className="min-w-0 flex-1">
                <p className="text-sm font-semibold">Step {g.step_no}: {g.title}</p>
                <ProgressBar value={(solved / g.all.length) * 100} className="mt-2" label={`Step ${g.step_no} progress`} />
              </div>
              <span className="shrink-0 text-xs tabular-nums text-muted-foreground">{solved}/{g.all.length}</span>
            </summary>
            <ul className="divide-y border-t px-4">
              {g.shown.map((p) => <ProblemRow key={p.id} problem={p} progress={byProblem.get(p.id)} />)}
            </ul>
          </details>
        );
      })}
      {filtering && steps.every((g) => g.shown.length === 0) && (
        <p className="py-6 text-center text-sm text-muted-foreground">No problems match these filters.</p>
      )}
    </div>
  );
}

function ReviewTab({ problemById, byProblem }) {
  const history = useDsaHistory();
  const [onlyOpen, setOnlyOpen] = useState(false);
  if (history.isPending) return <Loading />;
  if (failed(history)) return <ErrorState error={history.error} onRetry={history.refetch} />;

  const days = new Map();
  (history.data || []).forEach((row) => {
    if (!days.has(row.assigned_on)) days.set(row.assigned_on, []);
    days.get(row.assigned_on).push(row);
  });

  return (
    <div className="space-y-4">
      <label className="flex items-center gap-2 text-sm">
        <input type="checkbox" checked={onlyOpen} onChange={(e) => setOnlyOpen(e.target.checked)} className="h-4 w-4 accent-[hsl(var(--primary))]" />
        Show only problems that are not solved yet
      </label>
      {days.size === 0 && <p className="py-6 text-center text-sm text-muted-foreground">Your daily problems will appear here.</p>}
      {[...days.entries()].map(([date, rows]) => {
        const visible = rows.filter((r) => !onlyOpen || byProblem.get(r.problem_id)?.status !== 'solved');
        if (visible.length === 0) return null;
        return (
          <Panel key={date} title={formatDateKey(date, { weekday: 'long', day: 'numeric', month: 'short', year: 'numeric' })}>
            <ul className="divide-y">
              {visible.map((r) => {
                const p = problemById.get(r.problem_id);
                return p ? <ProblemRow key={r.problem_id} problem={p} progress={byProblem.get(p.id)} showStep /> : null;
              })}
            </ul>
          </Panel>
        );
      })}
    </div>
  );
}

export default function DsaPage() {
  const problems = useProblems();
  const progress = useProgress();
  const stats = useStats();
  const problemById = useMemo(() => indexById(problems.data), [problems.data]);
  const summary = useMemo(() => summariseProgress(progress.data), [progress.data]);
  const total = problems.data?.length || 0;

  return (
    <div>
      <PageHeader
        title="Striver A2Z DSA"
        description="Work through Striver’s A2Z DSA sheet in order, a few problems a day."
        actions={total > 0 && (
          <div className="flex items-center gap-3">
            <ProgressRing value={(summary.solved / total) * 100} label={formatPercent((summary.solved / total) * 100)} size={72} stroke={8} />
            <div className="text-sm">
              <p className="font-semibold">{summary.solved} / {total} solved</p>
              <p className="text-muted-foreground">{summary.attempted} attempted · 🔥 {stats.data?.current_streak ?? 0}-day streak</p>
            </div>
          </div>
        )}
      />
      {problems.isPending || progress.isPending ? <Loading /> : failed(problems) || failed(progress) ? (
        <ErrorState error={problems.error || progress.error} onRetry={() => { problems.refetch(); progress.refetch(); }} />
      ) : (
        <Tabs defaultValue="today">
          <TabsList className="mb-4">
            <TabsTrigger value="today" className="gap-1.5"><Code2 className="h-4 w-4" />Today</TabsTrigger>
            <TabsTrigger value="sheet" className="gap-1.5"><ListTree className="h-4 w-4" />Sheet</TabsTrigger>
            <TabsTrigger value="review" className="gap-1.5"><History className="h-4 w-4" />Review</TabsTrigger>
          </TabsList>
          <TabsContent value="today"><TodayTab problemById={problemById} /></TabsContent>
          <TabsContent value="sheet"><SheetTab problems={problems.data} byProblem={summary.byProblem} /></TabsContent>
          <TabsContent value="review"><ReviewTab problemById={problemById} byProblem={summary.byProblem} /></TabsContent>
        </Tabs>
      )}
    </div>
  );
}
