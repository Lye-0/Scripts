#!/bin/bash
set -euo pipefail
script_dir=${BASH_SOURCE[0]%/*}
[[ $script_dir != "${BASH_SOURCE[0]}" ]] || script_dir=.
root=$(cd -- "$script_dir/.." && pwd)
source "$root/src/python.sh"
if ! python=$(lastoutput_resolve_python "$HOME/.local/share/lastoutput/python-paths"); then
    printf 'LastOutput: no usable Python 3.10+; check PATH or LASTOUTPUT_PYTHON_OVERRIDE.\n' >&2
    exit 1
fi
export LASTOUTPUT_INSTALL_PYTHON=$python
exec "$python" -I "$root/src/manage.py" uninstall "$@"
