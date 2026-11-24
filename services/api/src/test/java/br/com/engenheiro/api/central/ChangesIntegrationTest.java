package br.com.engenheiro.api.central;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.support.Api;
import br.com.engenheiro.api.support.Fixtures;
import br.com.engenheiro.api.support.Fixtures.Org;
import br.com.engenheiro.api.support.Fixtures.Person;
import br.com.engenheiro.api.support.IntegrationTest;
import java.util.Map;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.env.Environment;

/** ADR-033: marca de alteração muda com mutação confirmada, não com leitura, e não vaza entre empresas. */
@IntegrationTest
class ChangesIntegrationTest {
    @Autowired
    Environment env;
    @Autowired
    Fixtures fx;

    @Test
    void marcaMudaComMutacaoNaoComLeituraEPorEmpresa() {
        Api api = new Api(env.getRequiredProperty("local.server.port", Integer.class));
        Org org = fx.org();
        Org outra = fx.org();
        Person patrao = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão");
        Person balcao = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Balcão");
        Person alheio = fx.person(outra, outra.branch1(), RoleTemplate.ADMIN, "Dono de outra empresa");
        assertThat(api.get("/api/v1/changes", null).status()).isEqualTo(401);

        String m0 = api.get("/api/v1/changes", balcao.token()).json().path("watermark").asString();
        String o0 = api.get("/api/v1/changes", alheio.token()).json().path("watermark").asString();
        Api.Res c = api.post("/api/v1/customers", patrao.token(), Map.of("name", "Ana Santos"), (String) null);
        assertThat(c.status()).isEqualTo(201);
        Api.Res r1 = api.get("/api/v1/changes", balcao.token());
        assertThat(r1.header("Cache-Control")).contains("no-store");
        String m1 = r1.json().path("watermark").asString();
        assertThat(m1).isNotEqualTo(m0); // o balcão fica sabendo que algo mudou, sem saber o quê
        assertThat(r1.body()).doesNotContain("Ana").doesNotContain("customer");

        // Leituras e negações não mexem na marca (senão a tela recarregaria em laço).
        api.get("/api/v1/customers", patrao.token());
        api.get("/api/v1/audit-events", balcao.token()); // negado (403) e auditado
        assertThat(api.get("/api/v1/changes", balcao.token()).json().path("watermark").asString()).isEqualTo(m1);
        // Outra empresa não vê a mudança desta.
        assertThat(api.get("/api/v1/changes", alheio.token()).json().path("watermark").asString()).isEqualTo(o0);
    }
}
