import { useCallback, useEffect, useState } from "react";
import { ApiError, api } from "./http";
import { subscribeChanges } from "./liveChanges";

export type Resource<T> =
  | { status: "loading" }
  | { status: "forbidden" }
  | { status: "error"; error: ApiError }
  | { status: "ready"; data: T; etag: string | null };

/**
 * GET com estados explícitos de carregando, erro e sem permissão. Cancela ao trocar de URL. Com `live`, recarrega em
 * silêncio quando a empresa tem mudança confirmada (ADR-033): os dados na tela só são trocados quando chega a resposta
 * nova, e uma falha nessa recarga mantém o que já estava.
 */
export function useResource<T>(path: string | null, opts?: { live?: boolean }): [Resource<T>, () => void] {
  const [state, setState] = useState<Resource<T>>({ status: "loading" });
  const [tick, setTick] = useState(0);
  const reload = useCallback(() => setTick((t) => t + 1), []);
  const live = opts?.live ?? false;

  useEffect(() => {
    if (!path) return;
    const ctl = new AbortController();
    setState({ status: "loading" });
    api
      .get<T>(path, ctl.signal)
      .then((r) => setState({ status: "ready", data: r.data, etag: r.etag }))
      .catch((e: unknown) => {
        if (ctl.signal.aborted) return;
        if (e instanceof ApiError && e.status === 403) setState({ status: "forbidden" });
        else setState({ status: "error", error: e instanceof ApiError ? e : new ApiError({ status: 0, code: "UNKNOWN" }) });
      });
    return () => ctl.abort();
  }, [path, tick]);

  useEffect(() => {
    if (!path || !live) return;
    let ctl: AbortController | null = null;
    const unsubscribe = subscribeChanges(() => {
      ctl?.abort();
      const mine = new AbortController();
      ctl = mine;
      api.get<T>(path, mine.signal)
        .then((r) => { if (!mine.signal.aborted) setState({ status: "ready", data: r.data, etag: r.etag }); })
        .catch((e: unknown) => {
          if (mine.signal.aborted) return;
          if (e instanceof ApiError && e.status === 403) setState({ status: "forbidden" }); // acesso retirado: some da tela
          // demais falhas (rede, servidor): mantém o que já estava na tela
        });
    });
    return () => { unsubscribe(); ctl?.abort(); };
  }, [path, live]);

  return [state, reload];
}
