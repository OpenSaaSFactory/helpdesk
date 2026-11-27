import { useCallback, useEffect, useRef, useState } from "react";
import { ApiError } from "./api";
import { useInboxResource } from "./use-inbox-resource";

export type InboxPage<T> = {
  items: T[];
  cursor: string | null;
  unreadCount: number;
};

type Snapshot<T> = { revision: number; pages: InboxPage<T>[]; failedMore: boolean };

export function useInboxPages<T extends { id: string }>(
  scope: string,
  revision: number,
  load: (cursor: string | undefined, signal: AbortSignal) => Promise<InboxPage<T>>,
  expire: () => void,
) {
  const depth = useRef({ scope, count: 1 });
  const loadSnapshot = useCallback(async (signal: AbortSignal): Promise<Snapshot<T>> => {
    const requested = depth.current.scope === scope ? depth.current.count : 1;
    const pages = [await load(undefined, signal)];
    while (pages.length < requested) {
      const cursor = pages.at(-1)?.cursor;
      if (!cursor) break;
      try {
        pages.push(await load(cursor, signal));
      } catch (error) {
        if (signal.aborted || (error instanceof ApiError && error.status === 401)) throw error;
        return { revision, pages, failedMore: true };
      }
    }
    return { revision, pages, failedMore: false };
  }, [load, revision, scope]);
  const snapshot = useInboxResource(scope, revision, loadSnapshot, expire);
  const [more, setMore] = useState<{ base: Snapshot<T>; pages: InboxPage<T>[] }>();
  const [pending, setPending] = useState<Snapshot<T>>();
  const [failedPage, setFailedPage] = useState<Snapshot<T>>();
  const request = useRef<AbortController | null>(null);
  const pages = more?.base === snapshot.value ? more?.pages ?? [] : snapshot.value?.pages ?? [];
  const cursor = pages.at(-1)?.cursor;
  const items = new Map<string, T>();
  for (const page of pages) {
    for (const item of page.items) if (!items.has(item.id)) items.set(item.id, item);
  }

  useEffect(() => {
    if (depth.current.scope !== scope) depth.current = { scope, count: 1 };
    return () => request.current?.abort();
  }, [scope, revision, load]);

  async function loadMore() {
    const base = snapshot.value;
    if (!base || base.revision !== revision || !cursor || (request.current && !request.current.signal.aborted)) return;

    const controller = new AbortController();
    request.current = controller;
    setPending(base);
    setFailedPage(undefined);
    try {
      const page = await load(cursor, controller.signal);
      if (!controller.signal.aborted) {
        depth.current = { scope, count: pages.length + 1 };
        setMore({ base, pages: [...pages, page] });
      }
    } catch (error) {
      if (controller.signal.aborted) return;
      if (error instanceof ApiError && error.status === 401) expire();
      else setFailedPage(base);
    } finally {
      if (request.current === controller) {
        request.current = null;
        setPending(undefined);
      }
    }
  }

  return {
    items: [...items.values()],
    unreadCount: pages[0]?.unreadCount,
    loading: snapshot.loading,
    failed: snapshot.failed,
    canLoadMore: Boolean(cursor && !snapshot.failed),
    loadingMore: Boolean(snapshot.value && (snapshot.value === pending || snapshot.value.revision !== revision)),
    failedMore: Boolean(snapshot.value &&
      (snapshot.value === failedPage || (snapshot.value.failedMore && snapshot.value !== more?.base))),
    loadMore,
  };
}
