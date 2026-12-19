# Changelog

All notable changes to Terminal Guardian are documented in this file.

## [Unreleased]

### Added
- Optional SGR mouse support in the dashboard (`TG_UI_MOUSE=true` by default): click tabs to switch screens, click tasks to select or toggle done, click diary entries, and scroll with the wheel.
- Refreshed README screenshots (`pics/dashboard.png`, `pics/tasks.png`, `pics/calendar.png`, `pics/ai.png`, `pics/theme-nord.png`, `pics/theme-gruvbox.png`, `pics/theme-mono.png`) captured directly from the terminal UI without window chrome.
- Database backup and restore for SQLite and PostgreSQL, including pending offline data.
- Bash and Zsh tab completion scripts (`completions/tg.bash`, `completions/_tg`) and `tg completion` command, installed automatically by `install.sh`.
- Evening diary reminder (`tg diary remind <HH:MM|off>`) integrated with `tg alerts check` and the dashboard.
- Diary mood ratings and snippets in daily/weekly reports (`tg report daily`, `tg report weekly`) and the dashboard Reports screen.
- Multi-word case-insensitive task search (`tg task search`) with literal `%` and `_` matching.
- CPU usage sparkline, color-coded alert thresholds on usage bars, and grouped top processes in the dashboard.
- Terminal too-small notice when the viewport cannot fit the dashboard frame.
- `make check` target combining syntax, ShellCheck, and Bats tests, plus `CONTRIBUTING.md`.

### Fixed
- Dashboard border alignment for wide characters (emoji, CJK) and combining marks (Bangla/Devanagari), plus cross-glibc Unicode width measurement in `tests/test_ui.bats`.
- PostgreSQL setup and auto-migration on brand-new empty databases.
- Empty result detection for `tg task list`/`search` and `tg category list` on SQLite 3.54+ (where `-header -column` prints headers for 0-row queries).
- Non-interactive diary write tests so `make test` does not hang on interactive TTYs or `$VISUAL`.
- ShellCheck warnings across scripts and safe Ollama model list parsing.
