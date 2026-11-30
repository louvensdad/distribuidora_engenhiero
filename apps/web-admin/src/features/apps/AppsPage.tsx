import { useEffect, useState } from "react";
import { Link, useParams } from "react-router";
import QRCode from "qrcode";
import marca from "../../assets/marca.svg";
import iconePatrao from "../../assets/apps/patrao.png";
import iconeRetirada from "../../assets/apps/retirada.png";
import iconeEntregas from "../../assets/apps/entregas.png";
import iconeContador from "../../assets/apps/contador.png";
import { ApiError, api } from "../../api/http";
import type { AppDownload, AppDownloads } from "../../api/types";
import { formatDateTime } from "../../app/format";
import { rememberReturn } from "../../session/returnPath";

/** Como cada app aparece aqui (o nome no celular é o do APK: "Engenheiro Retirada" etc.). */
export const APP_CARDS: Record<string, { name: string; description: string; icon: string }> = {
  "engenheiro-gestao": { name: "Engenheiro Patrão", icon: iconePatrao,
    description: "A empresa inteira no celular: visão geral, aprovações, pedidos, equipe e acessos." },
  "engenheiro-retirada": { name: "Engenheiro Retirada e Fornecedores", icon: iconeRetirada,
    description: "Balcão: pedidos de retirada, caixa do dia e recebimento de mercadorias dos fornecedores." },
  "engenheiro-entregas": { name: "Engenheiro Entregas e Motorista", icon: iconeEntregas,
    description: "Viagens, entregas, veículos e prestação de contas do motorista." },
  "engenheiro-contabil": { name: "Engenheiro Contador", icon: iconeContador,
    description: "Guias, folha, notas fiscais e documentos para o contador." },
};

type State =
  | { kind: "loading" }
  | { kind: "anonymous" }
  | { kind: "no-access" }
  | { kind: "error" }
  | { kind: "ready"; data: AppDownloads };

const mb = (n: number | null) => (n ? (n / 1024 / 1024).toLocaleString("pt-BR", { maximumFractionDigits: 1 }) + " MB" : "");
/** Endereço da página protegida do app: só o caminho — nunca senha, sessão ou convite. */
export const appPageUrl = (clientId: string) => `${window.location.origin}/aplicativos/${clientId}`;

function useApps(): State {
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
  return state;
}

/** Área "Aplicativos" dentro do site (menu principal). /aplicativos/:clientId mostra só aquele app (destino do QR). */
export function AppsArea() {
  const { clientId } = useParams();
  const state = useApps();
  return (
    <section className="page" aria-labelledby="titulo-apps">
      <header className="page-head">
        <div>
          <h1 id="titulo-apps">Aplicativos</h1>
          <p className="muted">Aplicativos para celulares e tablets <strong>Android</strong> (arquivo APK). Não funcionam em iPhone.</p>
        </div>
      </header>
      <AppsBody state={state} focus={clientId} />
    </section>
  );
}

/** Mesma área fora do site (quem não tem o site do patrão, ou ainda não entrou). Sem login: só "Entrar". */
export function AppsPage() {
  const focus = window.location.pathname.replace(/\/+$/, "").split("/")[2];
  const state = useApps();
  return (
    <main className="entry">
      <section className="entry-card apps-card" aria-labelledby="apps-titulo">
        <img className="entry-brand" src={marca} alt="" />
        <h1 id="apps-titulo">Aplicativos para Android</h1>
        <AppsBody state={state} focus={focus} standalone />
      </section>
    </main>
  );
}

