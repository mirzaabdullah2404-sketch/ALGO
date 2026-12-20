"""
Module 3 / Module 4: Two-Phase Swing State Engine with Leg Maturity Filter
==========================================================================
Redesigned Market Structure Engine operating on a strict Two-Phase State Machine:
  1. Two-Phase State Machine: Operates in two repeating macro phases per trend: 
     'EXTENDING' (impulse phase making new extremes) and 'PULLBACK' (retracement phase seeking swing anchor).
  2. Leg Maturity Counter (candles_in_leg):
     - Tracks duration in EXTENDING phase. Resets candles_in_leg = 0 upon Warmup, BOS, or CHOCH.
     - Leg Maturity & Meaningful Retracement Filter:
       * BULLISH: Transition to PULLBACK occurs ONLY IF candles_in_leg >= 5 AND c_low < lows[i-1] AND c_close < c_open.
       * BEARISH: Transition to PULLBACK occurs ONLY IF candles_in_leg >= 5 AND c_high > highs[i-1] AND c_close > c_open.
  3. Objective BOS & CHOCH Ratcheting:
     - Bullish BOS: On close[i] > target_high, locks protected_low = swing_anchor. Resets phase = 'EXTENDING', candles_in_leg = 0.
     - Bearish BOS: On close[i] < target_low, locks protected_high = swing_anchor. Resets phase = 'EXTENDING', candles_in_leg = 0.
     - CHOCH Reversal: Flips bias, locks opposite extreme as protected level, resets trackers and candles_in_leg = 0.

Core Stack: Python 3.10+, pandas, aiomql, MetaTrader5.
"""

from datetime import datetime, timezone
import logging
from typing import Optional, Tuple, List, Dict, Any
import pandas as pd
import numpy as np

from .domain import TrendBias, StructureType, TimeframeStructure, DailyStructure

logger = logging.getLogger("quant_trading_system.module_3.smc_engine")


