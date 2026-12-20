import MetaTrader5 as mt5
from datetime import datetime, timezone, timedelta
mt5.initialize()
symbols = ['EURUSD', 'GBPUSD', 'USDJPY', 'XAUUSD', 'USTEC', 'US500', 'DE40', 'UK100', 'US30', 'WTI']
# Check bars on a typical weekday, e.g. 2026.03.18 from 03:00 to 07:00 Server
dt_from = datetime(2026, 3, 18, 3, 0, tzinfo=timezone.utc)
dt_to = datetime(2026, 3, 18, 7, 0, tzinfo=timezone.utc)
print(f"Asian Window Check: 03:00 to 07:00 Server (20:00 to 00:00 NY) on 2026.03.18:")
print(f"{'Symbol':<8} | {'Total M15 Bars':<15} | {'First Bar':<18} | {'Last Bar':<18} | Status")
print("-" * 80)
for sym in symbols:
    rates = mt5.copy_rates_range(sym, mt5.TIMEFRAME_M15, dt_from, dt_to)
    if rates is None or len(rates) == 0:
        print(f"{sym:<8} | {0:<15} | {'None':<18} | {'None':<18} | CLOSED / NO DATA")
    else:
        t_first = datetime.fromtimestamp(rates[0]['time'], tz=timezone.utc).strftime('%H:%M')
        t_last = datetime.fromtimestamp(rates[-1]['time'], tz=timezone.utc).strftime('%H:%M')
        status = "FULL COVERAGE (16/16)" if len(rates) == 16 else f"PARTIAL ({len(rates)}/16)"
        print(f"{sym:<8} | {len(rates):<15} | {t_first:<18} | {t_last:<18} | {status}")
mt5.shutdown()
