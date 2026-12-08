package br.com.engenheiro.api.orders;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.support.Api;
import br.com.engenheiro.api.support.Fixtures;
import br.com.engenheiro.api.support.Fixtures.Org;
import br.com.engenheiro.api.support.Fixtures.Person;
import br.com.engenheiro.api.support.IntegrationTest;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.env.Environment;
import tools.jackson.databind.JsonNode;

/**
 * ADR-046: o motorista lança no app Entregas os pedidos de entrega que vai fazer e vê só os dele — nem os do balcão
 * nem os de outro motorista; escolhe o cliente na lista da unidade sem receber o documento pessoal. O patrão vê tudo.
 */
@IntegrationTest
class EntregasMotoristaIntegrationTest {
    @Autowired
    Environment env;
    @Autowired
    Fixtures fx;
    Api api;
    Person patrao;
    Person balcao;
    Person motorista;
    Person outroMotorista;
    String product;
    String customer;

    @BeforeEach
    void setUp() {
        api = new Api(env.getRequiredProperty("local.server.port", Integer.class));
        Org org = fx.org();
        patrao = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão Fictício");
        balcao = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Paula do Balcão");
        motorista = fx.person(org, org.branch1(), RoleTemplate.MOTORISTA, "Vagner Motorista");
        outroMotorista = fx.person(org, org.branch1(), RoleTemplate.MOTORISTA, "Outro Motorista");

        Api.Res p = api.post("/api/v1/products", patrao.token(), Map.of("sku", "CANA-E" + UUID.randomUUID().toString()
                .substring(0, 5), "name", "Cana fictícia", "base_unit", "DUZIA", "base_unit_confirmed", true), (String) null);
        product = p.json().path("id").asString();
        api.post("/api/v1/products/" + product + "/prices", patrao.token(), Map.of("price", "26.00"), p.header("ETag"));
        String supplier = api.post("/api/v1/suppliers", patrao.token(), Map.of("name", "Sítio Fictício"), (String) null)
                .json().path("id").asString();
        JsonNode r = api.postWith("/api/v1/inventory/receipts", patrao.token(), Map.of("supplier_id", supplier,
                "lines", List.of(Map.of("product_id", product, "quantity_received", "100", "unit_cost", "10.00"))), key())
                .json();
        assertThat(api.postWith("/api/v1/inventory/receipts/" + r.path("id").asString() + "/confirm", patrao.token(), null,
                Map.of("Idempotency-Key", "teste-" + UUID.randomUUID(), "If-Match", "\"1\"")).status()).isEqualTo(200);
        customer = api.post("/api/v1/customers", patrao.token(), Map.of("name", "Pedro Fictício", "contact",
                "(11) 90000-2222", "address", "Rua da Entrega, 10", "personal_document", "22222222222"), (String) null)
                .json().path("id").asString();
    }

    static Map<String, String> key() {
        return Map.of("Idempotency-Key", "teste-" + UUID.randomUUID());
    }

    Api.Res delivery(Person who, String qty) {
        return api.postWith("/api/v1/orders", who.token(), Map.of("type", "DELIVERY", "customer_id", customer,
                "delivery", Map.of("address", "Rua da Entrega, 10", "agreed_payment", "PIX"),
                "items", List.of(Map.of("product_id", product, "quantity", qty))), key());
    }

    static List<String> ids(Api.Res r) {
        List<String> out = new ArrayList<>();
        r.json().path("items").forEach(i -> out.add(i.path("id").asString()));
        return out;
    }

    @Test
    void motoristaLancaEntregaEVeSoAsDele() {
        Api.Res meu = delivery(motorista, "3");
        assertThat(meu.status()).as(meu.body()).isEqualTo(201);
        assertThat(meu.json().path("total").asString()).isEqualTo("78.00");     // preço do servidor
        String meuId = meu.json().path("id").asString();
        String doOutro = delivery(outroMotorista, "1").json().path("id").asString();
        String doBalcao = api.postWith("/api/v1/orders", balcao.token(), Map.of("type", "PICKUP", "customer_id", customer,
                "items", List.of(Map.of("product_id", product, "quantity", "2"))), key()).json().path("id").asString();

        assertThat(ids(api.get("/api/v1/orders", motorista.token()))).containsExactly(meuId);
        assertThat(api.get("/api/v1/orders/" + doOutro, motorista.token()).status()).isIn(403, 404);
        assertThat(api.get("/api/v1/orders/" + doBalcao, motorista.token()).status()).isIn(403, 404);
        // O patrão vê tudo: o do motorista, o do outro motorista e o do balcão.
        assertThat(ids(api.get("/api/v1/orders?limit=100", patrao.token()))).contains(meuId, doOutro, doBalcao);
    }

