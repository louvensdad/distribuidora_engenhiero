import { useState, type FormEvent } from "react";
import { Link, useNavigate } from "react-router";
import { ApiError, api, newIdempotencyKey } from "../../api/http";
import type { Balance, Customer, Order, Page, Product } from "../../api/types";
import { useResource } from "../../api/useResource";
import { PickerSearch, usePicker } from "../../api/usePicker";
import { formatMoney, formatQty, unitLabel, toDecimal } from "../../app/format";
import { Field, FormError, fieldError } from "../../components/Form";
import { ProductField, productIdOf } from "../../components/ProductField";
import { Icon } from "../../components/Icon";
import { ErrorState, ForbiddenState, LoadingState } from "../../components/States";
import { useSession } from "../../session/SessionContext";
import { METHOD } from "./orderLabels";

interface Item { product_id: string; unit: string; quantity: string; discount: string }
const empty = (): Item => ({ product_id: "", unit: "", quantity: "", discount: "" });

/** Novo pedido: o servidor calcula preço e total e reserva o estoque; desconto só dentro da alçada. */
export function OrderFormPage() {
  const { can, me } = useSession();
  const navigate = useNavigate();
  const customers = usePicker<Customer>("/api/v1/customers");
  const products = usePicker<Product>("/api/v1/products");
  const types = [can("orders.pickup.create") && "PICKUP", can("orders.delivery.create") && "DELIVERY"].filter(Boolean) as string[];
  const [type, setType] = useState(types[0] ?? "PICKUP");
  const [customer, setCustomer] = useState("");
  const [notes, setNotes] = useState("");
  const [items, setItems] = useState<Item[]>([empty()]);
  const [dlv, setDlv] = useState({ address: "", reference: "", contact: "", start: "", end: "", agreed: "" });
  const seesAddress = !!me?.admin || !!me?.fields?.delivery_address;
  const seesContact = !!me?.admin || !!me?.fields?.operational_contact;
  const [key] = useState(newIdempotencyKey);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ApiError | null>(null);
  const mayDiscount = me?.admin || can("orders.pickup.edit_draft") || can("orders.delivery.edit_draft");
  const [balances] = useResource<Page<Balance>>(can("inventory.stock.view") ? "/api/v1/inventory/balances?limit=100" : null);
  const available = (productId: string) => balances.status === "ready"
    ? balances.data.items.find((b) => b.product_id === productId && b.branch_id === me?.branch.id) : undefined;
  const [newCustomer, setNewCustomer] = useState<{ name: string; contact: string } | null>(null);
  const [customerError, setCustomerError] = useState<ApiError | null>(null);

  if (customers.status === "loading" || products.status === "loading") return <LoadingState />;
  if (customers.status === "forbidden" || products.status === "forbidden") return <ForbiddenState />;
  if (customers.status === "error") return <ErrorState error={customers.error!} onRetry={customers.reload} />;
  if (products.status === "error") return <ErrorState error={products.error!} onRetry={products.reload} />;
  const set = (i: number, patch: Partial<Item>) => setItems(items.map((x, j) => (j === i ? { ...x, ...patch } : x)));
  // Sistema recém-implantado: sem cliente ou produto o pedido não tem como sair — diz o caminho em vez de uma lista vazia.
  const noCustomers = customers.status === "ready" && !customers.q && customers.items.length === 0;
  const noProducts = products.status === "ready" && !products.q && products.items.length === 0;

  const createCustomer = async () => {
    if (!newCustomer?.name.trim()) return;
    setCustomerError(null);
    try {
      const { data } = await api.post<Customer>("/api/v1/customers", { name: newCustomer.name.trim(),
        ...(newCustomer.contact.trim() && seesContact ? { contact: newCustomer.contact.trim() } : {}) });
      customers.setQ(data.name);
      customers.reload();
      setCustomer(data.id);
      setNewCustomer(null);
    } catch (err) {
      setCustomerError(err instanceof ApiError ? err : new ApiError({ status: 0, code: "UNKNOWN" }));
    }
  };

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      const { data } = await api.command<Order>("/api/v1/orders", {
        type, customer_id: customer || null, notes: notes.trim() || null,
        delivery: type === "DELIVERY" ? {
          address: dlv.address.trim() || null, reference: dlv.reference.trim() || null, contact: dlv.contact.trim() || null,
          window_start: dlv.start ? new Date(dlv.start).toISOString() : null, window_end: dlv.end ? new Date(dlv.end).toISOString() : null,
          agreed_payment: dlv.agreed || null,
        } : null,
        items: items.map((x) => ({ product_id: productIdOf(products, x.product_id) || null, unit: x.unit || null, quantity: toDecimal(x.quantity),
          requested_discount: toDecimal(x.discount) })),
      }, key);
      navigate(`/sales/orders/${data.id}`);
    } catch (err) {
      setError(err instanceof ApiError ? err : new ApiError({ status: 0, code: "UNKNOWN" }));
      setBusy(false);
    }
  };

  return (
    <section className="page" aria-labelledby="titulo-novo-pedido">
      <header className="page-head">
        <div>
          <p className="muted small"><Link to="/sales/orders">Pedidos</Link> / novo</p>
          <h1 id="titulo-novo-pedido">Novo pedido</h1>
          <p className="muted">Preço e total são calculados pelo servidor com a tabela vigente. O estoque fica reservado ao salvar.</p>
        </div>
      </header>
      {(noCustomers || noProducts) && (
        <div className="notice" role="note">
          <p><strong>Antes do primeiro pedido:</strong></p>
          <ol className="small">
            {noProducts && <li><Link to="/operation/products">Cadastre os produtos</Link> com o preço de venda de cada medida.</li>}
            {noProducts && <li>Dê entrada no estoque: <Link to="/operation/receipts/new">receber mercadoria</Link> do fornecedor ou <Link to="/operation/stock">registrar contagem</Link> do que já existe.</li>}
            {noCustomers && <li>Cadastre o cliente (pode ser aqui mesmo, em “Novo cliente”).</li>}
          </ol>
        </div>
      )}
      <form className="card form-grid" onSubmit={submit} noValidate>
        <Field id="np-tipo" label="Tipo *" error={fieldError(error, "type")}>
          <select id="np-tipo" value={type} onChange={(e) => setType(e.target.value)}>
            {types.map((t) => <option key={t} value={t}>{t === "PICKUP" ? "Retirada no balcão" : "Entrega"}</option>)}
          </select>
        </Field>
        <Field id="np-cliente" label="Cliente *" error={fieldError(error, "customer_id")}>
          <PickerSearch id="np-cliente-busca" label="Buscar cliente" picker={customers} />
          <select id="np-cliente" value={customer} onChange={(e) => {
            setCustomer(e.target.value);
            const c = customers.byId(e.target.value);
            if (c && type === "DELIVERY") setDlv((d) => ({ ...d, address: d.address || c.address || "", contact: d.contact || c.contact || "" }));
          }}>
            <option value="">Selecione</option>
            {customers.options(customer).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </select>
          {can("customers.create") && (newCustomer ? (
            <span className="inline-form" role="group" aria-label="Novo cliente">
              <label className="visually-hidden" htmlFor="np-nc-nome">Nome do novo cliente</label>
              <input id="np-nc-nome" placeholder="Nome do cliente" maxLength={200} value={newCustomer.name} autoFocus
                onChange={(e) => setNewCustomer({ ...newCustomer, name: e.target.value })} />
              {seesContact && <>
                <label className="visually-hidden" htmlFor="np-nc-contato">Contato do novo cliente</label>
                <input id="np-nc-contato" placeholder="Telefone (opcional)" maxLength={100} value={newCustomer.contact}
                  onChange={(e) => setNewCustomer({ ...newCustomer, contact: e.target.value })} />
              </>}
              <button type="button" className="btn btn-small btn-primary" disabled={!newCustomer.name.trim()} onClick={() => void createCustomer()}>Cadastrar</button>
              <button type="button" className="btn btn-small btn-ghost" onClick={() => setNewCustomer(null)}>Cancelar</button>
              {customerError && <span className="field-error" role="alert">{customerError.fieldErrors[0]?.message ?? customerError.message}</span>}
            </span>
          ) : <button type="button" className="btn btn-small btn-ghost" onClick={() => setNewCustomer({ name: "", contact: "" })}><Icon name="plus" size={14} /> Novo cliente</button>)}
        </Field>
        {type === "DELIVERY" && (
          <fieldset className="span-2 form-grid" aria-describedby="np-entrega-dica">
            <legend className="h3">Entrega</legend>
            <p id="np-entrega-dica" className="muted small span-2">O motorista vê só o endereço, o contato e o valor a cobrar desta entrega — não o cadastro do cliente.</p>
            {seesAddress ? (
              <>
                <Field id="np-end" label="Endereço de entrega *" error={fieldError(error, "delivery.address")}>
                  <input id="np-end" maxLength={300} value={dlv.address} onChange={(e) => setDlv({ ...dlv, address: e.target.value })} />
                </Field>
                <Field id="np-ref" label="Referência" error={fieldError(error, "delivery.reference")}>
                  <input id="np-ref" maxLength={200} value={dlv.reference} onChange={(e) => setDlv({ ...dlv, reference: e.target.value })} />
                </Field>
              </>
            ) : <p className="notice span-2">Endereço: sua permissão de campo não inclui endereço de entrega. Peça a quem tem acesso.</p>}
            {seesContact && (
              <Field id="np-contato" label="Contato no local" error={fieldError(error, "delivery.contact")}>
                <input id="np-contato" maxLength={100} value={dlv.contact} onChange={(e) => setDlv({ ...dlv, contact: e.target.value })} />
              </Field>
            )}
            <Field id="np-pag" label="Pagamento combinado *" error={fieldError(error, "delivery.agreed_payment")}>
              <select id="np-pag" value={dlv.agreed} onChange={(e) => setDlv({ ...dlv, agreed: e.target.value })}>
                <option value="">Selecione</option>
                {Object.entries(METHOD).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select>
            </Field>
            <Field id="np-ini" label="Janela — início" error={fieldError(error, "delivery.window_start")}>
              <input id="np-ini" type="datetime-local" value={dlv.start} onChange={(e) => setDlv({ ...dlv, start: e.target.value })} />
            </Field>
            <Field id="np-fim" label="Janela — fim" error={fieldError(error, "delivery.window_end")}>
              <input id="np-fim" type="datetime-local" value={dlv.end} onChange={(e) => setDlv({ ...dlv, end: e.target.value })} />
            </Field>
          </fieldset>
        )}
        <fieldset className="span-2 lines">
          <legend className="h3">Itens</legend>
          {/* Sem produto cadastrado não há o que escolher (nem medida): diz o caminho em vez de deixar salvar e falhar. */}
          {noProducts ? (
            <p className="notice notice-error" role="alert">
              Nenhum produto cadastrado ainda. <Link to="/operation/products">Cadastre o produto</Link> (com a medida e o preço) e volte para fazer o pedido.
            </p>
          ) : items.map((it, i) => {
            const pid = productIdOf(products, it.product_id);
            const p = pid ? products.byId(pid) : undefined;
            const unit = it.unit || p?.base_unit;
            const price = p?.prices?.find((x) => x.unit === unit);
            const f = `items[${i}]`;
            return (
              <div className="line-grid" key={i} role="group" aria-label={`Item ${i + 1}`}>
                <ProductField id={`np-p${i}`} picker={products} value={it.product_id} error={fieldError(error, f + ".product_id")}
                  onChange={(v) => set(i, { product_id: v, unit: "" })} />
                <Field id={`np-u${i}`} label="Medida" error={fieldError(error, f + ".unit")}>
                  <select id={`np-u${i}`} value={it.unit} disabled={!p} onChange={(e) => set(i, { unit: e.target.value })}>
                    <option value="">{p ? unitLabel(p.base_unit) : "escolha o produto primeiro"}</option>
                    {p?.conversions.map((c) => <option key={c.unit} value={c.unit}>{unitLabel(c.unit)}</option>)}
                  </select>
                </Field>
                <Field id={`np-q${i}`} label="Quantidade *" error={fieldError(error, f + ".quantity")}>
                  <input id={`np-q${i}`} inputMode="decimal" value={it.quantity} onChange={(e) => set(i, { quantity: e.target.value })} />
                </Field>
                <div className="field"><span>Preço vigente</span><strong>{p ? (price ? `${formatMoney(price.price)} / ${unitLabel(unit!, "1")}` : "sem preço") : "—"}</strong>
                  {p && !price && <Link className="small" to="/operation/products">Definir preço desta medida</Link>}
                  {p && price && type === "DELIVERY" && Number(p.delivery_fee ?? 0) > 0 && (
                    <span className="muted small">+ {formatMoney(p.delivery_fee!)} de entrega = {formatMoney((Number(price.price) + Number(p.delivery_fee)).toFixed(2))}</span>)}
                  {p && balances.status === "ready" && <span className="muted small">Disponível: {formatQty(available(p.id)?.available ?? "0", p.base_unit)}</span>}
                </div>
                {mayDiscount ? (
                  <Field id={`np-d${i}`} label="Desconto (R$)" error={fieldError(error, f + ".requested_discount")}>
                    <input id={`np-d${i}`} className="money" inputMode="decimal" value={it.discount} onChange={(e) => set(i, { discount: e.target.value })} />
                  </Field>
                ) : <span />}
                <span />
                {items.length > 1 && (
                  <button type="button" className="btn btn-small btn-ghost line-remove" aria-label={`Remover item ${i + 1}`}
                    onClick={() => setItems(items.filter((_, j) => j !== i))}><Icon name="close" size={14} /></button>
                )}
              </div>
            );
          })}
          {!noProducts && <button type="button" className="btn btn-small" onClick={() => setItems([...items, empty()])}><Icon name="plus" size={14} /> Adicionar item</button>}
        </fieldset>
        <div className="span-2">
          <Field id="np-obs" label="Observação" error={fieldError(error, "notes")}>
            <input id="np-obs" maxLength={1000} value={notes} onChange={(e) => setNotes(e.target.value)} />
          </Field>
        </div>
        <FormError error={error} />
        <div className="actions span-2">
          <Link className="btn btn-ghost" to="/sales/orders">Cancelar</Link>
          <button className="btn btn-primary" disabled={busy || noProducts}>{busy ? "Salvando…" : "Salvar e reservar"}</button>
        </div>
      </form>
    </section>
  );
}
