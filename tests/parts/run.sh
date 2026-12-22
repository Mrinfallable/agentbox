# agentbox services (the project's dev servers, kept running on the server) and agentbox vscode
# (VS Code on the server: Remote-SSH from this computer, and the vscode.dev tunnel).
# Ports: none on this computer. The test dev servers listen on 127.0.0.1:27882 and 27883
# inside the server container.

RUN_P1=27882; RUN_P2=27883
WEB="python3 -m http.server $RUN_P1 --bind 127.0.0.1"
API="python3 -u -m http.server --bind 127.0.0.1 $RUN_P2"
RUN_MARK='# agentbox: start services after a reboot'
RUN_LOGS="/root/.agentbox/logs/$KEY"
cp "$P/.agentbox.conf" "$W/run-conf"
at_exit "cp '$W/run-conf' '$P/.agentbox.conf'"
at_exit "docker exec '$NAME' bash -c 'for s in \$(tmux ls -F \"#S\" 2>/dev/null | grep \"^svc-\"); do tmux kill-session -t \"=\$s\"; done'"

run_conf() { { cat "$W/run-conf"; printf '%s\n' "$@"; } > "$P/.agentbox.conf"; }
run_get() { on "python3 -c 'import sys, urllib.request; urllib.request.urlopen(\"http://127.0.0.1:%s%s\" % (sys.argv[1], sys.argv[2]), timeout=2)' $1 ${2:-/}" >/dev/null 2>&1; }
run_up()   { local i; for i in $(seq 1 60); do run_get "$1" && return 0; sleep 0.25; done; return 1; }
run_down() { local p i; for p in "$@"; do for i in $(seq 1 41); do run_get "$p" || continue 2; sleep 0.25; done; return 1; done; return 0; }
run_stays_down() { sleep "$2"; ! run_get "$1"; }
# The pid of the server's process whose command line starts with $1.
run_pid() { on "for d in /proc/[0-9]*; do c=\$(tr '\\0' ' ' < \$d/cmdline 2>/dev/null); case \"\$c\" in '$1'*) echo \${d#/proc/} ;; esac; done" | head -1; }
run_new_pid() { local p; p="$(run_pid "$1")"; [ -n "$p" ] && [ "$p" != "$2" ]; }
run_sessions() { on "tmux ls -F '#S' 2>/dev/null || true" | grep '^svc-' || true; }
run_has() { grep -qE -- "$2" "$1"; }                  # file, extended regex
run_refused() { ! ab services > "$W/svc-refused.out" 2>&1 && grep -qF -- "$1" "$W/svc-refused.out"; }
run_fails_with() { local f="$1" m="$2"; shift 2; ! "$@" > "$f" 2>&1 && grep -qF -- "$m" "$f"; }
run_crontab() { on "crontab -l 2>/dev/null || true"; }
run_marks() { run_crontab | grep -cF "$RUN_MARK" || true; }

echo "   -- services: SERVICES is checked here, before anything is sent"
run_conf 'SERVICES=("we b||true")'
check "a bad name: refused, with what's allowed"  run_refused "letters, digits, - and _"
run_conf 'SERVICES=("web|python3 -m http.server")'
check "an entry without three parts: refused"    run_refused 'name|folder|command'
run_conf 'SERVICES=("web||true" "web||false")'
check "two services with one name: refused"      run_refused "two services in SERVICES are called 'web'"

run_conf "SERVICES=(\"web||$WEB\" \"api|src|$API\")"
ab services > "$W/svc-list0.out"
check "before they start: both listed, not started" [ "$(grep -c 'not started' "$W/svc-list0.out")" = 2 ]
check "…with the port each command names"        run_has "$W/svc-list0.out" "^  api +not started +$RUN_P2 "

