"""
========================================================================================
     M3_TREND PACKAGE — TRADINGVIEW STYLE PLOTLY MODULE (m3_trend.plotter)
========================================================================================
Renders exact TradingView-style market structure annotations:
  • TradingView Dark Theme (#131722 background)
  • Blue (#2962FF) Bullish candles & Red (#EF5350) Bearish candles
  • Broken Swing Level Horizontal Segment spanning from Peak Time to Breakout Time
  • Centered 'BOS' or 'MSS' text label right on top of the broken line segment
  • White Zig-Zag Impulse/Retracement Ray connecting Origin -> Peak -> Pullback -> Expansion
  • High & Low Price Badges on the right price scale
"""

import sys
import os
import webbrowser
from typing import Tuple, List, Dict, Any, Optional
import pandas as pd
import numpy as np
import MetaTrader5 as mt5
import plotly.graph_objects as go

from .smc_engine import evaluate_single_timeframe


def generate_synthetic_candles(symbol: str = "BTCUSD", num_bars: int = 100) -> pd.DataFrame:
    times = pd.date_range(start="2026-09-01", periods=num_bars, freq="4h")
    np.random.seed(42)
    closes = np.zeros(num_bars)
    closes[0:30] = np.linspace(75000, 81000, 30)
    closes[30:50] = np.linspace(81000, 80200, 20)
    closes[50:80] = np.linspace(80200, 87400, 30)
    closes[80:100] = np.linspace(87400, 83800, 20)

    noise = np.random.randn(num_bars) * 200
    closes = closes + noise
    highs = closes + np.abs(np.random.randn(num_bars) * 300) + 150
    lows = closes - np.abs(np.random.randn(num_bars) * 300) - 150
    opens = (closes + lows) / 2.0

    return pd.DataFrame({
        'time': times,
        'open': opens,
        'high': highs,
        'low': lows,
        'close': closes
    })


def trace_tradingview_structure(df: pd.DataFrame) -> dict:
    df_clean = df.copy()
    df_clean.columns = [str(c).strip().lower().replace('<', '').replace('>', '') for c in df_clean.columns]
    
    n = len(df_clean)
    closes = df_clean['close'].values
    highs = df_clean['high'].values
    lows = df_clean['low'].values
    times = df_clean['time'].values
    opens = df_clean['open'].values

    res = evaluate_single_timeframe(df, "2H")
    bias = res['bias']
    latest_evt = res['latest_event']

    pivots = {
        'bias': bias,
        'latest_event': latest_evt,
        'protected_low': res['protected_low'],
        'protected_high': res['protected_high'],
        'dynamic_high': res['dynamic_high'],
        'dynamic_low': res['dynamic_low'],
        'peak_time': None,
        'peak_price': None,
        'breakout_time': None,
        'breakout_price': None,
        'pullback_time': None,
        'pullback_price': None,
        'origin_time': None,
        'origin_price': None,
        'expansion_time': times[-1],
        'expansion_price': highs[-1] if bias == "BULLISH" else lows[-1]
    }

    breakout_idx = None
    for k in range(n, int(n * 0.30), -1):
        sub_res = evaluate_single_timeframe(df.iloc[:k], "2H")
        if sub_res.get("latest_event") == latest_evt and latest_evt != "NONE":
            breakout_idx = k - 1
            break

    if breakout_idx is not None and breakout_idx >= 5:
        pivots['breakout_time'] = times[breakout_idx]
        pivots['breakout_price'] = closes[breakout_idx]

        if "BULLISH" in latest_evt:
            peak_search_start = max(0, breakout_idx - 25)
            peak_sub_highs = highs[peak_search_start:breakout_idx]
            if len(peak_sub_highs) > 0:
                rel_peak_idx = np.argmax(peak_sub_highs)
                peak_idx = peak_search_start + rel_peak_idx
                pivots['peak_time'] = times[peak_idx]
                pivots['peak_price'] = float(highs[peak_idx])

                if peak_idx < breakout_idx:
                    pb_sub_lows = lows[peak_idx:breakout_idx]
                    if len(pb_sub_lows) > 0:
                        rel_pb_idx = np.argmin(pb_sub_lows)
                        pb_idx = peak_idx + rel_pb_idx
                        pivots['pullback_time'] = times[pb_idx]
                        pivots['pullback_price'] = float(lows[pb_idx])

                orig_search_start = max(0, peak_idx - 25)
                orig_sub_lows = lows[orig_search_start:peak_idx]
                if len(orig_sub_lows) > 0:
                    rel_orig_idx = np.argmin(orig_sub_lows)
                    orig_idx = orig_search_start + rel_orig_idx
                    pivots['origin_time'] = times[orig_idx]
                    pivots['origin_price'] = float(lows[orig_idx])

        elif "BEARISH" in latest_evt:
            trough_search_start = max(0, breakout_idx - 25)
            trough_sub_lows = lows[trough_search_start:breakout_idx]
            if len(trough_sub_lows) > 0:
                rel_trough_idx = np.argmin(trough_sub_lows)
                trough_idx = trough_search_start + rel_trough_idx
                pivots['peak_time'] = times[trough_idx]
                pivots['peak_price'] = float(lows[trough_idx])

                if trough_idx < breakout_idx:
                    pb_sub_highs = highs[trough_idx:breakout_idx]
                    if len(pb_sub_highs) > 0:
                        rel_pb_idx = np.argmax(pb_sub_highs)
                        pb_idx = trough_idx + rel_pb_idx
                        pivots['pullback_time'] = times[pb_idx]
                        pivots['pullback_price'] = float(highs[pb_idx])

                orig_search_start = max(0, trough_idx - 25)
                orig_sub_highs = highs[orig_search_start:trough_idx]
                if len(orig_sub_highs) > 0:
                    rel_orig_idx = np.argmax(orig_sub_highs)
                    orig_idx = orig_search_start + rel_orig_idx
                    pivots['origin_time'] = times[orig_idx]
                    pivots['origin_price'] = float(highs[orig_idx])

    return pivots


