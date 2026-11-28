#!/usr/bin/env bash
# Start the homelab VMs with vmrun (skips VMs that are already running) and
# wait until VMware Tools reports "running" and a guest IP is available.
#
# Usage: scripts/start-vms.sh [--nogui] [vm-name ...]
#
# NOTE: for the FIRST bootstrap use playbooks/01-prepare-vms.yml instead — it
# boots the cloned VMs one at a time and moves each to its static IP before the
# next one starts (the clones share master's DHCP identity until then).

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mode=gui
if [[ "${1:-}" == "--nogui" ]]; then mode=nogui; shift; fi
filter=("$@")

while IFS='|' read -r name vmx ip; do
  if ((${#filter[@]})) && [[ ! " ${filter[*]} " == *" $name "* ]]; then continue; fi
  if is_running "$vmx"; then
    log "$name already running — not starting it again."
  else
    log "Starting $name ($mode)…  If VMware asks 'moved or copied?', answer 'I Copied It'."
    vmrun start "$vmx" "$mode"
  fi
  log "Waiting for VMware Tools on $name…"
  for _ in $(seq 1 60); do
    [[ "$(vmrun checkToolsState "$vmx" || true)" == "running" ]] && break
    sleep 5
  done
  state="$(vmrun checkToolsState "$vmx" || true)"
  [[ "$state" == "running" ]] || { err "$name: VMware Tools state is '$state' after 5 min"; exit 1; }
  gip="$(timeout 180 bash -c "cd /mnt/c && '$VMRUN' -T ws getGuestIPAddress '$vmx' -wait </dev/null | tr -d '\r'" </dev/null)"
  log "$name is up — guest IP $gip (expected static IP $ip)"
done < <(nodes_table)
