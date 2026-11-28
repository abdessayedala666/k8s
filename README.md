# Kubernetes homelab: VMware Workstation + WSL2 + Ansible

A repeatable three-node Kubernetes cluster on **existing** VMware Workstation VMs, built
from **WSL2 Ubuntu** with **Ansible**, **kubeadm**, **containerd** and **Flannel**.
The whole cluster can be torn down and rebuilt with one command.

```text
Windows host
├── VMware Workstation Pro ─── VMnet8 (NAT) 192.168.219.0/24, gateway + DNS 192.168.219.2
│     ├── master   192.168.219.10   control plane
│     ├── worker1  192.168.219.11   worker
│     └── worker2  192.168.219.12   worker
└── WSL2 Ubuntu (controller): Ansible, vmrun.exe, dedicated SSH key
```

| Component | Version / setting |
|---|---|
| Kubernetes (kubeadm, kubelet, kubectl) | 1.37.3, from `pkgs.k8s.io`, held at that version |
| Container runtime | containerd.io 2.4.2 (Docker apt repo), `SystemdCgroup = true` |
| CNI | Flannel v0.28.11, VXLAN, pod CIDR `10.244.0.0/16` |
| kube-proxy | deployed by kubeadm as a DaemonSet (iptables mode) |
| Service CIDR | `10.96.0.0/12` |
| Guest OS | Ubuntu Server 24.04 LTS with open-vm-tools |
| Ansible | ansible 15 / ansible-core 2.22 in a Python venv (no sudo needed) |

> The VMs are never created, cloned, deleted or reinstalled by this project, and VMware
> hardware is never changed by automation. Hardware is set by hand in the Workstation GUI.

---

## 1. Prerequisites

### Host and controller

| Requirement | Notes |
|---|---|
| Windows 10/11 + **VMware Workstation Pro** | `vmrun.exe` at `C:\Program Files\VMware\VMware Workstation\` (path is configurable) |
| **WSL2** Ubuntu with Windows interop | must be able to run `.exe` files (default) |
| `python3` (with `venv`), `ssh`, `git` in WSL2 | standard on Ubuntu; **no sudo required** |
| RAM | the VMs use 11 GB together; a 16 GB host works |
| Internet from the VMs | through VMware NAT, for apt packages and container images |

### The three VMs (already installed)

* Ubuntu Server 24.04 LTS on each, with **open-vm-tools** (installed by default in VMware).
* One installer account that you know the password of. If the workers are clones of master,
  it is the same account on all three.
* OpenSSH server is recommended. If it is missing, playbook 01 installs it through VMware
  Tools.
* Clones are fine: set `is_clone: true` for them and the playbook regenerates their
  machine-id and SSH host keys.

### Manual VMware settings (VM powered off, **VM → Settings**)

| Setting | master | worker1 | worker2 |
|---|---|---|---|
| Memory | 3072 MB | 4096 MB | 4096 MB |
| Processors | 4 | 4 | 4 |
| Hard disk | 50 GB, its own file | 50 GB, its own file | 50 GB, its own file |
| Network adapter | NAT (VMnet8) | NAT (VMnet8) | NAT (VMnet8) |
| MAC address | unique | unique | unique |

* **Never share a disk or use linked clones.** Each VM needs its own independent `.vmdk`.
* **Unique MACs:** *Network Adapter → Advanced → MAC Address → Generate* on each clone.
  `scripts/discover-vms.sh` and the playbook preflight both refuse duplicate MACs.
* **Disk size vs. space used:** 50 GB is the maximum the guest sees. The growable disk only
  uses what has been written (about 3 GB after install) and does not shrink by itself. To
  enlarge a disk later: power off, delete snapshots, use *Hard Disk → Expand*, then inside
  Ubuntu run `growpart` → `pvresize` → `lvextend -r`. Never shrink a disk.

### Network

VMnet8 (NAT) with subnet `192.168.219.0/24`, gateway and DNS `192.168.219.2`, and VMware
DHCP range `.128–.254`. The static node IPs (`.10–.12`) are outside the DHCP range. If your
VMnet8 uses another subnet, change `network_*` and `nodes.*.ip` in `group_vars/all.yml`.

---

## 2. One-time setup on the WSL2 controller

```bash
git clone https://github.com/abdessayedala666/k8s.git ~/projects/k8s/kubernetes-homelab
cd ~/projects/k8s/kubernetes-homelab

