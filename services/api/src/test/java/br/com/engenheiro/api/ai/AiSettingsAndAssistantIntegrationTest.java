package br.com.engenheiro.api.ai;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.engenheiro.api.identityaccess.domain.AppClients;
import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.support.Api;
import br.com.engenheiro.api.support.Fixtures;
import br.com.engenheiro.api.support.Fixtures.Org;
import br.com.engenheiro.api.support.Fixtures.Person;
import br.com.engenheiro.api.support.IntegrationTest;
import br.com.engenheiro.api.support.TestLlmProvider;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.simple.JdbcClient;
import tools.jackson.databind.JsonNode;

/** ADR-034: chave da IA cadastrada pelo dono (testada, cifrada, nunca devolvida) e assistente interno sem IA externa. */
@IntegrationTest
class AiSettingsAndAssistantIntegrationTest {
    @Autowired
    Environment env;
    @Autowired
    Fixtures fx;
    @Autowired
    JdbcClient jdbc;
    @Autowired
    AiService ai;
    Api api;
    Org org;
    Person patrao;
    Person balcao;
    String app;

    @BeforeEach
    void setUp() {
        TestLlmProvider.reset(); // provedor do ambiente DESLIGADO: só a chave do sistema pode ligar a IA externa
        ai.limits(BigDecimal.ZERO, new BigDecimal("0.50"), 30);
        api = new Api(env.getRequiredProperty("local.server.port", Integer.class));
        org = fx.org();
        patrao = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão Fictício");
        balcao = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Balcão");
        app = patrao.tokenFor(AppClients.GESTAO);
    }

    @AfterEach
    void tearDown() {
        TestLlmProvider.reset();
    }

    Api.Res save(Person who, String provider, String key, String budget) {
        Map<String, Object> b = new HashMap<>();
        b.put("provider", provider);
        b.put("api_key", key);
        b.put("budget_usd", budget);
        return api.put("/api/v1/ai/settings", who.token(), b, null);
    }

    JsonNode ask(String token, String q, String mode) {
        Map<String, Object> b = new HashMap<>();
        b.put("question", q);
        b.put("mode", mode);
        Api.Res r = api.post("/api/v1/ai/questions", token, b, (String) null);
        assertThat(r.status()).as(r.body()).isEqualTo(201);
        return r.json();
    }

    @Test
    void chaveSoDoDonoTestadaAntesCifradaENuncaDevolvida() {
        assertThat(api.get("/api/v1/ai/settings", balcao.token()).status()).isEqualTo(403);
        assertThat(save(balcao, "teste", TestLlmProvider.VALID_KEY, "5").status()).isEqualTo(403);
        JsonNode s0 = api.get("/api/v1/ai/settings", patrao.token()).json();
        assertThat(s0.path("key_set").asBoolean()).isFalse();
        assertThat(s0.path("key_source").asString()).isEqualTo("NENHUMA");
        assertThat(s0.path("can_store").asBoolean()).isTrue();
        assertThat(api.get("/api/v1/ai/status", app).json().path("answers_with").asString()).isEqualTo("ASSISTENTE_INTERNO");

        // Recusada pelo provedor ou provedor fora do ar: nada é gravado.
        Api.Res bad = save(patrao, "teste", "chave-errada-que-o-provedor-recusa-9999", "5");
        assertThat(bad.status()).isEqualTo(422);
        assertThat(bad.body()).contains("recusou");
        assertThat(save(patrao, "teste", TestLlmProvider.DOWN_KEY, "5").status()).isEqualTo(503);
        assertThat(save(patrao, "inexistente", TestLlmProvider.VALID_KEY, "5").status()).isEqualTo(422);
        assertThat(save(patrao, "teste", TestLlmProvider.VALID_KEY, "-1").status()).isEqualTo(422);
        assertThat(jdbc.sql("SELECT count(*) FROM ai_settings WHERE organization_id = :o").param("o", org.id())
                .query(Integer.class).single()).isZero();

        Api.Res ok = save(patrao, "teste", TestLlmProvider.VALID_KEY, "5.00");
        assertThat(ok.status()).as(ok.body()).isEqualTo(200);
        assertThat(ok.json().path("key_set").asBoolean()).isTrue();
        assertThat(ok.json().path("key_hint").asString()).isEqualTo("ABCD");
        assertThat(ok.json().path("key_source").asString()).isEqualTo("SISTEMA");
        assertThat(ok.json().path("budget_usd").asString()).isEqualTo("5.00");
        assertThat(ok.body()).doesNotContain(TestLlmProvider.VALID_KEY);
        byte[] stored = jdbc.sql("SELECT api_key_enc FROM ai_settings WHERE organization_id = :o").param("o", org.id())
                .query(byte[].class).single();
        assertThat(new String(stored, StandardCharsets.ISO_8859_1)).doesNotContain("chave-de-teste");
        assertThat(jdbc.sql("SELECT count(*) FROM audit_events WHERE organization_id = :o AND action = 'ai.settings.update'"
                        + " AND changes::text LIKE '%chave-de-teste%'").param("o", org.id()).query(Integer.class).single())
                .isZero();

        // Com a chave do sistema, a IA externa responde (o provedor recebe exatamente a chave cadastrada).
        JsonNode st = api.get("/api/v1/ai/status", app).json();
        assertThat(st.path("state").asString()).isEqualTo("CONFIGURED");
        assertThat(st.path("answers_with").asString()).isEqualTo("IA_EXTERNA");
        JsonNode q = ask(app, "Qual foi o lucro?", "auto");
        assertThat(q.path("provider").asString()).isEqualTo("teste");
        assertThat(TestLlmProvider.lastKeyUsed).isEqualTo(TestLlmProvider.VALID_KEY);

        // Só orçamento (sem chave nova) mantém a chave; tirar a chave volta ao assistente interno.
        assertThat(save(patrao, "teste", null, "7").json().path("key_set").asBoolean()).isTrue();
        Api.Res rm = api.post("/api/v1/ai/settings/key-removal", patrao.token(), null, (String) null);
        assertThat(rm.json().path("key_set").asBoolean()).isFalse();
        assertThat(api.get("/api/v1/ai/status", app).json().path("state").asString()).isEqualTo("NOT_CONFIGURED");
    }

