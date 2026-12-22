import { useMemo, useState } from 'react';
import { BookOpen, CheckCircle2, ChevronRight, Circle, History, Sparkles } from 'lucide-react';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import PromptCard from '../components/PromptCard';
import { ErrorState, Loading, PageHeader, Panel } from '../components/common';
import { formatDateKey, formatTimestamp } from '../lib/dates';
import { failed, indexById, usePromptHistory, usePrompts, useStats, useTodayPrompt } from '../lib/queries';

function HistoryTab({ promptById }) {
  const history = usePromptHistory();
  const [open, setOpen] = useState(null);
  if (history.isPending) return <Loading />;
  if (failed(history)) return <ErrorState error={history.error} onRetry={history.refetch} />;
  const rows = history.data || [];
  if (rows.length === 0) return <p className="py-6 text-center text-sm text-muted-foreground">Your daily prompts will appear here.</p>;
  return (
    <ul className="space-y-2">
      {rows.map((row) => {
        const prompt = promptById.get(row.prompt_id);
        const isOpen = open === row.assigned_on;
        return (
          <li key={row.assigned_on} className="rounded-xl border bg-card shadow-sm" data-testid="prompt-history-row">
            <button
              type="button"
              className="flex w-full items-center gap-3 p-3 text-left"
              onClick={() => setOpen(isOpen ? null : row.assigned_on)}
              aria-expanded={isOpen}
            >
              {row.completed_at
                ? <CheckCircle2 className="h-5 w-5 shrink-0 text-emerald-600" aria-label="Completed" />
                : <Circle className="h-5 w-5 shrink-0 text-muted-foreground" aria-label="Not completed" />}
              <div className="min-w-0 flex-1">
                <p className="truncate text-sm font-medium">{prompt?.title ?? `Prompt #${row.prompt_id}`}</p>
                <p className="text-xs text-muted-foreground">
                  {formatDateKey(row.assigned_on)} · {prompt?.category}
                  {row.completed_at ? ` · completed ${formatTimestamp(row.completed_at)}` : ''}
                </p>
              </div>
              <ChevronRight className={`h-4 w-4 shrink-0 transition-transform ${isOpen ? 'rotate-90' : ''}`} aria-hidden />
            </button>
            {isOpen && prompt && (
              <div className="border-t p-3">
                <PromptCard prompt={prompt} assignedOn={row.assigned_on} completedAt={row.completed_at} />
              </div>
            )}
          </li>
        );
      })}
    </ul>
  );
}

function LibraryTab({ prompts }) {
  const categories = useMemo(() => {
    const map = new Map();
    prompts.forEach((p) => {
      if (!map.has(p.category)) map.set(p.category, []);
      map.get(p.category).push(p);
    });
    return [...map.entries()];
  }, [prompts]);
  return (
    <div className="space-y-3">
      <p className="text-sm text-muted-foreground">
        {prompts.length} prompts across {categories.length} categories. You get one a day, rotating categories and never repeating a recent prompt; use the library to practise extra.
      </p>
      {categories.map(([category, items]) => (
        <details key={category} className="group rounded-2xl border bg-card shadow-sm">
          <summary className="flex cursor-pointer list-none items-center gap-3 p-4">
            <ChevronRight className="h-4 w-4 transition-transform group-open:rotate-90" aria-hidden />
            <span className="flex-1 text-sm font-semibold">{category}</span>
            <span className="text-xs text-muted-foreground">{items.length}</span>
          </summary>
          <div className="space-y-3 border-t p-4">
            {items.map((p) => <PromptCard key={p.id} prompt={p} defaultExpanded={false} />)}
          </div>
        </details>
      ))}
    </div>
  );
}

export default function PromptsPage() {
  const prompts = usePrompts();
  const today = useTodayPrompt();
  const stats = useStats();
  const promptById = useMemo(() => indexById(prompts.data), [prompts.data]);

  return (
    <div>
      <PageHeader
        title="Claude Daily Prompts"
        description="One focused prompt a day for MCA placement prep. Copy it, open Claude, and learn by doing."
        actions={stats.data && (
          <p className="rounded-full bg-secondary/20 px-3 py-1 text-sm font-medium">
            {stats.data.total_prompts_completed} completed
          </p>
        )}
      />
      {prompts.isPending ? <Loading /> : failed(prompts) ? <ErrorState error={prompts.error} onRetry={prompts.refetch} /> : (
        <Tabs defaultValue="today">
          <TabsList className="mb-4">
            <TabsTrigger value="today" className="gap-1.5"><Sparkles className="h-4 w-4" />Today</TabsTrigger>
            <TabsTrigger value="history" className="gap-1.5"><History className="h-4 w-4" />History</TabsTrigger>
            <TabsTrigger value="library" className="gap-1.5"><BookOpen className="h-4 w-4" />Library</TabsTrigger>
          </TabsList>
          <TabsContent value="today">
            {today.isPending ? <Loading /> : failed(today) ? <ErrorState error={today.error} onRetry={today.refetch} /> : today.data ? (
              <Panel title={`Prompt of the Day · ${formatDateKey(today.data.assigned_on, { weekday: 'long', day: 'numeric', month: 'short' })}`}>
                <PromptCard
                  prompt={promptById.get(today.data.prompt_id)}
                  assignedOn={today.data.assigned_on}
                  completedAt={today.data.completed_at}
                />
              </Panel>
            ) : <p className="text-sm text-muted-foreground">No prompt available.</p>}
          </TabsContent>
          <TabsContent value="history"><HistoryTab promptById={promptById} /></TabsContent>
          <TabsContent value="library"><LibraryTab prompts={prompts.data} /></TabsContent>
        </Tabs>
      )}
    </div>
  );
}
