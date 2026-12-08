import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router";
import { SessionProvider } from "../../session/SessionContext";
import { App } from "../../app/App";
import { caps, me, mockFetch } from "../../test/fixtures";

afterEach(() => vi.unstubAllGlobals());
const session = { body: { web_login: "CONFIGURADO", authenticated: true, login_url: "/oauth2/authorization/engenheiro" } };
const renderAt = (path: string) => render(<MemoryRouter initialEntries={[path]}><SessionProvider><App /></SessionProvider></MemoryRouter>);
const order = {
  id: "o1", number: 1047, type: "PICKUP", state: "CONFIRMED", payment_state: "UNPAID", customer_id: "c1", customer_name: "Ana Santos",
  branch: "Matriz", gross_total: "75.00", discount_total: "0.00", total: "75.00", effective_total: "75.00", paid_amount: "0.00",
  pending_amount: "0.00", on_account: "0.00", balance_due: "75.00", notes: null, created_by_name: "Balcão", created_at: "2026-11-16T12:00:00Z",
  cancel_reason: null, version: 3, lines: [{ line_no: 1, product_id: "p1", sku: "CANA", product_name: "Cana caiana", unit: "DUZIA", factor: "1",
    quantity: "10", base_quantity: "10", base_unit: "DUZIA", unit_price: "7.50", gross: "75.00", discount: "0.00", net: "75.00",
    fulfilled_quantity: "0", cancelled_quantity: "0", returned_quantity: "0", remaining_quantity: "10" }],
};

