import { useState } from "react";
import { Link } from "react-router";
import { ApiError, api } from "../../api/http";
import type { AiQuestion, AiSettings, AiStatus } from "../../api/types";
import { useResource } from "../../api/useResource";
import { formatDateTime, monthStartBr } from "../../app/format";
import { Field, FormError, fieldError } from "../../components/Form";
import { EmptyState, ErrorState, ForbiddenState, LoadingState } from "../../components/States";
import { brDate } from "../finance/financeLabels";

const asError = (e: unknown) => (e instanceof ApiError ? e : new ApiError({ status: 0, code: "UNKNOWN" }));
const STATE_LABEL: Record<AiQuestion["state"], [string, string]> = {
  RUNNING: ["Em andamento", "badge-muted"], ANSWERED: ["Respondida", "badge-ok"], FAILED: ["Falhou", "badge-error"],
  REFUSED: ["Recusada pelo provedor", "badge-warn"], LIMIT_REACHED: ["Etapas demais", "badge-warn"],
};
const CLIENT_LABEL: Record<string, string> = { "engenheiro-web": "site", "engenheiro-gestao": "app Patrão" };
const lastDay = (iso: string) => {
  const d = new Date(iso + "T12:00:00Z");
  d.setUTCDate(d.getUTCDate() - 1);
  return d.toISOString().slice(0, 10);
};

const PROVIDER_LABEL: Record<string, string> = { deepseek: "DeepSeek", anthropic: "Claude (Anthropic)", teste: "Teste" };
const SUGGESTIONS = ["Como está a empresa?", "Qual foi o lucro deste mês?", "Quem está devendo?", "O que vence esta semana?",
  "Pedidos em aberto", "Produto mais vendido do mês", "Quem mais compra?", "Gastos por categoria do mês passado",
  "O que está esperando aprovação?", "Quanto tem em estoque hoje?", "Compare com o mês passado", "Como faço para dar desconto?"];

/**
 * F15/ADR-034 — IA da gestão em forma de conversa. Com chave de IA ativa responde a IA externa; sem ela, o assistente
 * interno do sistema (mesmas consultas e permissões, sem custo). O dono configura provedor, chave e orçamento aqui.
 */
export function AiPage() {
  const [status, reloadStatus] = useResource<AiStatus>("/api/v1/ai/status");
  const [history, reloadHistory] = useResource<{ items: AiQuestion[] }>("/api/v1/ai/questions");
  const [chat, setChat] = useState<AiQuestion[]>([]);
  const [configuring, setConfiguring] = useState(false);
  const [question, setQuestion] = useState("");
  if (status.status === "loading") return <LoadingState />;
  if (status.status === "forbidden") return <ForbiddenState />;
  if (status.status === "error") return <ErrorState error={status.error} onRetry={reloadStatus} />;
  const s = status.data;
  const external = s.answers_with === "IA_EXTERNA";
  return (
    <section className="page" aria-labelledby="titulo-ia">
      <header className="page-head">
        <div>
          <h1 id="titulo-ia">IA da gestão</h1>
          <p className="muted">Responde com os números calculados pelo sistema e só com o que você tem permissão de ver. Apenas consulta: não paga, não emite nota, não altera estoque nem acessos.</p>
        </div>
        {s.can_configure && (
          <button type="button" className="btn" aria-expanded={configuring} onClick={() => setConfiguring(!configuring)}>
            {configuring ? "Fechar configuração" : "Configurar IA"}
          </button>
        )}
      </header>
      <div className={`notice ${external ? "notice-ok" : "state-warning"}`} role="status" aria-label="Situação da IA">
        <strong>{external ? `IA ativa — ${PROVIDER_LABEL[s.provider ?? ""] ?? s.provider}` : "Assistente interno ativo (sem IA externa)"}</strong>
        <p>{external ? s.message : `${s.message} Ele entende resultado, despesas, veículos, estoque, contador, metas, aprovações e "como faço…".`}</p>
        {s.provider && (
          <p className="muted small">
            {s.model ? <>Modelo {s.model} ({s.provider}) · </> : null}
            Orçamento do mês US$ {s.budget_usd} · gasto US$ {s.spent_usd} · disponível US$ {s.remaining_usd} · suas perguntas à IA hoje {s.used_today} de {s.daily_limit}
          </p>
        )}
      </div>
      {configuring && <SettingsPanel onSaved={() => { reloadStatus(); }} />}
      <section className="card" aria-label="Conversa">
        {chat.length === 0
          ? <p className="muted">Pergunte em português, do seu jeito. Exemplos:</p>
          : <div className="chat-log">{chat.map((q) => <AnswerCard key={q.id} q={q} />)}</div>}
        {chat.length === 0 && (
          <div className="chips" aria-label="Sugestões">
            {SUGGESTIONS.map((x) => <button key={x} type="button" className="chip" onClick={() => setQuestion(x)}>{x}</button>)}
          </div>
        )}
        <AskForm external={external} question={question} setQuestion={setQuestion}
          onAnswered={(q) => { setChat((c) => [...c, q]); reloadStatus(); reloadHistory(); }} />
      </section>
      <h2 className="h3">Minhas perguntas</h2>
      {history.status === "loading" && <LoadingState />}
      {history.status === "error" && <ErrorState error={history.error} onRetry={reloadHistory} />}
      {history.status === "ready" && (history.data.items.length === 0
        ? <EmptyState title="Nenhuma pergunta ainda" />
        : <ul className="timeline">{history.data.items.map((q) => (
          <li key={q.id}>
            <button type="button" className="btn btn-small" onClick={() => setChat((c) => c.some((x) => x.id === q.id) ? c : [...c, q])}>{q.question}</button>
            <span className="muted small"> {formatDateTime(q.created_at)} · {STATE_LABEL[q.state][0]} · {q.provider === "interno" ? "assistente interno" : "IA"} · pelo {CLIENT_LABEL[q.client_id] ?? q.client_id}</span>
          </li>))}</ul>)}
    </section>
  );
}

