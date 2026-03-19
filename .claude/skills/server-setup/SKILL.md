---
name: server-setup
description: Manage server config — add/remove apps, change domains, rotate secrets, configure deploy keys
argument-hint: "[add-app|remove-app|change-domain|rotate-secrets|add-deploy-key|setup-server]"
---

# server_setup — Git-Managed Server Configuration

You are working in a server configuration repo. All server state is defined here. **Never suggest editing files on the server directly via SSH.** The deployment flow is: edit files → commit → `git push server main` → post-receive hook runs `setup.sh` → server converges.

## Architecture

```
Local clone → git push server main → post-receive hook
    → updates /root/config working copy
    → runs setup.sh
    → installs packages, syncs files, reloads changed services
```

### Folder = Server Path

The repo structure mirrors the server filesystem:
- `etc/caddy/` → `/etc/caddy/`
- `etc/systemd/system/` → `/etc/systemd/system/`
- `opt/<appname>/` → `/opt/<appname>/`
- `home/deploy/` → `/home/deploy/`

### Config Files

- **`server.env`** — server-wide settings (domain, email, deploy user). NOT app-specific.
- **`apps.conf`** — list of active app names, one per line. `setup.sh` iterates this list.
- **`opt/<app>/`** — per-app directory with `docker-compose.yml`, `.env`, and `Caddyfile`.
- **`etc/systemd/system/<app>.service`** — systemd unit for each app.

## Operations

### Add a New App

When the user asks to add an app (e.g. `/server-setup add-app myapp`):

1. Add the app name to `apps.conf`
2. Create `opt/<appname>/docker-compose.yml` — compose file with `image:` from a registry (no build)
3. Create `opt/<appname>/.env` — app secrets and config
4. Create `opt/<appname>/Caddyfile` — Caddy site block:
   ```
   myapp.example.com {
       reverse_proxy localhost:<port>
   }
   ```
5. Create `etc/systemd/system/<appname>.service` — use `hello.service` as a template:
   ```ini
   [Unit]
   Description=<App Name>
   Requires=docker.service
   After=docker.service

   [Service]
   Type=oneshot
   RemainAfterExit=yes
   WorkingDirectory=/opt/<appname>
   ExecStart=/usr/bin/docker compose up -d
   ExecStop=/usr/bin/docker compose down
   TimeoutStartSec=0

   [Install]
   WantedBy=multi-user.target
   ```
6. Add deploy key to `home/deploy/authorized_keys`:
   ```
   command="/opt/deploy/deploy.sh <appname>",no-port-forwarding,no-X11-forwarding,no-agent-forwarding ssh-ed25519 AAAA... <appname>-deploy-key
   ```
7. Remind the user to commit and `git push server main`

### Remove an App

1. Remove the app name from `apps.conf`
2. Optionally delete `opt/<appname>/` directory and `etc/systemd/system/<appname>.service`
3. `setup.sh` automatically stops the service, removes Caddy config and systemd unit on next push

### Change Domain

Edit the app's `opt/<appname>/Caddyfile` with the new domain. Update `server.env` if the server-wide domain changed.

### Rotate Secrets

Edit `opt/<appname>/.env` with new values. The app needs a restart — either change the systemd unit to force it, or the user triggers a deploy via SSH.

### Add a Deploy Key

1. Generate: `ssh-keygen -t ed25519 -C "<appname>-deploy-key" -f <appname>-deploy`
2. Add public key to `home/deploy/authorized_keys` with forced command for the target app
3. Private key goes into CI/CD secrets (e.g. GitHub Actions `SERVER_SSH_KEY`)

### Fresh Server Setup

```bash
./init-server.sh root@<server-ip>
git push server main
```

## Rules

- **Never edit files on the server directly** — all changes go through this repo
- **Never push this repo to GitHub** — it contains production secrets in `.env` files
- **Always remind the user to commit and push** — the server only updates on push
- **One app = one entry in apps.conf** — with matching files in `opt/<app>/` and `etc/systemd/system/`
- **Ports must not conflict** — check existing apps before assigning a port
- **Use the hello app as a template** — copy and modify its files for new apps
