# Bash completion for Terminal Guardian (tg).
#
# Installed by `make install` to ~/.local/share/bash-completion/completions/tg
# (loaded automatically by the bash-completion package), or load it yourself:
#   source <(tg completion bash)

_tg_complete_words() {
    mapfile -t COMPREPLY < <(compgen -W "$1" -- "$cur")
}

# Dynamic values (task IDs, categories, models, presets) come from tg itself.
# Values may contain spaces (categories) or colons (model names such as
# qwen2.5-coder:7b), so split on newlines and undo bash's split at ":".
_tg_complete_dynamic() {
    local kind="$1" values
    values="$(tg completion "__${kind}" 2>/dev/null | cut -f1)"
    mapfile -t COMPREPLY < <(IFS=$'\n'; compgen -W "$values" -- "$cur")
    if declare -F __ltrim_colon_completions >/dev/null 2>&1; then
        __ltrim_colon_completions "$cur"
    fi
}

_tg() {
    local cur prev cmd="" sub="" i word
    local -a words
    local cword
    COMPREPLY=()
    if declare -F _get_comp_words_by_ref >/dev/null 2>&1; then
        # bash-completion: keep "model:tag" as one word.
        _get_comp_words_by_ref -n : cur prev words cword
    else
        words=("${COMP_WORDS[@]}")
        cword=$COMP_CWORD
        cur="${words[cword]}"
        prev="${words[cword-1]}"
    fi

    # Find the command and subcommand, skipping global options.
    for (( i = 1; i < cword; i++ )); do
        word="${words[i]}"
        case "$word" in
            -c|--config) (( i++ )); continue ;;
            -*) continue ;;
        esac
        if [[ -z "$cmd" ]]; then
            cmd="$word"
        elif [[ -z "$sub" ]]; then
            sub="$word"
            break
        fi
    done

    # Values for the option just typed.
    case "$prev" in
        -c|--config|-o|--output)
            mapfile -t COMPREPLY < <(compgen -f -- "$cur"); return 0 ;;
        -p|--priority)
            [[ "$cmd" == "task" ]] && { _tg_complete_words "low medium high critical"; return 0; } ;;
        -s|--status)
            _tg_complete_words "pending in_progress completed cancelled"; return 0 ;;
        --category)
            _tg_complete_dynamic categories; return 0 ;;
        -t|--task)
            if [[ "$cmd" != "task" ]]; then _tg_complete_dynamic tasks; return 0; fi ;;
        --preset)
            _tg_complete_dynamic presets; return 0 ;;
        --sort)
            _tg_complete_words "cpu mem"; return 0 ;;
        -w|--week-start)
            _tg_complete_words "sun mon sat"; return 0 ;;
        -d|--date)
            [[ "$cmd" == "report" || "$cmd" == "diary" ]] && { _tg_complete_words "today yesterday"; return 0; } ;;
        -m|--mood)
            [[ "$cmd" == "diary" ]] && { _tg_complete_words "1 2 3 4 5 6 7 8 9 10"; return 0; } ;;
    esac

    if [[ -z "$cmd" ]]; then
        if [[ "$cur" == -* ]]; then
            _tg_complete_words "-c --config -v --version -h --help"
        else
            _tg_complete_words "dashboard task category focus reminder system alerts ai report calendar diary db backup restore help completion"
        fi
        return 0
    fi

    if [[ -z "$sub" ]]; then
        case "$cmd" in
            task)      _tg_complete_words "add list today show update start complete reopen delete overdue search" ;;
            category)  _tg_complete_words "list add delete" ;;
            focus)     _tg_complete_words "start status watch pause resume stop history break skip presets" ;;
            reminder|reminders|remind) _tg_complete_words "add list delete check" ;;
            system|sys) _tg_complete_words "status cpu memory disk network processes" ;;
            alerts|alert) _tg_complete_words "list config check history ack test enable disable" ;;
            ai)        _tg_complete_words "chat ask add-task plan breakdown review explain-system models ps load unload use server" ;;
            report|reports) _tg_complete_words "daily weekly" ;;
            calendar|cal)
                if [[ "$cur" == -* ]]; then _tg_complete_words "--day --week-start --help"
                else _tg_complete_words "next prev"; fi ;;
            diary|journal|notes) _tg_complete_words "write add mood show list search stats delete export remind" ;;
            db)        _tg_complete_words "check migrate sync status" ;;
            dashboard|dash) _tg_complete_words "--once --help" ;;
            help)      _tg_complete_words "dashboard task category focus reminder system alerts ai report calendar diary db backup restore" ;;
            completion) _tg_complete_words "bash zsh" ;;
        esac
        return 0
    fi

    # Options and arguments of a subcommand.
    local opts=""
    case "$cmd $sub" in
        "task add")       opts="--priority --category --deadline --description --estimate" ;;
        "task list")      opts="--all --category --limit --priority --search --status" ;;
        "task update")    opts="--title --priority --status --deadline --description --estimate --category" ;;
        "task delete")    opts="--yes" ;;
        "task search")    opts="--active --limit" ;;
        "task show"|"task start"|"task complete"|"task reopen")
            [[ "$cur" != -* ]] && { _tg_complete_dynamic tasks; return 0; } ;;
        "category delete") opts="--yes" ;;
        "focus start")    opts="--task --minutes --preset --watch" ;;
        "focus stop")     opts="--cancel --note" ;;
        "focus history")  opts="--limit --task" ;;
        "focus break")    opts="--minutes --long" ;;
        "reminder add"|"reminders add"|"remind add") opts="--at --task" ;;
        "reminder list"|"reminders list"|"remind list") opts="--all" ;;
        "system "*)       opts="--json --interval" ; [[ "$sub" == "processes" ]] && opts="--sort --limit" ;;
        "alerts check"|"alert check") opts="--quiet" ;;
        "alerts history"|"alert history") opts="--limit --unack" ;;
        "alerts ack"|"alert ack") _tg_complete_words "all"; return 0 ;;
        "ai load"|"ai unload"|"ai use") _tg_complete_dynamic models; return 0 ;;
        "ai server")      _tg_complete_words "start stop restart status"; return 0 ;;
        "report "*|"reports "*) opts="--date" ;;
        "diary write"|"diary edit") opts="--mood --date" ;;
        "diary add")      opts="--mood --date" ;;
        "diary mood")     opts="--date" ;;
        "diary show"|"diary delete")
            if [[ "$cur" != -* ]]; then _tg_complete_words "today yesterday"; return 0; fi
            [[ "$sub" == "delete" ]] && opts="--yes" ;;
        "diary list")     opts="--limit --month" ;;
        "diary stats")    opts="--days" ;;
        "diary export")   opts="--output" ;;
        "diary remind")   _tg_complete_words "off 21:00 22:00 23:00"; return 0 ;;
    esac
    [[ -n "$opts" ]] && _tg_complete_words "$opts --help"
    return 0
}

complete -F _tg tg
