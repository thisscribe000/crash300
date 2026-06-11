//+------------------------------------------------------------------+
//|                                           Crash300_TradeManager.mqh |
//|                      Entry, SL/TP, Trailing, Cooldown & Filters      |
//|                           For Crash 300 Index Spike-Catching Strategy |
//+------------------------------------------------------------------+
#property copyright "Crash300 EA"
#property version   "1.00"


#include <Trade/Trade.mqh>

//+------------------------------------------------------------------+
//| Structures                                                        |
//+------------------------------------------------------------------+
struct ZoneCooldownInfo
{
   double            zoneCenter;
   int               endBarGlobal;
};

//+------------------------------------------------------------------+
//| Class CTradeManager                                               |
//+------------------------------------------------------------------+
class CTradeManager
{
protected:
   ulong             m_magicNumber;
   double            m_tp1Points;
   double            m_trailActivationPoints;
   double            m_trailDistancePoints;
   double            m_slBufferPoints;
   double            m_maxSpreadPoints;
   int               m_cooldownBars;
   int               m_maxDailyTrades;
   double            m_riskPercent;
   double            m_minLotSize;
   double            m_point;
   string            m_symbol;

   CTrade            m_trade;

   int               m_cooldownEndBarGlobal;
   int               m_lastTradeDay;
   int               m_dailyTradeCount;

   ZoneCooldownInfo  m_zoneCooldowns[];
   int               m_zoneCooldownCount;

   bool              m_hasPosition;
   ulong             m_positionTicket;
   double            m_entryPrice;
   double            m_positionVolume;
   int               m_stage;
   double            m_bestBid;
   double            m_breakevenSL;

   bool              m_initialized;

public:
   void              CTradeManager();
   void              ~CTradeManager();

   void              Init(ulong magic, double tp1, double trailAct, double trailDist,
                          double slBuf, double maxSpread, int coolBars,
                          int maxDaily, double riskPct, double minLot);

   bool              EnterSell(double zoneHigh, double zoneCenter);
   void              ManagePositions();
   bool              CanEnter(double currentSpread, int currentBarGlobal);
   bool              IsDailyLimitReached();
   void              CheckDailyReset();
   bool              IsZoneOnCooldown(double zoneCenter, int currentBarGlobal);
   void              AddZoneCooldown(double zoneCenter, int currentBarGlobal);
   void              OnTradeExit(int currentBarGlobal, double zoneCenter);

   bool              HasPosition() { return m_hasPosition; }
   double            GetEntryPrice() { return m_entryPrice; }
   int               GetStage() { return m_stage; }

   double            CalculateLotSize();

protected:
   bool              SelectMyPosition();
   void              CheckTP1();
   void              CheckTrailing();
   void              ClosePosition();
   bool              ModifySL(ulong ticket, double newSL);
   void              ResetState();
   double            NormalizeLot(double lot);
};

//+------------------------------------------------------------------+
//| Constructor                                                       |
//+------------------------------------------------------------------+
void CTradeManager::CTradeManager()
{
   m_hasPosition = false;
   m_positionTicket = 0;
   m_stage = 0;
   m_entryPrice = 0.0;
   m_positionVolume = 0.0;
   m_bestBid = 0.0;
   m_breakevenSL = 0.0;
   m_cooldownEndBarGlobal = 0;
   m_lastTradeDay = 0;
   m_dailyTradeCount = 0;
   m_zoneCooldownCount = 0;
   m_point = 0.0;
   m_symbol = "";
   m_initialized = false;

   ArrayResize(m_zoneCooldowns, 50);
}

//+------------------------------------------------------------------+
//| Destructor                                                        |
//+------------------------------------------------------------------+
void CTradeManager::~CTradeManager()
{
   if (ArraySize(m_zoneCooldowns) > 0) ArrayFree(m_zoneCooldowns);
}

