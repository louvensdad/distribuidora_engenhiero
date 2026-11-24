package br.com.engenheiro.api.central;

import br.com.engenheiro.api.identityaccess.domain.Actor;
import java.time.OffsetDateTime;
import java.util.Map;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Marca de alteração da empresa (ADR-033): o momento da última mudança confirmada (mutação auditada com sucesso). Não
 * diz O QUE mudou nem ONDE — só que algo mudou —, então não revela registro, valor nem setor. Site e apps consultam a
 * cada poucos segundos com a tela visível e, quando a marca muda, recarregam a própria tela pelos endpoints de sempre,
 * com a mesma autorização. É o "fallback por polling" de `arquitetura/01` enquanto não há canal SSE.
 */
@RestController
public class ChangesController {
    /** Leituras auditadas (download, exportação, consulta à IA, negação) não contam como mudança. */
    private static final String SQL = """
            SELECT max(occurred_at) FROM (
                SELECT occurred_at FROM audit_events
                 WHERE organization_id = :o AND result = 'SUCCESS'
                   AND action NOT LIKE '%.export' AND action NOT LIKE '%.download' AND action NOT LIKE '%.view'
                   AND action NOT LIKE '%.print' AND action NOT IN ('ai.ask', 'access.denied')
                 ORDER BY occurred_at DESC LIMIT 1) t
            """;

    private final JdbcClient jdbc;

    public ChangesController(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    @GetMapping("/api/v1/changes")
    public ResponseEntity<Map<String, String>> changes(Actor actor) {
        OffsetDateTime last = jdbc.sql(SQL).param("o", actor.organizationId()).query(OffsetDateTime.class).optional()
                .orElse(null);
        String mark = last == null ? "0" : Long.toString(last.toInstant().getEpochSecond() * 1_000_000L
                + last.toInstant().getNano() / 1_000L);
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("watermark", mark));
    }
}
