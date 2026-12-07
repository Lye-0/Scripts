#!/usr/bin/env python3
"""Standard-library unit, installer, and actual Bash PTY integration tests."""
import errno
import fcntl
import importlib.util
import os
from pathlib import Path
import pty
import select
import shlex
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / 'src'
spec = importlib.util.spec_from_file_location('lastoutput', SRC / 'lastoutput.py')
lo = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lo)


class CaptureTests(unittest.TestCase):
    def test_parse(self):
        self.assertEqual(lo.parse_output(b'\x1b[31malpha\x1b[0m\tbeta\r\n')['items'], ['alpha', 'beta'])
        self.assertEqual(lo.parse_output('日本語\n'.encode())['items'], ['日本語'])
        self.assertIsNone(lo.parse_output(b'\x1b[?1049hfoo'))
        self.assertIsNone(lo.parse_output(b'progress\rrewritten'))
        self.assertIsNone(lo.parse_output(b'\xff'))
    def test_boundaries(self):
        cap = lo.Capture('abc')
        start, end = cap.prefix+b'S\x07', cap.prefix+b'E\x07'
        data = b'PROMPT' + start + b'alpha beta\r\n' + end + b'PROMPT'
        actual = b''.join(cap.feed(bytes([byte])) for byte in data)
        self.assertEqual(actual, b'PROMPTalpha beta\r\nPROMPT')
        self.assertEqual(cap.snapshot['items'], ['alpha', 'beta'])
        cap.feed(start); cap.request({'op':'get','preserve':True}); cap.feed(b'error'+end)
        self.assertEqual(cap.snapshot['items'], ['alpha','beta'])
        cap.feed(start + end)
        self.assertEqual(cap.snapshot['source'], 'none')
        cap.feed(start+b'a'*(lo.MAX_BYTES+1)+end)
        self.assertEqual(cap.snapshot['source'], 'unsupported')
        cap.feed(start+b'new'+end)
        cap.request({'op':'clear'})
        cap.feed(start+end)
        self.assertEqual(cap.snapshot['items'], [])
    def test_files(self):
        with tempfile.TemporaryDirectory() as d:
            Path(d,'My Project').mkdir(); Path(d,'日本語').touch(); Path(d,'.hidden').touch()
            snap = lo._files(d, False)
            self.assertEqual(snap['items'], [str(Path(d,'My Project')), str(Path(d,'日本語'))])
            self.assertEqual(lo._files(d,True)['items'], ['My Project','日本語'])


class Terminal:
    def __init__(self, argv, home, cwd, extra_env=None):
        self.pid, self.fd = pty.fork()
        self.reaped = False
        if self.pid == 0:
            # A background test runner can inherit ignored SIGINT/SIGQUIT.
            signal.signal(signal.SIGINT, signal.SIG_DFL)
            signal.signal(signal.SIGQUIT, signal.SIG_DFL)
            env = dict(os.environ, HOME=str(home), TERM='xterm-256color', HISTFILE='/dev/null')
            for k in list(env):
                if k.startswith('LASTOUTPUT_') or k == 'SSH_CONNECTION':
                    env.pop(k)
            env.update(extra_env or {})
            os.chdir(cwd)
            os.execvpe(argv[0], argv, env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 80, 0, 0))
        self.buf = b''
    def send(self, value):
        os.write(self.fd, value.encode() if isinstance(value,str) else value)
    def expect(self, value, seconds=6):
        value = value.encode() if isinstance(value,str) else value
        end = time.monotonic()+seconds
        while value not in self.buf:
            remain = end-time.monotonic()
            if remain <= 0 or not select.select([self.fd],[],[],remain)[0]:
                raise AssertionError(f'missing {value!r}; got {self.buf[-2000:]!r}')
            try:
                data = os.read(self.fd,65536)
            except OSError as e:
                if e.errno != errno.EIO: raise
                data = b''
            if not data: raise AssertionError(f'EOF before {value!r}: {self.buf[-2000:]!r}')
            self.buf += data
        self.buf = self.buf.split(value,1)[1]
    def command(self, cmd, output=None):
        self.send(cmd+'\n')
        # The echoed input cannot satisfy an output assertion.
        self.expect(b'\x1b[?2004l')
        if output is not None: self.expect(output)
        self.expect('LOTEST> ')
    def wait_exit(self, seconds=8):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                self.reaped = True
                return os.waitstatus_to_exitcode(status)
            if select.select([self.fd], [], [], .05)[0]:
                try: self.buf += os.read(self.fd, 65536)
                except OSError as exc:
                    if exc.errno != errno.EIO: raise
        raise AssertionError(f'expected shell exit; got {self.buf[-2000:]!r}')
    def close(self):
        try:
            if self.reaped:
                return
            # Clear any active readline buffer, then exit a normal prompt.
            try:
                self.send(b'\x03')
                time.sleep(.05)
                self.send(b'exit\n')
            except OSError:
                pass
            for sig in (None, 15, 9):
                if sig is not None:
                    try: os.kill(self.pid, sig)
                    except ProcessLookupError: pass
                end = time.monotonic()+1.5
                while time.monotonic()<end:
                    pid, status = os.waitpid(self.pid, os.WNOHANG)
                    if pid: return
                    if select.select([self.fd],[],[],.05)[0]:
                        try: os.read(self.fd,65536)
                        except OSError: pass
            os.waitpid(self.pid,0)
        finally:
            os.close(self.fd)



