import { useCallback, useEffect, useState } from "react";
import { ApiError, api } from "../../api/http";
import { CLIENT_LABELS, label } from "../../api/labels";
import marca from "../../assets/marca.svg";
import { ErrorState, LoadingState } from "../../components/States";
import { rememberReturn } from "../../session/returnPath";

type Landing = {
  status: "READY" | "IN_PROGRESS" | "EXPIRED" | "CANCELLED" | "USED" | "REPLACED" | "UNAVAILABLE";
  organization_name: string | null; prepared_name: string | null; step: "DATA" | "VERIFY" | "PASSWORD" | null;
  recipient_defined: boolean; email_service: boolean; confirmed_name: string | null; confirmed_phone: string | null;
};
type Summary = { display_name: string; email: string; email_verified: boolean; phone: string | null; profile: string; full_access: boolean;
  custom: boolean; clients: string[]; branch_name: string; approval_required: boolean };
type Step = "WELCOME" | "DATA" | "VERIFY" | "PASSWORD" | "REVIEW" | "EXISTING" | "DONE_ACTIVE" | "DONE_APPROVAL";

const LOGIN = "/oauth2/authorization/engenheiro";
/** Marca (só nesta aba) que a pessoa saiu para entrar com a conta existente — só então oferecemos concluir com ela. */
const EXISTING = "engenheiro:convite-conta-existente";
const existingFlow = () => { try { return sessionStorage.getItem(EXISTING) === "1"; } catch { return false; } };
const STEPS: Step[] = ["WELCOME", "DATA", "VERIFY", "PASSWORD", "REVIEW"];
const NAMES: Record<string, string> = { WELCOME: "Boas-vindas", DATA: "Seus dados", VERIFY: "Verificação do e-mail",
  PASSWORD: "Forma de entrada", REVIEW: "Conferência" };

/**
 * Primeiro acesso pelo link do convite (ADR-039). O token fica só no fragmento (#) e vai no corpo das chamadas — nunca
 * em URL de requisição, log ou análise. A senha fica só na memória desta página até a conclusão.
 */
/**
 * Token do fragmento sem o que não pertence a ele (espaços, invisíveis, pontuação colada no fim, %XX). O servidor faz a
 * mesma limpeza e continua validando o token inteiro; aqui é só para não mandar lixo.
 */
export function tokenFromHash(hash: string): string {
  let t = hash.replace(/^#/, "");
  try { t = decodeURIComponent(t); } catch { /* fica como veio */ }
  return t.replace(/[\s\u200B-\u200D\u2060\uFEFF]/g, "").replace(/[.,;:!?)\]}>"'»”’]+$/, "");
}

