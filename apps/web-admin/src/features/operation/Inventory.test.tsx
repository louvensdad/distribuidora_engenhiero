import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router";
import { SessionProvider } from "../../session/SessionContext";
import { App } from "../../app/App";
import { caps, me, mockFetch } from "../../test/fixtures";
import { formatDecimal, formatMoney, formatQty } from "../../app/format";

afterEach(() => vi.unstubAllGlobals());

const session = { body: { web_login: "CONFIGURADO", authenticated: true, login_url: "/oauth2/authorization/engenheiro" } };
const renderAt = (path: string) =>
  render(<MemoryRouter initialEntries={[path]}><SessionProvider><App /></SessionProvider></MemoryRouter>);

const balance = (over: Record<string, unknown> = {}) => ({
  product_id: "p1", sku: "CANA-A", product_name: "Cana caiana", base_unit: "DUZIA", branch_id: "b1", branch: "Matriz",
  physical: "450", reserved: "80", available: "370", lost: "50", value: "4725.00", average_cost: "10.5", version: 3,
  updated_at: "2026-11-16T12:00:00Z", masked_fields: [], ...over,
});
const summary = { body: { totals: [{ base_unit: "DUZIA", physical: "450", reserved: "80", available: "370", lost: "50", products: 1 }] } };
const product = { id: "p1", sku: "CANA-A", name: "Cana caiana", base_unit: "DUZIA", base_unit_confirmed: true, unit_confirmed_at: null,
  status: "ACTIVE", version: 1, conversions: [{ unit: "FEIXE", factor: "3", valid_from: "2026-11-16T12:00:00Z" },
    { unit: "CANA_DOIS", factor: "1", valid_from: "2026-11-16T12:00:00Z" }], created_at: "2026-11-16T12:00:00Z" };

describe("formatação decimal sem float", () => {
  it("separa milhar e decimal no padrão brasileiro", () => {
    expect(formatMoney("1510.00")).toBe("R$ 1.510,00");
    expect(formatMoney("-44.5")).toBe("−R$ 44,50");
    expect(formatDecimal("0.083333")).toBe("0,083333");
    expect(formatQty("1", "DUZIA")).toBe("1 dúzia");
    expect(formatQty("450", "DUZIA")).toBe("450 dúzias");
  });
});

describe("W05 estoque", () => {
  it("mostra totais do servidor e esconde valor de quem não vê custo", async () => {
    mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("inventory.stock.view"), fields: {} }) },
      "GET /api/v1/inventory/balances/summary": summary,
      "GET /api/v1/inventory/balances": { body: { items: [balance({ value: null, average_cost: null, masked_fields: ["value", "average_cost"] })], next_cursor: null } },
    });
    renderAt("/operation/stock");
    const kpis = await screen.findByLabelText("Totais em dúzias");
    expect(within(kpis).getByText("450 dúzias")).toBeInTheDocument();
    expect(within(kpis).getByText("80 dúzias")).toBeInTheDocument();
    expect(within(kpis).getByText("370 dúzias")).toBeInTheDocument();
    expect(within(kpis).getByText("50 dúzias")).toBeInTheDocument();
    const row = (await screen.findByRole("rowheader", { name: /Cana caiana/ })).closest("tr")!;
    expect(within(row).getAllByText("oculto")).toHaveLength(2);
    expect(screen.queryByText(/4\.725/)).not.toBeInTheDocument();
    // Sem capacidade: sem ações de recebimento/perda.
    expect(screen.queryByRole("link", { name: /receber mercadoria/i })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /registrar perda/i })).not.toBeInTheDocument();
  });

  it("aprovar perda envia If-Match e Idempotency-Key", async () => {
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ capabilities: caps("inventory.stock.view", "inventory.losses.view", "inventory.losses.approve") }) },
      "GET /api/v1/inventory/balances/summary": summary,
      "GET /api/v1/inventory/balances": { body: { items: [balance()], next_cursor: null } },
      "GET /api/v1/inventory/losses": { body: { items: [{ id: "l1", status: "PENDING", product_id: "p1", sku: "CANA-A", product_name: "Cana caiana",
        unit: "DUZIA", quantity: "5", base_quantity: "5", base_unit: "DUZIA", reason: "QUEBRA", notes: null, total_cost: null, branch: "Matriz",
        created_by_name: "Balcão", created_at: "2026-11-16T12:00:00Z", decided_by_name: null, decided_at: null, decision_reason: null,
        movement_id: null, version: 4, masked_fields: [] }], next_cursor: null } },
      "POST /api/v1/inventory/losses/l1/approve": { body: {} },
    });
    renderAt("/operation/stock");
    expect(await screen.findByText("R$ 4.725,00")).toBeInTheDocument();
    await userEvent.click(await screen.findByRole("button", { name: /aprovar baixa/i }));
    const post = calls.find((c) => c.url.endsWith("/losses/l1/approve"))!;
    const headers = post.init.headers as Record<string, string>;
    expect(headers["If-Match"]).toBe('"4"');
    expect(headers["Idempotency-Key"]).toMatch(/^web-[0-9a-f-]{36}$/);
  });
});

