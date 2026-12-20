import MetaTrader5 as mt5
from datetime import datetime, timezone, timedelta

mt5.initialize(path=r"C:\Program Files\MetaTrader 5\terminal64.exe")

weeks = [
    ("Winter Baseline", datetime(2026, 1, 11, tzinfo=timezone.utc)),
    ("Winter Baseline", datetime(2026, 2, 15, tzinfo=timezone.utc)),
    ("Pre-US DST", datetime(2026, 3, 1, tzinfo=timezone.utc)),
    ("March 8-28 (US DST Begins Mar 8)", datetime(2026, 3, 8, tzinfo=timezone.utc)),
    ("March 8-28 (US DST Gap Week 1)", datetime(2026, 3, 15, tzinfo=timezone.utc)),
    ("March 8-28 (US DST Gap Week 2)", datetime(2026, 3, 22, tzinfo=timezone.utc)),
    ("Summer Baseline", datetime(2026, 7, 12, tzinfo=timezone.utc)),
    ("Pre-EU DST End", datetime(2026, 10, 18, tzinfo=timezone.utc)),
    ("Oct 25-31 (EU DST Ends Oct 25)", datetime(2026, 10, 25, tzinfo=timezone.utc)),
    ("Nov 1 Window (US DST Ends Nov 1)", datetime(2026, 11, 1, tzinfo=timezone.utc))
]

print("====================================================================================================")
print("        REAL BROKER (MetaQuotes-Demo) EURUSD H1 WEEKLY OPEN OFFSET VERIFICATION (2026)             ")
print("====================================================================================================")
print(f"{'#':<2} | {'Week Period / Description':<36} | {'First H1 Bar (Server)':<20} | {'NY Time (Server-7h)':<20} | Day / Time Status")
print("-" * 115)

for i, (label, w_start) in enumerate(weeks, 1):
    w_end = w_start + timedelta(days=7)
    rates = mt5.copy_rates_range("EURUSD", mt5.TIMEFRAME_H1, w_start, w_end)
    if rates is not None and len(rates) > 0:
        first_bar_ts = rates[0]['time']
        bar_dt = datetime.fromtimestamp(first_bar_ts, tz=timezone.utc)
        ny_dt = bar_dt - timedelta(hours=7)
        day_name = bar_dt.strftime('%A')
        bar_str = bar_dt.strftime('%Y.%m.%d %H:%M')
        ny_str = ny_dt.strftime('%Y.%m.%d %H:%M')
        is_monday_00 = (bar_dt.weekday() == 0 and bar_dt.hour == 0 and bar_dt.minute == 0)
        status = "VERIFIED: Monday 00:00 Server = Sunday 17:00 NY" if is_monday_00 else f"SHIFTED ({day_name} {bar_dt.hour:02d}:00)"
        print(f"{i:<2} | {label:<36} | {bar_str:<20} | {ny_str:<20} | {status}")
    else:
        print(f"{i:<2} | {label:<36} | NO DATA              | -                    | -")

print("====================================================================================================")
mt5.shutdown()
