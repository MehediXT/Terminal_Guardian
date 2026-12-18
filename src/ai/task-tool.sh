#!/usr/bin/env bash
# The model can propose a task. Only Terminal Guardian can write it.

# Validate the fields again before rendering or writing. Never evaluate model output.
tg_ai_task_validate() {
    local proposal="$1" due
    jq -ce '
        select(type == "object" and keys == ["due_date", "title"])
        | select(.title | type == "string" and length <= 200
            and test("\\S") and (test("[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]") | not))
        | select(.due_date | type == "string" and
            (. == "" or (length == 10 and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))))
    ' <<< "$proposal" >/dev/null 2>&1 || return 1
    due="$(jq -r .due_date <<< "$proposal")" || return 1
    [[ -z "$due" || "$(date -d "$due" +%F 2>/dev/null)" == "$due" ]]
}

tg_ai_task_extract() {
    local proposal
    proposal="$(jq -ce '
        .message.tool_calls
        | select(type == "array" and length == 1)
        | .[0].function
        | select(.name == "create_task")
        | .arguments
    ' <<< "$1" 2>/dev/null)" || return 1
    tg_ai_task_validate "$proposal" || return 1
    printf '%s\n' "$proposal"
}

tg_ai_task_propose() {
    local request="$1" today tomorrow context system payload reply
    # Do not send this task request to a remote Ollama server.
    local loopback_re='^https?://(localhost|127[.]0[.]0[.]1|\[::1\])(:[0-9]+)?/?$'
    if [[ ! "${TG_OLLAMA_HOST:-}" =~ $loopback_re ]]; then
        tg_log_error "AI task proposals require an Ollama server on localhost, 127.0.0.1, or [::1]."
        return 1
    fi
    [[ -n "${request//[[:space:]]/}" && "${#request}" -le 4000 ]] || {
        tg_log_error "Enter a task request of 1–4000 characters."
        return 1
    }
    tg_ollama_require || return $?
    tg_ollama_pick_model || return $?
    today="$(date +%F)" || return 1
    tomorrow="$(date -d tomorrow +%F)" || return 1
    context="$(tg_ai_context_tasks 2>/dev/null)" || context="Active-task context unavailable."
    system="$(tg_ai_prompt_task_tool "$today" "$tomorrow")" || return 1
    payload="$(jq -cn --arg model "$TG_AI_MODEL" --arg request "$request" \
        --arg system "$system" --arg context "$context" \
        '{
            model: $model, stream: false, think: false,
            options: {temperature: 0, num_predict: 768},
            messages: [
                {role: "system", content: $system},
                {role: "user", content: ({request: $request, active_tasks: $context} | tojson)}
            ],
            tools: [{type: "function", function: {
                name: "create_task",
                description: "Propose one Terminal Guardian task for the user to review. Does not run its title.",
                parameters: {
                    type: "object", additionalProperties: false, required: ["title", "due_date"],
                    properties: {
                        title: {type: "string", description: "Task title, 1 to 200 characters"},
                        due_date: {type: "string", description: "Local YYYY-MM-DD due date, or empty string"}
                    }
                }
            }}]
        }')" || return 1
    reply="$(curl -fsS --max-time "${TG_OLLAMA_TIMEOUT:-120}" --max-filesize 262144 \
        -H 'Content-Type: application/json' --data-binary "$payload" "$(_tg_ollama_base)/api/chat")" || {
        tg_log_error "Could not get a task proposal. Check that the selected Ollama model supports tool calls."
        return 1
    }
    tg_ai_task_extract "$reply" || {
        tg_log_error "No valid single-task proposal. Nothing was added."
        return 1
    }
}

tg_ai_task_preview() {
    local proposal="$1" title due
    tg_ai_task_validate "$proposal" || return 1
    title="$(jq -r .title <<< "$proposal")" || return 1
    due="$(jq -r .due_date <<< "$proposal")" || return 1
    if [[ -n "$due" ]]; then
        printf 'Add task “%s” due %s? [y/N]: ' "$title" "$due"
    else
        printf 'Add task “%s” with no due date? [y/N]: ' "$title"
    fi
}

tg_ai_task_commit() {
    local proposal="$1" title due
    tg_ai_task_validate "$proposal" || return 1
    title="$(jq -r .title <<< "$proposal")" || return 1
    due="$(jq -r .due_date <<< "$proposal")" || return 1
    local -a args=(--title "$title")
    [[ -z "$due" ]] || args+=(--deadline "$due")
    tg_load_module "productivity/tasks.sh" || return $?
    tg_task_add "${args[@]}"
}

tg_ai_task_cli() {
    if [[ ! -t 0 ]]; then
        tg_log_error "Use an interactive terminal to review and confirm the task."
        return 1
    fi
    local proposal preview answer
    proposal="$(tg_ai_task_propose "$*")" || return $?
    preview="$(tg_ai_task_preview "$proposal")" || return 1
    printf '%s' "$preview"
    if ! IFS= read -r answer || [[ "$answer" != [yY] ]]; then
        printf 'Cancelled. Nothing was added.\n'
        return 0
    fi
    tg_ai_task_commit "$proposal"
}
