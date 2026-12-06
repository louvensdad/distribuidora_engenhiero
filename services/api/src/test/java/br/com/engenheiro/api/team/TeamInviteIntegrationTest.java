package br.com.engenheiro.api.team;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.engenheiro.api.identityaccess.domain.AppClients;
import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.support.Api;
import br.com.engenheiro.api.support.Fixtures;
import br.com.engenheiro.api.support.Fixtures.Org;
import br.com.engenheiro.api.support.Fixtures.Person;
import br.com.engenheiro.api.support.IntegrationTest;
import br.com.engenheiro.api.support.TestFirstAccessProvider;
import br.com.engenheiro.api.support.TestJwt;
import br.com.engenheiro.api.support.TestLoginAccounts;
import br.com.engenheiro.api.support.TestMailSender;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.test.util.ReflectionTestUtils;
import tools.jackson.databind.JsonNode;

/** Convites, primeiro acesso e patrões iguais (ADR-039): um teste por critério de aceite do pedido. */
@IntegrationTest
class TeamInviteIntegrationTest {
    @Autowired
    Environment env;
    @Autowired
    Fixtures fx;
    @Autowired
    JdbcClient jdbc;
    @Autowired
    TeamInviteEmailSender emailSender;
    Api api;
    Org org;
    Person patrao;
    Person balcao;

    @BeforeEach
    void setUp() {
        api = new Api(env.getRequiredProperty("local.server.port", Integer.class));
        org = fx.org();
        patrao = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão Um");
        balcao = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Balcão Um");
        TestFirstAccessProvider.reset();
        TestFirstAccessProvider.enabled = true;
        TestLoginAccounts.reset();
        TestLoginAccounts.enabled = true;
    }

    @AfterEach
    void tearDown() {
        TestFirstAccessProvider.reset();
        TestLoginAccounts.reset();
    }

    // ------------------------------------------------------------------ apoio

    private JsonNode invite(Person by, Map<String, Object> body) {
        Api.Res r = api.post("/api/v1/team/invites", by.token(), body, null);
        assertThat(r.status()).as(r.body()).isEqualTo(201);
        return r.json();
    }

    private static String token(JsonNode invite) {
        return invite.path("link").asString().substring(invite.path("link").asString().indexOf('#') + 1);
    }

    private Api.Res pub(String step, Map<String, Object> body) {
        return api.post("/api/v1/public/team-invites/" + step, null, body, null);
    }

    private static String email() {
        return "p" + UUID.randomUUID().toString().substring(0, 8) + "@exemplo.com.br";
    }

    /** Dados + código do e-mail (lido da caixa de teste) + senha. */
    private Api.Res firstAccess(String token, String name, String mail) {
        assertThat(pub("data", Map.of("token", token, "name", name, "email", mail, "privacy_accepted", true)).status())
                .isEqualTo(200);
        String code = TestMailSender.lastCode(mail).orElseThrow();
        assertThat(pub("verify-email", Map.of("token", token, "code", code)).status()).isEqualTo(200);
        return pub("complete", Map.of("token", token, "password", "Senha-Forte-123", "password_confirmation",
                "Senha-Forte-123"));
    }

    private String subjectOf(String mail) {
        return TestFirstAccessProvider.ACCOUNTS.get(mail)[0];
    }

    private String audits(String action) {
        return jdbc.sql("SELECT coalesce(string_agg(changes::text || ' ' || coalesce(reason,''), ' | '), '') FROM audit_events "
                        + "WHERE action = :a AND organization_id = :org").param("a", action).param("org", org.id())
                .query(String.class).single();
    }

    // ------------------------------------------------------------------ critérios

