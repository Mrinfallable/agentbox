# A safer push, where the project lives (agentbox home), and agentbox on the server itself.
# Uses no local ports. Leaves the project as it found it: home on the laptop, nothing
# running, nothing waiting to be pulled.
RB="/root/.agentbox/backups/$KEY"                     # the server's backups for this project
ST="$HOME/.local/state/agentbox/$KEY"                 # this computer's records for it
sync_fails() { local out="$1"; shift; ! "$@" > "$out" 2>&1; }      # a command that must refuse
sync_srv() {  # agentbox on the server itself, in a login shell in the project there
  docker exec "$NAME" bash -lc "export PATH=\"\$HOME/.local/bin:\$PATH\"; cd $(printf %q "$P") && $1"
}

echo "-- push: what the server changes by design doesn't block it"
echo "sync one" > sync-a.txt; echo "sync two" > sync-b.txt
ab push > "$W/sync-push0.out"
check "a push with nothing changed on the server goes ahead" on "grep -qx 'sync one' $P/sync-a.txt"
on "echo SERVER_ONLY=1 >> $P/.env && echo 'server upload' > $P/media/upload.bin \
    && python3 -c \"import sqlite3; c = sqlite3.connect('$P/data/app.sqlite3'); c.execute('insert into t values (99)'); c.commit()\""
check "server edits to the env file, database and NO_PULL files don't block a push" \
  bash -c "'$AB' -C '$P' push > '$W/sync-push1.out' 2>&1"
check "…the env file edited there is saved before it's replaced" on "grep -qs SERVER_ONLY $RB/*$P/.env"
check "…and the push says so"         grep -q "edited there since the last push" "$W/sync-push1.out"
check "…and the env file is the laptop's again" on "! grep -q SERVER_ONLY $P/.env && grep -q KEEP=1 $P/.env"

echo "-- push: edits on the server with no session"
# The test server has no git, so the branch made there is written as 'git branch' writes it.
SHA="$(git rev-parse HEAD)"
on "cd $P && echo 'edited on the server' > sync-a.txt && rm sync-b.txt && mkdir made-there \
    && for i in \$(seq -w 1 25); do echo \$i > made-there/f\$i.txt; done \
    && echo $SHA > .git/refs/heads/made-on-server \
    && python3 -c \"import sqlite3; c = sqlite3.connect('data/app.sqlite3'); c.execute('insert into t values (77)'); c.commit()\""
check "push refuses"                   sync_fails "$W/sync-refused.out" ab push
[ "${E2E_SHOW:-}" = 1 ] && sed 's/^/      | /' "$W/sync-refused.out"
check "…and lists the edited file"     grep -Eq '^ +changed +sync-a\.txt$' "$W/sync-refused.out"
check "…the removed one"               grep -Eq '^ +removed +sync-b\.txt$' "$W/sync-refused.out"
check "…the first 20 with a count"     bash -c "[ \$(grep -Ec '^ +(changed|removed|new) +[^ ]+\$' '$W/sync-refused.out') = 20 ] && grep -q '… and 7 more' '$W/sync-refused.out' && grep -q '1 changed, 1 removed, 25 new' '$W/sync-refused.out'"
check "…the branch made there"         grep -Eq '^ +new +branch made-on-server$' "$W/sync-refused.out"
check "…and says what to do"           grep -q "agentbox pull --apply" "$W/sync-refused.out"
check "…and how a commit made there comes back (a pull doesn't bring it)" grep -q "push the server's commits to your git host" "$W/sync-refused.out"
check "…and sent nothing"              on "grep -qx 'edited on the server' $P/sync-a.txt && [ ! -e $P/sync-b.txt ]"

ab push --force > "$W/sync-force.out"
[ "${E2E_SHOW:-}" = 1 ] && sed 's/^/      | /' "$W/sync-force.out"
check "push --force replaces the server's copy" \
  on "grep -qx 'sync one' $P/sync-a.txt && [ -f $P/sync-b.txt ] && [ ! -e $P/made-there ] && [ ! -e $P/.git/refs/heads/made-on-server ]"
