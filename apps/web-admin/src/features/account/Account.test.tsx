import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router";
import { SessionProvider } from "../../session/SessionContext";
import { App } from "../../app/App";
import { me, mockFetch } from "../../test/fixtures";

afterEach(() => vi.unstubAllGlobals());

const session = { body: { web_login: "CONFIGURADO", authenticated: true, login_url: "/oauth2/authorization/engenheiro" } };
const metodos = (linked: boolean, password = true) => ({ body: { status: "CONFIGURADO", password,
  social: [{ provider: "google", status: "CONFIGURADO", linked, email: linked ? "patrao@gmail.com" : null }] } });
const sessoes = { body: [
  { id: "s1", ip_address: "10.0.0.1", started_at: "2026-11-30T10:00:00Z", last_access_at: "2026-11-30T11:00:00Z",
    clients: ["engenheiro-web"], method: "GOOGLE", current: true },
  { id: "s2", ip_address: "10.0.0.2", started_at: "2026-11-29T10:00:00Z", last_access_at: "2026-11-29T11:00:00Z",
    clients: ["engenheiro-gestao"], method: "PASSWORD", current: false },
] };

function renderAt(path: string) {
  return render(<MemoryRouter initialEntries={[path]}><SessionProvider><App /></SessionProvider></MemoryRouter>);
}

describe("Minha conta (ADR-037)", () => {
  it("sem vínculo: oferece 'Vincular conta Google' pelo login do servidor; lista sessões com a forma de entrada", async () => {
    mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": { body: me({ admin: true }) },
      "GET /api/v1/me/login-methods": metodos(false), "GET /api/v1/me/sessions": sessoes });
    renderAt("/minha-conta");
    const vincular = await screen.findByRole("link", { name: /vincular conta google/i });
    expect(vincular).toHaveAttribute("href", "/oauth2/authorization/engenheiro?vincular=google");
    expect(await screen.findByText(/entrou com google/i)).toBeInTheDocument();
    expect(screen.getByText(/entrou com usuário e senha/i)).toBeInTheDocument();
    // Só a OUTRA sessão tem "Encerrar"; a atual sai por "Encerrar todas" (ou Sair).
    expect(screen.getAllByRole("button", { name: /^encerrar$/i })).toHaveLength(1);
  });

  it("volta do vínculo confirma na API; desvincular e encerrar sessão chamam o servidor", async () => {
    const calls = mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": { body: me({ admin: true }) },
      "GET /api/v1/me/login-methods": metodos(true), "GET /api/v1/me/sessions": sessoes,
      "POST /api/v1/me/login-methods/google/confirm-link": metodos(true),
      "POST /api/v1/me/login-methods/google/unlink": metodos(false),
      "POST /api/v1/me/sessions/s2/end": { status: 204 } });
    vi.stubGlobal("confirm", () => true);
    renderAt("/minha-conta?vinculo=google");
    expect(await screen.findByText(/conta google vinculada/i)).toBeInTheDocument();
    expect(calls.some((c) => c.url.endsWith("/google/confirm-link"))).toBe(true);
    expect(await screen.findByText("patrao@gmail.com")).toBeInTheDocument();

    await userEvent.click(screen.getByRole("button", { name: /desvincular/i }));
    expect(calls.some((c) => c.url.endsWith("/google/unlink") && c.init.method === "POST")).toBe(true);
    await userEvent.click(within(screen.getByRole("region", { name: /sessões/i })).getByRole("button", { name: /^encerrar$/i }));
    expect(calls.some((c) => c.url.endsWith("/sessions/s2/end"))).toBe(true);
  });

  it("sem senha não deixa desvincular (ficaria sem forma de entrar)", async () => {
    mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": { body: me({ admin: true }) },
      "GET /api/v1/me/login-methods": metodos(true, false), "GET /api/v1/me/sessions": sessoes });
    renderAt("/minha-conta");
    expect(await screen.findByRole("button", { name: /desvincular/i })).toBeDisabled();
  });

  it("vínculo cancelado no Google mostra mensagem e não confirma nada", async () => {
    const calls = mockFetch({ "GET /bff/session": session, "GET /api/v1/me/capabilities": { body: me({ admin: true }) },
      "GET /api/v1/me/login-methods": metodos(false), "GET /api/v1/me/sessions": sessoes });
    renderAt("/minha-conta?vinculo=cancelado");
    expect(await screen.findByText(/vínculo cancelado no google/i)).toBeInTheDocument();
    expect(calls.some((c) => c.url.includes("confirm-link"))).toBe(false);
  });
});
