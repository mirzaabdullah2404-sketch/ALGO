import pandas as pd
import numpy as np

py_df = pd.read_csv('m4_qualifying_python_zones.csv')
mql_df = pd.read_csv('m4_parity_mql5.csv')

py_fvg = py_df[py_df['Type'] == 'FVG'].copy()
mql_fvg = mql_df[mql_df['Type'] == 'FVG'].copy()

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

print(f"Total unmatched: {len(unmatched)}")
for i, r in enumerate(unmatched):
    sym = r['Symbol']
    ed = r['EvalDate']
    tf = r['Timeframe']
    bt = r['BarTime']
    top = r['Top']
    bot = r['Bottom']
    st = r['Status']
    print(f"[{i+1}] {sym} | {ed} | {tf} | {bt} | Top={top:.5f} Bot={bot:.5f} | Status={st}")
