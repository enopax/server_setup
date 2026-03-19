#!/bin/bash
# Bootstrap a fresh server with the bare config repo and post-receive hook.
# Usage: ./init-server.sh root@<server-ip>
set -euo pipefail

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 root@<server-ip>"
    exit 1
fi

HOST="$1"

echo "Creating bare repo on $HOST..."
ssh "$HOST" 'git init --bare /root/config.git'

echo "Installing post-receive hook..."
scp git_push_hook.sh "$HOST:/root/config.git/hooks/post-receive"
ssh "$HOST" 'chmod +x /root/config.git/hooks/post-receive'

# Add git remote if it doesn't exist
if ! git remote get-url server &>/dev/null; then
    git remote add server "$HOST:/root/config.git"
    echo "Added git remote 'server'"
else
    echo "Git remote 'server' already exists"
fi

echo ""
echo "Ready. Run:"
echo "  git push server main"
