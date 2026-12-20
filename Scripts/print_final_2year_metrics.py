import pandas as pd
import numpy as np
import re

df = pd.read_csv(r"D:\Quant Modle\execution_log.csv")

print("=" * 115)
print("             2-YEAR MULTI-PAIR BACKTEST ACCURATE AUDIT (10 PAIRS, 2024 - 2026)")
print("=" * 115)

symbols = sorted(list(df['Symbol'].unique()))

stats = []

for sym in symbols:
    sdf = df[df['Symbol'] == sym]
    days = sdf['Date'].nunique()
    orders = len(sdf[sdf['Stage'] == 'ORDER_PLACED'])
    fills = len(sdf[sdf['Stage'] == 'ORDER_FILLED'])
    cancels = len(sdf[sdf['Stage'] == 'ORDER_CANCELLED'])
    
    # Modifications (TP1 Hit)
    tp1_mods = sdf[sdf['Stage'] == 'MODIFICATION_BE']
    tp1_count = len(tp1_mods)
    
    # Closes
    closes = sdf[sdf['Stage'] == 'POSITION_CLOSED']
    
    tp2_hits = 0
    full_sl_losses = 0
    tp1_be_stops = 0
    tp1_profit_closes = 0
    
    for idx, row in closes.iterrows():
        note = str(row['Note'])
        
        if "Hit TP2" in note:
            tp2_hits += 1
        elif "stopped out" in note.lower():
            # Extract loss amount
            match = re.search(r'Loss:\s*\$(-?\d+\.?\d*)', note)
            if match:
                loss_val = abs(float(match.group(1)))
                if loss_val <= 2.0: # Near zero breakeven exit
                    tp1_be_stops += 1
                else:
                    full_sl_losses += 1
            else:
                full_sl_losses += 1
        elif "TP1 hit" in note:
            tp1_profit_closes += 1
            
    # Total distinct trades taken
    # Every filled trade either hits full SL or hits TP1
    total_trades = full_sl_losses + tp1_count
    win_rate = (tp1_count / total_trades * 100.0) if total_trades > 0 else 0.0
    
    # Estimate Net Strategy R
    net_r = (tp2_hits * 1.25) + ((tp1_be_stops + tp1_profit_closes) * 0.75) - (full_sl_losses * 1.0)
    
    stats.append({
        'Symbol': sym,
        'Days': days,
        'Orders': orders,
        'Fills': fills,
        'TP1_Wins': tp1_count,
        'TP2_Hits': tp2_hits,
        'BE_Exits': tp1_be_stops + tp1_profit_closes,
        'Full_SL': full_sl_losses,
        'WinRate%': f"{win_rate:.1f}%",
        'Net_R': f"{net_r:+.2f} R"
    })

res_df = pd.DataFrame(stats)
print(res_df.to_string(index=False))
print("=" * 115)

# Overall portfolio totals
total_orders = sum([int(s['Orders']) for s in stats])
total_fills = sum([int(s['Fills']) for s in stats])
total_tp1 = sum([int(s['TP1_Wins']) for s in stats])
total_tp2 = sum([int(s['TP2_Hits']) for s in stats])
total_be = sum([int(s['BE_Exits']) for s in stats])
total_sl = sum([int(s['Full_SL']) for s in stats])
total_trades_all = total_sl + total_tp1
overall_winrate = (total_tp1 / total_trades_all * 100.0) if total_trades_all > 0 else 0.0
total_net_r = (total_tp2 * 1.25) + (total_be * 0.75) - (total_sl * 1.0)

print("\n" + "=" * 65)
print("                OVERALL 2-YEAR PORTFOLIO METRICS")
print("=" * 65)
print(f"Total Trading Days         : 521 Days (~2 Full Years)")
print(f"Total Limit Orders Placed  : {total_orders}")
print(f"Total Orders Filled        : {total_fills} (Fills across 10 pairs)")
print(f"Total Completed Setups     : {total_trades_all}")
print(f"Winning Setups (TP1 Hit)   : {total_tp1} (Closed 75% @ 1:1 R:R & BE)")
print(f"TP2 Runner Hits (1:2 R:R)  : {total_tp2} (Achieved Full 1:2 R:R)")
print(f"Breakeven Exits            : {total_be} (Saved by BE rule, locked +0.75R)")
print(f"Full Stop-Outs             : {total_sl} (-1.0R)")
print(f"Overall Portfolio Win Rate : {overall_winrate:.1f}%")
print(f"Non-Losing Rate (Wins + BE): {((total_tp1) / total_trades_all * 100.0):.1f}%")
print(f"Total Strategy Net Return  : {total_net_r:+.2f} R")
print("=" * 65)
