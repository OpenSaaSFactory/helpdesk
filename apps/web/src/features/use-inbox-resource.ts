import { useEffect, useState } from "react";
import { ApiError } from "./api";

type Resource<T> = {
  scope: string;
  value?: T;
  failed?: boolean;
};

export function useInboxResource<T>(
  scope: string,
  revision: number,
  load: (signal: AbortSignal) => Promise<T>,
  expire: () => void,
) {
  const [result, setResult] = useState<Resource<T>>({ scope: "" });

  useEffect(() => {
    if (!scope) return;

    const controller = new AbortController();
    void load(controller.signal)
      .then((value) => {
        if (!controller.signal.aborted) setResult({ scope, value });
      })
      .catch((error: unknown) => {
        if (controller.signal.aborted) return;
        if (error instanceof ApiError && error.status === 401) {
          expire();
          return;
        }
        setResult((previous) => ({
          scope,
          value: previous.scope === scope ? previous.value : undefined,
          failed: true,
        }));
      });
    return () => controller.abort();
  }, [scope, revision, load, expire]);

  return {
    value: result.scope === scope ? result.value : undefined,
    failed: result.scope === scope && result.failed,
    loading: Boolean(scope && result.scope !== scope),
  };
}
