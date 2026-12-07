#!/usr/bin/env python3
"""LastOutput 0.2.4: Bash PTY proxy and candidate client (Linux)."""
import errno
import fcntl
import json
import os
import pathlib
import pty
import re
import secrets
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import termios
import tty
import unicodedata

VERSION = '0.2.4'
MAX_BYTES = 512 * 1024
MAX_ITEMS = 5000
MAX_REQUEST = 4 * 1024 * 1024
CSI_SGR = re.compile(rb'\x1b\[[0-9;:]*m')
OSC = re.compile(rb'\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)')


def parse_output(raw):
    """Only ordinary line-oriented output; do not guess a screen's content."""
    cleaned = OSC.sub(b'', CSI_SGR.sub(b'', raw)).replace(b'\r\n', b'\n')
    if any(b < 32 and b not in (9, 10) or b == 127 for b in cleaned):
        return None
    try:
        text = cleaned.decode('utf-8')
    except UnicodeDecodeError:
        return None
    items = text.split()
    return {'source': 'terminal', 'items': items[:MAX_ITEMS],
            'labels': items[:MAX_ITEMS], 'raw': text, 'truncated': len(items) > MAX_ITEMS}


def empty(source='none'):
    return {'source': source, 'items': [], 'labels': [], 'raw': '', 'truncated': False}


def resolve_listing(snapshot, directory):
    """Map only a verified, ordinary single-directory ls listing to paths."""
    if snapshot is None or directory is None:
        return snapshot
    try:
        with os.scandir(directory) as entries:
            names = set()
            for entry in entries:
                name = entry.name
                if name.startswith('.'):
                    continue
                if (len(names) >= MAX_ITEMS or not name.isprintable()
                        or any(ch.isspace() for ch in name)):
                    raise ValueError('ambiguous listing')
                names.add(name)
        items = snapshot['items']
        if (snapshot['truncated'] or len(items) != len(names)
                or set(items) != names):
            raise ValueError('listing does not match directory entries')
        values = [os.path.join(directory, item) for item in items]
        if sum(len(v.encode('utf-8')) for v in values) > MAX_BYTES:
            raise ValueError('path limit exceeded')
        return {**snapshot, 'source': 'ls-paths', 'items': values}
    except (OSError, ValueError, UnicodeError):
        # Never present ambiguous fragments as paths to the wrong directory.
        return {**snapshot, 'source': 'ls-ambiguous', 'items': [], 'labels': []}


class Capture:
    def __init__(self, token):
        self.prefix = b'\x1b]777;LastOutput;' + token.encode() + b';'
        self.pending = b''
        self.ready = False
        self.current = bytearray()
        self.active = False
        self.preserve = False
        self.skipped = False
        self.snapshot = empty()
        self.listing_directory = None
        self.listing_count = 0

    def ordinary(self, data):
        if self.active and not self.skipped:
            if len(self.current) + len(data) > MAX_BYTES:
                self.skipped = True
                self.current.clear()
            else:
                self.current.extend(data)
        return data

    def marker(self, key):
        if key == b'R':
            self.ready = True
        elif key == b'S':
            self.active = True
            self.current.clear()
            self.skipped = False
            self.listing_directory = None
            self.listing_count = 0
        elif key == b'E':
            if self.active and not self.preserve:
                parsed = None if self.skipped else parse_output(bytes(self.current))
                if self.listing_count == 1:
                    parsed = resolve_listing(parsed, self.listing_directory)
                elif self.listing_count > 1 and parsed is not None:
                    parsed = {**parsed, 'source': 'ls-ambiguous', 'items': [], 'labels': []}
                self.snapshot = parsed if parsed is not None else empty('unsupported')
                if parsed is not None and not parsed['items'] and parsed['source'] != 'ls-ambiguous':
                    self.snapshot = empty()
            self.active = False
            self.preserve = False
            self.current.clear()

    def feed(self, data):
        data = self.pending + data
        self.pending = b''
        result = bytearray()
        while data:
            pos = data.find(self.prefix)
            if pos < 0:
                # Hold a partial marker across PTY read boundaries.
                keep = next((n for n in range(min(len(data), len(self.prefix)-1), 0, -1)
                             if data.endswith(self.prefix[:n])), 0)
                result.extend(self.ordinary(data[:-keep] if keep else data))
                self.pending = data[-keep:] if keep else b''
                break
            result.extend(self.ordinary(data[:pos]))
            data = data[pos:]
            size = len(self.prefix) + 2
            if len(data) < size:
                self.pending = data
                break
            key = data[len(self.prefix):len(self.prefix)+1]
            if key in (b'S', b'E', b'R') and data[size-1:size] == b'\x07':
                self.marker(key)
                data = data[size:]
            else:
                result.extend(self.ordinary(data[:1]))
                data = data[1:]
        return bytes(result)

    def request(self, req):
        op = req.get('op')
        if op == 'ls-context':
            if self.active:
                self.listing_count += 1
                self.listing_directory = req['directory']
            return {'ok': True}
        if op == 'get':
            if req.get('preserve'):
                self.preserve = True
            return self.snapshot
        if op == 'clear':
            self.snapshot = empty()
            self.preserve = True
            return {'ok': True}
        raise ValueError('unknown request')


