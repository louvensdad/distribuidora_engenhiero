package br.com.engenheiro.api.team;

import java.util.UUID;

/** Evento transitório after-commit. Evita toString deliberadamente para não expor token em logs. */
public final class TeamInviteEmailQueued {
    private final UUID inviteId;
    private final String recipient;
    private final String name;
    private final String company;
    private final String link;

    public TeamInviteEmailQueued(UUID inviteId, String recipient, String name, String company, String link) {
        this.inviteId = inviteId; this.recipient = recipient; this.name = name; this.company = company; this.link = link;
    }
    UUID inviteId() { return inviteId; }
    String recipient() { return recipient; }
    String name() { return name; }
    String company() { return company; }
    String link() { return link; }
    @Override public String toString() { return "TeamInviteEmailQueued[inviteId=" + inviteId + "]"; }
}