class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.rc = self.home / '.bashrc'
        self.original = b"PS1='LOTEST> '\nexport HISTFILE=/dev/null\n"
        self.rc.write_bytes(self.original)
        self.cwd = self.home / 'demo'; self.cwd.mkdir()
        (self.cwd/'alpha').mkdir(); (self.cwd/'beta').mkdir()
    def start(self, argv=None):
        t = Terminal(argv or [sys.executable,str(SRC/'lastoutput.py')],self.home,self.cwd)
        self.addCleanup(t.close)
        t.expect('LOTEST> ')
        return t
    def manage(self, script, *args, success=True):
        result = subprocess.run(['bash',str(ROOT/'scripts'/script),*args], env=dict(os.environ,HOME=str(self.home)),capture_output=True,text=True)
        self.assertEqual(result.returncode==0,success,result.stdout+result.stderr)
        return result
    def test_native_ls_and_menu(self):
        t=self.start()
        t.command('ls','alpha')
        t.command('lo --list','2. beta')
        t.command('lo -1','beta')
        t.command('lo 1,2','alpha\r\nbeta')
        t.command('lo 0','out of range')
        t.command('lo --list','2. beta')
        t.send('cd '); t.send(b'\x1bo'); t.expect('LastOutput  |'); t.send(b'2\r'); t.expect('cd beta'); t.send('\n'); t.expect('LOTEST> ')
        t.command('pwd',str(self.cwd/'beta'))
        t.command('cd ..')
        t.command('ls','alpha')
        t.send('echo '); t.send(b'\x1bo'); t.expect('LastOutput  |'); t.send(b'\x1bo'); t.expect(b'\x1b[?1049l'); t.expect('LOTEST> '); t.send(b'\x15'); t.send('lo --list\n'); t.expect('2. beta'); t.expect('LOTEST> ')
        t.command('lo --clear'); t.command('lo --status','count=0')
    def test_substitution_and_paths(self):
        (self.cwd/'My Project').mkdir(); (self.cwd/'日本語').mkdir()
        t=self.start()
        t.command('lo --files','1. My Project')
        t.command('cd "$(lo 1)"'); t.command('pwd',str(self.cwd/'My Project'))
        t.command('lo --files ..','1. My Project')
        t.command('lo 4',str(self.cwd/'日本語'))
        t.send('if target=$(lo); then cd -- "$target"; fi\n'); t.expect('LastOutput  |'); t.send(b'\x1b'); t.expect('LOTEST> ')
        t.command('lo --list','4. 日本語')
        t.command('pwd',str(self.cwd/'My Project'))
        t.command('cd ..'); t.command('lo --files','1. My Project')
        t.send('cd '); t.send(b'\x1bo'); t.expect('LastOutput  |'); t.send(b'1\r'); t.expect('cd My\\ Project'); t.send('\n'); t.expect('LOTEST> ')
        t.command('pwd',str(self.cwd/'My Project'))
    def test_execute_candidates(self):
        (self.cwd/'My Project').mkdir()
        (self.cwd/"quote's $(touch BAD)").mkdir()
        t=self.start()
        t.command('lo --files','1. My Project')
        t.command('lo -List','1. My Project')
        t.command('lo 1 cd')
        t.command('pwd',str(self.cwd/'My Project'))
        t.command('cd ..')
        t.command('lo --files','1. My Project')
        t.command("lo 1,2 printf '<%s>\\n'",'<My Project>\r\n<alpha>')
        t.command("lo -All printf '[%s]\\n'", "[quote's $(touch BAD)]")
        self.assertFalse((self.cwd/'BAD').exists())
        t.command('lo -1 cd')
        t.command('pwd',str(self.cwd/"quote's $(touch BAD)"))
        t.command('cd ..')
        t.command('lo --files','1. My Project')
        t.command('lo 1,999 touch','out of range')
        t.command('lo -List','1. My Project')
        t.send('lo -Pick cd\n'); t.expect('LastOutput  |'); t.send(b'\x1b'); t.expect('LOTEST> ')
        t.command('lo -List','1. My Project')
        t.send('lo -Pick cd\n'); t.expect('LastOutput  |'); t.send(b'1\r'); t.expect('LOTEST> ')
        t.command('pwd',str(self.cwd/'My Project'))
        t.command('lo --clear')
        t.command('lo -All cd')
        t.command('pwd',str(self.cwd/'My Project'))
        t.command('cd ..')
        t.command('lo --files','1. My Project')
        t.command("lo 2 bash -c 'exit 7' _")
        t.command('echo "$?"','7')
        self.assertFalse((self.cwd/'BAD').exists())

    def test_implicit_pick_command(self):
        parent = self.cwd/'single'; parent.mkdir()
        child = parent/'bbbbbbb'; child.mkdir()
        t=self.start()
        t.command('cd single'); t.command('ls','bbbbbbb')
        t.command('lo cd'); t.command('pwd',str(child))
        t.command('lo -Clear'); t.command('lo cd')
        t.command('echo "$?"','1'); t.command('pwd',str(child))
        t.command('cd ../..'); t.command('ls','alpha')
        t.send('lo cd\n'); t.expect('LastOutput  |'); t.send(b'\x1b'); t.expect('LOTEST> ')
        t.command('lo -List','2. beta')
        t.send('lo cd\n'); t.expect('LastOutput  |'); t.send(b'2\r'); t.expect('LOTEST> ')
        t.command('pwd',str(self.cwd/'beta'))
        t.command('ls ../','alpha')
        t.send('lo cd\n'); t.expect('LastOutput  |'); t.send(b'1\r'); t.expect('LOTEST> ')
        t.command('pwd',str(self.cwd/'alpha'))
        t.command('cd ..'); t.command('ls','alpha')
        t.send("lo printf '[%s]\\n'\n"); t.expect('LastOutput  |'); t.send(b'2\r'); t.expect('[beta]'); t.expect('LOTEST> ')
        t.command('lo -List','2. beta')
        t.command('lo 1','alpha')
        t.command('lo 1,invalid','usage: lo')
        t.command('lo -Unknown','usage: lo')
        t.command('lo -List','2. beta')

    def test_ls_directory_context(self):
        (self.home/'Scripts').mkdir()
        (self.home/'llm').mkdir()
        self.rc.write_bytes(self.original+b"export LC_ALL=C\nalias ls='ls --color=auto'\n")
        t=self.start()
        t.command('cd ../llm')
        t.command('ls ../','Scripts')
        t.command('lo -List','1. Scripts')
        t.command('lo -Status','source=ls-paths')
        t.command('lo 1',str(self.home/'Scripts'))
        t.command('lo 1 cd')
        t.command('pwd',str(self.home/'Scripts'))
        t.command('ls ../','Scripts')
        t.send('cd '); t.send(b'\x1bo'); t.expect('LastOutput  |'); t.send(b'2\r'); t.expect('cd '+str(self.home/'demo')); t.send('\n'); t.expect('LOTEST> ')
        t.command('pwd',str(self.home/'demo'))
        t.command('cd ../Scripts'); t.command('ls ../demo','alpha'); t.command('lo 1',str(self.cwd/'alpha'))
        t.command('lo 1 cd'); t.command('pwd',str(self.cwd/'alpha'))
        t.command('ls ..','beta'); t.command('lo 2 cd'); t.command('pwd',str(self.cwd/'beta'))
        (self.cwd/'My Project').mkdir()
        t.command('ls ../','Project'); t.command('lo -Status','source=ls-ambiguous')
        t.command('lo -List','ambiguous directory listing')
        t.command('lo -Files ..','1. My Project'); t.command('lo 1 cd')
        t.command('pwd',str(self.cwd/'My Project'))
        t.command('ls /nonexistent-lastoutput-path'); t.command('echo "$?"','2')
        t.command('printf "alpha beta\\n"','alpha beta'); t.command('lo -Status','source=terminal')

    def test_native_exit_status_and_interaction(self):
        self.rc.write_bytes(self.original+b'PROMPT_COMMAND=\'saved_status=$?\'\n')
        t=self.start()
        t.command("bash -c 'exit 7'")
        t.command('echo "$saved_status"','7')
        # Wait for the foreground process to start, not just Readline to finish.
        t.send("bash -c 'echo SLEEP_READY; exec sleep 20'\n")
        t.expect(b'\x1b[?2004l'); t.expect('SLEEP_READY'); time.sleep(.15)
        t.send(b'\x03'); t.expect('LOTEST> ')
        t.command('printf "a b\\n"','a b'); t.command('lo --list','2. b')
        t.send('read -r answer; printf "got:%s\\n" "$answer"\n'); t.expect(b'\x1b[?2004l'); time.sleep(.15); t.send('hello\n'); t.expect('got:hello'); t.expect('LOTEST> ')
        t.command('lo --status','source=unsupported')
    def test_install_update_uninstall(self):
        self.manage('install.sh')
        self.assertTrue((self.home/'.local/bin/lastoutput').is_symlink())
        self.manage('install.sh','--auto-start')
        self.manage('install.sh','--auto-start')
        self.assertEqual(self.rc.read_text().count('# >>> LastOutput (managed) >>>'),1)
        t=self.start(['bash','-i'])
        t.command('ls','alpha'); t.command('lo --list','2. beta')
        self.manage('uninstall.sh'); self.assertEqual(self.rc.read_bytes(),self.original)
        self.assertFalse((self.home/'.local/bin/lastoutput').exists())
    def test_unmanaged_collision(self):
        dest=self.home/'.local/share/lastoutput'; dest.mkdir(parents=True)
        (dest/'unrelated').write_text('keep')
        self.manage('install.sh',success=False)
        self.assertEqual(self.rc.read_bytes(),self.original)
        self.assertEqual((dest/'unrelated').read_text(),'keep')
    def test_binding_conflict(self):
        self.rc.write_bytes(self.original+b'bind \'"\\eo": "CUSTOM"\'\n')
        t=self.start(); t.send(b'\x1bo'); t.expect('CUSTOM'); t.send(b'\x15'); t.command('ls','alpha'); t.command('lo --list','2. beta')


class StartupTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.rc = self.home / '.bashrc'
        self.original = b"PS1='LOTEST> '\nexport HISTFILE=/dev/null\n"
        self.rc.write_bytes(self.original)
        self.bin = self.home / 'early-bin'; self.bin.mkdir()
        self.userbin = self.home / 'custom-python'; self.userbin.mkdir()
        self.dest = self.home / '.local/share/lastoutput'
        self.link = self.home / '.local/bin/lastoutput'
        self.base_env = {k: v for k, v in os.environ.items() if not k.startswith('LASTOUTPUT_')}
        self.base_env['HOME'] = str(self.home)
    def manage(self, script='install.sh', *args, path=None, override=None):
        env = self.base_env.copy()
        if path is not None: env['PATH'] = str(path)
        if override is not None: env['LASTOUTPUT_PYTHON_OVERRIDE'] = str(override)
        result = subprocess.run(['/bin/bash', str(ROOT/'scripts'/script), *args],
                                env=env, capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result
    def install(self):
        self.manage('install.sh', '--auto-start', override=sys.executable)
    def start(self, env=None, argv=None, warning=False):
        t = Terminal(argv or ['/bin/bash', '-i'], self.home, self.home, env)
        self.addCleanup(t.close)
        if warning: t.expect('continuing ordinary Bash.')
        t.expect('LOTEST> ', seconds=25)
        return t
    def active(self, t, expected=True):
        t.command('printf "ACTIVE=%s\\n" "${LASTOUTPUT_ACTIVE-unset}"',
                  'ACTIVE=1' if expected else 'ACTIVE=unset')
    def assert_normal(self, t):
        self.active(t, False)
        t.command('printf "ordinary-shell\\n"', 'ordinary-shell')
        t.command('if declare -F lo >/dev/null; then echo LO_PRESENT; else echo LO_ABSENT; fi', 'LO_ABSENT')
    def test_system_python_and_normal_exit(self):
        self.install()
        self.assertEqual(self.link.readlink(), self.dest/'launcher.sh')
        t = self.start({'PATH': '/usr/bin:/bin'})
        self.active(t)
        t.command('lastoutput --version', '0.2.4')
        t.send('exit 125\n')
        self.assertEqual(t.wait_exit(), 125)
        self.assertNotIn(b'continuing ordinary Bash', t.buf)
    def test_late_path_user_python(self):
        # No system Python is reachable through the initial PATH. The
        # selected interpreter is in an arbitrary directory, not uv-specific.
        python = self.userbin / 'python3'; python.symlink_to(sys.executable)
        extra = f'export PATH={shlex.quote(str(self.userbin))}:/usr/bin:/bin\n'
        counter = self.home/'rc-count'
        self.rc.write_text(self.original.decode()+extra+f'printf "rc\\n" >> {shlex.quote(str(counter))}\n')
        self.manage('install.sh', '--auto-start', path=str(self.userbin))
        self.assertIn(str(python), (self.dest/'python-paths').read_text())
        t = self.start({'PATH':str(self.bin)})
        self.active(t)
        t.command('lastoutput --version', '0.2.4')
        t.command('command -v python3', str(python))
        self.assertEqual(counter.read_text(), 'rc\n')
        t.command('printf "alpha beta\\n"', 'alpha beta')
        t.command('lo -List', '2. beta')
        t.send('exit\n'); self.assertEqual(t.wait_exit(), 0)
    def test_shim_fallback_and_multiple_python(self):
        # A manager shim may require PATH initialization to dispatch. Record
        # the concrete interpreter and fall back when the shim later fails.
        shim = self.userbin/'python3'
        shim.write_text('#!/bin/bash\n[[ ${MANAGER_READY-} == 1 ]] || exit 1\nexec '+shlex.quote(sys.executable)+' "$@"\n')
        shim.chmod(0o755)
        self.base_env['MANAGER_READY']='1'
        self.manage('install.sh', '--auto-start', path=str(self.userbin))
        self.assertIn(str(shim), (self.dest/'python-paths').read_text())
        self.assertIn(os.path.realpath(sys.executable), (self.dest/'python-paths').read_text())
        t = self.start({'PATH':str(self.bin), 'MANAGER_READY':'0'})
        self.active(t)
        t.send('exit\n'); self.assertEqual(t.wait_exit(), 0)
        # A broken/unsupported earlier PATH entry must not shadow a usable one.
        old = self.bin/'python3'; old.write_text('#!/bin/bash\nexit 1\n'); old.chmod(0o755)
        t = self.start({'PATH':str(self.bin)+':/usr/bin:/bin'})
        self.active(t)
        t.send('exit\n'); self.assertEqual(t.wait_exit(), 0)
    def test_unavailable_unsupported_and_broken_python(self):
        self.install()
        (self.dest/'python-paths').write_text(str(self.home/'gone-python')+'\n')
        p = self.bin/'python3'
        for kind in ('missing', 'unsupported', 'broken-link', 'not-executable', 'failed-exec'):
            with self.subTest(kind=kind):
                p.unlink(missing_ok=True)
                if kind == 'unsupported':
                    # Model an interpreter rejecting the version probe.
                    p.write_text('#!/bin/bash\n[[ $* == *version_info* ]] && exit 1\nexit 99\n'); p.chmod(0o755)
                elif kind == 'broken-link': p.symlink_to(self.home/'no-target')
                elif kind == 'not-executable': p.write_text('not executable'); p.chmod(0o644)
                elif kind == 'failed-exec': p.write_text('#!/nonexistent/interpreter\n'); p.chmod(0o755)
                t = self.start({'PATH':str(self.bin)}, warning=True)
                self.assert_normal(t)
                t.send('exit\n'); self.assertEqual(t.wait_exit(), 0)
    def test_late_path_after_invalid_record_falls_back(self):
        self.install()
        (self.dest/'python-paths').write_text(str(self.home/'gone')+'\n')
        python = self.userbin/'python3'; python.symlink_to(sys.executable)
        self.rc.write_text(self.rc.read_text()+f'export PATH={shlex.quote(str(self.userbin))}:/usr/bin:/bin\n')
        t = self.start({'PATH':str(self.bin)}, warning=True)
        self.assert_normal(t)
        t.command('lastoutput --version', '0.2.4')
        t.send('lastoutput\n'); t.expect('LOTEST> ')
        self.active(t)
        t.send('exit\n'); t.expect('LOTEST> ')
        self.active(t,False)
        t.send('exit\n'); self.assertEqual(t.wait_exit(),0)
    def test_startup_failure_fallback(self):
        self.install()
        script = self.dest/'lastoutput.py'; hook = self.dest/'integration.sh'
        originals = {script:script.read_bytes(), hook:hook.read_bytes()}
        for kind in ('missing-launcher', 'missing-app', 'syntax-app', 'missing-hook', 'syntax-hook',
                     'early-exit-zero', 'no-ready-marker', 'pty-failure', 'socket-failure'):
            with self.subTest(kind=kind):
                env = {'PATH':'/usr/bin:/bin'}
                if kind == 'missing-launcher': self.link.unlink()
                elif kind == 'missing-app': script.unlink()
                elif kind == 'syntax-app': script.write_text('not valid Python !\n')
                elif kind == 'missing-hook': hook.unlink()
                elif kind == 'syntax-hook': hook.write_text('if then\n')
                elif kind == 'early-exit-zero': hook.write_text('exit 0\n')
                elif kind == 'no-ready-marker':
                    # Use the actual timeout code, with a short deadline in
                    # the isolated installed copy to keep this regression fast.
                    hook.write_bytes(self.original)
                    script.write_bytes(originals[script].replace(b'+ 20.0', b'+ 0.3'))
                elif kind == 'pty-failure':
                    data = originals[script].replace(b'pid, master = pty.fork()', b'raise OSError("simulated PTY failure")')
                    script.write_bytes(data)
                elif kind == 'socket-failure':
                    longdir = self.home/('x'*100); longdir.mkdir(exist_ok=True)
                    env['TMPDIR']=str(longdir)
                try:
                    t = self.start(env, warning=True)
                    self.assert_normal(t)
                    t.send('exit\n'); self.assertEqual(t.wait_exit(),0)
                finally:
                    for path, data in originals.items(): path.write_bytes(data)
                    if not self.link.is_symlink(): self.link.symlink_to(self.dest/'launcher.sh')
    def test_bootstrap_timeout_and_runtime_failure(self):
        self.install()
        script = self.dest/'lastoutput.py'; launcher = self.dest/'launcher.sh'
        original = script.read_bytes()
        launcher.write_bytes(launcher.read_bytes().replace(b'signal.alarm(30)', b'signal.alarm(1)'))
        script.write_text('import time\ntime.sleep(60)\n')
        t = self.start(warning=True)
        self.assert_normal(t)
        t.send('exit\n'); self.assertEqual(t.wait_exit(),0)
        # A proxy exception after a working prompt must also return to Bash.
        script.write_bytes(original.replace(b'serve_request(server, capture)\n',
                                            b'raise RuntimeError("simulated proxy failure")\n'))
        t = self.start()
        self.active(t)
        t.send('lo -List\n'); t.expect('continuing ordinary Bash.'); t.expect('LOTEST> ')
        self.assert_normal(t)
        t.send('exit\n'); self.assertEqual(t.wait_exit(),0)
    def test_disabled_noninteractive_and_recursion(self):
        self.install()
        t = self.start({'LASTOUTPUT_DISABLE':'1'})
        self.assert_normal(t)
        t.send('exit\n'); self.assertEqual(t.wait_exit(),0)
        r = subprocess.run(['/bin/bash','--noprofile','--norc','-c',
                            'source "$HOME/.bashrc"; printf "ACTIVE=%s" "${LASTOUTPUT_ACTIVE-unset}"'],
                           env=self.base_env, capture_output=True, text=True, timeout=5)
        self.assertEqual(r.stdout, 'ACTIVE=unset')
        t = self.start()
        self.active(t)
        # Re-sourcing the managed rc in the child must not launch another PTY.
        t.command('source "$HOME/.bashrc"')
        self.active(t)
        t.command('printf "one two\\n"','one two')
        t.command('lo -List','2. two')
        t.send('exit\n'); self.assertEqual(t.wait_exit(),0)
    def test_legacy_migration_idempotence_and_uninstall(self):
        self.dest.mkdir(parents=True); self.link.parent.mkdir(parents=True)
        (self.dest/'.managed').write_text('LastOutput Bash installation\n')
        for name in ('lastoutput.py','integration.sh'):
            (self.dest/name).write_bytes((SRC/name).read_bytes())
        self.link.symlink_to(self.dest/'lastoutput.py')
        old = b'# >>> LastOutput (managed) >>>\nexec "$HOME/.local/bin/lastoutput"\n# <<< LastOutput (managed) <<<\n'
        custom = b'# user workaround\nif [ -r "$HOME/.local/bin/env" ]; then . "$HOME/.local/bin/env"; fi\n'
        self.rc.write_bytes(custom+old+self.original)
        self.install()
        self.assertEqual(self.link.readlink(),self.dest/'launcher.sh')
        self.assertEqual(self.rc.read_text().count('# >>> LastOutput (managed) >>>'),1)
        self.assertNotIn(b'exec "$HOME/.local/bin/lastoutput"',self.rc.read_bytes())
        self.assertIn(custom,self.rc.read_bytes())
        backups = list(self.home.glob('.bashrc.lastoutput-backup.*'))
        self.assertEqual(len(backups),1)
        self.assertEqual(backups[0].read_bytes(),custom+old+self.original)
        before = self.rc.read_bytes(); self.install(); self.assertEqual(self.rc.read_bytes(),before)
        self.assertEqual(len(list(self.home.glob('.bashrc.lastoutput-backup.*'))),1)
        self.manage('uninstall.sh', override=sys.executable)
        self.assertEqual(self.rc.read_bytes(),custom+self.original)
        self.assertFalse(self.link.is_symlink()); self.assertFalse(self.dest.exists())
    def test_existing_lo_is_not_overwritten(self):
        self.rc.write_bytes(self.original+b'lo() { echo CUSTOM_LO; }\n')
        self.install()
        t = self.start(warning=True)
        self.active(t,False); t.command('lo','CUSTOM_LO')
        t.send('exit\n'); self.assertEqual(t.wait_exit(),0)
    def test_login_flow_isolated_profile(self):
        # The container's /etc/profile overwrites HOME. Use a real login Bash
        # with --noprofile and an isolated profile, loaded by the initial prompt.
        # The wrapper only substitutes profile loading, not LastOutput logic.
        wrapper = self.bin/'bash'
        wrapper.write_text('#!/bin/bash\nif [[ $1 == --login ]]; then\n    export PROMPT_COMMAND=\'unset PROMPT_COMMAND; source "$HOME/.bash_profile"\'\n    exec /bin/bash --noprofile "$@"\nfi\nexec /bin/bash "$@"\n')
        wrapper.chmod(0o755)
        counter = self.home/'rc-count'
        self.rc.write_text(self.original.decode()+f'printf "rc\\n" >> {shlex.quote(str(counter))}\n')
        (self.home/'.bash_profile').write_text('PS1="LOTEST> "\nsource "$HOME/.bashrc"\nlogin_tail=present\nexport LOGIN_EXPORTED=present\n')
        self.install()
        t = self.start({'PATH':str(self.bin)+':/usr/bin:/bin'}, [str(wrapper),'--login','-i'])
        self.active(t)
        t.command('shopt -q login_shell && echo LOGIN_SHELL','LOGIN_SHELL')
        t.command('echo "$login_tail/$LOGIN_EXPORTED"','present/present')
        self.assertEqual(counter.read_text(),'rc\n')
        t.command('printf "alpha beta\\n"','alpha beta'); t.command('lo -List','2. beta')
        t.send('exit 7\n'); self.assertEqual(t.wait_exit(),7)
    @unittest.skipUnless(os.environ.get('LASTOUTPUT_TEST_REAL_LOGIN') == '1',
                         'opt-in: system /etc/profile must preserve the isolated HOME')
    def test_real_login_shell(self):
        (self.home/'.bash_profile').write_text('source "$HOME/.bashrc"\nlogin_tail=present\n')
        self.install()
        t=self.start(argv=['/bin/bash','--login','-i'])
        self.active(t); t.command('shopt -q login_shell && echo "$login_tail"','present')
        t.send('exit 7\n'); self.assertEqual(t.wait_exit(),7)


if __name__ == '__main__':
    unittest.main(verbosity=2)
