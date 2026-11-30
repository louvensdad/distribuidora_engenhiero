-- Links de convite substituídos (ADR-039, correção de 30/11/2026): guarda só o HASH do token antigo para responder
-- "link substituído" em vez de "indisponível". Aditiva; nenhum dado existente muda.
CREATE TABLE team_invite_retired_tokens (
    token_hash  bytea       PRIMARY KEY,
    invite_id   uuid        NOT NULL REFERENCES team_invites (id),
    retired_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ix_team_invite_retired_tokens_invite ON team_invite_retired_tokens (invite_id);
