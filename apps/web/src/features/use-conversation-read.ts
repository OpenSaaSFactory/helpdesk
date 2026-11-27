import { type RefObject, useEffect, useRef } from "react";
import { api, ApiError, type Message } from "./api";

export function useConversationRead({
  active, area, messages, lastReadId, path, token, expire, onRead,
}: {
  active: boolean;
  area: RefObject<HTMLDivElement | null>;
  messages?: Message[];
  lastReadId?: string | null;
  path: string;
  token: string;
  expire: () => void;
  onRead: () => void;
}) {
  const confirmedPosition = useRef(0);
  const pending = useRef(false);

  useEffect(() => {
    const messageArea = area.current;
    if (!active || !messageArea || !messages) return;

    const root = messageArea;
    const positions = new Map(messages.map(({ id, position }) => [id, position ?? 0]));
    const currentRead = lastReadId ? positions.get(lastReadId) ?? 0 : 0;
    const candidates = new Map<Element, { id: string; position: number }>();
    for (const element of root.querySelectorAll<HTMLElement>("[data-read-candidate]")) {
      const id = element.dataset.readCandidate;
      const position = id ? positions.get(id) ?? 0 : 0;
      if (id && position > currentRead) candidates.set(element, { id, position });
    }

    const visible = new Set<Element>();
    let stopped = false;
    let retryTimer: number | undefined;
    let retryAttempt = 0;

    function checkVisible() {
      if (stopped || document.visibilityState !== "visible" || pending.current || retryTimer !== undefined) return;

      let freshest: { id: string; position: number } | undefined;
      const threshold = Math.max(currentRead, confirmedPosition.current);
      const bounds = root.getBoundingClientRect();
      for (const element of visible) {
        const candidate = candidates.get(element);
        if (!candidate || candidate.position <= (freshest?.position ?? threshold)) continue;

        const bubble = element.getBoundingClientRect();
        if (bubble.bottom > Math.max(0, bounds.top) && bubble.top < Math.min(window.innerHeight, bounds.bottom)) {
          freshest = candidate;
        }
      }
      if (!freshest) return;

      const target = freshest;
      pending.current = true;
      void api(path + "/read", { token, method: "PATCH", body: { message_id: target.id } })
        .then(() => {
          confirmedPosition.current = Math.max(confirmedPosition.current, target.position);
          onRead();
        })
        .catch((error: unknown) => {
          if (error instanceof ApiError && error.status === 401) {
            expire();
            return;
          }
          const retryable = !(error instanceof ApiError) || error.status === 429 || error.status >= 500;
          if (retryable && !stopped && retryAttempt < 3) {
            retryTimer = window.setTimeout(() => {
              retryTimer = undefined;
              checkVisible();
            }, 1000 * 2 ** retryAttempt);
            retryAttempt += 1;
          }
        })
        .finally(() => {
          pending.current = false;
        });
    }

    const observer = new IntersectionObserver((entries) => {
      for (const entry of entries) {
        if (entry.intersectionRect.height > 0 && entry.intersectionRect.width > 0) visible.add(entry.target);
        else visible.delete(entry.target);
      }
      checkVisible();
    }, { root, threshold: [0, 0.01] });
    for (const candidate of candidates.keys()) observer.observe(candidate);
    document.addEventListener("visibilitychange", checkVisible);

    return () => {
      stopped = true;
      window.clearTimeout(retryTimer);
      observer.disconnect();
      document.removeEventListener("visibilitychange", checkVisible);
    };
  }, [active, area, expire, lastReadId, messages, onRead, path, token]);
}
