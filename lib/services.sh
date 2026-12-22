#!/usr/bin/env bash
# The server half of `agentbox services`: a project's dev servers, each in its own tmux session
# (svc-<project id>-<name>) inside a restart loop, its output in a log, and one crontab @reboot
# line that brings them back after a reboot. agentbox sends this file to ~/.agentbox/services.sh
# before each use; the restart loops and cron run that copy. Debian or Ubuntu, any user.
#
#   services.sh project KEY ROOT ID COLUMNS [NAME|FOLDER|COMMAND ...] -- ACTION [ARG...]
#       ACTION with the SERVICES setting of the copy agentbox ran in:
#       list | start [NAME...] | stop [NAME...] | restart [NAME...] | logs NAME | logpath NAME
#       Only start and restart record that SERVICES on the server. list, logs and stop only
#       read it, so looking from a copy whose .agentbox.conf differs (the other side's, while
#       the two drift apart) changes nothing; stop, all, from a copy with no SERVICES also
#       forgets the server's, which is how they're taken away for good.
#   services.sh run KEY NAME      the restart loop, inside the service's tmux session
#   services.sh boot              start what was running before the server restarted (cron):
#                                 the services, and the dashboard (agentbox viz)
#   services.sh brief KEY         one line per service, for agentbox status
#   services.sh cron              add the @reboot line if cron is there (for the dashboard)
#   services.sh tidy              take the @reboot line out if nothing needs it any more
#
# What it keeps (KEY is the project's path with every other character a "-", as Claude names it):
#   ~/.agentbox/services/KEY/project        the project's folder, then its short id
#   ~/.agentbox/services/KEY/defs           NAME|FOLDER|COMMAND, one per line
#   ~/.agentbox/services/KEY/NAME.state     running EPOCH | crashed EPOCH CODE DELAY | stopped EPOCH
#   ~/.agentbox/services/KEY/NAME.restarts  restarts after a crash since the last start
#   ~/.agentbox/services/KEY/NAME.lastexit  the exit code of the last crash
#   ~/.agentbox/logs/KEY/NAME.log           its output, trimmed when it passes about 20 MB
#   ~/.agentbox/agentviz.cmd                the dashboard's command line while it should run
#                                           (agentbox viz writes it; viz stop removes it)
#
# No set -e: a restart loop has to outlive anything that fails inside it.
set -uo pipefail
# cron starts this with a bare PATH; tmux, python3 and the user's tools must still be found.
export PATH="$HOME/.local/bin:$PATH:/usr/local/bin:/usr/bin:/bin"
[ -n "${LANG:-}" ] || export LANG=C.UTF-8
STATE_ROOT="$HOME/.agentbox/services"
LOG_ROOT="$HOME/.agentbox/logs"
SELF="$HOME/.agentbox/services.sh"
CRON_MARK='# agentbox: start services after a reboot'
VIZ_REC="$HOME/.agentbox/agentviz.cmd"
LOG_MAX=$((20 * 1024 * 1024))   # trim a log once it is bigger than this...
LOG_KEEP=$((5 * 1024 * 1024))   # ...down to its last 5 MB

now() { date +%s; }
when() {  # an epoch as "14:02" today, "Dec 21 14:02" before
  if [ "$(date -d "@$1" +%F)" = "$(date +%F)" ]; then date -d "@$1" +%H:%M
  else date -d "@$1" '+%b %-d %H:%M'; fi
}

# ---------------------------------------------------------------- what a project has --
project_id() { sed -n 2p "$STATE_ROOT/$1/project" 2>/dev/null; }
session_of() { echo "svc-$(project_id "$1")-$2"; }
has_session() { tmux has-session -t "=$1" 2>/dev/null; }

# The definitions: the server's ~/.agentbox/services/KEY/defs, or, while list and logs show
# them, VIEW: those and this copy's SERVICES, written nowhere.
VIEW=""
defs_file() { if [ -n "$VIEW" ]; then echo "$VIEW"; else echo "$STATE_ROOT/$1/defs"; fi; }

