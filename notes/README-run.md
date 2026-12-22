# README text for agentbox services and agentbox vscode

To merge into README.md (phase 4). Each part says where it goes.

## 1. In "## Commands", after the `agentbox tunnel` line

```
agentbox services          this project's dev servers on the server: running or not, port, last log line
agentbox services start|stop|restart [NAME...]   all of them, or the ones named; they survive crashes and reboots
agentbox services logs NAME [-f]   one's output; -f keeps following it
agentbox vscode [NAME]     VS Code on this computer, on the server (Remote-SSH): adds Host NAME (default agentbox) to ~/.ssh/config
agentbox vscode tunnel [NAME]   VS Code in a browser on any computer (vscode.dev), through a tunnel the server keeps open
```

## 2. In "First run", step 5: setup also installs cron

> 5. `agentbox setup`. It installs Node.js, Chrome, Docker, a firewall, swap, cron, Claude Code,
>    and agentbox itself with its dashboard, ...

## 3. In the `.agentbox.conf` table, after `SERVER_NOTES`

| Setting | What it does |
|---|---|
| `SERVICES=()` | dev servers kept running on the server, each `"name\|folder\|command"`: see [Dev servers](#dev-servers-on-the-server) |

## 4. A new section, after "Watching agents (the dashboard)"

## Dev servers on the server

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
  failing at once. `stop` ends the loop, and what's stopped stays stopped.
- **After a reboot,** what was running starts again. `services start` adds one line to your
  crontab on the server (`@reboot ...`, marked `# agentbox: start services after a reboot`)
  that does it for every project with services. It is added once, however often you start
  them, and taken out when no project has services any more. `agentbox setup` installs and turns
  on cron; on a server set up before, the first `services start` installs it.
- **Their output** goes to `~/.agentbox/logs/<project>/<name>.log` on the server, together
  with a line from agentbox each time one starts or exits. A log is trimmed back to its last
  5 MB when it passes 20 MB.
- **The port** in the list is the one the service is listening on (read from the server's
  process table), or, while it isn't listening, the one its command names.
- `agentbox status` shows them too, one line each.
- **Opening them:** with VS Code connected to the server (`agentbox vscode`), its Ports panel
  forwards them to your computer by itself. Without VS Code, `agentbox tunnel 8000 5173` opens
  them at `localhost:18000` and `localhost:15173`.
- Each command sends the current `SERVICES` to the server first, so after editing it,
  `agentbox services restart NAME` runs the new command. A service you take out of `SERVICES`
  keeps running until you stop it, and the list says so.

## 5. A new section, after "Dev servers on the server"

## VS Code

Work on the server's copy of your project in VS Code, from this computer or from any other.

**On this computer (Remote-SSH):**

```
agentbox vscode
```

This makes sure `~/.ssh/config` has an entry VS Code can connect with. If `AGENTBOX_HOST` is
already a `Host` there (or one that ssh resolves through an `Include` or a pattern), it is used
as it is and nothing is written. Otherwise agentbox adds a block named `agentbox` (or the name
you give: `agentbox vscode myserver`) with the server's address, user, port and key, between
`# >>> agentbox NAME` and `# <<< agentbox NAME` lines. It goes before your first `Host`, so a
`Host *` further down can't override it. The file is backed up first
(`config.agentbox-backup-<time>`), running it again replaces the block instead of adding
another, and a `Host NAME` of your own is never touched. It then prints the three steps: install
the **Remote - SSH** extension, run **Remote-SSH: Connect to Host...** and pick the name, and
open your project's folder. VS Code's terminal then runs on the server, and its Ports panel
opens your dev servers.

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
the tunnel is already installed just prints the address. To remove it:
`agentbox ssh '~/.local/bin/code tunnel service uninstall'`.

## 6. In "Safety", a bullet

- Dev servers (`agentbox services`) should listen on 127.0.0.1. The firewall lets in only SSH,
  and Docker publishes on 127.0.0.1, so the ways in are SSH (`agentbox tunnel`, VS Code's
  port forwarding) and, if you set it up, VS Code's tunnel, which needs your GitHub sign-in.

## 7. In "Testing", after the first sentence's list

... and, in `tests/parts/run.sh`, dev servers (start, a killed process coming back, stop,
restart, logs, the @reboot line, and a stand-in reboot: tmux closed, then the line's command
run with cron's bare environment), and VS Code: the `~/.ssh/config` block in a temporary home,
and the CLI download for `vscode tunnel` (which needs internet; the GitHub sign-in and the
systemd service can't run in a container, and aren't tested).
