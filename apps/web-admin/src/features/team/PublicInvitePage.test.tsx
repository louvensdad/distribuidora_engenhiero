import { afterEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { PublicInvitePage } from "./PublicInvitePage";
import { mockFetch } from "../../test/fixtures";

afterEach(() => {
  vi.unstubAllGlobals();
  window.history.replaceState({}, "", "/primeiro-acesso");
});

describe("primeiro acesso público", () => {
  it("confere o token pelo servidor e mostra somente a boas-vindas", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + "x".repeat(43));
    const calls = mockFetch({
      "GET /bff/session": { body: { web_login: "CONFIGURADO", authenticated: false, login_url: "/oauth2/authorization/engenheiro" } },
      "POST /api/v1/public/team-invites/inspect": { body: { status: "READY", organization_name: "Distribuidora Engenheiro", prepared_name: "Joana" } },
    });
    render(<PublicInvitePage />);
    expect(await screen.findByRole("heading", { name: "Boas-vindas à Distribuidora Engenheiro" })).toBeInTheDocument();
    expect(screen.getByText(/Olá, Joana/)).toBeInTheDocument();
    expect(screen.getByText(/Usaremos seu e-mail para verificar sua identidade/)).toBeInTheDocument();
    const request = calls.find((c) => c.url === "/api/v1/public/team-invites/inspect")!;
    expect(JSON.parse(String(request.init.body))).toEqual({ token: "x".repeat(43) });
    expect(request.url).not.toContain("x".repeat(20));
  });

  it("não expõe informação interna quando o token não está disponível", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + "x".repeat(43));
    mockFetch({
      "GET /bff/session": { body: { web_login: "CONFIGURADO", authenticated: false, login_url: "/oauth2/authorization/engenheiro" } },
      "POST /api/v1/public/team-invites/inspect": { body: { status: "UNAVAILABLE", organization_name: null, prepared_name: null } },
    });
    render(<PublicInvitePage />);
    expect(await screen.findByRole("heading", { name: "Convite indisponível" })).toBeInTheDocument();
    expect(screen.queryByText(/saldo|fornecedor|cliente|pedido/i)).not.toBeInTheDocument();
  });

  it("explica quando o convite expirou", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + "x".repeat(43));
    mockFetch({
      "GET /bff/session": { body: { web_login: "CONFIGURADO", authenticated: false, login_url: "/oauth2/authorization/engenheiro" } },
      "POST /api/v1/public/team-invites/inspect": { body: { status: "EXPIRED", organization_name: null, prepared_name: null } },
    });
    render(<PublicInvitePage />);
    expect(await screen.findByRole("heading", { name: "Convite expirado" })).toBeInTheDocument();
  });

  it("mostra Google somente se configurado e guarda o retorno ao convite", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + "x".repeat(43));
    mockFetch({
      "GET /bff/session": { body: { web_login: "CONFIGURADO", authenticated: false, login_url: "/oauth2/authorization/engenheiro", google_login: "CONFIGURADO" } },
      "POST /api/v1/public/team-invites/inspect": { body: { status: "READY", organization_name: "Distribuidora Engenheiro", prepared_name: "Joana" } },
    });
    render(<PublicInvitePage />);
    const google = await screen.findByRole("link", { name: "Entrar com Google" });
    expect(google).toHaveAttribute("href", "/oauth2/authorization/engenheiro?idp=google");
    fireEvent.click(google);
    expect(sessionStorage.getItem("engenheiro:voltar")).toBe("/primeiro-acesso/#" + "x".repeat(43));
  });

  it("explica link utilizado e oferece o login normal", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + "x".repeat(43));
    mockFetch({
      "GET /bff/session": { body: { web_login: "CONFIGURADO", authenticated: false, login_url: "/oauth2/authorization/engenheiro" } },
      "POST /api/v1/public/team-invites/inspect": { body: { status: "USED", organization_name: null, prepared_name: null } },
    });
    render(<PublicInvitePage />);
    expect(await screen.findByRole("heading", { name: "Este convite já foi utilizado. Entre com sua conta." })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Ir para o login" })).toHaveAttribute("href", "/oauth2/authorization/engenheiro");
  });
});
