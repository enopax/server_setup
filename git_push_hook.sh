#!/bin/bash
# Post-receive hook for /root/config.git
#
# This is the bootstrap mechanism for server configuration.
# It lives at: /root/config.git/hooks/post-receive
#
# Install on a fresh server:
#   scp git_push_hook.sh root@<server-ip>:/root/config.git/hooks/post-receive
#
# This hook cannot manage itself — it must be updated manually if changed.

CONFIG_DIR="/root/config"

# Unset GIT_DIR set by git's hook environment — it breaks all git -C calls
unset GIT_DIR

# Clone or update working copy
if [[ ! -d "$CONFIG_DIR" ]]; then
    git clone /root/config.git "$CONFIG_DIR"
else
    git -C "$CONFIG_DIR" fetch origin
    git -C "$CONFIG_DIR" reset --hard origin/main
fi

# Run setup directly from working copy
if [[ -f "$CONFIG_DIR/root/setup.sh" ]]; then
    bash "$CONFIG_DIR/root/setup.sh"
fi
