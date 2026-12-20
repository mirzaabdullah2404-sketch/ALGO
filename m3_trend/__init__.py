"""
========================================================================================
                      M3_TREND PACKAGE (MODULE 3: 2H HTF TREND)
========================================================================================
Package Name: m3_trend (M3_TREND)
Description: 2-Hour Higher Timeframe Macro Market Structure & Directional Bias Engine.
Architecture: Two-Phase Swing State Engine (Zig-Zag Architecture) with Leg Maturity Filter.

Exports:
  - SMCEngine: Core market structure evaluation class
  - evaluate_single_timeframe: Bar-by-bar finite state machine function
  - DirectionalBiasFilter: 2H Macro waterfall bias evaluator
  - TrendBias, StructureType, TimeframeStructure: Data domain models
========================================================================================
"""

from .domain import TrendBias, StructureType, TimeframeStructure, DailyStructure, HTFTrendData
from .smc_engine import SMCEngine, evaluate_single_timeframe, evaluate_2h_macro_structure
from .trend_analyzer import DirectionalBiasFilter, HTFTrendAnalyzer
from .interfaces import IHTFTrendAnalyzer

__all__ = [
    "SMCEngine",
    "evaluate_single_timeframe",
    "evaluate_2h_macro_structure",
    "DirectionalBiasFilter",
    "HTFTrendAnalyzer",
    "IHTFTrendAnalyzer",
    "TrendBias",
    "StructureType",
    "TimeframeStructure",
    "DailyStructure",
    "HTFTrendData"
]
