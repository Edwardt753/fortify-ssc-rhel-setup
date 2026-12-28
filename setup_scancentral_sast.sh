#!/usr/bin/env bash
#
# setup_scancentral_sast.sh
# Automated deployment of OpenText Fortify ScanCentral SAST Controller
# on RHEL 9 (or compatible).
#
# Supports three deployment modes:
#   1. Separate server (installs Java 21 + Tomcat from scratch)
#   2. Same server, same Tomcat instance as SSC
#   3. Same server, different Tomcat instance
#
# Interactive: prompts for all required tokens/URLs and validates environment.
# Includes HTTPS with shared-instance warning.
#
# Usage: sudo bash setup_scancentral_sast.sh
#

set -euo pipefail

TOMCAT_VERSION="10.1.40"
TOMCAT_URL="https://archive.apache.org/dist/tomcat/tomcat-10/v${TOMCAT_VERSION}/bin/apache-tomcat-${TOMCAT_VERSION}.tar.gz"
JAVA_PACKAGE="java-21-openjdk java-21-openjdk-devel"
DEFAULT_TOMCAT_DIR="/opt/tomcat"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { echo -e "${GREEN}[INFO]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
error(){ echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

echo "========================================"
echo "  ScanCentral SAST Controller Setup"
echo "========================================"

if [[ $EUID -ne 0 ]]; then
  error "This script must be run as root or with sudo."
fi

echo ""
echo "========================================"
echo "  Required Configuration"
echo "========================================"
read -rp "SSC URL (e.g. http://ssc-host:8080/ssc): " SSC_URL
read -rp "This Controller URL (e.g. http://this-host:8080/scancentral-ctrl): " THIS_URL
read -rp "worker_auth_token: " WORKER_AUTH_TOKEN
read -rp "client_auth_token: " CLIENT_AUTH_TOKEN
read -rp "ssc_scancentral_ctrl_secret: " SSC_SCANCENTRAL_CTRL_SECRET

if [[ -z "$SSC_URL" || -z "$THIS_URL" || -z "$WORKER_AUTH_TOKEN" || -z "$CLIENT_AUTH_TOKEN" || -z "$SSC_SCANCENTRAL_CTRL_SECRET" ]]; then
  error "All configuration values are required."
fi

echo ""
echo "========================================"
echo "  Deployment Mode"
echo "========================================"
echo "1) Separate server (install Java + Tomcat from scratch)"
echo "2) Same server, same Tomcat instance as SSC"
echo "3) Same server, different Tomcat instance"
read -rp "Choose mode [1/2/3]: " DEPLOY_MODE

case "$DEPLOY_MODE" in
  1) MODE="separate" ;;
  2) MODE="same-instance" ;;
  3) MODE="different-instance" ;;
  *) error "Invalid choice. Use 1, 2, or 3." ;;
esac

echo ""
echo "========================================"
echo "  HTTPS Configuration"
echo "========================================"
read -rp "Enable HTTPS for ScanCentral? (y/N): " ENABLE_HTTPS_ANSWER
ENABLE_HTTPS="false"
HTTPS_PORT="8443"
SSL_CERT_FILE=""
SSL_KEY_FILE=""
SSL_CA_FILE=""
KEYSTORE_PASSWORD="changeit"

if [[ "${ENABLE_HTTPS_ANSWER,,}" =~ ^y ]]; then
  ENABLE_HTTPS="true"
  read -rp "HTTPS port [8443]: " HTTPS_PORT
  HTTPS_PORT=${HTTPS_PORT:-8443}
  echo ""
  echo "SSL Certificate (leave empty to generate a self-signed certificate):"
  read -rp "Path to SSL certificate file (PEM): " SSL_CERT_FILE
  read -rp "Path to SSL private key file (PEM): " SSL_KEY_FILE
  read -rp "Path to CA/intermediate chain (optional): " SSL_CA_FILE
fi

log "Running pre-flight checks..."

if ! curl -s --connect-timeout 8 -o /dev/null https://archive.apache.org; then
  warn "Cannot reach Apache archive. Tomcat download may fail."
fi

if ! grep -qi "red hat\|centos\|rocky\|alma" /etc/os-release 2>/dev/null; then
  warn "Not a RHEL-family OS. Proceeding with caution."
fi

