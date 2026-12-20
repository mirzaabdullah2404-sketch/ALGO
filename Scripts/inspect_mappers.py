import inspect
from pathlib import Path
import sys

root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")
sys.path.insert(0, str(root))

from Module_4_3_FVG import FVGMapper
print("FVGMapper methods:")
for name, obj in inspect.getmembers(FVGMapper, predicate=inspect.isroutine):
    if not name.startswith("_"):
        print(f"  {name}: {inspect.signature(obj)}")

from Module_4_2_BreakerBlock import BreakerBlockMapper
print("\nBreakerBlockMapper methods:")
for name, obj in inspect.getmembers(BreakerBlockMapper, predicate=inspect.isroutine):
    if not name.startswith("_"):
        print(f"  {name}: {inspect.signature(obj)}")
