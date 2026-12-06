import { useMemo, useState } from "react";
import { Link, useNavigate, useParams } from "react-router";
import { ApiError, api } from "../../../api/http";
import { CLIENT_LABELS, INVITE_PROFILES, PROFILE_CLIENTS, label } from "../../../api/labels";
import { needsReauth, reauthenticate } from "../../../api/reauth";
import type { BranchView, InviteGrant, Scope, TeamInvite, TeamInviteDetail } from "../../../api/types";
import { useResource } from "../../../api/useResource";
import { ErrorState, LoadingState } from "../../../components/States";
import { useSession } from "../../../session/SessionContext";
import { grantableMatrix } from "../policyModel";

const SCOPE_LABELS: Record<Scope, string> = { OWN: "Só o que é seu", ASSIGNED: "Atribuído a você", SECTOR: "Setor", BRANCH: "Unidade", ORGANIZATION: "Empresa toda" };

/** Convidar pessoa / Editar pré-cadastro (ADR-039). Só o nome é obrigatório; sem perfil vira cadastro incompleto. */
export function InviteFormPage() {
  const { id } = useParams();
  const [detail] = useResource<TeamInviteDetail>(id ? `/api/v1/team/invites/${id}` : null);
  if (id && detail.status === "loading") return <LoadingState />;
  if (id && detail.status === "error") return <ErrorState error={detail.error} />;
  return <InviteForm existing={id && detail.status === "ready" ? detail.data : null} />;
}

