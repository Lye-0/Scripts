#!/usr/bin/env python3
"""Install/uninstall only LastOutput-owned files and a managed .bashrc block."""
import argparse
import datetime
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile

START = '# >>> LastOutput (managed) >>>'
END = '# <<< LastOutput (managed) <<<'
MARKER = 'LastOutput Bash installation\n'
OWNED = ('lastoutput.py', 'integration.sh', 'python.sh', 'launcher.sh')
CONFIG = 'python-paths'
MANUAL = '''# Run lastoutput to enter a Bash session with output capture.
# Full path also works when ~/.local/bin is not in PATH.
if ! type lastoutput >/dev/null 2>&1; then
    lastoutput() { "$HOME/.local/bin/lastoutput" "$@"; }
fi'''
# Login children are real login shells. Read the ordinary rc body exactly
# once before adding the hook; the sentinel prevents recursive startup.
LOGIN = '''if [[ ${LASTOUTPUT_ACTIVE-} == 1 && ${LASTOUTPUT_LOGIN_BOOTSTRAP-} == 1 ]]; then
    unset LASTOUTPUT_LOGIN_BOOTSTRAP
    source "$HOME/.bashrc"
    if [[ -r ${LASTOUTPUT_INTEGRATION-} ]]; then
        source "$LASTOUTPUT_INTEGRATION" --settings-loaded
    fi
    return
fi'''
AUTO = '''# Keep the original Bash alive until a successfully initialized session exits.
if [[ $- == *i* && -t 0 && -t 1 && -t 2 && -z ${BASH_EXECUTION_STRING-} &&
      -z ${LASTOUTPUT_ACTIVE-} && -z ${LASTOUTPUT_AUTOSTART-} && ${LASTOUTPUT_DISABLE-0} != 1 &&
      ${TERM-} != dumb && -z ${SSH_CONNECTION-} ]]; then
    __lastoutput_auto() {
        local result status=0 completed= terminal= mktemp_bin= rm_bin= stty_bin=
        local -a options=()
        if [[ ! -x $HOME/.local/bin/lastoutput ]]; then
            printf 'LastOutput: launcher missing; continuing ordinary Bash.\\n' >&2
            return 0
        fi
        # Absolute system tools work even before user PATH initialization.
        if [[ -x /usr/bin/mktemp ]]; then mktemp_bin=/usr/bin/mktemp; else mktemp_bin=/bin/mktemp; fi
        if [[ -x /usr/bin/rm ]]; then rm_bin=/usr/bin/rm; else rm_bin=/bin/rm; fi
        if [[ -x /usr/bin/stty ]]; then stty_bin=/usr/bin/stty; else stty_bin=/bin/stty; fi
        if ! result=$("$mktemp_bin" "${TMPDIR:-/tmp}/lastoutput-result.XXXXXXXX"); then
            printf 'LastOutput: cannot create startup status; continuing ordinary Bash.\\n' >&2
            return 0
        fi
        terminal=$("$stty_bin" -g < /dev/tty 2>/dev/null) || terminal=
        if shopt -q login_shell; then options+=(--login); fi
        "$HOME/.local/bin/lastoutput" --auto-result "$result" "${options[@]}" || status=$?
        IFS= read -r completed < "$result" || :
        "$rm_bin" -f -- "$result" || :
        if [[ $completed == completed ]]; then
            exit "$status"
        fi
        if [[ -n $terminal ]]; then "$stty_bin" "$terminal" < /dev/tty 2>/dev/null || :; fi
        printf 'LastOutput: startup/session failed; continuing ordinary Bash.\\n' >&2
        return 0
    }
    __lastoutput_auto
    unset -f __lastoutput_auto
fi'''


def remove_block(text):
    lines = text.splitlines(keepends=True)
    starts = [i for i, line in enumerate(lines) if line.rstrip('\r\n') == START]
    ends = [i for i, line in enumerate(lines) if line.rstrip('\r\n') == END]
    if not starts and not ends:
        return text
    if len(starts) != 1 or len(ends) != 1 or starts[0] >= ends[0]:
        raise ValueError('invalid managed .bashrc block; inspect manually')
    return ''.join(lines[:starts[0]] + lines[ends[0]+1:])


