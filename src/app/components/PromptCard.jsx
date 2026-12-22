import { useState } from 'react';
import { Check, CheckCircle2, ChevronDown, ChevronUp, Copy, ExternalLink, Target } from 'lucide-react';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { copyText } from '../lib/clipboard';
import { useSetPromptCompleted } from '../lib/queries';

export const CLAUDE_URL = 'https://claude.ai/';

/**
 * A Claude prompt with Copy, Open Claude and (for an assigned day) Mark Completed.
 * `assignedOn` + `completedAt` are passed for the user's daily prompt only.
 */
export default function PromptCard({ prompt, assignedOn, completedAt, defaultExpanded = true, compact = false }) {
  const [expanded, setExpanded] = useState(defaultExpanded);
  const [copied, setCopied] = useState(false);
  const setCompleted = useSetPromptCompleted();
  if (!prompt) return null;
  const completed = Boolean(completedAt);

  const copy = async () => {
    const ok = await copyText(prompt.prompt);
    if (ok) {
      setCopied(true);
      toast.success('Prompt copied. Paste it into Claude.');
      setTimeout(() => setCopied(false), 2000);
    } else {
      toast.error('Copy failed. Select the prompt text and copy it manually.');
      setExpanded(true);
    }
  };

  const toggleCompleted = () => setCompleted.mutate(
    { assignedOn, completed: !completed },
    {
      onSuccess: () => !completed && toast.success('Prompt completed. Nice work!'),
      onError: (err) => toast.error(`Could not update: ${err.message}`),
    },
  );

  return (
    <article data-testid="prompt-card" className={`rounded-xl border bg-card p-4 shadow-sm ${completed ? 'border-emerald-500/40' : ''}`}>
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0 flex-1">
          <span className="inline-flex rounded-full bg-secondary/20 px-2 py-0.5 text-xs font-semibold text-secondary-foreground dark:text-secondary-foreground">
            {prompt.category}
          </span>
          <h3 className="mt-2 font-sans text-lg font-semibold leading-snug">{prompt.title}</h3>
        </div>
        {completed && (
          <span className="inline-flex items-center gap-1 text-sm font-medium text-emerald-600 dark:text-emerald-400">
            <CheckCircle2 className="h-4 w-4" /> Completed
          </span>
        )}
      </div>

      <p className="mt-2 flex gap-2 text-sm text-muted-foreground">
        <Target className="mt-0.5 h-4 w-4 shrink-0" aria-hidden />
        <span><span className="font-medium text-foreground">Objective:</span> {prompt.objective}</span>
      </p>

      {!compact && (
        <>
          <button
            type="button"
            onClick={() => setExpanded((v) => !v)}
            className="mt-3 inline-flex items-center gap-1 text-sm font-medium text-primary"
            aria-expanded={expanded}
          >
            {expanded ? <ChevronUp className="h-4 w-4" /> : <ChevronDown className="h-4 w-4" />}
            {expanded ? 'Hide full prompt' : 'Show full prompt'}
          </button>
          {expanded && (
            <pre
              data-testid="prompt-text"
              className="mt-2 max-h-80 overflow-auto whitespace-pre-wrap break-words rounded-lg bg-muted p-3 font-mono text-[13px] leading-relaxed"
            >
              {prompt.prompt}
            </pre>
          )}
        </>
      )}

      <div className="mt-4 flex flex-wrap gap-2">
        <Button size="sm" onClick={copy} variant="default">
          {copied ? <Check className="mr-2 h-4 w-4" /> : <Copy className="mr-2 h-4 w-4" />}
          {copied ? 'Copied' : 'Copy Prompt'}
        </Button>
        <Button size="sm" variant="outline" asChild>
          <a href={CLAUDE_URL} target="_blank" rel="noopener noreferrer">
            Open Claude <ExternalLink className="ml-2 h-4 w-4" />
          </a>
        </Button>
        {assignedOn && (
          <Button
            size="sm"
            variant={completed ? 'ghost' : 'secondary'}
            onClick={toggleCompleted}
            disabled={setCompleted.isPending}
          >
            <CheckCircle2 className="mr-2 h-4 w-4" />
            {completed ? 'Mark as not done' : 'Mark Completed'}
          </Button>
        )}
      </div>
    </article>
  );
}
