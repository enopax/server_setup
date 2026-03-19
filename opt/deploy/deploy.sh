#!/bin/bash
# App-aware deploy script — called via SSH forced command
# Usage: deploy.sh <appname>
#
# authorized_keys entry:
#   command="/opt/deploy/deploy.sh myapp",no-port-forwarding,... ssh-ed25519 AAAA...
set -euo pipefail

APP="${1:-}"
LOG_FILE="/var/log/deploy.log"

if [[ -z "$APP" ]]; then
    echo "ERROR: No app name provided" >&2
    exit 1
fi

if [[ ! -d "/opt/$APP" ]]; then
    echo "ERROR: App directory /opt/$APP does not exist" >&2
    exit 1
fi

log() {
    echo "[$(date +"%Y-%m-%d %H:%M:%S")] [$APP] $1" | tee -a "$LOG_FILE"
}

log "=== Starting deployment ==="

# Pull the image defined in the app's compose file
IMAGE=$(grep "image:" "/opt/$APP/docker-compose.yml" | head -1 | awk '{print $2}')

if [[ -n "$IMAGE" ]]; then
    log "Pulling image: $IMAGE"
    docker pull "$IMAGE" >> "$LOG_FILE" 2>&1 || { log "ERROR: Failed to pull image"; exit 1; }
else
    log "No image found in compose file, skipping pull"
fi

log "Restarting $APP service..."
sudo /usr/bin/systemctl restart "$APP" >> "$LOG_FILE" 2>&1

log "Cleaning up old images..."
docker image prune -f >> "$LOG_FILE" 2>&1

log "=== Deployment completed ==="
