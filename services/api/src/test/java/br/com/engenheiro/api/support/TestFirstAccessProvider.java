package br.com.engenheiro.api.support;

import br.com.engenheiro.api.team.FirstAccessIdentityProvider;
import br.com.engenheiro.api.team.IdentityProvisioner;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;

/** Provedor de teste do primeiro acesso: contas por e-mail (sub, convite de origem). Desligado por padrão. */
@Component
@Order(0)
public class TestFirstAccessProvider implements FirstAccessIdentityProvider {
    public static volatile boolean enabled = false;
    /** e-mail → {sub, inviteId ou "" para conta de outra origem} */
    public static final Map<String, String[]> ACCOUNTS = new ConcurrentHashMap<>();
    public static final AtomicInteger CREATED = new AtomicInteger();

    public static void reset() {
        enabled = false;
        ACCOUNTS.clear();
        CREATED.set(0);
        SECOND_FACTOR.clear();
        UNVERIFIED.clear();
    }

    /** Contas criadas com o e-mail NÃO verificado (empresa sem serviço de e-mail, ADR-041). */
    public static final java.util.Set<String> UNVERIFIED = ConcurrentHashMap.newKeySet();

    /** Conta que já existia no provedor (de outra origem). */
    public static String existing(String email) {
        String sub = UUID.randomUUID().toString();
        ACCOUNTS.put(email, new String[] {sub, ""});
        return sub;
    }

    @Override
    public boolean configured() {
        return enabled;
    }

    @Override
    public Optional<String> emailOf(String subject) {
        return ACCOUNTS.entrySet().stream().filter(e -> e.getValue()[0].equals(subject)).map(Map.Entry::getKey)
                .findFirst();
    }

    public static final java.util.Set<String> SECOND_FACTOR = ConcurrentHashMap.newKeySet();

    @Override
    public synchronized Created create(String email, boolean emailVerified, String displayName, String inviteId, String password,
                                       boolean requireSecondFactor) {
        if (requireSecondFactor) {
            SECOND_FACTOR.add(email);
        }
        if (password.length() < 12) {
            throw new PasswordRejected();
        }
        String[] cur = ACCOUNTS.get(email);
        if (cur != null) {
            if (cur[1].equals(inviteId)) {
                return new Created(TestJwt.ISSUER, cur[0]);
            }
            throw new IdentityProvisioner.UsernameTaken();
        }
        String sub = UUID.randomUUID().toString();
        ACCOUNTS.put(email, new String[] {sub, inviteId});
        if (!emailVerified) {
            UNVERIFIED.add(email);
        }
        CREATED.incrementAndGet();
        return new Created(TestJwt.ISSUER, sub);
    }
}
