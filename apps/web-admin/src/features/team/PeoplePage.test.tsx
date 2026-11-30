import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router";
import { SessionProvider } from "../../session/SessionContext";
import { App } from "../../app/App";
import { caps, me, mockFetch } from "../../test/fixtures";

afterEach(() => vi.unstubAllGlobals());
const session = { body: { web_login: "CONFIGURADO", authenticated: true, login_url: "/oauth2/authorization/engenheiro" } };
const meAdmin = { body: me({ admin: true, capabilities: caps("users.view", "users.edit_draft", "permissions.view", "customers.view") }) };
const inv = (over = {}) => ({ id: "i1", display_name: "Joana", email: null, phone: null, role_template: "ADMIN", custom: false,
  clients: ["engenheiro-gestao", "engenheiro-web"], branch_id: "b1", branch_name: "Matriz", sector: "ADMINISTRACAO",
  access_version: 3, account_status: "AWAITING_APPROVAL", invite_status: "COMPLETED", status_label: "Aguardando aprovação",
  expires_at: null, approval_required: true, email_delivery_status: "NOT_REQUESTED", completed_at: "2026-11-30T12:00:00Z",
  approved_at: null, user_id: "u9", link: null, ...over });
const renderAt = (p: string) => render(<MemoryRouter initialEntries={[p]}><SessionProvider><App /></SessionProvider></MemoryRouter>);

describe("Equipe e acessos (ADR-039)", () => {
  it("lista com perfil, aplicativos, situação e último acesso; convites em aberto com rótulo do servidor", async () => {
    mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": meAdmin,
      "GET /api/v1/users": { body: { items: [{ id: "u1", display_name: "Ana", status: "ACTIVE", sector: "RETIRADA", role_template: "BALCAO",
        admin: false, branch: "Matriz", version: 1, clients: ["engenheiro-retirada"], last_login_at: "2026-11-30T10:00:00Z" }], next_cursor: null } },
      "GET /api/v1/team/invites": { body: [inv(), inv({ id: "i2", display_name: "Rascunho", role_template: null, clients: [], account_status: "INCOMPLETE", invite_status: null, status_label: "Cadastro incompleto" })] } });
    renderAt("/team/people");
    expect(await screen.findByRole("heading", { name: "Equipe e acessos" })).toBeInTheDocument();
    expect(screen.getByText("App Engenheiro Retirada")).toBeInTheDocument();
    const convites = await screen.findByRole("region", { name: "Convites e pré-cadastros" });
    expect(within(convites).getByText("Aguardando aprovação")).toBeInTheDocument();
    expect(within(convites).getByText("Cadastro incompleto")).toBeInTheDocument();
    expect(within(convites).getByRole("link", { name: "Conferir e aprovar" })).toHaveAttribute("href", "/team/invites/i1");
    expect(screen.getByRole("link", { name: "Convidar pessoa" })).toHaveAttribute("href", "/team/invites/new");
  });

  it("convidar: só o nome salva pré-cadastro; Patrão mostra o aviso de controle total e não oferece permissões", async () => {
    const calls = mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": meAdmin,
      "GET /api/v1/branches": { body: { items: [{ id: "b1", name: "Matriz", timezone: "America/Sao_Paulo", status: "ACTIVE", active_people: 1, created_at: "" }] } },
      "POST /api/v1/team/invites": { status: 201, body: inv({ account_status: "INCOMPLETE", role_template: null, status_label: "Cadastro incompleto" }) },
      "GET /api/v1/team/invites/i1": { body: { invite: inv({ account_status: "INCOMPLETE", role_template: null, status_label: "Cadastro incompleto" }), grants: [], confirmed_name: null, confirmed_email: null, confirmed_phone: null, email_verified: false, history: [] } } });
    const u = userEvent.setup();
    renderAt("/team/invites/new");
    await u.type(await screen.findByLabelText("Nome *"), "Joana");
    await u.click(screen.getByRole("radio", { name: /Patrão — acesso completo/ }));
    expect(screen.getByRole("note")).toHaveTextContent(/Controle total da empresa.*não pode ser limitado/);
    expect(screen.queryByText(/Perfil personalizado/)).not.toBeInTheDocument();
    await u.click(screen.getByRole("radio", { name: /Ainda não definir/ }));
    await u.click(screen.getByRole("button", { name: "Salvar pré-cadastro" }));
    const post = calls.find((c) => c.url === "/api/v1/team/invites" && c.init.method === "POST")!;
    expect(JSON.parse(String(post.init.body))).toMatchObject({ display_name: "Joana", role_template: null, issue: false });
    expect(await screen.findByText("Sem perfil definido: nenhum acesso. Edite o cadastro para preparar o acesso.")).toBeInTheDocument();
  });

  it("aprovação envia a versão do acesso conferido e destaca o acesso completo do novo patrão", async () => {
    const calls = mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": meAdmin,
      "GET /api/v1/team/invites/i1": { body: { invite: inv(), grants: [], confirmed_name: "Joana Souza", confirmed_email: "j@ex.com",
        confirmed_phone: null, email_verified: true, history: [{ at: "2026-11-30T12:00:00Z", action: "first_access.completed", actor_name: "Joana Souza", details: {} }] } },
      "POST /api/v1/team/invites/i1/approve": { body: inv({ account_status: "ACTIVE", status_label: "Ativo" }) } });
    vi.stubGlobal("confirm", () => true);
    const u = userEvent.setup();
    renderAt("/team/invites/i1");
    expect((await screen.findAllByText(/acesso completo à empresa/, { selector: "strong" })).length).toBeGreaterThan(0);
    expect(screen.getByText("Concluiu primeiro acesso")).toBeInTheDocument();
    await u.click(screen.getByRole("button", { name: "Aprovar e ativar" }));
    const post = calls.find((c) => c.url.endsWith("/approve"))!;
    expect(JSON.parse(String(post.init.body))).toEqual({ access_version: 3 });
  });

  it("quando a API pede entrada recente, oferece entrar de novo", async () => {
    mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": meAdmin,
      "GET /api/v1/team/invites/i1": { body: { invite: inv(), grants: [], confirmed_name: "Joana", confirmed_email: "j@ex.com", confirmed_phone: null, email_verified: true, history: [] } },
      "POST /api/v1/team/invites/i1/approve": { status: 403, body: { status: 403, code: "FORBIDDEN", detail: "Confirme sua identidade", errors: [{ field: "reauth", message: "x" }] } } });
    vi.stubGlobal("confirm", () => true);
    const u = userEvent.setup();
    renderAt("/team/invites/i1");
    await u.click(await screen.findByRole("button", { name: "Aprovar e ativar" }));
    expect(await screen.findByRole("button", { name: "Entrar de novo e continuar" })).toBeInTheDocument();
  });
});
