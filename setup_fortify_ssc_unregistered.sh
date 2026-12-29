#!/usr/bin/env bash
#
# setup_fortify_ssc_unregistered.sh
# Fortify SSC setup on RHEL 9 (Unregistered - uses CentOS Stream repos)
#
# Features:
# - Optional search index directory creation
# - Flexible Tomcat user handling (falls back if user creation is restricted)
# - Interactive HTTPS, ports, heap memory
#
# Usage: sudo bash setup_fortify_ssc_unregistered.sh
#

set -euo pipefail

SSC_DOWNLOAD_URL=""
TOMCAT_VERSION="10.1.40"
TOMCAT_URL="https://archive.apache.org/dist/tomcat/tomcat-10/v${TOMCAT_VERSION}/bin/apache-tomcat-${TOMCAT_VERSION}.tar.gz"
TOMCAT_INSTALL_DIR="/opt/tomcat"
TOMCAT_USER="tomcat"
TOMCAT_GROUP="tomcat"
ENABLE_HTTPS="false"
HTTPS_PORT="8443"
JAVA_PACKAGE="java-21-openjdk java-21-openjdk-devel"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log() { echo -e "${GREEN}[INFO]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

echo "========================================"
echo "  Fortify SSC Server Setup (Unregistered RHEL)"
echo "========================================"

if [[ $EUID -ne 0 ]]; then
  error "This script must be run as root or with sudo."
fi

# Add CentOS Stream repos if needed
if ! dnf repolist 2>/dev/null | grep -q centos; then
  log "Adding CentOS Stream 9 repositories..."
  cat > /etc/yum.repos.d/centos-stream-temp.repo << 'EOF'
[baseos]
name=CentOS Stream 9 - BaseOS
baseurl=https://mirror.stream.centos.org/9-stream/BaseOS/x86_64/os/
gpgcheck=0
enabled=1

[appstream]
name=CentOS Stream 9 - AppStream
baseurl=https://mirror.stream.centos.org/9-stream/AppStream/x86_64/os/
gpgcheck=0
enabled=1
EOF
  dnf clean all || true
fi

if [[ -z "${SSC_DOWNLOAD_URL}" ]]; then
  read -rp "Enter the full URL to download the Fortify SSC package (zip/war): " SSC_DOWNLOAD_URL
  [[ -z "$SSC_DOWNLOAD_URL" ]] && error "SSC download URL is required."
fi

echo ""
read -rp "HTTP port for Tomcat [8080]: " HTTP_PORT
HTTP_PORT=${HTTP_PORT:-8080}

read -rp "Enable HTTPS? (y/N): " ENABLE_HTTPS_ANSWER
if [[ "${ENABLE_HTTPS_ANSWER,,}" =~ ^y ]]; then
  ENABLE_HTTPS="true"
  read -rp "HTTPS port [8443]: " HTTPS_PORT
  HTTPS_PORT=${HTTPS_PORT:-8443}
fi

echo ""
echo "========================================"
echo "  Tomcat Heap Memory"
echo "========================================"
read -rp "Initial heap size (Xms) [512m]: " JAVA_XMS
JAVA_XMS=${JAVA_XMS:-512m}
read -rp "Maximum heap size (Xmx) [2048m]: " JAVA_XMX
JAVA_XMX=${JAVA_XMX:-2048m}

# ==================== CREATE TOMCAT USER ====================
if ! id "$TOMCAT_USER" &>/dev/null; then
  log "Attempting to create user and group: $TOMCAT_USER"
  if groupadd -r "$TOMCAT_GROUP" 2>/dev/null && \
     useradd -r -g "$TOMCAT_GROUP" -d "$TOMCAT_INSTALL_DIR" -s /sbin/nologin "$TOMCAT_USER" 2>/dev/null; then
    log "Created dedicated user: $TOMCAT_USER"
  else
    warn "Could not create user '$TOMCAT_USER'. This environment may restrict user creation."
    echo ""
    read -rp "Enter an existing username to run Tomcat as (or press Enter to use root): " FALLBACK_USER
    if [[ -n "$FALLBACK_USER" ]]; then
      if id "$FALLBACK_USER" &>/dev/null; then
        TOMCAT_USER="$FALLBACK_USER"
        TOMCAT_GROUP=$(id -gn "$FALLBACK_USER")
        warn "Using existing user: $TOMCAT_USER"
      else
        error "User '$FALLBACK_USER' does not exist."
      fi
    else
      TOMCAT_USER="root"
      TOMCAT_GROUP="root"
      warn "Running Tomcat as root. This is not recommended for production."
    fi
  fi
else
  log "User $TOMCAT_USER already exists."
fi

# ==================== OPTIONAL SEARCH INDEX DIRECTORY ====================
echo ""
echo "========================================"
echo "  Search Index Directory"
echo "========================================"
read -rp "Create search index directory for SSC? (y/N): " CREATE_SEARCHINDEX
if [[ "${CREATE_SEARCHINDEX,,}" =~ ^y ]]; then
  SEARCHINDEX_DIR="/opt/fortify/searchindex"
  read -rp "Search index path [$SEARCHINDEX_DIR]: " CUSTOM_SEARCHINDEX
  SEARCHINDEX_DIR=${CUSTOM_SEARCHINDEX:-$SEARCHINDEX_DIR}
  mkdir -p "$SEARCHINDEX_DIR"
  chown -R "$TOMCAT_USER:$TOMCAT_GROUP" "$SEARCHINDEX_DIR"
  chmod 755 "$SEARCHINDEX_DIR"
  log "Search index directory created: $SEARCHINDEX_DIR (owned by $TOMCAT_USER)"
else
  log "Skipping search index directory creation."
fi

log "Installing required packages..."
dnf install -y wget curl unzip tar fontconfig freetype dejavu-sans-fonts $JAVA_PACKAGE nmap-ncat openssl

JAVA_HOME=$(dirname $(dirname $(readlink -f $(which java))))
log "JAVA_HOME: $JAVA_HOME"

log "Installing Tomcat $TOMCAT_VERSION..."
cd /tmp
wget -q --show-progress "$TOMCAT_URL" -O tomcat.tar.gz
rm -rf "$TOMCAT_INSTALL_DIR"
mkdir -p "$TOMCAT_INSTALL_DIR"
tar -xzf tomcat.tar.gz -C "$TOMCAT_INSTALL_DIR" --strip-components=1
chown -R "$TOMCAT_USER:$TOMCAT_GROUP" "$TOMCAT_INSTALL_DIR"
chmod +x "$TOMCAT_INSTALL_DIR"/bin/*.sh

cat > /etc/systemd/system/tomcat.service <<EOF
[Unit]
Description=Apache Tomcat for Fortify SSC
After=network.target

[Service]
Type=forking
User=$TOMCAT_USER
Group=$TOMCAT_GROUP
Environment="JAVA_HOME=$JAVA_HOME"
Environment="CATALINA_PID=$TOMCAT_INSTALL_DIR/temp/tomcat.pid"
Environment="CATALINA_HOME=$TOMCAT_INSTALL_DIR"
Environment="CATALINA_BASE=$TOMCAT_INSTALL_DIR"
Environment="CATALINA_OPTS=-Xms${JAVA_XMS} -Xmx${JAVA_XMX} -Djava.security.egd=file:/dev/./urandom"
ExecStart=$TOMCAT_INSTALL_DIR/bin/startup.sh
ExecStop=$TOMCAT_INSTALL_DIR/bin/shutdown.sh
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable tomcat

log "Downloading SSC package..."
wget -q --show-progress -O /tmp/ssc-package.zip "$SSC_DOWNLOAD_URL" || error "Failed to download SSC."
mkdir -p /tmp/ssc-extract
unzip -q /tmp/ssc-package.zip -d /tmp/ssc-extract
WAR_FILE=$(find /tmp/ssc-extract -name "*.war" | head -n 1)
[[ -n "$WAR_FILE" ]] || error "No WAR found in package."
cp "$WAR_FILE" "$TOMCAT_INSTALL_DIR/webapps/ssc.war"
chown "$TOMCAT_USER:$TOMCAT_GROUP" "$TOMCAT_INSTALL_DIR/webapps/ssc.war"

systemctl restart tomcat
sleep 10

echo
echo "========================================"
echo -e "${GREEN}Fortify SSC setup complete!${NC}"
echo "Tomcat user : $TOMCAT_USER"
echo "Heap       : -Xms${JAVA_XMS} -Xmx${JAVA_XMX}"
echo "URL        : http://$(hostname -I | awk '{print $1}'):${HTTP_PORT}/ssc"
echo "========================================"
