"""
Module 3: 2H Higher-Timeframe (HTF) Trend Analyzer & Universe Bias Filter
==========================================================================
Reconstructed Directional Bias Filter & HTFTrendAnalyzer:
  1. Primary 2H Macro Focus: Evaluates 2H candlestick structure.
  2. Module 1 Pairing: Interoperates directly with Module 1 (IUniverseManager)
     to fetch active universe assets and metadata.
  3. Module 2 Pairing: Interoperates with Module 2 (SessionManager / ESTClock).
  4. Directional Bias Filter: Establishes macro trend alignment to prioritize high-compounding setups.
"""

import asyncio
from datetime import datetime, timezone
import logging
from typing import Dict, List, Optional, Tuple, Any
import pandas as pd

from .domain import TrendBias, StructureType, TimeframeStructure, DailyStructure, HTFTrendData
from .interfaces import IHTFTrendAnalyzer
from .smc_engine import SMCEngine, evaluate_2h_macro_structure

try:
    from quant_trading_system.module_1_universe.interfaces import IUniverseManager, IDataStreamHandler
    HAS_MODULE_1 = True
except ImportError:
    HAS_MODULE_1 = False

logger = logging.getLogger("quant_trading_system.module_3.trend_analyzer")


class DirectionalBiasFilter:
    """
    Directional Bias Filter for 2H Macro Structure:
    Evaluates 2H trend bias and protected anchors to authorize high-compounding trade directions.
    """

    @staticmethod
    def evaluate_waterfall(h2: TimeframeStructure, h1: Optional[TimeframeStructure] = None) -> Tuple[TrendBias, str, bool, bool, float, str]:
        """
        Evaluates 2H Primary Macro Structure Pipeline.

        Returns:
            Tuple of (overall_bias, active_eval_timeframe, is_tradeable_long, is_tradeable_short, confidence_score, notes)
        """
        # Primary 2H Macro Structure Evaluation
        if h2.is_clear and h2.trend not in (TrendBias.UNCLEAR, TrendBias.NEUTRAL) and h2.latest_structure != StructureType.NONE:
            if h2.trend in (TrendBias.STRONG_BULLISH, TrendBias.BULLISH):
                if h1 is not None and h1.trend in (TrendBias.STRONG_BULLISH, TrendBias.BULLISH):
                    return TrendBias.STRONG_BULLISH, "2H", True, False, 90.0, "2H Primary Macro Bullish structure locked with 1H Confluence. Longs Approved."
                elif h1 is not None and h1.latest_structure == StructureType.CHOCH_BEARISH:
                    return TrendBias.NEUTRAL, "2H", False, False, 50.0, "Warning: 1H Bearish CHOCH against 2H Bullish macro break. Trading Paused."
                else:
                    return TrendBias.BULLISH, "2H", True, False, 85.0, "2H Primary Macro Bullish structure locked. Longs Approved."

            elif h2.trend in (TrendBias.STRONG_BEARISH, TrendBias.BEARISH):
                if h1 is not None and h1.trend in (TrendBias.STRONG_BEARISH, TrendBias.BEARISH):
                    return TrendBias.STRONG_BEARISH, "2H", False, True, 90.0, "2H Primary Macro Bearish structure locked with 1H Confluence. Shorts Approved."
                elif h1 is not None and h1.latest_structure == StructureType.CHOCH_BULLISH:
                    return TrendBias.NEUTRAL, "2H", False, False, 50.0, "Warning: 1H Bullish CHOCH against 2H Bearish macro break. Trading Paused."
                else:
                    return TrendBias.BEARISH, "2H", False, True, 85.0, "2H Primary Macro Bearish structure locked. Shorts Approved."

            elif h2.trend == TrendBias.BOTTLENECK:
                return TrendBias.BOTTLENECK, "2H", False, False, 30.0, "2H Liquidity Whipsaw / Bottleneck state detected. Trading Paused."

        # Fallback to 1H if 2H is unclear or missing
        if h1 is not None and h1.is_clear and h1.trend not in (TrendBias.UNCLEAR, TrendBias.NEUTRAL) and h1.latest_structure != StructureType.NONE:
            if h1.trend in (TrendBias.STRONG_BULLISH, TrendBias.BULLISH):
                return TrendBias.BULLISH, "1H_FALLBACK", True, False, 70.0, "2H Unclear -> 1H Fallback Bullish structure locked. Longs authorized."
            elif h1.trend in (TrendBias.STRONG_BEARISH, TrendBias.BEARISH):
                return TrendBias.BEARISH, "1H_FALLBACK", False, True, 70.0, "2H Unclear -> 1H Fallback Bearish structure locked. Shorts authorized."

        return TrendBias.UNCLEAR, "UNCLEAR", False, False, 0.0, "2H Macro structure unclear. Trading Disabled."


