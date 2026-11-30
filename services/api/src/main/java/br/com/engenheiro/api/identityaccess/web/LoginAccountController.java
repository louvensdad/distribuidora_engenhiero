package br.com.engenheiro.api.identityaccess.web;

import br.com.engenheiro.api.identityaccess.application.LoginSessionService;
import br.com.engenheiro.api.identityaccess.application.LoginSessionService.LoginMethods;
import br.com.engenheiro.api.identityaccess.application.LoginSessionService.SessionView;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.shared.security.ActorFilter;
import jakarta.servlet.http.HttpServletRequest;
import java.util.List;
import java.util.Map;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

/**
 * "Minha conta" (ADR-037): formas de entrada (senha, Google) e sessões/dispositivos da PRÓPRIA pessoa. Qualquer
 * usuário com vínculo ativo usa; não concede nem muda permissão. O vínculo com o Google é iniciado no IdP
 * (kc_action=idp_link) pelo site ou app, já autenticado; aqui só se confirma, desvincula e consulta.
 */
@RestController
public class LoginAccountController {
    private final LoginSessionService logins;

    public LoginAccountController(LoginSessionService logins) {
        this.logins = logins;
    }

    /** Público (antes do login): se o app mostra "Entrar com Google". */
    @GetMapping("/api/v1/login-options")
    public ResponseEntity<Map<String, String>> options() {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("google", logins.googleStatus()));
    }

    @GetMapping("/api/v1/me/login-methods")
    public ResponseEntity<LoginMethods> methods(Actor actor) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(logins.methods(actor));
    }

    @PostMapping("/api/v1/me/login-methods/{provider}/confirm-link")
    public LoginMethods confirmLink(Actor actor, @PathVariable String provider) {
        return logins.confirmLinked(actor, provider);
    }

    @PostMapping("/api/v1/me/login-methods/{provider}/unlink")
    public LoginMethods unlink(Actor actor, @PathVariable String provider) {
        return logins.unlink(actor, provider);
    }

    @GetMapping("/api/v1/me/sessions")
    public ResponseEntity<List<SessionView>> sessions(Actor actor, HttpServletRequest request) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(logins.sessions(actor, (String) request.getAttribute(ActorFilter.SESSION_ID_ATTRIBUTE)));
    }

    @PostMapping("/api/v1/me/sessions/{sessionId}/end")
    public ResponseEntity<Void> end(Actor actor, @PathVariable String sessionId) {
        logins.endSession(actor, sessionId);
        return ResponseEntity.noContent().build();
    }

    @PostMapping("/api/v1/me/sessions/end-others")
    public ResponseEntity<Map<String, Integer>> endOthers(Actor actor, HttpServletRequest request) {
        int n = logins.endOtherSessions(actor, (String) request.getAttribute(ActorFilter.SESSION_ID_ATTRIBUTE));
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("ended", n));
    }

    @PutMapping("/api/v1/me/profile")
    public LoginSessionService.Profile profile(Actor actor, @RequestBody LoginSessionService.Profile body) {
        return logins.updateProfile(actor, body == null ? null : body.display_name());
    }

    @PostMapping("/api/v1/me/sessions/end-all")
    public ResponseEntity<Void> endAll(Actor actor) {
        logins.endAllSessions(actor);
        return ResponseEntity.noContent().build();
    }
}
