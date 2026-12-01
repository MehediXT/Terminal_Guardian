#!/usr/bin/env bash
# Prompt templates for the optional local AI assistant.

if [[ -n "${_TG_AI_PROMPTS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_AI_PROMPTS_LOADED=1

tg_ai_prompt_system_guard() {
    printf '%s' "You are Terminal Guardian's local productivity assistant for a Linux user. Be concise and practical; use short bullet lists. Base answers only on the data provided; say so when data is missing. Your advice is read-only: never claim to have changed tasks, and never suggest destructive or unverified shell commands (no rm -rf, curl|sh, sudo changes)."
}

tg_ai_prompt_plan() {
    printf '%s\n\n%s' "$1" "Create a realistic plan for the rest of today from the active tasks above. Prioritise overdue and critical/high-priority items and imminent deadlines. Group the work into focus blocks of about ${TG_FOCUS_MINUTES:-50} minutes with ${TG_BREAK_MINUTES:-10}-minute breaks, reference tasks by #id, and flag anything that will not fit today."
}

tg_ai_prompt_breakdown() {
    printf '%s\n\n%s' "$1" "Break this task into 3-8 concrete, ordered sub-steps that each take 15-50 minutes. For each step give a short imperative title and a time estimate in minutes. Finish with the single best first action to start right now."
}

tg_ai_prompt_review() {
    printf '%s\n\n%s' "$1" "Review this activity. Summarise what was accomplished, how focus time was used, and patterns worth noticing (e.g. interrupted sessions, overdue work). Give three specific, actionable suggestions for tomorrow."
}

tg_ai_prompt_explain_system() {
    printf '%s\n\n%s' "$1" "Explain this Linux system snapshot in plain language for a student. Say whether anything looks unhealthy (CPU, memory pressure, swap, disk space, load relative to core count) and which processes are responsible. Suggest safe, non-destructive next steps."
}
