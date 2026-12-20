"""
Module 3 / Module 4: Higher-Timeframe (HTF) Trend Analyzer - Domain Data Models
================================================================================
Bottleneck (Whipsaw) Detector & Trailing Anchor Protocol Framework:
  - Decouples Macro Trend calculation (macro_swing_length = 8 for 2H (16h lookback), 6 for 1H)
    from Micro Structural Risk calculation (micro_swing_length = 3).
  - Bottleneck Detector: Recognizes liquidity sweeps on both sides (e.g. CHOCH_BEARISH followed immediately by CHOCH_BULLISH)
    and locks protected_high/low to absolute range boundaries, setting bias = BOTTLENECK.
  - Trailing Anchor Protocol: Ratchets Protected Low/High forward on multi-leg BOS without sticking to ancient extremes.
  - Waterfall Execution Pipeline: 2H Primary -> 1H Fallback -> UNCLEAR State.
"""

from dataclasses import dataclass, field
from enum import Enum
from datetime import datetime
from typing import Dict, Optional, Any


class TrendBias(str, Enum):
    """Macro and structural directional trend classification."""
    STRONG_BULLISH = "STRONG_BULLISH"  # Confluent Bullish BOS
    BULLISH = "BULLISH"                # Bullish Structure / BOS
    NEUTRAL = "NEUTRAL"                # Sideways Consolidation
    BEARISH = "BEARISH"                # Bearish Structure / BOS
    STRONG_BEARISH = "STRONG_BEARISH"  # Confluent Bearish BOS
    BOTTLENECK = "BOTTLENECK"          # Liquidity Whipsaw / Dual-side Sweep State
    UNCLEAR = "UNCLEAR"                # Structure is ambiguous / no macro break on 2H or 1H


class StructureType(str, Enum):
    """Smart Money Concepts (SMC) Market Structure Events."""
    BOS_BULLISH = "BOS_BULLISH"      # Bullish Break of Structure (Continuation)
    BOS_BEARISH = "BOS_BEARISH"      # Bearish Break of Structure (Continuation)
    CHOCH_BULLISH = "CHOCH_BULLISH"  # Bullish Change of Character / MSS (Reversal)
    CHOCH_BEARISH = "CHOCH_BEARISH"  # Bearish Change of Character / MSS (Reversal)
    MSS_BULLISH = "MSS_BULLISH"      # Bullish Market Structure Shift (Trigger)
    MSS_BEARISH = "MSS_BEARISH"      # Bearish Market Structure Shift (Trigger)
    SWING_HIGH = "SWING_HIGH"        # Major Swing High Level
    SWING_LOW = "SWING_LOW"          # Major Swing Low Level
    NONE = "NONE"                    # No clear structural break detected


@dataclass
class DailyStructure:
    """
    Separate Daily (1D) Market Structure analysis.
    Stores explicit Daily Swing High, Daily Swing Low, and Daily Trend.
    """
    trend: TrendBias
    daily_high: Optional[float] = None
    daily_low: Optional[float] = None
    latest_structure: StructureType = StructureType.NONE
    last_updated: Optional[datetime] = None

    def to_dict(self) -> Dict[str, Any]:
        """Serialize Daily structure to dictionary."""
        return {
            "trend": self.trend.value if isinstance(self.trend, Enum) else self.trend,
            "daily_high": self.daily_high,
            "daily_low": self.daily_low,
            "latest_structure": self.latest_structure.value if isinstance(self.latest_structure, Enum) else self.latest_structure,
            "last_updated": self.last_updated.isoformat() if self.last_updated else None,
        }


