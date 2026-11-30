import { useEffect, useRef, useState } from "react";
import { useSearchParams } from "react-router";
import { ApiError, api } from "../../api/http";
import { CLIENT_LABELS, LOGIN_METHOD_LABELS, label } from "../../api/labels";
import type { LoginMethods, LoginSession } from "../../api/types";
import { useResource } from "../../api/useResource";
import { formatDateTime } from "../../app/format";
import { GoogleMark } from "../../components/GoogleMark";
import { ErrorState, LoadingState } from "../../components/States";
import { useSession } from "../../session/SessionContext";

const ACOES: Record<string, string> = { senha: "Senha", "2fa": "Verificação em 2 etapas", email: "E-mail" };

const VINCULO: Record<string, { ok: boolean; text: string }> = {
  google: { ok: true, text: "" },
  cancelado: { ok: false, text: "Vínculo cancelado no Google. Nada foi alterado." },
  falhou: { ok: false, text: "Não foi possível vincular a conta Google. Se ela já estiver ligada a outro usuário, use outra conta." },
};

/**
 * Minha conta (ADR-037): quem está conectado, formas de entrada e sessões/dispositivos. Vincular o Google exige estar
 * autenticado (o IdP faz a ação idp_link); a conta Google nunca dá permissão nova — é só outra forma de entrar.
 */
