package br.com.engenheiro.api.chat;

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
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.env.Environment;
import tools.jackson.databind.JsonNode;

/** ADR-051: chat interno patrão ↔ equipe; pedido pelo chat pede "Recebi"; tudo no histórico do patrão, sem o texto. */
@IntegrationTest
class ChatIntegrationTest {
    @Autowired
    Environment env;
    @Autowired
    Fixtures fx;
    Api api;
    Person patrao;
    Person balcao;
    Person motorista;
    Person contador;
    Person estranho;

    @BeforeEach
    void setUp() {
        api = new Api(env.getRequiredProperty("local.server.port", Integer.class));
        Org org = fx.org();
        patrao = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão Fictício");
        balcao = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Paula do Balcão");
        motorista = fx.person(org, org.branch1(), RoleTemplate.MOTORISTA, "Vagner Motorista");
        contador = fx.person(org, org.branch1(), RoleTemplate.CONTADOR, "Celso Contador");
        Org outra = fx.org();
        estranho = fx.person(outra, outra.branch1(), RoleTemplate.ADMIN, "Patrão de Outra Empresa");
    }

    static List<String> names(JsonNode items) {
        List<String> out = new ArrayList<>();
        items.forEach(i -> out.add(i.path("name").asString()));
        return out;
    }

    @Test
    void patraoConversaComTodosEEquipeSoComPatrao() {
        assertThat(names(api.get("/api/v1/chat/contacts", patrao.token()).json().path("items")))
                .contains("Paula do Balcão", "Vagner Motorista", "Celso Contador").doesNotContain("Patrão de Outra Empresa");
        assertThat(names(api.get("/api/v1/chat/contacts", motorista.token()).json().path("items")))
                .containsExactly("Patrão Fictício");
        // Equipe não conversa entre si nem com outra empresa (404: não revela quem existe).
        assertThat(api.post("/api/v1/chat/messages", motorista.token(), Map.of("to", balcao.userId().toString(),
                "body", "oi"), (String) null).status()).isEqualTo(404);
        assertThat(api.post("/api/v1/chat/messages", patrao.token(), Map.of("to", estranho.userId().toString(),
                "body", "oi"), (String) null).status()).isEqualTo(404);

        // Contador manda para o patrão; patrão vê não lida e, ao abrir, fica lida.
        Api.Res m = api.post("/api/v1/chat/messages", contador.token(), Map.of("to", patrao.userId().toString(),
                "body", "Guia do DAS sai amanhã"), (String) null);
        assertThat(m.status()).as(m.body()).isEqualTo(201);
        assertThat(api.get("/api/v1/chat/summary", patrao.token()).json().path("unread").asLong()).isEqualTo(1);
        JsonNode thread = api.get("/api/v1/chat/messages?with=" + contador.userId(), patrao.token()).json().path("items");
        assertThat(thread.get(0).path("body").asString()).isEqualTo("Guia do DAS sai amanhã");
        assertThat(thread.get(0).path("mine").asBoolean()).isFalse();
        assertThat(api.get("/api/v1/chat/summary", patrao.token()).json().path("unread").asLong()).isZero();
    }

    @Test
    void pedidoPeloChatPedeRecebiEFicaNoHistorico() {
        Api.Res p = api.post("/api/v1/chat/messages", patrao.token(), Map.of("to", motorista.userId().toString(),
                "kind", "ORDER", "body", "Entregar 10 canas de 2 no Pedro, Rua das Flores 10"), (String) null);
        assertThat(p.status()).as(p.body()).isEqualTo(201);
        String id = p.json().path("id").asString();
        assertThat(api.get("/api/v1/chat/summary", motorista.token()).json().path("pending_acks").asLong()).isEqualTo(1);
        // Quem mandou não confirma por quem recebe.
        assertThat(api.post("/api/v1/chat/messages/" + id + "/acknowledgement", patrao.token(), null, (String) null).status())
                .isEqualTo(409);
        Api.Res ack = api.post("/api/v1/chat/messages/" + id + "/acknowledgement", motorista.token(), null, (String) null);
        assertThat(ack.status()).as(ack.body()).isEqualTo(200);
        assertThat(ack.json().path("acknowledged_at").isNull()).isFalse();
        assertThat(api.get("/api/v1/chat/summary", motorista.token()).json().path("pending_acks").asLong()).isZero();
        // Patrão vê a confirmação na conversa e no histórico (sem o texto da mensagem).
        JsonNode t = api.get("/api/v1/chat/messages?with=" + motorista.userId(), patrao.token()).json().path("items");
        assertThat(t.get(0).path("acknowledged_at").isNull()).isFalse();
        String audit = api.get("/api/v1/audit-events?limit=50", patrao.token()).body();
        assertThat(audit).contains("chat.order_sent").contains("chat.order_acknowledged").doesNotContain("Rua das Flores");
    }
}
