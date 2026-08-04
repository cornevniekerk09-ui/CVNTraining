# hermes-vm-access

Operator tooling to give the **agent running on your Oracle Cloud VM** device
reach — read your last Hermes session, drive your **phone** over adb, and SSH
into your **laptops** — all across your **Tailscale** tailnet.

> **Why these are scripts you run on the VM, not something the assistant runs
> for you here:** the Claude Code cloud session that generated this is
> sandboxed — its only outbound path is HTTPS through a TLS-intercepting proxy,
> which cannot join a tailnet (Tailscale pins its control cert; the proxy
> breaks it) and cannot open SSH/adb. The agent that *can* do all this is the
> CLI already on your VM: it's a real tailnet node with unrestricted
> networking. These scripts hand that agent (or you) a correct, repeatable path.

Everything here operates on **your own devices**. Treat the access it opens
accordingly — see [Security](#security).

## Prerequisites

- **Tailscale up on every device**: the VM, the phone, and both laptops, all in
  the same tailnet. Confirm on the VM with `tailscale status` — you should see
  each device and its `100.x.y.z` address.
- **Phone**: Developer options → **Wireless debugging** turned on.
- **Laptops**: an SSH server reachable over the tailnet — either OpenSSH
  running, or **Tailscale SSH** enabled in your tailnet ACLs (recommended; then
  you don't manage keys at all).
- On the VM: `bash`, and `sqlite3` for the richer session view (optional).

Find tailnet addresses:

```bash
tailscale status              # names + 100.x.y.z for every node
tailscale ip -4 <device>      # just the IPv4 tailnet address
```

## 1. Read the last Hermes session

See what the last/live Hermes run was doing and where it got stuck.

```bash
./read-last-hermes-session.sh            # newest session + recent agent.log
./read-last-hermes-session.sh -n 3       # three newest sessions
./read-last-hermes-session.sh -s <id>    # a specific session id
```

It reads from `$HERMES_HOME` (default `~/.hermes`):
`state.db` (SQLite `sessions`/`messages`), then falls back to
`sessions/<id>.jsonl`, and always tails `logs/agent.log`. Inside the Hermes CLI
the interactive equivalents are `/sessions` and `/resume`.

## 2. Phone over adb (tailnet)

On the phone, open **Wireless debugging**:
- "Pair device with pairing code" → shows `IP:PAIR_PORT` + a 6-digit code
  (single-use, expires fast).
- The main screen shows `IP:CONNECT_PORT` (the persistent connect port).

Use the phone's **tailnet** IP (`100.x.y.z`), not its Wi‑Fi LAN IP.

```bash
# First time on this VM (pair + connect):
PHONE_IP=100.x.y.z PAIR_PORT=41111 PAIR_CODE=123456 CONNECT_PORT=39999 \
    ./setup-adb-tailnet.sh

# Later (already paired; port rotated after reboot/toggle):
./setup-adb-tailnet.sh --ip 100.x.y.z --connect-port <new-port> --no-pair
```

It installs `adb` if missing, pairs, connects, verifies `adb devices`, and
prints the phone model + Wi‑Fi status. Then, e.g.:

```bash
adb -s 100.x.y.z:PORT exec-out screencap -p > phone.png     # screenshot
adb -s 100.x.y.z:PORT shell input keyevent KEYCODE_WAKEUP   # wake
adb -s 100.x.y.z:PORT shell cmd wifi status                 # what wifi it's on
```

> Pairing persists across reboots; the **connect port rotates** whenever
> Wireless debugging is toggled or the phone reboots — re-run with `--no-pair`
> and the new port.

## 3. Laptops over SSH (tailnet)

```bash
./setup-laptop-ssh.sh laptop-1 laptop-2          # MagicDNS names
./setup-laptop-ssh.sh 100.101.1.5 100.101.1.6    # or tailnet IPs
# override the remote user: SSH_USER=corne ./setup-laptop-ssh.sh laptop-1
```

It ensures an ed25519 key, writes `~/.ssh/config` aliases, and — only if
passwordless SSH doesn't already work — copies the key with `ssh-copy-id`. If
your tailnet uses **Tailscale SSH**, `ssh <alias>` just works and no key copy
happens. Verify:

```bash
ssh laptop-1 'hostname && whoami'
```

This is the clean way to reach "the other laptop" the earlier Hermes session
was fighting to access — a stable key-based route instead of ad-hoc attempts.

## Wifi / network enumeration cheatsheet

The **VM has no wifi** (it's a cloud host). Read wifi from the devices:

| Target | Command |
| --- | --- |
| Phone (via adb) | `adb -s <ip:port> shell cmd wifi status` · `... dumpsys wifi` |
| Linux laptop (via ssh) | `ssh <alias> nmcli -t -f active,ssid,signal dev wifi` · `iw dev` |
| macOS laptop (via ssh) | `ssh <alias> system_profiler SPAirPortDataType` |
| Tailnet overview | `tailscale status` · `tailscale netcheck` |

## Security

These scripts open real control paths to your devices — keep them tight:

- **adb-over-tailnet = full device control.** Anyone who can reach the phone's
  connect port on the tailnet can drive it. Restrict with **Tailscale ACLs** so
  only the VM may reach the phone's adb port; don't expose adb on the public
  internet or LAN.
- **SSH**: keys, never passwords. Prefer **Tailscale SSH** + ACLs so access is
  centrally governed and auditable. The generated key is `~/.ssh/id_ed25519`
  (mode 600); guard it like any credential.
- Keep Hermes secrets (`~/.hermes/.env`, `state.db`) at `chmod 600` and never
  commit them. Nothing in this directory contains secrets — all IPs, ports,
  codes, and hostnames are passed at runtime.
- Pairing codes / connect ports are short-lived by design; that's a feature —
  re-pair rather than trying to make them permanent.
