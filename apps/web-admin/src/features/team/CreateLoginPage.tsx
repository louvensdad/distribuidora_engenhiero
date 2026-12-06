import { useState, type FormEvent } from "react";
import { Link } from "react-router";
import { ApiError, api, newIdempotencyKey } from "../../api/http";
import type { BranchView, EmployeeAccessResult } from "../../api/types";
import { useResource } from "../../api/useResource";
import { Field, FormError, fieldError } from "../../components/Form";
import { useSession } from "../../session/SessionContext";

const asError = (e: unknown) => (e instanceof ApiError ? e : new ApiError({ status: 0, code: "UNKNOWN" }));

/** Função → aplicativo que a pessoa instala (o modelo de acesso vem junto). */
export const LOGIN_ROLES = [
  { value: "BALCAO", label: "Balconista", app: "App Engenheiro Retirada" },
  { value: "RECEBIMENTO", label: "Conferente de recebimento", app: "App Engenheiro Retirada" },
  { value: "COORDENADOR_ENTREGAS", label: "Coordenador de entregas", app: "App Engenheiro Entregas" },
  { value: "MOTORISTA", label: "Motorista", app: "App Engenheiro Entregas" },
  { value: "CONTADOR", label: "Contador", app: "App Engenheiro Contábil" },
];

export const suggestUsername = (name: string) => {
  const parts = name.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9 ]+/g, " ").trim().split(/\s+/).filter(Boolean);
  return (parts.length > 1 ? `${parts[0]}.${parts[parts.length - 1]}` : parts[0] ?? "").slice(0, 40);
};

