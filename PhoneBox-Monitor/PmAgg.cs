#pragma warning disable 618
// PhoneBox Monitor - agregador de frames (C# 5, compatible con Windows PowerShell 5.1)
// Lee el CSV de PresentMon, calcula FPS por cadena de intercambio (swap chain) y envia el resultado a PhoneBox.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public class PmAgg
{
    class Chain
    {
        public string App;
        public string Id;
        public List<double> Ms = new List<double>();   // duracion de cada frame (ms), orden cronologico
        public long Arrive;                            // ultima linea recibida (ticks de reloj local)
        public long Total;
        public double Fps;                             // calculado en cada Snapshot
        public int N;
        public double WinMs;
    }

    // Programas del sistema que dibujan a ritmo irregular y no son "lo que estas usando"
    static readonly HashSet<string> Noise = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "explorer.exe", "SearchHost.exe", "SearchApp.exe", "ShellExperienceHost.exe", "StartMenuExperienceHost.exe",
        "TextInputHost.exe", "LockApp.exe", "Widgets.exe", "WidgetService.exe", "GameBarFTServer.exe", "GameBar.exe",
        "NVIDIA Overlay.exe", "NVIDIA Share.exe", "GameOverlayUI.exe", "steamwebhelper.exe", "SystemSettings.exe",
        "csrss.exe", "RuntimeBroker.exe", "taskmgr.exe", "PresentMon.exe"
    };

    readonly Dictionary<string, Chain> chains = new Dictionary<string, Chain>(StringComparer.OrdinalIgnoreCase);
    readonly object gate = new object();
    readonly List<int> hist = new List<int>();
    int iApp = -1, iMs = -1, iSc = -1;
    long lines;
    long lastLineAt;
    string lastMain = "";
    long mainSince;
    string pending = "";
    int pendingCount;
    double hzCache; long hzAt;
    Process proc;
    Timer timer;
    int busy;

    public string LastError = "";
    public string PushUrl = "";
    public volatile bool LastPushOk;
    public string PushError = "";
    public long FakeNow = -1;          // solo para pruebas
    public double MinFps = 10;         // por debajo de esto un programa no cuenta como "en uso"
    public double AliveSec = 3.0;      // sin frames durante este tiempo = el programa ya no dibuja
    public long Lines { get { return lines; } }
    public bool Running { get { return proc != null && !proc.HasExited; } }

    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    struct DEVMODE
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency, dmICMMethod,
                   dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }
    [DllImport("user32.dll", CharSet = CharSet.Ansi)] static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);

    long Now() { return FakeNow >= 0 ? FakeNow : Stopwatch.GetTimestamp(); }
    double Secs(long ticks) { return (double)ticks / Stopwatch.Frequency; }
    static long UnixMs() { return (long)(DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalMilliseconds; }

    // ------------------------------------------------------------------ PresentMon
    public bool Start(string exe)
    {
        try
        {
            var psi = new ProcessStartInfo(exe, "--output_stdout --no_console_stats --stop_existing_session --session_name PhoneBoxMonitor");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            proc = new Process();
            proc.StartInfo = psi;
            proc.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) { OnLine(e.Data); };
            proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (!string.IsNullOrEmpty(e.Data)) LastError = e.Data; };
            proc.Start();
            proc.BeginOutputReadLine();
            proc.BeginErrorReadLine();
            iApp = iMs = iSc = -1;
            return true;
        }
        catch (Exception ex) { LastError = ex.Message; return false; }
    }

    public void Stop()
    {
        if (timer != null) { timer.Dispose(); timer = null; }
        try { if (proc != null && !proc.HasExited) proc.Kill(); } catch { }
    }

    // ------------------------------------------------------------------ entrada de datos
    public void OnLine(string line)
    {
        if (string.IsNullOrEmpty(line)) return;
        string[] p = line.Split(',');
        if (p[0].Trim() == "Application")
        {
            iApp = 0; iMs = -1; iSc = -1;
            for (int i = 0; i < p.Length; i++)
            {
                string h = p[i].Trim();
                if (h == "MsBetweenPresents") iMs = i;
                else if (iMs < 0 && h == "FrameTime") iMs = i;
                else if (h == "SwapChainAddress") iSc = i;
            }
            return;
        }
        if (iApp < 0 || iMs < 0 || p.Length <= iMs) return;
        double ms;
        if (!double.TryParse(p[iMs], NumberStyles.Float, CultureInfo.InvariantCulture, out ms) || ms <= 0) return;
        string app = p[iApp].Trim();
        if (app.Length == 0) return;
        string id = iSc >= 0 && p.Length > iSc ? p[iSc].Trim() : "";
        string key = app + "|" + id;
        long now = Now();
        lock (gate)
        {
            lines++;
            lastLineAt = now;
            Chain c;
            if (!chains.TryGetValue(key, out c)) { c = new Chain(); c.App = app; c.Id = id; chains[key] = c; }
            c.Arrive = now;
            c.Total++;
            if (ms > 2000) { c.Ms.Clear(); return; }   // pausa / alt-tab / carga: empezar de nuevo, sin contaminar medias
            c.Ms.Add(ms);
            if (c.Ms.Count > 20000) c.Ms.RemoveRange(0, 5000);
        }
    }

    // ------------------------------------------------------------------ calculo
    // FPS = frames que caben en el ultimo segundo "de juego" (tiempo reconstruido con los ms del CSV, no con la hora de llegada
    // de las lineas, que llegan a rafagas porque la tuberia de PresentMon va con buffer).
    static void Eval(Chain c)
    {
        double sum = 0; int n = 0;
        for (int i = c.Ms.Count - 1; i >= 0 && sum < 1000; i--) { if (n > 0 && sum + c.Ms[i] > 1050) break; sum += c.Ms[i]; n++; }   // un hueco antiguo no rebaja los FPS actuales
        c.N = n; c.WinMs = sum;
        c.Fps = (n >= 2 && sum > 0) ? 1000.0 * n / sum : (n == 1 && sum > 0 ? 1000.0 / sum : 0);
    }

    string Foreground()
    {
        try
        {
            uint pid;
            GetWindowThreadProcessId(GetForegroundWindow(), out pid);
            if (pid == 0) return "";
            return Process.GetProcessById((int)pid).ProcessName + ".exe";
        }
        catch { return ""; }
    }

    double Hz()
    {
        long t = Now();
        if (hzCache > 0 && Secs(t - hzAt) < 10) return hzCache;
        try
        {
            DEVMODE dm = new DEVMODE();
            dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
            if (EnumDisplaySettings(null, -1, ref dm)) { hzCache = dm.dmDisplayFrequency; hzAt = t; }
        }
        catch { }
        return hzCache;
    }

    static string Esc(string s) { return s.Replace("\\", "\\\\").Replace("\"", "\\\""); }
    static string F(double v, int dec) { return Math.Round(v, dec).ToString("0." + new string('#', dec), CultureInfo.InvariantCulture); }
    static double Pct(List<double> sorted, double q)
    {
        if (sorted.Count == 0) return 0;
        int idx = (int)Math.Ceiling(q * sorted.Count) - 1;
        if (idx < 0) idx = 0;
        if (idx >= sorted.Count) idx = sorted.Count - 1;
        return sorted[idx];
    }

    public string Debug()
    {
        long now = Now();
        var sb = new StringBuilder();
        lock (gate)
        {
            foreach (var kv in chains)
            {
                Chain c = kv.Value; Eval(c);
                sb.AppendFormat(CultureInfo.InvariantCulture, "{0,-28} cadena {1,-14} {2,7:0.0} FPS  frames={3,-6} ultimo hace {4:0.0}s{5}\n",
                    c.App, c.Id, c.Fps, c.Total, Secs(now - c.Arrive), Secs(now - c.Arrive) > AliveSec ? "  (inactivo)" : "");
            }
        }
        return sb.ToString();
    }

    public string Snapshot(string fg)
    {
        if (fg == null) fg = Foreground();
        long now = Now();
        lock (gate)
        {
            // mejor cadena viva de cada programa
            var best = new Dictionary<string, Chain>(StringComparer.OrdinalIgnoreCase);
            var dead = new List<string>();
            foreach (var kv in chains)
            {
                Chain c = kv.Value;
                if (Secs(now - c.Arrive) > 15) { dead.Add(kv.Key); continue; }
                if (Secs(now - c.Arrive) > AliveSec) continue;
                Eval(c);
                if (c.N < 2) continue;
                Chain b;
                if (!best.TryGetValue(c.App, out b) || c.Fps > b.Fps) best[c.App] = c;
            }
            foreach (string k in dead) chains.Remove(k);

            Chain dwm = null;
            var active = new List<Chain>();
            foreach (var kv in best)
            {
                if (string.Equals(kv.Key, "dwm.exe", StringComparison.OrdinalIgnoreCase)) { dwm = kv.Value; continue; }
                if (Noise.Contains(kv.Key)) continue;
                if (kv.Value.Fps >= MinFps) active.Add(kv.Value);
            }
            active.Sort(delegate(Chain a, Chain b) { return b.Fps.CompareTo(a.Fps); });

            // quien es el protagonista: el programa en primer plano si dibuja >= MinFps; si no, el que mas FPS tiene
            Chain target = null;
            foreach (Chain c in active) if (string.Equals(c.App, fg, StringComparison.OrdinalIgnoreCase)) { target = c; break; }
            if (target == null && active.Count > 0) target = active[0];

            // histeresis: no saltar de un programa a otro por un parpadeo
            Chain cur = null;
            foreach (Chain c in active) if (string.Equals(c.App, lastMain, StringComparison.OrdinalIgnoreCase)) { cur = c; break; }
            Chain main = null; bool desktop = false;
            if (target != null)
            {
                if (cur == null || cur == target) { main = target; pending = ""; pendingCount = 0; }
                else
                {
                    if (pending == target.App) pendingCount++; else { pending = target.App; pendingCount = 1; }
                    main = pendingCount >= 3 ? target : cur;
                    if (main == target) { pending = ""; pendingCount = 0; }
                }
            }
            else if (dwm != null && dwm.Fps >= 2) { main = dwm; desktop = true; }

            var sb = new StringBuilder();
            sb.Append("{\"t\":").Append(UnixMs());
            if (main == null)
            {
                // PresentMon no esta dando datos: avisarlo, no inventar un numero
                if (lines == 0 || Secs(now - lastLineAt) > 30)
                {
                    lastMain = ""; hist.Clear();
                    sb.Append(",\"on\":false,\"lines\":").Append(lines).Append("}");
                    return sb.ToString();
                }
                // nada esta dibujando de forma continua: FPS reales del escritorio (pueden ser 0 o 1)
                double rate = 0;
                foreach (Chain c in chains.Values)
                {
                    if (!string.Equals(c.App, "dwm.exe", StringComparison.OrdinalIgnoreCase)) continue;
                    if (Secs(now - c.Arrive) > 1.5) continue;
                    Eval(c);
                    if (c.Fps > rate) rate = c.Fps;
                }
                if (lastMain != "dwm.exe") { lastMain = "dwm.exe"; mainSince = UnixMs() / 1000; hist.Clear(); }
                int now_fps = (int)Math.Round(rate);
                hist.Add(now_fps); if (hist.Count > 120) hist.RemoveAt(0);
                int top = 0; foreach (int h in hist) if (h > top) top = h;
                sb.Append(",\"on\":true,\"idle\":false,\"desktop\":true,\"app\":\"dwm.exe\",\"fps\":").Append(now_fps);
                sb.Append(",\"hz\":").Append((int)Hz()).Append(",\"ft\":").Append(rate > 0 ? F(1000.0 / rate, 1) : "0");
                sb.Append(",\"avg\":0,\"low1\":0,\"low01\":0,\"max\":").Append(top);
                sb.Append(",\"since\":").Append(mainSince).Append(",\"hist\":[");
                for (int i = 0; i < hist.Count; i++) { if (i > 0) sb.Append(","); sb.Append(hist[i]); }
                sb.Append("],\"apps\":[],\"lines\":").Append(lines).Append("}");
                return sb.ToString();
            }
            if (main.App != lastMain)
            {
                lastMain = main.App; mainSince = UnixMs() / 1000; hist.Clear();
            }
            int fps = (int)Math.Round(main.Fps);
            hist.Add(fps); if (hist.Count > 120) hist.RemoveAt(0);

            // estadisticas del ultimo minuto de la cadena principal
            var win = new List<double>(main.Ms);
            double sum = 0; foreach (double x in win) sum += x;
            win.Sort();
            double p99 = Pct(win, 0.99), p999 = Pct(win, 0.999);
            int mx = 0; foreach (int h in hist) if (h > mx) mx = h;
            double ftNow = main.N > 0 ? main.WinMs / main.N : 0;

            sb.Append(",\"on\":true,\"idle\":false,\"desktop\":").Append(desktop ? "true" : "false");
            sb.Append(",\"app\":\"").Append(Esc(main.App)).Append("\",\"fps\":").Append(fps);
            sb.Append(",\"ft\":").Append(F(ftNow, 1));
            sb.Append(",\"avg\":").Append(!desktop && win.Count > 0 && sum > 0 ? F(1000.0 * win.Count / sum, 0) : "0");
            sb.Append(",\"low1\":").Append(!desktop && p99 > 0 ? F(1000.0 / p99, 0) : "0");
            sb.Append(",\"low01\":").Append(!desktop && p999 > 0 ? F(1000.0 / p999, 0) : "0");
            sb.Append(",\"max\":").Append(mx).Append(",\"since\":").Append(mainSince);
            sb.Append(",\"hist\":[");
            for (int i = 0; i < hist.Count; i++) { if (i > 0) sb.Append(","); sb.Append(hist[i]); }
            sb.Append("],\"apps\":[");
            bool first = true;
            foreach (Chain c in active)
            {
                if (string.Equals(c.App, main.App, StringComparison.OrdinalIgnoreCase)) continue;
                if (!first) sb.Append(","); first = false;
                sb.Append("{\"n\":\"").Append(Esc(c.App)).Append("\",\"fps\":").Append((int)Math.Round(c.Fps)).Append("}");
                if (sb.Length > 3500) break;
            }
            sb.Append("],\"lines\":").Append(lines).Append("}");
            return sb.ToString();
        }
    }

    // ------------------------------------------------------------------ envio a PhoneBox (cada segundo, hilo propio)
    public void StartPush(string url)
    {
        PushUrl = url;
        timer = new Timer(delegate(object s) { Tick(); }, null, 1000, 1000);
    }

    void Tick()
    {
        if (Interlocked.Exchange(ref busy, 1) == 1) return;
        try
        {
            string json = Snapshot(null);
            byte[] b = Encoding.UTF8.GetBytes(json);
            var req = (HttpWebRequest)WebRequest.Create(PushUrl);
            req.Method = "POST";
            req.Proxy = null;                 // evita la deteccion de proxy de Windows (a veces tarda segundos)
            req.ContentType = "application/json";
            req.Timeout = 1500; req.ReadWriteTimeout = 1500;
            req.ContentLength = b.Length;
            using (var s = req.GetRequestStream()) s.Write(b, 0, b.Length);
            using (var r = (HttpWebResponse)req.GetResponse()) { }
            LastPushOk = true;
        }
        catch (Exception ex) { LastPushOk = false; PushError = ex.Message; }
        finally { Interlocked.Exchange(ref busy, 0); }
    }
}
