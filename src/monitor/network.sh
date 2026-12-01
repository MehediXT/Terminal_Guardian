#!/usr/bin/env bash
# Read-only network interface counter monitoring via /sys/class/net.

if [[ -n "${_TG_MONITOR_NETWORK_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_NETWORK_LOADED=1

_tg_monitor_rate_human() {
    awk -v b="${1:-0}" 'BEGIN {
        if (b >= 1048576) printf "%.1f MB/s", b / 1048576
        else if (b >= 1024) printf "%.1f KB/s", b / 1024
        else printf "%d B/s", b
    }'
}

_tg_monitor_net_read() {
    local -n _rx=$1 _tx=$2
    _rx=(); _tx=()
    local dir iface
    for dir in /sys/class/net/*; do
        [[ -d "$dir/statistics" ]] || continue
        iface="${dir##*/}"
        [[ "$iface" == "lo" ]] && continue
        _rx["$iface"]="$(<"$dir/statistics/rx_bytes")"
        _tx["$iface"]="$(<"$dir/statistics/tx_bytes")"
    done
}

tg_monitor_network() {
    _tg_monitor_parse_common "$@" || return $?
    [[ "$_MON_INTERVAL" == "0.5" ]] && _MON_INTERVAL="1"

    local -A rx1=() tx1=() rx2=() tx2=()
    _tg_monitor_net_read rx1 tx1
    sleep "$_MON_INTERVAL"
    _tg_monitor_net_read rx2 tx2

    local secs
    secs="$(awk -v s="$_MON_INTERVAL" 'BEGIN { print (s > 0 ? s : 1) }')"

    local iface state addr rx_rate tx_rate first="true"
    local -a ifaces=()
    mapfile -t ifaces < <(printf '%s\n' "${!rx2[@]}" | sort)

    if [[ "$_MON_JSON" != "true" ]]; then
        tg_cli_colors
        printf '%sNetwork%s (sampled over %ss)\n' "$C_BOLD" "$C_RST" "$_MON_INTERVAL"
        printf '  %-14s %-6s %-18s %12s %12s %10s %10s\n' "INTERFACE" "STATE" "IPV4" "DOWN" "UP" "RX TOTAL" "TX TOTAL"
    else
        printf '{"interfaces":['
    fi

    for iface in "${ifaces[@]}"; do
        [[ -z "$iface" ]] && continue
        state="$(cat "/sys/class/net/$iface/operstate" 2>/dev/null || printf 'unknown')"
        addr=""
        if command -v ip >/dev/null 2>&1; then
            addr="$(ip -4 -o addr show dev "$iface" 2>/dev/null | awk '{ print $4; exit }')"
        fi
        rx_rate="$(awk -v a="${rx1[$iface]:-0}" -v b="${rx2[$iface]:-0}" -v s="$secs" 'BEGIN { r = (b - a) / s; print (r < 0 ? 0 : int(r)) }')"
        tx_rate="$(awk -v a="${tx1[$iface]:-0}" -v b="${tx2[$iface]:-0}" -v s="$secs" 'BEGIN { r = (b - a) / s; print (r < 0 ? 0 : int(r)) }')"

        if [[ "$_MON_JSON" == "true" ]]; then
            [[ "$first" == "true" ]] || printf ','
            first="false"
            printf '{"name":"%s","state":"%s","ipv4":"%s","rx_bytes_per_sec":%s,"tx_bytes_per_sec":%s,"rx_total_bytes":%s,"tx_total_bytes":%s}' \
                "$(tg_json_escape "$iface")" "$state" "$addr" "$rx_rate" "$tx_rate" "${rx2[$iface]}" "${tx2[$iface]}"
        else
            printf '  %-14s %-6s %-18s %12s %12s %10s %10s\n' \
                "$(printf '%.14s' "$iface")" "$state" "${addr:--}" \
                "$(_tg_monitor_rate_human "$rx_rate")" "$(_tg_monitor_rate_human "$tx_rate")" \
                "$(tg_monitor_kb_human $(( ${rx2[$iface]} / 1024 )))" \
                "$(tg_monitor_kb_human $(( ${tx2[$iface]} / 1024 )))"
        fi
    done

    if [[ "$_MON_JSON" == "true" ]]; then
        printf ']}\n'
    elif (( ${#ifaces[@]} == 0 )); then
        printf '  No network interfaces found.\n'
    fi
}
