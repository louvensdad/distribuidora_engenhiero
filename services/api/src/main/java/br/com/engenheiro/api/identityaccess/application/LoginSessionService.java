package br.com.engenheiro.api.identityaccess.application;

import br.com.engenheiro.api.audit.AuditEntry;
import br.com.engenheiro.api.audit.AuditService;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.identityaccess.idp.LoginAccounts;
import br.com.engenheiro.api.identityaccess.idp.LoginAccounts.IdpSession;
import br.com.engenheiro.api.identityaccess.idp.LoginAccounts.LinkedIdentity;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/**
 * Login social sobre o usuário interno existente (ADR-037): forma de entrada de cada sessão, vínculo/desvínculo da
 * conta Google em "Minha conta", sessões e dispositivos, e o efeito do bloqueio no provedor de identidade.
 * O ator é sempre o usuário interno resolvido pelo (emissor, sub) do token; a conta Google nunca vira outro usuário.
 */
@Service
public class LoginSessionService {
    /** Claim que o IdP põe no token quando a sessão começou por um provedor social (nota identity_provider). */
    public static final String IDP_CLAIM = "idp";
    public static final Set<String> SOCIAL_PROVIDERS = Set.of(LoginAccounts.GOOGLE);

    private final JdbcClient jdbc;
    private final AuditService audit;
    private final ObjectProvider<LoginAccounts> providers;
    /** sids já gravados nesta instância (evita um INSERT por requisição). */
    private final Set<String> seen = Collections.synchronizedSet(Collections.newSetFromMap(
            new LinkedHashMap<>(256, 0.75f, true) {
                @Override
                protected boolean removeEldestEntry(Map.Entry<String, Boolean> e) {
                    return size() > 10_000;
                }
            }));

    public LoginSessionService(JdbcClient jdbc, AuditService audit, ObjectProvider<LoginAccounts> providers) {
        this.jdbc = jdbc;
        this.audit = audit;
        this.providers = providers;
    }

    public static String method(Jwt jwt) {
        String idp = jwt.getClaimAsString(IDP_CLAIM);
        return idp != null && SOCIAL_PROVIDERS.contains(idp) ? "GOOGLE" : "PASSWORD";
    }

    /** Sessão encerrada (pela pessoa, por "encerrar todas" ou pelo bloqueio): o token deixa de valer na hora. */
    public boolean revoked(UUID userId, Jwt jwt) {
        Instant iat = jwt.getIssuedAt();
        String sid = jwt.getClaimAsString("sid");
        return Boolean.TRUE.equals(jdbc.sql("""
                        SELECT (u.sessions_valid_after IS NOT NULL AND CAST(:iat AS timestamptz) < u.sessions_valid_after)
                               OR EXISTS (SELECT 1 FROM login_sessions s
                                           WHERE s.sid = :sid AND s.user_id = u.id AND s.ended_at IS NOT NULL)
                          FROM app_users u WHERE u.id = :u
                        """)
                .param("iat", iat == null ? null : java.sql.Timestamp.from(iat)).param("sid", sid).param("u", userId)
                .query(Boolean.class).optional().orElse(false));
    }

