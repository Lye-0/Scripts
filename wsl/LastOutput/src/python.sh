# Bash-only Python resolution shared by launcher, installer and tests.
# No environment manager is sourced or modified here.
lastoutput_python_ok() {
    local candidate=$1 timeout_bin=
    [[ $candidate == /* && -f $candidate && -x $candidate ]] || return 1
    if [[ -x /usr/bin/timeout ]]; then timeout_bin=/usr/bin/timeout
    elif [[ -x /bin/timeout ]]; then timeout_bin=/bin/timeout
    fi
    local probe='import sys; sys.exit(1) if sys.version_info < (3, 10) else None; import argparse, datetime, fcntl, json, pathlib, pty, runpy, secrets, select, shutil, signal, socket, subprocess, tempfile, termios, tty, unicodedata'
    if [[ -n $timeout_bin ]]; then
        "$timeout_bin" -k 1s 5s "$candidate" -I -c "$probe" </dev/null >/dev/null 2>&1
    else
        # Refuse automatic probing if it cannot be bounded.
        return 1
    fi
}
lastoutput_resolve_python() {
    local record=${1-} candidate dir name
    local -a candidates=() dirs=()
    if [[ -n ${LASTOUTPUT_PYTHON_OVERRIDE-} ]]; then
        candidate=$LASTOUTPUT_PYTHON_OVERRIDE
        [[ $candidate == /* ]] && lastoutput_python_ok "$candidate" || return 1
        printf '%s\n' "$candidate"
        return
    fi
    # Scan every PATH entry, not just the first (which may be broken/old).
    IFS=: read -r -a dirs <<< "${PATH-}"
    for name in python3 python; do
        for dir in "${dirs[@]}"; do
            [[ -n $dir ]] || continue
            [[ $dir == /* ]] || dir=$PWD/$dir
            candidates+=("$dir/$name")
        done
    done
    if [[ -n $record && -f $record && -r $record ]]; then
        while IFS= read -r candidate; do candidates+=("$candidate"); done < "$record"
    fi
    # Conventional user bin fallback; not tied to uv or another manager.
    candidates+=("$HOME/.local/bin/python3" "$HOME/.local/bin/python")
    local -A seen=()
    for candidate in "${candidates[@]}"; do
        [[ $candidate == /* && $candidate != *$'\n'* && -z ${seen["$candidate"]-} ]] || continue
        seen["$candidate"]=1
        if lastoutput_python_ok "$candidate"; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}
