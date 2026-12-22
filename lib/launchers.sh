#!/usr/bin/env bash
# Put the agentbox, agentviz and workflows commands in a bin folder, pointing at an agentbox
# copy. install.sh runs it on your computer; agentbox setup and agentbox viz update run it on
# the server.
#
#   bash lib/launchers.sh AGENTBOX_DIR BIN_DIR
#
# agentbox is a symlink to the script, replaced every time (as install.sh always did).
# agentviz and workflows are small wrappers, marked "# Installed by agentbox" so a later run
# knows them as its own. A file of either name that isn't ours is left alone, so this never
# replaces someone else's program; the old agentviz installer's launchers are replaced.
# Plain enough for macOS's bash 3.2, which install.sh may run under.
set -euo pipefail
DIR="${1:?the agentbox folder}"; BIN="${2:?the bin folder}"
MARK='# Installed by agentbox'
OLD_MARK='# Installed by agentviz/install.sh'

[ -f "$DIR/agentbox" ] && [ -f "$DIR/viz/server.py" ] && [ -f "$DIR/viz/workflows" ] \
  || { echo "launchers: $DIR is not a whole agentbox copy (agentbox, viz/server.py, viz/workflows)." >&2; exit 1; }
mkdir -p "$BIN"
[ -x "$DIR/agentbox" ] || chmod 755 "$DIR/agentbox"
ln -sfn "$DIR/agentbox" "$BIN/agentbox"

ours() { [ ! -e "$1" ] && [ ! -L "$1" ] || grep -qsxF -e "$MARK" -e "$OLD_MARK" "$1"; }
made=agentbox skipped=""
for name in agentviz workflows; do
  target="$DIR/viz/server.py"; [ "$name" = workflows ] && target="$DIR/viz/workflows"
  if ! ours "$BIN/$name"; then skipped="$skipped $name"; continue; fi
  # -B: never write __pycache__ beside the code. A temp file then mv, so a running copy of
  # the old launcher is never read half-written.
  printf '#!/usr/bin/env bash\n%s\n# The %s dashboard bundled with agentbox; replaced when agentbox updates.\nexec python3 -B %q "$@"\n' \
    "$MARK" "$name" "$target" > "$BIN/.$name.agentbox-new"
  chmod 755 "$BIN/.$name.agentbox-new"
  mv -f "$BIN/.$name.agentbox-new" "$BIN/$name"
  made="$made $name"
done

echo "   installed in $BIN: $made"
for name in $skipped; do
  if [ "$name" = agentviz ]; then how="agentbox viz --here"; else how="agentbox watch --here"; fi
  echo "   left $BIN/$name alone: it is another program. '$how' runs the dashboard instead."
done
if ! command -v python3 >/dev/null; then
  echo "   note: the dashboard needs Python 3.12 or later, and python3 isn't installed here."
elif ! python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 12) else 1)'; then
  echo "   note: the dashboard needs Python 3.12 or later, and python3 here is $(python3 -c 'import platform; print(platform.python_version())')."
fi
exit 0
