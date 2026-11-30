package br.com.engenheiro.api.shared.security;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpSession;
import java.util.LinkedHashMap;
import java.util.Map;
import org.springframework.security.core.AuthenticationException;
import org.springframework.security.oauth2.client.web.OAuth2AuthorizationRequestResolver;
import org.springframework.security.oauth2.core.OAuth2AuthenticationException;
import org.springframework.security.oauth2.core.endpoint.OAuth2AuthorizationRequest;

/**
 * Login do site pelo BFF com as duas entradas do ADR-037, sem mudar o fluxo (Authorization Code + PKCE + state +
 * nonce do Spring Security):
 * - {@code ?idp=google}: vai direto ao Google pelo IdP da empresa ({@code kc_idp_hint}); a conta Google só entra se
 *   já estiver vinculada a um usuário interno;
 * - {@code ?vincular=google}: ação do IdP {@code idp_link} — a pessoa já autenticada (senha) liga a conta Google.
 * Só valores conhecidos passam; qualquer outro parâmetro é ignorado.
 */
final class SocialLoginRequests implements OAuth2AuthorizationRequestResolver {
    private static final String LINKING = SocialLoginRequests.class.getName() + ".linking";
    private final OAuth2AuthorizationRequestResolver delegate;

    SocialLoginRequests(OAuth2AuthorizationRequestResolver delegate) {
        this.delegate = delegate;
    }

    @Override
    public OAuth2AuthorizationRequest resolve(HttpServletRequest request) {
        return extra(request, delegate.resolve(request));
    }

    @Override
    public OAuth2AuthorizationRequest resolve(HttpServletRequest request, String clientRegistrationId) {
        return extra(request, delegate.resolve(request, clientRegistrationId));
    }

    private static OAuth2AuthorizationRequest extra(HttpServletRequest request, OAuth2AuthorizationRequest a) {
        if (a == null) {
            return null;
        }
        Map<String, Object> params = new LinkedHashMap<>(a.getAdditionalParameters());
        boolean link = "google".equals(request.getParameter("vincular"));
        if (link) {
            params.put("kc_action", "idp_link:google");
        } else if ("google".equals(request.getParameter("idp"))) {
            params.put("kc_idp_hint", "google");
        }
        request.getSession().setAttribute(LINKING, link);
        if (params.equals(a.getAdditionalParameters())) {
            return a;
        }
        return OAuth2AuthorizationRequest.from(a).additionalParameters(params).authorizationRequestUri((String) null).build();
    }

    /** A volta do IdP é de um vínculo iniciado em "Minha conta" (e não de uma entrada). */
    static boolean linking(HttpServletRequest request) {
        HttpSession s = request.getSession(false);
        return s != null && Boolean.TRUE.equals(s.getAttribute(LINKING));
    }

    /** Volta bem-sucedida do IdP: em vínculo, o IdP diz em kc_action_status se a pessoa concluiu ou cancelou. */
    static String linkOutcome(HttpServletRequest request) {
        String st = request.getParameter("kc_action_status");
        return st == null || "success".equals(st) ? "google" : "cancelled".equals(st) ? "cancelado" : "falhou";
    }

    /** Motivo curto para a tela: a pessoa cancelou no Google/IdP ou houve outro erro. */
    static String outcome(AuthenticationException ex) {
        if (ex instanceof OAuth2AuthenticationException o && "access_denied".equals(o.getError().getErrorCode())) {
            return "cancelado";
        }
        return "falhou";
    }
}
