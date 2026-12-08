package br.com.engenheiro.api.chat;

import br.com.engenheiro.api.audit.AuditEntry;
import br.com.engenheiro.api.audit.AuditService;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.shared.ids.Ids;
import br.com.engenheiro.api.shared.values.Text;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ApiProblem.FieldError;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.time.OffsetDateTime;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * Chat interno (ADR-051): o patrão (administrador) conversa com qualquer pessoa ativa da empresa; quem não é
 * administrador conversa só com administradores. Mensagem do tipo pedido pede "Recebi" de quem recebe. Envio e
 * confirmação são auditados (histórico do patrão) e mexem na marca de mudanças, então o outro aparelho atualiza sozinho.
 * O texto fica só na conversa, nunca no registro de auditoria.
 */
@Service
public class ChatService {
    private final JdbcClient jdbc;
    private final AuditService audit;

    public ChatService(JdbcClient jdbc, AuditService audit) {
        this.jdbc = jdbc;
        this.audit = audit;
    }

    public record Contact(UUID id, String name, String role, String sector, boolean admin, long unread,
                          String last_message, OffsetDateTime last_at, long pending_acks) {
    }

    public record MessageView(UUID id, UUID sender_id, String sender_name, UUID recipient_id, String kind, String body,
                              UUID order_id, OffsetDateTime created_at, OffsetDateTime read_at,
                              OffsetDateTime acknowledged_at, boolean mine) {
    }

    public record SendCommand(UUID to, String body, String kind, UUID order_id) {
    }

    public record Summary(long unread, long pending_acks) {
    }

    record Person(UUID id, String name, String role, String sector, boolean admin) {
    }

    /** Pessoas com quem posso conversar: patrão vê todos os ativos; os demais, só os administradores. */
    @Transactional(readOnly = true)
    public List<Contact> contacts(Actor actor) {
        return jdbc.sql("""
                        SELECT u.id, u.display_name AS name, m.role_template AS role, m.sector, m.is_admin AS admin,
                               (SELECT count(*) FROM chat_messages c WHERE c.organization_id = :o AND c.sender_id = u.id
                                   AND c.recipient_id = :me AND c.read_at IS NULL) AS unread,
                               (SELECT c.body FROM chat_messages c WHERE c.organization_id = :o
                                   AND ((c.sender_id = u.id AND c.recipient_id = :me) OR (c.sender_id = :me AND c.recipient_id = u.id))
                                   ORDER BY c.created_at DESC LIMIT 1) AS last_message,
                               (SELECT max(c.created_at) FROM chat_messages c WHERE c.organization_id = :o
                                   AND ((c.sender_id = u.id AND c.recipient_id = :me) OR (c.sender_id = :me AND c.recipient_id = u.id))) AS last_at,
                               (SELECT count(*) FROM chat_messages c WHERE c.organization_id = :o AND c.kind = 'ORDER'
                                   AND c.acknowledged_at IS NULL
                                   AND ((c.sender_id = u.id AND c.recipient_id = :me) OR (c.sender_id = :me AND c.recipient_id = u.id))) AS pending_acks
                          FROM memberships m JOIN app_users u ON u.id = m.user_id
                         WHERE m.organization_id = :o AND m.status = 'ACTIVE' AND u.status = 'ACTIVE' AND u.id <> :me
                           AND (:admin OR m.is_admin)
                         ORDER BY last_at DESC NULLS LAST, u.display_name
                        """)
                .param("o", actor.organizationId()).param("me", actor.userId()).param("admin", actor.admin())
                .query(Contact.class).list();
    }

    @Transactional(readOnly = true)
    public Summary summary(Actor actor) {
        long unread = jdbc.sql("SELECT count(*) FROM chat_messages WHERE organization_id = :o AND recipient_id = :me AND read_at IS NULL")
                .param("o", actor.organizationId()).param("me", actor.userId()).query(Long.class).single();
        long acks = jdbc.sql("""
                        SELECT count(*) FROM chat_messages WHERE organization_id = :o AND recipient_id = :me
                           AND kind = 'ORDER' AND acknowledged_at IS NULL
                        """).param("o", actor.organizationId()).param("me", actor.userId()).query(Long.class).single();
        return new Summary(unread, acks);
    }

    /** Conversa com uma pessoa (mais novas por último); marca como lidas as que chegaram para mim. */
    @Transactional
    public List<MessageView> thread(Actor actor, UUID with, int limit) {
        Person other = allowed(actor, with);
        int n = Math.max(1, Math.min(limit, 200));
        int marked = jdbc.sql("""
                        UPDATE chat_messages SET read_at = clock_timestamp()
                         WHERE organization_id = :o AND sender_id = :w AND recipient_id = :me AND read_at IS NULL
                        """).param("o", actor.organizationId()).param("w", other.id()).param("me", actor.userId()).update();
        if (marked > 0) {
            audit.record(entry(actor, "chat.read", other.id(), Map.of("messages", marked)));
        }
        List<MessageView> list = jdbc.sql("""
                        SELECT c.id, c.sender_id, s.display_name AS sender_name, c.recipient_id, c.kind, c.body, c.order_id,
                               c.created_at, c.read_at, c.acknowledged_at, (c.sender_id = :me) AS mine
                          FROM chat_messages c JOIN app_users s ON s.id = c.sender_id
                         WHERE c.organization_id = :o
                           AND ((c.sender_id = :w AND c.recipient_id = :me) OR (c.sender_id = :me AND c.recipient_id = :w))
                         ORDER BY c.created_at DESC, c.id DESC LIMIT :n
                        """).param("o", actor.organizationId()).param("w", other.id()).param("me", actor.userId())
                .param("n", n).query(MessageView.class).list();
        return list.reversed();
    }

