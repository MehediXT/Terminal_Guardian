-- sqlite_schema.sql
-- Auto-initialized local SQLite schema for Terminal Guardian offline/fallback mode.

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS schema_migrations (
    version TEXT PRIMARY KEY,
    applied_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TABLE IF NOT EXISTS categories (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    pg_id INTEGER,
    synced_at TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TABLE IF NOT EXISTS tasks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    description TEXT,
    priority TEXT NOT NULL DEFAULT 'medium'
        CHECK (priority IN ('low', 'medium', 'high', 'critical')),
    status TEXT NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'in_progress', 'completed', 'cancelled')),
    deadline TEXT,
    estimated_minutes INTEGER CHECK (estimated_minutes IS NULL OR estimated_minutes > 0),
    pg_id INTEGER,
    synced_at TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    completed_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_tasks_status ON tasks(status);
CREATE INDEX IF NOT EXISTS idx_tasks_deadline ON tasks(deadline);
CREATE INDEX IF NOT EXISTS idx_tasks_category_id ON tasks(category_id);

CREATE TABLE IF NOT EXISTS reminders (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    task_id INTEGER REFERENCES tasks(id) ON DELETE CASCADE,
    message TEXT NOT NULL,
    remind_at TEXT NOT NULL,
    is_sent INTEGER NOT NULL DEFAULT 0,
    synced_at TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE INDEX IF NOT EXISTS idx_reminders_due ON reminders(remind_at);

CREATE TABLE IF NOT EXISTS alert_events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    alert_type TEXT NOT NULL,
    severity TEXT NOT NULL CHECK (severity IN ('info', 'warning', 'critical')),
    message TEXT NOT NULL,
    metric_value REAL,
    threshold_value REAL,
    synced_at TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    acknowledged_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_alert_events_created_at ON alert_events(created_at);
CREATE INDEX IF NOT EXISTS idx_alert_events_type_created ON alert_events(alert_type, created_at);

CREATE TABLE IF NOT EXISTS system_samples (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    sampled_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    cpu_percent REAL,
    memory_percent REAL,
    disk_percent REAL,
    load_1m REAL
);

CREATE INDEX IF NOT EXISTS idx_system_samples_sampled_at ON system_samples(sampled_at);

CREATE TABLE IF NOT EXISTS focus_sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    task_id INTEGER REFERENCES tasks(id) ON DELETE SET NULL,
    started_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    ended_at TEXT,
    planned_minutes INTEGER NOT NULL CHECK (planned_minutes > 0),
    actual_seconds INTEGER CHECK (actual_seconds IS NULL OR actual_seconds >= 0),
    status TEXT NOT NULL DEFAULT 'running'
        CHECK (status IN ('running', 'completed', 'interrupted', 'cancelled')),
    notes TEXT,
    synced_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_focus_sessions_task_id ON focus_sessions(task_id);
CREATE INDEX IF NOT EXISTS idx_focus_sessions_started_at ON focus_sessions(started_at);

-- Personal daily diary: one entry per local date, optional 1-10 mood score.
CREATE TABLE IF NOT EXISTS diary_entries (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    entry_date TEXT NOT NULL UNIQUE,
    mood INTEGER CHECK (mood IS NULL OR mood BETWEEN 1 AND 10),
    body TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    synced_at TEXT,
    pg_id INTEGER
);

-- ---------------------------------------------------------------------------
-- Offline -> PostgreSQL sync bookkeeping
-- ---------------------------------------------------------------------------

-- Rows deleted locally after they were pushed to PostgreSQL; replayed by `tg db sync`.
CREATE TABLE IF NOT EXISTS sync_deletions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    table_name TEXT NOT NULL,
    pg_id INTEGER NOT NULL,
    deleted_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TRIGGER IF NOT EXISTS trg_tasks_mark_dirty
AFTER UPDATE OF category_id, title, description, priority, status, deadline, estimated_minutes, completed_at ON tasks
WHEN OLD.synced_at IS NOT NULL
BEGIN
    UPDATE tasks SET synced_at = NULL WHERE id = NEW.id;
END;

CREATE TRIGGER IF NOT EXISTS trg_tasks_tombstone
AFTER DELETE ON tasks
WHEN OLD.pg_id IS NOT NULL
BEGIN
    INSERT INTO sync_deletions (table_name, pg_id) VALUES ('tasks', OLD.pg_id);
END;

CREATE TRIGGER IF NOT EXISTS trg_categories_tombstone
AFTER DELETE ON categories
WHEN OLD.pg_id IS NOT NULL
BEGIN
    INSERT INTO sync_deletions (table_name, pg_id) VALUES ('categories', OLD.pg_id);
END;

CREATE TRIGGER IF NOT EXISTS trg_diary_tombstone
AFTER DELETE ON diary_entries
WHEN OLD.pg_id IS NOT NULL
BEGIN
    INSERT INTO sync_deletions (table_name, pg_id) VALUES ('diary_entries', OLD.pg_id);
END;
