-- 003_alert_and_reminder_indexes.sql
-- Speeds up alert cooldown lookups and reminder/focus reporting queries.

CREATE INDEX IF NOT EXISTS idx_alert_events_type_created ON alert_events(alert_type, created_at);
CREATE INDEX IF NOT EXISTS idx_reminders_task_id ON reminders(task_id);
CREATE INDEX IF NOT EXISTS idx_tasks_completed_at ON tasks(completed_at);
