//+------------------------------------------------------------------+
//|  JGTA_Seguidor.mq5  ·  Copia las señales del Journal a TU cuenta |
//|  Gold Trading Academy                                            |
//|                                                                  |
//|  Inicia sesión con TU correo y contraseña del Journal, lee las   |
//|  señales del profesor (Copy Trading) y las opera en esta cuenta  |
//|  MT5 con TU gestión de riesgo. Cuando la señal se cierra, cierra |
//|  tu copia. Solo funciona si tu usuario está ACTIVO en el Journal.|
//+------------------------------------------------------------------+
#property copyright "Gold Trading Academy"
#property version   "2.00"
#property description "Copia automáticamente las señales del Journal a esta cuenta"

#include <Trade/Trade.mqh>

enum TIPO_LOTE
  {
   LOTE_RIESGO  = 0, // % de riesgo por operación (recomendado)
   LOTE_FIJO    = 1, // Lote fijo
   LOTE_MULT    = 2, // Lote de la señal x multiplicador
   LOTE_BALANCE = 3  // Proporcional al balance del profesor
  };

input group "=== Tu usuario del Journal ==="
input string InpApiKey   = "AIzaSyCXmGNXBVFolxqdeRvTVFg-_6iw-NnDCHc"; // API key de Firebase
input string InpProyecto = "journal-trading-61c9d";                    // ID del proyecto
input string InpCodigo   = "";                                         // Código de conexión, PARTE 1 (de la app Signals)
input string InpCodigo2  = "";                                         // Código de conexión, PARTE 2
input string InpCodigo3  = "";                                         // Código de conexión, PARTE 3 (si existe)
input string InpCodigo4  = "";                                         // Código de conexión, PARTE 4 (si existe)
input string InpEmail    = "";                                         // (opcional) Tu correo del Journal, si no usas código
input string InpClave    = "";                                         // (opcional) Tu contraseña del Journal, si no usas código

input group "=== Tamaño de la operación ==="
input TIPO_LOTE InpTipoLote = LOTE_RIESGO; // Cómo calcular el lote
input double InpRiesgoPct   = 1.0;         // % de riesgo (si usas LOTE_RIESGO)
input double InpLoteFijo    = 0.10;        // Lote fijo (si usas LOTE_FIJO)
input double InpMultiplic   = 1.0;         // Multiplicador (si usas LOTE_MULT)
input double InpBalanceProf = 100000.0;    // Balance del profesor (si usas LOTE_BALANCE)
input double InpLoteMax     = 5.0;         // Lote máximo por operación (seguridad)

input group "=== Protecciones ==="
input int    InpMaxPosiciones = 3;      // Máximo de copias abiertas a la vez
input double InpMaxDesliz     = 1.00;   // Si el precio ya se alejó más de esto (en precio) de la entrada, NO copiar
input int    InpMaxEdadSeg    = 180;    // No copiar señales publicadas hace más de X segundos
input double InpPerdidaDiaPct = 5.0;    // Si pierdes este % del balance en el día, deja de copiar (0 = sin límite)
input bool   InpCerrarConSenal = true;  // Cerrar mi copia cuando el profesor cierre la señal

input group "=== Símbolo y ejecución ==="
input string InpFiltroSimbolo = "XAU";  // Solo copiar símbolos que contengan este texto (vacío = todos)
input string InpSufijo        = "";     // Sufijo de tu broker (ej: m, .a, pro). Vacío si no tiene
input long   InpMagic         = 770077; // Número mágico de las copias
input int    InpDesvPuntos    = 50;     // Desviación máxima al ejecutar (puntos)
input int    InpTimerSeg      = 2;      // Revisar señales cada X segundos

CTrade   trade;
string   g_estado = "";
string   g_token  = "";
ulong    g_tokenMs = 0;
ulong    g_noIntentarHasta = 0;
datetime g_inicio = 0;
int      g_copiadas = 0;
int      g_cerradas = 0;
int      g_omitidas = 0;
double   g_balDia = 0;
int      g_diaRef = -1;
string   g_uid = "";
bool     g_cuentaOk = false;
string   g_cuentaMsg = "verificando tu cuenta…";
ulong    g_verifMs = 0;
bool     g_copyOk = false;                         // suscripción al Copy al día (mensualidad y 40 % semanal)
string   g_copyMsg = "verificando tu suscripción…";
ulong    g_reporteMs = 0;                          // último reporte semanal enviado
string   g_semanaTxt = "";

