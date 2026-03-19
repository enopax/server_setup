#!/usr/bin/env bash
# Idempotent server setup & sync script
# Safe to run on a fresh server or repeatedly after config changes
#
# Flow: push to config.git → post-receive hook → /root/setup.sh

set -euo pipefail

CONFIG_DIR="/root/config"
LOG_FILE="/var/log/setup.log"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"; }

log "=== Setup started ==="

cd "$CONFIG_DIR"

# Load server-wide config
# shellcheck source=/dev/null
. "$CONFIG_DIR/server.env"

# Show last change info (unset GIT_DIR to avoid interference from post-receive hook)
SETUP_MODIFIED=$(stat -c '%y' "$CONFIG_DIR/root/setup.sh" 2>/dev/null | cut -d. -f1)
CONFIG_COMMIT=$(unset GIT_DIR; git -C "$CONFIG_DIR" log -1 --format='%ci %s' 2>/dev/null)
log "setup.sh last modified: ${SETUP_MODIFIED:-unknown}"
log "Config repo last commit: ${CONFIG_COMMIT:-unknown}"

# --- Packages ---

export DEBIAN_FRONTEND=noninteractive

if ! command -v docker &>/dev/null; then
    log "Installing Docker..."
    curl -fsSL https://get.docker.com | sh >> "$LOG_FILE" 2>&1
    systemctl enable docker
    systemctl start docker
    log "Docker installed"
fi

if ! command -v caddy &>/dev/null; then
    log "Installing Caddy..."
    apt-get install -y -qq debian-keyring debian-archive-keyring apt-transport-https curl >> "$LOG_FILE" 2>&1
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg 2>/dev/null
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -qq >> "$LOG_FILE" 2>&1
    apt-get install -y -qq caddy >> "$LOG_FILE" 2>&1
    systemctl enable caddy
    log "Caddy installed"
fi

if ! dpkg -s fail2ban &>/dev/null 2>&1; then
    log "Installing fail2ban..."
    apt-get update -qq >> "$LOG_FILE" 2>&1
    apt-get install -y -qq ufw fail2ban >> "$LOG_FILE" 2>&1
    systemctl enable fail2ban
    systemctl start fail2ban
    log "fail2ban installed"
fi

# --- Deploy user ---

if ! id "$DEPLOY_USER" &>/dev/null; then
    log "Creating deploy user..."
    useradd -m -s /bin/sh "$DEPLOY_USER"
fi

# Minimal shell for SSH forced command execution
usermod -s /bin/sh "$DEPLOY_USER" 2>/dev/null || true
usermod -aG docker "$DEPLOY_USER" 2>/dev/null || true

# Deploy user SSH keys
mkdir -p "/home/$DEPLOY_USER/.ssh"
if [[ -f "$CONFIG_DIR/home/deploy/authorized_keys" ]]; then
    cp "$CONFIG_DIR/home/deploy/authorized_keys" "/home/$DEPLOY_USER/.ssh/authorized_keys"
else
    touch "/home/$DEPLOY_USER/.ssh/authorized_keys"
fi
chmod 700 "/home/$DEPLOY_USER/.ssh"
chmod 600 "/home/$DEPLOY_USER/.ssh/authorized_keys"
chown -R "$DEPLOY_USER:$DEPLOY_USER" "/home/$DEPLOY_USER/.ssh"

