//+------------------------------------------------------------------+
//| MartingalaATR.mq5                                                 |
//| Implementa references/strategy-spec.md (v1). Cuenta HEDGING.      |
//| NO COMPILADO NI PROBADO TODAVIA: compilar en MetaEditor y revisar. |
//+------------------------------------------------------------------+
#property copyright "martingala-atr-axi"
#property version   "1.00"
#property description "Cesta de promediado por ATR (v1). Lotes enteros, ATR congelado."

#include <Trade/Trade.mqh>

#define LEVELS 4

input group "Identidad"
input long            InpMagic               = 51001;

input group "Indicadores"
input int             InpRsiPeriod           = 14;
input int             InpAtrPeriod           = 14;
input ENUM_TIMEFRAMES InpAtrTf               = PERIOD_CURRENT; // PERIOD_CURRENT = la del grafico

input group "Entrada y niveles (hipotesis de partida)"
input double          InpRsiEntry            = 35.0;  // compras RSI<=x, ventas RSI>=100-x
input double          InpDistAtr             = 3.0;   // distancia entre niveles en ATR0
input double          InpTpPct               = 10.0;  // TP: % de ATR0 sobre el precio medio
input double          InpStopN               = 1.5;   // SL: N x ATR0 mas alla del ultimo nivel
input double          InpLot1                = 0.01;
input double          InpLot2                = 0.02;
input double          InpLot3                = 0.03;
input double          InpLot4                = 0.05;

input group "Riesgo"
input double          InpMaxBasketLossUsd    = 80.0;  // no abre si la perdida maxima calculada lo supera
input double          InpCommissionPerLotUsd = 0.0;   // comision ida y vuelta por lote (de costs.md)
input int             InpPauseHours          = 24;    // pausa tras un stop

input group "Filtros v1"
input int             InpMaxSpreadPoints     = 0;     // 0 = desactivado; sugerido 2 x spread tipico
input int             InpRolloverFromHour    = 23;    // hora del servidor; From = To desactiva
input int             InpRolloverToHour      = 1;

input group "Registro de equity (para portfolio_analysis.py)"
input bool            InpLogEquity           = true;
input int             InpLogSeconds          = 300;

input group "Criterio de optimizacion"
input int             InpMinBaskets          = 100;   // minimo de cestas cerradas
input double          InpOptMaxDdUsd         = 0.0;   // 0 = sin tope; si se supera, criterio = 0

//--- estado
CTrade   trade;
int      g_hRsi = INVALID_HANDLE, g_hAtr = INVALID_HANDLE;
double   g_lots[LEVELS];
datetime g_lastBar = 0, g_pauseUntil = 0, g_basketStart = 0;
int      g_prevN = 0, g_syncedN = 0;
double   g_atr0 = 0.0;
string   g_gvPrefix;
//--- estadisticas
int      g_opened = 0, g_tp = 0, g_sl = 0, g_other = 0, g_skipCap = 0;
int      g_levelHits[LEVELS + 1];
//--- log
int      g_fh = INVALID_HANDLE;
datetime g_lastLog = 0;
double   g_minEq = DBL_MAX;

struct Basket
  {
   int                 n;
   ENUM_POSITION_TYPE  type;
   double              entry1;   // precio de apertura del primer nivel
   double              avg;      // precio medio ponderado
   double              lots;
   datetime            first;
   double              sl;       // SL del primer nivel
   double              tp;       // TP del primer nivel
  };

//+------------------------------------------------------------------+
double NormLot(const double lot)
  {
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = mn;
   double v = MathFloor(lot / st + 0.5) * st;
   v = MathMax(mn, MathMin(mx, v));
   return NormalizeDouble(v, 8);
  }

bool Get1(const int handle, const int shift, double &v)
  {
   double b[1];
   if(CopyBuffer(handle, 0, shift, 1, b) != 1) return false;
   if(b[0] == EMPTY_VALUE) return false;
   v = b[0];
   return true;
  }

double SlDistance(const double atr0)  // distancia entrada1 -> SL
  {
   return ((LEVELS - 1) * InpDistAtr + InpStopN) * atr0;
  }

