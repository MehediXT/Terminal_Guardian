# Terminal Guardian

[![CI](https://github.com/MehediXT/Terminal_Guardian/actions/workflows/ci.yml/badge.svg)](https://github.com/MehediXT/Terminal_Guardian/actions/workflows/ci.yml)
![Bash](https://img.shields.io/badge/bash-4.3%2B-4EAA25?logo=gnubash&logoColor=white)
![Linux](https://img.shields.io/badge/platform-Linux-FCC624?logo=linux&logoColor=black)
![Version](https://img.shields.io/badge/version-0.2.0-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

> Your personal productivity and Linux system guardian, all in the terminal.

Terminal Guardian (`tg`) is a keyboard- and mouse-driven terminal app written in **Bash**. It combines a task manager, focus timer, deadline calendar, system monitor, desktop alerts and a **local AI assistant** (Ollama) in one dashboard. Data is stored in **SQLite** with no setup at all; if you also run **PostgreSQL**, `tg` uses it and syncs anything you did offline back to it when it is reachable again.

![Terminal Guardian dashboard](pics/dashboard.png)

## Contents

- [What's new](#whats-new)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Features](#features)
- [Local AI with Ollama](#local-ai-with-ollama)
- [Dashboard keys](#dashboard-keys)
- [Configuration](#configuration)
- [Troubleshooting](#troubleshooting)
- [Project structure](#project-structure)
- [Development](#development)

## What's new

- **Streaming AI chat (`5 AI`)**: persistent, scrollable conversation history (`j`/`k` or scroll wheel), live token streaming, inline Markdown (`#` headings, `**bold**`, `*italic*`, `` `code` ``), and an anchored in-panel composer (`Enter`/`p` or click `> `). Press `t` for the dedicated in-panel **Add a task** review view.
- **Decluttered screens**: cleaner **Focus (`3`)** with formatted session history, two-column **Help (`?`)** keeping every shortcut visible, **Alerts (`A`)** with inline CPU/Mem/Disk threshold bars and deadline warning info, and **Diary (`8`)** with a single-line mood summary for more writing room.
- **Mouse support**: click tabs, task rows, diary days, or the AI composer row, and scroll with the wheel (`TG_UI_MOUSE=false` to disable).
- **Dashboard refresh**: rounded frame, balanced palette, wide-character border alignment (emoji, CJK, Bangla/Hindi), and compact footer truncation for long model aliases.
- **Themes**: `default`, `nord`, `gruvbox` and `mono` (`T` or `:theme <name>`, saved automatically).
- **Daily diary (`8`)**: editor-backed entries (`w` from any screen), 1–10 mood rating, 14-day trend, writing streak, search, reminders, and Markdown export.
- **Calendar (`7`) & flexible focus**: full-screen month grid with task deadlines and mood markers; 1–600 min focus sessions, presets, automatic short/long breaks, sound, and notifications.
- **AI RAM control**: `tg ai ps | load | unload | use | server`, plus `m` / `L` / `U` on the AI screen.

## Installation

### 1. Install dependencies

**Arch Linux**

```bash
sudo pacman -S --needed bash sqlite jq curl libnotify   # required + recommended
sudo pacman -S --needed postgresql                       # optional: PostgreSQL server/client
sudo pacman -S --needed ollama                           # optional: local AI
```

**Ubuntu / Debian**

```bash
sudo apt install bash sqlite3 jq curl libnotify-bin      # required + recommended
sudo apt install postgresql postgresql-client            # optional: PostgreSQL
curl -fsSL https://ollama.com/install.sh | sh            # optional: local AI
```

Check what is installed with `make check-deps`.

### 2. Install Terminal Guardian

```bash
git clone https://github.com/MehediXT/Terminal_Guardian.git
cd Terminal_Guardian
make install          # code in ~/.local/lib/terminal-guardian, command ~/.local/bin/tg
tg db check           # PostgreSQL if reachable, otherwise local SQLite
```

If `sqlite3` is missing, `make install` offers to install it with your package manager (apt, dnf, pacman, zypper or apk) so the database works straight away. Set `TG_INSTALL_DEPS=yes` to install it without the question, or `TG_INSTALL_DEPS=no` to skip it.

You can also run it from the repo without installing: `./bin/tg`.

If `tg` is not found, add `~/.local/bin` to your `PATH` (see [Troubleshooting](#troubleshooting)).

### 3. Optional: PostgreSQL

SQLite works out of the box; no setup needed. To use PostgreSQL instead:

```bash
sudo -u postgres createuser --pwprompt tg_app
sudo -u postgres createdb --owner tg_app terminal_guardian
cp .env.example ~/.config/terminal-guardian/.env && chmod 600 ~/.config/terminal-guardian/.env
# edit TG_DB_USER / TG_DB_PASSWORD in that file, then:
tg db check && tg db migrate
```

`tg db migrate` creates every table in the new, empty database (it applies all files in `database/migrations/` and remembers which ones ran). Later versions add their tables automatically the next time `tg` connects.

In `auto` mode, tasks, focus sessions and diary entries created offline in SQLite are synced to PostgreSQL automatically when it is back (`tg db sync` forces it).

### 4. Optional: background alerts

```bash
tg alerts enable      # systemd user timer: checks every 5 minutes
```

### Backup and restore

```bash
tg backup ~/tg-backup-2026-01-01        # creates a new private directory
tg restore ~/tg-backup-2026-01-01 --yes # replaces the backed-up databases
```

Backups contain the local SQLite database, including pending offline changes, and, when configured and reachable, a PostgreSQL dump. PostgreSQL backups require `pg_dump`; restoring them requires `pg_restore` and a dedicated Terminal Guardian database. If PostgreSQL is unavailable in auto mode, the command fails instead of silently omitting it; use `tg backup <directory> --sqlite-only` to explicitly save only local data. A SQLite-only backup cannot recover PostgreSQL data.

Stop the dashboard, background alerts, and other Terminal Guardian processes before restoring. Restore replaces the databases included in the backup; it does not merge changes made since the backup. PostgreSQL is restored in a transaction, followed by SQLite: if the latter fails, PostgreSQL may already have been restored. Store backups securely; they contain personal data, but do not include configuration or credentials.

### Tab completion

`make install` sets up Tab completion for bash and zsh: press Tab to complete commands, subcommands, options and values, including your task IDs (with their titles in zsh), categories, focus presets and Ollama models.

```text
tg di<Tab>                     ->  tg diary
tg focus start --preset <Tab>  ->  quick  pomodoro  deep  long
tg task complete <Tab>         ->  12 -- Finish OS lab   15 -- Gym
```

- **bash**: works on its own when the `bash-completion` package is installed (`sudo pacman -S bash-completion`). Without it, add `source <(tg completion bash)` to `~/.bashrc`.
- **zsh**: add `fpath=(~/.local/share/zsh/site-functions $fpath)` to `~/.zshrc` *before* `compinit` (or before oh-my-zsh is loaded). Or add `eval "$(tg completion zsh)"` after `compinit`.

Open a new terminal afterwards.

### Uninstall

```bash
./uninstall.sh            # removes the app; keeps your data and config
./uninstall.sh --purge    # also deletes data and config
```

## Quick start

```bash
tg                                              # open the dashboard
tg task add "Finish OS lab" -p high -c Study --deadline tomorrow -e 60
tg task today                                   # what is due today
tg task start 12                                # mark in progress
tg focus start --task 12 --minutes 50 --watch   # focus with a live countdown
tg focus start --preset pomodoro                # 25-minute session, then a break
tg reminder add --at "today 17:00" --task 12    # desktop reminder
tg calendar                                     # this month's deadlines
tg diary write                                  # write today's diary page, then rate the day 1-10
tg system status                                # CPU, memory, disk overview
tg report weekly                                # 7-day productivity summary
tg ai plan                                      # local AI plans the rest of your day
tg ai unload                                    # free the RAM used by the AI model
```

Run `tg --help` or `tg <command> --help` for every option.

## Features

### Dashboard (`tg`)

A full-screen TUI with ten screens: Dashboard, Tasks, Focus, System, AI, Reports, Calendar, Diary, Alerts and Help. It uses Vim-style keys, `Tab` to cycle screens, SGR mouse clicks/scrolling, `:` for command mode and four color themes. The dashboard refreshes live every second and resizes with your terminal.

| Tasks | Calendar |
| --- | --- |
| ![Tasks screen](pics/tasks.png) | ![Calendar screen](pics/calendar.png) |

![AI Assistant screen](pics/ai.png)

**Themes** (`T` to cycle, or `:theme nord|gruvbox|mono|default`):

| Nord | Gruvbox | Mono |
| --- | --- | --- |
| ![Nord theme](pics/theme-nord.png) | ![Gruvbox theme](pics/theme-gruvbox.png) | ![Mono theme](pics/theme-mono.png) |

Task titles and diary pages can be written in any language and contain emoji: the dashboard measures how many columns each character takes on screen (emoji and Chinese/Japanese/Korean characters take two, Bangla and Hindi vowel signs take none), so borders and columns stay lined up.

### Tasks and categories (`tg task`, `tg category`)

`add`, `list`, `today`, `show`, `update`, `start`, `complete`, `reopen`, `delete`, `overdue`. Each task has a priority (`low` … `critical`), an optional category, an estimate and a deadline. Deadlines accept `2026-12-01` (end of that day), `2026-12-01T18:00`, `"today 17:00"`, `tomorrow`, `+2h` or `+3d`.

### Focus sessions (`tg focus`)

`start`, `status`, `watch` (live countdown), `pause`, `resume`, `stop`, `history`, `break`, `skip`, `presets`. Sessions are saved, so a timer started in the CLI shows up in the dashboard (and the reverse), and it keeps running after you close either one.

**Set the time you want.** A session can be any length from 1 to 600 minutes:

```bash
tg focus start --minutes 37          # any number of minutes
tg focus start --minutes 1h30        # hours and minutes
tg focus start --preset pomodoro     # quick 15, pomodoro 25, deep 50, long 90
tg focus presets                     # list presets (add your own with TG_FOCUS_PRESETS)
```

On the Focus screen (`3`): `n` types any length or preset name, `+`/`-` changes it by 5 minutes, `<`/`>` by 1 minute, and `p` cycles through the presets. A large clock shows the time left. You can also type `:focus 45` or `:focus deep` from any screen.

**Breaks.** When a session finishes, a break timer starts automatically: `TG_BREAK_MINUTES` (10) normally, and `TG_LONG_BREAK_MINUTES` (20) after every `TG_LONG_BREAK_EVERY` (4) completed sessions. You get a desktop notification and a sound when the session ends and when the break is over. In the dashboard, `b` / `B` starts a short / long break, `Space` skips the break and starts focusing, and `S` ends it. From the CLI: `tg focus break [--minutes 5] [--long]` and `tg focus skip`. Turn sounds off with `TG_SOUND_ENABLED=false`, or pick your own with `TG_SOUND_FILE`.

### Calendar (`tg calendar`, screen `7`)

In the dashboard the calendar fills the whole screen. Every day is a box that lists the tasks due that day, colored by priority: `!` for overdue, `✓` for done, and `+N more` when a box is full. The bottom line shows the selected day's tasks with their times. On small terminals it switches to a compact grid with a task list beside it.

`tg calendar` prints a compact month in the terminal. Days are marked `•` (due), `!` (overdue) or `✓` (all done), and today is underlined.

```bash
tg calendar                     # this month
tg calendar next                # next month (also: prev, +2, -1)
tg calendar 2027-01             # a specific month
tg calendar --day 2026-12-24    # tasks due on one day
tg calendar --week-start mon    # sun (default), mon or sat
```

In the dashboard, `h`/`l` moves by day, `j`/`k` by week, `[`/`]` by month, `t` jumps to today and `a` adds a task due on the selected day. Days with a diary entry show their mood (`●8`, colored from red to green) or `✎` when there is text but no mood, and `w` opens the diary for the selected day.

### Diary (`tg diary`, screen `8`)

A private daily diary. At the end of the day, write what you did and how it felt ("today was a great day, I finished the OS lab and I'm improving daily"), and rate the day from 1 to 10: 1–2 awful, 3–4 bad, 5–6 okay, 7–8 good, 9–10 great. Each date has one page, saved in your database (SQLite or PostgreSQL, synced like everything else). Writing again on the same day opens that page so you can add to it.

Pages are written in your own text editor: `$VISUAL`, then `$EDITOR`, then `nano`, `vim` or `vi`. Use `export EDITOR=nano` in `~/.zshrc` to pick one. The temporary file is private (mode 600) and deleted after saving. An emptied page never deletes an entry.

```bash
tg diary write                       # today's page in your editor, then asks for the mood
tg diary write yesterday             # or any date: 2026-12-01, "last friday"
tg diary add "quick note" --mood 8   # add a line without opening the editor
tg diary mood 7 --date yesterday     # rate a day
tg diary show 2026-12-01             # read one day
tg diary list --month 2026-12        # entries with their moods, newest first
tg diary search exam                 # find days that mention "exam"
tg diary stats --days 30             # average mood, good/bad days, streak, 14-day trend
tg diary export -o ~/diary.md        # everything in one Markdown file (default: ~/Documents)
tg diary delete 2026-12-01           # asks first (--yes to skip)
tg diary remind 22:00                # evening reminder if today is still empty (off: tg diary remind off)
```

**Evening reminder.** `tg diary remind 22:00` saves `TG_DIARY_REMIND_AT` in your config. After that time, if today's page has no text yet, you get one desktop notification per day ("Time for your diary"). It is checked by the background alerts timer (`tg alerts enable`, every 5 minutes) and every 30 seconds while the dashboard is open, where the status bar also says "press w".

On the Diary screen (`8`), the left side lists your days with mood dots and the right side shows the selected page. A compact single-line summary at the top shows your 30-day average mood, 14-day trend, writing streak (and mood breakdown on wide terminals), leaving maximum room for reading. Today appears at the top as "not written yet" until you write it.

### Reminders (`tg reminder`)

Desktop reminders for tasks or free-form notes: `add`, `list`, `delete`, `check`.

### System monitor (`tg system`)

`status`, `cpu`, `memory`, `disk`, `network` (live throughput) and `processes`. Add `--json` for scripting.

### Alerts (`tg alerts`)

`check` evaluates CPU, memory and disk thresholds (with a cooldown), overdue and upcoming deadlines, due reminders and finished focus sessions, then sends `notify-send` desktop notifications. Also `history`, `ack`, `test`, `config`, and `enable`/`disable` for the systemd timer.

On the Alerts screen (`A`), CPU, memory and disk appear on one status line with threshold progress bars on wide terminals, alongside cooldown, desktop notification and deadline-warning settings, followed by formatted recent alert events.

### Reports (`tg report`)

`daily` and `weekly` summaries: completed tasks, focus time (with a 7-day chart), categories, alerts, system load and your diary mood.

- `tg report daily` has a **Diary** section with the day's mood (`●●●●●●●●○○ 8/10 (good)`) and the first line of its page.
- `tg report weekly` adds a **MOOD** column for each day, the week's average mood, how many days you wrote, and your best and hardest day.
- The Reports screen (`6`) shows today's mood and the 7-day average.

### Database (`tg db`)

`check`, `migrate`, `sync`, `status`. In `auto` mode Terminal Guardian uses PostgreSQL when it is reachable and otherwise falls back to SQLite (`~/.local/share/terminal-guardian/terminal_guardian.db`). It applies pending migrations automatically and syncs offline changes back, including edits and deletions.

## Local AI with Ollama

`tg ai` talks to [Ollama](https://ollama.com) on your own machine by default. Local models process task data locally; remote servers or cloud models may send it elsewhere. The model never runs shell commands. The optional task tool previews one new task before saving it.

### Commands

| Command | What it does |
| --- | --- |
| `tg ai chat` | Interactive chat (`/help` inside for commands) |
| `tg ai ask "<question>"` | One question, answered with your task list as context |
| `tg ai add-task "<request>"` | Drafts one task from a request, then asks before saving it |
| `tg ai plan` | Suggests a plan for the rest of today |
| `tg ai breakdown <id>` | Breaks a task into small, time-boxed steps |
| `tg ai review [days]` | Reviews completed tasks and focus history |
| `tg ai explain-system` | Explains current system metrics in plain language |
| `tg ai models` | Lists installed models (`●` = loaded in RAM) |
| `tg ai ps` | Shows loaded models, their RAM use and when they unload |
| `tg ai load [model] [--keep 30m]` | Loads a model into RAM now |
| `tg ai unload [model]` (alias `stop`) | Frees the RAM right away |
| `tg ai use <model>` | Sets and saves the default model |
| `tg ai server start\|stop\|restart\|status` | Controls the Ollama server (uses `sudo` for the system service) |

### Add a task with tool calling

Use a tool-capable model on a loopback Ollama server. Start with `lfm3:1.7b`, which was tested with this flow:

```bash
tg ai add-task "Add a task for tomorrow to update my GPU driver"
```

Terminal Guardian uses your active tasks and local dates to draft a title and optional due date. Review the proposal and press `y` to save it; anything else cancels. On the interactive **5 AI** screen, press **t** for the same flow. Ordinary Ask and Plan stay read-only. Adding a task does not perform it or run commands from its title.

### Choosing a model

Start with one model:

| Model | Approximate download | When to use it |
| --- | --- | --- |
| [`lfm3:1.7b`](https://ollama.com/library/lfm3:1.7b) | 1.1 GB for the CPU Q4_K_M variant | Recommended starting point for planning, quick questions, and short code examples. A good first choice with roughly 4 GB free for AI. |
| [`lfm2.5:8b`](https://ollama.com/library/lfm2.5:8b) | 5.2 GB | Optional larger alternative for systems with more free memory. It's not an automatic upgrade for every task. |

To try the recommended model:

```bash
ollama pull lfm3:1.7b
tg ai use lfm3:1.7b
```

Download size is not total RAM use. Ollama, the context window, your OS, and other apps also need memory. The 4 GB guidance is **free memory for AI**, not a 4 GB system requirement. Start with a modest context (for example, 4K tokens) and use `tg ai ps` to see Ollama's reported model memory. The 8B model needs more than a roughly 4 GB AI memory budget.

### Keeping RAM free

A model only uses RAM while it is loaded. Ollama loads it on your first question and keeps it for `TG_OLLAMA_KEEP_ALIVE` (default `5m`) after the last request.

- **Free it now:** `tg ai unload`, or press `U` on the dashboard or the AI screen.
- **Free it sooner automatically:** set `TG_OLLAMA_KEEP_ALIVE="1m"` in your config (`0` unloads right after each answer).
- **Keep it warm** for a study session: `tg ai load --keep 1h`.
- **Stop the whole server:** `tg ai server stop`. It uses very little RAM without a model, so this is rarely needed.

## Dashboard keys

| Key | Action |
| --- | --- |
| `1`–`8`, `A`, `?` | Dashboard, Tasks, Focus, System, AI, Reports, Calendar, Diary, Alerts, Help |
| `Tab` / `Shift+Tab` | Next / previous screen |
| `j`/`k` or arrows, `g`/`G` | Move selection, first / last. The selected task becomes the focus task (completed tasks are skipped) |
| `x` / `Enter` | Complete or reopen the selected task |
| `i` | Mark the selected task in progress |
| `a` / `e` / `d` | Add, edit, delete (delete asks for confirmation) |
| `v` / `/` | All vs. active tasks / search (Tasks screen) |
| `Space` / `S` | Start-pause-resume / stop the focus timer on the selected task (Dashboard, Tasks and Focus screens). A running session keeps its task; the panel shows `now … · next …` |
| `n` | Type any focus length (1–600 min, `1h30`) or a preset name (Focus screen and Dashboard) |
| `+` / `-`, `<` / `>` | Focus length ±5 min / ±1 min |
| `p` | Next focus preset (Focus screen and Dashboard) |
| `b` / `B` | Start a short / long break (`Space` skips a break and starts focusing) |
| `t` | Pick focus task (Focus screen); jump to today (Calendar); draft a task to review (AI screen) |
| `h`/`l`, `j`/`k`, `[`/`]`, `a` | Day, week, month, add a task on that day (Calendar screen) |
| `w` | Write today's diary page in your editor, from any screen (on the Calendar: the selected day) |
| `e`/`Enter`, `m`, `d` | Diary screen: edit selected day, set its mood (1–10), delete it |
| `/`, `J`/`K`, `E` | Diary screen: search, scroll a long page, export to Markdown |
| `Enter` / `p` / `P` | Ask the local AI (streams inline with persistent history) / plan my day (AI screen) |
| `j`/`k` | Scroll chat history (AI screen) |
| `c` | Clear chat history (AI screen); run an alert check (Alerts screen) |
| `m`, `L` / `U` | Switch default model, load / unload it (AI screen; `U` also on the Dashboard) |
| `k` | Acknowledge all alerts (Alerts screen) |
| `T` | Next color theme (saved) |
| `r` | Refresh now |
| `:` | Command mode (see below) |
| `q` / `Esc` | Back to the Dashboard (quits from the Dashboard) |
| `Q` / `Ctrl+C` | Quit (a running focus session keeps going in the background) |

**Mouse** (enabled by default in interactive terminals; set `TG_UI_MOUSE=false` to turn off):

| Action | Result |
| --- | --- |
| Click a tab (row 2) | Switch to that screen |
| Click a task row (Dashboard / Tasks) | Select it; click the selected row again to complete or reopen |
| Click a day row (Diary) | Select that diary entry |
| Click the composer row (AI) | Open the in-panel chat prompt |
| Scroll wheel up / down | Move selection (Dashboard / Tasks / Calendar / Diary list), scroll chat history (AI), or scroll entry text on the Diary right pane |

Hold `Shift` while dragging to select text in your terminal while mouse support is active.

**Command mode** (`:`): `:task add <title>`, `:task done|start|reopen|delete <id>`, `:focus start [min]`, `:focus stop`, `:focus 45`, `:focus pomodoro`, `:focus break [long]`, `:focus skip`, `:calendar [YYYY-MM|today]`, `:diary [DATE|write [DATE]|search TEXT|export]`, `:theme <name>`, `:ai load [model]`, `:ai unload`, `:ai use <model>`, `:tasks`, `:system`, `:reports`, `:alerts`, `:help`, `:refresh`, `:q`.

## Configuration

Settings are resolved in this order (highest first):

1. Variables exported in your environment, e.g. `TG_DB_BACKEND=sqlite tg task list`
2. A `.env` file (database settings and password) in the project root or `~/.config/terminal-guardian/.env`. See [`.env.example`](.env.example).
3. The config file `~/.config/terminal-guardian/config`, or one passed with `--config <path>`. See [`config/config.example`](config/config.example).
4. Built-in defaults

Config files are parsed as plain `KEY=value` lines (comments after a value are allowed) and are never `source`d or `eval`'d. Keep them at mode `600`.

| Key | Default | Purpose |
| --- | --- | --- |
| `TG_DB_BACKEND` | `auto` | `auto`, `postgres`, or `sqlite` |
| `TG_DB_HOST` / `PORT` / `NAME` / `USER` | `localhost` / `5432` / `terminal_guardian` / `tg_app` | PostgreSQL connection |
| `TG_SQLITE_PATH` | `~/.local/share/terminal-guardian/terminal_guardian.db` | Offline database |
| `TG_CPU_THRESHOLD` / `TG_MEMORY_THRESHOLD` / `TG_DISK_THRESHOLD` | `90` / `90` / `85` | Alert thresholds (%) |
| `TG_ALERT_COOLDOWN_MINUTES` | `30` | Minimum gap between repeated alerts |
| `TG_DEADLINE_WARN_HOURS` | `2` | Warn this long before a task is due |
| `TG_FOCUS_MINUTES` / `TG_BREAK_MINUTES` | `50` / `10` | Default focus length (1–600) and short break |
| `TG_LONG_BREAK_MINUTES` / `TG_LONG_BREAK_EVERY` | `20` / `4` | Long break length, and after how many completed sessions |
| `TG_AUTO_BREAK` | `true` | Start the break timer automatically after a session |
| `TG_FOCUS_PRESETS` | `quick:15 pomodoro:25 deep:50 long:90` | Focus presets; add your own, e.g. `exam:120` |
| `TG_DIARY_REMIND_AT` | empty (off) | Diary reminder time, `HH:MM` (24-hour); set with `tg diary remind 22:00` |
| `TG_SOUND_ENABLED` / `TG_SOUND_FILE` | `true` / system sound | Sound when a session or break ends (`pw-play`, `paplay` or the terminal bell) |
| `TG_CALENDAR_WEEK_START` | `sun` | First calendar column: `sun`, `mon` or `sat` |
| `TG_UI_THEME` | `default` | Dashboard theme: `default`, `nord`, `gruvbox`, `mono` |
| `TG_UI_MOUSE` | `true` | Enable SGR mouse clicks and scroll wheel in the dashboard (`false` to disable) |
| `TG_OLLAMA_HOST` | `http://127.0.0.1:11434` | Ollama server (loopback only unless `TG_OLLAMA_ALLOW_REMOTE=true`) |
| `TG_OLLAMA_MODEL` | first installed | Default model, e.g. `lfm3:1.7b`. If it is not installed, the first installed model is used with a warning |
| `TG_OLLAMA_KEEP_ALIVE` | `5m` | How long a model stays in RAM after a request (`1m`, `0` = right away, `-1` = keep) |
| `TG_OLLAMA_TIMEOUT` | `120` | Seconds to wait for an AI answer |
| `TG_NOTIFICATION_ENABLED` | `true` | Desktop notifications |

Environment-only display options: `TG_UI_COLOR=always|never` (or `NO_COLOR=1`), and `TG_UI_MUTED_COLOR` / `TG_UI_BORDER_COLOR` (256-color index) to tune secondary text and borders.

## Troubleshooting

<details>
<summary><code>tg diary write</code> opens vim and I don't know how to use it</summary>

Without `$EDITOR` set, Terminal Guardian uses `nano` if it is installed, then `vim`. To use nano:

```bash
sudo pacman -S nano                          # Arch (apt install nano on Ubuntu)
echo 'export EDITOR=nano' >> ~/.zshrc && exec $SHELL
```

In vim: press `i` to type, then `Esc` and `:wq` Enter to save and go back.

</details>

<details>
<summary><code>tg: command not found</code></summary>

`make install` puts the command in `~/.local/bin`. Add it to your `PATH`:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc   # or ~/.bashrc
exec $SHELL
```

</details>

<details>
<summary>The header shows <code>● Offline</code> or "Database unavailable"</summary>

Run `tg db check`. In `auto` mode Terminal Guardian should fall back to SQLite, so check that `sqlite3` is installed. To force SQLite: `TG_DB_BACKEND=sqlite tg`. For PostgreSQL, check the credentials in your `.env` and that the server is running (`systemctl status postgresql`).

</details>

<details>
<summary>AI says "Ollama is not reachable" / "server offline"</summary>

Start the server with `tg ai server start` (or `ollama serve`), then check with `tg ai server status`. Make sure a model is installed: `tg ai models`, or `ollama pull lfm3:1.7b`.

</details>

<details>
<summary>My RAM is full after using the AI</summary>

The model stays loaded for `TG_OLLAMA_KEEP_ALIVE` (default 5 minutes). Free it right away with `tg ai unload` (or `U` in the dashboard), and see [Keeping RAM free](#keeping-ram-free).

</details>

<details>
<summary>Mouse clicks instead of selecting text</summary>

Terminal Guardian enables SGR mouse tracking in the interactive dashboard. Hold `Shift` while dragging to select/copy text, or turn mouse support off with `TG_UI_MOUSE=false` in `~/.config/terminal-guardian/config`.

</details>

<details>
<summary>Colors look wrong or text is hard to read</summary>

Try another theme with `T` or `:theme mono`. Your terminal should support 256 colors (`echo $TERM` shows e.g. `xterm-256color`). `TG_UI_MUTED_COLOR=252 tg` makes secondary text brighter.

</details>

<details>
<summary>Desktop notifications do not appear</summary>

Install `notify-send` (`libnotify` on Arch, `libnotify-bin` on Ubuntu), then test with `tg alerts test`. Check that `TG_NOTIFICATION_ENABLED` is `true`.

</details>

## Project structure

```text
Terminal_Guardian/
├── bin/tg                      # CLI entry point and command router
├── src/
│   ├── core/                   # Config, logging, utils, validation, database (PostgreSQL + SQLite)
│   ├── productivity/           # Tasks, categories, focus sessions, reminders, calendar, diary
│   ├── monitor/                # CPU, memory, disk, network, processes
│   ├── alerts/                 # Rules, checker, desktop notifications
│   ├── ai/                     # Ollama client, prompts, context, task-tool, assistant
│   ├── reports/                # Daily and weekly summaries
│   └── ui/dashboard.sh         # Interactive TUI
├── database/
│   ├── migrations/             # Ordered PostgreSQL migrations (applied automatically)
│   └── sqlite_schema.sql       # Offline schema, including sync triggers
├── config/config.example       # Example user config
├── systemd/                    # User service + timer for `tg alerts check`
├── completions/                # Tab completion for bash (tg.bash) and zsh (_tg)
├── tests/                      # Bats test suites (isolated, never touch your real DB)
├── .github/workflows/ci.yml    # CI: syntax, ShellCheck, Bats
├── install.sh / uninstall.sh   # User-level install; uninstall keeps your data unless --purge
└── Makefile                    # lint, syntax, test, check-deps, install
```

## Development

```bash
make syntax     # bash -n on every script
make lint       # ShellCheck
make test       # Bats suite (uses a temporary SQLite DB; .env is ignored)
make check-deps # required and optional tools
```

Dev tools on Arch Linux: `sudo pacman -S shellcheck bats`. On Ubuntu: `sudo apt install shellcheck bats`.

GitHub Actions ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs the syntax check, ShellCheck (warnings and errors) and the Bats suite on every push to `main` and on pull requests.

**Requirements:** `bash` 4.3+, `sqlite3` and/or `psql`, GNU coreutils. Recommended: `jq` and `curl` (AI), `notify-send` (notifications), `systemd` (background timer). Optional: `ollama`, `shellcheck`, `bats`.

## License

MIT, see [LICENSE](LICENSE).
