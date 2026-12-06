import { useState } from "react";
import { Link, useLocation, useParams } from "react-router";
import { ApiError, api } from "../../../api/http";
import { AUDIT_ACTION_LABELS, CLIENT_LABELS, TEMPLATE_LABELS, label } from "../../../api/labels";
import { needsReauth, reauthenticate } from "../../../api/reauth";
import type { TeamInvite, TeamInviteDetail } from "../../../api/types";
import { useResource } from "../../../api/useResource";
import { formatDateTime } from "../../../app/format";
import { ErrorState, LoadingState } from "../../../components/States";
import { badge } from "./InvitesPanel";

const DELIVERY: Record<string, string> = {
  NOT_REQUESTED: "Sem e-mail definido: copie o link e entregue à pessoa.",
  NOT_CONFIGURED: "Envio por e-mail NÃO CONFIGURADO: copie o link e entregue à pessoa.",
  QUEUED: "Envio por e-mail em andamento.", SENT: "Convite enviado por e-mail.", FAILED: "Falha no envio por e-mail: copie o link.",
};

/** Detalhe do convite e aprovação do primeiro acesso (ADR-039). O link só aparece logo após emitir/substituir. */
export function InviteDetailPage() {
  const { id } = useParams();
  const location = useLocation();
  const [res, reload] = useResource<TeamInviteDetail>(`/api/v1/team/invites/${id}`);
  const [link, setLink] = useState<string | null>((location.state as { link?: string } | null)?.link ?? null);
  const [notice, setNotice] = useState<{ ok: boolean; text: string } | null>(null);
  const [reauth, setReauth] = useState(false);
  const [busy, setBusy] = useState(false);
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");

  if (res.status === "loading") return <LoadingState label="Carregando convite" />;
  if (res.status === "error") return <ErrorState error={res.error} onRetry={reload} />;
  if (res.status === "forbidden") return <ErrorState error={new ApiError({ status: 403, code: "FORBIDDEN" })} />;
  const d = res.data;
  const i = d.invite;
  const admin = i.role_template === "ADMIN";
  const open = i.invite_status === "PENDING" || i.invite_status === "IN_PROGRESS";

  const act = async (fn: () => Promise<unknown>, ok: string) => {
    setBusy(true); setNotice(null); setReauth(false);
    try { await fn(); setNotice({ ok: true, text: ok }); }
    catch (e) {
      if (needsReauth(e)) setReauth(true);
      setNotice({ ok: false, text: e instanceof ApiError ? e.message : "Sem conexão com o servidor." });
    } finally { setBusy(false); reload(); }
  };
  const issue = () => act(async () => {
    const { data } = await api.post<TeamInvite>(`/api/v1/team/invites/${i.id}/issue`, {});
    setLink(data.link);
  }, i.invite_status ? "Novo convite gerado. O link anterior deixou de valer." : "Convite gerado.");

  return (
    <section className="page" aria-labelledby="titulo-detalhe">
      <header className="page-head"><div>
        <p className="muted small"><Link to="/team/people">Equipe e acessos</Link> / Convite</p>
        <h1 id="titulo-detalhe">{i.display_name}</h1>
        <p><span className={"badge " + badge(i)}>{i.status_label}</span></p>
      </div>
      {(i.account_status === "INCOMPLETE" || i.account_status === "AWAITING_FIRST_ACCESS" || i.account_status === "AWAITING_APPROVAL") &&
        <Link className="btn" to={`/team/invites/${i.id}/editar`}>Editar cadastro e acesso</Link>}
      </header>
      {notice && <p className={"notice " + (notice.ok ? "notice-ok" : "notice-error")} role="status">{notice.text}</p>}
      {reauth && <p><button className="btn btn-primary" onClick={reauthenticate}>Entrar de novo e continuar</button></p>}

      {link && <section className="card" aria-labelledby="titulo-link">
        <h2 id="titulo-link" className="h3">Link individual do convite</h2>
        <p className="muted">Copie agora: por segurança ele não fica guardado e não volta a aparecer. Vale até {i.expires_at ? formatDateTime(i.expires_at) : "—"} e só pode ser usado uma vez. {i.email ? "" : "Quem receber o link poderá iniciar o cadastro; a ativação depende da sua aprovação."}</p>
        <label className="field"><span>Link</span><input readOnly value={link} onFocus={(e) => e.currentTarget.select()} /></label>
        <button className="btn btn-small" onClick={async () => {
          try { await navigator.clipboard.writeText(link); setNotice({ ok: true, text: "Link copiado." }); }
          catch { window.prompt("Copie o link do convite", link); }
        }}>Copiar link</button>
        {typeof navigator.share === "function" && <button type="button" className="btn btn-small" onClick={() => {
          void navigator.share({ title: "Convite — Distribuidora Engenheiro", url: link }).catch(() => { /* cancelado */ });
        }}>Compartilhar</button>}
        <p className="muted small">{DELIVERY[i.email_delivery_status]} Não há envio por WhatsApp ou SMS.</p>
      </section>}

      <div className="cards-grid">
        <section className="card" aria-labelledby="titulo-acesso">
          <h2 id="titulo-acesso" className="h3">Acesso preparado</h2>
          {i.role_template ? <dl className="kv">
            <dt>Perfil</dt><dd>{admin ? <strong>Patrão — acesso completo à empresa</strong> : i.custom ? `Personalizado (base: ${label(TEMPLATE_LABELS, i.role_template)})` : label(TEMPLATE_LABELS, i.role_template)}</dd>
            <dt>Aplicativos</dt><dd>{i.clients.map((c) => label(CLIENT_LABELS, c)).join(", ")}</dd>
            <dt>Unidade</dt><dd>{i.branch_name}</dd>
            {i.custom && <><dt>Permissões</dt><dd>{d.grants.map((g) => `${g.resource}.${g.action} (${g.scope})`).join("; ")}</dd></>}
            <dt>Versão do acesso</dt><dd>{i.access_version}</dd>
          </dl> : <p className="muted">Sem perfil definido: nenhum acesso. Edite o cadastro para preparar o acesso.</p>}
        </section>
        <section className="card" aria-labelledby="titulo-convite">
          <h2 id="titulo-convite" className="h3">Convite</h2>
          <dl className="kv">
            <dt>Destinatário</dt><dd>{i.email ?? "Não definido"}</dd>
            {i.phone && <><dt>Telefone</dt><dd>{i.phone}</dd></>}
            <dt>Situação do convite</dt><dd>{i.invite_status ? ({ PENDING: "Pendente", IN_PROGRESS: "Em andamento", COMPLETED: "Concluído", EXPIRED: "Expirado", CANCELLED: "Cancelado" } as const)[i.invite_status] : "Não emitido"}</dd>
            {i.expires_at && open && <><dt>Validade</dt><dd>{formatDateTime(i.expires_at)}</dd></>}
            {i.approval_required && <><dt>Aprovação</dt><dd>Obrigatória ({admin ? "perfil Patrão" : !i.email ? "link sem destinatário" : "e-mail sem verificação"})</dd></>}
          </dl>
          <div className="actions">
            {i.role_template && (i.account_status === "INCOMPLETE" || i.account_status === "AWAITING_FIRST_ACCESS") &&
              <button className="btn btn-primary" disabled={busy} onClick={() => void issue()}>{i.invite_status ? "Reenviar (novo link)" : "Gerar convite"}</button>}
            {open && <button className="btn btn-ghost" disabled={busy} onClick={() => { if (window.confirm("Cancelar este convite? O link deixa de valer.")) void act(() => api.post(`/api/v1/team/invites/${i.id}/cancel`, {}), "Convite cancelado."); }}>Cancelar convite</button>}
          </div>
        </section>
      </div>

      {i.account_status === "AWAITING_APPROVAL" && <section className="card" aria-labelledby="titulo-aprovar">
        <h2 id="titulo-aprovar" className="h3">Aprovar primeiro acesso</h2>
        <p>Dados confirmados pela pessoa{d.email_verified ? " (e-mail verificado por código)" : ""}:</p>
        {!d.email_verified && <p className="notice">E-mail NÃO verificado: a empresa ainda não tem envio de e-mail configurado. Confira com a pessoa que os dados são dela antes de aprovar.</p>}
        <dl className="kv"><dt>Nome</dt><dd>{d.confirmed_name}</dd><dt>E-mail</dt><dd>{d.confirmed_email} {d.email_verified && <span className="badge badge-ok">verificado</span>}</dd>
          {d.confirmed_phone && <><dt>Telefone</dt><dd>{d.confirmed_phone}</dd></>}</dl>
        {admin && <p className="notice notice-error">Ao aprovar, esta pessoa terá <strong>acesso completo à empresa</strong>, igual ao seu, e poderá administrar inclusive outros patrões.</p>}
        <p className="muted small">Você aprova exatamente o acesso preparado acima (versão {i.access_version}). Se alguém mudar o acesso antes, a aprovação é recusada e será preciso conferir de novo.</p>
        <div className="actions">
          <button className="btn btn-primary" disabled={busy} onClick={() => { if (window.confirm(`Aprovar ${d.confirmed_name} com o acesso preparado?`)) void act(() => api.post(`/api/v1/team/invites/${i.id}/approve`, { access_version: i.access_version }), "Acesso aprovado e ativado."); }}>Aprovar e ativar</button>
          <button className="btn btn-danger" disabled={busy} onClick={() => setRejecting(true)}>Recusar</button>
        </div>
        {rejecting && <form onSubmit={(e) => { e.preventDefault(); void act(() => api.post(`/api/v1/team/invites/${i.id}/reject`, { reason }), "Primeiro acesso recusado; a conta ficou bloqueada."); setRejecting(false); }}>
          <label className="field"><span>Motivo da recusa (fica no histórico)</span><input required maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} /></label>
          <button className="btn btn-danger" disabled={!reason.trim() || busy}>Confirmar recusa</button>
        </form>}
      </section>}

      <section className="card" aria-labelledby="titulo-hist">
        <h2 id="titulo-hist" className="h3">Histórico de alterações</h2>
        {d.history.length === 0 ? <p className="muted">Sem registros.</p> : <ol className="timeline">
          {d.history.map((h, n) => <li key={n}><time dateTime={h.at}>{formatDateTime(h.at)}</time> <strong>{h.actor_name ?? "Pessoa convidada"}</strong> {label(AUDIT_ACTION_LABELS, h.action)}
            {typeof h.details.reason === "string" && <span className="muted"> · motivo: {h.details.reason}</span>}</li>)}
        </ol>}
      </section>
    </section>
  );
}
