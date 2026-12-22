# The dashboard's Agents view (viz/control.py): start a Claude session in a folder, read its
# screen, send it messages (one line, several lines), press Esc and keys, end it, and read
# the git changes in a folder; and the rules that keep other sites' pages out (the token,
# JSON only, Origin, Host, --allow-host). The dashboard runs on the server container through
# 'agentbox viz', and this part talks to it through that tunnel.
# Ports: $VPORT+6 and +7 on this computer (between the core's and the other parts' ranges, so
# they never meet a part running beside it), and 7790 inside the container.

WEB_PORT=$((VPORT + 6))
WEB_HTTP="$W/web-http.py"
WEB_VIZ=""
WEB_REPO=/root/web-repo
at_exit '[ -n "$WEB_VIZ" ] && kill -TERM -- -"$WEB_VIZ"'

# A tiny HTTP client: one request, then the status on the first line and the body after.
cat > "$WEB_HTTP" <<'PY'
import http.client, json, sys
port, method, path, rest = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]
body, headers, token, show, i = None, {}, None, False, 0
while i < len(rest):
    if rest[i] == '-H':
        k, v = rest[i + 1].split(':', 1); headers[k.strip()] = v.strip(); i += 2
    elif rest[i] == '--token':
        token = rest[i + 1]; i += 2
    elif rest[i] == '--headers':
        show = True; i += 1
    else:
        body = rest[i]; i += 1
def request(m, p, b=None, h=None):
    c = http.client.HTTPConnection('127.0.0.1', port, timeout=60)
    h = dict(h or {})
    c.putrequest(m, p, skip_host='Host' in h)
    data = b.encode() if b is not None else None
    for k, v in h.items():
        c.putheader(k, v)
    if data is not None:
        c.putheader('Content-Length', str(len(data)))
    c.endheaders(data)
    r = c.getresponse()
    return r.status, r.read().decode('utf-8', 'replace'), r.getheaders()
if token == 'auto':
    st, text, _ = request('GET', '/api/token')
    token = json.loads(text)['token'] if st == 200 else None
if token:
    headers.setdefault('X-Agentbox-Token', token)
if method == 'POST':
    headers.setdefault('Content-Type', 'application/json')
st, text, hdrs = request(method, path, body, headers)
print(st)
if show:
    for k, v in hdrs:
        print(f'{k}: {v}')
print(text)
PY
docker cp "$WEB_HTTP" "$NAME:/tmp/web-http.py"

web_api()  { python3 -B "$WEB_HTTP" "$WEB_PORT" "$@"; }    # through the tunnel
web_code() { web_api "$@" | head -1; }
web_body() { web_api "$@" | tail -n +2; }
web_post() { local path="$1" body="$2"; shift 2; web_code POST "$path" "$body" --token auto "$@"; }
web_is()   { [ "$(web_post "$@")" = 200 ]; }
# web_has 'EXPR' PATH: EXPR (Python, the JSON answer is d) holds for GET PATH.
web_has() {
  local expr="$1"; shift
  web_body GET "$@" | python3 -B -c "import json, sys; d = json.load(sys.stdin); sys.exit(0 if ($expr) else 1)"
}
web_until() { local i; for i in $(seq 1 40); do "$@" && return 0; sleep 0.5; done; return 1; }
# web_got SESSION 'JSON': the fake Claude in SESSION recorded exactly this.
web_got_now() {
  docker exec -i "$NAME" python3 -c '
import json, sys
want = json.loads(sys.argv[2])
try:
    lines = open("/root/fake-claude/%s.log" % sys.argv[1]).read().splitlines()
except OSError:
    sys.exit(1)
sys.exit(0 if any(json.loads(l) == want for l in lines) else 1)' "$1" "$2"
}
web_got() { web_until web_got_now "$@"; }
web_messages() { on "grep -c '\"message\"' /root/fake-claude/$1.log 2>/dev/null || true"; }