    @Transactional
    public MessageView send(Actor actor, SendCommand cmd) {
        if (cmd == null || cmd.to() == null) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Escolha para quem mandar.",
                    List.of(new FieldError("to", "Obrigatório")));
        }
        Person other = allowed(actor, cmd.to());
        String body = Text.trim(cmd.body());
        String kind = cmd.kind() == null ? "TEXT" : cmd.kind();
        List<FieldError> errors = new java.util.ArrayList<>();
        if (body == null) {
            errors.add(new FieldError("body", "Escreva a mensagem"));
        } else if (body.length() > 2000) {
            errors.add(new FieldError("body", "Até 2000 caracteres"));
        }
        if (!kind.equals("TEXT") && !kind.equals("ORDER")) {
            errors.add(new FieldError("kind", "Use TEXT ou ORDER"));
        }
        if (cmd.order_id() != null && jdbc.sql("SELECT count(*) FROM orders WHERE id = :id AND organization_id = :o")
                .param("id", cmd.order_id()).param("o", actor.organizationId()).query(Long.class).single() == 0) {
            errors.add(new FieldError("order_id", "Pedido não encontrado"));
        }
        if (!errors.isEmpty()) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija a mensagem.", errors);
        }
        UUID id = Ids.newId();
        jdbc.sql("""
                        INSERT INTO chat_messages (id, organization_id, sender_id, recipient_id, kind, body, order_id)
                        VALUES (:id, :o, :s, :r, :k, :b, :ord)
                        """).param("id", id).param("o", actor.organizationId()).param("s", actor.userId())
                .param("r", other.id()).param("k", kind).param("b", body).param("ord", cmd.order_id()).update();
        Map<String, Object> changes = new HashMap<>();
        changes.put("to", other.name());
        changes.put("kind", kind);
        changes.put("chars", body.length());
        audit.record(entry(actor, kind.equals("ORDER") ? "chat.order_sent" : "chat.sent", id, changes));
        return find(actor, id);
    }

    /** "Recebi": só quem recebeu um pedido pelo chat confirma; confirmar de novo não muda a hora. */
    @Transactional
    public MessageView acknowledge(Actor actor, UUID id) {
        record M(UUID recipientId, String kind, OffsetDateTime acknowledgedAt, UUID senderId) {
        }
        M m = jdbc.sql("""
                        SELECT recipient_id, kind, acknowledged_at, sender_id FROM chat_messages
                         WHERE id = :id AND organization_id = :o AND (recipient_id = :me OR sender_id = :me) FOR UPDATE
                        """).param("id", id).param("o", actor.organizationId()).param("me", actor.userId())
                .query(M.class).optional().orElseThrow(ApiException::notFound);
        if (!m.recipientId().equals(actor.userId()) || !m.kind().equals("ORDER")) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Só quem recebeu o pedido confirma o recebimento.");
        }
        if (m.acknowledgedAt() == null) {
            jdbc.sql("UPDATE chat_messages SET acknowledged_at = clock_timestamp(), read_at = coalesce(read_at, clock_timestamp()) WHERE id = :id")
                    .param("id", id).update();
            audit.record(entry(actor, "chat.order_acknowledged", id, Map.of("from", m.senderId().toString())));
        }
        return find(actor, id);
    }

    private MessageView find(Actor actor, UUID id) {
        return jdbc.sql("""
                        SELECT c.id, c.sender_id, s.display_name AS sender_name, c.recipient_id, c.kind, c.body, c.order_id,
                               c.created_at, c.read_at, c.acknowledged_at, (c.sender_id = :me) AS mine
                          FROM chat_messages c JOIN app_users s ON s.id = c.sender_id WHERE c.id = :id
                        """).param("id", id).param("me", actor.userId()).query(MessageView.class).single();
    }

    /** A outra pessoa existe, está ativa na empresa e um dos dois é administrador; senão 404 (não revela quem existe). */
    private Person allowed(Actor actor, UUID other) {
        Person p = jdbc.sql("""
                        SELECT u.id, u.display_name AS name, m.role_template AS role, m.sector, m.is_admin AS admin
                          FROM memberships m JOIN app_users u ON u.id = m.user_id
                         WHERE m.organization_id = :o AND u.id = :u AND m.status = 'ACTIVE' AND u.status = 'ACTIVE'
                        """).param("o", actor.organizationId()).param("u", other).query(Person.class).optional()
                .orElseThrow(ApiException::notFound);
        if (p.id().equals(actor.userId()) || !(actor.admin() || p.admin())) {
            throw ApiException.notFound();
        }
        return p;
    }

    private static AuditEntry entry(Actor actor, String action, UUID id, Map<String, Object> changes) {
        return new AuditEntry(actor.organizationId(), actor.branchId(), actor.userId(), "USER", actor.clientId(), action,
                "chat_message", id.toString(), "SUCCESS", null, new HashMap<>(changes), "api");
    }
}
