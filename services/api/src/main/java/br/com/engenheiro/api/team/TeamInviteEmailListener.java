package br.com.engenheiro.api.team;

import org.springframework.stereotype.Component;
import org.springframework.transaction.event.TransactionalEventListener;
import org.springframework.transaction.event.TransactionPhase;

@Component
public class TeamInviteEmailListener {
    private final TeamInviteEmailSender sender;
    private final TeamInviteMailStatus status;
    public TeamInviteEmailListener(TeamInviteEmailSender sender, TeamInviteMailStatus status) {
        this.sender = sender; this.status = status;
    }

    @TransactionalEventListener(phase = TransactionPhase.AFTER_COMMIT)
    public void send(TeamInviteEmailQueued event) {
        try {
            sender.send(event.recipient(), event.name(), event.company(), event.link());
            status.set(event.inviteId(), "SENT");
        } catch (RuntimeException failure) {
            // Não logar conteúdo da exceção: provedores podem incluir cabeçalhos/destinatários.
            status.set(event.inviteId(), "FAILED");
        }
    }
}
