#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# LiquiditySweepEA v2.4 + Live Dashboard — Oracle Cloud Always Free Installer
# Target: Ubuntu 20.04 / 22.04 / 24.04 LTS on OCI VM.Standard.E2.1.Micro (x86_64)
# ==============================================================================

export DEBIAN_FRONTEND=noninteractive
APP_DIR="$HOME/liquidity-sweep"
WINEPREFIX="$APP_DIR/wineprefix"
ARCH="$(uname -m)"

echo "=================================================================="
echo "  LiquiditySweepEA v2.4 — Oracle Cloud Deployment"
echo "  Detected Architecture: $ARCH"
echo "=================================================================="

if [ "$ARCH" != "x86_64" ]; then
    echo "[ERROR] Detected $ARCH. MetaTrader 5 requires x86_64."
    exit 1
fi

# 1. Create 4 GB Swap (essential for 1 GB RAM OCI E2.1.Micro Free Tier)
if ! swapon --show | grep -q "/swapfile"; then
    echo "[1/7] Creating 4 GB swapfile for Wine + MT5 stability..."
    sudo fallocate -l 4G /swapfile
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile
    sudo swapon /swapfile
    echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
    sudo sysctl vm.swappiness=20 >/dev/null
else
    echo "[1/7] Swapfile already active."
fi

# 2. Install WineHQ Stable + Xvfb + Fluxbox + x11vnc + Python 3
echo "[2/7] Installing WineHQ Stable, Xvfb, Fluxbox, x11vnc, Python3..."
sudo dpkg --add-architecture i386
sudo apt-get update -y
sudo apt-get install -y --no-install-recommends \
    ca-certificates wget curl gnupg2 lsb-release software-properties-common \
    xvfb fluxbox x11vnc python3 python3-venv python3-pip

CODENAME="$(lsb_release -cs)"
sudo mkdir -pm755 /etc/apt/keyrings
if [ ! -f /etc/apt/keyrings/winehq-archive.key ]; then
    wget -qO- https://dl.winehq.org/wine-builds/winehq.key | sudo gpg --dearmor -o /etc/apt/keyrings/winehq-archive.key
fi
if [ ! -f "/etc/apt/sources.list.d/winehq-${CODENAME}.sources" ]; then
    sudo wget -q -NP /etc/apt/sources.list.d/ "https://dl.winehq.org/wine-builds/ubuntu/dists/${CODENAME}/winehq-${CODENAME}.sources" || true
fi

sudo apt-get update -y
if ! sudo apt-get install -y --install-recommends winehq-stable; then
    echo "[WARN] WineHQ repo fallback -> installing Ubuntu wine packages"
    sudo apt-get install -y wine wine64 wine32 winbind
fi

# 3. Prepare application & dashboard Python environment
echo "[3/7] Setting up Python FastAPI dashboard..."
mkdir -p "$APP_DIR"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rm -rf "$APP_DIR/dashboard"
cp -r "$SCRIPT_DIR/dashboard" "$APP_DIR/"
cp "$SCRIPT_DIR/LiquiditySweepEA.ex5" "$APP_DIR/LiquiditySweepEA.ex5"

if [ ! -d "$APP_DIR/venv" ]; then
    python3 -m venv "$APP_DIR/venv"
fi
"$APP_DIR/venv/bin/pip" install --upgrade pip
"$APP_DIR/venv/bin/pip" install -r "$SCRIPT_DIR/requirements.txt"

# 4. Initialize Wine prefix & install MetaTrader 5
echo "[4/7] Initializing Wine prefix and installing MetaTrader 5..."
export WINEPREFIX
export WINEARCH=win64
export WINEDEBUG=-all
pkill -f "Xvfb :99" || true
Xvfb :99 -screen 0 1280x800x16 &
XVFB_PID=$!
sleep 2
export DISPLAY=:99

wineboot --init || true
sleep 6

MT5_SETUP="$APP_DIR/mt5setup.exe"
if [ ! -f "$MT5_SETUP" ]; then
    wget -q -O "$MT5_SETUP" "https://download.mql5.com/cdn/web/metaquotes.software.corp/mt5/mt5setup.exe"
fi

