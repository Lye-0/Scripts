# Bash rcfile for the dedicated LastOutput Bash session.
# Load ordinary user settings before installing hooks.
if [[ -r $HOME/.bashrc ]]; then
    source "$HOME/.bashrc"
fi
if [[ $- != *i* || -z ${LASTOUTPUT_ACTIVE-} ]]; then
    return
fi
if (( BASH_VERSINFO[0] < 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 1) )); then
    printf 'LastOutput: Bash 5.1 or later required.\n' >&2
    return
fi
if type lo &>/dev/null; then
    printf 'LastOutput: existing lo command; integration not enabled.\n' >&2
    return
fi
# PS0 is printed after a complete command is read, before it executes.
PS0+=$'\e]777;LastOutput;'"$LASTOUTPUT_TOKEN"$';S\a'
__lastoutput_prompt() {
    local status=$?
    printf '\e]777;LastOutput;%s;E\a' "$LASTOUTPUT_TOKEN" > /dev/tty
    return "$status"
}
# Preserve existing prompt commands and their initial $? value.
if [[ $(declare -p PROMPT_COMMAND 2>/dev/null) == 'declare -a '* ]]; then
    PROMPT_COMMAND=(__lastoutput_prompt "${PROMPT_COMMAND[@]}")
else
    PROMPT_COMMAND=(__lastoutput_prompt "${PROMPT_COMMAND-}")
fi
lo() {
    local -a __lo_selectors=() __lo_targets=()
    # An initial selector followed by a command executes in this shell.
    # With no command, retain the original client/output interface.
    case ${1-} in
        -Pick|--pick|-All|--all)
            __lo_selectors=("$1")
            shift
            ;;
        *)
            while [[ ${1-} =~ ^-?[0-9]+(,-?[0-9]+)*$ ]]; do
                __lo_selectors+=("$1")
                shift
            done
            ;;
    esac
    if (( ${#__lo_selectors[@]} == 0 || $# == 0 )); then
        "$LASTOUTPUT_PYTHON" "$LASTOUTPUT_CLIENT" client "${__lo_selectors[@]}" "$@"
        return $?
    fi
    # Optional separator for an otherwise ambiguous command name.
    if [[ $1 == -- ]]; then shift; fi
    if (( $# == 0 )); then
        printf 'LastOutput: missing command after --\n' >&2
        return 1
    fi
    # NUL-delimited argv, plus an empty completion record. No eval, word
    # splitting, or command substitution. The client validates every index
    # before writing; cancellation/error produces no completion record.
    mapfile -d '' -t __lo_targets < <(
        "$LASTOUTPUT_PYTHON" "$LASTOUTPUT_CLIENT" client --args0 "${__lo_selectors[@]}"
    ) || return 1
    if (( ${#__lo_targets[@]} < 2 )) || [[ -n ${__lo_targets[-1]} ]]; then
        return 1
    fi
    unset '__lo_targets[-1]'
    "$@" "${__lo_targets[@]}"
}
__lastoutput_insert() {
    local before after selected quoted
    before=${READLINE_LINE:0:READLINE_POINT}
    after=${READLINE_LINE:READLINE_POINT}
    # Only insert at a word boundary in a simple unquoted line. Do not guess
    # the quoting/expansion context of a complex shell expression.
    if [[ -n $before && $before != *[[:space:]] ]] ||
       [[ -n $after && $after != [[:space:]]* ]] ||
       [[ $before == *[\'\"\`\$\\\#\;\|\&\(\)\<\>]* ]]; then
        printf '\a' > /dev/tty
        return
    fi
    selected=$("$LASTOUTPUT_PYTHON" "$LASTOUTPUT_CLIENT" client --insert) || return 0
    printf -v quoted '%q' "$selected"
    READLINE_LINE=$before$quoted$after
    READLINE_POINT=$((${#before} + ${#quoted}))
}
# GNU Readline uses ESC o for Alt+O (lowercase o). Refuse an occupied key.
# In Emacs mode, Alt+O normally has no assignment. In Vi mode, only insert map.
__lastoutput_bind() {
    local map=$1 line
    # bind -p prints functions, -s macros, -X shell commands.
    if { bind -m "$map" -p; bind -m "$map" -s; bind -m "$map" -X; } 2>/dev/null |
       grep -Eq '^"\\(e|M-)o":'; then
        printf 'LastOutput: Alt+O already assigned in %s; leaving unchanged.\n' "$map" >&2
        return
    fi
    bind -m "$map" -x '"\eo":__lastoutput_insert'
}
__lastoutput_bind emacs-standard
__lastoutput_bind vi-insert
unset -f __lastoutput_bind
