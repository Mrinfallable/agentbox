# README text for the Agents view (run1-web)

Phase 4 merges this into README.md. Suggested places are given for each part.

## In the intro, after the first paragraph

From the same page you can start an agent in any of your projects, read its screen, send it
a message, interrupt it, end it, and look at what it changed, so a browser is all you need
to steer it.

## A new section after "Watching agents (the dashboard)"

## Steering agents from the page (the Agents view)

The dashboard has two views: **Workflows** (what it always showed: runs, phases, agents) and
**Agents**, which lists the Claude Code sessions running in tmux on that machine and lets
you work with them.

- **Sessions.** Each one shows its folder and what Claude is doing: *Working* (its screen
  says "esc to interrupt"), *Ready* (its message box is waiting for you), *Needs a look* (a
  question or a menu is on its screen), *Starting*, or *No Claude* (Claude has exited and
  left a shell). Open one to see its screen, refreshed every 2 seconds. The dashboard's own
  session (`agentviz`) and service sessions (`svc-*`) are not listed.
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
  server), the folders of running sessions, and where Claude ran lately (from the newest
  transcripts). Only folders that exist are offered, and the page can only start sessions
  and show changes in those.

On a phone the page shows the list or one session at a time, with a link back.

### Opening the page from anywhere

- **VS Code with Remote-SSH**, or **`agentbox viz`** on your computer: the page is at
  `http://localhost:17788` as before.
- **vscode.dev** (a VS Code tunnel), from any browser: forward the dashboard's port (7788)
  in the Ports panel and open the address VS Code gives you, which looks like
  `https://<id>-7788.<region>.devtunnels.ms`. The dashboard refuses names other than
  localhost unless told otherwise, so run it with
  `agentviz --allow-host '*.devtunnels.ms'` (or set `AGENTVIZ_ALLOW_HOSTS='*.devtunnels.ms'`
  in its environment). Keep the forwarded port private (VS Code's default), so only your
  GitHub account can open it.

### How the controls are kept to you

The page can start programs on the machine, so:

- The dashboard listens on the loopback address only, and answers only to `localhost`,
  `127.0.0.1` and the like in the Host header (plus `--allow-host` names), which stops DNS
  rebinding.
- Every action (a POST) needs the dashboard's token, a random value kept in
  `~/.agentbox/dashboard-token` (made on first start, readable only by you). The page reads
  it from the dashboard itself; a page from any other site can't, because the browser won't
  let it read the answer.
- Actions must be sent as JSON (an HTML form on another site can't send that), and when the
  browser says which page sent one (the Origin header), it must be the dashboard's own.
- Commands run without a shell, and the page can only name sessions tmux lists, folders from
  the list above, and files that `git status` lists.

`--allow-host` takes only names whose last two parts are spelled out (`*.devtunnels.ms`, not
`*` or `*.ms`), and the token rule still applies to them.

## Configuration: the dashboard's own options (a small table, or a sentence)

| `agentviz` option | What it does |
|---|---|
| `--allow-host PATTERN` | also answer to this name (a shell wildcard such as `*.devtunnels.ms`); repeatable. `AGENTVIZ_ALLOW_HOSTS` (space-separated) adds more. None by default |
| `--ready-timeout SECONDS` | how long a new session's first message waits for Claude's message box (default 120; `AGENTVIZ_READY_TIMEOUT`) |

## In "Safety", a new bullet

- The dashboard's Agents view can start, message and end Claude sessions on the server. It
  answers only on the server's loopback address, through your SSH tunnel (or VS Code's
  forwarded port), and every action needs its token (`~/.agentbox/dashboard-token`). Treat
  that file like a password.

## In "Testing", add

`tests/parts/web.sh` checks the Agents view against the container: the token and
other-site rules, `--allow-host`, starting a session with a first message, one-line and
multi-line messages, Esc and keys, a first message left unsent when Claude never gets ready,
ending, and the changes view (with the 300 KB cut).
