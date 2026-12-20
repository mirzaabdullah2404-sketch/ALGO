import pandas as pd
import numpy as np

py_df = pd.read_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv")
mql_df = pd.read_csv(r"D:\Quant Modle\m4_parity_mql5.csv")

# Filter MQL5 to Python parity types only (IsSpecDefined == False)
mql_py_types = mql_df[mql_df["IsSpecDefined"] == False].copy()

print(f"Total Python Zones: {len(py_df)} (FVG: {len(py_df[py_df['Type']=='FVG'])}, Breaker: {len(py_df[py_df['Type']=='BREAKER'])})")
print(f"Total MQL5 Zones for Python Types: {len(mql_py_types)} (FVG: {len(mql_py_types[mql_py_types['Type']=='FVG'])}, Breaker: {len(mql_py_types[mql_py_types['Type']=='BREAKER'])})")

# Let's inspect FVG differences:
# Match on Symbol, EvalDate, Timeframe, BarTime, Top, Bottom
py_keys = set()
for idx, r in py_df.iterrows():
    key = (r['Symbol'], r['EvalDate'], r['Type'], r['Timeframe'], r['BarTime'], round(r['Top'], 5), round(r['Bottom'], 5))
    py_keys.add(key)

mql_keys = set()
for idx, r in mql_py_types.iterrows():
    key = (r['Symbol'], r['EvalDate'], r['Type'], r['Timeframe'], r['BarTime'], round(r['Top'], 5), round(r['Bottom'], 5))
    mql_keys.add(key)

common = py_keys.intersection(mql_keys)
in_py_not_mql = py_keys - mql_keys
in_mql_not_py = mql_keys - py_keys

print(f"\nExact Keys Matched: {len(common)}")
print(f"Keys in Python but not MQL5: {len(in_py_not_mql)}")
print(f"Keys in MQL5 but not Python: {len(in_mql_not_py)}")

if in_py_not_mql:
    print("\nSample in Python not in MQL5:")
    for k in list(in_py_not_mql)[:5]:
        print(" ", k)

if in_mql_not_py:
    print("\nSample in MQL5 not in Python:")
    for k in list(in_mql_not_py)[:5]:
        print(" ", k)
