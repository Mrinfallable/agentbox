"""The Agents view's server side: tmux sessions running Claude Code, started, messaged,
interrupted and ended from the browser, and the git changes in their project folders.

server.py routes /api/token and /api/control/* here, and checks the Host, the Origin and
the token before anything in this file runs a command. In here, every command is an
argument list (never a shell), and everything a request names is checked against what
this machine has: a session must be one tmux lists (the dashboard's own and service
sessions excepted), a folder one of the suggestions, a file one git status lists.

Nothing here writes to a project. Starting a session runs exactly what 'agentbox start'
runs, so the session is the same as one started from the command line.
"""
import json
import os
import re
import secrets
import shutil
import signal
import subprocess
import threading
import time

DASHBOARD_SESSION = 'agentviz'          # the tmux session the dashboard itself runs in
SERVICE_PREFIX = 'svc-'                 # service sessions (agentbox services): not agents
NAME_OK = re.compile(r'^[A-Za-z0-9_-]{1,40}$')
# The same as cmd_start in the agentbox script: Claude with Remote Control, then a login
# shell, so the session stays open (and readable) after Claude exits.
INNER = 'export PATH="$HOME/.local/bin:$PATH"; claude --remote-control; exec bash -l'
SCREEN_LINES = 60          # lines of a session's screen the page shows
SCREEN_HISTORY = 200       # lines of scrollback read to find them
MESSAGE_CAP = 100_000      # characters in one message
DIFF_CAP = 300 * 1024      # bytes of one file's diff
STAT_CAP = 64 * 1024       # bytes of diff --stat
STATUS_FILES = 2000        # files listed from git status
FOLDERS_TTL = 3.0          # seconds the folder suggestions are reused
FOLDERS_MAX = 60           # suggestions at most
RECENT_FILES = 40          # newest transcripts read for their working folder
RECENT_DAYS = 30           # ... and none older than this
READY_TIMEOUT = 120.0      # seconds to wait for Claude's message box before a first message
PASTE_SETTLE = 0.3         # seconds between pasting a message and pressing Enter
# Keys the page may press, for answering a question Claude asks in its terminal.
KEYS = {'Up', 'Down', 'Enter', 'Escape', 'Tab', 'BTab', '1', '2', '3', '4', '5'}

# Claude Code's message box: its prompt line (❯, or > in older versions, inside a box in
# older still) with a rule straight above it and another below. A question or menu
# (trust this folder?, a permission prompt) has "❯ No, exit" style lines with no rule
# above, so it never reads as ready, and a message is never typed into one.
RULE = re.compile(r'^\s*[╭╰┌└]?─{8,}[╮╯┐┘]?\s*$')
PROMPT = re.compile(r'^\s*[│┃|]?\s*[>❯](\s|$)')
WORKING = 'esc to interrupt'


class ControlError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status, self.message = status, message


def home():
    return os.path.expanduser('~')


def agentbox_dir():
    return os.path.join(home(), '.agentbox')


def projects_list_path():
    return os.path.join(agentbox_dir(), 'projects.list')


def project_key(path):
    """Claude Code's (and agentbox's) key for a folder: every other character as '-'."""
    return re.sub(r'[^A-Za-z0-9]', '-', path)


# ── The token ──────────────────────────────────────────────────────────────

def load_token():
    """The dashboard's token from ~/.agentbox/dashboard-token, made (0600, 32 random bytes,
    URL-safe) if there is none. Every POST must carry it. -> (token, None) or (None, why)"""
    d = agentbox_dir()
    path = os.path.join(d, 'dashboard-token')
    try:
        os.makedirs(d, mode=0o700, exist_ok=True)
        try:
            with open(path, encoding='ascii') as f:
                token = f.read().strip()
            if os.stat(path).st_mode & 0o077:
                os.chmod(path, 0o600)
            if re.fullmatch(r'[A-Za-z0-9_-]{32,}', token):
                return token, None
        except FileNotFoundError:
            pass
        except (UnicodeDecodeError, ValueError):
            pass                                    # not a token: make a new one
        token = secrets.token_urlsafe(32)
        tmp = f'{path}.{os.getpid()}.new'
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, 'w', encoding='ascii') as f:
            f.write(token + '\n')
        os.replace(tmp, path)
        return token, None
    except OSError as exc:
        return None, f'cannot use {path}: {exc.strerror or exc}'