def plot_market_structure(symbol: str, timeframe_label: str = "2H", auto_open: bool = True):
    symbol = symbol.strip().upper()
    print("=" * 80)
    print(f"       [TRADINGVIEW STYLE PLOTTER] GENERATING CHART FOR '{symbol}'")
    print("=" * 80)

    df = None
    if mt5.initialize():
        tf_map = {"1H": mt5.TIMEFRAME_H1, "2H": mt5.TIMEFRAME_H2, "4H": mt5.TIMEFRAME_H4, "1D": mt5.TIMEFRAME_D1}
        mt5_tf = tf_map.get(timeframe_label, mt5.TIMEFRAME_H2)
        rates = mt5.copy_rates_from_pos(symbol, mt5_tf, 0, 100)
        
        if rates is None or len(rates) == 0:
            all_symbols = [s.name for s in mt5.symbols_get()] if mt5.symbols_get() else []
            matches = [s for s in all_symbols if symbol in s.upper()]
            if matches:
                symbol = matches[0]
                rates = mt5.copy_rates_from_pos(symbol, mt5_tf, 0, 100)

        if rates is not None and len(rates) > 0:
            df = pd.DataFrame(rates)
            df['time'] = pd.to_datetime(df['time'], unit='s', utc=True)
        mt5.shutdown()

    if df is None or df.empty:
        df = generate_synthetic_candles(symbol, 100)

    df.columns = [str(c).strip().lower().replace('<', '').replace('>', '') for c in df.columns]

    pivots = trace_tradingview_structure(df)
    bias = pivots['bias']
    latest_evt = pivots['latest_event']
    
    max_high = float(df['high'].max())
    min_low = float(df['low'].min())

    fig = go.Figure()

    fig.add_trace(go.Candlestick(
        x=df['time'],
        open=df['open'],
        high=df['high'],
        low=df['low'],
        close=df['close'],
        name=f"{symbol} {timeframe_label}",
        increasing_line_color='#2962FF',
        increasing_fillcolor='#2962FF',
        decreasing_line_color='#EF5350',
        decreasing_fillcolor='#EF5350'
    ))

    # 4. DRAW TRADINGVIEW EXACT BOS / MSS BROKEN SWING HORIZONTAL LINE SEGMENT & CENTERED LABEL
    if pivots['peak_time'] is not None and pivots['breakout_time'] is not None:
        p_time = pd.to_datetime(pivots['peak_time'], utc=True)
        b_time = pd.to_datetime(pivots['breakout_time'], utc=True)
        p_price = pivots['peak_price']

        label_title = "MSS" if "CHOCH" in latest_evt else "BOS"

        # Horizontal line segment from Peak Time over to Breakout Time
        fig.add_trace(go.Scatter(
            x=[p_time, b_time],
            y=[p_price, p_price],
            mode='lines',
            name=f"{label_title} Level ({p_price:.2f})",
            line=dict(color='#FFFFFF', width=1.8, dash='solid'),
            showlegend=False
        ))

        # Centered 'BOS' or 'MSS' Label Box directly on top of the broken line segment
        sub_df = df[(df['time'] >= p_time) & (df['time'] <= b_time)]
        mid_idx = len(sub_df) // 2
        mid_time = sub_df['time'].iloc[mid_idx] if not sub_df.empty else b_time

        fig.add_annotation(
            x=mid_time,
            y=p_price,
            text=f"<b>{label_title}</b>",
            showarrow=False,
            font=dict(color='#FFFFFF', size=11, family="Arial"),
            bgcolor="rgba(19, 23, 34, 0.95)",
            bordercolor="#FFFFFF",
            borderwidth=1,
            borderpad=3,
            yshift=12 if "BULLISH" in latest_evt else -12
        )

    # 5. DRAW WHITE ZIG-ZAG IMPULSE & RETRACEMENT RAYS (TradingView Style)
    if pivots['origin_time'] is not None and pivots['peak_time'] is not None and pivots['pullback_time'] is not None:
        zz_x = [
            pd.to_datetime(pivots['origin_time'], utc=True),
            pd.to_datetime(pivots['peak_time'], utc=True),
            pd.to_datetime(pivots['pullback_time'], utc=True),
            pd.to_datetime(pivots['expansion_time'], utc=True)
        ]
        zz_y = [pivots['origin_price'], pivots['peak_price'], pivots['pullback_price'], pivots['expansion_price']]

        fig.add_trace(go.Scatter(
            x=zz_x,
            y=zz_y,
            mode='lines+markers',
            name="Structural Swing Leg",
            line=dict(color='#FFFFFF', width=1.5, dash='solid'),
            marker=dict(size=4, color='#FFFFFF'),
            showlegend=False
        ))

    # 6. RIGHT PRICE AXIS HIGH & LOW BADGES (TradingView Style)
    fig.add_annotation(
        x=df['time'].iloc[-1],
        y=max_high,
        text=f"<b>High  {max_high:,.2f}</b>",
        showarrow=False,
        font=dict(color='#FFFFFF', size=11),
        bgcolor="#1E222D",
        bordercolor="#2962FF",
        borderwidth=1,
        borderpad=4,
        xanchor="left",
        xshift=10
    )

    fig.add_annotation(
        x=df['time'].iloc[-1],
        y=min_low,
        text=f"<b>Low   {min_low:,.2f}</b>",
        showarrow=False,
        font=dict(color='#FFFFFF', size=11),
        bgcolor="#1E222D",
        bordercolor="#2962FF",
        borderwidth=1,
        borderpad=4,
        xanchor="left",
        xshift=10
    )

    # 7. TRADINGVIEW WATERMARK BACKGROUND TEXT
    fig.add_annotation(
        x=df['time'].iloc[len(df)//2],
        y=(max_high + min_low) / 2.0,
        text=f"<b>{symbol} {timeframe_label}</b>",
        showarrow=False,
        font=dict(color="rgba(255, 255, 255, 0.07)", size=64, family="Arial Black"),
        xref="x", yref="y"
    )

    # 8. TRADINGVIEW DARK THEME FORMATTING (#131722 Background)
    fig.update_layout(
        title=dict(
            text=f"<b>{symbol} / U.S. Dollar · {timeframe_label} · INDEX</b> &nbsp; "
                 f"<span style='font-size:12px; color:#848E9C;'>Trend: <b>{bias}</b> | Event: <b>{latest_evt}</b></span>",
            x=0.01, y=0.98,
            font=dict(color="#D1D4DC", size=14, family="Arial")
        ),
        template="plotly_dark",
        paper_bgcolor="#131722",
        plot_bgcolor="#131722",
        xaxis=dict(
            gridcolor="rgba(42, 46, 57, 0.5)",
            showgrid=True,
            zeroline=False,
            rangeslider=dict(visible=False),
            tickfont=dict(color="#848E9C", size=11)
        ),
        yaxis=dict(
            gridcolor="rgba(42, 46, 57, 0.5)",
            showgrid=True,
            zeroline=False,
            side="right",
            tickfont=dict(color="#848E9C", size=11)
        ),
        height=750,
        margin=dict(l=20, r=80, t=60, b=30)
    )

    output_dir = os.path.join(os.getcwd(), "output")
    os.makedirs(output_dir, exist_ok=True)
    out_file = os.path.join(output_dir, f"tradingview_m3_{symbol.lower()}.html")
    fig.write_html(out_file)

    print(f"  • TREND BIAS            : {bias}")
    print(f"  • LATEST EVENT          : {latest_evt}")
    print(f"  • BROKEN PEAK/TROUGH    : {pivots['peak_price']}")
    print(f"  • TradingView HTML Chart: {out_file}")
    print("=" * 80 + "\n")

    if auto_open:
        webbrowser.open(os.path.abspath(out_file))

    return out_file


def main():
    target_symbol = sys.argv[1] if len(sys.argv) > 1 else "BTCUSD"
    plot_market_structure(target_symbol, "2H", auto_open=True)


if __name__ == "__main__":
    main()