function InviteForm({ existing }: { existing: TeamInviteDetail | null }) {
  const { me } = useSession();
  const navigate = useNavigate();
  const [branches] = useResource<{ items: BranchView[] }>("/api/v1/branches");
  const inv = existing?.invite;
  const [name, setName] = useState(inv?.display_name ?? "");
  const [email, setEmail] = useState(inv?.email ?? "");
  const [phone, setPhone] = useState(inv?.phone ?? "");
  const [profile, setProfile] = useState(inv?.role_template ?? "");
  const [custom, setCustom] = useState(inv?.custom ?? false);
  const [clients, setClients] = useState<string[]>(inv?.clients ?? []);
  const [branch, setBranch] = useState(inv?.branch_id ?? me?.branch.id ?? "");
  const [grants, setGrants] = useState<InviteGrant[]>(existing?.grants ?? []);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ApiError | null>(null);
  const [reauth, setReauth] = useState(false);
  const matrix = useMemo(() => grantableMatrix(me?.capabilities ?? []), [me]);
  const admin = profile === "ADMIN";

  const chooseProfile = (p: string) => {
    setProfile(p);
    setClients(PROFILE_CLIENTS[p] ?? []);
    if (p === "ADMIN") { setCustom(false); setGrants([]); }
  };
  const toggleClient = (c: string) => setClients((cur) => cur.includes(c) ? cur.filter((x) => x !== c) : [...cur, c]);
  const grantOf = (r: string, a: string) => grants.find((g) => g.resource === r && g.action === a);
  const toggleGrant = (r: string, a: string) => setGrants((cur) => grantOf(r, a)
    ? cur.filter((g) => !(g.resource === r && g.action === a)) : [...cur, { resource: r, action: a, scope: "BRANCH", effect: "ALLOW" }]);

  const save = async (issue: boolean) => {
    setBusy(true); setError(null); setReauth(false);
    const body = { display_name: name, email: email || null, phone: phone || null, role_template: profile || null,
      custom: admin ? false : custom, clients: admin ? [] : clients, branch_id: branch || null,
      grants: admin || !custom ? [] : grants, issue };
    try {
      const { data } = existing
        ? await api.put<TeamInvite>(`/api/v1/team/invites/${existing.invite.id}`, body, `"${existing.invite.access_version}"`)
        : await api.post<TeamInvite>("/api/v1/team/invites", body);
      navigate(`/team/invites/${data.id}`, { state: data.link ? { link: data.link } : null });
    } catch (e) {
      if (needsReauth(e)) setReauth(true);
      setError(e instanceof ApiError ? e : new ApiError({ status: 0, code: "NETWORK_ERROR", detail: "Sem conexão com o servidor." }));
      setBusy(false);
    }
  };

  return (
    <section className="page" aria-labelledby="titulo-convite">
      <header className="page-head"><div>
        <h1 id="titulo-convite">{existing ? "Editar cadastro" : "Convidar pessoa"}</h1>
        <p className="muted">Só o nome é obrigatório. Sem perfil, fica como “Cadastro incompleto”, sem nenhum acesso e sem convite.</p>
        <p className="muted small">A pessoa conclui o convite com o próprio e-mail. Funcionário sem e-mail? <Link to="/team/employees/new">Cadastre o funcionário</Link> e use “Dar acesso aos apps”: usuário e senha temporária na hora.</p>
      </div></header>
      <form className="card form-grid" onSubmit={(e) => { e.preventDefault(); void save(!existing && !!profile); }}>
        <label className="field"><span>Nome *</span><input required maxLength={160} autoFocus value={name} onChange={(e) => setName(e.target.value)} /></label>
        <label className="field"><span>E-mail (opcional)</span><input type="email" maxLength={254} value={email} onChange={(e) => setEmail(e.target.value)} /></label>
        <label className="field"><span>Telefone (opcional)</span><input type="tel" maxLength={20} value={phone} onChange={(e) => setPhone(e.target.value)} /></label>
        <label className="field"><span>Unidade</span>
          <select value={branch} onChange={(e) => setBranch(e.target.value)}>
            {branches.status === "ready" ? branches.data.items.filter((b) => b.status === "ACTIVE").map((b) => <option key={b.id} value={b.id}>{b.name}</option>)
              : <option value={branch}>{me?.branch.name}</option>}
          </select></label>
        <fieldset className="field span-2"><legend>Perfil</legend>
          <label className="check"><input type="radio" name="perfil" checked={!profile} onChange={() => chooseProfile("")} /> Ainda não definir (cadastro incompleto)</label>
          {INVITE_PROFILES.map((p) => (
            <label className="check" key={p.value}><input type="radio" name="perfil" checked={profile === p.value} onChange={() => chooseProfile(p.value)} />
              <span><strong>{p.label}</strong> <span className="muted small">{p.hint}</span></span></label>
          ))}
        </fieldset>
        {admin && <p className="notice notice-error span-2" role="note"><strong>Controle total da empresa.</strong> O perfil Patrão dá o mesmo acesso completo de todos os patrões — finanças, dados pessoais, contabilidade, equipe e configurações — e não pode ser limitado. Para acesso limitado, escolha outro perfil. A ativação exige a aprovação de um patrão ativo.</p>}
        {profile && !admin && <>
          <fieldset className="field span-2"><legend>Aplicativos liberados</legend>
            {Object.keys(CLIENT_LABELS).map((c) => <label className="check" key={c}><input type="checkbox" checked={clients.includes(c)} onChange={() => toggleClient(c)} /> {label(CLIENT_LABELS, c)}</label>)}
          </fieldset>
          <label className="check span-2"><input type="checkbox" checked={custom} onChange={(e) => { setCustom(e.target.checked); if (!e.target.checked) setGrants([]); }} /> Perfil personalizado: escolher cada permissão e o alcance</label>
          {custom && <fieldset className="field span-2"><legend>Permissões e escopo</legend>
            <div className="table-wrap"><table className="stack"><thead><tr><th scope="col">Área</th><th scope="col">Ação</th><th scope="col">Liberar</th><th scope="col">Alcance</th></tr></thead><tbody>
              {matrix.flatMap((m) => m.actions.map((a) => { const g = grantOf(m.resource, a); return (
                <tr key={m.resource + a}><th scope="row">{m.resource}</th><td data-label="Ação">{a}</td>
                  <td data-label="Liberar"><input type="checkbox" aria-label={`Liberar ${m.resource}.${a}`} checked={!!g} onChange={() => toggleGrant(m.resource, a)} /></td>
                  <td data-label="Alcance">{g && <select aria-label={`Alcance de ${m.resource}.${a}`} value={g.scope} onChange={(e) => setGrants((cur) => cur.map((x) => x === g ? { ...x, scope: e.target.value as Scope } : x))}>
                    {(Object.keys(SCOPE_LABELS) as Scope[]).map((s) => <option key={s} value={s}>{SCOPE_LABELS[s]}</option>)}</select>}</td></tr>); }))}
            </tbody></table></div>
          </fieldset>}
        </>}
        {profile && !email && <p className="notice span-2">Sem e-mail definido: quem receber o link poderá iniciar o cadastro. Os dados serão verificados e a ativação dependerá da sua aprovação.</p>}
        {error && <p className="notice notice-error span-2" role="alert">{error.message}{error.fieldErrors.filter((f) => f.field !== "reauth").map((f) => <span key={f.field}><br />{f.message}</span>)}</p>}
        {reauth && <p className="span-2"><button type="button" className="btn btn-primary" onClick={reauthenticate}>Entrar de novo e continuar</button></p>}
        <div className="actions span-2">
          <button type="button" className="btn btn-ghost" onClick={() => navigate(existing ? `/team/invites/${existing.invite.id}` : "/team/people")}>Cancelar</button>
          {existing ? <button className="btn btn-primary" disabled={busy || !name.trim()}>{busy ? "Salvando…" : "Salvar alterações"}</button>
            : <button className="btn btn-primary" disabled={busy || !name.trim()}>{busy ? "Salvando…" : profile ? "Salvar e gerar convite" : "Salvar pré-cadastro"}</button>}
        </div>
      </form>
    </section>
  );
}