echo "   -- services: start, a crash, stop, restart"
# The first start installs cron on the server (the test image has none), which needs apt.
RUN_NET=no
on "timeout 25 python3 -c 'import urllib.request; urllib.request.urlopen(\"http://archive.ubuntu.com/ubuntu/\", timeout=20)'" >/dev/null 2>&1 && RUN_NET=yes
ab services start > "$W/svc-start1.out" 2>&1
check "start: both started"                      run_has "$W/svc-start1.out" "^  api: started"
check "…web too"                                 run_has "$W/svc-start1.out" "^  web: started"
check "web answers"                              run_up "$RUN_P1"
check "api answers"                              run_up "$RUN_P2"
check "web runs in the project, api in src"      on "[ \"\$(readlink /proc/$(run_pid "$WEB")/cwd)\" = '$P' ] && [ \"\$(readlink /proc/$(run_pid "$API")/cwd)\" = '$P/src' ]"
run_sessions > "$W/svc-sessions.out"
check "a tmux session each: svc-<project id>-<name>" \
  bash -c "grep -qx 'svc-proj-[0-9a-f]\{6\}-web' '$W/svc-sessions.out' && grep -qx 'svc-proj-[0-9a-f]\{6\}-api' '$W/svc-sessions.out'"
ab services > "$W/svc-list1.out"
check "the list: web running, and the port it listens on" run_has "$W/svc-list1.out" "^  web +running since [0-9:]+ +$RUN_P1 "
check "…api too, with its last log line"         run_has "$W/svc-list1.out" "^  api +running since [0-9:]+ +$RUN_P2 .*GET / HTTP"
ab services start web > "$W/svc-again.out"
check "start one that runs: already running"     grep -q '  web: already running' "$W/svc-again.out"

RUN_OLD="$(run_pid "$WEB")"
on "kill -9 $RUN_OLD"
check "web's process killed: it comes back"      run_up "$RUN_P1"
check "…as a new process"                        run_new_pid "$WEB" "$RUN_OLD"
ab services > "$W/svc-list2.out"
check "…the list says it restarted once"        run_has "$W/svc-list2.out" "^  web +running since .*restarted 1 time after crashes"
ab services logs web > "$W/svc-web-log.out"
check "…and its log says what happened"         grep -q 'it exited (code 137); starting it again in 1 s' "$W/svc-web-log.out"

ab services stop web > "$W/svc-stop.out"
check "stop web: stopped"                        grep -q '  web: stopped' "$W/svc-stop.out"
check "…it doesn't answer"                       run_down "$RUN_P1"
check "…and stays stopped"                       run_stays_down "$RUN_P1" 3
run_sessions > "$W/svc-sessions2.out"
check "…its session is gone, api's isn't"       bash -c "! grep -q -- '-web\$' '$W/svc-sessions2.out' && grep -q -- '-api\$' '$W/svc-sessions2.out'"
ab services > "$W/svc-list3.out"
check "…the list says stopped, and since when"  run_has "$W/svc-list3.out" "^  web +stopped since [0-9:]+ "
ab services stop web > "$W/svc-stop2.out"
check "stopping it again: it wasn't running"     grep -q "  web: wasn't running" "$W/svc-stop2.out"

RUN_OLD="$(run_pid "$API")"
ab services restart api > "$W/svc-restart.out"
check "restart api: started again"               grep -q '  api: started' "$W/svc-restart.out"
check "…answers"                                 run_up "$RUN_P2"
check "…as a new process"                        run_new_pid "$API" "$RUN_OLD"

echo "   -- services: logs"
run_get "$RUN_P2"
ab services logs api > "$W/svc-logs.out"
check "logs: the service's own output"           grep -q 'GET / HTTP/1.1" 200' "$W/svc-logs.out"
check "…and agentbox's line about starting it"   grep -qF "] starting in $P/src: $API" "$W/svc-logs.out"
check "logs of a service there isn't: names those there are" \
  run_fails_with "$W/svc-nope.out" "no service called 'nope'. This project's: web api" ab services logs nope
