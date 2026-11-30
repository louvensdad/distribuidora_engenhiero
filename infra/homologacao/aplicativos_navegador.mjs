// Área "Aplicativos" no navegador real (homologação): patrão (senha + código) vê os quatro cartões em computador,
// tablet e celular; cada QR Code é DECODIFICADO da captura e só contém https://<site>/aplicativos/<app>; aberto em outro
// "aparelho" (contexto novo, sem login) pede login e volta à página daquele app — patrão e balconista.
// Uso (na raiz): QR_DECODER=<pasta com jsqr e pngjs> node infra/homologacao/aplicativos_navegador.mjs
import { createRequire } from "node:module";
import { createHmac } from "node:crypto";
import { readFileSync, writeFileSync, existsSync, mkdirSync, readdirSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const require = createRequire(join(process.cwd(), "apps/web-admin/package.json"));
const { chromium } = require("@playwright/test");
const dec = createRequire(join(process.env.QR_DECODER, "package.json"));
const jsQR = dec("jsqr");
const { PNG } = dec("pngjs");
const D = process.env.ENGENHEIRO_HOMOLOG_DIR ?? join(homedir(), ".config/engenheiro/homologacao");
const env = Object.fromEntries(readFileSync(join(D, ".env"), "utf8").split("\n").filter((l) => l.includes("=") && !l.startsWith("#"))
  .map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)]));
const SITE = `https://gestao.${env.HOMOLOG_DOMINIO}:${env.HOMOLOG_PORTA}`;
const ens = JSON.parse(readFileSync(join(D, "ensaio", readdirSync(join(D, "ensaio")).sort().at(-1)), "utf8"));
const totp = (secret, t = Date.now() / 1000) => {
  const buf = Buffer.alloc(8); buf.writeBigUInt64BE(BigInt(Math.floor(t / 30)));
  const d = createHmac("sha1", Buffer.from(secret)).update(buf).digest(); const o = d[d.length - 1] & 0x0f;
  return String((d.readUInt32BE(o) & 0x7fffffff) % 1_000_000).padStart(6, "0");
};
const lastWindow = join(D, ".totp-ultima-janela");
const waitFreshWindow = async () => {
  const w = Math.floor(Date.now() / 30000);
  if (existsSync(lastWindow) && readFileSync(lastWindow, "utf8").trim() === String(w)) await new Promise((r) => setTimeout(r, 30000 - (Date.now() % 30000) + 1000));
  writeFileSync(lastWindow, String(Math.floor(Date.now() / 30000)));
};
const falhas = [];
const check = (ok, msg) => { console.log((ok ? "  ✓ " : "  ✗ ") + msg); if (!ok) falhas.push(msg); };
const out = "docs/evidence/telas-web";
mkdirSync(out, { recursive: true });

async function entrar(page, usuario, senha, otp) {
  await page.fill("#username", usuario);
  await page.fill("#password", senha);
  await page.click("#kc-login");
  if (otp) {
    await page.waitForSelector("#otp", { timeout: 15000 });
    await waitFreshWindow();
    await page.fill("#otp", totp(readFileSync(join(D, "totp-patrao.txt"), "utf8").trim()));
    await page.click("#kc-login");
  }
  await page.waitForURL(SITE + "/**", { timeout: 20000 });
}