const string PFX = "JGTA:";          // comentario de las copias (JGTA_Senales las ignora)
const string GV  = "JGTA_SEGUIDOR_"; // variables globales: señales ya procesadas

//+------------------------------------------------------------------+
int OnInit()
  {
   if(StringLen(InpCodigo) == 0 && (StringLen(InpEmail) == 0 || StringLen(InpClave) == 0))
     {
      Alert("JGTA_Seguidor: pega tu CÓDIGO DE CONEXIÓN (de la app Signals, partes 1 y 2) en las Entradas del EA.");
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
      Print("JGTA_Seguidor: activa el botón 'Trading algorítmico' y marca 'Permitir trading algorítmico' en el EA.");
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDesvPuntos);
   trade.SetTypeFillingBySymbol(_Symbol);
   g_inicio = TimeGMT();
   g_estado = "iniciando…";
   EventSetTimer(MathMax(1, InpTimerSeg));
   Panel();
   return(INIT_SUCCEEDED);
  }
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   EventKillTimer();
   Comment("");
  }
//+------------------------------------------------------------------+
void Panel()
  {
   Comment("JGTA Seguidor  |  copiando señales del Journal",
           "\nCuenta: ", AccountInfoInteger(ACCOUNT_LOGIN), "   Balance: ", DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE), 2),
           "\nCopiadas: ", g_copiadas, "   Cerradas: ", g_cerradas, "   Omitidas: ", g_omitidas,
           "\nSemana: ", g_semanaTxt,
           "\nEstado: ", g_estado);
  }
//+------------------------------------------------------------------+
//| HTTP / JSON                                                      |
//+------------------------------------------------------------------+
string Esc(string s)
  {
   StringReplace(s, "\\", "\\\\");
   StringReplace(s, "\"", "\\\"");
   return s;
  }
//+------------------------------------------------------------------+
string JsonStr(const string j, const string key)
  {
   int p = StringFind(j, "\"" + key + "\"");
   if(p < 0)
      return "";
   p = StringFind(j, ":", p);
   if(p < 0)
      return "";
   p = StringFind(j, "\"", p);
   if(p < 0)
      return "";
   int q = StringFind(j, "\"", p + 1);
   if(q < 0)
      return "";
   return StringSubstr(j, p + 1, q - p - 1);
  }
//+------------------------------------------------------------------+
// Valor de un campo de Firestore: {"clave": {"doubleValue": 1.5}} -> "1.5"
string Campo(const string doc, const string key)
  {
   int p = StringFind(doc, "\"" + key + "\":");
   if(p < 0)
      return "";
   p = StringFind(doc, "Value\":", p);
   if(p < 0)
      return "";
   p += 7;
   int n = StringLen(doc);
   while(p < n)
     {
      ushort c = StringGetCharacter(doc, p);
      if(c == ' ' || c == '\n' || c == '\r' || c == '\t')
         p++;
      else
         break;
     }
   if(p >= n)
      return "";
   if(StringGetCharacter(doc, p) == '\"')
     {
      int q = StringFind(doc, "\"", p + 1);
      if(q < 0)
         return "";
      return StringSubstr(doc, p + 1, q - p - 1);
     }
   int e = p;
   while(e < n)
     {
      ushort c = StringGetCharacter(doc, e);
      if(c == ',' || c == '}' || c == '\n' || c == '\r' || c == ' ')
         break;
      e++;
     }
   return StringSubstr(doc, p, e - p);
  }