setsid "$AB" -C "$P" services logs api -f > "$W/svc-follow.out" 2>&1 &
RUN_F=$!; at_exit "kill -TERM -- -$RUN_F"
sleep 2; run_get "$RUN_P2" /follow-check || true; sleep 2
kill -TERM -- -"$RUN_F" 2>/dev/null || true; wait "$RUN_F" 2>/dev/null || true
run_get "$RUN_P2" || true          # the server's tail writes, finds no reader, and ends
check "logs -f: follows what comes next"         bash -c "grep -q 'Following api' '$W/svc-follow.out' && grep -q 'GET /follow-check' '$W/svc-follow.out'"

echo "   -- services: agentbox status"
ab status > "$W/svc-status.out"
check "status: a line per service"               run_has "$W/svc-status.out" "^Service api: running since [0-9:]+, port $RUN_P2\$"
check "…the stopped one too"                     run_has "$W/svc-status.out" "^Service web: stopped since "
check "…and their sessions aren't listed as agents' sessions" \
  bash -c "! grep -q '== session svc-' '$W/svc-status.out' && grep -q 'No sessions running' '$W/svc-status.out'"

echo "   -- services: after a reboot"
RUN_CRON=no
if on "command -v crontab" >/dev/null 2>&1; then
  RUN_CRON=yes; ok "cron was installed by the first start"
elif [ "$RUN_NET" = no ]; then
  echo "   skipped: the test image has no cron, and the container can't reach the Ubuntu archive to install it"
  check "…start said services won't come back after a restart" grep -q "cron isn't installed on the server" "$W/svc-start1.out"
else
  fail "the first start didn't install cron, though the container is online"
