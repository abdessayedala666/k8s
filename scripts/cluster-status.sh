#!/usr/bin/env bash
# Human-readable status of the homelab over plain SSH (no Ansible, so nothing is
# masked). Read-only.
#
# Usage: scripts/cluster-status.sh

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

KEY="$HOME/.ssh/k8s-homelab_ed25519"
KH="$HOME/.ssh/k8s-homelab_known_hosts"
SSH=(ssh -i "$KEY" -o BatchMode=yes -o IdentitiesOnly=yes -o ConnectTimeout=5 -o UserKnownHostsFile="$KH")

log "VMware view"
"$(dirname "${BASH_SOURCE[0]}")/discover-vms.sh"
echo

log "Node view (over SSH with the homelab key)"
printf '%-8s %-8s %-8s %-15s %-18s %-5s %-6s %-9s %s\n' NODE HOSTNAME USER IP MAC SWAP ROOTFS SUDO KUBELET
while IFS='|' read -r name vmx ip; do
  user="$name"
  out="$("${SSH[@]}" "$user@$ip" '
    ifc=$(ip -4 route show default | awk "{print \$5; exit}")
    mac=$(cat /sys/class/net/$ifc/address)
    swap=$(awk "NR>1{n++} END{print (n?\"ON\":\"off\")}" /proc/swaps)
    root=$(df -h --output=size / | tail -1 | tr -d " ")
    sudo_ok=$(id -nG | grep -qw sudo && echo "group" || echo "NO")
    kubelet=$(systemctl is-active kubelet 2>/dev/null)
    echo "$(hostname)|$(id -un)|$(ip -4 -o addr show $ifc | awk "{print \$4}" | cut -d/ -f1)|$mac|$swap|$root|$sudo_ok|$kubelet"' </dev/null 2>&1)" \
    || { printf '%-8s %s\n' "$name" "SSH FAILED: $out"; continue; }
  IFS='|' read -r h u i m s r so k <<<"$out"
  printf '%-8s %-8s %-8s %-15s %-18s %-5s %-6s %-9s %s\n' "$name" "$h" "$u" "$i" "$m" "$s" "$r" "$so" "$k"
done < <(nodes_table)
echo

log "Kubernetes view (kubectl on master)"
"${SSH[@]}" master@192.168.219.10 '
  if [ -f ~/.kube/config ]; then
    kubectl get nodes -o wide; echo; kubectl get pods -A -o wide; echo; kubectl cluster-info
    echo; kubectl -n homelab-demo get deploy,svc 2>/dev/null
  else
    echo "Cluster not initialised yet (no ~/.kube/config on master)."
  fi' </dev/null
