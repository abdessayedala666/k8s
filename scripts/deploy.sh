#!/usr/bin/env bash
# ONE COMMAND to build the whole homelab: prepare the nodes (part 1) and build +
# validate the Kubernetes cluster (part 2). Safe to re-run (idempotent).
# Extra arguments are passed to ansible-playbook (e.g. -v, --tags validate).
#
# Usage: scripts/deploy.sh [ansible-playbook options]

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck disable=SC1091
source "${ANSIBLE_VENV:-$HOME/.venvs/ansible-homelab}/bin/activate"
mkdir -p logs
log="logs/deploy-$(date +%Y%m%d-%H%M%S).log"
echo "[homelab] Full deployment — log: $log"
ANSIBLE_LOG_PATH="$log" ansible-playbook playbooks/site.yml "$@"
echo "[homelab] Done. Readable status: scripts/cluster-status.sh"