describe("W06 recebimento", () => {
  it("quem não vê custo não recebe campos de custo nem frete", async () => {
    mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("inventory.receipts.view", "inventory.receipts.create"), fields: {} }) },
      "GET /api/v1/suppliers": { body: { items: [{ id: "s1", name: "Fornecedor Fictício", contact: null, personal_document: null, status: "ACTIVE",
        version: 1, created_at: "2026-11-16T12:00:00Z", masked_fields: ["contact", "personal_document"] }], next_cursor: null } },
      "GET /api/v1/products": { body: { items: [product], next_cursor: null } },
    });
    renderAt("/operation/receipts/new");
    expect(await screen.findByRole("heading", { name: "Conferir recebimento de fornecedor" })).toBeInTheDocument();
    expect(screen.queryByLabelText(/custo unitário/i)).not.toBeInTheDocument();
    expect(screen.queryByLabelText(/frete/i)).not.toBeInTheDocument();
    expect(screen.getByText(/Custo e frete ficam com quem tem acesso/)).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /confirmar entrada/i })).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: /salvar rascunho/i })).toBeInTheDocument();
  });

  it("salvar rascunho envia quantidades com chave de idempotência e mostra erro de campo do servidor", async () => {
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ capabilities: caps("inventory.receipts.view", "inventory.receipts.create", "inventory.receipts.confirm"),
        fields: { purchase_cost: true } }) },
      "GET /api/v1/suppliers": { body: { items: [{ id: "s1", name: "Fornecedor Fictício", contact: null, personal_document: null, status: "ACTIVE",
        version: 1, created_at: "2026-11-16T12:00:00Z", masked_fields: [] }], next_cursor: null } },
      "GET /api/v1/products": { body: { items: [product], next_cursor: null } },
      "POST /api/v1/inventory/receipts": { status: 422, body: { status: 422, code: "VALIDATION_ERROR", detail: "Corrija os campos indicados.",
        errors: [{ field: "lines[0].quantity_received", message: "Obrigatório" }] } },
    });
    renderAt("/operation/receipts/new");
    // Um fornecedor só cadastrado: já vem escolhido, sem precisar abrir a lista.
    expect(await screen.findByLabelText("Fornecedor *")).toHaveValue("s1");
    // Um produto só cadastrado (a cana, ADR-045): o campo Produto não aparece e ele já vem escolhido.
    expect(screen.queryByLabelText("Produto *")).not.toBeInTheDocument();
    // A cana chega bruta: pilha (cana de 2) é só de venda e não aparece no recebimento.
    expect(within(screen.getByLabelText("Medida")).queryByRole("option", { name: /cana/ })).not.toBeInTheDocument();
    await userEvent.selectOptions(screen.getByLabelText("Medida"), "FEIXE");
    await userEvent.type(screen.getByLabelText("Prevista"), "10");
    await userEvent.click(screen.getByRole("button", { name: /salvar rascunho/i }));
    expect(await screen.findByText("Obrigatório")).toBeInTheDocument();
    const post = calls.find((c) => c.url === "/api/v1/inventory/receipts")!;
    const body = JSON.parse(String(post.init.body));
    expect(body.supplier_id).toBe("s1");
    expect(body.lines[0]).toMatchObject({ product_id: "p1", unit: "FEIXE", quantity_expected: "10" });
    expect((post.init.headers as Record<string, string>)["Idempotency-Key"]).toMatch(/^web-/);
    // Dados digitados preservados após o erro.
    expect(screen.getByLabelText("Prevista")).toHaveValue("10");
    // Quem vê custo tem custo, frete e “Confirmar entrada”.
    expect(screen.getByLabelText(/custo unitário/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/frete de compra/i)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /confirmar entrada/i })).toBeInTheDocument();
  });
});

