package br.com.engenheiro.api.team;

import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.util.List;
import java.util.UUID;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.client.authentication.OAuth2AuthenticationToken;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RestController;

/**
 * Convites e primeiro acesso (ADR-039). /api/v1/team/invites*: só patrão. /api/v1/public/team-invites/*: página
 * pública do link — o token vai no corpo (nunca na URL) e cada resposta é no-store. complete-existing exige login.
 */
@RestController
public class TeamInviteController {
    private final TeamInviteService invites;
    private final FirstAccessService firstAccess;

    public TeamInviteController(TeamInviteService invites, FirstAccessService firstAccess) {
        this.invites = invites;
        this.firstAccess = firstAccess;
    }

    private static <T> ResponseEntity<T> noStore(T body) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body);
    }

    // ------------------------------------------------------------------ patrão

    @GetMapping("/api/v1/team/invites")
    public ResponseEntity<List<TeamInviteService.InviteView>> list(Actor actor) {
        return noStore(invites.list(actor));
    }

    @GetMapping("/api/v1/team/invites/{id}")
    public ResponseEntity<TeamInviteService.InviteDetail> detail(Actor actor, @PathVariable UUID id) {
        return noStore(invites.detail(actor, id));
    }

    @PostMapping("/api/v1/team/invites")
    public ResponseEntity<TeamInviteService.InviteView> create(Actor actor, @RequestBody TeamInviteService.InviteRequest body) {
        return ResponseEntity.status(201).cacheControl(CacheControl.noStore()).body(invites.create(actor, body));
    }

    @PutMapping("/api/v1/team/invites/{id}")
    public ResponseEntity<TeamInviteService.InviteView> update(Actor actor, @PathVariable UUID id,
            @RequestHeader(value = "If-Match", required = false) String ifMatch,
            @RequestBody TeamInviteService.InviteRequest body) {
        return noStore(invites.update(actor, id, version(ifMatch), body));
    }

    @PostMapping("/api/v1/team/invites/{id}/issue")
    public ResponseEntity<TeamInviteService.InviteView> issue(Actor actor, @PathVariable UUID id) {
        return noStore(invites.issue(actor, id));
    }

    @PostMapping("/api/v1/team/invites/{id}/cancel")
    public ResponseEntity<Void> cancel(Actor actor, @PathVariable UUID id) {
        invites.cancel(actor, id);
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    public record Approval(Integer access_version) {
    }

    @PostMapping("/api/v1/team/invites/{id}/approve")
    public ResponseEntity<TeamInviteService.InviteView> approve(Actor actor, @PathVariable UUID id,
                                                               @RequestBody Approval body) {
        return noStore(invites.approve(actor, id, body == null ? null : body.access_version()));
    }

    public record Rejection(String reason) {
    }

    @PostMapping("/api/v1/team/invites/{id}/reject")
    public ResponseEntity<TeamInviteService.InviteView> reject(Actor actor, @PathVariable UUID id,
                                                              @RequestBody Rejection body) {
        return noStore(invites.reject(actor, id, body == null ? null : body.reason()));
    }

    private static int version(String ifMatch) {
        try {
            return Integer.parseInt(ifMatch == null ? "" : ifMatch.replace("\"", "").replace("W/", "").strip());
        } catch (NumberFormatException e) {
            throw new ApiException(ErrorCode.VERSION_CONFLICT, "Informe a versão (If-Match) do cadastro que você editou.");
        }
    }

    // ------------------------------------------------------------------ página pública do link

    public record TokenBody(String token) {
    }

    public record DataBody(String token, String name, String email, String phone, Boolean privacy_accepted) {
    }

    public record CodeBody(String token, String code) {
    }

    public record PasswordBody(String token, String password, String password_confirmation) {
    }

    @PostMapping("/api/v1/public/team-invites/inspect")
    public ResponseEntity<FirstAccessService.Landing> inspect(@RequestBody TokenBody body) {
        return noStore(firstAccess.inspect(body == null ? null : body.token()));
    }

    @PostMapping("/api/v1/public/team-invites/data")
    public ResponseEntity<FirstAccessService.Landing> data(@RequestBody DataBody b) {
        if (b == null) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Dados ausentes.");
        }
        return noStore(firstAccess.confirmData(b.token(), b.name(), b.email(), b.phone(), b.privacy_accepted()));
    }

    @PostMapping("/api/v1/public/team-invites/resend-code")
    public ResponseEntity<FirstAccessService.Landing> resend(@RequestBody TokenBody body) {
        return noStore(firstAccess.resendCode(body == null ? null : body.token()));
    }

    @PostMapping("/api/v1/public/team-invites/verify-email")
    public ResponseEntity<FirstAccessService.Landing> verify(@RequestBody CodeBody b) {
        return noStore(firstAccess.verifyEmail(b == null ? null : b.token(), b == null ? null : b.code()));
    }

    @PostMapping("/api/v1/public/team-invites/summary")
    public ResponseEntity<FirstAccessService.Summary> summary(@RequestBody TokenBody body) {
        return noStore(firstAccess.summary(body == null ? null : body.token()));
    }

    @PostMapping("/api/v1/public/team-invites/complete")
    public ResponseEntity<FirstAccessService.Result> complete(@RequestBody PasswordBody b) {
        return noStore(firstAccess.complete(b == null ? null : b.token(), b == null ? null : b.password(),
                b == null ? null : b.password_confirmation()));
    }

    /** Conta já existente: a pessoa entrou com ela (site ou app) e conclui o convite autenticada. */
    @PostMapping("/api/v1/public/team-invites/complete-existing")
    public ResponseEntity<FirstAccessService.Result> completeExisting(@RequestBody TokenBody body, Authentication auth) {
        String[] id = identity(auth);
        return noStore(firstAccess.completeExisting(body == null ? null : body.token(), id[0], id[1]));
    }

    private static String[] identity(Authentication auth) {
        if (auth instanceof JwtAuthenticationToken jwt && jwt.getToken().getIssuer() != null) {
            return new String[] {jwt.getToken().getIssuer().toString(), jwt.getToken().getSubject()};
        }
        if (auth instanceof OAuth2AuthenticationToken o && o.getPrincipal() instanceof OidcUser u && u.getIssuer() != null) {
            return new String[] {u.getIssuer().toString(), u.getSubject()};
        }
        throw new ApiException(ErrorCode.UNAUTHENTICATED, "Entre com sua conta para concluir o convite.");
    }
}