def atomic_write(path, data, mode):
    fd, temp = tempfile.mkstemp(prefix='.lastoutput-', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as out:
            out.write(data)
        os.chmod(temp, mode)
        os.replace(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


def update_rc(rc, text, old):
    if text == old:
        return
    if rc.is_symlink() or (rc.exists() and not rc.is_file()):
        raise ValueError('~/.bashrc is not a regular file; not modifying it')
    mode = stat.S_IMODE(rc.stat().st_mode) if rc.exists() else 0o644
    if rc.exists():
        stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f')
        backup = rc.with_name(rc.name + '.lastoutput-backup.' + stamp)
        shutil.copy2(rc, backup)
        print(f'Backup: {backup}')
    atomic_write(rc, text.encode('utf-8'), mode)


def validate_dir(path):
    if path.is_symlink() or (path.exists() and not path.is_dir()):
        raise ValueError(f'not a regular directory: {path}')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=('install', 'uninstall'))
    parser.add_argument('--auto-start', action='store_true', help='opt in to automatic interactive Bash startup')
    args = parser.parse_args()
    if args.action == 'uninstall' and args.auto_start:
        parser.error('--auto-start is install-only')
    if sys.version_info < (3, 10):
        raise ValueError('Python 3.10 or later required')
    home = Path.home()
    rc = home / '.bashrc'
    if rc.is_symlink() or (rc.exists() and not rc.is_file()):
        raise ValueError('~/.bashrc is not a regular file; not modifying it')
    old = rc.read_bytes().decode('utf-8') if rc.exists() else ''
    clean = remove_block(old)
    base = home / '.local'
    share = base / 'share'
    dest = share / 'lastoutput'
    bindir = base / 'bin'
    link = bindir / 'lastoutput'
    marker = dest / '.managed'
    for path in (base, share, dest, bindir):
        validate_dir(path)
    owned = marker.is_file() and not marker.is_symlink() and marker.read_text() == MARKER
    if dest.exists() and not owned:
        raise ValueError(f'existing unmanaged directory: {dest}')
    if link.is_symlink():
        if link.readlink() not in (dest / 'lastoutput.py', dest / 'launcher.sh'):
            raise ValueError(f'existing unmanaged link: {link}')
    elif link.exists():
        raise ValueError(f'existing unmanaged executable: {link}')
    if owned:
        for name in (*OWNED, CONFIG):
            file = dest / name
            if file.is_symlink() or (file.exists() and not file.is_file()):
                raise ValueError(f'unexpected installed file: {file}')
    if args.action == 'install':
        bash = shutil.which('bash') or '/bin/bash'
        if not bash:
            raise ValueError('Bash is required')
        version = subprocess.check_output([bash, '-c', 'printf "%s.%s" "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"'], text=True)
        if tuple(map(int, version.split('.'))) < (5, 1):
            raise ValueError('Bash 5.1 or later required')
        source = Path(__file__).resolve().parent
        payloads = {name: (source / name).read_bytes() for name in OWNED}
        # Preserve the stable PATH/shim entry and concrete interpreter as fallbacks.
        paths = dict.fromkeys((os.environ.get('LASTOUTPUT_INSTALL_PYTHON', sys.executable),
                               sys.executable, os.path.realpath(sys.executable)))
        if any(not os.path.isabs(p) or '\n' in p or '\r' in p for p in paths):
            raise ValueError('invalid interpreter path')
        block = START + '\n' + LOGIN + '\n' + (AUTO + '\n' if args.auto_start else '') + MANUAL + '\n' + END + '\n'
        # Replace the unsafe legacy exec block before changing its launcher.
        # Even if a later write fails, the managed block falls back to Bash.
        update_rc(rc, block + clean, old)
        dest.mkdir(parents=True, exist_ok=True)
        bindir.mkdir(parents=True, exist_ok=True)
        atomic_write(marker, MARKER.encode(), 0o600)
        for name, data in payloads.items():
            atomic_write(dest / name, data, 0o755 if name in ('lastoutput.py', 'launcher.sh') else 0o644)
        atomic_write(dest / CONFIG, ('\n'.join(paths) + '\n').encode(), 0o600)
        # Atomic replacement also migrates the v0.2.3 Python symlink.
        if not link.is_symlink() or link.readlink() != dest / 'launcher.sh':
            with tempfile.TemporaryDirectory(prefix='.lastoutput-link-', dir=bindir) as tmp:
                replacement = Path(tmp) / 'link'
                replacement.symlink_to(dest / 'launcher.sh')
                os.replace(replacement, link)
        print(f'Installed: {dest}\nLauncher: {link}')
        print('Open a new Bash terminal.' if args.auto_start else 'Open a new Bash terminal and run lastoutput.')
    else:
        update_rc(rc, clean, old)
        if link.is_symlink():
            link.unlink()
        if owned:
            for name in (*OWNED, CONFIG, '.managed'):
                (dest / name).unlink(missing_ok=True)
            try:
                dest.rmdir()
            except OSError:
                print(f'Unrelated files retained: {dest}')
        print('Uninstalled. Exit any active LastOutput session and open a new terminal.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(f'LastOutput: {exc}', file=sys.stderr)
        sys.exit(1)
