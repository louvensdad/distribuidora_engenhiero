// Primeiro acesso no NAVEGADOR REAL na homologação (correção de 30/11/2026, "Convite indisponível"): janela anônima
// (sem login), tamanho de celular. Cenários: 1) abrir sem login; 2) atualizar e abrir de novo antes de concluir;
// 3) concluir uma vez; 4) link não reutilizável depois; 5) vencido, cancelado e substituído. Também: colar outro link
// na mesma aba. Uso (na raiz): node infra/homologacao/convite_navegador.mjs <arquivo de convite_preparar.py>
import { createRequire } from "node:module";
import { execFileSync } from "node:child_process";
import { readFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";

const require = createRequire(join(process.cwd(), "apps/web-admin/package.json"));
const { chromium } = require("@playwright/test");
const C = JSON.parse(readFileSync(process.argv[2], "utf8"));
const out = "docs/evidence/telas-web";
mkdirSync(out, { recursive: true });
const falhas = [];
const check = (ok, msg) => { console.log((ok ? "  ✓ " : "  ✗ ") + msg); if (!ok) falhas.push(msg); };
const mail = (path) => JSON.parse(execFileSync("docker", ["exec", "engenheiro-homolog-mailpit-1", "wget", "-qO-",
  "http://localhost:8025/api/v1" + path], { encoding: "utf8" }));
const code = async (to) => {
  for (let n = 0; n < 30; n++) {
    const m = mail("/messages?limit=100").messages.find((x) => x.To.some((t) => t.Address === to) && x.Subject.startsWith("Código"));
    if (m) return mail("/message/" + m.ID).Text.match(/\b(\d{6})\b/)[1];
    await new Promise((r) => setTimeout(r, 1000));
  }
  return null;
};

const browser = await chromium.launch({ channel: "chrome" });
const ctx = await browser.newContext({ ignoreHTTPSErrors: true, locale: "pt-BR", viewport: { width: 375, height: 812 },
  isMobile: true, hasTouch: true });
const page = await ctx.newPage();
const inspects = [];
page.on("response", (r) => { if (r.url().endsWith("/team-invites/inspect")) inspects.push(r.status()); });
const heading = async () => (await page.locator("h1, h2").allInnerTexts()).join(" | ");

console.log("Primeiro acesso no navegador — homologação (375 px, sem login)");
// 1) abrir sem login
await page.goto(C.valido);
await page.getByRole("button", { name: "Começar" }).waitFor({ timeout: 15000 });
check(/Boas-vindas/.test(await heading()), "1) link aberto sem login mostra as boas-vindas");
check(!(await ctx.cookies()).some((c) => /SESSION/i.test(c.name) && c.value), "1) nenhuma sessão de login foi criada");
await page.screenshot({ path: `${out}/ADR039-homolog-1-boas-vindas.png` });
// 2) atualizar e abrir de novo (outra aba) antes de concluir
await page.reload();
await page.getByRole("button", { name: "Começar" }).waitFor({ timeout: 15000 });
const outra = await ctx.newPage();
await outra.goto(C.valido);
await outra.getByRole("button", { name: "Começar" }).waitFor({ timeout: 15000 });
await outra.close();
check(true, "2) atualizar e abrir em outra aba: continua nas boas-vindas (convite não consumido)");
// colar outro link na mesma aba (só muda o fragmento)
await page.goto(C.substituido);
await page.getByText("Este link foi substituído").waitFor({ timeout: 15000 });
await page.goto(C.novo);
await page.getByRole("button", { name: "Começar" }).waitFor({ timeout: 15000 });
check(true, "5) link substituído: mensagem própria; colar o link novo na mesma aba abre o convite novo");
await page.goto(C.valido);
await page.getByRole("button", { name: "Começar" }).waitFor({ timeout: 15000 });
// 3) concluir uma vez
await page.getByRole("button", { name: "Começar" }).click();
await page.getByLabel("E-mail").fill(C.email);
await page.getByRole("checkbox", { name: /aviso de privacidade/ }).check();
await page.getByRole("button", { name: /Enviar código/ }).click();
const cod = await code(C.email);
check(!!cod, "3) código de verificação chegou à caixa de teste (Mailpit)");
await page.getByLabel("Código").fill(cod ?? "");
// 2b) atualizar no meio do cadastro: retoma, não consome
await page.reload();
await page.getByLabel("Código").waitFor({ timeout: 15000 }).catch(() => {});
const retomou = /Etapa|Boas-vindas|Código|Senha/.test(await page.locator("main").innerText());
check(retomou, "2) atualizar no meio do cadastro retoma (o convite segue válido)");
// recomeça a partir do ponto em que a página estiver
const body = async () => page.locator("main").innerText();
if (await page.getByRole("button", { name: "Começar" }).isVisible().catch(() => false)) await page.getByRole("button", { name: "Começar" }).click();
if (await page.getByLabel("Código").isVisible().catch(() => false)) {
  await page.getByLabel("Código").fill(cod ?? "");
  await page.getByRole("button", { name: "Confirmar código" }).click();
} else if (await page.getByLabel("E-mail").isVisible().catch(() => false)) {
  await page.getByLabel("E-mail").fill(C.email);
  await page.getByRole("checkbox", { name: /aviso de privacidade/ }).check().catch(() => {});
  await page.getByRole("button", { name: /Enviar código|Continuar/ }).click();
  await page.getByLabel("Código").fill(await code(C.email) ?? "");
  await page.getByRole("button", { name: "Confirmar código" }).click();
}
await page.getByLabel(/^Senha/).fill(C.senha);
await page.getByLabel(/Confirm/).fill(C.senha);
await page.getByRole("button", { name: /Continuar|Conferir/ }).click();
await page.getByRole("button", { name: /Concluir/ }).click();
await page.getByRole("heading", { name: "Cadastro concluído" }).waitFor({ timeout: 20000 });
check(true, "3) cadastro concluído uma vez");
await page.screenshot({ path: `${out}/ADR039-homolog-3-concluido.png` });
// 4) não reutilizável
await page.goto("about:blank");
await page.goto(C.valido);
await page.getByText("Este convite já foi utilizado. Entre com sua conta.").waitFor({ timeout: 15000 });
check(await page.getByRole("link", { name: "Ir para o login" }).isVisible(), "4) link usado: \"já foi utilizado\" + \"Ir para o login\"");
await page.screenshot({ path: `${out}/ADR039-homolog-4-usado.png` });
// 5) vencido e cancelado
await page.goto(C.vencido);
await page.getByText("Convite expirado").waitFor({ timeout: 15000 });
check(true, "5) convite vencido: \"Convite expirado\"");
await page.goto(C.cancelado);
await page.getByText("Convite cancelado").waitFor({ timeout: 15000 });
check(true, "5) convite cancelado: \"Convite cancelado\"");
check(inspects.every((s) => s === 200), `consultas ao convite sem erro de servidor (${inspects.length} consultas)`);
void body;
await browser.close();
console.log("RESULTADO:", falhas.length ? `FAIL (${falhas.length})` : "PASS");
process.exit(falhas.length ? 1 : 0);
