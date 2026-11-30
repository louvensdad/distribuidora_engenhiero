import type { ReactNode } from "react";
import { ForbiddenState } from "../components/States";
import { useSession } from "../session/SessionContext";
import { allows } from "./navigation";

/** Evita carregar dados de quem não tem a capacidade. Não é fronteira de segurança: o servidor também nega. */
export function Guard({ anyOf, children }: { anyOf: string[]; children: ReactNode }) {
  const { can } = useSession();
  return allows(anyOf, can) ? <>{children}</> : <ForbiddenState />;
}
