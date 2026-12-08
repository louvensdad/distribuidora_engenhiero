import { useState, type FormEvent } from "react";
import { ApiError, api } from "../../api/http";
import type { Product } from "../../api/types";
import { qs, usePaged, useUrlFilters } from "../../api/usePaged";
import { EmptyResult, PagedList, SearchBox, FilterPanel } from "../../components/Lists";
import { UNITS, formatDateTime, formatDecimal, formatMoney, unitLabel, toDecimal } from "../../app/format";
import { Field, FormError, fieldError } from "../../components/Form";
import { Icon } from "../../components/Icon";
import { ConflictState } from "../../components/States";
import { useSession } from "../../session/SessionContext";

/** Produtos e medidas: unidade-base, conversões por produto (com histórico) e confirmação da unidade comercial. */
export function ProductsPage() {
  const { can } = useSession();
  const [f, setF] = useUrlFilters(["q"] as const);
  const list = usePaged<Product>(`/api/v1/products?${qs({ limit: 50, q: f.q })}`);
  const reload = list.reload;
  const [creating, setCreating] = useState(false);
  return (
    <section className="page" aria-labelledby="titulo-produtos">
      <header className="page-head">
        <div>
          <h1 id="titulo-produtos">Produtos e medidas</h1>
          <p className="muted">Cada produto tem sua unidade-base e fatores próprios: 1 feixe de um produto não vale o mesmo que de outro.</p>
        </div>
        {can("catalog.create") && !creating && <button className="btn btn-primary" onClick={() => setCreating(true)}><Icon name="plus" size={16} /> Novo produto</button>}
      </header>
      {creating && <CreateProduct first={!f.q && list.first.status === "ready" && list.items.length === 0} onDone={(name) => { setCreating(false); if (name) { if (name === f.q) reload(); else setF({ q: name }); } }} />}
      <FilterPanel id="filtros-products">
        <SearchBox id="busca-produtos" label="Buscar produto por nome ou código" value={f.q} onSearch={(q) => setF({ q })} />
      </FilterPanel>
      <PagedList list={list} empty={<EmptyResult q={f.q} what="produto cadastrado" />}>{(items) => (
        <div className="table-wrap card">
          <table className="stack">
            <thead><tr><th scope="col">Produto</th><th scope="col">Código</th><th scope="col">Unidade-base</th><th scope="col">Conversões vigentes</th><th scope="col">Preço de venda</th><th scope="col"><span className="visually-hidden">Ações</span></th></tr></thead>
            <tbody>{items.map((p) => <ProductRow key={p.id} p={p} onChange={reload} />)}</tbody>
          </table>
        </div>
      )}</PagedList>
    </section>
  );
}

