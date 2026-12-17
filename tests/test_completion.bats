#!/usr/bin/env bats

load test_helper

setup() {
    tg_test_setup
    # The completion scripts call `tg`, so put this checkout's tg first in PATH.
    mkdir -p "$TG_TEST_TMP/bin"
    ln -s "$TG_BIN" "$TG_TEST_TMP/bin/tg"
    export PATH="$TG_TEST_TMP/bin:$PATH"
}
teardown() { tg_test_teardown; }

# Complete a command line in bash, e.g. _bash_complete tg focus start --preset ""
_bash_complete() {
    run bash -c '
        source "$1/completions/tg.bash"; shift
        COMP_WORDS=("$@"); COMP_CWORD=$(( ${#COMP_WORDS[@]} - 1 ))
        _tg
        printf "%s\n" "${COMPREPLY[@]}"' _ "$PROJECT_ROOT" "$@"
}

@test "tg completion prints the bash and zsh scripts" {
    run "$TG_BIN" completion bash
    [ "$status" -eq 0 ]
    [[ "$output" == *"complete -F _tg tg"* ]]
    run "$TG_BIN" completion zsh
    [ "$status" -eq 0 ]
    [[ "$output" == "#compdef tg"* ]]
    run "$TG_BIN" completion fish
    [ "$status" -ne 0 ]
    run "$TG_BIN" completion --help
    [[ "$output" == *"source <(tg completion bash)"* ]]
}

@test "bash completes commands, subcommands and options" {
    _bash_complete tg di
    [ "$output" = "diary" ]
    _bash_complete tg diary ""
    [[ "$output" == *"write"* && "$output" == *"remind"* ]]
    _bash_complete tg focus start --p
    [ "$output" = "--preset" ]
    _bash_complete tg task add x -p ""
    [ "$output" = $'low\nmedium\nhigh\ncritical' ]
    _bash_complete tg -c /tmp/cfg focus st
    [ "$output" = $'start\nstatus\nstop' ]
    _bash_complete tg calendar --week-start ""
    [ "$output" = $'sun\nmon\nsat' ]
}

@test "bash completes task IDs, categories and presets from the database" {
    "$TG_BIN" task add "Finish OS lab" -c "Study Group" >/dev/null
    "$TG_BIN" task add "Done one" >/dev/null
    "$TG_BIN" task complete 2 >/dev/null
    _bash_complete tg task complete ""
    [ "$output" = "1" ]
    _bash_complete tg task add x --category St
    [ "$output" = "Study Group" ]
    _bash_complete tg focus start --preset po
    [ "$output" = "pomodoro" ]
}

@test "completion helpers print values with descriptions" {
    "$TG_BIN" task add "Title: with colon" >/dev/null
    run "$TG_BIN" completion __tasks
    [ "$output" = $'1\tTitle: with colon' ]
    run "$TG_BIN" completion __presets
    [[ "$output" == *$'pomodoro\t25 min'* ]]
    run env TG_OLLAMA_HOST=http://127.0.0.1:9 "$TG_BIN" completion __models
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "every subcommand in the help is offered by both completion scripts" {
    local cmd sub line bash_line
    for cmd in task category focus reminder system alerts ai report diary db; do
        bash_line="$(grep -E "^ +${cmd}[|)].*_tg_complete_words" "$PROJECT_ROOT/completions/tg.bash")"
        [ -n "$bash_line" ]
        while IFS= read -r line; do
            sub="$(awk '{print $1}' <<< "$line")"
            [[ "$sub" =~ ^[a-z][a-z-]*$ ]] || continue
            if [[ " ${bash_line} " != *" ${sub} "* && " ${bash_line} " != *"\"${sub} "* && " ${bash_line} " != *" ${sub}\""* ]]; then
                echo "bash completion lacks: tg $cmd $sub"
                return 1
            fi
            if ! grep -q "'${sub}:" "$PROJECT_ROOT/completions/_tg"; then
                echo "zsh completion lacks: tg $cmd $sub"
                return 1
            fi
        done < <("$TG_BIN" "$cmd" --help 2>&1 | sed -n '/^Subcommands:/,/^$/p' | grep -E '^  [a-z]')
    done
}

@test "zsh completion loads and registers for tg" {
    command -v zsh >/dev/null 2>&1 || skip "zsh is not installed"
    run zsh -n "$PROJECT_ROOT/completions/_tg"
    [ "$status" -eq 0 ]
    run zsh -fc 'autoload -Uz compinit; compinit -u -d "$1/zcompdump"; eval "$(tg completion zsh)"; print -- "${_comps[tg]}"' _ "$TG_TEST_TMP"
    [ "$status" -eq 0 ]
    [ "$output" = "_tg" ]
}