//+------------------------------------------------------------------+
int Http(const string metodo, const string url, const string cuerpo, string &resp, const string token = "",
         const string ctype = "application/json")
  {
   char data[], res[];
   string rh = "";
   string hdr = "Content-Type: " + ctype + "\r\n";
   if(StringLen(token) > 0)
      hdr += "Authorization: Bearer " + token + "\r\n";
   if(StringLen(cuerpo) > 0)
     {
      StringToCharArray(cuerpo, data, 0, WHOLE_ARRAY, CP_UTF8);
      ArrayResize(data, ArraySize(data) - 1);
     }
   ResetLastError();
   int code = WebRequest(metodo, url, hdr, 10000, data, res, rh);
   if(code == -1)
     {
      int e = GetLastError();
      resp = "WebRequest error " + (string)e;
      if(e == 4014)
         resp += " (agrega las URL en Herramientas > Opciones > Asesores Expertos > Permitir WebRequest)";
      return -1;
     }
   resp = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
   return code;
  }
//+------------------------------------------------------------------+
bool Login()
  {
   if(GetTickCount64() < g_noIntentarHasta)
      return false;
   string r;
   if(StringLen(InpCodigo) > 0)
     {
      string cod = InpCodigo + InpCodigo2 + InpCodigo3 + InpCodigo4;
      StringReplace(cod, " ", "");
      int cc = Http("POST", "https://securetoken.googleapis.com/v1/token?key=" + InpApiKey,
                    "grant_type=refresh_token&refresh_token=" + cod, r, "", "application/x-www-form-urlencoded");
      if(cc != 200)
        {
         g_noIntentarHasta = GetTickCount64() + 30000;
         g_estado = "Código de conexión no válido: " + ((cc == -1) ? r : JsonStr(r, "message")) + " (copia uno nuevo en la app Signals)";
         return false;
        }
      g_token = JsonStr(r, "id_token");
      g_uid = JsonStr(r, "user_id");
      g_tokenMs = GetTickCount64();
      return(StringLen(g_token) > 0);
     }
   string body = "{\"email\":\"" + Esc(InpEmail) + "\",\"password\":\"" + Esc(InpClave) + "\",\"returnSecureToken\":true}";
   int c = Http("POST", "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=" + InpApiKey, body, r);
   if(c != 200)
     {
      g_noIntentarHasta = GetTickCount64() + 30000;
      g_estado = "No pude iniciar sesión: " + ((c == -1) ? r : JsonStr(r, "message")) + " (revisa tu correo y contraseña del Journal)";
      return false;
     }
   g_token = JsonStr(r, "idToken");
   g_uid = JsonStr(r, "localId");
   g_tokenMs = GetTickCount64();
   return(StringLen(g_token) > 0);
  }
//+------------------------------------------------------------------+
bool TokenListo()
  {
   if(StringLen(g_token) > 0 && (GetTickCount64() - g_tokenMs) < 40 * 60 * 1000)
      return true;
   return Login();
  }
//+------------------------------------------------------------------+
//| Utilidades de trading                                            |
//+------------------------------------------------------------------+
string SimboloLocal(string base)
  {
   string s = base + InpSufijo;
   if(SymbolSelect(s, true))
      return s;
   if(SymbolSelect(base, true))
      return base;
   return "";
  }
//+------------------------------------------------------------------+
// posición de ESTA cuenta que es copia de la señal (por comentario)
ulong PosDeSenal(const string id)
  {
   string com = PFX + id;
   if(StringLen(com) > 31)
      com = StringSubstr(com, 0, 31);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      if(PositionGetString(POSITION_COMMENT) == com)
         return t;
     }
   return 0;
  }
//+------------------------------------------------------------------+
int CopiasAbiertas()
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t != 0 && PositionGetInteger(POSITION_MAGIC) == InpMagic)
         n++;
     }
   return n;
  }
//+------------------------------------------------------------------+
double AjustaLote(const string sym, double lot)
  {
   double mn = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(st <= 0)
      st = 0.01;
   lot = MathFloor(lot / st + 1e-9) * st;
   lot = MathMin(lot, MathMin(mx, InpLoteMax));
   if(lot < mn)
      lot = mn;
   return NormalizeDouble(lot, 2);
  }
