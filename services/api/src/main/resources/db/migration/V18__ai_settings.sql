-- ADR-034: chave e orçamento da IA cadastrados pelo dono no sistema (só administrador). A chave fica cifrada
-- (AES-256-GCM, segredo do servidor fora do banco); o banco guarda só o texto cifrado e os 4 últimos caracteres.
-- Sem linha (ou sem chave) vale a configuração do servidor (variáveis de ambiente). Só expande o esquema.
CREATE TABLE ai_settings (
    organization_id uuid          PRIMARY KEY REFERENCES organizations (id),
    provider        text          NOT NULL CHECK (provider ~ '^[a-z]{2,20}$'),
    api_key_enc     bytea,
    key_hint        text          CHECK (length(key_hint) <= 4),
    budget_usd      numeric(12,2) CHECK (budget_usd >= 0 AND budget_usd <= 100000),
    updated_by      uuid          NOT NULL REFERENCES app_users (id),
    updated_at      timestamptz   NOT NULL DEFAULT now(),
    CHECK ((api_key_enc IS NULL) = (key_hint IS NULL))
);