    @Test
    void assistenteInternoRespondeComNumerosDoSistemaSemChamarProvedor() {
        JsonNode r = ask(app, "Qual foi o lucro deste mês?", "auto");
        assertThat(r.path("provider").asString()).isEqualTo(InternalAssistant.PROVIDER);
        assertThat(r.path("state").asString()).isEqualTo("ANSWERED");
        assertThat(r.path("cost_usd").asString()).isIn("0", "0.000000", "0.00");
        assertThat(r.path("answer").asString()).contains("Lucro: R$ 0,00").contains("Vendas (receita líquida)");
        assertThat(r.path("tools").get(0).path("name").asString()).isEqualTo("consultar_resumo");
        assertThat(r.path("sources").get(0).path("href").asString()).isEqualTo("/reports");
        assertThat(r.path("limitations").toString()).contains("IA externa não configurada");
        assertThat(TestLlmProvider.LOG).isEmpty();

        assertThat(ask(app, "gastos por categoria em outubro", "auto").path("answer").asString())
                .contains("Nenhuma despesa lançada");
        assertThat(ask(app, "o que está esperando aprovação?", "auto").path("answer").asString())
                .contains("Nada esperando a sua decisão");
        assertThat(ask(app, "como faço para dar desconto num pedido?", "auto").path("answer").asString())
                .contains("Pedir desconto");
        assertThat(ask(app, "quanto tem em estoque hoje?", "auto").path("answer").asString())
                .contains("Nenhuma perda registrada");
        JsonNode nada = ask(app, "xyz qwerty", "auto");
        assertThat(nada.path("answer").asString()).contains("Não entendi").contains("como faço um pedido");

        // Mesma permissão de quem pergunta: sem relatório, não vê o lucro.
        fx.grant(balcao, "ai", "view", "ORGANIZATION", null);
        JsonNode neg = ask(balcao.token(), "qual o lucro do mês?", "auto");
        assertThat(neg.path("answer").asString()).contains("não tem permissão").doesNotContain("Lucro: R$");

        // O modo estrito (sem "mode") continua recusando sem IA externa — nada é simulado.
        Map<String, Object> strict = Map.of("question", "Qual foi o lucro?");
        assertThat(api.post("/api/v1/ai/questions", app, strict, (String) null).status()).isEqualTo(503);
    }

    static Map<String, String> key() {
        return Map.of("Idempotency-Key", "teste-" + java.util.UUID.randomUUID());
    }