//+------------------------------------------------------------------+
double CalculaLote(const string sym, double entrada, double sl, double loteSenal)
  {
   double lot = InpLoteFijo;
   switch(InpTipoLote)
     {
      case LOTE_FIJO:
         lot = InpLoteFijo;
         break;
      case LOTE_MULT:
         lot = loteSenal * InpMultiplic;
         break;
      case LOTE_BALANCE:
         lot = (InpBalanceProf > 0) ? loteSenal * AccountInfoDouble(ACCOUNT_BALANCE) / InpBalanceProf : InpLoteFijo;
         break;
      case LOTE_RIESGO:
        {
         double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
         double ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
         double dist = MathAbs(entrada - sl);
         if(tv <= 0 || ts <= 0 || dist <= 0)
            return 0;
         double riesgo = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiesgoPct / 100.0;
         lot = riesgo / (dist / ts * tv);
         break;
        }
     }
   if(lot <= 0)
      return 0;
   return AjustaLote(sym, lot);
  }
//+------------------------------------------------------------------+
bool LimiteDiarioAlcanzado()
  {
   if(InpPerdidaDiaPct <= 0)
      return false;
   MqlDateTime d;
   TimeToStruct(TimeCurrent(), d);
   if(d.day_of_year != g_diaRef)
     {
      g_diaRef = d.day_of_year;
      g_balDia = AccountInfoDouble(ACCOUNT_EQUITY);
     }
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   return (g_balDia > 0 && (g_balDia - eq) / g_balDia * 100.0 >= InpPerdidaDiaPct);
  }
//+------------------------------------------------------------------+
//| Verificación de la cuenta MT5 registrada                          |
//+------------------------------------------------------------------+
// devuelve los textos de un campo de tipo lista de Firestore
void ListaTextos(const string doc, const string key, string &out[])
  {
   ArrayResize(out, 0);
   int p = StringFind(doc, "\"" + key + "\":");
   if(p < 0)
      return;
   int pa = StringFind(doc, "arrayValue", p);
   if(pa < 0)
      return;
   int pv = StringFind(doc, "\"values\"", pa);
   int pe = StringFind(doc, "}", pa);
   if(pv < 0 || (pe >= 0 && pv > pe))
      return; // lista vacía
   int fin = StringFind(doc, "]", pv);
   if(fin < 0)
      return;
   p = pv;
   while(true)
     {
      p = StringFind(doc, "\"stringValue\":", p);
      if(p < 0 || p > fin)
         break;
      p = StringFind(doc, "\"", p + 14);
      if(p < 0)
         break;
      int q = StringFind(doc, "\"", p + 1);
      if(q < 0)
         break;
      int n = ArraySize(out);
      ArrayResize(out, n + 1);
      out[n] = StringSubstr(doc, p + 1, q - p - 1);
      p = q + 1;
     }
  }
//+------------------------------------------------------------------+
void VerificaCuenta()
  {
   g_verifMs = GetTickCount64();
   if(StringLen(g_uid) == 0)
     {
      g_cuentaOk = false;
      g_cuentaMsg = "no pude identificar tu usuario";
      return;
     }
   string base = "https://firestore.googleapis.com/v1/projects/" + InpProyecto + "/databases/(default)/documents";
   string r;
   int c = Http("GET", base + "/conexiones/" + g_uid, "", r, g_token);
   if(c == 404)
     {
      g_cuentaOk = false;
      g_cuentaMsg = "NO COPIO: registra tu número de cuenta MT5 en la app Copy Trading";
      return;
     }
   if(c != 200)
     {
      g_cuentaOk = false;
      g_cuentaMsg = (c == -1) ? r : "no pude verificar tu cuenta (HTTP " + (string)c + ")";
      return;
     }
   string reg = Campo(r, "cuenta");
   string actual = (string)AccountInfoInteger(ACCOUNT_LOGIN);
   g_cuentaOk = (reg == actual);
   if(!g_cuentaOk)
      g_cuentaMsg = "NO COPIO: esta cuenta (" + actual + ") no es la registrada (" + reg + "). Pide al profesor que la cambie.";
   else
      g_cuentaMsg = "cuenta verificada";
   // aviso de uso: guardar la cuenta con la que se conecta este EA
   string vistas[];
   ListaTextos(r, "cuentasVistas", vistas);
   bool esta = false;
   for(int i = 0; i < ArraySize(vistas); i++)
      if(vistas[i] == actual)
         esta = true;
   string vals = "";
   for(int i = 0; i < ArraySize(vistas); i++)
      vals += "{\"stringValue\":\"" + vistas[i] + "\"},";
   if(!esta)
      vals += "{\"stringValue\":\"" + actual + "\"},";
   if(StringLen(vals) > 0)
      vals = StringSubstr(vals, 0, StringLen(vals) - 1);
   string name = "projects/" + InpProyecto + "/databases/(default)/documents/conexiones/" + g_uid;
   string body = "{\"writes\":[{\"update\":{\"name\":\"" + name + "\",\"fields\":{" +
                 "\"ultimaCuenta\":{\"stringValue\":\"" + actual + "\"}," +
                 "\"ultimaVez\":{\"integerValue\":\"" + (string)((long)TimeGMT() * 1000) + "\"}," +
                 "\"cuentasVistas\":{\"arrayValue\":{\"values\":[" + vals + "]}}}}," +
                 "\"updateMask\":{\"fieldPaths\":[\"ultimaCuenta\",\"ultimaVez\",\"cuentasVistas\"]}}]}";
   string r2;
   Http("POST", base + ":commit", body, r2, g_token);
  }