MT5_EXE="$WINEPREFIX/drive_c/Program Files/MetaTrader 5/terminal64.exe"
if [ ! -f "$MT5_EXE" ]; then
    echo "Running MetaTrader 5 silent installer (waiting up to 90s for files)..."
    wine "$MT5_SETUP" /auto &
    for _ in $(seq 1 45); do
        if [ -f "$MT5_EXE" ]; then
            break
        fi
        sleep 2
    done
    sleep 5
    wineserver -k || true
fi

EXPERTS_DIR="$WINEPREFIX/drive_c/Program Files/MetaTrader 5/MQL5/Experts"
mkdir -p "$EXPERTS_DIR"
cp "$APP_DIR/LiquiditySweepEA.ex5" "$EXPERTS_DIR/LiquiditySweepEA.ex5"

find "$WINEPREFIX/drive_c/users" -type d -name "Experts" 2>/dev/null | while read -r dir; do
    cp "$APP_DIR/LiquiditySweepEA.ex5" "$dir/LiquiditySweepEA.ex5" || true
done

kill "$XVFB_PID" 2>/dev/null || true

WINE_USER="$(whoami)"
COMMON_FILES_DIR="$WINEPREFIX/drive_c/users/$WINE_USER/AppData/Roaming/MetaQuotes/Terminal/Common/Files"
mkdir -p "$COMMON_FILES_DIR"
SQLITE_DB_PATH="$COMMON_FILES_DIR/LiquiditySweep.sqlite"

# 5. Create systemd service for MT5 (Xvfb + Fluxbox + MT5 + localhost VNC)
echo "[5/7] Creating systemd service: mt5-ea.service..."
cat <<EOF | sudo tee /etc/systemd/system/mt5-ea.service >/dev/null
[Unit]
Description=MetaTrader 5 + LiquiditySweepEA (Wine/Xvfb)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$WINE_USER
Environment=WINEPREFIX=$WINEPREFIX
Environment=WINEARCH=win64
Environment=WINEDEBUG=-all
Environment=WINEDLLOVERRIDES=mscoree,mshtml=
Environment=DISPLAY=:99
ExecStartPre=/bin/bash -c '/usr/bin/killall Xvfb x11vnc fluxbox 2>/dev/null || true; rm -f /tmp/.X99-lock'
ExecStart=/bin/bash -c 'Xvfb :99 -screen 0 1280x800x16 & sleep 2; fluxbox & sleep 1; x11vnc -display :99 -localhost -forever -nopw -quiet & exec wine "$WINEPREFIX/drive_c/Program Files/MetaTrader 5/terminal64.exe" /portable'
Restart=always
RestartSec=15

[Install]
WantedBy=multi-user.target
EOF

# 6. Create systemd service for Live Dashboard (FastAPI on port 8080)
echo "[6/7] Creating systemd service: liquidity-dashboard.service..."
cat <<EOF | sudo tee /etc/systemd/system/liquidity-dashboard.service >/dev/null
[Unit]
Description=LiquiditySweep Paper Trading Desk Dashboard
After=network-online.target mt5-ea.service

[Service]
Type=simple
User=$WINE_USER
WorkingDirectory=$APP_DIR/dashboard
Environment=LIQUIDITY_DB_PATH=$SQLITE_DB_PATH
Environment=EXEC_LOG_PATH=$COMMON_FILES_DIR/execution_log.csv
ExecStart=$APP_DIR/venv/bin/python server.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now mt5-ea.service
sudo systemctl enable --now liquidity-dashboard.service

# 7. Open port 8080 on host firewall
echo "[7/7] Opening TCP port 8080 on host firewall..."
if command -v ufw >/dev/null 2>&1 && sudo ufw status | grep -q "Status: active"; then
    sudo ufw allow 8080/tcp
fi
if ! sudo iptables -C INPUT -p tcp --dport 8080 -j ACCEPT 2>/dev/null; then
    sudo iptables -I INPUT 5 -m state --state NEW -p tcp --dport 8080 -j ACCEPT || sudo iptables -I INPUT 1 -p tcp --dport 8080 -j ACCEPT
fi
if command -v netfilter-persistent >/dev/null 2>&1; then
    sudo netfilter-persistent save || true
fi

echo ""
echo "=================================================================="
echo "  DEPLOYMENT COMPLETE"
echo "=================================================================="
echo "  MT5 binary present: $( [ -f "$MT5_EXE" ] && echo YES || echo NO )"
sudo systemctl is-active mt5-ea.service || true
sudo systemctl is-active liquidity-dashboard.service || true
