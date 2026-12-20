import pandas as pd

df = pd.read_csv(r"D:\Quant Modle\execution_log_3months.csv")
sub = df[(df['Symbol'] == 'XAUUSD') & (df['Date'].isin(['2026.11.03', '2026.11.04']))]
print("=== FROM EXECUTION_LOG_3MONTHS.CSV (REFERENCED BY USER) ===")
for idx, r in sub.iterrows():
    print(f"[{r['Timestamp']}] [{r['Stage']}] Order:{r['OrderTicket']} Pos:{r['PosTicket']} Entry:{r['EntryPrice']} SL:{r['StopLoss']} Lot:{r['LotSize']} Note: {r['Note']}")
