package br.com.engenheiro.api.team;

import java.util.UUID;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

@Service
public class TeamInviteMailStatus {
    private final JdbcClient jdbc;
    public TeamInviteMailStatus(JdbcClient jdbc) { this.jdbc = jdbc; }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public void set(UUID id, String status) {
        jdbc.sql("UPDATE team_invites SET email_delivery_status=:status,updated_at=now() WHERE id=:id AND invite_status='PENDING'")
                .param("status", status).param("id", id).update();
    }
}