./scripts/setup-controller.sh   # venv + Ansible + collections + dedicated SSH key (no sudo)
```

1. **Describe your VMs** in `group_vars/all.yml` under `nodes:`: the `.vmx` path, IP, final
   username and `is_clone` for each node. Set `bootstrap_user` to the installer account.
2. **Create the encrypted secrets** (`vault/secrets.yml` is never committed):

   ```bash
   ./scripts/create-vault.sh
   ```

   It asks, with hidden input, for the installer account's password and then for the final
   password of each node's admin user (in the order worker1, worker2, master). The vault key
   is generated in `~/.config/kubernetes-homelab/vault-pass`, outside the repository.
3. **Check what VMware sees** (read-only):

   ```bash
   ./scripts/discover-vms.sh
   ```

---

## 3. Deploy: one command

```bash
./scripts/deploy.sh
```

This runs `playbooks/site.yml`, which is **part 1** followed by **part 2** below. The log is
saved in `logs/`. On the first run the VMs boot one at a time in the Workstation window. If
VMware shows a dialog there, answer it: *"side channel mitigations"* → **OK**,
*"moved or copied?"* → **I Copied It**.

When it finishes, `./scripts/cluster-status.sh` prints a readable report.

### Part 1: prepare the nodes (`playbooks/01-prepare-vms.yml`)

1. **Preflight:** checks WSL2, `vmrun.exe`, the SSH key and the vault, that VMware answers,
   and that all MAC addresses in the `.vmx` files are unique.
2. **One VM at a time** (worker1 → worker2 → master):
   * starts the VM with `vmrun` only if it is off, waits for VMware Tools, and reads the
     guest IP;
   * makes sure SSH answers (installs OpenSSH through VMware Tools if needed);
   * connects with the homelab key, or with the installer password on the very first run;
   * clones only, once: new `/etc/machine-id` and new SSH host keys;
   * sets the hostname and moves the node to its **static IP** in two safe stages
     (static next to DHCP, reconnect, then DHCP off). The original netplan files are backed
     up and cloud-init is stopped from rewriting the network;
   * writes `/etc/hosts` with all nodes and reboots clones whose identity changed.
3. **All nodes:**
   * **users:** an admin user per node (username = hostname) with its password, in `sudo`,
     with the homelab SSH key. Key login and sudo are **verified**, and then the installer
     account is removed from the workers.
   * **SSH:** OpenSSH enabled and hardened (`PermitRootLogin no`). Password login is
     disabled **only after** key login was verified, and the playbook checks that only
     `publickey` is offered. SSH aliases `master`, `worker1` and `worker2` are added to the
     controller's `~/.ssh/config`.
   * **console:** tty1 (the VMware console) logs in automatically as the admin user and
     lands directly on a shell.
   * **Kubernetes prerequisites:** apt update plus utilities; swap off now and in
     `/etc/fstab`; `overlay` and `br_netfilter` loaded now and at boot;
     `net.bridge.bridge-nf-call-iptables/ip6tables = 1` and `net.ipv4.ip_forward = 1`.
     ufw rules are added only if ufw is active (it is never disabled).
4. **Verify:** hostname, user, IP and gateway, name resolution and ping of every node, sudo,
   swap, and unique MAC, machine-id and product UUID across the nodes.

### Part 2: build the cluster (`playbooks/02-deploy-kubernetes.yml`)

1. **containerd** (all nodes): Docker apt repo, `containerd.io` pinned and held, full
   default config with `SystemdCgroup = true` and the pause image kubeadm expects. The CRI
   plugin is verified.
2. **Kubernetes packages** (all nodes): official `pkgs.k8s.io` v1.37 repo, kubelet, kubeadm,
   kubectl and cri-tools pinned and held, kubelet enabled, versions and CRI readiness
   verified.
3. **Control plane** (master, only if not yet initialised): `kubeadm init` with advertise
   address `192.168.219.10` and pod CIDR `10.244.0.0/16`. `admin.conf` stays root-only and
   kubectl is configured for the `master` user.
4. **Flannel:** pinned release manifest, network checked against the pod CIDR, rollout
   waited. CoreDNS is waited too.
5. **Workers join:** a 30-minute token is created on master (never logged), and only nodes
   that are not joined yet run `kubeadm join`. A node is never re-joined.
6. **Validation:** all nodes Ready; kube-proxy and Flannel Running on every node; CoreDNS
   Running; prints `kubectl get nodes -o wide`, `get pods -A` and `cluster-info`.
7. **NGINX demo:** namespace `homelab-demo` with 3 replicas and NodePort service `30080`.
   It is tested over the ClusterIP, over the cluster DNS from a pod, and over the NodePort
   of all three nodes from WSL2.

### What happens when you run it again?

Everything is **idempotent**. On a healthy cluster `./scripts/deploy.sh` changes nothing and
just re-runs the checks. If something has drifted, it is repaired: a VM that is off is
started, swap that was re-enabled is turned off, missing packages are installed. kubeadm init
and join never run twice.

---

## 4. All commands

Run from the repository root. For direct `ansible-playbook` use, first
`source ~/.venvs/ansible-homelab/bin/activate`.

| Command | What it does |
|---|---|
| `./scripts/deploy.sh` | **Everything**: part 1 + part 2 (`playbooks/site.yml`) |
| `ansible-playbook playbooks/01-prepare-vms.yml` | part 1 only |
| `ansible-playbook playbooks/02-deploy-kubernetes.yml` | part 2 only |
| `ansible-playbook playbooks/02-deploy-kubernetes.yml --tags validate` | health checks + NGINX test only |
| `ansible-playbook playbooks/reboot-test.yml` | rolling reboot: each worker is drained, rebooted and uncordoned, then master is rebooted; everything is re-validated |
| `./scripts/reset.sh` | **Destructive.** Wipes part 2 and part 1 (asks you to type `reset`) |
| `./scripts/cluster-status.sh` | readable status: VMware view, nodes, kubectl |
| `./scripts/discover-vms.sh` | read-only VMware view: power, VMware Tools, IP, vCPU, RAM, MAC |
| `./scripts/start-vms.sh` / `./scripts/stop-vms.sh` | power on (skips running VMs) / graceful shutdown |
| `ssh master` / `ssh worker1` / `ssh worker2` | key-based SSH via the managed aliases |
| `ssh master kubectl get nodes -o wide` | run kubectl on the control plane |
| `curl http://192.168.219.11:30080/` | NGINX demo through the NodePort |

