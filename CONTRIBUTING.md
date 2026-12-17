# Contributing to Terminal Guardian

Thanks for your interest in contributing to Terminal Guardian!

## Development Setup

1. Clone the repository and check your local dependencies:
   ```bash
   git clone git@github.com:MehediXT/Terminal_Guardian.git
   cd Terminal_Guardian
   make check-deps
   ```
2. Install the optional development tools (`shellcheck` and `bats-core`) so you can run the full check suite locally.

## Running Checks

Before opening a pull request, run the full verification suite:

```bash
make check
```

This runs:
- `make syntax`: `bash -n` on all scripts (and `zsh -n` on `completions/_tg` if Zsh is installed).
- `make lint`: `shellcheck` across `bin/tg`, `install.sh`, `uninstall.sh`, `src/*/*.sh`, `tests/test_helper.bash`, and `completions/tg.bash`.
- `make test`: the complete Bats test suite under `tests/`.

## Coding Guidelines

- **No `eval`** on configuration values, user input, or AI output.
- **SQL safety**: Always use parameterized `psql` variables (`:'var'`) and properly escaped SQLite queries.
- **SQLite-first**: Every feature must work with `TG_DB_BACKEND=sqlite` (no PostgreSQL required), while staying compatible with PostgreSQL when configured.
- **Unicode width**: In dashboard rendering (`src/ui/dashboard.sh`), use `_tg_ui_widthv`, `_tg_ui_padv`, and `_tg_ui_truncv` so wide characters (emoji, CJK) and combining marks (Bangla/Devanagari) keep borders aligned.
- **Tests**: Add or update Bats tests in `tests/` for every new feature or bug fix.

## Pull Requests

- Keep commits small, focused, and descriptive.
- Ensure `make check` passes cleanly before pushing.
