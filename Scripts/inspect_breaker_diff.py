import pandas as pd

py_df = pd.read_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv")
py_brk = py_df[py_df['Type'] == 'BREAKER']
print("Python Breakers (4):")
print(py_brk.to_string())

mql_df = pd.read_csv(r"D:\Quant Modle\m4_parity_mql5.csv")
mql_brk = mql_df[mql_df['Type'] == 'BREAKER']

for idx, r in py_brk.iterrows():
    sym = r['Symbol']
    dt = r['EvalDate']
    tf = r['Timeframe']
    print(f"\nMatching Python Breaker: {sym} {dt} {tf} Top={r['Top']} Bot={r['Bottom']} BarTime={r['BarTime']}")
    m = mql_brk[(mql_brk['Symbol']==sym) & (mql_brk['EvalDate']==dt) & (mql_brk['Timeframe']==tf)]
    print("MQL5 Breakers for same case:")
    print(m[['BarTime', 'Top', 'Bottom', 'Status']].to_string())
