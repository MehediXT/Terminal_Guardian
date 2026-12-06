-- 004_add_diary_entries.sql
-- Personal daily diary: one entry per day with an optional 1-10 mood score.

CREATE TABLE IF NOT EXISTS diary_entries (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    entry_date DATE NOT NULL UNIQUE,
    mood SMALLINT CHECK (mood IS NULL OR mood BETWEEN 1 AND 10),
    body TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
