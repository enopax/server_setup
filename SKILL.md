# server_setup — Claude Code Skill

## What This Repo Is

A git-managed server configuration repo. All server state is defined here — **never edit files on the server directly via SSH**. Push to deploy: a post-receive hook runs `setup.sh`, which converges the server to match this repo.

## Architecture

```
Local clone → git push server main → post-receive hook
    → updates /root/config working copy
    → runs setup.sh
    → installs packages, syncs files, reloads changed services
```

### Key Principle: Folder = Server Path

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

### Secrets

This repo contains production secrets (`.env` files, deploy keys). Safe because it lives on the server as a bare git repo — **never push to GitHub**.

## How to Add a New App

1. Add the app name to `apps.conf`
2. Create `opt/<appname>/docker-compose.yml` — compose file with `image:` (no build)
3. Create `opt/<appname>/.env` — app secrets and config
4. Create `opt/<appname>/Caddyfile` — Caddy site block (e.g. `myapp.example.com { reverse_proxy localhost:3001 }`)
5. Create `etc/systemd/system/<appname>.service` — systemd oneshot service
6. Add deploy key to `home/deploy/authorized_keys` with forced command:
   ```
   command="/opt/deploy/deploy.sh <appname>",no-port-forwarding,no-X11-forwarding,no-agent-forwarding ssh-ed25519 AAAA...
   ```
7. Commit and push

## How to Remove an App

1. Remove the app name from `apps.conf`
2. Commit and push — `setup.sh` stops the service, removes Caddy config and systemd unit automatically
3. Optionally delete the `opt/<appname>/` and service file from the repo

## How to Change Domain

Edit the app's `opt/<appname>/Caddyfile` with the new domain. Update `server.env` if the server-wide domain changed. Commit and push.

## How to Rotate Secrets

Edit `opt/<appname>/.env` with new values. Commit and push. The service restarts automatically if its systemd unit changed, or trigger a deploy via SSH.

## How to Add a Deploy Key

1. Generate a new SSH key pair
2. Add the public key to `home/deploy/authorized_keys` with forced command for the target app
3. Commit and push
4. Use the private key in CI/CD (e.g. GitHub Actions secret `SERVER_SSH_KEY`)

## Fresh Server Setup

```bash
# 1. Clone and configure
git clone <this-repo> mysite_setup
cd mysite_setup
# Edit server.env (domain, email)
# Edit apps.conf (your app names)
# Add app files under opt/<appname>/

# 2. Bootstrap
./init-server.sh root@<server-ip>
git push server main

# 3. Verify
curl http://<server-ip>    # Should show hello app (or your app)
```

## Rules

- **Never edit files on the server directly** — all changes go through this repo
- **Never push this repo to GitHub** — it contains secrets
- **Always commit and push** — the server only updates on push
- **One app = one entry in apps.conf** — with matching files in `opt/<app>/` and `etc/systemd/system/`
