#!/usr/bin/env bash
#
# setup-laptop-ssh.sh
#
# Set up key-based SSH from the VM to your laptop(s) over the tailnet, so an
# agent on the VM can reach them non-interactively. Run this ON the VM. Each
# laptop must be a Tailscale node with an SSH server running (OpenSSH, or
# Tailscale SSH enabled in the tailnet ACLs).
#
# Usage:
#   ./setup-laptop-ssh.sh <host-or-tailnet-ip> [<host-or-tailnet-ip> ...]
#
# Examples (MagicDNS names or 100.x.y.z tailnet IPs both work):
#   ./setup-laptop-ssh.sh laptop-1 laptop-2
#   ./setup-laptop-ssh.sh 100.101.1.5 100.101.1.6
#
# Env:
#   SSH_USER   remote username to configure (default: current $USER)
#   KEY_PATH   ssh key to use/create (default: ~/.ssh/id_ed25519)
#
# Notes:
#   - If your tailnet uses **Tailscale SSH** (recommended), you may not need
#     ssh-copy-id at all: `ssh <host>` just works and auth is handled by the
#     tailnet ACLs. This script still writes convenient ~/.ssh/config aliases
#     and will skip key-copy if the connection already succeeds.

set -euo pipefail

[ $# -ge 1 ] || { sed -n '2,30p' "$0"; exit 1; }

SSH_USER="${SSH_USER:-$USER}"
KEY_PATH="${KEY_PATH:-$HOME/.ssh/id_ed25519}"
CONFIG="$HOME/.ssh/config"

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

# ---------------------------------------------------------------------------
# Ensure a keypair exists
# ---------------------------------------------------------------------------
if [ ! -f "$KEY_PATH" ]; then
  echo ">> generating SSH key at $KEY_PATH"
  ssh-keygen -t ed25519 -N "" -f "$KEY_PATH" -C "hermes-vm@$(hostname)"
fi
chmod 600 "$KEY_PATH"
[ -f "$CONFIG" ] || { : > "$CONFIG"; }
chmod 600 "$CONFIG"

add_config_block() {
  local alias="$1" host="$2"
  # Derive a short alias from the host (strip domain / use as-is for IPs).
  if grep -qE "^Host[[:space:]]+$alias\$" "$CONFIG" 2>/dev/null; then
    echo "   ~/.ssh/config already has Host $alias (leaving as-is)"
    return
  fi
  {
    echo ""
    echo "Host $alias"
    echo "    HostName $host"
    echo "    User $SSH_USER"
    echo "    IdentityFile $KEY_PATH"
    echo "    StrictHostKeyChecking accept-new"
    echo "    ConnectTimeout 8"
  } >> "$CONFIG"
  echo "   added Host $alias -> $host ($SSH_USER)"
}

for HOST in "$@"; do
  ALIAS="${HOST%%.*}"          # short name; for an IP this is the IP itself
  echo ">> configuring $HOST (alias: $ALIAS)"
  add_config_block "$ALIAS" "$HOST"

  # If key auth already works (e.g. Tailscale SSH), don't bother copying keys.
  if ssh -o BatchMode=yes -o ConnectTimeout=8 "$ALIAS" true 2>/dev/null; then
    echo "   OK: passwordless SSH to $ALIAS already works"
    continue
  fi

  echo "   copying public key to $ALIAS (you'll be prompted for the password once)"
  if command -v ssh-copy-id >/dev/null 2>&1; then
    ssh-copy-id -i "${KEY_PATH}.pub" "$ALIAS" || {
      echo "   ssh-copy-id failed for $ALIAS." >&2
      echo "   If this tailnet uses Tailscale SSH, enable it in the ACLs instead" >&2
      echo "   of copying keys; otherwise check the username/SSH server on $HOST." >&2
    }
  else
    echo "   ssh-copy-id not installed; append this line to $SSH_USER@$HOST:~/.ssh/authorized_keys:"
    cat "${KEY_PATH}.pub"
  fi
done

echo
echo "== verification =="
for HOST in "$@"; do
  ALIAS="${HOST%%.*}"
  if ssh -o BatchMode=yes -o ConnectTimeout=8 "$ALIAS" 'echo reachable: $(hostname)' 2>/dev/null; then
    :
  else
    echo "  $ALIAS: NOT reachable passwordless yet"
  fi
done

echo
echo "Once reachable, useful readbacks (e.g. wifi the laptop sees):"
echo "  ssh <alias> nmcli -t -f active,ssid,signal dev wifi   # Linux laptop"
echo "  ssh <alias> /System/Library/.../airport -I            # macOS (or: system_profiler SPAirPortDataType)"