//--- aplica nivel minimo de stops del simbolo (avisa si cambia algo)
void ClampStops(const bool buy, double &sl, double &tp)
  {
   double dmin = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL),
                         (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point;
   MqlTick tk;
   if(dmin <= 0.0 || !SymbolInfoTick(_Symbol, tk)) return;
   if(buy)
     {
      if(tp - tk.bid < dmin) { tp = tk.bid + dmin; Print("AVISO: TP ajustado al nivel minimo de stops"); }
      if(tk.bid - sl < dmin)   sl = tk.bid - dmin;
     }
   else
     {
      if(tk.ask - tp < dmin) { tp = tk.ask - dmin; Print("AVISO: TP ajustado al nivel minimo de stops"); }
      if(sl - tk.ask < dmin)   sl = tk.ask + dmin;
     }
  }

//--- perdida maxima si se llenan los 4 niveles y salta el SL (con comision)
double WorstCaseLoss(const bool buy, const double entry1, const double atr0)
  {
   double sl = buy ? entry1 - SlDistance(atr0) : entry1 + SlDistance(atr0);
   sl = NormalizeDouble(sl, _Digits);
   double total = 0.0;
   for(int k = 0; k < LEVELS; k++)
     {
      double ep = buy ? entry1 - k * InpDistAtr * atr0 : entry1 + k * InpDistAtr * atr0;
      ep = NormalizeDouble(ep, _Digits);
      double pr = 0.0;
      if(!OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, g_lots[k], ep, sl, pr))
         return -1.0;
      total += -pr + g_lots[k] * InpCommissionPerLotUsd;
     }
   return total;
  }

//+------------------------------------------------------------------+
void ReadBasket(Basket &b)
  {
   b.n = 0; b.lots = 0.0; b.entry1 = 0.0; b.avg = 0.0; b.sl = 0.0; b.tp = 0.0;
   b.type = POSITION_TYPE_BUY; b.first = 0;
   double sumpv = 0.0;
   long firstMsc = LONG_MAX;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      double p = PositionGetDouble(POSITION_PRICE_OPEN);
      long   m = PositionGetInteger(POSITION_TIME_MSC);
      b.n++; b.lots += v; sumpv += v * p;
      if(m < firstMsc)
        {
         firstMsc = m;
         b.entry1 = p;
         b.type   = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         b.sl     = PositionGetDouble(POSITION_SL);
         b.tp     = PositionGetDouble(POSITION_TP);
         b.first  = (datetime)(m / 1000);
        }
     }
   if(b.n > 0 && b.lots > 0.0) b.avg = sumpv / b.lots;
  }

//--- recupera ATR0: memoria, variable global o formula inversa desde el SL
void LoadAtr0(const Basket &b)
  {
   if(g_atr0 > 0.0) return;
   string name = g_gvPrefix + "ATR0";
   if(GlobalVariableCheck(name)) { g_atr0 = GlobalVariableGet(name); return; }
   double d = (LEVELS - 1) * InpDistAtr + InpStopN;
   if(b.sl > 0.0 && d > 0.0)
     {
      g_atr0 = MathAbs(b.entry1 - b.sl) / d;
      Print("AVISO: ATR0 recuperado desde el SL: ", DoubleToString(g_atr0, _Digits));
     }
  }

//--- deja SL y TP correctos en todas las posiciones de la cesta
bool UpdateSLTP(const Basket &b)
  {
   bool buy = (b.type == POSITION_TYPE_BUY);
   double sl = buy ? b.entry1 - SlDistance(g_atr0) : b.entry1 + SlDistance(g_atr0);
   double tp = buy ? b.avg + InpTpPct / 100.0 * g_atr0 : b.avg - InpTpPct / 100.0 * g_atr0;
   ClampStops(buy, sl, tp);
   sl = NormalizeDouble(sl, _Digits);
   tp = NormalizeDouble(tp, _Digits);
   bool ok = true;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      double csl = PositionGetDouble(POSITION_SL), ctp = PositionGetDouble(POSITION_TP);
      if(MathAbs(csl - sl) > _Point / 2.0 || MathAbs(ctp - tp) > _Point / 2.0)
         if(!trade.PositionModify(t, sl, tp))
           {
            Print("PositionModify fallo: ", trade.ResultRetcodeDescription());
            ok = false;
           }
     }
   return ok;
  }

//+------------------------------------------------------------------+
bool EntryAllowed()
  {
   if(TimeCurrent() < g_pauseUntil) return false;
   if(InpMaxSpreadPoints > 0 && SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints) return false;
   if(InpRolloverFromHour != InpRolloverToHour)
     {
      MqlDateTime dt;
      TimeToStruct(TimeCurrent(), dt);
      int h = dt.hour;
      if(InpRolloverFromHour < InpRolloverToHour)
        { if(h >= InpRolloverFromHour && h < InpRolloverToHour) return false; }
      else
        { if(h >= InpRolloverFromHour || h < InpRolloverToHour) return false; }
     }
   return true;
  }