    /** ADR-043: novos assuntos com dados reais, nome de produto/cliente na pergunta e conversa continuada. */
    @Test
    void assistenteEntendeClientesPedidosEstoqueEContinuaAConversa() {
        String token = patrao.token();
        Api.Res p = api.post("/api/v1/products", token, Map.of("sku", "CANA", "name", "Cana caiana",
                "base_unit", "DUZIA", "base_unit_confirmed", true), (String) null);
        String product = p.json().path("id").asString();
        assertThat(api.post("/api/v1/products/" + product + "/prices", token, Map.of("price", "7.50"),
                p.header("ETag")).status()).isEqualTo(200);
        String sup = api.post("/api/v1/suppliers", token, Map.of("name", "Sítio"), (String) null).json().path("id").asString();
        JsonNode rc = api.postWith("/api/v1/inventory/receipts", token, Map.of("supplier_id", sup, "lines",
                java.util.List.of(Map.of("product_id", product, "quantity_received", "100", "unit_cost", "3.00"))), key()).json();
        api.postWith("/api/v1/inventory/receipts/" + rc.path("id").asString() + "/confirm", token, null,
                Map.of("Idempotency-Key", "teste-" + java.util.UUID.randomUUID(), "If-Match", "\"1\""));
        String customer = api.post("/api/v1/customers", token, Map.of("name", "Mercado Central"), (String) null).json()
                .path("id").asString();
        // Pedido 1: 10 dúzias a prazo, retirado. Pedido 2: 4 dúzias, ainda sem pagamento.
        String o1 = api.postWith("/api/v1/orders", token, Map.of("type", "PICKUP", "customer_id", customer, "items",
                java.util.List.of(Map.of("product_id", product, "quantity", "10"))), key()).json().path("id").asString();
        Api.Res paid = api.postWith("/api/v1/orders/" + o1 + "/payments", token, Map.of("parts", java.util.List.of(
                Map.of("method", "ON_ACCOUNT", "amount", "75.00", "due_date",
                        java.time.LocalDate.now().plusDays(10).toString()))), key());
        assertThat(paid.status()).as(paid.body()).isEqualTo(200);
        assertThat(api.postWith("/api/v1/orders/" + o1 + "/fulfillments", token, null, key()).status()).isEqualTo(200);
        assertThat(api.postWith("/api/v1/orders", token, Map.of("type", "PICKUP", "customer_id", customer, "items",
                java.util.List.of(Map.of("product_id", product, "quantity", "4"))), key()).status()).isEqualTo(201);

        assertThat(ask(app, "quem está devendo?", "auto").path("answer").asString())
                .contains("Clientes devendo: R$ 75,00").contains("Mercado Central: R$ 75,00");
        assertThat(ask(app, "quanto o mercado central deve?", "auto").path("answer").asString())
                .contains("Mercado Central deve R$ 75,00").contains("nada vencido");
        JsonNode ped = ask(app, "pedidos em aberto", "auto");
        assertThat(ped.path("answer").asString()).contains("1 pedido(s) em aberto").contains("aguardando pagamento")
                .contains("Mercado Central");
        assertThat(ped.path("tools").get(0).path("name").asString()).isEqualTo("pedidos_em_aberto");
        assertThat(ask(app, "quanto tem de cana caiana?", "auto").path("answer").asString())
                .contains("Cana caiana").contains("86 dúzias disponíveis").contains("90 no físico, 4 reservados");
        assertThat(ask(app, "qual o produto mais vendido do mês?", "auto").path("answer").asString())
                .contains("1. Cana caiana — 10 dúzias, R$ 75,00");
        assertThat(ask(app, "quem mais compra?", "auto").path("answer").asString())
                .contains("1. Mercado Central — R$ 75,00");
        JsonNode pan = ask(app, "como está a empresa?", "auto");
        assertThat(pan.path("answer").asString()).contains("Panorama").contains("Vendas: R$ 75,00")
                .contains("1 pedido(s) em aberto, 1 aguardando pagamento");
        assertThat(ask(app, "bom dia, tudo bem?", "auto").path("answer").asString()).containsPattern("^Bom (dia|tarde|noite)|^Boa ")
                .contains("Panorama");
        assertThat(ask(app, "valeu, obrigado", "auto").path("answer").asString()).startsWith("Por nada");

        // Conversa: "e no mês passado?" herda o assunto da pergunta anterior.
        ask(app, "qual o lucro de hoje?", "auto");
        JsonNode cont = ask(app, "e no mês passado?", "auto");
        java.time.LocalDate first = java.time.LocalDate.now(java.time.ZoneId.of("America/Sao_Paulo")).withDayOfMonth(1).minusMonths(1);
        assertThat(cont.path("answer").asString()).contains("Resultado de "
                + first.format(java.time.format.DateTimeFormatter.ofPattern("dd/MM/yyyy")));
        assertThat(cont.path("from").asString()).isEqualTo(first.toString());
        assertThat(cont.path("limitations").toString()).contains("continuação da pergunta anterior");

        // Sem permissão de contas a receber, o balcão não vê quem deve.
        fx.grant(balcao, "ai", "view", "ORGANIZATION", null);
        assertThat(ask(balcao.token(), "quem está devendo?", "auto").path("answer").asString())
                .contains("não tem permissão").doesNotContain("Mercado Central");
    }

    @Test
    void modoInternoMesmoComIaConfiguradaENaoGastaCotaNemOrcamento() {
        save(patrao, "teste", TestLlmProvider.VALID_KEY, "5");
        ai.limits(BigDecimal.ZERO, new BigDecimal("0.50"), 1); // cota diária de 1 pergunta da IA externa
        for (int i = 0; i < 3; i++) {
            assertThat(ask(app, "lucro de hoje", "interno").path("provider").asString()).isEqualTo("interno");
        }
        assertThat(TestLlmProvider.LOG).isEmpty();
        // A cota da IA externa continua inteira (perguntas internas não contam).
        assertThat(ask(app, "lucro de hoje", "auto").path("provider").asString()).isEqualTo("teste");
        assertThat(api.get("/api/v1/ai/status", app).json().path("used_today").asLong()).isEqualTo(1);
        ai.limits(BigDecimal.ZERO, new BigDecimal("0.50"), 30);
    }
}