const browser = await chromium.launch({ channel: "chrome" });
console.log("Área Aplicativos no navegador — homologação", SITE);
// Patrão, computador
const ctx = await browser.newContext({ ignoreHTTPSErrors: true, locale: "pt-BR", viewport: { width: 1366, height: 900 } });
const page = await ctx.newPage();
const problemas = [];
page.on("pageerror", (e) => problemas.push(e.message));
page.on("console", (m) => { if (m.type() === "error") problemas.push(m.text()); });
await page.goto(SITE + "/");
await page.getByRole("link", { name: /entrar/i }).first().click();
await entrar(page, "patrao", env.ENGENHEIRO_SENHA_HOMOLOG, true);
await page.getByRole("link", { name: "Aplicativos" }).first().click();
await page.getByRole("heading", { name: "Engenheiro Contador" }).waitFor({ timeout: 15000 });
check(page.url() === SITE + "/aplicativos", "patrão abre \"Aplicativos\" pelo menu principal");
check(await page.locator("li.apps-app").count() === 4, "quatro cartões");
check(await page.getByRole("link", { name: "Baixar para Android" }).count() === 4, "quatro botões \"Baixar para Android\" (todos com APK real)");
const qrs = page.locator(".apps-qr span[role=img]");
await qrs.first().waitFor();
const urls = [];
for (let i = 0; i < await qrs.count(); i++) {
  const png = PNG.sync.read(await qrs.nth(i).screenshot({ scale: "device" }));
  const r = jsQR(new Uint8ClampedArray(png.data), png.width, png.height);
  urls.push(r?.data ?? null);
}
const esperado = ["engenheiro-gestao", "engenheiro-retirada", "engenheiro-entregas", "engenheiro-contabil"].map((c) => `${SITE}/aplicativos/${c}`);
check(JSON.stringify(urls) === JSON.stringify(esperado), `QR Codes decodificados da tela: ${urls.map((u) => u?.replace(SITE, "")).join(", ")}`);
check(urls.every((u) => u && !/[?#]|token|senha|session|convite/i.test(u)), "nenhum QR contém senha, sessão, token ou convite");
for (const [nome, w, h] of [["computador", 1366, 900], ["tablet", 768, 1024], ["celular", 375, 812]]) {
  await page.setViewportSize({ width: w, height: h });
  await page.waitForTimeout(400);
  const larg = await page.evaluate(() => document.documentElement.scrollWidth);
  check(larg <= w, `${nome} (${w} px): sem rolagem lateral (largura ${larg})`);
  await page.screenshot({ path: `${out}/ADR040-aplicativos-${nome}.png`, fullPage: nome !== "computador" });
}
check(problemas.length === 0, `sem erro de página/console${problemas.length ? ": " + problemas.join(" | ") : ""}`);

// QR aberto em "outro aparelho" (sem login): pede login e volta à página do app — patrão e balconista.
for (const [quem, url, user, senha, otp, titulo] of [
  ["patrão", esperado[2], "patrao", env.ENGENHEIRO_SENHA_HOMOLOG, true, "Engenheiro Entregas e Motorista"],
  ["balconista", esperado[1], ens.BALCAO.usuario, ens.BALCAO.senha, false, "Engenheiro Retirada e Fornecedores"]]) {
  const c2 = await browser.newContext({ ignoreHTTPSErrors: true, locale: "pt-BR", viewport: { width: 375, height: 812 }, isMobile: true, hasTouch: true });
  const p2 = await c2.newPage();
  await p2.goto(url);
  await p2.getByRole("link", { name: "Entrar" }).waitFor({ timeout: 15000 });
  const semDados = await p2.getByText("Baixar para Android").count() === 0;
  await p2.getByRole("link", { name: "Entrar" }).click();
  await entrar(p2, user, senha, otp);
  await p2.getByRole("heading", { name: titulo }).waitFor({ timeout: 20000 });
  check(semDados && p2.url() === url && await p2.locator("li.apps-app").count() === 1
        && await p2.getByRole("link", { name: "Baixar para Android" }).count() === 1,
        `QR em outro aparelho (${quem}): sem login só "Entrar"; após entrar voltou a ${url.replace(SITE, "")} com o download`);
  await p2.screenshot({ path: `${out}/ADR040-qr-${quem === "patrão" ? "patrao" : "balconista"}.png`, fullPage: true });
  await c2.close();
}
await browser.close();
console.log("RESULTADO:", falhas.length ? `FAIL (${falhas.length})` : "PASS");
process.exit(falhas.length ? 1 : 0);
