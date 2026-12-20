import MetaTrader5 as mt5

mt5.initialize(path=r"C:\Program Files\MetaTrader 5\terminal64.exe")

symbols = ['WTI', 'BRN', 'NG', 'USTEC', 'US500', 'DE40', 'UK100', 'US30']

print("=" * 115)
print(f"{'Symbol':<8} | {'Description':<28} | {'Contract Size':<14} | {'Point':<8} | {'Tick Size':<10} | {'Tick Value':<10} | {'Trade Mode'}")
print("-" * 115)

for sym in symbols:
    s = mt5.symbol_info(sym)
    if s:
        print(f"{s.name:<8} | {s.description[:28]:<28} | {s.trade_contract_size:<14.2f} | {s.point:<8} | {s.trade_tick_size:<10} | {s.trade_tick_value:<10.2f} | {s.trade_mode}")
    else:
        print(f"{sym:<8} | NOT FOUND")
        
print("=" * 115)

# Check trading sessions
print("\nTRADING SESSIONS (Monday-Friday):")
for sym in symbols:
    s = mt5.symbol_info(sym)
    if s:
        print(f"\n--- {s.name} ---")
        for day in range(5):
            day_name = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri'][day]
            sessions = []
            for sess_idx in range(5):
                sess = mt5.symbol_info_session_trade(sym, day, sess_idx)
                if sess and (sess.open_time != 0 or sess.close_time != 0):
                    sessions.append(f"{sess.open_time//3600:02d}:{(sess.open_time%3600)//60:02d} - {sess.close_time//3600:02d}:{(sess.close_time%3600)//60:02d}")
            print(f"  {day_name}: {', '.join(sessions) if sessions else 'Closed'}")

mt5.shutdown()