# ── Commands ───────────────────────────────────────────────────────────────

def run(args, input=None, timeout=10, cwd=None, env=None):
    """Run a command (an argument list) and wait. -> CompletedProcess with bytes."""
    try:
        return subprocess.run(args, input=input, capture_output=True, timeout=timeout,
                              cwd=cwd, env=env, stdin=None if input is not None else subprocess.DEVNULL)
    except FileNotFoundError:
        raise ControlError(503, f'{args[0]} is not installed on this computer')
    except subprocess.TimeoutExpired:
        raise ControlError(504, f'{args[0]} took longer than {timeout:g} s and was stopped')


def run_capped(args, cap, timeout=20, cwd=None, env=None):
    """Run a command and read at most `cap` bytes of its output, stopping it there.
    -> (bytes, cut, returncode or None, stderr bytes)"""
    try:
        p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             stdin=subprocess.DEVNULL, cwd=cwd, env=env,
                             start_new_session=True)
    except FileNotFoundError:
        raise ControlError(503, f'{args[0]} is not installed on this computer')
    err = bytearray()

    def drain():                        # all of stderr, so the command never blocks on it
        while True:
            chunk = p.stderr.read1(65536)
            if not chunk:
                return
            if len(err) < 8192:
                err.extend(chunk[:8192 - len(err)])

    def stop():
        try:
            os.killpg(p.pid, signal.SIGTERM)
        except OSError:
            pass

    reader = threading.Thread(target=drain, daemon=True)
    reader.start()
    timer = threading.Timer(timeout, stop)     # a command that hangs is stopped
    timer.start()
    out, cut = bytearray(), False
    try:
        while True:
            chunk = p.stdout.read1(65536)
            if not chunk:
                break
            out += chunk
            if len(out) > cap:
                cut = True
                break
    finally:
        timer.cancel()
        if cut:
            stop()
        p.stdout.close()
        try:
            rc = p.wait(timeout=5)
        except subprocess.TimeoutExpired:
            p.kill()
            rc = p.wait()
        reader.join(1)
        p.stderr.close()
    if cut:
        out = out[:cap]
        nl = out.rfind(b'\n')
        if nl > cap // 2:
            out = out[:nl + 1]
        rc = None
    elif rc is not None and rc < 0:     # stopped by the timer
        raise ControlError(504, f'{args[0]} took longer than {timeout:g} s and was stopped')
    return bytes(out), cut, rc, bytes(err)


def first_line(b):
    text = b.decode('utf-8', 'replace').strip()
    return text.splitlines()[0] if text else ''


# ── tmux ───────────────────────────────────────────────────────────────────

def tmux_ok():
    return shutil.which('tmux') is not None


def tmux(*args, input=None, check=True):
    p = run(['tmux', *args], input=input)
    if check and p.returncode != 0:
        raise ControlError(500, 'tmux: ' + (first_line(p.stderr) or f'exit {p.returncode}'))
    return p


def no_server(p):
    msg = p.stderr.decode('utf-8', 'replace')
    return p.returncode != 0 and ('no server running' in msg or 'error connecting' in msg
                                  or 'No such file or directory' in msg)


def hidden(name):
    return name == DASHBOARD_SESSION or name.startswith(SERVICE_PREFIX)


def process_tree():
    """{pid: (ppid, args)} for every process, from ps (Linux and macOS)."""
    p = run(['ps', '-A', '-o', 'pid=', '-o', 'ppid=', '-o', 'args='], timeout=5)
    procs = {}
    for line in p.stdout.decode('utf-8', 'replace').splitlines():
        parts = line.split(None, 2)
        if len(parts) >= 2 and parts[0].isdigit() and parts[1].isdigit():
            procs[int(parts[0])] = (int(parts[1]), parts[2] if len(parts) > 2 else '')
    return procs


