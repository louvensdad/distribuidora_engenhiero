-- Cadastro por convite e primeiro acesso (ADR-039): expansão aditiva; nenhuma identidade ou vínculo existente muda.
-- Uma linha guarda o pré-cadastro, o acesso preparado e o convite; situações do convite e da conta são separadas.
CREATE TABLE team_invites (
    id                    uuid PRIMARY KEY,
    organization_id       uuid        NOT NULL REFERENCES organizations (id),
    branch_id             uuid        NOT NULL REFERENCES branches (id),
    prepared_by           uuid        NOT NULL REFERENCES app_users (id),
    display_name          text        NOT NULL,
    email                 text,                    -- destinatário definido pelo patrão (convite direcionado)
    phone                 text,
    role_template         text,                    -- NULL = cadastro incompleto
    custom                boolean     NOT NULL DEFAULT false,
    clients               jsonb       NOT NULL DEFAULT '[]'::jsonb,
    grants                jsonb,                   -- concessões do perfil personalizado (NULL = as do modelo)
    sector                text,
    access_version        integer     NOT NULL DEFAULT 1,
    account_status        text        NOT NULL CHECK (account_status IN
                              ('INCOMPLETE','AWAITING_FIRST_ACCESS','AWAITING_APPROVAL','ACTIVE','BLOCKED')),
    invite_status         text CHECK (invite_status IN ('PENDING','IN_PROGRESS','COMPLETED','EXPIRED','CANCELLED')),
    token_hash            bytea UNIQUE,            -- só o SHA-256; o token nunca é guardado
    expires_at            timestamptz,
    approval_required     boolean     NOT NULL DEFAULT false,
    -- Primeiro acesso (dados informados pela pessoa e verificação do e-mail pela API).
    confirmed_name        text,
    confirmed_email       text,
    confirmed_phone       text,
    email_code_hash       bytea,
    email_code_expires_at timestamptz,
    email_code_attempts   integer     NOT NULL DEFAULT 0,
    email_verified_at     timestamptz,
    started_at            timestamptz,
    completed_at          timestamptz,
    idp_issuer            text,
    idp_subject           text,
    app_user_id           uuid REFERENCES app_users (id),
    membership_id         uuid REFERENCES memberships (id),
    approved_by           uuid REFERENCES app_users (id),
    approved_at           timestamptz,
    approved_version      integer,
    rejected_by           uuid REFERENCES app_users (id),
    rejected_at           timestamptz,
    email_delivery_status text        NOT NULL DEFAULT 'NOT_REQUESTED'
        CHECK (email_delivery_status IN ('NOT_REQUESTED','NOT_CONFIGURED','QUEUED','SENT','FAILED')),
    created_at            timestamptz NOT NULL DEFAULT now(),
    updated_at            timestamptz NOT NULL DEFAULT now(),
    CHECK ((invite_status IS NULL AND token_hash IS NULL AND expires_at IS NULL)
        OR (invite_status IS NOT NULL AND expires_at IS NOT NULL))
);
CREATE INDEX ix_team_invites_org ON team_invites (organization_id, created_at DESC);
-- Uma pessoa interna só conclui um convite por empresa (evita conta/vínculo duplicado).
CREATE UNIQUE INDEX ux_team_invites_user ON team_invites (organization_id, app_user_id) WHERE app_user_id IS NOT NULL;

-- Histórico do convite (sem token, código, senha ou link).
CREATE TABLE team_invite_events (
    id              uuid PRIMARY KEY,
    invite_id       uuid        NOT NULL REFERENCES team_invites (id),
    organization_id uuid        NOT NULL REFERENCES organizations (id),
    actor_user_id   uuid REFERENCES app_users (id),
    action          text        NOT NULL,
    origin          text        NOT NULL,
    details         jsonb       NOT NULL DEFAULT '{}'::jsonb,
    created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ix_team_invite_events_invite ON team_invite_events (invite_id, created_at DESC);