//+------------------------------------------------------------------+
//| Suscripción al Copy: mensualidad vigente y sin cobros vencidos   |
//+------------------------------------------------------------------+
// "2027-01-17T05:00:00.123Z" -> datetime (GMT)
datetime FechaFs(string s)
  {
   if(StringLen(s) < 19)
      return 0;
   s = StringSubstr(s, 0, 19);
   StringReplace(s, "T", " ");
   StringReplace(s, "-", ".");
   return StringToTime(s);
  }
//+------------------------------------------------------------------+
void VerificaCopy()
  {
   if(StringLen(g_uid) == 0)
      return;
   string base = "https://firestore.googleapis.com/v1/projects/" + InpProyecto + "/databases/(default)/documents";
   string r;
   int c = Http("GET", base + "/copy_cuentas/" + g_uid, "", r, g_token);
   if(c == 404)
     {
      g_copyOk = false;
      g_copyMsg = "NO COPIO: activa tu suscripción al Copy (20 USD/mes) en la app Copy Trading";
      return;
     }
   if(c != 200)
     {
      // sin conexión: se mantiene el último estado conocido
      if(g_copyMsg == "verificando tu suscripción…")
         g_copyMsg = "no pude verificar tu suscripción (HTTP " + (string)c + ")";
      return;
     }
   datetime vence = FechaFs(Campo(r, "vence"));
   bool pausado = (Campo(r, "pausado") == "true");
   if(pausado)
     {
      g_copyOk = false;
      g_copyMsg = "COPIA PAUSADA: tienes un cobro semanal pendiente. Págalo en la app Copy Trading.";
     }
   else if(vence == 0 || vence < TimeGMT())
     {
      g_copyOk = false;
      g_copyMsg = "NO COPIO: tu suscripción al Copy venció. Renuévala en la app Copy Trading.";
     }
   else
     {
      g_copyOk = true;
      g_copyMsg = "suscripción al día hasta " + TimeToString(vence - 5 * 3600, TIME_DATE);
     }
  }
//+------------------------------------------------------------------+
//| Reporte semanal: ganancia de la cuenta desde el lunes (hora Col.)|
//| Los depósitos y retiros NO cuentan como ganancia.                |
//+------------------------------------------------------------------+
string Num(const double v)
  {
   return DoubleToString(v, 2);
  }
string IsoGMT(const datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   return StringFormat("%04d-%02d-%02dT%02d:%02d:%02dZ", d.year, d.mon, d.day, d.hour, d.min, d.sec);
  }
