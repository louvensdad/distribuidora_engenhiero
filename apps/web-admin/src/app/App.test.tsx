import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router";
import { SessionProvider } from "../session/SessionContext";
import { App } from "./App";
import { caps, me, mockFetch } from "../test/fixtures";

afterEach(() => vi.unstubAllGlobals());

function renderAt(path: string) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <SessionProvider><App /></SessionProvider>
    </MemoryRouter>,
  );
}

const session = { body: { web_login: "CONFIGURADO", authenticated: true, login_url: "/oauth2/authorization/engenheiro" } };

describe("site do patrão", () => {
  it("sem sessão mostra a entrada segura apontando para o login do servidor", async () => {
    mockFetch({ "GET /bff/session": { body: { web_login: "CONFIGURADO", authenticated: false, login_url: "/oauth2/authorization/engenheiro" } } });
    renderAt("/");
    const link = await screen.findByRole("link", { name: /entrar com usuário e senha/i });
    expect(link).toHaveAttribute("href", "/oauth2/authorization/engenheiro");
    expect(screen.getByRole("heading", { name: "Distribuidora de Cana Engenheiro Ltda" })).toBeInTheDocument();
    // Google não configurado no IdP: o botão não aparece (NÃO CONFIGURADO, nada simulado).
    expect(screen.queryByRole("link", { name: /entrar com google/i })).not.toBeInTheDocument();
  });

  it("Google configurado: 'Entrar com Google' vai ao login do servidor com idp=google (ADR-037)", async () => {
    mockFetch({ "GET /bff/session": { body: { web_login: "CONFIGURADO", authenticated: false,
      login_url: "/oauth2/authorization/engenheiro", google_login: "CONFIGURADO" } } });
    renderAt("/");
    const google = await screen.findByRole("link", { name: /entrar com google/i });
    expect(google).toHaveAttribute("href", "/oauth2/authorization/engenheiro?idp=google");
    expect(screen.getByRole("link", { name: /entrar com usuário e senha/i })).toBeInTheDocument();
  });

  it("volta do Google cancelada ou com erro mostra mensagem útil", async () => {
    window.history.replaceState(null, "", "/?login=cancelado");
    mockFetch({ "GET /bff/session": { body: { web_login: "CONFIGURADO", authenticated: false,
      login_url: "/oauth2/authorization/engenheiro", google_login: "CONFIGURADO" } } });
    renderAt("/");
    expect(await screen.findByRole("alert")).toHaveTextContent(/entrada cancelada\. nada foi alterado/i);
    window.history.replaceState(null, "", "/");
  });

  it("login web não configurado aparece explicitamente", async () => {
    mockFetch({ "GET /bff/session": { body: { web_login: "NAO_CONFIGURADO", authenticated: false } } });
    renderAt("/");
    expect(await screen.findByText(/NÃO CONFIGURADO/)).toBeInTheDocument();
  });

  it("conta sem acesso ao site (403) não vê o painel", async () => {
    mockFetch({ "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { status: 403, body: { status: 403, code: "FORBIDDEN", request_id: "r-9" } } });
    renderAt("/");
    expect(await screen.findByText(/não tem acesso ao site do patrão/)).toBeInTheDocument();
    expect(screen.queryByRole("navigation", { name: "Seções principais" })).not.toBeInTheDocument();
  });

  it("clientes: campos ocultos pela política aparecem como ocultos, sem valor", async () => {
    mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("customers.view"), fields: { operational_contact: true } }) },
      "GET /api/v1/customers": { body: { items: [{ id: "c1", name: "Mercado Exemplo", branch: "Matriz", contact: "(11) 9", address: null,
        personal_document: null, status: "ACTIVE", version: 1, created_at: "2026-11-14T12:00:00Z", masked_fields: ["address", "personal_document"] }], next_cursor: null } },
    });
    renderAt("/sales/customers");
    const row = (await screen.findByRole("rowheader", { name: "Mercado Exemplo" })).closest("tr")!;
    expect(within(row).getByText("(11) 9")).toBeInTheDocument();
    expect(within(row).getAllByText("oculto")).toHaveLength(2);
    expect(screen.queryByRole("button", { name: /novo cliente/i })).not.toBeInTheDocument();
    const tabs = screen.getByRole("navigation", { name: "Seções principais" });
    expect(within(tabs).queryByText("Equipe")).not.toBeInTheDocument();
  });

  it("configurações (redesign v2): índice dos ajustes por permissão; preferências e notificações NÃO CONFIGURADO", async () => {
    mockFetch({ "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("ai.view", "permissions.view") }) } });
    renderAt("/settings");
    expect(await screen.findByRole("heading", { name: "Configurações" })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /IA da gestão/ })).toHaveAttribute("href", "/intelligence");
    expect(screen.getByRole("link", { name: /Segurança e acessos/ })).toHaveAttribute("href", "/team/access");
    expect(screen.queryByText("Empresa e unidades")).not.toBeInTheDocument(); // só administrador
    expect(screen.getByText(/NÃO CONFIGURADO: sem provedor de envio/)).toBeInTheDocument();
    const nav = screen.getByRole("navigation", { name: "Seções principais" });
    expect(within(nav).getByRole("link", { name: "Configurações" })).toHaveAttribute("aria-current", "page");
  });

  it("endereço de aba antiga leva à seção correspondente", async () => {
    mockFetch({ "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("customers.view") }) },
      "GET /api/v1/customers": { body: { items: [], next_cursor: null } } });
    renderAt("/sales");
    expect(await screen.findByRole("heading", { name: "Sem permissão" })).toBeInTheDocument(); // /sales → /sales/orders (sem pedidos)
  });

  it("rota sem capacidade mostra 'sem permissão' e não chama a API daquele recurso", async () => {
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me({ admin: false, capabilities: caps("customers.view") }) },
      "GET /api/v1/customers": { body: { items: [], next_cursor: null } },
    });
    renderAt("/team/audit");
    expect(await screen.findByRole("heading", { name: "Sem permissão" })).toBeInTheDocument();
    expect(calls.some((c) => c.url.startsWith("/api/v1/audit-events"))).toBe(false);
  });

  it("IA sem provedor: externa NÃO CONFIGURADA, assistente interno à disposição, sem números inventados (AI-05, ADR-034)", async () => {
    const calls = mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": { body: me({ capabilities: caps("ai.view") }) },
      "GET /api/v1/ai/status": { body: { state: "NOT_CONFIGURED", message: "INTEGRAÇÃO NÃO CONFIGURADA: nenhuma chave.", provider: null,
        model: null, budget_usd: "0.00", spent_usd: "0.00", reserved_usd: "0.00", remaining_usd: "0.00", daily_limit: 30, used_today: 0, tools: [],
        answers_with: "ASSISTENTE_INTERNO", can_configure: false } },
      "GET /api/v1/ai/questions": { body: { items: [] } } });
    renderAt("/intelligence");
    expect(await screen.findAllByText(/INTEGRAÇÃO NÃO CONFIGURADA/)).not.toHaveLength(0);
    expect(screen.getByText("Assistente interno ativo (sem IA externa)")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Perguntar" })).toBeDisabled(); // só envia com pergunta escrita
    expect(screen.queryByText(/R\$/)).not.toBeInTheDocument();
    expect(calls.some((c) => (c.init.method ?? "GET") === "POST")).toBe(false);
  });

  it("mapa de acessos impede editar o próprio acesso", async () => {
    mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": { body: me() },
      "GET /api/v1/users": { body: { items: [], next_cursor: null } } });
    renderAt("/team/access?user=u-patrao");
    expect(await screen.findByText(/não pode alterar o próprio acesso/)).toBeInTheDocument();
  });

  it("mapa de acessos: versão desatualizada (412) mostra conflito sem sobrescrever", async () => {
    const policy = { user: { id: "u2", display_name: "Balcão", status: "ACTIVE", sector: "RETIRADA", role_template: "BALCAO", admin: false, branch: "Matriz", version: 2 },
      clients: ["engenheiro-retirada"], grants: [], fields: [] };
    const calls = mockFetch({
      "GET /bff/session": session, "GET /api/v1/me/capabilities": { body: me() },
      "GET /api/v1/users": { body: { items: [policy.user], next_cursor: null } },
      "GET /api/v1/role-templates": { body: [] },
      "GET /api/v1/users/u2/access-policy": { body: policy, etag: '"2"' },
      "POST /api/v1/users/u2/access-policy": { status: 412, body: { status: 412, code: "VERSION_CONFLICT" } },
    });
    const user = userEvent.setup();
    renderAt("/team/access?user=u2");
    await user.click(await screen.findByText("Clientes", { selector: ".group-name" }));
    const select = screen.getByLabelText("Ver", { selector: "#ef-customers-view" });
    await user.selectOptions(select, "ALLOW");
    expect(screen.getByText("Clientes · Ver: sem acesso → permitido (Próprios registros)")).toBeInTheDocument();
    await user.type(screen.getByLabelText(/Motivo/, { selector: "#motivo-salvar" }), "teste");
    await user.click(screen.getByRole("button", { name: "Salvar permissões" }));
    expect(await screen.findByText(/mudou enquanto você editava/)).toBeInTheDocument();
    const post = calls.find((c) => c.init.method === "POST")!;
    expect(new Headers(post.init.headers as HeadersInit).get("If-Match")).toBe('"2"');
    expect(JSON.parse(String(post.init.body))).toMatchObject({ reason: "teste",
      grants: [{ resource: "customers", action: "view", scope: "OWN", effect: "ALLOW" }] });
  });
});