def evaluate_single_timeframe(df: pd.DataFrame, timeframe_label: str = "2H") -> dict:
    """
    Evaluates market structure using a Two-Phase Swing State Engine with Leg Maturity Filter.
    Operates in 'EXTENDING' and 'PULLBACK' phases. Transition to PULLBACK requires
    candles_in_leg >= 5 and strict retracement confirmation (low < prev_low AND close < open).
    """
    if df is None or df.empty:
        return {
            "timeframe": timeframe_label,
            "bias": "UNCLEAR",
            "protected_high": None,
            "protected_low": None,
            "dynamic_high": None,
            "dynamic_low": None,
            "latest_event": "NONE"
        }

    df_clean = df.copy()
    df_clean.columns = [str(c).strip().lower().replace('<', '').replace('>', '') for c in df_clean.columns]

    n = len(df_clean)
    closes = df_clean['close'].values
    highs = df_clean['high'].values
    lows = df_clean['low'].values
    opens = df_clean['open'].values

    # Core State Variables
    bias = "UNCLEAR"
    phase = "EXTENDING"  # "EXTENDING" (impulse phase) or "PULLBACK" (retracement phase)
    
    protected_high: Optional[float] = None
    protected_low: Optional[float] = None
    
    target_high = float(highs[0])
    target_low = float(lows[0])
    
    # Zig-Zag State Variables & Leg Maturity Counter
    extreme_price = float(highs[0])  # Tracks peak in Bullish / trough in Bearish during EXTENDING
    swing_anchor: Optional[float] = None  # Freezes absolute extreme of pullback leg during PULLBACK
    candles_in_leg = 0  # Leg maturity counter
    
    latest_event = "NONE"
    warmup_period = int(n * 0.30)
    MIN_LEG_DISTANCE = 3
    last_break_idx = 0

    for i in range(n):
        c_high = float(highs[i])
        c_low = float(lows[i])
        c_close = float(closes[i])
        c_open = float(opens[i])

        # 1. Warmup Phase (Initial Alignment)
        if bias == "UNCLEAR":
            if c_high > target_high:
                target_high = c_high
            if c_low < target_low:
                target_low = c_low

            if i >= warmup_period:
                warm_start = float(closes[0])
                warm_end = c_close
                bias = "BULLISH" if warm_end >= warm_start else "BEARISH"
                phase = "EXTENDING"
                candles_in_leg = 0  # Initialize leg counter
                last_break_idx = i

                if bias == "BULLISH":
                    target_high = float(highs[max(0, i - 15):i+1].max())
                    extreme_price = target_high
                    protected_low = float(lows[max(0, i - 15):i+1].min())
                else:
                    target_low = float(lows[max(0, i - 15):i+1].min())
                    extreme_price = target_low
                    protected_high = float(highs[max(0, i - 15):i+1].max())
            continue

        # 2. BULLISH BIAS STATE MACHINE (EXTENDING vs PULLBACK)
        if bias == "BULLISH":
            if phase == "EXTENDING":
                candles_in_leg += 1
                extreme_price = max(extreme_price, c_high)

                # Leg Maturity & Meaningful Retracement Filter:
                # Requires at least 5 candles in leg AND (c_low < lows[i-1] AND c_close < c_open)
                if candles_in_leg >= 5 and i >= 1 and (c_low < lows[i-1] and c_close < c_open):
                    phase = "PULLBACK"
                    swing_anchor = c_low
                elif c_high > target_high:
                    target_high = c_high

            elif phase == "PULLBACK":
                # Continuously update deepest trough of this pullback leg
                if swing_anchor is None:
                    swing_anchor = c_low
                else:
                    swing_anchor = min(swing_anchor, c_low)

                # Objective Bullish BOS: Body close breaks target_high
                if c_close > target_high:
                    if (i - last_break_idx) >= MIN_LEG_DISTANCE:
                        # Lock protected_low to the frozen swing_anchor formed during pullback
                        protected_low = swing_anchor
                        latest_event = "BOS_BULLISH"
                        target_high = c_high
                        extreme_price = c_high
                        phase = "EXTENDING"
                        swing_anchor = None
                        candles_in_leg = 0  # Reset leg maturity counter
                        last_break_idx = i
                    else:
                        target_high = max(target_high, c_high)

            # CHOCH BEARISH Reversal: Close falls below protected_low
            if protected_low is not None and c_close < protected_low:
                bias = "BEARISH"
                latest_event = "CHOCH_BEARISH"
                protected_high = target_high  # Highest peak of preceding bullish cycle
                target_low = c_low
                extreme_price = c_low
                protected_low = None
                phase = "EXTENDING"
                swing_anchor = None
                candles_in_leg = 0  # Reset leg maturity counter
                last_break_idx = i

            elif phase == "EXTENDING" and c_close > target_high:
                if (i - last_break_idx) >= MIN_LEG_DISTANCE:
                    latest_event = "BOS_BULLISH"
                    target_high = c_high
                    extreme_price = c_high
                    candles_in_leg = 0  # Reset leg maturity counter
                    last_break_idx = i

        # 3. BEARISH BIAS STATE MACHINE (EXTENDING vs PULLBACK)
        elif bias == "BEARISH":
            if phase == "EXTENDING":
                candles_in_leg += 1
                extreme_price = min(extreme_price, c_low)

                # Leg Maturity & Meaningful Retracement Filter:
                # Requires at least 5 candles in leg AND (c_high > highs[i-1] AND c_close > c_open)
                if candles_in_leg >= 5 and i >= 1 and (c_high > highs[i-1] and c_close > c_open):
                    phase = "PULLBACK"
                    swing_anchor = c_high
                elif c_low < target_low:
                    target_low = c_low

            elif phase == "PULLBACK":
                # Continuously update highest peak of this rally leg
                if swing_anchor is None:
                    swing_anchor = c_high
                else:
                    swing_anchor = max(swing_anchor, c_high)

                # Objective Bearish BOS: Body close breaks target_low
                if c_close < target_low:
                    if (i - last_break_idx) >= MIN_LEG_DISTANCE:
                        # Lock protected_high to the frozen swing_anchor formed during rally
                        protected_high = swing_anchor
                        latest_event = "BOS_BEARISH"
                        target_low = c_low
                        extreme_price = c_low
                        phase = "EXTENDING"
                        swing_anchor = None
                        candles_in_leg = 0  # Reset leg maturity counter
                        last_break_idx = i
                    else:
                        target_low = min(target_low, c_low)

            # CHOCH BULLISH Reversal: Close rises above protected_high
            if protected_high is not None and c_close > protected_high:
                bias = "BULLISH"
                latest_event = "CHOCH_BULLISH"
                protected_low = target_low  # Lowest trough of preceding bearish cycle
                target_high = c_high
                extreme_price = c_high
                protected_high = None
                phase = "EXTENDING"
                swing_anchor = None
                candles_in_leg = 0  # Reset leg maturity counter
                last_break_idx = i

            elif phase == "EXTENDING" and c_close < target_low:
                if (i - last_break_idx) >= MIN_LEG_DISTANCE:
                    latest_event = "BOS_BEARISH"
                    target_low = c_low
                    extreme_price = c_low
                    candles_in_leg = 0  # Reset leg maturity counter
                    last_break_idx = i

    dynamic_high = target_high if bias == "BULLISH" else None
    dynamic_low = target_low if bias == "BEARISH" else None

    return {
        "timeframe": timeframe_label,
        "bias": bias,
        "protected_high": protected_high if bias in ("BEARISH", "BOTTLENECK") else None,
        "protected_low": protected_low if bias in ("BULLISH", "BOTTLENECK") else None,
        "dynamic_high": dynamic_high,
        "dynamic_low": dynamic_low,
        "latest_event": latest_event
    }


def evaluate_2h_macro_structure(df: pd.DataFrame, timeframe_label: str = "2H") -> dict:
    """Wrapper delegating to evaluate_single_timeframe for consistency."""
    return evaluate_single_timeframe(df, timeframe_label=timeframe_label)


def evaluate_single_timeframe_fractal(df: pd.DataFrame, timeframe_label: str = "2H") -> dict:
    """Wrapper delegating to evaluate_single_timeframe for backwards compatibility."""
    return evaluate_single_timeframe(df, timeframe_label=timeframe_label)


