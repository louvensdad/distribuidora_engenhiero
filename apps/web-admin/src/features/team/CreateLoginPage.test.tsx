import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router";
import { SessionProvider } from "../../session/SessionContext";
import { App } from "../../app/App";
import { caps, me, mockFetch } from "../../test/fixtures";
import { suggestUsername } from "./CreateLoginPage";

afterEach(() => vi.unstubAllGlobals());
const session = { body: { web_login: "CONFIGURADO", authenticated: true, login_url: "/oauth2/authorization/engenheiro" } };
const meAdmin = { body: me({ admin: true, capabilities: caps("users.view", "users.edit_draft", "permissions.view", "permissions.edit_draft") }) };
const branches = { body: { items: [{ id: "b1", name: "Matriz", timezone: "America/Sao_Paulo", status: "ACTIVE", active_people: 1, created_at: "" }] } };
const renderAt = (p: string) => render(<MemoryRouter initialEntries={[p]}><SessionProvider><App /></SessionProvider></MemoryRouter>);

describe("Criar login (ADR-044)", () => {
  it("sugere o usuário pelo nome", () => {
    expect(suggestUsername("João da Silva Araújo")).toBe("joao.araujo");
    expect(suggestUsername("Zé")).toBe("ze");
  });

  it("nome, usuário, função e senha numa tela; mostra usuário, senha e aplicativo", async () => {
    const calls = mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": meAdmin, "GET /api/v1/branches": branches,
      "GET /api/v1/employees/unlinked-accounts": { body: { items: [], account_creation: "CONFIGURED" } },
      "POST /api/v1/team/logins": { body: { username: "joao.silva", temporary_password: "PrimeiroAcesso2026", provider: "keycloak", note: "", role_templates: ["BALCAO", "RECEBIMENTO"],
        employee: { id: "e1", full_name: "João Silva", job_position: "Balconista", account: { user_id: "u1", display_name: "João Silva", status: "ACTIVE", role_template: "BALCAO", sector: "RETIRADA" } } } } });
    const u = userEvent.setup();
    renderAt("/team/logins/new");
    await u.type(await screen.findByLabelText("Nome *"), "João Silva");
    expect(screen.getByLabelText("Usuário *")).toHaveValue("joao.silva");
    await u.click(screen.getByRole("checkbox", { name: /Balconista/ }));
    await u.click(screen.getByRole("checkbox", { name: /Conferente de recebimento/ }));
    await u.type(screen.getByLabelText("Senha do primeiro acesso"), "PrimeiroAcesso2026");
    await u.click(screen.getByRole("button", { name: "Criar login" }));
    const post = calls.find((c) => c.url === "/api/v1/team/logins")!;
    expect(JSON.parse(String(post.init.body))).toMatchObject({ full_name: "João Silva", username: "joao.silva", role_templates: ["BALCAO", "RECEBIMENTO"], password: "PrimeiroAcesso2026" });
    expect(new Headers(post.init.headers).get("Idempotency-Key")).toMatch(/^web-/);
    expect(await screen.findByRole("heading", { name: "Login criado" })).toBeInTheDocument();
    expect(screen.getByText("PrimeiroAcesso2026")).toBeInTheDocument();
    expect(screen.getByText("Balconista, Conferente de recebimento")).toBeInTheDocument();
    expect(screen.getByText(/App Engenheiro Retirada \(baixe/)).toBeInTheDocument();
  });

  it("sem credencial do provedor avisa NÃO CONFIGURADA", async () => {
    mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": meAdmin, "GET /api/v1/branches": branches,
      "GET /api/v1/employees/unlinked-accounts": { body: { items: [], account_creation: "NOT_CONFIGURED" } } });
    renderAt("/team/logins/new");
    expect(await screen.findByText("Criação de conta NÃO CONFIGURADA")).toBeInTheDocument();
  });
});