### Reset and rebuild

```bash
./scripts/reset.sh     # or: ansible-playbook playbooks/reset.yml -e confirm_reset=yes
./scripts/deploy.sh
```

`reset.yml` removes everything parts 1 and 2 install:

* the cluster (`kubeadm reset`);
* containerd, kubelet, kubeadm, kubectl and cri-tools;
* the Docker and Kubernetes apt repos and their keys;
* CNI and Flannel state and network interfaces;
* the kube-proxy iptables rules (skipped if ufw is active);
* the kubeconfigs and the NGINX demo.

It also turns swap back on and removes the module and sysctl settings.

It **keeps** what any machine needs before Ansible can reach it: the VMs, the admin users,
SSH keys and hardening, hostnames, static IPs, `/etc/hosts`, machine identity and the
console auto-login.

### Physical machines instead of VMs

Set `manage_vmware: false` in `group_vars/all.yml`. The VMware steps (vmrun, VMware Tools IP
discovery, the guest-operations SSH fallback, the `.vmx` MAC check) are then skipped. Each
machine needs OpenSSH and the installer account. For the first run, give each machine's
current address as `nodes.<name>.bootstrap_ip` and set `is_clone: false` unless its disk
was cloned. Everything else is identical.

---

## 5. Configuration (`group_vars/all.yml`)

