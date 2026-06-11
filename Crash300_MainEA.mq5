//+------------------------------------------------------------------+
//|                                                  Crash300_MainEA.mq5 |
//|              Crash 300 Index Spike-Catching Strategy EA              |
//|            Automatic Resistance Zone Detection + Bearish Rejection   |
//+------------------------------------------------------------------+
#property copyright "Crash300 EA"
#property version   "1.00"
#property description "Spike-catching EA for Crash 300 Index on Deriv MT5"
#property description "Detects resistance zones across M1/M5/M15 and enters"
#property description "SELL on bearish rejection + confirmation within zone."

#include <Trade/Trade.mqh>
#include <Trade/SymbolInfo.mqh>

#include "Crash300_ResistanceEngine.mqh"
#include "Crash300_Patterns.mqh"
#include "Crash300_TradeManager.mqh"

//+------------------------------------------------------------------+
//| INPUT PARAMETERS - Resistance Engine                              |
//+------------------------------------------------------------------+
input group "=== Resistance Engine Settings ==="
input int      InpSwingStrength      = 3;           // Swing Strength (candles each side)
input double   InpClusterDistancePts = 3.0;         // Cluster Distance (points)
input int      InpMinScore           = 20;          // Minimum Zone Score
input double   InpCrashMinRangePts   = 20.0;        // Crash Min Range (points)
input double   InpCrashClosePct      = 30.0;        // Crash Close Proximity (% from low)
input int      InpBarsM1             = 500;         // M1 scan bars
input int      InpBarsM5             = 300;         // M5 scan bars
input int      InpBarsM15            = 200;         // M15 scan bars

//+------------------------------------------------------------------+
//| INPUT PARAMETERS - Pattern Detection                              |
//+------------------------------------------------------------------+
input group "=== Pattern Detection Settings ==="
input int      InpPatternMaxLookback = 5;           // Pattern max lookback (candles)

//+------------------------------------------------------------------+
//| INPUT PARAMETERS - Trade Management                               |
//+------------------------------------------------------------------+
input group "=== Trade Management Settings ==="
input double   InpTP1Points          = 10.0;        // TP1 distance (points)
input double   InpTrailActPoints     = 12.0;        // Trail activation (points from entry)
input double   InpTrailDistPoints    = 5.0;         // Trail distance (points)
input double   InpSLBufferPoints     = 3.0;         // SL buffer above zone high (points)
input double   InpMaxSpreadPoints    = 5.0;         // Max spread (points)
input int      InpCooldownBars       = 15;          // Cooldown after exit (M1 bars)
input int      InpRecentCrashBars    = 10;          // Recent crash filter (M1 bars)
input int      InpMaxDailyTrades     = 10;          // Max trades per day
input double   InpRiskPercent        = 2.0;         // Risk % of account balance
input double   InpMinLotSize         = 0.01;        // Minimum lot size

//+------------------------------------------------------------------+
//| INPUT PARAMETERS - EA Settings                                    |
//+------------------------------------------------------------------+
input group "=== EA Settings ==="
input ulong    InpMagicNumber        = 300300;      // EA Magic Number
input int      InpScanFrequencyBars  = 50;          // Re-scan frequency (M1 bars)

//+------------------------------------------------------------------+
//| Global objects                                                    |
//+------------------------------------------------------------------+
CResistanceEngine   g_engine;
CBearishPattern     g_pattern;
CTradeManager       g_tradeManager;

CSymbolInfo         g_symInfo;

//+------------------------------------------------------------------+
//| Global state variables                                            |
//+------------------------------------------------------------------+
datetime            g_lastBarTime = 0;
int                 g_lastScanBarTotal = 0;
bool                g_needRescan = true;
bool                g_hadPosition = false;
double              g_lastZoneCenter = 0.0;
int                 g_totalBarsAtInit = 0;
bool                g_firstTick = true;

