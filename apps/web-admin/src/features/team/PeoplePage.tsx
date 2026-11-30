import { useState } from "react";
import { Link } from "react-router";
import { ApiError, api } from "../../api/http";
import { SECTOR_LABELS, TEMPLATE_LABELS, label } from "../../api/labels";
import type { Page, UserView } from "../../api/types";
import { useResource } from "../../api/useResource";
import { ConflictState, EmptyState, ErrorState, ForbiddenState, LoadingState } from "../../components/States";
import { useSession } from "../../session/SessionContext";

export function PeoplePage() {
  const { can, me } = useSession();
  const [res, reload] = useResource<Page<UserView>>("/api/v1/users");
  const [editing, setEditing] = useState<UserView | null>(null);
  const [showInvite, setShowInvite] = useState(false);

  if (res.status === "loading") return <LoadingState />;
  if (res.status === "forbidden") return <ForbiddenState />;
  if (res.status === "error") return <ErrorState error={res.error} onRetry={reload} />;
  const people = res.data.items;

  return (
    <section className="page" aria-labelledby="titulo-pessoas">
      <header className="page-head">
        <div>
          <h1 id="titulo-pessoas">Pessoas</h1>
          <p className="muted">{people.length} {people.length === 1 ? "pessoa vinculada" : "pessoas vinculadas"} à empresa.</p>
        </div>
        {me?.admin && <button className="btn btn-primary" onClick={() => setShowInvite(true)}>Convidar pessoa</button>}
      </header>
      {me?.admin && <InvitesPanel />}
      {people.length === 0 ? (
        <EmptyState title="Ninguém vinculado ainda" />
      ) : (
        <div className="table-wrap card">
          <table className="stack">
            <thead>
              <tr><th scope="col">Nome</th><th scope="col">Setor</th><th scope="col">Modelo</th><th scope="col">Unidade</th><th scope="col">Situação</th><th scope="col"><span className="visually-hidden">Ações</span></th></tr>
            </thead>
            <tbody>
              {people.map((u) => (
                <tr key={u.id}>
                  <th scope="row">{u.display_name}{u.admin && <span className="badge badge-violet">admin</span>}</th>
                  <td data-label="Setor">{label(SECTOR_LABELS, u.sector)}</td>
                  <td data-label="Modelo">{label(TEMPLATE_LABELS, u.role_template)}</td>
                  <td data-label="Unidade">{u.branch}</td>
                  <td data-label="Situação"><span className={"badge " + (u.status === "ACTIVE" ? "badge-ok" : "badge-error")}>{u.status === "ACTIVE" ? "Ativa" : "Bloqueada"}</span></td>
                  <td className="row-actions">
                    {can("permissions.view") && <Link className="btn btn-small" to={`/team/access?user=${u.id}`}>Acessos</Link>}
                    {can("users.edit_draft") && u.id !== me?.user.id && (
                      <button className="btn btn-small btn-ghost" onClick={() => setEditing(u)}>
                        {u.status === "ACTIVE" ? "Bloquear" : "Reativar"}
                      </button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {editing && <StatusDialog user={editing} onClose={(changed) => { setEditing(null); if (changed) reload(); }} />}
      {showInvite && <InviteDialog onClose={() => setShowInvite(false)} />}
    </section>
  );
}

type Invite = { id: string; display_name: string; email: string | null; role_template: string | null;
  clients: string[]; account_status: string; invite_status: string | null; expires_at: string | null; link: string | null;
  email_delivery_status: "NOT_REQUESTED" | "NOT_CONFIGURED" | "QUEUED" | "SENT" | "FAILED" };

function InvitesPanel() {
  const [res, reload] = useResource<Invite[]>("/api/v1/team/invites");
  if (res.status === "loading") return <p className="muted" role="status">Carregando convites…</p>;
  if (res.status === "forbidden") return null;
  if (res.status === "error") return <ErrorState error={res.error} onRetry={reload} />;
  if (!res.data.length) return <p className="muted">Nenhum convite ou pré-cadastro.</p>;
  const inviteLabels: Record<string, string> = { PENDING: "Pendente", IN_PROGRESS: "Em andamento", COMPLETED: "Concluído", EXPIRED: "Expirado", CANCELLED: "Cancelado" };
  const accountLabels: Record<string, string> = { INCOMPLETE: "Cadastro incompleto", AWAITING_FIRST_ACCESS: "Aguardando primeiro acesso", AWAITING_APPROVAL: "Aguardando aprovação", ACTIVE: "Ativo", BLOCKED: "Bloqueado" };
  return <div className="card" aria-label="Convites e pré-cadastros"><h2 className="h3">Convites e pré-cadastros</h2>
    <ul>{res.data.map((i) => <li key={i.id}>{i.display_name} · {i.role_template ?? "Sem perfil"} · {accountLabels[i.account_status] ?? i.account_status}
      {i.invite_status && <> · Convite: {inviteLabels[i.invite_status] ?? i.invite_status}</>}
      {i.expires_at && <span className="muted"> · válido até {new Date(i.expires_at).toLocaleString("pt-BR")}</span>}
      {i.email_delivery_status !== "NOT_REQUESTED" && <span className="muted"> · {({ NOT_CONFIGURED: "E-mail não configurado; link copiável", QUEUED: "Envio de e-mail pendente", SENT: "Convite enviado por e-mail", FAILED: "Falha no envio; copie o link" } as const)[i.email_delivery_status] ?? ""}</span>}
      {i.invite_status === "PENDING" && <button className="btn btn-small" onClick={async () => {
        try { await api.post(`/api/v1/team/invites/${i.id}/cancel`, {}); reload(); } catch { reload(); }
      }}>Cancelar</button>}
      {(i.invite_status === "PENDING" || i.invite_status === "IN_PROGRESS") && <button className="btn btn-small" onClick={async () => {
        try {
          const next = await api.post<Invite>(`/api/v1/team/invites/${i.id}/replace`, {});
          const link = inviteUrl(next.data.link);
          await navigator.clipboard.writeText(link);
          window.alert("Novo convite copiado. O link anterior foi invalidado.");
          reload();
        } catch { window.alert("Não foi possível substituir ou copiar o convite. Verifique a conexão e tente novamente."); reload(); }
      }}>Reenviar / substituir</button>}
      {i.invite_status === "COMPLETED" && i.account_status === "AWAITING_APPROVAL" && <button className="btn btn-small btn-primary" onClick={async () => {
        if (!window.confirm(`Aprovar ${i.display_name} com o perfil ${i.role_template === "ADMIN" ? "Patrão (acesso completo)" : i.role_template}?`)) return;
        try { await api.post(`/api/v1/team/invites/${i.id}/approve`, {}); reload(); }
        catch { window.alert("Não foi possível aprovar. Atualize a lista e confira a situação."); reload(); }
      }}>Aprovar ativação</button>}
    </li>)}</ul></div>;
}

function InviteDialog({ onClose }: { onClose: () => void }) {
  const [name, setName] = useState(""); const [email, setEmail] = useState(""); const [role, setRole] = useState("");
  const [busy, setBusy] = useState(false); const [error, setError] = useState(""); const [result, setResult] = useState<Invite | null>(null);
  const submit = async () => {
    setBusy(true); setError("");
    try { const r = await api.post<Invite>("/api/v1/team/invites", { display_name: name, email: email || null, role_template: role || null });
      setResult(r.data);
    } catch (e) { setError(e instanceof ApiError ? e.message : "Não foi possível salvar. Verifique a conexão e tente novamente."); }
    finally { setBusy(false); }
  };
  return <div className="dialog-backdrop"><div className="dialog card" role="dialog" aria-modal="true" aria-labelledby="invite-title">
    <h2 id="invite-title" className="h3">{result ? "Cadastro preparado" : "Convidar pessoa"}</h2>
    {result ? <>
        {result.link ? <><p>Quem receber este link poderá iniciar o cadastro. Sem destinatário definido, confira os dados e aprove a ativação antes de liberar o acesso.</p>
        {result.role_template === "ADMIN" && <p className="notice">Patrão concede acesso completo à empresa e precisa de aprovação de outro patrão ativo.</p>}
        <label className="field"><span>Link individual (copie agora)</span><input readOnly value={inviteUrl(result.link)} onFocus={(e) => e.currentTarget.select()} /></label>
        <button type="button" className="btn btn-small" onClick={async () => {
          try { await navigator.clipboard.writeText(inviteUrl(result.link)); }
          catch { window.prompt("Copie o link individual do convite", inviteUrl(result.link)); }
        }}>Copiar link</button>
      </> : <p>Pré-cadastro salvo sem acesso. Configure o perfil e os acessos antes de emitir um convite.</p>}
      <div className="actions"><button className="btn btn-primary" onClick={onClose}>Concluir</button></div>
    </> : <form onSubmit={(e) => { e.preventDefault(); void submit(); }}>
      <label className="field"><span>Nome</span><input required autoFocus maxLength={160} value={name} onChange={(e) => setName(e.target.value)} /></label>
      <label className="field"><span>E-mail (opcional)</span><input type="email" value={email} onChange={(e) => setEmail(e.target.value)} /></label>
      <label className="field"><span>Perfil</span><select value={role} onChange={(e) => setRole(e.target.value)}><option value="">Salvar como cadastro incompleto</option>
        <option value="ADMIN">Patrão · acesso completo</option><option value="BALCAO">Retirada</option><option value="RECEBIMENTO">Recebimentos de fornecedores</option><option value="COORDENADOR_ENTREGAS">Entregas e frota</option><option value="MOTORISTA">Motorista</option><option value="CONTADOR">Contador</option></select></label>
      {role === "ADMIN" && <p className="notice">Este perfil concede controle total da empresa, igual para todos os patrões. A ativação exige aprovação de outro patrão.</p>}
      {role && !email && <p className="notice">Sem destinatário definido: quem receber o link poderá iniciar o cadastro, sujeito à conferência e aprovação.</p>}
      {error && <p role="alert" className="notice notice-error">{error}</p>}
      <div className="actions"><button type="button" className="btn btn-ghost" onClick={onClose}>Cancelar</button><button className="btn btn-primary" disabled={busy || !name.trim()}>{busy ? "Salvando…" : role ? "Preparar convite" : "Salvar pré-cadastro"}</button></div>
    </form>}
  </div></div>;
}

function inviteUrl(link: string | null) {
  if (!link) return "";
  return /^https?:\/\//i.test(link) ? link : window.location.origin + link;
}

function StatusDialog({ user, onClose }: { user: UserView; onClose: (changed: boolean) => void }) {
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ApiError | null>(null);
  const [conflict, setConflict] = useState(false);
  const target = user.status === "ACTIVE" ? "DISABLED" : "ACTIVE";

  const submit = async () => {
    setBusy(true);
    setError(null);
    try {
      await api.post(`/api/v1/users/${user.id}/status`, { status: target, reason }, `"${user.version}"`);
      onClose(true);
    } catch (e) {
      if (e instanceof ApiError && e.status === 412) setConflict(true);
      else setError(e instanceof ApiError ? e : new ApiError({ status: 0, code: "UNKNOWN" }));
      setBusy(false);
    }
  };

  return (
    <div className="dialog-backdrop" onKeyDown={(e) => e.key === "Escape" && onClose(false)}>
      <div className="dialog card" role="dialog" aria-modal="true" aria-labelledby="dlg-status">
        {conflict ? <ConflictState onReload={() => onClose(true)} /> : (
          <form onSubmit={(e) => { e.preventDefault(); void submit(); }}>
            <h2 id="dlg-status" className="h3">{target === "DISABLED" ? "Bloquear" : "Reativar"} {user.display_name}?</h2>
            <p className="muted">
              {target === "DISABLED"
                ? "A pessoa perde o acesso na próxima ação em qualquer aplicativo. O histórico é preservado."
                : "A pessoa volta a acessar com as permissões que já tinha."}
            </p>
            <label className="field">
              <span>Motivo (fica no histórico)</span>
              <input autoFocus required value={reason} onChange={(e) => setReason(e.target.value)} maxLength={300} />
            </label>
            {error && <p className="notice notice-error" role="alert">{error.message}</p>}
            <div className="actions">
              <button type="button" className="btn btn-ghost" onClick={() => onClose(false)}>Cancelar</button>
              <button className={"btn " + (target === "DISABLED" ? "btn-danger" : "btn-primary")} disabled={busy || !reason.trim()}>
                {busy ? "Salvando…" : target === "DISABLED" ? "Bloquear conta" : "Reativar conta"}
              </button>
            </div>
          </form>
        )}
      </div>
    </div>
  );
}