function AskForm({ external, question, setQuestion, onAnswered }: {
  external: boolean; question: string; setQuestion: (v: string) => void; onAnswered: (q: AiQuestion) => void;
}) {
  const [from, setFrom] = useState(monthStartBr(0));
  const [to, setTo] = useState(lastDay(monthStartBr(1)));
  const [internalOnly, setInternalOnly] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ApiError | null>(null);
  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!question.trim()) return;
    setBusy(true);
    setError(null);
    try {
      const r = await api.post<AiQuestion>("/api/v1/ai/questions",
        { question: question.trim(), from, to, mode: internalOnly ? "interno" : "auto" });
      onAnswered(r.data);
      setQuestion("");
    } catch (err) {
      setError(asError(err));
    } finally {
      setBusy(false);
    }
  };
  return (
    <form onSubmit={submit} aria-label="Perguntar">
      <Field label="Pergunta" id="ia-pergunta">
        <textarea id="ia-pergunta" value={question} maxLength={2000} rows={2} onChange={(e) => setQuestion(e.target.value)}
          placeholder="Ex.: Quanto gastei com combustível este mês? Como faço para fechar o caixa?" />
      </Field>
      <details>
        <summary className="muted small">Período padrão (quando a pergunta não diz)</summary>
        <div className="form-grid">
          <Field label="De" id="ia-de"><input id="ia-de" type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></Field>
          <Field label="Até (inclusive)" id="ia-ate"><input id="ia-ate" type="date" value={to} onChange={(e) => setTo(e.target.value)} /></Field>
        </div>
      </details>
      {external && (
        <label className="chip"><input type="checkbox" checked={internalOnly} onChange={(e) => setInternalOnly(e.target.checked)} /> Usar só o assistente interno (sem custo)</label>
      )}
      <FormError error={error} />
      <button className="btn btn-primary" type="submit" disabled={busy || !question.trim()}>{busy ? "Consultando…" : "Perguntar"}</button>
    </form>
  );
}

