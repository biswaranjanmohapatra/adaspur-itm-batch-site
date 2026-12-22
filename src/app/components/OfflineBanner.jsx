import { WifiOff } from 'lucide-react';
import { useOnlineStatus } from '../lib/pwa';

export default function OfflineBanner() {
  const online = useOnlineStatus();
  if (online) return null;
  return (
    <div role="status" className="flex items-center gap-2 bg-amber-500 px-4 py-2 text-sm font-medium text-amber-950">
      <WifiOff className="h-4 w-4" aria-hidden />
      You are offline. Showing your last synced data; changes need a connection.
    </div>
  );
}
