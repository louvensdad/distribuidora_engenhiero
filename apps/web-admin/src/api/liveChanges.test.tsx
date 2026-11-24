import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { useResource } from "./useResource";

afterEach(() => vi.unstubAllGlobals());

function Probe() {
  const [r] = useResource<{ total: string }>("/api/v1/orders/o1", { live: true });
  return <p>{r.status === "ready" ? `Total ${r.data.total}` : r.status}</p>;
}

describe("ADR-033 atualização automática", () => {
  it("quando a marca da empresa muda, a tela recarrega em silêncio; leitura sem mudança não recarrega", async () => {
    let mark = "1";
    let total = "75.00";
    let orderGets = 0;
    vi.stubGlobal("fetch", vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      const body = url === "/api/v1/changes" ? { watermark: mark } : (orderGets++, { total });
      return new Response(JSON.stringify(body), { status: 200, headers: { "Content-Type": "application/json" } });
    }));
    render(<Probe />);
    expect(await screen.findByText("Total 75.00")).toBeInTheDocument();
    await new Promise((r) => setTimeout(r, 3300)); // uma consulta da marca, sem mudança
    expect(orderGets).toBe(1);
    // Outra pessoa altera o pedido: a marca muda e a tela troca o valor sem passar por "carregando".
    total = "70.00";
    mark = "2";
    expect(await screen.findByText("Total 70.00", {}, { timeout: 4000 })).toBeInTheDocument();
    expect(orderGets).toBe(2);
  }, 10000);
});
