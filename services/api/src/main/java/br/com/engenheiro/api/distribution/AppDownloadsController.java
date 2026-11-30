package br.com.engenheiro.api.distribution;

import br.com.engenheiro.api.audit.AuditEntry;
import br.com.engenheiro.api.audit.AuditService;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.identityaccess.domain.AppClients;
import br.com.engenheiro.api.identityaccess.persistence.IdentityRepository;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.FileSystemResource;
import org.springframework.core.io.Resource;
import org.springframework.http.CacheControl;
import org.springframework.http.ContentDisposition;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RestController;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * Área "Aplicativos": patrão vê e baixa os quatro; as demais pessoas com vínculo ativo, SÓ os apps liberados para elas
 * (a mesma regra vale no download). Os arquivos
 * ficam fora da imagem, numa pasta só de leitura publicada pela operação (APKs assinados + manifesto.json gerado por
 * construir_apps.sh); a chave de assinatura nunca passa por aqui. Sem a pasta, fica NÃO CONFIGURADO.
 */
@RestController
public class AppDownloadsController {
    /** client do app → pacote Android e nome mostrado. Ordem da página. */
    private static final Map<String, String[]> APPS = new LinkedHashMap<>();

    static {
        APPS.put(AppClients.GESTAO, new String[] {"br.com.engenheiro.gestao", "Engenheiro Patrão"});
        APPS.put(AppClients.RETIRADA, new String[] {"br.com.engenheiro.retirada", "Engenheiro Retirada"});
        APPS.put(AppClients.ENTREGAS, new String[] {"br.com.engenheiro.entregas", "Engenheiro Entregas"});
        APPS.put(AppClients.CONTABIL, new String[] {"br.com.engenheiro.contabil", "Engenheiro Contábil"});
    }

    private static final Pattern SAFE_FILE = Pattern.compile("[A-Za-z0-9._+-]+\\.apk");
    private static final MediaType APK = MediaType.parseMediaType("application/vnd.android.package-archive");

    public record AppDownload(String client_id, String name, String package_name, String version, Integer build,
                              Long size_bytes, String sha256, String certificate_sha256, Instant published_at,
                              boolean available) {
    }

    public record AppDownloads(String status, List<AppDownload> items) {
    }

    private record Published(String version, int build, Path file, String sha256, String certificate,
                             Instant publishedAt) {
    }

    private static final JsonMapper JSON = JsonMapper.builder().build();

    private final IdentityRepository identity;
    private final AuditService audit;
        private final String dir;

    public AppDownloadsController(IdentityRepository identity, AuditService audit,
                                  @Value("${engenheiro.app-downloads.dir:}") String dir) {
        this.identity = identity;
        this.audit = audit;
        this.dir = dir;
    }

    @GetMapping("/api/v1/app-downloads")
    public ResponseEntity<AppDownloads> list(Actor actor) {
        Map<String, Published> published = published();
        Set<String> allowed = allowed(actor);
        List<AppDownload> items = new ArrayList<>();
        APPS.forEach((client, app) -> {
            if (!allowed.contains(client)) {
                return;
            }
            Published p = published.get(app[0]);
            items.add(p == null
                    ? new AppDownload(client, app[1], app[0], null, null, null, null, null, null, false)
                    : new AppDownload(client, app[1], app[0], p.version(), p.build(), size(p.file()), p.sha256(),
                                      p.certificate(), p.publishedAt(), true));
        });
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(new AppDownloads(dir.isBlank() ? "NAO_CONFIGURADO" : "CONFIGURADO", items));
    }

    @GetMapping("/api/v1/app-downloads/{clientId}/apk")
    public ResponseEntity<Resource> apk(Actor actor, @PathVariable String clientId) {
        String[] app = APPS.get(clientId);
        if (app == null) {
            throw ApiException.notFound();
        }
        if (!allowed(actor).contains(clientId)) {
            audit.recordIndependently(entry(actor, "apps.download", clientId, "DENIED", "aplicativo não liberado"));
            throw ApiException.forbidden();
        }
        Published p = published().get(app[0]);
        if (p == null) {
            throw new ApiException(ErrorCode.NOT_FOUND, "Este aplicativo ainda não foi publicado.");
        }
        audit.recordIndependently(entry(actor, "apps.download", clientId, "SUCCESS", null,
                Map.of("version", p.version(), "build", p.build())));
        return ResponseEntity.ok().contentType(APK).cacheControl(CacheControl.noStore())
                .contentLength(size(p.file()))
                .header(HttpHeaders.CONTENT_DISPOSITION,
                        ContentDisposition.attachment().filename(p.file().getFileName().toString()).build().toString())
                .header("X-Content-Type-Options", "nosniff")
                .body(new FileSystemResource(p.file()));
    }

    /** Lê o manifesto a cada chamada (a operação troca os arquivos sem reiniciar a API). */
    private Map<String, Published> published() {
        Map<String, Published> out = new HashMap<>();
        if (dir.isBlank()) {
            return out;
        }
        Path base = Path.of(dir).toAbsolutePath().normalize();
        Path manifest = base.resolve("manifesto.json");
        if (!Files.isRegularFile(manifest)) {
            return out;
        }
        try {
            for (JsonNode n : JSON.readTree(Files.readString(manifest))) {
                String file = n.path("arquivo").asString("");
                if (!SAFE_FILE.matcher(file).matches()) {
                    continue;
                }
                Path f = base.resolve(file).normalize();
                if (f.startsWith(base) && Files.isRegularFile(f)) {
                    out.put(n.path("app").asString(), new Published(n.path("versao").asString(), n.path("build").asInt(),
                            f, n.path("sha256").asString(), n.path("certificado_sha256").asString(),
                            publishedAt(n.path("publicado_em").asString(""), f)));
                }
            }
        } catch (IOException | JacksonException e) {
            return Map.of();
        }
        return out;
    }

    /** Patrão: os quatro (distribui aos aparelhos da equipe). Demais: só os apps do próprio vínculo. */
    private Set<String> allowed(Actor actor) {
        return actor.admin() ? APPS.keySet() : identity.clientsOf(actor.membershipId());
    }

    /** Data gravada por publicar_apps.sh; sem ela, a data do arquivo publicado. */
    private static Instant publishedAt(String iso, Path f) {
        try {
            return iso.isBlank() ? Files.getLastModifiedTime(f).toInstant() : Instant.parse(iso);
        } catch (IOException | java.time.format.DateTimeParseException e) {
            return null;
        }
    }

    private static long size(Path f) {
        try {
            return Files.size(f);
        } catch (IOException e) {
            return 0;
        }
    }

    private static AuditEntry entry(Actor actor, String action, String clientId, String result, String reason) {
        return entry(actor, action, clientId, result, reason, Map.of());
    }

    private static AuditEntry entry(Actor actor, String action, String clientId, String result, String reason,
                                    Map<String, Object> changes) {
        return new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER", actor.clientId(),
                action, "app_download", clientId, result, reason, changes, "api");
    }
}
