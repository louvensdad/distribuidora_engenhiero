package br.com.engenheiro.api.distribution;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.engenheiro.api.identityaccess.domain.AppClients;
import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.support.Api;
import br.com.engenheiro.api.support.Fixtures;
import br.com.engenheiro.api.support.Fixtures.Org;
import br.com.engenheiro.api.support.Fixtures.Person;
import br.com.engenheiro.api.support.IntegrationTest;
import br.com.engenheiro.api.support.TestJwt;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.simple.JdbcClient;

/** Página "Aplicativos": só com login e vínculo ativo; cada pessoa vê e baixa só os apps liberados para ela. */
@IntegrationTest
class AppDownloadsIntegrationTest {
    @Autowired
    Environment env;
    @Autowired
    Fixtures fx;
    @Autowired
    JdbcClient jdbc;
    Api api;
    Org org;

    @BeforeEach
    void setUp() throws Exception {
        api = new Api(env.getRequiredProperty("local.server.port", Integer.class));
        org = fx.org();
        Path dir = Path.of(env.getRequiredProperty("engenheiro.app-downloads.dir"));
        Files.createDirectories(dir);
        String[][] apps = {{"br.com.engenheiro.gestao", "patrao"}, {"br.com.engenheiro.retirada", "retirada"},
                           {"br.com.engenheiro.entregas", "entregas"}};   // Contábil ainda não publicado
        StringBuilder m = new StringBuilder("[");
        for (String[] a : apps) {
            String file = a[0] + "-0.1.0+90-producao.apk";
            Files.writeString(dir.resolve(file), "APK-FALSO-" + a[1]);
            m.append(m.length() > 1 ? "," : "").append("""
                    {"app":"%s","versao":"0.1.0","build":90,"arquivo":"%s","sha256":"abc","certificado_sha256":"c8",
                     "publicado_em":"2026-11-30T17:40:00Z"}"""
                    .formatted(a[0], file));
        }
        // Entrada maliciosa: caminho fora da pasta é ignorado.
        m.append(",{\"app\":\"br.com.engenheiro.contabil\",\"versao\":\"9\",\"build\":1,\"arquivo\":\"../segredo.apk\"}]");
        Files.writeString(dir.resolve("manifesto.json"), m.toString());
    }

    @Test
    void semLoginNaoListaNemBaixa() {
        assertThat(api.get("/api/v1/app-downloads", null).status()).isEqualTo(401);
        assertThat(api.getBytes("/api/v1/app-downloads/engenheiro-retirada/apk", null).status()).isEqualTo(401);
    }

    @Test
    void balconistaPeloSiteVeSoORetiradaEBaixaMasNaoAbreDadosDaEmpresa() {
        Person balcao = fx.person(org, org.branch1(), RoleTemplate.BALCAO, "Balcão Downloads");
        String web = TestJwt.token(balcao.subject(), AppClients.WEB);
        Api.Res r = api.get("/api/v1/app-downloads", web);
        assertThat(r.status()).isEqualTo(200);
        assertThat(r.json().path("status").asString()).isEqualTo("CONFIGURADO");
        List<String> clients = r.json().path("items").valueStream().map(i -> i.path("client_id").asString()).toList();
        assertThat(clients).containsExactly(AppClients.RETIRADA);
        assertThat(r.json().path("items").get(0).path("build").asInt()).isEqualTo(90);
        assertThat(r.json().path("items").get(0).path("available").asBoolean()).isTrue();

        Api.Res apk = api.getBytes("/api/v1/app-downloads/engenheiro-retirada/apk", web);
        assertThat(apk.status()).isEqualTo(200);
        assertThat(apk.body()).isEqualTo("APK-FALSO-retirada");
        assertThat(apk.header("Content-Type")).isEqualTo("application/vnd.android.package-archive");
        assertThat(apk.header("Content-Disposition")).contains("br.com.engenheiro.retirada-0.1.0+90-producao.apk");

        // App não liberado: recusado e auditado. Dados da empresa pelo site: continuam negados.
        assertThat(api.getBytes("/api/v1/app-downloads/engenheiro-gestao/apk", web).status()).isEqualTo(403);
        assertThat(api.get("/api/v1/me/capabilities", web).status()).isEqualTo(403);
        assertThat(api.get("/api/v1/customers", web).status()).isEqualTo(403);
        assertThat(jdbc.sql("SELECT count(*) FROM audit_events WHERE actor_user_id = :u AND action = 'apps.download'")
                .param("u", balcao.userId()).query(Integer.class).single()).isEqualTo(2);
    }

    @Test
    void patraoVeEBaixaOsQuatroEOQueNaoFoiPublicadoFicaEmPreparacao() {
        Person patrao = fx.person(org, org.branch1(), RoleTemplate.ADMIN, "Patrão Downloads");
        Api.Res r = api.get("/api/v1/app-downloads", patrao.token());
        List<String> clients = r.json().path("items").valueStream().map(i -> i.path("client_id").asString()).toList();
        assertThat(clients).containsExactly(AppClients.GESTAO, AppClients.RETIRADA, AppClients.ENTREGAS,
                AppClients.CONTABIL);
        assertThat(r.json().path("items").get(0).path("published_at").asString()).isEqualTo("2026-11-30T17:40:00Z");
        assertThat(r.json().path("items").get(3).path("available").asBoolean()).isFalse();   // caminho inválido ignorado
        for (String[] a : new String[][] {{"engenheiro-gestao", "patrao"}, {"engenheiro-retirada", "retirada"},
                                          {"engenheiro-entregas", "entregas"}}) {
            assertThat(api.getBytes("/api/v1/app-downloads/" + a[0] + "/apk", patrao.token()).body())
                    .isEqualTo("APK-FALSO-" + a[1]);
        }
        assertThat(api.getBytes("/api/v1/app-downloads/engenheiro-contabil/apk", patrao.token()).status())
                .isEqualTo(404);
        assertThat(api.getBytes("/api/v1/app-downloads/nao-existe/apk", patrao.token()).status()).isEqualTo(404);
    }

    @Test
    void contadorPeloSiteVeSoOContabil() {
        Person contador = fx.person(org, org.branch1(), RoleTemplate.CONTADOR, "Contador Downloads");
        String web = TestJwt.token(contador.subject(), AppClients.WEB);
        Api.Res c = api.get("/api/v1/app-downloads", web);
        assertThat(c.json().path("items").size()).isEqualTo(1);
        assertThat(c.json().path("items").get(0).path("client_id").asString()).isEqualTo(AppClients.CONTABIL);
        assertThat(api.getBytes("/api/v1/app-downloads/engenheiro-retirada/apk", web).status()).isEqualTo(403);
    }

    @Test
    void vinculoBloqueadoNaoBaixa() {
        Person motorista = fx.person(org, org.branch1(), RoleTemplate.MOTORISTA, "Motorista Bloqueado");
        jdbc.sql("UPDATE memberships SET status = 'DISABLED' WHERE id = :m").param("m", motorista.membershipId()).update();
        assertThat(api.get("/api/v1/app-downloads", TestJwt.token(motorista.subject(), AppClients.WEB)).status())
                .isEqualTo(403);
    }
}
