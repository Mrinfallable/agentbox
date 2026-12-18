#!/usr/bin/env bash
# End-to-end test of agentbox against a throwaway SSH server in a Docker container.
# Needs Docker. Touches nothing outside a temporary folder, the container and, for the sudo
# tests, one folder under /srv and one under /root on this computer (made and removed here;
# needs root locally).
#
#   tests/e2e.sh        E2E_PORT=2299 for another local port; E2E_SHOW=1 to print a pull's output
set -euo pipefail
AB="$(cd "$(dirname "$0")/.." && pwd)/agentbox"
PORT="${E2E_PORT:-2222}"
NAME="agentbox-e2e-$$"
W="$(mktemp -d)"
SRV="/srv/agentbox-e2e-$$"
ROOTP="/root/agentbox-e2e-$$"
VIZ=""
cleanup() {
  cd /
  [ -n "$VIZ" ] && kill -TERM -- -"$VIZ" 2>/dev/null
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf -- "$W"
  [ -d "$SRV" ] && rm -rf -- "$SRV"
  [ -d "$ROOTP" ] && rm -rf -- "$ROOTP"
  return 0
}
trap cleanup EXIT
ok()   { echo "  ok   $*"; }
fail() { echo "  FAIL $*" >&2; exit 1; }
check() { local what="$1"; shift; if "$@"; then ok "$what"; else fail "$what"; fi; }
on()   { docker exec "$NAME" bash -c "$1"; }          # run on the server as root
as_agent() { docker exec -u agent "$NAME" bash -c "$1"; }

echo "== where agentbox viz opens the page (dry runs, no server needed)"
U=http://localhost:17788/
opens() { AGENTBOX_OPEN_DRYRUN=1 "$AB" -C / _open "$U" 2>&1; }
check "\$BROWSER wins (VS Code sets it, Remote-SSH too)" \
  bash -c "BROWSER=/opt/helper/browser.sh; export BROWSER; $(declare -f opens); AB='$AB' U='$U'; opens | grep -q 'would run: /opt/helper/browser.sh http://localhost:17788/'"
check "no screen over SSH: prints the ssh -L to run" \
  bash -c "unset BROWSER DISPLAY WAYLAND_DISPLAY; export SSH_CONNECTION='203.0.113.7 50122 198.51.100.4 2200'; $(declare -f opens); AB='$AB' U='$U'; opens | grep -q 'ssh -N -L 17788:127.0.0.1:17788 -p 2200 .*@198.51.100.4'"
check "no screen at all: prints the address" \
  bash -c "unset BROWSER DISPLAY WAYLAND_DISPLAY SSH_CONNECTION; $(declare -f opens); AB='$AB' U='$U'; [ \"\$(uname -s)\" = Darwin ] || opens | grep -q 'open http://localhost:17788/ yourself'"

echo "== server container"
docker build -q -t agentbox-e2e-sshd - >/dev/null <<'EOF'
FROM ubuntu:24.04
RUN apt-get update -q >/dev/null && apt-get install -y -q openssh-server rsync tmux python3 python3-venv sudo >/dev/null \
 && mkdir -p /run/sshd && useradd -m -s /bin/bash agent \
 && echo 'agent ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/agent
CMD ["/usr/sbin/sshd", "-D", "-e"]
EOF
docker run -d --name "$NAME" -p "127.0.0.1:$PORT:22" agentbox-e2e-sshd >/dev/null
ssh-keygen -q -t ed25519 -N '' -f "$W/key"
for home in /root /home/agent; do
  owner=root; [ "$home" = /home/agent ] && owner=agent
  docker exec -i "$NAME" bash -c "mkdir -p $home/.ssh $home/.local/bin && cat > $home/.ssh/authorized_keys \
    && printf '#!/bin/bash\necho \"fake claude \$*\"\nsleep 600\n' > $home/.local/bin/claude && chmod 755 $home/.local/bin/claude \
    && chmod 700 $home/.ssh && chown -R $owner: $home/.ssh $home/.local" < "$W/key.pub"
done
sleep 1