//+------------------------------------------------------------------+
//| Initialize parameters                                             |
//+------------------------------------------------------------------+
void CTradeManager::Init(ulong magic, double tp1, double trailAct, double trailDist,
                          double slBuf, double maxSpread, int coolBars,
                          int maxDaily, double riskPct, double minLot)
{
   m_magicNumber = magic;
   m_tp1Points = tp1;
   m_trailActivationPoints = trailAct;
   m_trailDistancePoints = trailDist;
   m_slBufferPoints = slBuf;
   m_maxSpreadPoints = maxSpread;
   m_cooldownBars = coolBars;
   m_maxDailyTrades = maxDaily;
   m_riskPercent = riskPct;
   m_minLotSize = minLot;
   m_symbol = _Symbol;
   m_point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   if (m_point == 0.0) m_point = 0.00001;

   m_trade.SetExpertMagicNumber(m_magicNumber);
   m_trade.SetDeviationInPoints(50);
   m_trade.SetMarginMode();
   m_trade.SetAsyncMode(false);

   m_lastTradeDay = (int)TimeDayOfYear(TimeCurrent());
   m_initialized = true;

   if (SelectMyPosition())
   {
      m_hasPosition = true;
      Print("TradeManager: Found existing position. Ticket=", m_positionTicket,
            " Stage=", m_stage, " Entry=", DoubleToString(m_entryPrice, _Digits));
   }

   Print("TradeManager: Initialized. Magic=", m_magicNumber,
         " TP1=", m_tp1Points, " TrailAct=", m_trailActivationPoints,
         " TrailDist=", m_trailDistancePoints, " SLBuf=", m_slBufferPoints);
}

//+------------------------------------------------------------------+
//| Calculate lot size based on risk percentage of balance            |
//+------------------------------------------------------------------+
double CTradeManager::CalculateLotSize()
{
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double lot = balance * (m_riskPercent / 100.0) * 0.001;

   return NormalizeLot(lot);
}

//+------------------------------------------------------------------+
//| Normalize lot to broker's step and limits                         |
//+------------------------------------------------------------------+
double CTradeManager::NormalizeLot(double lot)
{
   double minLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);

   if (lotStep <= 0) lotStep = 0.01;

   lot = MathMax(lot, m_minLotSize);
   lot = MathMax(lot, minLot);
   lot = MathMin(lot, maxLot);
   lot = MathRound(lot / lotStep) * lotStep;
   lot = NormalizeDouble(lot, 2);

   return lot;
}

//+------------------------------------------------------------------+
//| Enter a SELL position                                             |
//+------------------------------------------------------------------+
bool CTradeManager::EnterSell(double zoneHigh, double zoneCenter)
{
   if (!m_initialized)
   {
      Print("TradeManager: NOT INITIALIZED - cannot trade");
      return false;
   }

   if (m_hasPosition)
   {
      Print("TradeManager: Already has a position - cannot enter");
      return false;
   }

   double lot = CalculateLotSize();
   if (lot <= 0)
   {
      Print("TradeManager: Invalid lot size ", lot);
      return false;
   }

   double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
   double sl = zoneHigh + m_slBufferPoints * m_point;
   double tp = 0;

   string comment = "CR300_S1";

   m_trade.SetExpertMagicNumber(m_magicNumber);

   if (m_trade.Sell(lot, m_symbol, bid, sl, tp, comment))
   {
      ulong ticket = m_trade.ResultOrder();
      if (ticket > 0 && PositionSelectByTicket(ticket))
      {
         m_hasPosition = true;
         m_positionTicket = ticket;
         m_entryPrice = PositionGetDouble(POSITION_PRICE_OPEN);
         m_positionVolume = PositionGetDouble(POSITION_VOLUME);
         m_stage = 1;
         m_bestBid = bid;

         m_dailyTradeCount++;

         Print("TradeManager: SELL ENTRY at ", DoubleToString(m_entryPrice, _Digits),
               " Lot=", DoubleToString(lot, 2),
               " SL=", DoubleToString(sl, _Digits),
               " ZoneCenter=", DoubleToString(zoneCenter, _Digits),
               " DailyTrades=", m_dailyTradeCount);

         return true;
      }
   }

   Print("TradeManager: ENTRY FAILED. Error=", GetLastError(),
         " RetCode=", m_trade.ResultRetcode(),
         " RetDesc=", m_trade.ResultRetcodeDescription());
   return false;
}

//+------------------------------------------------------------------+
//| Check if we can enter a new trade                                 |
//+------------------------------------------------------------------+
bool CTradeManager::CanEnter(double currentSpread, int currentBarGlobal)
{
   if (!m_initialized)
   {
      Print("TradeManager: Cannot enter - not initialized");
      return false;
   }

   if (m_hasPosition)
   {
      Print("TradeManager: Cannot enter - position already open");
      return false;
   }

   CheckDailyReset();

   if (m_dailyTradeCount >= m_maxDailyTrades)
   {
      Print("TradeManager: Cannot enter - daily limit reached (", m_dailyTradeCount, "/", m_maxDailyTrades, ")");
      return false;
   }

   if (currentBarGlobal < m_cooldownEndBarGlobal)
   {
      Print("TradeManager: Cannot enter - cooldown active (", currentBarGlobal, " < ", m_cooldownEndBarGlobal, ")");
      return false;
   }

   if (currentSpread > m_maxSpreadPoints)
   {
      Print("TradeManager: Cannot enter - spread too high (", currentSpread, " > ", m_maxSpreadPoints, ")");
      return false;
   }

   return true;
}