/** ADR-034 — só o dono: provedor, chave (testada antes de salvar, nunca mostrada de volta) e orçamento mensal. */
function SettingsPanel({ onSaved }: { onSaved: () => void }) {
  const [res, reload] = useResource<AiSettings>("/api/v1/ai/settings");
  const [provider, setProvider] = useState<string | null>(null);
  const [key, setKey] = useState("");
  const [budget, setBudget] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ApiError | null>(null);
  const [saved, setSaved] = useState<string | null>(null);
  if (res.status === "loading") return <LoadingState />;
  if (res.status === "forbidden") return <ForbiddenState />;
  if (res.status === "error") return <ErrorState error={res.error} onRetry={reload} />;
  const st = res.data;
  const prov = provider ?? st.provider;
  const run = async (fn: () => Promise<unknown>, ok: string) => {
    setBusy(true);
    setError(null);
    setSaved(null);
    try {
      await fn();
      setKey("");
      setSaved(ok);
      reload();
      onSaved();
    } catch (err) {
      setError(asError(err));
    } finally {
      setBusy(false);
    }
  };
  const submit = (e: React.FormEvent) => {
    e.preventDefault();
    void run(() => api.put("/api/v1/ai/settings", { provider: prov, api_key: key.trim() || null, budget_usd: (budget ?? st.budget_usd).replace(",", ".") }),
      key.trim() ? "Chave conferida com o provedor e salva." : "Configuração salva.");
  };
  return (
    <form className="card form-grid" onSubmit={submit} aria-label="Configurar IA" autoComplete="off">
      <h2 className="h3 span-2">Configurar IA</h2>
      <p className="muted span-2">
        Chave atual: {st.key_set ? <>•••• {st.key_hint} (cadastrada no sistema{st.updated_by_name ? ` por ${st.updated_by_name}` : ""})</>
          : st.key_source === "SERVIDOR" ? "a do servidor (variável de ambiente)" : "nenhuma — quem responde é o assistente interno"}.
        A chave é testada com o provedor antes de salvar, fica cifrada no servidor e nunca é mostrada de novo.
      </p>
      {!st.can_store && <p className="notice state-warning span-2">Este servidor não tem o segredo de cifra configurado: o cadastro de chave pelo sistema está indisponível (peça ao suporte).</p>}
      <Field label="Provedor" id="ia-prov" error={fieldError(error, "provider")}>
        <select id="ia-prov" value={prov} onChange={(e) => setProvider(e.target.value)}>
          {st.providers.map((p) => <option key={p} value={p}>{PROVIDER_LABEL[p] ?? p}</option>)}
        </select>
      </Field>
      <Field label="Orçamento mensal (US$)" id="ia-orc" hint="Zero desliga a IA externa; o assistente interno continua." error={fieldError(error, "budget_usd")}>
        <input id="ia-orc" className="money" inputMode="decimal" value={budget ?? st.budget_usd} onChange={(e) => setBudget(e.target.value)} />
      </Field>
      <div className="span-2">
        <Field label={st.key_set ? "Nova chave (deixe em branco para manter)" : "Chave do provedor"} id="ia-chave" error={fieldError(error, "api_key")}
          hint={prov !== st.provider && st.key_set ? "Trocar de provedor sem chave nova apaga a chave atual." : undefined}>
          <input id="ia-chave" type="password" autoComplete="new-password" spellCheck={false} value={key} onChange={(e) => setKey(e.target.value)} disabled={!st.can_store} />
        </Field>
      </div>
      <FormError error={error} />
      {saved && <p className="notice notice-ok span-2" role="status">{saved}</p>}
      <div className="actions span-2">
        {st.key_set && <button type="button" className="btn btn-ghost" disabled={busy}
          onClick={() => { if (window.confirm("Apagar a chave cadastrada? A IA externa para e o assistente interno passa a responder.")) void run(() => api.post("/api/v1/ai/settings/key-removal", undefined), "Chave apagada."); }}>Apagar chave</button>}
        <button className="btn btn-primary" type="submit" disabled={busy}>{busy ? "Conferindo…" : key.trim() ? "Testar e salvar" : "Salvar"}</button>
      </div>
    </form>
  );
}

export function AnswerCard({ q }: { q: AiQuestion }) {
  const [label, cls] = STATE_LABEL[q.state];
  return (
    <article className="card" aria-label="Resposta da IA">
      <p className="chat-question"><strong>Você:</strong> {q.question}</p>
      <span className={`badge ${cls}`}>{label}</span> <span className="badge badge-muted">{q.provider === "interno" ? "Assistente interno" : "IA"}</span>
      {q.answer ? <p style={{ whiteSpace: "pre-wrap" }}>{q.answer}</p>
        : <p>Sem resposta{q.error_code ? ` (${q.error_code})` : ""}. Nenhum dado foi alterado.</p>}
      <dl className="kv small">
        <dt>Período</dt><dd>{brDate(q.from)} a {brDate(q.to)} (fuso de São Paulo)</dd>
        <dt>Dados até</dt><dd>{formatDateTime(q.cutoff_at)}</dd>
        <dt>Consultas feitas</dt><dd>{q.tools.length === 0 ? "nenhuma" : q.tools.map((t) => `${t.label}${t.ok ? "" : ` (${t.error === "SEM_PERMISSAO" ? "sem permissão" : t.error})`}`).join(" · ")}</dd>
        {q.provider === "interno"
          ? <><dt>Quem respondeu</dt><dd>Assistente interno do sistema · sem custo · nada saiu do servidor</dd></>
          : <><dt>Modelo e custo</dt><dd>{q.model ?? "—"} · US$ {q.cost_usd} · {q.input_tokens + q.output_tokens} tokens{q.latency_ms != null ? ` · ${(q.latency_ms / 1000).toFixed(1)} s` : ""}</dd></>}
      </dl>
      {q.limitations.length > 0 && (
        <div className="notice" role="note" aria-label="Limitações">
          <strong>O que faltou ou ficou de fora</strong>
          <ul>{q.limitations.map((l) => <li key={l}>{l}</li>)}</ul>
        </div>
      )}
      {q.sources.length > 0 && (
        <div aria-label="Fontes">
          <strong>Fontes (abra para conferir)</strong>
          <ul>{q.sources.map((s) => <li key={s.href + s.label}><Link to={s.href}>{s.label}</Link></li>)}</ul>
        </div>
      )}
    </article>
  );
}
