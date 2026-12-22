# agentbox

agentbox runs Claude Code agents, and your project's dev servers, on a server of your own, so
they keep going when your laptop sleeps or your Wi-Fi drops. You work in that server from
anywhere: VS Code on your laptop, VS Code in a browser (vscode.dev) on any other computer, and
the Claude app on your phone. One dashboard, in the browser or the terminal, shows every agent
and workflow and lets you start, message and stop them. It is one bash script plus a few
helpers, built on ssh, rsync, tmux and Claude Code's own Remote Control: no service to run and
no account to make, apart from the server.

## Two ways to use it

### Server is home (recommended for working from anywhere)

The server's copy of your project becomes the one you work in. Once, from your laptop, in the
project's folder:

```
agentbox init              # an SSH key and two config files; prints the key for your provider
agentbox setup             # install what agents and dev servers need on the server
agentbox push              # copy the project there, at the same path, with its databases and env files
agentbox login             # sign Claude in on the server
agentbox home server       # from now on the server's copy is the one you work in
agentbox services start    # keep your dev servers running there (SERVICES in .agentbox.conf)
agentbox vscode            # VS Code on this laptop, working on the server (Remote-SSH)
agentbox vscode tunnel     # VS Code in any browser, through vscode.dev
```

Then, day to day:

- **On your laptop:** VS Code, connected to the server with Remote-SSH, with the project's
  folder open. Its terminal runs on the server, and its Ports panel opens your dev servers.
- **On any other computer:** `https://vscode.dev/tunnel/NAME/your/project` in a browser,
  signed in with the same GitHub account. `agentbox vscode tunnel` prints the address.
- **On your phone:** the Claude app. Sessions started with `agentbox start` or from the
  dashboard have Remote Control on, so they show up there and at claude.ai/code, and you get a
  push notification when a long run ends.
- **The dashboard:** `agentbox viz` opens it in your browser, and its Agents view starts new
  agents, sends them messages and shows what they changed. `agentbox watch` is the same in a
  terminal.
