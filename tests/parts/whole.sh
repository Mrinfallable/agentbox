# How the pieces fit together: the help listing every command, the session names kept for the
# dashboard and the services, a push's project offered in the dashboard, AGENTVIZ_ALLOW_HOSTS
# reaching the server's dashboard, agentbox services and home on the server itself, the status
# block, and ~/.local/bin on the server's PATH for commands over ssh.
# Ports: $VPORT+10 on this computer (a dashboard tunnel), and 27884 inside the container (a
# dev server).

WH_PORT=$((VPORT + 10))
WH_SVC=27884
WH_VIZ=""
WH_GET="$W/whole-get.py"
at_exit '[ -n "$WH_VIZ" ] && kill -TERM -- -"$WH_VIZ"'
cp "$P/.agentbox.conf" "$W/whole-conf"
at_exit "cp '$W/whole-conf' '$P/.agentbox.conf'"
on "cp /root/.agentbox/projects.list /root/.agentbox/projects.list.whole-kept 2>/dev/null || true"
at_exit "on '[ ! -f /root/.agentbox/projects.list.whole-kept ] || mv -f /root/.agentbox/projects.list.whole-kept /root/.agentbox/projects.list'"
at_exit "on 'for s in \$(tmux ls -F \"#S\" 2>/dev/null); do tmux kill-session -t \"=\$s\"; done'"

wh_srv() {  # agentbox on the server itself, in a login shell in the project there
  docker exec "$NAME" bash -lc "export PATH=\"\$HOME/.local/bin:\$PATH\"; cd $(printf %q "$P") && $1"
}
wh_fails() { local out="$1" msg="$2"; shift 2; ! "$@" > "$out" 2>&1 && grep -qF -- "$msg" "$out"; }
# GET a path from the server's dashboard (port 7788, inside the container), asked for by the
# name $1 in the Host header. Prints the status, then the body.
cat > "$WH_GET" <<'PY'
import http.client, sys
c = http.client.HTTPConnection('127.0.0.1', 7788, timeout=10)
c.putrequest('GET', sys.argv[2], skip_host=True)
c.putheader('Host', sys.argv[1])
c.endheaders()
r = c.getresponse()
print(r.status)
print(r.read().decode('utf-8', 'replace'))
PY
docker cp "$WH_GET" "$NAME:/tmp/whole-get.py"
wh_code() { on "python3 -B /tmp/whole-get.py $(printf %q "$1") $(printf %q "$2")" 2>/dev/null | head -1; }
wh_until() { local i; for i in $(seq 1 40); do "$@" && return 0; sleep 0.5; done; return 1; }
wh_pane() { on "tmux list-panes -t =agentviz -F '#{pane_pid}' 2>/dev/null || true"; }
DT='abc123-7788.usw2.devtunnels.ms'

echo "   -- the help lists every command, and only those"
"$AB" help > "$W/whole-help.out"
sed -n '/^case "${1:-help}" in$/,/^esac$/p' "$AB" | sed -n 's/^  \([a-z][a-z]*\)[|)].*/\1/p' > "$W/whole-cmds"
check "the dispatch has the commands (sanity)"   [ "$(wc -l < "$W/whole-cmds")" -ge 15 ]
wh_missing=""
while read -r c; do grep -q "^agentbox $c\b" "$W/whole-help.out" || wh_missing+=" $c"; done < "$W/whole-cmds"
check "every command is in the help${wh_missing:+ (missing:$wh_missing)}" [ -z "$wh_missing" ]
wh_extra=""
for c in $(sed -n 's/^agentbox \([a-z][a-z]*\).*/\1/p' "$W/whole-help.out" | sort -u); do
  grep -qx "$c" "$W/whole-cmds" || wh_extra+=" $c"
done
check "every command in the help exists${wh_extra:+ (not found:$wh_extra)}" [ -z "$wh_extra" ]

echo "   -- session names kept for the dashboard and the services"
check "start agentviz: refused, the dashboard's"  wh_fails "$W/whole-start1.out" "kept for the dashboard" ab start agentviz
check "start svc-x: refused, the services'"     wh_fails "$W/whole-start2.out" "kept for agentbox services" ab start svc-x
check "…and neither started"                    on "! tmux has-session -t =agentviz 2>/dev/null && ! tmux has-session -t =svc-x 2>/dev/null"
mkdir -p "$W/agentviz" && : > "$W/agentviz/.agentbox.conf"
on "mkdir -p '$W/agentviz'"
"$AB" -C "$W/agentviz" start > "$W/whole-start3.out" 2>&1
check "a project folder called agentviz: its session is claude-agentviz" \
  bash -c "grep -q \"Started 'claude-agentviz'\" '$W/whole-start3.out' && docker exec '$NAME' tmux has-session -t =claude-agentviz"
