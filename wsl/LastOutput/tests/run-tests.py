#!/usr/bin/env python3
"""Standard-library unit, installer, and actual Bash PTY integration tests."""
import errno
import fcntl
import importlib.util
import os
from pathlib import Path
import pty
import select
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
    def __init__(self, argv, home, cwd):
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            env = dict(os.environ, HOME=str(home), TERM='xterm-256color', HISTFILE='/dev/null')
            for k in list(env):
                if k.startswith('LASTOUTPUT_') or k == 'SSH_CONNECTION':
                    env.pop(k)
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
    def close(self):
        try:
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


if __name__ == '__main__':
    unittest.main(verbosity=2)
