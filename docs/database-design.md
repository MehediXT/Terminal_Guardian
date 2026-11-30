# Database Design

Terminal Guardian uses PostgreSQL as its single primary relational database.

## Setup

Create the dedicated application role and database as a PostgreSQL administrator:

```sql
CREATE ROLE tg_app LOGIN PASSWORD 'replace-with-a-strong-local-password';
CREATE DATABASE terminal_guardian OWNER tg_app;
```

Store credentials in `~/.pgpass` with `chmod 600 ~/.pgpass` or configure local peer authentication. Never commit credentials to the repository.

## Migrations

Ordered migrations live in `database/migrations/` and are tracked in `schema_migrations`:

- `001_initial_schema.sql`: `categories`, `tasks`, `reminders`, `alert_events`, `system_samples`.
- `002_add_focus_sessions.sql`: `focus_sessions`.

Run migrations via:

```bash
tg db check
tg db migrate
tg db status
```

## Backup and Restore

```bash
pg_dump -U tg_app -h localhost terminal_guardian > terminal_guardian_backup.sql
psql -U tg_app -h localhost terminal_guardian < terminal_guardian_backup.sql
```
