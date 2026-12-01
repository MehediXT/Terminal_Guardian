#!/usr/bin/env bash
# Read-only CPU and load average monitoring via /proc/stat and /proc/loadavg.

if [[ -n "${_TG_MONITOR_CPU_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_CPU_LOADED=1

# Human-readable size from KiB: 1536 -> "1.5 MiB"
tg_monitor_kb_human() {
    awk -v kb="${1:-0}" 'BEGIN {
        split("KiB MiB GiB TiB", u, " "); i = 1; v = kb + 0
        while (v >= 1024 && i < 4) { v /= 1024; i++ }
        printf (i == 1 ? "%d %s" : "%.1f %s"), v, u[i]
    }'
}

# Common option parser for monitor subcommands: sets _MON_JSON and _MON_INTERVAL.
_tg_monitor_parse_common() {
    _MON_JSON="false"
    _MON_INTERVAL="0.5"
    _MON_EXTRA=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --json) _MON_JSON="true"; shift ;;
            -i|--interval)
                if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
                    tg_log_error "Option $1 requires a number of seconds."
                    return "$TG_EXIT_USAGE"
                fi
                _MON_INTERVAL="$2"; shift 2
                ;;
            *) _MON_EXTRA+=("$1"); shift ;;
        esac
    done
}

_tg_monitor_read_cpu_counters() {
    local -n _tot=$1 _idl=$2
    local _c u n s i w q sq st
    read -r _c u n s i w q sq st _ < /proc/stat
    _idl=$(( i + w ))
    _tot=$(( u + n + s + i + w + q + sq + st ))
}

# Sample CPU utilisation over an interval. Sets:
#   TG_MON_CPU_PCT, TG_MON_CPU_CORES, TG_MON_LOAD1, TG_MON_LOAD5, TG_MON_LOAD15
tg_monitor_cpu_sample() {
    local interval="${1:-0.5}"
    TG_MON_CPU_PCT=0
    TG_MON_CPU_CORES="$(nproc 2>/dev/null || printf '1')"
    TG_MON_LOAD1="0.00"; TG_MON_LOAD5="0.00"; TG_MON_LOAD15="0.00"

    if [[ -r /proc/stat ]]; then
        local t1 i1 t2 i2
        _tg_monitor_read_cpu_counters t1 i1
        sleep "$interval"
        _tg_monitor_read_cpu_counters t2 i2
        local dt=$(( t2 - t1 )) di=$(( i2 - i1 ))
        (( dt > 0 )) && TG_MON_CPU_PCT=$(( (100 * (dt - di) + dt / 2) / dt ))
    fi
    if [[ -r /proc/loadavg ]]; then
        read -r TG_MON_LOAD1 TG_MON_LOAD5 TG_MON_LOAD15 _ < /proc/loadavg
    fi
}

tg_monitor_cpu() {
    _tg_monitor_parse_common "$@" || return $?
    tg_monitor_cpu_sample "$_MON_INTERVAL"

    local model=""
    if [[ -r /proc/cpuinfo ]]; then
        model="$(awk -F': ' '/^model name/ { print $2; exit }' /proc/cpuinfo)"
    fi

    if [[ "$_MON_JSON" == "true" ]]; then
        printf '{"cpu_percent":%s,"cores":%s,"load":[%s,%s,%s],"model":"%s"}\n' \
            "$TG_MON_CPU_PCT" "$TG_MON_CPU_CORES" "$TG_MON_LOAD1" "$TG_MON_LOAD5" "$TG_MON_LOAD15" \
            "$(tg_json_escape "$model")"
        return 0
    fi

    tg_cli_colors
    printf '%sCPU%s\n' "$C_BOLD" "$C_RST"
    printf '  Usage        : %3s%%  %s\n' "$TG_MON_CPU_PCT" "$(tg_bar "$TG_MON_CPU_PCT" 24)"
    printf '  Cores        : %s\n' "$TG_MON_CPU_CORES"
    [[ -n "$model" ]] && printf '  Model        : %s\n' "$model"
    printf '  Load average : %s, %s, %s (1, 5, 15 min)\n' "$TG_MON_LOAD1" "$TG_MON_LOAD5" "$TG_MON_LOAD15"
}
