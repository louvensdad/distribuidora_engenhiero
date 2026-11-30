import { useEffect, useState } from "react";
import { api, ApiError } from "../../api/http";
import marca from "../../assets/marca.svg";
import { ErrorState, LoadingState } from "../../components/States";
import { GoogleMark } from "../../components/GoogleMark";
import { rememberReturn } from "../../session/returnPath";

type Landing = { status: "READY" | "IN_PROGRESS" | "EXPIRED" | "CANCELLED" | "USED" | "UNAVAILABLE"; organization_name: string | null; prepared_name: string | null };

/** Etapa pública A. O fragmento nunca é salvo nem enviado em URL, query, log ou analytics. */
export function PublicInvitePage() {
  const [state, setState] = useState<{ kind: "loading" } | { kind: "ready"; data: Landing } | { kind: "error"; error: ApiError } | { kind: "missing" }>({ kind: "loading" });
  const [retry, setRetry] = useState(0);
  const [session, setSession] = useState<{ authenticated?: boolean; login_url?: string; google_login?: "CONFIGURADO" | "NAO_CONFIGURADO" }>({});
  const [completion, setCompletion] = useState<string | null>(null);
  const [form, setForm] = useState({ email: "", password: "", password_confirmation: "" });
  const [starting, setStarting] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  useEffect(() => {
    const token = window.location.hash.slice(1);
    if (!token) { setState({ kind: "missing" }); return; }
    let active = true;
    void (async () => {
      try {
        // Materializa o cookie CSRF antes da chamada POST anônima.
        const { data: current } = await api.get<{ authenticated?: boolean; login_url?: string; google_login?: "CONFIGURADO" | "NAO_CONFIGURADO" }>("/bff/session");
        if (active) setSession(current);
        const { data } = await api.post<Landing>("/api/v1/public/team-invites/inspect", { token });
        if (active) setState({ kind: "ready", data });
      } catch (e) {
        if (active) setState({ kind: "error", error: e instanceof ApiError ? e : new ApiError({ status: 0, code: "NETWORK_ERROR", detail: "Sem conexão com o servidor." }) });
      }
    })();
    return () => { active = false; };
  }, [retry]);

  return <main className="entry"><section className="entry-card" aria-labelledby="invite-title">
    <img className="entry-brand" src={marca} alt="" />
    {state.kind === "loading" && <LoadingState label="Conferindo convite" />}
    {state.kind === "error" && <ErrorState error={state.error} onRetry={() => setRetry((v) => v + 1)} />}
    {state.kind === "missing" && <Unavailable title="Link incompleto" />}
    {state.kind === "ready" && state.data.status === "EXPIRED" && <Unavailable title="Convite expirado" />}
    {state.kind === "ready" && state.data.status === "CANCELLED" && <Unavailable title="Convite cancelado" />}
    {state.kind === "ready" && state.data.status === "USED" && <div role="status"><h1 id="invite-title">Este convite já foi utilizado. Entre com sua conta.</h1><a className="btn btn-primary" href={session.login_url ?? "/oauth2/authorization/engenheiro"}>Ir para o login</a></div>}
    {state.kind === "ready" && state.data.status === "UNAVAILABLE" && <Unavailable title="Convite indisponível" />}
    {state.kind === "ready" && (state.data.status === "READY" || state.data.status === "IN_PROGRESS") && <>
      <h1 id="invite-title">Boas-vindas à {state.data.organization_name}</h1>
      <p>Olá, {state.data.prepared_name}. Este convite foi conferido. Siga as próximas etapas para concluir seu acesso.</p>
      <p className="muted">Confirme o e-mail vinculado ao convite e entre com sua própria conta. O link não é uma forma de login.</p>
      {completion === "AWAITING_APPROVAL" ? <p className="notice" role="status">Aguardando aprovação</p> : completion === "ACTIVE" ? <><p className="notice" role="status">Cadastro concluído.</p><a className="btn btn-primary" href="/">Ir para o sistema</a></> : null}
      {state.data.status === "IN_PROGRESS" && <p className="notice" role="status">A verificação foi iniciada. Entre com a conta criada para esse convite e retorne aqui depois de confirmar o e-mail.</p>}
      {state.data.status === "READY" && !completion && !message && <form onSubmit={(event) => { event.preventDefault(); void startInvite(state.data.prepared_name ?? "", form, setStarting, setMessage, setState); }}>
        <label>E-mail<input type="email" autoComplete="email" required value={form.email} onChange={(e) => setForm({ ...form, email: e.target.value })} /></label>
        <label>Senha<input type="password" autoComplete="new-password" minLength={12} required value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} /></label>
        <label>Confirme a senha<input type="password" autoComplete="new-password" minLength={12} required value={form.password_confirmation} onChange={(e) => setForm({ ...form, password_confirmation: e.target.value })} /></label>
        <p className="muted">Usaremos seu e-mail para verificar sua identidade e habilitar o acesso à empresa. Não solicitamos CPF, endereço ou documentos.</p>
        <button className="btn btn-primary" type="submit" disabled={starting}>{starting ? "Enviando verificação…" : "Verificar e-mail e continuar"}</button>
      </form>}
      {message && <p className="notice" role="status">{message}</p>}
      {!completion && session.google_login === "CONFIGURADO" && <><a className="btn btn-google btn-large" href={`${session.login_url ?? "/oauth2/authorization/engenheiro"}?idp=google`} onClick={() => rememberReturn()}><GoogleMark /> Entrar com Google</a><p className="muted small">O Google só entra em uma conta já vinculada. Para uma conta nova, use e-mail e senha acima.</p></>}
      {!completion && <p><a href={session.login_url ?? "/oauth2/authorization/engenheiro"} onClick={() => rememberReturn()}>Já tenho conta: ir para o login</a></p>}
      {!completion && session.authenticated && <button className="btn btn-primary" onClick={() => void finishInvite(setCompletion, setState)}>Já confirmei meu e-mail: concluir acesso</button>}
    </>}
  </section></main>;
}

