package br.com.engenheiro.api.team;

import br.com.engenheiro.api.audit.AuditEntry;
import br.com.engenheiro.api.audit.AuditService;
import br.com.engenheiro.api.identityaccess.application.AuthorizationService;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.shared.ids.Ids;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ErrorCode;
import br.com.engenheiro.api.shared.security.WebLoginProperties;
import java.nio.charset.StandardCharsets;
import java.sql.Timestamp;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.List;
import java.util.UUID;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/** Convites individuais: só o hash do segredo fica persistido; a URL é devolvida uma única vez. */
@Service
public class TeamInviteService {
    private static final Duration VALIDITY = Duration.ofDays(7);
    private final JdbcClient jdbc;
    private final AuthorizationService authz;
    private final AuditService audit;
    private final Clock clock;
    private final FirstAccessIdentityProvider identityProvider;
    private final WebLoginProperties webLogin;
    private final TeamInviteEmailSender emailSender;
    private final ApplicationEventPublisher events;
    private final SecureRandom random = new SecureRandom();

    public TeamInviteService(JdbcClient jdbc, AuthorizationService authz, AuditService audit, Clock clock,
                             FirstAccessIdentityProvider identityProvider, WebLoginProperties webLogin,
                             TeamInviteEmailSender emailSender, ApplicationEventPublisher events) {
        this.jdbc = jdbc;
        this.authz = authz;
        this.audit = audit;
        this.clock = clock;
        this.identityProvider = identityProvider;
        this.webLogin = webLogin;
        this.emailSender = emailSender;
        this.events = events;
    }

    public record Draft(String display_name, String email, String role_template) { }
    public record Landing(String status, String organization_name, String prepared_name) { }
    public record InviteView(UUID id, String display_name, String email, String role_template,
                             List<String> clients, String account_status, String invite_status,
                             Instant expires_at, String link, String email_delivery_status) { }
    public record IdentityProof(String issuer, String subject, String email, boolean email_verified) { }
    public record StartResult(String status) { }

