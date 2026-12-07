PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
PRAGMA busy_timeout = 5000;

CREATE TABLE IF NOT EXISTS sdr_lease (
    resource_id   TEXT PRIMARY KEY,
    owner_session TEXT,
    status        TEXT NOT NULL DEFAULT 'FREE', -- FREE | BUSY
    acquired_at   INTEGER,
    expires_at    INTEGER,
    updated_at    INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
);

INSERT OR IGNORE INTO sdr_lease (resource_id, owner_session, status)
VALUES ('zedboard_ad9361_0', NULL, 'FREE');

CREATE TABLE IF NOT EXISTS sdr_params (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    context_id    TEXT NOT NULL DEFAULT 'default',
    device_name   TEXT NOT NULL,
    attr_type     TEXT NOT NULL, -- device | channel | debug
    attr_name     TEXT NOT NULL,
    value_text    TEXT NOT NULL,
    sync_status   TEXT NOT NULL DEFAULT 'synced', -- pending | synced | error
    updated_at    INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
    UNIQUE(context_id, device_name, attr_type, attr_name)
);

CREATE TABLE IF NOT EXISTS lease_log (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    resource_id   TEXT NOT NULL,
    session_id    TEXT NOT NULL,
    action        TEXT NOT NULL,
    result_status TEXT NOT NULL,
    created_at    INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
);