export HOME="$W/home"; mkdir -p "$HOME"
export AGENTBOX_HOST=127.0.0.1 AGENTBOX_PORT="$PORT" AGENTBOX_KEY="$W/key" AGENTBOX_USER=root
export AGENTBOX_SSH_OPTS="-o UserKnownHostsFile=$W/known_hosts -o LogLevel=ERROR"
P="$W/proj"; S="$W/sandbox"
ab() { "$AB" -C "$P" "$@"; }

echo "== a project"
mkdir -p "$P/src" "$P/data" "$P/media" "$P/logs" "$S"
cd "$P"
git init -q . && git config user.email t@t && git config user.name t
for f in a b c d; do echo "$f original" > "$f.txt"; done
echo "print('app')" > src/app.py
printf 'KEEP=1\nEMAIL_HOST_PASSWORD=hunter2\nexport EMAIL_HOST_USER=me\n' > .env
python3 -c "import sqlite3; c=sqlite3.connect('data/app.sqlite3'); c.execute('create table t(x)'); c.executemany('insert into t values (?)', [(i,) for i in range(5)]); c.commit()"
echo upload > media/upload.bin
echo log > logs/x.log
python3 -m venv .venv
git add -A >/dev/null && git commit -qm init
echo "sandbox file" > "$S/s.txt"
KEY="$(printf '%s' "$P" | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$HOME/.claude/projects/$KEY/memory" && echo "a memory" > "$HOME/.claude/projects/$KEY/memory/note.md"

echo "== init"
ab init > "$W/init.out"
check "init finds the database"           grep -q '"data/app.sqlite3"' .agentbox.conf
check "init finds the env file and venv"  grep -q 'ENV_FILES=(".env")' .agentbox.conf
check "init flags the mail login"         grep -q '"EMAIL_HOST_PASSWORD" "EMAIL_HOST_USER"' .agentbox.conf
check "init keeps its file out of git"    grep -qx '/.agentbox.conf' .git/info/exclude
cat > .agentbox.conf <<EOF
EXTRA_DIRS=("$S")
EXCLUDE=("/logs/")
NO_PULL=("/media/")
SQLITE_DBS=("data/app.sqlite3")
ENV_FILES=(".env")
ENV_STRIP_KEYS=("EMAIL_HOST_PASSWORD" "EMAIL_HOST_USER")
ENV_APPEND="EMAIL_BACKEND=console"
PYTHON_VENVS=(".venv")
SERVER_NOTES="Run the tests with make test."
EOF

echo "== setup --claude-only (twice)"
ab setup --claude-only >/dev/null && ab setup --claude-only >/dev/null
check "settings merged"            on "grep -q agentPushNotifEnabled /root/.claude/settings.json"
check "one general block"          on "[ \$(grep -c 'agentbox:general:start' /root/.claude/CLAUDE.md) = 1 ]"
check "one project block"          on "[ \$(grep -c 'agentbox:project:' /root/.claude/CLAUDE.md) = 2 ] && grep -q 'make test' /root/.claude/CLAUDE.md"

echo "== push"
ab push > "$W/push1.out"
check "files arrive"               on "[ -f $P/a.txt ] && [ -f $P/src/app.py ] && [ -d $P/.git ]"
check "excluded folder stays home" on "[ ! -e $P/logs ]"
check "env file stripped"          on "grep -q KEEP=1 $P/.env && ! grep -q EMAIL_HOST $P/.env && grep -q EMAIL_BACKEND=console $P/.env"
check "env file is private"        on "[ \$(stat -c %a $P/.env) = 600 ]"
check "database snapshot"          on "python3 -c \"import sqlite3; assert sqlite3.connect('$P/data/app.sqlite3').execute('select count(*) from t').fetchone()[0] == 5\""
check "venv built"                 on "[ -x $P/.venv/bin/python ] && [ -f $P/.venv/.agentbox-hash ]"
check "extra folder"               on "[ -f $S/s.txt ]"
check "memory"                     on "[ -f /root/.claude/projects/$KEY/memory/note.md ]"
check "/tmp and /root modes kept"  on "[ \$(stat -c %a /tmp) = 1777 ] && [ \$(stat -c %a /root) = 700 ]"
ab push > "$W/push2.out"
check "venv not rebuilt when unchanged" grep -q 'up to date' "$W/push2.out"

