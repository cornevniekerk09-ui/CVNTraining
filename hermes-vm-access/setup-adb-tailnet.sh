#!/usr/bin/env bash
#
# setup-adb-tailnet.sh
#
# Pair and connect adb from the VM to your Android phone over the tailnet, so
# an agent on the VM can drive the phone (screencap, input, wifi status, etc.).
# Run this ON the VM. The phone must be a Tailscale node with "Wireless
# debugging" turned on.
#
# On the phone: Settings > Developer options > Wireless debugging.
#   - "Pair device with pairing code" shows  IP:PAIR_PORT  and a 6-digit code.
#   - The main Wireless-debugging screen shows IP:CONNECT_PORT (the persistent
#     connect port). Use the phone's TAILNET IP (100.x.y.z), which you can see
#     with `tailscale status`, not its LAN IP.
#
# Usage (args or env):
#   PHONE_IP=100.x.y.z PAIR_PORT=41111 PAIR_CODE=123456 CONNECT_PORT=39999 \
#       ./setup-adb-tailnet.sh
#   ./setup-adb-tailnet.sh --ip 100.x.y.z --pair-port 41111 --pair-code 123456 \
#       --connect-port 39999
#
# Re-connect only (already paired once, port changed after reboot/toggle):
#   ./setup-adb-tailnet.sh --ip 100.x.y.z --connect-port 39999 --no-pair
#
# NOTE: adb pairing persists across reboots, but the CONNECT_PORT rotates every
# time Wireless debugging is toggled or the phone reboots. Re-run with
# --no-pair and the new port when that happens.

set -euo pipefail

PHONE_IP="${PHONE_IP:-}"
PAIR_PORT="${PAIR_PORT:-}"
PAIR_CODE="${PAIR_CODE:-}"
CONNECT_PORT="${CONNECT_PORT:-}"
DO_PAIR=1

usage() { sed -n '2,35p' "$0"; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --ip)            PHONE_IP="${2:?}"; shift 2 ;;
    --pair-port)     PAIR_PORT="${2:?}"; shift 2 ;;
    --pair-code)     PAIR_CODE="${2:?}"; shift 2 ;;
    --connect-port)  CONNECT_PORT="${2:?}"; shift 2 ;;
    --no-pair)       DO_PAIR=0; shift ;;
    -h|--help)       usage 0 ;;
    *) echo "Unknown arg: $1" >&2; usage 1 ;;
  esac
done

# ---------------------------------------------------------------------------
# Ensure adb is installed
# ---------------------------------------------------------------------------
install_adb() {
  echo "adb not found; attempting install..."
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update -y && sudo apt-get install -y android-tools-adb
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y android-tools
  elif command -v yum >/dev/null 2>&1; then
    sudo yum install -y android-tools
  elif command -v pacman >/dev/null 2>&1; then
    sudo pacman -Sy --noconfirm android-tools
  elif command -v pkg >/dev/null 2>&1; then
    pkg install -y android-tools   # Termux
  else
    echo "No known package manager. Install 'adb' (platform-tools) manually." >&2
    exit 1
  fi
}

command -v adb >/dev/null 2>&1 || install_adb
echo "adb: $(adb version | head -n1)"

# Reachability hint (non-fatal): confirm the phone is up on the tailnet.
if [ -n "$PHONE_IP" ] && command -v tailscale >/dev/null 2>&1; then
  tailscale status 2>/dev/null | grep -F "$PHONE_IP" >/dev/null \
    && echo "tailnet: $PHONE_IP is visible in 'tailscale status'" \
    || echo "warn: $PHONE_IP not seen in 'tailscale status' (is the phone online?)"
fi

# ---------------------------------------------------------------------------
# Pair (first time on this VM only)
# ---------------------------------------------------------------------------
if [ "$DO_PAIR" -eq 1 ]; then
  : "${PHONE_IP:?set PHONE_IP/--ip}"
  : "${PAIR_PORT:?set PAIR_PORT/--pair-port}"
  : "${PAIR_CODE:?set PAIR_CODE/--pair-code}"
  echo ">> adb pair ${PHONE_IP}:${PAIR_PORT}"
  # adb pair reads the code from stdin when not given inline on some versions;
  # pass it both ways for compatibility.
  printf '%s\n' "$PAIR_CODE" | adb pair "${PHONE_IP}:${PAIR_PORT}" "$PAIR_CODE" || {
    echo "Pairing failed. Re-open the pairing dialog (the pair port + code are" >&2
    echo "single-use and expire quickly) and try again." >&2
    exit 1
  }
fi

# ---------------------------------------------------------------------------
# Connect
# ---------------------------------------------------------------------------
: "${PHONE_IP:?set PHONE_IP/--ip}"
: "${CONNECT_PORT:?set CONNECT_PORT/--connect-port}"
echo ">> adb connect ${PHONE_IP}:${CONNECT_PORT}"
adb connect "${PHONE_IP}:${CONNECT_PORT}"

echo "== adb devices =="
adb devices -l

# ---------------------------------------------------------------------------
# Quick smoke test + wifi status readback
# ---------------------------------------------------------------------------
if adb -s "${PHONE_IP}:${CONNECT_PORT}" get-state >/dev/null 2>&1; then
  echo "model : $(adb -s "${PHONE_IP}:${CONNECT_PORT}" shell getprop ro.product.model | tr -d '\r')"
  echo "android: $(adb -s "${PHONE_IP}:${CONNECT_PORT}" shell getprop ro.build.version.release | tr -d '\r')"
  echo "== wifi status =="
  adb -s "${PHONE_IP}:${CONNECT_PORT}" shell cmd wifi status 2>/dev/null \
    || adb -s "${PHONE_IP}:${CONNECT_PORT}" shell dumpsys wifi | grep -iE 'mNetworkInfo|SSID|Wi-?Fi is' | head
  echo
  echo "Connected. Useful next commands:"
  echo "  adb -s ${PHONE_IP}:${CONNECT_PORT} shell input keyevent KEYCODE_WAKEUP"
  echo "  adb -s ${PHONE_IP}:${CONNECT_PORT} exec-out screencap -p > phone.png"
else
  echo "Phone not in 'device' state. If it says 'unauthorized', accept the" >&2
  echo "debugging prompt on the phone; if 'offline', re-run with --no-pair and" >&2
  echo "the current CONNECT_PORT from the Wireless-debugging screen." >&2
  exit 1
fi