    @Test
    void motoristaEscolheClientePeloComecoDoNomeSemDocumento() {
        api.post("/api/v1/customers", patrao.token(), Map.of("name", "Paulo Fictício"), (String) null);
        api.post("/api/v1/customers", patrao.token(), Map.of("name", "Mercado Pedreira"), (String) null);
        api.post("/api/v1/customers", patrao.token(), Map.of("name", "Supermercado Fictício"), (String) null);

        JsonNode list = api.get("/api/v1/customers?q=p", motorista.token()).json();
        List<String> names = new ArrayList<>();
        list.path("items").forEach(i -> names.add(i.path("name").asString()));
        // "P" no começo do nome ou de uma palavra; "Supermercado" (p no meio) não entra.
        assertThat(names).containsExactly("Mercado Pedreira", "Paulo Fictício", "Pedro Fictício");
        JsonNode pedro = list.path("items").get(2);
        assertThat(pedro.path("address").asString()).isEqualTo("Rua da Entrega, 10");
        assertThat(pedro.path("personal_document").isNull()).isTrue();
    }

    @Test
    void entregaCobraTaxaPorUnidadeERetiradaNao() {
        // ADR-047: R$ 1,00 por unidade entregue, ajustável pelo patrão; o motorista não ajusta.
        String etag = api.get("/api/v1/products/" + product, patrao.token()).header("ETag");
        assertThat(api.post("/api/v1/products/" + product + "/delivery-fee", motorista.token(), Map.of("fee", "5.00"),
                etag).status()).isEqualTo(403);
        Api.Res set = api.post("/api/v1/products/" + product + "/delivery-fee", patrao.token(), Map.of("fee", "1.00"), etag);
        assertThat(set.status()).as(set.body()).isEqualTo(200);
        assertThat(set.json().path("delivery_fee").asString()).isEqualTo("1.00");

        JsonNode entrega = delivery(motorista, "3").json();
        assertThat(entrega.path("total").asString()).isEqualTo("81.00");          // 3 × (26 + 1)
        assertThat(entrega.path("lines").get(0).path("unit_price").asString()).isEqualTo("27.00");
        assertThat(entrega.path("lines").get(0).path("delivery_fee").asString()).isEqualTo("1.00");
        JsonNode retirada = api.postWith("/api/v1/orders", balcao.token(), Map.of("type", "PICKUP", "customer_id", customer,
                "items", List.of(Map.of("product_id", product, "quantity", "3"))), key()).json();
        assertThat(retirada.path("total").asString()).isEqualTo("78.00");         // 3 × 26
        assertThat(retirada.path("lines").get(0).path("delivery_fee").asString()).isEqualTo("0.00");

        // Zero tira a taxa; o pedido já lançado não muda.
        String etag2 = api.get("/api/v1/products/" + product, patrao.token()).header("ETag");
        api.post("/api/v1/products/" + product + "/delivery-fee", patrao.token(), Map.of("fee", "0"), etag2);
        assertThat(delivery(motorista, "1").json().path("total").asString()).isEqualTo("26.00");
        assertThat(api.get("/api/v1/orders/" + entrega.path("id").asString(), patrao.token()).json().path("total")
                .asString()).isEqualTo("81.00");
    }