def looks_like_claude(args):
    """Claude Code's own process: the native binary, the npm one (which renames itself),
    or a script called claude (a wrapper, or the tests' fake)."""
    words = args.split(None, 2)
    if any(os.path.basename(w) == 'claude' for w in words[:2]):
        return True
    return '@anthropic-ai/claude-code' in args or '/claude-code/cli' in args


def claude_under(pid, procs, kids=None):
    """Whether Claude Code is the pane's process (`pid`) or runs below it: 'agentbox
    start' runs it under a shell, and leaves a plain shell once it exits."""
    if kids is None:
        kids = {}
        for p, (pp, _) in procs.items():
            kids.setdefault(pp, []).append(p)
    todo, seen = [pid], set()
    while todo:
        p = todo.pop()
        if p in seen:
            continue
        seen.add(p)
        if looks_like_claude(procs.get(p, (0, ''))[1]):
            return True
        todo.extend(kids.get(p, []))
    return False


def screen_state(lines):
    """What Claude's screen shows: 'working' (its "esc to interrupt" line), 'ready' (its
    message box), or None (something else: starting, a question, a menu)."""
    tail = [l for l in lines if l.strip()][-12:]
    if any(WORKING in l for l in tail):
        return 'working'
    for i in range(1, len(lines)):
        if PROMPT.match(lines[i]) and RULE.match(lines[i - 1]):
            if any(RULE.match(l) for l in lines[i + 1:i + 60]):
                return 'ready'
    return None