void TryOpenBasket()
  {
   if(!EntryAllowed()) return;
   double rsi, atr;
   if(!Get1(g_hRsi, 1, rsi) || !Get1(g_hAtr, 1, atr) || atr <= 0.0) return;
   bool buy;
   if(rsi <= InpRsiEntry)               buy = true;
   else if(rsi >= 100.0 - InpRsiEntry)  buy = false;
   else return;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   double entry = buy ? tk.ask : tk.bid;
   double worst = WorstCaseLoss(buy, entry, atr);
   if(worst < 0.0) { Print("No se pudo calcular la perdida maxima (OrderCalcProfit)"); return; }
   if(worst > InpMaxBasketLossUsd) { g_skipCap++; return; }
   double sl = buy ? entry - SlDistance(atr) : entry + SlDistance(atr);
   double tp = buy ? entry + InpTpPct / 100.0 * atr : entry - InpTpPct / 100.0 * atr;
   ClampStops(buy, sl, tp);
   sl = NormalizeDouble(sl, _Digits);
   tp = NormalizeDouble(tp, _Digits);
   bool ok = buy ? trade.Buy(g_lots[0], _Symbol, 0.0, sl, tp, "MATR")
                 : trade.Sell(g_lots[0], _Symbol, 0.0, sl, tp, "MATR");
   if(ok)
     {
      g_atr0 = atr;
      GlobalVariableSet(g_gvPrefix + "ATR0", atr);
      g_opened++;
     }
   else Print("Apertura fallida: ", trade.ResultRetcodeDescription());
  }

void TryNextLevel(const Basket &b)
  {
   if(b.n >= LEVELS || g_atr0 <= 0.0) return;
   bool buy = (b.type == POSITION_TYPE_BUY);
   double lvl = buy ? b.entry1 - b.n * InpDistAtr * g_atr0 : b.entry1 + b.n * InpDistAtr * g_atr0;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   bool hit = buy ? (tk.ask <= lvl) : (tk.bid >= lvl);
   if(!hit) return;
   double sl = buy ? b.entry1 - SlDistance(g_atr0) : b.entry1 + SlDistance(g_atr0);
   double tp = b.tp;
   sl = NormalizeDouble(sl, _Digits);
   bool ok = buy ? trade.Buy(g_lots[b.n], _Symbol, 0.0, sl, tp, "MATR")
                 : trade.Sell(g_lots[b.n], _Symbol, 0.0, sl, tp, "MATR");
   if(!ok) Print("Nivel ", b.n + 1, " fallido: ", trade.ResultRetcodeDescription());
  }

//--- clasifica el cierre de la cesta; pausa solo tras SL
void OnBasketClosed()
  {
   bool sawSl = false, sawTp = false;
   if(HistorySelect(g_basketStart - 60, TimeCurrent() + 60))
     {
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0) continue;
         if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
         if(HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
         if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
         long r = HistoryDealGetInteger(d, DEAL_REASON);
         if(r == DEAL_REASON_SL) sawSl = true;
         else if(r == DEAL_REASON_TP) sawTp = true;
        }
     }
   if(sawSl)
     {
      g_sl++;
      g_pauseUntil = TimeCurrent() + InpPauseHours * 3600;
     }
   else if(sawTp) g_tp++;
   else g_other++;   // cierre manual, Centinela u otro: se cuenta aparte
   g_atr0 = 0.0;
   GlobalVariableDel(g_gvPrefix + "ATR0");
  }

bool IsNewBar()
  {
   datetime t = iTime(_Symbol, _Period, 0);
   if(t == g_lastBar) return false;
   g_lastBar = t;
   return true;
  }

