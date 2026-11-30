#!/usr/bin/env bash
# Task category management module for Terminal Guardian (Phase 3).

if [[ -n "${_TG_PRODUCTIVITY_CATEGORIES_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_CATEGORIES_LOADED=1

tg_categories_list() {
    tg_log_warn "Category listing is scheduled for Phase 3 (Productivity manager)."
    return "$TG_EXIT_OK"
}
