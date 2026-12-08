-- ADR-048: na retirada o balconista informa como o cliente pagou (ou que ficou pendente). É informação do pedido para o
-- patrão; não confirma dinheiro no caixa nem gera lançamento (isso continua com quem tem payments.confirm).
ALTER TABLE orders DROP CONSTRAINT orders_agreed_payment_check;
ALTER TABLE orders ADD CONSTRAINT orders_agreed_payment_check
    CHECK (agreed_payment IN ('CASH', 'PIX', 'DEBIT', 'CREDIT', 'BANK_TRANSFER', 'ON_ACCOUNT', 'PENDING'));