    @Test
    void cadastroSoComNomeNaoLiberaAcessoNemConvite() {
        JsonNode draft = invite(patrao, Map.of("display_name", "Só o Nome"));
        assertThat(draft.path("account_status").asString()).isEqualTo("INCOMPLETE");
        assertThat(draft.path("status_label").asString()).isEqualTo("Cadastro incompleto");
        assertThat(draft.path("invite_status").isNull()).isTrue();
        assertThat(draft.path("link").isNull()).isTrue();
        Api.Res issue = api.post("/api/v1/team/invites/" + draft.path("id").asString() + "/issue", patrao.token(), Map.of(), null);
        assertThat(issue.status()).isEqualTo(422);
        // Completar o pré-cadastro (perfil) e emitir.
        Api.Res edit = api.put("/api/v1/team/invites/" + draft.path("id").asString(), patrao.token(),
                Map.of("display_name", "Só o Nome", "role_template", "BALCAO"), "\"1\"");
        assertThat(edit.status()).as(edit.body()).isEqualTo(200);
        assertThat(edit.json().path("status_label").asString()).isEqualTo("Convite não emitido");
        Api.Res ok = api.post("/api/v1/team/invites/" + draft.path("id").asString() + "/issue", patrao.token(), Map.of(), null);
        assertThat(ok.status()).isEqualTo(200);
        assertThat(ok.json().path("link").asString()).contains("/primeiro-acesso/#");
        assertThat(audits("preregistration.created")).contains("INCOMPLETE");
    }

    @Test
    void conviteValidoExpiradoCanceladoEJaUtilizado() {
        String mail = email();
        JsonNode inv = invite(patrao, Map.of("display_name", "Ana Retirada", "email", mail, "role_template", "BALCAO"));
        String t = token(inv);
        JsonNode landing = pub("inspect", Map.of("token", t)).json();
        assertThat(landing.path("status").asString()).isEqualTo("READY");
        assertThat(landing.path("organization_name").asString()).isEqualTo("Distribuidora de Cana Engenheiro Ltda");
        assertThat(landing.path("prepared_name").asString()).isEqualTo("Ana Retirada");
        // A boas-vindas não expõe e-mail, perfil nem ids.
        assertThat(landing.toString()).doesNotContain(mail).doesNotContain("BALCAO").doesNotContain(inv.path("id").asString());
        // Abrir de novo não consome.
        assertThat(pub("inspect", Map.of("token", t)).json().path("status").asString()).isEqualTo("READY");

        assertThat(firstAccess(t, "Ana Retirada", mail).json().path("status").asString()).isEqualTo("ACTIVE");
        assertThat(pub("inspect", Map.of("token", t)).json().path("status").asString()).isEqualTo("USED");
        assertThat(pub("data", Map.of("token", t, "name", "x", "email", mail, "privacy_accepted", true)).json()
                .path("detail").asString()).contains("já foi utilizado");

        JsonNode exp = invite(patrao, Map.of("display_name", "Vencido", "email", email(), "role_template", "MOTORISTA"));
        jdbc.sql("UPDATE team_invites SET expires_at = now() - interval '1 minute' WHERE id = :id")
                .param("id", UUID.fromString(exp.path("id").asString())).update();
        assertThat(pub("inspect", Map.of("token", token(exp))).json().path("status").asString()).isEqualTo("EXPIRED");

        JsonNode can = invite(patrao, Map.of("display_name", "Cancelado", "email", email(), "role_template", "CONTADOR"));
        assertThat(api.post("/api/v1/team/invites/" + can.path("id").asString() + "/cancel", patrao.token(), Map.of(), null)
                .status()).isEqualTo(204);
        assertThat(pub("inspect", Map.of("token", token(can))).json().path("status").asString()).isEqualTo("CANCELLED");
        List<JsonNode> list = api.get("/api/v1/team/invites", patrao.token()).json().valueStream().toList();
        assertThat(list).extracting(j -> j.path("status_label").asString())
                .contains("Ativo", "Convite expirado", "Convite cancelado");
    }

