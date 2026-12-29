#!/usr/bin/env bash
#
# setup_scancentral_sast.sh
# Automated deployment of OpenText Fortify ScanCentral SAST Controller
# on RHEL 9 (or compatible).
#
# Supports three deployment modes.
# Heap memory is only prompted when installing a new Tomcat
# (modes 1 and 3). Mode 2 reuses the settings from the SSC script.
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

# Heap settings only when installing a new Tomcat.
# Mode 2 reuses the heap already configured by the SSC script.
if [[ "$MODE" != "same-instance" ]]; then
  echo ""
  echo "========================================"
  echo "  Tomcat Heap Memory"
  echo "========================================"
  read -rp "Initial heap size (Xms) [512m]: " JAVA_XMS
  JAVA_XMS=${JAVA_XMS:-512m}
  read -rp "Maximum heap size (Xmx) [2048m]: " JAVA_XMX
  JAVA_XMX=${JAVA_XMX:-2048m}
else
  JAVA_XMS="512m"
  JAVA_XMX="2048m"
  log "Using existing Tomcat instance. Heap settings will not be changed (already set by SSC script)."
fi

log "Running pre-flight checks..."

TOMCAT_DIR=""
TOMCAT_USER="tomcat"

if [[ "$MODE" == "separate" ]]; then
  log "Mode: Separate server"
  TOMCAT_DIR="$DEFAULT_TOMCAT_DIR"
elif [[ "$MODE" == "same-instance" ]]; then
  log "Mode: Same server, same Tomcat instance"
  TOMCAT_DIR="/opt/tomcat"
  [[ -d "$TOMCAT_DIR/webapps" ]] || read -rp "Enter path to existing Tomcat: " TOMCAT_DIR
elif [[ "$MODE" == "different-instance" ]]; then
  log "Mode: Different Tomcat instance"
  read -rp "Install path for new Tomcat [/opt/tomcat-scancentral]: " TOMCAT_DIR
  TOMCAT_DIR=${TOMCAT_DIR:-/opt/tomcat-scancentral}
fi

if ! command -v java &>/dev/null || ! java -version 2>&1 | grep -q "21"; then
  log "Installing Java 21..."
  dnf install -y $JAVA_PACKAGE || error "Failed to install Java 21."
fi

JAVA_HOME=$(dirname $(dirname $(readlink -f $(which java))))

