#!/usr/bin/env bash
#
# setup_mssql_ssc_podman_unregistered.sh
# SQL Server (Podman) setup for OpenText Fortify SSC
# For RHEL 9 systems that are NOT registered (uses CentOS Stream 9 repos).
#
# Usage: sudo bash setup_mssql_ssc_podman_unregistered.sh
#

set -euo pipefail

# ==================== CONFIGURATION (EDIT THESE) ====================
MSSQL_SA_PASSWORD="ChangeMe!StrongPassw0rd123"   # Must be complex
DB_NAME="ssc"
COLLATION="SQL_Latin1_General_CP1_CS_AS"
IMAGE="mcr.microsoft.com/mssql/rhel/server:2022-latest"
CONTAINER_NAME="mssql-ssc"
HOST_PORT=1433
DATA_DIR="/var/opt/mssql-ssc"
# ====================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log() { echo -e "${GREEN}[INFO]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

echo "========================================"
echo "  SQL Server Podman Setup (Unregistered RHEL)"
echo "========================================"

if [[ $EUID -ne 0 ]]; then
  error "This script must be run as root or with sudo."
fi

log "Checking network connectivity..."
if ! curl -s --connect-timeout 10 --max-time 15 -o /dev/null https://mcr.microsoft.com; then
  error "Cannot reach mcr.microsoft.com."
fi

# Install Podman using CentOS Stream 9 repositories
if ! command -v podman &>/dev/null; then
  log "Adding CentOS Stream 9 repositories..."
  cat > /etc/yum.repos.d/centos-stream-temp.repo << 'EOF'
[baseos]
name=CentOS Stream 9 - BaseOS
baseurl=https://mirror.stream.centos.org/9-stream/BaseOS/x86_64/os/
gpgcheck=1
gpgkey=https://www.centos.org/keys/RPM-GPG-KEY-CentOS-Official
enabled=1

[appstream]
name=CentOS Stream 9 - AppStream
baseurl=https://mirror.stream.centos.org/9-stream/AppStream/x86_64/os/
gpgcheck=1
gpgkey=https://www.centos.org/keys/RPM-GPG-KEY-CentOS-Official
enabled=1
EOF

  dnf clean all
  dnf makecache || true

  log "Installing Podman from CentOS Stream..."
  dnf install -y podman || error "Failed to install Podman from CentOS Stream repos."
  warn "CentOS Stream repos were added. Remove later with: rm /etc/yum.repos.d/centos-stream-temp.repo"
else
  log "Podman already installed: $(podman --version)"
fi

log "Preparing data directory: $DATA_DIR"
mkdir -p "$DATA_DIR"
chown -R 10001:0 "$DATA_DIR" 2>/dev/null || true
chmod -R 770 "$DATA_DIR" || true

if command -v getenforce &>/dev/null && [[ "$(getenforce)" == "Enforcing" ]]; then
  chcon -R -t container_file_t "$DATA_DIR" 2>/dev/null || true
fi

log "Pulling SQL Server image..."
if ! podman pull "$IMAGE"; then
  warn "RHEL image failed, falling back to standard image..."
  IMAGE="mcr.microsoft.com/mssql/server:2022-latest"
  podman pull "$IMAGE" || error "Failed to pull SQL Server image."
fi

podman rm -f "$CONTAINER_NAME" 2>/dev/null || true

log "Starting SQL Server container..."
podman run -d \
  --name "$CONTAINER_NAME" \
  --hostname "$CONTAINER_NAME" \
  --restart=always \
  -e "ACCEPT_EULA=Y" \
  -e "MSSQL_SA_PASSWORD=${MSSQL_SA_PASSWORD}" \
  -e "MSSQL_COLLATION=${COLLATION}" \
  -e "MSSQL_PID=Developer" \
  -p "${HOST_PORT}:1433" \
  -v "${DATA_DIR}:/var/opt/mssql:Z" \
  "$IMAGE"

log "Waiting for SQL Server to be ready..."
SQLCMD="/opt/mssql-tools18/bin/sqlcmd"
for i in {1..60}; do
  if podman exec "$CONTAINER_NAME" "$SQLCMD" -S localhost -U sa -P "$MSSQL_SA_PASSWORD" -No -Q "SELECT 1" &>/dev/null; then
    break
  fi
  sleep 2
done

log "Creating database '$DB_NAME'..."
podman exec "$CONTAINER_NAME" "$SQLCMD" -S localhost -U sa -P "$MSSQL_SA_PASSWORD" -No -Q "
IF NOT EXISTS (SELECT name FROM sys.databases WHERE name = N'${DB_NAME}')
BEGIN
  CREATE DATABASE [${DB_NAME}] COLLATE ${COLLATION};
END
"

if systemctl is-active --quiet firewalld; then
  firewall-cmd --permanent --add-port=${HOST_PORT}/tcp || true
  firewall-cmd --reload || true
fi

cat > /etc/systemd/system/${CONTAINER_NAME}.service << EOF
[Unit]
Description=SQL Server container for SSC
After=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/podman start ${CONTAINER_NAME}
ExecStop=/usr/bin/podman stop ${CONTAINER_NAME}
TimeoutStartSec=0

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now ${CONTAINER_NAME}.service || true

echo
echo "========================================"
echo "SQL Server setup complete (Unregistered RHEL)"
echo "========================================"
echo "Container : $CONTAINER_NAME"
echo "Port      : $HOST_PORT"
echo "Database  : $DB_NAME"
echo "Data dir  : $DATA_DIR"
echo "========================================"
