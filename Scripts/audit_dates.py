import MetaTrader5 as mt5
from datetime import datetime, timezone, timedelta

mt5.initialize(path=r"C:\Program Files\MetaTrader 5\terminal64.exe")

def audit_day(symbol, eval_dt_server):
    # ServerMinusNY_Hours = 7
    # Trading cycle midnight NY
    eval_dt_ny = eval_dt_server - timedelta(hours=7)
    cycle_midnight_ny = datetime(eval_dt_ny.year, eval_dt_ny.month, eval_dt_ny.day, 0, 0, tzinfo=timezone.utc)
    if eval_dt_ny.hour >= 20:
        cycle_midnight_ny += timedelta(days=1)
        
    asian_start_ny = cycle_midnight_ny - timedelta(hours=4) # 20:00 NY
    asian_end_ny = cycle_midnight_ny                         # 00:00 NY
    
    asian_start_srv = asian_start_ny + timedelta(hours=7)    # 03:00 Server
    asian_end_srv = asian_end_ny + timedelta(hours=7)        # 07:00 Server
    
    # 1. Asian Range
    rates_m15 = mt5.copy_rates_range(symbol, mt5.TIMEFRAME_M15, asian_start_srv, asian_end_srv)
    asian_high = None
    asian_low = None
    if rates_m15 is not None and len(rates_m15) >= 12:
        asian_high = max(r['high'] for r in rates_m15)
        asian_low = min(r['low'] for r in rates_m15)
        
    # 2. HTF Bias on H2
    # 5 trading days lookback = 60 H2 bars
    rates_h2 = mt5.copy_rates_from(symbol, mt5.TIMEFRAME_H2, asian_end_srv, 70)
    
    # Swings detection on H2 (2 bars per side)
    swings = []
    if rates_h2 is not None and len(rates_h2) >= 20:
        for i in range(2, len(rates_h2) - 2):
            b = rates_h2[i]
            is_high = (b['high'] > rates_h2[i-1]['high'] and b['high'] > rates_h2[i-2]['high'] and
                       b['high'] > rates_h2[i+1]['high'] and b['high'] > rates_h2[i+2]['high'])
            is_low = (b['low'] < rates_h2[i-1]['low'] and b['low'] < rates_h2[i-2]['low'] and
                      b['low'] < rates_h2[i+1]['low'] and b['low'] < rates_h2[i+2]['low'])
            if is_high:
                swings.append({'time': b['time'], 'price': b['high'], 'is_high': True, 'idx': i})
            elif is_low:
                swings.append({'time': b['time'], 'price': b['low'], 'is_high': False, 'idx': i})
                
    # Detect structure breaks chronologically
    breaks = []
    active_sh = None
    active_sl = None
    swing_pos = 0
    
    if rates_h2 is not None:
        for i in range(len(rates_h2)):
            # register confirmed swings
            while swing_pos < len(swings) and (swings[swing_pos]['idx'] + 2) <= i:
                s = swings[swing_pos]
                if s['is_high']:
                    active_sh = s
                else:
                    active_sl = s
                swing_pos += 1
                
            c = rates_h2[i]['close']
            b_time = rates_h2[i]['time']
            if active_sh and c > active_sh['price']:
                breaks.append({'time': b_time, 'price': c, 'is_bullish': True, 'swing': active_sh})
                active_sh = None
            if active_sl and c < active_sl['price']:
                breaks.append({'time': b_time, 'price': c, 'is_bullish': False, 'swing': active_sl})
                active_sl = None
                
    bias = "NONE"
    bias_reason = "Unclear"
    if len(breaks) >= 2:
        last_b = breaks[-1]
        second_last = breaks[-2]
        if last_b['is_bullish'] and second_last['is_bullish']:
            bias = "BULLISH"
            t1 = datetime.fromtimestamp(second_last['time'], tz=timezone.utc).strftime('%Y.%m.%d %H:%M')
            t2 = datetime.fromtimestamp(last_b['time'], tz=timezone.utc).strftime('%Y.%m.%d %H:%M')
            bias_reason = f"2 consecutive bullish breaks (at {t1} and {t2})"
        elif not last_b['is_bullish'] and not second_last['is_bullish']:
            bias = "BEARISH"
            t1 = datetime.fromtimestamp(second_last['time'], tz=timezone.utc).strftime('%Y.%m.%d %H:%M')
            t2 = datetime.fromtimestamp(last_b['time'], tz=timezone.utc).strftime('%Y.%m.%d %H:%M')
            bias_reason = f"2 consecutive bearish breaks (at {t1} and {t2})"
            
    # 3. Major 1H Swing Leg & Fib Pocket
    rates_h1 = mt5.copy_rates_from(symbol, mt5.TIMEFRAME_H1, asian_end_srv, 120)
    # ATR(14) on H1
    atr14 = 0.0010 # default fallback
    if rates_h1 is not None and len(rates_h1) >= 15:
        tr_sum = 0.0
        for i in range(len(rates_h1)-14, len(rates_h1)):
            tr = max(rates_h1[i]['high'] - rates_h1[i]['low'],
                     abs(rates_h1[i]['high'] - rates_h1[i-1]['close']),
                     abs(rates_h1[i]['low'] - rates_h1[i-1]['close']))
            tr_sum += tr
        atr14 = tr_sum / 14.0
        
    major_swings = []
    if rates_h1 is not None and len(rates_h1) >= 25:
        k = 5
        for i in range(k, len(rates_h1) - k):
            h = rates_h1[i]['high']
            l = rates_h1[i]['low']
            is_h = all(h > rates_h1[i-j]['high'] and h > rates_h1[i+j]['high'] for j in range(1, k+1))
            is_l = all(l < rates_h1[i-j]['low'] and l < rates_h1[i+j]['low'] for j in range(1, k+1))
            if is_h:
                major_swings.append({'time': rates_h1[i]['time'], 'price': h, 'is_high': True})
            elif is_l:
                major_swings.append({'time': rates_h1[i]['time'], 'price': l, 'is_high': False})
                
    leg = None
    if len(major_swings) >= 2 and bias != "NONE":
        for i in range(len(major_swings)-1, 0, -1):
            p_new = major_swings[i]
            p_old = major_swings[i-1]
            if bias == "BULLISH" and not p_old['is_high'] and p_new['is_high'] and (p_new['price'] - p_old['price']) >= (2 * atr14):
                rn = p_new['price'] - p_old['price']
                leg = {
                    'low': p_old['price'], 'high': p_new['price'],
                    'low_time': datetime.fromtimestamp(p_old['time'], tz=timezone.utc),
                    'high_time': datetime.fromtimestamp(p_new['time'], tz=timezone.utc),
                    'fib618': p_new['price'] - rn * 0.618,
                    'fib700': p_new['price'] - rn * 0.700,
                    'fib786': p_new['price'] - rn * 0.786,
                    'pocket_top': p_new['price'] - rn * 0.618,
                    'pocket_bottom': p_new['price'] - rn * 0.786,
                }
                break
            elif bias == "BEARISH" and p_old['is_high'] and not p_new['is_high'] and (p_old['price'] - p_new['price']) >= (2 * atr14):
                rn = p_old['price'] - p_new['price']
                leg = {
                    'low': p_new['price'], 'high': p_old['price'],
                    'high_time': datetime.fromtimestamp(p_old['time'], tz=timezone.utc),
                    'low_time': datetime.fromtimestamp(p_new['time'], tz=timezone.utc),
                    'fib618': p_new['price'] + rn * 0.618,
                    'fib700': p_new['price'] + rn * 0.700,
                    'fib786': p_new['price'] + rn * 0.786,
                    'pocket_bottom': p_new['price'] + rn * 0.618,
                    'pocket_top': p_new['price'] + rn * 0.786,
                }
                break
                
    # 4. Map HTF Zones in Fib pocket
    zones = []
    if leg and asian_high and asian_low and rates_h1 is not None:
        # Detect 1H FVGs
        min_fvg = 0.00030 if "JPY" not in symbol else 0.040
        for i in range(len(rates_h1)-3, 0, -1):
            # Bullish FVG
            if bias == "BULLISH" and rates_h1[i+2]['low'] > rates_h1[i]['high']:
                u = rates_h1[i+2]['low']
                l = rates_h1[i]['high']
                if (u - l) >= min_fvg and u < asian_low and u <= leg['pocket_top'] and l >= leg['pocket_bottom']:
                    zones.append({'type': 'Fair Value Gap (1H)', 'upper': u, 'lower': l,
                                  'time': datetime.fromtimestamp(rates_h1[i+1]['time'], tz=timezone.utc)})
            # Bearish FVG
            if bias == "BEARISH" and rates_h1[i+2]['high'] < rates_h1[i]['low']:
                u = rates_h1[i]['low']
                l = rates_h1[i+2]['high']
                if (u - l) >= min_fvg and l > asian_high and u <= leg['pocket_top'] and l >= leg['pocket_bottom']:
                    zones.append({'type': 'Fair Value Gap (1H)', 'upper': u, 'lower': l,
                                  'time': datetime.fromtimestamp(rates_h1[i+1]['time'], tz=timezone.utc)})
                    
    return {
        'asian_start_ny': asian_start_ny, 'asian_end_ny': asian_end_ny,
        'asian_start_srv': asian_start_srv, 'asian_end_srv': asian_end_srv,
        'asian_high': asian_high, 'asian_low': asian_low,
        'bias': bias, 'bias_reason': bias_reason,
        'leg': leg, 'zones': zones
    }

