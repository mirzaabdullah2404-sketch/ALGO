import pandas as pd

mql_df = pd.read_csv(r"D:\Quant Modle\m4_parity_mql5.csv")
mql_brk = mql_df[mql_df['Type'] == 'BREAKER']
py_df = pd.read_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv")
py_brk = py_df[py_df['Type'] == 'BREAKER']

print("=== PYTHON BREAKERS (4) ===")
print(py_brk[['Symbol', 'EvalDate', 'Timeframe', 'Direction', 'BarTime', 'Top', 'Bottom', 'Status']].to_string(index=False))

print(f"\n=== MQL5 BREAKERS ({len(mql_brk)}) ===")
print(mql_brk[['Symbol', 'EvalDate', 'Timeframe', 'Direction', 'BarTime', 'Top', 'Bottom', 'Status']].to_string(index=False))