class Control:
    """The Agents view's actions. One per server; safe to call from many threads."""

    def __init__(self, projects_dir, ready_timeout=READY_TIMEOUT):
        self.projects_dir = projects_dir
        self.ready_timeout = ready_timeout
        self.token, self.token_error = load_token()
        self.lock = threading.Lock()
        self.first = {}                 # session name -> its first message's progress
        self._folders = (0.0, None)
        self._cwd_cache = {}            # transcript path -> (mtime, cwd or None)

    # ── sessions ──
    def _sessions_raw(self):
        """Every tmux session with its active pane: [dict], hidden ones included."""
        if not tmux_ok():
            return None
        fmt = '\t'.join(['#{session_name}', '#{session_created}', '#{session_activity}',
                         '#{session_attached}', '#{session_windows}', '#{session_path}'])
        p = tmux('list-sessions', '-F', fmt, check=False)
        if no_server(p):
            return []
        if p.returncode != 0:
            raise ControlError(500, 'tmux: ' + (first_line(p.stderr) or 'list-sessions failed'))
        out = {}
        for line in p.stdout.decode('utf-8', 'replace').splitlines():
            f = line.split('\t', 5)
            if len(f) < 6:
                continue
            out[f[0]] = {'name': f[0], 'created': _int(f[1]), 'activity': _int(f[2]),
                         'attached': _int(f[3]), 'windows': _int(f[4]), 'start_folder': f[5],
                         'folder': f[5], 'pane_pid': None, 'height': 50}
        fmt = '\t'.join(['#{session_name}', '#{window_active}', '#{pane_active}',
                         '#{pane_pid}', '#{pane_height}', '#{pane_dead}', '#{pane_current_path}'])
        p = tmux('list-panes', '-a', '-F', fmt, check=False)
        if p.returncode == 0:
            for line in p.stdout.decode('utf-8', 'replace').splitlines():
                f = line.split('\t', 6)
                if len(f) < 7 or f[0] not in out or f[1] != '1' or f[2] != '1':
                    continue
                s = out[f[0]]
                s['pane_pid'] = _int(f[3]) if f[5] != '1' else None
                s['height'] = _int(f[4]) or 50
                if f[6]:
                    s['folder'] = f[6]
        return list(out.values())

    def sessions(self):
        raw = self._sessions_raw()
        if raw is None:
            return {'tmux': False, 'sessions': [], 'hidden': 0, 'now': time.time()}
        shown = [s for s in raw if not hidden(s['name'])]
        procs = process_tree() if shown else {}
        kids = {}
        for p, (pp, _) in procs.items():
            kids.setdefault(pp, []).append(p)
        rows = []
        for s in sorted(shown, key=lambda s: s['created']):
            claude = bool(s['pane_pid']) and claude_under(s['pane_pid'], procs, kids)
            lines = self._capture(s['name'], visible=True) if claude else []
            rows.append(self._row(s, claude, lines))
        return {'tmux': True, 'sessions': rows, 'hidden': len(raw) - len(shown),
                'now': time.time()}

    def _row(self, s, claude, lines):
        state = screen_state(lines) if claude else None
        first = self._first_of(s['name'])
        if not claude:
            status = 'shell'
        elif state:
            status = state
        elif first and first['state'] == 'not-sent':
            status = 'question'         # it never showed its message box
        elif (first and first['state'] == 'waiting') or time.time() - s['created'] < 20:
            status = 'starting'
        else:
            status = 'question'
        return {'name': s['name'], 'folder': s['folder'], 'start_folder': s['start_folder'],
                'created': s['created'], 'activity': s['activity'], 'attached': s['attached'],
                'windows': s['windows'], 'claude': claude, 'status': status, 'first_message': first}

    def session(self, name):
        """A shown session by its exact name, or a 404."""
        if not isinstance(name, str) or not name:
            raise ControlError(400, 'Say which session (name).')
        if hidden(name):
            raise ControlError(403, f'"{name}" is not an agent session: the page leaves it alone.')
        raw = self._sessions_raw()
        if raw is None:
            raise ControlError(503, 'tmux is not installed on this computer.')
        for s in raw:
            if s['name'] == name:
                return s
        raise ControlError(404, f'There is no session called "{name}" (it may have ended).')

    def _claude_in(self, s):
        return bool(s['pane_pid']) and claude_under(s['pane_pid'], process_tree())

    def _capture(self, name, visible=False):
        """The pane's lines: the visible screen, or with some scrollback before it."""
        args = ['capture-pane', '-p', '-t', f'={name}:']
        if not visible:
            args += ['-S', f'-{SCREEN_HISTORY}']
        p = tmux(*args, check=False)
        if p.returncode != 0:
            return []
        return [l.rstrip() for l in p.stdout.decode('utf-8', 'replace').split('\n')]

    def screen(self, name):
        s = self.session(name)
        claude = self._claude_in(s)
        lines = self._capture(name)
        visible = lines[-(s['height'] + 1):]
        while lines and not lines[-1].strip():
            lines.pop()
        row = self._row(s, claude, visible)
        row.update({'text': '\n'.join(lines[-SCREEN_LINES:]), 'at': time.time()})
        return row

    # ── starting, messages, keys, ending ──
    def next_name(self, taken=None):
        if taken is None:
            taken = {s['name'] for s in (self._sessions_raw() or [])}
        n = 1
        while f'agent-{n}' in taken:
            n += 1
        return f'agent-{n}'

    def start(self, folder, name=None, message=None):
        if not tmux_ok():
            raise ControlError(503, 'tmux is not installed on this computer, so sessions cannot be started here.')
        folder = self.check_folder(folder)
        taken = {s['name'] for s in (self._sessions_raw() or [])}
        if name in (None, ''):
            name = self.next_name(taken)
        if not isinstance(name, str) or not NAME_OK.match(name):
            raise ControlError(400, 'A session name is 1 to 40 letters, digits, "-" or "_".')
        if hidden(name):
            raise ControlError(400, f'"{name}" is kept for {"the dashboard" if name == DASHBOARD_SESSION else "services"}: choose another name.')
        if name in taken:
            raise ControlError(409, f'There is already a session called "{name}".')
        text = self._message_text(message, required=False)
        tmux('new-session', '-d', '-s', name, '-c', folder, '-x', '200', '-y', '50', INNER)
        self._mark_unpulled(folder)
        first = None
        with self.lock:
            self.first.pop(name, None)
            if text:
                first = self.first[name] = {'state': 'waiting', 'text': text, 'reason': '',
                                            'at': time.time()}
        if text:
            threading.Thread(target=self._deliver_first, args=(name, text),
                             name=f'first-message-{name}', daemon=True).start()
        return {'name': name, 'folder': folder, 'first_message': dict(first) if first else None}

    def _mark_unpulled(self, folder):
        """What 'agentbox start' records too: this folder has work since the last pull, so a
        push from the laptop won't overwrite it unasked."""
        try:
            os.makedirs(agentbox_dir(), mode=0o700, exist_ok=True)
            path = os.path.join(agentbox_dir(), 'unpulled-' + project_key(folder))
            if not os.path.exists(path):
                with open(path, 'w') as f:
                    f.write(time.strftime('%Y-%m-%d %H:%M') + '\n')
        except OSError:
            pass

    def _first_of(self, name):
        """A first message's progress; its text only while the page may still need it."""
        with self.lock:
            f = self.first.get(name)
            if not f:
                return None
            f = dict(f)
        if f['state'] == 'sent':
            f.pop('text')
        return f

    def _set_first(self, name, text, **kw):
        with self.lock:
            f = self.first.get(name)
            if f and f['text'] == text:
                f.update(kw, at=time.time())

    def _deliver_first(self, name, text):
        """Type the first message once Claude shows its message box (twice in a row, so a
        box drawn for a moment before a question doesn't count). Never into a shell."""
        deadline = time.time() + self.ready_timeout
        ready_seen = 0
        try:
            while time.time() < deadline:
                time.sleep(0.5)
                try:
                    s = self.session(name)
                except ControlError:
                    self._set_first(name, text, state='not-sent',
                                    reason='The session ended before Claude was ready.')
                    return
                if self._claude_in(s) and screen_state(self._capture(name, visible=True)):
                    ready_seen += 1
                    if ready_seen >= 2:
                        self._paste(name, text)
                        self._set_first(name, text, state='sent', reason='')
                        return
                else:
                    ready_seen = 0
            self._set_first(name, text, state='not-sent', reason=(
                f"Claude didn't show its message box within {self.ready_timeout:g} seconds, "
                'so the message was not typed in. Look at the screen, then send it yourself.'))
        except Exception as exc:        # keep the page told, whatever went wrong
            self._set_first(name, text, state='not-sent', reason=f'It could not be sent: {exc}')

    @staticmethod
    def _message_text(message, required=True):
        if message is None or message == '':
            if required:
                raise ControlError(400, 'The message is empty.')
            return ''
        if not isinstance(message, str):
            raise ControlError(400, 'The message must be text.')
        # One message, whatever it holds: line ends as \n, and no control characters (an
        # escape character could end the paste early and type the rest as keys).
        text = message.replace('\r\n', '\n').replace('\r', '\n')
        text = re.sub(r'[\x00-\x08\x0b-\x1f\x7f]', '', text).strip('\n')
        if not text.strip():
            if required:
                raise ControlError(400, 'The message is empty.')
            return ''
        if len(text) > MESSAGE_CAP:
            raise ControlError(413, f'The message is longer than {MESSAGE_CAP:,} characters.')
        return text

    def _paste(self, name, text):
        """The text as one message: into a tmux buffer, pasted with bracketed paste (so its
        line breaks stay inside the message), then Enter."""
        buf = 'agentviz-' + secrets.token_hex(6)
        tmux('load-buffer', '-b', buf, '-', input=text.encode('utf-8'))
        try:
            tmux('paste-buffer', '-p', '-d', '-b', buf, '-t', f'={name}:')
        finally:
            tmux('delete-buffer', '-b', buf, check=False)
        time.sleep(PASTE_SETTLE)
        tmux('send-keys', '-t', f'={name}:', 'Enter')

    def send(self, name, message, force=False):
        text = self._message_text(message)
        s = self.session(name)
        if not self._claude_in(s):
            raise ControlError(409, f'Claude is not running in "{name}", so the message was not sent (it would have gone to a shell).')
        if not force and not screen_state(self._capture(name, visible=True)):
            raise ControlError(409, "Claude isn't showing its message box (it may be asking a question, or still starting), "
                                    'so the message was not sent. Look at the screen first.')
        self._paste(name, text)
        return {'ok': True, 'name': name}

    def interrupt(self, name):
        s = self.session(name)
        if not self._claude_in(s):
            raise ControlError(409, f'Claude is not running in "{name}": there is nothing to interrupt.')
        tmux('send-keys', '-t', f'={name}:', 'Escape')
        return {'ok': True, 'name': name}

    def key(self, name, key):
        if key not in KEYS:
            raise ControlError(400, 'That key is not one the page can press.')
        s = self.session(name)
        if not self._claude_in(s):
            raise ControlError(409, f'Claude is not running in "{name}", so no key was pressed.')
        tmux('send-keys', '-t', f'={name}:', key)
        return {'ok': True, 'name': name}

    def end(self, name):
        self.session(name)
        tmux('kill-session', '-t', f'={name}')
        with self.lock:
            f = self.first.get(name)
            if f and f['state'] == 'waiting':
                f.update(state='not-sent', reason='The session ended before Claude was ready.')
        return {'ok': True, 'name': name}

    # ── folders ──
    def folders(self, fresh=False):
        """Folders to start an agent in or look at changes: the projects agentbox pushed
        (~/.agentbox/projects.list), the folders of running sessions, and where recent
        Claude Code sessions ran. Existing folders only, each once, in that order."""
        with self.lock:
            at, rows = self._folders
        if rows is not None and not fresh and time.time() - at < FOLDERS_TTL:
            return rows
        found = {}

        def add(path, source):
            if not isinstance(path, str) or not os.path.isabs(path):
                return
            path = os.path.normpath(path)
            if path in found:
                if source not in found[path]:
                    found[path].append(source)
            elif len(found) < FOLDERS_MAX and os.path.isdir(path):
                found[path] = [source]

        try:
            with open(projects_list_path(), encoding='utf-8', errors='replace') as f:
                for line in f:
                    line = line.strip()
                    if line and not line.startswith('#'):
                        add(line, 'project')
        except OSError:
            pass                        # no pushes yet: that's fine
        for s in self._sessions_raw() or []:
            if not hidden(s['name']):
                add(s['folder'], 'session')
                add(s['start_folder'], 'session')
        for cwd in self._recent_cwds():
            add(cwd, 'recent')
        rows = [{'path': p, 'name': os.path.basename(p) or p, 'sources': src, 'git': in_git(p)}
                for p, src in found.items()]
        with self.lock:
            self._folders = (time.time(), rows)
        return rows

    def check_folder(self, folder):
        if not isinstance(folder, str) or not folder:
            raise ControlError(400, 'Say which folder.')
        path = os.path.normpath(folder) if os.path.isabs(folder) else None
        for fresh in (False, True):
            if path and any(r['path'] == path for r in self.folders(fresh)):
                return path
        raise ControlError(403, 'That folder is not one of the suggestions (a project agentbox '
                                'pushed, a running session\'s folder, or where Claude ran lately).')

    def _recent_cwds(self):
        """The working folder of the newest Claude Code transcripts, newest first."""
        try:
            entries = []
            for proj in os.scandir(self.projects_dir):
                if not proj.is_dir():
                    continue
                for f in os.scandir(proj.path):
                    if f.name.endswith('.jsonl') and f.is_file():
                        entries.append((f.stat().st_mtime, f.path))
        except OSError:
            return []
        cutoff = time.time() - RECENT_DAYS * 86400
        entries = sorted((e for e in entries if e[0] >= cutoff), reverse=True)[:RECENT_FILES]
        out, cache = [], {}
        for mtime, path in entries:
            hit = self._cwd_cache.get(path)
            cwd = hit[1] if hit and hit[0] == mtime else read_cwd(path)
            cache[path] = (mtime, cwd)
            if cwd and cwd not in out:
                out.append(cwd)
        self._cwd_cache = cache
        return out

    # ── changes ──
    def changes(self, folder):
        folder = self.check_folder(folder)
        return self._changes(folder)

    def _changes(self, folder):
        g = Git(folder)
        top = g.toplevel()
        if top is None:
            return {'folder': folder, 'repo': None, 'error': g.error or 'This folder is not in a git repository.'}
        g = Git(top)
        base = g.base()
        files, more = g.status()
        counts = g.numstat(base)
        for f in files:
            add, dele, binary = counts.get(f['path'], (None, None, False))
            approx = False
            if f['kind'] == 'untracked':
                add, dele, binary, approx = count_lines(os.path.join(top, f['path']))
            f.update(add=add, rm=dele, binary=binary, approx=approx)
        stat = g.stat(base)
        return {'folder': folder, 'repo': top, 'branch': g.branch(), 'files': files,
                'more': more, 'stat': stat, 'base': 'HEAD' if base == 'HEAD' else 'nothing yet (no commits)',
                'at': time.time()}

    def diff(self, folder, path):
        folder = self.check_folder(folder)
        if not isinstance(path, str) or not path:
            raise ControlError(400, 'Say which file (path).')
        info = self._changes(folder)
        if info['repo'] is None:
            raise ControlError(404, info['error'])
        entry = next((f for f in info['files'] if f['path'] == path), None)
        if entry is None:
            raise ControlError(403, f'"{path}" is not one of the changed files git status lists for this folder.')
        g = Git(info['repo'])
        text, cut, size = g.diff(entry, g.base())
        return {'folder': folder, 'repo': info['repo'], 'path': path, 'kind': entry['kind'],
                'text': text, 'truncated': cut, 'cap': DIFF_CAP, 'bytes': size}


