import { Link } from 'react-router-dom';
import { Bell, BellOff, CheckCircle2, Code2, Flame, ListChecks, Sparkles, Trophy, TrendingUp } from 'lucide-react';
import { useAuth } from '@/contexts/AuthContext';
import { Button } from '@/components/ui/button';
import ProblemCard from '../components/ProblemCard';
import PromptCard from '../components/PromptCard';
import ProgressRing from '../components/ProgressRing';
import WeeklyChart from '../components/WeeklyChart';
import { ErrorState, Loading, PageHeader, Panel, StatTile, formatPercent } from '../components/common';
import { describeOccurrence, formatDateKey, nextOccurrence } from '../lib/dates';
import {
  failed, indexById, usePreferences, useProblems, usePrompts, useStats, useTodayDsa, useTodayPrompt,
} from '../lib/queries';

function greeting() {
  const hour = Number(new Intl.DateTimeFormat('en-US', { hour: 'numeric', hourCycle: 'h23', timeZone: 'Asia/Kolkata' }).format(new Date()));
  if (hour < 12) return 'Good morning';
  if (hour < 17) return 'Good afternoon';
  return 'Good evening';
}

export function UpcomingReminders({ prefs }) {
  if (!prefs) return null;
  const tz = prefs.timezone;
  const items = [
    { kind: 'Striver DSA', icon: Code2, enabled: prefs.dsa_enabled, occ: nextOccurrence(prefs.dsa_time, prefs.dsa_days, tz) },
    { kind: 'Claude prompt', icon: Sparkles, enabled: prefs.claude_enabled, occ: nextOccurrence(prefs.claude_time, prefs.claude_days, tz) },
  ];
  return (
    <div className="space-y-3" data-testid="upcoming-reminders">
      {!prefs.notifications_enabled && (
        <div className="flex items-start gap-3 rounded-lg bg-muted p-3 text-sm">
          <BellOff className="mt-0.5 h-4 w-4 shrink-0 text-muted-foreground" aria-hidden />
          <div>
            Reminders are off.{' '}
            <Link to="/app/settings" className="font-medium text-primary underline-offset-2 hover:underline">Turn on notifications</Link>
            {' '}to get a push at your chosen times, even when the app is closed.
          </div>
        </div>
      )}
      {items.map(({ kind, icon: Icon, enabled, occ }) => (
        <div key={kind} className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1 rounded-lg border p-3">
          <span className="flex shrink-0 items-center gap-2 whitespace-nowrap text-sm font-medium">
            <Icon className="h-4 w-4 text-primary" aria-hidden /> {kind}
          </span>
          <span className={`whitespace-nowrap text-sm tabular-nums ${prefs.notifications_enabled && enabled ? 'font-medium' : 'text-muted-foreground'}`}>
            {enabled ? describeOccurrence(occ) : 'Off'}
            {enabled && !prefs.notifications_enabled && <span className="ml-1 text-xs">(paused)</span>}
          </span>
        </div>
      ))}
      <p className="text-xs text-muted-foreground">Times are in {tz.replace('_', ' ')}.</p>
    </div>
  );
}

