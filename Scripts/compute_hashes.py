import hashlib
import os
from pathlib import Path

root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

target_files = [
    # Core Frozen References
    root / "Module_4_1_Fibonacci.py",
    root / "Module_4_2_BreakerBlock.py",
    root / "Module_4_3_FVG.py",
    root / "PSD_Module_4_1_Fibonacci.md",
    root / "PSD_Module_4_2_BreakerBlock.md",
    root / "src" / "modules" / "module_1_structure" / "structure_engine.py",
    root / "src" / "modules" / "module_1_structure" / "fib_engine.py",
    root / "M 3 TREND" / "smc_engine.py",
    root / "src" / "core" / "config.py",
    root / "src" / "core" / "models.py",
    root / "M 4_htf_poi" / "domain.py",
    root / "M 4_htf_poi" / "fibonacci_engine.py",
    root / "M 4_htf_poi" / "module_4_1_fibonacci_engine.py",
    root / "M 4_htf_poi" / "module_4_2_breaker_block_mapper.py",
    root / "M 4_htf_poi" / "module_4_3_fvg_mapper.py",
]

print("=== FROZEN REFERENCE SHA-256 HASHES ===")
for p in target_files:
    if p.exists():
        data = p.read_bytes()
        h = hashlib.sha256(data).hexdigest()
        rel = p.relative_to(root)
        print(f"{h}  {rel}")
    else:
        print(f"[NOT FOUND] {p}")
