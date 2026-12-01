#!/usr/bin/env bash
# Local AI assistant CLI handler (Ollama).

if [[ -n "${_TG_AI_ASSISTANT_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_AI_ASSISTANT_LOADED=1

tg_ai_usage() {
    cat <<'EOF'
Usage: tg ai <subcommand>

Subcommands:
  chat            Interactive chat with your local model (/help inside for commands)
  ask <question>  One-shot question, answered with your task list as context
  plan            Suggest a plan for the rest of today from your active tasks
  breakdown <id>  Break a task into smaller, time-boxed steps
  review [days]   Review completed tasks and focus history (default: 7 days)
  explain-system  Explain current system metrics in plain language
  models          List installed Ollama models

Configuration: TG_OLLAMA_HOST (default http://127.0.0.1:11434), TG_OLLAMA_MODEL
(default: first installed model), TG_OLLAMA_TIMEOUT (seconds).
Everything runs locally; model output is only displayed, never executed.
EOF
}

# Run one system+user exchange and stream the answer.
_tg_ai_one_shot() {
    local user_prompt="$1"
    local messages
    messages="$(jq -cn --arg s "$(tg_ai_prompt_system_guard)" --arg p "$user_prompt" \
        '[{role: "system", content: $s}, {role: "user", content: $p}]')" || return "$TG_EXIT_ERROR"
    tg_cli_colors
    printf '%s[%s]%s\n' "$C_DIM" "$TG_AI_MODEL" "$C_RST"
    tg_ollama_chat "$messages"
}

tg_ai_chat() {
    if [[ ! -t 0 ]]; then
        tg_log_error "tg ai chat needs an interactive terminal; use 'tg ai ask <question>' in scripts."
        return "$TG_EXIT_USAGE"
    fi
    tg_cli_colors
    local messages
    messages="$(jq -cn --arg s "$(tg_ai_prompt_system_guard)" '[{role: "system", content: $s}]')"

    printf '%sTerminal Guardian AI%s — model %s (local). Type /help for commands, /exit to quit.\n' \
        "$C_BOLD" "$C_RST" "$TG_AI_MODEL"

    local line
    while true; do
        if ! IFS= read -r -e -p "you> " line; then
            printf '\n'
            break
        fi
        line="$(tg_trim "$line")"
        [[ -z "$line" ]] && continue
        history -s "$line" 2>/dev/null || true
        case "$line" in
            /exit|/quit|/q) break ;;
            /help)
                printf '  /context  add your current tasks and today'"'"'s activity to the conversation\n'
                printf '  /system   add a live system snapshot to the conversation\n'
                printf '  /clear    start a fresh conversation\n'
                printf '  /exit     leave the chat\n'
                continue
                ;;
            /clear)
                messages="$(jq -cn --arg s "$(tg_ai_prompt_system_guard)" '[{role: "system", content: $s}]')"
                printf '  (conversation cleared)\n'
                continue
                ;;
            /context|/system)
                local ctx
                if [[ "$line" == "/context" ]]; then
                    ctx="$(tg_ai_build_context)" || continue
                else
                    ctx="$(tg_ai_context_system)"
                fi
                messages="$(jq -c --arg c "Here is my current data:"$'\n'"$ctx" '. + [{role: "user", content: $c}, {role: "assistant", content: "Got it. I have your data."}]' <<< "$messages")"
                printf '  (added %d lines of context)\n' "$(wc -l <<< "$ctx")"
                continue
                ;;
            /*)
                printf '  Unknown command %s (try /help)\n' "$line"
                continue
                ;;
        esac

        messages="$(jq -c --arg c "$line" '. + [{role: "user", content: $c}]' <<< "$messages")"
        printf '%sai>%s ' "$C_CYAN" "$C_RST"
        if tg_ollama_chat "$messages"; then
            messages="$(jq -c --arg c "$TG_AI_LAST_REPLY" '. + [{role: "assistant", content: $c}]' <<< "$messages")"
        else
            # Drop the unanswered question so the conversation stays consistent.
            messages="$(jq -c '.[:-1]' <<< "$messages")"
        fi
    done
}

tg_ai_breakdown() {
    local task_id="${1:-}"
    [[ -n "$task_id" ]] || { tg_log_error "Task ID is required. Usage: tg ai breakdown <id>"; return "$TG_EXIT_USAGE"; }
    tg_validate_positive_int "$task_id" "task ID" || return $?

    local row
    row="$(tg_db_select "
        SELECT t.title, COALESCE(t.description, ''), t.priority, t.status,
               COALESCE(TO_CHAR(t.deadline, 'YYYY-MM-DD HH24:MI'), 'none'), COALESCE(t.estimated_minutes::TEXT, 'unknown')
        FROM tasks t WHERE t.id = :'tid'::BIGINT;
    " "
        SELECT t.title, REPLACE(COALESCE(t.description, ''), char(10), ' '), t.priority, t.status,
               COALESCE(strftime('%Y-%m-%d %H:%M', t.deadline, 'localtime'), 'none'), COALESCE(CAST(t.estimated_minutes AS TEXT), 'unknown')
        FROM tasks t WHERE t.id = ${task_id};
    " -v tid="$task_id")" || return $?
    if [[ -z "$row" ]]; then
        tg_log_error "Task #$task_id not found."
        return "$TG_EXIT_ERROR"
    fi
    local title desc prio status dl est
    IFS=$'\x1f' read -r title desc prio status dl est <<< "$row"
    local ctx
    ctx="Task #$task_id: $title
Description: ${desc:-none}
Priority: $prio | Status: $status | Deadline: $dl | Estimate: $est minutes"
    _tg_ai_one_shot "$(tg_ai_prompt_breakdown "$ctx")"
}

tg_ai_cmd() {
    local subcmd="${1:-help}"
    shift || true

    case "$subcmd" in
        -h|--help|help)
            tg_ai_usage
            return 0
            ;;
        chat|ask|plan|breakdown|review|explain-system|models) ;;
        *)
            tg_log_error "Unknown ai subcommand: $subcmd"
            tg_ai_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac

    tg_ollama_require || return $?
    if [[ "$subcmd" == "models" ]]; then
        local models
        models="$(tg_ollama_list_models)"
        if [[ -z "$models" ]]; then
            printf 'No models installed. Try: ollama pull llama3.2\n'
        else
            printf '%s\n' "$models" | sed "s/^/  /"
            printf 'Configured: %s\n' "${TG_OLLAMA_MODEL:-(auto: first installed)}"
        fi
        return 0
    fi
    tg_ollama_pick_model || return $?
    case "$subcmd" in
        chat|ask|plan|breakdown|review) tg_db_resolve_backend || return $? ;;
    esac

    case "$subcmd" in
        chat)
            tg_ai_chat
            ;;
        ask)
            local question="$*"
            [[ -n "${question//[[:space:]]/}" ]] || { tg_log_error "Usage: tg ai ask <question>"; return "$TG_EXIT_USAGE"; }
            local ctx
            ctx="$(tg_ai_build_context)" || return $?
            _tg_ai_one_shot "$ctx"$'\n\n'"Question: $question"
            ;;
        plan)
            local ctx
            ctx="$(tg_ai_build_context)" || return $?
            _tg_ai_one_shot "$(tg_ai_prompt_plan "$ctx")"
            ;;
        breakdown)
            tg_ai_breakdown "$@"
            ;;
        review)
            local days="${1:-7}"
            tg_validate_positive_int "$days" "days" || return $?
            local ctx
            ctx="$(tg_ai_context_recent "$days")" || return $?
            _tg_ai_one_shot "$(tg_ai_prompt_review "$ctx")"
            ;;
        explain-system)
            _tg_ai_one_shot "$(tg_ai_prompt_explain_system "$(tg_ai_context_system)")"
            ;;
    esac
}
