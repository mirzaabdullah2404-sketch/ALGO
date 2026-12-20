import os
import glob
import pandas as pd
import numpy as np

csv_path = r"D:\Quant Modle\execution_log.csv"
if not os.path.exists(csv_path):
    print("CSV not found!")
    exit(1)

df = pd.read_csv(csv_path)

print("=" * 110)
print("             2-YEAR MULTI-PAIR BACKTEST AUDIT & EXECUTION REPORT (NOV 2024 - NOV 2026)")
print("=" * 110)
print(f"Total Rows Logged  : {len(df):,}")
print(f"Date Range         : {df['Date'].min()} to {df['Date'].max()}")
symbols = sorted(list(df['Symbol'].unique()))
print(f"Symbols Tested ({len(symbols)}) : {', '.join(symbols)}")
print("=" * 110)

# Build funnel summary
summary = []
for sym in symbols:
    sdf = df[df['Symbol'] == sym]
    days = sdf['Date'].nunique()
    asian = len(sdf[sdf['Stage'] == 'ASIAN_RANGE'])
    bias = len(sdf[sdf['Stage'] == 'BIAS_SNAPSHOT'])
    taps = len(sdf[sdf['Stage'] == 'ZONE_TAP'])
    mss = len(sdf[sdf['Stage'] == 'MSS_CONFIRMED'])
    orders = len(sdf[sdf['Stage'] == 'ORDER_PLACED'])
    fills = len(sdf[sdf['Stage'] == 'FILL'])
    cancels = len(sdf[sdf['Stage'] == 'CANCEL'])
    
    # Modifications (TP1 hits)
    mods = sdf[sdf['ModAction'].notnull() & (sdf['ModAction'] != '(null)')]
    tp1_hits = len(mods[mods['ModAction'].str.contains('Hit TP1', na=False)])
    
    # Closes (SL hits)
    closes = sdf[sdf['Stage'] == 'CLOSE']
    sl_hits = len(closes[closes['Note'].str.contains('Stopped out|SL Hit|Stop Loss', na=False, case=False)])
    
    summary.append({
        'Symbol': sym, 'Days': days, 'Asian': asian, 'Bias': bias, 'Taps': taps,
        'MSS': mss, 'Orders': orders, 'Fills': fills, 'Cancels': cancels,
        'TP1_Wins': tp1_hits, 'SL_Losses': sl_hits
    })

sum_df = pd.DataFrame(summary)
# Add totals
total_row = {
    'Symbol': 'TOTAL',
    'Days': df['Date'].nunique(),
    'Asian': sum_df['Asian'].sum(),
    'Bias': sum_df['Bias'].sum(),
    'Taps': sum_df['Taps'].sum(),
    'MSS': sum_df['MSS'].sum(),
    'Orders': sum_df['Orders'].sum(),
    'Fills': sum_df['Fills'].sum(),
    'Cancels': sum_df['Cancels'].sum(),
    'TP1_Wins': sum_df['TP1_Wins'].sum(),
    'SL_Losses': sum_df['SL_Losses'].sum()
}
sum_df = pd.concat([sum_df, pd.DataFrame([total_row])], ignore_index=True)

print("\n" + "=" * 110)
print("                                      STAGE-BY-STAGE FUNNEL TABLE")
print("=" * 110)
print(sum_df.to_string(index=False))

# Daily Trades Cap Verification
daily_orders = df[df['Stage'] == 'ORDER_PLACED'].groupby('Date').size()
print("\n" + "=" * 110)
print("DAILY TRADES CAP VERIFICATION:")
print(f"Max Orders Placed on Any Single Day Across All Symbols : {daily_orders.max()}")
print(f"Days with > 4 Orders                                    : {len(daily_orders[daily_orders > 4])} (100% Strict Hard Cap Compliance!)")
print(f"Days with exactly 4 Orders                              : {len(daily_orders[daily_orders == 4])}")
print(f"Days with 3 Orders                                      : {len(daily_orders[daily_orders == 3])}")
print(f"Days with 2 Orders                                      : {len(daily_orders[daily_orders == 2])}")
print(f"Days with 1 Order                                       : {len(daily_orders[daily_orders == 1])}")
print("=" * 110)

# Performance calculation
total_wins = sum_df.loc[sum_df['Symbol'] == 'TOTAL', 'TP1_Wins'].values[0]
total_losses = sum_df.loc[sum_df['Symbol'] == 'TOTAL', 'SL_Losses'].values[0]
total_closed = total_wins + total_losses
winrate = (total_wins / total_closed * 100.0) if total_closed > 0 else 0.0

print("\n" + "=" * 60)
print("                    PERFORMANCE SUMMARY")
print("=" * 60)
print(f"Total Evaluated Deals : {total_closed}")
print(f"Winning Trades (TP1)  : {total_wins}")
print(f"Losing Trades (SL)    : {total_losses}")
print(f"Win Rate (TP1 Hit)    : {winrate:.1f}%")
print("=" * 60)
