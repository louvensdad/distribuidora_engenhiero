-- Cadastro por convite: expansão aditiva; nenhuma identidade ou vínculo existente é alterado.
CREATE TABLE team_invites (
    id uuid PRIMARY KEY,
    organization_id uuid NOT NULL REFERENCES organizations(id),
    branch_id uuid NOT NULL REFERENCES branches(id),
    prepared_by uuid NOT NULL REFERENCES app_users(id),
    display_name text NOT NULL,
    email text,
    role_template text,
    clients jsonb NOT NULL DEFAULT '[]'::jsonb,
    sector text,
    account_status text NOT NULL CHECK (account_status IN ('INCOMPLETE','AWAITING_FIRST_ACCESS','AWAITING_APPROVAL','ACTIVE','BLOCKED')),
    -- NULL significa somente pré-cadastro, sem convite emitido.
    invite_status text CHECK (invite_status IN ('PENDING','IN_PROGRESS','COMPLETED','EXPIRED','CANCELLED')),
    token_hash bytea UNIQUE,
    expires_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    completed_at timestamptz,
    idp_issuer text,
    idp_subject text,
    app_user_id uuid REFERENCES app_users(id),
    membership_id uuid REFERENCES memberships(id),
    approved_by uuid REFERENCES app_users(id),
    approved_at timestamptz,
    email_delivery_status text NOT NULL DEFAULT 'NOT_REQUESTED'
        CHECK (email_delivery_status IN ('NOT_REQUESTED','NOT_CONFIGURED','QUEUED','SENT','FAILED')),
    CHECK ((invite_status IS NULL AND token_hash IS NULL AND expires_at IS NULL)
        OR (invite_status IS NOT NULL AND token_hash IS NOT NULL AND expires_at IS NOT NULL))
);
CREATE INDEX ix_team_invites_org ON team_invites (organization_id, created_at DESC);
CREATE INDEX ix_team_invites_token ON team_invites (token_hash) WHERE token_hash IS NOT NULL;

CREATE TABLE team_invite_events (
    id uuid PRIMARY KEY,
    invite_id uuid NOT NULL REFERENCES team_invites(id),
    organization_id uuid NOT NULL REFERENCES organizations(id),
    actor_user_id uuid REFERENCES app_users(id),
    action text NOT NULL,
    origin text NOT NULL,
    details jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ix_team_invite_events_invite ON team_invite_events (invite_id, created_at DESC);
