import { QueryClient, onlineManager } from '@tanstack/react-query';
import { createSyncStoragePersister } from '@tanstack/query-sync-storage-persister';
import { isPlannerQuery } from './lib/queries';

const DAY = 24 * 60 * 60 * 1000;

// React Query assumes it starts online; tell it when the app opens offline.
if (typeof navigator !== 'undefined') onlineManager.setOnline(navigator.onLine);

export const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      gcTime: 7 * DAY,
      staleTime: 30 * 1000,
      retry: (count) => navigator.onLine && count < 2,
      // While offline, queries pause and keep showing the cached data instead
      // of failing; they refetch automatically when the connection returns.
      networkMode: 'online',
    },
    mutations: {
      networkMode: 'online',
    },
  },
});

export const persistOptions = {
  persister: createSyncStoragePersister({
    storage: typeof window !== 'undefined' ? window.localStorage : undefined,
    key: 'itm-daily-cache',
    throttleTime: 1000,
  }),
  maxAge: 7 * DAY,
  // Bump when cached data shapes change.
  buster: 'planner-v1',
  dehydrateOptions: {
    shouldDehydrateQuery: (query) => query.state.status === 'success' && isPlannerQuery(query.queryKey),
  },
};