//+------------------------------------------------------------------+
//| Select our position by magic number and symbol                    |
//+------------------------------------------------------------------+
bool CTradeManager::SelectMyPosition()
{
   for (int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if (ticket > 0 && PositionSelectByTicket(ticket))
      {
         if (PositionGetInteger(POSITION_MAGIC) == (int)m_magicNumber &&
             PositionGetString(POSITION_SYMBOL) == m_symbol)
         {
            m_positionTicket = ticket;
            m_entryPrice = PositionGetDouble(POSITION_PRICE_OPEN);
            m_positionVolume = PositionGetDouble(POSITION_VOLUME);

            string comment = PositionGetString(POSITION_COMMENT);
            if (comment == "CR300_S2")
               m_stage = 2;
            else
               m_stage = 1;

            return true;
         }
      }
   }

   m_positionTicket = 0;
   return false;
}

//+------------------------------------------------------------------+
//| Manage open positions                                             |
//+------------------------------------------------------------------+
void CTradeManager::ManagePositions()
{
   if (!m_initialized) return;

   if (!SelectMyPosition())
   {
      if (m_hasPosition)
      {
         Print("TradeManager: Position no longer exists");
         m_hasPosition = false;
      }
      return;
   }

   m_hasPosition = true;

   if (m_stage == 1)
   {
      CheckTP1();
   }
   else if (m_stage == 2)
   {
      CheckTrailing();
   }
}