    @Test
    void linkSoComLetrasEDigitosSobreviveACopiaEAbrirNaoConsome() {
        String mail = email();
        JsonNode inv = invite(patrao, Map.of("display_name", "Link Robusto", "email", mail, "role_template", "BALCAO"));
        String t = token(inv);
        // Causa do "Convite indisponível" em produção (30/11/2026): token base64url com "-"/"_" alterado no caminho.
        assertThat(t).matches("[a-z2-7]{52}");
        // Abrir, atualizar e voltar ao link várias vezes antes de concluir: continua válido e nada muda no banco.
        for (int n = 0; n < 5; n++) {
            assertThat(pub("inspect", Map.of("token", t)).json().path("status").asString()).isEqualTo("READY");
        }
        assertThat(jdbc.sql("SELECT invite_status || '/' || (started_at IS NULL) FROM team_invites WHERE id = :id")
                .param("id", UUID.fromString(inv.path("id").asString())).query(String.class).single())
                .isEqualTo("PENDING/true");
        // O que aplicativos de mensagem costumam colar no link: espaço, ponto final, maiúsculas, %XX, invisíveis.
        for (String variant : List.of(" " + t + " ", t + ".", t + ")", t.toUpperCase(), "%20" + t, t + "\u200b",
                "#" + t)) {
            assertThat(pub("inspect", Map.of("token", variant)).json().path("status").asString()).as(variant)
                    .isEqualTo("READY");
        }
        // Token alterado de verdade continua recusado (validação mantida).
        String altered = (t.charAt(0) == 'a' ? "b" : "a") + t.substring(1);
        assertThat(pub("inspect", Map.of("token", altered)).json().path("status").asString()).isEqualTo("UNAVAILABLE");
        assertThat(pub("inspect", Map.of("token", t.substring(0, 40))).json().path("status").asString())
                .isEqualTo("UNAVAILABLE");
        // Conclui uma vez; depois o link não serve mais.
        assertThat(firstAccess(t, "Link Robusto", mail).json().path("status").asString()).isEqualTo("ACTIVE");
        assertThat(pub("inspect", Map.of("token", t)).json().path("status").asString()).isEqualTo("USED");
        assertThat(pub("complete", Map.of("token", t, "password", "Senha-Forte-123", "password_confirmation",
                "Senha-Forte-123")).status()).isEqualTo(409);
    }

    @Test
    void linkNoFormatoAnteriorContinuaValendo() {
        String mail = email();
        JsonNode inv = invite(patrao, Map.of("display_name", "Link Antigo", "email", mail, "role_template", "BALCAO"));
        String legacy = "Ab-_" + "x".repeat(39);   // 43 caracteres base64url, como os emitidos até 30/11/2026
        jdbc.sql("UPDATE team_invites SET token_hash = sha256(convert_to(:t, 'UTF8')) WHERE id = :id")
                .param("t", legacy).param("id", UUID.fromString(inv.path("id").asString())).update();
        assertThat(pub("inspect", Map.of("token", legacy)).json().path("status").asString()).isEqualTo("READY");
        assertThat(firstAccess(legacy, "Link Antigo", mail).json().path("status").asString()).isEqualTo("ACTIVE");
    }

    @Test
    void reenvioInvalidaOAnteriorETokenNuncaFicaEmTextoAberto() {
        JsonNode inv = invite(patrao, Map.of("display_name", "Reenvio", "email", email(), "role_template", "BALCAO"));
        String old = token(inv);
        Api.Res again = api.post("/api/v1/team/invites/" + inv.path("id").asString() + "/issue", patrao.token(), Map.of(), null);
        String fresh = token(again.json());
        assertThat(fresh).isNotEqualTo(old);
        // Link antigo: mensagem própria ("substituído"), não "indisponível"; e não serve para continuar.
        assertThat(pub("inspect", Map.of("token", old)).json().path("status").asString()).isEqualTo("REPLACED");
        assertThat(pub("data", Map.of("token", old, "name", "x", "email", email(), "privacy_accepted", true)).json()
                .path("detail").asString()).contains("substituído");
        assertThat(pub("inspect", Map.of("token", fresh)).json().path("status").asString()).isEqualTo("READY");
        String everything = jdbc.sql("SELECT coalesce(string_agg(changes::text, ' '), '') FROM audit_events WHERE organization_id = :o")
                .param("o", org.id()).query(String.class).single()
                + jdbc.sql("SELECT coalesce(string_agg(details::text, ' '), '') FROM team_invite_events WHERE organization_id = :o")
                .param("o", org.id()).query(String.class).single();
        assertThat(everything).doesNotContain(old).doesNotContain(fresh);
        assertThat(jdbc.sql("SELECT count(*) FROM team_invites WHERE encode(token_hash, 'escape') LIKE :t")
                .param("t", "%" + fresh + "%").query(Integer.class).single()).isZero();
        assertThat(audits("invite.replaced")).isNotBlank();
    }