def _int(s):
    try:
        return int(s)
    except (TypeError, ValueError):
        return 0


CWD = re.compile(rb'"cwd"\s*:\s*("(?:[^"\\]|\\.)*")')


def read_cwd(path):
    """The first "cwd" in a transcript's first 64 KB."""
    try:
        with open(path, 'rb') as f:
            head = f.read(65536)
    except OSError:
        return None
    m = CWD.search(head)
    if not m:
        return None
    try:
        cwd = json.loads(m.group(1).decode('utf-8', 'replace'))
    except ValueError:
        return None
    return cwd if isinstance(cwd, str) else None


def in_git(path):
    """Whether a folder is inside a git work tree, by looking for .git up the tree."""
    p = path
    while True:
        if os.path.exists(os.path.join(p, '.git')):
            return True
        up = os.path.dirname(p)
        if up == p:
            return False
        p = up


def count_lines(path):
    """(lines, 0, binary, more) of a new file: its lines in the first DIFF_CAP bytes, and
    whether it has more than that."""
    try:
        with open(path, 'rb') as f:
            data = f.read(DIFF_CAP + 1)
    except OSError:
        return None, None, False, False
    if b'\0' in data[:8192]:
        return None, None, True, False
    more = len(data) > DIFF_CAP
    data = data[:DIFF_CAP]
    return data.count(b'\n') + (1 if data and not data.endswith(b'\n') else 0), 0, False, more


