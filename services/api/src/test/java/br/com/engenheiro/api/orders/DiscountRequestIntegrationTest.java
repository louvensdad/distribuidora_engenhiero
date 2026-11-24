package br.com.engenheiro.api.orders;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.support.Api;
import br.com.engenheiro.api.support.Fixtures;
import br.com.engenheiro.api.support.Fixtures.Org;
import br.com.engenheiro.api.support.Fixtures.Person;
import br.com.engenheiro.api.support.IntegrationTest;
import java.math.BigDecimal;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.simple.JdbcClient;
import tools.jackson.databind.JsonNode;

/** ORD-06 (ADR-033): desconto fora da alçada só com solicitação aprovada por outra pessoa com alçada. */
@IntegrationTest
class DiscountRequestIntegrationTest {
    @Autowired
    Environment env;
    @Autowired
    Fixtures fx;
    @Autowired
    JdbcClient jdbc;
    Api api;
    Org org;
    Person patrao;
    Person balcao;
    Person balcao2;
    Person gerente;
    String product;
    String customer;

    @BeforeEach
    void setUp() {
        api = new Api(env.getRequiredProperty("local.server.port", Integer.class));
        org = fx.org();
        patrao = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão");
        balcao = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Balcão");
        balcao2 = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Balcão 2");
        gerente = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Gerente");
        fx.grant(gerente, "orders.pickup", "edit_draft", "BRANCH", new BigDecimal("3.00"));
        fx.grant(gerente, "orders.pickup", "view", "BRANCH", null);
        fx.grant(balcao, "payments", "create", "BRANCH", null);
        fx.grant(balcao, "payments", "view", "BRANCH", null);
        Api.Res p = api.post("/api/v1/products", patrao.token(), Map.of("sku", "CANA", "name", "Cana caiana",
                "base_unit", "DUZIA", "base_unit_confirmed", true), (String) null);
        product = p.json().path("id").asString();
        api.post("/api/v1/products/" + product + "/prices", patrao.token(), Map.of("price", "7.50"), p.header("ETag"));
        String sup = api.post("/api/v1/suppliers", patrao.token(), Map.of("name", "Sítio"), (String) null).json()
                .path("id").asString();
        JsonNode r = api.postWith("/api/v1/inventory/receipts", patrao.token(), Map.of("supplier_id", sup,
                "lines", List.of(Map.of("product_id", product, "quantity_received", "100", "unit_cost", "3.00"))),
                key()).json();
        api.postWith("/api/v1/inventory/receipts/" + r.path("id").asString() + "/confirm", patrao.token(), null, key(1));
        customer = api.post("/api/v1/customers", balcao.token(), Map.of("name", "Ana Santos"), (String) null).json()
                .path("id").asString();
    }

    static Map<String, String> key() {
        return Map.of("Idempotency-Key", "teste-" + UUID.randomUUID());
    }

    static Map<String, String> key(long version) {
        return Map.of("Idempotency-Key", "teste-" + UUID.randomUUID(), "If-Match", "\"" + version + "\"");
    }

    JsonNode order(Person who, String qty) {
        Api.Res r = api.postWith("/api/v1/orders", who.token(), Map.of("type", "PICKUP", "customer_id", customer,
                "items", List.of(Map.of("product_id", product, "quantity", qty))), key());
        assertThat(r.status()).as(r.body()).isEqualTo(201);
        return r.json();
    }

    Api.Res ask(Person who, String orderId, String discount, String reason) {
        return api.postWith("/api/v1/orders/" + orderId + "/discount-requests", who.token(),
                Map.of("lines", List.of(Map.of("line_no", 1, "discount", discount)), "reason", reason), Map.of());
    }

    Api.Res decide(Person who, String reqId, boolean approve, String note) {
        Map<String, Object> body = note == null ? Map.of("approve", approve) : Map.of("approve", approve, "note", note);
        return api.postWith("/api/v1/discount-requests/" + reqId + "/decision", who.token(), body, Map.of());
    }

    JsonNode getOrder(Person who, String id) {
        return api.get("/api/v1/orders/" + id, who.token()).json();
    }

