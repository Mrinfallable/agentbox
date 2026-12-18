#!/usr/bin/env bash
# Runs on the server (from `agentbox push`): rebuilds the Python venvs and node_modules whose
# package lists changed since the last push. Each argument is one job:
#   venv|<venv dir>|<pip freeze file>|<python version>
#   node|<folder with package.json>||
# A failed job is reported and the others still run.
set -uo pipefail
failed=0
for spec in "$@"; do
  IFS='|' read -r kind dir req pyver <<< "$spec"
  case "$kind" in
    venv)
      want="$( { echo "$pyver"; cat "$req"; } | sha256sum | cut -c1-16)"
      if [ "$(cat "$dir/.agentbox-hash" 2>/dev/null)" = "$want" ]; then echo "   venv $dir: up to date"; continue; fi
      py="python$pyver"
      if ! command -v "$py" >/dev/null; then
        py=python3; echo "   (python$pyver isn't installed on the server; using $(python3 -V))"
      fi
      echo "   venv $dir: building"
      # Editable installs and local-file packages can't be rebuilt from the list here.
      grep -vE '^[[:space:]]*(-e[[:space:]]|#)| @ file:' "$req" > "$req.server" || true
      if "$py" -m venv --clear "$dir" && "$dir/bin/python" -m pip install -q --upgrade pip \
         && { [ ! -s "$req.server" ] || "$dir/bin/python" -m pip install -q -r "$req.server"; }; then
        echo "$want" > "$dir/.agentbox-hash"
      else
        echo "   venv $dir: FAILED (see above)"; failed=1
      fi
      ;;
    node)
      lock=""
      for f in package-lock.json npm-shrinkwrap.json pnpm-lock.yaml yarn.lock; do
        [ -f "$dir/$f" ] && { lock="$f"; break; }
      done
      if [ -z "$lock" ]; then echo "   $dir: no lock file, so node_modules was not built"; continue; fi
      command -v node >/dev/null || { echo "   $dir: Node.js isn't installed on the server (NODE_MAJOR=none?)"; failed=1; continue; }
      want="$( { node -v; cat "$dir/$lock"; } | sha256sum | cut -c1-16)"
      if [ "$(cat "$dir/node_modules/.agentbox-hash" 2>/dev/null)" = "$want" ]; then echo "   node_modules in $dir: up to date"; continue; fi
      echo "   node_modules in $dir: installing from $lock"
      case "$lock" in
        pnpm-lock.yaml) cmd=(corepack pnpm install --frozen-lockfile) ;;
        yarn.lock)      cmd=(corepack yarn install --frozen-lockfile) ;;
        *)              cmd=(npm ci --no-audit --no-fund --loglevel=error) ;;
      esac
      if (cd "$dir" && "${cmd[@]}"); then
        echo "$want" > "$dir/node_modules/.agentbox-hash"
      else
        echo "   node_modules in $dir: FAILED (see above)"; failed=1
      fi
      ;;
  esac
done
[ "$failed" = 0 ] && echo "   ready" || echo "   some builds failed; agents can still work, but fix these before relying on them"
exit 0
