package br.com.engenheiro.api.identityaccess.idp;

import br.com.engenheiro.api.shared.security.OidcProperties;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * Keycloak via Admin REST com o mesmo client de serviço do provisionamento (ADR-027; papéis manage-users,
 * view-users, query-users e view-identity-providers). Segredo só no ambiente; nada daqui vai para o cliente.
 */
@Component
public class KeycloakLoginAccounts implements LoginAccounts {
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private final String realmBase;
    private final String clientId;
    private final String clientSecret;
    private final HttpClient http = HttpClient.newBuilder().version(HttpClient.Version.HTTP_1_1)
            .connectTimeout(Duration.ofSeconds(5)).build();

    public KeycloakLoginAccounts(OidcProperties oidc,
                                 @Value("${engenheiro.provisioner.client-id:}") String clientId,
                                 @Value("${engenheiro.provisioner.client-secret:}") String clientSecret,
                                 @Value("${engenheiro.provisioner.internal-url:}") String internalUrl) {
        this.realmBase = internalUrl == null || internalUrl.isBlank() ? oidc.issuer() : internalUrl.replaceAll("/+$", "");
        this.clientId = clientId;
        this.clientSecret = clientSecret;
    }

    @Override
    public boolean configured() {
        return !clientId.isBlank() && !clientSecret.isBlank() && realmBase.contains("/realms/");
    }

    @Override
    public boolean providerEnabled(String alias) {
        HttpResponse<String> r = admin("GET", "/identity-provider/instances/" + enc(alias), null);
        if (r.statusCode() == 404) {
            return false;
        }
        ok(r);
        return JSON.readTree(r.body()).path("enabled").asBoolean(false);
    }

    @Override
    public List<LinkedIdentity> linked(String subject) {
        HttpResponse<String> r = ok(admin("GET", "/users/" + enc(subject) + "/federated-identity", null));
        List<LinkedIdentity> out = new ArrayList<>();
        for (JsonNode n : JSON.readTree(r.body())) {
            out.add(new LinkedIdentity(n.path("identityProvider").asString(), n.path("userId").asString(),
                    n.path("userName").asString("")));
        }
        return out;
    }

    @Override
    public boolean hasPassword(String subject) {
        HttpResponse<String> r = ok(admin("GET", "/users/" + enc(subject) + "/credentials", null));
        for (JsonNode n : JSON.readTree(r.body())) {
            if ("password".equals(n.path("type").asString())) {
                return true;
            }
        }
        return false;
    }

    @Override
    public void unlink(String subject, String provider) {
        HttpResponse<String> r = admin("DELETE", "/users/" + enc(subject) + "/federated-identity/" + enc(provider), null);
        if (r.statusCode() != 404) {
            ok(r);
        }
    }

    @Override
    public List<IdpSession> sessions(String subject) {
        HttpResponse<String> r = ok(admin("GET", "/users/" + enc(subject) + "/sessions", null));
        List<IdpSession> out = new ArrayList<>();
        for (JsonNode n : JSON.readTree(r.body())) {
            List<String> clients = new ArrayList<>();
            n.path("clients").properties().forEach(e -> clients.add(e.getValue().asString()));
            out.add(new IdpSession(n.path("id").asString(), n.path("ipAddress").asString(""),
                    Instant.ofEpochMilli(n.path("start").asLong()), Instant.ofEpochMilli(n.path("lastAccess").asLong()),
                    clients));
        }
        return out;
    }

    @Override
    public void endSession(String sessionId) {
        HttpResponse<String> r = admin("DELETE", "/sessions/" + enc(sessionId), null);
        if (r.statusCode() != 404) {
            ok(r);
        }
    }

    @Override
    public void endAllSessions(String subject) {
        ok(admin("POST", "/users/" + enc(subject) + "/logout", ""));
    }

    @Override
    public void setEnabled(String subject, boolean enabled) {
        HttpResponse<String> r = admin("PUT", "/users/" + enc(subject), JSON.writeValueAsString(Map.of("enabled", enabled)));
        if (r.statusCode() != 404) {
            ok(r);
        }
    }

    private String adminBase() {
        int i = realmBase.indexOf("/realms/");
        return realmBase.substring(0, i) + "/admin" + realmBase.substring(i);
    }

    private String token() {
        String form = "grant_type=client_credentials&client_id=" + enc(clientId) + "&client_secret=" + enc(clientSecret);
        HttpResponse<String> r = send(HttpRequest.newBuilder(URI.create(realmBase + "/protocol/openid-connect/token"))
                .header("Content-Type", "application/x-www-form-urlencoded").POST(HttpRequest.BodyPublishers.ofString(form)));
        if (r.statusCode() != 200) {
            throw new Unavailable("token de serviço recusado (" + r.statusCode() + ")");
        }
        return JSON.readTree(r.body()).path("access_token").asString();
    }

    private HttpResponse<String> admin(String method, String path, String body) {
        if (!configured()) {
            throw new Unavailable("provedor de identidade NÃO CONFIGURADO");
        }
        HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(adminBase() + path))
                .header("Authorization", "Bearer " + token())
                .method(method, body == null ? HttpRequest.BodyPublishers.noBody() : HttpRequest.BodyPublishers.ofString(body));
        if (body != null) {
            b.header("Content-Type", "application/json");
        }
        return send(b);
    }

    private static HttpResponse<String> ok(HttpResponse<String> r) {
        if (r.statusCode() / 100 != 2) {
            throw new Unavailable("provedor respondeu " + r.statusCode());
        }
        return r;
    }

    private HttpResponse<String> send(HttpRequest.Builder b) {
        try {
            return http.send(b.timeout(Duration.ofSeconds(10)).build(), HttpResponse.BodyHandlers.ofString());
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new Unavailable("interrompido");
        } catch (java.io.IOException e) {
            throw new Unavailable("provedor de identidade indisponível (" + e.getClass().getSimpleName() + ")");
        }
    }

    private static String enc(String s) {
        return URLEncoder.encode(s, StandardCharsets.UTF_8).replace("+", "%20");
    }
}