    @Test
    void destinatarioIncorretoNaoAceitaConviteDirecionado() {
        JsonNode inv = invite(patrao, Map.of("display_name", "Direcionado", "email", "certo@exemplo.com.br",
                "role_template", "BALCAO"));
        Api.Res r = pub("data", Map.of("token", token(inv), "name", "Direcionado", "email", "outro@exemplo.com.br",
                "privacy_accepted", true));
        assertThat(r.status()).isEqualTo(403);
        assertThat(TestMailSender.lastCode("outro@exemplo.com.br")).isEmpty();
    }

    @Test
    void semServicoDeEmailConcluiSemCodigoMasSoComAprovacao() {
        // Produção sem SMTP (ADR-041): o convite não pode travar no código; o patrão aprova antes do primeiro uso.
        String host = (String) ReflectionTestUtils.getField(emailSender, "host");
        ReflectionTestUtils.setField(emailSender, "host", "");
        try {
            String mail = email();
            JsonNode inv = invite(patrao, Map.of("display_name", "Sem SMTP", "email", mail, "role_template", "BALCAO"));
            assertThat(inv.path("approval_required").asBoolean()).isFalse();
            String t = token(inv);
            Api.Res data = pub("data", Map.of("token", t, "name", "Sem SMTP", "email", mail, "privacy_accepted", true));
            assertThat(data.status()).as(data.body()).isEqualTo(200);
            assertThat(data.json().path("step").asString()).isEqualTo("PASSWORD");
            assertThat(data.json().path("email_service").asBoolean()).isFalse();
            assertThat(TestMailSender.lastCode(mail)).isEmpty();
            assertThat(pub("summary", Map.of("token", t)).json().path("approval_required").asBoolean()).isTrue();
            Api.Res done = pub("complete", Map.of("token", t, "password", "Senha-Forte-123", "password_confirmation",
                    "Senha-Forte-123"));
            assertThat(done.status()).as(done.body()).isEqualTo(200);
            assertThat(done.json().path("status").asString()).isEqualTo("AWAITING_APPROVAL");
            assertThat(TestFirstAccessProvider.UNVERIFIED).contains(mail);
            String sub = subjectOf(mail);
            assertThat(api.get("/api/v1/me/capabilities", TestJwt.token(sub, AppClients.RETIRADA)).status()).isEqualTo(403);
            // "Reativar" na lista de pessoas não pode pular a aprovação.
            String userId = jdbc.sql("SELECT app_user_id::text FROM team_invites WHERE id = :id")
                    .param("id", UUID.fromString(inv.path("id").asString())).query(String.class).single();
            Long version = jdbc.sql("SELECT version FROM memberships WHERE user_id = :u")
                    .param("u", UUID.fromString(userId)).query(Long.class).single();
            Api.Res bypass = api.post("/api/v1/users/" + userId + "/status", patrao.token(),
                    Map.of("status", "ACTIVE", "reason", "liberar"), "\"" + version + "\"");
            assertThat(bypass.status()).as(bypass.body()).isEqualTo(409);
            assertThat(bypass.body()).contains("aguarda aprovação");
            JsonNode detail = api.get("/api/v1/team/invites/" + inv.path("id").asString(), patrao.token()).json();
            Api.Res ok = api.post("/api/v1/team/invites/" + inv.path("id").asString() + "/approve", patrao.token(),
                    Map.of("access_version", detail.path("invite").path("access_version").asInt()), null);
            assertThat(ok.status()).as(ok.body()).isEqualTo(200);
            assertThat(api.get("/api/v1/me/capabilities", TestJwt.token(sub, AppClients.RETIRADA)).status()).isEqualTo(200);
        } finally {
            ReflectionTestUtils.setField(emailSender, "host", host);
        }
    }