def_of() {  # KEY NAME: sets DIR and CMD from the project's definitions
  local line rest f
  f="$(defs_file "$1")"
  [ -f "$f" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    [ "${line%%|*}" = "$2" ] || continue
    rest="${line#*|}"; DIR="${rest%%|*}"; CMD="${rest#*|}"
    return 0
  done < "$f"
  return 1
}

names_of() {  # KEY: the defined services, then any others still running from before
  local f n
  f="$(defs_file "$1")"
  [ -f "$f" ] && cut -d'|' -f1 "$f"
  for f in "$STATE_ROOT/$1"/*.state; do
    [ -f "$f" ] || continue
    n="$(basename "$f" .state)"
    def_of "$1" "$n" || ! has_session "$(session_of "$1" "$n")" || echo "$n"
  done
}

forget_gone() {  # KEY: services taken out of SERVICES and no longer running are forgotten
  local f n
  for f in "$STATE_ROOT/$1"/*.state; do
    [ -f "$f" ] || continue
    n="$(basename "$f" .state)"
    def_of "$1" "$n" || has_session "$(session_of "$1" "$n")" \
      || rm -f "$STATE_ROOT/$1/$n.state" "$STATE_ROOT/$1/$n.restarts" "$STATE_ROOT/$1/$n.lastexit"
  done
}

read_state() {  # KEY NAME: sets ST (running, crashed, stopped or none), AT, CODE, DELAY
  ST=none AT="" CODE="" DELAY=""
  [ -f "$STATE_ROOT/$1/$2.state" ] && read -r ST AT CODE DELAY < "$STATE_ROOT/$1/$2.state"
  [ -n "$ST" ] || ST=none
}
write_state() { echo "$3" > "$STATE_ROOT/$1/$2.state.new" && mv -f "$STATE_ROOT/$1/$2.state.new" "$STATE_ROOT/$1/$2.state"; }

# A process and everything it started; or the TCP ports they listen on. From /proc, so it
# needs nothing installed (minimal images have no ps or ss).
proc_info() {  # pids|ports ROOT_PID
  python3 -I - "$@" <<'PY'
import os, sys
mode, root = sys.argv[1], int(sys.argv[2])
kids = {}
for p in os.listdir('/proc'):
    if p.isdigit():
        try:
            ppid = int(open(f'/proc/{p}/stat').read().rsplit(')', 1)[1].split()[1])
        except (OSError, IndexError, ValueError):
            continue
        kids.setdefault(ppid, []).append(int(p))
todo, pids = [root], []
while todo:
    p = todo.pop()
    pids.append(p)
    todo += kids.get(p, [])
if mode == 'pids':
    print(' '.join(map(str, pids)))
    sys.exit()
inodes = set()
for p in pids:
    try:
        for fd in os.listdir(f'/proc/{p}/fd'):
            try:
                link = os.readlink(f'/proc/{p}/fd/{fd}')
            except OSError:
                continue
            if link.startswith('socket:['):
                inodes.add(link[8:-1])
    except OSError:
        pass
ports = set()
for table in ('tcp', 'tcp6'):
    try:
        for line in open(f'/proc/net/{table}').readlines()[1:]:
            f = line.split()
            if f[3] == '0A' and f[9] in inodes:          # 0A: listening
                ports.add(int(f[1].rsplit(':', 1)[1], 16))
    except OSError:
        pass
print(','.join(map(str, sorted(ports))))
PY
}

# The port a command names, if it names one: --port 5173, -p 3000, PORT=8000, 127.0.0.1:8000,
# runserver 8000, http.server 8000.
RE_FLAG='[[:space:]](--port|-p)[=[:space:]]+([0-9]{2,5})[^0-9]'
RE_ENV='PORT=([0-9]{2,5})[^0-9]'
RE_HOST='(localhost|[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|\]):([0-9]{2,5})[^0-9]'
RE_ARG='(runserver|http\.server)[^|;&]*[[:space:]]([0-9]{2,5})[[:space:]]'
cmd_port() {
  local c=" $1 "
  if [[ $c =~ $RE_FLAG ]]; then echo "${BASH_REMATCH[2]}"
  elif [[ $c =~ $RE_ENV ]]; then echo "${BASH_REMATCH[1]}"
  elif [[ $c =~ $RE_HOST ]]; then echo "${BASH_REMATCH[2]}"
  elif [[ $c =~ $RE_ARG ]]; then echo "${BASH_REMATCH[2]}"
  fi
}

pane_pid() { tmux list-panes -t "=$1" -F '#{pane_pid}' 2>/dev/null | head -1; }

ports_of() {  # KEY NAME: listening ports of the running service, else the one its command names
  local sess pid p=""
  sess="$(session_of "$1" "$2")"
  if has_session "$sess"; then
    pid="$(pane_pid "$sess")"
    [ -n "$pid" ] && p="$(proc_info ports "$pid" 2>/dev/null)"
  fi
  if [ -z "$p" ] && def_of "$1" "$2"; then p="$(cmd_port "$CMD")"; fi
  echo "${p:--}"
}

last_line() {  # the last line of a log with text in it, without colour codes or control characters
  [ -f "$1" ] || return 0
  tail -n 30 "$1" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr -d '\000-\010\013-\037\177' \
    | grep -v '^[[:space:]]*$' | tail -1 | sed 's/^[[:space:]]*//'
}

state_text() {  # KEY NAME: one phrase for the list and agentbox status; WORD gets one word
  local sess n
  sess="$(session_of "$1" "$2")"; read_state "$1" "$2"
  n="$(cat "$STATE_ROOT/$1/$2.restarts" 2>/dev/null || echo 0)"
  if has_session "$sess"; then
    case "$ST" in
      running) WORD=running; TEXT="running since $(when "$AT")"
               [ "$n" -gt 0 ] && TEXT+=", restarted $n time$([ "$n" = 1 ] || echo s) after crashes" ;;
      crashed) WORD=restarting; TEXT="restarting: it exited (code $CODE) at $(when "$AT")" ;;
      *)       WORD=starting; TEXT="starting" ;;
    esac
  else
    case "$ST" in
      stopped) WORD=stopped; TEXT="stopped since $(when "$AT")" ;;
      none)    WORD=stopped; TEXT="not started" ;;
      *)       WORD=stopped; TEXT="not running (the server restarted, or tmux was closed)" ;;
    esac
  fi
  def_of "$1" "$2" || TEXT+="; no longer in SERVICES"
}

