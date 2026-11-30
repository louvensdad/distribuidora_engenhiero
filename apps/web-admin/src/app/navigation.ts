// Barra lateral do site (redesign v2, ADR-036 item 4; PROMPT_MESTRE do pacote): 16 itens. Cada item agrupa as subseções
// que já existiam, com as MESMAS rotas (links profundos e testes continuam valendo). Cada subseção declara a capacidade
// exigida; item sem nenhuma subseção permitida não aparece. Rotas que o pacote não lista (Produtos, Open Finance,
// Integrações, Cargos, Folgas, Unidades, Ranking de clientes, Fechamento) ficam dentro do item correspondente.

export interface SubTab {
  id: string;
  label: string;
  path: string;
  /** Basta uma destas capacidades. Vazio = qualquer pessoa que entrou no site (o servidor filtra o conteúdo). */
  anyOf: string[];
  /** Fase do roteiro que entrega a função; ausente = implementada. */
  pendingPhase?: string;
}

export interface Tab {
  id: string;
  label: string;
  icon: string;
  path: string;
  subtabs: SubTab[];
}

/** Quem vê a página Configurações (índice dos ajustes que já existem). */
export const SETTINGS_CAPS = ["admin", "invoices.view", "payments.confirm", "company_cash.view", "ai.view", "permissions.view"];

/** Quem decide algo em algum módulo (a central só mostra o que cada um pode decidir; o servidor filtra). */
export const APPROVERS = ["taxes.approve", "payroll.approve", "inventory.losses.approve", "expenses.approve", "fuel.approve",
  "payments.confirm", "reports.reopen_period", "users.edit_draft", "admin"];

export const TABS: Tab[] = [
  {
    id: "overview", label: "Visão geral", icon: "dashboard", path: "/overview",
    subtabs: [{ id: "summary", label: "Resumo", path: "/overview", anyOf: ["dashboard.view"] }],
  },
  {
    id: "central", label: "Central", icon: "approve", path: "/overview/sectors",
    subtabs: [
      { id: "sectors", label: "Setores", path: "/overview/sectors", anyOf: ["dashboard.view", "audit.view"] },
      { id: "approvals", label: "Aprovações", path: "/overview/approvals", anyOf: APPROVERS },
    ],
  },
  {
    id: "orders", label: "Pedidos", icon: "order", path: "/sales/orders",
    subtabs: [{ id: "orders", label: "Pedidos", path: "/sales/orders", anyOf: ["orders.pickup.view", "orders.delivery.view"] }],
  },
  {
    id: "customers", label: "Clientes", icon: "users", path: "/sales/customers",
    subtabs: [
      { id: "customers", label: "Clientes", path: "/sales/customers", anyOf: ["customers.view"] },
      { id: "ranking", label: "Ranking de clientes", path: "/reports/customers", anyOf: ["reports.view"] },
    ],
  },
  {
    id: "suppliers", label: "Fornecedores", icon: "supplier", path: "/operation/suppliers",
    subtabs: [
      { id: "suppliers", label: "Fornecedores", path: "/operation/suppliers", anyOf: ["suppliers.view"] },
      { id: "receipts", label: "Recebimentos", path: "/operation/receipts", anyOf: ["inventory.receipts.view"] },
    ],
  },
  {
    id: "stock", label: "Estoque", icon: "inventory", path: "/operation/stock",
    subtabs: [
      { id: "stock", label: "Estoque", path: "/operation/stock", anyOf: ["inventory.stock.view"] },
      { id: "products", label: "Produtos", path: "/operation/products", anyOf: ["catalog.view"] },
    ],
  },
  {
    id: "deliveries", label: "Entregas", icon: "truck", path: "/operation/trips",
    subtabs: [{ id: "trips", label: "Viagens", path: "/operation/trips", anyOf: ["trips.view"] }],
  },
  {
    id: "fleet", label: "Frota", icon: "car", path: "/operation/fleet",
    subtabs: [{ id: "fleet", label: "Veículos", path: "/operation/fleet", anyOf: ["vehicles.view"] }],
  },
  {
    id: "finance", label: "Financeiro", icon: "wallet", path: "/finance/cash",
    subtabs: [
      { id: "cash", label: "Caixa e contas", path: "/finance/cash", anyOf: ["company_cash.view"] },
      { id: "closing", label: "Resultado e fechamento", path: "/finance/closing", anyOf: ["reports.view"] },
      { id: "expenses", label: "Despesas", path: "/finance/expenses", anyOf: ["expenses.view"] },
      { id: "payables", label: "Contas a pagar", path: "/finance/payables", anyOf: ["expenses.view"] },
      { id: "receivables", label: "Contas a receber", path: "/finance/receivables", anyOf: ["payments.view", "expenses.view"] },
      { id: "openfinance", label: "Open Finance", path: "/finance/open-finance", anyOf: ["company_cash.view"] },
      { id: "mycash", label: "Caixa do turno", path: "/finance/my-cash", anyOf: ["own_cash.view", "admin"] },
    ],
  },
  {
    id: "accounting", label: "Contabilidade", icon: "tax", path: "/finance/taxes",
    subtabs: [
      { id: "taxes", label: "Guias", path: "/finance/taxes", anyOf: ["taxes.view"] },
      { id: "payroll", label: "Folha", path: "/finance/payroll", anyOf: ["payroll.view"] },
      { id: "invoices", label: "Notas fiscais", path: "/finance/invoices", anyOf: ["invoices.view"] },
      { id: "documents", label: "Documentos", path: "/finance/documents", anyOf: ["documents.view"] },
    ],
  },
  {
    id: "reports", label: "Relatórios", icon: "report", path: "/reports",
    subtabs: [
      { id: "report", label: "Relatório completo", path: "/reports", anyOf: ["reports.view"] },
      { id: "categories", label: "Gastos por categoria", path: "/reports/categories", anyOf: ["reports.view"] },
      { id: "goals", label: "Metas", path: "/reports/goals", anyOf: ["goals.view"] },
    ],
  },
  {
    id: "team", label: "Equipe", icon: "users", path: "/team/people",
    subtabs: [
      { id: "people", label: "Pessoas", path: "/team/people", anyOf: ["users.view"] },
      { id: "employees", label: "Funcionários", path: "/team/employees", anyOf: ["users.view"] },
      { id: "positions", label: "Cargos", path: "/team/positions", anyOf: ["users.view"] },
      { id: "absences", label: "Folgas e férias", path: "/team/absences", anyOf: ["users.view"] },
    ],
  },
  {
    id: "access", label: "Acessos", icon: "lock", path: "/team/access",
    subtabs: [{ id: "access", label: "Mapa de acessos", path: "/team/access", anyOf: ["permissions.view"] }],
  },
  {
    id: "audit", label: "Histórico", icon: "history", path: "/team/audit",
    subtabs: [{ id: "audit", label: "Histórico", path: "/team/audit", anyOf: ["audit.view"] }],
  },
  {
    id: "intelligence", label: "IA", icon: "ai", path: "/intelligence",
    subtabs: [{ id: "ai", label: "IA da gestão", path: "/intelligence", anyOf: ["ai.view"] }],
  },
  {
    id: "apps", label: "Aplicativos", icon: "export", path: "/aplicativos",
    subtabs: [{ id: "apps", label: "Aplicativos", path: "/aplicativos", anyOf: [] }],
  },
  {
    id: "settings", label: "Configurações", icon: "settings", path: "/settings",
    subtabs: [
      { id: "settings", label: "Configurações", path: "/settings", anyOf: SETTINGS_CAPS },
      { id: "integrations", label: "Integrações", path: "/finance/integrations", anyOf: ["invoices.view", "payments.confirm", "admin"] },
      { id: "branches", label: "Unidades", path: "/team/branches", anyOf: ["admin"] },
    ],
  },
];

