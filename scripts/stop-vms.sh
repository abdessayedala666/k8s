#!/usr/bin/env bash
# Gracefully shut down the homelab VMs (guest OS shutdown via VMware Tools).
# Workers are stopped before the control plane.
#
# Usage: scripts/stop-vms.sh [vm-name ...]

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

filter=("$@")
while IFS='|' read -r name vmx ip; do
  if ((${#filter[@]})) && [[ ! " ${filter[*]} " == *" $name "* ]]; then continue; fi
  if is_running "$vmx"; then
    log "Shutting down $name (soft)…"
    vmrun stop "$vmx" soft
  else
    log "$name is already powered off."
  fi
done < <(nodes_table)   # order: worker1, worker2, master
