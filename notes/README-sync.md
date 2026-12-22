# README text for run1-sync (phase 4 merges this into README.md)

What changed: push checks the server before it overwrites anything, a project has a "home"
(the laptop or the server), and agentbox works on the server itself. Below: the lines to
change or add, section by section. `agentbox help` prints the "Commands" block of the README,
so the new command shows there only once this is merged.

## In "Commands"

Replace the `push` line, and add the `home` lines after `pull --apply`:

```
agentbox push [--force]    send the project; refuses if the server's copy changed since the last push or pull
agentbox home              where this project lives: the laptop (you push to the server) or the server
agentbox home server       make the server its home: you work there, push refuses, pull brings a copy back
agentbox home laptop       move the home back to this computer
```

## In "How it works", after "Pulls are three-way."

- **Pushes check first.** Before it sends anything, a push compares the server's files with
  the last push or pull. If something changed there (an agent's work, or your own edits in
  VS Code over Remote-SSH), it lists what and stops. `push --force` goes ahead, but saves
  every server file it replaces or deletes in `~/.agentbox/backups/` on the server first.

## Replace the paragraph "`agentbox push` refuses while the server holds results..." in "Pulling, conflicts and undo" with:

**Pushes never overwrite the server's work by surprise.** `agentbox push` refuses when:
- a session started since your last pull (its results may still be coming), or
- the server's files changed since the last push or pull, however that happened: an agent,
  or you editing there directly in VS Code, vscode.dev or a terminal. It lists what changed
  (the first 20 and a count): files changed, new or removed there, and git branches or tags
  made there.

`agentbox pull --apply` brings those changes here; then push. `agentbox push --force`
overwrites them anyway, after saving every server file it replaces or deletes in
`~/.agentbox/backups/<project>/<time>/` on the server, each under its full path, so
`/srv/app/a.txt` is saved as `~/.agentbox/backups/<project>/<time>/srv/app/a.txt`.

Some files the server changes by design, so they never block a push:
- **Databases** (`SQLITE_DBS`) go one way: every push replaces the server's copies with a
  fresh snapshot, as before. `push --force` saves the server's copies first.
- **Env files** (`ENV_FILES`) are made from yours at every push. If someone edited the
  server's copy since the last push, the push saves that copy in the backups folder and says
  so. Put settings only the server needs in `ENV_APPEND`.
- **`NO_PULL`** paths are the server's own state (uploads, caches): never compared, and a push
  sends yours, as before.
- **Files the server makes by itself** (caches, logs) would block every push: add them to
  `EXCLUDE` or `NO_PULL`.
- **git**: only branches, tags, the stash and what is checked out are compared, not the
  files git rewrites on its own. A pull never brings git history back, so to keep commits
  made on the server, push them from there to your git host and pull them here.

A first push (none recorded on this computer) sends everything, as before.

## New section, after "Pulling, conflicts and undo": "Where the project lives"

A project has one **home**: the copy you work in.

- **The laptop** (the default). You edit here, `agentbox push` sends the project to the
  server, agents work there, and `agentbox pull --apply` brings their work back.
- **The server.** You work on the server directly: VS Code with Remote-SSH from your laptop,
  vscode.dev from any other computer, the Claude app from your phone. Then the laptop's copy
  is only a copy.

```
agentbox home              # shows it: "home: laptop" or "home: server (since ...)"
agentbox home server       # the server becomes the home
agentbox home laptop       # back to the laptop
```

`agentbox home server` needs a push first, with nothing changed on either side since the
last push or pull (it lists what did, and says to push or pull first), so both copies match
when the server takes over. It is recorded on this computer and on the server, so a push from
another computer knows too. While the server is home:

- `agentbox push` refuses, because this copy may be out of date. `push --force` still sends
  it, saving what it replaces on the server first.
- `agentbox pull --apply` makes this copy match the server's, for offline work or a backup.
  Wherever the two differ the server's version wins, with no `--force`, and yours goes to
  the backup with a `rollback.sh`, as with any pull.
- `agentbox status` says `home: server (since ...)`.

To work on the laptop for a while (on a plane, say): `agentbox pull --apply`, then
`agentbox home laptop`, edit, and `agentbox push` when you're back online, then
`agentbox home server` again. `home laptop` tells you if the server has changes this
computer hasn't got.

## New section, after "Where the project lives": "agentbox on the server"

`agentbox setup` installs agentbox on the server too (`~/.local/bin/agentbox`). Every push
adds the project to `~/.agentbox/projects.list` there. In a terminal on the server, in a
project from that list (and with no `AGENTBOX_HOST` set there), agentbox works on that
machine itself:

- `agentbox start`, `attach`, `status` and `stop` run the sessions there, exactly as they do
  from the laptop;
- `agentbox watch` and `agentbox viz` show the agents there;
- `setup`, `push`, `pull`, `home`, `login`, `init`, `ssh` and `tunnel` say in one line that
  they're run from the laptop.

So from VS Code's terminal on the server, `agentbox start` starts Claude with Remote Control
for the project you have open.

## In "Safety"

Replace "Nothing on the server is deleted except what a push replaces." with:

- Nothing on the server is deleted except what a push replaces, and a push refuses to replace
  anything that changed there since the last push or pull unless you add `--force`, which
  saves it first in `~/.agentbox/backups/` there (readable only by the server user). Those
  backups are never cleaned up by agentbox: delete old ones when you no longer need them.

## In "Testing"

Add: `tests/parts/sync.sh` covers the push check, `push --force` backups, `agentbox home`, and
agentbox run on the server itself.
