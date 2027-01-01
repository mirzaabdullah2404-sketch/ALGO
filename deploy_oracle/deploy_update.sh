#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# LiquiditySweepEA v2.4 + Live Dashboard — Zero-Downtime/Safe Oracle Updater
# Invoked automatically by GitHub Actions (.github/workflows/deploy-oracle.yml)
# or manually on the Oracle Cloud VPS after syncing ~/deploy_oracle.
# ==============================================================================

STAGE_DIR="${1:-$HOME/deploy_oracle}"
APP_DIR="$HOME/liquidity-sweep"
WINEPREFIX="$APP_DIR/wineprefix"
BACKUP_DIR="$APP_DIR/backups"
FORCE_RESTART_MT5="${FORCE_RESTART_MT5:-false}"

echo "=================================================================="
echo "  LiquiditySweepEA — Oracle Cloud Deployment Update"
echo "  Stage Dir : $STAGE_DIR"
echo "  App Dir   : $APP_DIR"
echo "  Force MT5 : $FORCE_RESTART_MT5"
echo "=================================================================="

if [ ! -d "$APP_DIR" ]; then
    echo "[ERROR] $APP_DIR does not exist. Run ~/deploy_oracle/install_oracle.sh first."
    exit 1
fi

if [ ! -f "$STAGE_DIR/LiquiditySweepEA.ex5" ] || [ ! -d "$STAGE_DIR/dashboard" ]; then
    echo "[ERROR] Stage directory $STAGE_DIR is missing LiquiditySweepEA.ex5 or dashboard/."
    exit 1
fi

mkdir -p "$BACKUP_DIR" "$APP_DIR/dashboard"
TIMESTAMP="$(date -u +%Y%m%d_%H%M%S)"

# ------------------------------------------------------------------------------
# 1. Detect whether the compiled EA binary changed
# ------------------------------------------------------------------------------
EA_CHANGED="false"
if [ ! -f "$APP_DIR/LiquiditySweepEA.ex5" ] || ! cmp -s "$STAGE_DIR/LiquiditySweepEA.ex5" "$APP_DIR/LiquiditySweepEA.ex5"; then
    EA_CHANGED="true"
fi

if [ "$EA_CHANGED" = "true" ] || [ "$FORCE_RESTART_MT5" = "true" ]; then
    echo "[1/4] Updating LiquiditySweepEA.ex5 (changed=$EA_CHANGED, force=$FORCE_RESTART_MT5)..."

    if [ -f "$APP_DIR/LiquiditySweepEA.ex5" ]; then
        cp "$APP_DIR/LiquiditySweepEA.ex5" "$BACKUP_DIR/LiquiditySweepEA.ex5.$TIMESTAMP"
        # Keep only the 10 most recent backups
        ls -1t "$BACKUP_DIR"/LiquiditySweepEA.ex5.* 2>/dev/null | tail -n +11 | xargs -r rm -f
    fi

    # Stop MT5 cleanly before replacing the .ex5 binary to avoid Wine file locks
    if systemctl list-unit-files | grep -q "^mt5-ea.service"; then
        echo "  -> Stopping mt5-ea.service..."
        sudo -n systemctl stop mt5-ea.service
        sleep 3
    fi

    cp "$STAGE_DIR/LiquiditySweepEA.ex5" "$APP_DIR/LiquiditySweepEA.ex5"

    EXPERTS_DIR="$WINEPREFIX/drive_c/Program Files/MetaTrader 5/MQL5/Experts"
    if [ -d "$EXPERTS_DIR" ]; then
        cp "$APP_DIR/LiquiditySweepEA.ex5" "$EXPERTS_DIR/LiquiditySweepEA.ex5"
    fi

    if [ -d "$WINEPREFIX/drive_c/users" ]; then
        find "$WINEPREFIX/drive_c/users" -type d -name "Experts" 2>/dev/null | while read -r dir; do
            cp "$APP_DIR/LiquiditySweepEA.ex5" "$dir/LiquiditySweepEA.ex5" || true
        done
    fi

    if systemctl list-unit-files | grep -q "^mt5-ea.service"; then
        echo "  -> Starting mt5-ea.service..."
        sudo -n systemctl start mt5-ea.service
    fi
else
    echo "[1/4] LiquiditySweepEA.ex5 unchanged — skipping MT5 restart."
fi

# ------------------------------------------------------------------------------
# 2. Sync Dashboard files (preserving live config, reports, and local DBs)
# ------------------------------------------------------------------------------
echo "[2/4] Syncing dashboard files..."
if command -v rsync >/dev/null 2>&1; then
    rsync -av --delete \
        --exclude 'alerts_config.json' \
        --exclude 'reports/' \
        --exclude '*.sqlite' \
        --exclude '*.sqlite-wal' \
        --exclude '*.sqlite-shm' \
        --exclude '__pycache__/' \
        "$STAGE_DIR/dashboard/" "$APP_DIR/dashboard/"
