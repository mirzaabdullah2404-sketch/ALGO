import sys
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

text_bb = (root / "Module_4_2_BreakerBlock.py").read_text(encoding="utf-8")
text_fvg = (root / "Module_4_3_FVG.py").read_text(encoding="utf-8")

# Let's find _scan_cluster_breakers in text_bb
lines = text_bb.splitlines()
for i, line in enumerate(lines):
    if "def _scan_cluster_breakers" in line:
        print("=== _scan_cluster_breakers ===")
        print("\n".join(lines[i:i+90]))
        break

# Let's find _scan_fvgs in text_fvg
lines_f = text_fvg.splitlines()
for i, line in enumerate(lines_f):
    if "def _scan_fvgs" in line:
        print("=== _scan_fvgs ===")
        print("\n".join(lines_f[i:i+80]))
        break
