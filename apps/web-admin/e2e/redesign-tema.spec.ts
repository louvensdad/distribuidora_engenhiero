import AxeBuilder from "@axe-core/playwright";
import { expect, test } from "@playwright/test";

// Redesign v2, Fase 1 (ADR-036): tema claro em 320, 390, 768 e 1440 px.
// Confere WCAG 2.1 AA (axe, inclui contraste), ausência de rolagem horizontal e alvos de toque >= 48 px no celular.
// O site é só do patrão: usa a sessão salva pelo projeto "setup" (e2e/.auth/patrao.json).
// Rodar: ENGENHEIRO_SENHA_LOCAL=... npx playwright test --project=redesign
const LARGURAS = [320, 390, 768, 1440];
const ROTAS = ["/overview", "/overview/sectors", "/overview/approvals", "/sales/orders", "/sales/orders/new", "/operation/stock",
  "/finance/expenses", "/finance/closing", "/finance/taxes", "/reports", "/reports/customers", "/team/access", "/intelligence", "/settings"];
const AXE_TAGS = ["wcag2a", "wcag2aa", "wcag21aa"];

test("tela de entrada (sem sessão) no tema claro", async ({ browser }) => {
  const ctx = await browser.newContext({ storageState: { cookies: [], origins: [] } });
  const page = await ctx.newPage();
  for (const w of LARGURAS) {
    await page.setViewportSize({ width: w, height: 900 });
    await page.goto("/");
    await page.getByRole("link", { name: /entrar com usuário e senha/i }).waitFor();
    const axe = await new AxeBuilder({ page }).withTags(AXE_TAGS).analyze();
    expect(axe.violations.map((v) => `${v.id}: ${v.nodes.length}`), `entrada ${w}px`).toEqual([]);
    await page.screenshot({ path: `test-results/redesign-f1/entrada_${w}.png`, fullPage: true });
  }
  await ctx.close();
});

for (const rota of ROTAS) {
  test(`tema claro em ${rota}`, async ({ page }) => {
    for (const w of LARGURAS) {
      await page.setViewportSize({ width: w, height: 900 });
      await page.goto(rota);
      await page.locator("main h1").first().waitFor();
      await page.waitForLoadState("networkidle");
      const nome = `${rota} ${w}px`;
      await expect(page.getByRole("button", { name: "Sair" }), `sessão do patrão: ${nome}`).toBeVisible();
      const { scroll, client } = await page.evaluate(() => ({
        scroll: document.documentElement.scrollWidth, client: document.documentElement.clientWidth }));
      expect(scroll, `rolagem horizontal: ${nome}`).toBeLessThanOrEqual(client);
      const axe = await new AxeBuilder({ page }).withTags(AXE_TAGS).analyze();
      expect(axe.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).slice(0, 3).join(" | ")}`), nome).toEqual([]);
      if (w <= 390) {
        const pequenos = await page.evaluate(() =>
          [...document.querySelectorAll<HTMLElement>("button, .btn, .tab, .subtab, .side-link, input:not([type=checkbox]):not([type=radio]), select")]
            .filter((e) => e.offsetParent !== null && !e.closest(".visually-hidden"))
            .filter((e) => e.getBoundingClientRect().height < 47.5)
            .map((e) => `${e.tagName.toLowerCase()}.${e.className} "${(e.textContent ?? "").trim().slice(0, 30)}" ${Math.round(e.getBoundingClientRect().height)}px`));
        expect(pequenos, `toque < 48 px: ${nome}`).toEqual([]);
      }
      await page.screenshot({ path: `test-results/redesign-f1/${rota.replaceAll("/", "_").slice(1)}_${w}.png`, fullPage: true });
    }
  });
}
