package br.com.engenheiro.api.ai;

import br.com.engenheiro.api.audit.AuditEntry;
import br.com.engenheiro.api.audit.AuditService;
import br.com.engenheiro.api.identityaccess.application.AuthorizationService;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ApiProblem.FieldError;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.math.BigDecimal;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.time.OffsetDateTime;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * Chave e orçamento da IA cadastrados pelo dono no próprio sistema (ADR-034). Só administrador vê e altera. A chave é
 * testada com o provedor ANTES de salvar (chave recusada não é gravada), cifrada com AES-256-GCM (segredo do servidor,
 * fora do banco) e nunca devolvida — a tela recebe só os 4 últimos caracteres. Sem chave cadastrada vale a
 * configuração do servidor (ambiente); sem nenhuma, a IA externa fica NÃO CONFIGURADA e o assistente interno responde.
 */
@Service
public class AiSettingsService {
    public record SettingsView(String provider, List<String> providers, boolean key_set, String key_hint,
                               String key_source, String budget_usd, String budget_source, boolean can_store,
                               String updated_by_name, OffsetDateTime updated_at) {
    }

    public record SaveCommand(String provider, String api_key, String budget_usd) {
    }

    /** Configuração efetiva da organização (uso interno do AiService; nunca vai para a tela). */
    record Effective(LlmProvider provider, BigDecimal budget) {
    }

    record Row(String provider, byte[] apiKeyEnc, String keyHint, BigDecimal budgetUsd, String updatedByName,
               OffsetDateTime updatedAt) {
    }

    private static final SecureRandom RANDOM = new SecureRandom();
    /** Adaptador por provedor + resumo da chave (não recria cliente HTTP a cada pergunta; chave nova = entrada nova). */
    private final java.util.concurrent.ConcurrentHashMap<String, LlmProvider> cache = new java.util.concurrent.ConcurrentHashMap<>();
    private final JdbcClient jdbc;
    private final AuthorizationService authz;
    private final AuditService audit;
    private final ObjectProvider<LlmProvider> providers;
    private final byte[] aesKey; // null = cadastro pelo sistema indisponível
    private final String envProvider;

    public AiSettingsService(JdbcClient jdbc, AuthorizationService authz, AuditService audit,
                             ObjectProvider<LlmProvider> providers,
                             @Value("${engenheiro.ia.segredo-cifra:}") String secret,
                             @Value("${engenheiro.ia.provedor:anthropic}") String envProvider) {
        this.jdbc = jdbc;
        this.authz = authz;
        this.audit = audit;
        this.providers = providers;
        this.envProvider = envProvider;
        this.aesKey = secret == null || secret.length() < 32 ? null : derive(secret);
    }