else
    # Fallback when rsync is not installed: preserve live state files manually
    TMP_PRESERVE="$(mktemp -d)"
    [ -f "$APP_DIR/dashboard/alerts_config.json" ] && cp "$APP_DIR/dashboard/alerts_config.json" "$TMP_PRESERVE/"
    [ -d "$APP_DIR/dashboard/reports" ] && cp -r "$APP_DIR/dashboard/reports" "$TMP_PRESERVE/"
    cp -r "$STAGE_DIR/dashboard/"* "$APP_DIR/dashboard/"
    [ -f "$TMP_PRESERVE/alerts_config.json" ] && cp "$TMP_PRESERVE/alerts_config.json" "$APP_DIR/dashboard/"
    [ -d "$TMP_PRESERVE/reports" ] && cp -r "$TMP_PRESERVE/reports" "$APP_DIR/dashboard/"
    rm -rf "$TMP_PRESERVE"
fi

# ------------------------------------------------------------------------------
# 3. Update Python dependencies only if requirements.txt changed
# ------------------------------------------------------------------------------
REQ_FILE="$STAGE_DIR/requirements.txt"
[ -f "$STAGE_DIR/dashboard/requirements.txt" ] && REQ_FILE="$STAGE_DIR/dashboard/requirements.txt"
HASH_FILE="$APP_DIR/.requirements.sha256"

if [ -f "$REQ_FILE" ] && [ -x "$APP_DIR/venv/bin/pip" ]; then
    NEW_HASH="$(sha256sum "$REQ_FILE" | awk '{print $1}')"
    OLD_HASH="$(cat "$HASH_FILE" 2>/dev/null || true)"
    if [ "$NEW_HASH" != "$OLD_HASH" ]; then
        echo "[3/4] Installing updated Python dependencies..."
        "$APP_DIR/venv/bin/pip" install -q -r "$REQ_FILE"
        echo "$NEW_HASH" > "$HASH_FILE"
    else
        echo "[3/4] Python requirements unchanged — skipping pip install."
    fi
else
    echo "[3/4] Skipping pip install (requirements or venv not found)."
fi

# ------------------------------------------------------------------------------
# 4. Restart Dashboard service & verify live health
# ------------------------------------------------------------------------------
echo "[4/4] Restarting liquidity-dashboard.service and verifying health..."
sudo -n systemctl restart liquidity-dashboard.service

HEALTH_OK="false"
for i in $(seq 1 15); do
    if curl -sf http://127.0.0.1:8080/api/status >/tmp/ls_status.json 2>/dev/null; then
        HEALTH_OK="true"
        break
    fi
    sleep 2
done

MT5_STATE="$(sudo -n systemctl is-active mt5-ea.service || true)"
DASH_STATE="$(sudo -n systemctl is-active liquidity-dashboard.service || true)"

echo "=================================================================="
echo "  mt5-ea.service              : $MT5_STATE"
echo "  liquidity-dashboard.service : $DASH_STATE"
echo "  Dashboard HTTP health       : $HEALTH_OK"
echo "=================================================================="

if [ "$HEALTH_OK" != "true" ] || [ "$DASH_STATE" != "active" ]; then
    echo "[ERROR] Dashboard failed health check. Recent logs:"
    sudo -n journalctl -u liquidity-dashboard.service -n 40 --no-pager || true
    exit 1
fi

python3 - <<'PY'
import json, urllib.request
try:
    with open("/tmp/ls_status.json", "r", encoding="utf-8") as f:
        st = json.load(f)
    print(f"Account: initial=${st.get('initialCapital', '?')} | balance=${st.get('balance', '?')} | equity=${st.get('equity', '?')} | floating=${st.get('floatingPnL', st.get('pnl', '?'))} | realized=${st.get('netPnL', '?')} | openTrades={st.get('openTrades', '?')}")
    with urllib.request.urlopen("http://127.0.0.1:8080/api/trades", timeout=5) as resp:
        trades = json.loads(resp.read().decode("utf-8"))
    open_trades = [t for t in trades if str(t.get("status", "")).upper() == "OPEN"]
    if open_trades:
        print("Open trades:")
        for t in open_trades:
            print(f"  - #{t.get('ticket')} {t.get('symbol')} {t.get('direction')} @ {t.get('entry')} | SL={t.get('sl')} TP1={t.get('tp1')} TP2={t.get('tp2')} | PnL=${t.get('pnl')}")
    else:
        print("Open trades: none")
except Exception as exc:
    print(f"[WARN] Could not parse post-deploy summary: {exc}")
PY
rm -f /tmp/ls_status.json

if [ "$MT5_STATE" != "active" ]; then
    echo "[ERROR] mt5-ea.service is not active ($MT5_STATE)."
    sudo -n journalctl -u mt5-ea.service -n 30 --no-pager || true
    exit 1
fi

echo "[OK] Deployment verified successfully."