function AppsBody({ state, focus, standalone }: { state: State; focus?: string; standalone?: boolean }) {
  if (state.kind === "loading") return <p className="muted" role="status">Carregando…</p>;
  if (state.kind === "anonymous") {
    return (
      <>
        <p>Entre com a sua conta para ver os aplicativos liberados para você.</p>
        <a className="btn btn-primary btn-large" href="/oauth2/authorization/engenheiro"
           onClick={() => rememberReturn(window.location.pathname)}>Entrar</a>
      </>
    );
  }
  if (state.kind === "no-access") {
    return (
      <div className="state" role="alert">
        <h2>Sua conta não tem acesso ativo</h2>
        <p>Peça ao patrão para conferir o seu cadastro.</p>
        <a href="/recuperar-acesso">Perdeu o acesso?</a>
      </div>
    );
  }
  if (state.kind === "error") return <p className="notice notice-error" role="alert">Não foi possível carregar. Tente de novo.</p>;
  const items = state.data.items.filter((a) => APP_CARDS[a.client_id]);
  if (items.length === 0) return <p>Nenhum aplicativo está liberado para a sua conta. Se precisar de um, peça ao patrão.</p>;
  const shown = focus ? items.filter((a) => a.client_id === focus) : items;
  const all = "/aplicativos";
  return (
    <>
      {focus && shown.length === 0 && <p className="notice" role="status">Este aplicativo não está liberado para a sua conta.</p>}
      {focus && <p className="apps-back">{standalone ? <a href={all}>Ver todos os aplicativos liberados</a> : <Link to={all}>Ver todos os aplicativos</Link>}</p>}
      <ul className="apps-grid" aria-label="Aplicativos">
        {shown.map((a) => <AppCard key={a.client_id} app={a} />)}
      </ul>
      <p className="muted small apps-note">
        Não há atualização automática: quando sair uma versão nova, baixe aqui e instale por cima da atual.
        Assinatura oficial da empresa (SHA-256 do certificado): <code>{items.find((a) => a.certificate_sha256)?.certificate_sha256 ?? "—"}</code>
      </p>
    </>
  );
}

function AppCard({ app }: { app: AppDownload }) {
  const card = APP_CARDS[app.client_id]!;
  const [qr, setQr] = useState<string | null>(null);
  const url = appPageUrl(app.client_id);
  useEffect(() => {
    let alive = true;
    QRCode.toString(url, { type: "svg", margin: 1, errorCorrectionLevel: "M" })
      .then((svg) => { if (alive) setQr(svg); })
      .catch(() => { if (alive) setQr(null); });
    return () => { alive = false; };
  }, [url]);
  return (
    <li className="card apps-app" aria-labelledby={`app-${app.client_id}`}>
      <div className="apps-app-head">
        <img src={card.icon} alt="" width={56} height={56} className="apps-icon" />
        <div>
          <h2 id={`app-${app.client_id}`} className="h3">{card.name}</h2>
          <p className="muted small">{card.description}</p>
        </div>
      </div>
      {app.available ? (
        <dl className="apps-meta">
          <dt>Versão</dt><dd>{app.version} (build {app.build})</dd>
          <dt>Publicado em</dt><dd>{app.published_at ? formatDateTime(app.published_at) : "—"}</dd>
          <dt>Tamanho</dt><dd>{mb(app.size_bytes)}</dd>
          <dt>Sistema</dt><dd>Android</dd>
        </dl>
      ) : <p><span className="badge">Em preparação</span></p>}
      <div className="apps-actions">
        {app.available && <a className="btn btn-primary" href={`/api/v1/app-downloads/${app.client_id}/apk`} download>Baixar para Android</a>}
        {qr && (
          <figure className="apps-qr">
            <span role="img" aria-label={`QR Code da página do ${card.name}`} dangerouslySetInnerHTML={{ __html: qr }} />
            <figcaption className="muted small">Aponte a câmera do celular para abrir esta página nele. Será pedido login.</figcaption>
          </figure>
        )}
      </div>
      <details className="apps-help">
        <summary>Como instalar e atualizar</summary>
        <ol>
          <li>No próprio celular ou tablet Android, abra esta página (ou leia o QR Code) e entre com a sua conta.</li>
          <li>Toque em <strong>Baixar para Android</strong> e abra o arquivo baixado.</li>
          <li>Se o aparelho pedir, permita que <strong>este navegador</strong> instale aplicativos (a permissão vale só para ele; não desative outras proteções do aparelho).</li>
          <li>Toque em <strong>Instalar</strong> e depois em <strong>Abrir</strong>.</li>
          <li><strong>Atualizar:</strong> baixe a versão nova aqui e instale por cima. Não desinstale antes — seus dados no aparelho continuam.</li>
        </ol>
      </details>
    </li>
  );
}
