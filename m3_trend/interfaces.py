"""
Module 3 / Module 4: 2H HTF Macro Trend Engine Interfaces
===========================================================
Defines abstract base interfaces for HTF Trend Analyzers.
"""

from abc import ABC, abstractmethod
from typing import Dict, Optional, Any
import pandas as pd

from .domain import HTFTrendData, TimeframeStructure


class IHTFTrendAnalyzer(ABC):
    """
    Abstract interface for Higher-Timeframe Trend Analyzers.
    """

    @abstractmethod
    def get_trend(self, symbol: str) -> Optional[HTFTrendData]:
        pass

    @abstractmethod
    def get_all_trends(self) -> Dict[str, HTFTrendData]:
        pass

    @abstractmethod
    async def analyze_symbol_async(
        self,
        symbol: str,
        h2_df: Optional[pd.DataFrame] = None,
        h1_df: Optional[pd.DataFrame] = None,
        daily_df: Optional[pd.DataFrame] = None
    ) -> HTFTrendData:
        pass

    @abstractmethod
    async def analyze_universe_async(self) -> Dict[str, HTFTrendData]:
        pass