    @Test
    void semDestinatarioDependeDeAprovacaoENaoAcessaDadosAntes() {
        JsonNode inv = invite(patrao, Map.of("display_name", "Sem Destinatário", "role_template", "BALCAO"));
        assertThat(inv.path("approval_required").asBoolean()).isTrue();
        String mail = email();
        Api.Res done = firstAccess(token(inv), "Sem Destinatário", mail);
        assertThat(done.json().path("status").asString()).isEqualTo("AWAITING_APPROVAL");
        String sub = subjectOf(mail);
        // Aguardando aprovação: nenhuma API de dados.
        assertThat(api.get("/api/v1/me/capabilities", TestJwt.token(sub, AppClients.RETIRADA)).status()).isEqualTo(403);
        assertThat(api.get("/api/v1/customers", TestJwt.token(sub, AppClients.RETIRADA)).status()).isEqualTo(403);
        JsonNode detail = api.get("/api/v1/team/invites/" + inv.path("id").asString(), patrao.token()).json();
        assertThat(detail.path("invite").path("status_label").asString()).isEqualTo("Aguardando aprovação");
        Api.Res ok = api.post("/api/v1/team/invites/" + inv.path("id").asString() + "/approve", patrao.token(),
                Map.of("access_version", detail.path("invite").path("access_version").asInt()), null);
        assertThat(ok.status()).as(ok.body()).isEqualTo(200);
        assertThat(api.get("/api/v1/me/capabilities", TestJwt.token(sub, AppClients.RETIRADA)).status()).isEqualTo(200);
        assertThat(audits("first_access.approved")).isNotBlank();
    }

    @Test
    void ativacaoSimultaneaNaoCriaDuasContas() throws Exception {
        String mail = email();
        JsonNode inv = invite(patrao, Map.of("display_name", "Corrida", "email", mail, "role_template", "BALCAO"));
        String t = token(inv);
        pub("data", Map.of("token", t, "name", "Corrida", "email", mail, "privacy_accepted", true));
        pub("verify-email", Map.of("token", t, "code", TestMailSender.lastCode(mail).orElseThrow()));
        var pool = Executors.newFixedThreadPool(4);
        CountDownLatch go = new CountDownLatch(1);
        List<Future<Integer>> all = new ArrayList<>();
        for (int i = 0; i < 4; i++) {
            Callable<Integer> c = () -> {
                go.await();
                return pub("complete", Map.of("token", t, "password", "Senha-Forte-123",
                        "password_confirmation", "Senha-Forte-123")).status();
            };
            all.add(pool.submit(c));
        }
        go.countDown();
        List<Integer> statuses = new ArrayList<>();
        for (Future<Integer> f : all) {
            statuses.add(f.get());
        }
        pool.shutdown();
        assertThat(statuses).containsOnlyOnce(200);
        assertThat(TestFirstAccessProvider.CREATED.get()).isEqualTo(1);
        assertThat(jdbc.sql("SELECT count(*) FROM app_users WHERE external_subject = :s").param("s", subjectOf(mail))
                .query(Integer.class).single()).isEqualTo(1);
        assertThat(jdbc.sql("SELECT count(*) FROM memberships m JOIN app_users u ON u.id = m.user_id WHERE u.external_subject = :s")
                .param("s", subjectOf(mail)).query(Integer.class).single()).isEqualTo(1);
    }