check "…after saving what it replaced in ~/.agentbox/backups/<project>/<time>/" \
  on "grep -qx 'edited on the server' $RB/*$P/sync-a.txt && ls $RB/*$P/made-there/f25.txt $RB/*$P/.git/refs/heads/made-on-server >/dev/null"
check "…the server's database too"     on "ls $RB/*$P/data/app.sqlite3 | xargs -I{} python3 -c \"import sqlite3, sys; sys.exit(sqlite3.connect('{}').execute('select count(*) from t where x = 77').fetchone()[0] != 1)\""
check "…privately"                     on "[ \$(stat -c %a /root/.agentbox/backups) = 700 ]"
check "…and says where"                grep -q "Saved first: .* in ~/.agentbox/backups/$KEY/" "$W/sync-force.out"
check "a push after that goes ahead"   bash -c "'$AB' -C '$P' push > /dev/null 2>&1"

F="$W/fresh"; mkdir -p "$F" && echo fresh > "$F/f.txt"
on "mkdir -p $F && echo 'already there' > $F/old.txt"
check "a first push is as before: no check, the folder made like this one" \
  bash -c "'$AB' -C '$F' push > '$W/sync-fresh.out' 2>&1"
check "…files arrive, and what wasn't here is gone" on "[ -f $F/f.txt ] && [ ! -e $F/old.txt ]"
check "projects.list has the project once, after many pushes" \
  on "[ \$(grep -cxF $P /root/.agentbox/projects.list) = 1 ] && grep -qxF $F /root/.agentbox/projects.list"

echo "-- home: the server"
check "home says laptop to start with" bash -c "'$AB' -C '$P' home | grep -q '^home: laptop'"
echo "not pushed yet" > sync-c.txt
check "home server refuses while this computer has changes not pushed" sync_fails "$W/sync-home1.out" ab home server
check "…and names them"                grep -Eq '^ +new +sync-c\.txt$' "$W/sync-home1.out"
rm sync-c.txt
on "echo 'made there' > $P/sync-d.txt"
check "home server refuses while the server has changes not pulled" sync_fails "$W/sync-home2.out" ab home server
check "…and says to pull them"         grep -q "agentbox pull --apply" "$W/sync-home2.out"
on "rm $P/sync-d.txt"
ab home server > "$W/sync-home3.out"
check "home server: recorded here and on the server" \
  bash -c "[ -f '$ST/home-server' ] && docker exec '$NAME' test -f '/root/.agentbox/home-$KEY'"
check "home shows it"                  bash -c "'$AB' -C '$P' home | grep -q '^home: server (since '"
check "status shows it"                bash -c "'$AB' -C '$P' status | grep -q '^home: server (since '"
mv "$ST/home-server" "$W/sync-home-rec"               # as if another computer had moved it
check "home set from another computer: home says so" \
  bash -c "'$AB' -C '$P' home | grep -q '^home: server (since .*, set from another computer)'"
check "…and push refuses here too"     sync_fails "$W/sync-home-other.out" ab push
check "…saying why"                    grep -q "home is the server" "$W/sync-home-other.out"
mv "$W/sync-home-rec" "$ST/home-server"
echo "edited on the laptop meanwhile" > sync-a.txt
check "push refuses: the work happens on the server now" sync_fails "$W/sync-home-push.out" ab push
check "…and says why"                  grep -q "home is the server" "$W/sync-home-push.out"
check "…and sent nothing"              on "grep -qx 'sync one' $P/sync-a.txt"

on "cd $P && echo 'the server version, longer' > sync-a.txt && echo 'new there' > sync-e.txt"
ab pull > "$W/sync-home-plan.out"
check "pull shows the laptop's edit will be replaced" \
  bash -c "sed -n \"/the server's version wins/,\\\$p\" '$W/sync-home-plan.out' | grep -q sync-a.txt"
