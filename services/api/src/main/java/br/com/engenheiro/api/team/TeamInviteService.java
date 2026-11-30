package br.com.engenheiro.api.team;

import br.com.engenheiro.api.audit.AuditEntry;
import br.com.engenheiro.api.audit.AuditService;
import br.com.engenheiro.api.identityaccess.application.AccessAdministrationService;
import br.com.engenheiro.api.identityaccess.application.AccessPolicyCommand.GrantSpec;
import br.com.engenheiro.api.identityaccess.application.AuthorizationService;
import br.com.engenheiro.api.identityaccess.application.LoginSessionService;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.identityaccess.domain.RoleTemplate;
import br.com.engenheiro.api.shared.ids.Ids;
import br.com.engenheiro.api.shared.security.RecentAuthentication;
import br.com.engenheiro.api.shared.security.WebLoginProperties;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ApiProblem.FieldError;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.core.type.TypeReference;
import tools.jackson.databind.json.JsonMapper;

/**
 * Pré-cadastro, acesso preparado e convites (ADR-039), do lado do patrão. Só o hash do token fica no banco; o link
 * volta uma única vez (emissão/substituição). Situação do convite e da conta são separadas e o rótulo mostrado é
 * derivado das duas (sem combinações contraditórias). Todo patrão pode tudo aqui; mexer em convite de patrão exige
 * entrada recente.
 */
@Service
public class TeamInviteService {
    static final Duration VALIDITY = Duration.ofDays(7);
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private final JdbcClient jdbc;
    private final AuthorizationService authz;
    private final AccessAdministrationService access;
    private final AuditService audit;
    private final Clock clock;
    private final WebLoginProperties webLogin;
    private final TeamInviteEmailSender emailSender;
    private final ApplicationEventPublisher events;
    private final RecentAuthentication recentAuth;
    private final LoginSessionService loginSessions;
    private final SecureRandom random = new SecureRandom();

    public TeamInviteService(JdbcClient jdbc, AuthorizationService authz, AccessAdministrationService access,
                             AuditService audit, Clock clock, WebLoginProperties webLogin,
                             TeamInviteEmailSender emailSender, ApplicationEventPublisher events,
                             RecentAuthentication recentAuth, LoginSessionService loginSessions) {
        this.jdbc = jdbc;
        this.authz = authz;
        this.access = access;
        this.audit = audit;
        this.clock = clock;
        this.webLogin = webLogin;
        this.emailSender = emailSender;
        this.events = events;
        this.recentAuth = recentAuth;
        this.loginSessions = loginSessions;
    }

    /** Dados do formulário "Convidar pessoa" / "Editar pré-cadastro". Só o nome é obrigatório. */
    public record InviteRequest(String display_name, String email, String phone, String role_template, Boolean custom,
                                List<String> clients, UUID branch_id, List<GrantSpec> grants, Boolean issue) {
    }

    public record InviteView(UUID id, String display_name, String email, String phone, String role_template,
                             boolean custom, List<String> clients, UUID branch_id, String branch_name, String sector,
                             int access_version, String account_status, String invite_status, String status_label,
                             Instant expires_at, boolean approval_required, String email_delivery_status,
                             Instant completed_at, Instant approved_at, UUID user_id, String link) {
    }

    public record EventView(Instant at, String action, String actor_name, Map<String, Object> details) {
    }

    public record InviteDetail(InviteView invite, List<GrantSpec> grants, String confirmed_name, String confirmed_email,
                               String confirmed_phone, boolean email_verified, List<EventView> history) {
    }

    // ------------------------------------------------------------------ consulta

    @Transactional(readOnly = true)
    public List<InviteView> list(Actor actor) {
        authz.requireAdmin(actor, "team.invite");
        return jdbc.sql(SELECT + " WHERE i.organization_id = :org ORDER BY i.created_at DESC")
                .param("org", actor.organizationId()).query(this::view).list();
    }