    /** Primeira vez que a API vê esta sessão: grava quem entrou, por qual app e de que forma (histórico). */
    public void observe(Actor actor, Jwt jwt) {
        String sid = jwt.getClaimAsString("sid");
        if (sid == null || seen.contains(sid)) {
            return;
        }
        String method = method(jwt);
        int inserted = jdbc.sql("""
                        INSERT INTO login_sessions (sid, user_id, client_id, method) VALUES (:sid, :u, :c, :m)
                        ON CONFLICT (sid) DO NOTHING
                        """)
                .param("sid", sid).param("u", actor.userId()).param("c", actor.clientId()).param("m", method).update();
        seen.add(sid);
        if (inserted == 1) {
            audit.recordIndependently(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER",
                    actor.clientId(), "auth.login", "user", actor.userId().toString(), "SUCCESS", null,
                    Map.of("method", method), "api"));
        }
    }

    private volatile String googleStatus;
    private volatile long googleCheckedAt;

    /** "Entrar com Google" aparece só se o IdP tem o Google ligado (consulta guardada por 60 s). */
    public String googleStatus() {
        long now = System.currentTimeMillis();
        if (googleStatus == null || now - googleCheckedAt > 60_000) {
            String st = "NAO_CONFIGURADO";
            try {
                Optional<LoginAccounts> idp = idp();
                if (idp.isPresent() && idp.get().providerEnabled(LoginAccounts.GOOGLE)) {
                    st = "CONFIGURADO";
                }
            } catch (LoginAccounts.Unavailable e) {
                st = googleStatus == null ? "NAO_CONFIGURADO" : googleStatus;
            }
            googleStatus = st;
            googleCheckedAt = now;
        }
        return googleStatus;
    }

    // ---------------------------------------------------------------- Minha conta: formas de entrada

    public record LoginMethods(String status, boolean password, List<Social> social) {
    }

    /** status do provedor: CONFIGURADO ou NAO_CONFIGURADO (sem cliente OAuth no IdP). */
    public record Social(String provider, String status, boolean linked, String email) {
    }

    public LoginMethods methods(Actor actor) {
        Optional<LoginAccounts> idp = idp();
        if (idp.isEmpty()) {
            return new LoginMethods("NAO_CONFIGURADO", true, List.of());
        }
        String sub = subjectOf(actor.userId());
        try {
            List<LinkedIdentity> links = idp.get().linked(sub);
            List<Social> social = new ArrayList<>();
            for (String p : SOCIAL_PROVIDERS) {
                Optional<LinkedIdentity> l = links.stream().filter(x -> x.provider().equals(p)).findFirst();
                social.add(new Social(p, idp.get().providerEnabled(p) ? "CONFIGURADO" : "NAO_CONFIGURADO",
                        l.isPresent(), l.map(LinkedIdentity::email).orElse(null)));
            }
            return new LoginMethods("CONFIGURADO", idp.get().hasPassword(sub), social);
        } catch (LoginAccounts.Unavailable e) {
            throw unavailable();
        }
    }

    /** Depois de voltar do Google: confirma no IdP e registra o vínculo (provedor + sub estável) no histórico. */
    public LoginMethods confirmLinked(Actor actor, String provider) {
        requireSocial(provider);
        LoginAccounts idp = idp().orElseThrow(LoginSessionService::unavailable);
        try {
            Optional<LinkedIdentity> l = idp.linked(subjectOf(actor.userId())).stream()
                    .filter(x -> x.provider().equals(provider)).findFirst();
            if (l.isEmpty()) {
                throw new ApiException(ErrorCode.NOT_FOUND, "A conta Google não foi vinculada. Tente de novo.");
            }
            audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER",
                    actor.clientId(), "identity.linked", "user", actor.userId().toString(), "SUCCESS", null,
                    Map.of("provider", provider, "provider_subject", l.get().externalSubject()), "api"));
        } catch (LoginAccounts.Unavailable e) {
            throw unavailable();
        }
        return methods(actor);
    }

    /** Desvincula só se a pessoa continua com senha para entrar (nunca fica sem forma de entrada). */
    @Transactional
    public LoginMethods unlink(Actor actor, String provider) {
        requireSocial(provider);
        LoginAccounts idp = idp().orElseThrow(LoginSessionService::unavailable);
        String sub = subjectOf(actor.userId());
        try {
            Optional<LinkedIdentity> l = idp.linked(sub).stream().filter(x -> x.provider().equals(provider)).findFirst();
            if (l.isEmpty()) {
                return methods(actor);
            }
            if (!idp.hasPassword(sub)) {
                throw new ApiException(ErrorCode.INVALID_TRANSITION,
                        "Cadastre uma senha antes de desvincular: sem ela você ficaria sem forma de entrar.");
            }
            idp.unlink(sub, provider);
            audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER",
                    actor.clientId(), "identity.unlinked", "user", actor.userId().toString(), "SUCCESS", null,
                    Map.of("provider", provider, "provider_subject", l.get().externalSubject()), "api"));
        } catch (LoginAccounts.Unavailable e) {
            throw unavailable();
        }
        return methods(actor);
    }

    // ---------------------------------------------------------------- Minha conta: sessões e dispositivos

    public record SessionView(String id, String ip_address, Instant started_at, Instant last_access_at,
                              List<String> clients, String method, boolean current) {
    }

    public List<SessionView> sessions(Actor actor, String currentSid) {
        LoginAccounts idp = idp().orElseThrow(LoginSessionService::unavailable);
        List<IdpSession> list;
        try {
            list = idp.sessions(subjectOf(actor.userId()));
        } catch (LoginAccounts.Unavailable e) {
            throw unavailable();
        }
        Map<String, String> methods = new LinkedHashMap<>();
        jdbc.sql("SELECT sid, method FROM login_sessions WHERE user_id = :u AND ended_at IS NULL")
                .param("u", actor.userId()).query((rs, n) -> methods.put(rs.getString(1), rs.getString(2))).list();
        return list.stream()
                .sorted((a, b) -> b.lastAccess().compareTo(a.lastAccess()))
                .map(s -> new SessionView(s.id(), s.ipAddress(), s.started(), s.lastAccess(), s.clients(),
                        methods.getOrDefault(s.id(), null), s.id().equals(currentSid)))
                .toList();
    }

    /** Encerra UMA sessão da própria pessoa: no IdP (sem refresh) e na API (token recusado na próxima chamada). */
    @Transactional
    public void endSession(Actor actor, String sessionId) {
        LoginAccounts idp = idp().orElseThrow(LoginSessionService::unavailable);
        try {
            boolean mine = idp.sessions(subjectOf(actor.userId())).stream().anyMatch(s -> s.id().equals(sessionId));
            if (!mine) {
                throw ApiException.notFound();
            }
            markEnded(actor.userId(), sessionId, actor.userId());
            idp.endSession(sessionId);
        } catch (LoginAccounts.Unavailable e) {
            throw unavailable();
        }
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER",
                actor.clientId(), "session.ended", "user", actor.userId().toString(), "SUCCESS", null,
                Map.of("scope", "one"), "api"));
    }

    /** Encerra todas as sessões da pessoa, inclusive esta. */
    @Transactional
    public void endAllSessions(Actor actor) {
        revokeAllInDatabase(actor.userId(), actor.userId());
        LoginAccounts idp = idp().orElseThrow(LoginSessionService::unavailable);
        try {
            idp.endAllSessions(subjectOf(actor.userId()));
        } catch (LoginAccounts.Unavailable e) {
            throw unavailable();
        }
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER",
                actor.clientId(), "session.ended", "user", actor.userId().toString(), "SUCCESS", null,
                Map.of("scope", "all"), "api"));
    }

    /** Encerra todas as sessões da pessoa, menos a atual (Minha conta → "Encerrar as outras"). */
    @Transactional
    public int endOtherSessions(Actor actor, String currentSid) {
        LoginAccounts idp = idp().orElseThrow(LoginSessionService::unavailable);
        int n = 0;
        try {
            for (IdpSession s : idp.sessions(subjectOf(actor.userId()))) {
                if (!s.id().equals(currentSid)) {
                    markEnded(actor.userId(), s.id(), actor.userId());
                    idp.endSession(s.id());
                    n++;
                }
            }
        } catch (LoginAccounts.Unavailable e) {
            throw unavailable();
        }
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER",
                actor.clientId(), "session.ended", "user", actor.userId().toString(), "SUCCESS", null,
                Map.of("scope", "others", "count", n), "api"));
        return n;
    }

    // ---------------------------------------------------------------- dados próprios

    public record Profile(String display_name) {
    }

    /** Só o nome de exibição: editar os próprios dados nunca muda perfil, permissões ou empresa. */
    @Transactional
    public Profile updateProfile(Actor actor, String displayName) {
        if (displayName == null || displayName.isBlank() || displayName.strip().length() > 160) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Informe seu nome.");
        }
        String before = jdbc.sql("SELECT display_name FROM app_users WHERE id = :u").param("u", actor.userId())
                .query(String.class).single();
        jdbc.sql("UPDATE app_users SET display_name = :n WHERE id = :u").param("n", displayName.strip())
                .param("u", actor.userId()).update();
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER",
                actor.clientId(), "account.profile_updated", "user", actor.userId().toString(), "SUCCESS", null,
                Map.of("display_name", Map.of("before", before, "after", displayName.strip())), "api"));
        return new Profile(displayName.strip());
    }

    // ---------------------------------------------------------------- bloqueio pelo patrão

    /**
     * Chamado na mesma transação do bloqueio/reativação. No banco, o bloqueio já nega tudo na próxima chamada
     * (ActorResolver) e invalida os tokens emitidos; depois do commit, o IdP desliga a conta (senha e Google) e
     * derruba as sessões. Se o IdP falhar, o bloqueio continua valendo pela API e a falha fica no histórico.
     */
    public void onStatusChanged(Actor actor, UUID targetUserId, boolean active) {
        if (!active) {
            revokeAllInDatabase(targetUserId, actor.userId());
        }
        Optional<LoginAccounts> idp = idp();
        String sub = subjectOf(targetUserId);
        if (idp.isEmpty() || sub == null || !TransactionSynchronizationManager.isSynchronizationActive()) {
            return;
        }
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override
            public void afterCommit() {
                String result = "SUCCESS";
                String reason = null;
                try {
                    idp.get().setEnabled(sub, active);
                    if (!active) {
                        idp.get().endAllSessions(sub);
                    }
                } catch (LoginAccounts.Unavailable e) {
                    result = "FAILURE";
                    reason = e.getMessage();
                }
                audit.recordIndependently(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(),
                        "USER", actor.clientId(), active ? "idp.account_enabled" : "idp.account_disabled", "user",
                        targetUserId.toString(), result, reason, Map.of(), "api"));
            }
        });
    }

    private void revokeAllInDatabase(UUID userId, UUID by) {
        jdbc.sql("UPDATE app_users SET sessions_valid_after = date_trunc('second', now()) WHERE id = :u")
                .param("u", userId).update();
        jdbc.sql("UPDATE login_sessions SET ended_at = now(), ended_by = :by WHERE user_id = :u AND ended_at IS NULL")
                .param("u", userId).param("by", by).update();
    }

    private void markEnded(UUID userId, String sid, UUID by) {
        jdbc.sql("""
                        INSERT INTO login_sessions (sid, user_id, client_id, method, ended_at, ended_by)
                        VALUES (:sid, :u, 'desconhecido', 'PASSWORD', now(), :by)
                        ON CONFLICT (sid) DO UPDATE SET ended_at = now(), ended_by = :by
                         WHERE login_sessions.user_id = :u
                        """)
                .param("sid", sid).param("u", userId).param("by", by).update();
    }

    /** Sub do usuário interno no IdP da empresa (null se a conta vem de outro emissor). */
    private String subjectOf(UUID userId) {
        return jdbc.sql("SELECT external_subject FROM app_users WHERE id = :u").param("u", userId)
                .query(String.class).optional().orElse(null);
    }

    private Optional<LoginAccounts> idp() {
        return providers.orderedStream().filter(LoginAccounts::configured).findFirst();
    }

    private static void requireSocial(String provider) {
        if (!SOCIAL_PROVIDERS.contains(provider)) {
            throw ApiException.notFound();
        }
    }

    private static ApiException unavailable() {
        return new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE,
                "Provedor de identidade indisponível ou NÃO CONFIGURADO. Tente de novo mais tarde.");
    }
}
