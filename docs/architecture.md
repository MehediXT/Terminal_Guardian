# Architecture

Terminal Guardian is structured as a modular Bash CLI application backed by PostgreSQL, with optional local LLM integration via Ollama.

## Layers

1. **CLI Entry Point (`bin/tg`)**: Resolves the repository/install root, loads core services, parses global flags, and dispatches domain commands.
2. **Core Services (`src/core/`)**:
   - `utils.sh`: Constants, exit codes, and shared helpers.
   - `logger.sh`: Structured logging to stderr and optional log file.
   - `config.sh`: Safe `KEY=VALUE` configuration loader (no `eval`) with XDG defaults.
   - `validation.sh`: Input validation before database or system operations.
   - `database.sh`: `psql` wrapper and ordered SQL migration runner (`schema_migrations`).
3. **Domain Modules**:
   - `src/productivity/`: Tasks, categories, focus sessions, and reminders.
   - `src/monitor/`: Read-only Linux metrics (`/proc`, `/sys`, `df`, `ps`).
   - `src/alerts/`: Threshold rules, cooldown evaluation, and `notify-send` alerts.
   - `src/ai/`: Optional local Ollama client and safe prompt/context builders.
   - `src/reports/`: Daily and weekly summaries.

## Security Boundaries

- No `eval` on user configuration or LLM output.
- No arbitrary command execution from AI responses.
- Parameterized `psql` variable binding (`:'var'`) instead of string concatenation.
- Dedicated least-privilege PostgreSQL role (`tg_app`).
