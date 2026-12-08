import type { ReactNode } from "react";
import { PickerSearch, type Picker } from "../api/usePicker";
import type { Product } from "../api/types";
import { Field } from "./Form";

/**
 * Campo Produto com busca. Com um produto só cadastrado (a distribuidora vende só cana; ADR-045) o campo não aparece:
 * o formulário usa `productIdOf` e o erro do servidor sobre o produto, se houver, continua visível.
 */
export function ProductField({ id, picker, value, onChange, error, option }: {
  id: string; picker: Picker<Product>; value: string; onChange: (id: string) => void; error?: string;
  option?: (p: Product) => ReactNode;
}) {
  if (picker.only) return error ? <p className="field-error span-2" role="alert">{picker.only.name}: {error}</p> : null;
  return (
    <Field id={id} label="Produto *" error={error}>
      <PickerSearch id={`${id}-busca`} label="Buscar produto" picker={picker} />
      <select id={id} value={value} onChange={(e) => onChange(e.target.value)}>
        <option value="">Selecione</option>
        {picker.options(value).map((p) => option ? option(p) : <option key={p.id} value={p.id}>{p.name}</option>)}
      </select>
    </Field>
  );
}

/** O produto escolhido, ou o único cadastrado quando o campo está escondido. */
export const productIdOf = (picker: Picker<Product>, chosen: string) => chosen || picker.only?.id || "";
