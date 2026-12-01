#!/usr/bin/env bash
# Read-only top process listing via ps, plus the unified `tg system status` view.

if [[ -n "${_TG_MONITOR_PROCESSES_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_PROCESSES_LOADED=1

tg_monitor_processes() {
    local sort_key="cpu" limit=10
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: tg system processes [--sort cpu|mem] [--limit <n>]
EOF
                return "$TG_EXIT_OK"
                ;;
            -s|--sort)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires cpu or mem."; return "$TG_EXIT_USAGE"; }
                case "$2" in
                    cpu|mem) sort_key="$2" ;;
                    *) tg_log_error "Invalid sort key '$2': expected cpu or mem."; return "$TG_EXIT_USAGE" ;;
                esac
                shift 2
                ;;
            -n|--limit)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires a number."; return "$TG_EXIT_USAGE"; }
                tg_validate_positive_int "$2" "limit" || return $?
                limit="$2"
                shift 2
                ;;
            *)
                tg_log_error "Unknown option for system processes: $1"
                return "$TG_EXIT_USAGE"
                ;;
        esac
    done

    tg_require_cmd ps || return $?
    tg_cli_colors
    printf '%sTop processes by %s%s\n' "$C_BOLD" "${sort_key^^}" "$C_RST"
    ps -eo pid,user:12,%cpu,%mem,rss,etime,comm --sort="-%${sort_key}" 2>/dev/null \
        | head -n "$(( limit + 1 ))" \
        | awk 'NR == 1 { printf "  %-8s %-12s %6s %6s %10s %12s %s\n", "PID", "USER", "%CPU", "%MEM", "RSS", "ELAPSED", "COMMAND"; next }
               { rss = $5 / 1024; printf "  %-8s %-12s %6s %6s %8.1f M %12s %s\n", $1, $2, $3, $4, rss, $6, $7 }'
}

_tg_monitor_uptime_human() {
    local up_raw up_sec
    [[ -r /proc/uptime ]] || { printf 'unknown'; return 0; }
    read -r up_raw _ < /proc/uptime
    up_sec="${up_raw%%.*}"
    local d=$(( up_sec / 86400 )) h=$(( (up_sec % 86400) / 3600 )) m=$(( (up_sec % 3600) / 60 ))
    if (( d > 0 )); then
        printf '%dd %dh %dm' "$d" "$h" "$m"
    else
        printf '%dh %dm' "$h" "$m"
    fi
}

# Collect CPU, memory, disk (/) and load into TG_MON_* variables.
tg_monitor_snapshot() {
    tg_monitor_cpu_sample "${1:-0.5}"
    tg_monitor_memory_sample
    tg_monitor_disk_sample /
}

tg_monitor_status() {
    _tg_monitor_parse_common "$@" || return $?
    tg_monitor_snapshot "$_MON_INTERVAL"

    local host kernel uptime_h
    host="$(hostname 2>/dev/null || cat /proc/sys/kernel/hostname 2>/dev/null || printf 'unknown')"
    kernel="$(uname -r 2>/dev/null || printf 'unknown')"
    uptime_h="$(_tg_monitor_uptime_human)"

    if [[ "$_MON_JSON" == "true" ]]; then
        printf '{"host":"%s","kernel":"%s","uptime":"%s","cpu_percent":%s,"cores":%s,"load":[%s,%s,%s],"memory_percent":%s,"memory_used_kb":%s,"memory_total_kb":%s,"swap_percent":%s,"disk_percent":%s,"disk_used_kb":%s,"disk_size_kb":%s}\n' \
            "$(tg_json_escape "$host")" "$(tg_json_escape "$kernel")" "$uptime_h" \
            "$TG_MON_CPU_PCT" "$TG_MON_CPU_CORES" "$TG_MON_LOAD1" "$TG_MON_LOAD5" "$TG_MON_LOAD15" \
            "$TG_MON_MEM_PCT" "$TG_MON_MEM_USED_KB" "$TG_MON_MEM_TOTAL_KB" "$TG_MON_SWAP_PCT" \
            "$TG_MON_DISK_PCT" "$TG_MON_DISK_USED_KB" "$TG_MON_DISK_SIZE_KB"
        return 0
    fi

    tg_cli_colors
    local cpu_t="${TG_CPU_THRESHOLD:-90}" mem_t="${TG_MEMORY_THRESHOLD:-90}" disk_t="${TG_DISK_THRESHOLD:-85}"
    _tg_status_flag() { if (( $1 >= $2 )); then printf '%s!%s' "$C_RED" "$C_RST"; else printf ' '; fi; }

    printf '%sSystem status%s  %s  (kernel %s, up %s)\n' "$C_BOLD" "$C_RST" "$host" "$kernel" "$uptime_h"
    tg_print_hr
    printf '%s CPU     : %3s%%  %s  load %s %s %s (%s cores)\n' \
        "$(_tg_status_flag "$TG_MON_CPU_PCT" "$cpu_t")" "$TG_MON_CPU_PCT" "$(tg_bar "$TG_MON_CPU_PCT" 24)" \
        "$TG_MON_LOAD1" "$TG_MON_LOAD5" "$TG_MON_LOAD15" "$TG_MON_CPU_CORES"
    printf '%s Memory  : %3s%%  %s  %s / %s\n' \
        "$(_tg_status_flag "$TG_MON_MEM_PCT" "$mem_t")" "$TG_MON_MEM_PCT" "$(tg_bar "$TG_MON_MEM_PCT" 24)" \
        "$(tg_monitor_kb_human "$TG_MON_MEM_USED_KB")" "$(tg_monitor_kb_human "$TG_MON_MEM_TOTAL_KB")"
    if (( TG_MON_SWAP_TOTAL_KB > 0 )); then
        printf '  Swap    : %3s%%  %s  %s / %s\n' \
            "$TG_MON_SWAP_PCT" "$(tg_bar "$TG_MON_SWAP_PCT" 24)" \
            "$(tg_monitor_kb_human "$TG_MON_SWAP_USED_KB")" "$(tg_monitor_kb_human "$TG_MON_SWAP_TOTAL_KB")"
    fi
    printf '%s Disk /  : %3s%%  %s  %s / %s\n' \
        "$(_tg_status_flag "$TG_MON_DISK_PCT" "$disk_t")" "$TG_MON_DISK_PCT" "$(tg_bar "$TG_MON_DISK_PCT" 24)" \
        "$(tg_monitor_kb_human "$TG_MON_DISK_USED_KB")" "$(tg_monitor_kb_human "$TG_MON_DISK_SIZE_KB")"
    printf '\n%sThresholds: CPU %s%%, memory %s%%, disk %s%% (! = over threshold)%s\n' \
        "$C_DIM" "$cpu_t" "$mem_t" "$disk_t" "$C_RST"
}