describe("W04 pedido", () => {
  it("dinheiro: envia valor apresentado e mostra o troco calculado pelo servidor", async () => {
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("orders.pickup.view", "orders.pickup.confirm", "payments.confirm", "payments.view"), fields: {} }) },
      "GET /api/v1/orders/o1": { body: order },
      "GET /api/v1/orders/o1/payments": { body: { items: [] } },
      "GET /api/v1/orders/o1/history": { body: { items: [{ occurred_at: "2026-11-16T12:00:00Z", action: "orders.create", actor_name: "Balcão", client_id: "engenheiro-retirada", entity_type: "order" }] } },
      "POST /api/v1/orders/o1/payments": { body: { payments: [{ id: "p1", order_id: "o1", method: "CASH", state: "CONFIRMED", confirmation_kind: "MANUAL_AUTHORIZED",
        amount: "75.00", fee: "0.00", net: "75.00", presented_cash: "100.00", change_given: "25.00", installments: null, provider_reference: null,
        document_id: null, due_date: null, created_by_name: "Balcão", created_at: "2026-11-16T12:01:00Z", confirmed_by_name: "Balcão",
        confirmed_at: "2026-11-16T12:01:00Z", decided_note: null, version: 1 }], order: { ...order, payment_state: "PAID" } } },
    });
    renderAt("/sales/orders/o1");
    expect(await screen.findByRole("heading", { name: "Pedido #1047 · Ana Santos" })).toBeInTheDocument();
    expect(screen.getByText("Cadastrou pedido")).toBeInTheDocument();
    expect(screen.getByText(/App Engenheiro Retirada/)).toBeInTheDocument();
    expect(screen.queryByRole("option", { name: "A prazo" })).not.toBeInTheDocument(); // só administrador
    await userEvent.type(screen.getByLabelText("Dinheiro apresentado (R$) *"), "100");
    await userEvent.click(screen.getByRole("button", { name: "Registrar pagamento" }));
    expect(await screen.findByText(/Troco a entregar: R\$ 25,00/)).toBeInTheDocument();
    const post = calls.find((c) => c.url === "/api/v1/orders/o1/payments" && c.init.method === "POST")!;
    expect(JSON.parse(String(post.init.body)).parts[0]).toMatchObject({ method: "CASH", amount: "75.00", presented_cash: "100" });
    expect((post.init.headers as Record<string, string>)["Idempotency-Key"]).toMatch(/^web-/);
    // Sem capacidade de cancelar/devolver: botões não aparecem.
    const etapas = screen.getByRole("region", { name: "Etapas" });
    expect(within(etapas).queryByRole("button", { name: "Cancelar pedido" })).not.toBeInTheDocument();
  });

  it("sistema novo: novo pedido explica o caminho e cadastra o cliente na hora", async () => {
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ capabilities: caps("orders.pickup.view", "orders.pickup.create", "customers.view", "customers.create", "catalog.view", "inventory.stock.view") }) },
      "GET /api/v1/customers": { body: { items: [] } },
      "GET /api/v1/products": { body: { items: [] } },
      "GET /api/v1/inventory/balances": { body: { items: [] } },
      "POST /api/v1/customers": { status: 201, body: { id: "c9", name: "Mercado Bom Preço", status: "ACTIVE", version: 1, masked_fields: [] } },
    });
    renderAt("/sales/orders/new");
    expect(await screen.findByText("Antes do primeiro pedido:")).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Cadastre os produtos" })).toHaveAttribute("href", "/operation/products");
    expect(screen.getByRole("link", { name: "registrar contagem" })).toHaveAttribute("href", "/operation/stock");
    await userEvent.click(screen.getByRole("button", { name: "Novo cliente" }));
    await userEvent.type(screen.getByLabelText("Nome do novo cliente"), "Mercado Bom Preço");
    await userEvent.click(screen.getByRole("button", { name: "Cadastrar" }));
    const post = calls.find((c) => c.url === "/api/v1/customers" && c.init.method === "POST")!;
    expect(JSON.parse(String(post.init.body))).toEqual({ name: "Mercado Bom Preço" });
    // Sem produto não há item (nem medida) para escolher: diz o caminho e não deixa salvar para falhar no servidor.
    expect(screen.getByRole("link", { name: "Cadastre o produto" })).toHaveAttribute("href", "/operation/products");
    expect(screen.queryByLabelText("Medida")).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Salvar e reservar" })).toBeDisabled();
    expect(calls.some((c) => c.url === "/api/v1/orders")).toBe(false);
  });

  it("desconto fora da alçada: balconista pede; quem tem alçada aprova na mesma tela", async () => {
    const pending = { id: "d1", order_id: "o1", order_number: 1047, order_type: "PICKUP", state: "PENDING", current_discount: "0.00",
      requested_total: "5.00", lines: [{ line_no: 1, discount: "5.00" }], reason: "Cliente fiel", requested_by_name: "Balcão",
      requested_at: "2026-11-16T12:02:00Z", decided_by_name: null, decided_at: null, decision_note: null, can_decide: false, requested_by_me: true };
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("orders.pickup.view", "orders.pickup.create"), fields: {} }) },
      "GET /api/v1/orders/o1": { body: order },
      "GET /api/v1/orders/o1/history": { body: { items: [] } },
      "GET /api/v1/orders/o1/discount-requests": { body: { items: [] } },
      "POST /api/v1/orders/o1/discount-requests": { status: 201, body: pending },
    });
    renderAt("/sales/orders/o1");
    const box = await screen.findByRole("region", { name: "Desconto" });
    await userEvent.click(within(box).getByRole("button", { name: "Pedir desconto" }));
    await userEvent.type(within(box).getByLabelText(/Cana caiana/), "5,00");
    await userEvent.type(within(box).getByLabelText("Motivo *"), "Cliente fiel");
    await userEvent.click(within(box).getByRole("button", { name: "Enviar pedido de desconto" }));
    const post = calls.find((c) => c.url === "/api/v1/orders/o1/discount-requests" && c.init.method === "POST")!;
    expect(JSON.parse(String(post.init.body))).toEqual({ lines: [{ line_no: 1, discount: "5.00" }], reason: "Cliente fiel" });
  });

  it("aprovador vê o pedido pendente com Aprovar; recusa sem motivo não envia", async () => {
    const pending = { id: "d1", order_id: "o1", order_number: 1047, order_type: "PICKUP", state: "PENDING", current_discount: "0.00",
      requested_total: "5.00", lines: [{ line_no: 1, discount: "5.00" }], reason: "Cliente fiel", requested_by_name: "Balcão",
      requested_at: "2026-11-16T12:02:00Z", decided_by_name: null, decided_at: null, decision_note: null, can_decide: true, requested_by_me: false };
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("orders.pickup.view", "orders.pickup.edit_draft"), fields: {} }) },
      "GET /api/v1/orders/o1": { body: order },
      "GET /api/v1/orders/o1/history": { body: { items: [] } },
      "GET /api/v1/orders/o1/discount-requests": { body: { items: [pending] } },
      "POST /api/v1/discount-requests/d1/decision": { body: { ...pending, state: "APPROVED", can_decide: false, decided_by_name: "Gerente" } },
    });
    renderAt("/sales/orders/o1");
    const box = await screen.findByRole("region", { name: "Desconto" });
    expect(within(box).getByText("Aguardando aprovação")).toBeInTheDocument();
    expect(within(box).queryByRole("button", { name: "Desistir" })).not.toBeInTheDocument();
    vi.spyOn(window, "prompt").mockReturnValueOnce("").mockReturnValueOnce("Pode");
    await userEvent.click(within(box).getByRole("button", { name: "Recusar" }));
    expect(calls.some((c) => c.url.endsWith("/decision"))).toBe(false);
    await userEvent.click(within(box).getByRole("button", { name: "Aprovar desconto" }));
    const post = calls.find((c) => c.url === "/api/v1/discount-requests/d1/decision")!;
    expect(JSON.parse(String(post.init.body))).toEqual({ approve: true, note: "Pode" });
  });
});

