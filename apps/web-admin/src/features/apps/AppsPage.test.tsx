import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { AppsPage } from "./AppsPage";
import { mockFetch } from "../../test/fixtures";

const app = (over = {}) => ({ client_id: "engenheiro-retirada", name: "Engenheiro Retirada", package_name: "br.com.engenheiro.retirada",
  version: "0.1.0", build: 92, size_bytes: 25 * 1024 * 1024, sha256: "abc", certificate_sha256: "c8bea906", available: true, ...over });

afterEach(() => { vi.unstubAllGlobals(); sessionStorage.clear(); });

describe("página de aplicativos", () => {
  it("sem login: só o botão de entrar, que volta para esta página", async () => {
    mockFetch({ "GET /api/v1/app-downloads": { status: 401, body: { code: "UNAUTHENTICATED" } } });
    render(<AppsPage />);
    const entrar = await screen.findByRole("link", { name: "Entrar" });
    expect(entrar).toHaveAttribute("href", "/oauth2/authorization/engenheiro");
    expect(screen.queryByText(/Baixar APK/)).not.toBeInTheDocument();
    entrar.click();
    expect(sessionStorage.getItem("engenheiro:voltar")).toBe("/aplicativos");
  });

  it("mostra só os apps liberados, com versão, build e link de download", async () => {
    mockFetch({ "GET /api/v1/app-downloads": { body: { status: "CONFIGURADO", items: [app(),
      app({ client_id: "engenheiro-contabil", name: "Engenheiro Contábil", available: false, version: null, build: null })] } } });
    render(<AppsPage />);
    expect(await screen.findByText("Engenheiro Retirada")).toBeInTheDocument();
    expect(screen.getByText(/Versão 0.1.0 \(build 92\) · 25 MB/)).toBeInTheDocument();
    const links = screen.getAllByRole("link", { name: "Baixar APK" });
    expect(links).toHaveLength(1);
    expect(links[0]).toHaveAttribute("href", "/api/v1/app-downloads/engenheiro-retirada/apk");
    expect(screen.getByText(/Ainda não publicado/)).toBeInTheDocument();
    expect(screen.queryByText(/Engenheiro Patrão/)).not.toBeInTheDocument();
  });

  it("conta sem vínculo ativo: sem lista", async () => {
    mockFetch({ "GET /api/v1/app-downloads": { status: 403, body: { code: "FORBIDDEN" } } });
    render(<AppsPage />);
    expect(await screen.findByText("Sua conta não tem acesso ativo")).toBeInTheDocument();
  });
});