//+------------------------------------------------------------------+
//| Check if TP1 should be hit (close 50%, move SL to breakeven)      |
//+------------------------------------------------------------------+
void CTradeManager::CheckTP1()
{
   double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
   double tp1Price = m_entryPrice - m_tp1Points * m_point;

   if (bid <= tp1Price)
   {
      double closeVolume = m_positionVolume / 2.0;
      closeVolume = NormalizeLot(closeVolume);

      if (closeVolume > 0)
      {
         CTrade closeTrade;
         closeTrade.SetExpertMagicNumber(m_magicNumber);
         closeTrade.SetDeviationInPoints(50);

         if (closeTrade.PositionClosePartial(m_positionTicket, closeVolume))
         {
            m_stage = 2;
            m_breakevenSL = m_entryPrice;
            m_bestBid = bid;

            SelectMyPosition();

            bool modified = ModifySL(m_positionTicket, m_breakevenSL);

            Print("TradeManager: TP1 HIT. Closed ", DoubleToString(closeVolume, 2),
                  " lots at ", DoubleToString(bid, _Digits),
                  ". SL moved to breakeven (", DoubleToString(m_breakevenSL, _Digits), "). "
                  "Modify result: ", modified);
         }
         else
         {
            Print("TradeManager: TP1 PARTIAL CLOSE FAILED. Error=", GetLastError(),
                  " RetCode=", closeTrade.ResultRetcode(),
                  " Volume=", closeVolume);
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Check trailing stop for stage 2                                   |
//+------------------------------------------------------------------+
void CTradeManager::CheckTrailing()
{
   double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);

   if (bid < m_bestBid)
      m_bestBid = bid;

   double profitPoints = (m_entryPrice - bid) / m_point;

   if (profitPoints < m_trailActivationPoints)
      return;

   double trailSL = bid + m_trailDistancePoints * m_point;

   if (!SelectMyPosition()) return;

   double currentSL = PositionGetDouble(POSITION_SL);
   if (currentSL <= 0) currentSL = m_breakevenSL;

   if (trailSL < currentSL - m_point)
   {
      if (ModifySL(m_positionTicket, trailSL))
      {
         Print("TradeManager: Trail updated. Profit=", DoubleToString(profitPoints, 1),
               " pts, New SL=", DoubleToString(trailSL, _Digits),
               " Bid=", DoubleToString(bid, _Digits));
      }
   }
}

//+------------------------------------------------------------------+
//| Modify position SL                                                |
//+------------------------------------------------------------------+
bool CTradeManager::ModifySL(ulong ticket, double newSL)
{
   if (ticket == 0) return false;

   CTrade modTrade;
   modTrade.SetExpertMagicNumber(m_magicNumber);
   modTrade.SetDeviationInPoints(50);

   if (!PositionSelectByTicket(ticket)) return false;
   double currentTP = PositionGetDouble(POSITION_TP);

   return modTrade.PositionModify(ticket, newSL, currentTP);
}

//+------------------------------------------------------------------+
//| Close full position                                               |
//+------------------------------------------------------------------+
void CTradeManager::ClosePosition()
{
   if (m_positionTicket == 0) return;

   CTrade closeTrade;
   closeTrade.SetExpertMagicNumber(m_magicNumber);
   closeTrade.SetDeviationInPoints(50);

   if (closeTrade.PositionClose(m_positionTicket))
   {
      Print("TradeManager: Position closed");
   }
   else
   {
      Print("TradeManager: Position close failed. Error=", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Handle trade exit - set cooldowns                                 |
//+------------------------------------------------------------------+
void CTradeManager::OnTradeExit(int currentBarGlobal, double zoneCenter)
{
   m_hasPosition = false;
   m_positionTicket = 0;
   m_stage = 0;
   m_entryPrice = 0.0;
   m_positionVolume = 0.0;
   m_bestBid = 0.0;
   m_breakevenSL = 0.0;

   m_cooldownEndBarGlobal = currentBarGlobal + m_cooldownBars;

   if (zoneCenter > 0)
      AddZoneCooldown(zoneCenter, currentBarGlobal);

   Print("TradeManager: Trade exited. Cooldown until bar ", m_cooldownEndBarGlobal,
         " (+", m_cooldownBars, " bars)");
}

//+------------------------------------------------------------------+
//| Check and reset daily trade counter                               |
//+------------------------------------------------------------------+
void CTradeManager::CheckDailyReset()
{
   int currentDay = (int)TimeDayOfYear(TimeCurrent());
   if (currentDay != m_lastTradeDay)
   {
      m_dailyTradeCount = 0;
      m_lastTradeDay = currentDay;
      Print("TradeManager: New day detected. Daily trade counter reset.");
   }
}

//+------------------------------------------------------------------+
//| Check if daily limit is reached                                  |
//+------------------------------------------------------------------+
bool CTradeManager::IsDailyLimitReached()
{
   CheckDailyReset();
   return (m_dailyTradeCount >= m_maxDailyTrades);
}

//+------------------------------------------------------------------+
//| Check if a zone is on cooldown                                    |
//+------------------------------------------------------------------+
bool CTradeManager::IsZoneOnCooldown(double zoneCenter, int currentBarGlobal)
{
   for (int i = 0; i < m_zoneCooldownCount; i++)
   {
      if (MathAbs(m_zoneCooldowns[i].zoneCenter - zoneCenter) < m_point * 2)
      {
         if (currentBarGlobal < m_zoneCooldowns[i].endBarGlobal)
         {
            Print("TradeManager: Zone ", DoubleToString(zoneCenter, _Digits),
                  " on cooldown until bar ", m_zoneCooldowns[i].endBarGlobal);
            return true;
         }
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Add a zone to cooldown list                                       |
//+------------------------------------------------------------------+
void CTradeManager::AddZoneCooldown(double zoneCenter, int currentBarGlobal)
{
   int endBar = currentBarGlobal + m_cooldownBars;
   int size = ArraySize(m_zoneCooldowns);

   for (int i = 0; i < m_zoneCooldownCount; i++)
   {
      if (MathAbs(m_zoneCooldowns[i].zoneCenter - zoneCenter) < m_point * 2)
      {
         m_zoneCooldowns[i].endBarGlobal = MathMax(m_zoneCooldowns[i].endBarGlobal, endBar);
         Print("TradeManager: Extended zone cooldown for zone ",
               DoubleToString(zoneCenter, _Digits), " to bar ", endBar);
         return;
      }
   }

   if (m_zoneCooldownCount >= size)
   {
      ArrayResize(m_zoneCooldowns, size + 50);
   }

   m_zoneCooldowns[m_zoneCooldownCount].zoneCenter = zoneCenter;
   m_zoneCooldowns[m_zoneCooldownCount].endBarGlobal = endBar;
   m_zoneCooldownCount++;

   Print("TradeManager: Zone cooldown added for zone ",
         DoubleToString(zoneCenter, _Digits), " until bar ", endBar);
}

//+------------------------------------------------------------------+
//| Reset state                                                       |
//+------------------------------------------------------------------+
void CTradeManager::ResetState()
{
   m_hasPosition = false;
   m_positionTicket = 0;
   m_stage = 0;
   m_entryPrice = 0.0;
   m_positionVolume = 0.0;
   m_bestBid = 0.0;
   m_breakevenSL = 0.0;
}
//+------------------------------------------------------------------+
