#!/usr/bin/env bash
#
# setup_fortify_ssc_unregistered.sh
# Fortify SSC setup on RHEL 9 (Unregistered system - uses CentOS Stream 9 repos)
#
# Interactive script with confirmation steps for ports, HTTPS, SSL certs, etc.
# Usage: sudo bash setup_fortify_ssc_unregistered.sh
#
set -euo pipefail

# ==================== CONFIGURATION (EDIT THESE) ====================
SSC_DOWNLOAD_URL=""
TOMCAT_VERSION="10.1.40"
TOMCAT_URL="https://archive.apache.org/dist/tomcat/tomcat-10/v${TOMCAT_VERSION}/bin/apache-tomcat-${TOMCAT_VERSION}.tar.gz"
TOMCAT_INSTALL_DIR="/opt/tomcat"
TOMCAT_USER="tomcat"
TOMCAT_GROUP="tomcat"
ENABLE_HTTPS="false"
HTTPS_PORT="8443"
SSL_CERT_FILE=""
SSL_KEY_FILE=""
SSL_CA_FILE=""
KEYSTORE_PASSWORD="changeit"
CHECK_DB="false"
DB_HOST=""
DB_PORT="1433"
JAVA_PACKAGE="java-21-openjdk java-21-openjdk-devel"
# ====================================================================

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

if [[ -z "${SSC_DOWNLOAD_URL}" || "$SSC_DOWNLOAD_URL" == *"example.com"* ]]; then
  echo ""
  echo "========================================"
  echo "  SSC Package Download"
  echo "========================================"
  read -rp "Enter the full URL to download the Fortify SSC package (zip/war): " SSC_DOWNLOAD_URL
  if [[ -z "$SSC_DOWNLOAD_URL" ]]; then
    error "SSC download URL is required."
  fi
  echo ""
fi

echo ""
echo "========================================"
echo "  Tomcat & Network Configuration"
echo "========================================"

read -rp "HTTP port for Tomcat [8080]: " HTTP_PORT
HTTP_PORT=${HTTP_PORT:-8080}

read -rp "Enable HTTPS? (y/N): " ENABLE_HTTPS_ANSWER
if [[ "${ENABLE_HTTPS_ANSWER,,}" =~ ^y ]]; then
  ENABLE_HTTPS="true"
  read -rp "HTTPS port [8443]: " HTTPS_PORT
  HTTPS_PORT=${HTTPS_PORT:-8443}
  echo ""
  echo "SSL Certificate configuration:"
  read -rp "Path to SSL certificate file (PEM) [leave empty for self-signed]: " SSL_CERT_FILE
  read -rp "Path to SSL private key file (PEM) [leave empty for self-signed]: " SSL_KEY_FILE
  read -rp "Path to CA/intermediate chain (optional): " SSL_CA_FILE
else
  ENABLE_HTTPS="false"
fi

echo ""
read -rp "Test connectivity to the SQL Server database? (y/N): " CHECK_DB_ANSWER
if [[ "${CHECK_DB_ANSWER,,}" =~ ^y ]]; then
  CHECK_DB="true"
  read -rp "Database host (e.g. 127.0.0.1): " DB_HOST
  read -rp "Database port [1433]: " DB_PORT
  DB_PORT=${DB_PORT:-1433}
else
  CHECK_DB="false"
fi

echo ""
echo "========================================"
echo "  Summary of choices"
echo "========================================"
echo "SSC Download URL : $SSC_DOWNLOAD_URL"
echo "HTTP Port        : $HTTP_PORT"
echo "HTTPS Enabled    : $ENABLE_HTTPS"
[[ "$ENABLE_HTTPS" == "true" ]] && echo "HTTPS Port       : $HTTPS_PORT"
[[ -n "$SSL_CERT_FILE" ]] && echo "SSL Cert         : $SSL_CERT_FILE"
[[ -n "$SSL_KEY_FILE" ]] && echo "SSL Key          : $SSL_KEY_FILE"
echo "Check Database   : $CHECK_DB"
[[ "$CHECK_DB" == "true" ]] && echo "DB Host:Port     : $DB_HOST:$DB_PORT"
echo ""
read -rp "Continue with these settings? (y/N): " CONFIRM
if [[ ! "${CONFIRM,,}" =~ ^y ]]; then
  echo "Aborted by user."
  exit 0
fi
echo ""

log "Checking OS..."
if ! grep -qi "red hat" /etc/os-release && ! grep -q "release 9" /etc/redhat-release 2>/dev/null; then
  warn "Designed for RHEL 9. Proceeding anyway."
fi

log "Checking network connectivity..."
check_url() {
  local url="$1"
  local name="$2"
  if curl -s --connect-timeout 10 --max-time 20 -o /dev/null -I "$url" || curl -s --connect-timeout 10 --max-time 20 -o /dev/null "$url"; then
    log "  OK: can reach $name"
  else
    warn "  Cannot reach $name ($url). Download may fail."
  fi
}

check_url "https://archive.apache.org" "Apache archive (Tomcat)"
check_url "$SSC_DOWNLOAD_URL" "SSC download URL"

