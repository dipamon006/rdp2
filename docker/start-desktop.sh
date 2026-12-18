#!/usr/bin/env bash
# Start GNOME + RDP inside a Docker container (no systemd) and publish it
# through the Azure frp relay. Runs as root from entrypoint.sh.
set -Eeuo pipefail

U="${DESKTOP_USER:-rdpuser}"
RDP_PORT=3389
REMOTE_PORT=13391   # 13389 = Windows, 13390 = GNOME RDP workflow

UID_N="$(id -u "$U")"
HOME_D="$(getent passwd "$U" | cut -d: -f6)"

VNC_PASSWORD="${VNC_PASSWORD:-}"
if (( ${#VNC_PASSWORD} < 12 )); then
  echo "VNC_PASSWORD missing or shorter than 12 characters." >&2
  echo "Pass it with: docker run -e VNC_PASSWORD ..." >&2
  exit 1
fi
# Same password for sudo.
echo "${U}:${VNC_PASSWORD}" | chpasswd

# --- Container fixes (no systemd/logind) ---
mkdir -p /run/dbus
if ! pgrep -f 'dbus-daemon --system' >/dev/null; then
  rm -f /run/dbus/pid /run/dbus/system_bus_socket
  dbus-daemon --system --fork
fi
# GNOME Shell treats /run/systemd/seats as "logind is running"; it is not.
rm -rf /run/systemd/seats
install -d -m 700 -o "$U" -g "$U" "/run/user/${UID_N}"
# Xwayland needs these world-writable sticky dirs (missing in a fresh container).
install -d -m 1777 /tmp/.X11-unix /tmp/.ICE-unix

# GNOME Remote Desktop mounts a FUSE filesystem for clipboard file copy and
# exits if it cannot. Needs docker run --privileged.
if [[ -e /dev/fuse ]]; then
  chmod 666 /dev/fuse
else
  echo "WARNING: /dev/fuse missing; RDP will drop on connect. Use docker run --privileged." >&2
fi

# --- TLS certificate for RDP (once) ---
GRD="$HOME_D/.local/share/gnome-remote-desktop"
install -d -m 700 -o "$U" -g "$U" "$HOME_D/.local" "$HOME_D/.local/share" "$GRD"
if [[ ! -s "$GRD/tls.crt" ]]; then
  openssl req -new -newkey rsa:4096 -days 3650 -nodes -x509 -subj "/CN=docker-gnome" \
    -keyout "$GRD/tls.key" -out "$GRD/tls.crt" 2>/dev/null
  chown "$U:$U" "$GRD/tls.key" "$GRD/tls.crt"; chmod 600 "$GRD/tls.key"
fi

# --- (Re)start the session ---
pkill -u "$U" -f '^dbus-run-session -- /usr/local/bin/gnome-rdp-session' 2>/dev/null || true
for p in gnome-shell Xwayland pipewire pipewire-pulse wireplumber; do
  pkill -u "$U" -x "$p" 2>/dev/null || true
done
pkill -u "$U" -f '^/usr/libexec/(gsd-|gnome-remote-desktop-daemon)' 2>/dev/null || true
sleep 2

# Clean env: inherited variables (XDG_*, DBUS_*) break GNOME.
runuser -u "$U" -- env -i "HOME=$HOME_D" "USER=$U" "LOGNAME=$U" SHELL=/bin/bash \
  PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 "RDP_PASSWORD=$VNC_PASSWORD" \
  setsid dbus-run-session -- /usr/local/bin/gnome-rdp-session \
  >/tmp/gnome-rdp-session.log 2>&1 < /dev/null &

for _ in $(seq 1 45); do
  ss -ltn | grep -q ":${RDP_PORT} " && break
  sleep 2
done
if ss -ltn | grep -q ":${RDP_PORT} "; then
  echo "GNOME Remote Desktop is listening on ${RDP_PORT}."
else
  echo "WARNING: RDP server did not start. Logs: $HOME_D/.cache/desktop-logs/" >&2
  tail -n 20 "$HOME_D/.cache/desktop-logs/gnome-shell.log" >&2 || true
fi

# --- Azure relay (frp) ---
RELAY=""
if [[ -n "${FRP_SERVER:-}" && -n "${FRP_TOKEN:-}" ]]; then
  install -d -m 755 /etc/frp
  umask 077
  cat > /etc/frp/frpc.toml <<TOML
serverAddr = "${FRP_SERVER}"
serverPort = 47391
loginFailExit = false
auth.method = "token"
auth.token = "${FRP_TOKEN}"
transport.tls.enable = true
log.to = "/var/log/frpc.log"

[[proxies]]
name = "rdp-gnome-docker"
type = "tcp"
localIP = "127.0.0.1"
localPort = ${RDP_PORT}
remotePort = ${REMOTE_PORT}
TOML
  umask 022
  frpc verify -c /etc/frp/frpc.toml >/dev/null
  pkill -x frpc 2>/dev/null || true
  : > /var/log/frpc.log
  setsid nohup frpc -c /etc/frp/frpc.toml >/dev/null 2>&1 < /dev/null &
  for _ in $(seq 1 20); do
    grep -q 'start proxy success' /var/log/frpc.log 2>/dev/null && break
    sleep 1
  done
  if grep -q 'start proxy success' /var/log/frpc.log; then
    RELAY="${FRP_SERVER}:${REMOTE_PORT}"
  else
    echo "WARNING: relay not connected. Log:" >&2
    tail -n 20 /var/log/frpc.log >&2 || true
  fi
else
  echo "FRP_SERVER / FRP_TOKEN not set: relay skipped."
fi

echo "============================================"
echo " GNOME RDP READY"
[[ -n "$RELAY" ]] && echo " Relay : ${RELAY}"
echo " Login : user ${U}, password = VNC_PASSWORD"
echo "============================================"