def _files(directory, same):
    with os.scandir(directory) as entries:
        names = sorted(e.name for e in entries if not e.name.startswith('.')
                       and all(c.isprintable() for c in e.name))
    labels, values, used = [], [], 0
    for name in names[:MAX_ITEMS]:
        value = name if same else os.path.join(directory, name)
        used += len(value.encode('utf-8')) + len(name.encode('utf-8'))
        if used > MAX_BYTES:
            break
        labels.append(name)
        values.append(value)
    return {'source': 'files', 'items': values, 'labels': labels,
            'raw': '\n'.join(labels), 'truncated': len(names) > len(labels)}


def recv_line(conn):
    chunks = bytearray()
    while b'\n' not in chunks:
        data = conn.recv(65536)
        if not data:
            raise ValueError('incomplete message')
        chunks.extend(data)
        if len(chunks) > MAX_REQUEST:
            raise ValueError('message too large')
    return json.loads(chunks.split(b'\n', 1)[0])


def send_json(conn, obj):
    conn.sendall(json.dumps(obj, ensure_ascii=True).encode() + b'\n')


def request(op, **kwargs):
    path = os.environ.get('LASTOUTPUT_SOCKET')
    if not path:
        raise ValueError('LastOutput session is not active; run lastoutput first')
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(3)
        conn.connect(path)
        send_json(conn, {'op': op, **kwargs})
        response = recv_line(conn)
    if 'error' in response:
        raise ValueError(response['error'])
    return response


def serve_request(server, capture):
    conn, _ = server.accept()
    with conn:
        conn.settimeout(0.5)
        try:
            req = recv_line(conn)
            if req.get('op') == 'files':
                capture.snapshot = _files(req['directory'], req['same'])
                capture.preserve = True
                response = capture.snapshot
            else:
                response = capture.request(req)
            send_json(conn, response)
        except (ValueError, OSError, KeyError, TypeError) as exc:
            try:
                send_json(conn, {'error': str(exc)})
            except OSError:
                pass


def write_all(fd, data):
    while data:
        data = data[os.write(fd, data):]