// resultado de la cuenta entre dos fechas (GMT): trading, depósitos/retiros y otros
void Periodo(const datetime desdeGmt, const datetime hastaGmt, const long off,
             double &trading, double &mov, double &otros, int &ops)
  {
   trading = 0; mov = 0; otros = 0; ops = 0;
   if(!HistorySelect((datetime)((long)desdeGmt + off), (datetime)((long)hastaGmt + off)))
      return;
   int n = HistoryDealsTotal();
   for(int i = 0; i < n; i++)
     {
      ulong tk = HistoryDealGetTicket(i);
      if(tk == 0)
         continue;
      long t = (long)HistoryDealGetInteger(tk, DEAL_TIME) - off;   // a GMT
      if(t < (long)desdeGmt || t >= (long)hastaGmt)
         continue;
      long tipo = HistoryDealGetInteger(tk, DEAL_TYPE);
      double v = HistoryDealGetDouble(tk, DEAL_PROFIT) + HistoryDealGetDouble(tk, DEAL_SWAP) +
                 HistoryDealGetDouble(tk, DEAL_COMMISSION) + HistoryDealGetDouble(tk, DEAL_FEE);
      if(tipo == DEAL_TYPE_BUY || tipo == DEAL_TYPE_SELL)
        {
         trading += v;
         if(HistoryDealGetInteger(tk, DEAL_ENTRY) != DEAL_ENTRY_IN)
            ops++;
        }
      else if(tipo == DEAL_TYPE_BALANCE)
         mov += v;                                            // depósitos (+) y retiros (-)
      else if(tipo == DEAL_TYPE_COMMISSION || tipo == DEAL_TYPE_COMMISSION_DAILY || tipo == DEAL_TYPE_COMMISSION_MONTHLY ||
              tipo == DEAL_TYPE_CHARGE || tipo == DEAL_TYPE_INTEREST)
         trading += v;                                        // costos del trading
      else
         otros += v;                                          // créditos, bonos, correcciones
     }
  }
string FechaTxt(const datetime t)
  {
   string s = TimeToString(t, TIME_DATE);                    // "2026.12.11"
   StringReplace(s, ".", "-");
   return s;
  }
//+------------------------------------------------------------------+
//| Reporte semanal. La semana de cobro va de viernes 2:00 p.m. a    |
//| viernes 2:00 p.m. (hora Colombia). Envía la semana en curso y la |
//| anterior completa (por si el último reporte llegó tarde).        |
//+------------------------------------------------------------------+
void ReporteSemana()
  {
   g_reporteMs = GetTickCount64();
   if(StringLen(g_uid) == 0)
      return;
   datetime gmt = TimeGMT();
   datetime col = gmt - 5 * 3600;
   MqlDateTime d;
   TimeToStruct(col, d);
   int atras = (d.day_of_week + 2) % 7;                      // días desde el viernes
   datetime iniCol = col - (d.hour * 3600 + d.min * 60 + d.sec) - atras * 86400 + 14 * 3600;
   if(iniCol > col)
      iniCol -= 7 * 86400;
   datetime iniGmt = iniCol + 5 * 3600, prevGmt = iniGmt - 7 * 86400;
   long off = (long)TimeTradeServer() - (long)gmt;
   double tr, mv, ot, trP, mvP, otP;
   int ops, opsP;
   Periodo(iniGmt, gmt + 3600, off, tr, mv, ot, ops);
   Periodo(prevGmt, iniGmt, off, trP, mvP, otP, opsP);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   double balIni = bal - tr - mv - ot;                        // capital al empezar la semana
   double balIniP = balIni - trP - mvP - otP;
   string semana = FechaTxt(iniCol), semanaP = FechaTxt(iniCol - 7 * 86400);
   g_semanaTxt = "desde el viernes " + semana + " 2pm: " + (tr >= 0 ? "+" : "") + Num(tr) + " " + AccountInfoString(ACCOUNT_CURRENCY);
   string name = "projects/" + InpProyecto + "/databases/(default)/documents/copy_reportes/" + g_uid;
   string body = "{\"writes\":[{\"update\":{\"name\":\"" + name + "\",\"fields\":{" +
                 "\"semana\":{\"stringValue\":\"" + semana + "\"}," +
                 "\"cuenta\":{\"stringValue\":\"" + (string)AccountInfoInteger(ACCOUNT_LOGIN) + "\"}," +
                 "\"moneda\":{\"stringValue\":\"" + Esc(AccountInfoString(ACCOUNT_CURRENCY)) + "\"}," +
                 "\"bal_inicio\":{\"doubleValue\":" + Num(balIni) + "}," +
                 "\"balance\":{\"doubleValue\":" + Num(bal) + "}," +
                 "\"equity\":{\"doubleValue\":" + Num(eq) + "}," +
                 "\"pnl\":{\"doubleValue\":" + Num(tr) + "}," +
                 "\"movimientos\":{\"doubleValue\":" + Num(mv) + "}," +
                 "\"otros\":{\"doubleValue\":" + Num(ot) + "}," +
                 "\"ops\":{\"integerValue\":\"" + (string)ops + "\"}," +
                 "\"semana_prev\":{\"stringValue\":\"" + semanaP + "\"}," +
                 "\"bal_inicio_prev\":{\"doubleValue\":" + Num(balIniP) + "}," +
                 "\"balance_prev\":{\"doubleValue\":" + Num(balIni) + "}," +
                 "\"pnl_prev\":{\"doubleValue\":" + Num(trP) + "}," +
                 "\"movimientos_prev\":{\"doubleValue\":" + Num(mvP) + "}," +
                 "\"t\":{\"timestampValue\":\"" + IsoGMT(gmt) + "\"}}}," +
                 "\"updateMask\":{\"fieldPaths\":[\"semana\",\"cuenta\",\"moneda\",\"bal_inicio\",\"balance\",\"equity\",\"pnl\",\"movimientos\",\"otros\",\"ops\"," +
                 "\"semana_prev\",\"bal_inicio_prev\",\"balance_prev\",\"pnl_prev\",\"movimientos_prev\",\"t\"]}}]}";
   string r;
   string base = "https://firestore.googleapis.com/v1/projects/" + InpProyecto + "/databases/(default)/documents";
   int c = Http("POST", base + ":commit", body, r, g_token);
   if(c != 200)
      Print("JGTA_Seguidor: no pude enviar el reporte semanal (HTTP ", c, ") ", StringSubstr(r, 0, 200));
  }