describe("funções só de administrador (ADR-017)", () => {
  it("contas a pagar e unidades não aparecem para quem não é administrador", async () => {
    mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("inventory.stock.view", "audit.view"), fields: {} }) },
      "GET /api/v1/inventory/balances/summary": summary,
      "GET /api/v1/inventory/balances": { body: { items: [], next_cursor: null } },
    });
    renderAt("/operation/stock");
    await screen.findByRole("heading", { name: "Estoque, reservas e fornecedores" });
    const tabs = screen.getByRole("navigation", { name: "Seções principais" });
    expect(within(tabs).queryByText("Financeiro")).not.toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "Unidades" })).not.toBeInTheDocument();
  });

  it("contas a pagar (expenses.view, ADR-020) com saldo vindo do servidor", async () => {
    mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ capabilities: caps("expenses.view", "dashboard.view") }) },
      "GET /api/v1/payables": { body: { items: [{ id: "pg1", source_type: "inventory_receipt", source_id: "r1", supplier_id: "s1",
        supplier_name: "Sítio", description: "Compra de mercadoria — Sítio — NF-1", competence: "2026-11-16", amount: "1510.00",
        balance: "1510.00", due_date: "2026-12-10", state: "OPEN", branch: "Matriz", created_at: "2026-11-16T12:00:00Z", version: 1 }], next_cursor: null } },
    });
    renderAt("/finance/payables");
    const row = (await screen.findByRole("rowheader", { name: /Compra de mercadoria/ })).closest("tr")!;
    expect(within(row).getByText("10/12/2026")).toBeInTheDocument();
    expect(within(row).getAllByText("R$ 1.510,00")).toHaveLength(2);
    expect(within(row).getByText("Compra de mercadoria", { selector: "td" })).toBeInTheDocument();
    expect(screen.queryByText(/entra na fase/)).not.toBeInTheDocument();
  });
});

