//+------------------------------------------------------------------+
//|  JGTA_Senales.mq5  ·  Publica tus operaciones como señales       |
//|  Gold Trading Academy                                            |
//|                                                                  |
//|  Cada posición que abras en ESTA cuenta se publica sola en la    |
//|  pestaña "Copy Trading" del Journal (entrada, SL, TP, lote) y    |
//|  cuando la cierras, la señal se marca como cerrada con el precio |
//|  de cierre. No hace trading: solo lee posiciones y escribe en    |
//|  Firebase por HTTPS.                                             |
//|                                                                  |
//|  Es independiente de JGTA_Copier. Pueden correr los dos a la vez.|
//+------------------------------------------------------------------+
#property copyright "Gold Trading Academy"
#property version   "1.02"
#property description "Publica automáticamente las operaciones como señales en el Journal"

input group "=== Firebase (usa la cuenta BOT, no la de admin) ==="
input string InpApiKey   = "AIzaSyCXmGNXBVFolxqdeRvTVFg-_6iw-NnDCHc"; // API key de Firebase
input string InpProyecto = "journal-trading-61c9d";                    // ID del proyecto
input string InpEmail    = "";                                         // Correo de la cuenta bot
input string InpClave    = "";                                         // Contraseña de la cuenta bot

input group "=== Qué publicar ==="
input string InpFiltroSimbolo = "XAU";   // Solo símbolos que contengan este texto (vacío = todos)
input string InpQuitarSufijo  = "";      // Sufijo a quitar del símbolo al publicar (ej: m)
input bool   InpSoloNuevas    = true;    // Ignorar posiciones abiertas antes de iniciar el EA
input bool   InpPublicarCierre = true;   // Marcar la señal como cerrada al cerrar la posición
input string InpNota          = "Señal automática MT5"; // Nota que verán los alumnos
input int    InpTimerSeg      = 2;       // Revisión cada X segundos

string   g_estado    = "";
string   g_token     = "";
ulong    g_tokenMs   = 0;
ulong    g_noIntentarHasta = 0;
datetime g_inicio    = 0;
int      g_publicadas = 0;
int      g_cerradas   = 0;

const string PREFIJO = "JGTA_SIG_";

//+------------------------------------------------------------------+
int OnInit()
  {
   if(StringLen(InpEmail) == 0 || StringLen(InpClave) == 0)
     {
      Alert("JGTA_Senales: escribe el correo y la contraseña de la cuenta bot en las Entradas del EA.");
      return(INIT_PARAMETERS_INCORRECT);
     }
   g_inicio = TimeCurrent();
   g_noIntentarHasta = 0;            // al cambiar parametros MT5 conserva las globales: empezar de cero
   g_token = "";
   EventSetTimer(MathMax(1, InpTimerSeg));
   g_estado = "iniciando…";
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
   Comment("JGTA Señales  |  publicando al Journal",
           "\nCuenta: ", AccountInfoInteger(ACCOUNT_LOGIN),
           "\nPublicadas: ", g_publicadas, "   Cerradas: ", g_cerradas,
           "\nEstado: ", g_estado);
  }