if [[ "$CHECK_DB" == "true" && -n "$DB_HOST" ]]; then
  log "Checking database connectivity to $DB_HOST:$DB_PORT..."
  if command -v nc &>/dev/null || dnf install -y nmap-ncat &>/dev/null; then
    if nc -z -w 5 "$DB_HOST" "$DB_PORT" &>/dev/null; then
      log "  Database port is reachable."
    else
      warn "  Cannot connect to $DB_HOST:$DB_PORT."
    fi
  fi
fi

# ==================== ADD CENTOS STREAM REPOS (Unregistered RHEL) ====================
log "Adding CentOS Stream 9 repositories for package installation..."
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
warn "CentOS Stream repos added. You can remove them later with: rm /etc/yum.repos.d/centos-stream-temp.repo"

log "Updating system packages..."
dnf update -y

log "Installing required packages..."
dnf install -y wget curl unzip tar fontconfig freetype dejavu-sans-fonts \
  $JAVA_PACKAGE nmap-ncat openssl

JAVA_HOME=$(dirname $(dirname $(readlink -f $(which java))))
log "Detected JAVA_HOME: $JAVA_HOME"
echo "export JAVA_HOME=$JAVA_HOME" > /etc/profile.d/java.sh
echo 'export PATH=$JAVA_HOME/bin:$PATH' >> /etc/profile.d/java.sh
source /etc/profile.d/java.sh || true

if ! id "$TOMCAT_USER" &>/dev/null; then
  log "Creating user and group: $TOMCAT_USER"
  groupadd -r "$TOMCAT_GROUP" || true
  useradd -r -g "$TOMCAT_GROUP" -d "$TOMCAT_INSTALL_DIR" -s /sbin/nologin "$TOMCAT_USER"
else
  log "User $TOMCAT_USER already exists."
fi

log "Downloading and installing Tomcat $TOMCAT_VERSION..."
cd /tmp
wget -q --show-progress "$TOMCAT_URL" -O "apache-tomcat-${TOMCAT_VERSION}.tar.gz"

