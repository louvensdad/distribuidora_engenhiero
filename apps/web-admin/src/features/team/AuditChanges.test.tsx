import { afterEach, describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { AuditChanges, changeRows } from "./AuditChanges";
import { mockFetch } from "../../test/fixtures";

afterEach(() => vi.unstubAllGlobals());

describe("histórico: o que mudou (redesign v2, Fase 9)", () => {
  it("antes → depois, nomes legíveis, dinheiro em R$ e sensível como veio do servidor", () => {
    expect(changeRows({ before: "ACTIVE", after: "DISABLED" })).toEqual([["Antes → depois", "ACTIVE → DISABLED"]]);
    expect(changeRows({ odometer: "135", cash_declared: "75.00", complete: true, bank_data: "•••" })).toEqual([
      ["Odômetro", "135"], ["Dinheiro entregue", "R$ 75,00"], ["Completa", "sim"], ["bank data", "•••"]]);
  });

  it("só busca o detalhe ao abrir e mostra os campos ocultos pela permissão", async () => {
    const calls = mockFetch({ "GET /api/v1/audit-events/e1": { body: { event: {}, changes: { amount: "10.00", bank_data: "•••" },
      masked_fields: ["bank_data"] } } });
    render(<AuditChanges id="e1" />);
    expect(calls.length).toBe(0);
    await userEvent.click(screen.getByText("O que mudou"));
    expect(await screen.findByText("R$ 10,00")).toBeInTheDocument();
    expect(screen.getByText("Ocultos pela sua permissão de campos: bank_data")).toBeInTheDocument();
    expect(calls.map((c) => c.url)).toEqual(["/api/v1/audit-events/e1"]);
  });
});