function ProductRow({ p, onChange }: { p: Product; onChange: () => void }) {
  const { can } = useSession();
  const [adding, setAdding] = useState(false);
  const [pricing, setPricing] = useState(false);
  const [price, setPrice] = useState({ unit: "", price: "" });
  const [fee, setFee] = useState(p.delivery_fee ?? "");
  const [conv, setConv] = useState({ unit: "", factor: "" });
  const [error, setError] = useState<ApiError | null>(null);
  const [busy, setBusy] = useState(false);
  const run = async (path: string, body?: unknown) => {
    setBusy(true);
    setError(null);
    try {
      await api.post<Product>(path, body, `"${p.version}"`);
      setAdding(false);
      setPricing(false);
      onChange();
    } catch (err) {
      setError(err instanceof ApiError ? err : new ApiError({ status: 0, code: "UNKNOWN" }));
    } finally {
      setBusy(false);
    }
  };
  return (
    <>
      <tr>
        <th scope="row">{p.name}</th>
        <td data-label="Código">{p.sku}</td>
        <td data-label="Unidade-base">{unitLabel(p.base_unit, "1")}{p.base_unit_confirmed
          ? <span className="badge badge-ok" title={p.unit_confirmed_at ? `Confirmada em ${formatDateTime(p.unit_confirmed_at)}` : undefined}>confirmada</span>
          : <span className="badge badge-error">não confirmada — não movimenta estoque</span>}</td>
        <td data-label="Conversões">{p.conversions.length === 0 ? "—" : p.conversions.map((c) => `1 ${unitLabel(c.unit, "1")} = ${formatDecimal(c.factor)} ${unitLabel(p.base_unit, c.factor)}`).join(" · ")}</td>
        <td data-label="Preço de venda">{p.prices?.length ? p.prices.map((x) => `${formatMoney(x.price)} / ${unitLabel(x.unit, "1")}`).join(" · ") : "sem preço"}
          {p.delivery_fee && Number(p.delivery_fee) > 0 && <div className="muted small">+ {formatMoney(p.delivery_fee)} por unidade na entrega</div>}</td>
        <td>
          {can("catalog.edit_draft") && (
            <div className="row-actions">
              <button className="btn btn-small" onClick={() => setPricing(!pricing)} aria-expanded={pricing}>Preço</button>
              {!p.base_unit_confirmed && <button className="btn btn-small btn-primary" disabled={busy} onClick={() => void run(`/api/v1/products/${p.id}/unit-confirmation`)}>Confirmar unidade</button>}
              <button className="btn btn-small" onClick={() => setAdding(!adding)} aria-expanded={adding}>Conversão</button>
            </div>
          )}
        </td>
      </tr>
      {pricing && (
        <tr className="detail-row"><td colSpan={6}>
          <form className="inline-form" onSubmit={(e) => { e.preventDefault(); void run(`/api/v1/products/${p.id}/prices`, { unit: price.unit || null, price: toDecimal(price.price) }); }}>
            <label htmlFor={"pr-u-" + p.id}>Preço por</label>
            <select id={"pr-u-" + p.id} value={price.unit} onChange={(e) => setPrice({ ...price, unit: e.target.value })}>
              <option value="">{unitLabel(p.base_unit, "1")}</option>
              {p.conversions.map((c) => <option key={c.unit} value={c.unit}>{unitLabel(c.unit, "1")}</option>)}
            </select>
            <label className="visually-hidden" htmlFor={"pr-v-" + p.id}>Valor</label>
            <input id={"pr-v-" + p.id} className="money" inputMode="decimal" placeholder="R$" value={price.price} onChange={(e) => setPrice({ ...price, price: e.target.value })} />
            <button className="btn btn-small btn-primary" disabled={busy || !price.price}>Salvar nova vigência</button>
            {error && <span className="field-error" role="alert">{error.fieldErrors[0]?.message ?? error.message}</span>}
          </form>
          {/* ADR-047: somada ao preço de cada unidade só no pedido de entrega; zero tira a taxa. */}
          <form className="inline-form" onSubmit={(e) => { e.preventDefault(); void run(`/api/v1/products/${p.id}/delivery-fee`, { fee: toDecimal(fee) }); }}>
            <label htmlFor={"pr-t-" + p.id}>Taxa de entrega por unidade</label>
            <input id={"pr-t-" + p.id} className="money" inputMode="decimal" placeholder="R$" value={fee} onChange={(e) => setFee(e.target.value)} />
            <button className="btn btn-small btn-primary" disabled={busy || fee === ""}>Salvar taxa</button>
            <span className="muted small">Entrega = preço + taxa (ex.: R$ 26 + R$ 1 = R$ 27). Retirada não paga. 0 tira a taxa.</span>
          </form>
        </td></tr>
      )}
      {adding && (
        <tr className="detail-row"><td colSpan={6}>
          {error?.code === "VERSION_CONFLICT" ? <ConflictState onReload={onChange} /> : (
            <form className="inline-form" onSubmit={(e) => { e.preventDefault(); void run(`/api/v1/products/${p.id}/conversions`, { unit: conv.unit, factor: toDecimal(conv.factor) }); }}>
              <span>1</span>
              <label className="visually-hidden" htmlFor={"cv-u-" + p.id}>Medida</label>
              <select id={"cv-u-" + p.id} value={conv.unit} onChange={(e) => setConv({ ...conv, unit: e.target.value })}>
                <option value="">medida</option>
                {UNITS.filter((u) => u !== p.base_unit).map((u) => <option key={u} value={u}>{unitLabel(u, "1")}</option>)}
              </select>
              <span>=</span>
              <label className="visually-hidden" htmlFor={"cv-f-" + p.id}>Fator</label>
              <input id={"cv-f-" + p.id} inputMode="decimal" placeholder="fator" value={conv.factor} onChange={(e) => setConv({ ...conv, factor: e.target.value })} />
              <span>{unitLabel(p.base_unit)}</span>
              <button className="btn btn-small btn-primary" disabled={busy || !conv.unit || !conv.factor}>Salvar nova vigência</button>
              {error && <span className="field-error" role="alert">{error.fieldErrors[0]?.message ?? error.message}</span>}
              <span className="muted small">Entradas já gravadas mantêm o fator usado na época.</span>
            </form>
          )}
        </td></tr>
      )}
    </>
  );
}