TOMCAT_DIR=""
TOMCAT_USER="tomcat"

if [[ "$MODE" == "separate" ]]; then
  log "Mode: Separate server — will install Java 21 and Tomcat $TOMCAT_VERSION"
  TOMCAT_DIR="$DEFAULT_TOMCAT_DIR"
elif [[ "$MODE" == "same-instance" ]]; then
  log "Mode: Same server, same Tomcat instance"
  if [[ -d "/opt/tomcat" ]]; then
    TOMCAT_DIR="/opt/tomcat"
  else
    read -rp "Enter path to existing Tomcat installation: " TOMCAT_DIR
  fi
  if [[ ! -d "$TOMCAT_DIR/webapps" ]]; then
    error "Tomcat directory $TOMCAT_DIR does not look valid."
  fi
  log "Using existing Tomcat at: $TOMCAT_DIR"
  if id tomcat &>/dev/null; then
    TOMCAT_USER="tomcat"
  else
    TOMCAT_USER=$(stat -c '%U' "$TOMCAT_DIR" 2>/dev/null || echo "root")
  fi
elif [[ "$MODE" == "different-instance" ]]; then
  log "Mode: Same server, different Tomcat instance"
  read -rp "Install path for new Tomcat instance [/opt/tomcat-scancentral]: " TOMCAT_DIR
  TOMCAT_DIR=${TOMCAT_DIR:-/opt/tomcat-scancentral}
fi

if ! command -v java &>/dev/null || ! java -version 2>&1 | grep -q "21"; then
  if [[ "$MODE" == "same-instance" ]]; then
    warn "Java 21 not detected."
    read -rp "Install Java 21 anyway? (y/N): " INSTALL_JAVA
    if [[ "${INSTALL_JAVA,,}" == "y" ]]; then
      dnf install -y $JAVA_PACKAGE || error "Failed to install Java 21."
    fi
  else
    log "Installing Java 21..."
    dnf install -y $JAVA_PACKAGE || error "Failed to install Java 21."
  fi
else
  log "Java 21 is already available."
fi

JAVA_HOME=$(dirname $(dirname $(readlink -f $(which java 2>/dev/null) || echo "/usr/lib/jvm/java-21-openjdk")))
log "JAVA_HOME: $JAVA_HOME"

