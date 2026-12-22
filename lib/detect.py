#!/usr/bin/env python3
"""Write a starting .agentbox.conf for a project, from what it holds (used by `agentbox init`).

It looks for SQLite databases, .env files, Python venvs and Node.js projects, and prints a
config with what it found. It reads key names from .env files, never their values.
"""
import os
import re
import shutil
import subprocess
import sys

SKIP = {'.git', 'node_modules', '__pycache__', '.venv', 'venv', '.tox', '.mypy_cache',
        '.pytest_cache', 'dist', 'build', '.next', '.cache', 'coverage', 'target'}
MAX_DEPTH = 4
# Keys that would let agents send real email, texts or chat messages, or move real money.
RISKY = re.compile(r'^(EMAIL_HOST_(USER|PASSWORD)|SMTP_\w*|MAIL_(USERNAME|PASSWORD)|SENDGRID_\w*|'
                   r'MAILGUN_\w*|POSTMARK_\w*|RESEND_\w*|TWILIO_\w*|SLACK_WEBHOOK\w*|'
                   r'DISCORD_WEBHOOK\w*|STRIPE_(SECRET|LIVE)\w*)$')


def walk(root):
    for d, dirs, files in os.walk(root):
        depth = d[len(root):].count(os.sep)
        venvs = [x for x in dirs if os.path.isfile(os.path.join(d, x, 'pyvenv.cfg'))]
        dirs[:] = [x for x in dirs if x not in SKIP and x not in venvs and depth < MAX_DEPTH
                   and not os.path.islink(os.path.join(d, x))]
        yield d, venvs, files


def is_sqlite(path):
    try:
        with open(path, 'rb') as f:
            return f.read(16) == b'SQLite format 3\x00'
    except OSError:
        return False


def main(root):
    root = os.path.abspath(root)
    rel = lambda p: os.path.relpath(p, root)
    dbs, envs, venvs, nodes, risky = [], [], [], [], set()
    for d, vs, files in walk(root):
        venvs += [rel(os.path.join(d, v)) for v in vs]
        for f in files:
            p = os.path.join(d, f)
            if (f.endswith(('.sqlite3', '.sqlite', '.db')) and not f.startswith('.')
                    and os.path.getsize(p) > 0 and is_sqlite(p)):
                dbs.append(rel(p))
            elif f == '.env' or (f.startswith('.env.') and not f.endswith(('example', 'sample', 'template'))):
                envs.append(rel(p))
                try:
                    for line in open(p, errors='replace'):
                        m = re.match(r'\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=', line)
                        if m and RISKY.match(m.group(1)):
                            risky.add(m.group(1))
                except OSError:
                    pass
            elif f == 'package.json' and any(os.path.exists(os.path.join(d, x)) for x in
                                             ('package-lock.json', 'npm-shrinkwrap.json', 'pnpm-lock.yaml', 'yarn.lock')):
                nodes.append(rel(d) if d != root else '.')
    for v in ('.venv', 'venv'):
        if os.path.isfile(os.path.join(root, v, 'pyvenv.cfg')) and v not in venvs:
            venvs.append(v)

    node_major = 22
    if shutil.which('node'):
        out = subprocess.run(['node', '-v'], capture_output=True, text=True).stdout.strip()
        m = re.match(r'v(\d+)', out)
        if m:
            node_major = int(m.group(1))
    docker = any(os.path.exists(os.path.join(root, f)) for f in
                 ('Dockerfile', 'docker-compose.yml', 'docker-compose.yaml', 'compose.yml', 'compose.yaml'))

    # A folder with many SQLite files holds generated copies (caches, templates, test data),
    # not the app's database: those travel as plain files and are only mentioned.
    by_dir = {}
    for p in dbs:
        by_dir.setdefault(os.path.dirname(p), []).append(p)
    dbs = [p for ps in by_dir.values() if len(ps) <= 2 for p in ps]
    many = sorted(f'{d or "."}/ ({len(ps)} files)' for d, ps in by_dir.items() if len(ps) > 2)
    many_note = ''.join(f'\n#   {m}' for m in many)
    if many_note:
        many_note = ('\n# Folders with many SQLite files, sent as plain copies (add one above if it is a'
                     '\n# live database, or put the folder in EXCLUDE):' + many_note)

    arr = lambda xs: '(' + ' '.join(f'"{x}"' for x in sorted(set(xs))) + ')'
    print(f"""# agentbox settings for this project (bash syntax). Paths are relative to this folder
# unless they start with / or ~/. The agentbox README explains each one.
# Written by `agentbox init`: check it before your first push.

# More folders to send along with this one (outside it), e.g. a sandbox or a git worktree.
EXTRA_DIRS=()

# rsync patterns never to send or bring back, on top of node_modules/, __pycache__/, *.pyc
# and .DS_Store. A leading / anchors a pattern at this folder.
EXCLUDE=()    # e.g. ("/logs/" "*.log" "/dist/")

# Patterns that are sent to the server but never copied back (uploads, caches, local state).
NO_PULL=()    # e.g. ("/media/")

# SQLite databases: sent as consistent snapshots, even while your app has them open. They are
# never copied back, so the server's changes to them stay on the server.
SQLITE_DBS={arr(dbs)}{many_note}

# Env files: sent without the keys in ENV_STRIP_KEYS, with ENV_APPEND added at the end.
ENV_FILES={arr(envs)}
# Found in your env files: keys that would let agents send real messages or move real money.
ENV_STRIP_KEYS={arr(risky)}
ENV_APPEND=""   # e.g. "EMAIL_BACKEND=django.core.mail.backends.console.EmailBackend"

# Rebuilt on the server, from `pip freeze` and from lock files, when they change.
PYTHON_VENVS={arr(venvs)}
NODE_DIRS={arr(nodes)}

# The server (agentbox setup).
NODE_MAJOR={node_major}            # Node.js major version, or none
INSTALL_CHROME=yes        # headless Chrome, for screenshots and browser tests (x86-64 only)
INSTALL_DOCKER={'yes' if docker else 'no'}
FIREWALL=yes              # only SSH comes in
TIMEZONE=""               # empty: this computer's time zone

# Claude on the server.
SYNC_CLAUDE_MEMORY=yes    # Claude's memory for this project travels both ways
CLAUDE_EXTRA=()           # more of ~/.claude to copy at setup, e.g. ("skills" "agents")
COPY_CLAUDE_HOOKS=no      # copy the hooks from your ~/.claude/settings.json (their paths must exist there)
SERVER_NOTES=""           # extra instructions for Claude on the server, about this project

# Dev servers kept running on the server (agentbox services): "name|folder|command", with the
# folder relative to this one. Bind them to 127.0.0.1; open them with VS Code's Ports panel or
# `agentbox tunnel PORT`. For example, a Django back end and a Vite front end:
SERVICES=()
# SERVICES=(
#   "django|backend|.venv/bin/python manage.py runserver 127.0.0.1:8000"
#   "vite|frontend|npm run dev -- --host 127.0.0.1 --port 5173"
# )

SESSION_NAME=""           # the tmux session name (default: this folder's name)
BACKUP_DIR=""             # where pulls keep old versions (default: ~/.local/state/agentbox/…)""")


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else '.')