echo "   (git on the server container, for the changes view; agentbox setup installs it on real servers)"
on "command -v git >/dev/null || apt-get install -y -q git >/dev/null 2>&1 || { apt-get update -q >/dev/null && apt-get install -y -q git >/dev/null; }"

# A richer fake Claude, in place of the core's for this part: it draws a message box the way
# Claude Code 2.x does (a rule, "❯ ", a rule), turns on bracketed paste, and records what it
# gets in ~/fake-claude/<session>.log. ~/fake-claude/mode "noprompt" shows a question instead
# of the box, forever. It still starts with "fake claude ARGS", as the core's does.
on "cp -p /root/.local/bin/claude /root/.local/bin/claude.core-fake && mkdir -p /root/fake-claude"
at_exit "on 'mv -f /root/.local/bin/claude.core-fake /root/.local/bin/claude' 2>/dev/null"
docker exec -i "$NAME" bash -c 'cat > /root/.local/bin/claude && chmod 755 /root/.local/bin/claude' <<'FAKE'
#!/usr/bin/env python3
import json, os, select, subprocess, sys, termios, time, tty
d = os.path.expanduser('~/fake-claude')
name = subprocess.run(['tmux', 'display-message', '-p', '-t', os.environ.get('TMUX_PANE', ''), '#S'],
                      capture_output=True, text=True).stdout.strip() or 'none'
log = os.path.join(d, name + '.log')
try:
    mode = open(os.path.join(d, 'mode')).read().split()
except OSError:
    mode = []
def record(**kw):
    with open(log, 'a') as f:
        f.write(json.dumps(kw) + '\n')
def out(s):
    sys.stdout.write(s); sys.stdout.flush()
def box():
    out('─' * 60 + '\r\n❯ \r\n' + '─' * 60 + '\r\n  ? for shortcuts\r\n')
out('fake claude ' + ' '.join(sys.argv[1:]) + '\r\n')
record(started=sys.argv[1:], cwd=os.getcwd())
if mode[:1] == ['noprompt']:
    out('Trust this folder?\r\n\r\n ❯ No, exit\r\n   Yes, I trust this folder\r\n')
    time.sleep(3600)
fd = sys.stdin.fileno()
tty.setraw(fd)
out('\x1b[?2004h')
box()
buf, pasting, data = '', False, b''
while True:
    chunk = os.read(fd, 65536)
    if not chunk:
        break
    data += chunk
    while data:
        if data.startswith(b'\x1b[200~'):
            pasting, data = True, data[6:]
        elif data.startswith(b'\x1b[201~'):
            pasting, data = False, data[6:]
        elif data[:1] == b'\x1b' and not pasting:
            if len(data) == 1:
                if select.select([fd], [], [], 0.05)[0]:
                    data += os.read(fd, 65536)
                    continue
                record(key='Escape'); out('\r\n  Interrupted\r\n'); box(); data = b''
            elif data[1:2] == b'[' and len(data) >= 3:
                end = next((i for i in range(2, len(data)) if 0x40 <= data[i] <= 0x7e), None)
                if end is None:
                    break
                seq = data[2:end + 1].decode('latin-1')
                record(key={'A': 'Up', 'B': 'Down', 'C': 'Right', 'D': 'Left', 'Z': 'BTab'}.get(seq, 'CSI ' + seq))
                data = data[end + 1:]
            else:
                record(key='Escape'); data = data[1:]
        elif data[:1] in (b'\r', b'\n'):
            data = data[1:]
            if pasting:
                buf += '\n'
            elif buf:
                record(message=buf); out('\r\n> ' + buf.replace('\n', '\r\n  ') + '\r\n'); buf = ''; box()
            else:
                record(key='Enter')
        else:
            i = next((k for k in range(len(data)) if data[k:k + 1] in (b'\x1b', b'\r', b'\n')), len(data))
            try:
                text = data[:i].decode('utf-8')
            except UnicodeDecodeError:
                break
            buf += text; data = data[i:]