class SMCEngine:
    """
    Core technical engine using Two-Phase Swing State Engine with Leg Maturity Filter.
    """

    def __init__(self, swing_length: int = 5, major_swing_min_dist: int = 3):
        self.swing_length = swing_length
        self.major_swing_min_dist = major_swing_min_dist

    def evaluate_single_timeframe(
        self,
        df: pd.DataFrame,
        timeframe_label: str = "2H",
        macro_swing_length: int = 8,
        micro_swing_length: int = 3
    ) -> TimeframeStructure:
        """
        Evaluates market structure for 2H primary timeframe.
        Returns standard TimeframeStructure object.
        """
        return self.analyze_dataframe_dual_sensitivity(
            df,
            timeframe_label=timeframe_label,
            macro_swing_length=macro_swing_length,
            micro_swing_length=micro_swing_length
        )

    def analyze_dataframe_dual_sensitivity(
        self,
        df: pd.DataFrame,
        timeframe_label: str = "2H",
        macro_swing_length: int = 8,
        micro_swing_length: int = 3
    ) -> TimeframeStructure:
        """
        Analyze 2H candlestick DataFrame using Two-Phase Swing State Engine with Leg Maturity Filter.
        """
        res = evaluate_single_timeframe(df, timeframe_label=timeframe_label)

        raw_bias_str = res.get("bias", "UNCLEAR")
        if raw_bias_str == "BULLISH":
            trend_bias = TrendBias.BULLISH
        elif raw_bias_str == "BEARISH":
            trend_bias = TrendBias.BEARISH
        elif raw_bias_str == "BOTTLENECK":
            trend_bias = TrendBias.BOTTLENECK
        else:
            trend_bias = TrendBias.UNCLEAR

        raw_event_str = res.get("latest_event", "NONE")
        if raw_event_str == "BOS_BULLISH":
            latest_struct = StructureType.BOS_BULLISH
        elif raw_event_str == "BOS_BEARISH":
            latest_struct = StructureType.BOS_BEARISH
        elif raw_event_str == "CHOCH_BULLISH":
            latest_struct = StructureType.CHOCH_BULLISH
        elif raw_event_str == "CHOCH_BEARISH":
            latest_struct = StructureType.CHOCH_BEARISH
        else:
            latest_struct = StructureType.NONE

        has_macro_break = (latest_struct != StructureType.NONE)
        is_clear = has_macro_break

        last_updated = datetime.now(timezone.utc)
        if df is not None and not df.empty and 'time' in df.columns:
            last_val = df['time'].iloc[-1]
            if isinstance(last_val, (datetime, pd.Timestamp)):
                last_updated = last_val.to_pydatetime() if isinstance(last_val, pd.Timestamp) else last_val

        return TimeframeStructure(
            timeframe=timeframe_label,
            trend=trend_bias,
            latest_structure=latest_struct,
            macro_swing_length=macro_swing_length,
            micro_swing_length=micro_swing_length,
            swing_high=res.get("protected_high"),
            swing_low=res.get("protected_low"),
            protected_swing_high=res.get("protected_high"),
            protected_swing_low=res.get("protected_low"),
            dynamic_unconfirmed_high=res.get("dynamic_high"),
            dynamic_unconfirmed_low=res.get("dynamic_low"),
            expansion_state="LOCKED_IN",
            broken_level=None,
            broken_index=None,
            prev_structure=StructureType.NONE,
            prev_broken_level=None,
            prev_broken_index=None,
            prev_protected_high=None,
            prev_protected_low=None,
            prev_broken_high=None,
            prev_broken_low=None,
            is_clear=is_clear,
            last_updated=last_updated
        )

    def analyze_dataframe(self, df: pd.DataFrame, timeframe_label: str = "2H") -> TimeframeStructure:
        """Standard wrapper delegating to analyze_dataframe_dual_sensitivity."""
        macro_len = 8 if timeframe_label == "2H" else 6
        return self.analyze_dataframe_dual_sensitivity(df, timeframe_label=timeframe_label, macro_swing_length=macro_len, micro_swing_length=3)

    def analyze_daily_structure(self, df_daily: pd.DataFrame) -> DailyStructure:
        """Separately evaluate Daily (1D) Market Structure."""
        if df_daily is None or df_daily.empty or len(df_daily) < 3:
            return DailyStructure(
                trend=TrendBias.UNCLEAR,
                daily_high=None,
                daily_low=None,
                latest_structure=StructureType.NONE,
                last_updated=datetime.now(timezone.utc)
            )

        tf_struct = self.analyze_dataframe_dual_sensitivity(df_daily, timeframe_label="1D", macro_swing_length=6, micro_swing_length=3)

        return DailyStructure(
            trend=tf_struct.trend,
            daily_high=tf_struct.swing_high or float(df_daily['high'].iloc[-1]),
            daily_low=tf_struct.swing_low or float(df_daily['low'].iloc[-1]),
            latest_structure=tf_struct.latest_structure,
            last_updated=tf_struct.last_updated
        )