async function startInvite(name: string, form: { email: string; password: string; password_confirmation: string }, setStarting: (v: boolean) => void,
  setMessage: (v: string | null) => void, setState: (s: { kind: "error"; error: ApiError }) => void) {
  setStarting(true);
  try {
    const { data } = await api.post<{ status: string }>("/api/v1/public/team-invites/start", {
      token: window.location.hash.slice(1), confirmed_name: name, email: form.email,
      password: form.password, password_confirmation: form.password_confirmation,
    });
    setMessage(data.status === "EXISTING_ACCOUNT_LOGIN_REQUIRED"
      ? "Esta identidade já existe. Entre com essa conta, confirme o e-mail e retorne a este link para concluir."
      : "Enviamos uma verificação para seu e-mail. Abra a mensagem e depois retorne a este link para concluir o acesso.");
  } catch (e) {
    setState({ kind: "error", error: e instanceof ApiError ? e : new ApiError({ status: 0, code: "NETWORK_ERROR", detail: "Sem conexão com o servidor." }) });
  } finally { setStarting(false); }
}

async function finishInvite(setCompletion: (s: string) => void, setState: (s: { kind: "error"; error: ApiError }) => void) {
  const token = window.location.hash.slice(1);
  try {
    const { data } = await api.post<{ status: string }>("/api/v1/public/team-invites/complete", { token });
    setCompletion(data.status);
  } catch (e) {
    if (e instanceof ApiError) setState({ kind: "error", error: e });
    else setState({ kind: "error", error: new ApiError({ status: 0, code: "NETWORK_ERROR", detail: "Sem conexão com o servidor." }) });
  }
}

function Unavailable({ title }: { title: string }) {
  return <div role="status"><h1 id="invite-title">{title}</h1><p>Este convite expirou ou foi cancelado. Solicite um novo convite ao patrão.</p></div>;
}
