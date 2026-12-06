package br.com.engenheiro.api.identityaccess.idp;

import br.com.engenheiro.api.identityaccess.domain.AppClients;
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
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * Keycloak via Admin REST com o mesmo client de serviço do provisionamento (ADR-027; papéis manage-users,
 * view-users, query-users, view-identity-providers e view-clients). Segredo só no ambiente; nada daqui vai para o
 * cliente. Sessões = online + offline dos clients da empresa (ADR-042: a entrada fica salva no aparelho).
 */
@Component
public class KeycloakLoginAccounts implements LoginAccounts {
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private final String realmBase;
    private final String clientId;
    private final String clientSecret;
    private final Map<String, String> clientUuids = new java.util.concurrent.ConcurrentHashMap<>();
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
        Map<String, IdpSession> out = new LinkedHashMap<>();
        collect(out, ok(admin("GET", "/users/" + enc(subject) + "/sessions", null)));
        // Aparelhos conectados por offline_access: a sessão online some após 30 min, a offline continua.
        for (String uuid : clientUuids()) {
            HttpResponse<String> r = admin("GET", "/users/" + enc(subject) + "/offline-sessions/" + enc(uuid), null);
            if (r.statusCode() != 404) {
                collect(out, ok(r));
            }
        }
        return new ArrayList<>(out.values());
    }

    private static void collect(Map<String, IdpSession> out, HttpResponse<String> r) {
        for (JsonNode n : JSON.readTree(r.body())) {
            List<String> clients = new ArrayList<>();
            n.path("clients").properties().forEach(e -> clients.add(e.getValue().asString()));
            IdpSession s = new IdpSession(n.path("id").asString(), n.path("ipAddress").asString(""),
                    Instant.ofEpochMilli(n.path("start").asLong()), Instant.ofEpochMilli(n.path("lastAccess").asLong()),
                    clients);
            out.merge(s.id(), s, (a, b) -> {
                List<String> all = new ArrayList<>(a.clients());
                b.clients().stream().filter(c -> !all.contains(c)).forEach(all::add);
                return new IdpSession(a.id(), a.ipAddress().isBlank() ? b.ipAddress() : a.ipAddress(), a.started(),
                        a.lastAccess().isAfter(b.lastAccess()) ? a.lastAccess() : b.lastAccess(), all);
            });
        }
    }

    /** Ids internos dos clients da empresa (o endpoint de sessões offline pede o id, não o clientId). */
    private List<String> clientUuids() {
        List<String> ids = new ArrayList<>();
        for (String c : List.of(AppClients.WEB, AppClients.GESTAO, AppClients.RETIRADA, AppClients.ENTREGAS,
                AppClients.CONTABIL)) {
            String cached = clientUuids.get(c);
            if (cached == null) {
                HttpResponse<String> r = ok(admin("GET", "/clients?clientId=" + enc(c), null));
                JsonNode arr = JSON.readTree(r.body());
                if (arr.isEmpty()) {
                    continue;
                }
                cached = arr.get(0).path("id").asString();
                clientUuids.put(c, cached);
            }
            ids.add(cached);
        }
        return ids;
    }

    @Override
    public void endSession(String sessionId) {
        // A mesma sessão pode ter a parte online e a offline (aparelho que ficou conectado): encerra as duas.
        for (String q : List.of("", "?isOffline=true")) {
            HttpResponse<String> r = admin("DELETE", "/sessions/" + enc(sessionId) + q, null);
            if (r.statusCode() != 404) {
                ok(r);
            }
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
