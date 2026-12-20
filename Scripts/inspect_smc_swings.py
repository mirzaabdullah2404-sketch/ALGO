import sys
sys.stdout.reconfigure(encoding="utf-8")
import smartmoneyconcepts as smc
import inspect

print("smc.swing_highs_lows source:")
try:
    print(inspect.getsource(smc.smc.swing_highs_lows))
except Exception as e:
    print(e)
