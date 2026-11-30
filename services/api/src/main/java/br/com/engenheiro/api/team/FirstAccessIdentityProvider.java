package br.com.engenheiro.api.team;

import java.util.Optional;

/**
 * Provedor de identidade no primeiro acesso por convite (ADR-039). O e-mail já foi verificado pela API (código); a
 * senha vem da própria pessoa e só passa para o provedor — nunca é guardada nem registrada. Sem credencial de serviço
 * fica NÃO CONFIGURADO e o primeiro acesso para antes de criar qualquer conta.
 */
public interface FirstAccessIdentityProvider {
    boolean configured();

    /** E-mail registrado no provedor para a conta (conferido no servidor, não pelo token). */
    Optional<String> emailOf(String subject);

    /**
     * Cria a conta com a senha escolhida e o e-mail marcado como verificado; retoma com segurança uma criação cuja
     * resposta se perdeu (mesmo convite). Conta de outra origem com o mesmo e-mail → {@link
     * IdentityProvisioner.UsernameTaken} (nada é criado nem vinculado). Patrão nasce com a 2ª etapa obrigatória no
     * primeiro login (ADR-035). Devolve (emissor, sub).
     */
    Created create(String email, String displayName, String inviteId, String password, boolean requireSecondFactor);

    record Created(String issuer, String subject) {
    }

    /** O provedor recusou a senha pela política (tamanho, igual ao usuário…). */
    class PasswordRejected extends RuntimeException {
        public PasswordRejected() {
            super("senha recusada pela política");
        }
    }
}