    private static byte[] derive(String secret) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
            return mac.doFinal("engenheiro/ia/chave-do-provedor/v1".getBytes(StandardCharsets.UTF_8));
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException(e);
        }
    }

    private byte[] encrypt(UUID org, String plain) {
        try {
            byte[] iv = new byte[12];
            RANDOM.nextBytes(iv);
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(aesKey, "AES"), new GCMParameterSpec(128, iv));
            c.updateAAD(org.toString().getBytes(StandardCharsets.UTF_8)); // texto cifrado só vale para esta empresa
            byte[] ct = c.doFinal(plain.getBytes(StandardCharsets.UTF_8));
            return ByteBuffer.allocate(iv.length + ct.length).put(iv).put(ct).array();
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("falha ao cifrar", e);
        }
    }

    private Optional<String> decrypt(UUID org, byte[] blob) {
        if (aesKey == null || blob == null || blob.length < 13) {
            return Optional.empty();
        }
        try {
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.DECRYPT_MODE, new SecretKeySpec(aesKey, "AES"), new GCMParameterSpec(128, blob, 0, 12));
            c.updateAAD(org.toString().getBytes(StandardCharsets.UTF_8));
            return Optional.of(new String(c.doFinal(blob, 12, blob.length - 12), StandardCharsets.UTF_8));
        } catch (GeneralSecurityException e) {
            return Optional.empty(); // segredo do servidor trocado: a chave precisa ser cadastrada de novo
        }
    }

    private Optional<Row> row(UUID org) {
        return jdbc.sql("""
                        SELECT s.provider, s.api_key_enc, s.key_hint, s.budget_usd, u.display_name AS updated_by_name,
                               s.updated_at
                          FROM ai_settings s JOIN app_users u ON u.id = s.updated_by WHERE s.organization_id = :o
                        """).param("o", org).query(Row.class).optional();
    }

    private Optional<LlmProvider> bean(String name) {
        return providers.orderedStream().filter(p -> p.name().equals(name)).findFirst();
    }

    private List<String> selectable() {
        return providers.orderedStream().map(LlmProvider::name).distinct().toList();
    }

    /** Provedor e orçamento efetivos: chave do sistema vence; senão, o ambiente; senão, nenhum. */
    Effective effective(UUID org, BigDecimal envBudget) {
        Optional<Row> r = row(org);
        BigDecimal budget = r.map(Row::budgetUsd).orElse(null);
        if (budget == null) {
            budget = envBudget;
        }
        if (r.isPresent() && r.get().apiKeyEnc() != null) {
            Optional<String> key = decrypt(org, r.get().apiKeyEnc());
            Optional<LlmProvider> b = bean(r.get().provider());
            if (key.isPresent() && b.isPresent()) {
                String id = b.get().name() + ":" + java.util.HexFormat.of().formatHex(derive(key.get()));
                if (cache.size() > 16) {
                    cache.clear();
                }
                return new Effective(cache.computeIfAbsent(id, x -> b.get().withKey(key.get())), budget);
            }
        }
        LlmProvider env = providers.orderedStream().filter(LlmProvider::configured).findFirst().orElse(null);
        return new Effective(env, budget);
    }

    @Transactional(readOnly = true)
    public SettingsView get(Actor actor, BigDecimal envBudget) {
        authz.requireAdmin(actor, "ai.settings");
        Optional<Row> r = row(actor.organizationId());
        boolean keySet = r.isPresent() && r.get().apiKeyEnc() != null;
        boolean envKey = providers.orderedStream().anyMatch(LlmProvider::configured);
        String provider = r.map(Row::provider).orElse(envProvider);
        BigDecimal budget = r.map(Row::budgetUsd).orElse(null);
        return new SettingsView(provider, selectable(), keySet, keySet ? r.get().keyHint() : null,
                keySet ? "SISTEMA" : envKey ? "SERVIDOR" : "NENHUMA",
                (budget == null ? envBudget : budget).setScale(2, java.math.RoundingMode.HALF_UP).toPlainString(),
                budget == null ? "SERVIDOR" : "SISTEMA", aesKey != null,
                r.map(Row::updatedByName).orElse(null), r.map(Row::updatedAt).orElse(null));
    }

    /** Salva provedor/orçamento e, se veio, a chave nova — testada com o provedor antes. */
    @Transactional
    public void save(Actor actor, SaveCommand cmd) {
        authz.requireAdmin(actor, "ai.settings");
        String provider = cmd == null || cmd.provider() == null ? "" : cmd.provider().strip();
        if (!selectable().contains(provider)) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.",
                    List.of(new FieldError("provider", "Escolha um provedor da lista")));
        }
        BigDecimal budget;
        try {
            budget = cmd.budget_usd() == null || cmd.budget_usd().isBlank() ? null
                    : new BigDecimal(cmd.budget_usd().strip().replace(',', '.'));
        } catch (NumberFormatException e) {
            budget = BigDecimal.ONE.negate();
        }
        if (budget != null && (budget.signum() < 0 || budget.compareTo(new BigDecimal("100000")) > 0
                || budget.stripTrailingZeros().scale() > 2)) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.",
                    List.of(new FieldError("budget_usd", "Orçamento mensal em dólares, de 0 a 100000, até 2 casas")));
        }
        String key = cmd.api_key() == null ? null : cmd.api_key().strip();
        if (key != null && key.isEmpty()) {
            key = null;
        }
        Optional<Row> current = row(actor.organizationId());
        boolean providerChanged = current.map(r -> !r.provider().equals(provider)).orElse(true);
        byte[] enc = current.map(Row::apiKeyEnc).orElse(null);
        String hint = current.map(Row::keyHint).orElse(null);
        if (key != null) {
            if (aesKey == null) {
                throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE, "Cadastro de chave pelo sistema indisponível: "
                        + "o servidor não tem segredo de cifra (ENGENHEIRO_IA_SEGREDO ou ENGENHEIRO_LOG_PEPPER).");
            }
            if (key.length() < 20 || key.length() > 300 || !key.matches("[\\x21-\\x7E]+")) {
                throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.",
                        List.of(new FieldError("api_key", "Cole a chave completa, sem espaços")));
            }
            LlmProvider.KeyCheck check = bean(provider).orElseThrow().checkKey(key);
            if (check == LlmProvider.KeyCheck.REJECTED) {
                throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.",
                        List.of(new FieldError("api_key", "O provedor recusou esta chave. Nada foi salvo.")));
            }
            if (check != LlmProvider.KeyCheck.OK) {
                throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE,
                        "Não foi possível falar com o provedor para conferir a chave. Nada foi salvo; tente de novo.");
            }
            enc = encrypt(actor.organizationId(), key);
            hint = key.substring(key.length() - 4);
        } else if (providerChanged && enc != null) {
            // Chave de um provedor não serve para outro: trocar o provedor sem chave nova apaga a antiga.
            enc = null;
            hint = null;
        }
        jdbc.sql("""
                        INSERT INTO ai_settings (organization_id, provider, api_key_enc, key_hint, budget_usd, updated_by)
                        VALUES (:o, :p, :k, :h, :b, :u)
                        ON CONFLICT (organization_id) DO UPDATE SET provider = :p, api_key_enc = :k, key_hint = :h,
                               budget_usd = :b, updated_by = :u, updated_at = now()
                        """).param("o", actor.organizationId()).param("p", provider).param("k", enc).param("h", hint)
                .param("b", budget).param("u", actor.userId()).update();
        Map<String, Object> changes = new HashMap<>();
        changes.put("provider", provider);
        changes.put("key_changed", key != null);
        changes.put("key_hint", hint);
        changes.put("budget_usd", budget == null ? "servidor" : budget.toPlainString());
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER", actor.clientId(),
                "ai.settings.update", "ai_settings", actor.organizationId().toString(), "SUCCESS", null, changes, "api"));
    }

    @Transactional
    public void removeKey(Actor actor) {
        authz.requireAdmin(actor, "ai.settings");
        jdbc.sql("UPDATE ai_settings SET api_key_enc = NULL, key_hint = NULL, updated_by = :u, updated_at = now() "
                + "WHERE organization_id = :o").param("o", actor.organizationId()).param("u", actor.userId()).update();
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER", actor.clientId(),
                "ai.settings.key_removed", "ai_settings", actor.organizationId().toString(), "SUCCESS", null,
                new HashMap<>(), "api"));
    }
}
