package br.com.engenheiro.api.team;

import br.com.engenheiro.api.audit.AuditEntry;
import br.com.engenheiro.api.audit.AuditService;
import br.com.engenheiro.api.identityaccess.application.AccessAdministrationService;
import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.shared.ids.Ids;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ApiProblem.FieldError;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.sql.Timestamp;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.core.type.TypeReference;
import tools.jackson.databind.json.JsonMapper;

/**
 * Primeiro acesso pelo link do convite (ADR-039), sem login prévio: boas-vindas → dados → código no e-mail → senha →
 * conferência → conclusão. Abrir o link não consome o convite; a conclusão é atômica (trava da linha do convite). O
 * progresso fica no servidor (dados confirmados e e-mail verificado), então fechar a página e voltar retoma a etapa.
 * Nada do que a pessoa envia escolhe perfil, permissões ou empresa: tudo vem do acesso preparado pelo patrão.
 */
@Service
public class FirstAccessService {
    private static final org.slf4j.Logger LOG = org.slf4j.LoggerFactory.getLogger(FirstAccessService.class);
    static final Duration CODE_VALIDITY = Duration.ofMinutes(15);
    static final int MAX_ATTEMPTS = 5;
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private static final String CLIENT = "primeiro-acesso";
    private final JdbcClient jdbc;
    private final AccessAdministrationService access;
    private final AuditService audit;
    private final Clock clock;
    private final TeamInviteEmailSender email;
    private final ObjectProvider<FirstAccessIdentityProvider> providers;
    private final TeamInviteService invites;
    private final SecureRandom random = new SecureRandom();

    public FirstAccessService(JdbcClient jdbc, AccessAdministrationService access, AuditService audit, Clock clock,
                              TeamInviteEmailSender email, ObjectProvider<FirstAccessIdentityProvider> providers,
                              TeamInviteService invites) {
        this.jdbc = jdbc;
        this.access = access;
        this.audit = audit;
        this.clock = clock;
        this.email = email;
        this.providers = providers;
        this.invites = invites;
    }

    /** O que a página pública pode mostrar. Sem e-mail, perfil, ids ou dados da operação antes da verificação. */
    public record Landing(String status, String organization_name, String prepared_name, String step,
                          boolean recipient_defined, boolean email_service, String confirmed_name,
                          String confirmed_phone) {
    }

    public record Summary(String display_name, String email, boolean email_verified, String phone, String profile,
                          boolean full_access, boolean custom, List<String> clients, String branch_name,
                          boolean approval_required) {
    }

    public record Result(String status) {
    }

    // ------------------------------------------------------------------ A. boas-vindas / retomada

    @Transactional
    public Landing inspect(String token) {
        // Só consulta: nunca consome nem altera o convite (abrir, atualizar e voltar ao link continuam valendo).
        Optional<Inv> found = find(token, false);
        if (found.isEmpty()) {
            String status = retired(token) ? "REPLACED" : "UNAVAILABLE";
            LOG.info("convite.consulta resultado={} token={}", status, InviteTokens.shape(token));
            return new Landing(status, null, null, null, false, false, null, null);
        }
        Inv i = found.get();
        String closed = closedStatus(i);
        LOG.info("convite.consulta resultado={} token={} convite={}", closed == null ? "VALIDO" : closed,
                InviteTokens.shape(token), i.id);
        if (closed != null) {
            return new Landing(closed, null, null, null, false, false, null, null);
        }
        String step = verified(i) ? "PASSWORD" : i.confirmedEmail != null && i.codeHash != null ? "VERIFY" : "DATA";
        return new Landing(i.started ? "IN_PROGRESS" : "READY", i.orgName, i.name, step, i.boundEmail != null,
                email.configured(), i.confirmedName, i.confirmedPhone);
    }

    // ------------------------------------------------------------------ B. confirmação dos dados + envio do código