FAKE

# The folders the page may use: a git repo with a modified, a new and an unchanged file (and a
# new file too big to show whole), and ~/.agentbox/projects.list as pushes leave it (kept
# aside and put back after).
on "mkdir -p $WEB_REPO && cd $WEB_REPO && git init -q . && git config user.email t@t && git config user.name t \
    && echo 'kept as it is' > kept.txt && echo 'first line' > mod.txt && git add -A && git commit -qm init \
    && echo 'second line, by an agent' >> mod.txt && printf 'hello web\n' > new.txt \
    && head -c 400000 /dev/zero | tr '\\0' 'x' | fold -w 99 > big.txt"
on "[ ! -f /root/.agentbox/projects.list ] || mv /root/.agentbox/projects.list /root/.agentbox/projects.list.web-kept"
at_exit "on '[ ! -f /root/.agentbox/projects.list.web-kept ] || mv -f /root/.agentbox/projects.list.web-kept /root/.agentbox/projects.list' 2>/dev/null"

# A service session (hidden from the page) keeps tmux up, so a global setting can shorten how
# long a first message waits for Claude: the dashboard's session inherits it.
on "tmux new-session -d -s svc-web-hold 'sleep 900' && tmux set-environment -g AGENTVIZ_READY_TIMEOUT 8"
mkdir -p "$W/webviz" && echo "AGENTVIZ_LOCAL_PORT=$WEB_PORT" > "$W/webviz/.agentbox.conf"
ab viz stop >/dev/null 2>&1 || true
setsid "$AB" -C "$W/webviz" viz --no-browser > "$W/web-viz.out" 2>&1 &
WEB_VIZ=$!
web_up() { [ "$(web_code GET /api/sessions 2>/dev/null)" = 200 ]; }
check "agentbox viz runs the dashboard, and the page answers here" web_until web_up
check "the page has the Agents view"  bash -c "python3 -B '$WEB_HTTP' $WEB_PORT GET / | grep -q 'id=\"mode-agents\"'"
check "…and its script the controls"  bash -c "python3 -B '$WEB_HTTP' $WEB_PORT GET /app.js | grep -q 'api/control/'"

echo "   -- the token, and requests from other sites"
check "the token file is made, private"  on "[ \$(stat -c %a /root/.agentbox/dashboard-token) = 600 ] && [ \$(tr -d '\\n' < /root/.agentbox/dashboard-token | wc -c) -ge 43 ]"
check "the page reads it, never cached"  bash -c "python3 -B '$WEB_HTTP' $WEB_PORT GET /api/token --headers | grep -qi '^Cache-Control: no-store'"
web_token_is_files() {
  [ "$(web_body GET /api/token | python3 -c 'import json, sys; print(json.load(sys.stdin)["token"])')" = "$(on "tr -d '\n' < /root/.agentbox/dashboard-token")" ]
}
check "…and the token is the file's"     web_token_is_files
START="{\"folder\":\"$P\",\"name\":\"web-x\"}"
check "a POST with no token: 403"         [ "$(web_code POST /api/control/start "$START")" = 403 ]
check "a wrong token: 403"                [ "$(web_code POST /api/control/start "$START" --token not-the-token-at-all-0123456789abcdefghijk)" = 403 ]
check "another site's page (Origin): 403" [ "$(web_post /api/control/start "$START" -H 'Origin: http://evil.example')" = 403 ]
check "an Origin of 'null': 403"          [ "$(web_post /api/control/start "$START" -H 'Origin: null')" = 403 ]
check "a form's body, not JSON: 403"      [ "$(web_post /api/control/start "folder=$P&name=web-x" -H 'Content-Type: application/x-www-form-urlencoded')" = 403 ]
check "a text/plain body (no preflight): 403" [ "$(web_post /api/control/start "$START" -H 'Content-Type: text/plain')" = 403 ]
check "…and none of those started anything" on "! tmux has-session -t =web-x 2>/dev/null"
check "OPTIONS (a preflight) is refused"  [ "$(web_code OPTIONS /api/control/start)" = 405 ]
check "another name in Host: 403"         [ "$(web_code GET /api/token -H 'Host: evil.example')" = 403 ]
check "--allow-host is off by default: a devtunnels name gets 403" \
  [ "$(web_code GET /api/control/sessions -H 'Host: abc123-7788.usw2.devtunnels.ms')" = 403 ]
