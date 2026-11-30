package br.com.engenheiro.api.identityaccess;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.engenheiro.api.identityaccess.domain.AppClients;
import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.identityaccess.idp.LoginAccounts.LinkedIdentity;
import br.com.engenheiro.api.support.Api;
import br.com.engenheiro.api.support.Fixtures;
import br.com.engenheiro.api.support.Fixtures.Org;
import br.com.engenheiro.api.support.Fixtures.Person;
import br.com.engenheiro.api.support.IntegrationTest;
import br.com.engenheiro.api.support.TestJwt;
import br.com.engenheiro.api.support.TestLoginAccounts;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.simple.JdbcClient;

/**
 * Login social (ADR-037) no lado da API: a conta Google é só outra forma de entrar no MESMO usuário interno (o IdP
 * entrega o sub do usuário interno); a API nunca procura usuário por e-mail; sessões encerradas e bloqueio valem na
 * hora; o histórico guarda o usuário real e a forma de entrada.
 */
@IntegrationTest
class SocialLoginIntegrationTest {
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
    Person contador;

    @BeforeEach
    void setUp() {
        api = new Api(env.getRequiredProperty("local.server.port", Integer.class));
        org = fx.org();
        patrao = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão Teste");
        balcao = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Balcão Teste");
        contador = fx.person(org, org.branch1(), RoleTemplate.CONTADOR, "Contador Teste");
        TestLoginAccounts.reset();
        TestLoginAccounts.enabled = true;
    }

    @AfterEach
    void tearDown() {
        TestLoginAccounts.reset();
    }

    private static String token(Person p, String sid, String idp) {
        TestJwt.Builder b = TestJwt.builder(p.subject(), p.client()).claim("sid", sid);
        if (idp != null) {
            b.claim("idp", idp);
        }
        return b.sign();
    }

    private List<Map<String, Object>> audit(UUID user, String action) {
        return jdbc.sql("SELECT actor_user_id, client_id, changes::text AS changes FROM audit_events "
                        + "WHERE actor_user_id = :u AND action = :a")
                .param("u", user).param("a", action).query().listOfRows();
    }

    @Test
    void entradaPeloGoogleUsaAsMesmasPermissoesDoUsuarioInternoEFicaNoHistorico() {
        String sid = UUID.randomUUID().toString();
        Api.Res viaGoogle = api.get("/api/v1/me/capabilities", token(balcao, sid, "google"));
        Api.Res viaSenha = api.get("/api/v1/me/capabilities", balcao.token());
        assertThat(viaGoogle.status()).isEqualTo(200);
        assertThat(viaGoogle.json().path("user").path("id").asString()).isEqualTo(balcao.userId().toString());
        assertThat(viaGoogle.json().path("admin").asBoolean()).isFalse();
        assertThat(viaGoogle.json().path("capabilities").toString())
                .isEqualTo(viaSenha.json().path("capabilities").toString());
        assertThat(viaGoogle.json().path("branch").toString()).isEqualTo(viaSenha.json().path("branch").toString());
        // Mesmo app só: o Google não libera outro aplicativo.
        assertThat(api.get("/api/v1/me/capabilities",
                TestJwt.builder(balcao.subject(), AppClients.WEB).claim("idp", "google").sign()).status())
                .isEqualTo(403);

        api.get("/api/v1/me/capabilities", token(balcao, sid, "google")); // mesma sessão: um registro só
        List<Map<String, Object>> logins = audit(balcao.userId(), "auth.login");
        assertThat(logins).hasSize(1);
        assertThat(logins.getFirst().get("changes").toString()).contains("GOOGLE");
        assertThat(logins.getFirst().get("client_id")).isEqualTo(AppClients.RETIRADA);

        api.get("/api/v1/me/capabilities", token(balcao, UUID.randomUUID().toString(), null));
        assertThat(audit(balcao.userId(), "auth.login")).extracting(r -> r.get("changes").toString())
                .anyMatch(c -> c.contains("PASSWORD"));
    }