if [[ "$MODE" != "same-instance" ]]; then
  if [[ ! -d "$TOMCAT_DIR/bin" ]]; then
    log "Installing Tomcat $TOMCAT_VERSION to $TOMCAT_DIR..."
    cd /tmp
    wget -q --show-progress "$TOMCAT_URL" -O tomcat.tar.gz || error "Failed to download Tomcat."
    mkdir -p "$TOMCAT_DIR"
    tar -xzf tomcat.tar.gz -C "$TOMCAT_DIR" --strip-components=1
    if ! id "$TOMCAT_USER" &>/dev/null; then
      groupadd -r "$TOMCAT_USER" 2>/dev/null || true
      useradd -r -g "$TOMCAT_USER" -d "$TOMCAT_DIR" -s /sbin/nologin "$TOMCAT_USER"
    fi
    chown -R "$TOMCAT_USER:$TOMCAT_USER" "$TOMCAT_DIR"
    chmod +x "$TOMCAT_DIR"/bin/*.sh

    SERVICE_NAME="tomcat-scancentral"
    if [[ "$MODE" == "separate" ]]; then
      SERVICE_NAME="tomcat"
    fi
    cat > /etc/systemd/system/${SERVICE_NAME}.service << EOF
[Unit]
Description=Apache Tomcat for ScanCentral
After=network.target

[Service]
Type=forking
User=$TOMCAT_USER
Group=$TOMCAT_USER
Environment="JAVA_HOME=$JAVA_HOME"
Environment="CATALINA_PID=$TOMCAT_DIR/temp/tomcat.pid"
Environment="CATALINA_HOME=$TOMCAT_DIR"
Environment="CATALINA_BASE=$TOMCAT_DIR"
Environment="CATALINA_OPTS=-Xms512m -Xmx1024m"
ExecStart=$TOMCAT_DIR/bin/startup.sh
ExecStop=$TOMCAT_DIR/bin/shutdown.sh
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable "$SERVICE_NAME"
    log "Systemd service created: $SERVICE_NAME"
  else
    log "Tomcat already present at $TOMCAT_DIR"
  fi
fi

echo ""
read -rp "Path or URL to ScanCentral Controller zip/war (local path or http URL): " SCANCENTRAL_SOURCE

WAR_FILE=""
if [[ "$SCANCENTRAL_SOURCE" == http* ]]; then
  log "Downloading ScanCentral package..."
  wget -q --show-progress -O /tmp/scancentral.zip "$SCANCENTRAL_SOURCE" || error "Download failed."
  SCANCENTRAL_SOURCE="/tmp/scancentral.zip"
fi

if [[ -f "$SCANCENTRAL_SOURCE" ]]; then
  if [[ "$SCANCENTRAL_SOURCE" == *.war ]]; then
    WAR_FILE="$SCANCENTRAL_SOURCE"
  else
    log "Extracting package (including nested archives)..."
    EXTRACT_DIR="/tmp/scancentral-extract"
    rm -rf "$EXTRACT_DIR"
    mkdir -p "$EXTRACT_DIR"
    unzip -q "$SCANCENTRAL_SOURCE" -d "$EXTRACT_DIR" || error "Failed to unzip."
    WAR_FILE=$(find "$EXTRACT_DIR" -name "*.war" -type f | head -n 1)
    if [[ -z "$WAR_FILE" ]]; then
      log "No WAR found at top level. Searching for nested zips..."
      while IFS= read -r nested_zip; do
        unzip -q -o "$nested_zip" -d "$EXTRACT_DIR" || true
      done < <(find "$EXTRACT_DIR" -name "*.zip" -type f)
      WAR_FILE=$(find "$EXTRACT_DIR" -name "*.war" -type f | head -n 1)
    fi
  fi
fi

if [[ -z "$WAR_FILE" || ! -f "$WAR_FILE" ]]; then
  error "Could not find a .war file."
fi

log "Using WAR: $WAR_FILE"

WAR_NAME=$(basename "$WAR_FILE")
log "Deploying ScanCentral WAR as $WAR_NAME to $TOMCAT_DIR/webapps/"
cp "$WAR_FILE" "$TOMCAT_DIR/webapps/$WAR_NAME"
chown "$TOMCAT_USER:$TOMCAT_USER" "$TOMCAT_DIR/webapps/$WAR_NAME"

CONTEXT_PATH="/${WAR_NAME%.war}"
log "Expected context path: $CONTEXT_PATH"

if [[ "$MODE" == "same-instance" ]]; then
  systemctl restart tomcat || warn "Could not restart tomcat."
else
  SERVICE_NAME=$([[ "$MODE" == "separate" ]] && echo "tomcat" || echo "tomcat-scancentral")
  systemctl restart "$SERVICE_NAME" || systemctl start "$SERVICE_NAME"
fi

sleep 20

CONFIG_FILE=$(find "$TOMCAT_DIR" -name "config.properties" 2>/dev/null | grep -i scancentral | head -n 1)
if [[ -z "$CONFIG_FILE" ]]; then
  sleep 10
  CONFIG_FILE=$(find "$TOMCAT_DIR" -name "config.properties" 2>/dev/null | grep -i scancentral | head -n 1)
fi
if [[ -z "$CONFIG_FILE" ]]; then
  error "Could not locate config.properties."
fi

log "Found config: $CONFIG_FILE"
cp "$CONFIG_FILE" "${CONFIG_FILE}.bak"

update_prop() {
  local key="$1"
  local value="$2"
  if grep -q "^${key}=" "$CONFIG_FILE"; then
    sed -i "s|^${key}=.*|${key}=${value}|" "$CONFIG_FILE"
  else
    echo "${key}=${value}" >> "$CONFIG_FILE"
  fi
}

update_prop "worker_auth_token" "$WORKER_AUTH_TOKEN"
update_prop "client_auth_token" "$CLIENT_AUTH_TOKEN"
update_prop "ssc_url" "$SSC_URL"
update_prop "ssc_scancentral_ctrl_secret" "$SSC_SCANCENTRAL_CTRL_SECRET"
update_prop "this_url" "$THIS_URL"

chown "$TOMCAT_USER:$TOMCAT_USER" "$CONFIG_FILE"

if [[ "$ENABLE_HTTPS" == "true" ]]; then
  if [[ "$MODE" == "same-instance" ]]; then
    warn "You selected same Tomcat instance as SSC."
    warn "Enabling HTTPS will modify the shared server.xml and also affect SSC."
    read -rp "Continue and enable HTTPS on the shared Tomcat? (y/N): " CONFIRM_SHARED_HTTPS
    if [[ ! "${CONFIRM_SHARED_HTTPS,,}" =~ ^y ]]; then
      warn "Skipping HTTPS configuration for shared Tomcat."
      ENABLE_HTTPS="false"
    fi
  fi
fi

if [[ "$ENABLE_HTTPS" == "true" ]]; then
  log "Configuring HTTPS on port $HTTPS_PORT..."
  KEYSTORE="$TOMCAT_DIR/conf/scancentral.keystore"

  if [[ -n "$SSL_CERT_FILE" && -n "$SSL_KEY_FILE" && -f "$SSL_CERT_FILE" && -f "$SSL_KEY_FILE" ]]; then
    openssl pkcs12 -export -in "$SSL_CERT_FILE" -inkey "$SSL_KEY_FILE" ${SSL_CA_FILE:+-certfile "$SSL_CA_FILE"} -out /tmp/scancentral.p12 -name scancentral -password pass:"$KEYSTORE_PASSWORD"
    keytool -importkeystore -deststorepass "$KEYSTORE_PASSWORD" -destkeypass "$KEYSTORE_PASSWORD" -destkeystore "$KEYSTORE" -srckeystore /tmp/scancentral.p12 -srcstoretype PKCS12 -srcstorepass "$KEYSTORE_PASSWORD" -alias scancentral
    rm -f /tmp/scancentral.p12
  else
    warn "Generating self-signed certificate."
    keytool -genkeypair -alias scancentral -keyalg RSA -keysize 2048 -validity 365 -keystore "$KEYSTORE" -storepass "$KEYSTORE_PASSWORD" -keypass "$KEYSTORE_PASSWORD" -dname "CN=$(hostname), OU=ScanCentral, O=Organization, L=City, ST=State, C=US"
  fi

  chown "$TOMCAT_USER:$TOMCAT_USER" "$KEYSTORE"
  chmod 600 "$KEYSTORE"

  SERVER_XML="$TOMCAT_DIR/conf/server.xml"
  if ! grep -q "port=\"$HTTPS_PORT\"" "$SERVER_XML"; then
    sed -i "/<\/Service>/i \\
    <Connector port=\"$HTTPS_PORT\" protocol=\"org.apache.coyote.http11.Http11NioProtocol\" \\
               maxThreads=\"150\" SSLEnabled=\"true\" scheme=\"https\" secure=\"true\" \\
               keystoreFile=\"$KEYSTORE\" keystorePass=\"$KEYSTORE_PASSWORD\" \\
               clientAuth=\"false\" sslProtocol=\"TLS\" />" "$SERVER_XML"
  fi

  if systemctl is-active --quiet firewalld; then
    firewall-cmd --permanent --add-port=${HTTPS_PORT}/tcp || true
    firewall-cmd --reload || true
  fi
fi

if [[ "$MODE" == "same-instance" ]]; then
  systemctl restart tomcat
else
  SERVICE_NAME=$([[ "$MODE" == "separate" ]] && echo "tomcat" || echo "tomcat-scancentral")
  systemctl restart "$SERVICE_NAME"
fi

sleep 10

echo
echo "========================================"
echo -e "${GREEN}ScanCentral SAST Controller setup complete!${NC}"
echo "========================================"
echo "Deployment mode     : $MODE"
echo "Tomcat directory    : $TOMCAT_DIR"
echo "Config file         : $CONFIG_FILE"
echo "SSC URL             : $SSC_URL"
echo "Expected URL         : http://$(hostname -I | awk '{print $1}'):8080${CONTEXT_PATH}"
if [[ "$ENABLE_HTTPS" == "true" ]]; then
  echo "HTTPS URL            : https://$(hostname -I | awk '{print $1}'):${HTTPS_PORT}${CONTEXT_PATH}"
fi
echo
echo "Useful commands:"
echo "  systemctl status tomcat*"
echo "  tail -f $TOMCAT_DIR/logs/catalina.out"
echo "========================================"
