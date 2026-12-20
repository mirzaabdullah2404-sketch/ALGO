import pandas as pd
df = pd.read_csv(r"D:\Quant Modle\execution_log.csv")

# Filter for orders, fills, modifications, and closes
trades_df = df[df['Stage'].isin(['ORDER_PLACED', 'ORDER_FILLED', 'MODIFICATION_BE', 'POSITION_CLOSED', 'ORDER_CANCELLED'])]
cols = ['Date', 'Timestamp', 'Symbol', 'Stage', 'OrderTicket', 'PosTicket', 'EntryPrice', 'StopLoss', 'LotSize', 'FillPrice', 'ClosePrice', 'PnL', 'Note']
print(trades_df[cols].to_string())
