#!/usr/bin/env bash
# Container entrypoint: start the desktop and relay, then stay up.
# Runs again on every "docker start".
set -u
/usr/local/bin/start-desktop || { echo "start-desktop failed"; exit 1; }
echo "Container running. Logs: docker logs -f <name>"
# Stay alive; show relay log so "docker logs -f" is useful.
exec tail -n 0 -F /var/log/frpc.log
