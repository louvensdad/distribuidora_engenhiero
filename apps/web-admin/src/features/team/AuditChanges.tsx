import { useState } from "react";
import { api } from "../../api/http";
import { formatMoney } from "../../app/format";

/** Nomes de campos comuns do histórico (o resto aparece com a chave legível). Mesmo dicionário do app do patrão. */
const KEY_LABELS: Record<string, string> = {
  before: "Antes", after: "Depois", amount: "Valor", state: "Situação", reason: "Motivo", note: "Observação", kind: "Tipo",
  order: "Pedido", trip: "Viagem", odometer: "Odômetro", difference: "Diferença", cash_declared: "Dinheiro entregue",
  cash_expected: "Dinheiro a prestar", competence: "Competência", format: "Formato", from: "De", to: "Até", branch: "Unidade",
  requested_action: "Pedido ao escritório", complete: "Completa", with_payment: "Com pagamento", counted: "Contado",
  expected: "Esperado", total: "Total", title: "Título", target: "Meta", metric: "Indicador", name: "Nome", price: "Preço",
  previous_price: "Preço anterior", method: "Meio", unit: "Unidade de medida", liters: "Litros", plate: "Placa",
  template: "Modelo de acesso", fields_changed: "Campos alterados", opening_float: "Fundo de abertura", paid_with: "Pago com",
  number: "Número",
};
const MONEY = new Set(["amount", "cash_declared", "cash_expected", "difference", "total", "price", "previous_price", "counted",
  "expected", "opening_float", "net", "discount", "opening_balance"]);

const keyLabel = (k: string) => KEY_LABELS[k] ?? k.replaceAll("_", " ");

function show(v: unknown): string {
  if (v === null || v === undefined) return "—";
  if (v === true) return "sim";
  if (v === false) return "não";
  if (Array.isArray(v)) return v.length === 0 ? "—" : v.map(show).join(", ");
  if (typeof v === "object") return Object.entries(v as Record<string, unknown>).map(([k, x]) => `${keyLabel(k)}: ${show(x)}`).join("; ");
  return String(v);
}

/** "O que mudou" em linhas: antes → depois quando o registro traz os dois; dinheiro em R$; sensível já vem "•••" do servidor. */
export function changeRows(changes: unknown): [string, string][] {
  if (changes === null || typeof changes !== "object" || Array.isArray(changes)) return [["Registro", show(changes)]];
  const m = changes as Record<string, unknown>;
  const rows: [string, string][] = [];
  if ("before" in m && "after" in m) rows.push(["Antes → depois", `${show(m.before)} → ${show(m.after)}`]);
  for (const [k, v] of Object.entries(m)) {
    if (rows.length > 0 && (k === "before" || k === "after")) continue;
    rows.push([keyLabel(k), MONEY.has(k) && typeof v === "string" && /^-?\d+(\.\d+)?$/.test(v) ? formatMoney(v) : show(v)]);
  }
  return rows;
}

interface Detail { changes: unknown; masked_fields: string[] }

/**
 * Redesign v2 (desenho web-historico, "Ver antes e depois"): o detalhe do movimento só é buscado ao abrir; o servidor
 * exige a permissão de histórico e mascara o que a pessoa não pode ver.
 */
export function AuditChanges({ id }: { id: string }) {
  const [state, setState] = useState<{ kind: "idle" | "loading" | "error" } | { kind: "ready"; d: Detail }>({ kind: "idle" });
  return (
    <details className="audit-changes" onToggle={(e) => {
      if (!(e.currentTarget as HTMLDetailsElement).open || state.kind !== "idle") return;
      setState({ kind: "loading" });
      api.get<Detail>(`/api/v1/audit-events/${id}`).then(({ data }) => setState({ kind: "ready", d: data }), () => setState({ kind: "error" }));
    }}>
      <summary>O que mudou</summary>
      {state.kind === "loading" && <p className="muted small">Carregando…</p>}
      {state.kind === "error" && <p className="field-error" role="alert">Não foi possível carregar o detalhe deste movimento.</p>}
      {state.kind === "ready" && (state.d.changes === null || state.d.changes === undefined
        ? <p className="muted small">Sem detalhes registrados.</p>
        : (
          <>
            <dl className="kv">
              {changeRows(state.d.changes).map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}
            </dl>
            {state.d.masked_fields.length > 0 && (
              <p className="muted small">Ocultos pela sua permissão de campos: {state.d.masked_fields.join(", ")}</p>
            )}
          </>
        ))}
    </details>
  );
}