check "pull --apply brings the server's copy, no --force needed" bash -c "'$AB' -C '$P' pull --apply > '$W/sync-home-pull.out' 2>&1"
check "…the server's version won"     grep -qx 'the server version, longer' sync-a.txt
check "…its new file came"            test -f sync-e.txt
HBK="$(ls -dt "$ST"/backups/pull-* | head -1)"
check "…the replaced local file is in the local backup" grep -qx 'edited on the laptop meanwhile' "$HBK/$(printf '%s' "$P" | sed 's/[^A-Za-z0-9]/_/g')/sync-a.txt"

echo "-- home: another computer, with no record of this project"
SO="$W/sync-other-state"                              # its records: none
check "home laptop from it: refused, before anything changes" \
  sync_fails "$W/sync-other1.out" env AGENTBOX_STATE="$SO" "$AB" -C "$P" home laptop
check "…saying it has no record, and to pull first" \
  bash -c "grep -q 'no record of a push or pull' '$W/sync-other1.out' && grep -q 'agentbox pull --apply' '$W/sync-other1.out'"
check "…and the server is still home"  docker exec "$NAME" test -f "/root/.agentbox/home-$KEY"

echo "-- home: a commit and database rows made on the server come with a pull"
# A commit made on the server (it has no git: the object and the branch are put there as git
# would leave them), and rows its dev server added to the database.
SBR="$(git symbolic-ref --short HEAD)"; SHA0="$(git rev-parse HEAD)"
SHA2="$(git commit-tree "HEAD^{tree}" -p HEAD -m 'made on the server')"
SOBJ=".git/objects/${SHA2:0:2}/${SHA2:2}"
on "mkdir -p $P/.git/objects/${SHA2:0:2}"
docker cp "$P/$SOBJ" "$NAME:$P/$SOBJ" >/dev/null
rm -f -- "$P/$SOBJ"                                   # only the server has the commit now
on "echo $SHA2 > $P/.git/refs/heads/$SBR \
    && python3 -c \"import sqlite3; c = sqlite3.connect('$P/data/app.sqlite3'); c.executemany('insert into t values (?)', [(1000 + i,) for i in range(1000)]); c.commit()\""
rows() { python3 -c "import sqlite3, sys; print(sqlite3.connect(sys.argv[1]).execute('select count(*) from t').fetchone()[0])" "$1"; }
sync_at() { [ "$(git -C "$P" rev-parse HEAD)" = "$1" ] && [ "$(rows "$P/data/app.sqlite3")" = "$2" ]; }   # HEAD, rows
SROWS="$(rows "$P/data/app.sqlite3")"
check "home laptop refuses while the server has work this computer hasn't" sync_fails "$W/sync-hl1.out" ab home laptop
check "…naming the branch the commit moved"  grep -Eq "^ +moved +branch $SBR\$" "$W/sync-hl1.out"
check "…and the database"                    grep -q "^    $P/data/app.sqlite3\$" "$W/sync-hl1.out"
check "…and saying to pull first"            grep -q "agentbox pull --apply" "$W/sync-hl1.out"
check "…and the server is still home"        docker exec "$NAME" test -f "/root/.agentbox/home-$KEY"
ab pull > "$W/sync-hl-plan.out"
check "pull, while the server is home, shows its branch will come" grep -Eq "^ +moved +branch $SBR\$" "$W/sync-hl-plan.out"
check "…and its databases"                   grep -q 'databases (SQLITE_DBS)' "$W/sync-hl-plan.out"
ab pull --apply > "$W/sync-hl-pull.out"
check "pull --apply brings the commit, and the database with the server's rows" sync_at "$SHA2" $((SROWS + 1000))
check "…the commit itself, not only the branch" git -C "$P" cat-file -e "$SHA2"
HBK2="$(ls -dt "$ST"/backups/pull-* | head -1)"
check "…yours kept in the backup"            [ "$(rows "$HBK2/databases$P/data/app.sqlite3")" = "$SROWS" ]
bash "$HBK2/rollback.sh" >/dev/null
check "its rollback puts back the branch and the database" sync_at "$SHA0" "$SROWS"
ab pull --apply > /dev/null
check "pull --apply again: the commit and the rows are here" sync_at "$SHA2" $((SROWS + 1000))

