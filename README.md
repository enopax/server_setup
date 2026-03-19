# Server Setup

Generic, git-managed server configuration for Docker apps with Caddy reverse proxy. Clone, configure, push — your server converges.

## How It Works

This repo is the single source of truth for server configuration. A bare git repo (`/root/config.git`) on the server has a `post-receive` hook that runs `setup.sh` on every push.

```
Local clone                    Server
─────────────────────────────────────────────────
git push server main      →   post-receive hook
                          →   updates /root/config/ working copy
                          →   runs setup.sh
                          →   syncs files, reloads changed services
```

`setup.sh` is idempotent — safe to run on a fresh server or repeatedly. It:

1. Installs packages if missing (Docker, Caddy, fail2ban, UFW)
2. Configures the deploy user (forced-command SSH, docker group)
3. Reads `apps.conf` and for each app: syncs files, configures Caddy, enables systemd service
4. Cleans up removed apps (stopped services, removed Caddy configs)
5. Reloads only changed services
6. Configures the firewall (SSH, HTTP, HTTPS only)

## Repository Structure

```
server_setup/
├── server.env                              # Server-wide config (domain, email, deploy user)
├── apps.conf                               # Active apps (one per line)
├── etc/
│   ├── caddy/
│   │   └── Caddyfile                       # Global Caddy config (imports per-app configs)
│   └── systemd/system/
│       └── hello.service                   # Example app systemd service
├── home/
│   └── deploy/
│       └── authorized_keys                 # Deploy SSH keys (forced command per app)
├── opt/
│   ├── deploy/
│   │   └── deploy.sh                       # App-aware deploy script
│   └── hello/                              # Example app (ships enabled)
│       ├── docker-compose.yml
│       ├── .env
│       └── Caddyfile
├── root/
│   └── setup.sh                            # Idempotent setup script
├── git_push_hook.sh                        # Post-receive hook source
├── init-server.sh                          # Bootstrap script
├── server-create.yaml                      # Cloud provider server spec (optional)
├── SKILL.md                                # Claude Code skill
└── .gitignore
```

### Folder = Server Path

The repo mirrors the server filesystem:
- `etc/caddy/Caddyfile` → `/etc/caddy/Caddyfile`
- `etc/systemd/system/hello.service` → `/etc/systemd/system/hello.service`
- `opt/hello/` → `/opt/hello/`

### Per-App Structure

Each app in `opt/<appname>/` has:
- `docker-compose.yml` — compose file (uses `image:`, no build)
- `.env` — app secrets and config
- `Caddyfile` — Caddy site block for reverse proxy

Plus a systemd service at `etc/systemd/system/<appname>.service`.

## Fresh Server Setup

### 1. Create the server

```bash
hcloud server create --name myserver --type cpx22 --location nbg1 \
    --image ubuntu-24.04 --ssh-key my-key
```

### 2. Clone and configure

```bash
git clone git@github.com:enopax/server_setup.git mysite_setup
cd mysite_setup
```

Edit `server.env` with your domain and email. The repo ships with `hello` in `apps.conf` — a minimal nginx app that proves the pipeline works.

### 3. Bootstrap the server

```bash
./init-server.sh root@<server-ip>
git push server main
```

This installs Docker, Caddy, fail2ban, firewall, deploy user, and starts the hello app. Visit `http://<server-ip>` — you should see the nginx welcome page.

### 4. Add your real app

```bash
mkdir -p opt/myapp
# Create docker-compose.yml, .env, Caddyfile
cp etc/systemd/system/hello.service etc/systemd/system/myapp.service
# Edit the service file for your app

echo "myapp" > apps.conf    # Replace hello with your app
git add -A && git commit -m "feat: add myapp"
git push server main
```

The hello app is automatically cleaned up.

### 5. Configure CI/CD

Add deploy key to `home/deploy/authorized_keys`:
```
command="/opt/deploy/deploy.sh myapp",no-port-forwarding,no-X11-forwarding,no-agent-forwarding ssh-ed25519 AAAA... my-deploy-key
```

In your GitHub repo secrets:
- `SERVER_HOST` — server IP or domain
- `SERVER_SSH_KEY` — contents of deploy private key

### 6. Point DNS

Point your domain to the server IP. Caddy auto-provisions TLS.

## Common Operations

### Update app config
Edit files under `opt/<appname>/`, commit, push.

### Add a new app
Add name to `apps.conf`, create `opt/<appname>/` files and systemd service, commit, push.

### Remove an app
Remove from `apps.conf`, commit, push. Service is stopped and cleaned up automatically.

### Rotate secrets
Edit `opt/<appname>/.env`, commit, push.

### Update Caddy config
Edit `opt/<appname>/Caddyfile` or `etc/caddy/Caddyfile`, commit, push. Caddy reloads automatically.

### Manual setup run
```bash
ssh root@<server-ip> 'cd /root/config && git pull && bash root/setup.sh'
```

## Secrets

This repo contains production secrets (`.env` files, deploy keys). This is safe because the repo lives on the server as a bare git repo — it is **not on GitHub**. The local clone is accessed via SSH as root.

## Security Model

- **Root SSH**: only for init and emergency access
- **Deploy user**: forced-command SSH — can only trigger `deploy.sh` for their assigned app
- **Firewall**: UFW allows only SSH (22), HTTP (80), HTTPS (443)
- **fail2ban**: brute-force protection
- **Caddy**: automatic HTTPS via Let's Encrypt
- **Secrets**: `.env` files set to mode 600, never logged