    @Test
    void balconistaInformaComoClientePagouNaRetirada() {
        // ADR-048: informação para o patrão (não confirma caixa); "PENDING" = paga depois.
        Api.Res pix = api.postWith("/api/v1/orders", balcao.token(), Map.of("type", "PICKUP", "customer_id", customer,
                "agreed_payment", "PIX", "items", List.of(Map.of("product_id", product, "quantity", "1"))), key());
        assertThat(pix.status()).as(pix.body()).isEqualTo(201);
        assertThat(pix.json().path("agreed_payment").asString()).isEqualTo("PIX");
        assertThat(pix.json().path("payment_state").asString()).isNotEqualTo("PAID");   // não vira pago sozinho
        Api.Res pend = api.postWith("/api/v1/orders", balcao.token(), Map.of("type", "PICKUP", "customer_id", customer,
                "agreed_payment", "PENDING", "items", List.of(Map.of("product_id", product, "quantity", "1"))), key());
        assertThat(pend.json().path("agreed_payment").asString()).isEqualTo("PENDING");
        assertThat(api.get("/api/v1/orders/" + pend.json().path("id").asString(), patrao.token()).json()
                .path("agreed_payment").asString()).isEqualTo("PENDING");
        Api.Res ruim = api.postWith("/api/v1/orders", balcao.token(), Map.of("type", "PICKUP", "customer_id", customer,
                "agreed_payment", "CHEQUE", "items", List.of(Map.of("product_id", product, "quantity", "1"))), key());
        assertThat(ruim.status()).isEqualTo(422);
    }

    @Test
    void entregaLancadaEntraNaViagemEMotoristaRecebeEDaBaixa() {
        // ADR-050: patrão libera o carro (viagem atribuída); o que o motorista lançar entra como parada da viagem.
        String vehicle = api.postWith("/api/v1/vehicles", patrao.token(), Map.of("plate", "TST1A" + (10 + new java.util.Random()
                .nextInt(89)), "model", "Fiorino", "capacity_quantity", "300", "capacity_unit", "DUZIA", "odometer_km", "1000"), key())
                .json().path("id").asString();
        String primeiro = delivery(motorista, "2").json().path("id").asString();
        JsonNode t = api.postWith("/api/v1/trips", patrao.token(), Map.of(), key()).json();
        String trip = t.path("id").asString();
        Api.Res a = api.postWith("/api/v1/trips/" + trip + "/assignments", patrao.token(), Map.of("vehicle_id", vehicle,
                "driver_id", motorista.userId().toString(), "order_ids", List.of(primeiro)),
                Map.of("If-Match", "\"" + t.path("version").asLong() + "\""));
        assertThat(a.status()).as(a.body()).isEqualTo(200);
        String segundo = delivery(motorista, "1").json().path("id").asString();   // lançado com o carro já liberado
        JsonNode viagem = api.get("/api/v1/trips/" + trip, motorista.token()).json();
        List<String> paradas = new ArrayList<>();
        viagem.path("stops").forEach(st -> paradas.add(st.path("order").path("id").asString()));
        assertThat(paradas).containsExactly(primeiro, segundo);

        // Sai, recebe em dinheiro no caixa dele e entrega a primeira; a segunda continua pendente.
        assertThat(api.postWith("/api/v1/cash-sessions", motorista.token(), Map.of("opening_float", "0.00"), key()).status())
                .isEqualTo(201);
        Api.Res d = api.postWith("/api/v1/trips/" + trip + "/depart", motorista.token(), Map.of("odometer", "1010"),
                Map.of("If-Match", "\"" + viagem.path("version").asLong() + "\""));
        assertThat(d.status()).as(d.body()).isEqualTo(200);
        String stop = d.json().path("stops").get(0).path("id").asString();
        Api.Res ok = api.postWith("/api/v1/trips/" + trip + "/deliveries", motorista.token(), Map.of("stop_id", stop,
                "recipient_name", "Pedro", "payment", Map.of("parts", List.of(Map.of("method", "CASH", "amount", "52.00",
                        "presented_cash", "60.00")))), key());
        assertThat(ok.status()).as(ok.body()).isEqualTo(200);
        assertThat(api.get("/api/v1/orders/" + primeiro, motorista.token()).json().path("state").asString()).isEqualTo("FULFILLED");
        assertThat(api.get("/api/v1/orders/" + segundo, motorista.token()).json().path("state").asString()).isEqualTo("CONFIRMED");
    }
}
