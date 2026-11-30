package br.com.engenheiro.api.support;

import br.com.engenheiro.api.identityaccess.idp.LoginAccounts;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;

/** IdP de teste para "Minha conta" (ADR-037): desligado por padrão (= NÃO CONFIGURADO). Estado por sub. */
@Component
@Order(0)
public class TestLoginAccounts implements LoginAccounts {
    public static volatile boolean enabled = false;
    public static volatile boolean googleEnabled = true;
    public static final Map<String, List<LinkedIdentity>> LINKS = new ConcurrentHashMap<>();
    public static final Set<String> WITHOUT_PASSWORD = ConcurrentHashMap.newKeySet();
    /** sub → sessões abertas no IdP. */
    public static final Map<String, List<IdpSession>> SESSIONS = new ConcurrentHashMap<>();
    public static final Set<String> DISABLED = ConcurrentHashMap.newKeySet();

    public static void reset() {
        enabled = false;
        googleEnabled = true;
        LINKS.clear();
        WITHOUT_PASSWORD.clear();
        SESSIONS.clear();
        DISABLED.clear();
    }

    public static void session(String subject, String sid, String client) {
        SESSIONS.computeIfAbsent(subject, k -> new ArrayList<>())
                .add(new IdpSession(sid, "10.0.0.1", Instant.now(), Instant.now(), List.of(client)));
    }

    @Override
    public boolean configured() {
        return enabled;
    }

    @Override
    public boolean providerEnabled(String alias) {
        return googleEnabled && GOOGLE.equals(alias);
    }

    @Override
    public List<LinkedIdentity> linked(String subject) {
        return List.copyOf(LINKS.getOrDefault(subject, List.of()));
    }

    @Override
    public boolean hasPassword(String subject) {
        return !WITHOUT_PASSWORD.contains(subject);
    }

    @Override
    public void unlink(String subject, String provider) {
        LINKS.computeIfPresent(subject, (k, v) -> v.stream().filter(l -> !l.provider().equals(provider)).toList());
    }

    @Override
    public List<IdpSession> sessions(String subject) {
        return List.copyOf(SESSIONS.getOrDefault(subject, List.of()));
    }

    @Override
    public void endSession(String sessionId) {
        SESSIONS.replaceAll((k, v) -> v.stream().filter(s -> !s.id().equals(sessionId)).toList());
    }

    @Override
    public void endAllSessions(String subject) {
        SESSIONS.remove(subject);
    }

    @Override
    public void setEnabled(String subject, boolean on) {
        if (on) {
            DISABLED.remove(subject);
        } else {
            DISABLED.add(subject);
        }
    }
}