def run_shell(auto_result=None, login=False):
    if not all(os.isatty(fd) for fd in (0, 1, 2)):
        raise ValueError('interactive terminal required')
    if os.environ.get('LASTOUTPUT_ACTIVE'):
        raise ValueError('LastOutput is already active')
    if os.environ.get('TERM') in (None, '', 'dumb'):
        raise ValueError('VT-compatible terminal required')
    bash = shutil.which('bash') or '/bin/bash'
    if not os.access(bash, os.X_OK):
        raise ValueError('Bash is not installed')
    hook = pathlib.Path(__file__).resolve().with_name('integration.sh')
    if not hook.is_file():
        raise ValueError('integration file missing; reinstall')
    subprocess.run([bash, '-n', str(hook)], check=True, timeout=5,
                   stdin=subprocess.DEVNULL)
    version = subprocess.check_output([bash, '--noprofile', '--norc', '-c',
                                       'printf "%s.%s" "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"'],
                                      text=True, timeout=5)
    if tuple(map(int, version.split('.'))) < (5, 1):
        raise ValueError('Bash 5.1 or later required')
    token = secrets.token_hex(16)
    capture = Capture(token)
    original = termios.tcgetattr(0)
    with tempfile.TemporaryDirectory(prefix='lastoutput-') as directory:
        os.chmod(directory, 0o700)
        path = os.path.join(directory, 'session.sock')
        with socket.socket(socket.AF_UNIX) as server:
            server.bind(path)
            os.chmod(path, 0o600)
            server.listen(8)
            pid, master = pty.fork()
            if pid == 0:
                try:
                    server.close()
                    termios.tcsetattr(0, termios.TCSANOW, original)
                    env = os.environ.copy()
                    env.update(LASTOUTPUT_ACTIVE='1', LASTOUTPUT_SOCKET=path,
                               LASTOUTPUT_TOKEN=token, LASTOUTPUT_PYTHON=sys.executable,
                               LASTOUTPUT_CLIENT=str(pathlib.Path(__file__).resolve()),
                               LASTOUTPUT_INTEGRATION=str(hook))
                    if auto_result is not None:
                        env['LASTOUTPUT_AUTOSTART'] = '1'
                    if login:
                        env['LASTOUTPUT_LOGIN_BOOTSTRAP'] = '1'
                        argv = [bash, '--login', '-i']
                    else:
                        argv = [bash, '--rcfile', str(hook), '-i']
                    os.execve(bash, argv, env)
                except BaseException as exc:
                    print(f'LastOutput: {exc}', file=sys.stderr)
                    os._exit(1)
            def resize(*_):
                try:
                    size = fcntl.ioctl(0, termios.TIOCGWINSZ, b'\0' * 8)
                    fcntl.ioctl(master, termios.TIOCSWINSZ, size)
                except OSError:
                    pass
            old_winch = signal.signal(signal.SIGWINCH, resize)
            def terminate(signum, _frame):
                raise SystemExit(128 + signum)
            old_term = signal.signal(signal.SIGTERM, terminate)
            old_hup = signal.signal(signal.SIGHUP, terminate)
            try:
                resize()
                tty.setraw(0)
                deadline = time.monotonic() + 20.0
                child_eof = False
                while True:
                    # A real first prompt, with working integration, is required
                    # before auto-start may treat the child as initialized.
                    remaining = None if auto_result is None or capture.ready else deadline - time.monotonic()
                    if remaining is not None and remaining <= 0:
                        raise ValueError('initialization did not reach a working prompt')
                    ready, _, _ = select.select([master, 0, server], [], [], remaining)
                    if not ready:
                        raise ValueError('initialization did not reach a working prompt')
                    if master in ready:
                        try:
                            data = os.read(master, 65536)
                        except OSError as exc:
                            if exc.errno != errno.EIO:
                                raise
                            child_eof = True
                            break
                        if not data:
                            child_eof = True
                            break
                        was_ready = capture.ready
                        output = capture.feed(data)
                        if auto_result is not None and capture.ready and not was_ready:
                            # The bootstrap alarm protects initialization only.
                            signal.alarm(0)
                        write_all(1, output)
                    if server in ready:
                        serve_request(server, capture)
                    if 0 in ready:
                        data = os.read(0, 65536)
                        if not data:
                            break
                        if capture.active:
                            capture.skipped = True
                        write_all(master, data)
            finally:
                # Stop the startup alarm before cleanup (also on failure).
                if auto_result is not None:
                    signal.alarm(0)
                termios.tcsetattr(0, termios.TCSANOW, original)
                signal.signal(signal.SIGWINCH, old_winch)
                signal.signal(signal.SIGTERM, old_term)
                signal.signal(signal.SIGHUP, old_hup)
                os.close(master)
                # Closing the controlling PTY sends SIGHUP to its foreground job.
                # A user program can ignore SIGHUP. Bound cleanup so a closed
                # terminal does not leave the proxy blocked indefinitely.
                status = None
                for sig in (None, signal.SIGTERM, signal.SIGKILL):
                    if sig is not None:
                        try:
                            os.kill(pid, sig)
                        except ProcessLookupError:
                            pass
                    deadline = time.monotonic() + 1.0
                    while time.monotonic() < deadline:
                        reaped, result = os.waitpid(pid, os.WNOHANG)
                        if reaped:
                            status = result
                            break
                        time.sleep(.02)
                    if status is not None:
                        break
                if status is None:
                    _, status = os.waitpid(pid, 0)
            if auto_result is not None:
                if not capture.ready or not child_eof or not os.WIFEXITED(status):
                    raise ValueError('session did not complete normally')
                # Independent status channel: even exit 1/125 is a normal exit,
                # not a startup failure. Write only after the terminal is restored.
                pathlib.Path(auto_result).write_text('completed\n', encoding='ascii')
            code = os.waitstatus_to_exitcode(status)
            return code if code >= 0 else 128 - code