rm -rf "$TOMCAT_INSTALL_DIR"
mkdir -p "$TOMCAT_INSTALL_DIR"
tar -xzf "apache-tomcat-${TOMCAT_VERSION}.tar.gz" -C "$TOMCAT_INSTALL_DIR" --strip-components=1
chown -R "$TOMCAT_USER:$TOMCAT_GROUP" "$TOMCAT_INSTALL_DIR"
chmod +x "$TOMCAT_INSTALL_DIR"/bin/*.sh

log "Creating systemd service for Tomcat..."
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
Environment="CATALINA_OPTS=-Xms512m -Xmx2048m -Djava.security.egd=file:/dev/./urandom"
ExecStart=$TOMCAT_INSTALL_DIR/bin/startup.sh
ExecStop=$TOMCAT_INSTALL_DIR/bin/shutdown.sh
RestartSec=10
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable tomcat

log "Downloading SSC package..."
SSC_ZIP="/tmp/ssc-package.zip"
wget -q --show-progress -O "$SSC_ZIP" "$SSC_DOWNLOAD_URL" || error "Failed to download SSC from $SSC_DOWNLOAD_URL"

log "Extracting SSC package..."
SSC_EXTRACT="/tmp/ssc-extract"
rm -rf "$SSC_EXTRACT"
mkdir -p "$SSC_EXTRACT"
unzip -q "$SSC_ZIP" -d "$SSC_EXTRACT"

WAR_FILE=$(find "$SSC_EXTRACT" -name "*.war" | head -n 1)
if [[ -z "$WAR_FILE" ]]; then
  NESTED_ZIP=$(find "$SSC_EXTRACT" -name "*.zip" | head -n 1)
  if [[ -n "$NESTED_ZIP" ]]; then
    log "Found nested zip, extracting further..."
    unzip -q "$NESTED_ZIP" -d "$SSC_EXTRACT"
    WAR_FILE=$(find "$SSC_EXTRACT" -name "*.war" | head -n 1)
  fi
fi

if [[ -z "$WAR_FILE" ]]; then
  error "Could not find .war file inside the downloaded package."
fi

log "Found WAR: $WAR_FILE"
cp "$WAR_FILE" "$TOMCAT_INSTALL_DIR/webapps/ssc.war"
chown "$TOMCAT_USER:$TOMCAT_GROUP" "$TOMCAT_INSTALL_DIR/webapps/ssc.war"

SERVER_XML="$TOMCAT_INSTALL_DIR/conf/server.xml"
if [[ "$HTTP_PORT" != "8080" ]]; then
  log "Changing Tomcat HTTP port from 8080 to $HTTP_PORT..."
  sed -i "s/port=\"8080\"/port=\"$HTTP_PORT\"/" "$SERVER_XML"
fi

if [[ "$ENABLE_HTTPS" == "true" ]]; then
  log "Configuring HTTPS on port $HTTPS_PORT..."
  KEYSTORE="$TOMCAT_INSTALL_DIR/conf/ssc.keystore"

  if [[ -n "$SSL_CERT_FILE" && -n "$SSL_KEY_FILE" && -f "$SSL_CERT_FILE" && -f "$SSL_KEY_FILE" ]]; then
    log "Importing provided certificate into keystore..."
    openssl pkcs12 -export \
      -in "$SSL_CERT_FILE" \
      -inkey "$SSL_KEY_FILE" \
      ${SSL_CA_FILE:+-certfile "$SSL_CA_FILE"} \
      -out /tmp/ssc.p12 \
      -name ssc \
      -password pass:"$KEYSTORE_PASSWORD"

    keytool -importkeystore \
      -deststorepass "$KEYSTORE_PASSWORD" \
      -destkeypass "$KEYSTORE_PASSWORD" \
      -destkeystore "$KEYSTORE" \
      -srckeystore /tmp/ssc.p12 \
      -srcstoretype PKCS12 \
      -srcstorepass "$KEYSTORE_PASSWORD" \
      -alias ssc
    rm -f /tmp/ssc.p12
  else
    warn "No certificate files provided. Generating a self-signed certificate (for testing only)."
    keytool -genkeypair \
      -alias ssc \
      -keyalg RSA \
      -keysize 2048 \
      -validity 365 \
      -keystore "$KEYSTORE" \
      -storepass "$KEYSTORE_PASSWORD" \
      -keypass "$KEYSTORE_PASSWORD" \
      -dname "CN=$(hostname), OU=Fortify SSC, O=Organization, L=City, ST=State, C=US"
  fi

  chown "$TOMCAT_USER:$TOMCAT_GROUP" "$KEYSTORE"
  chmod 600 "$KEYSTORE"

  if ! grep -q "port=\"$HTTPS_PORT\"" "$SERVER_XML"; then
    sed -i "/<\/Service>/i \\
    <Connector port=\"$HTTPS_PORT\" protocol=\"org.apache.coyote.http11.Http11NioProtocol\" \\
               maxThreads=\"150\" SSLEnabled=\"true\" scheme=\"https\" secure=\"true\" \\
               keystoreFile=\"$KEYSTORE\" keystorePass=\"$KEYSTORE_PASSWORD\" \\
               clientAuth=\"false\" sslProtocol=\"TLS\" />" "$SERVER_XML"
    log "HTTPS connector added to server.xml"
  fi
fi

log "Starting Tomcat..."
systemctl restart tomcat

log "Waiting for Tomcat to start..."
sleep 15

if systemctl is-active --quiet firewalld; then
  log "Opening firewall ports ${HTTP_PORT} and ${HTTPS_PORT}..."
  firewall-cmd --permanent --add-port=${HTTP_PORT}/tcp || true
  [[ "$ENABLE_HTTPS" == "true" ]] && firewall-cmd --permanent --add-port=${HTTPS_PORT}/tcp || true
  firewall-cmd --reload || true
fi

log "Looking for init.token..."
sleep 10

TOKEN_LOCATIONS=(
  "$TOMCAT_INSTALL_DIR/webapps/ssc/WEB-INF/init.token"
  "$TOMCAT_INSTALL_DIR/logs/init.token"
  "$TOMCAT_INSTALL_DIR/temp/init.token"
)

TOKEN_PATH=""
for loc in "${TOKEN_LOCATIONS[@]}"; do
  if [[ -f "$loc" ]]; then
    TOKEN_PATH="$loc"
    break
  fi
done

if [[ -z "$TOKEN_PATH" ]]; then
  TOKEN_PATH=$(find "$TOMCAT_INSTALL_DIR" -name "init.token" 2>/dev/null | head -n 1)
fi

echo
echo "========================================"
echo -e "${GREEN}Fortify SSC setup complete!${NC}"
echo "========================================"
echo "Tomcat install dir : $TOMCAT_INSTALL_DIR"
echo "Tomcat user        : $TOMCAT_USER"
echo "HTTP URL           : http://$(hostname -I | awk '{print $1}'):${HTTP_PORT}/ssc"
if [[ "$ENABLE_HTTPS" == "true" ]]; then
  echo "HTTPS URL          : https://$(hostname -I | awk '{print $1}'):${HTTPS_PORT}/ssc"
  echo "Keystore password  : $KEYSTORE_PASSWORD"
fi
echo
if [[ -n "$TOKEN_PATH" ]]; then
  echo -e "${GREEN}init.token found at:${NC}"
  echo "  $TOKEN_PATH"
  echo "Content:"
  cat "$TOKEN_PATH" 2>/dev/null || echo "(cannot read)"
else
  echo -e "${YELLOW}init.token not found yet.${NC}"
  echo "It is usually created shortly after first access to /ssc."
  echo "Search with: find $TOMCAT_INSTALL_DIR -name 'init.token'"
fi
echo
echo "Useful commands:"
echo "  systemctl status tomcat"
echo "  journalctl -u tomcat -f"
echo "  tail -f $TOMCAT_INSTALL_DIR/logs/catalina.out"
echo
echo "Next steps:"
echo "  1. Open the SSC URL in a browser"
echo "  2. Use the init.token to complete the initial setup wizard"
echo "  3. Point it to your SQL Server database"
echo "========================================"
