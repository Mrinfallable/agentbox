#!/usr/bin/env bash
# Runs on the server (from `agentbox setup`): installs what agents need. Safe to run again.
# Needs Debian or Ubuntu, and root or passwordless sudo. Settings come from the environment:
#   NODE_MAJOR      Node.js major version, or "none"            (default 22)
#   INSTALL_CHROME  yes/no: Google Chrome, for headless browsing (default yes; x86-64 only)
#   INSTALL_DOCKER  yes/no: Docker, ports published on 127.0.0.1 only (default yes)
#   FIREWALL        yes/no: ufw, allowing only SSH_PORT         (default yes)
#   SSH_PORT        the port you connect on                     (default 22)
#   TIMEZONE        e.g. Europe/Berlin; empty leaves it          (default empty)
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
NODE_MAJOR="${NODE_MAJOR:-22}"; INSTALL_CHROME="${INSTALL_CHROME:-yes}"; INSTALL_DOCKER="${INSTALL_DOCKER:-yes}"
FIREWALL="${FIREWALL:-yes}"; SSH_PORT="${SSH_PORT:-22}"; TIMEZONE="${TIMEZONE:-}"

[ -f /etc/debian_version ] || { echo "agentbox setup supports Debian and Ubuntu servers only." >&2; exit 1; }
if [ "$(id -u)" = 0 ]; then SUDO=""; else
  sudo -n true 2>/dev/null || { echo "this user needs passwordless sudo (or connect as root)." >&2; exit 1; }
  SUDO="sudo -n"
fi
apt() { $SUDO env DEBIAN_FRONTEND=noninteractive apt-get "$@"; }

echo "== packages"
apt update -q >/dev/null
apt install -y -q git rsync tmux jq curl ca-certificates gnupg build-essential sqlite3 \
  python3 python3-venv python3-dev python3-pip unzip cron >/dev/null

echo "== cron: it starts your services (agentbox services) again after the server restarts"
$SUDO systemctl enable --now cron >/dev/null 2>&1 || echo "   (couldn't turn cron on with systemctl; services won't come back by themselves after a restart)"

if [ "$NODE_MAJOR" != none ]; then
  echo "== Node.js $NODE_MAJOR"
  if ! node -v 2>/dev/null | grep -q "^v$NODE_MAJOR\."; then
    curl -fsSL "https://deb.nodesource.com/setup_$NODE_MAJOR.x" | $SUDO bash - >/dev/null
    apt install -y -q nodejs >/dev/null
  fi
  node -v
fi

if [ "$INSTALL_CHROME" = yes ]; then
  echo "== Google Chrome (headless browsing and screenshots)"
  if [ "$(dpkg --print-architecture)" != amd64 ]; then
    echo "   skipped: Google Chrome is built for x86-64 only; this server is $(dpkg --print-architecture)"
  elif ! command -v google-chrome >/dev/null; then
    curl -fsSL -o /tmp/agentbox-chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
    apt install -y -q /tmp/agentbox-chrome.deb >/dev/null
    rm -f /tmp/agentbox-chrome.deb
  fi
  command -v google-chrome >/dev/null && google-chrome --version || true
fi

if [ "$INSTALL_DOCKER" = yes ]; then
  echo "== Docker, publishing ports on 127.0.0.1 only (Docker's own rules would bypass the firewall)"
  command -v docker >/dev/null || apt install -y -q docker.io >/dev/null
  $SUDO mkdir -p /etc/docker
  if [ ! -f /etc/docker/daemon.json ]; then
    echo '{"ip": "127.0.0.1"}' | $SUDO tee /etc/docker/daemon.json >/dev/null
    $SUDO systemctl restart docker || true
  fi
  $SUDO systemctl enable --now docker >/dev/null 2>&1 || true
  [ "$(id -u)" = 0 ] || $SUDO usermod -aG docker "$(id -un)"
  docker --version 2>/dev/null || $SUDO docker --version
fi

if [ "$FIREWALL" = yes ]; then
  echo "== firewall: only SSH (port $SSH_PORT) comes in"
  command -v ufw >/dev/null || apt install -y -q ufw >/dev/null
  $SUDO ufw allow "$SSH_PORT/tcp" >/dev/null
  $SUDO ufw --force enable >/dev/null
  $SUDO ufw status | head -6
fi

echo "== swap (8 GB, if the server has under 16 GB of memory, no swap and room on disk)"
mem_gb=$(awk '/MemTotal/{print int($2/1048576)}' /proc/meminfo)
free_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
if [ "$mem_gb" -lt 16 ] && [ -z "$(swapon --show --noheadings)" ] && [ "$free_gb" -ge 40 ]; then
  $SUDO fallocate -l 8G /swapfile && $SUDO chmod 600 /swapfile && $SUDO mkswap /swapfile >/dev/null && $SUDO swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | $SUDO tee -a /etc/fstab >/dev/null
fi
free -h | head -3

if [ -n "$TIMEZONE" ]; then
  echo "== time zone: $TIMEZONE"
  $SUDO timedatectl set-timezone "$TIMEZONE" || echo "   (couldn't set it)"
fi

echo "== Claude Code (the native installer; it keeps itself updated)"
export PATH="$HOME/.local/bin:$PATH"
command -v claude >/dev/null || curl -fsSL https://claude.ai/install.sh | bash
claude --version

# >>> path: ~/.local/bin (claude, agentbox, code) for every shell, also 'ssh server agentbox status'
# and 'bash -lc ...'. Those read ~/.bashrc (login shells through ~/.profile), whose first lines
# stop for any shell that isn't interactive, so the line goes at the very top.
echo "== ~/.local/bin on the PATH, at the top of ~/.bashrc"
path_line='case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac  # agentbox'
if ! grep -qsxF "$path_line" "$HOME/.bashrc"; then
  # Written back through the old file, so a symlinked ~/.bashrc (dotfiles) stays a symlink.
  { printf '%s\n' "$path_line"; cat "$HOME/.bashrc" 2>/dev/null || true; } > "$HOME/.bashrc.agentbox-new"
  cat "$HOME/.bashrc.agentbox-new" > "$HOME/.bashrc" && rm -f "$HOME/.bashrc.agentbox-new"
fi
# <<< path

echo "== tmux: long scrollback"
grep -qs 'history-limit' "$HOME/.tmux.conf" || echo 'set -g history-limit 50000' >> "$HOME/.tmux.conf"

mkdir -p "$HOME/.agentbox"
echo "== server ready"