//+------------------------------------------------------------------+
//| Expert initialization function                                    |
//+------------------------------------------------------------------+
int OnInit()
{
   Print("====================================================");
   Print("Crash300 EA v1.00 - Initializing");
   Print("====================================================");

   if (!g_symInfo.Name(_Symbol))
   {
      Print("ERROR: Failed to get symbol info for ", _Symbol);
      return INIT_FAILED;
   }
   g_symInfo.Refresh();

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   Print("Symbol: ", _Symbol, " Point: ", point, " Digits: ", digits);

   if (Bars(_Symbol, PERIOD_M1) < 100)
   {
      Print("ERROR: Not enough M1 historical data. Need at least 100 bars.");
      return INIT_FAILED;
   }

   g_engine.Init(
      InpSwingStrength,
      InpClusterDistancePts * point,
      InpMinScore,
      InpCrashMinRangePts * point,
      InpCrashClosePct / 100.0,
      InpBarsM1,
      InpBarsM5,
      InpBarsM15
   );

   g_pattern.Init();

   g_tradeManager.Init(
      InpMagicNumber,
      InpTP1Points,
      InpTrailActPoints,
      InpTrailDistPoints,
      InpSLBufferPoints,
      InpMaxSpreadPoints,
      InpCooldownBars,
      InpMaxDailyTrades,
      InpRiskPercent,
      InpMinLotSize
   );

   g_totalBarsAtInit = Bars(_Symbol, PERIOD_M1);
   g_lastBarTime = iTime(_Symbol, PERIOD_M1, 0);
   g_lastScanBarTotal = g_totalBarsAtInit;

   g_firstTick = true;

   Print("Initial scan starting...");
   g_engine.Scan();
   g_needRescan = false;

   Print("====================================================");
   Print("Crash300 EA initialized successfully");
   Print("Magic: ", InpMagicNumber, " MinScore: ", InpMinScore);
   Print("TP1: ", InpTP1Points, " TrailAct: ", InpTrailActPoints,
         " TrailDist: ", InpTrailDistPoints);
   Print("Cooldown: ", InpCooldownBars, " bars, MaxDaily: ", InpMaxDailyTrades);
   Print("Risk: ", InpRiskPercent, "%, MinLot: ", InpMinLotSize);
   Print("====================================================");

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                  |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   Print("Crash300 EA deinitializing. Reason code: ", reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                              |
//+------------------------------------------------------------------+
void OnTick()
{
   if (!g_symInfo.Refresh())
   {
      Print("ERROR: Symbol info refresh failed");
      return;
   }

   datetime currentBarTime = iTime(_Symbol, PERIOD_M1, 0);
   if (currentBarTime == 0)
   {
      Print("ERROR: Cannot get M1 bar time");
      return;
   }

   bool isNewBar = (currentBarTime != g_lastBarTime);
   if (isNewBar)
   {
      g_lastBarTime = currentBarTime;
      Print("New M1 bar: ", TimeToString(currentBarTime));
   }

   int totalBarCount = Bars(_Symbol, PERIOD_M1);
   if (totalBarCount < 100)
   {
      Print("WARNING: Low bar count: ", totalBarCount);
      return;
   }

   //--- Scan zones on first tick or every N bars or when needed
   if (g_firstTick || g_needRescan ||
       (isNewBar && (totalBarCount - g_lastScanBarTotal >= InpScanFrequencyBars)))
   {
      if (g_firstTick) g_firstTick = false;

      Print("Triggering zone rescan. Bar count: ", totalBarCount,
            " Last scan: ", g_lastScanBarTotal);

      g_engine.Scan();
      g_lastScanBarTotal = totalBarCount;
      g_needRescan = false;

      LogActiveZones();
   }

   double bid = g_symInfo.Bid();
   double ask = g_symInfo.Ask();
   double spreadPoints = (ask - bid) / SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   //--- Check zone invalidation (price above zone high + buffer)
   if (isNewBar)
   {
      CheckZoneInvalidation(bid);
   }

   //--- Manage existing positions
   g_tradeManager.ManagePositions();

   //--- Detect position close for cooldown
   bool hasPositionNow = g_tradeManager.HasPosition();
   if (g_hadPosition && !hasPositionNow)
   {
      Print("Position was closed. Setting cooldown. Zone center: ",
            DoubleToString(g_lastZoneCenter, _Digits));
      g_tradeManager.OnTradeExit(totalBarCount, g_lastZoneCenter);
   }
   g_hadPosition = hasPositionNow;

   //--- Entry logic (only on new bar to avoid multiple oscillating entries)
   if (isNewBar && !hasPositionNow)
   {
      TryEnter(bid, spreadPoints, totalBarCount);
   }
}

//+------------------------------------------------------------------+
//| Try to enter a SELL trade                                        |
//+------------------------------------------------------------------+
void TryEnter(double bid, double spreadPoints, int currentBarGlobal)
{
   //--- Check if we can enter (cooldown, daily limit, spread)
   if (!g_tradeManager.CanEnter(spreadPoints, currentBarGlobal))
   {
      Print("ENTRY CHECK: Cannot enter (cooldown/limit/spread)");
      return;
   }

   //--- Check recent crash filter
   if (IsRecentCrashDetected())
   {
      Print("ENTRY CHECK: Recent crash detected in last ", InpRecentCrashBars, " bars - skipping");
      return;
   }

   //--- Find which zone price is in
   int zoneIndex = g_engine.FindZoneForPrice(bid);
   if (zoneIndex < 0)
   {
      Print("ENTRY CHECK: Price not in any active zone. Bid=",
            DoubleToString(bid, _Digits));
      return;
   }

   ResistanceZone zone;
   if (!g_engine.GetZone(zoneIndex, zone))
   {
      Print("ENTRY CHECK: Failed to get zone data for index ", zoneIndex);
      return;
   }

   if (!zone.active)
   {
      Print("ENTRY CHECK: Zone #", zoneIndex, " is inactive. Score=", zone.score);
      return;
   }

   if (zone.score < InpMinScore)
   {
      Print("ENTRY CHECK: Zone #", zoneIndex, " score ", zone.score,
            " below minimum ", InpMinScore);
      return;
   }

   //--- Check if zone is on cooldown
   if (g_tradeManager.IsZoneOnCooldown(zone.center, currentBarGlobal))
   {
      Print("ENTRY CHECK: Zone ", DoubleToString(zone.center, _Digits),
            " on cooldown - skipping");
      return;
   }

   //--- Check for bearish pattern
   int rejectionShift = -1, confirmationShift = -1;
   if (!g_pattern.FindValidPattern(rejectionShift, confirmationShift, InpPatternMaxLookback))
   {
      Print("ENTRY CHECK: No valid bearish rejection + confirmation pattern found");
      return;
   }

   //--- ALL CONDITIONS MET - Enter SELL
   Print("ENTRY SIGNAL: ALL CONDITIONS MET!");
   Print("  Zone #", zoneIndex, " center=", DoubleToString(zone.center, _Digits),
         " score=", zone.score);
   Print("  Bid=", DoubleToString(bid, _Digits),
         " Rejection shift=", rejectionShift,
         " Confirmation shift=", confirmationShift);
   Print("  Spread=", DoubleToString(spreadPoints, 1), " pts");

   if (g_tradeManager.EnterSell(zone.high, zone.center))
   {
      g_lastZoneCenter = zone.center;
      Print("ENTRY: SELL position opened successfully");
   }
   else
   {
      Print("ENTRY: FAILED to open SELL position");
   }
}

//+------------------------------------------------------------------+
//| Check if any zone should be invalidated                           |
//+------------------------------------------------------------------+
void CheckZoneInvalidation(double bid)
{
   double buffer = InpSLBufferPoints * SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   bool anyInvalidated = false;

   for (int i = 0; i < g_engine.TotalZones(); i++)
   {
      ResistanceZone zone;
      if (!g_engine.GetZone(i, zone)) continue;
      if (!zone.active) continue;

      double invalidateLevel = zone.high + buffer;
      if (bid > invalidateLevel)
      {
         g_engine.InvalidateZone(i);
         anyInvalidated = true;
         Print("ZONE INVALIDATION: Zone #", i, " at ",
               DoubleToString(zone.center, _Digits),
               " broken. Bid=", DoubleToString(bid, _Digits),
               " > InvalidateLevel=", DoubleToString(invalidateLevel, _Digits));
      }
   }

   if (anyInvalidated)
   {
      g_needRescan = true;
      Print("ZONE INVALIDATION: Triggering rescan");
   }
}

//+------------------------------------------------------------------+
//| Check if a crash candle occurred in the last N bars on M1        |
//+------------------------------------------------------------------+
bool IsRecentCrashDetected()
{
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double crashMinRange = InpCrashMinRangePts * point;
   double crashClosePct = InpCrashClosePct / 100.0;

   double highArr[], lowArr[], closeArr[];
   ArraySetAsSeries(highArr, true);
   ArraySetAsSeries(lowArr, true);
   ArraySetAsSeries(closeArr, true);

   int lookback = InpRecentCrashBars + 2;
   if (lookback < 4) lookback = 4;

   int hCopied = CopyHigh(_Symbol, PERIOD_M1, 0, lookback, highArr);
   int lCopied = CopyLow(_Symbol, PERIOD_M1, 0, lookback, lowArr);
   int cCopied = CopyClose(_Symbol, PERIOD_M1, 0, lookback, closeArr);

   if (hCopied < 4 || lCopied < 4 || cCopied < 4) return false;

   int total = MathMin(MathMin(hCopied, lCopied), cCopied);

   int crashCount = 0;
   for (int i = 1; i < total; i++)
   {
      double range = highArr[i] - lowArr[i];
      if (range < crashMinRange) continue;

      double lowToClose = MathAbs(closeArr[i] - lowArr[i]);
      if (lowToClose <= range * crashClosePct)
      {
         crashCount++;
         Print("RECENT CRASH: Bar index ", i, " High=",
               DoubleToString(highArr[i], _Digits),
               " Low=", DoubleToString(lowArr[i], _Digits),
               " Range=", DoubleToString(range, _Digits));
      }
   }

   if (crashCount > 0)
   {
      Print("RECENT CRASH FILTER: ", crashCount, " crash(es) in last ",
            InpRecentCrashBars, " bars. Entry blocked.");
   }

   return (crashCount > 0);
}

//+------------------------------------------------------------------+
//| Log all active zones for debugging                               |
//+------------------------------------------------------------------+
void LogActiveZones()
{
   int activeCount = 0;
   for (int i = 0; i < g_engine.TotalZones(); i++)
   {
      ResistanceZone zone;
      if (g_engine.GetZone(i, zone) && zone.active && zone.score >= InpMinScore)
      {
         activeCount++;
         Print("ACTIVE ZONE #", i, " Center=", DoubleToString(zone.center, _Digits),
               " Low=", DoubleToString(zone.low, _Digits),
               " High=", DoubleToString(zone.high, _Digits),
               " Score=", zone.score,
               " Touches=", zone.touchCount,
               " Crashes=", zone.crashCount);
      }
   }
   Print("Active tradeable zones: ", activeCount, " / ", g_engine.TotalZones());
}

//+------------------------------------------------------------------+
//| Trade transaction handler (for monitoring position events)        |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if (trans.type == TRADE_TRANSACTION_DEAL_ADD)
   {
      ulong dealTicket = trans.deal;
      if (dealTicket > 0 && HistoryDealSelect(dealTicket))
      {
         ulong dealMagic = HistoryDealGetInteger(dealTicket, DEAL_MAGIC);
         string dealSymbol = HistoryDealGetString(dealTicket, DEAL_SYMBOL);

         if (dealMagic == InpMagicNumber && dealSymbol == _Symbol)
         {
            ENUM_DEAL_ENTRY dealEntry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(dealTicket, DEAL_ENTRY);
            ENUM_DEAL_TYPE dealType = (ENUM_DEAL_TYPE)HistoryDealGetInteger(dealTicket, DEAL_TYPE);
            double dealVolume = HistoryDealGetDouble(dealTicket, DEAL_VOLUME);
            double dealPrice = HistoryDealGetDouble(dealTicket, DEAL_PRICE);

            if (dealEntry == DEAL_ENTRY_OUT)
            {
               string typeStr = (dealType == DEAL_TYPE_SELL) ? "SELL" : "BUY";
               Print("TRADE EVENT: ", typeStr, " partial/full close at ",
                     DoubleToString(dealPrice, _Digits),
                     " Volume=", DoubleToString(dealVolume, 2));
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Expert tick function (simple overload for new-bar detection)      |
//+------------------------------------------------------------------+
// Note: OnTick above handles all logic. This is the only tick handler.
//+------------------------------------------------------------------+