    @Transactional
    public InviteView create(Actor actor, Draft draft) {
        authz.requireAdmin(actor, "team.invite");
        if (draft == null || draft.display_name() == null || draft.display_name().isBlank()
                || draft.display_name().length() > 160) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Informe o nome da pessoa.");
        }
        String name = draft.display_name().strip();
        String email = draft.email() == null || draft.email().isBlank() ? null : draft.email().strip().toLowerCase();
        if (email != null && (email.length() > 254 || !email.matches("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$"))) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "E-mail inválido.");
        }
        UUID id = Ids.newId();
        if (draft.role_template() == null || draft.role_template().isBlank()) {
            jdbc.sql("""
                    INSERT INTO team_invites (id, organization_id, branch_id, prepared_by, display_name,
                    email, account_status, invite_status) VALUES (:id,:org,:branch,:by,:name,:email,'INCOMPLETE',NULL)""")
                    .param("id", id).param("org", actor.organizationId()).param("branch", actor.branchId())
                    .param("by", actor.userId()).param("name", name).param("email", email).update();
            event(actor, id, "preregistration.created", "Cadastro incompleto; sem acesso preparado.");
            return new InviteView(id, name, email, null, List.of(), "INCOMPLETE", null, null, null, "NOT_REQUESTED");
        }
        RoleTemplate template;
        try {
            template = RoleTemplate.valueOf(draft.role_template());
        } catch (IllegalArgumentException e) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Perfil não reconhecido.");
        }
        byte[] tokenBytes = new byte[32];
        random.nextBytes(tokenBytes);
        String token = Base64.getUrlEncoder().withoutPadding().encodeToString(tokenBytes);
        byte[] digest = sha256(token);
        Instant expires = clock.instant().plus(VALIDITY);
        String clientsJson = "[" + template.clients().stream().sorted().map(c -> "\"" + c + "\"")
                .reduce((a, b) -> a + "," + b).orElse("") + "]";
        // Link sem destinatário definido depende de conferência/aprovação para qualquer perfil.
        String accountStatus = template.admin() || email == null ? "AWAITING_APPROVAL" : "AWAITING_FIRST_ACCESS";
        String delivery = email == null ? "NOT_REQUESTED" : (emailSender.configured() ? "QUEUED" : "NOT_CONFIGURED");
        jdbc.sql("""
                INSERT INTO team_invites (id, organization_id, branch_id, prepared_by, display_name, email,
                role_template, clients, sector, account_status, invite_status, token_hash, expires_at, email_delivery_status)
                VALUES (:id,:org,:branch,:by,:name,:email,:role,CAST(:clients AS jsonb),:sector,:account,'PENDING',:hash,:expires,:delivery)""")
                .param("id", id).param("org", actor.organizationId()).param("branch", actor.branchId())
                .param("by", actor.userId()).param("name", name).param("email", email)
                .param("role", template.name()).param("clients", clientsJson).param("sector", template.sector().name())
                .param("account", accountStatus).param("hash", digest).param("expires", Timestamp.from(expires))
                .param("delivery", delivery).update();
        event(actor, id, "invite.issued", "Perfil=" + template.name() + "; destinatário=" + (email == null ? "não definido" : "definido"));
        // Token em fragmento para não ser enviado ao servidor em requests, referers ou logs HTTP.
        String link = inviteLink(token);
        if ("QUEUED".equals(delivery)) publishEmail(id, email, name, actor.organizationId(), link);
        return new InviteView(id, name, email, template.name(), template.clients().stream().sorted().toList(),
                accountStatus, "PENDING", expires, link, delivery);
    }

    @Transactional(readOnly = true)
    public List<InviteView> list(Actor actor) {
        authz.requireAdmin(actor, "team.invite");
        return jdbc.sql("""
                SELECT id, display_name, email, role_template, clients::text AS clients,
                account_status, invite_status, expires_at, email_delivery_status FROM team_invites WHERE organization_id=:org
                ORDER BY created_at DESC""").param("org", actor.organizationId()).query((rs, n) -> {
            String json = rs.getString("clients");
            List<String> clients = (json == null || json.equals("[]")) ? List.of()
                    : java.util.Arrays.stream(json.replace("[", "").replace("]", "").replace("\"", "").split(","))
                    .filter(s -> !s.isBlank()).toList();
            Instant expiry = rs.getTimestamp("expires_at") == null ? null : rs.getTimestamp("expires_at").toInstant();
            String status = rs.getString("invite_status");
            if ("PENDING".equals(status) && expiry != null && expiry.isBefore(clock.instant())) status = "EXPIRED";
            return new InviteView(rs.getObject("id", UUID.class), rs.getString("display_name"), rs.getString("email"),
                    rs.getString("role_template"), clients, rs.getString("account_status"), status, expiry, null,
                    rs.getString("email_delivery_status"));
        }).list();
    }

    @Transactional
    public void cancel(Actor actor, UUID id) {
        authz.requireAdmin(actor, "team.invite");
        int changed = jdbc.sql("""
                UPDATE team_invites SET invite_status='CANCELLED',
                updated_at=now() WHERE id=:id AND organization_id=:org AND invite_status IN ('PENDING','IN_PROGRESS')""")
                .param("id", id).param("org", actor.organizationId()).update();
        if (changed != 1) throw ApiException.notFound();
        event(actor, id, "invite.cancelled", "Convite cancelado.");
    }

    /** Substitui o convite em uma transação; o segredo anterior deixa de validar no mesmo commit. */
    @Transactional
    public InviteView replace(Actor actor, UUID id) {
        authz.requireAdmin(actor, "team.invite");
        var current = jdbc.sql("""
                SELECT display_name, email, role_template, clients::text AS clients, account_status, invite_status, organization_id
                  FROM team_invites WHERE id=:id AND organization_id=:org FOR UPDATE
                """).param("id", id).param("org", actor.organizationId()).query((rs, n) -> new Object[] {
                    rs.getString("display_name"), rs.getString("email"), rs.getString("role_template"),
                    rs.getString("clients"), rs.getString("account_status"), rs.getString("invite_status"),
                    rs.getObject("organization_id", UUID.class)
                }).optional().orElseThrow(ApiException::notFound);
        String status = (String) current[5];
        if (!"PENDING".equals(status) && !"IN_PROGRESS".equals(status)) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Só é possível reenviar um convite ainda não concluído.");
        }
        byte[] tokenBytes = new byte[32];
        random.nextBytes(tokenBytes);
        String token = Base64.getUrlEncoder().withoutPadding().encodeToString(tokenBytes);
        Instant expires = clock.instant().plus(VALIDITY);
        String email = (String) current[1];
        String delivery = email == null ? "NOT_REQUESTED" : (emailSender.configured() ? "QUEUED" : "NOT_CONFIGURED");
        jdbc.sql("""
                UPDATE team_invites SET token_hash=:hash, invite_status='PENDING', expires_at=:expires,
                       email_delivery_status=:delivery, updated_at=now() WHERE id=:id
                """).param("hash", sha256(token)).param("expires", Timestamp.from(expires)).param("delivery", delivery).param("id", id).update();
        event(actor, id, "invite.replaced", "Convite substituído; o anterior foi invalidado.");
        String json = (String) current[3];
        List<String> clients = json == null || json.equals("[]") ? List.of()
                : java.util.Arrays.stream(json.replace("[", "").replace("]", "").replace("\"", "").split(","))
                    .filter(s -> !s.isBlank()).toList();
        String link = inviteLink(token);
        if ("QUEUED".equals(delivery)) publishEmail(id, email, (String) current[0], (UUID) current[6], link);
        return new InviteView(id, (String) current[0], email, (String) current[2], clients,
                (String) current[4], "PENDING", expires, link, delivery);
    }

    /** Conteúdo mínimo da etapa pública de boas-vindas. Nunca devolve e-mail, perfil ou dados da operação. */
    @Transactional
    public Landing inspect(String rawToken) {
        if (rawToken == null || !rawToken.matches("[A-Za-z0-9_-]{43}")) {
            return new Landing("UNAVAILABLE", null, null);
        }
        byte[] hash = sha256(rawToken);
        var row = jdbc.sql("""
                SELECT i.id, i.display_name, i.invite_status, i.expires_at, o.name AS organization_name
                  FROM team_invites i JOIN organizations o ON o.id=i.organization_id
                 WHERE i.token_hash=:hash FOR UPDATE OF i
                """).param("hash", hash).query((rs, n) -> new Object[] {
                    rs.getObject("id", UUID.class), rs.getString("display_name"), rs.getString("invite_status"),
                    rs.getTimestamp("expires_at") == null ? null : rs.getTimestamp("expires_at").toInstant(),
                    rs.getString("organization_name")
                }).optional();
        if (row.isEmpty()) return new Landing("UNAVAILABLE", null, null);
        Object[] v = row.get();
        String status = (String) v[2];
        if ("COMPLETED".equals(status)) return new Landing("USED", null, null);
        if ("CANCELLED".equals(status)) return new Landing("CANCELLED", null, null);
        Instant expires = (Instant) v[3];
        if (expires == null || !expires.isAfter(clock.instant())) {
            jdbc.sql("UPDATE team_invites SET invite_status='EXPIRED', updated_at=now() WHERE id=:id AND invite_status IN ('PENDING','IN_PROGRESS')")
                    .param("id", v[0]).update();
            return new Landing("EXPIRED", null, null);
        }
        if (!"PENDING".equals(status) && !"IN_PROGRESS".equals(status)) {
            return new Landing("UNAVAILABLE", null, null);
        }
        return new Landing("IN_PROGRESS".equals(status) ? "IN_PROGRESS" : "READY", (String) v[4], (String) v[1]);
    }

    /** Cria a identidade individual e dispara verificação pelo SMTP do Keycloak, se configurado. */
    @Transactional
    public StartResult start(String rawToken, String confirmedName, String email, String password, String confirmation) {
        if (rawToken == null || !rawToken.matches("[A-Za-z0-9_-]{43}")) throw new ApiException(ErrorCode.INVALID_TRANSITION, "Convite indisponível.");
        if (confirmedName == null || confirmedName.isBlank() || confirmedName.length() > 160
                || email == null || !email.matches("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$")
                || password == null || password.length() < 12 || password.length() > 128 || !password.equals(confirmation))
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Confira nome, e-mail e senha (mínimo de 12 caracteres e confirmação igual).");
        if (identityProvider == null || !identityProvider.configured())
            throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE, "Provedor de identidade não configurado. Peça ao patrão para concluir a configuração.");
        var row = jdbc.sql("SELECT id,display_name,email,invite_status,expires_at,account_status FROM team_invites WHERE token_hash=:hash FOR UPDATE")
                .param("hash", sha256(rawToken)).query((rs,n) -> new Object[]{rs.getObject(1,UUID.class),rs.getString(2),rs.getString(3),rs.getString(4),rs.getTimestamp(5).toInstant(),rs.getString(6)})
                .optional().orElseThrow(() -> new ApiException(ErrorCode.INVALID_TRANSITION, "Convite indisponível."));
        if (!List.of("PENDING","IN_PROGRESS").contains(row[3]) || !((Instant) row[4]).isAfter(clock.instant()))
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Convite expirado, cancelado ou já utilizado.");
        String expected = (String) row[2];
        String normalized = email.strip().toLowerCase();
        if (expected != null && !expected.equalsIgnoreCase(normalized)) throw new ApiException(ErrorCode.FORBIDDEN, "Use o e-mail definido no convite.");
        if (!((String) row[1]).equalsIgnoreCase(confirmedName.strip())) throw new ApiException(ErrorCode.VALIDATION_ERROR, "O nome não corresponde ao convite.");
        FirstAccessIdentityProvider.Registration registration;
        try {
            registration = identityProvider.register(normalized, confirmedName.strip(), row[0].toString(), password);
        } catch (IdentityProvisioner.Unavailable unavailable) {
            throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE,
                    "Não foi possível configurar a conta ou o envio de verificação. Tente novamente.");
        }
        if (registration.existing()) {
            jdbc.sql("UPDATE team_invites SET email=COALESCE(email,:email),account_status='AWAITING_APPROVAL',invite_status='IN_PROGRESS',updated_at=now() WHERE id=:id")
                    .param("email", normalized).param("id", row[0]).update();
            jdbc.sql("INSERT INTO team_invite_events(id,invite_id,organization_id,actor_user_id,action,origin,details) SELECT :id,:invite,organization_id,NULL,'first_access.started','api',jsonb_build_object('provider','existing_account') FROM team_invites WHERE id=:invite")
                    .param("id", Ids.newId()).param("invite", row[0]).update();
            return new StartResult("EXISTING_ACCOUNT_LOGIN_REQUIRED");
        }
        if (expected == null) jdbc.sql("UPDATE team_invites SET email=:email,account_status='AWAITING_APPROVAL',updated_at=now() WHERE id=:id")
                .param("email", normalized).param("id", row[0]).update();
        jdbc.sql("UPDATE team_invites SET invite_status='IN_PROGRESS',idp_issuer=:issuer,idp_subject=:subject,updated_at=now() WHERE id=:id")
                .param("issuer", registration.issuer()).param("subject", registration.subject()).param("id", row[0]).update();
        try {
            identityProvider.sendVerification(registration.subject());
        } catch (IdentityProvisioner.Unavailable unavailable) {
            throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE,
                    "O serviço de verificação de e-mail não está configurado ou está indisponível. Tente novamente.");
        }
        jdbc.sql("INSERT INTO team_invite_events(id,invite_id,organization_id,actor_user_id,action,origin,details) SELECT :id,:invite,organization_id,NULL,'first_access.started','api',jsonb_build_object('provider','keycloak') FROM team_invites WHERE id=:invite")
                .param("id", Ids.newId()).param("invite", row[0]).update();
        return new StartResult("VERIFICATION_SENT");
    }

    /** Consome com lock de linha, somente depois de uma identidade autenticada e e-mail verificado. */
    @Transactional
    public String complete(String rawToken, IdentityProof identity) {
        if (identity == null || identity.subject() == null || !identity.email_verified())
            throw new ApiException(ErrorCode.FORBIDDEN, "Entre com uma conta e confirme o e-mail antes de continuar.");
        String email = identity.email();
        String issuer = identity.issuer();
        if (email == null || issuer == null) throw new ApiException(ErrorCode.FORBIDDEN, "A identidade não confirmou um e-mail verificado.");
        var row = jdbc.sql("""
                SELECT id, organization_id, branch_id, prepared_by, display_name, email, role_template, sector,
                       account_status, invite_status, expires_at, idp_issuer, idp_subject
                  FROM team_invites WHERE token_hash=:hash FOR UPDATE
                """).param("hash", sha256(rawToken == null ? "" : rawToken)).query((rs,n) -> new Object[] {
                    rs.getObject("id", UUID.class), rs.getObject("organization_id", UUID.class), rs.getObject("branch_id", UUID.class),
                    rs.getObject("prepared_by", UUID.class), rs.getString("display_name"), rs.getString("email"), rs.getString("role_template"),
                    rs.getString("sector"), rs.getString("account_status"), rs.getString("invite_status"),
                    rs.getTimestamp("expires_at").toInstant(), rs.getString("idp_issuer"), rs.getString("idp_subject")
                }).optional().orElseThrow(() -> new ApiException(ErrorCode.INVALID_TRANSITION, "Convite indisponível."));
        UUID invite = (UUID) row[0];
        if (!List.of("PENDING", "IN_PROGRESS").contains(row[9]) || !((Instant) row[10]).isAfter(clock.instant()))
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Este convite não pode mais ser concluído.");
        String boundEmail = (String) row[5];
        if (boundEmail == null || !boundEmail.equalsIgnoreCase(email))
            throw new ApiException(ErrorCode.FORBIDDEN, "Use o e-mail definido no convite.");
        if (row[11] != null && (!issuer.equals(row[11]) || !identity.subject().equals(row[12])))
            throw new ApiException(ErrorCode.FORBIDDEN, "Entre com a identidade vinculada a este convite.");
        UUID user = jdbc.sql("SELECT id FROM app_users WHERE issuer=:issuer AND external_subject=:sub")
                .param("issuer", issuer).param("sub", identity.subject()).query(UUID.class).optional().orElse(null);
        if (user == null) {
            user = Ids.newId();
            jdbc.sql("INSERT INTO app_users(id,issuer,external_subject,display_name,status) VALUES(:id,:issuer,:sub,:name,'ACTIVE')")
                    .param("id", user).param("issuer", issuer).param("sub", identity.subject()).param("name", row[4]).update();
        }
        UUID finalUser = user;
        UUID membership = jdbc.sql("SELECT id FROM memberships WHERE organization_id=:org AND user_id=:user")
                .param("org", row[1]).param("user", user).query(UUID.class).optional().orElse(null);
        if (membership == null) {
            membership = Ids.newId();
            boolean pending = "AWAITING_APPROVAL".equals(row[8]);
            jdbc.sql("""
                    INSERT INTO memberships(id,user_id,organization_id,branch_id,sector,role_template,is_admin,status,created_by)
                    VALUES(:id,:user,:org,:branch,:sector,:role,:admin,:status,:by)
                    """).param("id", membership).param("user", user).param("org", row[1]).param("branch", row[2])
                    .param("sector", row[7]).param("role", row[6]).param("admin", "ADMIN".equals(row[6]))
                    .param("status", pending ? "DISABLED" : "ACTIVE").param("by", row[3]).update();
            RoleTemplate template = RoleTemplate.valueOf((String) row[6]);
            String clients = "[" + template.clients().stream().sorted().map(c -> "\"" + c + "\"")
                    .reduce((a,b) -> a + "," + b).orElse("") + "]";
            jdbc.sql("INSERT INTO membership_clients(membership_id,client_id) SELECT :m, jsonb_array_elements_text(CAST(:c AS jsonb))")
                    .param("m", membership).param("c", clients).update();
            for (RoleTemplate.TemplateGrant grant : template.grants()) {
                jdbc.sql("INSERT INTO permission_grants(id,membership_id,resource,action,scope,effect,created_by) VALUES(:id,:m,:r,:a,:s,'ALLOW',:by)")
                        .param("id", Ids.newId()).param("m", membership).param("r", grant.resource()).param("a", grant.action())
                        .param("s", grant.scope().name()).param("by", row[3]).update();
            }
            UUID membershipForPolicy = membership;
            template.fields().forEach((field, effect) -> jdbc.sql("INSERT INTO field_policies(id,membership_id,field_class,effect,created_by) VALUES(:id,:m,:field,:effect,:by)")
                    .param("id", Ids.newId()).param("m", membershipForPolicy).param("field", field.key()).param("effect", effect.name()).param("by", row[3]).update());
        }
        UUID finalMembership = membership;
        jdbc.sql("""
                UPDATE team_invites SET invite_status='COMPLETED', account_status=CASE WHEN account_status='AWAITING_APPROVAL' THEN account_status ELSE 'ACTIVE' END,
                       idp_issuer=:issuer,idp_subject=:sub,app_user_id=:user,membership_id=:membership,completed_at=now(),updated_at=now()
                 WHERE id=:id
                """).param("issuer", issuer).param("sub", identity.subject()).param("user", finalUser)
                .param("membership", finalMembership).param("id", invite).update();
        jdbc.sql("INSERT INTO team_invite_events(id,invite_id,organization_id,actor_user_id,action,origin,details) VALUES(:id,:invite,:org,:actor,'first_access.completed','api',jsonb_build_object('approval_required',:pending))")
                .param("id", Ids.newId()).param("invite", invite).param("org", row[1]).param("actor", finalUser)
                .param("pending", "AWAITING_APPROVAL".equals(row[8])).update();
        return "AWAITING_APPROVAL".equals(row[8]) ? "AWAITING_APPROVAL" : "ACTIVE";
    }

    @Transactional
    public void approve(Actor actor, UUID inviteId) {
        authz.requireAdmin(actor, "team.invite");
        jdbc.sql("SELECT id FROM memberships WHERE organization_id=:org AND is_admin ORDER BY id FOR UPDATE")
                .param("org", actor.organizationId()).query(UUID.class).list();
        var r = jdbc.sql("SELECT app_user_id,membership_id,account_status,role_template,branch_id,sector,clients::text FROM team_invites WHERE id=:id AND organization_id=:org FOR UPDATE")
                .param("id", inviteId).param("org", actor.organizationId()).query((rs,n) -> new Object[]{rs.getObject(1,UUID.class),rs.getObject(2,UUID.class),rs.getString(3),rs.getString(4),rs.getObject(5,UUID.class),rs.getString(6),rs.getString(7)})
                .optional().orElseThrow(ApiException::notFound);
        if (!"AWAITING_APPROVAL".equals(r[2]) || r[0] == null || r[1] == null || actor.userId().equals(r[0]))
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Este primeiro acesso não está aguardando aprovação por outro patrão.");
        RoleTemplate template = RoleTemplate.valueOf((String) r[3]);
        jdbc.sql("UPDATE memberships SET status='ACTIVE',role_template=:role,is_admin=:admin,sector=:sector,branch_id=:branch,version=version+1,updated_at=now(),updated_by=:by WHERE id=:m")
                .param("role", template.name()).param("admin", template.admin()).param("sector", template.sector().name())
                .param("branch", r[4]).param("m", r[1]).param("by", actor.userId()).update();
        jdbc.sql("DELETE FROM membership_clients WHERE membership_id=:m").param("m", r[1]).update();
        for (String client : template.clients()) jdbc.sql("INSERT INTO membership_clients(membership_id,client_id) VALUES(:m,:client)")
                .param("m", r[1]).param("client", client).update();
        jdbc.sql("UPDATE permission_grants SET revoked_at=now(),revoked_by=:by WHERE membership_id=:m AND revoked_at IS NULL")
                .param("by", actor.userId()).param("m", r[1]).update();
        jdbc.sql("UPDATE field_policies SET revoked_at=now(),revoked_by=:by WHERE membership_id=:m AND revoked_at IS NULL")
                .param("by", actor.userId()).param("m", r[1]).update();
        if (!template.admin()) {
            for (RoleTemplate.TemplateGrant grant : template.grants()) jdbc.sql("INSERT INTO permission_grants(id,membership_id,resource,action,scope,effect,created_by) VALUES(:id,:m,:r,:a,:s,'ALLOW',:by)")
                    .param("id", Ids.newId()).param("m", r[1]).param("r", grant.resource()).param("a", grant.action())
                    .param("s", grant.scope().name()).param("by", actor.userId()).update();
            template.fields().forEach((field, effect) -> jdbc.sql("INSERT INTO field_policies(id,membership_id,field_class,effect,created_by) VALUES(:id,:m,:field,:effect,:by)")
                    .param("id", Ids.newId()).param("m", r[1]).param("field", field.key()).param("effect", effect.name()).param("by", actor.userId()).update());
        }
        jdbc.sql("UPDATE team_invites SET account_status='ACTIVE',approved_by=:by,approved_at=now(),updated_at=now() WHERE id=:id")
                .param("by", actor.userId()).param("id", inviteId).update();
        jdbc.sql("INSERT INTO team_invite_events(id,invite_id,organization_id,actor_user_id,action,origin,details) VALUES(:id,:invite,:org,:actor,'first_access.approved','api','{}'::jsonb)")
                .param("id", Ids.newId()).param("invite", inviteId).param("org", actor.organizationId()).param("actor", actor.userId()).update();
    }

    private void event(Actor actor, UUID id, String action, String detail) {
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER", actor.clientId(),
                action, "team_invite", id.toString(), "SUCCESS", null, java.util.Map.of("detail", detail), "api"));
        jdbc.sql("""
                INSERT INTO team_invite_events (id,invite_id,organization_id,actor_user_id,action,origin,details)
                VALUES (:event,:invite,:org,:actor,:action,'api',jsonb_build_object('detail',:detail))""")
                .param("event", Ids.newId()).param("invite", id).param("org", actor.organizationId())
                .param("actor", actor.userId()).param("action", action).param("detail", detail).update();
    }

    private static byte[] sha256(String value) {
        try { return MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.UTF_8)); }
        catch (java.security.NoSuchAlgorithmException e) { throw new IllegalStateException(e); }
    }

    private String inviteLink(String token) {
        String appUrl = webLogin.appUrl();
        if (appUrl == null || appUrl.isBlank()) throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE,
                "Endereço do site não configurado para montar o convite.");
        return java.net.URI.create(appUrl).resolve("/primeiro-acesso/#" + token).toString();
    }

    private void publishEmail(UUID id, String recipient, String name, UUID organizationId, String link) {
        String company = jdbc.sql("SELECT name FROM organizations WHERE id=:id")
                .param("id", organizationId).query(String.class).single();
        events.publishEvent(new TeamInviteEmailQueued(id, recipient, name, company, link));
    }
}