    @Test
    void contaSemUsuarioInternoNaoAcessaDadosMesmoComEmailIgualAoDeOutraPessoa() {
        // O IdP só emite token com o sub do usuário interno vinculado. Um sub desconhecido com o e-mail do patrão
        // (ex.: conta Google criada com o mesmo endereço) não vira o patrão: a API procura só (emissor, sub).
        String sub = UUID.randomUUID().toString();
        String estranho = TestJwt.builder(sub, AppClients.WEB)
                .claim("email", "patrao@exemplo.com.br").claim("email_verified", true).claim("idp", "google")
                .claim("preferred_username", "patrao").sign();
        Api.Res r = api.get("/api/v1/me/capabilities", estranho);
        assertThat(r.status()).isEqualTo(403);
        assertThat(api.get("/api/v1/orders", estranho).status()).isIn(401, 403);
        Integer criados = jdbc.sql("SELECT count(*) FROM app_users WHERE external_subject = :s")
                .param("s", sub).query(Integer.class).single();
        assertThat(criados).isZero();
    }

    @Test
    void minhaContaMostraFormasDeEntradaEDesvinculaSoComSenha() {
        TestLoginAccounts.LINKS.put(contador.subject(), new ArrayList<>(List.of(
                new LinkedIdentity("google", "109876543210", "contador@gmail.com"))));
        Api.Res m = api.get("/api/v1/me/login-methods", contador.token());
        assertThat(m.status()).isEqualTo(200);
        assertThat(m.json().path("password").asBoolean()).isTrue();
        assertThat(m.json().path("social").get(0).path("linked").asBoolean()).isTrue();
        assertThat(m.json().path("social").get(0).path("status").asString()).isEqualTo("CONFIGURADO");

        assertThat(api.post("/api/v1/me/login-methods/google/confirm-link", contador.token(), Map.of(), null)
                .status()).isEqualTo(200);
        assertThat(audit(contador.userId(), "identity.linked").getFirst().get("changes").toString())
                .contains("109876543210");

        // Sem senha, desvincular deixaria a pessoa sem forma de entrar: recusado.
        TestLoginAccounts.WITHOUT_PASSWORD.add(contador.subject());
        Api.Res r = api.post("/api/v1/me/login-methods/google/unlink", contador.token(), Map.of(), null);
        assertThat(r.status()).isEqualTo(409);
        assertThat(TestLoginAccounts.LINKS.get(contador.subject())).hasSize(1);

        TestLoginAccounts.WITHOUT_PASSWORD.clear();
        Api.Res ok = api.post("/api/v1/me/login-methods/google/unlink", contador.token(), Map.of(), null);
        assertThat(ok.status()).isEqualTo(200);
        assertThat(ok.json().path("social").get(0).path("linked").asBoolean()).isFalse();
        assertThat(audit(contador.userId(), "identity.unlinked")).hasSize(1);
        assertThat(api.post("/api/v1/me/login-methods/facebook/unlink", contador.token(), Map.of(), null).status())
                .isEqualTo(404);
    }

    @Test
    void semProvedorConfiguradoMinhaContaDizNaoConfigurado() {
        TestLoginAccounts.enabled = false;
        Api.Res m = api.get("/api/v1/me/login-methods", balcao.token());
        assertThat(m.json().path("status").asString()).isEqualTo("NAO_CONFIGURADO");
        assertThat(api.get("/api/v1/me/sessions", balcao.token()).status()).isEqualTo(503);
    }