echo "== sessions"
ab start > "$W/start.out"
check "session runs"               on "tmux has-session -t proj"
check "start twice is harmless"    bash -c "'$AB' -C '$P' start | grep -q 'already running'"
check "status shows it"            bash -c "'$AB' -C '$P' status | grep -q 'fake claude --remote-control'"
check "push refused while results wait" bash -c "! '$AB' -C '$P' push >/dev/null 2>&1"

echo "== edits on both sides"
on "cd $P && echo 'server edit, longer' > a.txt && echo new > new.txt && rm c.txt && echo 'server b' > b.txt \
    && echo 'server media' > media/upload.bin && echo s2 > $S/s2.txt"
echo "my local edit to the app, longer" > src/app.py      # only here: must be kept
echo "local b, also edited" > b.txt                        # both sides: a conflict
rm d.txt                                                   # deleted only here: must stay deleted
touch -d '+5 seconds' src/app.py b.txt

ab pull > "$W/pull-dry.out"
[ "${E2E_SHOW:-}" = 1 ] && sed 's/^/      | /' "$W/pull-dry.out"
check "dry run lists the server's edit"  grep -q 'a.txt' "$W/pull-dry.out"
check "dry run finds the conflict"       bash -c "sed -n '/CONFLICTS/,\$p' '$W/pull-dry.out' | grep -q b.txt"
check "dry run keeps the local edit"     bash -c "sed -n '/kept as they are/,/CONFLICTS/p' '$W/pull-dry.out' | grep -q 'src/app.py'"
check "dry run copies nothing"           grep -q 'a original' a.txt
check "apply refused on a conflict"      bash -c "! '$AB' -C '$P' pull --apply >/dev/null 2>&1"
check "…and still copied nothing"        grep -q 'a original' a.txt

ab pull --apply --force > "$W/pull-apply.out"
check "server edit copied"         grep -q 'server edit' a.txt
check "server's new file"          test -f new.txt
check "server's removal"           test ! -e c.txt
check "conflict: server wins"      grep -q 'server b' b.txt
check "local-only edit kept"       grep -q 'my local edit' src/app.py
check "local deletion kept"        test ! -e d.txt
check "NO_PULL not copied"         grep -qx upload media/upload.bin
check "env file not pulled"        grep -q hunter2 .env
check "extra folder pulled"        test -f "$S/s2.txt"
BK="$(ls -d "$HOME"/.local/state/agentbox/*/backups/pull-* | head -1)"
check "rollback script written"    test -x "$BK/rollback.sh"

bash "$BK/rollback.sh" >/dev/null
check "rollback: edit undone"      grep -q 'a original' a.txt
check "rollback: new file gone"    test ! -e new.txt
check "rollback: removal undone"   test -f c.txt
check "rollback: my b.txt back"    grep -q 'local b' b.txt
check "rollback: extra folder"     test ! -e "$S/s2.txt"
ab pull > "$W/pull-again.out"
check "after rollback the changes are offered again" grep -q 'new.txt' "$W/pull-again.out"

echo "== second round, after the session ends"
echo y | ab stop >/dev/null
ab pull --apply --force >/dev/null
check "marker cleared once the session is gone" on "[ ! -f /root/.agentbox/unpulled-$KEY ]"
on "cd $P && echo 'server again, longer text' > new.txt"
echo "local again, a longer line" > a.txt; touch -d '+10 seconds' a.txt
ab pull --apply > "$W/pull-round2.out"
check "round 2 applies without --force" grep -q 'server again' new.txt
check "round 2 keeps the local edit"    grep -q 'local again' a.txt
ab push >/dev/null
check "push works again"           on "grep -q 'local again' $P/a.txt"

