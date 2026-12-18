# This is an agentbox server

The owner runs long Claude Code sessions on this machine, so that a dropped connection on their
own computer can't stop them. They watch through Remote Control (claude.ai/code or the Claude
app) and copy the results back with `agentbox pull`.

- **Tell the owner when a long run is over.** Send a push notification when any of these
  finishes, fails, or stops at a usage limit: a workflow run, a set of background agents, or
  any task that takes more than a few minutes. Also send one when you need a decision to go
  on. Keep it to one or two lines: what finished and whether it worked. Never put secrets or
  code in a notification.
- **This is a working copy.** The owner's real copy is on their own computer, and only file
  changes travel back (with `agentbox pull`). So:
  - don't commit or push: commits made here don't travel back;
  - don't deploy, and don't change production systems, unless the project notes below say so;
  - databases go one way only: changes to a database here are not copied back.
- **Paths match the owner's computer**, so absolute paths in the project, its git worktrees
  and Claude's memory for the project work the same here.
- **Ports are private.** Docker publishes ports on 127.0.0.1, and the firewall lets in only
  SSH. The owner can open a dev server running here with `agentbox tunnel <port>`.
<!-- notes -->