void LogEquity()
  {
   if(g_fh == INVALID_HANDLE) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   datetime now = TimeCurrent();
   bool newMin = (eq < g_minEq - 1.0);   // nuevo minimo con al menos 1 USD de diferencia
   if(newMin) g_minEq = eq;
   if(newMin || now - g_lastLog >= InpLogSeconds)
     {
      string ts = TimeToString(now, TIME_DATE | TIME_SECONDS);
      StringReplace(ts, ".", "-");
      FileWrite(g_fh, ts, DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE), 2), DoubleToString(eq, 2));
      g_lastLog = now;
     }
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     { Print("ERROR: la cuenta debe ser HEDGING."); return INIT_FAILED; }
   if(PeriodSeconds(_Period) < 900)
     { Print("ERROR: temporalidad minima M15."); return INIT_PARAMETERS_INCORRECT; }
   ENUM_TIMEFRAMES atrTf = (InpAtrTf == PERIOD_CURRENT) ? _Period : InpAtrTf;
   if(PeriodSeconds(atrTf) < PeriodSeconds(_Period))
     { Print("ERROR: la temporalidad del ATR no puede ser menor que la de entrada."); return INIT_PARAMETERS_INCORRECT; }

   double raw[LEVELS];
   raw[0] = InpLot1; raw[1] = InpLot2; raw[2] = InpLot3; raw[3] = InpLot4;
   for(int k = 0; k < LEVELS; k++)
     {
      g_lots[k] = NormLot(raw[k]);
      if(MathAbs(g_lots[k] - raw[k]) > 1e-9)
         Print("AVISO: lote nivel ", k + 1, " ajustado de ", raw[k], " a ", g_lots[k]);
     }

   g_hRsi = iRSI(_Symbol, _Period, InpRsiPeriod, PRICE_CLOSE);
   g_hAtr = iATR(_Symbol, atrTf, InpAtrPeriod);
   if(g_hRsi == INVALID_HANDLE || g_hAtr == INVALID_HANDLE)
     { Print("ERROR: no se pudieron crear los indicadores."); return INIT_FAILED; }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(20);
   trade.SetTypeFillingBySymbol(_Symbol);

   g_gvPrefix = "MATR_" + IntegerToString(InpMagic) + "_" + _Symbol + "_";
   if(MQLInfoInteger(MQL_TESTER)) GlobalVariablesDeleteAll(g_gvPrefix);
   if(GlobalVariableCheck(g_gvPrefix + "PAUSE")) g_pauseUntil = (datetime)(long)GlobalVariableGet(g_gvPrefix + "PAUSE");

   if(InpLogEquity && !MQLInfoInteger(MQL_OPTIMIZATION))
     {
      string fn = "equity_" + _Symbol + "_" + IntegerToString(InpMagic) + ".csv";
      g_fh = FileOpen(fn, FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ',');
      if(g_fh != INVALID_HANDLE) FileWrite(g_fh, "time", "balance", "equity");
      else Print("AVISO: no se pudo abrir ", fn);
     }
   ArrayInitialize(g_levelHits, 0);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(g_pauseUntil > 0) GlobalVariableSet(g_gvPrefix + "PAUSE", (double)(long)g_pauseUntil);
   if(g_fh != INVALID_HANDLE) { FileClose(g_fh); g_fh = INVALID_HANDLE; }
   IndicatorRelease(g_hRsi);
   IndicatorRelease(g_hAtr);
   PrintFormat("RESUMEN %s magic=%I64d: abiertas=%d TP=%d SL=%d otros=%d rechazadas_por_tope=%d | niveles alcanzados: N1=%d N2=%d N3=%d N4=%d",
               _Symbol, InpMagic, g_opened, g_tp, g_sl, g_other, g_skipCap,
               g_levelHits[1], g_levelHits[2], g_levelHits[3], g_levelHits[4]);
  }

void OnTick()
  {
   bool newBar = IsNewBar();
   Basket b;
   ReadBasket(b);
   if(b.n == 0)
     {
      if(g_prevN > 0) OnBasketClosed();
      g_prevN = 0; g_syncedN = 0;
      if(newBar) TryOpenBasket();
     }
   else
     {
      if(g_prevN == 0) g_basketStart = b.first;
      LoadAtr0(b);
      if(g_atr0 > 0.0)
        {
         if(b.n != g_syncedN && UpdateSLTP(b)) g_syncedN = b.n;
         TryNextLevel(b);
        }
      if(b.n > g_prevN && b.n <= LEVELS) g_levelHits[b.n]++;
      g_prevN = b.n;
     }
   LogEquity();
  }

//--- criterio personalizado para el optimizador: beneficio / drawdown de equity
double OnTester()
  {
   double profit = TesterStatistics(STAT_PROFIT);
   double dd     = TesterStatistics(STAT_EQUITY_DD);
   if(g_tp + g_sl + g_other < InpMinBaskets) return 0.0;
   if(InpOptMaxDdUsd > 0.0 && dd > InpOptMaxDdUsd) return 0.0;
   if(profit <= 0.0) return 0.0;
   return profit / MathMax(dd, 1.0);
  }
//+------------------------------------------------------------------+