| Variable | Default | Meaning |
|---|---|---|
| `nodes` | master/worker1/worker2 | per node: `ip`, `user`, `role`, `vmx`, `is_clone` (single source of truth) |
| `manage_vmware` | `true` | `false` for physical machines |
| `vm_start_mode` | `gui` | `gui` shows the VM in Workstation, `nogui` is headless |
| `bootstrap_user` | `master` | installer account used for the first connection |
| `remove_bootstrap_user` | `true` | delete the installer account on workers after the new account is verified |
| `ssh_disable_password_auth` | `true` | key-only SSH (applied only after key login is verified) |
| `console_autologin` | `true` | tty1 logs in automatically as the admin user |
| `network_gateway` / `network_dns_servers` | `192.168.219.2` | VMware NAT gateway and DNS |
| `kubernetes_minor` / `kubernetes_version` / `kubernetes_package_version` | `1.37` / `1.37.3` / `1.37.3-1.1` | Kubernetes version, pinned |
| `containerd_package_version` | `2.4.2*` | containerd.io version, pinned |
| `flannel_version` | `v0.28.11` | Flannel release |
| `pod_network_cidr` / `service_cidr` | `10.244.0.0/16` / `10.96.0.0/12` | cluster networks |
| `nginx_demo_*` | 3 replicas, NodePort 30080 | validation workload |

The inventory is `inventory/hosts.ini`. Workers are listed **first** on purpose, because that
order is the bootstrap order (see design notes).

---

## 6. Secrets and security

* **No plaintext secrets in the repository.** Passwords live in `vault/secrets.yml`
  (Ansible Vault, AES256), which is git-ignored and created per machine with
  `scripts/create-vault.sh`. The vault key and the SSH key live outside the repository:
  `~/.config/kubernetes-homelab/vault-pass` and `~/.ssh/k8s-homelab_ed25519`.
  `vault/secrets.example.yml` shows the structure only.
* Password tasks use `no_log`. Password hashes use fixed per-host salts from the vault, so
  they stay idempotent.
* SSH is key-only after bootstrap and root login is disabled.
* `/etc/kubernetes/admin.conf` is root-only and `~master/.kube/config` is mode 0600. The join
  token lives 30 minutes, is never printed, and its config file is deleted right after the
  join.
* **Console auto-login:** anyone with access to the Workstation window gets a shell as a
  sudo-capable user (sudo still asks for the password). Set `console_autologin: false` on a
  shared host.
* The VMware Tools SSH fallback passes the installer password to `vmrun` on its command
  line, where it is briefly visible in the Windows process list.
* Ansible replaces any output text that equals a password with `$REDACTED$`. If that hides
  useful names, use `scripts/cluster-status.sh`, which does not go through Ansible.

---

## 7. Troubleshooting

| Symptom | Fix |
|---|---|
| `vmrun start` hangs | A VMware dialog is open in the Workstation window. Answer it, or set `vm_start_mode: nogui`. |
| Playbook cannot find a VM | `./scripts/discover-vms.sh`, then fix `nodes.<name>.vmx`. |
| Guest IP not found | VMware Tools are not running in the guest. Check the VM console. |
| Two VMs get the same IP | Only happens on the first bootstrap of clones. Power off the extra VMs and run part 1 (it boots one VM at a time). |
| `UNREACHABLE` after reinstalling a VM | Host key changed: `ssh-keygen -R <ip> -f ~/.ssh/k8s-homelab_known_hosts`. |
| SSH password login refused | Expected. Use the key. Console login still works. |
| Lost network after the netplan change | On the VM console, restore from `/etc/netplan.homelab-backup/` and remove `/etc/netplan/60-homelab-static.yaml`, then `sudo netplan apply`. |
| Node `NotReady` | `ssh <node> sudo journalctl -u kubelet -n 50`; `kubectl -n kube-flannel get pods -o wide`. |
| CoreDNS Pending | The pod network is not ready. Check Flannel first. |
| `kubeadm init` failed | Read `/root/kubeadm-init.log` on master, then `./scripts/reset.sh` and `./scripts/deploy.sh`. |
| Worker refuses to join | Its API registration and local state disagree. `kubectl delete node <w>`, run `sudo kubeadm reset -f` on the worker, then deploy again. |
| containerd problems | `sudo crictl info`; `grep SystemdCgroup /etc/containerd/config.toml`; `journalctl -u containerd`. |
| Console still shows a login prompt | `ansible-playbook playbooks/01-prepare-vms.yml --tags autologin`. |
| All NGINX pods on one worker after reboots | `ssh master kubectl -n homelab-demo rollout restart deployment/nginx`. |
| Host slow, VMs swapping | Cap WSL2 memory in `%UserProfile%\.wslconfig`: `[wsl2]` `memory=3GB`. |
| WSL2 cannot reach 192.168.219.x | Check that VMnet8 is up on Windows (`ipconfig.exe`). As a fallback, set `networkingMode=mirrored` in `.wslconfig`. |

