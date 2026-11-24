-- ORD-06 (ADR-033): desconto fora da alçada exige solicitação aprovada. Quem vende pede um desconto maior para um
-- pedido ainda sem pagamento nem entrega; quem tem alçada (outra pessoa) aprova ou recusa. Só expande o esquema.
CREATE TABLE discount_requests (
    id               uuid          PRIMARY KEY,
    organization_id  uuid          NOT NULL REFERENCES organizations (id),
    order_id         uuid          NOT NULL REFERENCES orders (id),
    state            text          NOT NULL DEFAULT 'PENDING'
                                   CHECK (state IN ('PENDING', 'APPROVED', 'REJECTED', 'WITHDRAWN')),
    current_discount numeric(19,2) NOT NULL CHECK (current_discount >= 0),
    requested_total  numeric(19,2) NOT NULL CHECK (requested_total > current_discount),
    lines            jsonb         NOT NULL,          -- [{line_no, discount}] desconto pedido por linha (valor final)
    reason           text          NOT NULL CHECK (length(reason) BETWEEN 3 AND 500),
    requested_by     uuid          NOT NULL REFERENCES app_users (id),
    requested_at     timestamptz   NOT NULL DEFAULT now(),
    decided_by       uuid          REFERENCES app_users (id),
    decided_at       timestamptz,
    decision_note    text          CHECK (length(decision_note) <= 500),
    CHECK ((state = 'PENDING') = (decided_at IS NULL))
);
-- No máximo uma solicitação aberta por pedido.
CREATE UNIQUE INDEX ux_discount_requests_open ON discount_requests (order_id) WHERE state = 'PENDING';
CREATE INDEX ix_discount_requests_pending ON discount_requests (organization_id, requested_at) WHERE state = 'PENDING';
