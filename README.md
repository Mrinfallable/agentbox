# agentbox

Run Claude Code on a server you rent, so long agent runs keep going when your own connection
drops. Watch them from [claude.ai/code](https://claude.ai/code) or the Claude app, see every
agent and workflow live in your browser with agentbox's dashboard (agentviz), get a push
notification on your phone when they finish, and copy the results back to your computer with
a backup and a one-command undo.

```
agentbox push      # send your project to the server
agentbox start     # start Claude there, with Remote Control on
                   # ...give it the task from your phone or browser, close the laptop...
agentbox viz       # watch its agents and workflows in your browser
agentbox pull      # see what changed on the server
agentbox pull --apply
```

It is one bash script plus a few helpers. It uses ssh, rsync, tmux and Claude Code's own
Remote Control. There is no service to run and no account to make, apart from the server.

## How it works

- **Same paths on both machines.** Your project goes to the same absolute path on the
  server, so git worktrees, scripts that name paths, and Claude's memory for the project
  (kept by path) all work there unchanged.
- **Claude runs in tmux** with `claude --remote-control`. Closing your laptop, or losing Wi-Fi,
  doesn't touch it. The session shows up in claude.ai/code and in the Claude app, where you
  can read it and type to it.
- **The dashboard shows the agents.** `agentbox viz` runs agentviz, the dashboard that comes
  with agentbox, on the server, next to the transcripts Claude writes, and opens it in your
  browser through an SSH tunnel that reconnects by itself when your connection drops.
- **Notifications** use Claude Code's push notifications. `agentbox setup` turns them on, and
  adds standing instructions on the server telling Claude to notify you when a long run ends,
  fails, stops at a usage limit, or needs a decision.
- **Pulls are three-way.** agentbox records your files at each push. On a pull, a file you
  changed here that the server didn't touch is kept as yours. A file changed on both sides is
  a conflict, and nothing is copied until you decide. Every pull saves the old versions and
  writes a `rollback.sh`.
- **Secrets stay put.** Env files are sent without the keys you list (for example the
  mail login, so agents can't send real email), and the server lets in only SSH.

## What you need

- **Your computer:** Linux, macOS, or Windows with WSL. bash 4.4 or later, rsync 3 or later,
  ssh, git and Python 3. On macOS: `brew install bash rsync`.
- **A server:** Debian or Ubuntu (Ubuntu 24.04 is tested), reachable by SSH as root or as a
  user with passwordless sudo. 4 CPUs, 8–16 GB of memory and 80 GB of disk suit most projects.
  Any provider works (Hetzner, DigitalOcean, Vultr, AWS EC2 or Lightsail and so on), and so does
  a machine at home, reached directly or through a Cloudflare tunnel. It never needs a screen:
  everything runs from the command line on your computer. See [Connecting](#connecting).
- **A Claude account** that can use Claude Code with Remote Control, and the Claude app on
  your phone, signed in to the same account, for push notifications.

## Install

```
curl -fsSL https://raw.githubusercontent.com/Mrinfallable/agentbox/main/install.sh | bash
```

Or from a clone: `git clone https://github.com/Mrinfallable/agentbox.git && cd agentbox &&
./install.sh`. Either way it puts an `agentbox` command in `~/.local/bin`, and next to it
`agentviz` and `workflows`, the dashboard's browser and terminal views (only where no other
program already has those names). Nothing needs root. `agentbox update` updates it.

## First run

1. In your project's folder: `agentbox init`. This makes an SSH key, writes
   `~/.config/agentbox/config` (your server) and `.agentbox.conf` (this project), and prints
   the public key.
2. Rent the server. Give the provider that public key, and choose Ubuntu 24.04.
3. Put the server's address in `~/.config/agentbox/config` (`AGENTBOX_HOST=...`). If the
   provider gives you a user other than root, set `AGENTBOX_USER` too.
4. Read `.agentbox.conf`. `init` filled it in from what your project holds: databases, env
   files, venvs and Node.js projects. Check what it strips from env files, and add any
   folders and patterns it can't guess.
5. `agentbox setup`. It installs Node.js, Chrome, Docker, a firewall, swap, Claude Code, and
   agentbox itself with its dashboard, and sets Claude up for notifications. This takes a few
   minutes, once per server.
6. `agentbox push`. The first push sends everything; later pushes send only changes.
7. `agentbox login`. Claude opens on the server: type `/login`, open the link on your
   computer, sign in, paste the code back, then `/exit`. Once per server.
8. `agentbox start`. Open claude.ai/code or the Claude app, pick the session, and give it work.
   `agentbox viz` shows its agents and workflows in your browser.

## Commands

```
agentbox init              set up this project: SSH key, config files, the key to give your provider
agentbox setup             install what agents need on the server (once per server; safe to repeat)
agentbox setup --claude-only   only refresh Claude's settings and instructions there (after editing SERVER_NOTES)
agentbox push [--force]    send the project: files, database snapshots, env files, memory, packages
agentbox login             sign Claude in on the server (once)
agentbox start [name]      start Claude with Remote Control in a tmux session on the server
agentbox status            server load, running sessions and their last lines, unpulled results
agentbox attach [name]     the session's terminal (Ctrl-b then d leaves it running)
agentbox stop [name]       stop a session (asks first)
agentbox viz               watch the server's agents in your browser (reconnects; Ctrl-C closes)
agentbox viz --here        the same page for the agents on this computer (Ctrl-C stops it)
agentbox viz update        send this agentbox and its dashboard to the server, and restart it
agentbox viz stop          stop the dashboard on the server
agentbox watch             the same view in this terminal (q quits); --here for this computer
agentbox watch --list      sessions with agents; -s ID picks one, --once prints a snapshot
agentbox tunnel PORT...    open a dev server running on the server: 5173 -> localhost:15173
agentbox pull              show what changed on the server; copies nothing
agentbox pull --apply      copy the changes here, with a backup and rollback.sh
agentbox ssh [command]     a shell on the server, or run one command there
agentbox update            update agentbox itself
agentbox -C DIR <command>  act on the project in DIR instead of the current folder
```

The project is the folder holding `.agentbox.conf`, found by walking up from where you are;
failing that, the git repository you are in.

## Configuration

**`~/.config/agentbox/config`**, shared by every project:

| Setting | Default | What it is |
|---|---|---|
| `AGENTBOX_HOST` | none | the server's address, or a `Host` name from `~/.ssh/config` |
| `AGENTBOX_USER` | `root` | the user to connect as; it needs passwordless sudo if it isn't root. `""` uses the `User` in `~/.ssh/config` |
| `AGENTBOX_PORT` | `""` | the SSH port; empty means 22, or the `Port` in `~/.ssh/config` |
| `AGENTBOX_KEY` | `~/.ssh/agentbox_ed25519` | the SSH key, used if the file exists; otherwise `~/.ssh/config` decides |

Environment variables of the same names override the file. `AGENTBOX_SSH_OPTS`, in the file or
the environment, adds ssh options, such as `-o ProxyJump=bastion`.

**`.agentbox.conf`** in the project, written by `agentbox init`. It is bash, and kept out of
git through `.git/info/exclude`. Paths are relative to the project unless they start with
`/` or `~/`.

| Setting | What it does |
|---|---|
| `EXTRA_DIRS=()` | more folders to sync, outside the project (a sandbox, a worktree) |
| `EXCLUDE=()` | rsync patterns never sent or brought back. `node_modules/`, `__pycache__/`, `*.pyc` and `.DS_Store` are always left out. A leading `/` anchors a pattern at the folder |
| `NO_PULL=()` | patterns sent but never copied back: uploads, caches, local state. `.git` is never copied back |
| `SQLITE_DBS=()` | SQLite files, sent as consistent snapshots (safe while your app has them open). They go one way: the server's copies are overwritten at each push and never pulled |
| `ENV_FILES=()` | env files, sent with `ENV_STRIP_KEYS` removed and `ENV_APPEND` added |
| `ENV_STRIP_KEYS=()` | keys to remove, such as a mail login, a webhook, live payment keys |
| `ENV_APPEND=""` | lines to add, such as `EMAIL_BACKEND=django.core.mail.backends.console.EmailBackend` |
| `PYTHON_VENVS=()` | venvs rebuilt on the server from `pip freeze` when their package list changes |
| `NODE_DIRS=()` | folders whose `node_modules` is installed on the server from the lock file (npm, pnpm or yarn) when it changes |
| `NODE_MAJOR=22` | the Node.js major version `setup` installs, or `none` |
| `INSTALL_CHROME=yes` | Google Chrome for headless browsing (x86-64 servers only) |
| `INSTALL_DOCKER=yes` | Docker, publishing ports on 127.0.0.1 only |
| `FIREWALL=yes` | ufw, letting in only SSH |
| `TIMEZONE=""` | the server's time zone; empty uses this computer's |
| `SYNC_CLAUDE_MEMORY=yes` | Claude's memory for this project travels both ways; the newer copy of each file wins |
| `CLAUDE_EXTRA=()` | more of `~/.claude` to copy at setup, such as `("skills" "agents")` |
| `COPY_CLAUDE_HOOKS=no` | copy the hooks in your `~/.claude/settings.json` to the server (their commands' paths must exist there) |
| `SERVER_NOTES=""` | instructions for Claude on the server about this project, added to its `~/.claude/CLAUDE.md` |
| `INSTALL_AGENTVIZ=yes` | `setup` sends agentbox and its dashboard to the server (`agentbox viz` and `watch` also do when it's missing) |
| `AGENTVIZ_PORT=7788` | the port the dashboard uses on the server (loopback only) |
| `AGENTVIZ_LOCAL_PORT=17788` | the port `agentbox viz` (and `viz --here`) opens on your computer |
| `SESSION_NAME=""` | the tmux session's name; default the project folder's name |
| `BACKUP_DIR=""` | where pulls keep old versions; default `~/.local/state/agentbox/<project>/backups` |

The `AGENTVIZ_*` settings are about the server, not one project, so they fit best in
`~/.config/agentbox/config`; `agentbox init` puts them there. `AGENTVIZ_SOURCE` and
`AGENTVIZ_REPO` are no longer used, now that the dashboard is part of agentbox: agentbox says
so when it meets them, and you can delete those lines.

[examples/agentbox.conf](examples/agentbox.conf) is a filled-in example for a Django and
React project.

## Connecting

agentbox uses plain `ssh` and `rsync`, so anything `ssh` can reach works. For anything beyond
an address and a key, put a `Host` entry in `~/.ssh/config` and set `AGENTBOX_HOST` to its name.

**A VPS that gives you root** (Hetzner, DigitalOcean and the like): `AGENTBOX_HOST` is its IP
address. Nothing else to set.

**AWS EC2.** Allow SSH (port 22) from your address in the instance's security group. Ubuntu
instances log you in as `ubuntu` with the `.pem` key from AWS (or import agentbox's public key
as the instance's key pair):

```
Host agents
  HostName 203.0.113.10
  User ubuntu
  IdentityFile ~/.ssh/my-ec2-key.pem
```

Then `AGENTBOX_HOST="agents"` and `AGENTBOX_USER="ubuntu"`. One catch: your project goes to
the same path on the server, and `ubuntu` can't reach anything under `/root`. If your project
lives under `/root`, let agentbox log in as root, once:

```
ssh agents 'sudo cp ~/.ssh/authorized_keys /root/.ssh/authorized_keys'
```

and set `AGENTBOX_USER="root"`. (agentbox stops with this advice if it meets the problem.)

**A machine at home behind a Cloudflare tunnel.** With SSH published through the tunnel and
`cloudflared` installed on your computer:

```
Host homebox
  HostName ssh.example.com
  User root
  ProxyCommand cloudflared access ssh --hostname %h
```

Then `AGENTBOX_HOST="homebox"`. Pushes, pulls, `viz` and `watch` all go through the tunnel.
If the machine does other jobs at home, consider `FIREWALL=no`, because `setup` otherwise
turns on a firewall that lets in only SSH.

**A jump host:** `ProxyJump bastion` in the `Host` entry, or `AGENTBOX_SSH_OPTS="-J bastion"`.

## Pulling, conflicts and undo

`agentbox pull` lists what the server changed, created and removed, with nothing copied yet.
It also lists files it would keep as they are, because you changed them here and the server
didn't, and any **conflicts**, changed on both sides since the last push or pull.

`agentbox pull --apply` copies the changes:
- old versions of every file it changes or removes go to the backup folder;
- the backup folder gets a `rollback.sh` that puts them back and deletes the files the pull
  added;
- the pull refuses if there are conflicts;
- `--apply --force` takes the server's version of conflicting files; yours stay in the backup.

Afterwards it names new migration files and changed dependency files, so you know to run them
or reinstall.

`agentbox push` refuses while the server holds results you haven't pulled, so a push can't
overwrite an agent's work. `push --force` overrides that.

What never comes back: `.git` (commits made on the server stay there; only file changes
travel), databases, env files, venvs, `node_modules`, and anything in `EXCLUDE` or `NO_PULL`.

## Watching agents (the dashboard)

agentbox comes with agentviz, a local web page showing Claude Code's agents and workflows
live: which are running and in which phase, what each is doing, its tokens, and how a
workflow's phases flowed. It lives in `viz/`. It reads the transcripts Claude writes, so it has
to run where Claude runs: on the server.

```
agentbox viz
```

This makes sure agentviz is installed and running on the server (in a tmux session called
`agentviz`), opens a tunnel from `localhost:17788` to it, and opens that address in a browser.
If your connection drops, the tunnel reconnects by itself; the page picks up where it was.
Ctrl-C closes the tunnel and leaves agentviz running on the server, so the next
`agentbox viz` is instant.

The page opens on the screen of whoever runs `agentbox viz`, never on the server (it has no
screen):
- `$BROWSER`, if it is set. VS Code sets it in its terminals, Remote-SSH ones included, so the
  page opens on the computer running VS Code.
- macOS: the default browser. WSL: the Windows browser.
- Linux: the default browser of the desktop's user, also when agentbox runs as root (under
  sudo, or a root terminal on someone's desktop), so it opens in their own browser and profile.
- No screen at all, such as an SSH login to a headless machine: it prints the `ssh -L` command
  to run on the computer in front of you, then the page is at the same address there.

`--no-browser` only prints the address.

- agentviz listens only on the server's loopback address, and the firewall lets in only SSH,
  so the tunnel is the only way to reach it. Transcripts hold your code; it stays that way.
- `agentbox viz update` sends this computer's agentbox, dashboard included, to
  `~/.local/share/agentbox` on the server, with the `agentbox`, `agentviz` and `workflows`
  commands in `~/.local/bin` there, and restarts it. `agentbox viz stop` stops it.
- `agentbox status` says whether it is running.
- The dashboard needs Python 3.12 or later where it runs: on the server, and on this computer
  for `--here`. Ubuntu 24.04 has it.

**In the terminal instead:** `agentbox watch` runs the dashboard's terminal view, `workflows`,
on the server and shows it here over SSH: the same runs, phases and agents, with no browser
and no tunnel. Arrow keys pick an agent, Enter zooms in, `q` quits. If the connection drops,
it reconnects. `agentbox watch --once` prints a plain snapshot instead.

**The agents on this computer:** `agentbox viz --here` and `agentbox watch --here` show the
agents running where you type them, with no server involved: `viz --here` serves the page on
`localhost:17788` (`AGENTVIZ_LOCAL_PORT`) until Ctrl-C, and opens it the same way as above.
When no server is set (`AGENTBOX_HOST` is empty), `viz` and `watch` do this by themselves, so
in a terminal on the server itself (VS Code Remote-SSH, say) they show the server's agents.

`agentbox tunnel` uses the same reconnecting tunnel for any other port, such as a dev server.

## Notifications

`setup` turns on two settings in Claude Code on the server: "Push when Claude decides" and
"Push when actions required". They work while the session has Remote Control on and the Claude
app on your phone is signed in to the same account. Claude decides when to send a push. The
instructions `setup` adds to the server's `~/.claude/CLAUDE.md` ask it to push when a long run
ends, fails or stops at a usage limit, and when it needs a decision. Ask for one in your
prompt too, for anything you care about.

`setup` also turns on `autoContinueAtUsageLimit`. Claude Code's documentation says not every
kind of session pauses and resumes at a usage limit, so check on long runs.

## Safety

- The server is yours, and so is what you send it. Agents on it can read your code, the env
  files you send, and the database snapshots. Strip what they don't need.
- The firewall lets in only SSH. Docker is set to publish ports on 127.0.0.1, because Docker's
  own firewall rules would otherwise bypass ufw. Reach a dev server with `agentbox tunnel`, and
  agentviz with `agentbox viz`.
- The SSH key is used for this server only. Host keys are accepted on first use.
- `agentbox stop` asks before stopping a session. Nothing on the server is deleted except what
  a push replaces.
- Claude on the server is told not to commit, push or deploy. That is an instruction, not a
  lock: send only the credentials you are happy for it to have.

## Limits

- One server. Several projects can share it; each has its own session and its own records.
- Databases are SQLite only. Others (Postgres, MySQL) can run on the server, but agentbox
  doesn't copy their data.
- A Python venv on the server uses the same minor version as yours if the server has it, and
  otherwise the server's `python3`. Editable installs and local-file packages are left out of
  the rebuild.
- File names with newlines or control characters aren't handled.

## Testing

`tests/e2e.sh` runs the whole flow against an SSH server in a Docker container: push, edits on
both sides, conflicts, pull, rollback, sessions, agentviz (with a dropped connection and a real
Ctrl-C), the dashboard here and on the server, and the sudo path. It needs Docker, and doesn't
touch any real server. Then it runs the extra checks in `tests/parts/` (see the README there);
`E2E_PARTS="name ..."` runs only those parts, `E2E_PARTS=none` none of them.

## License

MIT. See [LICENSE](LICENSE).
