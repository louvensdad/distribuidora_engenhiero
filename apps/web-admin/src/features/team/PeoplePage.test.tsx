import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router";
import { App } from "../../app/App";
import { me, mockFetch } from "../../test/fixtures";
import { SessionProvider } from "../../session/SessionContext";

afterEach(() => vi.unstubAllGlobals());
const session = { body: { web_login: "CONFIGURADO", authenticated: true, login_url: "/oauth2/authorization/engenheiro" } };
const renderPage = () => render(<MemoryRouter initialEntries={["/team/people"]}><SessionProvider><App /></SessionProvider></MemoryRouter>);

describe("Equipe e convites", () => {
  it("mostra situação de conta e de convite separadamente, incluindo pré-cadastro sem convite", async () => {
    mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me() },
      "GET /api/v1/users": { body: { items: [], next_cursor: null } },
      "GET /api/v1/team/invites": { body: [
        { id: "draft", display_name: "Pessoa", email: null, role_template: null, clients: [], account_status: "INCOMPLETE", invite_status: null, expires_at: null, link: null },
        { id: "invite", display_name: "Patrão", email: null, role_template: "ADMIN", clients: ["engenheiro-web", "engenheiro-gestao"], account_status: "AWAITING_APPROVAL", invite_status: "PENDING", expires_at: "2026-12-01T00:00:00Z", link: null },
      ] },
    });
    renderPage();
    expect(await screen.findByText(/Pessoa · Sem perfil · Cadastro incompleto/)).toBeInTheDocument();
    expect(screen.getByText(/Patrão · ADMIN · Aguardando aprovação · Convite: Pendente/)).toBeInTheDocument();
  });

  it("cria pré-cadastro só com nome e não oferece link ativo", async () => {
    const calls = mockFetch({
      "GET /bff/session": session,
      "GET /api/v1/me/capabilities": { body: me() },
      "GET /api/v1/users": { body: { items: [], next_cursor: null } },
      "GET /api/v1/team/invites": { body: [] },
      "POST /api/v1/team/invites": { status: 201, body: { id: "draft", display_name: "Joana", email: null, role_template: null, clients: [], account_status: "INCOMPLETE", invite_status: null, expires_at: null, link: null } },
    });
    renderPage();
    await userEvent.click(await screen.findByRole("button", { name: "Convidar pessoa" }));
    await userEvent.type(screen.getByLabelText("Nome"), "Joana");
    await userEvent.click(screen.getByRole("button", { name: "Salvar pré-cadastro" }));
    expect(await screen.findByText("Pré-cadastro salvo sem acesso. Configure o perfil e os acessos antes de emitir um convite.")).toBeInTheDocument();
    await waitFor(() => expect(calls.some((c) => c.init.method === "POST" && c.url === "/api/v1/team/invites")).toBe(true));
    expect(calls.find((c) => c.init.method === "POST")?.init.body).toContain('"role_template":null');
  });
});