    @Test
    void convidadoNaoAlteraPerfilPermissoesNemEmpresaPelaApi() {
        String mail = email();
        JsonNode inv = invite(patrao, Map.of("display_name", "Tentativa", "email", mail, "role_template", "MOTORISTA"));
        String t = token(inv);
        pub("data", Map.of("token", t, "name", "Tentativa", "email", mail, "privacy_accepted", true));
        pub("verify-email", Map.of("token", t, "code", TestMailSender.lastCode(mail).orElseThrow()));
        Map<String, Object> forged = new HashMap<>(Map.of("token", t, "password", "Senha-Forte-123",
                "password_confirmation", "Senha-Forte-123"));
        forged.put("role_template", "ADMIN");
        forged.put("organization_id", UUID.randomUUID().toString());
        forged.put("clients", List.of(AppClients.WEB));
        assertThat(pub("complete", forged).json().path("status").asString()).isEqualTo("ACTIVE");
        var m = jdbc.sql("SELECT m.role_template, m.is_admin, m.organization_id FROM memberships m JOIN app_users u ON u.id = m.user_id WHERE u.external_subject = :s")
                .param("s", subjectOf(mail)).query((rs, n) -> new Object[] {rs.getString(1), rs.getBoolean(2),
                        rs.getObject(3, UUID.class)}).single();
        assertThat(m[0]).isEqualTo("MOTORISTA");
        assertThat(m[1]).isEqualTo(false);
        assertThat(m[2]).isEqualTo(org.id());
        String sub = subjectOf(mail);
        assertThat(api.get("/api/v1/team/invites", TestJwt.token(sub, AppClients.ENTREGAS)).status()).isEqualTo(403);
        assertThat(api.post("/api/v1/team/invites/" + inv.path("id").asString() + "/approve",
                TestJwt.token(sub, AppClients.ENTREGAS), Map.of("access_version", 1), null).status()).isEqualTo(403);
    }

    @Test
    void contaExistenteNaoEDuplicadaEConcluiAutenticada() {
        String mail = email();
        String sub = TestFirstAccessProvider.existing(mail);
        JsonNode inv = invite(patrao, Map.of("display_name", "Já Tenho Conta", "email", mail, "role_template", "CONTADOR"));
        String t = token(inv);
        assertThat(firstAccess(t, "Já Tenho Conta", mail).json().path("status").asString()).isEqualTo("EXISTING_ACCOUNT");
        assertThat(TestFirstAccessProvider.CREATED.get()).isZero();
        // Outra conta (e-mail diferente) entrando com o link: recusada.
        String intruder = TestFirstAccessProvider.existing(email());
        assertThat(api.post("/api/v1/public/team-invites/complete-existing", TestJwt.token(intruder, AppClients.CONTABIL),
                Map.of("token", t), null).status()).isEqualTo(403);
        Api.Res ok = api.post("/api/v1/public/team-invites/complete-existing", TestJwt.token(sub, AppClients.CONTABIL),
                Map.of("token", t), null);
        assertThat(ok.status()).as(ok.body()).isEqualTo(200);
        assertThat(ok.json().path("status").asString()).isEqualTo("ACTIVE");
        assertThat(jdbc.sql("SELECT count(*) FROM app_users WHERE external_subject = :s").param("s", sub)
                .query(Integer.class).single()).isEqualTo(1);
        assertThat(api.get("/api/v1/me/capabilities", TestJwt.token(sub, AppClients.CONTABIL)).status()).isEqualTo(200);
    }