echo "== agentviz: agentbox viz and agentbox watch"
VIZ_SRC="${E2E_AGENTVIZ:-$(dirname "$(dirname "$AB")")/agentviz}"
if [ -f "$VIZ_SRC/server.py" ] && [ -f "$VIZ_SRC/workflows" ] && [ -f "$VIZ_SRC/install.sh" ]; then
  VPORT="${E2E_VIZ_PORT:-27788}"
  printf 'AGENTVIZ_SOURCE="%s"\nAGENTVIZ_LOCAL_PORT=%s\n' "$VIZ_SRC" "$VPORT" >> "$P/.agentbox.conf"
  ab viz update > "$W/viz-update.out"
  check "installed on the server"    on "[ -x /root/.local/bin/agentviz ] && [ -f /root/.local/share/agentviz/workflows ]"
  check "running on the server"      on "python3 -c \"import urllib.request; assert b'sessions' in urllib.request.urlopen('http://127.0.0.1:7788/api/sessions').read()\""
  check "status mentions it"         bash -c "'$AB' -C '$P' status | grep -q 'agentviz: running'"
  viz_up() { python3 -c "import sys, urllib.request; sys.exit(b'sessions' not in urllib.request.urlopen('http://127.0.0.1:$VPORT/api/sessions', timeout=2).read())" 2>/dev/null; }
  wait_viz() { local i; for i in $(seq 1 60); do viz_up && return 0; sleep 0.5; done; return 1; }
  on "tmux kill-session -t agentviz"                     # viz starts it again
  setsid "$AB" -C "$P" viz --no-browser > "$W/viz.out" 2>&1 &
  VIZ=$!
  check "viz restarts it and the page answers here" wait_viz
  on "pkill -f '[s]shd: root' || true"                   # drop the connection, as Wi-Fi would
  sleep 1
  check "the tunnel reconnects after a drop" wait_viz
  port_closed() { ! (exec 3<>"/dev/tcp/127.0.0.1/$VPORT") 2>/dev/null; }
  kill -TERM -- -"$VIZ" 2>/dev/null || true; wait "$VIZ" 2>/dev/null || true; VIZ=""; sleep 1
  check "stopping it closes the tunnel" port_closed
  if command -v script >/dev/null; then                  # a real Ctrl-C, through a terminal
    { sleep 8; printf '\003'; sleep 3; } | script -qfec "'$AB' -C '$P' viz --no-browser" /dev/null > "$W/viz-tty.out" 2>&1 || true
    check "the tunnel came up in a terminal" grep -q "agentviz: http://localhost:$VPORT" "$W/viz-tty.out"
    sleep 1
    check "Ctrl-C closes it"         port_closed
    check "no tunnel left running"   bash -c "! ps -eo args | grep -q '[s]sh -nN .*:$VPORT:'"
  fi
  ab viz stop >/dev/null
  check "viz stop stops it"          on "! python3 -c \"import urllib.request; urllib.request.urlopen('http://127.0.0.1:7788/api/sessions', timeout=2)\" 2>/dev/null"
  ab watch --once > "$W/watch.out" 2>&1 || true
  check "watch runs the dashboard on the server" grep -q "No agent transcripts under ~/.claude/projects yet" "$W/watch.out"
  check "watch --list works"         ab watch --list
else
  echo "  (skipped: set E2E_AGENTVIZ to an agentviz clone to test agentbox viz)"
fi

echo "== a Host entry in ~/.ssh/config decides what agentbox doesn't set"
printf 'Host e2ebox\n  HostName 127.0.0.1\n  Port %s\n  User root\n  IdentityFile %s\n  UserKnownHostsFile %s\n  LogLevel ERROR\n' \
  "$PORT" "$W/key" "$W/known_hosts" > "$W/ssh_config"
check "host alias, user, port and key from the config" \
  env AGENTBOX_HOST=e2ebox AGENTBOX_USER= AGENTBOX_PORT= AGENTBOX_KEY=/nonexistent AGENTBOX_SSH_OPTS="-F $W/ssh_config" \
  "$AB" -C "$P" ssh true

echo "== a non-root user, through sudo"
mkdir -p "$SRV" && echo hi > "$SRV/file.txt"
AGENTBOX_USER=agent "$AB" -C "$SRV" push >/dev/null
check "folder made through sudo, owned by the user" on "[ \$(stat -c %U $SRV/file.txt) = agent ]"
mkdir -p "$ROOTP" && echo hi > "$ROOTP/file.txt"
AGENTBOX_USER=agent "$AB" -C "$ROOTP" push > "$W/rootp.out" 2>&1 || true
check "a project under /root: a clear stop, not a failed copy" grep -q "cannot use $ROOTP" "$W/rootp.out"

echo
echo "All checks passed."
