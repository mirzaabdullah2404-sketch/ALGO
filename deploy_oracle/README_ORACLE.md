# Oracle Cloud Always Free Deployment Guide — LiquiditySweepEA v2.4

## 1. Which Oracle Free Tier Instance to Use
Use **Ubuntu 22.04 / 24.04 LTS** on **`VM.Standard.E2.1.Micro` (AMD x86_64, 1 OCPU, 1 GB RAM)** — Oracle gives 2 of these Always Free.
- **Why AMD x86_64 (not Ampere A1 ARM64)?** MetaTrader 5 (`terminal64.exe`) is an `x86_64` Windows binary. On AMD x86_64, Wine runs it natively without CPU emulation. The installer automatically creates a **4 GB swapfile** so MT5 + Wine + FastAPI run comfortably within 1 GB RAM.

## 2. Upload This Bundle to Your Oracle Server (from Windows PowerShell)
```powershell
scp -i "C:\path\to\your-oracle-key.key" -r "D:\Quant Modle\deploy_oracle" ubuntu@<YOUR_ORACLE_IP>:~/deploy_oracle
```

## 3. Run the One-Command Installer on Oracle Server
```bash
ssh -i "C:\path\to\your-oracle-key.key" ubuntu@<YOUR_ORACLE_IP>
chmod +x ~/deploy_oracle/install_oracle.sh
sed -i 's/\r$//' ~/deploy_oracle/install_oracle.sh
~/deploy_oracle/install_oracle.sh
```

## 4. Open Port `8080` in Oracle Cloud Console
In **OCI Console → Networking → Virtual Cloud Networks → Your VCN → Subnets → Security List → Add Ingress Rules**:
- **Source CIDR:** `0.0.0.0/0` (or your own IP `/32` for privacy)
- **IP Protocol:** `TCP`
- **Destination Port Range:** `8080`

Your live dashboard will be available at:
`http://<YOUR_ORACLE_PUBLIC_IP>:8080`

## 5. Log Into MT5 Demo Account & Attach EA (One-Time Setup)
Because `x11vnc` is bound securely to `127.0.0.1:5900` (never exposed publicly), open an SSH tunnel from your Windows PC:
```powershell
ssh -i "C:\path\to\your-oracle-key.key" -L 5900:127.0.0.1:5900 ubuntu@<YOUR_ORACLE_IP>
```
1. Open **RealVNC Viewer** or **TightVNC** on Windows and connect to `127.0.0.1:5900`.
2. In MetaTrader 5, log into your **Demo Account**.
3. Enable **Algo Trading** in the top toolbar.
4. Drag **LiquiditySweepEA** from Navigator → Expert Advisors onto `EURUSD, H2` (`AllowLiveTrading = false`).
5. Close VNC — `mt5-ea.service` and `liquidity-dashboard.service` keep running 24/7 and auto-restart on reboot.

## 6. Automated CI/CD Deployment (GitHub Actions)
Pushes to `main` (or manual runs from the **Actions** tab) automatically validate the EA binary + dashboard and deploy updates to your Oracle server via `.github/workflows/deploy-oracle.yml`.

Add these secrets under **GitHub Repo → Settings → Secrets and variables → Actions → New repository secret**:

| Secret | Required | Value |
|---|---|---|
| `ORACLE_HOST` | Yes | Your Oracle Cloud public IP address |
| `ORACLE_SSH_KEY` | Yes | Full contents of your private SSH `.key` file (including `BEGIN`/`END` lines) |
| `ORACLE_USER` | No | SSH username (defaults to `ubuntu`) |
| `ORACLE_PORT` | No | SSH port (defaults to `22`) |

### What CI/CD does on each deploy
- **CI (`validate`)**: Verifies `LiquiditySweepEA.ex5` and `dashboard/` match `deploy_oracle/`, checks Python syntax (`server.py`, `trade_reporter.py`), and checks shell scripts (`bash -n`).
- **CD (`deploy`)**: Syncs `deploy_oracle/` over SSH, backs up the previous `.ex5`, restarts `mt5-ea.service` only when `LiquiditySweepEA.ex5` changed (or `force_restart_mt5=true`), preserves `alerts_config.json`, `reports/`, and SQLite DBs, restarts `liquidity-dashboard.service`, and verifies `/api/status` + prints open trade status.