export function AccountPage() {
  const { me, logout } = useSession();
  const [params, setParams] = useSearchParams();
  const [methods, reloadMethods] = useResource<LoginMethods>("/api/v1/me/login-methods");
  const [sessions, reloadSessions] = useResource<LoginSession[]>("/api/v1/me/sessions");
  const [notice, setNotice] = useState<{ ok: boolean; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const confirmed = useRef(false);

  // Volta do Google: confirma o vínculo na API (fica no histórico) e mostra o resultado.
  useEffect(() => {
    const acao = params.get("acao");
    if (acao && ACOES[acao]) {
      const r = params.get("resultado");
      setParams({}, { replace: true });
      setNotice(r === "ok" ? { ok: true, text: `${ACOES[acao]}: alteração concluída no provedor de login.` }
        : { ok: false, text: `${ACOES[acao]}: ${r === "cancelado" ? "alteração cancelada; nada mudou." : "não foi possível concluir. Tente de novo."}` });
      return;
    }
    const v = params.get("vinculo");
    if (!v) return;
    setParams({}, { replace: true });
    if (v !== "google") return setNotice(VINCULO[v] ?? VINCULO.falhou!);
    if (confirmed.current) return; // uma confirmação por volta do Google (o histórico registra uma vez)
    confirmed.current = true;
    api.post<LoginMethods>("/api/v1/me/login-methods/google/confirm-link", {})
      .then(() => setNotice({ ok: true, text: "Conta Google vinculada. Agora você também pode entrar com ela." }))
      .catch(() => setNotice(VINCULO.falhou!))
      .finally(reloadMethods);
  }, [params, setParams, reloadMethods]);

  async function act(fn: () => Promise<unknown>, ok: string) {
    setBusy(true);
    try {
      await fn();
      setNotice({ ok: true, text: ok });
    } catch (e) {
      setNotice({ ok: false, text: e instanceof ApiError && e.message ? e.message : "Não foi possível concluir. Tente de novo." });
    } finally {
      setBusy(false);
      reloadMethods();
      reloadSessions();
    }
  }

  const google = methods.status === "ready" ? methods.data.social.find((s) => s.provider === "google") : undefined;

  return (
    <section className="page" aria-labelledby="titulo-conta">
      <header className="page-head">
        <div>
          <h1 id="titulo-conta">Minha conta</h1>
          <p className="muted">{me?.user.display_name} · {me?.organization.name} · Unidade {me?.branch.name}</p>
        </div>
      </header>
      {notice && <p className={"notice " + (notice.ok ? "notice-ok" : "notice-error")} role="status">{notice.text}</p>}

      <div className="cards-grid">
        <ProfileCard onDone={(t) => setNotice({ ok: true, text: t })} />
        <section className="card" aria-labelledby="titulo-aplicativos">
          <h2 id="titulo-aplicativos">Aplicativos para Android</h2>
          <p className="muted small">Baixe os aplicativos liberados para a sua conta. Cada pessoa da equipe vê só os dela no mesmo endereço.</p>
          <a className="btn btn-small" href="/aplicativos">Abrir a página de aplicativos</a>
        </section>
        <section className="card" aria-labelledby="titulo-seguranca">
          <h2 id="titulo-seguranca">Segurança</h2>
          <p className="muted small">Estas alterações acontecem na tela de login da empresa: o sistema nunca vê sua senha. Pode ser pedido que você entre de novo.</p>
          <div className="actions" style={{ justifyContent: "flex-start" }}>
            <a className="btn btn-small" href="/oauth2/authorization/engenheiro?acao=senha&reautenticar=1">Trocar senha</a>
            <a className="btn btn-small" href="/oauth2/authorization/engenheiro?acao=2fa&reautenticar=1">Configurar verificação em 2 etapas</a>
            <a className="btn btn-small" href="/oauth2/authorization/engenheiro?acao=email&reautenticar=1">Trocar e-mail</a>
          </div>
          <p className="muted small">Trocar o e-mail exige confirmar o novo endereço por mensagem. <a href="/recuperar-acesso">Recuperação de acesso</a></p>
        </section>
        <section className="card" aria-labelledby="titulo-entrada">
          <h2 id="titulo-entrada">Formas de entrada</h2>
          {methods.status === "loading" && <LoadingState label="Carregando formas de entrada" />}
          {methods.status === "error" && <ErrorState error={methods.error} onRetry={reloadMethods} />}
          {methods.status === "ready" && methods.data.status === "NAO_CONFIGURADO" && (
            <p className="muted">Provedor de identidade NÃO CONFIGURADO neste servidor: só usuário e senha.</p>
          )}
          {methods.status === "ready" && methods.data.status === "CONFIGURADO" && (
            <ul className="plain-list">
              <li>
                <strong>Usuário e senha</strong>{" "}
                {methods.data.password ? <span className="badge badge-ok">ativa</span> : <span className="badge badge-warn">sem senha</span>}
              </li>
              <li>
                <span><GoogleMark size={16} /> <strong>Google</strong></span>
                {google?.status !== "CONFIGURADO" ? (
                  <span className="badge badge-muted">NÃO CONFIGURADO</span>
                ) : google.linked ? (
                  <>
                    <span className="badge badge-ok">vinculada</span>
                    {google.email && <span className="muted small"> {google.email}</span>}
                    <div className="actions">
                      <button className="btn btn-small" disabled={busy || !methods.data.password}
                        title={methods.data.password ? undefined : "Sem senha você ficaria sem forma de entrar"}
                        onClick={() => {
                          if (!window.confirm("Desvincular a conta Google? Você continuará entrando com usuário e senha.")) return;
                          void act(() => api.post("/api/v1/me/login-methods/google/unlink", {}), "Conta Google desvinculada.");
                        }}>
                        Desvincular
                      </button>
                    </div>
                  </>
                ) : (
                  <>
                    <span className="badge badge-muted">não vinculada</span>
                    <p className="muted small">Depois de vincular, você entra com o Google e mantém as mesmas permissões.</p>
                    <a className="btn btn-small" href="/oauth2/authorization/engenheiro?vincular=google">
                      <GoogleMark size={16} /> Vincular conta Google
                    </a>
                  </>
                )}
              </li>
            </ul>
          )}
        </section>

        <section className="card" aria-labelledby="titulo-sessoes">
          <h2 id="titulo-sessoes">Sessões e dispositivos</h2>
          {sessions.status === "loading" && <LoadingState label="Carregando sessões" />}
          {sessions.status === "error" && (sessions.error.code === "INTEGRATION_UNAVAILABLE"
            ? <p className="muted">Provedor de identidade NÃO CONFIGURADO ou fora do ar: sessões indisponíveis.</p>
            : <ErrorState error={sessions.error} onRetry={reloadSessions} />)}
          {sessions.status === "ready" && (
            <>
              <ul className="plain-list">
                {sessions.data.map((s) => (
                  <li key={s.id}>
                    <strong>{s.clients.map((c) => label(CLIENT_LABELS, c)).join(", ") || "Login"}</strong>
                    {s.current && <span className="badge badge-ok">esta sessão</span>}
                    <div className="muted small">
                      {s.method ? `Entrou com ${label(LOGIN_METHOD_LABELS, s.method)} · ` : ""}
                      desde {formatDateTime(s.started_at)} · último uso {formatDateTime(s.last_access_at)}
                      {s.ip_address ? ` · IP ${s.ip_address}` : ""}
                    </div>
                    {!s.current && (
                      <button className="btn btn-small btn-ghost" disabled={busy}
                        onClick={() => void act(() => api.post(`/api/v1/me/sessions/${encodeURIComponent(s.id)}/end`, {}), "Sessão encerrada.")}>
                        Encerrar
                      </button>
                    )}
                  </li>
                ))}
              </ul>
              <button className="btn btn-small" disabled={busy}
                onClick={() => void act(() => api.post("/api/v1/me/sessions/end-others", {}), "As outras sessões foram encerradas.")}>
                Encerrar as outras
              </button>{" "}
              <button className="btn btn-small btn-danger" disabled={busy}
                onClick={() => {
                  if (!window.confirm("Encerrar todas as sessões, inclusive esta? Você precisará entrar de novo em todos os aparelhos.")) return;
                  setBusy(true);
                  api.post("/api/v1/me/sessions/end-all", {}).then(() => logout()).catch(() => setBusy(false));
                }}>
                Encerrar todas
              </button>
            </>
          )}
        </section>
      </div>
    </section>
  );
}

/** Dados próprios: só o nome. Perfil, aplicativos e permissões são definidos por um patrão. */
function ProfileCard({ onDone }: { onDone: (text: string) => void }) {
  const { me, reload } = useSession();
  const [name, setName] = useState(me?.user.display_name ?? "");
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  return (
    <section className="card" aria-labelledby="titulo-dados">
      <h2 id="titulo-dados">Meus dados</h2>
      <form onSubmit={async (e) => {
        e.preventDefault(); setSaving(true); setError(null);
        try { await api.put("/api/v1/me/profile", { display_name: name }); onDone("Nome atualizado."); await reload(); }
        catch (x) { setError(x instanceof ApiError ? x.message : "Sem conexão com o servidor."); }
        finally { setSaving(false); }
      }}>
        <label className="field"><span>Nome</span><input required maxLength={160} value={name} onChange={(e) => setName(e.target.value)} /></label>
        {error && <p className="notice notice-error" role="alert">{error}</p>}
        <button className="btn btn-small" disabled={saving || !name.trim() || name.trim() === me?.user.display_name}>{saving ? "Salvando…" : "Salvar nome"}</button>
      </form>
      <p className="muted small">Perfil e acessos: {me?.admin ? "Patrão — acesso completo" : "definidos por um patrão"}. Você não pode alterá-los aqui.</p>
    </section>
  );
}