/** Endereços das abas antigas (7 abas) que continuam levando a algum lugar. */
export const LEGACY_PATHS: Record<string, string> = {
  "/sales": "/sales/orders", "/operation": "/operation/stock", "/finance": "/finance/cash", "/team": "/team/people",
};

/** Item da barra lateral do endereço atual: a subseção de caminho mais longo que é prefixo (ou igual) do endereço. */
export function activeTab(tabs: Tab[], pathname: string): Tab | undefined {
  let best: { tab: Tab; len: number } | undefined;
  for (const t of tabs) {
    for (const s of t.subtabs) {
      if ((pathname === s.path || pathname.startsWith(s.path + "/")) && s.path.length > (best?.len ?? -1)) best = { tab: t, len: s.path.length };
    }
  }
  return best?.tab;
}

export function visibleTabs(can: (c: string) => boolean): Tab[] {
  return TABS.map((t) => ({ ...t, subtabs: t.subtabs.filter((s) => allows(s.anyOf, can)) })).filter(
    (t) => t.subtabs.length > 0,
  );
}

export function firstAllowedPath(can: (c: string) => boolean): string | null {
  // Item aberto a todos (Aplicativos) não vira página inicial: sem nenhuma capacidade, o site segue "sem acesso".
  const t = visibleTabs(can).find((x) => x.subtabs.some((s) => s.anyOf.length > 0));
  return t?.subtabs.find((s) => s.anyOf.length > 0)?.path ?? null;
}

/** Regra de exibição de uma subseção: lista vazia vale para todos. */
export const allows = (anyOf: string[], can: (c: string) => boolean) => anyOf.length === 0 || anyOf.some(can);
