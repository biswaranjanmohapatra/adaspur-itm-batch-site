import { useState } from 'react';
import { Download, Share, PlusSquare, Check } from 'lucide-react';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover';
import { useInstallPrompt } from '../lib/pwa';

/**
 * "Install App" button. Uses the browser's install prompt where it exists
 * (Chrome, Edge, Samsung Internet, Android) and shows Add-to-Home-Screen
 * steps on iPhone/iPad. Renders nothing when the app is already installed or
 * the browser cannot install it, unless `showStatus` is set.
 */
export default function InstallAppButton({ className, size = 'sm', variant = 'default', showStatus = false, label = 'Install App' }) {
  const { canInstall, isInstalled, needsManualInstall, install } = useInstallPrompt();
  const [busy, setBusy] = useState(false);

  if (isInstalled) {
    return showStatus ? (
      <span className="inline-flex items-center gap-2 text-sm text-emerald-600 dark:text-emerald-400">
        <Check className="h-4 w-4" /> Installed on this device
      </span>
    ) : null;
  }

  if (canInstall) {
    return (
      <Button
        size={size}
        variant={variant}
        className={className}
        disabled={busy}
        onClick={async () => {
          setBusy(true);
          try {
            const outcome = await install();
            if (outcome === 'accepted') toast.success('Installing ITM Daily…');
          } finally {
            setBusy(false);
          }
        }}
      >
        <Download className="mr-2 h-4 w-4" /> {label}
      </Button>
    );
  }

  if (needsManualInstall) {
    return (
      <Popover>
        <PopoverTrigger asChild>
          <Button size={size} variant={variant} className={className}>
            <Download className="mr-2 h-4 w-4" /> {label}
          </Button>
        </PopoverTrigger>
        <PopoverContent className="w-72 text-sm">
          <p className="mb-2 font-semibold">Install on iPhone / iPad</p>
          <ol className="list-decimal space-y-1 pl-5">
            <li>Open this site in Safari.</li>
            <li>Tap <Share className="inline h-4 w-4" aria-label="Share" /> Share.</li>
            <li>Choose <PlusSquare className="inline h-4 w-4" aria-hidden /> <b>Add to Home Screen</b>.</li>
          </ol>
        </PopoverContent>
      </Popover>
    );
  }

  return showStatus ? (
    <p className="text-sm text-muted-foreground">
      Use your browser menu to install (Chrome/Edge: <b>Install app</b> or <b>Add to Home screen</b>). Some browsers, such as Firefox on desktop, cannot install web apps.
    </p>
  ) : null;
}
