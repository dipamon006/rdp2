#!/usr/bin/env bash
# Windows 11 in a GitHub Codespace, reachable over RDP through the Azure relay.
# Uses the ready-made dockur/windows image (QEMU + KVM), so nothing to build.
#
# Run in a codespace terminal:   bash windows/run-windows.sh
# Other versions: WIN_VERSION=11l (Win 11 LTSC), 10, 10l (Win 10 LTSC) bash windows/run-windows.sh
# Needs VNC_PASSWORD (12+ chars), FRP_SERVER, FRP_TOKEN as env vars
# (Codespaces secrets, or export them first).
set -Eeuo pipefail

FRP_VERSION=0.72.0
REMOTE_PORT=13392          # 13389 Windows workflow, 13390/13391 GNOME
DISK_GB=64                 # Windows 11 setup fails on smaller disks
IMAGE=ghcr.io/dockur/windows:latest
NAME=windows

VNC_PASSWORD="${VNC_PASSWORD:-}"
if (( ${#VNC_PASSWORD} < 12 )); then
  echo "VNC_PASSWORD missing or shorter than 12 characters." >&2; exit 1
fi
if [[ -z "${FRP_SERVER:-}" || -z "${FRP_TOKEN:-}" ]]; then
  echo "FRP_SERVER and FRP_TOKEN must be set." >&2; exit 1
fi
if [[ ! -e /dev/kvm ]]; then
  echo "No /dev/kvm in this codespace: Windows would be ~10x slower. Stopping." >&2
  exit 1
fi
sudo chmod 666 /dev/kvm

# Disk: use whichever of /workspaces or /tmp has room for the VM disk.
# /tmp is a big scratch disk in Codespaces but may be wiped when the
# codespace stops; /workspaces always survives (32 GB on 2/4-core, 64 GB on 8-core).
if [[ -z "${STORAGE:-}" ]]; then
  for d in /workspaces /tmp; do
    if [[ -d "$d/win11" ]]; then STORAGE="$d/win11"; break; fi   # reuse existing VM
  done
fi
if [[ -z "${STORAGE:-}" ]]; then
  for d in /workspaces /tmp; do
    free=$(df -BG --output=avail "$d" | tail -1 | tr -dc 0-9)
    if (( free >= DISK_GB + 5 )); then STORAGE="$d/win11"; break; fi
  done
fi
if [[ -z "${STORAGE:-}" ]]; then
  echo "No disk with $((DISK_GB + 5)) GB free (check: df -h). Stopping." >&2; exit 1
fi
case "$STORAGE" in
  /tmp/*) echo "Storage: $STORAGE  (NOTE: /tmp may be wiped when the codespace stops; Windows would reinstall)";;
  *)      echo "Storage: $STORAGE";;
esac

# --- Windows VM container ---
if docker container inspect "$NAME" >/dev/null 2>&1; then
  echo "Starting existing Windows container..."
  docker start "$NAME" >/dev/null
else
  echo "Creating Windows ${WIN_VERSION:-11} container (first run downloads ~6 GB and installs, 20-40 min)..."
  mkdir -p "$STORAGE"
  # RDP only on localhost (frpc forwards it); 8006 = web viewer to watch the install.
  docker run -d --name "$NAME" \
    --device /dev/kvm --device /dev/net/tun --cap-add NET_ADMIN \
    -e VERSION="${WIN_VERSION:-11}" \
    -e USERNAME=rdpuser -e PASSWORD="$VNC_PASSWORD" \
    -e RAM_SIZE=half -e CPU_CORES=max -e DISK_SIZE="${DISK_GB}G" \
    -p 127.0.0.1:3389:3389/tcp -p 127.0.0.1:3389:3389/udp -p 8006:8006 \
    -v "$STORAGE:/storage" \
    --restart on-failure --stop-timeout 120 \
    "$IMAGE" >/dev/null
fi

# --- frp client (runs in the codespace, not in the container) ---
BIN="$HOME/.local/bin/frpc"
if [[ ! -x "$BIN" ]]; then
  mkdir -p "$HOME/.local/bin"
  curl -fsSL "https://github.com/fatedier/frp/releases/download/v${FRP_VERSION}/frp_${FRP_VERSION}_linux_amd64.tar.gz" \
    | tar -xz -C /tmp
  install -m 755 "/tmp/frp_${FRP_VERSION}_linux_amd64/frpc" "$BIN"
  rm -rf "/tmp/frp_${FRP_VERSION}_linux_amd64"
fi

CONF="$HOME/.config/frp/frpc-windows.toml"
LOG="$HOME/.cache/frpc-windows.log"
mkdir -p "$(dirname "$CONF")" "$(dirname "$LOG")"
umask 077
cat > "$CONF" <<TOML
serverAddr = "${FRP_SERVER}"
serverPort = 47391
loginFailExit = false
auth.method = "token"
auth.token = "${FRP_TOKEN}"
transport.tls.enable = true
log.to = "${LOG}"

[[proxies]]
name = "rdp-win11-codespace"
type = "tcp"
localIP = "127.0.0.1"
localPort = 3389
remotePort = ${REMOTE_PORT}
TOML
umask 022
"$BIN" verify -c "$CONF" >/dev/null

pkill -f "frpc -c $CONF" 2>/dev/null || true
: > "$LOG"
setsid nohup "$BIN" -c "$CONF" >/dev/null 2>&1 < /dev/null &
for _ in $(seq 1 20); do
  grep -q 'start proxy success' "$LOG" && break
  sleep 1
done
if ! grep -q 'start proxy success' "$LOG"; then
  echo "WARNING: relay not connected:" >&2; tail -n 20 "$LOG" >&2
fi

cat <<INFO
============================================
 WINDOWS 11 STARTING
 Watch install : Ports tab -> port 8006 -> open in browser
                 or: docker logs -f ${NAME}
 RDP (when the desktop shows on 8006):
   ${FRP_SERVER}:${REMOTE_PORT}
   user rdpuser, password = VNC_PASSWORD
 Stop  : docker stop ${NAME}
 Start : bash windows/run-windows.sh
============================================
INFO