- **In a terminal on the server** (VS Code's, say), agentbox works on that machine: `start`,
  `attach`, `status`, `stop`, `services`, `home`, `viz`, `watch` and `vscode tunnel`. The rest
  (`setup`, `push`, `pull`, `login`, `init`, `ssh`, `tunnel`, `vscode`, and moving the home)
  say they're run from the laptop.

While the server is home, `agentbox push` refuses, so an old laptop copy can't overwrite your
work there. `agentbox pull --apply` makes the laptop's copy match the server's, for a backup or
offline work: its files, its git commits and branches (`.git`), and its databases
(`SQLITE_DBS`). The server's version wins wherever they differ, and yours goes to a backup.

- `agentbox home server` needs a push first, with nothing changed on either side since the last
  push or pull: it lists what did, and says to push or pull first, so both copies match when the
  server takes over. It is recorded on the laptop and on the server, so a push from another
  computer refuses too.
- `agentbox home` says where the home is: `home: laptop` or `home: server (since ...)`.
  `agentbox status` says it too.
- To work on the laptop for a while (on a plane, say): `agentbox pull --apply`, then
  `agentbox home laptop`, edit, `agentbox push` when you're back online, then
  `agentbox home server` again. `home laptop` first checks that this computer has everything
  the server has (files, commits, databases), and until it has, it lists what's missing, says
  to pull, and leaves the home on the server. From a computer with no record of the project
  (another one, or this one after its records were lost), it says to pull first.
- Your laptop copy goes stale while the server is home: treat it as a backup, and don't edit
  both.

### Laptop is home (the original flow)

You edit on your laptop, and the server runs agents on a copy:

```
agentbox push              # send your project to the server
agentbox start             # start Claude there, with Remote Control on
                           # ...give it the task from your phone or browser, close the laptop...
agentbox viz               # watch its agents and workflows in your browser
agentbox pull              # see what changed on the server
agentbox pull --apply      # copy it here, with a backup and a rollback script
```

- **Same paths on both machines.** The project goes to the same absolute path on the server, so
  git worktrees, scripts that name paths, and Claude's memory for the project (kept by path) all
  work there unchanged.
- **Claude runs in tmux** with `claude --remote-control`. Closing your laptop, or losing Wi-Fi,
  doesn't touch it. The session shows up in claude.ai/code and the Claude app, where you can
  read it and type to it.
- **Pushes check first.** A push compares the server's files with the last push or pull, and if
  something changed there it lists what and stops, so it never overwrites an agent's work.
- **Pulls are three-way.** A file you changed here that the server didn't touch is kept as
  yours. A file changed on both sides is a conflict, and nothing is copied until you decide.
  Every pull saves the old versions and writes a `rollback.sh`.
- **Secrets stay put.** Env files are sent without the keys you list (a mail login, say, so
  agents can't send real email), and the server lets in only SSH.

## Install

**What you need:**

- **Your computer:** Linux, macOS, or Windows with WSL. bash 4.4 or later, rsync 3 or later,
  ssh, git and Python 3 (3.12 or later for the dashboard). On macOS: `brew install bash rsync`.
- **A server:** Debian or Ubuntu (Ubuntu 24.04 is tested), reachable by SSH as root or as a
  user with passwordless sudo. 4 CPUs, 8–16 GB of memory and 80 GB of disk suit most projects.
  Any provider works (Hetzner, DigitalOcean, Vultr, AWS EC2 or Lightsail and so on), and so does
  a machine at home, reached directly or through a Cloudflare tunnel. It never needs a screen.
  See [Connecting](#connecting).
- **A Claude account** that can use Claude Code with Remote Control, and the Claude app on
  your phone, signed in to the same account, for push notifications.
- **For VS Code:** VS Code with Microsoft's Remote - SSH extension on your laptop; for
  vscode.dev, a GitHub account.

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
   files, venvs and Node.js projects. Check what it strips from env files, add any folders and
   patterns it can't guess, and list your dev servers in `SERVICES`.
5. `agentbox setup`. It installs git, tmux, cron, Node.js, Chrome, Docker, a firewall, swap,
   Claude Code, and agentbox itself with its dashboard, puts `~/.local/bin` on the PATH, and
   sets Claude up for notifications. This takes a few minutes, once per server.
6. `agentbox push`. The first push sends everything; later pushes send only changes.
7. `agentbox login`. Claude opens on the server: type `/login`, open the link on your
   computer, sign in, paste the code back, then `/exit`. Once per server.
8. Then either:
   - **server is home:** `agentbox home server`, `agentbox services start`, `agentbox vscode`
     and `agentbox vscode tunnel`, as in [Server is home](#server-is-home-recommended-for-working-from-anywhere);
   - **laptop is home:** `agentbox start`, then open claude.ai/code or the Claude app, pick the
     session, and give it work.

## Commands

```
agentbox init              set up this project: SSH key, config files, the key to give your provider
agentbox setup             install what agents need on the server (once per server; safe to repeat)
agentbox setup --claude-only   only refresh Claude's settings and instructions there (after editing SERVER_NOTES)
agentbox push [--force]    send the project; refuses if the server's copy changed since the last push or pull
agentbox login             sign Claude in on the server (once)

agentbox home              where this project lives: the laptop (you push to the server) or the server
agentbox home server       make the server its home: you work there, push refuses, pull brings a copy back
agentbox home laptop       move the home back to this computer, once it has all the server's work

agentbox start [name]      start Claude with Remote Control in a tmux session on the server
agentbox attach [name]     the session's terminal (Ctrl-b then d leaves it running)
agentbox status            the server, this project (home, results waiting, dev servers), the dashboard, sessions
agentbox stop [name]       stop a session (asks first)

agentbox services          this project's dev servers on the server: running or not, port, last log line
agentbox services start|stop|restart [NAME...]   all of them, or the ones named; they survive crashes and reboots
agentbox services logs NAME [-f]   one's output; -f keeps following it

agentbox vscode [NAME]     VS Code on this computer, on the server (Remote-SSH): adds Host NAME (default agentbox) to ~/.ssh/config
agentbox vscode tunnel [NAME]   VS Code in a browser on any computer (vscode.dev), through a tunnel the server keeps open

agentbox viz               the dashboard of the server's agents, in your browser (reconnects; Ctrl-C closes);
                           on the server itself, it starts or opens the server's own
agentbox viz --here        the same page for the agents on this computer (Ctrl-C stops it)
agentbox viz --no-browser  print its address instead of opening it
agentbox viz update        send this agentbox and its dashboard to the server, and restart it
agentbox viz stop          stop the dashboard on the server
agentbox watch             the dashboard in this terminal (q quits); --here for this computer
agentbox watch --list      sessions with agents; -s ID picks one, --once prints a snapshot, -a shows older ones

agentbox tunnel PORT...    open a port on the server here: 5173 -> localhost:15173 (or 8080:5173)
agentbox pull              show what changed on the server; copies nothing
agentbox pull --apply      copy the changes here, with a backup and rollback.sh
agentbox pull --apply --force   also when there are conflicts: the server's version wins, yours goes to the backup
agentbox ssh [command]     a shell on the server, or run one command there
agentbox update            update agentbox itself (then 'agentbox viz update' for the server's copy)
agentbox version           its version
agentbox help              this list
agentbox -C DIR <command>  act on the project in DIR instead of the current folder
```

The project is the folder holding `.agentbox.conf`, found by walking up from where you are;
failing that, the git repository you are in.

## Configuration

Two files, both bash. agentbox reads the defaults, then `~/.config/agentbox/config`, then the
project's `.agentbox.conf`, so any setting can go in either, and the project's wins. Paths are
relative to the project unless they start with `/` or `~/`.

**`~/.config/agentbox/config`**, the server and the dashboard, shared by every project:

| Setting | Default | What it is |
|---|---|---|
| `AGENTBOX_HOST` | none | the server's address, or a `Host` name from `~/.ssh/config`. Empty on the server itself |
| `AGENTBOX_USER` | `root` | the user to connect as; it needs passwordless sudo if it isn't root. `""` uses the `User` in `~/.ssh/config` |
| `AGENTBOX_PORT` | `""` | the SSH port; empty means 22, or the `Port` in `~/.ssh/config` |
| `AGENTBOX_KEY` | `~/.ssh/agentbox_ed25519` | the SSH key, used if the file exists; otherwise `~/.ssh/config` decides |
| `AGENTBOX_SSH_OPTS` | `""` | more ssh options, such as `-o ProxyJump=bastion` |
| `INSTALL_AGENTVIZ` | `yes` | `setup` sends agentbox and its dashboard to the server (`viz` and `watch` also do when it's missing) |
| `AGENTVIZ_PORT` | `7788` | the dashboard's port on the server (loopback only) |
| `AGENTVIZ_LOCAL_PORT` | `17788` | the port `agentbox viz` (and `viz --here`) opens on your computer |
| `AGENTVIZ_ALLOW_HOSTS` | `""` | more names the dashboard answers to, such as `"*.devtunnels.ms"` for vscode.dev: see [Opening it from anywhere](#opening-it-from-anywhere) |

`AGENTBOX_HOST`, `_USER`, `_PORT` and `_KEY` in the environment override the files.
`AGENTBOX_SSH_OPTS` and `AGENTVIZ_ALLOW_HOSTS` in the environment are used where no file sets
them. `XDG_CONFIG_HOME` moves the config folder, and `AGENTBOX_SKIP_BUILD=1` makes a push skip
rebuilding venvs and `node_modules`.
`AGENTVIZ_SOURCE` and `AGENTVIZ_REPO`, from when the dashboard was a separate program, are no
longer used: agentbox says so when it meets them, and you can delete those lines.

**`.agentbox.conf`** in the project, written by `agentbox init`. It travels with the project
(so agentbox on the server reads it too), and is kept out of git through `.git/info/exclude`.

| Setting | What it does |
|---|---|
| `EXTRA_DIRS=()` | more folders to sync, outside the project (a sandbox, a worktree) |
| `EXCLUDE=()` | rsync patterns never sent or brought back. `node_modules/`, `__pycache__/`, `*.pyc` and `.DS_Store` are always left out. A leading `/` anchors a pattern at the folder |
| `NO_PULL=()` | patterns sent but never copied back or checked: uploads, caches, local state. `.git` is never copied back |
| `SQLITE_DBS=()` | SQLite files, sent as consistent snapshots (safe while your app has them open). They go one way: the server's copies are overwritten at each push and never pulled |
| `ENV_FILES=()` | env files, sent with `ENV_STRIP_KEYS` removed and `ENV_APPEND` added |
| `ENV_STRIP_KEYS=()` | keys to remove, such as a mail login, a webhook, live payment keys |
| `ENV_APPEND=""` | lines to add, such as `EMAIL_BACKEND=django.core.mail.backends.console.EmailBackend` |
| `PYTHON_VENVS=()` | venvs rebuilt on the server from `pip freeze` when their package list changes |
| `NODE_DIRS=()` | folders whose `node_modules` is installed on the server from the lock file (npm, pnpm or yarn) when it changes |
| `SERVICES=()` | dev servers kept running on the server, each `"name\|folder\|command"`: see [Dev servers](#dev-servers-agentbox-services) |
| `NODE_MAJOR=22` | the Node.js major version `setup` installs, or `none` |
| `INSTALL_CHROME=yes` | Google Chrome for headless browsing (x86-64 servers only) |
| `INSTALL_DOCKER=yes` | Docker, publishing ports on 127.0.0.1 only |
| `FIREWALL=yes` | ufw, letting in only SSH |
| `TIMEZONE=""` | the server's time zone; empty uses this computer's |
| `SYNC_CLAUDE_MEMORY=yes` | Claude's memory for this project travels both ways; the newer copy of each file wins |
| `CLAUDE_EXTRA=()` | more of `~/.claude` to copy at setup, such as `("skills" "agents")` |
| `COPY_CLAUDE_HOOKS=no` | copy the hooks in your `~/.claude/settings.json` to the server (their commands' paths must exist there) |
| `SERVER_NOTES=""` | instructions for Claude on the server about this project, added to its `~/.claude/CLAUDE.md` |
| `SESSION_NAME=""` | the tmux session's name; default the project folder's name. `agentviz` and names starting `svc-` are kept for the dashboard and the dev servers |
| `BACKUP_DIR=""` | where pulls keep old versions; default `~/.local/state/agentbox/<project>/backups` |

[examples/agentbox.conf](examples/agentbox.conf) is a filled-in example for a Django and
React project.

## Connecting

agentbox uses plain `ssh` and `rsync`, so anything `ssh` can reach works. For anything beyond
an address and a key, put a `Host` entry in `~/.ssh/config` and set `AGENTBOX_HOST` to its name.
`agentbox vscode` then uses that entry as it is.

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
  IdentityFile ~/.ssh/agentbox_ed25519
  ProxyCommand cloudflared access ssh --hostname %h
```

Then `AGENTBOX_HOST="homebox"`. Pushes, pulls, `viz`, `watch` and VS Code's Remote-SSH all go
through the tunnel. If the machine does other jobs at home, consider `FIREWALL=no`, because
`setup` otherwise turns on a firewall that lets in only SSH.

**A jump host:** `ProxyJump bastion` in the `Host` entry, or `AGENTBOX_SSH_OPTS="-J bastion"`.

## The dashboard

agentbox comes with a dashboard of Claude Code's agents (it is called agentviz, and lives in
`viz/`). It has two views:

- **Workflows:** which agents and workflows are running and in which phase, what each is doing,
  its tokens, and how a workflow's phases flowed.
- **Agents:** the Claude Code sessions running in tmux on that machine, and controls to start,
  message and end them (below).

It reads the transcripts Claude writes and the sessions in tmux, so it runs where Claude runs:
on the server.

### Opening it

```
agentbox viz
```

This makes sure the dashboard is installed and running on the server (in a tmux session called
`agentviz`), opens a tunnel from `localhost:17788` to it, and opens that address in a browser.
If your connection drops, the tunnel reconnects by itself; the page picks up where it was.
Ctrl-C closes the tunnel and leaves the dashboard running on the server, so the next
`agentbox viz` is instant. `--no-browser` only prints the address.

The page opens on the screen of whoever runs `agentbox viz`, never on the server (it has no
screen):
- `$BROWSER`, if it is set. VS Code sets it in its terminals, Remote-SSH ones included, so the
  page opens on the computer running VS Code.
- macOS: the default browser. WSL: the Windows browser.
- Linux: the default browser of the desktop's user, also when agentbox runs as root (under
  sudo, or a root terminal on someone's desktop), so it opens in their own browser and profile.
- No screen at all, such as an SSH login to a headless machine: it prints the `ssh -L` command
  to run on the computer in front of you, then the page is at the same address there.

**On the server itself** (in VS Code's terminal there, say), `agentbox viz` uses the server's
own dashboard, the one your laptop's `agentbox viz` opens: on port 7788, with the settings the
laptop last started it with (`AGENTVIZ_ALLOW_HOSTS` included). It starts it if it isn't
running, prints its address and opens it with `$BROWSER` (VS Code forwards the port), and
leaves it running. `agentbox viz stop` there stops it. That machine counts as the server when no
server is set there (`AGENTBOX_HOST` is empty) and a push has been made to it.

**The agents on this computer:** `agentbox viz --here` and `agentbox watch --here` show the
agents running where you type them, with no server involved: `viz --here` serves the page on
`localhost:17788` (`AGENTVIZ_LOCAL_PORT`) until Ctrl-C, and opens it the same way as above.
When no server is set, `watch` does this by itself, and so does `viz` on a computer no push
has been made to.

**In the terminal instead:** `agentbox watch` runs the dashboard's terminal view, `workflows`,
on the server and shows it here over SSH: the same runs, phases and agents, with no browser
and no tunnel. Arrow keys pick an agent, Enter zooms in, `q` quits. If the connection drops,
it reconnects. `agentbox watch --once` prints a plain snapshot instead, `--list` lists the
sessions with agents, and `-s ID` picks one.

- `agentbox viz update` sends this computer's agentbox, dashboard included, to
  `~/.local/share/agentbox` on the server, with the `agentbox`, `agentviz` and `workflows`
  commands in `~/.local/bin` there, and restarts it. `agentbox viz stop` stops it.
- `agentbox status` says whether it is running. A dashboard started with other settings
  (`AGENTVIZ_PORT`, `AGENTVIZ_ALLOW_HOSTS`) is started again with the new ones the next time
  `agentbox viz` runs from the laptop.
- **After the server restarts,** the dashboard starts again by itself, with the same settings,
  if it was running before (not stopped with `agentbox viz stop`): the `@reboot` line in your
  crontab there (the one `agentbox services` uses, added when the dashboard starts if cron is
  installed; `agentbox setup` installs it) does it. So vscode.dev's forwarded port works again
  without anyone running `agentbox viz` from the laptop.
- The dashboard needs Python 3.12 or later where it runs: on the server, and on this computer
  for `--here`. Ubuntu 24.04 has it.

### The Agents view: steering agents from the page

- **Sessions.** Each one shows its folder and what Claude is doing: *Working* (its screen
  says "esc to interrupt"), *Ready* (its message box is waiting for you), *Needs a look* (a
  question or a menu is on its screen), *Starting*, or *No Claude* (Claude has exited and
  left a shell). Open one to see its screen, refreshed every 2 seconds. The dashboard's own
  session (`agentviz`) and the dev servers' sessions (`svc-*`) are not listed.
- **New agent.** Pick a folder, optionally a name (letters, digits, `-` and `_`; `agent-1`,
  `agent-2`… by default) and a first message. It starts Claude exactly as `agentbox start`
  does: in a tmux session, with Remote Control on, so it also shows up in claude.ai/code and
  the Claude app, and it keeps going when you close the page. The first message is typed in
  once Claude shows its message box. If Claude asks a question first (trust this folder?,
  say) and the box doesn't appear within two minutes, the message is not sent, never typed
  into anything else, and the page offers to put it back in the message box for you.
- **Messages.** Type in the box under the screen; Ctrl+Enter (or the Send button) sends it.
  Several lines arrive as one message. The page sends only while Claude shows its message
  box (also while it works: Claude queues it); if a question is on the screen, it says so,
  and *Send anyway* overrides that.
- **Interrupt** presses Esc in Claude, which stops what it is doing. **Keys** under the
  screen (arrows, Enter, Esc, Shift+Tab, 1 to 3) answer a question or pick from a menu.
  **End session** stops the session, after asking.
- **Changes.** For a session's folder, or any project in the list: git's changed files with
  their line counts, and each file's diff (new files as new-file diffs; at most 300 KB of one
  diff is shown, and the page says when it cut one). Read-only: there is nothing to commit or
  discard here.
- **Folders** offered are the projects agentbox pushed (`~/.agentbox/projects.list` on the
  server, one path per line, which every push adds to), the folders of running sessions, and
  where Claude ran lately (from the newest transcripts). Only folders that exist are offered,
  and the page can only start sessions and show changes in those.

On a phone the page shows the list or one session at a time, with a link back.

### Opening it from anywhere

- **From your laptop:** `agentbox viz`, as above (the page is at `http://localhost:17788`), or
  `agentbox viz` in a VS Code terminal on the server, which opens the server's dashboard on
  port 7788 (VS Code forwards it).
- **From vscode.dev,** in any browser: forward the dashboard's port, 7788, in the Ports panel,
  and open the address VS Code gives you, which looks like
  `https://<id>-7788.<region>.devtunnels.ms`. The dashboard answers only to `localhost` and
  the like unless told otherwise, so first set `AGENTVIZ_ALLOW_HOSTS="*.devtunnels.ms"` in
  `~/.config/agentbox/config` on your laptop (`agentbox init` leaves that line there, behind a
  `#`) and run `agentbox viz update`, which restarts the server's dashboard with it. It keeps
  that setting after the server restarts, and `agentbox viz` on the server keeps it too. Keep
  the forwarded port private (VS Code's default), so only your GitHub account can open it.

### How the controls are kept to you

The Agents view can start programs on the server, so the dashboard guards it:

- It listens on the server's loopback address only. The firewall lets in only SSH, so the ways
  in are your SSH tunnel and VS Code's forwarded ports.
- It answers only to programs run by its own user (or root). Loopback is open to every program
  on the machine, whoever runs it, so on Linux the dashboard asks the kernel who owns each
  connection (`/proc/net/tcp`) and refuses everyone else: other users and services on the server
  get neither the page nor the token. Your ways in all run as you: SSH works as the user it
  logged in, and so do VS Code's port forwarding and its tunnel.
- It answers only when the page was asked for as `localhost`, `127.0.0.1` or the like (plus
  the names you allow). That stops a trick called DNS rebinding, where another website points
  its own name at your computer to read the page.
- Every action (a POST) needs the dashboard's token: a random value kept in
  `~/.agentbox/dashboard-token` on the server, made on first start and readable only by you.
  The page reads it from the dashboard itself, which hands it only to your own programs; a page
  from any other site can't read it, because the browser won't let it read the answer. Where
  the dashboard can't tell who is asking (on a Mac, for `agentbox viz --here`), it gives the
  token to no one, and its Agents view there only watches.
- Actions must be sent as JSON (an HTML form on another site can't send that), and when the
  browser says which page sent one, it must be the dashboard's own: the same name and port the
  request was sent to, so a page on another local port (a dev server, say) can't send one.
- A port forwarded to your laptop (`agentbox viz`'s tunnel, VS Code's Ports panel) is open to
  every program on the laptop, as any local port is, and they reach the dashboard as you. On a
  computer you share with other people, close the tunnel when you're done.
- Commands run without a shell, and the page can only name sessions tmux lists, folders from
  the list above, and files that `git status` lists.
- `AGENTVIZ_ALLOW_HOSTS` takes only names whose last two parts are spelled out
  (`*.devtunnels.ms`, not `*` or `*.ms`), and the token rule still applies to them.

The dashboard's own options that matter here, for running it by hand (`agentviz --help` lists
them all):

| `agentviz` option | What it does |
|---|---|
| `--port N` | the port (default 7788) |
| `--allow-host PATTERN` | also answer to this name (a shell wildcard such as `*.devtunnels.ms`); repeatable. `AGENTVIZ_ALLOW_HOSTS` (space-separated) adds more. None by default |
| `--ready-timeout SECONDS` | how long a new session's first message waits for Claude's message box (default 120; `AGENTVIZ_READY_TIMEOUT`) |

## Dev servers (agentbox services)

`agentbox services` keeps your project's dev servers running on the server, so the site is
always up while you work on it, from VS Code, from a browser or from your phone. List them in
`.agentbox.conf`:

```
SERVICES=(
  "django|backend|../.venv/bin/python manage.py runserver 127.0.0.1:8000"
  "vite|frontend|npm run dev -- --host 127.0.0.1 --port 5173"
)
```

Each entry is `name|folder|command`. The name is letters, digits, `-` and `_`. The folder is
relative to the project (empty means the project itself), or absolute. The command runs in that
folder in a login shell, as it would in a terminal there, with `~/.local/bin` on the `PATH`.
Bind dev servers to `127.0.0.1`: the firewall lets in only SSH anyway, and the ways in below
all go through SSH.

```
agentbox services                   the list: running or stopped and since when, the port, the last log line
agentbox services start [NAME...]   start them all, or the ones named
agentbox services stop [NAME...]    stop them; they stay stopped, after a reboot too
agentbox services restart [NAME...] stop and start, e.g. after you change SERVICES
agentbox services logs NAME [-f]    the end of one's output; -f keeps following it (Ctrl-C stops)
```

- **Each runs in its own tmux session**, named `svc-<project>-<name>`, inside a loop that
  starts it again when it exits: after 1 second, then 2, 4 and so on up to 30 if it keeps
  failing at once (the count starts over once it has run for a minute). `stop` ends the loop,
  and what's stopped stays stopped.
- **After a reboot,** what was running starts again. `services start` adds one line to your
  crontab on the server (`@reboot ...`, marked `# agentbox: start services after a reboot`)
  that does it for every project with services. It is added once, however often you start
  them, and taken out when no project has services any more and the dashboard isn't running.
  The same line starts the dashboard again. `agentbox setup` installs and turns on cron; on a
  server set up before, the first `services start` installs it.
- **Their output** goes to `~/.agentbox/logs/<project>/<name>.log` on the server, together
  with a line from agentbox each time one starts or exits. A log is trimmed back to its last
  5 MB when it passes 20 MB.
- **The port** in the list is the one the service is listening on (read from the server's
  process table), or, while it isn't listening, the one its command names.
- `agentbox status` shows them too, one line each.
- **Opening them:** with VS Code connected to the server (Remote-SSH or vscode.dev), its Ports
  panel forwards them to you. Without VS Code, `agentbox tunnel 8000 5173` opens them at
  `localhost:18000` and `localhost:15173`.
- `start` and `restart` send this copy's `SERVICES` to the server, so after editing it,
  `agentbox services restart NAME` runs the new command. A service you take out of `SERVICES`
  keeps running until you stop it, and the list says so.
- `agentbox services` (the list), `logs` and `stop` change nothing the server keeps. The laptop's
  and the server's `.agentbox.conf` can differ (while the server is home, pushes don't carry
  edits across): the list then shows the server's services and says the two differ. From a
  copy with no `SERVICES` at all, `start` and `restart` refuse rather than take the server's
  away, and `stop` with no names stops them and makes the server forget them, which is how
  you remove them for good.
- In a terminal on the server, `agentbox services` works the same, on that machine.
- If a service writes files into the project (uploads, logs, a cache), add them to `EXCLUDE` or
  `NO_PULL`, or every push will stop to tell you the server's copy changed.

## VS Code

Work on the server's copy of your project in VS Code, from this computer or from any other.

**On this computer (Remote-SSH):**

```
agentbox vscode
```

This makes sure `~/.ssh/config` has an entry VS Code can connect with. If `AGENTBOX_HOST` is
already a `Host` there (or one that ssh resolves through an `Include` or a pattern), it is used
as it is and nothing is written; agentbox only warns if that entry logs in as another user or
port, or doesn't name agentbox's key (`AGENTBOX_KEY`), and prints the line to add. agentbox
passes its key to ssh itself, but VS Code uses only what the entry says, and with no
`IdentityFile` it tries only your default keys. Otherwise agentbox adds a block named `agentbox` (or the name you give:
`agentbox vscode myserver`) with the server's address, user, port and key, between
`# >>> agentbox NAME` and `# <<< agentbox NAME` lines. It goes before your first `Host`, so a
`Host *` further down can't override it. The file is backed up first
(`config.agentbox-backup-<time>`), running it again replaces the block instead of adding
another, and a `Host NAME` of your own is never touched. It then prints the three steps: install
the **Remote - SSH** extension, run **Remote-SSH: Connect to Host...** and pick the name, and
open your project's folder (or, from a terminal, `code --remote ssh-remote+NAME /your/project`).
VS Code's terminal then runs on the server, and its Ports panel opens your dev servers.

`AGENTBOX_SSH_OPTS` isn't copied into the block: if the server needs those options (a jump
host, say), add them to it by hand, or point `AGENTBOX_HOST` at a `Host` entry of your own.

**On any computer, in a browser (vscode.dev):**

```
agentbox vscode tunnel
```

This uses VS Code's own tunnels: the server keeps a connection open to Microsoft's tunnel
service, and you open `https://vscode.dev/tunnel/NAME/your/project` in any browser and sign in
with the same GitHub account. Nothing on the server is opened to the internet.

1. agentbox installs VS Code's command-line tool on the server, `~/.local/bin/code`, if it
   isn't there (the standalone CLI from code.visualstudio.com, for x86-64 or ARM). A different
   program called `code` there is left alone.
2. In your terminal, over SSH, it runs `code tunnel user login --provider github`, which prints
   a code and an address: open the address on any device and type the code in.
3. It turns on lingering for your user on the server (`loginctl enable-linger`), so services
   keep running when you are logged out, and runs `code tunnel service install --name NAME`,
   which installs the tunnel as a systemd user service that starts again after a reboot. The
   first time, VS Code asks you to accept the license terms of its server: you answer that
   yourself; agentbox never accepts them for you.
4. It prints the address to open.

NAME is the tunnel's name in your GitHub account: what you give (`agentbox vscode tunnel
myserver`), or else `AGENTBOX_HOST` if it is a plain name like `agents`, or else the server's
hostname, made into what VS Code accepts (a–z, 0–9 and `-`, at most 20). Running it again when
the tunnel is already installed just prints the address. It also works in a terminal on the
server itself. To remove the tunnel:
`agentbox ssh '~/.local/bin/code tunnel service uninstall'`.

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

While the server is the project's home, a pull makes this copy match the server's: wherever the
two differ the server's version wins, with no `--force`, and yours goes to the backup with a
`rollback.sh`, as with any pull. Its `.git` comes too (the commits and branches made there,
git's lock files aside), and its databases (`SQLITE_DBS`, as consistent snapshots), so the
laptop has all the work before `agentbox home laptop`. `pull` without `--apply` lists the
branches that differ. `rollback.sh` puts back your `.git` and databases as well.

Afterwards it names new migration files and changed dependency files, so you know to run them
or reinstall.

**Pushes never overwrite the server's work by surprise.** `agentbox push` refuses when:
- the server is the project's home (see [Server is home](#server-is-home-recommended-for-working-from-anywhere));
- a session started since your last pull (its results may still be coming); or
- the server's files changed since the last push or pull, however that happened: an agent,
  or you editing there directly in VS Code, vscode.dev or a terminal. It lists what changed
  (the first 20 and a count): files changed, new or removed there, and git branches or tags
  made there.

`agentbox pull --apply` brings those changes here; then push. Commits made on the server
don't come with a pull while the laptop is home: push them from the server to your git host
and `git pull` them here, or make the server home for a moment (`agentbox home server`,
`agentbox pull --apply`, `agentbox home laptop`), since a pull brings them then. The refusal
says so. `agentbox push --force` overwrites them
anyway, after saving every server file it replaces or deletes in
`~/.agentbox/backups/<project>/<time>/` on the server, each under its full path, so
`/srv/app/a.txt` is saved as `~/.agentbox/backups/<project>/<time>/srv/app/a.txt`.

A first push from a computer with no record of the project sends everything, with no check,
when the folder is new to the server. When a push already put it there (from another computer,
or from this one before its records in `~/.local/state/agentbox` were lost), the push refuses,
because it can't tell your changes from work done on the server: `agentbox pull --apply --force`
makes this copy match the server's (yours go to the backup), and pushes check as usual from
then on. `push --force` sends this copy anyway, saving what it replaces first.

Some files the server changes by design, so they never block a push:
- **Databases** (`SQLITE_DBS`) go one way while the laptop is home: every push replaces the
  server's copies with a fresh snapshot. `push --force` saves the server's copies first. While
  the server is home its databases are the real ones: a pull brings them here, and
  `home laptop` refuses while the server's differ from what this computer last sent or pulled.
- **Env files** (`ENV_FILES`) are made from yours at every push. If someone edited the
  server's copy since the last push, the push saves that copy in the backups folder and says
  so. Put settings only the server needs in `ENV_APPEND`.
- **`NO_PULL`** paths are the server's own state (uploads, caches): never compared, and a push
  sends yours.
- **Files the server makes by itself** (caches, logs) would block every push: add them to
  `EXCLUDE` or `NO_PULL`.
- **git**: only branches, tags, the stash and what is checked out are compared, not the
  files git rewrites on its own. With no record of them (the files came by a pull), what this
  computer has stands in, so any branch the server has that this computer hasn't counts.

What never comes back while the laptop is home: `.git` (commits made on the server stay there;
to keep them, push them from there to your git host and pull them here) and databases. While
the server is home, a pull brings those too. Never: env files, venvs, `node_modules`, and
anything in `EXCLUDE` or `NO_PULL`.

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
  own firewall rules would otherwise bypass ufw. Dev servers (`agentbox services`) should
  listen on 127.0.0.1 too. The ways in are SSH (`agentbox tunnel`, `agentbox viz`, VS Code's
  port forwarding) and, if you set it up, VS Code's tunnel, which needs your GitHub sign-in.
- The dashboard's Agents view can start, message and end Claude sessions on the server. It
  answers only on the server's loopback address and only to programs run by your user (or
  root), and every action needs its token (`~/.agentbox/dashboard-token`). Treat that file
  like a password.
- The SSH key is used for this server only. Host keys are accepted on first use.
- `agentbox stop` asks before stopping a session. Nothing on the server is deleted except what
  a push replaces, and a push refuses to replace anything that changed there since the last
  push or pull unless you add `--force`, which saves it first in `~/.agentbox/backups/` there
  (readable only by the server user). agentbox never cleans those backups up: delete old ones
  when you no longer need them.
- Claude on the server is told to check which copy it is in (`agentbox home`): in a working
  copy (home: laptop) not to commit or push, and in any copy not to deploy. That is an
  instruction, not a lock: send only the credentials you are happy for it to have.

## Limits

- One server. Several projects can share it; each has its own session, its own records and its
  own services.
- Databases are SQLite only. Others (Postgres, MySQL) can run on the server, but agentbox
  doesn't copy their data.
- A Python venv on the server uses the same minor version as yours if the server has it, and
  otherwise the server's `python3`. Editable installs and local-file packages are left out of
  the rebuild.
- File names with newlines or control characters aren't handled.
- The Agents view reads Claude Code's screen to tell *Ready* from *Working*. A Claude Code
  release that draws its message box differently would need `viz/control.py` updated.
- In a terminal on the server, agentbox treats the project as "here" only if a push put it in
  `~/.agentbox/projects.list` and no `AGENTBOX_HOST` is set there.
- `NO_PULL` paths (uploads, caches) never come back, even while the server is home. After
  `home laptop`, the next push replaces the server's with the laptop's: copy any uploads made
  on the server across yourself first.
- On a Mac, `agentbox viz --here` watches only: the dashboard can't tell which user is asking
  there, so it gives its token to no one.

## Testing

`tests/e2e.sh` runs the whole flow against an SSH server in a Docker container: push, edits on
both sides, conflicts, pull, rollback, sessions, the dashboard (with a dropped connection and a
real Ctrl-C), the dashboard here and on the server, agentbox on the server, and the sudo path.
It needs Docker, and doesn't touch any real server. Then it runs the extra checks in
`tests/parts/` (see the README there); `E2E_PARTS="name ..."` runs only those parts,
`E2E_PARTS=none` none of them:

- `run.sh`: dev servers (start, a killed process coming back, stop, restart, logs, the
  `@reboot` line, a stand-in reboot: tmux closed, then the line's command run with cron's
  bare environment, and a look from a copy whose `SERVICES` differ), and VS Code: the
  `~/.ssh/config` block in a temporary home (and the key note for an entry of your own), and
  the CLI download for `vscode tunnel`.
- `sync.sh`: the push check, `push --force` backups, `agentbox home` (with a commit and
  database rows made on the server, and another computer with no records), and agentbox run on
  the server itself.
- `web.sh`: the Agents view: the token and other-site rules (another local port's page, another
  user on the server, a dashboard that can't tell who asks), `--allow-host`, starting a
  session with a first message, one-line and multi-line messages, Esc and keys, a first message
  left unsent when Claude never gets ready, ending, and the changes view (with the 300 KB cut).
- `whole.sh`: how the pieces fit: the status block, the help listing every command, services,
  `home`, `viz` and `vscode tunnel` on the server itself, a push's project offered in the
  dashboard, `AGENTVIZ_ALLOW_HOSTS` (kept after a stand-in restart), the kept session names, and
  `~/.local/bin` on the server's PATH.

Some steps need the real world and are tested only up to that point: the GitHub sign-in and the
systemd service of `vscode tunnel` (they need a person and systemd), a real reboot, and a real
browser on vscode.dev. The cron and VS Code CLI checks are skipped, with a message, when the
container can't reach the internet.

## License

MIT. See [LICENSE](LICENSE).