//+------------------------------------------------------------------+
//| Procesar una señal                                               |
//+------------------------------------------------------------------+
void Marca(const string id)
  {
   GlobalVariableSet(GV + id, (double)TimeCurrent());
  }
//+------------------------------------------------------------------+
void ProcesaSenal(const string id, const string doc)
  {
   string estado = Campo(doc, "estado");
   ulong pos = PosDeSenal(id);

   // ---- cierre ----
   if(estado != "abierta")
     {
      if(pos > 0 && InpCerrarConSenal && PositionSelectByTicket(pos))
        {
         if(trade.PositionClose(pos))
           {
            g_cerradas++;
            g_estado = "copia cerrada (señal " + estado + ")";
           }
         else
            g_estado = "No pude cerrar la copia: " + trade.ResultRetcodeDescription();
        }
      return;
     }

   // ---- apertura ----
   if(pos > 0)
      return; // ya copiada
   if(GlobalVariableCheck(GV + id))
      return; // ya la procesé (copiada y cerrada, u omitida)
   if(!g_cuentaOk)
     {
      g_estado = g_cuentaMsg;
      return;
     }
   if(!g_copyOk)
     {
      g_estado = g_copyMsg;
      return;
     }

   long   tMs = (long)StringToInteger(Campo(doc, "t"));
   string simb = Campo(doc, "simbolo");
   string lado = Campo(doc, "lado");
   double ent = StringToDouble(Campo(doc, "entrada"));
   double sl  = StringToDouble(Campo(doc, "sl"));
   double tp  = StringToDouble(Campo(doc, "tp"));
   double lSenal = StringToDouble(Campo(doc, "lote"));

   if(StringLen(InpFiltroSimbolo) > 0)
     {
      string a = simb, b = InpFiltroSimbolo;
      StringToUpper(a);
      StringToUpper(b);
      if(StringFind(a, b) < 0)
        {
         Marca(id);
         return;
        }
     }
   // solo señales posteriores al arranque del EA y recientes
   long ahoraMs = (long)TimeGMT() * 1000;
   if(tMs < (long)g_inicio * 1000 || (ahoraMs - tMs) > (long)InpMaxEdadSeg * 1000)
     {
      Marca(id);
      g_omitidas++;
      return;
     }
   if(ent <= 0 || sl <= 0 || tp <= 0 || (lado != "buy" && lado != "sell"))
     {
      Marca(id);
      return;
     }
   if(LimiteDiarioAlcanzado())
     {
      g_estado = "límite de pérdida diaria alcanzado: no copio más hoy";
      return;
     }
   if(CopiasAbiertas() >= InpMaxPosiciones)
     {
      g_estado = "máximo de copias abiertas (" + (string)InpMaxPosiciones + ")";
      return;
     }
   string sym = SimboloLocal(simb);
   if(sym == "")
     {
      Marca(id);
      g_omitidas++;
      g_estado = "tu broker no tiene el símbolo " + simb + InpSufijo + " (revisa 'Sufijo')";
      return;
     }
   MqlTick tk;
   if(!SymbolInfoTick(sym, tk))
      return;
   bool buy = (lado == "buy");
   double px = buy ? tk.ask : tk.bid;
   if(MathAbs(px - ent) > InpMaxDesliz)
     {
      Marca(id);
      g_omitidas++;
      g_estado = "señal omitida: el precio (" + DoubleToString(px, 2) + ") ya se alejó de la entrada (" + DoubleToString(ent, 2) + ")";
      return;
     }
   // SL y TP deben seguir siendo válidos respecto al precio actual
   if((buy && (sl >= px || tp <= px)) || (!buy && (sl <= px || tp >= px)))
     {
      Marca(id);
      g_omitidas++;
      g_estado = "señal omitida: SL/TP ya no son válidos con el precio actual";
      return;
     }
   double lot = CalculaLote(sym, px, sl, lSenal);
   if(lot <= 0)
     {
      Marca(id);
      g_estado = "no pude calcular el lote";
      return;
     }
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   string com = PFX + id;
   if(StringLen(com) > 31)
      com = StringSubstr(com, 0, 31);
   bool ok = buy ? trade.Buy(lot, sym, 0, NormalizeDouble(sl, dg), NormalizeDouble(tp, dg), com)
                 : trade.Sell(lot, sym, 0, NormalizeDouble(sl, dg), NormalizeDouble(tp, dg), com);
   Marca(id); // se marca aunque falle: no se reintenta una señal vieja
   if(ok)
     {
      g_copiadas++;
      g_estado = "copiada: " + lado + " " + sym + " " + DoubleToString(lot, 2) + " lotes";
     }
   else
      g_estado = "No pude abrir la copia: " + trade.ResultRetcodeDescription();
  }
