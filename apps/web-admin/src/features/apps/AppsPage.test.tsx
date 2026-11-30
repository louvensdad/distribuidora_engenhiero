import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router";
import QRCode from "qrcode";
import { AppsArea, AppsPage, appPageUrl } from "./AppsPage";
import { mockFetch } from "../../test/fixtures";

const app = (client: string, over = {}) => ({ client_id: client, name: client, package_name: "br.com." + client,
  version: "0.1.0", build: 92, size_bytes: 56 * 1024 * 1024, sha256: "abc", certificate_sha256: "c8bea906",
  published_at: "2026-11-30T17:40:00Z", available: true, ...over });
const four = { status: "CONFIGURADO", items: [app("engenheiro-gestao"), app("engenheiro-retirada"), app("engenheiro-entregas"),
  app("engenheiro-contabil", { available: false, version: null, build: null, size_bytes: null, published_at: null })] };

afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); sessionStorage.clear(); window.history.replaceState({}, "", "/"); });

const cardsOf = (c: HTMLElement) => Array.from(c.querySelectorAll<HTMLElement>("li.apps-app"));
const area = (path = "/aplicativos") => render(
  <MemoryRouter initialEntries={[path]}>
    <Routes>
      <Route path="/aplicativos" element={<AppsArea />} />
      <Route path="/aplicativos/:clientId" element={<AppsArea />} />
    </Routes>
  </MemoryRouter>,
);

describe("área Aplicativos", () => {
  it("patrão: quatro cartões com ícone, versão, build, data, tamanho, download e QR; o não publicado fica em preparação", async () => {
    mockFetch({ "GET /api/v1/app-downloads": { body: four } });
    const { container } = area();
    await screen.findByRole("heading", { name: "Engenheiro Patrão" });
    const cards = cardsOf(container);
    expect(cards).toHaveLength(4);
    expect(screen.getByRole("heading", { name: "Engenheiro Retirada e Fornecedores" })).toBeInTheDocument();
    expect(screen.getByRole("heading", { name: "Engenheiro Entregas e Motorista" })).toBeInTheDocument();
    expect(screen.getByRole("heading", { name: "Engenheiro Contador" })).toBeInTheDocument();
    const retirada = cards[1]!;
    expect(within(retirada).getByText("0.1.0 (build 92)")).toBeInTheDocument();
    expect(within(retirada).getByText("30/11/2026, 14:40")).toBeInTheDocument();
    expect(within(retirada).getByText("56 MB")).toBeInTheDocument();
    expect(within(retirada).getByRole("link", { name: "Baixar para Android" }))
      .toHaveAttribute("href", "/api/v1/app-downloads/engenheiro-retirada/apk");
    expect(await within(retirada).findByRole("img", { name: /QR Code/ })).toBeInTheDocument();
    expect(within(retirada).getByText("Como instalar e atualizar")).toBeInTheDocument();
    // Sem APK: nenhum botão de download, só "Em preparação".
    expect(within(cards[3]!).getByText("Em preparação")).toBeInTheDocument();
    expect(within(cards[3]!).queryByRole("link", { name: "Baixar para Android" })).not.toBeInTheDocument();
    expect(screen.getAllByRole("link", { name: "Baixar para Android" })).toHaveLength(3);
    expect(screen.getByText(/Não há atualização automática/)).toBeInTheDocument();
  });

  it("QR Code aponta só para a página protegida do app — sem senha, sessão ou convite", async () => {
    const spy = vi.spyOn(QRCode, "toString");
    mockFetch({ "GET /api/v1/app-downloads": { body: four } });
    area();
    await screen.findAllByRole("img", { name: /QR Code/ });
    const urls = spy.mock.calls.map((c) => String(c[0]));
    expect(urls).toContain(window.location.origin + "/aplicativos/engenheiro-retirada");
    for (const u of urls) expect(u).toMatch(new RegExp("^" + window.location.origin + "/aplicativos/engenheiro-[a-z]+$"));
    expect(appPageUrl("engenheiro-gestao")).not.toMatch(/[?#]/);
  });

  it("página de um app (destino do QR) mostra só aquele app", async () => {
    mockFetch({ "GET /api/v1/app-downloads": { body: four } });
    const { container } = area("/aplicativos/engenheiro-entregas");
    expect(await screen.findByRole("heading", { name: "Engenheiro Entregas e Motorista" })).toBeInTheDocument();
    expect(cardsOf(container)).toHaveLength(1);
    expect(screen.getByRole("link", { name: "Ver todos os aplicativos" })).toBeInTheDocument();
  });

  it("app não liberado para a pessoa: avisa e não oferece download", async () => {
    mockFetch({ "GET /api/v1/app-downloads": { body: { status: "CONFIGURADO", items: [app("engenheiro-retirada")] } } });
    area("/aplicativos/engenheiro-gestao");
    expect(await screen.findByText("Este aplicativo não está liberado para a sua conta.")).toBeInTheDocument();
    expect(screen.queryByRole("link", { name: "Baixar para Android" })).not.toBeInTheDocument();
  });
});

describe("página avulsa (sem o site do patrão)", () => {
  it("sem login: só o botão de entrar, que volta para a página do app depois", async () => {
    window.history.replaceState({}, "", "/aplicativos/engenheiro-retirada");
    mockFetch({ "GET /api/v1/app-downloads": { status: 401, body: { code: "UNAUTHENTICATED" } } });
    render(<AppsPage />);
    const entrar = await screen.findByRole("link", { name: "Entrar" });
    expect(entrar).toHaveAttribute("href", "/oauth2/authorization/engenheiro");
    expect(screen.queryByText(/Baixar/)).not.toBeInTheDocument();
    entrar.click();
    expect(sessionStorage.getItem("engenheiro:voltar")).toBe("/aplicativos/engenheiro-retirada");
  });

  it("balconista: só o app liberado", async () => {
    window.history.replaceState({}, "", "/aplicativos");
    mockFetch({ "GET /api/v1/app-downloads": { body: { status: "CONFIGURADO", items: [app("engenheiro-retirada")] } } });
    render(<AppsPage />);
    expect(await screen.findByRole("heading", { name: "Engenheiro Retirada e Fornecedores" })).toBeInTheDocument();
    expect(screen.queryByText("Engenheiro Patrão")).not.toBeInTheDocument();
  });

  it("conta sem vínculo ativo: sem lista", async () => {
    mockFetch({ "GET /api/v1/app-downloads": { status: 403, body: { code: "FORBIDDEN" } } });
    render(<AppsPage />);
    expect(await screen.findByText("Sua conta não tem acesso ativo")).toBeInTheDocument();
  });
});
