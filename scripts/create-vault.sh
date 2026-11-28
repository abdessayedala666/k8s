#!/usr/bin/env bash
# Create (or recreate) the encrypted secrets file vault/secrets.yml.
#
#  * The vault key is stored OUTSIDE the project:
#      ~/.config/kubernetes-homelab/vault-pass   (mode 600, random, generated once)
#  * Passwords are read with hidden prompts and piped straight into
#    `ansible-vault encrypt` — plaintext never touches the disk.
#  * Fixed per-host salts are stored too, so password hashing is idempotent.
#
# Usage: scripts/create-vault.sh [--force]

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

VAULT_FILE="$PROJECT_DIR/vault/secrets.yml"
VAULT_PASS_FILE="$HOME/.config/kubernetes-homelab/vault-pass"
ANSIBLE_VAULT="$ANSIBLE_VENV/bin/ansible-vault"

if [[ -f "$VAULT_FILE" && "${1:-}" != "--force" ]]; then
  err "$VAULT_FILE already exists. Use 'ansible-vault edit vault/secrets.yml' to change it,"
  err "or re-run with --force to recreate it from scratch."
  exit 1
fi

if [[ ! -f "$VAULT_PASS_FILE" ]]; then
  log "Generating a random vault key at $VAULT_PASS_FILE"
  install -d -m 700 "$(dirname "$VAULT_PASS_FILE")"
  ( umask 077; head -c 48 /dev/urandom | base64 | tr -d '\n=' > "$VAULT_PASS_FILE" )
fi
chmod 600 "$VAULT_PASS_FILE"

mapfile -t NODE_NAMES < <(nodes_table | cut -d'|' -f1)

ask() {  # ask <prompt>  -> prints the secret on stdout
  local a b
  if [[ ! -t 0 ]]; then            # non-interactive: one value per line on stdin
    IFS= read -r a || { err "Missing value for: $1"; exit 1; }
    [[ -n "$a" ]] || { err "Empty value for: $1"; exit 1; }
    printf '%s' "$a"; return
  fi
  while true; do                   # interactive: hidden prompt + confirmation
    IFS= read -r -s -p "$1: " a; echo >&2
    IFS= read -r -s -p "  confirm: " b; echo >&2
    [[ "$a" == "$b" ]] || { err "Entries differ, try again."; continue; }
    [[ -n "$a" ]] || { err "Empty value not allowed."; continue; }
    printf '%s' "$a"; return
  done
}

secrets=()
secrets+=("$(ask "Initial password of the installer account (bootstrap_user)")")
for n in "${NODE_NAMES[@]}"; do
  secrets+=("$(ask "Final password for Linux user on $n")")
done

# Build YAML in memory and encrypt it from stdin.
printf '%s\0' "${secrets[@]}" | "$PY" -I -c '
import sys, yaml, secrets, string
vals = sys.stdin.buffer.read().split(b"\0")[:-1]
names = sys.argv[1:]
alphabet = string.ascii_letters + string.digits + "./"
doc = {
    "vault_bootstrap_password": vals[0].decode(),
    "vault_user_passwords": {n: v.decode() for n, v in zip(names, vals[1:])},
    "vault_password_salts": {n: "".join(secrets.choice(alphabet) for _ in range(16)) for n in names},
}
sys.stdout.write("---\n# Encrypted with ansible-vault. Edit: ansible-vault edit vault/secrets.yml\n")
yaml.safe_dump(doc, sys.stdout, default_flow_style=False, sort_keys=False)
' "${NODE_NAMES[@]}" \
  | ( cd "$PROJECT_DIR" && "$ANSIBLE_VAULT" encrypt --output "$VAULT_FILE" - )   # key from ansible.cfg

chmod 600 "$VAULT_FILE"
log "Encrypted secrets written to $VAULT_FILE"
log "View:  ansible-vault view vault/secrets.yml     Edit: ansible-vault edit vault/secrets.yml"