/** Criar login (ADR-044): nome, usuário, função e senha do primeiro acesso numa tela só; o resto o sistema preenche. */
export function CreateLoginPage() {
  const { me } = useSession();
  const [info] = useResource<{ account_creation: "CONFIGURED" | "NOT_CONFIGURED" }>("/api/v1/employees/unlinked-accounts");
  const [branches] = useResource<{ items: BranchView[] }>("/api/v1/branches");
  const [name, setName] = useState("");
  const [username, setUsername] = useState("");
  const [userTouched, setUserTouched] = useState(false);
  const [roles, setRoles] = useState<string[]>([]);
  const [password, setPassword] = useState("");
  const [phone, setPhone] = useState("");
  const [branch, setBranch] = useState(me?.branch.id ?? "");
  const [key, setKey] = useState(newIdempotencyKey);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ApiError | null>(null);
  const [created, setCreated] = useState<EmployeeAccessResult | null>(null);
  const activeBranches = branches.status === "ready" ? branches.data.items.filter((b) => b.status === "ACTIVE") : [];
  const user = userTouched ? username : suggestUsername(name);

  const submit = async (ev: FormEvent) => {
    ev.preventDefault();
    setBusy(true);
    setError(null);
    try {
      const { data } = await api.command<EmployeeAccessResult>("/api/v1/team/logins", {
        full_name: name.trim(), username: user.trim(), role_templates: roles, password: password || null,
        branch_id: branch || null, phone: phone.trim() || null,
      }, key);
      setCreated(data);
    } catch (err) {
      setError(asError(err));
    } finally {
      setBusy(false);
    }
  };
  const again = () => {
    setCreated(null); setName(""); setUsername(""); setUserTouched(false); setRoles([]); setPassword(""); setPhone("");
    setKey(newIdempotencyKey());
  };

  if (created) {
    const chosen = LOGIN_ROLES.filter((x) => (created.role_templates ?? [created.employee.account?.role_template]).includes(x.value));
    const apps = [...new Set(chosen.map((x) => x.app))];
    const text = `Usuário: ${created.username}\nSenha do primeiro acesso: ${created.temporary_password}`;
    return (
      <section className="page" aria-labelledby="titulo-login-criado">
        <header className="page-head"><div><h1 id="titulo-login-criado">Login criado</h1></div></header>
        <div className="card notice-ok" role="alert">
          <dl className="kv">
            <dt>Nome</dt><dd>{created.employee.full_name}</dd>
            <dt>{chosen.length > 1 ? "Funções" : "Função"}</dt><dd>{chosen.map((x) => x.label).join(", ") || created.employee.job_position}</dd>
            <dt>Usuário</dt><dd><code className="big">{created.username}</code></dd>
            <dt>Senha do primeiro acesso</dt><dd><code className="big">{created.temporary_password}</code></dd>
            {apps.length > 0 && <><dt>Aplicativo</dt><dd>{apps.join(" e ")} (baixe em <Link to="/aplicativos">Aplicativos</Link>)</dd></>}
          </dl>
          <p className="small">A senha aparece só agora: entregue pessoalmente. No primeiro acesso a pessoa entra com o usuário e esta senha e cria a dela.</p>
          <div className="actions">
            <button className="btn" onClick={() => void navigator.clipboard?.writeText(text)}>Copiar usuário e senha</button>
            <button className="btn btn-primary" onClick={again}>Criar outro login</button>
            <Link className="btn btn-ghost" to={`/team/employees/${created.employee.id}`}>Ver ficha</Link>
          </div>
        </div>
      </section>
    );
  }

  return (
    <section className="page" aria-labelledby="titulo-criar-login">
      <header className="page-head"><div>
        <h1 id="titulo-criar-login">Criar login</h1>
        <p className="muted">Preencha o básico; o sistema cadastra o funcionário (admissão hoje) e cria o acesso ao aplicativo da função.</p>
      </div></header>
      {info.status === "ready" && info.data.account_creation === "NOT_CONFIGURED" && (
        <div className="state state-warning" role="status">
          <h3>Criação de conta NÃO CONFIGURADA</h3>
          <p>Falta a credencial de serviço do provedor de identidade no servidor. Use <Link to="/team/invites/new">Convidar pessoa</Link> enquanto isso.</p>
        </div>
      )}
      <form className="card form-grid" onSubmit={(ev) => void submit(ev)} noValidate>
        <Field id="cl-nome" label="Nome *" error={fieldError(error, "full_name")}>
          <input id="cl-nome" value={name} onChange={(ev) => setName(ev.target.value)} maxLength={160} autoComplete="off" />
        </Field>
        <Field id="cl-user" label="Usuário *" hint="Com ele a pessoa entra no aplicativo (letras minúsculas, números e ponto)" error={fieldError(error, "username")}>
          <input id="cl-user" value={user} onChange={(ev) => { setUserTouched(true); setUsername(ev.target.value.toLowerCase().replace(/\s+/g, ".")); }} maxLength={40} autoComplete="off" />
        </Field>
        <fieldset className="field span-2">
          <legend>Funções * <span className="muted small">(marque uma ou mais)</span></legend>
          {LOGIN_ROLES.map((r) => (
            <label key={r.value} className="check">
              <input type="checkbox" checked={roles.includes(r.value)}
                onChange={(ev) => setRoles((cur) => ev.target.checked ? [...cur, r.value] : cur.filter((x) => x !== r.value))} />
              {" "}{r.label} <span className="muted small">· {r.app}</span>
            </label>
          ))}
          {fieldError(error, "role_template") && <span className="field-error">{fieldError(error, "role_template")}</span>}
        </fieldset>
        <Field id="cl-senha" label="Senha do primeiro acesso" hint="Mínimo 12 caracteres. Deixe vazio para o sistema gerar uma." error={fieldError(error, "password")}>
          <input id="cl-senha" value={password} onChange={(ev) => setPassword(ev.target.value)} maxLength={128} autoComplete="new-password" spellCheck={false} />
        </Field>
        <Field id="cl-tel" label="Telefone (opcional)" error={fieldError(error, "phone")}>
          <input id="cl-tel" type="tel" value={phone} onChange={(ev) => setPhone(ev.target.value)} maxLength={40} />
        </Field>
        {activeBranches.length > 1 && (
          <Field id="cl-unidade" label="Unidade" error={fieldError(error, "branch_id")}>
            <select id="cl-unidade" value={branch} onChange={(ev) => setBranch(ev.target.value)}>
              {activeBranches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
            </select>
          </Field>
        )}
        <div className="actions span-2">
          <button className="btn btn-primary" type="submit" disabled={busy || !name.trim() || user.length < 3 || roles.length === 0}>{busy ? "Criando…" : "Criar login"}</button>
          <Link className="btn btn-ghost" to="/team/people">Cancelar</Link>
        </div>
        <FormError error={error} />
      </form>
    </section>
  );
}