    @Transactional
    public Landing confirmData(String token, String name, String mail, String phone, Boolean privacyAccepted) {
        Inv i = open(token);
        if (!Boolean.TRUE.equals(privacyAccepted)) {
            throw validation("privacy_accepted", "Leia e aceite o aviso de privacidade para continuar.");
        }
        if (name == null || name.isBlank() || name.strip().length() > 160) {
            throw validation("name", "Confirme seu nome.");
        }
        String normalized = mail == null ? "" : mail.strip().toLowerCase();
        if (normalized.length() > 254 || !normalized.matches("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$")) {
            throw validation("email", "Informe um e-mail válido.");
        }
        String tel = phone == null || phone.isBlank() ? null : phone.strip();
        if (tel != null && !tel.matches("^[0-9 ()+.-]{8,20}$")) {
            throw validation("phone", "Telefone inválido.");
        }
        // Convite direcionado: só o destinatário definido pelo patrão pode usá-lo.
        if (i.boundEmail != null && !i.boundEmail.equalsIgnoreCase(normalized)) {
            throw new ApiException(ErrorCode.FORBIDDEN, "Este convite é para outro e-mail. Use o e-mail informado ao patrão.");
        }
        boolean changedEmail = i.confirmedEmail == null || !i.confirmedEmail.equalsIgnoreCase(normalized);
        jdbc.sql("""
                        UPDATE team_invites SET confirmed_name = :n, confirmed_email = :e, confirmed_phone = :p,
                               invite_status = 'IN_PROGRESS', started_at = coalesce(started_at, now()),
                               email_verified_at = CASE WHEN :changed THEN NULL ELSE email_verified_at END,
                               updated_at = now() WHERE id = :id""")
                .param("n", name.strip()).param("e", normalized).param("p", tel).param("changed", changedEmail)
                .param("id", i.id).update();
        if (!i.started) {
            audit.record(new AuditEntry(i.orgId, i.branchId, null, "ANONYMOUS", CLIENT, "first_access.started",
                    "team_invite", i.id.toString(), "SUCCESS", null, Map.of(), "api"));
            invites.event(i.orgId, null, i.id, "first_access.started", Map.of());
        }
        if (!changedEmail && i.emailVerified) {
            return inspect(token);
        }
        if (!email.configured()) {
            // Sem SMTP (ADR-041): o link entregue pelo patrão é a prova; o e-mail fica NÃO verificado no provedor e o
            // acesso só vale depois que o patrão conferir e aprovar.
            jdbc.sql("UPDATE team_invites SET approval_required = true, updated_at = now() WHERE id = :id")
                    .param("id", i.id).update();
            invites.event(i.orgId, null, i.id, "first_access.email_not_verified", Map.of("reason", "email_not_configured"));
            return inspect(token);
        }
        sendCode(i, normalized, name.strip());
        return inspect(token);
    }

