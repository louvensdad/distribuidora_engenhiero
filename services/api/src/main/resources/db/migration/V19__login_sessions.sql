-- Login social (ADR-037): forma de entrada e encerramento de sessões. Só EXPANDE o esquema: a versão anterior da
-- API ignora as tabelas/colunas novas. O vínculo com a conta Google fica no provedor de identidade (alias + sub do
-- Google); aqui não existe segundo cadastro de usuários nem de permissões.

-- Uma linha por sessão do provedor (claim "sid") vista pela API: quem entrou, por qual app e de que forma.
-- ended_at preenchido = sessão encerrada pela pessoa ou pelo bloqueio; tokens com esse sid são recusados na hora.
CREATE TABLE login_sessions (
    sid           text PRIMARY KEY,
    user_id       uuid        NOT NULL REFERENCES app_users (id),
    client_id     text        NOT NULL,
    method        text        NOT NULL CHECK (method IN ('PASSWORD', 'GOOGLE')),
    first_seen_at timestamptz NOT NULL DEFAULT now(),
    ended_at      timestamptz,
    ended_by      uuid        REFERENCES app_users (id)
);
CREATE INDEX ix_login_sessions_user ON login_sessions (user_id, first_seen_at DESC);

-- "Encerrar todas" e bloqueio: tokens emitidos antes deste instante deixam de valer na próxima chamada.
ALTER TABLE app_users ADD COLUMN sessions_valid_after timestamptz;