interface ConvForm { unit: string; factor: string; price: string }

/**
 * Primeiro cadastro já vem com a cana do cliente (ADR-045): estoque em dúzias de cana bruta e as pilhas "cana de 2/3/4"
 * — a dúzia limpa e cortada em 2, 3 ou 4 pedaços (24, 36, 48): cada pilha baixa 1 dúzia. Tudo editável antes de salvar.
 */
const CANA = {
  form: { sku: "CANA", name: "Cana-de-açúcar", base_unit: "DUZIA", base_unit_confirmed: true },
  convs: [{ unit: "CANA_DOIS", factor: "1", price: "" }, { unit: "CANA_TRES", factor: "1", price: "" }, { unit: "CANA_QUATRO", factor: "1", price: "" }],
};

function CreateProduct({ onDone, first }: { onDone: (createdName: string | false) => void; first: boolean }) {
  const [form, setForm] = useState(first ? CANA.form : { sku: "", name: "", base_unit: "DUZIA", base_unit_confirmed: false });
  const [convs, setConvs] = useState<ConvForm[]>(first ? CANA.convs : []);
  const [price, setPrice] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ApiError | null>(null);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    // Linhas vazias saem da tela também: o índice do erro do servidor (conversions[i]) tem de bater com a linha mostrada.
    // Linha só com fator (sem medida) vai assim mesmo, para o servidor apontar a medida em vez de sumir com ela.
    const filled = convs.filter((c) => c.unit || c.factor.trim());
    setConvs(filled);
    setBusy(true);
    setError(null);
    try {
      const { data } = await api.post<Product>("/api/v1/products", { ...form, conversions: filled.map((c) => ({ unit: c.unit || null, factor: toDecimal(c.factor) })) });
      // Preço já no cadastro: sem ele o produto não entra em pedido. Falha aqui não desfaz o produto (dá para pôr depois).
      // Cada preço muda a versão do produto: um depois do outro, com a versão devolvida pelo anterior.
      let version = data.version;
      for (const [unit, value] of [[null, price] as const, ...filled.map((c) => [c.unit, c.price] as const)]) {
        if (!value.trim()) continue;
        const r = await api.post<Product>(`/api/v1/products/${data.id}/prices`, { unit, price: toDecimal(value) }, `"${version}"`).catch(() => undefined);
        if (r) version = r.data.version;
      }
      onDone(form.name.trim());
    } catch (err) {
      setError(err instanceof ApiError ? err : new ApiError({ status: 0, code: "UNKNOWN" }));
      setBusy(false);
    }
  };
  return (
    <form className="card form-grid" onSubmit={submit} aria-labelledby="titulo-novo-produto" noValidate>
      <h2 id="titulo-novo-produto" className="h3 span-2">Novo produto</h2>
      <Field id="p-nome" label="Nome *" error={fieldError(error, "name")}>
        <input id="p-nome" maxLength={200} value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} autoFocus />
      </Field>
      <Field id="p-sku" label="Código *" hint="Letras, números, ponto, hífen" error={fieldError(error, "sku")}>
        <input id="p-sku" maxLength={40} value={form.sku} onChange={(e) => setForm({ ...form, sku: e.target.value.toUpperCase() })} />
      </Field>
      <Field id="p-base" label="Unidade-base de estoque *" error={fieldError(error, "base_unit")}>
        <select id="p-base" value={form.base_unit} onChange={(e) => {
          const base = e.target.value;
          setForm({ ...form, base_unit: base });
          // A conversão não pode ser na própria unidade-base: some da lista e ficaria escondida no envio.
          setConvs(convs.map((c) => (c.unit === base ? { ...c, unit: "" } : c)));
        }}>
          {UNITS.map((u) => <option key={u} value={u}>{unitLabel(u, "1")}</option>)}
        </select>
      </Field>
      <Field id="p-preco" label={`Preço de venda por ${unitLabel(form.base_unit, "1")}`} hint={convs.length ? "Opcional: só se vender solto nesta medida" : "Opcional agora; obrigatório para vender"} error={fieldError(error, "price")}>
        <input id="p-preco" className="money" inputMode="decimal" placeholder="R$" value={price} onChange={(e) => setPrice(e.target.value)} />
      </Field>
      <div className="field">
        <span>Unidade comercial</span>
        <label className="check">
          <input type="checkbox" checked={form.base_unit_confirmed} onChange={(e) => setForm({ ...form, base_unit_confirmed: e.target.checked })} />
          Confirmo que esta é a unidade em que o produto é comprado, estocado e vendido
        </label>
      </div>
      <fieldset className="span-2 lines">
        <legend>Medidas de venda deste produto</legend>
        {convs.map((c, i) => (
          <div className="inline-form" key={i}>
            <span>1</span>
            <label className="visually-hidden" htmlFor={`pc-u-${i}`}>Medida</label>
            <select id={`pc-u-${i}`} value={c.unit} aria-invalid={fieldError(error, `conversions[${i}].unit`) ? true : undefined}
              onChange={(e) => setConvs(convs.map((x, j) => (j === i ? { ...x, unit: e.target.value } : x)))}>
              <option value="">medida</option>
              {UNITS.filter((u) => u !== form.base_unit && (u === c.unit || !convs.some((x, j) => j !== i && x.unit === u)))
                .map((u) => <option key={u} value={u}>{unitLabel(u, "1")}</option>)}
            </select>
            <span>=</span>
            <label className="visually-hidden" htmlFor={`pc-f-${i}`}>Fator</label>
            <input id={`pc-f-${i}`} inputMode="decimal" placeholder="fator" value={c.factor} onChange={(e) => setConvs(convs.map((x, j) => (j === i ? { ...x, factor: e.target.value } : x)))} />
            <span>{unitLabel(form.base_unit)}</span>
            <label className="visually-hidden" htmlFor={`pc-p-${i}`}>Preço de venda por {c.unit ? unitLabel(c.unit, "1") : "esta medida"}</label>
            <input id={`pc-p-${i}`} className="money" inputMode="decimal" placeholder="R$ preço" value={c.price} onChange={(e) => setConvs(convs.map((x, j) => (j === i ? { ...x, price: e.target.value } : x)))} />
            <button type="button" className="btn btn-small btn-ghost" aria-label={`Remover conversão ${i + 1}`}
              onClick={() => { setConvs(convs.filter((_, j) => j !== i)); setError(null); }}><Icon name="close" size={14} /></button>
            {fieldError(error, `conversions[${i}].unit`) && <span className="field-error">{fieldError(error, `conversions[${i}].unit`)}</span>}
            {fieldError(error, `conversions[${i}].factor`) && <span className="field-error">{fieldError(error, `conversions[${i}].factor`)}</span>}
          </div>
        ))}
        <button type="button" className="btn btn-small" onClick={() => setConvs([...convs, { unit: "", factor: "", price: "" }])}><Icon name="plus" size={14} /> Adicionar conversão</button>
      </fieldset>
      <FormError error={error} />
      <div className="actions span-2">
        <button type="button" className="btn btn-ghost" onClick={() => onDone(false)}>Cancelar</button>
        <button className="btn btn-primary" disabled={busy || !form.name.trim() || !form.sku.trim()}>{busy ? "Salvando…" : "Cadastrar produto"}</button>
      </div>
    </form>
  );
}