---

## 8. Project layout

```text
.
├── ansible.cfg                   # inventory, vault key path, SSH settings
├── inventory/
│   ├── hosts.ini                 # groups; workers first = bootstrap order
│   └── group_vars -> ../group_vars
├── group_vars/all.yml            # all variables (no secrets)
├── vault/secrets.example.yml     # structure of the (git-ignored) encrypted vault
├── playbooks/
│   ├── site.yml                  # ONE COMMAND: part 1 + part 2
│   ├── 01-prepare-vms.yml        # part 1: prepare the nodes
│   ├── 02-deploy-kubernetes.yml  # part 2: build and validate the cluster
│   ├── reset.yml                 # destructive: undo parts 2 and 1
│   ├── reboot-test.yml           # rolling reboot + validation
│   └── tasks/post-reboot-checks.yml
├── roles/
│   ├── vm_bootstrap/             # vmrun start, Tools, IP discovery, clone identity, SSH fallback
│   ├── networking/               # static IP (two-stage netplan, backup), /etc/hosts
│   ├── users/                    # hostname, admin user, sudo, key, console auto-login
│   ├── ssh/                      # sshd hardening, password login off after key check
│   ├── kubernetes_prerequisites/ # swap, modules, sysctls, firewall check
│   ├── containerd/               # containerd.io 2.x, CRI, SystemdCgroup
│   ├── kubernetes_install/       # kubelet/kubeadm/kubectl/cri-tools, pinned + held
│   ├── control_plane/            # kubeadm init, kubeconfig, credential protection
│   ├── flannel/                  # CNI
│   ├── worker_join/              # token on master, join, never re-join
│   ├── cluster_validation/       # health checks, NGINX demo + HTTP tests
│   └── reset/                    # used by reset.yml
├── scripts/                      # deploy, reset, setup-controller, create-vault,
│                                 # discover/start/stop VMs, cluster-status
└── requirements.txt / requirements.yml
```

---

## 9. Design notes

* **Why the VMs boot one at a time.** Cloned workers start with master's `/etc/machine-id`.
  Ubuntu derives its DHCP client ID from it, so VMware's DHCP gives all clones the same IP.
  Part 1 therefore boots each VM alone, gives it a unique identity and its static IP, and
  only then boots the next one. After the first run all nodes are static and the order no
  longer matters.
* **Two-stage static IP.** The static address is added next to the DHCP lease first, so the
  SSH session survives the change. The playbook reconnects to the static address before
  turning DHCP off.
* **vmrun from WSL2.** `vmrun.exe` is called with Windows paths from a `/mnt/c` working
  directory, because Windows programs refuse UNC (`\\wsl$`) working directories.
* **containerd 2.x from Docker's repo.** Kubernetes 1.36+ needs containerd 2.x. The
  package's default config disables CRI, so the config is regenerated from
  `containerd config default`.
* **cri-tools installed explicitly.** kubeadm 1.37 no longer depends on it, but `crictl` is
  used for checks and troubleshooting.
* **No delegation to master.** Tasks that need kubectl on master run in plays targeting
  master, or over SSH from the controller. This avoids mixing per-host connection
  variables.
