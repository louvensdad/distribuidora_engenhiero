import { api } from "./http";

/**
 * Atualização automática (ADR-033): enquanto houver tela "ao vivo" montada e a aba estiver visível, consulta a marca de
 * alteração da empresa a cada 3 s. A marca não diz o que mudou; quando muda, cada tela recarrega os próprios dados pelos
 * endpoints de sempre (mesma autorização). Falha de rede só adia — a tela continua com o que já mostrava.
 */
export const LIVE_INTERVAL_MS = 3000;

type Listener = () => void;
const listeners = new Set<Listener>();
let mark: string | null = null;
let timer: ReturnType<typeof setInterval> | null = null;
let inFlight = false;

async function poll() {
  if (inFlight || typeof document === "undefined" || document.visibilityState !== "visible") return;
  inFlight = true;
  try {
    const { data } = await api.get<{ watermark: string }>("/api/v1/changes");
    const changed = mark !== null && data.watermark !== mark;
    mark = data.watermark;
    if (changed) listeners.forEach((l) => l());
  } catch {
    // sem conexão ou sessão expirada: a próxima consulta tenta de novo; a tela trata 401 na própria carga
  } finally {
    inFlight = false;
  }
}

const onVisible = () => { if (document.visibilityState === "visible") void poll(); };

export function subscribeChanges(l: Listener): () => void {
  listeners.add(l);
  if (!timer) {
    void poll();
    timer = setInterval(() => void poll(), LIVE_INTERVAL_MS);
    document.addEventListener("visibilitychange", onVisible);
  }
  return () => {
    listeners.delete(l);
    if (listeners.size === 0 && timer) {
      clearInterval(timer);
      timer = null;
      mark = null;
      document.removeEventListener("visibilitychange", onVisible);
    }
  };
}
