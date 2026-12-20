import os
import sys
import time
import glob
import pandas as pd
import numpy as np

def run_unified_audit():
    sys.stdout.reconfigure(encoding="utf-8")
    
    # Locate execution_log.csv from Tester directory and workspace
    tester_csv_candidates = glob.glob(os.path.expandvars(r"%APPDATA%\MetaQuotes\Tester\**\execution_log.csv"), recursive=True)
    if not tester_csv_candidates:
        local_csv = r"D:\Quant Modle\execution_log.csv"
        if os.path.exists(local_csv):
            csv_path = local_csv
        else:
            print("[ERROR] execution_log.csv not found!")
            return
    else:
        csv_path = max(tester_csv_candidates, key=os.path.getmtime)
        # copy to local
        import shutil
        shutil.copy2(csv_path, r"D:\Quant Modle\execution_log.csv")
        csv_path = r"D:\Quant Modle\execution_log.csv"

    mtime = os.path.getmtime(csv_path)
    mtime_str = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(mtime))
    size = os.path.getsize(csv_path)

    print("=" * 110)
    print("           UNIFIED 3-MONTH AUDIT & EXECUTION REPORT (AUGUST - NOVEMBER 2026)")
    print("=" * 110)
    print(f"Source CSV       : {csv_path}")
    print(f"File Size        : {size:,} bytes")
    print(f"Last Modified    : {mtime_str}")
    print("=" * 110)

    try:
        df = pd.read_csv(csv_path)
    except Exception as e:
        print(f"[ERROR] Failed to read CSV: {e}")
        return

    # Find agent log
    agent_logs = glob.glob(os.path.expandvars(r"%APPDATA%\MetaQuotes\Tester\**\logs\*.log"), recursive=True)
    deals_data = {}
    if agent_logs:
        latest_agent_log = max(agent_logs, key=os.path.getmtime)
        try:
            with open(latest_agent_log, "r", encoding="utf-16", errors="ignore") as f:
                lines = f.readlines()
            for l in lines:
                if "deal #" in l:
                    # extract deal
                    # e.g. deal #56 sell 0.92 USDJPY at 158.054 done (based on order #64)
                    pass
        except:
            pass

    symbols = ["EURUSD", "GBPUSD", "USDJPY", "AUDUSD", "XAUUSD"]

    # 1. FUNNEL TABLE
    print("\n" + "=" * 110)
    print("                                      STAGE-BY-STAGE FUNNEL TABLE")
    print("=" * 110)
    print(f"{'SYMBOL':<8} | {'DAYS':<4} | {'ASIAN':<5} | {'SNAP':<4} | {'BIAS':<4} | {'TAPS':<4} | {'MSS':<4} | {'PATT':<4} | {'ORDR':<4} | {'FILL':<4} | {'CANC':<4} | {'TP1(1:2)':<8} | {'BE':<4} | {'TP2(1:3)':<8} | {'SL':<4}")
    print("-" * 110)

    tot_days = df['Date'].nunique()
    tot_asian = len(df[df['Stage'] == 'ASIAN_RANGE'])
    tot_snaps = len(df[df['Stage'] == 'BIAS_SNAPSHOT'])
    tot_bias = len(df[(df['Stage'] == 'BIAS_SNAPSHOT') & (df['Bias'].isin(['BULLISH', 'BEARISH']))])
    tot_taps = len(df[df['Stage'] == 'ZONE_TAP'])
    tot_mss = len(df[df['Stage'] == 'MSS_CONFIRMED'])
    tot_patt = len(df[df['Stage'] == 'PATTERN_SELECTED'])
    tot_ordr = len(df[df['Stage'] == 'ORDER_PLACED'])
    tot_fill = len(df[df['Stage'] == 'ORDER_FILLED'])
    tot_canc = len(df[df['Stage'] == 'ORDER_CANCELLED'])
    tot_tp1 = 0
    tot_be = 0
    tot_tp2 = 0
    tot_sl = 0

    for sym in symbols:
        sub = df[df['Symbol'] == sym]
        if sub.empty:
            print(f"{sym:<8} | {0:<4} | {0:<5} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<8} | {0:<4} | {0:<8} | {0:<4}")
            continue

        days = sub['Date'].nunique()
        asian = len(sub[sub['Stage'] == 'ASIAN_RANGE'])
        snaps = len(sub[sub['Stage'] == 'BIAS_SNAPSHOT'])
        bias_set = len(sub[(sub['Stage'] == 'BIAS_SNAPSHOT') & (sub['Bias'].isin(['BULLISH', 'BEARISH']))])
        taps = len(sub[sub['Stage'] == 'ZONE_TAP'])
        mss = len(sub[sub['Stage'] == 'MSS_CONFIRMED'])
        patterns = len(sub[sub['Stage'] == 'PATTERN_SELECTED'])
        orders = len(sub[sub['Stage'] == 'ORDER_PLACED'])
        fills = len(sub[sub['Stage'] == 'ORDER_FILLED'])
        cancels = len(sub[sub['Stage'] == 'ORDER_CANCELLED'])
        
        # Matches in position closed / modifications
        tp1 = len(sub[sub['Stage'] == 'MODIFICATION_BE'])
        be = len(sub[(sub['Stage'] == 'POSITION_CLOSED') & (sub['Note'].str.contains('runner closed|Breakeven', case=False, na=False))])
        tp2 = len(sub[(sub['Stage'] == 'POSITION_CLOSED') & (sub['Note'].str.contains('1:3', case=False, na=False))])
        sl = len(sub[(sub['Stage'] == 'POSITION_CLOSED') & (sub['Note'].str.contains('stopped out|Loss:', case=False, na=False))])

        tot_tp1 += tp1
        tot_be += be
        tot_tp2 += tp2
        tot_sl += sl

        print(f"{sym:<8} | {days:<4} | {asian:<5} | {snaps:<4} | {bias_set:<4} | {taps:<4} | {mss:<4} | {patterns:<4} | {orders:<4} | {fills:<4} | {cancels:<4} | {tp1:<8} | {be:<4} | {tp2:<8} | {sl:<4}")

    print("-" * 110)
    print(f"{'TOTAL':<8} | {tot_days:<4} | {tot_asian:<5} | {tot_snaps:<4} | {tot_bias:<4} | {tot_taps:<4} | {tot_mss:<4} | {tot_patt:<4} | {tot_ordr:<4} | {tot_fill:<4} | {tot_canc:<4} | {tot_tp1:<8} | {tot_be:<4} | {tot_tp2:<8} | {tot_sl:<4}")
    print("=" * 110)

    # 2. ORDERS TABLE WITH INTENDED VS ACTUAL RISK
    orders = df[df['Stage'] == 'ORDER_PLACED'].copy()
    fills = df[df['Stage'] == 'ORDER_FILLED'].copy()
    cancels = df[df['Stage'] == 'ORDER_CANCELLED'].copy()
    mods = df[df['Stage'] == 'MODIFICATION_BE'].copy()
    closes = df[df['Stage'] == 'POSITION_CLOSED'].copy()

    print("\n" + "=" * 135)
    print("                                      ORDER-BY-ORDER AUDIT TABLE")
    print("=" * 135)
    print(f"{'#':<3} | {'DATE':<10} | {'SYMBOL':<7} | {'DIR':<4} | {'TICKET':<6} | {'LOTS':<5} | {'ENTRY':<10} | {'SL':<10} | {'INTENDED $':<10} | {'ACTUAL $':<9} | {'STATUS':<9} | {'OUTCOME'}")
    print("-" * 135)

    order_rows = []
    trade_outcomes = []

    for o_idx, (_, o) in enumerate(orders.iterrows()):
        sym = o['Symbol']
        t_ord = int(o['OrderTicket'])
        date = o['Date']
        entry = o['EntryPrice']
        sl = o['StopLoss']
        lots = o['LotSize']
        int_risk = float(o['IntendedRisk'])
        act_risk = float(o['ActualRisk'])
        dir_str = "BUY" if entry > sl else "SELL"

        # Check Fill
        f = fills[(fills['Symbol'] == sym) & (fills['OrderTicket'] == t_ord)]
        c = cancels[(cancels['Symbol'] == sym) & (cancels['OrderTicket'] == t_ord)]

        status = "PENDING"
        outcome = "Unfilled"
        r_multiple = 0.0

        if not c.empty:
            status = "CANCELLED"
            skip_r = str(c.iloc[0]['SkipReason'])
            outcome = skip_r if skip_r != "(null)" and skip_r != "" else "Cancelled (KZ 24:00 / Invalidation)"
        elif not f.empty:
            status = "FILLED"
            pos_id = int(f.iloc[0]['PosTicket'])
            cl = closes[(closes['Symbol'] == sym) & (closes['PosTicket'] == pos_id)]
            m = mods[(mods['Symbol'] == sym) & (mods['PosTicket'] == pos_id)]
            
            if not cl.empty:
                note = str(cl.iloc[0]['Note'])
                if "stopped out" in note.lower() or "loss:" in note.lower():
                    outcome = "SL Hit (-1.0R)"
                    r_multiple = -1.0
                elif not m.empty:
                    if "1:3" in note.lower():
                        outcome = "TP1 (1:2) + TP2 (1:3) (+2.25R)"
                        r_multiple = 2.25 # 75% @ +2R (+1.5R) + 25% @ +3R (+0.75R) = +2.25R
                    else:
                        outcome = "TP1 (1:2) + BE Runner (+1.50R)"
                        r_multiple = 1.50 # 75% @ +2R (+1.5R) + 25% @ 0R = +1.50R
                else:
                    outcome = note
            else:
                if not m.empty:
                    outcome = "TP1 Hit (+1.5R), Runner Open @ BE"
                    r_multiple = 1.50
                else:
                    outcome = "Position Open"

            trade_outcomes.append({
                'Symbol': sym,
                'Ticket': pos_id,
                'Date': date,
                'R': r_multiple,
                'Outcome': outcome
            })

        print(f"{o_idx+1:<3} | {date:<10} | {sym:<7} | {dir_str:<4} | {t_ord:<6} | {lots:<5.2f} | {entry:<10.5f} | {sl:<10.5f} | ${int_risk:<9.2f} | ${act_risk:<8.2f} | {status:<9} | {outcome}")

    print("=" * 135)

    # 3. PERFORMANCE METRICS (R COUNTS ONLY)
    print("\n" + "=" * 60)
    print("                     PERFORMANCE SUMMARY")
    print("=" * 60)
    if trade_outcomes:
        tot_closed = len(trade_outcomes)
        wins = [t for t in trade_outcomes if t['R'] > 0]
        losses = [t for t in trade_outcomes if t['R'] < 0]
        be_trades = [t for t in trade_outcomes if t['R'] == 0]
        total_r = sum(t['R'] for t in trade_outcomes)
        win_rate = (len(wins) / tot_closed) * 100.0 if tot_closed > 0 else 0.0

        print(f"Total Closed Trades : {tot_closed}")
        print(f"Winning Trades      : {len(wins)}")
        print(f"Losing Trades (SL)  : {len(losses)}")
        print(f"Breakeven Trades    : {len(be_trades)}")
        print(f"Win Rate            : {win_rate:.1f}%")
        print(f"Total Strategy R    : {total_r:+.2f} R")
        print("\nPer-Symbol Trade & R Counts:")
        for s in symbols:
            s_trades = [t for t in trade_outcomes if t['Symbol'] == s]
            s_r = sum(t['R'] for t in s_trades)
            s_w = len([t for t in s_trades if t['R'] > 0])
            s_l = len([t for t in s_trades if t['R'] < 0])
            print(f"  - {s:<7}: {len(s_trades):2d} trades | {s_w}W / {s_l}L | Total: {s_r:+.2f} R")
    print("=" * 60)

if __name__ == '__main__':
    run_unified_audit()
