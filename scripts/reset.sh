#!/usr/bin/env bash
# DESTRUCTIVE: wipe the Kubernetes cluster and the Kubernetes preparation from
# every node (see playbooks/reset.yml for exactly what is removed and kept).
# Rebuild afterwards with: scripts/deploy.sh
#
# Usage: scripts/reset.sh [--yes]

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck disable=SC1091
source "${ANSIBLE_VENV:-$HOME/.venvs/ansible-homelab}/bin/activate"

if [[ "${1:-}" != "--yes" ]]; then
  echo "This will DESTROY the Kubernetes cluster on master, worker1 and worker2"
  echo "(VMs, users, SSH keys and static IPs are kept)."
  read -r -p "Type 'reset' to continue: " answer
  [[ "$answer" == "reset" ]] || { echo "Aborted."; exit 1; }
fi

mkdir -p logs
log="logs/reset-$(date +%Y%m%d-%H%M%S).log"
echo "[homelab] Reset — log: $log"
ANSIBLE_LOG_PATH="$log" ansible-playbook playbooks/reset.yml -e confirm_reset=yes
