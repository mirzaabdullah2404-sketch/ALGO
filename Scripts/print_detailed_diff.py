import pandas as pd
import numpy as np

py_df = pd.read_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv")
mql_df = pd.read_csv(r"D:\Quant Modle\m4_parity_mql5.csv")

py_fvg = py_df[py_df['Type'] == 'FVG'].copy()
mql_fvg = mql_df[mql_df['Type'] == 'FVG'].copy()

# Print the 18 unmatched python FVGs with all details
unmatched = []
for idx, r in py_fvg.iterrows():
    m = mql_fvg[
        (mql_fvg['Symbol'] == r['Symbol']) &
        (mql_fvg['EvalDate'] == r['EvalDate']) &
        (mql_fvg['Timeframe'] == r['Timeframe']) &
        (mql_fvg['BarTime'] == r['BarTime']) &
        (abs(mql_fvg['Top'] - r['Top']) < 0.00005) &
        (abs(mql_fvg['Bottom'] - r['Bottom']) < 0.00005)
    ]
    if len(m) == 0:
        unmatched.append(r)

df_unmatched = pd.DataFrame(unmatched)
print("=== 18 UNMATCHED PYTHON FVGS ===")
print(df_unmatched[['Symbol', 'EvalDate', 'Timeframe', 'Direction', 'BarTime', 'Top', 'Bottom', 'Status']].to_string(index=False))

# Print the 12 MQL5-only FVGs
mql_only = []
for idx, r in mql_fvg.iterrows():
    m = py_fvg[
        (py_fvg['Symbol'] == r['Symbol']) &
        (py_fvg['EvalDate'] == r['EvalDate']) &
        (py_fvg['Timeframe'] == r['Timeframe']) &
        (py_fvg['BarTime'] == r['BarTime']) &
        (abs(py_fvg['Top'] - r['Top']) < 0.00005) &
        (abs(py_fvg['Bottom'] - r['Bottom']) < 0.00005)
    ]
    if len(m) == 0:
        mql_only.append(r)

df_mql_only = pd.DataFrame(mql_only)
print("\n=== 12 MQL5-ONLY FVGS ===")
print(df_mql_only[['Symbol', 'EvalDate', 'Timeframe', 'Direction', 'BarTime', 'Top', 'Bottom', 'Status']].to_string(index=False))
