import MetaTrader5 as mt5
mt5.initialize()
symbols = ['USTEC', 'US500', 'DE40', 'UK100', 'US30', 'WTI', 'BRN', 'NG', 'EURUSD', 'XAUUSD']
print(f"{'Symbol':<8} | {'Path':<25} | {'Desc':<26} | {'Contract':<9} | {'Point':<7} | {'TickSz':<7} | {'TickVal':<8} | {'TradeMode':<10} | {'Base/Profit'}")
print("-" * 125)
for sym in symbols:
    s = mt5.symbol_info(sym)
    if s:
        tm_str = {0:'Disabled', 1:'LongOnly', 2:'ShortOnly', 3:'CloseOnly', 4:'Full'}.get(s.trade_mode, str(s.trade_mode))
        print(f"{s.name:<8} | {s.path:<25} | {s.description[:26]:<26} | {s.trade_contract_size:<9.1f} | {s.point:<7} | {s.trade_tick_size:<7} | {s.trade_tick_value:<8.2f} | {tm_str:<10} | {s.currency_base}/{s.currency_profit}")
mt5.shutdown()