export default function TodayPage() {
  const { studentInfo } = useAuth();
  const problems = useProblems();
  const prompts = usePrompts();
  const todayDsa = useTodayDsa();
  const todayPrompt = useTodayPrompt();
  const stats = useStats();
  const prefs = usePreferences();

  const problemById = indexById(problems.data);
  const promptById = indexById(prompts.data);
  const assigned = todayDsa.data || [];
  const solvedToday = assigned.filter((a) => a.status === 'solved').length;
  const promptDone = Boolean(todayPrompt.data?.completed_at);
  const totalTasks = assigned.length + (todayPrompt.data ? 1 : 0);
  const doneTasks = solvedToday + (promptDone ? 1 : 0);
  const taskPct = totalTasks ? (doneTasks / totalTasks) * 100 : 0;
  const s = stats.data;
  const firstName = studentInfo?.student_name?.split(' ')[0];

  return (
    <div className="space-y-6">
      <PageHeader
        title={`${greeting()}${firstName ? `, ${firstName}` : ''}!`}
        description={s?.today ? `${formatDateKey(s.today, { weekday: 'long', day: 'numeric', month: 'long' })} · Your plan for today` : 'Your plan for today'}
      />

      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatTile testId="stat-streak" label="DSA streak" icon={Flame} tone="orange"
          value={s ? `${s.current_streak} day${s.current_streak === 1 ? '' : 's'}` : '–'}
          hint={s ? `Longest: ${s.longest_streak}` : null} />
        <StatTile testId="stat-solved" label="Total solved" icon={Trophy} tone="green"
          value={s ? s.total_solved : '–'}
          hint={s ? `of ${s.total_problems} in the A2Z sheet · ${s.total_attempted} attempted` : null} />
        <StatTile testId="stat-prompts" label="Prompts done" icon={Sparkles} tone="gold"
          value={s ? s.total_prompts_completed : '–'} hint="Claude prompts completed" />
        <StatTile testId="stat-today" label="Today" icon={ListChecks}
          value={totalTasks ? `${doneTasks}/${totalTasks}` : '–'} hint="Daily tasks completed" />
      </div>

      <div className="grid gap-6 lg:grid-cols-3">
        <div className="space-y-6 lg:col-span-2">
          <Panel
            title="Today’s Striver problems"
            icon={Code2}
            action={<Button variant="link" size="sm" asChild className="px-0"><Link to="/app/dsa">Open DSA</Link></Button>}
          >
            {todayDsa.isPending || problems.isPending ? <Loading /> : failed(todayDsa) || failed(problems) ? (
              <ErrorState error={todayDsa.error || problems.error} onRetry={() => { todayDsa.refetch(); problems.refetch(); }} />
            ) : assigned.length === 0 ? (
              <p className="py-6 text-center text-sm text-muted-foreground">
                🎉 You have solved the whole A2Z sheet. Use the Review tab to revise.
              </p>
            ) : (
              <div className="space-y-3">
                {assigned.map((a, i) => (
                  <ProblemCard key={a.problem_id} problem={problemById.get(a.problem_id)} status={a.status} index={i + 1} />
                ))}
              </div>
            )}
          </Panel>

          <Panel
            title="Claude Prompt of the Day"
            icon={Sparkles}
            action={<Button variant="link" size="sm" asChild className="px-0"><Link to="/app/prompts">All prompts</Link></Button>}
          >
            {todayPrompt.isPending || prompts.isPending ? <Loading /> : failed(todayPrompt) || failed(prompts) ? (
              <ErrorState error={todayPrompt.error || prompts.error} onRetry={() => { todayPrompt.refetch(); prompts.refetch(); }} />
            ) : todayPrompt.data ? (
              <PromptCard
                prompt={promptById.get(todayPrompt.data.prompt_id)}
                assignedOn={todayPrompt.data.assigned_on}
                completedAt={todayPrompt.data.completed_at}
                defaultExpanded={false}
              />
            ) : (
              <p className="text-sm text-muted-foreground">No prompt available.</p>
            )}
          </Panel>
        </div>

        <div className="space-y-6">
          <Panel title="Daily progress" icon={CheckCircle2}>
            <div className="flex items-center gap-4">
              <ProgressRing value={taskPct} sublabel="today" />
              <ul className="space-y-1.5 text-sm">
                <li>{solvedToday}/{assigned.length} problems solved</li>
                <li>{promptDone ? '✅' : '⬜'} Claude prompt</li>
                {s && <li className="text-muted-foreground">{formatPercent((s.total_solved / Math.max(1, s.total_problems)) * 100)} of the sheet done</li>}
              </ul>
            </div>
          </Panel>

          <Panel title="This week" icon={TrendingUp}>
            {stats.isPending ? <Loading /> : failed(stats) ? <ErrorState error={stats.error} onRetry={stats.refetch} /> : (
              <>
                <WeeklyChart week={s?.week} today={s?.today} />
                <p className="mt-3 text-xs text-muted-foreground">
                  Bars: problems solved per day · gold dot: Claude prompt completed.
                  {' '}{s?.week?.reduce((n, d) => n + (d.solved || 0), 0) ?? 0} solved this week.
                </p>
              </>
            )}
          </Panel>

          <Panel title="Upcoming reminders" icon={Bell}>
            {prefs.isPending ? <Loading /> : failed(prefs) ? <ErrorState error={prefs.error} onRetry={prefs.refetch} /> : (
              <UpcomingReminders prefs={prefs.data} />
            )}
          </Panel>
        </div>
      </div>
    </div>
  );
}
