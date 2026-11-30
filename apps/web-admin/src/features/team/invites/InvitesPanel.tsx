import { Link } from "react-router";
import { CLIENT_LABELS, TEMPLATE_LABELS, label } from "../../../api/labels";
import type { TeamInvite } from "../../../api/types";
import { useResource } from "../../../api/useResource";
import { formatDateTime } from "../../../app/format";
import { ErrorState, LoadingState } from "../../../components/States";

/** Convites e pré-cadastros ainda não ativos (ou recusados), com a situação derivada pelo servidor. */
export function InvitesPanel() {
  const [res, reload] = useResource<TeamInvite[]>("/api/v1/team/invites");
  if (res.status === "loading") return <LoadingState label="Carregando convites" />;
  if (res.status === "forbidden") return null;
  if (res.status === "error") return <ErrorState error={res.error} onRetry={reload} />;
  const open = res.data.filter((i) => i.account_status !== "ACTIVE");
  return (
    <section className="card" aria-labelledby="titulo-convites">
      <h2 id="titulo-convites" className="h3">Convites e pré-cadastros</h2>
      {open.length === 0 ? <p className="muted">Nenhum convite em aberto. Use “Convidar pessoa” para cadastrar alguém.</p> : (
        <div className="table-wrap">
          <table className="stack">
            <thead><tr><th scope="col">Nome</th><th scope="col">Perfil</th><th scope="col">Aplicativos</th><th scope="col">Situação</th><th scope="col">Validade</th><th scope="col"><span className="visually-hidden">Ações</span></th></tr></thead>
            <tbody>
              {open.map((i) => (
                <tr key={i.id}>
                  <th scope="row">{i.display_name}</th>
                  <td data-label="Perfil">{i.role_template ? (i.custom ? "Personalizado" : label(TEMPLATE_LABELS, i.role_template)) : "—"}</td>
                  <td data-label="Aplicativos">{i.clients.map((c) => label(CLIENT_LABELS, c)).join(", ") || "—"}</td>
                  <td data-label="Situação"><span className={"badge " + badge(i)}>{i.status_label}</span></td>
                  <td data-label="Validade">{i.expires_at && (i.invite_status === "PENDING" || i.invite_status === "IN_PROGRESS") ? formatDateTime(i.expires_at) : "—"}</td>
                  <td className="row-actions"><Link className="btn btn-small" to={`/team/invites/${i.id}`}>{i.account_status === "AWAITING_APPROVAL" ? "Conferir e aprovar" : "Abrir"}</Link></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

export function badge(i: Pick<TeamInvite, "account_status" | "invite_status">): string {
  if (i.account_status === "ACTIVE") return "badge-ok";
  if (i.account_status === "BLOCKED" || i.invite_status === "EXPIRED" || i.invite_status === "CANCELLED") return "badge-error";
  if (i.account_status === "AWAITING_APPROVAL") return "badge-warn";
  return "badge-muted";
}
