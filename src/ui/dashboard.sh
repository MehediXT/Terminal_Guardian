#!/usr/bin/env bash
# Full-screen interactive TUI dashboard and workspace for Terminal Guardian.

if [[ -n "${_TG_UI_DASHBOARD_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_UI_DASHBOARD_LOADED=1

# ---------------------------------------------------------------------------
# Color, layout, and string utilities
# ---------------------------------------------------------------------------

# 256-color index (0-255) from $1, or the default $2 when unset/invalid.
_tg_ui_color_index() {
    local value="${1:-}"
    if [[ "$value" =~ ^[0-9]{1,3}$ ]] && (( value <= 255 )); then
        printf '%s' "$value"
    else
        printf '%s' "$2"
    fi
}

# Themes: default, nord, gruvbox, mono (TG_UI_THEME). Each sets 256-color
# indices for the semantic slots below; mono uses only bold/reverse video.
_TG_UI_THEMES=(default nord gruvbox mono)

_tg_ui_init_colors() {
    local use_color="false"
    if [[ "${TG_UI_COLOR:-auto}" == "always" ]] || [[ "${TG_UI_COLOR:-auto}" != "never" && -t 1 && -z "${NO_COLOR:-}" ]]; then
        use_color="true"
    fi

    _UI_RST="" _UI_BOLD="" _UI_ITALIC="" _UI_DIM="" _UI_STRIKE="" _UI_GREEN="" _UI_GREEN_SOFT=""
    _UI_CYAN="" _UI_YELLOW="" _UI_RED="" _UI_BLUE="" _UI_WHITE="" _UI_BORDER=""
    _UI_ACTIVE_BG="" _UI_SEL_BG="" _UI_ACCENT="" _UI_ACCENT_BG="" _UI_KEY="" _UI_TITLE=""
    [[ "$use_color" == "true" ]] || return 0

    _UI_RST=$'\033[0m'
    _UI_BOLD=$'\033[1m'
    _UI_ITALIC=$'\033[3m'
    _UI_STRIKE=$'\033[9m'

    local theme="${TG_UI_THEME:-default}"
    if [[ "$theme" == "mono" ]]; then
        _UI_DIM=$'\033[2m'
        _UI_GREEN=$'\033[1m'; _UI_GREEN_SOFT=""; _UI_CYAN=$'\033[1m'; _UI_YELLOW=$'\033[1m'
        _UI_RED=$'\033[1;4m'; _UI_BLUE=""; _UI_WHITE=$'\033[1m'; _UI_BORDER=""
        _UI_ACCENT=$'\033[1m'; _UI_ACCENT_BG=$'\033[7;1m'; _UI_ACTIVE_BG=$'\033[7;1m'
        _UI_SEL_BG=$'\033[7m'; _UI_KEY=$'\033[1m'; _UI_TITLE=$'\033[1m'
        return 0
    fi

    # accent ok info warn err blue text muted border sel_bg on_accent
    local -a pal
    case "$theme" in
        nord)    pal=(110 108 109 222 174 111 255 253 60 237 236) ;;
        gruvbox) pal=(214 142 108 214 167 109 223 246 239 237 235) ;;
        *)       pal=(147 114 80 222 210 111 255 251 60 237 235) ;;
    esac
    local muted border
    muted="$(_tg_ui_color_index "${TG_UI_MUTED_COLOR:-}" "${pal[7]}")"
    border="$(_tg_ui_color_index "${TG_UI_BORDER_COLOR:-}" "${pal[8]}")"

    _UI_ACCENT=$'\033[1;38;5;'"${pal[0]}m"
    _UI_TITLE=$'\033[1;38;5;'"${pal[0]}m"
    _UI_GREEN=$'\033[1;38;5;'"${pal[1]}m"
    _UI_GREEN_SOFT=$'\033[0;38;5;'"${pal[1]}m"
    _UI_CYAN=$'\033[1;38;5;'"${pal[2]}m"
    _UI_YELLOW=$'\033[1;38;5;'"${pal[3]}m"
    _UI_RED=$'\033[1;38;5;'"${pal[4]}m"
    _UI_BLUE=$'\033[1;38;5;'"${pal[5]}m"
    _UI_WHITE=$'\033[1;38;5;'"${pal[6]}m"
    # Secondary text uses an explicit light grey instead of SGR 2 (faint),
    # which vanishes on dark or transparent terminal backgrounds.
    _UI_DIM=$'\033[0;38;5;'"${muted}m"
    _UI_BORDER=$'\033[0;38;5;'"${border}m"
    _UI_SEL_BG=$'\033[48;5;'"${pal[9]}m"
    _UI_ACCENT_BG=$'\033[1;38;5;'"${pal[10]}"';48;5;'"${pal[0]}m"
    _UI_ACTIVE_BG="$_UI_ACCENT_BG"
    _UI_KEY=$'\033[1;38;5;'"${pal[0]}m"
}

# Keep the calendar module's colors in step with the dashboard theme.
_tg_ui_sync_cal_colors() {
    declare -F _tg_cal_colors >/dev/null 2>&1 || return 0
    if [[ -z "$_UI_RST" ]]; then
        _tg_cal_colors off
        return 0
    fi
    _CAL_RST="$_UI_RST"; _CAL_BOLD="$_UI_BOLD"; _CAL_DIM="$_UI_DIM"
    _CAL_SEL="$_UI_ACCENT_BG"; _CAL_TODAY=$'\033[1;4m'"${_UI_GREEN}"
    _CAL_RED="$_UI_RED"; _CAL_YEL="$_UI_YELLOW"; _CAL_GRN="$_UI_GREEN_SOFT"; _CAL_HEAD="$_UI_TITLE"
}

# Switch theme for this session and save it: _tg_ui_set_theme <name>
_tg_ui_set_theme() {
    local name="$1" t ok="false"
    for t in "${_TG_UI_THEMES[@]}"; do [[ "$t" == "$name" ]] && ok="true"; done
    if [[ "$ok" != "true" ]]; then
        _UI_STATUS_MSG="Unknown theme '${name}'. Themes: ${_TG_UI_THEMES[*]}"
        return 1
    fi
    TG_UI_THEME="$name"
    _tg_ui_init_colors
    _tg_ui_sync_cal_colors
    if declare -F tg_config_set_value >/dev/null 2>&1 && tg_config_set_value TG_UI_THEME "$name" 2>/dev/null; then
        _UI_STATUS_MSG="Theme: ${name} (saved)"
    else
        _UI_STATUS_MSG="Theme: ${name}"
    fi
}

