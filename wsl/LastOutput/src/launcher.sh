#!/bin/bash
# The installed entry point must not depend on a Python shebang or initial PATH.
set -u
root=$HOME/.local/share/lastoutput
if [[ ! -r $root/python.sh || ! -r $root/lastoutput.py ]]; then
    printf 'LastOutput: installation incomplete; reinstall.\n' >&2
    exit 1
fi
source "$root/python.sh" || exit 1
if ! python=$(lastoutput_resolve_python "$root/python-paths"); then
    printf 'LastOutput: no usable Python 3.10+; check PATH or LASTOUTPUT_PYTHON_OVERRIDE.\n' >&2
    exit 1
fi
# The launcher is a child of the original Bash: replacing this process is
# safe. Bound Python application startup too, not the lifetime of the session.
if [[ ${1-} == --auto-result ]]; then
    exec "$python" -I -c '
import runpy, signal, sys
def deadline(*_):
    raise TimeoutError("LastOutput startup deadline exceeded")
signal.signal(signal.SIGALRM, deadline)
signal.alarm(30)
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
' "$root/lastoutput.py" "$@"
fi
exec "$python" -I "$root/lastoutput.py" "$@"