class Git:
    """Read-only git in one folder. No locks taken (GIT_OPTIONAL_LOCKS=0), no pager, no
    external diff or textconv programs, no fsmonitor."""

    ENV = None

    def __init__(self, cwd):
        self.cwd = cwd
        self.error = None
        if Git.ENV is None:
            env = dict(os.environ, GIT_OPTIONAL_LOCKS='0', GIT_TERMINAL_PROMPT='0',
                       GIT_PAGER='cat', PAGER='cat')
            env.pop('GIT_DIR', None)
            env.pop('GIT_WORK_TREE', None)
            Git.ENV = env

    def args(self, *a):
        return ['git', '-c', 'core.quotepath=off', '-c', 'color.ui=never',
                '-c', 'core.fsmonitor=false', *a]

    def run(self, *a, timeout=20):
        return run(self.args(*a), cwd=self.cwd, env=Git.ENV, timeout=timeout)

    def toplevel(self):
        p = self.run('rev-parse', '--show-toplevel')
        if p.returncode != 0:
            msg = first_line(p.stderr)
            if 'not a git repository' not in msg:
                self.error = 'git: ' + msg if msg else None
            return None
        return p.stdout.decode('utf-8', 'replace').strip() or None

    def base(self):
        """What the changes are against: HEAD, or the empty tree before the first commit."""
        if self.run('rev-parse', '--verify', '-q', 'HEAD').returncode == 0:
            return 'HEAD'
        p = self.run('hash-object', '-t', 'tree', '/dev/null')
        return p.stdout.decode().strip() or '4b825dc642cb6eb9a060e54bf8d69288fbee4904'

    def branch(self):
        p = self.run('symbolic-ref', '--short', '-q', 'HEAD')
        if p.returncode == 0:
            return p.stdout.decode('utf-8', 'replace').strip()
        p = self.run('rev-parse', '--short', 'HEAD')
        return ('detached at ' + p.stdout.decode().strip()) if p.returncode == 0 else ''

    def status(self):
        """[{path, orig, x, y, kind}] from git status --porcelain -z, and whether more were cut."""
        out, cut, rc, err = run_capped(self.args('status', '--porcelain=v1', '-z', '--untracked-files=all'),
                                       4 * 1024 * 1024, cwd=self.cwd, env=Git.ENV)
        if rc not in (0, None):
            raise ControlError(500, 'git status: ' + (first_line(err) or f'exit {rc}'))
        parts = out.split(b'\0')
        files, i = [], 0
        while i < len(parts):
            rec = parts[i]
            i += 1
            if len(rec) < 4:
                continue
            x, y = chr(rec[0]), chr(rec[1])
            path = rec[3:].decode('utf-8', 'replace')
            orig = None
            if x in 'RC' or y in 'RC':
                orig = parts[i].decode('utf-8', 'replace') if i < len(parts) else None
                i += 1
            files.append({'path': path, 'orig': orig, 'x': x, 'y': y, 'kind': kind_of(x, y)})
            if len(files) >= STATUS_FILES:
                return files, True
        return files, bool(cut)

    def numstat(self, base):
        """{path: (added, removed, binary)} for tracked changes against base."""
        out, _, _, _ = run_capped(self.args('diff', base, '--numstat', '-z', '-M', '--no-ext-diff', '--no-textconv'),
                                  4 * 1024 * 1024, cwd=self.cwd, env=Git.ENV)
        res, parts, i = {}, out.split(b'\0'), 0
        while i < len(parts):
            rec = parts[i]
            i += 1
            f = rec.split(b'\t', 2)
            if len(f) < 3:
                continue
            if f[2] == b'' and i + 1 < len(parts):     # a rename: old, then new
                path = parts[i + 1]
                i += 2
            else:
                path = f[2]
            binary = f[0] == b'-'
            res[path.decode('utf-8', 'replace')] = (None if binary else _int(f[0]),
                                                    None if binary else _int(f[1]), binary)
        return res

    def stat(self, base):
        out, cut, _, _ = run_capped(self.args('diff', base, '--stat=160,100', '-M', '--no-ext-diff', '--no-textconv'),
                                    STAT_CAP, cwd=self.cwd, env=Git.ENV)
        text = out.decode('utf-8', 'replace').rstrip('\n')
        return text + ('\n…' if cut else '')

    def diff(self, entry, base):
        """One file's diff, at most DIFF_CAP bytes. -> (text, cut, bytes read)"""
        path = entry['path']
        full = os.path.join(self.cwd, path)
        if entry['kind'] == 'untracked':
            if os.path.isdir(full):
                return ('This is a folder git does not track as files (another git repository inside '
                        'this one?), so there is no diff to show.', False, 0)
            args = self.args('diff', '--no-index', '--no-ext-diff', '--', '/dev/null', path)
        else:
            specs = [':(literal)' + path] + ([':(literal)' + entry['orig']] if entry['orig'] else [])
            args = self.args('diff', base, '-M', '--no-ext-diff', '--no-textconv', '--', *specs)
        out, cut, rc, err = run_capped(args, DIFF_CAP, cwd=self.cwd, env=Git.ENV)
        if rc not in (0, 1, None):
            raise ControlError(500, 'git diff: ' + (first_line(err) or f'exit {rc}'))
        return out.decode('utf-8', 'replace'), cut, len(out)


def kind_of(x, y):
    if x == '?' and y == '?':
        return 'untracked'
    if x == 'U' or y == 'U' or (x == y and x in 'AD'):
        return 'conflict'
    if 'R' in (x, y):
        return 'renamed'
    if 'C' in (x, y):
        return 'copied'
    if 'D' in (x, y):
        return 'deleted'
    if 'A' in (x, y):
        return 'added'
    return 'modified'