# Sudoers — allow deploy user to restart any app service listed in apps.conf
SUDOERS_LINES=""
while IFS= read -r app || [[ -n "$app" ]]; do
    app=$(echo "$app" | xargs)
    [[ -z "$app" || "$app" == \#* ]] && continue
    SUDOERS_LINES+="$DEPLOY_USER ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart $app\n"
done < "$CONFIG_DIR/apps.conf"
printf "%b" "$SUDOERS_LINES" > /etc/sudoers.d/deploy
chmod 440 /etc/sudoers.d/deploy
log "Deploy user configured"

# --- Deploy script ---

mkdir -p /opt/deploy
rsync -a "$CONFIG_DIR/opt/deploy/" /opt/deploy/
chmod +x /opt/deploy/*.sh
log "Deploy script synced"

# --- Deploy log ---

touch /var/log/deploy.log
chown "$DEPLOY_USER:$DEPLOY_USER" /var/log/deploy.log

# --- Caddy global config ---

mkdir -p /etc/caddy /etc/caddy/apps /var/log/caddy
export CADDY_EMAIL
if ! diff -q "$CONFIG_DIR/etc/caddy/Caddyfile" /etc/caddy/Caddyfile &>/dev/null 2>&1; then
    cp "$CONFIG_DIR/etc/caddy/Caddyfile" /etc/caddy/Caddyfile
    chown caddy:caddy /var/log/caddy
fi

# --- Per-app setup ---

CADDY_CHANGED=false
SYSTEMD_CHANGED=false

while IFS= read -r app || [[ -n "$app" ]]; do
    app=$(echo "$app" | xargs)
    [[ -z "$app" || "$app" == \#* ]] && continue

    log "Setting up app: $app"

    # Sync app files to /opt/<app>/
    rsync -a "$CONFIG_DIR/opt/$app/" "/opt/$app/"
    chmod 600 "/opt/$app/.env" 2>/dev/null || true

    # Copy Caddy config
    if [[ -f "$CONFIG_DIR/opt/$app/Caddyfile" ]]; then
        if ! diff -q "$CONFIG_DIR/opt/$app/Caddyfile" "/etc/caddy/apps/$app.conf" &>/dev/null 2>&1; then
            cp "$CONFIG_DIR/opt/$app/Caddyfile" "/etc/caddy/apps/$app.conf"
            CADDY_CHANGED=true
            log "  Caddy config updated"
        fi
    fi

    # Copy and enable systemd service
    if [[ -f "$CONFIG_DIR/etc/systemd/system/$app.service" ]]; then
        if ! diff -q "$CONFIG_DIR/etc/systemd/system/$app.service" "/etc/systemd/system/$app.service" &>/dev/null 2>&1; then
            cp "$CONFIG_DIR/etc/systemd/system/$app.service" "/etc/systemd/system/$app.service"
            SYSTEMD_CHANGED=true
            log "  Systemd service updated"
        fi
        systemctl enable "$app.service" 2>/dev/null || true
        if systemctl is-active --quiet "$app"; then
            if [[ "$SYSTEMD_CHANGED" == true ]]; then
                systemctl restart "$app"
                log "  Service restarted"
            fi
        else
            systemctl start "$app"
            log "  Service started"
        fi
    fi

done < "$CONFIG_DIR/apps.conf"

# --- Cleanup removed apps ---

for conf in /etc/caddy/apps/*.conf; do
    [[ -f "$conf" ]] || continue
    app=$(basename "$conf" .conf)
    if ! grep -qx "$app" "$CONFIG_DIR/apps.conf" 2>/dev/null; then
        rm "$conf"
        CADDY_CHANGED=true
        systemctl stop "$app" 2>/dev/null || true
        systemctl disable "$app" 2>/dev/null || true
        rm -f "/etc/systemd/system/$app.service"
        SYSTEMD_CHANGED=true
        log "Removed app: $app"
    fi
done

# --- Reload services ---

if [[ "$SYSTEMD_CHANGED" == true ]]; then
    systemctl daemon-reload
    log "Systemd reloaded"
fi

if [[ "$CADDY_CHANGED" == true ]]; then
    if systemctl is-active --quiet caddy; then
        systemctl reload caddy
        log "Caddy reloaded"
    else
        systemctl start caddy
        log "Caddy started"
    fi
else
    if ! systemctl is-active --quiet caddy; then
        systemctl start caddy
        log "Caddy started"
    fi
fi

# --- Git hook ---

HOOK_FILE="/root/config.git/hooks/post-receive"
if [[ -d /root/config.git ]] && ! diff -q "$CONFIG_DIR/git_push_hook.sh" "$HOOK_FILE" &>/dev/null 2>&1; then
    cp "$CONFIG_DIR/git_push_hook.sh" "$HOOK_FILE"
    chmod +x "$HOOK_FILE"
    log "Post-receive hook updated"
fi

# --- Firewall ---

if ! ufw status | grep -q "Status: active"; then
    log "Configuring firewall..."
    ufw --force reset >> "$LOG_FILE" 2>&1
    ufw default deny incoming >> "$LOG_FILE" 2>&1
    ufw default allow outgoing >> "$LOG_FILE" 2>&1
    ufw allow 22/tcp >> "$LOG_FILE" 2>&1
    ufw allow 80/tcp >> "$LOG_FILE" 2>&1
    ufw allow 443/tcp >> "$LOG_FILE" 2>&1
    ufw --force enable >> "$LOG_FILE" 2>&1
    log "Firewall configured"
fi

log "=== Setup completed ==="
