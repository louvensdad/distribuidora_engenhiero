-- ADR-051: chat interno patrão ↔ equipe (balconista, entregador, contador). Uma conversa é o par de pessoas; um dos
-- lados é sempre administrador. "Pedido" é a mensagem que pede confirmação de recebimento ("Recebi").
CREATE TABLE chat_messages (
    id              uuid PRIMARY KEY,
    organization_id uuid        NOT NULL REFERENCES organizations (id),
    sender_id       uuid        NOT NULL REFERENCES app_users (id),
    recipient_id    uuid        NOT NULL REFERENCES app_users (id),
    kind            text        NOT NULL CHECK (kind IN ('TEXT', 'ORDER')),
    body            text        NOT NULL CHECK (length(body) BETWEEN 1 AND 2000),
    order_id        uuid        REFERENCES orders (id),
    created_at      timestamptz NOT NULL DEFAULT clock_timestamp(),
    read_at         timestamptz,
    acknowledged_at timestamptz,
    CHECK (sender_id <> recipient_id),
    CHECK (acknowledged_at IS NULL OR kind = 'ORDER')
);
CREATE INDEX ix_chat_pair ON chat_messages (organization_id, least(sender_id, recipient_id), greatest(sender_id, recipient_id), created_at DESC);
CREATE INDEX ix_chat_unread ON chat_messages (recipient_id) WHERE read_at IS NULL;
