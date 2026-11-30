import { ApiError } from "./http";
import { rememberReturn } from "../session/returnPath";

/** A API pede entrada recente (ADR-039) com o campo "reauth" no erro. */
export function needsReauth(e: unknown): boolean {
  return e instanceof ApiError && e.fieldErrors.some((f) => f.field === "reauth");
}

/** Leva ao login (pede usuário, senha e código de novo) e volta para esta mesma tela. */
export function reauthenticate(): void {
  rememberReturn();
  window.location.assign("/oauth2/authorization/engenheiro?reautenticar=1");
}
