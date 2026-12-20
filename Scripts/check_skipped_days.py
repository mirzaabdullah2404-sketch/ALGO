import MetaTrader5 as mt5
from datetime import datetime, timedelta
mt5.initialize()
symbols = ["EURUSD", "GBPUSD", "USDJPY", "AUDUSD", "XAUUSD"]
dt = datetime(2026, 8, 10, 7, 0)
end_dt = datetime(2026, 11, 6, 7, 0)
skipped = {}
for s in symbols:
    skipped[s] = []
while dt <= end_dt:
    if dt.weekday() < 5: # Monday - Friday
        srv_start = dt - timedelta(hours=4)
        srv_end = dt - timedelta(seconds=1) # 06:59:59
        for s in symbols:
            rates = mt5.copy_rates_range(s, mt5.TIMEFRAME_M15, srv_start, srv_end)
            cnt = len(rates) if rates is not None else 0
            if cnt < 16:
                skipped[s].append((dt.strftime('%Y.%m.%d (%a)'), cnt))
    dt += timedelta(days=1)
print("=== SKIPPED DAYS AUDIT (16/16 BAR CHECK) ===")
for s in symbols:
    print(f"\nSymbol: {s} (Total skipped: {len(skipped[s])} days)")
    for d, c in skipped[s]:
        print(f"  Date: {d} | Bars found: {c}/16")
mt5.shutdown()
