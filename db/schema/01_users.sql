-- Module: users (ADR #1). Owns Google login identities, roles and blocks.

CREATE TABLE users (
    id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    google_sub    TEXT        NOT NULL UNIQUE,  -- stable Google account id from login
    email         TEXT        NOT NULL UNIQUE,
    display_name  TEXT        NOT NULL,
    role          TEXT        NOT NULL DEFAULT 'member'
                  CHECK (role IN ('member', 'quartermaster')),
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- One row per block, so the history stays (who blocked whom, why, and when it was lifted).
-- A user is blocked while they have a row with lifted_at IS NULL.
CREATE TABLE user_blocks (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     BIGINT      NOT NULL REFERENCES users (id),
    blocked_by  BIGINT      NOT NULL REFERENCES users (id),  -- the quartermaster
    reason      TEXT        NOT NULL,
    blocked_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    lifted_at   TIMESTAMPTZ,
    CHECK (lifted_at IS NULL OR lifted_at >= blocked_at)
);

-- At most one active block per user. This also makes is_blocked(user_id) an index lookup.
CREATE UNIQUE INDEX user_blocks_one_active_idx ON user_blocks (user_id) WHERE lifted_at IS NULL;