    @Test
    void codigoErradoTemLimiteDeTentativas() {
        String mail = email();
        String t = token(invite(patrao, Map.of("display_name", "Código", "email", mail, "role_template", "BALCAO")));
        pub("data", Map.of("token", t, "name", "Código", "email", mail, "privacy_accepted", true));
        String right = TestMailSender.lastCode(mail).orElseThrow();
        String wrong = right.equals("000000") ? "111111" : "000000";
        for (int i = 0; i < 5; i++) {
            assertThat(pub("verify-email", Map.of("token", t, "code", wrong)).status()).isEqualTo(422);
        }
        assertThat(pub("verify-email", Map.of("token", t, "code", right)).status()).isEqualTo(429);
        // Sem e-mail verificado, não há conferência nem conclusão.
        assertThat(pub("summary", Map.of("token", t)).status()).isEqualTo(409);
        assertThat(pub("complete", Map.of("token", t, "password", "Senha-Forte-123", "password_confirmation",
                "Senha-Forte-123")).status()).isEqualTo(409);
    }

    @Test
    void novoPatraoPrecisaDeAprovacaoVinculadaAoAcessoConferido() {
        String mail = email();
        JsonNode inv = invite(patrao, Map.of("display_name", "Patrão Dois", "email", mail, "role_template", "ADMIN"));
        assertThat(inv.path("approval_required").asBoolean()).isTrue();
        assertThat(inv.path("clients").toString()).contains(AppClients.WEB).contains(AppClients.GESTAO);
        String t = token(inv);
        pub("data", Map.of("token", t, "name", "Patrão Dois", "email", mail, "privacy_accepted", true));
        pub("verify-email", Map.of("token", t, "code", TestMailSender.lastCode(mail).orElseThrow()));
        JsonNode summary = pub("summary", Map.of("token", t)).json();
        assertThat(summary.path("full_access").asBoolean()).isTrue();
        assertThat(pub("complete", Map.of("token", t, "password", "Senha-Forte-123", "password_confirmation",
                "Senha-Forte-123")).json().path("status").asString()).isEqualTo("AWAITING_APPROVAL");
        String id = inv.path("id").asString();
        int v = api.get("/api/v1/team/invites/" + id, patrao.token()).json().path("invite").path("access_version").asInt();
        // O acesso preparado muda depois da conferência: a aprovação antiga não vale.
        Api.Res edit = api.put("/api/v1/team/invites/" + id, patrao.token(),
                Map.of("display_name", "Patrão Dois", "email", mail, "role_template", "CONTADOR"), "\"" + v + "\"");
        assertThat(edit.status()).as(edit.body()).isEqualTo(200);
        assertThat(api.post("/api/v1/team/invites/" + id + "/approve", patrao.token(), Map.of("access_version", v), null)
                .status()).isEqualTo(412);
        Api.Res back = api.put("/api/v1/team/invites/" + id, patrao.token(),
                Map.of("display_name", "Patrão Dois", "email", mail, "role_template", "ADMIN"), "\"" + (v + 1) + "\"");
        assertThat(back.status()).isEqualTo(200);
        // Entrada antiga (auth_time > 15 min): pede reautenticação para aprovar patrão.
        String stale = TestJwt.builder(patrao.subject(), AppClients.WEB)
                .claim("auth_time", Instant.now().minusSeconds(3600).getEpochSecond()).sign();
        Api.Res needAuth = api.post("/api/v1/team/invites/" + id + "/approve", stale, Map.of("access_version", v + 2), null);
        assertThat(needAuth.status()).isEqualTo(403);
        assertThat(needAuth.body()).contains("reauth");
        Api.Res ok = api.post("/api/v1/team/invites/" + id + "/approve", patrao.token(), Map.of("access_version", v + 2), null);
        assertThat(ok.status()).as(ok.body()).isEqualTo(200);
        // Novo patrão = mesmo acesso completo do primeiro.
        String sub = subjectOf(mail);
        JsonNode a = api.get("/api/v1/me/capabilities", patrao.token()).json();
        JsonNode b = api.get("/api/v1/me/capabilities", TestJwt.token(sub, AppClients.WEB)).json();
        assertThat(b.path("admin").asBoolean()).isTrue();
        assertThat(b.path("capabilities").toString()).isEqualTo(a.path("capabilities").toString());
        assertThat(b.path("fields").toString()).isEqualTo(a.path("fields").toString());
        assertThat(TestFirstAccessProvider.SECOND_FACTOR).contains(mail);
    }