on "tmux kill-session -t =claude-agentviz; rm -rf '$W/agentviz' /root/.agentbox/unpulled-$(printf '%s' "$W/agentviz" | sed 's/[^A-Za-z0-9]/-/g')"

echo "   -- a push adds the project to projects.list, and the dashboard offers it"
cat "$W/whole-conf" > "$P/.agentbox.conf"
echo "SERVICES=(\"web||python3 -m http.server $WH_SVC --bind 127.0.0.1\")" >> "$P/.agentbox.conf"
ab pull --apply > /dev/null                            # what the parts before left to pull
on "rm -f /root/.agentbox/projects.list"
ab push > "$W/whole-push.out"
check "push wrote projects.list: the project's path, one line" on "[ \"\$(cat /root/.agentbox/projects.list)\" = '$P' ]"
ab viz update > "$W/whole-vizup0.out" 2>&1
check "the dashboard offers it as a project" \
  bash -c "docker exec '$NAME' python3 -B /tmp/whole-get.py 127.0.0.1:7788 /api/control/folders | tail -n +2 \
    | python3 -c \"import json, sys; d = json.load(sys.stdin); sys.exit(not any(f['path'] == '$P' and 'project' in f['sources'] for f in d['folders']))\""

echo "   -- AGENTVIZ_ALLOW_HOSTS: the server's dashboard answers to vscode.dev's forwarded ports"
check "without it, a devtunnels name gets 403"  [ "$(wh_code "$DT" /api/sessions)" = 403 ]
AGENTVIZ_ALLOW_HOSTS='*.devtunnels.ms' ab viz update > "$W/whole-vizup1.out" 2>&1
check "with it, viz update restarts the dashboard, which answers to that name" [ "$(wh_code "$DT" /api/sessions)" = 200 ]
check "…and still only to that"                  [ "$(wh_code evil.example /api/sessions)" = 403 ]

echo "   -- after the server restarts, the dashboard comes back as it was"
wh_dt_ok() { [ "$(wh_code "$DT" /api/sessions)" = 200 ]; }
wh_none() { on "! tmux has-session -t =agentviz 2>/dev/null"; }
wh_closed() { on "! (exec 3<>/dev/tcp/127.0.0.1/$1) 2>/dev/null"; }
# A restart, as near as a container gets: tmux and all in it ends, then the @reboot line's
# command runs with cron's bare environment. cron itself starting it can't happen here.
on "tmux kill-server" || true
check "a restart: the dashboard is down"         wh_closed 7788
on "cd / && env -i HOME=/root LOGNAME=root PATH=/usr/bin:/bin SHELL=/bin/sh bash /root/.agentbox/services.sh boot"
check "the @reboot command starts it again, still answering to vscode.dev's names" wh_until wh_dt_ok
check "…and the boot log says so"                on "grep -q 'dashboard: started' /root/.agentbox/logs/boot.log"
if on "command -v crontab" >/dev/null 2>&1; then
  check "…and the crontab has that @reboot line" on "crontab -l | grep -qF '# agentbox: start services after a reboot'"
else
  echo "   (no cron in the container: the @reboot line itself isn't checked)"
