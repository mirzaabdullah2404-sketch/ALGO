from pathlib import Path
root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

text_bb = (root / "Module_4_2_BreakerBlock.py").read_text(encoding="utf-8")
for i, line in enumerate(text_bb.splitlines()):
    if "def detect_breaker_blocks" in line:
        print(f"BreakerBlock detect at line {i+1}")
        print("\n".join(text_bb.splitlines()[i:i+60]))
        break

text_fvg = (root / "Module_4_3_FVG.py").read_text(encoding="utf-8")
for i, line in enumerate(text_fvg.splitlines()):
    if "def detect_fvgs" in line:
        print(f"FVG detect at line {i+1}")
        print("\n".join(text_fvg.splitlines()[i:i+60]))
        break
