import inspect
import sys
from pathlib import Path

root = Path(r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")
sys.path.insert(0, str(root))

print("=== CHECKING MODULE 4.2 BREAKER BLOCK ===")
from Module_4_2_BreakerBlock import BreakerBlockMapper, BreakerBlockRecord, BreakerStatus, BreakerType
bb = BreakerBlockMapper()
print("BreakerBlockMapper attributes/init:", inspect.signature(bb.__init__))

print("\n=== CHECKING MODULE 4.3 FVG ===")
from Module_4_3_FVG import FVGMapper, FVGRecord, FVGStatus, FVGDirection
fvg = FVGMapper()
print("FVGMapper attributes/init:", inspect.signature(fvg.__init__))