    @Test
    void foraDaAlcadaFicaPendenteEOutraPessoaComAlcadaAprova() {
        JsonNode o = order(balcao, "2"); // 15,00
        String id = o.path("id").asString();
        Api.Res r = ask(balcao, id, "2.50", "Cliente fiel, compra toda semana");
        assertThat(r.status()).as(r.body()).isEqualTo(201);
        String req = r.json().path("id").asString();
        assertThat(r.json().path("state").asString()).isEqualTo("PENDING");
        assertThat(r.json().path("requested_total").asString()).isEqualTo("2.50");
        assertThat(getOrder(balcao, id).path("total").asString()).isEqualTo("15.00"); // nada aplicado ainda

        // Uma aberta por vez; quem pediu não decide.
        assertThat(ask(balcao, id, "3.00", "Outra tentativa").status()).isEqualTo(409);
        assertThat(decide(balcao, req, true, null).status()).isEqualTo(403);
        // Outro balconista (escopo próprio) nem enxerga o pedido.
        assertThat(api.get("/api/v1/orders/" + id + "/discount-requests", balcao2.token()).status()).isEqualTo(404);
        assertThat(decide(balcao2, req, true, null).status()).isEqualTo(404);

        // Gerente (alçada 3,00 na filial) vê na central e aprova.
        JsonNode center = api.get("/api/v1/approvals", gerente.token()).json();
        JsonNode item = center.path("items").valueStream().filter(i -> i.path("kind").asString().equals("DISCOUNT"))
                .findFirst().orElseThrow();
        assertThat(item.path("sector").asString()).isEqualTo("COUNTER");
        assertThat(item.path("path").asString()).isEqualTo("/sales/orders/" + id);
        assertThat(item.path("note").isNull()).isTrue();
        assertThat(api.get("/api/v1/approvals", balcao2.token()).json().path("items").valueStream()
                .noneMatch(i -> i.path("kind").asString().equals("DISCOUNT"))).isTrue();

        long before = getOrder(gerente, id).path("version").asLong();
        Api.Res ok = decide(gerente, req, true, "Pode");
        assertThat(ok.status()).as(ok.body()).isEqualTo(200);
        assertThat(ok.json().path("state").asString()).isEqualTo("APPROVED");
        assertThat(ok.json().path("decided_by_name").asString()).isEqualTo("Gerente");
        JsonNode after = getOrder(balcao, id);
        assertThat(after.path("discount_total").asString()).isEqualTo("2.50");
        assertThat(after.path("total").asString()).isEqualTo("12.50");
        assertThat(after.path("lines").get(0).path("net").asString()).isEqualTo("12.50");
        assertThat(after.path("version").asLong()).isGreaterThan(before);
        assertThat(decide(gerente, req, true, null).status()).isEqualTo(409); // já decidida

        List<String> etapas = api.get("/api/v1/orders/" + id + "/history", balcao.token()).json().path("items")
                .valueStream().map(n -> n.path("action").asString()).toList();
        assertThat(etapas).containsSubsequence("orders.create", "orders.discount.request", "orders.discount.approve",
                "orders.discount.applied");
    }

    @Test
    void acimaDaAlcadaDoAprovadorRecusaSemMotivoNaoPassaEDentroDaPropriaAplicaNaHora() {
        String id = order(balcao, "2").path("id").asString();
        String req = ask(balcao, id, "4.00", "Mercadoria com folha murcha").json().path("id").asString();
        // Gerente com alçada 3,00 vê, mas com aviso, e não consegue aprovar 4,00.
        JsonNode item = api.get("/api/v1/approvals", gerente.token()).json().path("items").valueStream()
                .filter(i -> i.path("kind").asString().equals("DISCOUNT")).findFirst().orElseThrow();
        assertThat(item.path("note").asString()).contains("Acima da sua alçada");
        assertThat(decide(gerente, req, true, null).status()).isEqualTo(403);
        // Recusa exige motivo; recusada não muda o pedido.
        assertThat(decide(gerente, req, false, null).status()).isEqualTo(422);
        Api.Res no = decide(gerente, req, false, "Desconto alto demais");
        assertThat(no.status()).as(no.body()).isEqualTo(200);
        assertThat(no.json().path("state").asString()).isEqualTo("REJECTED");
        assertThat(getOrder(balcao, id).path("total").asString()).isEqualTo("15.00");

        // Gerente pedindo dentro da própria alçada: aplicado na hora, sem fila.
        String id2 = order(gerente, "2").path("id").asString();
        Api.Res own = ask(gerente, id2, "1.00", "Arredondar o troco");
        assertThat(own.status()).as(own.body()).isEqualTo(201);
        assertThat(own.json().path("state").asString()).isEqualTo("APPROVED");
        assertThat(getOrder(gerente, id2).path("total").asString()).isEqualTo("14.00");
    }

    @Test
    void pedidoComPagamentoOuDescontoMenorQueOAtualNaoAceita() {
        String id = order(balcao, "2").path("id").asString();
        assertThat(ask(balcao, id, "0.00", "Nada").status()).isEqualTo(422);
        assertThat(ask(balcao, id, "16.00", "Maior que o item").status()).isEqualTo(422);
        assertThat(ask(balcao, id, "1.00", "").status()).isEqualTo(422);
        String req = ask(balcao, id, "1.00", "Cliente pediu").json().path("id").asString();
        // Pix registrado (pendente) depois do pedido: a aprovação é recusada, nada muda.
        Api.Res pix = api.postWith("/api/v1/orders/" + id + "/payments", balcao.token(),
                Map.of("parts", List.of(Map.of("method", "PIX", "amount", "15.00"))), key());
        assertThat(pix.status()).as(pix.body()).isEqualTo(200);
        Api.Res late = decide(patrao, req, true, null);
        assertThat(late.status()).isEqualTo(409);
        assertThat(late.body()).contains("pagamento");
        assertThat(getOrder(balcao, id).path("total").asString()).isEqualTo("15.00");
        assertThat(ask(balcao, id, "2.00", "De novo").status()).isEqualTo(409);
        // Só quem pediu desiste.
        assertThat(api.postWith("/api/v1/discount-requests/" + req + "/withdrawal", gerente.token(), null, Map.of())
                .status()).isEqualTo(404);
        Api.Res w = api.postWith("/api/v1/discount-requests/" + req + "/withdrawal", balcao.token(), null, Map.of());
        assertThat(w.json().path("state").asString()).isEqualTo("WITHDRAWN");
        assertThat(jdbc.sql("SELECT count(*) FROM discount_requests WHERE order_id = CAST(:o AS uuid)").param("o", id)
                .query(Integer.class).single()).isEqualTo(1);
    }
}