//+------------------------------------------------------------------+
//| Utilidades JSON / HTTP                                           |
//+------------------------------------------------------------------+
string Esc(string s)
  {
   StringReplace(s, "\\", "\\\\");
   StringReplace(s, "\"", "\\\"");
   StringReplace(s, "\r", " ");
   StringReplace(s, "\n", " ");
   StringReplace(s, "\t", " ");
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
// devuelve el código HTTP, o -1 si WebRequest falló (resp trae el motivo)
int Http(const string metodo, const string url, const string cuerpo, string &resp,
         const string token = "", const string extra = "")
  {
   char data[], res[];
   string rh = "";
   string hdr = "Content-Type: application/json\r\n";
   if(StringLen(token) > 0)
      hdr += "Authorization: Bearer " + token + "\r\n";
   hdr += extra;
   if(StringLen(cuerpo) > 0)
     {
      StringToCharArray(cuerpo, data, 0, WHOLE_ARRAY, CP_UTF8);
      ArrayResize(data, ArraySize(data) - 1); // quitar el cero final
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
     {
      if(StringFind(g_estado, "No pude iniciar") != 0)
         g_estado = "esperando para volver a iniciar sesión (" + (string)((g_noIntentarHasta - GetTickCount64()) / 60000 + 1) + " min)";
      return false;
     }
   string r;
   string body = "{\"email\":\"" + Esc(InpEmail) + "\",\"password\":\"" + Esc(InpClave) + "\",\"returnSecureToken\":true}";
   int c = Http("POST", "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=" + InpApiKey, body, r);
   if(c != 200)
     {
      string m = (c == -1) ? r : JsonStr(r, "message");
      // no insistir: si Firebase frena los intentos, cada intento nuevo alarga el bloqueo
      ulong espera = 300000;                                   // 5 min (clave incorrecta, etc.)
      if(c == -1)
         espera = 60000;                                       // sin internet / WebRequest: 1 min
      if(StringFind(m, "TOO_MANY") >= 0)
         espera = 3600000;                                     // Firebase frenó: 1 hora
      g_noIntentarHasta = GetTickCount64() + espera;
      g_estado = "No pude iniciar sesión: " + m + " · reintento en " + (string)(espera / 60000) + " min";
      return false;
     }
   g_token = JsonStr(r, "idToken");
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
string BaseDocs()
  {
   return "https://firestore.googleapis.com/v1/projects/" + InpProyecto + "/databases/(default)/documents/senales";
  }
//+------------------------------------------------------------------+
string IdDoc(ulong ticket)
  {
   return "mt5_" + (string)AccountInfoInteger(ACCOUNT_LOGIN) + "_" + (string)ticket;
  }
//+------------------------------------------------------------------+
string SimboloLimpio(string s)
  {
   if(StringLen(InpQuitarSufijo) > 0)
     {
      int n = StringLen(s), k = StringLen(InpQuitarSufijo);
      if(n > k && StringSubstr(s, n - k) == InpQuitarSufijo)
         s = StringSubstr(s, 0, n - k);
     }
   StringToUpper(s);
   return s;
  }
//+------------------------------------------------------------------+
//| Publicar una señal nueva (la posición ya está seleccionada)      |
//+------------------------------------------------------------------+
bool Publica(ulong ticket)
  {
   string sym = PositionGetString(POSITION_SYMBOL);
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   string lado = ((int)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? "buy" : "sell";
   double ent = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl  = PositionGetDouble(POSITION_SL);
   double tp  = PositionGetDouble(POSITION_TP);
   double vol = PositionGetDouble(POSITION_VOLUME);
   long   ms  = (long)TimeGMT() * 1000;
   string nota = InpNota;

   string f = "{\"fields\":{"
              "\"simbolo\":{\"stringValue\":\"" + Esc(SimboloLimpio(sym)) + "\"},"
              "\"lado\":{\"stringValue\":\"" + lado + "\"},"
              "\"entrada\":{\"doubleValue\":" + DoubleToString(ent, dg) + "},"
              "\"sl\":{\"doubleValue\":" + DoubleToString(sl, dg) + "},"
              "\"tp\":{\"doubleValue\":" + DoubleToString(tp, dg) + "},"
              "\"lote\":{\"doubleValue\":" + DoubleToString(vol, 2) + "},"
              "\"estado\":{\"stringValue\":\"abierta\"},"
              "\"t\":{\"integerValue\":\"" + (string)ms + "\"},"
              "\"origen\":{\"stringValue\":\"mt5\"}";
   if(StringLen(nota) > 0)
      f += ",\"nota\":{\"stringValue\":\"" + Esc(nota) + "\"}";
   f += "}}";

   string r;
   int c = Http("POST", BaseDocs() + "?documentId=" + IdDoc(ticket), f, r, g_token);
   if(c == 200 || c == 409) // 409 = ya existía (reinicio del EA)
      return true;
   if(c == 401)
      g_token = "";
   g_estado = (c == -1) ? r : "Error al publicar (HTTP " + (string)c + "): " + JsonStr(r, "message");
   if(c == 403)
      g_estado = "Firestore rechazó la escritura (403): revisa la regla de 'senales' para el bot";
   return false;
  }
//+------------------------------------------------------------------+
//| Cierre: precio y hora del último deal de salida                  |
//+------------------------------------------------------------------+
bool DatosCierre(ulong ticket, double &precio, long &ms, int &dg)
  {
   if(!HistorySelectByPosition(ticket))
      return false;
   int n = HistoryDealsTotal();
   for(int i = n - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      long en = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en == DEAL_ENTRY_OUT || en == DEAL_ENTRY_OUT_BY || en == DEAL_ENTRY_INOUT)
        {
         precio = HistoryDealGetDouble(d, DEAL_PRICE);
         ms = (long)HistoryDealGetInteger(d, DEAL_TIME) * 1000;
         dg = (int)SymbolInfoInteger(HistoryDealGetString(d, DEAL_SYMBOL), SYMBOL_DIGITS);
         return true;
        }
     }
   return false;
  }
//+------------------------------------------------------------------+
// 1 = hecho (o ya no hay nada que hacer), 0 = reintentar luego
int CierraSenal(ulong ticket)
  {
   double precio = 0;
   long ms = 0;
   int dg = 2;
   if(!DatosCierre(ticket, precio, ms, dg))
      return 0;
   string f = "{\"fields\":{"
              "\"estado\":{\"stringValue\":\"cerrada\"},"
              "\"cerrada\":{\"integerValue\":\"" + (string)ms + "\"},"
              "\"cierre\":{\"doubleValue\":" + DoubleToString(precio, dg) + "}}}";
   string url = BaseDocs() + "/" + IdDoc(ticket) +
                "?updateMask.fieldPaths=estado&updateMask.fieldPaths=cerrada&updateMask.fieldPaths=cierre";
   string r;
   int c = Http("PATCH", url, f, r, g_token);
   if(c == -1 || c == 405) // por si el terminal no admite PATCH: POST con override
      c = Http("POST", url, f, r, g_token, "X-HTTP-Method-Override: PATCH\r\n");
   if(c == 200)
      return 1;
   if(c == 404)
      return 1; // la señal ya no existe (la borró el admin): nada que cerrar
   if(c == 401)
      g_token = "";
   g_estado = (c == -1) ? r : "Error al cerrar (HTTP " + (string)c + "): " + JsonStr(r, "message");
   return 0;
  }
//+------------------------------------------------------------------+
void OnTimer()
  {
   // ¿hay algo que hacer?
   int nPos = PositionsTotal();
   int nGv  = GlobalVariablesTotal();
   if(nPos == 0 && nGv == 0)
     {
      g_estado = "esperando operaciones";
      Panel();
      return;
     }
   if(!TokenListo())
     {
      Panel();
      return;
     }

   // 1) cierres: señales publicadas cuya posición ya no existe
   if(InpPublicarCierre)
     {
      for(int i = GlobalVariablesTotal() - 1; i >= 0; i--)
        {
         string nombre = GlobalVariableName(i);
         if(StringFind(nombre, PREFIJO) != 0)
            continue;
         ulong tk = (ulong)StringToInteger(StringSubstr(nombre, StringLen(PREFIJO)));
         if(tk == 0 || PositionSelectByTicket(tk))
            continue; // sigue abierta
         int ok = CierraSenal(tk);
         if(ok == 1)
           {
            GlobalVariableDel(nombre);
            g_cerradas++;
            g_estado = "señal cerrada (ticket " + (string)tk + ")";
           }
         else
           {
            double intentos = GlobalVariableGet(nombre) + 1;
            if(intentos > 20) // ~40 s sin lograrlo: rendirse
               GlobalVariableDel(nombre);
            else
               GlobalVariableSet(nombre, intentos);
           }
        }
     }

   if(g_estado == "iniciando…")
      g_estado = "conectado · esperando operaciones";

   // 2) nuevas posiciones
   for(int i = 0; i < PositionsTotal(); i++)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      string nombre = PREFIJO + (string)t;
      if(GlobalVariableCheck(nombre))
         continue; // ya publicada
      if(StringFind(PositionGetString(POSITION_COMMENT), "JGTA:") == 0)
         continue; // es una copia de JGTA_Copier, no una idea propia
      string sym = PositionGetString(POSITION_SYMBOL);
      if(StringLen(InpFiltroSimbolo) > 0)
        {
         string a = sym, b = InpFiltroSimbolo;
         StringToUpper(a);
         StringToUpper(b);
         if(StringFind(a, b) < 0)
            continue;
        }
      if(InpSoloNuevas && (datetime)PositionGetInteger(POSITION_TIME) < g_inicio)
         continue;
      if(PositionGetDouble(POSITION_SL) <= 0 || PositionGetDouble(POSITION_TP) <= 0)
        {
         g_estado = "esperando que pongas SL y TP en la posición " + (string)t;
         continue; // la señal necesita SL y TP
        }
      if(Publica(t))
        {
         GlobalVariableSet(nombre, 1);
         g_publicadas++;
         g_estado = "señal publicada (ticket " + (string)t + ")";
        }
     }
   Panel();
  }
//+------------------------------------------------------------------+