class HTFTrendAnalyzer(IHTFTrendAnalyzer):
    """
    Higher-Timeframe Trend Analyzer implementation for Module 3.
    Integrates 2H Macro Engine, Module 1 Universe Pairing, and Directional Bias Filter.
    """

    def __init__(self, universe_manager: Optional[Any] = None, data_stream_handler: Optional[Any] = None, swing_length: int = 5):
        self.universe_manager = universe_manager
        self.data_stream_handler = data_stream_handler
        self.smc_engine = SMCEngine(swing_length=swing_length)
        self.bias_filter = DirectionalBiasFilter()
        self._trend_cache: Dict[str, HTFTrendData] = {}

    def get_trend(self, symbol: str) -> Optional[HTFTrendData]:
        return self._trend_cache.get(symbol)

    def get_all_trends(self) -> Dict[str, HTFTrendData]:
        return self._trend_cache.copy()

    async def analyze_symbol_async(
        self,
        symbol: str,
        h2_df: Optional[pd.DataFrame] = None,
        h1_df: Optional[pd.DataFrame] = None,
        daily_df: Optional[pd.DataFrame] = None
    ) -> HTFTrendData:
        """
        Asynchronously fetch 2H candles, analyze structure using 2H Macro Engine,
        and apply Directional Bias Filter.
        """
        # Fetch candles via data_stream_handler if missing
        if h2_df is None or h2_df.empty:
            if self.data_stream_handler is not None:
                try:
                    h2_df = await self.data_stream_handler.get_candles(symbol, timeframe="2H", count=100)
                except Exception as e:
                    logger.error(f"Error fetching 2H candles for {symbol} via DataStreamHandler: {e}")

        if h2_df is None:
            h2_df = pd.DataFrame()
        if h1_df is None:
            h1_df = pd.DataFrame()
        if daily_df is None:
            daily_df = h2_df

        # Step 1: Compute 2H Primary Structure
        h2_struct = self.smc_engine.analyze_dataframe_dual_sensitivity(h2_df, timeframe_label="2H", macro_swing_length=8, micro_swing_length=3)

        # Step 2: Compute 1H Secondary Structure (if available)
        h1_struct = self.smc_engine.analyze_dataframe_dual_sensitivity(h1_df, timeframe_label="1H", macro_swing_length=6, micro_swing_length=3) if not h1_df.empty else h2_struct

        # Step 3: Compute Daily Structure Separately
        daily_struct = self.smc_engine.analyze_daily_structure(daily_df)

        # Step 4: Execute Directional Bias Filter
        overall_bias, active_tf, trade_long, trade_short, confidence, notes = self.bias_filter.evaluate_waterfall(h2_struct, h1_struct)

        # Step 5: Handle Unclear State
        if overall_bias == TrendBias.UNCLEAR:
            h2_struct.swing_high = None
            h2_struct.swing_low = None
            h2_struct.protected_swing_high = None
            h2_struct.protected_swing_low = None

        trend_payload = HTFTrendData(
            symbol=symbol,
            overall_bias=overall_bias,
            active_eval_timeframe=active_tf,
            h2_structure=h2_struct,
            h1_structure=h1_struct,
            daily_structure=daily_struct,
            is_tradeable_long=trade_long,
            is_tradeable_short=trade_short,
            confidence_score=confidence,
            last_updated_utc=datetime.now(timezone.utc),
            notes=notes
        )

        self._trend_cache[symbol] = trend_payload
        return trend_payload

    async def analyze_universe_async(self) -> Dict[str, HTFTrendData]:
        """
        Asynchronously analyze active symbols from Module 1 Universe Manager.
        """
        symbols_to_analyze = []

        if self.universe_manager is not None:
            try:
                active_symbols = self.universe_manager.get_active_symbols()
                symbols_to_analyze = [s.name for s in active_symbols]
            except Exception as e:
                logger.error(f"Error fetching active symbols from UniverseManager: {e}")

        if not symbols_to_analyze:
            symbols_to_analyze = ["EURUSD", "GBPUSD", "XAUUSD", "USDJPY", "AUDUSD"]

        tasks = [self.analyze_symbol_async(sym) for sym in symbols_to_analyze]
        results = await asyncio.gather(*tasks, return_exceptions=True)

        for sym, res in zip(symbols_to_analyze, results):
            if isinstance(res, Exception):
                logger.error(f"Failed analysis for {sym}: {res}")

        return self.get_all_trends()
