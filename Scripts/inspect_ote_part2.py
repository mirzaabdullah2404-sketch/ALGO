import sys
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

text_fvg = (root / "Module_4_3_FVG.py").read_text(encoding="utf-8")
lines = text_fvg.splitlines()
for i, line in enumerate(lines):
    if "for cluster in clusters:" in line:
        print("\n".join(lines[i:i+60]))
        break