if [[ "$MODE" != "same-instance" && ! -d "$TOMCAT_DIR/bin" ]]; then
  log "Installing Tomcat $TOMCAT_VERSION..."
  wget -q --show-progress "$TOMCAT_URL" -O /tmp/tomcat.tar.gz
  mkdir -p "$TOMCAT_DIR"
  tar -xzf /tmp/tomcat.tar.gz -C "$TOMCAT_DIR" --strip-components=1
  id "$TOMCAT_USER" &>/dev/null || useradd -r -s /sbin/nologin "$TOMCAT_USER"
  chown -R "$TOMCAT_USER:$TOMCAT_USER" "$TOMCAT_DIR"
  chmod +x "$TOMCAT_DIR"/bin/*.sh

  SERVICE_NAME=$([[ "$MODE" == "separate" ]] && echo "tomcat" || echo "tomcat-scancentral")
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
Environment="CATALINA_OPTS=-Xms${JAVA_XMS} -Xmx${JAVA_XMX}"
ExecStart=$TOMCAT_DIR/bin/startup.sh
ExecStop=$TOMCAT_DIR/bin/shutdown.sh
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable "$SERVICE_NAME"
fi

echo ""
read -rp "Path or URL to ScanCentral Controller zip/war: " SCANCENTRAL_SOURCE

if [[ "$SCANCENTRAL_SOURCE" == http* ]]; then
  wget -q --show-progress -O /tmp/scancentral.zip "$SCANCENTRAL_SOURCE"
  SCANCENTRAL_SOURCE="/tmp/scancentral.zip"
fi

EXTRACT_DIR="/tmp/scancentral-extract"
rm -rf "$EXTRACT_DIR" && mkdir -p "$EXTRACT_DIR"
unzip -q "$SCANCENTRAL_SOURCE" -d "$EXTRACT_DIR"
WAR_FILE=$(find "$EXTRACT_DIR" -name "*.war" -type f | head -n 1)
if [[ -z "$WAR_FILE" ]]; then
  find "$EXTRACT_DIR" -name "*.zip" -exec unzip -q -o {} -d "$EXTRACT_DIR" \;
  WAR_FILE=$(find "$EXTRACT_DIR" -name "*.war" -type f | head -n 1)
fi
[[ -n "$WAR_FILE" ]] || error "No WAR found."

WAR_NAME=$(basename "$WAR_FILE")
cp "$WAR_FILE" "$TOMCAT_DIR/webapps/$WAR_NAME"
chown "$TOMCAT_USER:$TOMCAT_USER" "$TOMCAT_DIR/webapps/$WAR_NAME"
CONTEXT_PATH="/${WAR_NAME%.war}"

SERVICE_NAME=$([[ "$MODE" == "same-instance" || "$MODE" == "separate" ]] && echo "tomcat" || echo "tomcat-scancentral")
systemctl restart "$SERVICE_NAME" || systemctl start "$SERVICE_NAME"
sleep 15

CONFIG_FILE=$(find "$TOMCAT_DIR" -name "config.properties" 2>/dev/null | grep -i scancentral | head -n 1)
[[ -n "$CONFIG_FILE" ]] || error "config.properties not found."
cp "$CONFIG_FILE" "${CONFIG_FILE}.bak"

for keyval in "worker_auth_token=$WORKER_AUTH_TOKEN" "client_auth_token=$CLIENT_AUTH_TOKEN" "ssc_url=$SSC_URL" "ssc_scancentral_ctrl_secret=$SSC_SCANCENTRAL_CTRL_SECRET" "this_url=$THIS_URL"; do
  key=${keyval%%=*}; val=${keyval#*=}
  if grep -q "^${key}=" "$CONFIG_FILE"; then
    sed -i "s|^${key}=.*|${key}=${val}|" "$CONFIG_FILE"
  else
    echo "${key}=${val}" >> "$CONFIG_FILE"
  fi
done
chown "$TOMCAT_USER:$TOMCAT_USER" "$CONFIG_FILE"

if [[ "$ENABLE_HTTPS" == "true" && "$MODE" == "same-instance" ]]; then
  warn "Enabling HTTPS on shared Tomcat will also affect SSC."
  read -rp "Continue? (y/N): " CONFIRM
  [[ "${CONFIRM,,}" =~ ^y ]] || ENABLE_HTTPS="false"
fi

if [[ "$ENABLE_HTTPS" == "true" ]]; then
  KEYSTORE="$TOMCAT_DIR/conf/scancentral.keystore"
  if [[ -n "$SSL_CERT_FILE" && -f "$SSL_CERT_FILE" && -f "$SSL_KEY_FILE" ]]; then
    openssl pkcs12 -export -in "$SSL_CERT_FILE" -inkey "$SSL_KEY_FILE" -out /tmp/sc.p12 -name scancentral -password pass:"$KEYSTORE_PASSWORD"
    keytool -importkeystore -destkeystore "$KEYSTORE" -srckeystore /tmp/sc.p12 -srcstoretype PKCS12 -deststorepass "$KEYSTORE_PASSWORD" -srcstorepass "$KEYSTORE_PASSWORD" -alias scancentral
  else
    keytool -genkeypair -alias scancentral -keyalg RSA -keysize 2048 -validity 365 -keystore "$KEYSTORE" -storepass "$KEYSTORE_PASSWORD" -dname "CN=$(hostname)"
  fi
  chown "$TOMCAT_USER:$TOMCAT_USER" "$KEYSTORE" && chmod 600 "$KEYSTORE"
  if ! grep -q "port=\"$HTTPS_PORT\"" "$TOMCAT_DIR/conf/server.xml"; then
    sed -i "/<\/Service>/i <Connector port=\"$HTTPS_PORT\" protocol=\"org.apache.coyote.http11.Http11NioProtocol\" SSLEnabled=\"true\" scheme=\"https\" secure=\"true\" keystoreFile=\"$KEYSTORE\" keystorePass=\"$KEYSTORE_PASSWORD\" />" "$TOMCAT_DIR/conf/server.xml"
  fi
  systemctl is-active --quiet firewalld && firewall-cmd --permanent --add-port=${HTTPS_PORT}/tcp && firewall-cmd --reload
fi

systemctl restart "$SERVICE_NAME"
sleep 5

echo
echo "========================================"
echo -e "${GREEN}ScanCentral setup complete!${NC}"
echo "Mode: $MODE"
if [[ "$MODE" != "same-instance" ]]; then
  echo "Heap: -Xms${JAVA_XMS} -Xmx${JAVA_XMX}"
else
  echo "Heap: (unchanged, using SSC settings)"
fi
echo "URL: http://$(hostname -I | awk '{print $1}'):8080${CONTEXT_PATH}"
[[ "$ENABLE_HTTPS" == "true" ]] && echo "HTTPS: https://$(hostname -I | awk '{print $1}'):${HTTPS_PORT}${CONTEXT_PATH}"
echo "Service enabled for automatic startup."
echo "========================================"