    @Test
    void recusaBloqueiaNoProvedor() {
        String mail = email();
        JsonNode inv = invite(patrao, Map.of("display_name", "Recusado", "role_template", "BALCAO"));
        firstAccess(token(inv), "Recusado", mail);
        String sub = subjectOf(mail);
        Api.Res r = api.post("/api/v1/team/invites/" + inv.path("id").asString() + "/reject", patrao.token(),
                Map.of("reason", "Não reconheço esta pessoa"), null);
        assertThat(r.status()).as(r.body()).isEqualTo(200);
        assertThat(r.json().path("status_label").asString()).isEqualTo("Bloqueado");
        assertThat(TestLoginAccounts.DISABLED).contains(sub);
        assertThat(api.get("/api/v1/me/capabilities", TestJwt.token(sub, AppClients.RETIRADA)).status()).isEqualTo(403);
        assertThat(audits("first_access.rejected")).contains("Não reconheço");
    }

    @Test
    void patroesIguaisSeAdministramMasAEmpresaNuncaFicaSemPatrao() throws Exception {
        Person p2 = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão Dois");
        Person p3 = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão Três");
        String caps1 = api.get("/api/v1/me/capabilities", patrao.token()).json().path("capabilities").toString();
        assertThat(api.get("/api/v1/me/capabilities", p2.token()).json().path("capabilities").toString()).isEqualTo(caps1);
        assertThat(api.get("/api/v1/me/capabilities", p3.token()).json().path("capabilities").toString()).isEqualTo(caps1);
        // O terceiro (cadastrado por último) bloqueia o primeiro: sem "patrão principal".
        long v1 = version(patrao);
        Api.Res b1 = api.post("/api/v1/users/" + patrao.userId() + "/status", p3.token(),
                Map.of("status", "DISABLED", "reason", "Teste"), "\"" + v1 + "\"");
        assertThat(b1.status()).as(b1.body()).isEqualTo(200);
        // Restam dois; cada um tenta bloquear o outro ao mesmo tempo: só um consegue.
        long v2 = version(p2);
        long v3 = version(p3);
        var pool = Executors.newFixedThreadPool(2);
        CountDownLatch go = new CountDownLatch(1);
        Future<Integer> f2 = pool.submit(() -> {
            go.await();
            return api.post("/api/v1/users/" + p3.userId() + "/status", p2.token(),
                    Map.of("status", "DISABLED", "reason", "Corrida"), "\"" + v3 + "\"").status();
        });
        Future<Integer> f3 = pool.submit(() -> {
            go.await();
            return api.post("/api/v1/users/" + p2.userId() + "/status", p3.token(),
                    Map.of("status", "DISABLED", "reason", "Corrida"), "\"" + v2 + "\"").status();
        });
        go.countDown();
        List<Integer> r = List.of(f2.get(), f3.get());
        pool.shutdown();
        assertThat(r).containsOnlyOnce(200);
        Integer active = jdbc.sql("SELECT count(*) FROM memberships WHERE organization_id = :o AND is_admin AND status = 'ACTIVE'")
                .param("o", org.id()).query(Integer.class).single();
        assertThat(active).isEqualTo(1);
        // Mudar o perfil do último patrão também é recusado.
        Person last = r.get(0) == 200 ? p2 : p3;
        Person other = last == p2 ? p3 : p2;
        assertThat(api.get("/api/v1/me/capabilities", other.token()).status()).isIn(401, 403);
    }

    private long version(Person p) {
        return jdbc.sql("SELECT version FROM memberships WHERE id = :m").param("m", p.membershipId()).query(Long.class).single();
    }
}
