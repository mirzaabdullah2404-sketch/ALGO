import re
from pathlib import Path

root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

files = [
    "Module_4_1_Fibonacci.py",
    "Module_4_2_BreakerBlock.py",
    "Module_4_3_FVG.py",
    "M 4_htf_poi/domain.py",
    "M 4_htf_poi/module_4_2_breaker_block_mapper.py",
    "M 4_htf_poi/module_4_3_fvg_mapper.py",
    "MODULE_5_PRODUCT_SPECIFICATION_DOCUMENT.md"
]

for fname in files:
    fpath = root / fname
    if not fpath.exists():
        continue
    text = fpath.read_text(encoding="utf-8")
    print(f"=== {fname} ===")
    matches = set(re.findall(r'\b(?:15M|M15|1H|H1|2H|H2|4H|H4|1D|D1|Daily)\b', text))
    print("  Timeframes found:", sorted(list(matches)))
    # print context lines for M15 / 15M / 4H / Daily
    for i, line in enumerate(text.splitlines()):
        if any(tf in line for tf in ["15M", "M15", "4H", "H4", "1D", "D1", "Daily"]):
            print(f"  Line {i+1}: {line.strip()[:100]}")
