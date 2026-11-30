import { useEffect, useState } from "react";
import marca from "../../assets/marca.svg";
import { ApiError, api } from "../../api/http";
import type { AppDownloads } from "../../api/types";
import { rememberReturn } from "../../session/returnPath";

type State =
  | { kind: "loading" }
  | { kind: "anonymous" }
  | { kind: "no-access" }
  | { kind: "error" }
  | { kind: "ready"; data: AppDownloads };

const mb = (n: number | null) => (n ? (n / 1024 / 1024).toLocaleString("pt-BR", { maximumFractionDigits: 1 }) + " MB" : "");

/**
 * Página "Aplicativos" (/aplicativos): depois de entrar, cada pessoa vê e baixa só os APKs dos apps liberados para
 * ela. Não mostra nenhum dado da empresa; sem login, só o botão de entrar.
 */
export function AppsPage() {
  const [state, setState] = useState<State>({ kind: "loading" });

  useEffect(() => {
    const ctl = new AbortController();
    api.get<AppDownloads>("/api/v1/app-downloads", ctl.signal)
      .then(({ data }) => setState({ kind: "ready", data }))
      .catch((e: unknown) => {
        if (ctl.signal.aborted) return;
        if (e instanceof ApiError && e.status === 401) return setState({ kind: "anonymous" });
        if (e instanceof ApiError && e.status === 403) return setState({ kind: "no-access" });
        setState({ kind: "error" });
      });
    return () => ctl.abort();
  }, []);

  return (
    <main className="entry">
      <section className="entry-card apps-card" aria-labelledby="apps-titulo">
        <img className="entry-brand" src={marca} alt="" />
        <h1 id="apps-titulo">Aplicativos para Android</h1>
        {state.kind === "loading" && <p className="muted" role="status">Carregando…</p>}
        {state.kind === "anonymous" && (
          <>
            <p>Entre com a sua conta para ver os aplicativos liberados para você.</p>
            <a className="btn btn-primary btn-large" href="/oauth2/authorization/engenheiro"
               onClick={() => rememberReturn("/aplicativos")}>Entrar</a>
          </>
        )}
        {state.kind === "no-access" && (
          <div className="state" role="alert">
            <h2>Sua conta não tem acesso ativo</h2>
            <p>Peça ao patrão para conferir o seu cadastro.</p>
            <a href="/recuperar-acesso">Perdeu o acesso?</a>
          </div>
        )}
        {state.kind === "error" && <p className="notice notice-error" role="alert">Não foi possível carregar. Tente de novo.</p>}
        {state.kind === "ready" && <AppList data={state.data} />}
      </section>
    </main>
  );
}

function AppList({ data }: { data: AppDownloads }) {
  if (data.items.length === 0) {
    return <p>Nenhum aplicativo está liberado para a sua conta. Se precisar de um, peça ao patrão.</p>;
  }
  return (
    <>
      <p className="muted">Mostramos só os aplicativos liberados para a sua conta.</p>
      {data.status === "NAO_CONFIGURADO" && (
        <p className="notice" role="status">Os arquivos dos aplicativos ainda não foram publicados neste servidor.</p>
      )}
      <ul className="apps-list">
        {data.items.map((a) => (
          <li key={a.client_id} className="apps-item">
            <div>
              <strong>{a.name}</strong>
              {a.available
                ? <span className="muted small"> Versão {a.version} (build {a.build}) · {mb(a.size_bytes)}</span>
                : <span className="muted small"> Ainda não publicado</span>}
            </div>
            {a.available && (
              <a className="btn btn-primary" href={`/api/v1/app-downloads/${a.client_id}/apk`} download>Baixar APK</a>
            )}
          </li>
        ))}
      </ul>
      <details className="apps-help">
        <summary>Como instalar no celular ou tablet</summary>
        <ol>
          <li>Abra esta página no próprio aparelho Android e toque em <strong>Baixar APK</strong>.</li>
          <li>Abra o arquivo baixado. Se o Android pedir, permita que o navegador <strong>instale apps desconhecidos</strong> (só desta vez).</li>
          <li>Toque em <strong>Instalar</strong> e depois em <strong>Abrir</strong>. Entre com o seu usuário e senha.</li>
          <li><strong>Atualizar:</strong> baixe a versão nova e instale por cima. Não desinstale antes.</li>
        </ol>
        <p className="muted small">Assinatura oficial da empresa (SHA-256 do certificado): <code>{data.items.find((a) => a.certificate_sha256)?.certificate_sha256 ?? "—"}</code></p>
      </details>
    </>
  );
}
