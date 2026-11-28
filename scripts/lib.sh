#!/usr/bin/env bash
# Shared helpers for the kubernetes-homelab scripts.
# Reads VM definitions from group_vars/all.yml so there is one source of truth.

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANSIBLE_VENV="${ANSIBLE_VENV:-$HOME/.venvs/ansible-homelab}"
PY="$ANSIBLE_VENV/bin/python"
[[ -x "$PY" ]] || PY="$(command -v python3)"

# Print "<name>|<vmx>|<ip>" for every node, in inventory bootstrap order (workers first).
nodes_table() {
  "$PY" -I - "$PROJECT_DIR/group_vars/all.yml" <<'PYEOF'
import sys, yaml
data = yaml.safe_load(open(sys.argv[1]))
order = ["worker1", "worker2", "master"]
names = [n for n in order if n in data["nodes"]] + [n for n in data["nodes"] if n not in order]
for name in names:
    n = data["nodes"][name]
    print(f"{name}|{n['vmx']}|{n['ip']}")
PYEOF
}

vmrun_path() {
  "$PY" -I -c 'import sys,yaml; print(yaml.safe_load(open(sys.argv[1]))["vmrun_path"])' \
    "$PROJECT_DIR/group_vars/all.yml"
}

VMRUN="$(vmrun_path)"

# vmrun.exe must not be started from a \\wsl$ (UNC) working directory.
vmrun() {
  (cd /mnt/c && "$VMRUN" -T ws "$@" </dev/null | tr -d '\r')
}

# Convert a Windows path (C:\...) to its WSL path (/mnt/c/...).
win_to_wsl() { wslpath -u "$1"; }

is_running() {
  local vmx_lc
  vmx_lc="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  vmrun list | tr '[:upper:]' '[:lower:]' | grep -Fxq "$vmx_lc"
}

log() { printf '\033[1;34m[homelab]\033[0m %s\n' "$*"; }
err() { printf '\033[1;31m[homelab]\033[0m %s\n' "$*" >&2; }