    @Transactional(readOnly = true)
    public InviteDetail detail(Actor actor, UUID id) {
        authz.requireAdmin(actor, "team.invite");
        InviteView v = jdbc.sql(SELECT + " WHERE i.organization_id = :org AND i.id = :id")
                .param("org", actor.organizationId()).param("id", id).query(this::view).optional()
                .orElseThrow(ApiException::notFound);
        var extra = jdbc.sql("""
                        SELECT grants::text AS grants, confirmed_name, confirmed_email, confirmed_phone,
                               email_verified_at IS NOT NULL AS verified FROM team_invites WHERE id = :id""")
                .param("id", id).query((rs, n) -> new Object[] {rs.getString(1), rs.getString(2), rs.getString(3),
                        rs.getString(4), rs.getBoolean(5)}).single();
        List<EventView> history = jdbc.sql("""
                        SELECT e.created_at, e.action, u.display_name, e.details::text FROM team_invite_events e
                          LEFT JOIN app_users u ON u.id = e.actor_user_id
                         WHERE e.invite_id = :id ORDER BY e.created_at DESC, e.id DESC""")
                .param("id", id).query((rs, n) -> new EventView(rs.getTimestamp(1).toInstant(), rs.getString(2),
                        rs.getString(3), JSON.readValue(rs.getString(4), new TypeReference<Map<String, Object>>() { })))
                .list();
        return new InviteDetail(v, grantsOf((String) extra[0]), (String) extra[1], (String) extra[2],
                (String) extra[3], (Boolean) extra[4], history);
    }

    // ------------------------------------------------------------------ cadastro e edição

    @Transactional
    public InviteView create(Actor actor, InviteRequest req) {
        authz.requireAdmin(actor, "team.invite");
        Prepared p = prepare(actor, req, null);
        UUID id = Ids.newId();
        jdbc.sql("""
                        INSERT INTO team_invites (id, organization_id, branch_id, prepared_by, display_name, email,
                               phone, role_template, custom, clients, grants, sector, account_status)
                        VALUES (:id, :org, :branch, :by, :name, :email, :phone, :role, :custom, CAST(:clients AS jsonb),
                                CAST(:grants AS jsonb), :sector, :status)""")
                .param("id", id).param("org", actor.organizationId()).param("branch", p.branchId)
                .param("by", actor.userId()).param("name", p.name).param("email", p.email).param("phone", p.phone)
                .param("role", p.role()).param("custom", p.custom).param("clients", json(p.clients))
                .param("grants", p.grantsJson()).param("sector", p.sector())
                .param("status", p.complete() ? "AWAITING_FIRST_ACCESS" : "INCOMPLETE").update();
        record(actor, id, "preregistration.created", Map.of("name", p.name, "access", p.summary()));
        String link = null;
        if (p.complete() && !Boolean.FALSE.equals(req.issue())) {
            link = issueToken(actor, id, false);
        }
        return withLink(viewOf(actor, id), link);
    }

