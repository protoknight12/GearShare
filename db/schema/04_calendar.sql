-- Module: calendar (ADR #1, Note B). Owns its own Google Calendar grant per user.

CREATE TABLE calendar_grants (
    user_id        BIGINT      PRIMARY KEY,  -- users.id (no FK: other module)
    refresh_token  TEXT        NOT NULL,     -- encrypt at the application layer before storing
    scope          TEXT        NOT NULL,
    granted_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    revoked_at     TIMESTAMPTZ
);

-- Which reservation already has a Google Calendar event. Makes outbox delivery
-- idempotent: a duplicate ReservationConfirmed finds the row and is skipped.
CREATE TABLE calendar_events (
    reservation_id   BIGINT      PRIMARY KEY,  -- reservations.id (no FK: other module)
    user_id          BIGINT      NOT NULL,
    google_event_id  TEXT        NOT NULL,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
