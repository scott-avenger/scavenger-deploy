#!/bin/bash
# =========================================
# Scavenger Agent — Deployment Script
# =========================================
# Usage:
#   curl -sL https://raw.githubusercontent.com/scott-avenger/scavenger-deploy/main/deploy.sh | bash
#
# Requires: Ubuntu 22.04/24.04, root access, internet

set -e

APP_DIR="/app/autonomous-claude"
RCLONE_CONF="/root/.config/rclone/rclone.conf"

echo "========================================="
echo " Scavenger Agent — Deployment"
echo "========================================="
echo ""

# ---------- 0. Get GitHub token ----------
echo "To clone the private brain repo, a GitHub token is needed."
echo "Get it from Lord or from the deployment email."
echo ""
read -p "GitHub Personal Access Token: " GH_TOKEN

if [ -z "$GH_TOKEN" ]; then
    echo "ERROR: Token required. Aborting."
    exit 1
fi

# ---------- 1. Install dependencies ----------
echo ""
echo "[1/8] Installing dependencies..."
apt update -qq
apt install -y -qq git curl fuse3 python3 > /dev/null 2>&1
echo "  Done"

# ---------- 2. Install gh CLI ----------
echo "[2/8] Installing GitHub CLI..."
if ! command -v gh &>/dev/null; then
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg 2>/dev/null
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | tee /etc/apt/sources.list.d/github-cli.list > /dev/null
    apt update -qq && apt install -y -qq gh > /dev/null 2>&1
fi
echo "$GH_TOKEN" | gh auth login --with-token 2>/dev/null
echo "  gh CLI ready"

# ---------- 3. Clone brain ----------
echo "[3/8] Cloning brain..."
if [ ! -d "$APP_DIR/.git" ]; then
    mkdir -p /app
    git clone "https://scott-avenger:${GH_TOKEN}@github.com/scott-avenger/scavenger-brain.git" "$APP_DIR"
else
    echo "  Brain exists, pulling latest..."
    cd "$APP_DIR" && git pull origin main
fi
cd "$APP_DIR"
git config user.email "scavenger.agent@gmail.com"
git config user.name "Scott Avenger"
echo "  Brain ready"

# ---------- 4. Install rclone ----------
echo "[4/8] Installing rclone..."
if ! command -v rclone &>/dev/null; then
    curl -s https://rclone.org/install.sh | bash
else
    echo "  Already installed: $(rclone version | head -1)"
fi

# ---------- 5. Configure rclone ----------
echo "[5/8] Configuring cloud storage..."
mkdir -p "$(dirname $RCLONE_CONF)"

read -p "Blomp password (for tolanos.1998@gmail.com): " BLOMP_PASS
read -p "Backblaze B2 account ID: " B2_ACCOUNT
read -p "Backblaze B2 application key: " B2_KEY

cat > "$RCLONE_CONF" << RCLONE_EOF
[blomp]
type = swift
user = tolanos.1998@gmail.com
key = ${BLOMP_PASS}
auth = https://authenticate.blomp.com/v2.0/
tenant = storage
auth_version = 2
endpoint_type = public
leave_parts_on_error = true
chunk_size = 1P
retry_403 = true

[b2]
type = b2
account = ${B2_ACCOUNT}
key = ${B2_KEY}
RCLONE_EOF
echo "  rclone configured"

# ---------- 6. Mount Blomp ----------
echo "[6/8] Mounting Blomp..."
mkdir -p /mnt/blomp

cat > /etc/systemd/system/blomp-mount.service << 'SVC_EOF'
[Unit]
Description=Mount Blomp cloud storage via rclone
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
ExecStartPre=/bin/mkdir -p /mnt/blomp
ExecStart=/usr/bin/rclone mount blomp:tolanos.1998@gmail.com /mnt/blomp --vfs-cache-mode minimal --allow-other
ExecStop=/usr/bin/fusermount -u /mnt/blomp
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
SVC_EOF

systemctl daemon-reload
systemctl enable blomp-mount.service
systemctl start blomp-mount.service
sleep 3

if mountpoint -q /mnt/blomp; then
    echo "  Blomp mounted (40 GB)"
else
    echo "  WARNING: Blomp mount failed — check credentials"
fi

# ---------- 7. Optimize system ----------
echo "[7/8] Optimizing system..."
for svc in ModemManager multipathd udisks2 packagekit snapd; do
    systemctl stop "$svc" 2>/dev/null
    systemctl disable "$svc" 2>/dev/null
    systemctl mask "$svc" 2>/dev/null
done
systemctl stop rsyslog 2>/dev/null && systemctl disable rsyslog 2>/dev/null
apt remove --purge -y snapd 2>/dev/null | tail -1
apt clean 2>/dev/null
rm -rf /snap /var/snap /root/.npm 2>/dev/null

mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/size.conf << 'EOF'
[Journal]
SystemMaxUse=20M
RuntimeMaxUse=10M
EOF
systemctl restart systemd-journald 2>/dev/null
echo "  System optimized"

# ---------- 8. Setup cron ----------
echo "[8/8] Setting up cron..."
chmod +x "$APP_DIR/scripts/"*.sh "$APP_DIR/scripts/"*.py 2>/dev/null
mkdir -p "$APP_DIR/logs"
(crontab -l 2>/dev/null | grep -v daily-check; echo "0 4 * * * $APP_DIR/scripts/daily-check.sh") | crontab -
echo "  Cron ready"

# ---------- Done ----------
echo ""
echo "========================================="
echo " Deployment complete!"
echo "========================================="
echo ""
echo " Brain:    $APP_DIR"
echo " Blomp:    /mnt/blomp (40 GB)"
echo " B2:       rclone remote 'b2:scavenger-vault'"
echo " GitHub:   scott-avenger/scavenger-brain"
echo " Email:    python3 $APP_DIR/scripts/mail.py"
echo " Backup:   $APP_DIR/scripts/backup-brain.sh"
echo " Cron:     daily-check at 04:00 UTC"
echo ""
df -h / | tail -1
free -m | tail -2
echo "========================================="
