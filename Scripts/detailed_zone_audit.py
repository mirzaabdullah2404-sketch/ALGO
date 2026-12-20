import MetaTrader5 as mt5
from datetime import datetime, timezone, timedelta

mt5.initialize(path=r"C:\Program Files\MetaTrader 5\terminal64.exe")

def audit_zones_full(symbol, eval_dt_server, target_bias, pocket_bottom, pocket_top):
    # Asian range: 03:00 to 07:00 Server
    ar_start = eval_dt_server - timedelta(hours=4)
    ar_end = eval_dt_server
    
    rates_m15_ar = mt5.copy_rates_range(symbol, mt5.TIMEFRAME_M15, ar_start, ar_end)
    asian_high = max(r['high'] for r in rates_m15_ar)
    asian_low = min(r['low'] for r in rates_m15_ar)
    
    print(f"Asian High: {asian_high:.5f} | Asian Low: {asian_low:.5f}")
    if pocket_bottom is not None and pocket_top is not None:
        print(f"Fib Pocket: {pocket_bottom:.5f} to {pocket_top:.5f}")
    else:
        print("Fib Pocket: None (No qualifying leg)")
    print("-" * 110)
    
    # Analyze 1H and 15M timeframes
    timeframes = [("1H", mt5.TIMEFRAME_H1, 72), ("15M", mt5.TIMEFRAME_M15, 120)]
    
    all_raw_zones = []
    
    for tf_name, tf, num_bars in timeframes:
        rates = mt5.copy_rates_from(symbol, tf, eval_dt_server, num_bars)
        if rates is None or len(rates) < 15:
            continue
            
        n = len(rates)
        min_fvg_size = 0.00030 # 3 pips
        
        # 1. FVGs
        for i in range(n - 3, 0, -1):
            # Bullish FVG
            if rates[i+2]['low'] > rates[i]['high']:
                u = rates[i+2]['low']
                l = rates[i]['high']
                b_time = datetime.fromtimestamp(rates[i+1]['time'], tz=timezone.utc)
                # check mitigation
                mitigated = any(rates[k]['low'] <= u for k in range(i, n))
                all_raw_zones.append({
                    'type': 'Bullish FVG', 'tf': tf_name, 'upper': u, 'lower': l,
                    'time': b_time, 'is_bullish': True, 'mitigated': mitigated,
                    'size_pips': (u - l) / 0.00010
                })
            # Bearish FVG
            if rates[i+2]['high'] < rates[i]['low']:
                u = rates[i]['low']
                l = rates[i+2]['high']
                b_time = datetime.fromtimestamp(rates[i+1]['time'], tz=timezone.utc)
                mitigated = any(rates[k]['high'] >= l for k in range(i, n))
                all_raw_zones.append({
                    'type': 'Bearish FVG', 'tf': tf_name, 'upper': u, 'lower': l,
                    'time': b_time, 'is_bullish': False, 'mitigated': mitigated,
                    'size_pips': (u - l) / 0.00010
                })
                
        # 2. Order Blocks
        # Avg body of last 14 candles
        avg_body = sum(abs(rates[k]['close'] - rates[k]['open']) for k in range(n-14, n)) / 14.0
        for i in range(n - 4, 1, -1):
            body = abs(rates[i]['close'] - rates[i]['open'])
            rng = rates[i]['high'] - rates[i]['low']
            if rng > 0 and body >= (1.5 * avg_body) and (body / rng) >= 0.60:
                # Bullish OB (down candle before up displacement)
                if rates[i]['close'] > rates[i]['open'] and rates[i-1]['close'] < rates[i-1]['open']:
                    ob_u = rates[i-1]['high']
                    ob_l = rates[i-1]['low']
                    b_time = datetime.fromtimestamp(rates[i-1]['time'], tz=timezone.utc)
                    mitigated = any(rates[k]['low'] <= ob_u for k in range(i+1, n))
                    all_raw_zones.append({
                        'type': 'Bullish Order Block', 'tf': tf_name, 'upper': ob_u, 'lower': ob_l,
                        'time': b_time, 'is_bullish': True, 'mitigated': mitigated,
                        'size_pips': (ob_u - ob_l) / 0.00010
                    })
                # Bearish OB (up candle before down displacement)
                if rates[i]['close'] < rates[i]['open'] and rates[i-1]['close'] > rates[i-1]['open']:
                    ob_u = rates[i-1]['high']
                    ob_l = rates[i-1]['low']
                    b_time = datetime.fromtimestamp(rates[i-1]['time'], tz=timezone.utc)
                    mitigated = any(rates[k]['high'] >= ob_l for k in range(i+1, n))
                    all_raw_zones.append({
                        'type': 'Bearish Order Block', 'tf': tf_name, 'upper': ob_u, 'lower': ob_l,
                        'time': b_time, 'is_bullish': False, 'mitigated': mitigated,
                        'size_pips': (ob_u - ob_l) / 0.00010
                    })
                    
    print(f"Total raw zones detected across 1H and 15M before any filters: {len(all_raw_zones)}")
    print(f"{'#':<3} | {'Type':<20} | {'TF':<3} | {'Time':<16} | {'Price Range':<21} | {'Pips':<5} | {'Fresh?':<6} | Rejection Reason")
    print("-" * 110)
    
    for idx, z in enumerate(all_raw_zones, 1):
        reasons = []
        
        # 1. Bias alignment
        if target_bias == "BULLISH" and not z['is_bullish']:
            reasons.append("Bias mismatch (Bearish zone in Bullish bias)")
        elif target_bias == "BEARISH" and z['is_bullish']:
            reasons.append("Bias mismatch (Bullish zone in Bearish bias)")
        elif target_bias == "NONE":
            reasons.append("No trade (HTF Bias is Unclear)")
            
        # 2. Asian boundary rule
        if z['is_bullish'] and z['upper'] >= asian_low:
            reasons.append(f"Not below Asian Low (Upper {z['upper']:.5f} >= AsianLow {asian_low:.5f})")
        if not z['is_bullish'] and z['lower'] <= asian_high:
            reasons.append(f"Not above Asian High (Lower {z['lower']:.5f} <= AsianHigh {asian_high:.5f})")
            
        # 3. Pocket rule
        if pocket_bottom is not None and pocket_top is not None:
            in_pocket = (z['upper'] <= pocket_top and z['lower'] >= pocket_bottom)
            overlaps_pocket = not (z['upper'] < pocket_bottom or z['lower'] > pocket_top)
            entry_in_pocket = (pocket_bottom <= (z['upper'] if z['is_bullish'] else z['lower']) <= pocket_top)
            
            if not in_pocket:
                if overlaps_pocket:
                    reasons.append(f"Overlaps pocket but exceeds edges [Pkt: {pocket_bottom:.5f}-{pocket_top:.5f}]")
                elif entry_in_pocket:
                    reasons.append(f"Entry edge in pocket but zone extends outside")
                else:
                    reasons.append(f"Completely outside pocket [Pkt: {pocket_bottom:.5f}-{pocket_top:.5f}]")
        else:
            reasons.append("No Fib pocket exists on this day")
            
        # 4. Size check for FVGs
        if "FVG" in z['type'] and z['size_pips'] < 3.0:
            reasons.append(f"Size too small ({z['size_pips']:.1f} pips < 3.0 pips)")
            
        # 5. Freshness
        if z['mitigated']:
            reasons.append("Already mitigated (retested)")
            
        time_str = z['time'].strftime('%m.%d %H:%M')
        price_str = f"{z['lower']:.5f} - {z['upper']:.5f}"
        fresh_str = "No" if z['mitigated'] else "Yes"
        reason_str = "; ".join(reasons) if reasons else "QUALIFIES (PASSED ALL FILTERS)"
        
        print(f"{idx:<3} | {z['type']:<20} | {z['tf']:<3} | {time_str:<16} | {price_str:<21} | {z['size_pips']:<5.1f} | {fresh_str:<6} | {reason_str}")
        
    print("=" * 110)

print("\n========================= AUDIT DATE 1: 2026.01.14 07:00 SERVER (EURUSD) =========================")
audit_zones_full("EURUSD", datetime(2026, 1, 14, 7, 0, tzinfo=timezone.utc), "NONE", None, None)

print("\n========================= AUDIT DATE 2: 2026.03.18 07:00 SERVER (EURUSD) =========================")
audit_zones_full("EURUSD", datetime(2026, 3, 18, 7, 0, tzinfo=timezone.utc), "BULLISH", 1.14832, 1.14969)

print("\n========================= AUDIT DATE 3: 2026.10.29 07:00 SERVER (EURUSD) =========================")
audit_zones_full("EURUSD", datetime(2026, 10, 29, 7, 0, tzinfo=timezone.utc), "BEARISH", 1.11552, 1.11611)

mt5.shutdown()
