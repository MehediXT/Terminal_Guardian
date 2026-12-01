#!/usr/bin/env bash
# Read-only memory monitoring via /proc/meminfo.

if [[ -n "${_TG_MONITOR_MEMORY_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_MEMORY_LOADED=1

# Sets TG_MON_MEM_{TOTAL,AVAIL,USED}_KB, TG_MON_MEM_PCT,
#      TG_MON_SWAP_{TOTAL,USED}_KB, TG_MON_SWAP_PCT
tg_monitor_memory_sample() {
    TG_MON_MEM_TOTAL_KB=0; TG_MON_MEM_AVAIL_KB=0; TG_MON_MEM_USED_KB=0; TG_MON_MEM_PCT=0
    TG_MON_SWAP_TOTAL_KB=0; TG_MON_SWAP_USED_KB=0; TG_MON_SWAP_PCT=0
    [[ -r /proc/meminfo ]] || return 0

    local key val _unit swap_free=0
    while read -r key val _unit; do
        case "$key" in
            MemTotal:)     TG_MON_MEM_TOTAL_KB="$val" ;;
            MemAvailable:) TG_MON_MEM_AVAIL_KB="$val" ;;
            SwapTotal:)    TG_MON_SWAP_TOTAL_KB="$val" ;;
            SwapFree:)     swap_free="$val" ;;
        esac
    done < /proc/meminfo

    if (( TG_MON_MEM_TOTAL_KB > 0 )); then
        TG_MON_MEM_USED_KB=$(( TG_MON_MEM_TOTAL_KB - TG_MON_MEM_AVAIL_KB ))
        TG_MON_MEM_PCT=$(( (100 * TG_MON_MEM_USED_KB + TG_MON_MEM_TOTAL_KB / 2) / TG_MON_MEM_TOTAL_KB ))
    fi
    if (( TG_MON_SWAP_TOTAL_KB > 0 )); then
        TG_MON_SWAP_USED_KB=$(( TG_MON_SWAP_TOTAL_KB - swap_free ))
        TG_MON_SWAP_PCT=$(( (100 * TG_MON_SWAP_USED_KB + TG_MON_SWAP_TOTAL_KB / 2) / TG_MON_SWAP_TOTAL_KB ))
    fi
}

tg_monitor_memory() {
    _tg_monitor_parse_common "$@" || return $?
    tg_monitor_memory_sample

    if [[ "$_MON_JSON" == "true" ]]; then
        printf '{"memory_percent":%s,"total_kb":%s,"used_kb":%s,"available_kb":%s,"swap_percent":%s,"swap_total_kb":%s,"swap_used_kb":%s}\n' \
            "$TG_MON_MEM_PCT" "$TG_MON_MEM_TOTAL_KB" "$TG_MON_MEM_USED_KB" "$TG_MON_MEM_AVAIL_KB" \
            "$TG_MON_SWAP_PCT" "$TG_MON_SWAP_TOTAL_KB" "$TG_MON_SWAP_USED_KB"
        return 0
    fi

    tg_cli_colors
    printf '%sMemory%s\n' "$C_BOLD" "$C_RST"
    printf '  RAM          : %3s%%  %s  %s / %s (available %s)\n' \
        "$TG_MON_MEM_PCT" "$(tg_bar "$TG_MON_MEM_PCT" 24)" \
        "$(tg_monitor_kb_human "$TG_MON_MEM_USED_KB")" "$(tg_monitor_kb_human "$TG_MON_MEM_TOTAL_KB")" \
        "$(tg_monitor_kb_human "$TG_MON_MEM_AVAIL_KB")"
    if (( TG_MON_SWAP_TOTAL_KB > 0 )); then
        printf '  Swap         : %3s%%  %s  %s / %s\n' \
            "$TG_MON_SWAP_PCT" "$(tg_bar "$TG_MON_SWAP_PCT" 24)" \
            "$(tg_monitor_kb_human "$TG_MON_SWAP_USED_KB")" "$(tg_monitor_kb_human "$TG_MON_SWAP_TOTAL_KB")"
    else
        printf '  Swap         : not configured\n'
    fi
}