describe("W06 novo produto: medida das conversões", () => {
  const routes = (post: { status?: number; body?: unknown }) => ({
    "GET /bff/session": session,
    "GET /api/v1/me/capabilities": { body: me({ capabilities: caps("catalog.view", "catalog.create", "catalog.edit_draft"), fields: {} }) },
    "GET /api/v1/products": { body: { items: [product], next_cursor: null } },
    "POST /api/v1/products": post,
  });

  it("mostra o erro da medida na linha certa e não some com linha sem medida", async () => {
    const calls = mockFetch(routes({ status: 422, body: { status: 422, code: "VALIDATION_ERROR", detail: "Corrija os campos indicados.",
      requestId: "r1", errors: [{ field: "conversions[0].unit", message: "Medida inválida, repetida ou igual à unidade-base" }] } }));
    renderAt("/operation/products");
    await userEvent.click(await screen.findByRole("button", { name: /novo produto/i }));
    await userEvent.type(screen.getByLabelText("Nome *"), "Cana caiana");
    await userEvent.type(screen.getByLabelText(/Código/), "CANA-B");
    await userEvent.click(screen.getByRole("button", { name: /adicionar conversão/i }));
    await userEvent.click(screen.getByRole("button", { name: /adicionar conversão/i }));
    // Linha 1 fica vazia (sai), linha 2 só com fator: vai ao servidor e o erro aparece nela.
    await userEvent.type(screen.getAllByPlaceholderText("fator")[1]!, "12");
    await userEvent.click(screen.getByRole("button", { name: /cadastrar produto/i }));
    expect(await screen.findByText("Medida inválida, repetida ou igual à unidade-base")).toBeInTheDocument();
    const body = JSON.parse(String(calls.find((c) => c.url === "/api/v1/products" && c.init.method === "POST")!.init.body));
    expect(body.conversions).toEqual([{ unit: null, factor: "12" }]);
    expect(screen.getAllByPlaceholderText("fator")).toHaveLength(1);
  });

  it("trocar a unidade-base para a medida da conversão limpa a medida; medida já usada não se repete", async () => {
    const calls = mockFetch(routes({ status: 201, body: { ...product, id: "p9", conversions: [] } }));
    renderAt("/operation/products");
    await userEvent.click(await screen.findByRole("button", { name: /novo produto/i }));
    await userEvent.type(screen.getByLabelText("Nome *"), "Cana caiana");
    await userEvent.type(screen.getByLabelText(/Código/), "CANA-B");
    await userEvent.click(screen.getByRole("button", { name: /adicionar conversão/i }));
    await userEvent.selectOptions(screen.getByLabelText("Medida"), "FEIXE");
    await userEvent.type(screen.getByPlaceholderText("fator"), "3");
    await userEvent.click(screen.getByRole("button", { name: /adicionar conversão/i }));
    const second = screen.getAllByLabelText("Medida")[1]!;
    expect(within(second).queryByRole("option", { name: "feixe" })).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Remover conversão 2" }));
    await userEvent.selectOptions(screen.getByLabelText("Unidade-base de estoque *"), "FEIXE");
    expect(screen.getByLabelText("Medida")).toHaveValue("");
    await userEvent.selectOptions(screen.getByLabelText("Medida"), "UNIDADE");
    await userEvent.click(screen.getByRole("button", { name: /cadastrar produto/i }));
    await screen.findByRole("button", { name: /novo produto/i });
    const body = JSON.parse(String(calls.find((c) => c.url === "/api/v1/products" && c.init.method === "POST")!.init.body));
    expect(body).toMatchObject({ base_unit: "FEIXE", conversions: [{ unit: "UNIDADE", factor: "3" }] });
  });
});

describe("ADR-045 primeiro produto: a cana com as pilhas", () => {
  it("vem preenchido com dúzia e cana de 2/3/4 (1 dúzia cortada cada) e grava o preço de cada pilha", async () => {
    const created = { ...product, id: "p9", sku: "CANA", name: "Cana-de-açúcar", version: 1, conversions: [] };
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ capabilities: caps("catalog.view", "catalog.create", "catalog.edit_draft"), fields: {} }) },
      "GET /api/v1/products": { body: { items: [], next_cursor: null } },
      "POST /api/v1/products": { status: 201, body: created },
      "POST /api/v1/products/p9/prices": { status: 201, body: { ...created, version: 2 } },
    });
    renderAt("/operation/products");
    await userEvent.click(await screen.findByRole("button", { name: /novo produto/i }));
    expect(screen.getByLabelText("Nome *")).toHaveValue("Cana-de-açúcar");
    expect(screen.getAllByLabelText("Medida").map((s) => (s as HTMLSelectElement).value)).toEqual(["CANA_DOIS", "CANA_TRES", "CANA_QUATRO"]);
    await userEvent.type(screen.getByLabelText("Preço de venda por cana de 2"), "30");
    await userEvent.type(screen.getByLabelText("Preço de venda por cana de 3"), "30");
    await userEvent.click(screen.getByRole("button", { name: /cadastrar produto/i }));
    await screen.findByRole("button", { name: /novo produto/i });
    const body = JSON.parse(String(calls.find((c) => c.url === "/api/v1/products" && c.init.method === "POST")!.init.body));
    expect(body).toMatchObject({ base_unit: "DUZIA", base_unit_confirmed: true,
      conversions: [{ unit: "CANA_DOIS", factor: "1" }, { unit: "CANA_TRES", factor: "1" }, { unit: "CANA_QUATRO", factor: "1" }] });
    const prices = calls.filter((c) => c.url === "/api/v1/products/p9/prices");
    expect(prices.map((c) => JSON.parse(String(c.init.body)))).toEqual([{ unit: "CANA_DOIS", price: "30" }, { unit: "CANA_TRES", price: "30" }]);
    // O segundo preço usa a versão devolvida pelo primeiro.
    expect(prices.map((c) => (c.init.headers as Record<string, string>)["If-Match"])).toEqual(['"1"', '"2"']);
  });
});
