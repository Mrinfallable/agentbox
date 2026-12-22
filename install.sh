#!/usr/bin/env bash
# Install agentbox for this user.
#
#   curl -fsSL https://raw.githubusercontent.com/Mrinfallable/agentbox/main/install.sh | bash
#   or, from a clone:  ./install.sh
#
# Puts an `agentbox` command in ~/.local/bin (override with AGENTBOX_BIN), and next to it
# `agentviz` and `workflows`, the dashboard that comes with agentbox (only where no other
# program has those names). Run from a clone, they point at that clone; otherwise the repo is
# cloned to ~/.local/share/agentbox first.
set -euo pipefail

REPO="${AGENTBOX_REPO:-https://github.com/Mrinfallable/agentbox.git}"
BIN="${AGENTBOX_BIN:-$HOME/.local/bin}"
DIR="${AGENTBOX_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/agentbox}"

die() { echo "install: $*" >&2; exit 1; }
for c in ssh rsync python3 git; do command -v "$c" >/dev/null || die "agentbox needs $c."; done
v="$(rsync --version 2>/dev/null || true)"
[[ "${v%%$'\n'*}" =~ ^rsync\ +version\ +v?([0-9]+) ]] && [ "${BASH_REMATCH[1]}" -ge 3 ] \
  || die "agentbox needs GNU rsync 3 or later (macOS: brew install rsync)."
bash_ok='[ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 4 ]; }'
env bash -c "$bash_ok" || echo "Note: agentbox needs bash 4.4 or later first on your PATH (macOS: brew install bash)."

src="${BASH_SOURCE[0]:-}"
if [ -n "$src" ] && [ -f "$(dirname "$src")/agentbox" ] && [ -d "$(dirname "$src")/lib" ]; then
  DIR="$(cd "$(dirname "$src")" && pwd)"
  echo "Using this clone: $DIR"
elif [ -d "$DIR/.git" ]; then
  echo "Updating $DIR"; git -C "$DIR" pull --ff-only --quiet
else
  echo "Downloading to $DIR"; git clone --quiet --depth 1 "$REPO" "$DIR"
fi

bash "$DIR/lib/launchers.sh" "$DIR" "$BIN"
case ":$PATH:" in
  *":$BIN:"*) ;;
  *) echo "Add $BIN to your PATH, e.g.: echo 'export PATH=\"$BIN:\$PATH\"' >> ~/.bashrc" ;;
esac
echo "Next, in your project's folder: agentbox init"
echo "To watch the agents on this computer: agentbox viz --here (browser) or agentbox watch --here (terminal)."