# ---------------------------------------------------------------- the restart loop ------
say() { printf '[agentbox %s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG"; }

trim_log() {  # in place, so the running command's open file (opened to append) carries on
  local size
  size="$(stat -c %s "$1" 2>/dev/null || echo 0)"
  [ "$size" -gt "$LOG_MAX" ] || return 0
  # The first line kept is likely cut in two: drop it.
  tail -c "$LOG_KEEP" "$1" | tail -n +2 > "$1.trim" || return 0
  { printf '[agentbox %s] (log trimmed: it passed 20 MB, so older lines were removed)\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    cat "$1.trim"; } > "$1"
  rm -f "$1.trim"
}

stopping() { read_state "$KEY" "$NAME"; [ "$ST" = stopped ]; }

run_loop() {  # KEY NAME: run the command, and again after it exits, until stopped on purpose
  KEY="$1" NAME="$2"
  local sd="$STATE_ROOT/$1" delay=1 started rc n
  mkdir -p "$LOG_ROOT/$KEY"
  LOG="$LOG_ROOT/$KEY/$NAME.log"
  ( while sleep 60; do trim_log "$LOG"; done ) &
  TRIMMER=$!
  trap 'kill "$TRIMMER" 2>/dev/null' EXIT
  while :; do
    if ! def_of "$KEY" "$NAME"; then say "$NAME is no longer in SERVICES, so it isn't started again."; break; fi
    trim_log "$LOG"
    started="$(now)"
    if [ -d "$DIR" ]; then
      write_state "$KEY" "$NAME" "running $started"
      say "starting in $DIR: $CMD"
      # A login shell, as in a terminal; with ~/.local/bin first, which Ubuntu's profile leaves out.
      ( cd "$DIR" && exec bash -lc "export PATH=\"\$HOME/.local/bin:\$PATH\"
$CMD" ) >> "$LOG" 2>&1 < /dev/null &
      rc=0; wait "$!" || rc=$?
    else
      rc=no-folder
    fi
    stopping && break
    [ $(( $(now) - started )) -lt 60 ] || delay=1     # it ran a good while: a fresh count
    n=$(( $(cat "$sd/$NAME.restarts" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$sd/$NAME.restarts"; echo "$rc" > "$sd/$NAME.lastexit"
    write_state "$KEY" "$NAME" "crashed $(now) $rc $delay"
    if [ "$rc" = no-folder ]; then say "its folder $DIR is missing on the server (agentbox push sends it); trying again in $delay s"
    else say "it exited (code $rc); starting it again in $delay s"; fi
    sleep "$delay"
    stopping && break
    delay=$(( delay * 2 )); [ "$delay" -le 30 ] || delay=30
  done
}

# ---------------------------------------------------------------- start and stop -------
# Each prints one line per service and returns non-zero if it couldn't do it.
start_one() {  # KEY NAME
  local key="$1" name="$2" sess
  sess="$(session_of "$key" "$name")"
  if ! def_of "$key" "$name"; then echo "  $name: there is no service by that name in SERVICES"; return 1; fi
  if has_session "$sess"; then echo "  $name: already running"; return 0; fi
  if [ ! -d "$DIR" ]; then echo "  $name: its folder $DIR isn't on the server yet (agentbox push sends it)"; return 1; fi
  mkdir -p "$LOG_ROOT/$key"
  rm -f "$STATE_ROOT/$key/$name.restarts" "$STATE_ROOT/$key/$name.lastexit"
  write_state "$key" "$name" "running $(now)"
  if ! tmux new-session -d -s "$sess" -c "$DIR" -x 200 -y 50 \
        "exec bash $(printf '%q' "$SELF") run $(printf '%q' "$key") $(printf '%q' "$name")"; then
    echo "  $name: tmux couldn't start it"; return 1
  fi
  STARTED+=("$name")
}

started_report() {  # KEY: how the ones just started are doing, after a moment
  local n code
  [ "${#STARTED[@]}" -gt 0 ] || return 0
  sleep 2
  for n in "${STARTED[@]}"; do
    read_state "$1" "$n"
    if has_session "$(session_of "$1" "$n")" && [ "$ST" = running ] && [ ! -s "$STATE_ROOT/$1/$n.restarts" ]; then
      echo "  $n: started"
    else
      code="$(cat "$STATE_ROOT/$1/$n.lastexit" 2>/dev/null || echo '?')"
      echo "  $n: started, but it exited at once (code $code); it keeps trying. Why: agentbox services logs $n"
    fi
  done
  STARTED=()
}

stop_one() {  # KEY NAME [quiet]
  local key="$1" name="$2" sess pid pids p i
  sess="$(session_of "$key" "$name")"
  read_state "$key" "$name"
  [ "$ST" = none ] && ! def_of "$key" "$name" && { echo "  $name: there is no service by that name"; return 1; }
  mkdir -p "$STATE_ROOT/$key"
  write_state "$key" "$name" "stopped $(now)"     # first, so the loop doesn't start it again
  if ! has_session "$sess"; then [ -n "${3:-}" ] || echo "  $name: wasn't running"; return 0; fi
  pid="$(pane_pid "$sess")"
  if [ -n "$pid" ]; then
    pids="$(proc_info pids "$pid" 2>/dev/null || echo "$pid")"
    # The whole group, and anything that left it (setsid), politely first.
    kill -TERM -- "-$pid" $pids 2>/dev/null
    for i in $(seq 1 40); do
      for p in $pids; do kill -0 "$p" 2>/dev/null && break; p=""; done
      [ -z "$p" ] && break
      sleep 0.25
    done
    kill -KILL -- "-$pid" $pids 2>/dev/null
  fi
  tmux kill-session -t "=$sess" 2>/dev/null
  [ -n "${3:-}" ] || echo "  $name: stopped"
}

# ---------------------------------------------------------------- after a reboot -------
cron_install() {  # install cron, where we may
  local s=""
  command -v apt-get >/dev/null || return 1
  if [ "$(id -u)" != 0 ]; then sudo -n true 2>/dev/null || return 1; s="sudo -n"; fi
  echo "  (installing cron, which starts the services again after the server restarts)"
  $s env DEBIAN_FRONTEND=noninteractive apt-get install -y -q cron >/dev/null 2>&1 \
    || { $s env DEBIAN_FRONTEND=noninteractive apt-get update -q >/dev/null 2>&1 \
         && $s env DEBIAN_FRONTEND=noninteractive apt-get install -y -q cron >/dev/null 2>&1; } \
    || return 1
  $s systemctl enable --now cron >/dev/null 2>&1 || true
  command -v crontab >/dev/null
}

cron_line() { echo "@reboot bash \"\$HOME/.agentbox/services.sh\" boot >/dev/null 2>&1 $CRON_MARK"; }

cron_ensure() {  # one @reboot line for this user, whatever else the crontab holds
  local cur line
  if ! command -v crontab >/dev/null && ! cron_install; then
    echo "  note: cron isn't installed on the server, so the services won't start again by themselves after it restarts. 'agentbox setup' installs it."
    return 0
  fi
  line="$(cron_line)"
  cur="$(crontab -l 2>/dev/null || true)"
  # grep reads a string, not a pipe: with pipefail, grep -q quitting early could fail the writer.
  if [ "$(grep -cF "$CRON_MARK" <<< "$cur")" = 1 ] && grep -qxF "$line" <<< "$cur"; then return 0; fi
  { [ -z "$cur" ] || printf '%s\n' "$cur" | grep -vF "$CRON_MARK"; echo "$line"; } | crontab - \
    || echo "  note: couldn't add the @reboot line to your crontab, so the services won't start again after a restart."
}

cron_add() {  # the line, for the dashboard: only if cron is there ('agentbox setup' installs it)
  command -v crontab >/dev/null || return 0
  cron_ensure >/dev/null
}

cron_tidy() {  # no project has services any more, and the dashboard isn't kept: take the line out
  local f cur
  for f in "$STATE_ROOT"/*/defs; do [ -f "$f" ] && return 0; done
  [ ! -s "$VIZ_REC" ] || return 0
  command -v crontab >/dev/null || return 0
  cur="$(crontab -l 2>/dev/null || true)"
  grep -qF "$CRON_MARK" <<< "$cur" || return 0
  printf '%s\n' "$cur" | grep -vF "$CRON_MARK" | crontab -
}

boot() {  # what was running (not stopped on purpose) starts again
  local d key name
  mkdir -p "$LOG_ROOT"
  exec >> "$LOG_ROOT/boot.log" 2>&1
  echo "== $(date '+%Y-%m-%d %H:%M:%S') the server started: starting the services that were running"
  STARTED=()
  for d in "$STATE_ROOT"/*/; do
    key="$(basename "$d")"
    [ -f "$d/defs" ] || continue
    while IFS= read -r name; do
      read_state "$key" "$name"
      case "$ST" in running|crashed) start_one "$key" "$name" ;; esac
    done < <(cut -d'|' -f1 "$d/defs")
    started_report "$key"
  done
  dashboard_boot
}

# The dashboard (agentbox viz) ran before the restart, so vscode.dev's forwarded port and the
# laptop's tunnel find it again: the same command line, so the same port and allowed names.
dashboard_boot() {
  local line
  [ -s "$VIZ_REC" ] || return 0
  if tmux has-session -t =agentviz 2>/dev/null; then echo "  dashboard: already running"; return 0; fi
  line="$(head -1 "$VIZ_REC")"
  if tmux new-session -d -s agentviz "$line > \"\$HOME/.agentbox/agentviz.log\" 2>&1"; then
    echo "  dashboard: started"
  else
    echo "  dashboard: tmux couldn't start it"
  fi
}

# ---------------------------------------------------------------- what the user sees ---
list() {  # KEY COLUMNS (0: don't shorten lines)
  local key="$1" cols="${2:-0}" names=() n w1=4 w2=5 w3=4 rest line
  local -A text port
  mapfile -t names < <(names_of "$key")
  if [ "${#names[@]}" -eq 0 ]; then echo "No services for this project on the server."; return 1; fi
  for n in "${names[@]}"; do
    state_text "$key" "$n"; text[$n]="$TEXT"; port[$n]="$(ports_of "$key" "$n")"
    [ "${#n}" -le "$w1" ] || w1="${#n}"
    [ "${#TEXT}" -le "$w2" ] || w2="${#TEXT}"
    [ "${#port[$n]}" -le "$w3" ] || w3="${#port[$n]}"
  done
  rest=$(( cols - w1 - w2 - w3 - 8 )); [ "$rest" -ge 24 ] || rest=24
  [ "$cols" -gt 0 ] || rest=100000
  printf "  %-${w1}s  %-${w2}s  %-${w3}s  %s\n" NAME STATE PORT "LAST LOG LINE"
  for n in "${names[@]}"; do
    line="$(last_line "$LOG_ROOT/$key/$n.log")"
    [ "${#line}" -le "$rest" ] || line="${line:0:$((rest - 1))}…"
    printf "  %-${w1}s  %-${w2}s  %-${w3}s  %s\n" "$n" "${text[$n]}" "${port[$n]}" "${line:--}"
  done
}

brief() {  # KEY: for agentbox status
  local key="$1" n p
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    state_text "$key" "$n"; p="$(ports_of "$key" "$n")"
    echo "Service $n: $TEXT$([ "$p" = - ] || echo ", port $p")"
  done < <(names_of "$key")
}

# Notes under the list when this copy's SERVICES and the server's definitions differ.
view_notes() {  # KEY: after list, with VIEW holding this copy's SERVICES ("" for none)
  local key="$1" real="$STATE_ROOT/$1/defs" mine
  [ -f "$real" ] || return 0
  if [ -z "$VIEW" ]; then
    echo
    echo "This copy's .agentbox.conf has no SERVICES, so the list shows the ones the server keeps for"
    echo "this project (set from another copy of it). Nothing on the server was changed. 'agentbox services"
    echo "stop' from here stops them and forgets them; from a copy that lists them, start and restart use those."
    return 0
  fi
  mine="$(cat "$MINE")"
  [ "$mine" != "$(cat "$real")" ] || return 0
  echo
  echo "Note: SERVICES in this copy's .agentbox.conf differs from what the server keeps for this project"
  echo "(the list shows both). 'agentbox services start' or 'restart' from here puts this copy's in place."
}

project() {
  local key="$1" root="$2" id="$3" cols="$4" specs=() action n rc=0 names=() sd
  shift 4
  while [ $# -gt 0 ] && [ "$1" != -- ]; do specs+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  action="${1:-list}"; [ $# -gt 0 ] && shift
  sd="$STATE_ROOT/$key"
  mkdir -p "$sd" "$LOG_ROOT/$key"
  printf '%s\n%s\n' "$root" "$id" > "$sd/project"
  STARTED=()
  case "$action" in
    list|logs|logpath)
      # Only looking: the server's definitions stay as they are. What's shown is those, plus
      # this copy's SERVICES that the server hasn't got (not started yet).
      if [ "${#specs[@]}" -gt 0 ]; then
        VIEW="$(mktemp)"; MINE="$(mktemp)"
        trap 'rm -f "$VIEW" "$MINE"' EXIT
        printf '%s\n' "${specs[@]}" > "$MINE"
        local have=""
        [ ! -f "$sd/defs" ] || have="$(cut -d'|' -f1 "$sd/defs")"
        { [ ! -f "$sd/defs" ] || cat "$sd/defs"
          for n in "${specs[@]}"; do grep -qxF -- "${n%%|*}" <<< "$have" || printf '%s\n' "$n"; done
        } > "$VIEW"
      fi
      if [ "$action" = list ]; then
        list "$key" "$cols" || return 3          # 3: none to show
        view_notes "$key"; return 0
      fi
      n="${1:-}"
      if [ -z "$n" ] || ! grep -qxF -- "$n" < <(names_of "$key"); then
        echo "There is no service called '${n}'. This project's: $(names_of "$key" | paste -sd' ' -)" >&2; return 1
      fi
      if [ "$action" = logpath ]; then echo "$LOG_ROOT/$key/$n.log"; return 0; fi
      if [ ! -s "$LOG_ROOT/$key/$n.log" ]; then echo "$n has no output yet."; return 0; fi
      tail -n "${2:-40}" "$LOG_ROOT/$key/$n.log" ;;
    start|restart)
      if [ "${#specs[@]}" -gt 0 ]; then
        printf '%s\n' "${specs[@]}" > "$sd/defs.new" && mv -f "$sd/defs.new" "$sd/defs"
      elif [ -f "$sd/defs" ]; then
        # A copy with no SERVICES (the other side's .agentbox.conf, say) doesn't wipe them.
        echo "  This copy's .agentbox.conf has no SERVICES, and the server keeps this project's from another"
        echo "  copy: $(cut -d'|' -f1 "$sd/defs" | paste -sd' ' -). Copy that SERVICES line into this .agentbox.conf,"
        echo "  or run 'agentbox services $action' from the copy that has it. Nothing was changed."
        return 1
      fi
      forget_gone "$key"
      if [ $# -gt 0 ]; then names=("$@")
      elif [ -f "$sd/defs" ]; then mapfile -t names < <(cut -d'|' -f1 "$sd/defs"); fi
      if [ "${#names[@]}" -eq 0 ]; then
        echo "  This project has no services: list them in SERVICES in its .agentbox.conf."; return 1
      fi
      for n in "${names[@]}"; do
        if [ "$action" = start ]; then start_one "$key" "$n" || rc=1; continue; fi
        if ! def_of "$key" "$n"; then echo "  $n: there is no service by that name in SERVICES"; rc=1; continue; fi
        stop_one "$key" "$n" quiet; start_one "$key" "$n" || rc=1
      done
      started_report "$key"
      [ ! -f "$sd/defs" ] || cron_ensure
      return "$rc" ;;
    stop)
      # All of them: also any taken out of SERVICES that still run.
      if [ $# -gt 0 ]; then names=("$@"); else mapfile -t names < <(names_of "$key"); fi
      for n in "${names[@]}"; do stop_one "$key" "$n" || rc=1; done
      if [ $# -eq 0 ] && [ "${#specs[@]}" -eq 0 ] && [ -f "$sd/defs" ]; then
        # Stopping them all from a copy that lists none: the way to take them away for good.
        rm -f "$sd/defs"; forget_gone "$key"; cron_tidy
        echo "  This copy's .agentbox.conf has no SERVICES, so the server forgot this project's services too:"
        echo "  they won't start after a restart, and 'agentbox services start' from a copy that lists them adds them again."
      elif [ "${#names[@]}" -eq 0 ]; then
        echo "  None of this project's services is running."
      fi
      return "$rc" ;;
    *) echo "unknown action $action" >&2; return 2 ;;
  esac
}

case "${1:-}" in
  project) shift; project "$@" ;;
  run)     shift; run_loop "$@" ;;
  boot)    boot ;;
  brief)   shift; brief "$@" ;;
  cron)    cron_add ;;
  tidy)    cron_tidy ;;
  *) echo "services.sh: project | run | boot | brief | cron | tidy (agentbox runs this; see agentbox services)" >&2; exit 2 ;;
esac
