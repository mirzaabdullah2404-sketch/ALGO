import pandas as pd
import numpy as np

py_df = pd.read_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv")
mql_df = pd.read_csv(r"D:\Quant Modle\m4_parity_mql5.csv")

py_fvg = py_df[py_df['Type'] == 'FVG'].copy()
mql_fvg = mql_df[mql_df['Type'] == 'FVG'].copy()

print(f"Total Python FVGs: {len(py_fvg)}")
print(f"Total MQL5 FVGs: {len(mql_fvg)}")

# Cross match
unmatched_py = []
matched_py = []

for idx, r in py_fvg.iterrows():
    m = mql_fvg[
        (mql_fvg['Symbol'] == r['Symbol']) &
        (mql_fvg['EvalDate'] == r['EvalDate']) &
        (mql_fvg['Timeframe'] == r['Timeframe']) &
        (mql_fvg['BarTime'] == r['BarTime']) &
        (abs(mql_fvg['Top'] - r['Top']) < 0.00005) &
        (abs(mql_fvg['Bottom'] - r['Bottom']) < 0.00005)
    ]
    if len(m) > 0:
        matched_py.append((r, m.iloc[0]))
    else:
        # Check if there is a zone at the same symbol, date, timeframe, bar time with different price or status
        alt = mql_fvg[
            (mql_fvg['Symbol'] == r['Symbol']) &
            (mql_fvg['EvalDate'] == r['EvalDate']) &
            (mql_fvg['Timeframe'] == r['Timeframe']) &
            (mql_fvg['BarTime'] == r['BarTime'])
        ]
        unmatched_py.append((r, alt))

print(f"Matched: {len(matched_py)}, Unmatched Python FVGs: {len(unmatched_py)}")

print("\n=== THE 17 UNMATCHED PYTHON FVGS ===")
for i, (r, alt) in enumerate(unmatched_py):
    sym = r['Symbol']
    dt = r['EvalDate']
    tf = r['Timeframe']
    bt = r['BarTime']
    top = r['Top']
    bot = r['Bottom']
    st = r['Status']
    print(f"[{i+1}] {sym} | {dt} | {tf} | {bt} | Top={top:.5f} Bot={bot:.5f} | Status={st}")
    if len(alt) > 0:
        print(f"     MQL5 has different price/status: Top={alt.iloc[0]['Top']:.5f} Bot={alt.iloc[0]['Bottom']:.5f} Status={alt.iloc[0]['Status']}")
    else:
        print(f"     MQL5 status: MISSING (filtered out)")

# Find MQL5-only FVGs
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

print(f"\nTotal MQL5-only FVGs (not in Python): {len(mql_only)}")