    @Test
    void encerrarUmaSessaoDerrubaSoEssaNaHoraENaoMexeNaDeOutraPessoa() {
        String a = UUID.randomUUID().toString();
        String b = UUID.randomUUID().toString();
        TestLoginAccounts.session(balcao.subject(), a, AppClients.RETIRADA);
        TestLoginAccounts.session(balcao.subject(), b, AppClients.RETIRADA);
        String tokA = token(balcao, a, null);
        String tokB = token(balcao, b, "google");
        assertThat(api.get("/api/v1/me/capabilities", tokB).status()).isEqualTo(200);

        Api.Res list = api.get("/api/v1/me/sessions", tokA);
        assertThat(list.status()).isEqualTo(200);
        assertThat(list.json()).hasSize(2);
        assertThat(list.body()).contains("\"current\":true").contains("GOOGLE");

        // Sessão de outra pessoa: não encontrada.
        String alheia = UUID.randomUUID().toString();
        TestLoginAccounts.session(contador.subject(), alheia, AppClients.CONTABIL);
        assertThat(api.post("/api/v1/me/sessions/" + alheia + "/end", tokA, Map.of(), null).status()).isEqualTo(404);

        assertThat(api.post("/api/v1/me/sessions/" + b + "/end", tokA, Map.of(), null).status()).isEqualTo(204);
        Api.Res depois = api.get("/api/v1/me/capabilities", tokB);
        assertThat(depois.status()).isEqualTo(401);
        assertThat(depois.json().path("code").asString()).isEqualTo("UNAUTHENTICATED");
        assertThat(api.get("/api/v1/me/capabilities", tokA).status()).isEqualTo(200);
        assertThat(TestLoginAccounts.SESSIONS.get(balcao.subject())).extracting(s -> s.id()).containsExactly(a);
    }

    @Test
    void bloqueioPeloPatraoDesligaAContaNoProvedorEDerrubaTokensJaEmitidos() {
        String sid = UUID.randomUUID().toString();
        TestLoginAccounts.session(balcao.subject(), sid, AppClients.RETIRADA);
        String googleTok = token(balcao, sid, "google");
        assertThat(api.get("/api/v1/me/capabilities", googleTok).status()).isEqualTo(200);
        long v = jdbc.sql("SELECT version FROM memberships WHERE id = :m").param("m", balcao.membershipId())
                .query(Long.class).single();

        Api.Res b = api.post("/api/v1/users/" + balcao.userId() + "/status", patrao.token(),
                Map.of("status", "DISABLED", "reason", "Teste de bloqueio"), "\"" + v + "\"");
        assertThat(b.status()).isEqualTo(200);
        assertThat(api.get("/api/v1/me/capabilities", googleTok).status()).isIn(401, 403);
        assertThat(api.get("/api/v1/me/capabilities", balcao.token()).status()).isIn(401, 403);
        assertThat(TestLoginAccounts.DISABLED).contains(balcao.subject());
        assertThat(TestLoginAccounts.SESSIONS).doesNotContainKey(balcao.subject());
        assertThat(jdbc.sql("SELECT count(*) FROM audit_events WHERE action = 'idp.account_disabled' "
                + "AND entity_id = :u AND result = 'SUCCESS'").param("u", balcao.userId().toString())
                .query(Integer.class).single()).isEqualTo(1);

        // Reativado: a conta volta no IdP e um login NOVO funciona; o token antigo continua recusado.
        Api.Res on = api.post("/api/v1/users/" + balcao.userId() + "/status", patrao.token(),
                Map.of("status", "ACTIVE", "reason", "Volta"), "\"" + (v + 1) + "\"");
        assertThat(on.status()).isEqualTo(200);
        assertThat(TestLoginAccounts.DISABLED).doesNotContain(balcao.subject());
        assertThat(api.get("/api/v1/me/capabilities", googleTok).status()).isEqualTo(401);
        String novo = TestJwt.builder(balcao.subject(), balcao.client())
                .claim("iat", Date.from(Instant.now().plusSeconds(2))).claim("sid", UUID.randomUUID().toString()).sign();
        assertThat(api.get("/api/v1/me/capabilities", novo).status()).isEqualTo(200);
    }

    @Test
    void opcoesDeLoginSaoPublicasESemDadoDeConta() {
        Api.Res r = api.get("/api/v1/login-options", null);
        assertThat(r.status()).isEqualTo(200);
        assertThat(r.json().path("google").asString()).isIn("CONFIGURADO", "NAO_CONFIGURADO");
        assertThat(r.json().size()).isEqualTo(1);
    }
}
