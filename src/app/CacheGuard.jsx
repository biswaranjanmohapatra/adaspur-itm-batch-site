import { useEffect, useRef } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useAuth } from '@/contexts/AuthContext';

/** Drops cached planner data when the user signs out or another user signs in. */
export default function CacheGuard() {
  const { user, isLoading } = useAuth();
  const qc = useQueryClient();
  const previous = useRef(undefined);
  const uid = user?.id ?? null;

  useEffect(() => {
    if (isLoading) return;
    if (previous.current !== undefined && previous.current !== uid) {
      qc.clear();
    } else if (previous.current === undefined && uid === null) {
      // Signed out on load: nothing personal should stay on the device.
      qc.removeQueries({ predicate: (q) => typeof q.queryKey[0] === 'string' && q.queryKey.length > 1 });
    }
    previous.current = uid;
  }, [uid, isLoading, qc]);

  return null;
}
