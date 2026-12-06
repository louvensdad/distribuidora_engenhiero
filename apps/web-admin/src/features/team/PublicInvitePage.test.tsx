import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { PublicInvitePage, tokenFromHash } from "./PublicInvitePage";
import { mockFetch } from "../../test/fixtures";

const T = "x".repeat(43);
const session = { body: { web_login: "CONFIGURADO", authenticated: false, login_url: "/oauth2/authorization/engenheiro" } };
const landing = (over = {}) => ({ body: { status: "READY", organization_name: "Distribuidora Engenheiro", prepared_name: "Joana",
  step: "DATA", recipient_defined: true, email_service: true, confirmed_name: null, confirmed_phone: null, ...over } });

afterEach(() => { vi.unstubAllGlobals(); window.history.replaceState({}, "", "/primeiro-acesso"); });

describe("primeiro acesso (ADR-039)", () => {
  it("boas-vindas mostra só empresa e nome; o token vai no corpo, nunca na URL", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + T);
    const calls = mockFetch({ "GET /bff/session": session, "POST /api/v1/public/team-invites/inspect": landing() });
    render(<PublicInvitePage />);
    expect(await screen.findByRole("heading", { name: "Boas-vindas à Distribuidora Engenheiro" })).toBeInTheDocument();
    expect(screen.getByText("Joana")).toBeInTheDocument();
    const req = calls.find((c) => c.url === "/api/v1/public/team-invites/inspect")!;
    expect(JSON.parse(String(req.init.body))).toEqual({ token: T });
    expect(calls.every((c) => !c.url.includes(T))).toBe(true);
  });

  it("fluxo completo: dados com privacidade → código → senha → conferência → aguardando aprovação", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + T);
    const calls = mockFetch({
      "GET /bff/session": session,
      "POST /api/v1/public/team-invites/inspect": landing(),
      "POST /api/v1/public/team-invites/data": landing({ status: "IN_PROGRESS", step: "VERIFY" }),
      "POST /api/v1/public/team-invites/verify-email": landing({ status: "IN_PROGRESS", step: "PASSWORD" }),
      "POST /api/v1/public/team-invites/summary": { body: { display_name: "Joana", email: "joana@ex.com", email_verified: true, phone: null,
        profile: "ADMIN", full_access: true, custom: false, clients: ["engenheiro-web", "engenheiro-gestao"], branch_name: "Matriz", approval_required: true } },
      "POST /api/v1/public/team-invites/complete": { body: { status: "AWAITING_APPROVAL" } },
    });
    const u = userEvent.setup();
    render(<PublicInvitePage />);
    await u.click(await screen.findByRole("button", { name: "Começar" }));
    await u.type(screen.getByLabelText("E-mail"), "joana@ex.com");
    await u.click(screen.getByRole("checkbox", { name: /aviso de privacidade/ }));
    await u.click(screen.getByRole("button", { name: /Enviar código/ }));
    await u.type(await screen.findByLabelText("Código"), "123456");
    await u.click(screen.getByRole("button", { name: "Confirmar código" }));
    await u.type(await screen.findByLabelText(/^Senha/), "Senha-Forte-123");
    await u.type(screen.getByLabelText("Confirme a senha"), "Senha-Forte-123");
    await u.click(screen.getByRole("button", { name: /Continuar para a conferência/ }));
    expect(await screen.findByText(/Patrão — acesso completo à empresa/)).toBeInTheDocument();
    await u.click(screen.getByRole("button", { name: "Concluir cadastro" }));
    expect(await screen.findByRole("heading", { name: "Aguardando aprovação" })).toBeInTheDocument();
    const complete = calls.find((c) => c.url.endsWith("/complete"))!;
    expect(Object.keys(JSON.parse(String(complete.init.body))).sort()).toEqual(["password", "password_confirmation", "token"]);
    // Nenhum passo envia perfil, permissões ou empresa.
    expect(calls.every((c) => !/role_template|organization_id|clients/.test(String(c.init.body ?? "")))).toBe(true);
  });

  it("convite já utilizado mostra a mensagem e o botão Ir para o login", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + T);
    mockFetch({ "GET /bff/session": session, "POST /api/v1/public/team-invites/inspect": { body: { status: "USED" } } });
    render(<PublicInvitePage />);
    expect(await screen.findByRole("heading", { name: "Este convite já foi utilizado. Entre com sua conta." })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Ir para o login" })).toHaveAttribute("href", "/oauth2/authorization/engenheiro");
  });

  it("expirado e cancelado orientam a pedir novo convite", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + T);
    mockFetch({ "GET /bff/session": session, "POST /api/v1/public/team-invites/inspect": { body: { status: "EXPIRED" } } });
    render(<PublicInvitePage />);
    expect(await screen.findByRole("heading", { name: "Convite expirado" })).toBeInTheDocument();
    expect(screen.getByText(/Peça um novo convite ao patrão/)).toBeInTheDocument();
  });

  it("retoma na etapa guardada no servidor e avisa quando o e-mail não está configurado", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + T);
    mockFetch({ "GET /bff/session": session, "POST /api/v1/public/team-invites/inspect": landing({ status: "IN_PROGRESS", step: "DATA", email_service: false, confirmed_name: "Joana S." }) });
    render(<PublicInvitePage />);
    expect(await screen.findByDisplayValue("Joana S.")).toBeInTheDocument();
    expect(screen.getByText(/NÃO está configurada/)).toHaveTextContent(/patrão confere e aprova/);
    expect(screen.getByRole("button", { name: "Continuar" })).toBeInTheDocument();
  });

  it("e-mail que já tem conta leva ao login e volta ao convite", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + T);
    mockFetch({
      "GET /bff/session": session,
      "POST /api/v1/public/team-invites/inspect": landing({ status: "IN_PROGRESS", step: "PASSWORD" }),
      "POST /api/v1/public/team-invites/summary": { body: { display_name: "Joana", email: "j@ex.com", email_verified: true, phone: null, profile: "BALCAO",
        full_access: false, custom: false, clients: ["engenheiro-retirada"], branch_name: "Matriz", approval_required: false } },
      "POST /api/v1/public/team-invites/complete": { body: { status: "EXISTING_ACCOUNT" } },
    });
    const u = userEvent.setup();
    render(<PublicInvitePage />);
    await u.type(await screen.findByLabelText(/^Senha/), "Senha-Forte-123");
    await u.type(screen.getByLabelText("Confirme a senha"), "Senha-Forte-123");
    await u.click(screen.getByRole("button", { name: /Continuar para a conferência/ }));
    await u.click(await screen.findByRole("button", { name: "Concluir cadastro" }));
    expect(await screen.findByRole("heading", { name: "Você já tem uma conta" })).toBeInTheDocument();
    await u.click(screen.getByRole("link", { name: "Entrar com minha conta" }));
    expect(sessionStorage.getItem("engenheiro:voltar")).toBe("/primeiro-acesso/#" + T);
  });

  it("limpa o que apps de mensagem colam no link, sem mexer no token", () => {
    expect(tokenFromHash("#" + T)).toBe(T);
    expect(tokenFromHash("#" + T + ".")).toBe(T);
    expect(tokenFromHash("#" + T + ")")).toBe(T);
    expect(tokenFromHash("#%20" + T + "%20")).toBe(T);
    expect(tokenFromHash("#" + T + "\u200b")).toBe(T);
    expect(tokenFromHash("#abc-def_ghi")).toBe("abc-def_ghi");
  });

  it("link substituído tem mensagem própria; colar outro link na mesma aba confere o novo", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + "a".repeat(52));
    const calls = mockFetch({ "GET /bff/session": session, "POST /api/v1/public/team-invites/inspect": { body: { status: "REPLACED" } } });
    render(<PublicInvitePage />);
    expect(await screen.findByText("Este link foi substituído")).toBeInTheDocument();
    mockFetch({ "GET /bff/session": session, "POST /api/v1/public/team-invites/inspect": landing() });
    window.history.replaceState({}, "", "/primeiro-acesso/#" + "b".repeat(52));
    window.dispatchEvent(new HashChangeEvent("hashchange"));
    expect(await screen.findByRole("heading", { name: "Boas-vindas à Distribuidora Engenheiro" })).toBeInTheDocument();
    expect(calls.filter((c) => c.url.endsWith("/inspect"))).toHaveLength(1);
  });

  it("falha de rede não vira “convite indisponível”", async () => {
    window.history.replaceState({}, "", "/primeiro-acesso/#" + T);
    vi.stubGlobal("fetch", vi.fn(async (url: string) => {
      if (url === "/bff/session") return new Response(JSON.stringify(session.body), { status: 200 });
      throw new TypeError("Failed to fetch");
    }));
    render(<PublicInvitePage />);
    expect(await screen.findByRole("button", { name: /Tentar novamente/i })).toBeInTheDocument();
    expect(screen.queryByText("Convite indisponível")).not.toBeInTheDocument();
  });
});