@dataclass
class TimeframeStructure:
    """
    Market structure analysis result for a single higher timeframe (e.g. 2H or 1H).
    Implements Bottleneck (Whipsaw) Detector & Trailing Anchor Protocol.
    """
    timeframe: str                      # "2H" or "1H"
    trend: TrendBias                    # Evaluated macro trend for this TF
    latest_structure: StructureType     # Current macro structural event (BOS/CHOCH/MSS)
    macro_swing_length: int = 8         # 2H Macro lookback (8 bars = 16 hours)
    micro_swing_length: int = 3         # Sensitive lookback for micro anchor risk
    swing_high: Optional[float] = None  # Protected Swing High level
    swing_low: Optional[float] = None   # Protected Swing Low level
    protected_swing_high: Optional[float] = None # Highest high of initiating pullback/rally leg
    protected_swing_low: Optional[float] = None  # Lowest low of initiating pullback/rally leg
    dynamic_unconfirmed_high: Optional[float] = None # Dynamic extreme high during expansion
    dynamic_unconfirmed_low: Optional[float] = None  # Dynamic extreme low during expansion
    expansion_state: str = "EXPANDING"   # "EXPANDING", "MSS_TRIGGERED", "LOCKED_IN", "BOTTLENECK_RANGE"
    broken_level: Optional[float] = None # Price level of current macro BOS/CHOCH break
    broken_index: Optional[int] = None   # Bar index of current break
    
    # Previous Structure & Trailing Anchor Protocol Archive Fields
    prev_structure: StructureType = StructureType.NONE # Previous macro structural event
    prev_broken_level: Optional[float] = None          # Price level of previous break
    prev_broken_index: Optional[int] = None            # Bar index of previous break
    prev_protected_high: Optional[float] = None        # Archived previous Protected High
    prev_protected_low: Optional[float] = None         # Archived previous Protected Low
    prev_broken_high: Optional[float] = None           # Archived freshly broken Swing High
    prev_broken_low: Optional[float] = None            # Archived freshly broken Swing Low

    is_clear: bool = True                # Flag indicating if macro structure exists
    last_updated: Optional[datetime] = None

    def __post_init__(self):
        # Synchronize protected level aliases
        if self.protected_swing_high is None:
            self.protected_swing_high = self.swing_high
        if self.protected_swing_low is None:
            self.protected_swing_low = self.swing_low

    def to_dict(self) -> Dict[str, Any]:
        """Serialize single timeframe structure to dictionary."""
        return {
            "timeframe": self.timeframe,
            "trend": self.trend.value if isinstance(self.trend, Enum) else self.trend,
            "bias": self.trend.value if isinstance(self.trend, Enum) else self.trend,
            "latest_structure": self.latest_structure.value if isinstance(self.latest_structure, Enum) else self.latest_structure,
            "latest_event": self.latest_structure.value if isinstance(self.latest_structure, Enum) else self.latest_structure,
            "macro_swing_length": self.macro_swing_length,
            "micro_swing_length": self.micro_swing_length,
            "swing_high": self.swing_high,
            "swing_low": self.swing_low,
            "protected_swing_high": self.protected_swing_high,
            "protected_swing_low": self.protected_swing_low,
            "protected_high": self.protected_swing_high,
            "protected_low": self.protected_swing_low,
            "dynamic_unconfirmed_high": self.dynamic_unconfirmed_high,
            "dynamic_unconfirmed_low": self.dynamic_unconfirmed_low,
            "dynamic_high": self.dynamic_unconfirmed_high,
            "dynamic_low": self.dynamic_unconfirmed_low,
            "expansion_state": self.expansion_state,
            "broken_level": self.broken_level,
            "broken_index": self.broken_index,
            "prev_structure": self.prev_structure.value if isinstance(self.prev_structure, Enum) else self.prev_structure,
            "prev_broken_level": self.prev_broken_level,
            "prev_broken_index": self.prev_broken_index,
            "prev_protected_high": self.prev_protected_high,
            "prev_protected_low": self.prev_protected_low,
            "prev_broken_high": self.prev_broken_high,
            "prev_broken_low": self.prev_broken_low,
            "is_clear": self.is_clear,
            "last_updated": self.last_updated.isoformat() if self.last_updated else None,
        }


@dataclass
class HTFTrendData:
    """
    Consolidated Higher-Timeframe (HTF) Trend payload.
    Waterfall Pipeline: 2H Primary -> 1H Fallback -> UNCLEAR State.
    """
    symbol: str
    overall_bias: TrendBias
    active_eval_timeframe: str         # "2H", "1H_FALLBACK", or "UNCLEAR"
    h2_structure: TimeframeStructure
    h1_structure: TimeframeStructure
    daily_structure: Optional[DailyStructure] = None
    is_tradeable_long: bool = False
    is_tradeable_short: bool = False
    confidence_score: float = 0.0      # Scale 0.0 - 100.0%
    last_updated_utc: Optional[datetime] = None
    notes: str = ""

    def to_dict(self) -> Dict[str, Any]:
        """Serialize consolidated trend payload for inter-module JSON data pipelines."""
        return {
            "symbol": self.symbol,
            "overall_bias": self.overall_bias.value if isinstance(self.overall_bias, Enum) else self.overall_bias,
            "active_eval_timeframe": self.active_eval_timeframe,
            "h2_structure": self.h2_structure.to_dict(),
            "h1_structure": self.h1_structure.to_dict(),
            "daily_structure": self.daily_structure.to_dict() if self.daily_structure else None,
            "is_tradeable_long": self.is_tradeable_long,
            "is_tradeable_short": self.is_tradeable_short,
            "confidence_score": round(self.confidence_score, 2),
            "last_updated_utc": self.last_updated_utc.isoformat() if self.last_updated_utc else None,
            "notes": self.notes
        }
