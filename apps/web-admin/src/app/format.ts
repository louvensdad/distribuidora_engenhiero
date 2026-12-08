// Datas no fuso comercial da empresa (America/Sao_Paulo), independentemente do fuso do computador.
const DT = new Intl.DateTimeFormat("pt-BR", { timeZone: "America/Sao_Paulo", dateStyle: "short", timeStyle: "short" });
export const formatDateTime = (iso: string) => DT.format(new Date(iso));

// ---- Quantidades e dinheiro (texto decimal do servidor; nunca recalculados no cliente) ----
const UNIT_PLURAL: Record<string, [string, string]> = {
  UNIDADE: ["unidade", "unidades"], DUZIA: ["dúzia", "dúzias"], FEIXE: ["feixe", "feixes"], MACO: ["maço", "maços"],
  CAIXA: ["caixa", "caixas"], SACO: ["saco", "sacos"], KG: ["kg", "kg"], TONELADA: ["tonelada", "toneladas"],
  // As pilhas de cana do cliente (1 dúzia cortada em 2, 3 ou 4 pedaços; ADR-045).
  CANA_DOIS: ["cana de 2", "canas de 2"], CANA_TRES: ["cana de 3", "canas de 3"], CANA_QUATRO: ["cana de 4", "canas de 4"],
};
export const UNITS = Object.keys(UNIT_PLURAL);
/** Medidas só de venda: a cana chega bruta, por dúzia; pilha só existe depois de limpa e cortada (ADR-045). */
export const SALE_ONLY_UNITS = new Set(["CANA_DOIS", "CANA_TRES", "CANA_QUATRO"]);
export const unitLabel = (unit: string, qty?: string) => {
  const [one, many] = UNIT_PLURAL[unit] ?? [unit, unit];
  return qty !== undefined && Math.abs(Number(qty)) === 1 ? one : many;
};
/** Formata decimal em texto sem passar por float para dinheiro: só troca separadores. */
export function formatDecimal(value: string | null | undefined): string {
  if (value == null) return "—";
  const neg = value.startsWith("-");
  const [int, frac] = (neg ? value.slice(1) : value).split(".");
  const grouped = (int ?? "0").replace(/\B(?=(\d{3})+(?!\d))/g, ".");
  return (neg ? "−" : "") + grouped + (frac ? "," + frac : "");
}
export const formatQty = (value: string, unit: string) => `${formatDecimal(value)} ${unitLabel(unit, value)}`;
export function formatMoney(value: string | null | undefined): string {
  if (value == null) return "—";
  const [int, frac = "00"] = value.replace("-", "").split(".");
  return (value.startsWith("-") ? "−" : "") + "R$ " + formatDecimal(int ?? "0") + "," + frac.padEnd(2, "0").slice(0, 2);
}

/**
 * Texto digitado → decimal do contrato; vazio → null. Vírgula é sempre o separador decimal (pt-BR, "1.234,5").
 * Sem vírgula, ponto seguido de grupos de 3 dígitos é milhar ("45.200" = 45200); senão é decimal ("12.5").
 */
export function toDecimal(v: string): string | null {
  const t = v.trim().replace(/\s/g, "");
  if (!t) return null;
  if (t.includes(",")) return t.replace(/\./g, "").replace(",", ".");
  return /^\d{1,3}(\.\d{3})+$/.test(t) ? t.replace(/\./g, "") : t;
}

// ---- Datas civis no fuso comercial (America/Sao_Paulo), nunca pelo UTC do navegador ----
const ISO_BR = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit" });
/** Hoje (AAAA-MM-DD) em São Paulo — às 22h de Brasília o UTC já é o dia seguinte. */
export const todayBr = (now: Date = new Date()) => ISO_BR.format(now);
/** Primeiro dia do mês (AAAA-MM-01) em São Paulo, deslocado em meses. */
export function monthStartBr(offset = 0, now: Date = new Date()): string {
  const [y, m] = todayBr(now).split("-").map(Number);
  const d = new Date(Date.UTC(y!, m! - 1 + offset, 1));
  return d.toISOString().slice(0, 10);
}
