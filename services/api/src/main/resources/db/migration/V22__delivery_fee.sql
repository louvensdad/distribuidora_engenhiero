-- ADR-047: taxa de entrega por unidade vendida, por produto, com vigência (como o preço). Pedido de entrega cobra
-- preço vigente + taxa vigente em cada unidade; retirada cobra só o preço. Zero = sem taxa. Só expande o esquema.
CREATE TABLE product_delivery_fees (
    id         uuid PRIMARY KEY,
    product_id uuid          NOT NULL REFERENCES products (id),
    fee        numeric(19,2) NOT NULL CHECK (fee >= 0 AND fee <= 100000),
    valid_from timestamptz   NOT NULL DEFAULT clock_timestamp(),
    created_by uuid          NOT NULL REFERENCES app_users (id),
    created_at timestamptz   NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX ix_product_delivery_fees ON product_delivery_fees (product_id, valid_from DESC);

-- Quanto da unidade foi taxa de entrega (unit_price já inclui): o pedido mostra "R$ 26,00 + R$ 1,00 de entrega".
ALTER TABLE order_lines ADD COLUMN delivery_fee numeric(19,2) NOT NULL DEFAULT 0 CHECK (delivery_fee >= 0);

-- Valor pedido pelo dono em 08/12/2026: R$ 1,00 por unidade entregue (26 na retirada, 27 na entrega). Ajustável
-- depois em Produtos › Preço; vale para os produtos que já existem.
INSERT INTO product_delivery_fees (id, product_id, fee, created_by)
SELECT gen_random_uuid(), p.id, 1.00, p.created_by FROM products p;
