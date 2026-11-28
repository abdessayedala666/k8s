#!/usr/bin/env bash
# Read-only discovery of the homelab VMs: power state, VMware Tools state,
# guest IP, configured vCPU/RAM, MAC address and network type.
# Never starts, stops or modifies anything.
#
# Usage: scripts/discover-vms.sh [vm-name ...]

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

filter=("$@")
printf '%-8s %-8s %-10s %-16s %-5s %-6s %-18s %-6s %s\n' \
  VM POWER TOOLS GUEST_IP VCPU RAM_MB MAC NET VMX
while IFS='|' read -r name vmx ip; do
  if ((${#filter[@]})) && [[ ! " ${filter[*]} " == *" $name "* ]]; then continue; fi
  vmx_wsl="$(win_to_wsl "$vmx")"
  if [[ ! -f "$vmx_wsl" ]]; then
    printf '%-8s %s\n' "$name" "MISSING: $vmx"; continue
  fi
  cfg="$(tr -d '\r' < "$vmx_wsl")"
  get() { grep -E "^$1 = " <<<"$cfg" | head -1 | sed -E 's/^[^"]*"([^"]*)".*/\1/'; }
  vcpu="$(get numvcpus)"; ram="$(get memsize)"; net="$(get 'ethernet0\.connectionType')"
  if [[ "$(get 'ethernet0\.addressType')" == "static" ]]; then mac="$(get 'ethernet0\.address')"
  else mac="$(get 'ethernet0\.generatedAddress')"; fi
  if is_running "$vmx"; then
    power=on
    tools="$(vmrun checkToolsState "$vmx" || true)"
    if [[ "$tools" == "running" ]]; then
      gip="$(timeout 20 bash -c "cd /mnt/c && '$VMRUN' -T ws getGuestIPAddress '$vmx' </dev/null | tr -d '\r'" </dev/null || echo '?')"
    else gip='-'; fi
  else
    power=off; tools="$(vmrun checkToolsState "$vmx" || true)"; gip='-'
  fi
  printf '%-8s %-8s %-10s %-16s %-5s %-6s %-18s %-6s %s\n' \
    "$name" "$power" "$tools" "$gip" "${vcpu:-?}" "${ram:-?}" "${mac,,}" "${net:-?}" "$vmx"
done < <(nodes_table)

echo
log "Expected static IPs: $(nodes_table | awk -F'|' '{printf "%s=%s  ", $1, $3}')"
macs="$(nodes_table | while IFS='|' read -r _ vmx _; do
  c="$(tr -d '\r' < "$(win_to_wsl "$vmx")")"
  if grep -q '^ethernet0.addressType = "static"' <<<"$c"; then grep '^ethernet0.address = ' <<<"$c"
  else grep '^ethernet0.generatedAddress = ' <<<"$c"; fi
done | sed -E 's/.*"([^"]*)".*/\1/' | tr '[:upper:]' '[:lower:]')"
if [[ "$(sort <<<"$macs" | uniq -d)" ]]; then err "DUPLICATE MAC ADDRESSES in .vmx files — fix in VMware (Network Adapter > Advanced > Generate)."
else log "All configured MAC addresses are unique."; fi