echo "-- home: back to the laptop"
ab home laptop > "$W/sync-home-back.out"
check "home laptop: both records gone" \
  bash -c "[ ! -e '$ST/home-server' ] && docker exec '$NAME' test ! -e '/root/.agentbox/home-$KEY'"
check "home says laptop"               bash -c "'$AB' -C '$P' home | grep -q '^home: laptop'"
check "push works again"               bash -c "'$AB' -C '$P' push > /dev/null 2>&1"
check "…and keeps the server's commit and database rows (this computer has them now)" \
  on "[ \"\$(cat $P/.git/refs/heads/$SBR)\" = $SHA2 ] && python3 -c \"import sqlite3, sys; sys.exit(sqlite3.connect('$P/data/app.sqlite3').execute('select count(*) from t').fetchone()[0] != $((SROWS + 1000)))\""
echo "edited on the other computer" > sync-a.txt
check "a push from the other computer, now the server isn't home: refused too" \
  sync_fails "$W/sync-other2.out" env AGENTBOX_STATE="$SO" "$AB" -C "$P" push
check "…as the server has the project already" grep -q "the server already has $P" "$W/sync-other2.out"
check "…saying how to get going"       grep -q "agentbox pull --apply --force" "$W/sync-other2.out"
check "…and sending nothing"           on "! grep -q 'edited on the other computer' $P/sync-a.txt"
[ ! -d "$SO" ] || rm -rf -- "$SO"
ab push > /dev/null                                   # from this computer, with its records: as usual
on "echo 'one more server edit' > $P/sync-e.txt"
check "…and checks the server again"   sync_fails "$W/sync-again.out" ab push
check "…naming the edit"               grep -Eq '^ +changed +sync-e\.txt$' "$W/sync-again.out"
ab pull --apply >/dev/null
check "after a pull, push goes ahead"  bash -c "'$AB' -C '$P' push > /dev/null 2>&1"

echo "-- agentbox on the server itself"
sync_srv 'agentbox status' > "$W/sync-srv-status.out" 2>&1
check "status works there"             bash -c "grep -q '^home: laptop' '$W/sync-srv-status.out' && grep -q '^Server time' '$W/sync-srv-status.out'"
sync_srv 'agentbox start' > "$W/sync-srv-start.out" 2>&1
check "start works there"              on "tmux has-session -t proj"
check "status there shows the session" bash -c "$(declare -f sync_srv); NAME='$NAME' P='$P'; sync_srv 'agentbox status' | grep -q 'fake claude --remote-control'"
if command -v script >/dev/null; then                  # attach needs a terminal: Ctrl-b d leaves it
  { sleep 4; printf '\002d'; sleep 2; } | script -qfec "docker exec -it '$NAME' bash -lc 'export PATH=\"\$HOME/.local/bin:\$PATH\"; cd $P && agentbox attach'" /dev/null > "$W/sync-srv-attach.out" 2>&1 || true
  check "attach works there"           grep -q 'detached' "$W/sync-srv-attach.out"
  check "…and leaves the session running" on "tmux has-session -t proj"
fi
sync_srv 'echo y | agentbox stop' > "$W/sync-srv-stop.out" 2>&1
check "stop works there"               on "! tmux has-session -t proj 2>/dev/null"
for c in push pull setup "home server" login init ssh "tunnel 5173" vscode; do
  check "'agentbox $c' there says it's run from the laptop" \
    bash -c "$(declare -f sync_srv); NAME='$NAME' P='$P'; ! sync_srv 'agentbox $c' > '$W/sync-srv-${c%% *}.out' 2>&1 && grep -q \"'agentbox ${c%% *}' is run from your laptop\" '$W/sync-srv-${c%% *}.out'"
done
check "a folder that isn't a pushed project: as before" \
  bash -c "docker exec '$NAME' bash -lc 'export PATH=\"\$HOME/.local/bin:\$PATH\"; cd /tmp && agentbox push' 2>&1 | grep -q 'no server set'"
ab pull --apply >/dev/null                             # the session there marked results to pull
check "back where the part started: push goes ahead" bash -c "'$AB' -C '$P' push > /dev/null 2>&1"
