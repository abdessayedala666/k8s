#!/usr/bin/env bash
# Prepare the WSL2 controller: Python venv with Ansible, required collections,
# and the dedicated homelab SSH key pair. Safe to re-run (idempotent).
# Needs no sudo.
#
# Usage: scripts/setup-controller.sh

set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANSIBLE_VENV="${ANSIBLE_VENV:-$HOME/.venvs/ansible-homelab}"
KEY="$HOME/.ssh/k8s-homelab_ed25519"

log() { printf '\033[1;34m[homelab]\033[0m %s\n' "$*"; }

grep -qi microsoft /proc/version || { echo "This must run inside WSL2." >&2; exit 1; }

if [[ ! -x "$ANSIBLE_VENV/bin/ansible" ]]; then
  log "Creating Python venv at $ANSIBLE_VENV"
  python3 -m venv "$ANSIBLE_VENV"
fi
log "Installing/updating Python requirements"
"$ANSIBLE_VENV/bin/pip" install --quiet --upgrade pip
"$ANSIBLE_VENV/bin/pip" install --quiet -r "$PROJECT_DIR/requirements.txt"

log "Installing Ansible collections"
"$ANSIBLE_VENV/bin/ansible-galaxy" collection install -r "$PROJECT_DIR/requirements.yml" >/dev/null

if [[ ! -f "$KEY" ]]; then
  log "Generating dedicated SSH key $KEY (ed25519, no passphrase — used for automation)"
  install -d -m 700 "$HOME/.ssh"
  ssh-keygen -q -t ed25519 -N '' -C "k8s-homelab@$(hostname)" -f "$KEY"
else
  log "SSH key $KEY already exists — keeping it"
fi
touch "$HOME/.ssh/k8s-homelab_known_hosts"; chmod 600 "$HOME/.ssh/k8s-homelab_known_hosts"

[[ -x "/mnt/c/Program Files/VMware/VMware Workstation/vmrun.exe" ]] \
  && log "vmrun.exe found" || echo "WARNING: vmrun.exe not found — check vmrun_path in group_vars/all.yml" >&2

"$ANSIBLE_VENV/bin/ansible" --version | head -1
log "Done. Activate with:  source $ANSIBLE_VENV/bin/activate"