# 3 Mid-Week Dates (Tue-Thu) in 2026:
# Date 1: Wednesday, 2026.01.14 (Winter)
# Date 2: Wednesday, 2026.03.18 (March DST window)
# Date 3: Thursday,  2026.10.29 (October DST window)

test_dates = [
    ("Date 1: Wednesday, 2026.01.14 (Winter)", datetime(2026, 1, 14, 12, 0, tzinfo=timezone.utc)),
    ("Date 2: Wednesday, 2026.03.18 (March DST Window)", datetime(2026, 3, 18, 12, 0, tzinfo=timezone.utc)),
    ("Date 3: Thursday,  2026.10.29 (October DST Window)", datetime(2026, 10, 29, 12, 0, tzinfo=timezone.utc)),
]

for label, dt in test_dates:
    res = audit_day("EURUSD", dt)
    print("=" * 80)
    print(f"AUDIT FOR EURUSD - {label}")
    print("=" * 80)
    print("1. ASIAN RANGE:")
    print(f"   NY Time     : {res['asian_start_ny'].strftime('%Y.%m.%d %H:%M')} to {res['asian_end_ny'].strftime('%Y.%m.%d %H:%M')}")
    print(f"   Server Time : {res['asian_start_srv'].strftime('%Y.%m.%d %H:%M')} to {res['asian_end_srv'].strftime('%Y.%m.%d %H:%M')}")
    print(f"   Asian High  : {res['asian_high']:.5f}")
    print(f"   Asian Low   : {res['asian_low']:.5f}")
    rng_pts = (res['asian_high'] - res['asian_low']) / 0.00001
    print(f"   Range Size  : {rng_pts:.1f} points ({rng_pts/10:.1f} pips)")
    
    print("\n2. HTF BIAS (2H Chart):")
    print(f"   Direction   : {res['bias']}")
    print(f"   Reasoning   : {res['bias_reason']}")
    
    print("\n3. HTF FIB LEG (1H Major Swings >= 2x ATR14):")
    if res['leg']:
        l = res['leg']
        print(f"   Leg Anchor Low  : {l['low']:.5f} at {l['low_time'].strftime('%Y.%m.%d %H:%M')}")
        print(f"   Leg Anchor High : {l['high']:.5f} at {l['high_time'].strftime('%Y.%m.%d %H:%M')}")
        print(f"   Fib 61.8%       : {l['fib618']:.5f}")
        print(f"   Fib 70.0% (Mid) : {l['fib700']:.5f}")
        print(f"   Fib 78.6%       : {l['fib786']:.5f}")
        print(f"   Pocket Bounds   : {l['pocket_bottom']:.5f} to {l['pocket_top']:.5f}")
    else:
        print("   No valid major 1H swing leg found matching criteria.")
        
    print(f"\n4. MAPPED HTF ZONES IN FIB POCKET: {len(res['zones'])} zones found")
    for i, z in enumerate(res['zones'], 1):
        print(f"   Zone #{i}: [{z['type']}] Upper: {z['upper']:.5f} | Lower: {z['lower']:.5f} | Candle Time: {z['time'].strftime('%Y.%m.%d %H:%M')}")
    print("\n")

mt5.shutdown()