fi
# A reboot, as near as a container gets: tmux and all in it ends, then the @reboot line's command
# runs with cron's bare environment. A real reboot, and cron itself starting it, can't happen here.
on "tmux kill-server" || true
check "every service is down"                    run_down "$RUN_P1" "$RUN_P2"
if [ "$RUN_CRON" = yes ]; then
  RUN_LINE="$(run_crontab | grep -F "$RUN_MARK")"
  check "the crontab has the @reboot line"        bash -c "case \"\$1\" in '@reboot '*) true ;; *) false ;; esac" _ "$RUN_LINE"
  on "cd / && env -i HOME=/root LOGNAME=root PATH=/usr/bin:/bin SHELL=/bin/sh sh -c $(printf '%q' "${RUN_LINE#@reboot }")"
else
  on "cd / && env -i HOME=/root LOGNAME=root PATH=/usr/bin:/bin SHELL=/bin/sh bash /root/.agentbox/services.sh boot"
fi
check "what was running comes back (api)"        run_up "$RUN_P2"
check "what was stopped on purpose doesn't (web)" run_stays_down "$RUN_P1" 1
check "the boot log says what it did"            on "grep -q 'api: started' /root/.agentbox/logs/boot.log"
ab services start > "$W/svc-start2.out"
check "start, all: web starts, api already runs" bash -c "grep -q '  web: started' '$W/svc-start2.out' && grep -q '  api: already running' '$W/svc-start2.out'"
check "…web answers"                             run_up "$RUN_P1"
if [ "$RUN_CRON" = yes ]; then
  check "after two starts: the @reboot line once" [ "$(run_marks)" = 1 ]
  # Someone else's line, and a second copy of ours (as a hand edit might leave): one of ours stays.
  on "(crontab -l; crontab -l | grep -F 'agentbox: start services'; echo '0 3 * * * true # the user s own line') | crontab -"
  ab services start api >/dev/null
  check "…a copied line is taken out again"      [ "$(run_marks)" = 1 ]
  check "…and the user's own line is kept"       bash -c "docker exec '$NAME' crontab -l | grep -q 'the user s own line'"
fi

echo "   -- services: a crash loop, a missing folder, a big log"
run_conf "SERVICES=(\"web||$WEB\" \"api|src|$API\" \"bad||echo about to fail; exit 3\" \"gone|no/such/folder|true\")"
ab services start bad > "$W/svc-bad.out" 2>&1
check "one that exits at once: start says so"   grep -q 'bad: started, but it exited at once (code 3)' "$W/svc-bad.out"
sleep 3
ab services logs bad > "$W/svc-bad-log.out"
check "…it's tried again, with longer waits"    bash -c "grep -q 'starting it again in 1 s' '$W/svc-bad-log.out' && grep -q 'starting it again in 2 s' '$W/svc-bad-log.out'"
ab services > "$W/svc-list4.out"
check "…the list: restarting, or running between tries" run_has "$W/svc-list4.out" "^  bad +(restarting: it exited \(code 3\)|running since .*restarted)"
ab services stop bad >/dev/null
RUN_N="$(on "wc -l < $RUN_LOGS/bad.log")"; sleep 3
check "…once stopped, it isn't tried again"     [ "$(on "wc -l < $RUN_LOGS/bad.log")" = "$RUN_N" ]
check "a folder that isn't on the server: a clear stop" \
  run_fails_with "$W/svc-gone.out" "gone: its folder $P/no/such/folder isn't on the server yet (agentbox push sends it)" ab services start gone
on "yes 'filler line for the log' | head -c 22000000 >> $RUN_LOGS/api.log"
on "kill $(run_pid "$API")"
run_trimmed() { local i; for i in $(seq 1 40); do on "[ \$(stat -c %s $RUN_LOGS/api.log) -lt 6000000 ]" && return 0; sleep 0.25; done; return 1; }
check "a log past 20 MB: trimmed when the service starts again" run_trimmed
check "…and it does start again"                run_up "$RUN_P2"
check "…the log says it was trimmed, and keeps the latest lines" \
  on "head -1 $RUN_LOGS/api.log | grep -q 'log trimmed' && tail -4 $RUN_LOGS/api.log | grep -qF 'starting in $P/src'"

echo "   -- services: looked at from a copy whose SERVICES differ (the other side's, say)"
RUN_DEFS="/root/.agentbox/services/$KEY/defs"
RUN_DEFS_SUM="$(on "cksum < $RUN_DEFS")"
run_conf ''                                           # this copy's .agentbox.conf: no SERVICES
ab services > "$W/svc-other.out"
check "the list still shows the server's services, running" run_has "$W/svc-other.out" "^  api +running since "
check "…says this copy lists none, and that nothing changed" \
  bash -c "grep -q 'has no SERVICES' '$W/svc-other.out' && grep -q 'Nothing on the server was changed' '$W/svc-other.out'"
check "…and the server keeps their definitions"  [ "$(on "cksum < $RUN_DEFS")" = "$RUN_DEFS_SUM" ]
if [ "$RUN_CRON" = yes ]; then
  check "…and the @reboot line"                  [ "$(run_marks)" = 1 ]
fi
ab services logs api > /dev/null
check "logs from there change nothing either"   [ "$(on "cksum < $RUN_DEFS")" = "$RUN_DEFS_SUM" ]
RUN_OLD="$(run_pid "$API")"
on "kill $RUN_OLD"
check "so a crash still brings api back"         run_up "$RUN_P2"
check "…as a new process"                        run_new_pid "$API" "$RUN_OLD"
check "start from that copy: refused, naming the server's services" \
  run_fails_with "$W/svc-other-start.out" "the server keeps this project's from another" ab services start
check "…and changing nothing"                   [ "$(on "cksum < $RUN_DEFS")" = "$RUN_DEFS_SUM" ]

echo "   -- services: taken out of SERVICES, then none left"
run_conf "SERVICES=(\"web||$WEB\")"
ab services > "$W/svc-list5a.out"
check "a list says this copy's SERVICES differ from the server's" grep -q "differs from what the server keeps" "$W/svc-list5a.out"
check "…and api, still in the server's, isn't marked as taken out" bash -c "grep -Eq '^  api +running since ' '$W/svc-list5a.out' && ! grep -q 'no longer in SERVICES' '$W/svc-list5a.out'"
ab services start > "$W/svc-start3.out"
check "start, all: only what SERVICES has"       bash -c "grep -q '  web: already running' '$W/svc-start3.out' && ! grep -q '  api' '$W/svc-start3.out'"
ab services > "$W/svc-list5.out"
check "taken out while running: listed, and said" run_has "$W/svc-list5.out" "^  api +running since .*no longer in SERVICES"
check "…stopped ones taken out aren't listed"    bash -c "! grep -qE '^  (bad|gone) ' '$W/svc-list5.out'"
check "…and no note: the server has this copy's now" bash -c "! grep -q 'differs from' '$W/svc-list5.out'"
ab services stop > "$W/svc-stopall.out"
check "stop, all: stops that one too"            bash -c "grep -q '  api: stopped' '$W/svc-stopall.out' && grep -q '  web: stopped' '$W/svc-stopall.out'"
check "…no service sessions are left"            [ -z "$(run_sessions)" ]
check "…nothing answers"                         run_down "$RUN_P1" "$RUN_P2"
cp "$W/run-conf" "$P/.agentbox.conf"
ab services > "$W/svc-list6a.out"
check "no SERVICES here: the server's stopped one is still listed" run_has "$W/svc-list6a.out" "^  web +stopped since "
ab services stop > "$W/svc-forget.out"
check "stop, all, from a copy with no SERVICES: the server forgets them, and says so" \
  bash -c "grep -q 'the server forgot this project' '$W/svc-forget.out' && docker exec '$NAME' test ! -e '$RUN_DEFS'"
ab services > "$W/svc-list6.out"
check "then: says there are none, and how to add them" \
  bash -c "grep -q 'No services for this project' '$W/svc-list6.out' && grep -q 'list them in SERVICES' '$W/svc-list6.out'"
check "…stop has nothing to do, and says so"    bash -c "'$AB' -C '$P' services stop | grep -q \"None of this project's services is running\""
check "…start says to list them first"          run_fails_with "$W/svc-start-none.out" "list them in SERVICES" ab services start
if [ "$RUN_CRON" = yes ]; then
  check "…the @reboot line is gone"              [ "$(run_marks)" = 0 ]
  check "…the user's own line isn't"             bash -c "docker exec '$NAME' crontab -l | grep -q 'the user s own line'"
  on "crontab -r"
fi

echo "   -- vscode: a Host entry for Remote-SSH (in the temp home, never yours)"
RUN_CFG="$HOME/.ssh/config"
[ ! -e "$RUN_CFG" ] || fail "the temp home already has an ssh config"
run_backups() { find "$HOME/.ssh" -name 'config.agentbox-backup-*' | wc -l; }
run_first_host() { grep -m1 -E '^(Host |# >>> )' "$RUN_CFG"; }
ab vscode > "$W/vsc1.out"
check "no ~/.ssh/config: made, private"          bash -c "[ \"\$(stat -c %a '$RUN_CFG')\" = 600 ] && [ \"\$(stat -c %a '$HOME/.ssh')\" = 700 ]"
check "…with the marked block"                  bash -c "grep -qx '# >>> agentbox agentbox' '$RUN_CFG' && grep -qx '# <<< agentbox agentbox' '$RUN_CFG' && grep -qx 'Host agentbox' '$RUN_CFG'"
check "…HostName, User, Port, IdentityFile, ServerAliveInterval" \
  bash -c "grep -qx '  HostName 127.0.0.1' '$RUN_CFG' && grep -qx '  User root' '$RUN_CFG' && grep -qx '  Port $PORT' '$RUN_CFG' && grep -qx '  IdentityFile $W/key' '$RUN_CFG' && grep -qx '  ServerAliveInterval 15' '$RUN_CFG'"
check "…and it works: ssh to 'agentbox' with it reaches the server" \
  ssh -F "$RUN_CFG" -o UserKnownHostsFile="$W/known_hosts" -o LogLevel=ERROR -o BatchMode=yes agentbox true
check "the three steps, with the folder to open" \
  bash -c "grep -q 'Remote - SSH' '$W/vsc1.out' && grep -q 'Remote-SSH: Connect to Host...\" and pick agentbox' '$W/vsc1.out' && grep -q 'Open the folder $P ' '$W/vsc1.out'"
ab vscode > "$W/vsc2.out"
check "run again: one block, not two"            [ "$(grep -c '^# >>> agentbox agentbox' "$RUN_CFG")" = 1 ]
check "…it says so, and makes no backup"        bash -c "grep -q 'as it should be' '$W/vsc2.out' && [ \"\$(find '$HOME/.ssh' -name 'config.agentbox-backup-*' | wc -l)\" = 0 ]"
AGENTBOX_PORT=2299 "$AB" -C "$P" vscode > "$W/vsc3.out"
check "the port changed: the block is replaced"  bash -c "[ \"\$(grep -c '^Host agentbox' '$RUN_CFG')\" = 1 ] && grep -qx '  Port 2299' '$RUN_CFG' && ! grep -qx '  Port $PORT' '$RUN_CFG'"
check "…after a backup of the file as it was"   bash -c "[ \"\$(find '$HOME/.ssh' -name 'config.agentbox-backup-*' | wc -l)\" = 1 ] && grep -qx '  Port $PORT' '$HOME'/.ssh/config.agentbox-backup-*"
rm -f -- "$HOME"/.ssh/config.agentbox-backup-*
printf 'Include %s\n\nHost other\n  HostName 192.0.2.1\n\nHost *\n  User nobody\n' "$W/run-extra.conf" > "$RUN_CFG"
ab vscode > "$W/vsc4.out"
check "someone's own config: their lines kept"  bash -c "grep -qx 'Host other' '$RUN_CFG' && grep -qx '  User nobody' '$RUN_CFG'"
check "…a backup made first"                    [ "$(run_backups)" = 1 ]
check "…the block before their first Host, after the Include" \
  bash -c "[ \"\$(grep -m1 -E '^(Host |# >>> )' '$RUN_CFG')\" = '# >>> agentbox agentbox' ] && head -1 '$RUN_CFG' | grep -q '^Include '"
check "…so their 'Host *' can't change its user" bash -c "ssh -G -F '$RUN_CFG' agentbox 2>/dev/null | grep -qx 'user root'"
printf 'Host e2ebox\n  HostName 127.0.0.1\n  Port %s\n  User root\n' "$PORT" > "$RUN_CFG"
RUN_SUM="$(cksum < "$RUN_CFG")"
AGENTBOX_HOST=e2ebox "$AB" -C "$P" vscode > "$W/vsc5.out"
check "AGENTBOX_HOST is a Host there already: nothing written" \
  bash -c "[ \"\$(cksum < '$RUN_CFG')\" = '$RUN_SUM' ] && grep -q 'nothing was written' '$W/vsc5.out'"
check "…the steps name that host"               grep -q 'and pick e2ebox' "$W/vsc5.out"
AGENTBOX_HOST=e2ebox AGENTBOX_USER=agent "$AB" -C "$P" vscode > "$W/vsc5b.out"
check "…it logs in as another user: said, not changed" \
  bash -c "grep -q 'logs in as root, and agentbox as agent' '$W/vsc5b.out' && [ \"\$(cksum < '$RUN_CFG')\" = '$RUN_SUM' ]"
check "…it names no key, and agentbox connects with its own: said, with the line to add" \
  bash -c "grep -q \"doesn't name agentbox's key\" '$W/vsc5.out' && grep -qx '  IdentityFile $W/key' '$W/vsc5.out'"
printf 'Host e2ebox\n  HostName 127.0.0.1\n  Port %s\n  User root\n  IdentityFile %s\n' "$PORT" "$W/key" > "$RUN_CFG"
AGENTBOX_HOST=e2ebox "$AB" -C "$P" vscode > "$W/vsc5c.out"
check "…with the key in it: no note"            bash -c "grep -q 'nothing was written' '$W/vsc5c.out' && ! grep -q \"doesn't name agentbox's key\" '$W/vsc5c.out'"
check "…and VS Code's ssh, with only that entry, gets in" \
  ssh -F "$RUN_CFG" -o UserKnownHostsFile="$W/known_hosts" -o LogLevel=ERROR -o BatchMode=yes e2ebox true
printf 'Include %s\n' "$W/run-included.conf" > "$RUN_CFG"
printf 'Host viainclude\n  HostName 127.0.0.1\n' > "$W/run-included.conf"
RUN_SUM="$(cksum < "$RUN_CFG")"
AGENTBOX_HOST=viainclude "$AB" -C "$P" vscode > "$W/vsc6.out"
check "a Host from an Included file counts too (ssh -G)" \
  bash -c "[ \"\$(cksum < '$RUN_CFG')\" = '$RUN_SUM' ] && grep -q 'nothing was written' '$W/vsc6.out'"
printf 'Host agentbox\n  HostName 198.51.100.9\n' > "$RUN_CFG"
RUN_SUM="$(cksum < "$RUN_CFG")"
check "someone else's 'Host agentbox': a clear stop" \
  run_fails_with "$W/vsc7.out" "already has a Host agentbox entry of its own" ab vscode
check "…the file untouched"                     [ "$(cksum < "$RUN_CFG")" = "$RUN_SUM" ]
ab vscode mybox > "$W/vsc8.out"
check "…another name goes beside it"            bash -c "grep -qx 'Host mybox' '$RUN_CFG' && grep -qx 'Host agentbox' '$RUN_CFG' && grep -q 'pick mybox' '$W/vsc8.out'"
rm -f -- "$RUN_CFG" "$HOME"/.ssh/config.agentbox-backup-* "$W/run-included.conf"

echo "   -- vscode tunnel: VS Code's command-line tool on the server"
as_agent "printf '#!/bin/sh\necho not vscode\n' > /home/agent/.local/bin/code && chmod 755 /home/agent/.local/bin/code"
check "someone else's ~/.local/bin/code: a clear stop" \
  run_fails_with "$W/vst0.out" "is another program" env AGENTBOX_USER=agent AGENTBOX_TUNNEL_DRYRUN=1 "$AB" -C "$P" vscode tunnel
check "…and it's left as it was"                as_agent "grep -q 'not vscode' /home/agent/.local/bin/code"
as_agent "rm -f /home/agent/.local/bin/code"
if on "timeout 25 python3 -c 'import urllib.request; urllib.request.urlopen(\"https://code.visualstudio.com/\", timeout=20)'" >/dev/null 2>&1; then
  at_exit "docker exec '$NAME' rm -rf /root/.local/bin/code /root/.vscode"
  AGENTBOX_TUNNEL_DRYRUN=1 ab vscode tunnel > "$W/vst1.out" 2>&1
  check "downloaded and installed: ~/.local/bin/code" grep -q 'installed: code [0-9]' "$W/vst1.out"
  check "…'code --version' works there"           on "/root/.local/bin/code --version | grep -q '^code [0-9]'"
  RUN_HN="$(on 'hostname -s' | tr -d '\r')"
  check "the address: vscode.dev/tunnel/<the server's name><the project>" \
    grep -qx "VS Code in a browser, from any computer: https://vscode.dev/tunnel/$RUN_HN$P" "$W/vst1.out"
  check "…and what it runs in your terminal to sign in and start the service" \
    grep -q 'code tunnel user login --provider github; loginctl enable-linger; code tunnel service install --name' "$W/vst1.out"
  AGENTBOX_TUNNEL_DRYRUN=1 ab vscode tunnel 'My_Server.Example-Name-Too-Long' > "$W/vst2.out" 2>&1
  check "run again: not downloaded again"         grep -q 'already installed: code [0-9]' "$W/vst2.out"
  check "a name VS Code wouldn't take: one it does" \
    bash -c "grep -q \"The tunnel's name: my-server-example-na \" '$W/vst2.out' && grep -q 'vscode.dev/tunnel/my-server-example-na/' '$W/vst2.out'"
  echo "   not tested here: the GitHub sign-in (it needs a person) and the tunnel's systemd service (the container has no systemd)"
else
  echo "   skipped: the container can't reach code.visualstudio.com, so the download isn't tested"
fi