_tg_ui_strip_ansi() {
    local s="$1"
    while [[ "$s" =~ $'\033'\[[0-9\;]*m ]]; do
        s="${s//"${BASH_REMATCH[0]}"/}"
    done
    printf '%s' "$s"
}

_tg_ui_truncate() {
    local text="$1"
    local max_len="$2"
    if (( max_len <= 0 )); then
        printf ''
    elif (( ${#text} <= max_len )); then
        printf '%s' "$text"
    elif (( max_len == 1 )); then
        printf '…'
    else
        printf '%s…' "${text:0:$((max_len - 1))}"
    fi
}

# ---------------------------------------------------------------------------
# Display width. ${#text} counts characters, but a terminal draws emoji and
# CJK characters two columns wide and combining marks (Bangla/Devanagari vowel
# signs, accents, emoji modifiers) zero columns wide, so lines holding them
# pushed the right border out of line. These helpers measure columns.
# ---------------------------------------------------------------------------

# Columns of one code point: _tg_ui_cpwidth <code point>  (returns via $_UI_CPW)
_tg_ui_cpwidth() {
    local cp=$1
    if (( cp < 0x300 )); then
        _UI_CPW=1
    elif (( (cp >= 0x300 && cp <= 0x36F) || (cp >= 0x483 && cp <= 0x489)
        || (cp >= 0x591 && cp <= 0x5BD) || (cp >= 0x610 && cp <= 0x61A) || (cp >= 0x64B && cp <= 0x65F)
        || (cp >= 0x900 && cp <= 0x902) || cp == 0x93A || cp == 0x93C || (cp >= 0x941 && cp <= 0x948)
        || cp == 0x94D || (cp >= 0x951 && cp <= 0x957) || (cp >= 0x962 && cp <= 0x963)
        || cp == 0x981 || cp == 0x9BC || (cp >= 0x9C1 && cp <= 0x9C4) || cp == 0x9CD
        || (cp >= 0x9E2 && cp <= 0x9E3) || cp == 0x9FE
        || (cp >= 0x200B && cp <= 0x200F) || (cp >= 0x202A && cp <= 0x202E) || (cp >= 0x2060 && cp <= 0x2064)
        || (cp >= 0x20D0 && cp <= 0x20FF) || (cp >= 0xFE00 && cp <= 0xFE0F) || (cp >= 0xFE20 && cp <= 0xFE2F)
        || cp == 0xFEFF || (cp >= 0x1F3FB && cp <= 0x1F3FF) || (cp >= 0xE0000 && cp <= 0xE01EF) )); then
        _UI_CPW=0
    elif (( (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0x303E) || (cp >= 0x3041 && cp <= 0x33FF)
        || (cp >= 0x3400 && cp <= 0x4DBF) || (cp >= 0x4E00 && cp <= 0x9FFF) || (cp >= 0xA000 && cp <= 0xA4CF)
        || (cp >= 0xAC00 && cp <= 0xD7A3) || (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFE30 && cp <= 0xFE4F)
        || (cp >= 0xFF00 && cp <= 0xFF60) || (cp >= 0xFFE0 && cp <= 0xFFE6)
        || cp == 0x231A || cp == 0x231B || (cp >= 0x23E9 && cp <= 0x23EC) || cp == 0x23F0 || cp == 0x23F3
        || (cp >= 0x25FD && cp <= 0x25FE) || (cp >= 0x2614 && cp <= 0x2615) || (cp >= 0x2648 && cp <= 0x2653)
        || cp == 0x267F || cp == 0x2693 || cp == 0x26A1 || (cp >= 0x26AA && cp <= 0x26AB)
        || (cp >= 0x26BD && cp <= 0x26BE) || (cp >= 0x26C4 && cp <= 0x26C5) || cp == 0x26CE || cp == 0x26D4
        || cp == 0x26EA || (cp >= 0x26F2 && cp <= 0x26F3) || cp == 0x26F5 || cp == 0x26FA || cp == 0x26FD
        || cp == 0x2705 || (cp >= 0x270A && cp <= 0x270B) || cp == 0x2728 || cp == 0x274C || cp == 0x274E
        || (cp >= 0x2753 && cp <= 0x2755) || cp == 0x2757 || (cp >= 0x2795 && cp <= 0x2797) || cp == 0x27B0
        || cp == 0x27BF || (cp >= 0x2B1B && cp <= 0x2B1C) || cp == 0x2B50 || cp == 0x2B55
        || cp == 0x1F004 || cp == 0x1F0CF || cp == 0x1F18E || (cp >= 0x1F191 && cp <= 0x1F19A)
        || (cp >= 0x1F200 && cp <= 0x1F2FF) || (cp >= 0x1F300 && cp <= 0x1F64F) || (cp >= 0x1F680 && cp <= 0x1F6FF)
        || (cp >= 0x1F7E0 && cp <= 0x1F7EB) || (cp >= 0x1F900 && cp <= 0x1F9FF) || (cp >= 0x1FA70 && cp <= 0x1FAFF)
        || (cp >= 0x20000 && cp <= 0x3FFFD) )); then
        _UI_CPW=2
    else
        _UI_CPW=1
    fi
}

# Columns of plain text (no color codes): _tg_ui_widthv <var> <text>
# Results are cached, so unchanged lines cost one lookup per frame.
declare -gA _UI_WIDTH_CACHE=()
_UI_WIDTH_CACHE_N=0
_tg_ui_widthv() {
    local -n _wv_out=$1
    local _wv_s="$2"
    if [[ -z "$_wv_s" ]]; then
        _wv_out=0
        return 0
    fi
    # Plain ASCII: one column per character.
    if [[ "$_wv_s" != *[![:ascii:]]* ]]; then
        _wv_out=${#_wv_s}
        return 0
    fi
    if [[ -n "${_UI_WIDTH_CACHE[$_wv_s]+x}" ]]; then
        _wv_out=${_UI_WIDTH_CACHE[$_wv_s]}
        return 0
    fi
    local _wv_i _wv_n=${#_wv_s} _wv_w=0 _wv_cp _wv_prev=0
    for (( _wv_i = 0; _wv_i < _wv_n; _wv_i++ )); do
        printf -v _wv_cp '%d' "'${_wv_s:_wv_i:1}"
        # Emoji presentation selector: a narrow symbol followed by U+FE0F
        # (e.g. ❤️) is drawn two columns wide.
        if (( _wv_cp == 0xFE0F )); then
            (( _wv_prev == 1 )) && _wv_w=$(( _wv_w + 1 ))
            _wv_prev=0
            continue
        fi
        _tg_ui_cpwidth "$_wv_cp"
        _wv_w=$(( _wv_w + _UI_CPW ))
        if (( _wv_cp >= 0x2000 && _UI_CPW == 1 )); then
            _wv_prev=1
        else
            _wv_prev=0
        fi
    done
    if (( _UI_WIDTH_CACHE_N > 4000 )); then
        _UI_WIDTH_CACHE=()
        _UI_WIDTH_CACHE_N=0
    fi
    _UI_WIDTH_CACHE[$_wv_s]=$_wv_w
    _UI_WIDTH_CACHE_N=$(( _UI_WIDTH_CACHE_N + 1 ))
    _wv_out=$_wv_w
}

_tg_ui_pad_visible() {
    local text="$1"
    local width="$2"
    local plain pad_len

    local plain_w
    plain="$(_tg_ui_strip_ansi "$text")"
    _tg_ui_widthv plain_w "$plain"
    pad_len=$(( width - plain_w ))
    (( pad_len < 0 )) && pad_len=0
    printf '%s%*s' "$text" "$pad_len" ""
}

_tg_ui_repeat_char() {
    local ch="$1"
    local count="$2"
    (( count <= 0 )) && return 0
    local out
    _tg_ui_rulev out "$ch" "$count"
    printf '%s' "$out"
}

# In-process variants of the helpers above: they assign to the variable named
# by $1 instead of printing, so hot render paths avoid one $(...) subshell
# (fork) per call. The full frame used to fork hundreds of times, which made
# held-down keys queue up and the selection "jump" after release.
_tg_ui_padv() {
    local -n _pv_out=$1
    local _pv_text="$2" _pv_width="$3" _pv_plain="$2" _pv_len _pv_w
    while [[ "$_pv_plain" =~ $'\033'\[[0-9\;]*m ]]; do
        _pv_plain="${_pv_plain//"${BASH_REMATCH[0]}"/}"
    done
    _tg_ui_widthv _pv_w "$_pv_plain"
    _pv_len=$(( _pv_width - _pv_w ))
    if (( _pv_len < 0 )); then
        # Too wide: never let a line push the border out. Drop its colors
        # and cut it to the column width.
        _tg_ui_truncv _pv_out "$_pv_plain" "$_pv_width"
        return 0
    fi
    printf -v _pv_out '%s%*s' "$_pv_text" "$_pv_len" ""
}

# Cut plain text to at most <max> columns, ending in "…" when cut.
_tg_ui_truncv() {
    local -n _tv_out=$1
    local _tv_text="$2" _tv_max="$3" _tv_w
    if (( _tv_max <= 0 )); then
        _tv_out=""
        return 0
    fi
    _tg_ui_widthv _tv_w "$_tv_text"
    if (( _tv_w <= _tv_max )); then
        _tv_out="$_tv_text"
    elif (( _tv_max == 1 )); then
        _tv_out="…"
    elif (( _tv_w == ${#_tv_text} )); then
        _tv_out="${_tv_text:0:$((_tv_max - 1))}…"
    else
        local _tv_i _tv_cp _tv_used=0 _tv_n=${#_tv_text}
        for (( _tv_i = 0; _tv_i < _tv_n; _tv_i++ )); do
            printf -v _tv_cp '%d' "'${_tv_text:_tv_i:1}"
            _tg_ui_cpwidth "$_tv_cp"
            (( _tv_used + _UI_CPW > _tv_max - 1 )) && break
            _tv_used=$(( _tv_used + _UI_CPW ))
        done
        # Keep combining marks that belong to the last kept character.
        while (( _tv_i < _tv_n )); do
            printf -v _tv_cp '%d' "'${_tv_text:_tv_i:1}"
            _tg_ui_cpwidth "$_tv_cp"
            (( _UI_CPW == 0 )) || break
            _tv_i=$(( _tv_i + 1 ))
        done
        _tv_out="${_tv_text:0:_tv_i}…"
        # A wide character may leave one column free: pad so the width is exact.
        _tg_ui_widthv _tv_w "$_tv_out"
        (( _tv_w < _tv_max )) && _tv_out+=" "
    fi
    return 0
}

# Cached horizontal rules: _tg_ui_rulev <var> <char> <count>
declare -gA _UI_RULE_CACHE=()
_tg_ui_rulev() {
    local -n _rv_out=$1
    local _rv_key="$2:$3"
    if [[ -z "${_UI_RULE_CACHE[$_rv_key]+x}" ]]; then
        local _rv_s="" _rv_i
        for (( _rv_i = 0; _rv_i < $3; _rv_i++ )); do _rv_s+="$2"; done
        _UI_RULE_CACHE[$_rv_key]="$_rv_s"
    fi
    _rv_out="${_UI_RULE_CACHE[$_rv_key]}"
}

# Usage bar: red at or above <threshold> (default 85), yellow within 25 points
# of it, green below. Pass the matching alert threshold (TG_CPU_THRESHOLD...)
# so the colors agree with when `tg alerts` would fire.
#   _tg_ui_barv <var> <pct> [width] [threshold]
_tg_ui_barv() {
    local -n _bar_out=$1
    local pct="${2:-0}" bar_width="${3:-12}" threshold="${4:-85}"
    [[ "$pct" =~ ^-?[0-9]+$ ]] || pct=0
    [[ "$threshold" =~ ^[0-9]+$ ]] || threshold=85
    (( pct < 0 )) && pct=0
    (( pct > 100 )) && pct=100
    local filled=$(( (pct * bar_width + 50) / 100 ))
    (( filled > bar_width )) && filled="$bar_width"
    local empty=$(( bar_width - filled ))
    local bar_color="$_UI_GREEN_SOFT"
    if (( pct >= threshold )); then
        bar_color="$_UI_RED"
    elif (( pct >= threshold - 25 )); then
        bar_color="$_UI_YELLOW"
    fi
    local fill_str="" empty_str=""
    (( filled > 0 )) && _tg_ui_rulev fill_str "█" "$filled"
    (( empty > 0 )) && _tg_ui_rulev empty_str "░" "$empty"
    _bar_out="${bar_color}${fill_str}${_UI_BORDER}${empty_str}${_UI_RST}"
}

# Sparkline of 0-100 values, one block character per value: ▁ (0) .. █ (100).
#   _tg_ui_sparkv <var> <value>...
_UI_SPARK_CHARS=(▁ ▂ ▃ ▄ ▅ ▆ ▇ █)
_tg_ui_sparkv() {
    local -n _sp_out=$1
    shift
    local v level
    _sp_out=""
    for v in "$@"; do
        [[ "$v" =~ ^[0-9]+$ ]] || v=0
        (( v > 100 )) && v=100
        level=$(( v * 7 / 100 ))
        _sp_out+="${_UI_SPARK_CHARS[level]}"
    done
}

_tg_ui_bar() {
    local b
    _tg_ui_barv b "$1" "${2:-12}" "${3:-85}"
    printf '%s' "$b"
}

# A horizontal border segment of exactly <width> columns, optionally carrying
# a title: "─╴Title  extra╶──────". Title may contain colors.
#   _tg_ui_titled_segv <var> <width> [title]
_tg_ui_titled_segv() {
    local -n _ts_out=$1
    local width="$2" title="${3:-}"
    local rule
    if [[ -z "$title" ]] || (( width < 8 )); then
        _tg_ui_rulev rule "─" "$width"
        _ts_out="${_UI_BORDER}${rule}${_UI_RST}"
        return 0
    fi
    local plain="$title"
    while [[ "$plain" =~ $'\033'\[[0-9\;]*m ]]; do
        plain="${plain//"${BASH_REMATCH[0]}"/}"
    done
    local max_t=$(( width - 5 )) plain_w
    _tg_ui_widthv plain_w "$plain"
    if (( plain_w > max_t )); then
        _tg_ui_truncv plain "$plain" "$max_t"
        title="${_UI_TITLE}${plain}"
        _tg_ui_widthv plain_w "$plain"
    fi
    local rest=$(( width - plain_w - 3 ))
    (( rest < 0 )) && rest=0
    _tg_ui_rulev rule "─" "$rest"
    _ts_out="${_UI_BORDER}─╴${_UI_RST}${_UI_TITLE}${title}${_UI_RST}${_UI_BORDER}╶${rule}${_UI_RST}"
}

# Render "key label|key label|..." as colored key hints that fit <width>.
#   _tg_ui_hintv <var> <hints> <width>
_tg_ui_hintv() {
    local -n _hv_out=$1
    local hints="$2" width="$3"
    local IFS='|' item key label piece plain_len=0 sep=""
    _hv_out=""
    for item in $hints; do
        key="${item%% *}"
        label=""
        [[ "$item" == *" "* ]] && label="${item#* }"
        local add_len=$(( ${#sep} + ${#key} + (${#label} > 0 ? ${#label} + 1 : 0) ))
        (( plain_len + add_len > width )) && break
        piece="${sep}${_UI_KEY}${key}${_UI_RST}"
        [[ -n "$label" ]] && piece+=" ${_UI_DIM}${label}${_UI_RST}"
        _hv_out+="$piece"
        plain_len=$(( plain_len + add_len ))
        sep="  "
    done
}

_tg_ui_format_rate_bps() {
    local bps="$1"
    if (( bps >= 1048576 )); then
        awk -v b="$bps" 'BEGIN { printf "%.1f MB/s", b / 1048576 }'
    elif (( bps >= 1024 )); then
        awk -v b="$bps" 'BEGIN { printf "%.1f KB/s", b / 1024 }'
    else
        printf '%s B/s' "$bps"
    fi
}

_tg_ui_get_terminal_size() {
    local -n out_rows=$1
    local -n out_cols=$2

    out_rows=28
    out_cols=112

    if [[ "${TG_UI_ROWS:-}" =~ ^[0-9]+$ && "${TG_UI_COLS:-}" =~ ^[0-9]+$ ]]; then
        out_rows="$TG_UI_ROWS"
        out_cols="$TG_UI_COLS"
    elif [[ -t 1 ]]; then
        local stty_out s_rows s_cols
        if stty_out="$(stty size 2>/dev/null)" && [[ "$stty_out" =~ ^([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
            s_rows="${BASH_REMATCH[1]}"
            s_cols="${BASH_REMATCH[2]}"
            (( s_rows > 0 )) && out_rows="$s_rows"
            (( s_cols > 0 )) && out_cols="$s_cols"
        elif command -v tput >/dev/null 2>&1; then
            local t_rows t_cols
            t_rows="$(tput lines 2>/dev/null || printf '28')"
            t_cols="$(tput cols 2>/dev/null || printf '112')"
            [[ "$t_rows" =~ ^[0-9]+$ ]] && out_rows="$t_rows"
            [[ "$t_cols" =~ ^[0-9]+$ ]] && out_cols="$t_cols"
        fi
    else
        [[ "${TG_UI_COLS:-}" =~ ^[0-9]+$ ]] && out_cols="$TG_UI_COLS"
        [[ "${TG_UI_ROWS:-}" =~ ^[0-9]+$ ]] && out_rows="$TG_UI_ROWS"
    fi

    # Remember the real size; the layout itself never goes below the minimum.
    _UI_TERM_ROWS="$out_rows"
    _UI_TERM_COLS="$out_cols"
    (( out_cols < _UI_MIN_COLS )) && out_cols=$_UI_MIN_COLS
    (( out_rows < _UI_MIN_ROWS )) && out_rows=$_UI_MIN_ROWS
    return 0
}

# Smallest terminal the dashboard layout fits in.
_UI_MIN_COLS=80
_UI_MIN_ROWS=22
_UI_TERM_ROWS=0
_UI_TERM_COLS=0

# Drawn instead of the dashboard when the terminal is smaller than the
# minimum: an 80x22 frame in a smaller window wraps into an unreadable mess.
#   _tg_ui_render_too_small <rows> <cols>
_tg_ui_render_too_small() {
    local rows="$1" cols="$2"
    local -a notice=(
        "${_UI_YELLOW}Terminal too small${_UI_RST}"
        "need ${_UI_MIN_COLS}x${_UI_MIN_ROWS}, now ${cols}x${rows}"
        "${_UI_DIM}Enlarge the window, or press Q to quit${_UI_RST}"
    )
    local top=$(( (rows - ${#notice[@]}) / 2 )) i line plain pad spaces
    (( top < 0 )) && top=0
    _UI_FRAME="${_UI_FRAME_PREFIX:-}"
    for (( i = 0; i < top; i++ )); do _UI_FRAME+=$'\033[K\n'; done
    for (( i = 0; i < ${#notice[@]} && top + i < rows; i++ )); do
        line="${notice[i]}"
        plain="$line"
        while [[ "$plain" =~ $'\033'\[[0-9\;]*m ]]; do
            plain="${plain//"${BASH_REMATCH[0]}"/}"
        done
        if (( ${#plain} > cols )); then
            _tg_ui_truncv line "$plain" "$cols"
            plain="$line"
        fi
        pad=$(( (cols - ${#plain}) / 2 ))
        printf -v spaces '%*s' "$pad" ''
        _UI_FRAME+="${spaces}${line}"$'\033[K'
        # No newline after the last row, or the terminal would scroll.
        (( i < ${#notice[@]} - 1 && top + i + 1 < rows )) && _UI_FRAME+=$'\n'
    done
    printf '%s%s' "$_UI_FRAME" "${_UI_FRAME_SUFFIX:-}"
    _UI_FRAME=""
}

# ---------------------------------------------------------------------------
# Live Linux system metrics (non-blocking deltas)
# ---------------------------------------------------------------------------

_PREV_CPU_TOTAL=0
_PREV_CPU_IDLE=0
# Recent CPU% samples, oldest first, drawn as a sparkline next to the CPU bar.
_UI_CPU_HIST=()
_UI_CPU_HIST_LEN=10
_PREV_NET_RX=0
_PREV_NET_TX=0
_PREV_NET_TS=0

_tg_ui_collect_system_metrics() {
    _SYS_CPU_PCT="0"
    _SYS_MEM_PCT="0"
    _SYS_MEM_LABEL="0G / 0G"
    _SYS_DISK_PCT="0"
    _SYS_DISK_LABEL=""
    _SYS_LOAD="0.00, 0.00, 0.00"
    _SYS_UPTIME="0m"
    _SYS_NET_LABEL="↑ 0 B/s  ↓ 0 B/s"

    local now_epoch
    printf -v now_epoch '%(%s)T' -1

    # CPU usage from /proc/stat using delta since previous sample
    if [[ -r /proc/stat ]]; then
        local _c u n s i w q sq st cpu_sampled="true"
        read -r _c u n s i w q sq st _ < /proc/stat
        local idle=$(( i + w ))
        local total=$(( u + n + s + idle + q + sq + st ))

        if (( _PREV_CPU_TOTAL == 0 )); then
            if [[ -t 1 ]]; then
                sleep 0.05
                read -r _c u n s i w q sq st _ < /proc/stat
                local idle2=$(( i + w ))
                local total2=$(( u + n + s + idle2 + q + sq + st ))
                local dtotal=$(( total2 - total ))
                local didle=$(( idle2 - idle ))
                (( dtotal > 0 )) && _SYS_CPU_PCT=$(( (100 * (dtotal - didle)) / dtotal ))
                _PREV_CPU_TOTAL="$total2"
                _PREV_CPU_IDLE="$idle2"
            else
                (( total > 0 )) && _SYS_CPU_PCT=$(( (100 * (total - idle)) / total ))
                _PREV_CPU_TOTAL="$total"
                _PREV_CPU_IDLE="$idle"
            fi
        else
            local dtotal=$(( total - _PREV_CPU_TOTAL ))
            local didle=$(( idle - _PREV_CPU_IDLE ))
            if (( dtotal > 0 )); then
                _SYS_CPU_PCT=$(( (100 * (dtotal - didle)) / dtotal ))
                _PREV_CPU_TOTAL="$total"
                _PREV_CPU_IDLE="$idle"
            else
                # No time passed since the last sample: keep the last reading
                # instead of reporting (and graphing) a fake 0%.
                (( ${#_UI_CPU_HIST[@]} )) && _SYS_CPU_PCT="${_UI_CPU_HIST[-1]}"
                cpu_sampled="false"
            fi
        fi
        if [[ "$cpu_sampled" == "true" ]]; then
            _UI_CPU_HIST+=("$_SYS_CPU_PCT")
            (( ${#_UI_CPU_HIST[@]} > _UI_CPU_HIST_LEN )) && _UI_CPU_HIST=("${_UI_CPU_HIST[@]:1}")
        fi
    fi

    # Memory usage from /proc/meminfo
    if [[ -r /proc/meminfo ]]; then
        local mem_total_kb=0 mem_avail_kb=0 key val _unit
        while read -r key val _unit; do
            case "$key" in
                MemTotal:)     mem_total_kb="$val" ;;
                MemAvailable:) mem_avail_kb="$val" ;;
            esac
        done < /proc/meminfo
        if (( mem_total_kb > 0 )); then
            local mem_used_kb=$(( mem_total_kb - mem_avail_kb ))
            _SYS_MEM_PCT=$(( (100 * mem_used_kb) / mem_total_kb ))
            _SYS_MEM_LABEL="$(awk -v u="$mem_used_kb" -v t="$mem_total_kb" \
                'BEGIN { printf "%.1fG / %.1fG", u / 1048576, t / 1048576 }')"
        fi
    fi

    # Disk usage for /: percent plus "used/total" in GB
    if command -v df >/dev/null 2>&1; then
        local pct_raw disk_used disk_total
        read -r pct_raw disk_used disk_total < <(df -P / 2>/dev/null | awk 'NR==2 {
            gsub(/%/, "", $5); printf "%s %.0f %.0f\n", $5, $3 / 1048576, $2 / 1048576 }')
        if [[ "$pct_raw" =~ ^[0-9]+$ ]]; then
            _SYS_DISK_PCT="$pct_raw"
            _SYS_DISK_LABEL="${disk_used}/${disk_total}G"
        fi
    fi

    # Load average
    if [[ -r /proc/loadavg ]]; then
        local l1 l2 l3
        read -r l1 l2 l3 _ < /proc/loadavg
        _SYS_LOAD="${l1}, ${l2}, ${l3}"
    fi

    # Uptime
    if [[ -r /proc/uptime ]]; then
        local up_raw up_sec days hours mins
        read -r up_raw _ < /proc/uptime
        up_sec="${up_raw%%.*}"
        days=$(( up_sec / 86400 ))
        hours=$(( (up_sec % 86400) / 3600 ))
        mins=$(( (up_sec % 3600) / 60 ))
        if (( days > 0 )); then
            _SYS_UPTIME="${days}d ${hours}h ${mins}m"
        else
            _SYS_UPTIME="${hours}h ${mins}m"
        fi
    fi

    # Live network rate (bytes/sec since last sample)
    if [[ -r /proc/net/dev ]]; then
        local rx_sum=0 tx_sum=0 line iface rest rx_b tx_b
        while IFS= read -r line; do
            [[ "$line" == *:* ]] || continue
            iface="${line%%:*}"
            iface="${iface//[[:space:]]/}"
            [[ "$iface" == "lo" ]] && continue
            rest="${line#*:}"
            read -r rx_b _ _ _ _ _ _ _ tx_b _ <<< "$rest"
            [[ "$rx_b" =~ ^[0-9]+$ ]] && rx_sum=$(( rx_sum + rx_b ))
            [[ "$tx_b" =~ ^[0-9]+$ ]] && tx_sum=$(( tx_sum + tx_b ))
        done < /proc/net/dev

        if (( _PREV_NET_TS > 0 && now_epoch > _PREV_NET_TS )); then
            local dt=$(( now_epoch - _PREV_NET_TS ))
            local rx_rate=$(( (rx_sum - _PREV_NET_RX) / dt ))
            local tx_rate=$(( (tx_sum - _PREV_NET_TX) / dt ))
            (( rx_rate < 0 )) && rx_rate=0
            (( tx_rate < 0 )) && tx_rate=0
            _SYS_NET_LABEL="↑ $(_tg_ui_format_rate_bps "$tx_rate")  ↓ $(_tg_ui_format_rate_bps "$rx_rate")"
        fi
        _PREV_NET_RX="$rx_sum"
        _PREV_NET_TX="$tx_sum"
        _PREV_NET_TS="$now_epoch"
    fi
}

# ---------------------------------------------------------------------------
# PostgreSQL data & task/focus mutations
# ---------------------------------------------------------------------------

_tg_ui_quiet_psql() {
    command -v psql >/dev/null 2>&1 || return 1
    _tg_db_refresh_env
    PGCONNECT_TIMEOUT=2 _tg_db_pg_exec -v ON_ERROR_STOP=1 -X -q "$@" 2>/dev/null
}

_tg_ui_quiet_sqlite() {
    command -v sqlite3 >/dev/null 2>&1 || return 1
    tg_sqlite_init >/dev/null 2>&1 || return 1
    local db_path
    db_path="$(tg_sqlite_path)"
    local sql="$1"
    shift
    _tg_sqlite_exec "$db_path" "$@" <<< $'PRAGMA foreign_keys = ON;\n'"$sql" 2>/dev/null
}

# Small TTL cache so slow lookups (Ollama, reports, ps) are not re-run on every
# 1-second frame. Result is left in _UI_CACHE_OUT.
declare -gA _UI_CACHE=() _UI_CACHE_TS=()
_tg_ui_cached() {
    local key="$1" ttl="$2"
    shift 2
    local now
    printf -v now '%(%s)T' -1
    if [[ -z "${_UI_CACHE_TS[$key]:-}" ]] || (( now - _UI_CACHE_TS[$key] >= ttl )); then
        _UI_CACHE[$key]="$("$@" 2>/dev/null || true)"
        _UI_CACHE_TS[$key]="$now"
    fi
    _UI_CACHE_OUT="${_UI_CACHE[$key]}"
}

_tg_ui_cache_clear() {
    _UI_CACHE=()
    _UI_CACHE_TS=()
}

_tg_ui_collect_db_data() {
    local task_limit="${1:-8}"
    local show_all_tasks="${2:-false}"
    local search_query="${3:-}"

    _DB_ONLINE="false"
    _DB_ACTIVE_BACKEND="none"
    _UI_TASK_ROWS=()
    _UI_TASKS_DONE=0
    _UI_TASKS_TOTAL=0
    _UI_TOP_TASK_ID=""
    _UI_TOP_TASK_TITLE="No active tasks"
    _UI_ACTIVITY_ROWS=()

    local backend=""
    if declare -F tg_db_resolve_backend >/dev/null 2>&1 && tg_db_resolve_backend >/dev/null 2>&1; then
        backend="$_TG_RESOLVED_BACKEND"
    fi
    if [[ -z "$backend" ]]; then
        return 0
    fi
    _DB_ACTIVE_BACKEND="$backend"

    if [[ "$backend" == "sqlite" ]]; then
        local q_search=""
        [[ -n "$search_query" ]] && q_search="$(tg_sqlite_quote "$search_query")"
        local show_filter="t.status IN ('pending', 'in_progress') OR (t.status = 'completed' AND date(t.completed_at, 'localtime') = date('now', 'localtime'))"
        [[ "$show_all_tasks" == "true" ]] && show_filter="1=1"
        local search_filter="1=1"
        [[ -n "$search_query" ]] && search_filter="(LOWER(t.title) LIKE '%' || LOWER(${q_search}) || '%' OR LOWER(COALESCE(t.description, '')) LIKE '%' || LOWER(${q_search}) || '%')"

        local combined
        if ! combined="$(
            _tg_ui_quiet_sqlite "
                SELECT 'COUNTS',
                    COALESCE(SUM(CASE WHEN status = 'completed' AND date(completed_at, 'localtime') = date('now', 'localtime') THEN 1 ELSE 0 END), 0),
                    COALESCE(SUM(CASE WHEN status IN ('pending', 'in_progress') OR (status = 'completed' AND date(completed_at, 'localtime') = date('now', 'localtime')) THEN 1 ELSE 0 END), 0),
                    '', '', '', ''
                FROM tasks;

                SELECT 'TOP', CAST(id AS TEXT), title, '', '', '', ''
                FROM tasks
                WHERE status IN ('pending', 'in_progress')
                ORDER BY
                    CASE priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
                    CASE WHEN deadline IS NULL THEN 1 ELSE 0 END ASC,
                    datetime(deadline) ASC,
                    id ASC
                LIMIT 1;

                SELECT 'TASK', CAST(t.id AS TEXT), t.title, t.priority, t.status,
                    CASE
                        WHEN t.deadline IS NULL THEN '-'
                        WHEN datetime(t.deadline) < datetime('now') AND t.status IN ('pending', 'in_progress') THEN 'Overdue'
                        WHEN date(t.deadline, 'localtime') = date('now', 'localtime') THEN 'Today'
                        WHEN date(t.deadline, 'localtime') = date('now', 'localtime', '+1 day') THEN 'Tmrw'
                        ELSE strftime('%m-%d', t.deadline, 'localtime')
                    END,
                    COALESCE(c.name, '-')
                FROM tasks t
                LEFT JOIN categories c ON c.id = t.category_id
                WHERE (${show_filter}) AND (${search_filter})
                ORDER BY
                    CASE WHEN t.status = 'completed' THEN 1 WHEN t.status = 'cancelled' THEN 2 ELSE 0 END ASC,
                    CASE t.priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
                    CASE WHEN t.deadline IS NULL THEN 1 ELSE 0 END ASC,
                    datetime(t.deadline) ASC,
                    t.id ASC
                LIMIT ${task_limit};

                SELECT 'ACT',
                       CASE WHEN date(ts, 'localtime') = date('now', 'localtime')
                            THEN strftime('%H:%M', ts, 'localtime')
                            WHEN date(ts, 'localtime') = date('now', 'localtime', '-1 day')
                            THEN 'Yest'
                            -- 'Dec 6': SQLite's strftime has no month names
                            ELSE substr('JanFebMarAprMayJunJulAugSepOctNovDec',
                                        (CAST(strftime('%m', ts, 'localtime') AS INTEGER) - 1) * 3 + 1, 3)
                                 || ' ' || CAST(CAST(strftime('%d', ts, 'localtime') AS INTEGER) AS TEXT)
                       END,
                       tag, summary, '', '', ''
                FROM (
                    SELECT completed_at AS ts, 'Task' AS tag, 'Completed: ' || title AS summary
                    FROM tasks WHERE status = 'completed' AND completed_at IS NOT NULL
                    UNION ALL
                    SELECT created_at AS ts, 'Task' AS tag, 'Created: ' || title AS summary
                    FROM tasks
                    UNION ALL
                    SELECT started_at AS ts, 'Focus' AS tag,
                           CAST(planned_minutes AS TEXT) || ' min session (' || status || ')' AS summary
                    FROM focus_sessions
                    UNION ALL
                    SELECT created_at AS ts, 'Alert' AS tag, message AS summary
                    FROM alert_events
                ) feed
                ORDER BY datetime(ts) DESC
                LIMIT ${_UI_ACTIVITY_LIMIT};
            " -noheader -separator $'\x1f'
        )"; then
            return 0
        fi

        _DB_ONLINE="true"
        local line rec_type f1 f2 f3 f4 f5 f6
        while IFS=$'\x1f' read -r rec_type f1 f2 f3 f4 f5 f6; do
            case "$rec_type" in
                COUNTS) _UI_TASKS_DONE="${f1:-0}"; _UI_TASKS_TOTAL="${f2:-0}" ;;
                TOP)    _UI_TOP_TASK_ID="$f1"; [[ -n "$f2" ]] && _UI_TOP_TASK_TITLE="$f2" ;;
                TASK)   _UI_TASK_ROWS+=("${f1}"$'\x1f'"${f2}"$'\x1f'"${f3}"$'\x1f'"${f4}"$'\x1f'"${f5}"$'\x1f'"${f6}") ;;
                ACT)    _UI_ACTIVITY_ROWS+=("${f1}"$'\x1f'"${f2}"$'\x1f'"${f3}") ;;
                *) ;;
            esac
        done <<< "$combined"
        return 0
    fi

    local combined
    if ! combined="$(
        _tg_ui_quiet_psql -t -A -F $'\x1f' \
            -v task_limit="$task_limit" \
            -v act_limit="$_UI_ACTIVITY_LIMIT" \
            -v show_all="$show_all_tasks" \
            -v search_q="$search_query" \
            -f - <<'SQL'
SELECT 'COUNTS',
    COUNT(*) FILTER (WHERE status = 'completed' AND completed_at::date = CURRENT_DATE)::TEXT,
    COUNT(*) FILTER (
        WHERE status IN ('pending', 'in_progress')
           OR (status = 'completed' AND completed_at::date = CURRENT_DATE)
    )::TEXT,
    '', '', '', ''
FROM tasks;

SELECT 'TOP', id::TEXT, title, '', '', '', ''
FROM tasks
WHERE status IN ('pending', 'in_progress')
ORDER BY
    CASE priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
    deadline ASC NULLS LAST,
    id ASC
LIMIT 1;

SELECT 'TASK', t.id::TEXT, t.title, t.priority, t.status,
    CASE
        WHEN t.deadline IS NULL THEN '-'
        WHEN t.deadline < NOW() AND t.status IN ('pending', 'in_progress') THEN 'Overdue'
        WHEN t.deadline::date = CURRENT_DATE THEN 'Today'
        WHEN t.deadline::date = CURRENT_DATE + 1 THEN 'Tmrw'
        ELSE TO_CHAR(t.deadline, 'MM-DD')
    END,
    COALESCE(c.name, '-')
FROM tasks t
LEFT JOIN categories c ON c.id = t.category_id
WHERE
    (
        :'show_all' = 'true'
        OR t.status IN ('pending', 'in_progress')
        OR (t.status = 'completed' AND t.completed_at::date = CURRENT_DATE)
    )
    AND (
        :'search_q' = ''
        OR t.title ILIKE '%' || :'search_q' || '%'
        OR COALESCE(t.description, '') ILIKE '%' || :'search_q' || '%'
    )
ORDER BY
    CASE WHEN t.status = 'completed' THEN 1 WHEN t.status = 'cancelled' THEN 2 ELSE 0 END ASC,
    CASE t.priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
    t.deadline ASC NULLS LAST,
    t.id ASC
LIMIT :'task_limit'::INTEGER;

SELECT 'ACT',
       CASE WHEN ts::date = CURRENT_DATE THEN TO_CHAR(ts, 'HH24:MI')
            WHEN ts::date = CURRENT_DATE - 1 THEN 'Yest'
            ELSE TO_CHAR(ts, 'Mon FMDD')
       END,
       tag, summary, '', '', ''
FROM (
    SELECT completed_at AS ts, 'Task' AS tag, 'Completed: ' || title AS summary
    FROM tasks WHERE status = 'completed' AND completed_at IS NOT NULL
    UNION ALL
    SELECT created_at AS ts, 'Task' AS tag, 'Created: ' || title AS summary
    FROM tasks
    UNION ALL
    SELECT started_at AS ts, 'Focus' AS tag, planned_minutes::TEXT || ' min session (' || status || ')' AS summary
    FROM focus_sessions
    UNION ALL
    SELECT created_at AS ts, 'Alert' AS tag, message AS summary
    FROM alert_events
) feed
ORDER BY ts DESC
LIMIT :'act_limit'::INTEGER;
SQL
    )"; then
        if _tg_ui_quiet_psql -t -A -c "SELECT 1;" </dev/null >/dev/null; then
            _DB_ONLINE="true"
            _UI_TOP_TASK_TITLE="Run 'tg db migrate' to initialize tables"
        fi
        return 0
    fi

    _DB_ONLINE="true"
    local line rec_type f1 f2 f3 f4 f5 f6
    while IFS=$'\x1f' read -r rec_type f1 f2 f3 f4 f5 f6; do
        case "$rec_type" in
            COUNTS)
                _UI_TASKS_DONE="${f1:-0}"
                _UI_TASKS_TOTAL="${f2:-0}"
                ;;
            TOP)
                _UI_TOP_TASK_ID="$f1"
                [[ -n "$f2" ]] && _UI_TOP_TASK_TITLE="$f2"
                ;;
            TASK)
                _UI_TASK_ROWS+=("${f1}"$'\x1f'"${f2}"$'\x1f'"${f3}"$'\x1f'"${f4}"$'\x1f'"${f5}"$'\x1f'"${f6}")
                ;;
            ACT)
                _UI_ACTIVITY_ROWS+=("${f1}"$'\x1f'"${f2}"$'\x1f'"${f3}")
                ;;
            *) ;;
        esac
    done <<< "$combined"
}

# ---------------------------------------------------------------------------
# Focus timer: a view over the shared, persisted focus module (focus.sh), so a
# session started here keeps running after the dashboard closes and is visible
# to `tg focus status` (and vice versa).
# ---------------------------------------------------------------------------

_tg_ui_focus_init() {
    _FOCUS_PLANNED_MIN="${TG_FOCUS_MINUTES:-50}"
    if [[ ! "$_FOCUS_PLANNED_MIN" =~ ^[1-9][0-9]*$ ]]; then
        _FOCUS_PLANNED_MIN=50
    fi
    _FOCUS_TASK_ID=""
    _FOCUS_TASK_TITLE=""
    _tg_ui_focus_sync
}

# Mirror the persisted session into the _FOCUS_* view variables.
_tg_ui_focus_sync() {
    if tg_focus_load 2>/dev/null; then
        _FOCUS_STATE="$_FS_STATE"
        _FOCUS_REMAINING_SEC="$_FS_REMAINING"
        _FOCUS_ELAPSED_SEC="$_FS_ELAPSED"
        _FOCUS_SESSION_MIN="$_FS_PLANNED_MIN"
        _FOCUS_SESSION_TITLE="${_FS_TASK_TITLE:-(no task)}"
        _FOCUS_SESSION_TASK_ID="${_FS_TASK_ID:-}"
    else
        _FOCUS_STATE="idle"
        _FOCUS_REMAINING_SEC=$(( _FOCUS_PLANNED_MIN * 60 ))
        _FOCUS_ELAPSED_SEC=0
        _FOCUS_SESSION_MIN="$_FOCUS_PLANNED_MIN"
        _FOCUS_SESSION_TITLE=""
        _FOCUS_SESSION_TASK_ID=""
    fi
    # Break timer (only when no session is active).
    _BREAK_ACTIVE="false"
    if [[ "$_FOCUS_STATE" == "idle" ]] && declare -F tg_break_load >/dev/null 2>&1 && tg_break_load 2>/dev/null; then
        _BREAK_ACTIVE="true"
    fi
}

# Make the task under the cursor (Dashboard / Tasks screen) the focus target.
# Runs only when the selected row changes, so a task picked with [t] on the
# Focus screen stays until you move again. Completed/cancelled tasks are
# skipped. A running session keeps its own task; this sets the next one.
_UI_FOLLOW_LAST=""
_tg_ui_focus_follow_selection() {
    local idx="$1" row id title _p status _d _c
    row="${_UI_TASK_ROWS[idx]:-}"
    [[ -z "$row" ]] && return 0
    IFS=$'\x1f' read -r id title _p status _d _c <<< "$row"
    [[ "$id" == "$_UI_FOLLOW_LAST" ]] && return 0
    _UI_FOLLOW_LAST="$id"
    if [[ "$status" == "completed" || "$status" == "cancelled" ]]; then
        if [[ -n "$_FOCUS_TASK_ID" ]]; then
            _UI_STATUS_MSG="#${id} is ${status}; focus stays on #${_FOCUS_TASK_ID} ${_FOCUS_TASK_TITLE}."
        fi
        return 0
    fi
    _FOCUS_TASK_ID="$id"
    _FOCUS_TASK_TITLE="$title"
}

# Set the next session length (1-600 min): _tg_ui_focus_set_len <minutes>
_tg_ui_focus_set_len() {
    local m="$1"
    (( m < 1 )) && m=1
    (( m > 600 )) && m=600
    _FOCUS_PLANNED_MIN="$m"
    _tg_ui_focus_sync
    _UI_STATUS_MSG="Next focus session: ${m} min."
    [[ "$_FOCUS_STATE" != "idle" ]] && _UI_STATUS_MSG+=" (the running session keeps its length)"
}

# Ask for a length: any minutes (37, 1h30) or a preset name.
_tg_ui_focus_prompt_len() {
    local answer mins err
    _tg_ui_prompt answer "Focus length — minutes (1-600, e.g. 37 or 1h30) or preset ($(tg_focus_presets | cut -d: -f1 | tr '\n' ' ')): "
    answer="$(tg_trim "$answer")"
    [[ -z "$answer" ]] && { _UI_STATUS_MSG="Cancelled."; return 0; }
    if mins="$(tg_focus_resolve_minutes "$answer" 2>&1)"; then
        _tg_ui_focus_set_len "$mins"
    else
        err="$(_tg_ui_clean_err "$mins")"
        _UI_STATUS_MSG="$err"
    fi
}

# Cycle through the presets.
_tg_ui_focus_next_preset() {
    local -a names=() mins=()
    local line i next=0
    while IFS= read -r line; do
        names+=("${line%%:*}"); mins+=("${line#*:}")
    done < <(tg_focus_presets)
    (( ${#mins[@]} == 0 )) && return 0
    for (( i = 0; i < ${#mins[@]}; i++ )); do
        if (( mins[i] == _FOCUS_PLANNED_MIN )); then
            next=$(( (i + 1) % ${#mins[@]} ))
        fi
    done
    _tg_ui_focus_set_len "${mins[next]}"
    _UI_STATUS_MSG="Preset ${names[next]}: next focus session ${mins[next]} min."
}

_tg_ui_focus_break_start() {
    if [[ "$_FOCUS_STATE" != "idle" ]]; then
        _UI_STATUS_MSG="Stop the focus session first (S), then take a break."
        return 1
    fi
    local kind="${1:-short}"
    if tg_break_start "" "$kind" >/dev/null 2>&1; then
        _UI_STATUS_MSG="${_BR_MIN}-minute ${kind} break started. Space skips it and starts focusing."
    else
        _UI_STATUS_MSG="Could not start the break."
    fi
    _tg_ui_focus_sync
}

# Title shown in focus panels: the running session's task, else the chosen/top task.
_tg_ui_focus_target_title() {
    if [[ "$_FOCUS_STATE" != "idle" ]]; then
        printf '%s' "$_FOCUS_SESSION_TITLE"
    else
        printf '%s' "${_FOCUS_TASK_TITLE:-$_UI_TOP_TASK_TITLE}"
    fi
}

_tg_ui_focus_format_mmss() {
    local secs="$1"
    (( secs < 0 )) && secs=0
    printf '%02d:%02d' "$(( secs / 60 ))" "$(( secs % 60 ))"
}

# Strip the "[timestamp] [LEVEL] " prefix from a captured log line.
_tg_ui_clean_err() {
    local msg="$1"
    msg="${msg##*$'\n'}"
    msg="${msg##*\] }"
    printf '%s' "$msg"
}

_tg_ui_focus_tick() {
    if tg_focus_autocomplete 2>/dev/null; then
        _UI_STATUS_MSG="Focus session complete: $(tg_format_duration "$_FS_LAST_ELAPSED") focused."
        if [[ "${TG_AUTO_BREAK:-true}" == "true" ]]; then
            _UI_STATUS_MSG+=" ${_FS_LAST_BREAK_MIN}-minute ${_FS_LAST_BREAK_KIND} break started."
        else
            _UI_STATUS_MSG+=" Take a ${_FS_LAST_BREAK_MIN}-minute ${_FS_LAST_BREAK_KIND} break (b)."
        fi
        _tg_ui_cache_clear
    elif declare -F tg_break_check >/dev/null 2>&1 && tg_break_check 2>/dev/null; then
        _UI_STATUS_MSG="Break is over. Press Space to start the next ${_FOCUS_PLANNED_MIN}-minute session."
    fi
    _tg_ui_focus_sync
}

_tg_ui_focus_start_or_toggle() {
    _tg_ui_focus_sync
    local err=""
    if [[ "$_BREAK_ACTIVE" == "true" ]]; then
        tg_break_clear
    fi

    case "$_FOCUS_STATE" in
        idle)
            if [[ -z "$_FOCUS_TASK_ID" && -n "$_UI_TOP_TASK_ID" ]]; then
                _FOCUS_TASK_ID="$_UI_TOP_TASK_ID"
                _FOCUS_TASK_TITLE="$_UI_TOP_TASK_TITLE"
            fi
            if err="$(tg_focus_begin "$_FOCUS_TASK_ID" "$_FOCUS_PLANNED_MIN" 2>&1 >/dev/null)"; then
                _UI_STATUS_MSG="Focus timer started (${_FOCUS_PLANNED_MIN}m${_FOCUS_TASK_TITLE:+ on $_FOCUS_TASK_TITLE})."
            else
                _UI_STATUS_MSG="Could not start focus: $(_tg_ui_clean_err "$err")"
            fi
            ;;
        running)
            tg_focus_pause >/dev/null 2>&1 || true
            _UI_STATUS_MSG="Focus timer paused at $(_tg_ui_focus_format_mmss "$_FOCUS_REMAINING_SEC")."
            ;;
        paused)
            tg_focus_resume >/dev/null 2>&1 || true
            _UI_STATUS_MSG="Focus timer resumed."
            ;;
    esac
    _tg_ui_focus_sync
    _tg_ui_cache_clear
}

_tg_ui_focus_stop() {
    _tg_ui_focus_sync
    if [[ "$_FOCUS_STATE" == "idle" && "$_BREAK_ACTIVE" == "true" ]]; then
        tg_break_clear
        _tg_ui_focus_sync
        _UI_STATUS_MSG="Break ended."
        return 0
    fi
    if [[ "$_FOCUS_STATE" == "idle" ]]; then
        _UI_STATUS_MSG="No focus session running."
        return 0
    fi
    local final_status="interrupted"
    (( _FOCUS_REMAINING_SEC <= 0 )) && final_status="completed"
    if tg_focus_end "$final_status" >/dev/null 2>&1; then
        _UI_STATUS_MSG="Stopped focus session ($(tg_format_duration "$_FS_LAST_ELAPSED") logged as ${final_status})."
    else
        _UI_STATUS_MSG="Failed to save focus session; run 'tg focus stop' from a shell."
    fi
    _tg_ui_focus_sync
    _tg_ui_cache_clear
}

# ---------------------------------------------------------------------------
# Panel builders
# ---------------------------------------------------------------------------

_tg_ui_format_priority_badge() {
    local priority="$1"
    case "$priority" in
        critical) printf '%sCrit%s' "$_UI_RED" "$_UI_RST" ;;
        high)     printf '%sHigh%s' "$_UI_RED" "$_UI_RST" ;;
        medium)   printf '%sMed %s' "$_UI_YELLOW" "$_UI_RST" ;;
        low)      printf '%sLow %s' "$_UI_BLUE" "$_UI_RST" ;;
        *)        printf '%-4s' "$priority" ;;
    esac
}

_tg_ui_priority_badgev() {
    local -n _bv_out=$1
    case "$2" in
        critical) _bv_out="${_UI_RED}Crit${_UI_RST}" ;;
        high)     _bv_out="${_UI_RED}High${_UI_RST}" ;;
        medium)   _bv_out="${_UI_YELLOW}Med ${_UI_RST}" ;;
        low)      _bv_out="${_UI_BLUE}Low ${_UI_RST}" ;;
        *)        printf -v _bv_out '%-4s' "$2" ;;
    esac
}

# Frame buffer: the whole screen is assembled in _UI_FRAME and written with a
# single printf, so the terminal never shows a half-drawn frame (no flicker).
_UI_FRAME=""
_tg_ui_out() {
    local _o_s
    # shellcheck disable=SC2059
    printf -v _o_s "$@"
    _UI_FRAME+="$_o_s"
}

# Large 3-row clock digits: _tg_ui_bigclockv <array_var> "MM:SS"
_UI_BIG_DIGITS=(
    "█▀█|█ █|█▄█" "▀█ | █ |▄█▄" "▀▀█|█▀▀|█▄▄" "▀▀█| ▀█|▄▄█" "█ █|▀▀█|  █"
    "█▀▀|▀▀█|▄▄█" "█▀▀|█▀█|█▄█" "▀▀█|  █|  █" "█▀█|█▀█|█▄█" "█▀█|▀▀█|▄▄█"
)
_tg_ui_bigclockv() {
    local -n _bc_out=$1
    local text="$2" i ch glyph r0="" r1="" r2=""
    for (( i = 0; i < ${#text}; i++ )); do
        ch="${text:i:1}"
        if [[ "$ch" == ":" ]]; then
            r0+="   "; r1+=" ▀ "; r2+=" ▀ "
            continue
        fi
        glyph="${_UI_BIG_DIGITS[ch]}"
        r0+="${glyph%%|*} "
        glyph="${glyph#*|}"
        r1+="${glyph%%|*} "
        r2+="${glyph#*|} "
    done
    _bc_out=("$r0" "$r1" "$r2")
}

# Box rows. Split: "│ L │ R │"; full width: "│ C │".
_tg_ui_row2() {
    local lp rp gutter="${5:-}"
    _tg_ui_padv lp "$1" "$(( $3 - 2 * ${#gutter} ))"
    _tg_ui_padv rp "$2" "$(( $4 - 2 * ${#gutter} ))"
    _UI_FRAME+="${_UI_BORDER}│${_UI_RST} ${gutter}${lp}${gutter} ${_UI_BORDER}│${_UI_RST} ${gutter}${rp}${gutter} ${_UI_BORDER}│${_UI_RST}"$'\033[K\n'
}

_tg_ui_row1() {
    local cp gutter="${3:-}"
    _tg_ui_padv cp "$1" "$(( $2 - 2 * ${#gutter} ))"
    _UI_FRAME+="${_UI_BORDER}│${_UI_RST} ${gutter}${cp}${gutter} ${_UI_BORDER}│${_UI_RST}"$'\033[K\n'
}

# Highlight a whole row: re-apply the selection background after every reset
# inside the line (otherwise colored cells such as "Overdue" end it early).
#   _tg_ui_selrowv <var> <line> <width>
_tg_ui_selrowv() {
    local -n _sr_out=$1
    local line="$2" padded
    if [[ -n "$_UI_RST" && -n "$_UI_SEL_BG" ]]; then
        line="${line//"$_UI_RST"/"${_UI_RST}${_UI_SEL_BG}"}"
    fi
    _tg_ui_padv padded "$line" "$3"
    _sr_out="${_UI_SEL_BG}${padded}${_UI_RST}"
}

# Tab bar listing every screen; the active one is highlighted.
_UI_TABS=("1:Dashboard:Dash" "2:Tasks:Tasks" "3:Focus:Focus" "4:System:Sys" "5:AI:AI" "6:Reports:Rep" "7:Calendar:Cal" "8:Diary:Diary" "A:Alerts:Alrt" "?:Help:Help")
_tg_ui_build_tabbar() {
    local -n _tb_out=$1
    local width="$2" active="$3" right="${4:-}" right_plain="${5:-}"
    local variant entry key label short txt plain sep line plain_len right_w
    _tg_ui_widthv right_w "$right_plain"
    _UI_TAB_HITBOXES=()
    for variant in full short tight; do
        line=""; plain_len=0; sep=""; _UI_TAB_HITBOXES=()
        for entry in "${_UI_TABS[@]}"; do
            key="${entry%%:*}"; label="${entry#*:}"; short="${label#*:}"; label="${label%%:*}"
            [[ "$variant" != "full" ]] && label="$short"
            if [[ "$key" == "$active" ]]; then
                txt="${_UI_ACCENT_BG} ${key} ${label} ${_UI_RST}"
                plain=" ${key} ${label} "
            else
                txt=" ${_UI_KEY}${key}${_UI_RST} ${_UI_DIM}${label}${_UI_RST} "
                plain=" ${key} ${label} "
            fi
            _UI_TAB_HITBOXES+=("${key}:$(( 3 + plain_len + ${#sep} )):$(( 3 + plain_len + ${#sep} + ${#plain} - 1 ))")
            line+="${sep}${txt}"
            plain_len=$(( plain_len + ${#sep} + ${#plain} ))
            [[ "$variant" == "tight" ]] && sep="" || sep=" "
        done
        (( plain_len + right_w + 1 <= width )) && break
    done
    if [[ -n "$right" ]] && (( plain_len + right_w + 1 <= width )); then
        line+="$(printf '%*s' $(( width - plain_len - right_w )) "")${right}"
    fi
    _tb_out="$line"
}

# Dashboard panels. Titles are drawn in the borders by the renderer, so the
# builders only produce body lines; they set _UI_PT_* title strings.
_tg_ui_build_tasks_panel() {
    local pw="$1"
    local max_rows="$2"
    local selected_idx="$3"
    local -n out_lines=$4
    out_lines=()
    # "Today's Tasks 3/7 done ▰▰▰▱▱▱▱▱": an 8-cell progress bar after the count.
    local progress=""
    if (( _UI_TASKS_TOTAL > 0 )); then
        local cells=8 filled done_cells="" todo_cells=""
        filled=$(( _UI_TASKS_DONE * cells / _UI_TASKS_TOTAL ))
        (( filled > cells )) && filled=$cells
        (( filled > 0 )) && _tg_ui_rulev done_cells "▰" "$filled"
        (( filled < cells )) && _tg_ui_rulev todo_cells "▱" $(( cells - filled ))
        progress=" ${_UI_GREEN_SOFT}${done_cells}${_UI_BORDER}${todo_cells}"
    fi
    _UI_PT_TASKS="Today's Tasks ${_UI_DIM}${_UI_TASKS_DONE}/${_UI_TASKS_TOTAL} done${progress}"

    if [[ "$_DB_ONLINE" != "true" ]]; then
        local m
        _tg_ui_truncv m "Database unavailable (${TG_DB_BACKEND:-auto} mode)" "$pw"
        out_lines+=("${_UI_YELLOW}${m}${_UI_RST}")
        _tg_ui_truncv m "Check .env or run: tg db check" "$pw"
        out_lines+=("${_UI_DIM}${m}${_UI_RST}")
        return 0
    fi
    if (( ${#_UI_TASK_ROWS[@]} == 0 )); then
        out_lines+=("${_UI_DIM}No tasks yet — the list is clear.${_UI_RST}")
        out_lines+=("${_UI_DIM}Press ${_UI_KEY}a${_UI_DIM} to add your first task.${_UI_RST}")
        return 0
    fi

    local due_w=7
    (( pw < 34 )) && due_w=5
    # icon, title, priority badge, then a 2-space gap so "High" and the due
    # date never read as one label ("High Overdue").
    local title_max=$(( pw - 4 - 1 - 4 - 2 - due_w ))
    (( title_max < 5 )) && title_max=5

    local offset=0
    (( selected_idx >= max_rows )) && offset=$(( selected_idx - max_rows + 1 ))
    _UI_TASKS_OFFSET="$offset"
    local idx row id title priority status due_label _cat icon badge due_col line t
    for (( idx = offset; idx < ${#_UI_TASK_ROWS[@]} && idx < offset + max_rows; idx++ )); do
        row="${_UI_TASK_ROWS[idx]}"
        IFS=$'\x1f' read -r id title priority status due_label _cat <<< "$row"
        _tg_ui_truncv t "$title" "$title_max"
        _tg_ui_padv t "$t" "$title_max"
        _tg_ui_priority_badgev badge "$priority"
        _tg_ui_truncv due_col "$due_label" "$due_w"
        printf -v due_col "%${due_w}s" "$due_col"
        case "$status" in
            completed)   icon="${_UI_GREEN}●${_UI_RST}"; t="${_UI_DIM}${_UI_STRIKE}${t}${_UI_RST}" ;;
            in_progress) icon="${_UI_CYAN}◐${_UI_RST}" ;;
            *)           icon="${_UI_DIM}○${_UI_RST}" ;;
        esac
        if [[ "$due_label" == "Overdue" && "$status" != "completed" ]]; then
            # Inverted red tag: stands apart from the red "High" badge.
            [[ -n "$_UI_RST" ]] && due_col="${_UI_RED}"$'\033[7m'"${due_col}${_UI_RST}"
        else
            due_col="${_UI_DIM}${due_col}${_UI_RST}"
        fi
        if (( idx == selected_idx )); then
            line="${_UI_ACCENT}▸${_UI_RST} ${icon} ${t} ${badge}  ${due_col}"
            _tg_ui_selrowv line "$line" "$pw"
        else
            line="  ${icon} ${t} ${badge}  ${due_col}"
        fi
        out_lines+=("$line")
    done
    return 0
}

_tg_ui_build_system_panel() {
    local pw="$1"
    local max_rows="$2"
    local -n out_lines=$3
    out_lines=()
    _UI_PT_SYSTEM="System"

    local bar_w=$(( pw - 5 - 2 - 15 ))
    (( bar_w > 24 )) && bar_w=24
    (( bar_w < 6 )) && bar_w=6
    local cpu_bar mem_bar disk_bar v size
    _tg_ui_barv cpu_bar "$_SYS_CPU_PCT" "$bar_w" "${TG_CPU_THRESHOLD:-90}"
    _tg_ui_barv mem_bar "$_SYS_MEM_PCT" "$bar_w" "${TG_MEMORY_THRESHOLD:-90}"
    _tg_ui_barv disk_bar "$_SYS_DISK_PCT" "$bar_w" "${TG_DISK_THRESHOLD:-85}"
    local lw=$(( pw - 5 ))

    # Every row reads "NN%" first; CPU adds a sparkline of its recent samples,
    # memory and disk add "used/total".
    printf -v v '%3s%%' "$_SYS_CPU_PCT"
    _tg_ui_sparkv size "${_UI_CPU_HIST[@]}"
    out_lines+=("${_UI_DIM}CPU ${_UI_RST} ${_UI_BORDER}▕${_UI_RST}${cpu_bar}${_UI_BORDER}▏${_UI_RST} ${_UI_WHITE}${v}${_UI_RST} ${_UI_GREEN_SOFT}${size}${_UI_RST}")
    printf -v v '%3s%%' "$_SYS_MEM_PCT"
    _tg_ui_truncv size "${_SYS_MEM_LABEL/G \/ //}" 10
    out_lines+=("${_UI_DIM}MEM ${_UI_RST} ${_UI_BORDER}▕${_UI_RST}${mem_bar}${_UI_BORDER}▏${_UI_RST} ${_UI_WHITE}${v}${_UI_RST} ${_UI_DIM}${size}${_UI_RST}")
    printf -v v '%3s%%' "$_SYS_DISK_PCT"
    _tg_ui_truncv size "$_SYS_DISK_LABEL" 10
    out_lines+=("${_UI_DIM}DISK${_UI_RST} ${_UI_BORDER}▕${_UI_RST}${disk_bar}${_UI_BORDER}▏${_UI_RST} ${_UI_WHITE}${v}${_UI_RST} ${_UI_DIM}${size}${_UI_RST}")
    _tg_ui_truncv v "$_SYS_LOAD" "$lw"
    out_lines+=("${_UI_DIM}LOAD${_UI_RST} ${v}")
    _tg_ui_truncv v "$_SYS_UPTIME" "$lw"
    out_lines+=("${_UI_DIM}UP  ${_UI_RST} ${v}")
    _tg_ui_truncv v "$_SYS_NET_LABEL" "$lw"
    out_lines+=("${_UI_DIM}NET ${_UI_RST} ${_UI_GREEN_SOFT}${v}${_UI_RST}")

    # Fill spare rows with the busiest processes.
    # Rows left after a blank line and the header.
    local spare=$(( max_rows - ${#out_lines[@]} - 2 ))
    if (( spare >= 1 )); then
        (( spare > 8 )) && spare=8
        out_lines+=("")
        out_lines+=("${_UI_DIM}TOP PROCESSES            CPU    MEM${_UI_RST}")
        _tg_ui_cached "ps_mini" 3 _tg_ui_q_top_procs 8
        local pname pcount pcpu pmem label n=0
        while IFS=$'\t' read -r pname pcount pcpu pmem; do
            [[ -z "$pname" ]] && continue
            (( n >= spare )) && break
            if (( pcount > 1 )); then
                _tg_ui_truncv pname "$pname" $(( 22 - 2 - ${#pcount} ))
                label="${pname} ${_UI_DIM}×${pcount}${_UI_RST}"
            else
                _tg_ui_truncv label "$pname" 22
            fi
            _tg_ui_padv label "$label" 22
            printf -v v '%s %5s%% %5s%%' "$label" "$pcpu" "$pmem"
            out_lines+=("$v")
            n=$(( n + 1 ))
        done <<< "$_UI_CACHE_OUT"
    fi
    return 0
}

# Busiest programs by CPU, one row per program name: a browser with 14
# processes shows once as "brave ×14" with their CPU and memory added up.
# Output: name<TAB>count<TAB>cpu%<TAB>mem%
# The ps/awk/sort/head of this pipeline are children of this shell; skip them
# so the query does not list itself.
_tg_ui_q_top_procs() {
    local self="$BASHPID"   # read here: inside the pipeline it would be the child's PID
    ps -eo ppid,%cpu,%mem,comm --no-headers 2>/dev/null | awk -v self="$self" '
        $1 == self { next }
        {
            name = $0
            # Drop the first three fields; comm (the rest) may contain spaces.
            sub(/^[ \t]*[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+/, "", name)
            cpu[name] += $2; mem[name] += $3; count[name]++
        }
        END {
            for (name in cpu) printf "%s\t%d\t%.1f\t%.1f\n", name, count[name], cpu[name], mem[name]
        }' | sort -t $'\t' -k3,3nr -k4,4nr | head -n "${1:-5}"
}

_tg_ui_build_focus_panel() {
    local pw="$1"
    local -n out_lines=$2
    out_lines=()

    local secs="$_FOCUS_REMAINING_SEC" timer_text target_name t btn state_badge
    (( secs < 0 )) && secs=0
    printf -v timer_text '%02d:%02d' "$(( secs / 60 ))" "$(( secs % 60 ))"
    local next_name=""
    if [[ "$_FOCUS_STATE" != "idle" ]]; then
        target_name="$_FOCUS_SESSION_TITLE"
        if [[ -n "$_FOCUS_TASK_ID" && "$_FOCUS_TASK_ID" != "${_FOCUS_SESSION_TASK_ID:-}" ]]; then
            next_name="$_FOCUS_TASK_TITLE"
        fi
    else
        target_name="${_FOCUS_TASK_TITLE:-$_UI_TOP_TASK_TITLE}"
    fi

    case "$_FOCUS_STATE" in
        running)
            state_badge="${_UI_GREEN}● running${_UI_RST}"
            btn="${_UI_KEY}Space${_UI_RST} ${_UI_DIM}pause${_UI_RST}  ${_UI_KEY}S${_UI_RST} ${_UI_DIM}stop${_UI_RST}"
            ;;
        paused)
            state_badge="${_UI_YELLOW}● paused${_UI_RST}"
            btn="${_UI_KEY}Space${_UI_RST} ${_UI_DIM}resume${_UI_RST}  ${_UI_KEY}S${_UI_RST} ${_UI_DIM}stop${_UI_RST}"
            ;;
        *)
            state_badge="${_UI_DIM}○ ready${_UI_RST}"
            btn="${_UI_KEY}Space${_UI_RST} ${_UI_DIM}start ${_FOCUS_PLANNED_MIN}m${_UI_RST}  ${_UI_KEY}n${_UI_RST} ${_UI_DIM}set time${_UI_RST}  ${_UI_KEY}p${_UI_RST} ${_UI_DIM}preset${_UI_RST}"
            ;;
    esac
    if [[ "$_BREAK_ACTIVE" == "true" ]]; then
        local bsecs="$_BR_REMAINING" btxt bpct=0 bbar bw=$(( pw - 12 ))
        (( bw > 30 )) && bw=30
        (( bw < 4 )) && bw=4
        printf -v btxt '%02d:%02d' "$(( bsecs / 60 ))" "$(( bsecs % 60 ))"
        (( _BR_MIN > 0 )) && bpct=$(( 100 - 100 * bsecs / (_BR_MIN * 60) ))
        _tg_ui_barv bbar "$bpct" "$bw"
        _UI_PT_FOCUS="Break ${_UI_CYAN}☕ ${_BR_KIND}${_UI_RST}"
        out_lines+=("${_UI_BOLD}${_UI_CYAN}☕ ${btxt}${_UI_RST}  ${bbar}")
        out_lines+=("${_UI_DIM}${_BR_MIN}-minute ${_BR_KIND} break · next session ${_FOCUS_PLANNED_MIN}m${_UI_RST}")
        out_lines+=("${_UI_KEY}Space${_UI_RST} ${_UI_DIM}skip & focus${_UI_RST}  ${_UI_KEY}S${_UI_RST} ${_UI_DIM}end break${_UI_RST}")
        return 0
    fi
    _UI_PT_FOCUS="Focus ${state_badge}"

    local pct=0 bar=""
    (( _FOCUS_SESSION_MIN > 0 )) && pct=$(( 100 * _FOCUS_ELAPSED_SEC / (_FOCUS_SESSION_MIN * 60) ))
    local bar_w=$(( pw - 13 ))
    (( bar_w > 30 )) && bar_w=30
    (( bar_w < 4 )) && bar_w=4
    _tg_ui_barv bar "$pct" "$bar_w"
    out_lines+=("${_UI_DIM}Time${_UI_RST}  ${_UI_WHITE}${timer_text}${_UI_RST}  ${bar}")
    if [[ -n "$next_name" ]]; then
        local half=$(( (pw - 12) / 2 )) tn
        _tg_ui_truncv t "$target_name" "$half"
        _tg_ui_truncv tn "$next_name" "$half"
        out_lines+=("${_UI_DIM}now${_UI_RST} ${_UI_GREEN_SOFT}${t}${_UI_RST} ${_UI_DIM}· next${_UI_RST} ${tn}")
    else
        _tg_ui_truncv t "${target_name}" "$(( pw - 4 ))"
        out_lines+=("${_UI_DIM}on${_UI_RST} ${_UI_GREEN_SOFT}${t}${_UI_RST}")
    fi
    out_lines+=("$btn")
    return 0
}

_tg_ui_build_ai_panel() {
    local pw="$1"
    local -n out_lines=$2
    out_lines=()
    _UI_PT_AI="AI Assistant"

    local ollama_status models_list loaded_list t
    _tg_ui_cached "ollama" 15 _tg_ui_q_ollama
    IFS=$'\x1f' read -r ollama_status models_list loaded_list <<< "$_UI_CACHE_OUT"
    local model="${TG_OLLAMA_MODEL:-auto}"
    _tg_ui_truncv t "$model" "$(( pw - 18 ))"
    if [[ "$ollama_status" != Online* ]]; then
        out_lines+=("${_UI_ACCENT}◆${_UI_RST} ${t}  ${_UI_DIM}○ server offline${_UI_RST}")
    elif [[ -n "$loaded_list" ]]; then
        local first="${loaded_list%%,*}"
        out_lines+=("${_UI_ACCENT}◆${_UI_RST} ${t}  ${_UI_YELLOW}● in RAM${_UI_RST} ${_UI_DIM}${first#* }${_UI_RST}")
    else
        out_lines+=("${_UI_ACCENT}◆${_UI_RST} ${t}  ${_UI_DIM}○ not loaded${_UI_RST}")
    fi
    out_lines+=("${_UI_GREEN_SOFT}> How can I help you today?${_UI_RST}")
    out_lines+=("${_UI_DIM}open${_UI_RST} ${_UI_KEY}5${_UI_RST}${_UI_DIM}: ${_UI_RST}${_UI_KEY}p${_UI_RST} ${_UI_DIM}ask${_UI_RST}  ${_UI_KEY}P${_UI_RST} ${_UI_DIM}plan${_UI_RST}  ${_UI_KEY}U${_UI_RST} ${_UI_DIM}free RAM${_UI_RST}")
    return 0
}

_tg_ui_build_activity_panel() {
    local pw="$1"
    local max_rows="$2"
    local -n out_lines=$3
    out_lines=()
    _UI_PT_ACTIVITY="Recent Activity"

    if [[ "$_DB_ONLINE" != "true" ]]; then
        out_lines+=("${_UI_DIM}Database unavailable; run 'tg db check' to see task, focus, and alert activity.${_UI_RST}")
        return 0
    fi
    if (( ${#_UI_ACTIVITY_ROWS[@]} == 0 )); then
        out_lines+=("${_UI_DIM}No activity recorded yet. Press ${_UI_KEY}a${_UI_DIM} to add a task.${_UI_RST}")
        return 0
    fi
    local i=0 arow ts_label tag summary tag_colored s
    for arow in "${_UI_ACTIVITY_ROWS[@]}"; do
        (( i >= max_rows )) && break
        IFS=$'\x1f' read -r ts_label tag summary <<< "$arow"
        case "$tag" in
            Task)  tag_colored="${_UI_GREEN}● task ${_UI_RST}" ;;
            Focus) tag_colored="${_UI_CYAN}● focus${_UI_RST}" ;;
            Alert) tag_colored="${_UI_YELLOW}● alert${_UI_RST}" ;;
            *)     printf -v tag_colored '● %-5s' "$tag" ;;
        esac
        _tg_ui_truncv s "$summary" "$(( pw - 17 ))"
        printf -v ts_label '%6s' "$ts_label"   # "04:01", "Yest" or "Dec 14"
        out_lines+=("${_UI_DIM}${ts_label}${_UI_RST}  ${tag_colored}  ${s}")
        i=$(( i + 1 ))
    done
    return 0
}

# ---------------------------------------------------------------------------
# Workable sub-screens ([2]..[6], [A], [?])
# ---------------------------------------------------------------------------

# Data providers for sub-screens (called through _tg_ui_cached).
_tg_ui_q_focus_history() {
    if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
        _tg_ui_quiet_sqlite "
            SELECT
                f.id,
                COALESCE(SUBSTR(t.title, 1, 32), '(no task)'),
                CAST(f.planned_minutes AS TEXT) || 'm',
                COALESCE(CAST(f.actual_seconds / 60 AS TEXT) || 'm', '-'),
                f.status,
                strftime('%Y-%m-%d %H:%M', f.started_at, 'localtime')
            FROM focus_sessions f
            LEFT JOIN tasks t ON t.id = f.task_id
            ORDER BY datetime(f.started_at) DESC
            LIMIT 8;
        " -noheader -separator $'\x1f'
    else
        _tg_ui_quiet_psql -t -A -F $'\x1f' -P "null=-" -f - <<'SQL'
SELECT
    f.id,
    COALESCE(LEFT(t.title, 32), '(no task)'),
    f.planned_minutes || 'm',
    COALESCE((f.actual_seconds / 60)::TEXT || 'm', '-'),
    f.status,
    TO_CHAR(f.started_at, 'YYYY-MM-DD HH24:MI')
FROM focus_sessions f
LEFT JOIN tasks t ON t.id = f.task_id
ORDER BY f.started_at DESC
LIMIT 8;
SQL
    fi
}

_tg_ui_q_reports() {
    if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
        _tg_ui_quiet_sqlite "
            SELECT
                COALESCE(SUM(CASE WHEN status = 'pending' THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN status = 'in_progress' THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN status = 'completed' THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN status IN ('pending','in_progress') AND deadline IS NOT NULL AND datetime(deadline) < datetime('now') THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN status = 'completed' AND datetime(completed_at) >= datetime('now', '-7 days') THEN 1 ELSE 0 END), 0),
                COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE date(started_at, 'localtime') = date('now', 'localtime')), 0),
                COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE datetime(started_at) >= datetime('now', '-7 days')), 0),
                COALESCE((SELECT COUNT(*) FROM alert_events WHERE acknowledged_at IS NULL), 0),
                COALESCE((SELECT COUNT(*) FROM reminders WHERE is_sent = 0), 0),
                COALESCE((SELECT CAST(mood AS TEXT) FROM diary_entries WHERE entry_date = date('now', 'localtime')), ''),
                COALESCE((SELECT CAST(ROUND(AVG(mood) * 10) AS INTEGER) FROM diary_entries
                          WHERE entry_date > date('now', 'localtime', '-7 days') AND mood IS NOT NULL), -1),
                COALESCE((SELECT COUNT(*) FROM diary_entries WHERE entry_date > date('now', 'localtime', '-7 days')), 0)
            FROM tasks;
        " -noheader -separator $'\x1f'
    else
        _tg_ui_quiet_psql -t -A -F $'\x1f' -f - <<'SQL'
SELECT
    COUNT(*) FILTER (WHERE status = 'pending'),
    COUNT(*) FILTER (WHERE status = 'in_progress'),
    COUNT(*) FILTER (WHERE status = 'completed'),
    COUNT(*) FILTER (WHERE status IN ('pending','in_progress') AND deadline IS NOT NULL AND deadline < NOW()),
    COUNT(*) FILTER (WHERE status = 'completed' AND completed_at >= NOW() - INTERVAL '7 days'),
    COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE started_at::date = CURRENT_DATE), 0),
    COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE started_at >= NOW() - INTERVAL '7 days'), 0),
    (SELECT COUNT(*) FROM alert_events WHERE acknowledged_at IS NULL),
    (SELECT COUNT(*) FROM reminders WHERE NOT is_sent),
    COALESCE((SELECT mood::TEXT FROM diary_entries WHERE entry_date = CURRENT_DATE), ''),
    COALESCE((SELECT ROUND(AVG(mood) * 10)::INTEGER FROM diary_entries
              WHERE entry_date > CURRENT_DATE - 7 AND mood IS NOT NULL), -1),
    (SELECT COUNT(*) FROM diary_entries WHERE entry_date > CURRENT_DATE - 7)
FROM tasks;
SQL
    fi
}

_tg_ui_q_alerts() {
    if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
        _tg_ui_quiet_sqlite "
            SELECT id, severity, SUBSTR(message, 1, 56),
                   strftime('%m-%d %H:%M', created_at, 'localtime'),
                   CASE WHEN acknowledged_at IS NULL THEN '' ELSE 'ack' END
            FROM alert_events
            ORDER BY datetime(created_at) DESC
            LIMIT 6;
        " -noheader -separator $'\x1f'
    else
        _tg_ui_quiet_psql -t -A -F $'\x1f' -P "null=-" -f - <<'SQL'
SELECT id, severity, LEFT(message, 56),
       TO_CHAR(created_at, 'MM-DD HH24:MI'),
       CASE WHEN acknowledged_at IS NULL THEN '' ELSE 'ack' END
FROM alert_events
ORDER BY created_at DESC
LIMIT 6;
SQL
    fi
}

_tg_ui_q_ollama() {
    local url="${TG_OLLAMA_HOST:-http://127.0.0.1:11434}"
    url="${url%/}"
    local tags
    if command -v curl >/dev/null 2>&1 && tags="$(curl -sf --max-time 1 "${url}/api/tags" 2>/dev/null)"; then
        local models="" loaded=""
        if command -v jq >/dev/null 2>&1; then
            models="$(jq -r '.models[].name' <<< "$tags" 2>/dev/null | tr '\n' ' ')"
            # "name 4.7G,name2 8.2G" for the models currently in RAM
            loaded="$(curl -sf --max-time 1 "${url}/api/ps" 2>/dev/null \
                | jq -r '[.models[]? | "\(.name) \((.size // 0) / 1073741824 * 10 | floor / 10)G"] | join(",")' 2>/dev/null)"
        fi
        printf 'Online\x1f%s\x1f%s' "$models" "$loaded"
    else
        printf "Offline (start it with 'tg ai server start')\x1f\x1f"
    fi
}

_tg_ui_q_processes() {
    ps -eo pid,user:10,comm:20,%cpu,%mem,etime --sort=-%cpu 2>/dev/null \
        | awk 'NR == 1 || ($3 != "ps" && $3 != "head" && $3 != "awk")' \
        | head -n "$1"
}

# Sub-screens put their key hints in the status bar ("key label|key label").
_tg_ui_subscreen_footer() {
    local hint="$3"
    _UI_HINT="$hint"
}

_tg_ui_render_subscreen() {
    local view="$1"
    local mw="$2"
    local body_rows="$3"
    local selected_idx="$4"
    local show_all="$5"
    local search_q="$6"
    local -n out_lines=$7
    out_lines=()

    case "$view" in
        2)
            local filter_tag="Active"
            [[ "$show_all" == "true" ]] && filter_tag="All"
            local search_tag=""
            [[ -n "$search_q" ]] && search_tag=" · search '${search_q}'"
            _UI_PANEL_TITLE="Task Manager ${_UI_DIM}${filter_tag}${search_tag}"

            if [[ "$_DB_ONLINE" != "true" ]]; then
                out_lines+=("${_UI_YELLOW}Database offline. Run: tg db check${_UI_RST}")
            elif (( ${#_UI_TASK_ROWS[@]} == 0 )); then
                out_lines+=("${_UI_DIM}No matching tasks. Press [a] to add or [v] to toggle all/active.${_UI_RST}")
            else
                local id_w=4 cat_w=12 prio_w=8 stat_w=11 due_w=8
                local title_w=$(( mw - id_w - cat_w - prio_w - stat_w - due_w - 8 ))
                (( title_w < 12 )) && title_w=12

                out_lines+=("${_UI_BOLD}  $(printf "%-${id_w}s %-${title_w}s %-${cat_w}s %-${prio_w}s %-${stat_w}s %-${due_w}s" \
                    "ID" "TITLE" "CATEGORY" "PRIORITY" "STATUS" "DUE")${_UI_RST}")

                local max_list=$(( body_rows - 1 ))
                (( max_list < 3 )) && max_list=3
                # Scroll so the selected row stays visible.
                local offset=0
                (( selected_idx >= max_list )) && offset=$(( selected_idx - max_list + 1 ))
                _UI_TASKS_OFFSET="$offset"
                local idx=0 shown=0 row id title priority status due_label cat_name prefix line_body due_col
                for row in "${_UI_TASK_ROWS[@]}"; do
                    if (( idx < offset )); then idx=$(( idx + 1 )); continue; fi
                    (( shown >= max_list )) && break
                    IFS=$'\x1f' read -r id title priority status due_label cat_name <<< "$row"
                    _tg_ui_truncv title "$title" "$title_w"
                    _tg_ui_truncv cat_name "$cat_name" "$cat_w"
                    _tg_ui_truncv due_col "$due_label" "$due_w"
                    printf -v due_col "%-${due_w}s" "$due_col"
                    if (( idx == selected_idx )); then
                        prefix="${_UI_GREEN}▸ ${_UI_RST}"
                    else
                        prefix="  "
                    fi
                    printf -v line_body "%-${id_w}s %-${title_w}s %-${cat_w}s %-${prio_w}s %-${stat_w}s " \
                        "$id" "$title" "$cat_name" "$priority" "$status"
                    if [[ "$status" == "completed" || "$status" == "cancelled" ]]; then
                        out_lines+=("${prefix}${_UI_DIM}${line_body}${due_col}${_UI_RST}")
                        idx=$(( idx + 1 )); shown=$(( shown + 1 ))
                        continue
                    fi
                    if [[ "$due_label" == "Overdue" ]]; then
                        line_body+="${_UI_RED}${due_col}${_UI_RST}"
                    else
                        line_body+="$due_col"
                    fi
                    if (( idx == selected_idx )); then
                        local sel_line
                        _tg_ui_selrowv sel_line "${prefix}${line_body}" "$mw"
                        out_lines+=("$sel_line")
                    else
                        out_lines+=("${prefix}${line_body}")
                    fi
                    idx=$(( idx + 1 )); shown=$(( shown + 1 ))
                done
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" \
                "j/k Move|Space Focus|S Stop|g/G Top/Bottom|x Done/Reopen|i Start|a Add|e Edit|d Delete|v All/Active|/ Search|q Back" out_lines
            ;;
        3)
            _UI_PANEL_TITLE="Focus Mode"
            local fstate="${_FOCUS_STATE}" fcol="$_UI_DIM" fsecs="$_FOCUS_REMAINING_SEC" ftotal=$(( _FOCUS_SESSION_MIN * 60 ))
            local flabel
            if [[ "$_BREAK_ACTIVE" == "true" ]]; then
                fstate="${_BR_KIND} break"; fcol="$_UI_CYAN"; fsecs="$_BR_REMAINING"; ftotal=$(( _BR_MIN * 60 ))
            else
                [[ "$_FOCUS_STATE" == "running" ]] && fcol="$_UI_GREEN"
                [[ "$_FOCUS_STATE" == "paused" ]] && fcol="$_UI_YELLOW"
                [[ "$_FOCUS_STATE" == "idle" ]] && fstate="ready"
            fi
            (( fsecs < 0 )) && fsecs=0
            printf -v flabel '%02d:%02d' "$(( fsecs / 60 ))" "$(( fsecs % 60 ))"
            local -a big=()
            _tg_ui_bigclockv big "$flabel"
            local fpct=0
            if (( ftotal > 0 )); then
                fpct=$(( 100 * (ftotal - fsecs) / ftotal ))
            fi
            local fbar bw=$(( mw - 30 ))
            (( bw > 50 )) && bw=50
            (( bw < 10 )) && bw=10
            _tg_ui_barv fbar "$fpct" "$bw"
            out_lines+=("")
            out_lines+=("    ${_UI_BOLD}${fcol}${big[0]}${_UI_RST}")
            out_lines+=("    ${_UI_BOLD}${fcol}${big[1]}${_UI_RST}   ${fcol}● ${fstate^^}${_UI_RST}")
            out_lines+=("    ${_UI_BOLD}${fcol}${big[2]}${_UI_RST}")
            out_lines+=("    ${fbar} ${_UI_DIM}${fpct}%${_UI_RST}")
            out_lines+=("")
            local focus_rule
            _tg_ui_rulev focus_rule "─" "$(( mw - 4 ))"
            out_lines+=("  ${_UI_BORDER}${focus_rule}${_UI_RST}")
            out_lines+=("")
            local ftarget
            _tg_ui_truncv ftarget "$(_tg_ui_focus_target_title)" "$(( mw - 14 ))"
            out_lines+=("  ${_UI_DIM}Task     ${_UI_RST}${_UI_WHITE}${ftarget}${_UI_RST}")
            if [[ "$_FOCUS_STATE" != "idle" && -n "$_FOCUS_TASK_ID" && "$_FOCUS_TASK_ID" != "${_FOCUS_SESSION_TASK_ID:-}" ]]; then
                local fnext
                _tg_ui_truncv fnext "$_FOCUS_TASK_TITLE" "$(( mw - 14 ))"
                out_lines+=("  ${_UI_DIM}Next     ${_UI_RST}${fnext}")
            fi
            local pline="  ${_UI_DIM}Presets  ${_UI_RST}" pl pname pmin
            while IFS= read -r pl; do
                pname="${pl%%:*}"; pmin="${pl#*:}"
                if (( pmin == _FOCUS_PLANNED_MIN )); then
                    pline+="${_UI_ACCENT_BG} ${pname} ${pmin}m ${_UI_RST} "
                else
                    pline+="${_UI_DIM}[${_UI_RST}${pname} ${pmin}m${_UI_DIM}]${_UI_RST} "
                fi
            done < <(tg_focus_presets)
            if [[ "$_FOCUS_STATE" != "idle" && "$_FOCUS_PLANNED_MIN" != "$_FOCUS_SESSION_MIN" ]]; then
                pline+=" ${_UI_DIM}(next: ${_FOCUS_PLANNED_MIN}m)${_UI_RST}"
            fi
            out_lines+=("$pline")
            local auto_txt="auto after session"
            [[ "${TG_AUTO_BREAK:-true}" != "true" ]] && auto_txt="manual (press b)"
            out_lines+=("  ${_UI_DIM}Breaks   ${_UI_RST}short ${TG_BREAK_MINUTES:-10}m · long ${TG_LONG_BREAK_MINUTES:-20}m every ${TG_LONG_BREAK_EVERY:-4} sessions · ${auto_txt}")
            local snd="on (session & break end)"
            [[ "${TG_SOUND_ENABLED:-true}" != "true" ]] && snd="off"
            out_lines+=("  ${_UI_DIM}Sound    ${_UI_RST}${snd}")
            out_lines+=("")
            out_lines+=("  ${_UI_BOLD}Recent sessions${_UI_RST}")
            if [[ "$_DB_ONLINE" == "true" ]]; then
                _tg_ui_cached "focus_hist" 5 _tg_ui_q_focus_history
                if [[ -n "$_UI_CACHE_OUT" ]]; then
                    local sid stask splan sact sstat sstart scol st_trunc
                    local task_w=$(( mw - 42 ))
                    (( task_w < 14 )) && task_w=14
                    (( task_w > 34 )) && task_w=34
                    while IFS=$'\x1f' read -r sid stask splan sact sstat sstart; do
                        [[ -z "$sid" ]] && continue
                        scol="$_UI_DIM"
                        [[ "$sstat" == "completed" ]] && scol="$_UI_GREEN"
                        [[ "$sstat" == "running" ]] && scol="$_UI_CYAN"
                        [[ "$sstat" == "interrupted" || "$sstat" == "stopped" ]] && scol="$_UI_YELLOW"
                        _tg_ui_truncv st_trunc "$stask" "$task_w"
                        out_lines+=("  ${_UI_DIM}#${sid}${_UI_RST}  $(printf "%-${task_w}s" "$st_trunc")  ${_UI_DIM}${splan}/${sact}${_UI_RST}  ${scol}${sstat}${_UI_RST}  ${_UI_DIM}${sstart}${_UI_RST}")
                    done <<< "$_UI_CACHE_OUT"
                else
                    out_lines+=("  ${_UI_DIM}No focus sessions yet.${_UI_RST}")
                fi
            else
                out_lines+=("  ${_UI_YELLOW}Database offline.${_UI_RST}")
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" \
                "Space Start/Pause/Skip break|S Stop|n Set time|+/- 5m|</> 1m|p Preset|b Break|B Long break|t Task|q Back" out_lines
            ;;
        4)
            _UI_PANEL_TITLE="System Monitor ${_UI_DIM}live"
            out_lines+=("  CPU Usage    : $(printf '%-14s' "${_SYS_CPU_PCT}%") $(_tg_ui_bar "$_SYS_CPU_PCT" 24 "${TG_CPU_THRESHOLD:-90}")")
            out_lines+=("  Memory Usage : $(printf '%-14s' "$_SYS_MEM_LABEL") $(_tg_ui_bar "$_SYS_MEM_PCT" 24 "${TG_MEMORY_THRESHOLD:-90}") (${_SYS_MEM_PCT}%)")
            out_lines+=("  Disk (/)     : $(printf '%-14s' "${_SYS_DISK_PCT}%") $(_tg_ui_bar "$_SYS_DISK_PCT" 24 "${TG_DISK_THRESHOLD:-85}") ${_SYS_DISK_LABEL:+(${_SYS_DISK_LABEL})}")
            out_lines+=("  Load Average : ${_SYS_LOAD}   |   Uptime: ${_SYS_UPTIME}")
            out_lines+=("  Network      : ${_SYS_NET_LABEL}")
            out_lines+=("")
            out_lines+=("${_UI_WHITE}Top Processes (by CPU):${_UI_RST}")
            local ps_limit=$(( body_rows - 12 ))
            (( ps_limit < 4 )) && ps_limit=4
            _tg_ui_cached "ps" 2 _tg_ui_q_processes "$ps_limit"
            local pline
            while IFS= read -r pline; do
                out_lines+=("  $(_tg_ui_truncate "$pline" "$((mw - 2))")")
            done <<< "$_UI_CACHE_OUT"
            _tg_ui_subscreen_footer "$mw" "$body_rows" "r Refresh|q Back|Q Quit" out_lines
            ;;
        5)
            _UI_PANEL_TITLE="AI Assistant ${_UI_DIM}Ollama"
            if [[ -n "${_UI_AI_TASK_STAGE:-}" ]]; then
                _UI_PANEL_TITLE="AI Assistant ${_UI_DIM}· Add a task"
                case "$_UI_AI_TASK_STAGE" in
                    input)
                        out_lines+=("" "  ${_UI_ACCENT}01  Describe the task${_UI_RST}")
                        out_lines+=("  ${_UI_DIM}You'll review the title and due date before anything is saved.${_UI_RST}")
                        # _tg_ui_ai_add_task places the input cursor on this row.
                        out_lines+=("  ${_UI_KEY}> ${_UI_RST}" "")
                        out_lines+=("  ${_UI_DIM}Try: Remind me tomorrow to update my GPU driver.${_UI_RST}")
                        _UI_HINT="Enter Draft|Blank Enter Cancel"
                        ;;
                    loading)
                        out_lines+=("" "  ${_UI_CYAN}Drafting your task…${_UI_RST}")
                        out_lines+=("  ${_UI_DIM}Nothing has been saved.${_UI_RST}")
                        ;;
                    confirm)
                        out_lines+=("" "  ${_UI_ACCENT}02  Review the draft${_UI_RST}   ${_UI_DIM}Not saved${_UI_RST}" "")
                        local part remaining="$_UI_AI_TASK_TITLE" field="Task"
                        local part_width split width_limit=$((mw - 10)) before_space value_color
                        (( width_limit > 64 )) && width_limit=64
                        # Wrap to available display columns rather than cutting
                        # all titles after the same number of characters.
                        while [[ -n "$remaining" ]]; do
                            split=${#remaining}
                            (( split > width_limit )) && split=$width_limit
                            part="${remaining:0:split}"
                            _tg_ui_widthv part_width "$part"
                            while (( part_width > width_limit )); do
                                split=$(( split - 1 ))
                                part="${remaining:0:split}"
                                _tg_ui_widthv part_width "$part"
                            done
                            if [[ "$split" -lt "${#remaining}" && "${remaining:split:1}" != " " && "$part" == *" "* ]]; then
                                before_space="${part% *}"
                                if (( ${#before_space} >= split / 2 )); then
                                    part="$before_space"
                                    split=${#part}
                                fi
                            fi
                            out_lines+=("  ${_UI_DIM}${field}${_UI_RST}  ${_UI_WHITE}${part}${_UI_RST}")
                            field="    "
                            remaining="${remaining:split}"
                            remaining="${remaining#"${remaining%%[! ]*}"}"
                        done
                        value_color="$_UI_DIM"
                        [[ -n "$_UI_AI_TASK_DUE" ]] && value_color="$_UI_CYAN"
                        out_lines+=("  ${_UI_DIM}Due ${_UI_RST}  ${value_color}${_UI_AI_TASK_DUE:-No due date}${_UI_RST}" "")
                        out_lines+=("  ${_UI_GREEN}[y]${_UI_RST} Save task    ${_UI_KEY}[Enter / Esc]${_UI_RST} Cancel")
                        _UI_HINT="y Save task|Enter/Esc Cancel"
                        ;;
                esac
                return 0
            fi
            _tg_ui_cached "ollama" 15 _tg_ui_q_ollama
            local ollama_status models_list loaded_list
            IFS=$'\x1f' read -r ollama_status models_list loaded_list <<< "$_UI_CACHE_OUT"
            local st_col="$_UI_GREEN"
            [[ "$ollama_status" != Online* ]] && st_col="$_UI_YELLOW"
            local cur_model="${TG_OLLAMA_MODEL:-auto}"
            local in_ram="" entry mname model_count=0 other_models=""
            local IFS_SAVE="$IFS"
            for mname in $models_list; do
                model_count=$(( model_count + 1 ))
                if [[ -z "$in_ram" ]]; then
                    IFS=','
                    for entry in $loaded_list; do
                        [[ "${entry%% *}" == "$mname" ]] && {
                            if [[ "$mname" == "$cur_model" || "$mname" == "${cur_model}:latest" || "$cur_model" == "auto" ]]; then
                                in_ram="${entry#* }"
                            fi
                        }
                    done
                    IFS="$IFS_SAVE"
                fi
                other_models+="${other_models:+, }${mname}"
            done
            IFS="$IFS_SAVE"
            local hdr="  ${st_col}● ${ollama_status:-unknown}${_UI_RST}  ${_UI_ACCENT}◆ ${cur_model}${_UI_RST}"
            if [[ -n "$in_ram" ]]; then
                hdr+="  ${_UI_YELLOW}● in RAM ${in_ram}${_UI_RST}"
            else
                hdr+="  ${_UI_DIM}○ not loaded${_UI_RST}"
            fi
            hdr+="  ${_UI_DIM}keeps ${TG_OLLAMA_KEEP_ALIVE:-5m}${_UI_RST}"
            out_lines+=("$hdr")
            if (( model_count > 1 )); then
                out_lines+=("  ${_UI_DIM}Models: ${other_models}${_UI_RST}")
            fi
            if [[ -n "${TG_OLLAMA_MODEL:-}" && -n "${models_list// /}" && " $models_list " != *" ${TG_OLLAMA_MODEL} "* && " $models_list " != *" ${TG_OLLAMA_MODEL}:latest "* ]]; then
                out_lines+=("  ${_UI_YELLOW}Configured model is not installed: ollama pull ${TG_OLLAMA_MODEL}${_UI_RST}")
            fi

            local ai_rule
            _tg_ui_rulev ai_rule "─" "$(( mw - 4 ))"
            out_lines+=("  ${_UI_BORDER}${ai_rule}${_UI_RST}")

            # Reserve 2 rows at the bottom of the panel for the divider + input box.
            local chat_rows=$(( body_rows - ${#out_lines[@]} - 2 ))
            (( chat_rows < 1 )) && chat_rows=1
            local -a chat_lines=()
            local hist_count=0
            if declare -p _UI_AI_HISTORY >/dev/null 2>&1; then
                hist_count=${#_UI_AI_HISTORY[@]}
            fi
            if (( hist_count > 0 )); then
                local hi hrole htext hline hwrapped hfmt wrap_w=$(( mw - 6 ))
                (( wrap_w < 20 )) && wrap_w=20
                for (( hi = 0; hi < hist_count; hi++ )); do
                    hrole="${_UI_AI_HISTORY[hi]%%$'\x1f'*}"
                    htext="${_UI_AI_HISTORY[hi]#*$'\x1f'}"
                    if [[ "$hrole" == "user" ]]; then
                        chat_lines+=("  ${_UI_BOLD}${_UI_ACCENT}You${_UI_RST}")
                        hwrapped="$(printf '%s\n' "$htext" | fold -s -w "$wrap_w")"
                        while IFS= read -r hline; do
                            chat_lines+=("  ${_UI_WHITE}${hline}${_UI_RST}")
                        done <<< "$hwrapped"
                    else
                        chat_lines+=("  ${_UI_BOLD}${_UI_CYAN}${cur_model}${_UI_RST}")
                        hwrapped="$(printf '%s\n' "$htext" | fold -s -w "$wrap_w")"
                        while IFS= read -r hline; do
                            _tg_ui_ai_format_linev hfmt "$hline"
                            chat_lines+=("  ${hfmt}")
                        done <<< "$hwrapped"
                    fi
                    chat_lines+=("")
                done
            elif [[ -n "${_UI_AI_LAST_REPLY:-}" ]]; then
                chat_lines+=("  ${_UI_BOLD}${_UI_CYAN}${cur_model}${_UI_RST}")
                local rline wrapped rfmt wrap_w=$(( mw - 6 ))
                (( wrap_w < 20 )) && wrap_w=20
                wrapped="$(printf '%s\n' "$_UI_AI_LAST_REPLY" | fold -s -w "$wrap_w")"
                while IFS= read -r rline; do
                    _tg_ui_ai_format_linev rfmt "$rline"
                    chat_lines+=("  ${rfmt}")
                done <<< "$wrapped"
                chat_lines+=("")
            fi
            if [[ "${_UI_AI_THINKING:-false}" == "true" ]]; then
                chat_lines+=("  ${_UI_BOLD}${_UI_CYAN}${TG_AI_MODEL:-$cur_model}${_UI_RST}")
                if [[ -n "${_UI_AI_STREAM_TEXT:-}" ]]; then
                    local sline swrapped sfmt swrap_w=$(( mw - 6 ))
                    (( swrap_w < 20 )) && swrap_w=20
                    swrapped="$(printf '%s\n' "$_UI_AI_STREAM_TEXT" | fold -s -w "$swrap_w")"
                    while IFS= read -r sline; do
                        _tg_ui_ai_format_linev sfmt "$sline"
                        chat_lines+=("  ${sfmt}")
                    done <<< "$swrapped"
                else
                    chat_lines+=("  ${_UI_DIM}Thinking…${_UI_RST}")
                fi
            fi

            if (( ${#chat_lines[@]} == 0 )); then
                out_lines+=("")
                out_lines+=("  ${_UI_DIM}Ask about your tasks, plan today, or draft a task to review.${_UI_RST}")
                out_lines+=("  ${_UI_KEY}p${_UI_RST} Ask   ${_UI_KEY}t${_UI_RST} Add a task   ${_UI_KEY}P${_UI_RST} Plan your day")
            else
                local max_scroll=0 start=0 ci
                if (( ${#chat_lines[@]} > chat_rows )); then
                    max_scroll=$(( ${#chat_lines[@]} - chat_rows ))
                fi
                (( _UI_AI_SCROLL > max_scroll )) && _UI_AI_SCROLL=$max_scroll
                (( _UI_AI_SCROLL < 0 )) && _UI_AI_SCROLL=0
                start=$(( max_scroll - _UI_AI_SCROLL ))
                for (( ci = start; ci < start + chat_rows && ci < ${#chat_lines[@]}; ci++ )); do
                    out_lines+=("${chat_lines[ci]}")
                done
            fi

            # Anchor the divider + composer at the bottom inside the panel.
            while (( ${#out_lines[@]} < body_rows - 2 )); do
                out_lines+=("")
            done
            out_lines+=("  ${_UI_BORDER}${ai_rule}${_UI_RST}")
            if [[ "${_UI_AI_CHAT_INPUT:-false}" == "true" ]]; then
                # _tg_ui_prompt_ai places the input cursor on this row.
                out_lines+=("  ${_UI_KEY}> ${_UI_RST}")
                _UI_HINT="Enter Send|Blank Enter Cancel"
            elif [[ "${_UI_AI_THINKING:-false}" == "true" ]]; then
                out_lines+=("  ${_UI_DIM}> Waiting for ${TG_AI_MODEL:-$cur_model}…${_UI_RST}")
                _UI_HINT="Waiting for local model..."
            elif (( _UI_AI_SCROLL > 0 )); then
                out_lines+=("  ${_UI_DIM}> Ask anything…  (↑ ${_UI_AI_SCROLL} lines above latest · j/k Scroll · Enter/p Ask)${_UI_RST}")
                _UI_HINT="j/k Scroll|Enter/p Ask|t Add AI task|P Plan my day|c Clear|q Back"
            else
                out_lines+=("  ${_UI_DIM}> Ask anything…  (Enter/p Ask · t Task · P Plan)${_UI_RST}")
                _UI_HINT="Enter/p Ask|t Add AI task|P Plan my day|j/k Scroll|m Switch model|L Load|U Unload|c Clear|q Back"
            fi
            _UI_AI_INPUT_ROW=$(( 3 + body_rows ))
            ;;
        6)
            _UI_PANEL_TITLE="Reports"
            if [[ "$_DB_ONLINE" != "true" ]]; then
                out_lines+=("${_UI_YELLOW}Database offline. Run: tg db check${_UI_RST}")
            else
                _tg_ui_cached "reports" 10 _tg_ui_q_reports
                local r_pend r_prog r_done r_over r_wk_done r_f_today r_f_week r_unack r_rem r_mood r_mood_avg r_wrote
                IFS=$'\x1f' read -r r_pend r_prog r_done r_over r_wk_done r_f_today r_f_week r_unack r_rem r_mood r_mood_avg r_wrote <<< "$_UI_CACHE_OUT"
                local goal=$(( ${TG_FOCUS_MINUTES:-50} * 4 ))
                local goal_pct=$(( ${r_f_today:-0} * 100 / goal ))
                out_lines+=("  Pending tasks           : ${r_pend:-0}")
                out_lines+=("  In-progress tasks       : ${r_prog:-0}")
                out_lines+=("  Completed (all time)    : ${r_done:-0}")
                out_lines+=("  Completed (last 7 days) : ${r_wk_done:-0}")
                out_lines+=("  Overdue active tasks    : ${r_over:-0}")
                out_lines+=("  Focus minutes (today)   : ${r_f_today:-0} min  $(_tg_ui_bar "$goal_pct" 20) goal ${goal}m")
                out_lines+=("  Focus minutes (7 days)  : ${r_f_week:-0} min")
                out_lines+=("  Unacknowledged alerts   : ${r_unack:-0}")
                out_lines+=("  Pending reminders       : ${r_rem:-0}")
                local r_mcol r_mlabel=""
                if [[ "${r_mood:-}" =~ ^[0-9]+$ ]]; then
                    _tg_ui_mood_colv r_mcol "$r_mood"
                    tg_diary_mood_label r_mlabel "$r_mood" 2>/dev/null
                    out_lines+=("  Mood (today)            : ${r_mcol}${r_mood}/10 ${r_mlabel}${_UI_RST}")
                else
                    out_lines+=("  Mood (today)            : ${_UI_DIM}not rated yet (press w to write today's diary)${_UI_RST}")
                fi
                if [[ "${r_mood_avg:--1}" =~ ^[0-9]+$ ]]; then
                    _tg_ui_mood_colv r_mcol $(( (r_mood_avg + 5) / 10 ))
                    out_lines+=("  Mood (7 days)           : ${r_mcol}avg $(( r_mood_avg / 10 )).$(( r_mood_avg % 10 ))/10${_UI_RST}  ${_UI_DIM}diary written ${r_wrote:-0} of 7 days${_UI_RST}")
                else
                    out_lines+=("  Mood (7 days)           : ${_UI_DIM}no moods yet, diary written ${r_wrote:-0} of 7 days${_UI_RST}")
                fi
                out_lines+=("")
                out_lines+=("${_UI_DIM}  Full reports: tg report daily | tg report weekly${_UI_RST}")
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" "r Refresh|q Back|Q Quit" out_lines
            ;;
        7)
            local cal_ym cal_day rule
            printf -v cal_ym '%04d-%02d' "$_UI_CAL_Y" "$_UI_CAL_M"
            _tg_ui_cal_selected_date cal_day
            if [[ "$_DB_ONLINE" == "true" ]] && declare -F tg_cal_tasks_rows >/dev/null 2>&1; then
                _tg_ui_cached "cal_${cal_ym}" 10 tg_cal_tasks_rows "$cal_ym"
                _tg_cal_load_rows "$_UI_CACHE_OUT"
            else
                _tg_cal_load_rows ""
            fi
            declare -gA _UI_CAL_MOOD=() _UI_CAL_NOTE=()
            if [[ "$_DB_ONLINE" == "true" ]] && declare -F tg_diary_month_moods >/dev/null 2>&1; then
                _tg_ui_cached "diarym_${cal_ym}" 30 tg_diary_month_moods "$cal_ym"
                local dm_line dm_ds dm_mood dm_has dm_first dm_d
                while IFS= read -r dm_line; do
                    [[ -z "$dm_line" ]] && continue
                    IFS=$'\x1f' read -r dm_ds dm_mood dm_has dm_first <<< "$dm_line"
                    [[ "$dm_ds" =~ ^[0-9]{4}-[0-9]{2}-([0-9]{2})$ ]] || continue
                    dm_d=$(( 10#${BASH_REMATCH[1]} ))
                    [[ -n "$dm_mood" ]] && _UI_CAL_MOOD[$dm_d]="$dm_mood"
                    [[ "$dm_has" == "1" ]] && _UI_CAL_NOTE[$dm_d]="${dm_first:- }"
                done <<< "$_UI_CACHE_OUT"
            fi

            local wd
            _tg_cal_weekday wd "$_UI_CAL_Y" "$_UI_CAL_M" "$_UI_CAL_D"
            local -a wd_names=(Sunday Monday Tuesday Wednesday Thursday Friday Saturday)
            _UI_PANEL_TITLE="Calendar ${_TG_CAL_MONTHS[_UI_CAL_M - 1]} ${_UI_CAL_Y} ${_UI_DIM}· ${wd_names[wd]} ${_UI_CAL_D}"
            if _tg_ui_cal_big "$mw" "$body_rows" out_lines; then
                _tg_ui_subscreen_footer "$mw" "$body_rows" \
                    "h/l Day|j/k Week|[/] Month|t Today|a Add task|w Diary|r Refresh|q Back" out_lines
                return 0
            fi
            local -a grid=() day_lines=()
            tg_cal_grid_lines "$_UI_CAL_Y" "$_UI_CAL_M" "$_UI_CAL_D" grid
            grid+=("")
            grid+=("${_UI_DIM} • due  ${_UI_RED}!${_UI_DIM} overdue  ${_UI_GREEN_SOFT}✓${_UI_DIM} done${_UI_RST}")

            local gw=$TG_CAL_GRID_WIDTH
            local day_head="${_UI_TITLE}Due ${cal_day}${_UI_RST}"
            if [[ "$_DB_ONLINE" != "true" ]]; then
                day_lines=("${_UI_YELLOW}Database offline; deadlines unavailable.${_UI_RST}")
            fi

            local cell_l i
            if (( mw >= gw + 3 + 30 )); then
                # Side by side: grid | tasks of the selected day
                local rw=$(( mw - gw - 3 ))
                [[ "$_DB_ONLINE" == "true" ]] && tg_cal_day_lines "$cal_day" "$rw" day_lines
                day_lines=("$day_head" "" "${day_lines[@]}")
                local nrows=${#grid[@]}
                (( ${#day_lines[@]} > nrows )) && nrows=${#day_lines[@]}
                local max_rows=$body_rows
                (( nrows > max_rows )) && nrows=$max_rows
                for (( i = 0; i < nrows; i++ )); do
                    _tg_ui_padv cell_l "${grid[i]:-}" "$gw"
                    # day lines are already sized to rw by tg_cal_day_lines
                    out_lines+=("${cell_l} ${_UI_BORDER}│${_UI_RST} ${day_lines[i]:-}")
                done
            else
                out_lines+=("${grid[@]}")
                out_lines+=("$day_head")
                [[ "$_DB_ONLINE" == "true" ]] && tg_cal_day_lines "$cal_day" "$mw" day_lines
                local room=$(( body_rows - ${#out_lines[@]} ))
                for (( i = 0; i < ${#day_lines[@]} && i < room; i++ )); do
                    out_lines+=("${day_lines[i]}")
                done
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" \
                "h/l Day|j/k Week|[/] Month|t Today|a Add task|w Diary|r Refresh|q Back" out_lines
            ;;
        8)
            _tg_ui_render_diary "$mw" "$body_rows" out_lines
            ;;
        A)
            _UI_PANEL_TITLE="Alerts"
            local cpu_t="${TG_CPU_THRESHOLD:-90}" mem_t="${TG_MEMORY_THRESHOLD:-90}" disk_t="${TG_DISK_THRESHOLD:-85}"
            local dl_warn="${TG_DEADLINE_WARN_HOURS:-2}"
            local cpu_col="$_UI_GREEN" cpu_lbl="OK" mem_col="$_UI_GREEN" mem_lbl="OK" disk_col="$_UI_GREEN" disk_lbl="OK"
            (( _SYS_CPU_PCT >= cpu_t )) && { cpu_col="$_UI_RED"; cpu_lbl="ALERT"; }
            (( _SYS_MEM_PCT >= mem_t )) && { mem_col="$_UI_RED"; mem_lbl="ALERT"; }
            (( _SYS_DISK_PCT >= disk_t )) && { disk_col="$_UI_RED"; disk_lbl="ALERT"; }

            local alerts_line
            if (( mw >= 108 )); then
                local c_bar m_bar d_bar
                _tg_ui_barv c_bar "$_SYS_CPU_PCT" 8 "$cpu_t"
                _tg_ui_barv m_bar "$_SYS_MEM_PCT" 8 "$mem_t"
                _tg_ui_barv d_bar "$_SYS_DISK_PCT" 8 "$disk_t"
                alerts_line="  ${_UI_DIM}CPU${_UI_RST} ${_SYS_CPU_PCT}%/${cpu_t}% ${c_bar} ${cpu_col}● ${cpu_lbl}${_UI_RST}   ${_UI_DIM}Mem${_UI_RST} ${_SYS_MEM_PCT}%/${mem_t}% ${m_bar} ${mem_col}● ${mem_lbl}${_UI_RST}   ${_UI_DIM}Disk${_UI_RST} ${_SYS_DISK_PCT}%/${disk_t}% ${d_bar} ${disk_col}● ${disk_lbl}${_UI_RST}"
            else
                alerts_line="  ${_UI_DIM}CPU${_UI_RST} ${_SYS_CPU_PCT}%/${cpu_t}% ${cpu_col}● ${cpu_lbl}${_UI_RST}  ${_UI_DIM}·  Mem${_UI_RST} ${_SYS_MEM_PCT}%/${mem_t}% ${mem_col}● ${mem_lbl}${_UI_RST}  ${_UI_DIM}·  Disk${_UI_RST} ${_SYS_DISK_PCT}%/${disk_t}% ${disk_col}● ${disk_lbl}${_UI_RST}"
            fi
            out_lines+=("$alerts_line")
            local notify_txt="off"
            [[ "${TG_NOTIFICATION_ENABLED:-true}" == "true" ]] && notify_txt="on"
            out_lines+=("  ${_UI_DIM}Cooldown ${TG_ALERT_COOLDOWN_MINUTES:-30}m · Desktop notify ${notify_txt} · Deadline warn ${dl_warn}h before${_UI_RST}")
            local alerts_rule
            _tg_ui_rulev alerts_rule "─" "$(( mw - 4 ))"
            out_lines+=("  ${_UI_BORDER}${alerts_rule}${_UI_RST}")
            out_lines+=("")
            if [[ "$_DB_ONLINE" == "true" ]]; then
                _tg_ui_cached "alerts" 5 _tg_ui_q_alerts
                local alert_total=0 alert_unacked=0
                local aid asev amsg acreated aack
                if [[ -n "$_UI_CACHE_OUT" ]]; then
                    while IFS=$'\x1f' read -r aid asev amsg acreated aack; do
                        [[ -z "$aid" ]] && continue
                        alert_total=$(( alert_total + 1 ))
                        [[ -z "$aack" ]] && alert_unacked=$(( alert_unacked + 1 ))
                    done <<< "$_UI_CACHE_OUT"
                fi
                out_lines+=("  ${_UI_BOLD}Recent alerts${_UI_RST}  ${_UI_DIM}${alert_total} shown · ${alert_unacked} unacknowledged${_UI_RST}")
                if (( alert_total > 0 )); then
                    local acol amsg_trunc msg_w=$(( mw - 38 ))
                    (( msg_w < 16 )) && msg_w=16
                    out_lines+=("  ${_UI_DIM}$(printf '%-4s  %-8s  %-'$msg_w's  %-11s  %s' "ID" "LEVEL" "MESSAGE" "TIME" "STATUS")${_UI_RST}")
                    while IFS=$'\x1f' read -r aid asev amsg acreated aack; do
                        [[ -z "$aid" ]] && continue
                        acol="$_UI_CYAN"
                        [[ "$asev" == "warning" || "$asev" == "medium" ]] && acol="$_UI_YELLOW"
                        [[ "$asev" == "critical" || "$asev" == "high" || "$asev" == "error" ]] && acol="$_UI_RED"
                        _tg_ui_truncv amsg_trunc "$amsg" "$msg_w"
                        local ast_txt="open"
                        [[ -n "$aack" ]] && ast_txt="ack"
                        out_lines+=("  ${_UI_DIM}$(printf '#%-3s' "$aid")${_UI_RST}  ${acol}$(printf '%-8s' "$asev")${_UI_RST}  $(printf "%-${msg_w}s" "$amsg_trunc")  ${_UI_DIM}${acreated}  ${ast_txt}${_UI_RST}")
                    done <<< "$_UI_CACHE_OUT"
                else
                    out_lines+=("  ${_UI_DIM}No recent alerts.${_UI_RST}")
                    out_lines+=("  ${_UI_DIM}Watches CPU ≥${cpu_t}%, memory ≥${mem_t}%, disk ≥${disk_t}%, and deadlines ${dl_warn}h ahead.${_UI_RST}")
                    out_lines+=("  ${_UI_DIM}Press ${_UI_KEY}c${_UI_DIM} to check now, or run 'tg alerts enable' for periodic checks.${_UI_RST}")
                fi
            else
                out_lines+=("  ${_UI_BOLD}Recent alerts${_UI_RST}")
                out_lines+=("  ${_UI_YELLOW}Database offline. Run: tg db check${_UI_RST}")
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" "c Run check now|k Acknowledge all|r Refresh|q Back" out_lines
            ;;
        *)
            _UI_PANEL_TITLE="Help"
            if (( mw >= 96 )); then
                local col_w=$(( (mw - 6) / 2 ))
                local -a hl=() hr=()
                hl+=(
                    "  ${_UI_BOLD}Navigation${_UI_RST}"
                    "  ${_UI_KEY}1-8, A   ${_UI_RST} Switch screen"
                    "  ${_UI_KEY}Tab      ${_UI_RST} Cycle screens"
                    "  ${_UI_KEY}j/k ↑/↓  ${_UI_RST} Move or scroll"
                    "  ${_UI_KEY}g / G    ${_UI_RST} First / last task"
                    "  ${_UI_KEY}q / Esc  ${_UI_RST} Back (quit on Dashboard)"
                    ""
                    "  ${_UI_BOLD}Focus ${_UI_DIM}3 · task under ▸${_UI_RST}"
                    "  ${_UI_KEY}Space / f${_UI_RST} Start, pause, or skip break"
                    "  ${_UI_KEY}S        ${_UI_RST} Stop & save session"
                    "  ${_UI_KEY}n        ${_UI_RST} Set length (1-600m, 1h30, preset)"
                    "  ${_UI_KEY}+/- </>  ${_UI_RST} Length ±5 / ±1 min"
                    "  ${_UI_KEY}p / t    ${_UI_RST} Next preset / pick task"
                    "  ${_UI_KEY}b / B    ${_UI_RST} Short / long break"
                    ""
                    "  ${_UI_BOLD}AI ${_UI_DIM}5${_UI_RST}"
                    "  ${_UI_KEY}Enter / p${_UI_RST} Ask (streams inline)"
                    "  ${_UI_KEY}P        ${_UI_RST} Plan my day"
                    "  ${_UI_KEY}t        ${_UI_RST} Draft a task (review first)"
                    "  ${_UI_KEY}j/k      ${_UI_RST} Scroll chat history"
                    "  ${_UI_KEY}m / c    ${_UI_RST} Switch model / clear chat"
                    "  ${_UI_KEY}L / U    ${_UI_RST} Load / unload model RAM"
                )
                hr+=(
                    "  ${_UI_BOLD}Tasks ${_UI_DIM}2${_UI_RST}"
                    "  ${_UI_KEY}x / Enter${_UI_RST} Complete or reopen"
                    "  ${_UI_KEY}i        ${_UI_RST} Mark in progress"
                    "  ${_UI_KEY}a / e / d${_UI_RST} Add, edit, delete (confirm)"
                    "  ${_UI_KEY}v / /    ${_UI_RST} All vs active / search"
                    ""
                    "  ${_UI_BOLD}Calendar ${_UI_DIM}7${_UI_RST}"
                    "  ${_UI_KEY}h/l ←/→  ${_UI_RST} Prev/next day   ${_UI_KEY}j/k ↑/↓${_UI_RST} Prev/next week"
                    "  ${_UI_KEY}[ / ]    ${_UI_RST} Previous / next month"
                    "  ${_UI_KEY}t / a / w${_UI_RST} Today, add due, diary that day"
                    ""
                    "  ${_UI_BOLD}Diary ${_UI_DIM}8${_UI_RST}"
                    "  ${_UI_KEY}w        ${_UI_RST} Write today (editor, mood 1-10)"
                    "  ${_UI_KEY}e / m / d${_UI_RST} Edit, mood, delete"
                    "  ${_UI_KEY}J/K / / E${_UI_RST} Scroll, search, export MD"
                    ""
                    "  ${_UI_BOLD}Commands ${_UI_DIM}:${_UI_RST}"
                    "  ${_UI_DIM}:task add|done|start|reopen|delete <id>${_UI_RST}"
                    "  ${_UI_DIM}:focus start [min]|stop|preset|break [long]|skip${_UI_RST}"
                    "  ${_UI_DIM}:theme <default|nord|gruvbox|mono>${_UI_RST}"
                    "  ${_UI_DIM}:ai load|unload|use <model>${_UI_RST}"
                    "  ${_UI_DIM}:tasks :focus :system :ai :reports :calendar [YYYY-MM]${_UI_RST}"
                    "  ${_UI_DIM}:diary [DATE|search|export] :alerts :help :q${_UI_RST}"
                )
                local hrows=${#hl[@]} hi hlp
                (( ${#hr[@]} > hrows )) && hrows=${#hr[@]}
                for (( hi = 0; hi < hrows; hi++ )); do
                    _tg_ui_padv hlp "${hl[hi]:-}" "$col_w"
                    out_lines+=("${hlp}  ${hr[hi]:-}")
                done
                out_lines+=("  ${_UI_KEY}Mouse${_UI_RST} Click/wheel   ${_UI_KEY}r${_UI_RST} Refresh   ${_UI_KEY}T${_UI_RST} Theme (${TG_UI_THEME:-default})   ${_UI_KEY}Q/Ctrl+C${_UI_RST} Quit ${_UI_DIM}(focus keeps running)${_UI_RST}")
            else
                out_lines+=(
                    "  ${_UI_BOLD}Navigation${_UI_RST}"
                    "  ${_UI_KEY}1-8, A   ${_UI_RST} Switch screen   ${_UI_KEY}Tab${_UI_RST} Next   ${_UI_KEY}q/Esc${_UI_RST} Back"
                    "  ${_UI_KEY}j/k ↑/↓  ${_UI_RST} Move or scroll  ${_UI_KEY}g/G${_UI_RST} First/last"
                    "  ${_UI_BOLD}Tasks ${_UI_DIM}2${_UI_RST}"
                    "  ${_UI_KEY}x/Enter  ${_UI_RST} Done/reopen   ${_UI_KEY}i${_UI_RST} Start   ${_UI_KEY}a/e/d${_UI_RST} Add/edit/del"
                    "  ${_UI_KEY}v / /    ${_UI_RST} All vs active / search"
                    "  ${_UI_BOLD}Focus ${_UI_DIM}3${_UI_RST}"
                    "  ${_UI_KEY}Space/f  ${_UI_RST} Start/pause/skip   ${_UI_KEY}S${_UI_RST} Stop   ${_UI_KEY}n${_UI_RST} Length"
                    "  ${_UI_KEY}+/- </>  ${_UI_RST} ±5 / ±1m   ${_UI_KEY}p${_UI_RST} Preset   ${_UI_KEY}t${_UI_RST} Task   ${_UI_KEY}b/B${_UI_RST} Break"
                    "  ${_UI_BOLD}Calendar ${_UI_DIM}7${_UI_RST}  ${_UI_KEY}h/l j/k${_UI_RST} Day/week  ${_UI_KEY}[/]${_UI_RST} Month  ${_UI_KEY}t/a/w${_UI_RST} Today/add/diary"
                    "  ${_UI_BOLD}Diary ${_UI_DIM}8${_UI_RST}     ${_UI_KEY}w${_UI_RST} Write  ${_UI_KEY}e/m/d${_UI_RST} Edit/mood/del  ${_UI_KEY}J/K / E${_UI_RST} Scroll/find/export"
                    "  ${_UI_BOLD}AI ${_UI_DIM}5${_UI_RST}        ${_UI_KEY}Enter/p${_UI_RST} Ask  ${_UI_KEY}t${_UI_RST} Task  ${_UI_KEY}P${_UI_RST} Plan  ${_UI_KEY}m/c${_UI_RST} Model/clear  ${_UI_KEY}L/U${_UI_RST} RAM"
                    "  ${_UI_BOLD}Commands${_UI_RST}    ${_UI_DIM}:task :focus :theme :ai :tasks :calendar :diary :alerts :q${_UI_RST}"
                    "  ${_UI_BOLD}Other${_UI_RST}       ${_UI_KEY}r${_UI_RST} Refresh  ${_UI_KEY}T${_UI_RST} Theme (${TG_UI_THEME:-default})  ${_UI_KEY}Q${_UI_RST} Quit  ${_UI_DIM}Mouse supported${_UI_RST}"
                )
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" "Esc/q Back to Dashboard|T Next theme|Q Quit" out_lines
            ;;
    esac
}

# ---------------------------------------------------------------------------
# Full-window frame renderer
# ---------------------------------------------------------------------------

_tg_ui_render_screen() {
    local active_view="$1"
    local selected_idx="$2"
    local status_msg="${3:-}"
    local show_all="${4:-false}"
    local search_q="${5:-}"

    local rows cols
    _tg_ui_get_terminal_size rows cols
    # On a real terminal that is too small, say so instead of drawing a frame
    # that wraps. Piped output (tg dashboard --once | ...) keeps the full frame.
    if [[ -t 1 ]] && (( _UI_TERM_COLS < _UI_MIN_COLS || _UI_TERM_ROWS < _UI_MIN_ROWS )); then
        _tg_ui_render_too_small "$_UI_TERM_ROWS" "$_UI_TERM_COLS"
        return 0
    fi

    # Chrome: top border, tab bar, title separator, bottom border, status bar.
    local body_rows=$(( rows - 5 ))
    (( body_rows < 12 )) && body_rows=12
    local iw=$(( cols - 4 ))                 # full-width content
    local half_l=$(( (cols - 7) / 2 ))       # split content widths
    local gutter="" inset=0
    if (( cols >= 108 )); then
        half_l=$(( (cols - 7) * 54 / 100 ))
        gutter="  "
        inset=$(( 2 * ${#gutter} ))
    fi
    local half_r=$(( cols - 7 - half_l ))

    _UI_FRAME="${_UI_FRAME_PREFIX:-}"
    _UI_HINT=""
    _UI_PANEL_TITLE=""
    _UI_TASKS_Y1=0
    _UI_TASKS_Y2=0
    _UI_TASKS_X2=0

    # --- Top border with app name, clock and database badge ---
    local now_str db_badge db_plain
    printf -v now_str '%(%a %d %b  %H:%M:%S)T' -1
    if [[ "$_DB_ONLINE" == "true" ]]; then
        if [[ "${_DB_ACTIVE_BACKEND:-postgres}" == "sqlite" ]]; then
            db_badge="${_UI_CYAN}● SQLite${_UI_RST}"; db_plain="● SQLite"
        else
            db_badge="${_UI_GREEN}● PostgreSQL${_UI_RST}"; db_plain="● PostgreSQL"
        fi
    else
        db_badge="${_UI_YELLOW}● Offline${_UI_RST}"; db_plain="● Offline"
    fi
    local brand="◆ Terminal Guardian"
    local brand_w right_w fill
    _tg_ui_widthv brand_w "╭─ ${brand} "
    _tg_ui_widthv right_w " ${now_str}  ${db_plain} ─╮"
    fill=$(( cols - brand_w - right_w ))
    if (( fill < 1 )); then
        printf -v now_str '%(%H:%M)T' -1
        _tg_ui_widthv right_w " ${now_str}  ${db_plain} ─╮"
        fill=$(( cols - brand_w - right_w ))
        (( fill < 1 )) && fill=1
    fi
    local rule
    _tg_ui_rulev rule "─" "$fill"
    _UI_FRAME+="${_UI_BORDER}╭─ ${_UI_RST}${_UI_ACCENT}${brand}${_UI_RST} ${_UI_BORDER}${rule}${_UI_RST} ${_UI_DIM}${now_str}${_UI_RST}  ${db_badge} ${_UI_BORDER}─╮${_UI_RST}"$'\033[K\n'

    # --- Tab bar (focus timer on the right while a session is active) ---
    local tab_right="" tab_right_plain=""
    if [[ "$_BREAK_ACTIVE" == "true" ]]; then
        local btxt
        printf -v btxt '☕ %02d:%02d' "$(( _BR_REMAINING / 60 ))" "$(( _BR_REMAINING % 60 ))"
        tab_right_plain="$btxt"
        tab_right="${_UI_CYAN}${btxt}${_UI_RST}"
    elif [[ "$_FOCUS_STATE" != "idle" ]]; then
        local fsecs="$_FOCUS_REMAINING_SEC" ftxt
        (( fsecs < 0 )) && fsecs=0
        printf -v ftxt '⏱ %02d:%02d' "$(( fsecs / 60 ))" "$(( fsecs % 60 ))"
        tab_right_plain="$ftxt"
        if [[ "$_FOCUS_STATE" == "running" ]]; then
            tab_right="${_UI_GREEN}${ftxt}${_UI_RST}"
        else
            tab_right="${_UI_YELLOW}${ftxt}${_UI_RST}"
        fi
    fi
    local tabs
    _tg_ui_build_tabbar tabs "$iw" "$active_view" "$tab_right" "$tab_right_plain"
    _tg_ui_row1 "$tabs" "$iw"

    local seg_l seg_r seg i
    if [[ "$active_view" == "1" ]]; then
        # Body = top (tasks | system), mid (focus | ai), bottom (activity),
        # with two titled separators inside the body.
        local content=$(( body_rows - 2 ))
        local mid_rows=3
        local act_rows=$(( content / 4 ))
        (( act_rows < 3 )) && act_rows=3
        local top_rows=$(( content - mid_rows - act_rows ))
        # The top panels never need more than _UI_TOP_MAX_ROWS (system panel
        # with 8 processes; at most 10 tasks are loaded). On tall terminals
        # give the leftover rows to Recent Activity instead of blank space.
        if (( top_rows > _UI_TOP_MAX_ROWS )); then
            act_rows=$(( act_rows + top_rows - _UI_TOP_MAX_ROWS ))
            top_rows=$_UI_TOP_MAX_ROWS
        fi
        (( top_rows < 5 )) && top_rows=5

        local -a t_lines=() s_lines=() f_lines=() a_lines=() act_lines=()
        _tg_ui_build_tasks_panel "$(( half_l - inset ))" "$top_rows" "$selected_idx" t_lines
        _tg_ui_build_system_panel "$(( half_r - inset ))" "$top_rows" s_lines
        # Give unused rows to Recent Activity rather than adding a blank gap.
        local top_used=${#t_lines[@]}
        (( top_used < ${#s_lines[@]} )) && top_used=${#s_lines[@]}
        (( top_used < 5 )) && top_used=5
        if (( top_used < top_rows )); then
            act_rows=$(( act_rows + top_rows - top_used ))
            top_rows=$top_used
        fi
        _tg_ui_build_focus_panel "$(( half_l - inset ))" f_lines
        _tg_ui_build_ai_panel "$(( half_r - inset ))" a_lines
        _tg_ui_build_activity_panel "$(( iw - inset ))" "$act_rows" act_lines

        _tg_ui_titled_segv seg_l "$(( half_l + 2 ))" "$_UI_PT_TASKS"
        _tg_ui_titled_segv seg_r "$(( half_r + 2 ))" "$_UI_PT_SYSTEM"
        _UI_FRAME+="${_UI_BORDER}├${seg_l}${_UI_BORDER}┬${seg_r}${_UI_BORDER}┤${_UI_RST}"$'\033[K\n'
        for (( i = 0; i < top_rows; i++ )); do
            _tg_ui_row2 "${t_lines[i]:-}" "${s_lines[i]:-}" "$half_l" "$half_r" "$gutter"
        done

        _tg_ui_titled_segv seg_l "$(( half_l + 2 ))" "$_UI_PT_FOCUS"
        _tg_ui_titled_segv seg_r "$(( half_r + 2 ))" "$_UI_PT_AI"
        _UI_FRAME+="${_UI_BORDER}├${seg_l}${_UI_BORDER}┼${seg_r}${_UI_BORDER}┤${_UI_RST}"$'\033[K\n'
        for (( i = 0; i < mid_rows; i++ )); do
            _tg_ui_row2 "${f_lines[i]:-}" "${a_lines[i]:-}" "$half_l" "$half_r" "$gutter"
        done

        _tg_ui_titled_segv seg_l "$(( half_l + 2 ))" "$_UI_PT_ACTIVITY"
        _tg_ui_titled_segv seg_r "$(( half_r + 2 ))" ""
        _UI_FRAME+="${_UI_BORDER}├${seg_l}${_UI_BORDER}┴${seg_r}${_UI_BORDER}┤${_UI_RST}"$'\033[K\n'
        for (( i = 0; i < act_rows; i++ )); do
            _tg_ui_row1 "${act_lines[i]:-}" "$iw" "$gutter"
        done
        _UI_TASKS_Y1=4
        _UI_TASKS_Y2=$(( 3 + top_rows ))
        _UI_TASKS_X2=$(( 3 + half_l ))
        _UI_HINT="j/k Move|x Done|a Add|e Edit|i Start|d Delete|Space Focus|: Command|T Theme|? Help|Q Quit"
    else
        local -a main_lines=()
        _tg_ui_render_subscreen "$active_view" "$iw" "$body_rows" "$selected_idx" "$show_all" "$search_q" main_lines
        if [[ "$active_view" == "2" ]]; then
            _UI_TASKS_Y1=5
            _UI_TASKS_Y2=$(( 3 + body_rows ))
            _UI_TASKS_X2=$(( cols - 1 ))
        fi
        _tg_ui_titled_segv seg "$(( cols - 2 ))" "$_UI_PANEL_TITLE"
        _UI_FRAME+="${_UI_BORDER}├${seg}${_UI_BORDER}┤${_UI_RST}"$'\033[K\n'
        for (( i = 0; i < body_rows; i++ )); do
            _tg_ui_row1 "${main_lines[i]:-}" "$iw"
        done
    fi

    _tg_ui_rulev rule "─" "$(( cols - 2 ))"
    _UI_FRAME+="${_UI_BORDER}╰${rule}╯${_UI_RST}"$'\033[K\n'

    # --- Status bar: mode badge, message or key hints, model on the right ---
    local mode=" NORMAL " right_txt right_len body_w body
    [[ -n "$status_msg" ]] && mode=" INFO "
    local model="${TG_OLLAMA_MODEL:-auto}" model_w
    # Reserve most of the footer for useful shortcuts, even with a long model alias.
    _tg_ui_truncv model "$model" "$(( cols / 4 ))"
    _tg_ui_widthv model_w "$model"
    right_txt="${_UI_DIM}◆ ${model}${_UI_RST} "
    right_len=$(( model_w + 3 ))
    body_w=$(( cols - ${#mode} - 2 - right_len ))
    if [[ -n "$status_msg" ]]; then
        local m="${status_msg//$'\n'/ }"
        _tg_ui_truncv m "$m" "$body_w"
        body="${_UI_GREEN}${m}${_UI_RST}"
    else
        _tg_ui_hintv body "$_UI_HINT" "$body_w"
    fi
    _tg_ui_padv body "$body" "$body_w"
    _UI_FRAME+="${_UI_ACCENT_BG}${mode}${_UI_RST} ${body} ${right_txt}"$'\033[K'
    if [[ ! -t 1 ]]; then
        _UI_FRAME+=$'\n'
    fi
    printf '%s%s' "$_UI_FRAME" "${_UI_FRAME_SUFFIX:-}"
    _UI_FRAME=""
    return 0
}

# ---------------------------------------------------------------------------
# Interactive actions & command mode
# ---------------------------------------------------------------------------

_UI_STTY_SAVED=""

# Read a line on the status line, or at an explicit screen position.
#   _tg_ui_prompt <var_name> <label> [cursor_position]
_tg_ui_prompt() {
    local -n _reply=$1
    local label="$2" cursor_position="${3:-}" scroll_mode="" temporary_emacs=false
    _reply=""
    _tg_ui_mouse_off
    tput cnorm 2>/dev/null || true
    [[ -n "$_UI_STTY_SAVED" ]] && stty "$_UI_STTY_SAVED" 2>/dev/null
    if [[ -n "$cursor_position" ]]; then
        # Prevent a long input from wrapping over the panel's help and footer.
        if [[ ! -o emacs && ! -o vi ]]; then
            set -o emacs
            temporary_emacs=true
        fi
        scroll_mode="$(bind -v | grep '^set horizontal-scroll-mode ')"
        bind 'set horizontal-scroll-mode on'
        printf '%s' "$cursor_position"
    else
        printf '\r\033[K'
    fi
    IFS= read -r -e -p "$label" _reply || _reply=""
    if [[ -n "$scroll_mode" ]]; then
        bind "$scroll_mode"
    fi
    [[ "$temporary_emacs" == false ]] || set +o emacs
    _tg_ui_tty_raw
    _tg_ui_mouse_on
    tput civis 2>/dev/null || true
}

_tg_ui_ensure_task_modules() {
    if declare -F tg_load_module >/dev/null 2>&1; then
        tg_load_module "productivity/categories.sh"
        tg_load_module "productivity/tasks.sh"
    fi
}

# Run a module command, putting its output (or cleaned error) in the status line.
_tg_ui_run_action() {
    local out rc=0
    out="$("$@" 2>&1)" || rc=$?
    out="${out%%$'\n'*}"
    if (( rc == 0 )); then
        _UI_STATUS_MSG="$out"
    else
        _UI_STATUS_MSG="Error: $(_tg_ui_clean_err "$out")"
    fi
    _tg_ui_cache_clear
    return "$rc"
}

_tg_ui_selected_task_field() {
    local idx="$1"
    local -n _id=$2 _title=$3 _status=$4
    if [[ "$_DB_ONLINE" != "true" ]] || (( idx < 0 || idx >= ${#_UI_TASK_ROWS[@]} )); then
        _UI_STATUS_MSG="No task selected."
        return 1
    fi
    local _p _d _c
    IFS=$'\x1f' read -r _id _title _p _status _d _c <<< "${_UI_TASK_ROWS[idx]}"
}

_tg_ui_toggle_selected_task() {
    local id title status
    _tg_ui_selected_task_field "$1" id title status || return 1
    _tg_ui_ensure_task_modules
    if [[ "$status" == "completed" ]]; then
        _tg_ui_run_action tg_task_reopen "$id"
    else
        _tg_ui_run_action tg_task_complete "$id"
    fi
}

_tg_ui_start_selected_task() {
    local id title status
    _tg_ui_selected_task_field "$1" id title status || return 1
    _tg_ui_ensure_task_modules
    _tg_ui_run_action tg_task_start "$id"
}

_tg_ui_quick_add_task() {
    if [[ "$_DB_ONLINE" != "true" ]]; then
        _UI_STATUS_MSG="Database offline; cannot add task."
        return 1
    fi

    local title priority category deadline estimate
    _tg_ui_prompt title "New task title (blank cancels): "
    if [[ -z "${title//[[:space:]]/}" ]]; then
        _UI_STATUS_MSG="Cancelled."
        return 0
    fi
    _tg_ui_prompt priority "Priority [low|medium|high|critical] (medium): "
    [[ -z "${priority//[[:space:]]/}" ]] && priority="medium"
    _tg_ui_prompt category "Category (optional): "
    _tg_ui_prompt deadline "Deadline (YYYY-MM-DD, 'today 17:00', 'tomorrow', '+2d'; optional): "
    _tg_ui_prompt estimate "Estimated minutes (optional): "

    _tg_ui_ensure_task_modules
    local -a args=( "$title" --priority "$(tg_trim "$priority")" )
    [[ -n "${category//[[:space:]]/}" ]] && args+=( --category "$category" )
    [[ -n "${deadline//[[:space:]]/}" ]] && args+=( --deadline "$(tg_trim "$deadline")" )
    [[ -n "${estimate//[[:space:]]/}" ]] && args+=( --estimate "$(tg_trim "$estimate")" )

    _tg_ui_run_action tg_task_add "${args[@]}" </dev/null
}

_tg_ui_edit_selected_task() {
    local id title status
    _tg_ui_selected_task_field "$1" id title status || return 1
    local priority
    IFS=$'\x1f' read -r _ _ priority _ _ _ <<< "${_UI_TASK_ROWS[$1]}"

    local new_title new_prio new_status new_deadline
    _tg_ui_prompt new_title "Edit #$id title [${title}] (Enter keeps): "
    _tg_ui_prompt new_prio "Priority [${priority}] (low|medium|high|critical): "
    _tg_ui_prompt new_status "Status [${status}] (pending|in_progress|completed|cancelled): "
    _tg_ui_prompt new_deadline "Deadline (blank keeps, 'none' clears, e.g. 'tomorrow 17:00'): "

    local -a args=( "$id" )
    [[ -n "${new_title//[[:space:]]/}" ]] && args+=( --title "$new_title" )
    [[ -n "${new_prio//[[:space:]]/}" ]] && args+=( --priority "$(tg_trim "$new_prio")" )
    [[ -n "${new_status//[[:space:]]/}" ]] && args+=( --status "$(tg_trim "$new_status")" )
    [[ -n "${new_deadline//[[:space:]]/}" ]] && args+=( --deadline "$(tg_trim "$new_deadline")" )

    if (( ${#args[@]} == 1 )); then
        _UI_STATUS_MSG="No changes made."
        return 0
    fi

    _tg_ui_ensure_task_modules
    _tg_ui_run_action tg_task_update "${args[@]}"
}

_tg_ui_delete_selected_task() {
    local id title status
    _tg_ui_selected_task_field "$1" id title status || return 1

    local confirm
    _tg_ui_prompt confirm "Delete task #$id '$title'? [y/N]: "
    if [[ ! "$confirm" =~ ^[Yy]([Ee][Ss])?$ ]]; then
        _UI_STATUS_MSG="Delete cancelled."
        return 0
    fi

    _tg_ui_ensure_task_modules
    _tg_ui_run_action tg_task_delete "$id" --yes
}

_tg_ui_load_ai_modules() {
    if declare -F tg_load_module >/dev/null 2>&1; then
        tg_load_module "monitor/cpu.sh"
        tg_load_module "monitor/memory.sh"
        tg_load_module "monitor/disk.sh"
        tg_load_module "monitor/processes.sh"
        tg_load_module "ai/ollama.sh"
        tg_load_module "ai/context.sh"
        tg_load_module "ai/prompts.sh"
    fi
    declare -F tg_ollama_ask_quiet >/dev/null 2>&1
}

# Draft one task from local context and confirm before saving it.
_tg_ui_ai_add_task() {
    if ! _tg_ui_load_ai_modules || ! tg_load_module "ai/task-tool.sh"; then
        _UI_STATUS_MSG="AI task tools unavailable."
        return 1
    fi
    local request proposal answer
    local _UI_AI_TASK_STAGE=input _UI_AI_TASK_TITLE="" _UI_AI_TASK_DUE=""
    _tg_ui_render_screen 5 0
    (( _UI_TERM_COLS >= _UI_MIN_COLS && _UI_TERM_ROWS >= _UI_MIN_ROWS )) || return 1
    # Readline needs nonprinting markers around the themed prompt.
    local prompt='> '
    if [[ -n "$_UI_KEY" ]]; then
        prompt=$'\001'"${_UI_KEY}"$'\002''> '$'\001'"${_UI_RST}"$'\002'
    fi
    _tg_ui_prompt request "$prompt" $'\033[7;5H'
    if [[ -z "${request//[[:space:]]/}" ]]; then
        _UI_STATUS_MSG="Cancelled. Nothing was added."
        return 0
    fi
    _UI_AI_TASK_STAGE=loading
    _tg_ui_render_screen 5 0
    if ! proposal="$(tg_ai_task_propose "$request" 2>/dev/null)"; then
        _UI_STATUS_MSG="No task draft. Check that your local model supports tools."
        return 1
    fi
    _tg_ui_flush_input
    _UI_AI_TASK_TITLE="$(jq -r .title <<< "$proposal")" || return 1
    _UI_AI_TASK_DUE="$(jq -r .due_date <<< "$proposal")" || return 1
    _UI_AI_TASK_STAGE=confirm
    _tg_ui_render_screen 5 0
    (( _UI_TERM_COLS >= _UI_MIN_COLS && _UI_TERM_ROWS >= _UI_MIN_ROWS )) || return 1
    while [[ "${quit_requested:-false}" != true ]]; do
        _tg_ui_read_key answer
        case "$answer" in
            y|Y|n|N|ESC|"") break ;;
        esac
    done
    [[ "${quit_requested:-false}" == true ]] && return 1
    if [[ "$answer" != [yY] ]]; then
        _UI_STATUS_MSG="Cancelled. Nothing was added."
        return 0
    fi
    _tg_ui_run_action tg_ai_task_commit "$proposal"
}

# Render simple inline Markdown (**bold**, *italic*, `code`, # headings) safely for AI chat.
_tg_ui_ai_format_linev() {
    local -n _afl_out=$1
    local s="$2"
    if [[ "$s" =~ ^#{1,3}[[:space:]]+(.+)$ ]]; then
        _afl_out="${_UI_BOLD}${_UI_ACCENT}${BASH_REMATCH[1]}${_UI_RST}"
        return 0
    fi
    local m inner
    while [[ "$s" =~ \*\*([^*]+)\*\* ]]; do
        m="${BASH_REMATCH[0]}"
        inner="${BASH_REMATCH[1]}"
        s="${s/"$m"/"${_UI_BOLD}${inner}${_UI_RST}"}"
    done
    while [[ "$s" =~ \*([^[:space:]*][^*]*[^[:space:]*]|[^[:space:]*])\* ]]; do
        m="${BASH_REMATCH[0]}"
        inner="${BASH_REMATCH[1]}"
        s="${s/"$m"/"${_UI_ITALIC}${inner}${_UI_RST}"}"
    done
    while [[ "$s" =~ \`([^\`]+)\` ]]; do
        m="${BASH_REMATCH[0]}"
        inner="${BASH_REMATCH[1]}"
        s="${s/"$m"/"${_UI_ACCENT}${inner}${_UI_RST}"}"
    done
    _afl_out="$s"
}

# Ask the local model; mode "ask" prompts inside the AI panel, "plan" plans the day.
_tg_ui_prompt_ai() {
    local mode="${1:-ask}"
    if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        _UI_STATUS_MSG="curl and jq are required for AI prompts."
        return 1
    fi
    if ! _tg_ui_load_ai_modules; then
        _UI_STATUS_MSG="AI modules unavailable."
        return 1
    fi
    local err
    if ! err="$(tg_ollama_check_host 2>&1)"; then
        _UI_STATUS_MSG="$(_tg_ui_clean_err "$err")"
        return 1
    fi
    if ! tg_ollama_is_available || ! tg_ollama_pick_model 2>/dev/null; then
        _UI_STATUS_MSG="Ollama unavailable or no model installed (ollama serve; ollama pull lfm3:1.7b)."
        return 1
    fi

    local user_prompt context display_q=""
    local _UI_AI_CHAT_INPUT="false" _UI_AI_THINKING="false" _UI_AI_STREAM_TEXT=""
    if [[ "$mode" == "plan" ]]; then
        display_q="Plan my day"
        context="$(tg_ai_build_context 2>/dev/null || true)"
        user_prompt="$(tg_ai_prompt_plan "$context")"
    else
        local rows cols body_rows input_row prompt='> ' question=""
        _UI_AI_CHAT_INPUT="true"
        _tg_ui_render_screen 5 0
        (( _UI_TERM_COLS >= _UI_MIN_COLS && _UI_TERM_ROWS >= _UI_MIN_ROWS )) || return 1
        _tg_ui_get_terminal_size rows cols
        body_rows=$(( rows - 5 ))
        (( body_rows < 12 )) && body_rows=12
        input_row=$(( 3 + body_rows ))
        if [[ -n "$_UI_KEY" ]]; then
            prompt=$'\001'"${_UI_KEY}"$'\002''> '$'\001'"${_UI_RST}"$'\002'
        fi
        _tg_ui_prompt question "$prompt" $'\033['"${input_row}"';5H'
        _UI_AI_CHAT_INPUT="false"
        [[ -z "${question//[[:space:]]/}" ]] && { _UI_STATUS_MSG="Cancelled."; return 0; }
        display_q="$question"
        context="$(tg_ai_build_context 2>/dev/null || true)"
        user_prompt="$context"$'\n\n'"Question: $question"
    fi

    if declare -p _UI_AI_HISTORY >/dev/null 2>&1; then
        _UI_AI_HISTORY+=("user"$'\x1f'"$display_q")
    fi
    _UI_AI_SCROLL=0
    _UI_AI_THINKING="true"
    _UI_AI_STREAM_TEXT=""
    _tg_ui_render_screen 5 0
    local reply="" sys_prompt
    sys_prompt="$(tg_ai_prompt_system_guard)"
    if declare -F tg_ollama_ask_stream >/dev/null 2>&1; then
        local stream_file last_len=0 spid cur_chunk
        stream_file="$(mktemp)"
        tg_ollama_ask_stream "$sys_prompt" "$user_prompt" "${TG_OLLAMA_TIMEOUT:-120}" > "$stream_file" &
        spid=$!
        while kill -0 "$spid" 2>/dev/null && [[ "${quit_requested:-false}" != "true" ]]; do
            sleep 0.15
            cur_chunk="$(cat "$stream_file" 2>/dev/null; printf 'x')"
            cur_chunk="${cur_chunk%x}"
            if (( ${#cur_chunk} != last_len )); then
                last_len=${#cur_chunk}
                _UI_AI_STREAM_TEXT="$cur_chunk"
                _tg_ui_render_screen 5 0
            fi
        done
        if [[ "${quit_requested:-false}" == "true" ]]; then
            kill "$spid" 2>/dev/null || true
        fi
        wait "$spid" 2>/dev/null || true
        reply="$(cat "$stream_file" 2>/dev/null; printf 'x')"
        reply="${reply%x}"
        rm -f "$stream_file"
    else
        reply="$(tg_ollama_ask_quiet "$sys_prompt" "$user_prompt" "${TG_OLLAMA_TIMEOUT:-120}")"
    fi
    _UI_AI_THINKING="false"
    _UI_AI_STREAM_TEXT=""
    if [[ -n "$reply" ]]; then
        _UI_AI_LAST_REPLY="$reply"
        if declare -p _UI_AI_HISTORY >/dev/null 2>&1; then
            _UI_AI_HISTORY+=("assistant"$'\x1f'"$reply")
        fi
        _UI_STATUS_MSG=""
    else
        _UI_STATUS_MSG="No reply from Ollama at ${TG_OLLAMA_HOST}."
    fi
}

# --- AI model RAM management from the dashboard ---------------------------

_tg_ui_ai_ready() {
    if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        _UI_STATUS_MSG="curl and jq are required for AI features."
        return 1
    fi
    if ! _tg_ui_load_ai_modules; then
        _UI_STATUS_MSG="AI modules unavailable."
        return 1
    fi
    if ! tg_ollama_check_host >/dev/null 2>&1 || ! tg_ollama_is_available; then
        _UI_STATUS_MSG="Ollama server is not running (start it: tg ai server start)."
        return 1
    fi
}

# Installed model names, one per line, from the cached Ollama query.
_tg_ui_ai_installed() {
    _tg_ui_cached "ollama" 15 _tg_ui_q_ollama
    local _st models _ld
    local -a names=()
    IFS=$'\x1f' read -r _st models _ld <<< "$_UI_CACHE_OUT"
    read -r -a names <<< "$models"
    (( ${#names[@]} )) && printf '%s\n' "${names[@]}"
    return 0
}

_tg_ui_ai_load() {
    _tg_ui_ai_ready || return 1
    local model="${1:-}"
    if [[ -z "$model" ]]; then
        tg_ollama_pick_model 2>/dev/null || { _UI_STATUS_MSG="No Ollama model installed."; return 1; }
        model="$TG_AI_MODEL"
    fi
    printf '\r\033[K%sLoading %s into RAM...%s' "$_UI_DIM" "$model" "$_UI_RST"
    if tg_ollama_load "$model"; then
        _UI_STATUS_MSG="Loaded ${model} (unloads after ${TG_OLLAMA_KEEP_ALIVE:-5m} idle; U frees it now)."
    else
        _UI_STATUS_MSG="Could not load ${model}."
    fi
    _UI_CACHE_TS[ollama]=0
    _tg_ui_flush_input
}

_tg_ui_ai_unload() {
    _tg_ui_ai_ready || return 1
    local freed
    freed="$(tg_ollama_unload_all 2>/dev/null)"
    if [[ -n "$freed" ]]; then
        _UI_STATUS_MSG="Unloaded ${freed//$'\n'/ } — RAM freed."
    else
        _UI_STATUS_MSG="No model was loaded; nothing to free."
    fi
    _UI_CACHE_TS[ollama]=0
}

_tg_ui_ai_use() {
    local model="$1" installed
    installed="$(_tg_ui_ai_installed)"
    if ! grep -qxF -e "$model" -e "${model}:latest" <<< "$installed"; then
        _UI_STATUS_MSG="Model '${model}' is not installed (${installed//$'\n'/ })."
        return 1
    fi
    if tg_config_set_value TG_OLLAMA_MODEL "$model" 2>/dev/null; then
        _UI_STATUS_MSG="Default model: ${model} (saved)."
    else
        TG_OLLAMA_MODEL="$model"
        _UI_STATUS_MSG="Default model: ${model} (could not save config)."
    fi
}

# Cycle the default model through the installed ones.
_tg_ui_ai_next_model() {
    local -a list=()
    local m
    while IFS= read -r m; do [[ -n "$m" ]] && list+=("$m"); done < <(_tg_ui_ai_installed)
    if (( ${#list[@]} == 0 )); then
        _UI_STATUS_MSG="No installed models found (is Ollama running?)."
        return 1
    fi
    local i next="${list[0]}"
    for (( i = 0; i < ${#list[@]}; i++ )); do
        if [[ "${list[i]}" == "${TG_OLLAMA_MODEL:-}" ]]; then
            next="${list[(i + 1) % ${#list[@]}]}"
        fi
    done
    _tg_ui_ai_use "$next"
}

_tg_ui_run_command_mode() {
    local -n view_ref=$1
    local -n quit_ref=$2

    local cmd_line
    _tg_ui_prompt cmd_line ":"
    cmd_line="$(tg_trim "$cmd_line")"
    [[ -z "$cmd_line" ]] && return 0

    local cmd arg1 rest
    read -r cmd arg1 rest <<< "$cmd_line"

    case "$cmd" in
        q|quit|exit)
            quit_ref="true"
            ;;
        dashboard|dash|home) view_ref="1" ;;
        tasks)          view_ref="2" ;;
        focus)
            case "${arg1:-}" in
                start)
                    local sm
                    if [[ -n "${rest:-}" ]] && sm="$(tg_focus_resolve_minutes "$rest" 2>/dev/null)"; then
                        _FOCUS_PLANNED_MIN="$sm"
                    fi
                    _tg_ui_focus_sync
                    [[ "$_FOCUS_STATE" == "idle" ]] && _tg_ui_focus_start_or_toggle
                    view_ref="3"
                    ;;
                pause|resume)
                    _tg_ui_focus_sync
                    if [[ ( "$arg1" == "pause" && "$_FOCUS_STATE" == "running" ) || ( "$arg1" == "resume" && "$_FOCUS_STATE" == "paused" ) ]]; then
                        _tg_ui_focus_start_or_toggle
                    else
                        _UI_STATUS_MSG="Focus timer is ${_FOCUS_STATE}."
                    fi
                    ;;
                stop)
                    _tg_ui_focus_stop
                    ;;
                break)
                    if [[ "${rest:-}" == "long" ]]; then
                        _tg_ui_focus_break_start long
                    else
                        _tg_ui_focus_break_start short
                    fi
                    ;;
                skip)
                    _tg_ui_focus_sync
                    if [[ "$_BREAK_ACTIVE" == "true" ]]; then
                        tg_break_clear; _tg_ui_focus_sync; _UI_STATUS_MSG="Break ended."
                    else
                        _UI_STATUS_MSG="No break is running."
                    fi
                    ;;
                "")
                    view_ref="3"
                    ;;
                *)
                    local fm
                    if fm="$(tg_focus_resolve_minutes "$arg1" 2>&1)"; then
                        _tg_ui_focus_set_len "$fm"
                    else
                        _UI_STATUS_MSG="$(_tg_ui_clean_err "$fm")"
                    fi
                    view_ref="3"
                    ;;
            esac
            ;;
        system|sys)     view_ref="4" ;;
        ai)
            view_ref="5"
            case "${arg1:-}" in
                "") ;;
                load)          _tg_ui_ai_load "${rest:-}" ;;
                unload|stop)   _tg_ui_ai_unload ;;
                use)
                    if [[ -z "${rest:-}" ]]; then
                        _UI_STATUS_MSG="Usage: :ai use <model>"
                    else
                        _tg_ui_ai_use "$rest"
                    fi
                    ;;
                *) _UI_STATUS_MSG="Usage: :ai [load [model]|unload|use <model>]" ;;
            esac
            ;;
        theme)
            if [[ -z "${arg1:-}" ]]; then
                _UI_STATUS_MSG="Theme: ${TG_UI_THEME:-default} (available: ${_TG_UI_THEMES[*]})"
            else
                _tg_ui_set_theme "$arg1"
            fi
            ;;
        reports|report) view_ref="6" ;;
        alerts)         view_ref="A" ;;
        calendar|cal)
            view_ref="7"
            if [[ "${arg1:-}" =~ ^([0-9]{4})-(0[1-9]|1[0-2])$ ]]; then
                _UI_CAL_Y=$(( 10#${BASH_REMATCH[1]} ))
                _UI_CAL_M=$(( 10#${BASH_REMATCH[2]} ))
                _tg_ui_cal_shift_months 0
            elif [[ "${arg1:-}" == "today" ]]; then
                _tg_ui_cal_today
            elif [[ -n "${arg1:-}" ]]; then
                _UI_STATUS_MSG="Usage: :calendar [YYYY-MM|today]"
            fi
            ;;
        diary|journal|notes)
            view_ref="8"
            case "${arg1:-}" in
                "") ;;
                export) _tg_ui_diary_export ;;
                write|edit)
                    local cday
                    if [[ -z "${rest:-}" ]]; then
                        printf -v cday '%(%Y-%m-%d)T' -1
                        _tg_ui_diary_write "$cday"
                    elif tg_diary_resolve_date cday "$rest" 2>/dev/null; then
                        _tg_ui_diary_write "$cday"
                    else
                        _UI_STATUS_MSG="Invalid date: ${rest}"
                    fi
                    ;;
                search)
                    _UI_DIARY_Q="$(tg_trim "${rest:-}")"
                    _UI_DIARY_IDX=0; _UI_DIARY_SCROLL=0
                    ;;
                *)
                    local cday
                    if tg_diary_resolve_date cday "$(tg_trim "${arg1} ${rest:-}")" 2>/dev/null; then
                        _tg_ui_diary_write "$cday"
                    else
                        _UI_STATUS_MSG="Usage: :diary [write [DATE]|DATE|search TEXT|export]"
                    fi
                    ;;
            esac
            ;;
        help)           view_ref="?" ;;
        refresh)        _tg_ui_cache_clear; _UI_STATUS_MSG="Refreshed." ;;
        task)
            _tg_ui_ensure_task_modules
            local arg_rest="$rest"
            case "${arg1:-}" in
                add)
                    if [[ -z "${arg_rest//[[:space:]]/}" ]]; then
                        _UI_STATUS_MSG="Usage: :task add <title>"
                    else
                        _tg_ui_run_action tg_task_add "$arg_rest" </dev/null || true
                    fi
                    ;;
                complete|done) _tg_ui_run_action tg_task_complete "$arg_rest" || true ;;
                start)         _tg_ui_run_action tg_task_start "$arg_rest" || true ;;
                reopen)        _tg_ui_run_action tg_task_reopen "$arg_rest" || true ;;
                delete|rm)
                    if [[ ! "$arg_rest" =~ ^[1-9][0-9]*$ ]]; then
                        _UI_STATUS_MSG="Usage: :task delete <id>"
                    else
                        local confirm
                        _tg_ui_prompt confirm "Delete task #${arg_rest}? [y/N]: "
                        if [[ "$confirm" =~ ^[Yy]([Ee][Ss])?$ ]]; then
                            _tg_ui_run_action tg_task_delete "$arg_rest" --yes || true
                        else
                            _UI_STATUS_MSG="Delete cancelled."
                        fi
                    fi
                    ;;
                *) _UI_STATUS_MSG="Usage: :task add <title> | done|start|reopen|delete <id>" ;;
            esac
            ;;
        *)
            _UI_STATUS_MSG="Unknown command: :${cmd} (try :tasks, :focus start 25, :task add <title>, :help, :q)"
            ;;
    esac
}

# Read one key (or TICK after the timeout, default 1s). A key stashed in
# _UI_PENDING_KEY by _tg_ui_drain_moves is returned first.
_UI_PENDING_KEY=""
_UI_MOUSE_BTN=""
_UI_MOUSE_X=0
_UI_MOUSE_Y=0
_UI_MOUSE_ACTION=""
declare -a _UI_TAB_HITBOXES=()
_UI_TASKS_Y1=0
_UI_TASKS_Y2=0
_UI_TASKS_X2=0
_UI_TASKS_OFFSET=0
_UI_DIARY_Y1=0
_UI_DIARY_Y2=0
_UI_DIARY_LIST_X2=0
_UI_DIARY_OFFSET=0
_UI_DIARY_TWO="false"

_tg_ui_read_key() {
    local -n out_key=$1
    local timeout="${2:-1}"
    local ch seq mch mbuf="" mn=0
    if [[ -n "$_UI_PENDING_KEY" ]]; then
        out_key="$_UI_PENDING_KEY"
        _UI_PENDING_KEY=""
        return 0
    fi
    if ! IFS= read -rsn1 -t "$timeout" ch; then
        out_key="TICK"
        return 0
    fi
    if [[ "$ch" == $'\033' ]]; then
        if IFS= read -rsn2 -t 0.05 seq; then
            case "$seq" in
                "[A") out_key="UP" ;;
                "[B") out_key="DOWN" ;;
                "[C") out_key="RIGHT" ;;
                "[D") out_key="LEFT" ;;
                "[Z") out_key="BTAB" ;;
                "[<")
                    # SGR mouse sequence: ESC [ < btn ; x ; y (M=press, m=release)
                    while (( mn < 24 )) && IFS= read -rsn1 -t 0.05 mch; do
                        mn=$(( mn + 1 ))
                        if [[ "$mch" == "M" || "$mch" == "m" ]]; then
                            if [[ "$mbuf" =~ ^([0-9]+)\;([0-9]+)\;([0-9]+)$ ]]; then
                                _UI_MOUSE_BTN="${BASH_REMATCH[1]}"
                                _UI_MOUSE_X="${BASH_REMATCH[2]}"
                                _UI_MOUSE_Y="${BASH_REMATCH[3]}"
                                [[ "$mch" == "M" ]] && _UI_MOUSE_ACTION="press" || _UI_MOUSE_ACTION="release"
                                if [[ "$_UI_MOUSE_ACTION" == "press" ]]; then
                                    case "$_UI_MOUSE_BTN" in
                                        0)  out_key="MOUSE_CLICK" ;;
                                        64) out_key="MOUSE_WHEEL_UP" ;;
                                        65) out_key="MOUSE_WHEEL_DOWN" ;;
                                        *)  out_key="MOUSE_IGNORE" ;;
                                    esac
                                else
                                    out_key="MOUSE_IGNORE"
                                fi
                            else
                                out_key="MOUSE_IGNORE"
                            fi
                            return 0
                        fi
                        mbuf+="$mch"
                    done
                    out_key="MOUSE_IGNORE"
                    ;;
                *)    out_key="ESC" ;;
            esac
        else
            out_key="ESC"
        fi
    elif [[ "$ch" == $'\t' ]]; then
        out_key="TAB"
    else
        out_key="$ch"
    fi
}

# Key auto-repeat (~30-50/s) is faster than a full redraw. Instead of drawing
# one frame per queued key (the selection then keeps sliding after the key is
# released), consume every movement key already waiting and apply them as one
# move. The first non-movement key is kept for the next loop iteration.
#   _tg_ui_drain_moves <dy_var> <dx_var>
_tg_ui_drain_moves() {
    local -n _dm_dy=$1
    local -n _dm_dx=$2
    local _dm_k _dm_n=0
    while (( _dm_n < 500 )) && read -t 0 2>/dev/null; do
        _dm_n=$(( _dm_n + 1 ))
        _tg_ui_read_key _dm_k 0.02
        case "$_dm_k" in
            j|DOWN)  _dm_dy=$(( _dm_dy + 1 )) ;;
            k|UP)    _dm_dy=$(( _dm_dy - 1 )) ;;
            l|RIGHT) _dm_dx=$(( _dm_dx + 1 )) ;;
            h|LEFT)  _dm_dx=$(( _dm_dx - 1 )) ;;
            TICK)    break ;;
            MOUSE_IGNORE) continue ;;
            *)       _UI_PENDING_KEY="$_dm_k"; break ;;
        esac
    done
}

# Apply a (coalesced) movement key. Uses the caller's active_view and
# selected_idx (dynamic scope from tg_ui_dashboard).
_tg_ui_handle_move() {
    local dy=0 dx=0
    case "$1" in
        j|DOWN)  dy=1 ;;
        k|UP)    dy=-1 ;;
        l|RIGHT) dx=1 ;;
        h|LEFT)  dx=-1 ;;
    esac
    _tg_ui_drain_moves dy dx

    if [[ "$active_view" == "5" ]]; then
        (( dy == 0 )) && return 0
        _UI_AI_SCROLL=$(( _UI_AI_SCROLL - dy ))
        (( _UI_AI_SCROLL < 0 )) && _UI_AI_SCROLL=0
        return 0
    fi
    if [[ "$active_view" == "7" ]]; then
        _tg_ui_cal_shift_days $(( dy * 7 + dx ))
        return 0
    fi
    if [[ "$active_view" == "8" ]]; then
        (( dy == 0 )) && return 0
        local dn=${#_UI_DIARY_ROWS[@]}
        _UI_DIARY_IDX=$(( _UI_DIARY_IDX + dy ))
        (( _UI_DIARY_IDX > dn - 1 )) && _UI_DIARY_IDX=$(( dn - 1 ))
        (( _UI_DIARY_IDX < 0 )) && _UI_DIARY_IDX=0
        _UI_DIARY_SCROLL=0
        return 0
    fi
    (( dy == 0 )) && return 0
    local n=${#_UI_TASK_ROWS[@]}
    (( n == 0 )) && return 0
    selected_idx=$(( selected_idx + dy ))
    (( selected_idx < 0 )) && selected_idx=0
    (( selected_idx > n - 1 )) && selected_idx=$(( n - 1 ))
    return 0
}

# ---------------------------------------------------------------------------
# Diary view [8]
# ---------------------------------------------------------------------------

_UI_DIARY_IDX=0
_UI_DIARY_SCROLL=0
_UI_DIARY_Q=""
_UI_DIARY_STATS_SRC="__none__"
_UI_DIARY_ROWS=()

# Color for a 1-10 mood: _tg_ui_mood_colv <var> <mood>
_tg_ui_mood_colv() {
    local -n _mc_out=$1
    case "${2:-}" in
        9|10) _mc_out="${_UI_BOLD}${_UI_GREEN}" ;;
        7|8)  _mc_out="$_UI_GREEN" ;;
        5|6)  _mc_out="$_UI_YELLOW" ;;
        3|4)  _mc_out="$_UI_RED" ;;
        1|2)  _mc_out="${_UI_BOLD}${_UI_RED}" ;;
        *)    _mc_out="$_UI_DIM" ;;
    esac
}

# Word-wrap diary text (paragraphs separated by TG_DIARY_NL) into an array.
#   _tg_ui_wrapv <array_var> <text> <width>
_tg_ui_wrapv() {
    local -n _wr_out=$1
    local _wr_text="$2" _wr_w="$3" _wr_para _wr_line _wr_word
    local -a _wr_paras=() _wr_words=()
    _wr_out=()
    (( _wr_w < 8 )) && _wr_w=8
    while [[ "$_wr_text" == *"$TG_DIARY_NL"* ]]; do
        _wr_paras+=("${_wr_text%%"$TG_DIARY_NL"*}")
        _wr_text="${_wr_text#*"$TG_DIARY_NL"}"
    done
    _wr_paras+=("$_wr_text")
    for _wr_para in "${_wr_paras[@]}"; do
        read -r -a _wr_words <<< "$_wr_para"
        if (( ${#_wr_words[@]} == 0 )); then
            _wr_out+=("")
            continue
        fi
        _wr_line=""
        for _wr_word in "${_wr_words[@]}"; do
            while (( ${#_wr_word} > _wr_w )); do
                [[ -n "$_wr_line" ]] && { _wr_out+=("$_wr_line"); _wr_line=""; }
                _wr_out+=("${_wr_word:0:_wr_w}")
                _wr_word="${_wr_word:_wr_w}"
            done
            if [[ -z "$_wr_line" ]]; then
                _wr_line="$_wr_word"
            elif (( ${#_wr_line} + 1 + ${#_wr_word} <= _wr_w )); then
                _wr_line+=" $_wr_word"
            else
                _wr_out+=("$_wr_line")
                _wr_line="$_wr_word"
            fi
        done
        [[ -n "$_wr_line" ]] && _wr_out+=("$_wr_line")
    done
    return 0
}

# Load entries (newest first) into _UI_DIARY_ROWS and refresh the stats.
# Rows: date \x1f mood \x1f body \x1f updated \x1f flag ("new" = today, unwritten)
_tg_ui_diary_load() {
    _UI_DIARY_ROWS=()
    if [[ "$_DB_ONLINE" != "true" ]] || ! declare -F tg_diary_rows >/dev/null 2>&1; then
        return 0
    fi
    _tg_ui_cached "diary_all" 30 tg_diary_rows 100000 "" "" asc
    local all="$_UI_CACHE_OUT"
    if [[ "$all" != "$_UI_DIARY_STATS_SRC" ]]; then
        _UI_DIARY_STATS_SRC="$all"
        tg_diary_compute_stats 30 "$all"
    fi
    local today i line
    printf -v today '%(%Y-%m-%d)T' -1
    local -a lines=()
    if [[ -n "$_UI_DIARY_Q" ]]; then
        _tg_ui_cached "diary_q:${_UI_DIARY_Q}" 30 tg_diary_rows 1000 "$_UI_DIARY_Q"
        mapfile -t lines <<< "$_UI_CACHE_OUT"
        for line in "${lines[@]}"; do
            [[ -n "$line" ]] && _UI_DIARY_ROWS+=("$line")
        done
    else
        mapfile -t lines <<< "$all"
        local has_today="false"
        for (( i = ${#lines[@]} - 1; i >= 0; i-- )); do
            line="${lines[i]}"
            [[ -z "$line" ]] && continue
            [[ "${line%%$'\x1f'*}" == "$today" ]] && has_today="true"
            _UI_DIARY_ROWS+=("$line")
        done
        if [[ "$has_today" != "true" ]]; then
            _UI_DIARY_ROWS=("${today}"$'\x1f\x1f\x1f\x1f'"new" "${_UI_DIARY_ROWS[@]}")
        fi
    fi
    local n=${#_UI_DIARY_ROWS[@]}
    (( _UI_DIARY_IDX >= n )) && _UI_DIARY_IDX=$(( n - 1 ))
    (( _UI_DIARY_IDX < 0 )) && _UI_DIARY_IDX=0
    return 0
}

# Date of the selected diary row (today when the list is empty).
_tg_ui_diary_selected_date() {
    local -n _ds_out=$1
    local row="${_UI_DIARY_ROWS[_UI_DIARY_IDX]:-}"
    if [[ -n "$row" ]]; then
        _ds_out="${row%%$'\x1f'*}"
    else
        printf -v _ds_out '%(%Y-%m-%d)T' -1
    fi
}

_tg_ui_diary_ready() {
    if [[ "$_DB_ONLINE" != "true" ]] || ! declare -F tg_diary_edit >/dev/null 2>&1; then
        _UI_STATUS_MSG="Database offline; the diary is not available."
        return 1
    fi
}

# Ask for a day's mood in the status line.
_tg_ui_diary_ask_mood() {
    local day="$1" current="${2:-}" ans hint="" label
    [[ -n "$current" ]] && hint=" [now ${current}]"
    _tg_ui_prompt ans "How was ${day}? Mood 1 (awful) .. 10 (great)${hint}, Enter skips: "
    ans="$(tg_trim "$ans")"
    [[ -z "$ans" ]] && return 0
    if [[ ! "$ans" =~ ^([1-9]|10)$ ]]; then
        _UI_STATUS_MSG="Mood must be a number from 1 to 10; not changed."
        return 0
    fi
    if tg_diary_save "$day" "$ans" "" true 2>/dev/null; then
        tg_diary_mood_label label "$ans"
        _UI_STATUS_MSG="Mood ${ans}/10 (${label}) saved for ${day}."
    else
        _UI_STATUS_MSG="Could not save the mood."
    fi
    _tg_ui_cache_clear
}

# Open a day's page in the user's editor, then ask for the mood.
# Uses the main loop's variables (dynamic scope) to redraw before asking.
_tg_ui_diary_write() {
    local day="$1"
    _tg_ui_diary_ready || return 1
    local errf rc=0
    errf="$(mktemp)"
    [[ -n "$_UI_STTY_SAVED" ]] && stty "$_UI_STTY_SAVED" 2>/dev/null
    _tg_ui_mouse_off
    tput cnorm 2>/dev/null || true
    tput rmcup 2>/dev/null || true
    tg_diary_edit "$day" 2>"$errf" || rc=$?
    tput smcup 2>/dev/null || true
    tput civis 2>/dev/null || true
    _tg_ui_tty_raw
    _tg_ui_mouse_on
    printf '\033[2J'
    _tg_ui_cache_clear
    if (( rc != 0 )); then
        _UI_STATUS_MSG="$(_tg_ui_clean_err "$(<"$errf")")"
        rm -f "$errf"
        return 1
    fi
    rm -f "$errf"
    case "$_TG_DIARY_EDIT_RESULT" in
        saved)     _UI_STATUS_MSG="Saved your diary for ${day}." ;;
        unchanged) _UI_STATUS_MSG="No changes to ${day}." ;;
        empty)     _UI_STATUS_MSG="The page was empty, so nothing changed (press d on the Diary screen to delete a day)." ;;
    esac
    if [[ "$_TG_DIARY_EDIT_RESULT" == "saved" || -n "$_TG_DIARY_EDIT_MOOD" ]]; then
        _tg_ui_render_screen "${active_view:-8}" "${selected_idx:-0}" "$_UI_STATUS_MSG" "${show_all_tasks:-false}" "${search_query:-}"
        _tg_ui_diary_ask_mood "$day" "$_TG_DIARY_EDIT_MOOD"
    fi
    return 0
}

_tg_ui_diary_mood_selected() {
    _tg_ui_diary_ready || return 1
    local day mood=""
    _tg_ui_diary_selected_date day
    local row="${_UI_DIARY_ROWS[_UI_DIARY_IDX]:-}" _d
    [[ -n "$row" ]] && IFS=$'\x1f' read -r _d mood _ <<< "$row"
    _tg_ui_diary_ask_mood "$day" "$mood"
}

_tg_ui_diary_delete_selected() {
    _tg_ui_diary_ready || return 1
    local row="${_UI_DIARY_ROWS[_UI_DIARY_IDX]:-}" day flag confirm
    if [[ -z "$row" ]]; then
        _UI_STATUS_MSG="No entry selected."
        return 0
    fi
    day="${row%%$'\x1f'*}"
    flag="${row##*$'\x1f'}"
    if [[ "$flag" == "new" ]]; then
        _UI_STATUS_MSG="Nothing written for ${day} yet."
        return 0
    fi
    _tg_ui_prompt confirm "Delete your diary page for ${day}? This cannot be undone. [y/N]: "
    if [[ ! "$confirm" =~ ^[Yy]([Ee][Ss])?$ ]]; then
        _UI_STATUS_MSG="Delete cancelled."
        return 0
    fi
    if tg_diary_remove "$day" 2>/dev/null; then
        _UI_STATUS_MSG="Deleted the diary entry for ${day}."
    else
        _UI_STATUS_MSG="Could not delete ${day}."
    fi
    _tg_ui_cache_clear
}

_tg_ui_diary_export() {
    _tg_ui_diary_ready || return 1
    local out
    if out="$(tg_diary_export 2>&1 && printf '%s\x1f%s' "$_TG_DIARY_EXPORT_COUNT" "$_TG_DIARY_EXPORT_FILE")"; then
        _UI_STATUS_MSG="Exported ${out%%$'\x1f'*} entries to ${out#*$'\x1f'}"
    else
        _UI_STATUS_MSG="Export failed: $(_tg_ui_clean_err "$out")"
    fi
}

# Diary screen body: stats on top, entry list and the selected page.
_tg_ui_render_diary() {
    local mw="$1" body_rows="$2"
    local -n _rd_out=$3
    _tg_ui_diary_load
    local n=${#_UI_DIARY_ROWS[@]} q_tag=""
    [[ -n "$_UI_DIARY_Q" ]] && q_tag=" · search '${_UI_DIARY_Q}'"
    _UI_PANEL_TITLE="Diary ${_UI_DIM}${_DS_TOTAL:-0} entries${q_tag}"
    local hint="j/k Day|w Write today|e/Enter Edit day|m Mood|/ Search|J/K Scroll|d Delete|E Export|q Back"
    if [[ "$_DB_ONLINE" != "true" ]] || ! declare -F tg_diary_rows >/dev/null 2>&1; then
        _rd_out+=("${_UI_YELLOW}Database offline. Run: tg db check${_UI_RST}")
        _tg_ui_subscreen_footer "$mw" "$body_rows" "$hint" _rd_out
        return 0
    fi

    # Stats (single compact line so the entry gets more vertical room)
    local avg="–" acol="$_UI_DIM" alabel=""
    if (( ${_DS_RATED:-0} > 0 )); then
        avg="$(( _DS_AVG10 / 10 )).$(( _DS_AVG10 % 10 ))"
        _tg_ui_mood_colv acol $(( (_DS_AVG10 + 5) / 10 ))
        tg_diary_mood_label alabel $(( (_DS_AVG10 + 5) / 10 ))
        alabel=" ${alabel}"
    fi
    local ent_word="entries"
    (( ${_DS_ENTRIES:-0} == 1 )) && ent_word="entry"
    local stats_line="  ${_UI_DIM}30d${_UI_RST} ${_DS_ENTRIES:-0} ${ent_word} · avg ${acol}${avg}${alabel}${_UI_RST}"
    [[ -n "${_DS_SPARK:-}" ]] && stats_line+=" · ${_UI_DIM}14d${_UI_RST} ${_UI_ACCENT}${_DS_SPARK}${_UI_RST}"
    stats_line+=" · ${_UI_DIM}streak${_UI_RST} ${_UI_BOLD}${_DS_STREAK:-0}d${_UI_RST} ${_UI_DIM}(best ${_DS_BEST:-0}d)${_UI_RST}"
    if (( mw >= 114 )); then
        stats_line+="  ${_UI_DIM}|${_UI_RST}  ${_UI_GREEN}${_DS_GREAT:-0} great · ${_DS_GOOD:-0} good${_UI_RST} · ${_UI_YELLOW}${_DS_OKAY:-0} okay${_UI_RST} · ${_UI_RED}${_DS_BAD:-0} bad · ${_DS_AWFUL:-0} awful${_UI_RST}"
    fi
    _rd_out+=("$stats_line")
    local rule
    _tg_ui_rulev rule "─" "$mw"
    _rd_out+=("${_UI_BORDER}${rule}${_UI_RST}")
    local avail=$(( body_rows - 2 ))
    (( avail < 3 )) && avail=3

    local two="false" lw rw list_rows read_rows
    if (( mw >= 76 )); then
        two="true"; lw=33; rw=$(( mw - lw - 3 )); list_rows=$avail; read_rows=$avail
    else
        lw=$mw; rw=$mw
        list_rows=$(( avail / 3 )); (( list_rows < 3 )) && list_rows=3
        (( list_rows > n )) && list_rows=$n
        (( list_rows < 1 )) && list_rows=1
        read_rows=$(( avail - list_rows - 1 ))
        (( read_rows < 2 )) && read_rows=2
    fi

    # Entry list
    local -a L=()
    local start=0 i row ds mood body upd flag y m d wd mon label dots mcol cell
    local -a wnames=(Sun Mon Tue Wed Thu Fri Sat)
    (( _UI_DIARY_IDX >= list_rows )) && start=$(( _UI_DIARY_IDX - list_rows + 1 ))
    _UI_DIARY_Y1=6
    _UI_DIARY_Y2=$(( 5 + list_rows ))
    _UI_DIARY_LIST_X2=$(( 2 + lw ))
    _UI_DIARY_OFFSET="$start"
    _UI_DIARY_TWO="$two"
    if (( n == 0 )); then
        L+=("${_UI_DIM}No entries match.${_UI_RST}")
    fi
    for (( i = start; i < n && i < start + list_rows; i++ )); do
        row="${_UI_DIARY_ROWS[i]}"
        IFS=$'\x1f' read -r ds mood body upd flag <<< "$row"
        y=$(( 10#${ds:0:4} )); m=$(( 10#${ds:5:2} )); d=$(( 10#${ds:8:2} ))
        _tg_cal_weekday wd "$y" "$m" "$d"
        mon="${_TG_CAL_MONTHS[m - 1]:0:3}"
        printf -v label '%s %02d %s %d' "${wnames[wd]}" "$d" "$mon" "$y"
        if [[ "$flag" == "new" ]]; then
            cell="  ${_UI_ACCENT}Today${_UI_RST} ${_UI_DIM}· not written yet${_UI_RST}"
        elif [[ -n "$mood" ]]; then
            tg_diary_mood_dots dots "$mood"
            _tg_ui_mood_colv mcol "$mood"
            printf -v cell '  %s %s%s %2s%s' "$label" "$mcol" "$dots" "$mood" "$_UI_RST"
        else
            cell="  ${label} ${_UI_DIM}no mood${_UI_RST}"
        fi
        if (( i == _UI_DIARY_IDX )); then
            _tg_ui_selrowv cell "$cell" "$lw"
        else
            _tg_ui_padv cell "$cell" "$lw"
        fi
        L+=("$cell")
    done

    # Reader for the selected entry
    local -a R=() wrapped=()
    row="${_UI_DIARY_ROWS[_UI_DIARY_IDX]:-}"
    if [[ -n "$row" ]]; then
        IFS=$'\x1f' read -r ds mood body upd flag <<< "$row"
        y=$(( 10#${ds:0:4} )); m=$(( 10#${ds:5:2} )); d=$(( 10#${ds:8:2} ))
        _tg_cal_weekday wd "$y" "$m" "$d"
        local -a wfull=(Sunday Monday Tuesday Wednesday Thursday Friday Saturday)
        R+=("${_UI_TITLE}${wfull[wd]}, ${d} ${_TG_CAL_MONTHS[m - 1]} ${y}${_UI_RST}")
        if [[ -n "$mood" ]]; then
            tg_diary_mood_dots dots "$mood"
            _tg_ui_mood_colv mcol "$mood"
            tg_diary_mood_label label "$mood"
            R+=("Mood ${mcol}${dots} ${mood}/10 ${label}${_UI_RST}${upd:+  ${_UI_DIM}edited ${upd}${_UI_RST}}")
        else
            R+=("${_UI_DIM}Mood not set: press ${_UI_KEY}m${_UI_DIM} to rate this day 1-10${_UI_RST}")
        fi
        R+=("")
        local head_n=${#R[@]}
        if [[ "$flag" == "new" || -z "$body" ]]; then
            R+=("${_UI_DIM}Nothing written for this day yet.${_UI_RST}")
            R+=("${_UI_DIM}Press ${_UI_KEY}w${_UI_DIM} (today) or ${_UI_KEY}e${_UI_DIM} (this day) to open your editor and write${_UI_RST}")
            R+=("${_UI_DIM}how the day went: what you did, what was good or bad.${_UI_RST}")
        else
            _tg_ui_wrapv wrapped "$body" "$rw"
            local room=$(( read_rows - head_n )) total=${#wrapped[@]}
            (( room < 1 )) && room=1
            local more="false"
            if (( total > room )); then
                more="true"; room=$(( room - 1 ))
                (( room < 1 )) && room=1
            fi
            local max_scroll=$(( total - room ))
            (( max_scroll < 0 )) && max_scroll=0
            (( _UI_DIARY_SCROLL > max_scroll )) && _UI_DIARY_SCROLL=$max_scroll
            (( _UI_DIARY_SCROLL < 0 )) && _UI_DIARY_SCROLL=0
            for (( i = _UI_DIARY_SCROLL; i < total && i < _UI_DIARY_SCROLL + room; i++ )); do
                R+=("${wrapped[i]}")
            done
            if [[ "$more" == "true" ]]; then
                R+=("${_UI_DIM}── lines $(( _UI_DIARY_SCROLL + 1 ))-$(( i )) of ${total} · J/K scroll ──${_UI_RST}")
            fi
        fi
    fi

    if [[ "$two" == "true" ]]; then
        local left right
        for (( i = 0; i < avail; i++ )); do
            left="${L[i]:-}"
            [[ -z "${L[i]+x}" ]] && printf -v left '%*s' "$lw" ""
            _tg_ui_padv right "${R[i]:-}" "$rw"
            _rd_out+=("${left}${_UI_BORDER} │ ${_UI_RST}${right}")
        done
    else
        _rd_out+=("${L[@]}")
        _rd_out+=("${_UI_BORDER}${rule}${_UI_RST}")
        for (( i = 0; i < read_rows && i < ${#R[@]}; i++ )); do
            _rd_out+=("${R[i]}")
        done
    fi
    _tg_ui_subscreen_footer "$mw" "$body_rows" "$hint" _rd_out
    return 0
}

# ---------------------------------------------------------------------------
# Calendar view [7] state
# ---------------------------------------------------------------------------

_UI_CAL_Y=0
_UI_CAL_M=0
_UI_CAL_D=0

_tg_ui_cal_today() {
    local ty tm td
    printf -v ty '%(%Y)T' -1
    printf -v tm '%(%m)T' -1
    printf -v td '%(%d)T' -1
    _UI_CAL_Y=$(( 10#$ty )); _UI_CAL_M=$(( 10#$tm )); _UI_CAL_D=$(( 10#$td ))
}

_tg_ui_cal_shift_days() {
    local delta="$1" n
    (( delta == 0 )) && return 0
    _tg_cal_to_days n "$_UI_CAL_Y" "$_UI_CAL_M" "$_UI_CAL_D"
    _tg_cal_from_days $(( n + delta )) _UI_CAL_Y _UI_CAL_M _UI_CAL_D
}

# Move by whole months, keeping the day when possible (Jan 31 -> Feb 28).
_tg_ui_cal_shift_months() {
    local idx=$(( _UI_CAL_Y * 12 + _UI_CAL_M - 1 + $1 )) dim
    _UI_CAL_Y=$(( idx / 12 ))
    _UI_CAL_M=$(( idx % 12 + 1 ))
    _tg_cal_days_in_month dim "$_UI_CAL_Y" "$_UI_CAL_M"
    (( _UI_CAL_D > dim )) && _UI_CAL_D=$dim
    return 0
}

_tg_ui_cal_selected_date() {
    local -n _sd_out=$1
    printf -v _sd_out '%04d-%02d-%02d' "$_UI_CAL_Y" "$_UI_CAL_M" "$_UI_CAL_D"
}

# Add a task due on the selected calendar day.
_tg_ui_cal_add_task() {
    if [[ "$_DB_ONLINE" != "true" ]]; then
        _UI_STATUS_MSG="Database offline; cannot add task."
        return 1
    fi
    local day title priority time_part deadline
    _tg_ui_cal_selected_date day
    _tg_ui_prompt title "New task due ${day} (blank cancels): "
    if [[ -z "${title//[[:space:]]/}" ]]; then
        _UI_STATUS_MSG="Cancelled."
        return 0
    fi
    _tg_ui_prompt priority "Priority [low|medium|high|critical] (medium): "
    [[ -z "${priority//[[:space:]]/}" ]] && priority="medium"
    _tg_ui_prompt time_part "Time HH:MM (blank = end of day): "
    time_part="$(tg_trim "$time_part")"
    deadline="$day"
    if [[ -n "$time_part" ]]; then
        if [[ ! "$time_part" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then
            _UI_STATUS_MSG="Invalid time '${time_part}' (use HH:MM)."
            return 1
        fi
        deadline="${day}T${time_part}"
    fi
    _tg_ui_ensure_task_modules
    _tg_ui_run_action tg_task_add "$title" --priority "$(tg_trim "$priority")" --deadline "$deadline" </dev/null
}

# Full-screen month grid: every day is a box listing the tasks due that day.
# Returns 1 (and draws nothing) when the screen is too small for it.
#   _tg_ui_cal_big <width> <rows> <out_array>
_tg_ui_cal_big() {
    local mw="$1" rows="$2"
    local -n _cb_out=$3
    (( mw >= 63 )) || return 1

    local y="$_UI_CAL_Y" m="$_UI_CAL_M" sel="$_UI_CAL_D"
    local ws first_wd days
    _tg_cal_week_start_index ws
    _tg_cal_weekday first_wd "$y" "$m" 1
    _tg_cal_days_in_month days "$y" "$m"
    local lead=$(( (first_wd - ws + 7) % 7 ))
    local weeks=$(( (lead + days + 6) / 7 ))

    # header + header rule + week rules + footer (rule + details)
    local h=$(( (rows - 2 - (weeks - 1) - 2) / weeks ))
    (( h >= 2 )) || return 1

    local ty tm td
    printf -v ty '%(%Y)T' -1; printf -v tm '%(%m)T' -1; printf -v td '%(%d)T' -1
    tm=$((10#$tm)); td=$((10#$td))

    # Column widths: spread the remainder over the first columns.
    local -a cw=()
    local base=$(( (mw - 6) / 7 )) extra=$(( (mw - 6) % 7 )) c
    for (( c = 0; c < 7; c++ )); do
        cw[c]=$(( base + (c < extra ? 1 : 0) ))
    done

    # Tasks per day (from _CAL_ROWS, already sorted by time).
    local -A per_day=() per_n=()
    local row ds t id title prio st ov d
    for row in "${_CAL_ROWS[@]}"; do
        IFS=$'\x1f' read -r ds t id title prio st ov <<< "$row"
        d=$(( 10#${ds:8:2} ))
        per_day[$d]+="${row}"$'\n'
        per_n[$d]=$(( ${per_n[$d]:-0} + 1 ))
    done

    local line rule cell name wdi
    local -a wnames=(Sun Mon Tue Wed Thu Fri Sat)
    # Weekday header
    line=""
    for (( c = 0; c < 7; c++ )); do
        wdi=$(( (ws + c) % 7 ))
        name="${wnames[wdi]}"
        local lp=$(( (cw[c] - ${#name}) / 2 ))
        printf -v cell '%*s%s' "$lp" "" "$name"
        _tg_ui_padv cell "$cell" "${cw[c]}"
        if (( wdi == 0 || wdi == 6 )); then
            cell="${_UI_DIM}${cell}${_UI_RST}"
        else
            cell="${_UI_BOLD}${cell}${_UI_RST}"
        fi
        (( c > 0 )) && line+="${_UI_BORDER}│${_UI_RST}"
        line+="$cell"
    done
    _cb_out+=("$line")

    local sep=""
    for (( c = 0; c < 7; c++ )); do
        _tg_ui_rulev rule "─" "${cw[c]}"
        (( c > 0 )) && sep+="┼"
        sep+="$rule"
    done
    sep="${_UI_BORDER}${sep}${_UI_RST}"
    _cb_out+=("$sep")

    local w r k day n txt icon col shown more
    for (( w = 0; w < weeks; w++ )); do
        for (( r = 0; r < h; r++ )); do
            line=""
            for (( c = 0; c < 7; c++ )); do
                day=$(( w * 7 + c - lead + 1 ))
                cell=""
                if (( day >= 1 && day <= days )); then
                    n=${per_n[$day]:-0}
                    if (( r == 0 )); then
                        printf -v txt '%2d' "$day"
                        if (( day == sel )); then
                            txt="▸${txt}"
                        else
                            txt=" ${txt}"
                        fi
                        local used=3
                        if (( y == ty && m == tm && day == td )); then
                            cell="${_UI_GREEN}${txt} today${_UI_RST}"
                            used=9
                        else
                            cell="${_UI_WHITE}${txt}${_UI_RST}"
                        fi
                        local dmood="${_UI_CAL_MOOD[$day]:-}" mtxt=""
                        if [[ -n "$dmood" ]]; then
                            local dmcol
                            _tg_ui_mood_colv dmcol "$dmood"
                            mtxt=" ●${dmood}"
                            cell+="${dmcol}${mtxt}${_UI_RST}"
                        elif [[ -n "${_UI_CAL_NOTE[$day]:-}" ]]; then
                            mtxt=" ✎"
                            cell+="${_UI_DIM}${mtxt}${_UI_RST}"
                        fi
                        used=$(( used + ${#mtxt} ))
                        if (( n > 0 )) && (( cw[c] >= 12 )); then
                            local cnt="${n} task"
                            (( n > 1 )) && cnt+="s"
                            (( cw[c] - used - ${#cnt} - 1 < 1 )) && cnt="${n}t"
                            local gap=$(( cw[c] - used - ${#cnt} - 1 ))
                            (( gap >= 1 )) && cell+="$(printf '%*s' "$gap" "")${_UI_DIM}${cnt}${_UI_RST}"
                        fi
                    else
                        # Task line r (1-based); the last line shows "+N more" if needed.
                        k=$(( r - 1 ))
                        shown=$(( h - 1 ))
                        if (( n > shown && shown >= 2 && r == h - 1 )); then
                            more=$(( n - shown + 1 ))
                            cell=" ${_UI_DIM}+${more} more${_UI_RST}"
                        elif (( k < n )); then
                            local -a lines_d=()
                            mapfile -t lines_d <<< "${per_day[$day]}"
                            IFS=$'\x1f' read -r ds t id title prio st ov <<< "${lines_d[k]}"
                            if [[ "$st" == "completed" ]]; then
                                icon="${_UI_GREEN}✓"; col="$_UI_DIM"
                            elif [[ "$ov" == "1" ]]; then
                                icon="${_UI_RED}!"; col="$_UI_RED"
                            else
                                case "$prio" in
                                    critical|high) icon="${_UI_RED}•" ;;
                                    medium)        icon="${_UI_YELLOW}•" ;;
                                    *)             icon="${_UI_BLUE}•" ;;
                                esac
                                col=""
                            fi
                            _tg_ui_truncv txt "$title" "$(( cw[c] - 3 ))"
                            cell=" ${icon}${_UI_RST} ${col}${txt}${_UI_RST}"
                        fi
                    fi
                fi
                if (( day == sel )); then
                    _tg_ui_selrowv cell "$cell" "${cw[c]}"
                else
                    _tg_ui_padv cell "$cell" "${cw[c]}"
                fi
                (( c > 0 )) && line+="${_UI_BORDER}│${_UI_RST}"
                line+="$cell"
            done
            _cb_out+=("$line")
        done
        (( w < weeks - 1 )) && _cb_out+=("$sep")
    done

    # Footer: full details of the selected day.
    _tg_ui_rulev rule "─" "$mw"
    _cb_out+=("${_UI_BORDER}${rule}${_UI_RST}")
    local detail sel_date
    printf -v sel_date '%04d-%02d-%02d' "$y" "$m" "$sel"
    detail="${_UI_TITLE}${sel_date}${_UI_RST} "
    local smood="${_UI_CAL_MOOD[$sel]:-}" snote="${_UI_CAL_NOTE[$sel]:-}"
    if [[ -n "$smood" ]]; then
        local smcol smlabel
        _tg_ui_mood_colv smcol "$smood"
        tg_diary_mood_label smlabel "$smood"
        detail+="${smcol}●${smood} ${smlabel}${_UI_RST} "
    fi
    if [[ -n "${snote// /}" ]]; then
        detail+="${_UI_DIM}✎${_UI_RST} ${snote} ${_UI_DIM}·${_UI_RST} "
    fi
    if (( ${per_n[$sel]:-0} == 0 )); then
        detail+="${_UI_DIM}no tasks due — ${_UI_KEY}a${_UI_DIM} add task · ${_UI_KEY}w${_UI_DIM} write diary${_UI_RST}"
    else
        local -a sel_rows=()
        mapfile -t sel_rows <<< "${per_day[$sel]}"
        for row in "${sel_rows[@]}"; do
            [[ -z "$row" ]] && continue
            IFS=$'\x1f' read -r ds t id title prio st ov <<< "$row"
            detail+=" ${_UI_DIM}${t}${_UI_RST} #${id} ${title} ${_UI_DIM}(${prio}, ${st//_/ })${_UI_RST} ·"
        done
        detail="${detail% ·}"
    fi
    _cb_out+=("$detail")
    return 0
}

# Put the terminal in non-canonical, no-echo mode for the dashboard, so
# pending input is visible to 'read -t 0' and keys are never line-buffered.
_tg_ui_tty_raw() {
    stty -echo -icanon min 1 time 0 2>/dev/null || true
}

_tg_ui_mouse_enabled() {
    case "${TG_UI_MOUSE:-true}" in
        false|0|off|no|FALSE|OFF|NO) return 1 ;;
        *) return 0 ;;
    esac
}

_tg_ui_mouse_on() {
    _tg_ui_mouse_enabled && [[ -t 1 ]] || return 0
    printf '\033[?1000h\033[?1006h'
}

_tg_ui_mouse_off() {
    [[ -t 1 ]] || return 0
    printf '\033[?1006l\033[?1000l'
}

# Handle SGR mouse clicks and scroll wheel using dynamic scope from tg_ui_dashboard.
_tg_ui_handle_mouse() {
    local event="$1"
    local mx="${_UI_MOUSE_X:-0}" my="${_UI_MOUSE_Y:-0}"

    if [[ "$event" == "MOUSE_WHEEL_UP" || "$event" == "MOUSE_WHEEL_DOWN" ]]; then
        if [[ "$active_view" == "8" && "$_UI_DIARY_TWO" == "true" && "$mx" -gt "$_UI_DIARY_LIST_X2" ]]; then
            if [[ "$event" == "MOUSE_WHEEL_UP" ]]; then
                _UI_DIARY_SCROLL=$(( _UI_DIARY_SCROLL - 3 ))
                (( _UI_DIARY_SCROLL < 0 )) && _UI_DIARY_SCROLL=0
            else
                _UI_DIARY_SCROLL=$(( _UI_DIARY_SCROLL + 3 ))
            fi
            return 0
        fi
        if [[ "$event" == "MOUSE_WHEEL_UP" ]]; then
            _tg_ui_handle_move UP
        else
            _tg_ui_handle_move DOWN
        fi
        return 0
    fi

    [[ "$event" == "MOUSE_CLICK" ]] || return 0

    # Click on the tab bar (row 2).
    if (( my == 2 )); then
        local hb tkey x1 x2
        for hb in "${_UI_TAB_HITBOXES[@]}"; do
            IFS=':' read -r tkey x1 x2 <<< "$hb"
            if (( mx >= x1 && mx <= x2 )); then
                if [[ "$tkey" != "$active_view" ]]; then
                    active_view="$tkey"
                    if [[ "$tkey" == "1" ]]; then
                        _tg_ui_refresh_data "1" "false" ""
                    elif [[ "$tkey" == "2" ]]; then
                        _tg_ui_refresh_data "2" "$show_all_tasks" "$search_query"
                        selected_idx=0
                    fi
                fi
                return 0
            fi
        done
        return 0
    fi

    # Click a task row on Dashboard (1) or Tasks (2). Clicking the selected row toggles done.
    if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
        if (( _UI_TASKS_Y1 > 0 && my >= _UI_TASKS_Y1 && my <= _UI_TASKS_Y2 && mx >= 2 && mx <= _UI_TASKS_X2 )); then
            local target_idx=$(( _UI_TASKS_OFFSET + my - _UI_TASKS_Y1 ))
            if (( target_idx >= 0 && target_idx < ${#_UI_TASK_ROWS[@]} )); then
                if (( target_idx == selected_idx )); then
                    _tg_ui_toggle_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                else
                    selected_idx=$target_idx
                fi
            fi
        fi
        return 0
    fi

    # Click a day row in the Diary list (8).
    if [[ "$active_view" == "8" ]]; then
        if (( _UI_DIARY_Y1 > 0 && my >= _UI_DIARY_Y1 && my <= _UI_DIARY_Y2 && mx >= 2 && mx <= _UI_DIARY_LIST_X2 )); then
            local d_idx=$(( _UI_DIARY_OFFSET + my - _UI_DIARY_Y1 ))
            if (( d_idx >= 0 && d_idx < ${#_UI_DIARY_ROWS[@]} )); then
                _UI_DIARY_IDX=$d_idx
                _UI_DIARY_SCROLL=0
            fi
        fi
        return 0
    fi

    # Click the bottom composer row in AI view (5) to ask a question.
    if [[ "$active_view" == "5" ]] && (( _UI_AI_INPUT_ROW > 0 && my == _UI_AI_INPUT_ROW )); then
        _tg_ui_prompt_ai ask
        _tg_ui_flush_input
        return 0
    fi
}

# Discard keys typed while the UI was busy (e.g. waiting on the AI).
_tg_ui_flush_input() {
    local _fi_c
    while read -t 0 2>/dev/null; do
        IFS= read -rsn1 -t 0.01 _fi_c || break
    done
    _UI_PENDING_KEY=""
}

# Tallest the dashboard's top row (Today's Tasks | System) ever needs to be:
# 6 metric rows + blank + header + 8 processes = 16, which also fits the
# 10 tasks loaded below.
_UI_TOP_MAX_ROWS=16
# Activity entries loaded for the dashboard; enough to fill a tall terminal.
_UI_ACTIVITY_LIMIT=30

# Reload task/activity data with the limits and filters appropriate for a view.
_tg_ui_refresh_data() {
    local view="$1" show_all="$2" search_q="$3"
    if [[ "$view" == "2" ]]; then
        _tg_ui_collect_db_data 200 "$show_all" "$search_q"
    else
        _tg_ui_collect_db_data 10 "false" ""
    fi
}

tg_ui_dashboard() {
    local once="false"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: tg dashboard [--once]

Options:
  --once    Render the dashboard once and exit without interactive loop
EOF
                return "$TG_EXIT_OK"
                ;;
            --once|--static)
                once="true"
                shift
                ;;
            *)
                tg_log_error "Unknown option for dashboard: $1"
                return "$TG_EXIT_USAGE"
                ;;
        esac
    done

    _tg_ui_init_colors
    _tg_ui_collect_system_metrics
    _tg_ui_collect_db_data 8 "false" ""
    _tg_ui_focus_init
    _tg_ui_cal_today
    _tg_ui_sync_cal_colors

    if [[ "$once" == "true" || ! -t 0 || ! -t 1 ]]; then
        _tg_ui_render_screen "1" "0" "" "false" ""
        if [[ -t 1 ]]; then
            printf '\n'
        fi
        return "$TG_EXIT_OK"
    fi

    local active_view="1"
    local selected_idx=0
    local _UI_STATUS_MSG=""
    local show_all_tasks="false"
    local search_query=""
    local _UI_AI_LAST_REPLY=""
    local -a _UI_AI_HISTORY=()
    local _UI_AI_CHAT_INPUT="false" _UI_AI_THINKING="false" _UI_AI_STREAM_TEXT="" _UI_AI_SCROLL=0 _UI_AI_INPUT_ROW=0
    local tick_counter=0 backend_ticks=0 diary_ticks=25
    local quit_requested="false"
    local key=""
    local -a view_cycle=(1 2 3 4 5 6 7 8 A)

    # The dashboard runs without errexit: a failing query must never kill the TUI.
    set +e
    _UI_STTY_SAVED="$(stty -g 2>/dev/null || true)"

    _tg_ui_cleanup() {
        _tg_ui_mouse_off
        [[ -n "$_UI_STTY_SAVED" ]] && stty "$_UI_STTY_SAVED" 2>/dev/null
        tput cnorm 2>/dev/null || true
        tput rmcup 2>/dev/null || true
    }
    trap '_tg_ui_cleanup' EXIT
    trap 'quit_requested="true"' INT TERM HUP
    trap 'tick_counter=5' WINCH

    tput smcup 2>/dev/null || true
    tput civis 2>/dev/null || true
    _tg_ui_tty_raw
    _tg_ui_mouse_on
    printf '\033[2J'
    # Each frame is one write: home the cursor, draw, clear leftovers, wrapped
    # in synchronized-update mode (ignored by terminals that lack it).
    local _UI_FRAME_PREFIX=$'\033[?2026h\033[H'
    local _UI_FRAME_SUFFIX=$'\033[J\033[?2026l'

    while [[ "$quit_requested" != "true" ]]; do
        # Keep the selection within the loaded rows.
        if (( selected_idx >= ${#_UI_TASK_ROWS[@]} )); then
            selected_idx=$(( ${#_UI_TASK_ROWS[@]} - 1 ))
        fi
        (( selected_idx < 0 )) && selected_idx=0

        _tg_ui_render_screen "$active_view" "$selected_idx" "$_UI_STATUS_MSG" "$show_all_tasks" "$search_query"

        _tg_ui_read_key key
        [[ "$quit_requested" == "true" ]] && break
        [[ "$key" == "MOUSE_IGNORE" ]] && continue
        [[ "$key" != "TICK" ]] && _UI_STATUS_MSG=""

        _tg_ui_focus_tick

        case "$key" in
            MOUSE_CLICK|MOUSE_WHEEL_UP|MOUSE_WHEEL_DOWN)
                _tg_ui_handle_mouse "$key"
                ;;
            TICK)
                _tg_ui_collect_system_metrics
                diary_ticks=$(( diary_ticks + 1 ))
                if (( diary_ticks >= 30 )); then
                    diary_ticks=0
                    if [[ "$_DB_ONLINE" == "true" ]] && declare -F tg_diary_remind_check >/dev/null 2>&1 \
                        && tg_diary_remind_check 2>/dev/null; then
                        _UI_STATUS_MSG="It's ${TG_DIARY_REMIND_AT}: time to write today's diary. Press w."
                    fi
                fi
                tick_counter=$(( tick_counter + 1 ))
                backend_ticks=$(( backend_ticks + 1 ))
                if (( tick_counter >= 5 )); then
                    tick_counter=0
                    # Re-detect PostgreSQL vs SQLite every ~30s so auto mode can switch.
                    if (( backend_ticks >= 30 )); then
                        backend_ticks=0
                        tg_db_reset_backend_cache
                    fi
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                continue
                ;;
            Q)
                quit_requested="true"
                ;;
            q|ESC)
                if [[ "$active_view" != "1" ]]; then
                    active_view="1"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                elif [[ "$key" == "q" ]]; then
                    quit_requested="true"
                fi
                ;;
            1|3|4|5|6|7|8|A|'?')
                active_view="$key"
                [[ "$key" == "1" ]] && _tg_ui_refresh_data "1" "false" ""
                ;;
            2)
                active_view="2"
                _tg_ui_refresh_data "2" "$show_all_tasks" "$search_query"
                selected_idx=0
                ;;
            TAB|BTAB)
                local vi=0 n=${#view_cycle[@]} i
                for (( i = 0; i < n; i++ )); do
                    [[ "${view_cycle[i]}" == "$active_view" ]] && vi=$i
                done
                if [[ "$key" == "TAB" ]]; then
                    vi=$(( (vi + 1) % n ))
                else
                    vi=$(( (vi + n - 1) % n ))
                fi
                active_view="${view_cycle[vi]}"
                _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                selected_idx=0
                ;;
            k)
                if [[ "$active_view" == "A" ]]; then
                    if declare -F tg_load_module >/dev/null 2>&1; then
                        tg_load_module "alerts/rules.sh"
                        tg_load_module "alerts/checker.sh"
                        _tg_ui_run_action tg_alerts_ack all
                    fi
                else
                    _tg_ui_handle_move "$key"
                fi
                ;;
            j|DOWN|UP|h|l|LEFT|RIGHT)
                _tg_ui_handle_move "$key"
                ;;
            g)
                if [[ "$active_view" == "8" ]]; then
                    _UI_DIARY_IDX=0; _UI_DIARY_SCROLL=0
                else
                    selected_idx=0
                fi
                ;;
            G)
                if [[ "$active_view" == "8" ]]; then
                    _UI_DIARY_IDX=$(( ${#_UI_DIARY_ROWS[@]} - 1 )); _UI_DIARY_SCROLL=0
                else
                    selected_idx=$(( ${#_UI_TASK_ROWS[@]} - 1 ))
                fi
                ;;
            J)
                [[ "$active_view" == "8" ]] && _UI_DIARY_SCROLL=$(( _UI_DIARY_SCROLL + 3 ))
                ;;
            K)
                if [[ "$active_view" == "8" ]]; then
                    _UI_DIARY_SCROLL=$(( _UI_DIARY_SCROLL - 3 ))
                    (( _UI_DIARY_SCROLL < 0 )) && _UI_DIARY_SCROLL=0
                fi
                ;;
            w|W)
                if [[ "$active_view" == "7" ]]; then
                    local wday
                    _tg_ui_cal_selected_date wday
                    _tg_ui_diary_write "$wday"
                else
                    local wtoday
                    printf -v wtoday '%(%Y-%m-%d)T' -1
                    _tg_ui_diary_write "$wtoday"
                    if [[ "$active_view" == "8" ]]; then
                        _UI_DIARY_IDX=0; _UI_DIARY_SCROLL=0
                    fi
                fi
                ;;
            E)
                [[ "$active_view" == "8" ]] && _tg_ui_diary_export
                ;;
            x|X|"")
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_toggle_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                elif [[ "$active_view" == "8" && "$key" == "" ]]; then
                    local eday
                    _tg_ui_diary_selected_date eday
                    _tg_ui_diary_write "$eday"
                elif [[ "$active_view" == "5" && "$key" == "" ]]; then
                    _tg_ui_prompt_ai ask
                    _tg_ui_flush_input
                fi
                ;;
            i)
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_start_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            a)
                if [[ "$active_view" == "7" ]]; then
                    _tg_ui_cal_add_task
                elif [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_quick_add_task
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            e)
                if [[ "$active_view" == "8" ]]; then
                    local eday
                    _tg_ui_diary_selected_date eday
                    _tg_ui_diary_write "$eday"
                elif [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_edit_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            d)
                if [[ "$active_view" == "8" ]]; then
                    _tg_ui_diary_delete_selected
                elif [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_delete_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            v)
                if [[ "$active_view" == "2" ]]; then
                    if [[ "$show_all_tasks" == "true" ]]; then
                        show_all_tasks="false"
                        _UI_STATUS_MSG="Showing active & today's tasks."
                    else
                        show_all_tasks="true"
                        _UI_STATUS_MSG="Showing all tasks."
                    fi
                    _tg_ui_refresh_data "2" "$show_all_tasks" "$search_query"
                    selected_idx=0
                fi
                ;;
            /)
                if [[ "$active_view" == "8" ]]; then
                    _tg_ui_prompt _UI_DIARY_Q "Search your diary (blank shows all): "
                    _UI_DIARY_Q="$(tg_trim "$_UI_DIARY_Q")"
                    _UI_DIARY_IDX=0; _UI_DIARY_SCROLL=0
                elif [[ "$active_view" == "2" ]]; then
                    _tg_ui_prompt search_query "Search tasks (blank clears): "
                    search_query="$(tg_trim "$search_query")"
                    _tg_ui_refresh_data "2" "$show_all_tasks" "$search_query"
                    selected_idx=0
                fi
                ;;
            " "|f)
                if [[ "$active_view" == "1" || "$active_view" == "2" || "$active_view" == "3" ]]; then
                    if [[ "$active_view" != "3" ]]; then
                        _UI_FOLLOW_LAST=""
                        _tg_ui_focus_follow_selection "$selected_idx"
                    fi
                    _tg_ui_focus_start_or_toggle
                fi
                ;;
            S|s)
                if [[ "$active_view" == "1" || "$active_view" == "2" || "$active_view" == "3" ]]; then
                    _tg_ui_focus_stop
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            +|=)
                if [[ "$active_view" == "3" || "$active_view" == "1" ]]; then
                    _tg_ui_focus_set_len $(( _FOCUS_PLANNED_MIN + 5 ))
                fi
                ;;
            -|_)
                if [[ "$active_view" == "3" || "$active_view" == "1" ]]; then
                    if (( _FOCUS_PLANNED_MIN > 5 )); then
                        _tg_ui_focus_set_len $(( _FOCUS_PLANNED_MIN - 5 ))
                    else
                        _tg_ui_focus_set_len 1
                    fi
                fi
                ;;
            n)
                if [[ "$active_view" == "3" || "$active_view" == "1" ]]; then
                    _tg_ui_focus_prompt_len
                fi
                ;;
            b|B)
                if [[ "$active_view" == "3" || "$active_view" == "1" ]]; then
                    if [[ "$key" == "B" ]]; then
                        _tg_ui_focus_break_start long
                    else
                        _tg_ui_focus_break_start short
                    fi
                fi
                ;;
            '['|'<')
                if [[ "$active_view" == "7" ]]; then
                    _tg_ui_cal_shift_months -1
                elif [[ "$key" == "<" && "$active_view" == "3" ]]; then
                    _tg_ui_focus_set_len $(( _FOCUS_PLANNED_MIN - 1 ))
                fi
                ;;
            ']'|'>')
                if [[ "$active_view" == "7" ]]; then
                    _tg_ui_cal_shift_months 1
                elif [[ "$key" == ">" && "$active_view" == "3" ]]; then
                    _tg_ui_focus_set_len $(( _FOCUS_PLANNED_MIN + 1 ))
                fi
                ;;
            t)
                if [[ "$active_view" == "5" ]]; then
                    _tg_ui_ai_add_task
                elif [[ "$active_view" == "7" ]]; then
                    _tg_ui_cal_today
                elif [[ "$active_view" == "3" && "$_DB_ONLINE" == "true" ]]; then
                    local tid ttitle=""
                    _tg_ui_prompt tid "Task ID to focus on (blank clears): "
                    tid="$(tg_trim "$tid")"
                    if [[ -z "$tid" ]]; then
                        _FOCUS_TASK_ID=""
                        _FOCUS_TASK_TITLE=""
                        _UI_STATUS_MSG="Cleared focus task."
                    elif [[ "$tid" =~ ^[1-9][0-9]*$ ]]; then
                        if [[ "${_DB_ACTIVE_BACKEND:-postgres}" == "sqlite" ]]; then
                            ttitle="$(_tg_ui_quiet_sqlite "SELECT title FROM tasks WHERE id = ${tid} LIMIT 1;" -noheader)"
                        else
                            ttitle="$(_tg_ui_quiet_psql -t -A -v tid="$tid" -f - <<< "SELECT title FROM tasks WHERE id = :'tid'::BIGINT LIMIT 1;")"
                        fi
                        if [[ -n "$ttitle" ]]; then
                            _FOCUS_TASK_ID="$tid"
                            _FOCUS_TASK_TITLE="$ttitle"
                            _UI_FOLLOW_LAST="$tid"
                            _UI_STATUS_MSG="Focus target: #${tid} ${ttitle}"
                            [[ "$_FOCUS_STATE" != "idle" ]] && _UI_STATUS_MSG+=" (applies to the next session)"
                        else
                            _UI_STATUS_MSG="Task #${tid} not found."
                        fi
                    else
                        _UI_STATUS_MSG="Invalid task ID."
                    fi
                fi
                ;;
            p|P)
                if [[ "$key" == "p" && ( "$active_view" == "3" || "$active_view" == "1" ) ]]; then
                    _tg_ui_focus_next_preset
                elif [[ "$active_view" == "5" ]]; then
                    if [[ "$key" == "P" ]]; then
                        _tg_ui_prompt_ai plan
                    else
                        _tg_ui_prompt_ai ask
                    fi
                    # Drop keys pressed while waiting for the model.
                    _tg_ui_flush_input
                fi
                ;;
            c)
                if [[ "$active_view" == "5" ]]; then
                    _UI_AI_LAST_REPLY=""
                    _UI_AI_HISTORY=()
                    _UI_AI_SCROLL=0
                elif [[ "$active_view" == "A" ]] && declare -F tg_load_module >/dev/null 2>&1; then
                    tg_load_module "monitor/cpu.sh"; tg_load_module "monitor/memory.sh"
                    tg_load_module "monitor/disk.sh"; tg_load_module "monitor/processes.sh"
                    tg_load_module "alerts/rules.sh"; tg_load_module "productivity/reminders.sh"
                    tg_load_module "alerts/checker.sh"
                    printf '\r\033[KRunning alert check...'
                    local check_out
                    check_out="$(tg_alerts_check 2>&1)"
                    _UI_STATUS_MSG="${check_out##*$'\n'}"
                    _tg_ui_cache_clear
                fi
                ;;
            m)
                if [[ "$active_view" == "5" ]]; then
                    _tg_ui_ai_next_model
                elif [[ "$active_view" == "8" ]]; then
                    _tg_ui_diary_mood_selected
                fi
                ;;
            L)
                [[ "$active_view" == "5" ]] && _tg_ui_ai_load
                ;;
            U)
                if [[ "$active_view" == "5" || "$active_view" == "1" ]]; then
                    _tg_ui_ai_unload
                fi
                ;;
            T)
                local ti nt="${_TG_UI_THEMES[0]}"
                for (( ti = 0; ti < ${#_TG_UI_THEMES[@]}; ti++ )); do
                    if [[ "${_TG_UI_THEMES[ti]}" == "${TG_UI_THEME:-default}" ]]; then
                        nt="${_TG_UI_THEMES[(ti + 1) % ${#_TG_UI_THEMES[@]}]}"
                    fi
                done
                _tg_ui_set_theme "$nt"
                ;;
            :)
                _tg_ui_run_command_mode active_view quit_requested
                _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                ;;
            r|R)
                _tg_ui_collect_system_metrics
                tg_db_reset_backend_cache
                _tg_ui_cache_clear
                _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                _UI_STATUS_MSG="Refreshed."
                ;;
            *)
                ;;
        esac

        # The selected task (Dashboard / Tasks) is the next focus target.
        if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
            (( selected_idx >= ${#_UI_TASK_ROWS[@]} )) && selected_idx=$(( ${#_UI_TASK_ROWS[@]} - 1 ))
            (( selected_idx < 0 )) && selected_idx=0
            _tg_ui_focus_follow_selection "$selected_idx"
        fi

        if [[ "$quit_requested" == "true" && "$_FOCUS_STATE" == "running" && "$key" != "TICK" ]]; then
            local answer
            _tg_ui_prompt answer "Focus session is running and will keep tracking in the background. Quit? [y/N]: "
            if [[ ! "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
                quit_requested="false"
                _UI_STATUS_MSG="Staying in Terminal Guardian."
            fi
        fi
    done

    _tg_ui_cleanup
    trap - EXIT INT TERM HUP WINCH
    if [[ "$_FOCUS_STATE" != "idle" ]]; then
        printf "Focus session still %s (%s left). Use 'tg focus status' or 'tg focus stop'.\n" \
            "$_FOCUS_STATE" "$(_tg_ui_focus_format_mmss "$_FOCUS_REMAINING_SEC")"
    fi
    return 0
}
