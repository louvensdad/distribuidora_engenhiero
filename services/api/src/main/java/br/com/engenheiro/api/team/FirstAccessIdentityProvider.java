package br.com.engenheiro.api.team;

/** Integração explícita com o provedor de identidade para primeiro acesso por convite. */
public interface FirstAccessIdentityProvider {
    boolean configured();
    Registration register(String email, String displayName, String inviteId, String password);
    void sendVerification(String subject);
    record Registration(String issuer, String subject, boolean existing) { }
}