def visible(value):
    return ''.join(c if c.isprintable() else '?' for c in value)


def clip(value, width):
    result = ''
    used = 0
    for ch in visible(value):
        w = 0 if unicodedata.combining(ch) else 2 if unicodedata.east_asian_width(ch) in 'WF' else 1
        if used + w > width:
            break
        result += ch
        used += w
    return result + ' ' * max(0, width - used)


def read_key(fd):
    ch = os.read(fd, 1)
    if ch != b'\x1b':
        return ch
    result = ch
    if select.select([fd], [], [], 0.12)[0]:
        result += os.read(fd, 1)
        if result in (b'\x1b[', b'\x1bO'):
            while len(result) < 12 and select.select([fd], [], [], 0.12)[0]:
                result += os.read(fd, 1)
                if result[-1:] in b'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz~':
                    break
    return result


def choose(snapshot):
    items, labels = snapshot['items'], snapshot['labels']
    if not items:
        return None
    if len(items) == 1:
        return items[0]
    try:
        fd = os.open('/dev/tty', os.O_RDWR)
    except OSError:
        raise ValueError('selection menu requires an interactive terminal')
    original = termios.tcgetattr(fd)
    index, digits = 0, ''
    try:
        tty.setraw(fd)
        write_all(fd, b'\x1b[?1049h\x1b[?25l')
        while True:
            size = os.get_terminal_size(fd)
            cols = 2 if size.columns >= 64 else 1
            rows = max(1, size.lines - 5)
            page_size = rows * cols
            first = (index // page_size) * page_size
            width = max(8, size.columns // cols - 1)
            lines = ['LastOutput  |  Alt+O / Esc: cancel',
                     f'{index+1}/{len(items)}  Number: {digits or "-"}', '']
            for start in range(first, min(first + page_size, len(items)), cols):
                cells = []
                for i in range(start, min(start+cols, len(items))):
                    s = clip(f'{i+1}. {labels[i]}', width)
                    cells.append(('\x1b[7m' + s + '\x1b[0m') if i == index else s)
                lines.append(' '.join(cells))
            lines += ['', 'HJKL / arrows / Tab / number + Enter']
            write_all(fd, ('\x1b[H\x1b[2J' + '\r\n'.join(lines)).encode('utf-8', 'replace'))
            k = read_key(fd)
            if k in (b'', b'\x1b', b'\x1bo', b'\x1bO', b'\x03', b'\x04'):
                return None
            if k in (b'\r', b'\n'):
                if digits and not 1 <= int(digits) <= len(items):
                    write_all(fd, b'\a')
                    continue
                return items[int(digits)-1 if digits else index]
            if len(k) == 1 and k.isdigit():
                if len(digits) < 8:
                    digits += k.decode()
                continue
            if k in (b'\x7f', b'\x08'):
                digits = digits[:-1]
                continue
            movement = {b'h':-1, b'H':-1, b'\x1b[D':-1, b'\x1bOD':-1,
                        b'l':1, b'L':1, b'\x1b[C':1, b'\x1bOC':1,
                        b'j':cols, b'J':cols, b'\x1b[B':cols, b'\x1bOB':cols,
                        b'k':-cols, b'K':-cols, b'\x1b[A':-cols, b'\x1bOA':-cols,
                        b'\t':1, b'\x1b[Z':-1}.get(k)
            if movement is not None:
                index = (index + movement) % len(items)
                digits = ''
    finally:
        try:
            write_all(fd, b'\x1b[?25h\x1b[?1049l')
        finally:
            termios.tcsetattr(fd, termios.TCSANOW, original)
            os.close(fd)


# Accept PowerShell-style option names alongside the original Bash flags.
OPTION_ALIASES = {'-List': '--list', '-All': '--all', '-Raw': '--raw',
                  '-Status': '--status', '-Clear': '--clear', '-Files': '--files',
                  '-Pick': '--pick'}


def select_items(snapshot, args):
    items = snapshot['items']
    if args == ['--all']:
        return items
    if not args or args in (['--pick'], ['--insert']):
        value = choose(snapshot)
        return [] if value is None else [value]
    indices = []
    for arg in args:
        for part in arg.split(','):
            if re.fullmatch(r'-?[0-9]+', part) is None:
                raise ValueError('usage: lo [number ... | --list | --all | --pick | --raw | --status | --clear | --files [directory]]')
            n = int(part)
            if n == 0 or not -len(items) <= n <= len(items):
                raise ValueError(f'candidate number out of range: {n}')
            indices.append(n-1 if n > 0 else n)
    return [items[n] for n in indices]


def client(args):
    if len(args) == 2 and args[0] == '--ls-context':
        directory = os.path.realpath(args[1], strict=True)
        if directory != os.getcwd():
            request('ls-context', directory=directory)
        return 0
    args0 = bool(args and args[0] == '--args0')
    if args0:
        args = args[1:]
    if args:
        args = [OPTION_ALIASES.get(args[0], args[0]), *args[1:]]
    if args0:
        # Only selectors are valid in the argv protocol. The trailing NUL
        # record confirms all arguments were transmitted successfully.
        snapshot = request('get', preserve=True)
        values = select_items(snapshot, args)
        if not values:
            return 1
        if any(not v or '\0' in v for v in values):
            raise ValueError('invalid argument value')
        sys.stdout.buffer.write(b''.join(v.encode('utf-8') + b'\0' for v in values) + b'\0')
        return 0
    if args == ['--clear']:
        request('clear')
        return 0
    if args and args[0] == '--files':
        if len(args) > 2:
            raise ValueError('usage: lo --files [directory]')
        directory = os.path.abspath(args[1] if len(args) == 2 else '.')
        snapshot = request('files', directory=directory, same=directory == os.getcwd())
        args = ['--list']
    else:
        snapshot = request('get', preserve=args != ['--insert'])
    if args == ['--list']:
        if snapshot['source'] == 'ls-ambiguous':
            print('LastOutput: ambiguous directory listing; use lo -Files <directory>', file=sys.stderr)
        for i, label in enumerate(snapshot['labels'], 1):
            print(f'{i}. {visible(label)}')
    elif args == ['--status']:
        print(f"source={snapshot['source']} count={len(snapshot['items'])} truncated={snapshot['truncated']}")
    elif args == ['--raw']:
        sys.stdout.write(snapshot['raw'])
    else:
        values = select_items(snapshot, args)
        if not values:
            return 0 if args == ['--all'] else 1
        print('\n'.join(values))
    return 0


def main():
    try:
        if len(sys.argv) > 1 and sys.argv[1] == 'client':
            return client(sys.argv[2:])
        if sys.argv[1:] == ['--version']:
            print(VERSION)
            return 0
        if len(sys.argv) in (3, 4) and sys.argv[1] == '--auto-result':
            if len(sys.argv) == 4 and sys.argv[3] != '--login':
                raise ValueError('invalid startup options')
            return run_shell(auto_result=sys.argv[2], login=len(sys.argv) == 4)
        if sys.argv[1:]:
            raise ValueError('usage: lastoutput [--version]')
        return run_shell()
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        print(f'LastOutput: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