fi
on "tmux kill-server" || true
wh_srv 'agentbox viz --no-browser' > "$W/whole-srv-viz.out" 2>&1
check "agentbox viz on the server itself: the server's dashboard, as the laptop set it" wh_until wh_dt_ok
check "…on its port, 7788"                       grep -q 'agentviz: http://localhost:7788/' "$W/whole-srv-viz.out"
check "…not a copy of its own on 17788"          wh_closed 17788
check "…and it keeps running after that terminal is gone" on "tmux has-session -t =agentviz"
wh_srv 'agentbox viz --no-browser' > "$W/whole-srv-viz2.out" 2>&1
check "run again: the one running is used as it is" bash -c "grep -q 'agentviz is running' '$W/whole-srv-viz2.out'"
check "viz update there: run from the laptop"   wh_fails "$W/whole-srv-vizup.out" "is run from your laptop" wh_srv 'agentbox viz update'
wh_srv 'agentbox viz stop' > "$W/whole-srv-vizstop.out" 2>&1
check "viz stop there stops it"                  grep -q 'agentviz stopped' "$W/whole-srv-vizstop.out"
check "…its port is free"                        wh_closed 7788
on "cd / && env -i HOME=/root LOGNAME=root PATH=/usr/bin:/bin SHELL=/bin/sh bash /root/.agentbox/services.sh boot"
sleep 1
check "…and stopped on purpose, a restart doesn't bring it back" wh_none
AGENTVIZ_ALLOW_HOSTS='*.devtunnels.ms' ab viz update > "$W/whole-vizup1b.out" 2>&1     # as this part had it
check "viz update from the laptop starts it again" wh_until wh_dt_ok
mkdir -p "$W/whviz" && echo "AGENTVIZ_LOCAL_PORT=$WH_PORT" > "$W/whviz/.agentbox.conf"
WH_P1="$(wh_pane)"
setsid env AGENTVIZ_ALLOW_HOSTS= "$AB" -C "$W/whviz" viz --no-browser > "$W/whole-viz.out" 2>&1 &
WH_VIZ=$!
wh_here() { python3 -c "import sys, urllib.request; sys.exit(b'sessions' not in urllib.request.urlopen('http://127.0.0.1:$WH_PORT/api/sessions', timeout=2).read())" 2>/dev/null; }
check "viz with the setting taken out: the page answers here" wh_until wh_here
check "…from a dashboard started again without it" \
  bash -c "[ -n '$WH_P1' ] && [ \"\$(docker exec '$NAME' tmux list-panes -t =agentviz -F '#{pane_pid}')\" != '$WH_P1' ]"
check "…so a devtunnels name gets 403 again"     [ "$(wh_code "$DT" /api/sessions)" = 403 ]
kill -TERM -- -"$WH_VIZ" 2>/dev/null || true; wait "$WH_VIZ" 2>/dev/null || true; WH_VIZ=""
check "a pattern that's too broad: the dashboard doesn't start, and says why" \
  bash -c "AGENTVIZ_ALLOW_HOSTS='*' '$AB' -C '$P' viz update > '$W/whole-vizup2.out' 2>&1; [ \$? != 0 ] && grep -q 'too broad' '$W/whole-vizup2.out'"
ab viz update > "$W/whole-vizup3.out" 2>&1

echo "   -- agentbox on the server itself: services, home, vscode"
wh_srv 'agentbox services start' > "$W/whole-srv-svc1.out" 2>&1
check "services start there"                      grep -q '  web: started' "$W/whole-srv-svc1.out"
check "…the dev server answers"                   wh_until on "python3 -c 'import urllib.request; urllib.request.urlopen(\"http://127.0.0.1:$WH_SVC/\", timeout=2)'"
wh_srv 'agentbox services' > "$W/whole-srv-svc2.out" 2>&1
check "…services there lists it, with its port" grep -Eq "^  web +running since [0-9:]+ +$WH_SVC " "$W/whole-srv-svc2.out"
ab services > "$W/whole-svc3.out"
check "…and the laptop sees the same service"    grep -Eq "^  web +running since [0-9:]+ +$WH_SVC " "$W/whole-svc3.out"
wh_srv 'agentbox home' > "$W/whole-srv-home1.out" 2>&1
check "home there: laptop, a working copy"      bash -c "grep -q '^home: laptop' '$W/whole-srv-home1.out' && grep -q 'working copy' '$W/whole-srv-home1.out'"
check "…moving it there: run from the laptop"  \
  bash -c "$(declare -f wh_srv); NAME='$NAME' P='$P'; ! wh_srv 'agentbox home server' > '$W/whole-srv-home2.out' 2>&1 && grep -q \"'agentbox home' is run from your laptop\" '$W/whole-srv-home2.out'"
ab home server > "$W/whole-home3.out"
wh_srv 'agentbox home' > "$W/whole-srv-home4.out" 2>&1
check "after 'home server' on the laptop, home there says server" grep -q '^home: server (since ' "$W/whole-srv-home4.out"
ab home laptop > "$W/whole-home5.out"
check "…and laptop again after 'home laptop'"    bash -c "$(declare -f wh_srv); NAME='$NAME' P='$P'; wh_srv 'agentbox home' | grep -q '^home: laptop'"

echo "   -- vscode tunnel on the server itself (VS Code's CLI faked, unless the run part left the real one)"
WH_FAKE_CODE=no
if ! on "[ -e /root/.local/bin/code ]"; then
  WH_FAKE_CODE=yes
  at_exit "on 'rm -f /root/.local/bin/code'"
  docker exec -i "$NAME" bash -c 'cat > /root/.local/bin/code && chmod 755 /root/.local/bin/code' <<'FAKE'
