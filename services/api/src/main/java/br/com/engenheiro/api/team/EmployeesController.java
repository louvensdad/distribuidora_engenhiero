package br.com.engenheiro.api.team;

import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.shared.web.IfMatch;
import java.net.URI;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.client.authentication.OAuth2AuthenticationToken;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** Cadastro de funcionários e cargos (ADR-027, pedido do responsável). */
@RestController
public class EmployeesController {
    private final EmployeeService employees;
    private final JobPositionService positions;
    private final TeamInviteService invites;

    public EmployeesController(EmployeeService employees, JobPositionService positions, TeamInviteService invites) {
        this.employees = employees;
        this.positions = positions;
        this.invites = invites;
    }

    public record InspectInvite(String token) { }
    public record CompleteInvite(String token) { }
    public record StartInvite(String token, String confirmed_name, String email, String password, String password_confirmation) { }

    @PostMapping("/api/v1/public/team-invites/inspect")
    public ResponseEntity<TeamInviteService.Landing> inspectInvite(@RequestBody InspectInvite body) {
        String token = body == null ? null : body.token();
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invites.inspect(token));
    }

    @PostMapping("/api/v1/public/team-invites/start")
    public ResponseEntity<TeamInviteService.StartResult> startInvite(@RequestBody StartInvite body) {
        var result = invites.start(body == null ? null : body.token(), body == null ? null : body.confirmed_name(),
                body == null ? null : body.email(), body == null ? null : body.password(), body == null ? null : body.password_confirmation());
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(result);
    }

    @PostMapping("/api/v1/public/team-invites/complete")
    public ResponseEntity<Map<String, String>> completeInvite(@RequestBody CompleteInvite body, Authentication authentication) {
        TeamInviteService.IdentityProof proof = proof(authentication);
        String status = invites.complete(body == null ? null : body.token(), proof);
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("status", status));
    }

    private static TeamInviteService.IdentityProof proof(Authentication authentication) {
        if (authentication instanceof JwtAuthenticationToken jwt) {
            var token = jwt.getToken();
            return new TeamInviteService.IdentityProof(token.getIssuer() == null ? null : token.getIssuer().toString(),
                    token.getSubject(), token.getClaimAsString("email"), Boolean.TRUE.equals(token.getClaim("email_verified")));
        }
        if (authentication instanceof OAuth2AuthenticationToken oauth && oauth.getPrincipal() instanceof OidcUser user) {
            var token = user.getIdToken();
            return new TeamInviteService.IdentityProof(token.getIssuer() == null ? null : token.getIssuer().toString(),
                    token.getSubject(), user.getEmail(), Boolean.TRUE.equals(user.getEmailVerified()));
        }
        throw new br.com.engenheiro.api.shared.web.ApiException(br.com.engenheiro.api.shared.web.ErrorCode.UNAUTHENTICATED,
                "Entre com sua conta para concluir o convite.");
    }

    // ---------- convites de acesso (conta permanece inativa até onboarding/aprovação) ----------
    @GetMapping("/api/v1/team/invites")
    public ResponseEntity<List<TeamInviteService.InviteView>> invites(Actor actor) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invites.list(actor));
    }

    @PostMapping("/api/v1/team/invites")
    public ResponseEntity<TeamInviteService.InviteView> createInvite(Actor actor,
            @RequestBody TeamInviteService.Draft body) {
        return ResponseEntity.status(201).cacheControl(CacheControl.noStore()).body(invites.create(actor, body));
    }

    @PostMapping("/api/v1/team/invites/{id}/cancel")
    public ResponseEntity<Void> cancelInvite(Actor actor, @PathVariable UUID id) {
        invites.cancel(actor, id);
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    @PostMapping("/api/v1/team/invites/{id}/replace")
    public ResponseEntity<TeamInviteService.InviteView> replaceInvite(Actor actor, @PathVariable UUID id) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invites.replace(actor, id));
    }

    @PostMapping("/api/v1/team/invites/{id}/approve")
    public ResponseEntity<Void> approveInvite(Actor actor, @PathVariable UUID id) {
        invites.approve(actor, id);
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    private static <T> ResponseEntity<T> ok(T body, long version) {
        return ResponseEntity.ok().eTag("\"" + version + "\"").cacheControl(CacheControl.noStore()).body(body);
    }

    // ---------- cargos ----------
    @GetMapping("/api/v1/job-positions")
    public ResponseEntity<Map<String, List<JobPositionService.PositionView>>> positions(Actor actor,
            @RequestParam(defaultValue = "false") boolean include_archived) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("items", positions.list(actor, include_archived)));
    }

    @PostMapping("/api/v1/job-positions")
    public ResponseEntity<JobPositionService.PositionView> createPosition(Actor actor, @RequestBody JobPositionService.Command body) {
        var v = positions.create(actor, body);
        return ResponseEntity.created(URI.create("/api/v1/job-positions/" + v.id())).eTag("\"" + v.version() + "\"").body(v);
    }

    @PutMapping("/api/v1/job-positions/{id}")
    public ResponseEntity<JobPositionService.PositionView> updatePosition(Actor actor, @PathVariable UUID id,
            @RequestHeader(value = "If-Match", required = false) String ifMatch, @RequestBody JobPositionService.Command body) {
        var v = positions.update(actor, id, IfMatch.version(ifMatch), body);
        return ok(v, v.version());
    }

    // ---------- funcionários ----------
    @GetMapping("/api/v1/employees")
    public ResponseEntity<EmployeeService.Page> list(Actor actor, @RequestParam(required = false) String q,
                                                     @RequestParam(required = false) String status,
                                                     @RequestParam(required = false) UUID job_position_id,
                                                     @RequestParam(defaultValue = "25") int limit,
                                                     @RequestParam(required = false) String cursor) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(employees.list(actor, q, status, job_position_id, limit, cursor));
    }

    @PostMapping("/api/v1/employees")
    public ResponseEntity<EmployeeService.EmployeeView> create(Actor actor, @RequestBody EmployeeService.Command body) {
        var v = employees.create(actor, body);
        return ResponseEntity.created(URI.create("/api/v1/employees/" + v.id())).eTag("\"" + v.version() + "\"")
                .cacheControl(CacheControl.noStore()).body(v);
    }

    @GetMapping("/api/v1/employees/{id}")
    public ResponseEntity<EmployeeService.EmployeeView> get(Actor actor, @PathVariable UUID id) {
        var v = employees.get(actor, id);
        return ok(v, v.version());
    }

    @PutMapping("/api/v1/employees/{id}")
    public ResponseEntity<EmployeeService.EmployeeView> update(Actor actor, @PathVariable UUID id,
            @RequestHeader(value = "If-Match", required = false) String ifMatch, @RequestBody EmployeeService.Command body) {
        var v = employees.update(actor, id, IfMatch.version(ifMatch), body);
        return ok(v, v.version());
    }

    @PostMapping("/api/v1/employees/{id}/termination")
    public ResponseEntity<EmployeeService.EmployeeView> terminate(Actor actor, @PathVariable UUID id,
            @RequestHeader(value = "If-Match", required = false) String ifMatch,
            @RequestBody(required = false) EmployeeService.TerminationCommand body) {
        var v = employees.terminate(actor, id, IfMatch.version(ifMatch), body);
        return ok(v, v.version());
    }

    @PostMapping("/api/v1/employees/{id}/access")
    public ResponseEntity<EmployeeService.AccessResult> grantAccess(Actor actor, @PathVariable UUID id,
            @RequestBody(required = false) EmployeeService.AccessCommand body) {
        // A senha temporária só existe nesta resposta: nunca em cache.
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(employees.grantAccess(actor, id, body));
    }

    @PostMapping("/api/v1/employees/{id}/account-link")
    public ResponseEntity<EmployeeService.EmployeeView> link(Actor actor, @PathVariable UUID id,
            @RequestBody(required = false) EmployeeService.LinkCommand body) {
        var v = employees.linkAccount(actor, id, body);
        return ok(v, v.version());
    }

    @GetMapping("/api/v1/employees/unlinked-accounts")
    public ResponseEntity<Map<String, Object>> unlinked(Actor actor) {
        var p = employees.provisioner();
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("items", employees.unlinkedAccounts(actor),
                "account_creation", p == null ? "NOT_CONFIGURED" : "CONFIGURED"));
    }
}
