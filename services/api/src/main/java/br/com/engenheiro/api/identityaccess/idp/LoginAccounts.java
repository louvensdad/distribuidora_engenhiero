package br.com.engenheiro.api.identityaccess.idp;

import java.time.Instant;
import java.util.List;

/**
 * Formas de entrada e sessões da conta no provedor de identidade da empresa (ADR-037). O provedor guarda o vínculo
 * com a conta social pelo alias + identificador estável do provedor externo (o "sub" do Google), nunca pelo e-mail.
 * Sem credencial de serviço fica NÃO CONFIGURADO: as telas mostram isso e nada é simulado.
 */
public interface LoginAccounts {
    String GOOGLE = "google";

    boolean configured();

    /** O provedor social está cadastrado e ligado no IdP (cliente OAuth do Google configurado). */
    boolean providerEnabled(String alias);

    /** Conta social ligada ao usuário interno: alias no IdP, sub do provedor externo e e-mail só para exibição. */
    record LinkedIdentity(String provider, String externalSubject, String email) {
    }

    List<LinkedIdentity> linked(String subject);

    /** Tem senha cadastrada no IdP (forma de entrada que sobra ao desvincular a conta social). */
    boolean hasPassword(String subject);

    void unlink(String subject, String provider);

    /** Sessão ativa no IdP; id é o mesmo do claim "sid" dos tokens. */
    record IdpSession(String id, String ipAddress, Instant started, Instant lastAccess, List<String> clients) {
    }

    List<IdpSession> sessions(String subject);

    void endSession(String sessionId);

    /** Encerra todas as sessões da conta no IdP (refresh tokens deixam de valer). */
    void endAllSessions(String subject);

    /** Bloqueio pelo patrão: a conta deixa de entrar por qualquer forma (senha ou Google). */
    void setEnabled(String subject, boolean enabled);

    /** Provedor fora do ar ou resposta inesperada: nada é dado como feito. */
    class Unavailable extends RuntimeException {
        public Unavailable(String msg) {
            super(msg);
        }
    }
}