export function PublicInvitePage() {
  // Colar outro link na mesma aba só troca o fragmento (a página não recarrega): acompanha a troca.
  const [token, setToken] = useState(() => tokenFromHash(window.location.hash));
  useEffect(() => {
    const onHash = () => { setToken(tokenFromHash(window.location.hash)); setLanding(null); setStep("WELCOME"); };
    window.addEventListener("hashchange", onHash);
    return () => window.removeEventListener("hashchange", onHash);
  }, []);
  const [landing, setLanding] = useState<Landing | null>(null);
  const [step, setStep] = useState<Step>("WELCOME");
  const [failure, setFailure] = useState<ApiError | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [authenticated, setAuthenticated] = useState(false);
  const [form, setForm] = useState({ name: "", email: "", phone: "", privacy: false, code: "", password: "", confirmation: "" });
  const [summary, setSummary] = useState<Summary | null>(null);

  const load = useCallback(async () => {
    setFailure(null);
    try {
      const { data: s } = await api.get<{ authenticated?: boolean }>("/bff/session");   // também emite o cookie CSRF
      setAuthenticated(!!s.authenticated);
      const { data } = await api.post<Landing>("/api/v1/public/team-invites/inspect", { token });
      setLanding(data);
      setForm((f) => ({ ...f, name: f.name || data.confirmed_name || data.prepared_name || "", phone: f.phone || data.confirmed_phone || "" }));
      // Retomada: o progresso válido está no servidor (dados e e-mail verificado; a senha nunca).
      if (data.status === "IN_PROGRESS" && data.step) setStep((cur) => (cur === "WELCOME" ? (data.step as Step) : cur));
    } catch (e) {
      setFailure(e instanceof ApiError ? e : new ApiError({ status: 0, code: "NETWORK_ERROR", detail: "Sem conexão com o servidor." }));
    }
  }, [token]);

  useEffect(() => { if (token) void load(); }, [token, load]);

  const call = async <T,>(path: string, body: Record<string, unknown>, onOk: (d: T) => void) => {
    setBusy(true); setMessage(null);
    try { const { data } = await api.post<T>(path, { token, ...body }); onOk(data); }
    catch (e) {
      if (e instanceof ApiError && e.status === 409 && /utilizado|expirado|cancelado|indisponível/i.test(e.message)) { await load(); setStep("WELCOME"); }
      setMessage(e instanceof ApiError ? e.message : "Sem conexão com o servidor. Seus dados continuam aqui; tente de novo.");
    } finally { setBusy(false); }
  };

  const index = STEPS.indexOf(step);
  return (
    <main className="entry">
      <section className="entry-card onboarding" aria-labelledby="pa-titulo">
        <img className="entry-brand" src={marca} alt="" />
        {!token && <Closed title="Link incompleto" text="Abra o link completo que você recebeu do patrão." />}
        {token && !landing && !failure && <LoadingState label="Conferindo convite" />}
        {failure && <ErrorState error={failure} onRetry={() => void load()} />}
        {landing && landing.status === "USED" && step !== "DONE_ACTIVE" && step !== "DONE_APPROVAL" &&
          <Closed title="Este convite já foi utilizado. Entre com sua conta." login />}
        {landing?.status === "EXPIRED" && <Closed title="Convite expirado" text="Peça um novo convite ao patrão. O link anterior não vale mais." />}
        {landing?.status === "CANCELLED" && <Closed title="Convite cancelado" text="Peça um novo convite ao patrão." />}
        {landing?.status === "REPLACED" && <Closed title="Este link foi substituído" text="O patrão gerou um convite mais novo. Use o último link que ele enviou." />}
        {landing?.status === "UNAVAILABLE" && <Closed title="Convite indisponível" text="O link não foi reconhecido: ele pode ter sido cortado ao copiar ou compartilhar. Peça ao patrão para enviar de novo pelo botão “Copiar link” ou “Compartilhar”." />}

        {landing && (landing.status === "READY" || landing.status === "IN_PROGRESS") && <>
          {index >= 0 && <p className="muted small" aria-live="polite">Etapa {index + 1} de {STEPS.length} · {NAMES[step]}</p>}
          {message && <p className="notice notice-error" role="alert">{message}</p>}

          {step === "WELCOME" && <>
            <h1 id="pa-titulo">Boas-vindas à {landing.organization_name}</h1>
            <p>Olá, <strong>{landing.prepared_name}</strong>. Você foi convidado(a) para ter acesso individual ao sistema da empresa.</p>
            <p className="muted">Em poucos passos você confirma seus dados, verifica o e-mail e cria sua senha. Este link não é uma forma de entrar: depois de concluir, você entra com seu e-mail e senha.</p>
            <button className="btn btn-primary btn-large" onClick={() => setStep("DATA")}>Começar</button>
          </>}

          {step === "DATA" && <form onSubmit={(e) => { e.preventDefault(); void call<Landing>("/api/v1/public/team-invites/data",
              { name: form.name, email: form.email, phone: form.phone || null, privacy_accepted: form.privacy }, (d) => { setLanding(d); setStep(d.step === "PASSWORD" ? "PASSWORD" : "VERIFY"); }); }}>
            <h1 id="pa-titulo">Confirme seus dados</h1>
            <label className="field"><span>Nome</span><input required maxLength={160} autoComplete="name" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></label>
            <label className="field"><span>E-mail</span><input required type="email" maxLength={254} autoComplete="email" inputMode="email" value={form.email} onChange={(e) => setForm({ ...form, email: e.target.value })} /></label>
            {landing.recipient_defined && <p className="muted small">Use o e-mail que você informou ao patrão: este convite é só para ele.</p>}
            <label className="field"><span>Telefone (opcional)</span><input type="tel" maxLength={20} autoComplete="tel" value={form.phone} onChange={(e) => setForm({ ...form, phone: e.target.value })} /></label>
            <details className="privacy"><summary>Aviso de privacidade</summary>
              <p>A {landing.organization_name} usa seu nome, e-mail e telefone só para identificar você no sistema, enviar o código de verificação e avisos da sua conta. Não pedimos CPF, endereço ou documentos. Os dados ficam no sistema da empresa e no provedor de login; você pode pedir correção ao patrão.</p>
            </details>
            <label className="check"><input type="checkbox" required checked={form.privacy} onChange={(e) => setForm({ ...form, privacy: e.target.checked })} /> Li o aviso de privacidade e concordo com o uso descrito.</label>
            {!landing.email_service && <p className="notice">A verificação de e-mail NÃO está configurada nesta empresa: você segue sem código, e o patrão confere e aprova seu acesso antes do primeiro uso.</p>}
            <button className="btn btn-primary" disabled={busy}>{landing.email_service ? (busy ? "Enviando código…" : "Enviar código para o e-mail") : (busy ? "Salvando…" : "Continuar")}</button>
          </form>}

          {step === "VERIFY" && <form onSubmit={(e) => { e.preventDefault(); void call<Landing>("/api/v1/public/team-invites/verify-email", { code: form.code }, () => setStep("PASSWORD")); }}>
            <h1 id="pa-titulo">Verifique seu e-mail</h1>
            <p>Enviamos um código de 6 dígitos para o seu e-mail. Ele vale por 15 minutos.</p>
            <label className="field"><span>Código</span><input required inputMode="numeric" autoComplete="one-time-code" pattern="\d{6}" maxLength={6} value={form.code} onChange={(e) => setForm({ ...form, code: e.target.value.replace(/\D/g, "") })} /></label>
            <div className="actions">
              <button type="button" className="btn btn-ghost" disabled={busy} onClick={() => void call<Landing>("/api/v1/public/team-invites/resend-code", {}, () => setMessage("Novo código enviado."))}>Reenviar código</button>
              <button type="button" className="btn btn-ghost" onClick={() => setStep("DATA")}>Corrigir e-mail</button>
              <button className="btn btn-primary" disabled={busy || form.code.length !== 6}>{busy ? "Conferindo…" : "Confirmar código"}</button>
            </div>
          </form>}

          {step === "PASSWORD" && <form onSubmit={(e) => { e.preventDefault();
              if (form.password.length < 12 || form.password !== form.confirmation) { setMessage("A senha precisa ter ao menos 12 caracteres e a confirmação igual."); return; }
              void call<Summary>("/api/v1/public/team-invites/summary", {}, (s) => { setSummary(s); setStep("REVIEW"); }); }}>
            <h1 id="pa-titulo">Crie sua forma de entrada</h1>
            <p className="muted">Você vai entrar com seu e-mail e esta senha. Ela é sua: ninguém da empresa a conhece.</p>
            <label className="field"><span>Senha (mínimo 12 caracteres)</span><input required type="password" minLength={12} maxLength={128} autoComplete="new-password" value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} /></label>
            <label className="field"><span>Confirme a senha</span><input required type="password" minLength={12} maxLength={128} autoComplete="new-password" value={form.confirmation} onChange={(e) => setForm({ ...form, confirmation: e.target.value })} /></label>
            <p className="muted small">Quer entrar também com o Google? Depois de concluir, vincule sua conta Google em “Minha conta”. Nunca digite a senha do Google aqui.</p>
            {authenticated && existingFlow() && <p className="notice">Você já entrou com uma conta existente. <button type="button" className="btn btn-small" disabled={busy} onClick={() => void call<{ status: string }>("/api/v1/public/team-invites/complete-existing", {}, (r) => { try { sessionStorage.removeItem(EXISTING); } catch { /* sem armazenamento */ } setStep(r.status === "ACTIVE" ? "DONE_ACTIVE" : "DONE_APPROVAL"); })}>Concluir com esta conta</button></p>}
            <button className="btn btn-primary" disabled={busy}>Continuar para a conferência</button>
          </form>}

          {step === "REVIEW" && summary && <>
            <h1 id="pa-titulo">Confira seu acesso</h1>
            <dl className="kv">
              <dt>Nome</dt><dd>{summary.display_name}</dd><dt>E-mail</dt><dd>{summary.email} {summary.email_verified ? <span className="badge badge-ok">verificado</span> : <span className="badge">não verificado</span>}</dd>
              {summary.phone && <><dt>Telefone</dt><dd>{summary.phone}</dd></>}
              <dt>Perfil</dt><dd>{summary.full_access ? <strong>Patrão — acesso completo à empresa</strong> : summary.custom ? "Personalizado pelo patrão" : profileName(summary.profile)}</dd>
              <dt>Aplicativos</dt><dd>{summary.clients.map((c) => label(CLIENT_LABELS, c)).join(", ")}</dd>
              <dt>Unidade</dt><dd>{summary.branch_name}</dd>
            </dl>
            <p className="muted small">O perfil e as permissões foram definidos pelo patrão e não podem ser mudados aqui.{summary.approval_required ? " Depois de concluir, um patrão precisa aprovar sua ativação." : ""}</p>
            <div className="actions">
              <button className="btn btn-ghost" onClick={() => setStep("PASSWORD")}>Voltar</button>
              <button className="btn btn-primary" disabled={busy} onClick={() => void call<{ status: string }>("/api/v1/public/team-invites/complete",
                { password: form.password, password_confirmation: form.confirmation }, (r) => {
                  setForm((f) => ({ ...f, password: "", confirmation: "" }));
                  setStep(r.status === "ACTIVE" ? "DONE_ACTIVE" : r.status === "AWAITING_APPROVAL" ? "DONE_APPROVAL" : "EXISTING");
                })}>{busy ? "Concluindo…" : "Concluir cadastro"}</button>
            </div>
          </>}

          {step === "EXISTING" && <>
            <h1 id="pa-titulo">Você já tem uma conta</h1>
            <p>Este e-mail já tem conta no sistema. Para não criar outra, entre com ela e conclua o convite — voltamos para esta página.</p>
            <a className="btn btn-primary" href={LOGIN} onClick={() => { rememberReturn(); try { sessionStorage.setItem(EXISTING, "1"); } catch { /* sem armazenamento */ } }}>Entrar com minha conta</a>
          </>}
        </>}

        {step === "DONE_APPROVAL" && <div role="status">
          <h1 id="pa-titulo">Aguardando aprovação</h1>
          <p>Seu cadastro foi concluído e o convite não pode mais ser usado. Um patrão vai conferir e aprovar sua ativação; até lá, o sistema não libera nenhum acesso.</p>
          <p className="muted">Depois da aprovação, entre pelo endereço normal do sistema (ou pelo aplicativo da sua função) com seu e-mail e senha.</p>
        </div>}
        {step === "DONE_ACTIVE" && <div role="status">
          <h1 id="pa-titulo">Cadastro concluído</h1>
          <p>Pronto! Seu acesso está ativo. Entre com seu e-mail e a senha que você criou.</p>
          {summary && !summary.clients.includes("engenheiro-web") && <p>Abra o aplicativo {summary.clients.map((c) => label(CLIENT_LABELS, c)).join(" ou ")} no celular e toque em “Entrar com usuário e senha”.</p>}
          <a className="btn btn-primary" href={LOGIN}>Ir para o login</a>
        </div>}
      </section>
    </main>
  );
}

function profileName(p: string): string {
  return ({ BALCAO: "Retirada (balcão)", RECEBIMENTO: "Recebimentos de fornecedores", COORDENADOR_ENTREGAS: "Entregas (coordenação e veículos)",
    MOTORISTA: "Motorista", CONTADOR: "Contador" } as Record<string, string>)[p] ?? p;
}

function Closed({ title, text, login }: { title: string; text?: string; login?: boolean }) {
  return <div role="status"><h1 id="pa-titulo">{title}</h1>{text && <p>{text}</p>}
    {login && <a className="btn btn-primary" href={LOGIN}>Ir para o login</a>}
    <p className="muted small"><a href="/recuperar-acesso">Esqueceu a senha ou perdeu o acesso?</a></p></div>;
}
