#!/usr/bin/env bash
# Read-only disk capacity and usage monitoring via df.

if [[ -n "${_TG_MONITOR_DISK_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_DISK_LOADED=1

readonly _TG_DF_EXCLUDES=(-x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs -x ramfs)

# Sets TG_MON_DISK_PCT, TG_MON_DISK_USED_KB, TG_MON_DISK_SIZE_KB for a mount (default /).
tg_monitor_disk_sample() {
    local mount="${1:-/}"
    TG_MON_DISK_PCT=0; TG_MON_DISK_USED_KB=0; TG_MON_DISK_SIZE_KB=0
    command -v df >/dev/null 2>&1 || return 0
    local _fs size used _avail pct _mnt
    read -r _fs size used _avail pct _mnt < <(df -Pk "$mount" 2>/dev/null | awk 'NR==2')
    pct="${pct%\%}"
    [[ "$pct" =~ ^[0-9]+$ ]] && TG_MON_DISK_PCT="$pct"
    [[ "$used" =~ ^[0-9]+$ ]] && TG_MON_DISK_USED_KB="$used"
    [[ "$size" =~ ^[0-9]+$ ]] && TG_MON_DISK_SIZE_KB="$size"
    return 0
}

tg_monitor_disk() {
    _tg_monitor_parse_common "$@" || return $?
    tg_require_cmd df || return $?

    local rows
    rows="$(df -Pk "${_TG_DF_EXCLUDES[@]}" 2>/dev/null | awk 'NR > 1 && $2 > 0 { print $1, $2, $3, $4, $5, $6 }' | sort -u -k6,6)"

    if [[ "$_MON_JSON" == "true" ]]; then
        local first="true" fs size used avail pct mnt
        printf '{"filesystems":['
        while read -r fs size used avail pct mnt; do
            [[ -z "$fs" ]] && continue
            [[ "$first" == "true" ]] || printf ','
            first="false"
            printf '{"filesystem":"%s","mount":"%s","size_kb":%s,"used_kb":%s,"available_kb":%s,"percent":%s}' \
                "$(tg_json_escape "$fs")" "$(tg_json_escape "$mnt")" "$size" "$used" "$avail" "${pct%\%}"
        done <<< "$rows"
        printf ']}\n'
        return 0
    fi

    tg_cli_colors
    printf '%sDisk%s\n' "$C_BOLD" "$C_RST"
    local fs size used avail pct mnt
    while read -r fs size used avail pct mnt; do
        [[ -z "$fs" ]] && continue
        printf '  %-12s : %3s%%  %s  %s / %s (%s free)\n' \
            "$(printf '%.12s' "$mnt")" "${pct%\%}" "$(tg_bar "${pct%\%}" 24)" \
            "$(tg_monitor_kb_human "$used")" "$(tg_monitor_kb_human "$size")" \
            "$(tg_monitor_kb_human "$avail")"
    done <<< "$rows"
}