describe("ADR-045 pedido com um produto só (a cana)", () => {
  it("não pede o produto: escolhe só a pilha e envia o único produto", async () => {
    const cana = { id: "p9", sku: "CANA", name: "Cana-de-açúcar", base_unit: "DUZIA", base_unit_confirmed: true, unit_confirmed_at: null,
      status: "ACTIVE", version: 2, created_at: "2026-12-08T12:00:00Z",
      conversions: [{ unit: "CANA_DOIS", factor: "2", valid_from: "2026-12-08T12:00:00Z" }, { unit: "CANA_TRES", factor: "3", valid_from: "2026-12-08T12:00:00Z" }],
      prices: [{ unit: "CANA_DOIS", price: "30.00", valid_from: "2026-12-08T12:00:00Z" }] };
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ capabilities: caps("orders.pickup.view", "orders.pickup.create", "customers.view", "catalog.view") }) },
      "GET /api/v1/customers": { body: { items: [{ id: "c1", name: "Mercado", status: "ACTIVE", version: 1, masked_fields: [] }] } },
      "GET /api/v1/products": { body: { items: [cana] } },
      "POST /api/v1/orders": { status: 422, body: { status: 422, code: "VALIDATION_ERROR", detail: "Corrija os campos indicados.", errors: [] } },
    });
    renderAt("/sales/orders/new");
    await userEvent.selectOptions(await screen.findByLabelText("Cliente *"), "c1");
    expect(screen.queryByLabelText("Produto *")).not.toBeInTheDocument();
    await userEvent.selectOptions(screen.getByLabelText("Medida"), "CANA_DOIS");
    expect(screen.getByText("R$ 30,00 / cana de 2")).toBeInTheDocument();
    await userEvent.type(screen.getByLabelText("Quantidade *"), "5");
    await userEvent.click(screen.getByRole("button", { name: "Salvar e reservar" }));
    const post = calls.find((c) => c.url === "/api/v1/orders")!;
    expect(JSON.parse(String(post.init.body)).items[0]).toMatchObject({ product_id: "p9", unit: "CANA_DOIS", quantity: "5" });
  });
});
