import re
from pathlib import Path

root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

for fname in ["Module_4_2_BreakerBlock.py", "Module_4_3_FVG.py"]:
    text = (root / fname).read_text(encoding="utf-8")
    print(f"=== {fname} ===")
    for line in text.splitlines():
        if "timeframe" in line.lower() and any(k in line for k in ["default", "argparse", "2H", "1H", "15M", "4H", "Daily"]):
            print("  ", line.strip())