//+------------------------------------------------------------------+
void OnTimer()
  {
   if(!TokenListo())
     {
      Panel();
      return;
     }
   ulong ahoraV = GetTickCount64();
   if(g_verifMs == 0 || ahoraV - g_verifMs > (g_cuentaOk && g_copyOk ? 300000 : 30000))
     {
      VerificaCuenta();
      VerificaCopy();
     }
   if(g_reporteMs == 0 || ahoraV - g_reporteMs > 300000)
      ReporteSemana();
   string url = "https://firestore.googleapis.com/v1/projects/" + InpProyecto +
                "/databases/(default)/documents/senales?pageSize=30&orderBy=t%20desc";
   string r;
   int c = Http("GET", url, "", r, g_token);
   if(c == 401)
     {
      g_token = "";
      return;
     }
   if(c == 403)
     {
      g_estado = "Sin permiso (403): tu usuario del Journal debe estar ACTIVO. Pídele al profesor que te apruebe.";
      Panel();
      return;
     }
   if(c != 200)
     {
      g_estado = (c == -1) ? r : "Error al leer señales (HTTP " + (string)c + ")";
      Panel();
      return;
     }
   const string K = "/documents/senales/";
   int p = StringFind(r, K);

   while(p >= 0)
     {
      int ini = p + StringLen(K);
      int q = StringFind(r, "\"", ini);
      if(q < 0)
         break;
      string id = StringSubstr(r, ini, q - ini);
      int sig = StringFind(r, K, q);
      string doc = (sig < 0) ? StringSubstr(r, q) : StringSubstr(r, q, sig - q);
      ProcesaSenal(id, doc);
      p = sig;
     }
   if(!g_cuentaOk)
      g_estado = g_cuentaMsg;
   else if(!g_copyOk)
      g_estado = g_copyMsg;
   else if(g_estado == "iniciando…" || StringFind(g_estado, "No pude iniciar") == 0 || StringFind(g_estado, "NO COPIO") == 0)
      g_estado = "conectado · esperando señales";
   Panel();
  }
//+------------------------------------------------------------------+