    /** Edita pré-cadastro ou acesso preparado ainda não ativo. Mudar o acesso invalida aprovações anteriores. */
    @Transactional
    public InviteView update(Actor actor, UUID id, int expectedVersion, InviteRequest req) {
        authz.requireAdmin(actor, "team.invite");
        Row cur = lock(actor, id);
        if (cur.accessVersion != expectedVersion) {
            throw new ApiException(ErrorCode.VERSION_CONFLICT, "O cadastro foi alterado por outra pessoa. Recarregue.");
        }
        if (List.of("ACTIVE", "BLOCKED").contains(cur.accountStatus)) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION,
                    "Conta já ativa ou bloqueada: altere o acesso pelo mapa de acessos da pessoa.");
        }
        if ("ADMIN".equals(cur.role)) {
            recentAuth.require("alterar o convite de um patrão");
        }
        Prepared p = prepare(actor, req, cur);
        boolean emailChanged = !java.util.Objects.equals(p.email, cur.email);
        String status = cur.accountStatus;
        if ("INCOMPLETE".equals(status) && p.complete()) {
            status = "AWAITING_FIRST_ACCESS";
        } else if (!p.complete() && !"AWAITING_APPROVAL".equals(status)) {
            status = "INCOMPLETE";
        }
        if (!p.complete() && "AWAITING_APPROVAL".equals(status)) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Defina perfil, aplicativos e unidade antes de aprovar.");
        }
        jdbc.sql("""
                        UPDATE team_invites SET display_name = :name, email = :email, phone = :phone, role_template = :role,
                               custom = :custom, clients = CAST(:clients AS jsonb), grants = CAST(:grants AS jsonb),
                               sector = :sector, branch_id = :branch, account_status = :status,
                               access_version = access_version + 1, approved_version = NULL,
                               email_verified_at = CASE WHEN :emailChanged THEN NULL ELSE email_verified_at END,
                               email_code_hash = CASE WHEN :emailChanged THEN NULL ELSE email_code_hash END,
                               invite_status = CASE WHEN :incomplete AND invite_status IN ('PENDING','IN_PROGRESS')
                                                    THEN 'CANCELLED' ELSE invite_status END,
                               updated_at = now()
                         WHERE id = :id""")
                .param("name", p.name).param("email", p.email).param("phone", p.phone).param("role", p.role())
                .param("custom", p.custom).param("clients", json(p.clients)).param("grants", p.grantsJson())
                .param("sector", p.sector()).param("branch", p.branchId).param("status", status)
                .param("emailChanged", emailChanged).param("incomplete", !p.complete()).param("id", id).update();
        Map<String, Object> changes = new LinkedHashMap<>();
        changes.put("before", cur.summary());
        changes.put("after", p.summary());
        if (emailChanged) {
            changes.put("recipient_changed", true);
        }
        record(actor, id, "invite.access_changed", changes);
        return viewOf(actor, id);
    }

    // ------------------------------------------------------------------ convite: emitir, substituir, cancelar

    /** Emite (pré-cadastro completo) ou substitui o convite: o token anterior deixa de valer no mesmo commit. */
    @Transactional
    public InviteView issue(Actor actor, UUID id) {
        authz.requireAdmin(actor, "team.invite");
        Row cur = lock(actor, id);
        if (cur.role == null || cur.clients.isEmpty() && !"ADMIN".equals(cur.role)) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR,
                    "Defina perfil, aplicativos e unidade antes de emitir o convite.");
        }
        if (!List.of("INCOMPLETE", "AWAITING_FIRST_ACCESS").contains(cur.accountStatus)
                || "COMPLETED".equals(cur.inviteStatus)) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Este primeiro acesso já foi concluído.");
        }
        if ("ADMIN".equals(cur.role)) {
            recentAuth.require("convidar um patrão");
        }
        String link = issueToken(actor, id, cur.inviteStatus != null);
        return withLink(viewOf(actor, id), link);
    }

    @Transactional
    public void cancel(Actor actor, UUID id) {
        authz.requireAdmin(actor, "team.invite");
        Row cur = lock(actor, id);
        if (!List.of("PENDING", "IN_PROGRESS").contains(cur.inviteStatus)) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Não há convite em aberto para cancelar.");
        }
        jdbc.sql("UPDATE team_invites SET invite_status = 'CANCELLED', updated_at = now() WHERE id = :id")
                .param("id", id).update();
        record(actor, id, "invite.cancelled", Map.of());
    }

    // ------------------------------------------------------------------ aprovação e recusa

    /**
     * Aprova o primeiro acesso concluído. {@code accessVersion} é a versão do acesso que o patrão conferiu na tela:
     * se o acesso preparado mudou depois, a aprovação é recusada (precisa conferir de novo).
     */
    @Transactional
    public InviteView approve(Actor actor, UUID id, Integer accessVersion) {
        authz.requireAdmin(actor, "team.invite");
        jdbc.sql("SELECT id FROM memberships WHERE organization_id = :org AND is_admin ORDER BY id FOR UPDATE")
                .param("org", actor.organizationId()).query(UUID.class).list();
        Row cur = lock(actor, id);
        if (!"AWAITING_APPROVAL".equals(cur.accountStatus) || cur.membershipId == null) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Este cadastro não está aguardando aprovação.");
        }
        if (actor.userId().equals(cur.userId)) {
            throw new ApiException(ErrorCode.FORBIDDEN, "Ninguém aprova o próprio acesso.");
        }
        if (accessVersion == null || accessVersion != cur.accessVersion) {
            throw new ApiException(ErrorCode.VERSION_CONFLICT,
                    "O acesso preparado mudou depois da sua conferência. Revise e aprove de novo.");
        }
        if ("ADMIN".equals(cur.role)) {
            recentAuth.require("aprovar um novo patrão");
        }
        RoleTemplate template = RoleTemplate.valueOf(cur.role);
        access.applyPrepared(cur.membershipId, template, cur.grants(template), new LinkedHashSet<>(cur.clients),
                actor.userId());
        jdbc.sql("""
                        UPDATE memberships SET status = 'ACTIVE', role_template = :role, is_admin = :admin, sector = :sector,
                               branch_id = :branch, version = version + 1, updated_at = now(), updated_by = :by
                         WHERE id = :m""")
                .param("role", template.name()).param("admin", template.admin()).param("sector", template.sector().name())
                .param("branch", cur.branchId).param("by", actor.userId()).param("m", cur.membershipId).update();
        jdbc.sql("""
                        UPDATE team_invites SET account_status = 'ACTIVE', approved_by = :by, approved_at = now(),
                               approved_version = access_version, updated_at = now() WHERE id = :id""")
                .param("by", actor.userId()).param("id", id).update();
        record(actor, id, "first_access.approved",
                Map.of("person", cur.userId.toString(), "access", cur.summary(), "access_version", cur.accessVersion));
        return viewOf(actor, id);
    }

    @Transactional
    public InviteView reject(Actor actor, UUID id, String reason) {
        authz.requireAdmin(actor, "team.invite");
        if (reason == null || reason.isBlank()) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Informe o motivo.",
                    List.of(new FieldError("reason", "Motivo obrigatório")));
        }
        Row cur = lock(actor, id);
        if (!"AWAITING_APPROVAL".equals(cur.accountStatus)) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Este cadastro não está aguardando aprovação.");
        }
        jdbc.sql("""
                        UPDATE team_invites SET account_status = 'BLOCKED', rejected_by = :by, rejected_at = now(),
                               updated_at = now() WHERE id = :id""").param("by", actor.userId()).param("id", id).update();
        if (cur.userId != null) {
            // A conta criada no primeiro acesso deixa de entrar (senha e Google) e as sessões caem.
            loginSessions.onStatusChanged(actor, cur.userId, false);
        }
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER", actor.clientId(),
                "first_access.rejected", "team_invite", id.toString(), "SUCCESS", reason.strip(),
                Map.of("person", String.valueOf(cur.userId)), "api"));
        event(actor.organizationId(), actor.userId(), id, "first_access.rejected", Map.of("reason", reason.strip()));
        return viewOf(actor, id);
    }

    // ------------------------------------------------------------------ apoio

    /** Acesso preparado validado. role == null → cadastro incompleto (sem acesso). */
    record Prepared(String name, String email, String phone, RoleTemplate template, boolean custom, List<String> clients,
                    UUID branchId, List<GrantSpec> grants) {
        boolean complete() {
            return template != null;
        }

        String role() {
            return template == null ? null : template.name();
        }

        String sector() {
            return template == null ? null : template.sector().name();
        }

        String grantsJson() {
            return custom ? JSON.writeValueAsString(grants) : null;
        }

        Map<String, Object> summary() {
            Map<String, Object> s = new LinkedHashMap<>();
            s.put("profile", template == null ? "INCOMPLETE" : custom ? "CUSTOM:" + template.name() : template.name());
            s.put("clients", clients);
            s.put("branch", String.valueOf(branchId));
            if (custom) {
                s.put("grants", grants.stream().map(g -> g.effect() + " " + g.resource() + "." + g.action() + "@"
                        + g.scope()).toList());
            }
            return s;
        }
    }

    private Prepared prepare(Actor actor, InviteRequest req, Row cur) {
        if (req == null || req.display_name() == null || req.display_name().isBlank()
                || req.display_name().strip().length() > 160) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Informe o nome da pessoa.",
                    List.of(new FieldError("display_name", "Nome obrigatório")));
        }
        String email = req.email() == null || req.email().isBlank() ? null : req.email().strip().toLowerCase();
        if (email != null && (email.length() > 254 || !email.matches("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$"))) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "E-mail inválido.",
                    List.of(new FieldError("email", "E-mail inválido")));
        }
        String phone = req.phone() == null || req.phone().isBlank() ? null : req.phone().strip();
        if (phone != null && !phone.matches("^[0-9 ()+.-]{8,20}$")) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Telefone inválido.",
                    List.of(new FieldError("phone", "Use só números, espaços, parênteses e traço")));
        }
        UUID branch = req.branch_id() != null ? req.branch_id() : cur != null ? cur.branchId : actor.branchId();
        Integer ok = jdbc.sql("SELECT count(*) FROM branches WHERE id = :b AND organization_id = :org AND status = 'ACTIVE'")
                .param("b", branch).param("org", actor.organizationId()).query(Integer.class).single();
        if (ok == 0) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Unidade inválida.",
                    List.of(new FieldError("branch_id", "Unidade inexistente ou inativa")));
        }
        if (req.role_template() == null || req.role_template().isBlank()) {
            return new Prepared(req.display_name().strip(), email, phone, null, false, List.of(), branch, List.of());
        }
        RoleTemplate template;
        try {
            template = RoleTemplate.valueOf(req.role_template());
        } catch (IllegalArgumentException e) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Perfil não reconhecido.",
                    List.of(new FieldError("role_template", "Perfil não reconhecido")));
        }
        if (template.admin()) {
            recentAuth.require("preparar o acesso de um patrão");
        }
        boolean custom = Boolean.TRUE.equals(req.custom());
        Set<String> clients = req.clients() == null || req.clients().isEmpty()
                ? (template.admin() ? Set.of() : template.clients()) : new LinkedHashSet<>(req.clients());
        List<GrantSpec> grants = access.validatePrepared(actor, template, custom, req.grants(), clients);
        List<String> finalClients = (template.admin() ? RoleTemplate.ADMIN.clients() : clients).stream().sorted().toList();
        return new Prepared(req.display_name().strip(), email, phone, template, custom && !template.admin(),
                finalClients, branch, grants);
    }

    private String issueToken(Actor actor, UUID id, boolean replacing) {
        byte[] bytes = new byte[32];
        random.nextBytes(bytes);
        String token = InviteTokens.encode(bytes);
        // O link anterior deixa de valer; guarda só o hash para a página dizer "link substituído".
        jdbc.sql("""
                        INSERT INTO team_invite_retired_tokens (token_hash, invite_id)
                        SELECT token_hash, id FROM team_invites WHERE id = :id AND token_hash IS NOT NULL
                        ON CONFLICT DO NOTHING""").param("id", id).update();
        String email = jdbc.sql("SELECT email FROM team_invites WHERE id = :id").param("id", id)
                .query(String.class).optional().orElse(null);
        String delivery = email == null ? "NOT_REQUESTED" : emailSender.configured() ? "QUEUED" : "NOT_CONFIGURED";
        // Link sem destinatário: quem receber pode iniciar o cadastro, então a ativação depende de aprovação.
        jdbc.sql("""
                        UPDATE team_invites SET token_hash = :hash, invite_status = 'PENDING', expires_at = :exp,
                               account_status = 'AWAITING_FIRST_ACCESS', email_delivery_status = :delivery,
                               approval_required = (role_template = 'ADMIN' OR email IS NULL),
                               email_code_hash = NULL, email_code_attempts = 0, updated_at = now()
                         WHERE id = :id""")
                .param("hash", sha256(token)).param("exp", Timestamp.from(clock.instant().plus(VALIDITY)))
                .param("delivery", delivery).param("id", id).update();
        record(actor, id, replacing ? "invite.replaced" : "invite.issued",
                Map.of("recipient", email == null ? "não definido" : "definido", "email", delivery));
        String link = link(token);
        if ("QUEUED".equals(delivery)) {
            var info = jdbc.sql("""
                            SELECT i.display_name, o.name FROM team_invites i JOIN organizations o ON o.id = i.organization_id
                             WHERE i.id = :id""").param("id", id)
                    .query((rs, n) -> new String[] {rs.getString(1), rs.getString(2)}).single();
            events.publishEvent(new TeamInviteEmailQueued(id, email, info[0], info[1], link));
        }
        return link;
    }

    private String link(String token) {
        String appUrl = webLogin.appUrl();
        if (appUrl == null || appUrl.isBlank()) {
            throw new ApiException(ErrorCode.INTEGRATION_UNAVAILABLE, "Endereço do site não configurado.");
        }
        // Token no fragmento: não vai ao servidor em requisições, referer ou logs HTTP.
        return java.net.URI.create(appUrl).resolve("/primeiro-acesso/#" + token).toString();
    }

    static byte[] sha256(String value) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.UTF_8));
        } catch (java.security.NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }

    private void record(Actor actor, UUID id, String action, Map<String, Object> changes) {
        audit.record(new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER", actor.clientId(),
                action, "team_invite", id.toString(), "SUCCESS", null, changes, "api"));
        event(actor.organizationId(), actor.userId(), id, action, changes);
    }

    void event(UUID org, UUID actorUser, UUID id, String action, Map<String, Object> details) {
        jdbc.sql("""
                        INSERT INTO team_invite_events (id, invite_id, organization_id, actor_user_id, action, origin, details)
                        VALUES (:e, :i, :org, :actor, :action, 'api', CAST(:d AS jsonb))""")
                .param("e", Ids.newId()).param("i", id).param("org", org).param("actor", actorUser)
                .param("action", action).param("d", JSON.writeValueAsString(details)).update();
    }

    private static String json(List<String> values) {
        return JSON.writeValueAsString(values);
    }

    static List<GrantSpec> grantsOf(String json) {
        return json == null ? List.of() : JSON.readValue(json, new TypeReference<List<GrantSpec>>() { });
    }

    private InviteView viewOf(Actor actor, UUID id) {
        return jdbc.sql(SELECT + " WHERE i.organization_id = :org AND i.id = :id").param("org", actor.organizationId())
                .param("id", id).query(this::view).single();
    }

    private static InviteView withLink(InviteView v, String link) {
        return new InviteView(v.id(), v.display_name(), v.email(), v.phone(), v.role_template(), v.custom(), v.clients(),
                v.branch_id(), v.branch_name(), v.sector(), v.access_version(), v.account_status(), v.invite_status(),
                v.status_label(), v.expires_at(), v.approval_required(), v.email_delivery_status(), v.completed_at(),
                v.approved_at(), v.user_id(), link);
    }

    /** Situação da conta considera o vínculo real (bloqueio depois da ativação) e o convite vencido na leitura. */
    private static final String SELECT = """
            SELECT i.id, i.display_name, i.email, i.phone, i.role_template, i.custom, i.clients::text AS clients,
                   i.branch_id, b.name AS branch_name, i.sector, i.access_version,
                   CASE WHEN i.account_status = 'ACTIVE' AND m.status = 'DISABLED' THEN 'BLOCKED'
                        WHEN i.account_status = 'BLOCKED' AND m.status = 'ACTIVE' THEN 'ACTIVE'
                        ELSE i.account_status END AS account_status,
                   CASE WHEN i.invite_status IN ('PENDING','IN_PROGRESS') AND i.expires_at <= now() THEN 'EXPIRED'
                        ELSE i.invite_status END AS invite_status,
                   i.expires_at, i.approval_required, i.email_delivery_status, i.completed_at, i.approved_at,
                   i.app_user_id
              FROM team_invites i
              JOIN branches b ON b.id = i.branch_id
              LEFT JOIN memberships m ON m.id = i.membership_id
            """;

    private InviteView view(ResultSet rs, int n) throws SQLException {
        String account = rs.getString("account_status");
        String invite = rs.getString("invite_status");
        return new InviteView(rs.getObject("id", UUID.class), rs.getString("display_name"), rs.getString("email"),
                rs.getString("phone"), rs.getString("role_template"), rs.getBoolean("custom"),
                JSON.readValue(rs.getString("clients"), new TypeReference<List<String>>() { }),
                rs.getObject("branch_id", UUID.class), rs.getString("branch_name"), rs.getString("sector"),
                rs.getInt("access_version"), account, invite, label(account, invite),
                rs.getTimestamp("expires_at") == null ? null : rs.getTimestamp("expires_at").toInstant(),
                rs.getBoolean("approval_required"), rs.getString("email_delivery_status"),
                rs.getTimestamp("completed_at") == null ? null : rs.getTimestamp("completed_at").toInstant(),
                rs.getTimestamp("approved_at") == null ? null : rs.getTimestamp("approved_at").toInstant(),
                rs.getObject("app_user_id", UUID.class), null);
    }

    /** Um só rótulo por combinação (conta prevalece; o convite detalha a espera do primeiro acesso). */
    static String label(String account, String invite) {
        return switch (account) {
            case "INCOMPLETE" -> "Cadastro incompleto";
            case "AWAITING_APPROVAL" -> "Aguardando aprovação";
            case "ACTIVE" -> "Ativo";
            case "BLOCKED" -> "Bloqueado";
            default -> invite == null ? "Convite não emitido" : switch (invite) {
                case "IN_PROGRESS" -> "Primeiro acesso em andamento";
                case "EXPIRED" -> "Convite expirado";
                case "CANCELLED" -> "Convite cancelado";
                default -> "Aguardando primeiro acesso";
            };
        };
    }

    // ------------------------------------------------------------------ linha travada

    record Row(UUID id, String name, String email, String role, boolean custom, List<String> clients, String grantsJson,
               UUID branchId, int accessVersion, String accountStatus, String inviteStatus, UUID userId,
               UUID membershipId) {
        List<GrantSpec> grants(RoleTemplate template) {
            if (template.admin()) {
                return List.of();
            }
            if (custom) {
                return grantsOf(grantsJson);
            }
            List<GrantSpec> out = new ArrayList<>();
            template.grants().forEach(g -> out.add(new GrantSpec(g.resource(), g.action(), g.scope(),
                    br.com.engenheiro.api.identityaccess.domain.Effect.ALLOW, null, null)));
            return out;
        }

        Map<String, Object> summary() {
            Map<String, Object> s = new LinkedHashMap<>();
            s.put("profile", role == null ? "INCOMPLETE" : custom ? "CUSTOM:" + role : role);
            s.put("clients", clients);
            s.put("branch", String.valueOf(branchId));
            return s;
        }
    }

    Row lock(Actor actor, UUID id) {
        return jdbc.sql("""
                        SELECT id, display_name, email, role_template, custom, clients::text, grants::text, branch_id,
                               access_version, account_status, invite_status, app_user_id, membership_id
                          FROM team_invites WHERE id = :id AND organization_id = :org FOR UPDATE""")
                .param("id", id).param("org", actor.organizationId())
                .query((rs, n) -> new Row(rs.getObject(1, UUID.class), rs.getString(2), rs.getString(3),
                        rs.getString(4), rs.getBoolean(5),
                        JSON.readValue(rs.getString(6), new TypeReference<List<String>>() { }), rs.getString(7),
                        rs.getObject(8, UUID.class), rs.getInt(9), rs.getString(10), rs.getString(11),
                        rs.getObject(12, UUID.class), rs.getObject(13, UUID.class)))
                .optional().orElseThrow(ApiException::notFound);
    }
}
