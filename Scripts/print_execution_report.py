import os
import datetime
import pandas as pd

def format_time(ts):
    return datetime.datetime.fromtimestamp(ts).strftime('%Y-%m-%d %H:%M:%S')

def main():
    log_path = r"D:\Quant Modle\execution_log.csv"
    if not os.path.exists(log_path):
        print(f"[ERROR] {log_path} does not exist.")
        return

    mtime = format_time(os.path.getmtime(log_path))
    df = pd.read_csv(log_path)

    print("=" * 100)
    print("LIVE DEMO EXECUTION ENGINE AUDIT REPORT (M1 TO M11 INTEGRATED)")
    print("=" * 100)
    print(f"**Source CSV**: `{log_path}` | **Modified Timestamp**: `{mtime}`")
    print(f"**Total Stage Events Logged**: {len(df)}\n")

    print("### Event Stages Breakdown")
    print(df['Stage'].value_counts().to_markdown())
    print("\n")

    print("### Stage-by-Stage Detailed Event Log (First 25 Events)")
    cols_to_show = ['Timestamp', 'Symbol', 'Stage', 'Bias', 'QualZonesCount', 'EntryPrice', 'StopLoss', 'LotSize', 'SkipReason', 'Note']
    present_cols = [c for c in cols_to_show if c in df.columns]
    print(df[present_cols].head(25).to_markdown(index=False))

    if 'TRADE_SKIPPED' in df['Stage'].values:
        print("\n\n### Skips Recorded with Explicit Reasons")
        skips = df[df['Stage'] == 'TRADE_SKIPPED']
        print(skips[['Timestamp', 'Symbol', 'Bias', 'SkipReason', 'Note']].to_markdown(index=False))

    orders = df[df['Stage'].isin(['ORDER_PLACED', 'ORDER_FILLED', 'MODIFICATION_BE', 'POSITION_CLOSED'])]
    if len(orders) > 0:
        print("\n\n### Live Order Execution & Management Lifecycle Events")
        order_cols = ['Timestamp', 'Symbol', 'Stage', 'PatternType', 'EntryPrice', 'StopLoss', 'LotSize', 'OrderTicket', 'PosTicket', 'Note']
        present_order_cols = [c for c in order_cols if c in orders.columns]
        print(orders[present_order_cols].to_markdown(index=False))

if __name__ == '__main__':
    main()