check "a page on another local port (a dev server's, say), with the token: 403" \
  [ "$(web_post /api/control/end '{"name":"no-such-session"}' -H 'Origin: http://localhost:5173')" = 403 ]
check "…the same name and another port too" \
  [ "$(web_post /api/control/end '{"name":"no-such-session"}' -H 'Origin: http://127.0.0.1:5173')" = 403 ]
check "…while the dashboard's own page gets past those checks" \
  [ "$(web_post /api/control/end '{"name":"no-such-session"}' -H "Origin: http://127.0.0.1:$WEB_PORT")" = 404 ]

echo "   -- another user on the server"
# The dashboard runs as root here; the container's user 'agent' is someone else.
as_c() { docker exec -u agent "$NAME" python3 -B /tmp/web-http.py 7788 "$@"; }
check "another user's program asking for the token: 403" [ "$(as_c GET /api/token | head -1)" = 403 ]
check "…told why"                         bash -c "docker exec -u agent '$NAME' python3 -B /tmp/web-http.py 7788 GET /api/token | grep -q 'answers only to programs run by root'"
check "…nor does it see the sessions"     [ "$(as_c GET /api/sessions | head -1)" = 403 ]
check "…nor can it act with a token it was told" \
  [ "$(as_c POST /api/control/end '{"name":"no-such-session"}' --token "$(on "tr -d '\n' < /root/.agentbox/dashboard-token")" | head -1)" = 403 ]
check "root's own programs still get the token there" [ "$(docker exec "$NAME" python3 -B /tmp/web-http.py 7788 GET /api/token | head -1)" = 200 ]
check "the token file stays private to root" as_agent "! cat /root/.agentbox/dashboard-token 2>/dev/null"

echo "   -- where the dashboard can't tell who is asking (no /proc/net/tcp, as on a Mac)"
WEB_NP=$((VPORT + 7)); WEB_NPID=""
at_exit '[ -n "$WEB_NPID" ] && kill "$WEB_NPID"'
python3 -B -c "import sys; sys.path.insert(0, sys.argv[1]); import server; server.PROC_NET = '/nonexistent'; server.main(['--port', sys.argv[2]])" \
  "$(dirname "$AB")/viz" "$WEB_NP" > "$W/web-noproc.log" 2>&1 &
WEB_NPID=$!
web_np() { python3 -B "$WEB_HTTP" "$WEB_NP" "$@"; }
web_np_up() { [ "$(web_np GET /api/sessions 2>/dev/null | head -1)" = 200 ]; }
check "it starts (on this computer), and watching works" web_until web_np_up
check "…but it gives its token to no one" [ "$(web_np GET /api/token | head -1)" = 403 ]
web_np_off() {
  web_np GET /api/control/folders | tail -n +2 \
    | python3 -B -c 'import json, sys; d = json.load(sys.stdin); sys.exit(not (d["controls"] is False and "tell which user" in d["controls_error"]))'
}
check "…and the page is told its controls are off, and why" web_np_off
kill "$WEB_NPID" 2>/dev/null || true; wait "$WEB_NPID" 2>/dev/null || true; WEB_NPID=""

echo "   -- --allow-host, for VS Code's forwarded ports"
SRVPY=/root/.local/share/agentbox/viz/server.py
on "tmux new-session -d -s svc-web-allow \"python3 -B $SRVPY --port 7790 --allow-host '*.devtunnels.ms' > /tmp/allow.log 2>&1\""
in_c() { docker exec "$NAME" python3 -B /tmp/web-http.py 7790 "$@" | head -1; }      # inside the container
web_allow_up() { [ "$(in_c GET /api/sessions 2>/dev/null)" = 200 ]; }
check "a dashboard with --allow-host '*.devtunnels.ms' starts" web_until web_allow_up
check "…answers to a devtunnels name"    [ "$(in_c GET /api/control/sessions -H 'Host: abc123-7790.usw2.devtunnels.ms')" = 200 ]
check "…but not to other names"          [ "$(in_c GET /api/control/sessions -H 'Host: evil.example')" = 403 ]
check "…takes a POST from that page, with the token" \
  [ "$(in_c POST /api/control/end '{"name":"no-such-session"}' --token auto -H 'Host: abc123-7790.usw2.devtunnels.ms' -H 'Origin: https://abc123-7790.usw2.devtunnels.ms')" = 404 ]
check "…and still wants the token"       [ "$(in_c POST /api/control/end '{"name":"no-such-session"}' -H 'Host: abc123-7790.usw2.devtunnels.ms' -H 'Origin: https://abc123-7790.usw2.devtunnels.ms')" = 403 ]
on "tmux kill-session -t =svc-web-allow"
check "--allow-host '*' is refused (too broad)" on "timeout 5 python3 -B $SRVPY --port 7791 --allow-host '*' 2>&1 | grep -q 'too broad'"
check "…and so is AGENTVIZ_ALLOW_HOSTS='*.ms'" on "AGENTVIZ_ALLOW_HOSTS='*.ms' timeout 5 python3 -B $SRVPY --port 7791 2>&1 | grep -q 'too broad'"

echo "   -- folders"
check "no projects.list yet: the folders still answer" web_has "isinstance(d['folders'], list)" /api/control/folders
on "printf '%s\n' '$P' /nonexistent/web '$P' '$WEB_REPO' '$S' > /root/.agentbox/projects.list"
check "projects.list's folders, each once, only existing ones" \
  web_has "[f['path'] for f in d['folders'] if 'project' in f['sources']] == ['$P', '$WEB_REPO', '$S']" /api/control/folders
check "a folder that isn't a suggestion: refused" [ "$(web_post /api/control/start '{"folder":"/etc"}')" = 403 ]
check "…a relative one too"               [ "$(web_post /api/control/start '{"folder":"proj"}')" = 403 ]

echo "   -- a session: start, screen, messages, keys"
check "start web-a in the project, with a first message" \
  web_is /api/control/start "{\"folder\":\"$P\",\"name\":\"web-a\",\"message\":\"First task:\\nsay hello\"}" -H "Origin: http://127.0.0.1:$WEB_PORT"
check "it runs Claude there, as agentbox start does" web_got web-a "{\"started\": [\"--remote-control\"], \"cwd\": \"$P\"}"
check "the first message arrives whole, once Claude is ready" web_got web-a '{"message": "First task:\nsay hello"}'
check "…and the session says it was sent" \
  web_has "[s['first_message']['state'] for s in d['sessions'] if s['name'] == 'web-a'] == ['sent']" /api/control/sessions
check "listed with its folder, Claude running, ready" \
  web_has "any(s['name'] == 'web-a' and s['folder'] == '$P' and s['claude'] and s['status'] == 'ready' for s in d['sessions'])" /api/control/sessions
check "the dashboard's and service sessions aren't listed" \
  web_has "not any(s['name'] == 'agentviz' or s['name'].startswith('svc-') for s in d['sessions']) and d['hidden'] >= 2" /api/control/sessions
check "its screen"                        web_has "'fake claude --remote-control' in d['text'] and '❯' in d['text']" '/api/control/screen?name=web-a'
check "a session's screen needs an exact name" [ "$(web_code GET '/api/control/screen?name=web')" = 404 ]
check "a message"                         web_is /api/control/send '{"name":"web-a","text":"Run the tests."}'
check "…arrives"                          web_got web-a '{"message": "Run the tests."}'
check "a message of several lines"        web_is /api/control/send '{"name":"web-a","text":"line one\nline two\n  indented three"}'
check "…arrives as one message, lines and spaces kept" web_got web-a '{"message": "line one\nline two\n  indented three"}'
check "an escape character can't end the paste early" web_is /api/control/send '{"name":"web-a","text":"a\u001b[201~b"}'
check "…it's dropped, the rest arrives as one message" web_got web-a '{"message": "a[201~b"}'
check "Interrupt presses Esc"             web_is /api/control/interrupt '{"name":"web-a"}'
check "…Claude gets it"                   web_got web-a '{"key": "Escape"}'
check "a key from the list"               web_is /api/control/key '{"name":"web-a","key":"Down"}'
check "…arrives"                          web_got web-a '{"key": "Down"}'
check "a key not on the list: refused"    [ "$(web_post /api/control/key '{"name":"web-a","key":"C-c"}')" = 400 ]
check "an empty message: refused"         [ "$(web_post /api/control/send '{"name":"web-a","text":"  \n "}')" = 400 ]

echo "   -- names"
check "a bad name: refused"               [ "$(web_post /api/control/start "{\"folder\":\"$P\",\"name\":\"bad name!\"}")" = 400 ]
check "the dashboard's own name: refused" [ "$(web_post /api/control/start "{\"folder\":\"$P\",\"name\":\"agentviz\"}")" = 400 ]
check "a service's name: refused"         [ "$(web_post /api/control/start "{\"folder\":\"$P\",\"name\":\"svc-mine\"}")" = 400 ]
check "a name in use: refused"            [ "$(web_post /api/control/start "{\"folder\":\"$P\",\"name\":\"web-a\"}")" = 409 ]
check "no name: agent-1"                  bash -c "python3 -B '$WEB_HTTP' $WEB_PORT POST /api/control/start '{\"folder\":\"$WEB_REPO\"}' --token auto | tail -1 | grep -q '\"name\":\"agent-1\"'"
check "…started in that folder"           web_got agent-1 "{\"started\": [\"--remote-control\"], \"cwd\": \"$WEB_REPO\"}"
check "a service session can't be ended from here" [ "$(web_post /api/control/end '{"name":"svc-web-hold"}')" = 403 ]
check "…nor the dashboard's own"          [ "$(web_post /api/control/end '{"name":"agentviz"}')" = 403 ]

echo "   -- when Claude isn't ready, or isn't there"
on "echo noprompt > /root/fake-claude/mode"
check "start web-b, where Claude asks a question first" \
  web_is /api/control/start "{\"folder\":\"$P\",\"name\":\"web-b\",\"message\":\"do not type me\"}"
web_not_sent() { web_has "[s['first_message']['state'] for s in d['sessions'] if s['name'] == 'web-b'] == ['not-sent']" /api/control/sessions; }
sleep 8
check "the first message is given up after the wait, unsent" web_until web_not_sent
check "…nothing was typed into it"        [ "$(web_messages web-b)" = 0 ]
check "…and the screen doesn't show it"   web_has "'do not type me' not in d['text']" '/api/control/screen?name=web-b'
check "it reads as needing a look"        web_has "[s['status'] for s in d['sessions'] if s['name'] == 'web-b'] == ['question']" /api/control/sessions
check "a message while a question shows: refused" [ "$(web_post /api/control/send '{"name":"web-b","text":"hi"}')" = 409 ]
check "…and not typed"                    [ "$(web_messages web-b)" = 0 ]
on "rm -f /root/fake-claude/mode && tmux new-session -d -s web-shell -c '$P'"
check "a session with only a shell: listed, no Claude" \
  web_has "any(s['name'] == 'web-shell' and not s['claude'] and s['status'] == 'shell' for s in d['sessions'])" /api/control/sessions
check "…a message to it is refused (it would go to the shell)" [ "$(web_post /api/control/send '{"name":"web-shell","text":"echo hi"}')" = 409 ]
check "…and so is Interrupt"              [ "$(web_post /api/control/interrupt '{"name":"web-shell"}')" = 409 ]

echo "   -- ending"
check "End session"                       web_is /api/control/end '{"name":"web-a"}'
check "…it's gone from tmux"              on "! tmux has-session -t =web-a 2>/dev/null"
check "…and from the list"                web_has "'web-a' not in [s['name'] for s in d['sessions']]" /api/control/sessions
check "…its screen is a 404 now"          [ "$(web_code GET '/api/control/screen?name=web-a')" = 404 ]
check "ending it again: 404"              [ "$(web_post /api/control/end '{"name":"web-a"}')" = 404 ]

echo "   -- changes"
CH="/api/control/changes?folder=$WEB_REPO"
check "git status: the modified and the new files" \
  web_has "{f['path']: f['kind'] for f in d['files']} == {'mod.txt': 'modified', 'new.txt': 'untracked', 'big.txt': 'untracked'}" "$CH"
check "…the diff --stat"                  web_has "'mod.txt' in d['stat'] and '1 file changed' in d['stat']" "$CH"
check "…line counts"                      web_has "[(f['add'], f['rm']) for f in d['files'] if f['path'] == 'mod.txt'] == [(1, 0)]" "$CH"
check "a modified file's diff"            web_has "'+second line, by an agent' in d['text'] and not d['truncated']" "/api/control/diff?folder=$WEB_REPO&path=mod.txt"
check "a new file's diff, as a new file"  web_has "'new file mode' in d['text'] and '+hello web' in d['text']" "/api/control/diff?folder=$WEB_REPO&path=new.txt"
check "a big new file's diff is cut at 300 KB, and says so" \
  web_has "d['truncated'] and d['bytes'] <= 300 * 1024 and len(d['text'].encode()) <= 300 * 1024" "/api/control/diff?folder=$WEB_REPO&path=big.txt"
check "a file git status doesn't list: refused" [ "$(web_code GET "/api/control/diff?folder=$WEB_REPO&path=kept.txt")" = 403 ]
check "…nor a path outside"               [ "$(web_code GET "/api/control/diff?folder=$WEB_REPO&path=../../etc/passwd")" = 403 ]
check "changes in a folder that isn't a suggestion: refused" [ "$(web_code GET '/api/control/changes?folder=/etc')" = 403 ]
check "a folder that isn't a git repository says so" web_has "d['repo'] is None and 'not in a git repository' in d['error']" "/api/control/changes?folder=$S"
check "the project's own changes, as pushed" web_has "d['repo'] == '$P' and isinstance(d['files'], list)" "/api/control/changes?folder=$P"
check "the changes view wrote nothing in the repo" on "cd $WEB_REPO && [ ! -e .git/index.lock ] && git status --porcelain | grep -c . | grep -qx 3"

# Leave the server as this part found it: no sessions, no dashboard, the core's fake Claude.
for s in agent-1 web-b web-shell svc-web-hold; do on "tmux kill-session -t =$s 2>/dev/null || true"; done
kill -TERM -- -"$WEB_VIZ" 2>/dev/null || true; wait "$WEB_VIZ" 2>/dev/null || true; WEB_VIZ=""
ab viz stop >/dev/null 2>&1 || true
on "mv -f /root/.local/bin/claude.core-fake /root/.local/bin/claude && rm -rf /root/fake-claude $WEB_REPO /root/.agentbox/projects.list \
    && { [ ! -f /root/.agentbox/projects.list.web-kept ] || mv -f /root/.agentbox/projects.list.web-kept /root/.agentbox/projects.list; }"
check "nothing of this part left running there" on "! tmux ls 2>/dev/null | grep -q ."
