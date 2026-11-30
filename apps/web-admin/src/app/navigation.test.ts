import { describe, expect, it } from "vitest";
import { LEGACY_PATHS, TABS, activeTab, firstAllowedPath, visibleTabs } from "./navigation";

const can = (list: string[]) => (c: string) => list.includes(c);

describe("barra lateral por capacidade (redesign v2, ADR-036 item 4)", () => {
  it("patrão vê os 16 itens do pacote e Aplicativos", () => {
    const all = ["admin", "dashboard.view", "orders.pickup.view", "customers.view", "suppliers.view", "inventory.stock.view", "trips.view",
      "vehicles.view", "company_cash.view", "taxes.view", "reports.view", "users.view", "permissions.view", "audit.view", "ai.view"];
    expect(visibleTabs(can(all)).map((t) => t.label)).toEqual([
      "Visão geral", "Central", "Pedidos", "Clientes", "Fornecedores", "Estoque", "Entregas", "Frota", "Financeiro", "Contabilidade",
      "Relatórios", "Equipe", "Acessos", "Histórico", "IA", "Aplicativos", "Configurações"]);
  });

  it("perfil operacional não vê visão geral, relatórios, equipe nem configurações", () => {
    const balcao = ["orders.pickup.view", "customers.view", "inventory.stock.view"];
    expect(visibleTabs(can(balcao)).map((t) => t.label)).toEqual(["Pedidos", "Clientes", "Estoque", "Aplicativos"]);
    expect(firstAllowedPath(can(balcao))).toBe("/sales/orders");
    // Ranking de clientes exige relatórios: some da seção Clientes para quem não pode.
    expect(visibleTabs(can(balcao)).find((t) => t.id === "customers")!.subtabs.map((s) => s.id)).toEqual(["customers"]);
  });

  it("sem capacidades não há destino inicial", () => {
    expect(firstAllowedPath(can([]))).toBeNull();
  });

  it("nenhuma rota foi perdida nem duplicada na troca das 7 abas pela barra lateral", () => {
    const paths = TABS.flatMap((t) => t.subtabs.map((s) => s.path));
    expect(new Set(paths).size).toBe(paths.length);
    for (const old of ["/overview", "/overview/sectors", "/overview/approvals", "/sales/customers", "/sales/orders", "/operation/stock",
      "/operation/receipts", "/operation/products", "/operation/suppliers", "/operation/fleet", "/operation/trips", "/finance/cash",
      "/finance/closing", "/finance/expenses", "/finance/payables", "/finance/receivables", "/finance/open-finance", "/finance/my-cash",
      "/finance/taxes", "/finance/payroll", "/finance/invoices", "/finance/documents", "/finance/integrations", "/reports",
      "/reports/categories", "/reports/goals", "/reports/customers", "/intelligence", "/team/people", "/team/employees",
      "/team/positions", "/team/absences", "/team/access", "/team/audit", "/team/branches"]) {
      expect(paths, old).toContain(old);
    }
    expect(Object.keys(LEGACY_PATHS)).toEqual(["/sales", "/operation", "/finance", "/team"]);
  });

  it("item ativo pelo caminho mais longo (detalhe e seção movida de lugar)", () => {
    const tabs = visibleTabs(() => true);
    expect(activeTab(tabs, "/reports/customers")?.id).toBe("customers");
    expect(activeTab(tabs, "/reports")?.id).toBe("reports");
    expect(activeTab(tabs, "/sales/orders/o1")?.id).toBe("orders");
    expect(activeTab(tabs, "/finance/taxes")?.id).toBe("accounting");
    expect(activeTab(tabs, "/team/branches")?.id).toBe("settings");
    expect(activeTab(tabs, "/overview")?.id).toBe("overview");
    expect(activeTab(tabs, "/overview/approvals")?.id).toBe("central");
    expect(activeTab(tabs, "/search")).toBeUndefined();
  });
});
