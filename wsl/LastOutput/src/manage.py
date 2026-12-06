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
OWNED = ('lastoutput.py', 'integration.sh')
MANUAL = '''# Run lastoutput to enter a Bash session with output capture.
# Full path also works when ~/.local/bin is not in PATH.
if ! type lastoutput >/dev/null 2>&1; then
    lastoutput() { "$HOME/.local/bin/lastoutput" "$@"; }
fi'''
AUTO = '''# Opt-in automatic startup. Only interactive terminal Bash sessions.
if [[ $- == *i* && -t 0 && -t 1 && -t 2 && -z ${BASH_EXECUTION_STRING-} &&
      -z ${LASTOUTPUT_ACTIVE-} && ${LASTOUTPUT_DISABLE-0} != 1 &&
      ${TERM-} != dumb && -z ${SSH_CONNECTION-} &&
      -x $HOME/.local/bin/lastoutput ]]; then
    exec "$HOME/.local/bin/lastoutput"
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
        if link.readlink() != dest / 'lastoutput.py':
            raise ValueError(f'existing unmanaged link: {link}')
    elif link.exists():
        raise ValueError(f'existing unmanaged executable: {link}')
    if owned:
        for name in OWNED:
            file = dest / name
            if file.is_symlink() or (file.exists() and not file.is_file()):
                raise ValueError(f'unexpected installed file: {file}')
    if args.action == 'install':
        bash = shutil.which('bash')
        if not bash:
            raise ValueError('Bash is required')
        version = subprocess.check_output([bash, '-c', 'printf "%s.%s" "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"'], text=True)
        if tuple(map(int, version.split('.'))) < (5, 1):
            raise ValueError('Bash 5.1 or later required')
        dest.mkdir(parents=True, exist_ok=True)
        bindir.mkdir(parents=True, exist_ok=True)
        source = Path(__file__).resolve().parent
        atomic_write(marker, MARKER.encode(), 0o600)
        for name in OWNED:
            atomic_write(dest / name, (source / name).read_bytes(), 0o755 if name.endswith('.py') else 0o644)
        if not link.is_symlink():
            link.symlink_to(dest / 'lastoutput.py')
        block = START + '\n' + (AUTO + '\n' if args.auto_start else '') + MANUAL + '\n' + END + '\n'
        # Prepend so automatic startup does not execute .bashrc twice.
        update_rc(rc, block + clean, old)
        print(f'Installed: {dest}\nLauncher: {link}')
        print('Open a new Bash terminal.' if args.auto_start else 'Open a new Bash terminal and run lastoutput.')
    else:
        update_rc(rc, clean, old)
        if link.is_symlink():
            link.unlink()
        if owned:
            for name in (*OWNED, '.managed'):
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