#!/bin/sh
case "$*" in
  --version) echo "code 1.0.0 (a stand-in for the agentbox tests)" ;;
  "tunnel --help") echo "usage: code tunnel" ;;
  "tunnel status") echo '{"tunnel":null,"service_installed":false}' ;;
  "tunnel user show") echo "not logged in"; exit 1 ;;
  *) echo "the stand-in doesn't do: $*" >&2; exit 2 ;;
esac
FAKE
fi
WH_HN="$(on 'hostname -s' | tr -d '\r')"
wh_srv 'AGENTBOX_TUNNEL_DRYRUN=1 agentbox vscode tunnel' > "$W/whole-srv-tunnel.out" 2>&1
check "vscode tunnel there: this project's address, named after the server" \
  grep -qx "VS Code in a browser, from any computer: https://vscode.dev/tunnel/$WH_HN$P" "$W/whole-srv-tunnel.out"
check "…with the sign-in and the service run there" grep -q 'code tunnel user login --provider github' "$W/whole-srv-tunnel.out"
[ "$WH_FAKE_CODE" = no ] || on "rm -f /root/.local/bin/code"

echo "   -- agentbox status: one block"
ab start > /dev/null
ab status > "$W/whole-status.out"
[ "${E2E_SHOW:-}" = 1 ] && sed 's/^/      | /' "$W/whole-status.out"
wh_line() { grep -nE -m1 -- "$1" "$W/whole-status.out" | cut -d: -f1; }
wh_in_order() {
  local prev=0 n p
  for p in "$@"; do n="$(wh_line "$p")"; [ -n "$n" ] && [ "$n" -gt "$prev" ] || return 1; prev="$n"; done
}
check "server, home, results waiting, service, dashboard, then the session, in that order" \
  wh_in_order '^Server time ' '^home: laptop$' '^This project has results waiting' "^Service web: running since [0-9:]+, port $WH_SVC\$" \
    '^dashboard: running' '^== session proj$'
check "…the dashboard's and the services' sessions aren't listed" \
  bash -c "! grep -qE '^== session (agentviz|svc-)' '$W/whole-status.out'"
echo y | ab stop > /dev/null
ab services stop > /dev/null
ab viz stop > /dev/null
ab status > "$W/whole-status2.out"
check "nothing running: the dashboard says so, and no sessions" \
  bash -c "grep -q '^dashboard: not running' '$W/whole-status2.out' && grep -q '^No sessions running' '$W/whole-status2.out' && grep -q '^Service web: stopped since' '$W/whole-status2.out'"
ab pull --apply > /dev/null                            # the session left results to pull

echo "   -- ~/.local/bin on the server's PATH (the part of lib/server-setup.sh that does it)"
WH_SSH=(ssh -i "$W/key" -p "$PORT" -o UserKnownHostsFile="$W/known_hosts" -o LogLevel=ERROR -o BatchMode=yes agent@127.0.0.1)
check "before: a command over ssh doesn't find agentbox" bash -c "! $(printf '%q ' "${WH_SSH[@]}") 'agentbox version' >/dev/null 2>&1"
sed -n '/^# >>> path/,/^# <<< path/p' "$(dirname "$AB")/lib/server-setup.sh" > "$W/whole-path.sh"
check "the block is in server-setup.sh"           grep -q 'path_line=' "$W/whole-path.sh"
for _ in 1 2; do docker exec -i -u agent -e HOME=/home/agent "$NAME" bash -s < "$W/whole-path.sh" > /dev/null; done
check "after (run twice): one line, at the top of ~/.bashrc" \
  as_agent "head -1 /home/agent/.bashrc | grep -q '# agentbox\$' && [ \$(grep -c '# agentbox\$' /home/agent/.bashrc) = 1 ]"
check "…the rest of ~/.bashrc kept"               as_agent "[ \$(wc -l < /home/agent/.bashrc) -gt 1 ] && cmp -s <(tail -n +2 /home/agent/.bashrc) /etc/skel/.bashrc"
check "…'ssh server agentbox version' works"     [ "$("${WH_SSH[@]}" 'agentbox version' 2>/dev/null)" = "$("$AB" version)" ]
check "…and so does 'bash -lc'"                   bash -c "[ \"\$(docker exec -u agent -e HOME=/home/agent '$NAME' bash -lc 'agentbox version')\" = '$("$AB" version)' ]"

check "nothing of this part left running there" on "! tmux ls 2>/dev/null | grep -q ."
