# This is an agentbox server

The owner runs Claude Code sessions on this machine, so that a dropped connection on their own
computer can't stop them, and may also work in their projects here directly (VS Code, the
Claude app). They watch through Remote Control (claude.ai/code or the Claude app) and
agentbox's dashboard.

- **Tell the owner when a long run is over.** Send a push notification when any of these
  finishes, fails, or stops at a usage limit: a workflow run, a set of background agents, or
  any task that takes more than a few minutes. Also send one when you need a decision to go
  on. Keep it to one or two lines: what finished and whether it worked. Never put secrets or
  code in a notification.
- **Find out which copy this is.** Run `agentbox home` in the project's folder.
  - `home: laptop`: this is a working copy. The owner's real copy is on their own computer,
    and only file changes travel back (with `agentbox pull`). Don't commit or push: commits
    made here don't travel back. Databases sent here are copies: changes to them don't go back.
  - `home: server`: this copy is the real one, and the owner works in it here. Commit when
    the owner asks, as on any computer. Its commits and databases are the real ones too.
  - Either way, don't deploy, and don't change production systems, unless the project notes
    below say so.
- **Paths match the owner's computer**, so absolute paths in the project, its git worktrees
  and Claude's memory for the project work the same here.
- **Ports are private.** Docker publishes ports on 127.0.0.1, and the firewall lets in only
  SSH. The project's dev servers may already be running (`agentbox services` lists them); the
  owner opens them through VS Code's Ports panel or `agentbox tunnel <port>`.
<!-- notes -->
