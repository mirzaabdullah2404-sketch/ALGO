from pathlib import Path
import re

root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

patterns = ["BPR", "Balanced Price Range", "iFVG", "IFVG", "nested", "OrderBlock", "ORDER_BLOCK", "Breaker"]

for p in sorted(root.rglob("*.py")):
    text = p.read_text(encoding="utf-8", errors="ignore")
    found = []
    for pat in patterns:
        if re.search(r'\b' + pat + r'\b', text, re.IGNORECASE):
            found.append(pat)
    if found:
        print(f"{p.relative_to(root)}: {found}")