    /** Reenvia o código (no máximo um por minuto). */
    @Transactional
    public Landing resendCode(String token) {
        Inv i = open(token);
        if (i.confirmedEmail == null) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Confirme seus dados primeiro.");
        }
        if (verified(i)) {
            return inspect(token);
        }
        if (i.codeExpires != null && i.codeExpires.isAfter(clock.instant().plus(CODE_VALIDITY).minusSeconds(60))) {
            throw new ApiException(ErrorCode.RATE_LIMITED, "Aguarde um minuto para pedir outro código.");
        }
        sendCode(i, i.confirmedEmail, i.confirmedName);
        return inspect(token);
    }

    private void sendCode(Inv i, String to, String name) {
        if (!email.configured()) {
            throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE,
                    "Verificação de e-mail NÃO CONFIGURADA nesta empresa. Seus dados foram guardados; avise o patrão.");
        }
        String code = String.format("%06d", random.nextInt(1_000_000));
        jdbc.sql("""
                        UPDATE team_invites SET email_code_hash = :h, email_code_expires_at = :x, email_code_attempts = 0,
                               updated_at = now() WHERE id = :id""")
                .param("h", codeHash(i.id, code)).param("x", Timestamp.from(clock.instant().plus(CODE_VALIDITY)))
                .param("id", i.id).update();
        try {
            email.sendCode(to, name, i.orgName, code);
        } catch (RuntimeException e) {
            throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE,
                    "Não foi possível enviar o código agora. Tente de novo em instantes.");
        }
    }

    // ------------------------------------------------------------------ C. verificação do e-mail

    @Transactional(noRollbackFor = ApiException.class)
    public Landing verifyEmail(String token, String code) {
        Inv i = open(token);
        if (i.emailVerified) {
            return inspect(token);
        }
        if (i.codeHash == null || i.codeExpires == null || !i.codeExpires.isAfter(clock.instant())) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Código vencido. Peça um novo código.");
        }
        if (i.codeAttempts >= MAX_ATTEMPTS) {
            throw new ApiException(ErrorCode.RATE_LIMITED, "Muitas tentativas. Peça um novo código.");
        }
        boolean ok = code != null && code.strip().matches("\\d{6}")
                && MessageDigest.isEqual(codeHash(i.id, code.strip()), i.codeHash);
        if (!ok) {
            jdbc.sql("UPDATE team_invites SET email_code_attempts = email_code_attempts + 1 WHERE id = :id")
                    .param("id", i.id).update();
            throw validation("code", "Código incorreto.");
        }
        jdbc.sql("""
                        UPDATE team_invites SET email_verified_at = now(), email_code_hash = NULL, updated_at = now()
                         WHERE id = :id""").param("id", i.id).update();
        invites.event(i.orgId, null, i.id, "first_access.email_verified", Map.of());
        return inspect(token);
    }

    // ------------------------------------------------------------------ D. conferência

    @Transactional
    public Summary summary(String token) {
        Inv i = open(token);
        requireVerified(i);
        RoleTemplate t = RoleTemplate.valueOf(i.role);
        return new Summary(i.confirmedName, i.confirmedEmail, i.emailVerified, i.confirmedPhone, t.name(), t.admin(), i.custom,
                i.clients, i.branchName, i.approvalRequired || !i.emailVerified);
    }

    // ------------------------------------------------------------------ E. conclusão (nova conta)

    @Transactional
    public Result complete(String token, String password, String confirmation) {
        Inv i = open(token);   // FOR UPDATE: tentativas simultâneas esperam e a segunda vê o convite já concluído
        requireVerified(i);
        if (password == null || password.length() < 12 || password.length() > 128 || !password.equals(confirmation)) {
            throw validation("password", "A senha precisa ter ao menos 12 caracteres e a confirmação igual.");
        }
        FirstAccessIdentityProvider idp = provider();
        FirstAccessIdentityProvider.Created created;
        try {
            created = idp.create(i.confirmedEmail, i.emailVerified, i.confirmedName, i.id.toString(), password,
                    RoleTemplate.valueOf(i.role).admin());
        } catch (FirstAccessIdentityProvider.PasswordRejected e) {
            throw validation("password", "Senha recusada: use ao menos 12 caracteres e não repita o e-mail.");
        } catch (IdentityProvisioner.UsernameTaken e) {
            // Conta de outra origem com este e-mail: nada é criado; a pessoa entra com ela e conclui autenticada.
            return new Result("EXISTING_ACCOUNT");
        } catch (IdentityProvisioner.Unavailable e) {
            throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE, "Provedor de identidade indisponível. Tente de novo.");
        }
        return finish(i, created.issuer(), created.subject(), "PASSWORD");
    }

    // ------------------------------------------------------------------ E'. conclusão com conta já existente

    @Transactional
    public Result completeExisting(String token, String issuer, String subject) {
        Inv i = open(token);
        requireVerified(i);
        FirstAccessIdentityProvider idp = provider();
        String accountEmail = idp.emailOf(subject).orElse("");
        // Prova: a pessoa entrou na conta (senha/Google) + tem o link + verificou o código deste e-mail.
        if (!accountEmail.equalsIgnoreCase(i.confirmedEmail)) {
            throw new ApiException(ErrorCode.FORBIDDEN,
                    "Entre com a conta do e-mail confirmado neste convite (" + mask(i.confirmedEmail) + ").");
        }
        return finish(i, issuer, subject, "EXISTING_ACCOUNT");
    }

    private Result finish(Inv i, String issuer, String subject, String method) {
        UUID user = jdbc.sql("SELECT id FROM app_users WHERE issuer = :iss AND external_subject = :sub")
                .param("iss", issuer).param("sub", subject).query(UUID.class).optional().orElse(null);
        if (user != null) {
            Integer already = jdbc.sql("SELECT count(*) FROM memberships WHERE user_id = :u AND organization_id = :org")
                    .param("u", user).param("org", i.orgId).query(Integer.class).single();
            if (already > 0) {
                throw new ApiException(ErrorCode.INVALID_TRANSITION,
                        "Esta conta já faz parte da empresa. Entre normalmente; o convite não foi usado.");
            }
        } else {
            user = Ids.newId();
            jdbc.sql("INSERT INTO app_users (id, issuer, external_subject, display_name, status) VALUES (:id, :iss, :sub, :n, 'ACTIVE')")
                    .param("id", user).param("iss", issuer).param("sub", subject).param("n", i.confirmedName).update();
        }
        RoleTemplate t = RoleTemplate.valueOf(i.role);
        UUID membership = Ids.newId();
        boolean pending = i.approvalRequired || !i.emailVerified; // e-mail não verificado (ADR-041): sempre aprovação
        jdbc.sql("""
                        INSERT INTO memberships (id, user_id, organization_id, branch_id, sector, role_template, is_admin,
                                                 status, created_by)
                        VALUES (:id, :u, :org, :b, :sector, :role, :admin, :status, :by)""")
                .param("id", membership).param("u", user).param("org", i.orgId).param("b", i.branchId)
                .param("sector", t.sector().name()).param("role", t.name()).param("admin", t.admin())
                .param("status", pending ? "DISABLED" : "ACTIVE").param("by", i.preparedBy).update();
        if (!pending) {
            access.applyPrepared(membership, t, grantsFor(i, t), new LinkedHashSet<>(i.clients), i.preparedBy);
        }
        jdbc.sql("""
                        UPDATE team_invites SET invite_status = 'COMPLETED', completed_at = now(), idp_issuer = :iss,
                               idp_subject = :sub, app_user_id = :u, membership_id = :m,
                               account_status = :status, updated_at = now() WHERE id = :id""")
                .param("iss", issuer).param("sub", subject).param("u", user).param("m", membership)
                .param("status", pending ? "AWAITING_APPROVAL" : "ACTIVE").param("id", i.id).update();
        audit.record(new AuditEntry(i.orgId, i.branchId, user, "USER", CLIENT, "first_access.completed", "team_invite",
                i.id.toString(), "SUCCESS", null, Map.of("method", method, "approval_required", pending), "api"));
        invites.event(i.orgId, user, i.id, "first_access.completed", Map.of("method", method, "approval_required", pending));
        return new Result(pending ? "AWAITING_APPROVAL" : "ACTIVE");
    }

    // ------------------------------------------------------------------ apoio

    record Inv(UUID id, UUID orgId, String orgName, UUID branchId, String branchName, UUID preparedBy, String name,
               String boundEmail, String role, boolean custom, List<String> clients, String grantsJson,
               String accountStatus, String inviteStatus, Instant expiresAt, boolean approvalRequired,
               String confirmedName, String confirmedEmail, String confirmedPhone, byte[] codeHash, Instant codeExpires,
               int codeAttempts, boolean emailVerified, boolean started, String idpSubject) {
    }

    private boolean retired(String token) {
        String t = InviteTokens.canonical(token);
        return t != null && jdbc.sql("SELECT count(*) FROM team_invite_retired_tokens WHERE token_hash = :h")
                .param("h", TeamInviteService.sha256(t)).query(Integer.class).single() > 0;
    }

    private Optional<Inv> find(String raw, boolean lock) {
        String token = InviteTokens.canonical(raw);
        if (token == null) {
            return Optional.empty();
        }
        return jdbc.sql("""
                        SELECT i.id, i.organization_id, o.name, i.branch_id, b.name, i.prepared_by, i.display_name,
                               i.email, i.role_template, i.custom, i.clients::text, i.grants::text, i.account_status,
                               i.invite_status, i.expires_at, i.approval_required, i.confirmed_name, i.confirmed_email,
                               i.confirmed_phone, i.email_code_hash, i.email_code_expires_at, i.email_code_attempts,
                               i.email_verified_at IS NOT NULL, i.started_at IS NOT NULL, i.idp_subject
                          FROM team_invites i JOIN organizations o ON o.id = i.organization_id
                          JOIN branches b ON b.id = i.branch_id
                         WHERE i.token_hash = :h""" + (lock ? " FOR UPDATE OF i" : ""))
                .param("h", TeamInviteService.sha256(token))
                .query((rs, n) -> new Inv(rs.getObject(1, UUID.class), rs.getObject(2, UUID.class), rs.getString(3),
                        rs.getObject(4, UUID.class), rs.getString(5), rs.getObject(6, UUID.class), rs.getString(7),
                        rs.getString(8), rs.getString(9), rs.getBoolean(10),
                        JSON.readValue(rs.getString(11), new TypeReference<List<String>>() { }), rs.getString(12),
                        rs.getString(13), rs.getString(14),
                        rs.getTimestamp(15) == null ? null : rs.getTimestamp(15).toInstant(), rs.getBoolean(16),
                        rs.getString(17), rs.getString(18), rs.getString(19), rs.getBytes(20),
                        rs.getTimestamp(21) == null ? null : rs.getTimestamp(21).toInstant(), rs.getInt(22),
                        rs.getBoolean(23), rs.getBoolean(24), rs.getString(25)))
                .optional();
    }

    /** Convite utilizável, travado para esta transação; qualquer outro estado vira mensagem clara. */
    private Inv open(String token) {
        Inv i = find(token, true).orElseThrow(() -> new ApiException(ErrorCode.INVALID_TRANSITION, retired(token)
                ? "Este link foi substituído por um convite mais novo. Use o último link enviado pelo patrão."
                : "Convite indisponível."));
        String closed = closedStatus(i);
        if (closed != null) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, switch (closed) {
                case "USED" -> "Este convite já foi utilizado. Entre com sua conta.";
                case "EXPIRED" -> "Convite expirado. Peça um novo convite ao patrão.";
                case "CANCELLED" -> "Convite cancelado. Peça um novo convite ao patrão.";
                default -> "Convite indisponível.";
            });
        }
        return i;
    }

    private String closedStatus(Inv i) {
        if ("COMPLETED".equals(i.inviteStatus)) {
            return "USED";
        }
        if ("CANCELLED".equals(i.inviteStatus)) {
            return "CANCELLED";
        }
        if (i.role == null || !"AWAITING_FIRST_ACCESS".equals(i.accountStatus)) {
            return "UNAVAILABLE";
        }
        if ("EXPIRED".equals(i.inviteStatus) || i.expiresAt == null || !i.expiresAt.isAfter(clock.instant())) {
            return "EXPIRED";
        }
        return null;
    }

    private void requireVerified(Inv i) {
        if (!verified(i)) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Confirme seu e-mail com o código antes de continuar.");
        }
    }

    /**
     * Dados confirmados e e-mail verificado pelo código — ou, sem serviço de e-mail (ADR-041), só os dados confirmados:
     * nesse caso o convite passa a exigir a aprovação do patrão e a conta nasce com o e-mail não verificado.
     */
    private boolean verified(Inv i) {
        return i.emailVerified || i.confirmedEmail != null && !email.configured();
    }

    private FirstAccessIdentityProvider provider() {
        return providers.orderedStream().filter(FirstAccessIdentityProvider::configured).findFirst()
                .orElseThrow(() -> new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE,
                        "Provedor de identidade NÃO CONFIGURADO. Avise o patrão."));
    }

    private static List<br.com.engenheiro.api.identityaccess.application.AccessPolicyCommand.GrantSpec> grantsFor(
            Inv i, RoleTemplate t) {
        return new TeamInviteService.Row(i.id, i.name, i.boundEmail, i.role, i.custom, i.clients, i.grantsJson,
                i.branchId, 0, i.accountStatus, i.inviteStatus, null, null).grants(t);
    }

    /** Hash do código amarrado ao convite (o mesmo código em outro convite não confere). */
    private static byte[] codeHash(UUID invite, String code) {
        return TeamInviteService.sha256(invite + ":" + code);
    }

    private static ApiException validation(String field, String message) {
        return new ApiException(ErrorCode.VALIDATION_ERROR, message, List.of(new FieldError(field, message)));
    }

    static String mask(String email) {
        int at = email.indexOf('@');
        return at <= 1 ? "***" + email.substring(Math.max(at, 0)) : email.charAt(0) + "***" + email.substring(at);
    }
}
