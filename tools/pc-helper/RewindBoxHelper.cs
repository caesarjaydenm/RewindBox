// RewindBox PC Helper: starts a Steam game when the paired iPhone asks for it.
//
// It can do one thing, "steam://rungameid/<number>". It accepts requests from
// the home network only, signed with the pairing code. The code itself never
// travels over the network. See docs/ultimate/PC_HELPER.md.
//
// C# 5 only: it is compiled by the compiler that comes with Windows.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

static class Helper
{
    const string Alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // 32, no I O 0 1
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string RunName = "RewindBoxHelper";
    static readonly TimeSpan NonceLife = TimeSpan.FromSeconds(30);
    static readonly Dictionary<string, DateTime> Nonces = new Dictionary<string, DateTime>();
    static readonly SemaphoreSlim Slots = new SemaphoreSlim(16);

    static int port = 48710;
    static string folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RewindBoxHelper");
    static bool dryRun;
    static volatile string key = "";
    static Action<string> report = delegate { };

    [STAThread]
    static int Main(string[] args)
    {
        bool hidden = false, headless = false;
        string picture = null;
        for (int i = 0; i < args.Length; i++)
        {
            if (args[i] == "--hidden") hidden = true;
            // The rest is for the automated tests.
            else if (args[i] == "--headless") headless = true;
            else if (args[i] == "--dry-run") dryRun = true;
            else if (args[i] == "--folder" && i + 1 < args.Length) folder = args[++i];
            else if (args[i] == "--port" && i + 1 < args.Length) port = int.Parse(args[++i]);
            else if (args[i] == "--picture" && i + 1 < args.Length) picture = args[++i];
        }
        bool first;
        using (new Mutex(true, @"Local\RewindBoxHelper" + port, out first))
        {
            if (!first)
            {
                if (!headless)
                    MessageBox.Show("RewindBox PC Helper is already running. Look for its "
                        + "icon next to the clock.", "RewindBox PC Helper");
                return 1;
            }
            Directory.CreateDirectory(folder);
            LoadKey();
            TcpListener listener = new TcpListener(IPAddress.Any, port);
            try
            {
                listener.Start(32);
            }
            catch (SocketException error)
            {
                if (!headless)
                    MessageBox.Show("Port " + port + " is not available: " + error.Message,
                        "RewindBox PC Helper");
                return 2;
            }
            Thread accept = new Thread(delegate() { Accept(listener); });
            accept.IsBackground = true;
            accept.Start();
            if (headless) Thread.Sleep(Timeout.Infinite);
            Application.EnableVisualStyles();
            using (Window window = new Window())
            {
                if (picture != null)
                {
                    window.Show();
                    Application.DoEvents();
                    using (Bitmap bitmap = new Bitmap(window.Width, window.Height))
                    {
                        window.DrawToBitmap(bitmap, new Rectangle(Point.Empty, window.Size));
                        bitmap.Save(picture);
                    }
                    return 0;
                }
                report = window.Report;
                window.Start(hidden);
                Application.Run();
            }
        }
        return 0;
    }

    // ---- pairing code

    static string KeyFile { get { return Path.Combine(folder, "pairing-code.txt"); } }

    static void LoadKey()
    {
        string saved = File.Exists(KeyFile) ? File.ReadAllText(KeyFile).Trim() : "";
        if (Regex.IsMatch(saved, "^[" + Alphabet + "]{12}$")) key = saved;
        else NewKey();
    }

    static void NewKey()
    {
        byte[] random = Random(12);
        StringBuilder text = new StringBuilder();
        foreach (byte value in random) text.Append(Alphabet[value & 31]);
        File.WriteAllText(KeyFile, text.ToString());
        key = text.ToString();
    }

    static byte[] Random(int count)
    {
        byte[] bytes = new byte[count];
        using (RandomNumberGenerator random = RandomNumberGenerator.Create())
            random.GetBytes(bytes);
        return bytes;
    }

    static string Hex(byte[] bytes)
    {
        return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant();
    }

    static string Sign(string message)
    {
        using (HMACSHA256 hmac = new HMACSHA256(Encoding.ASCII.GetBytes(key)))
            return Hex(hmac.ComputeHash(Encoding.ASCII.GetBytes(message)));
    }

    static bool Same(string a, string b)
    {
        if (a.Length != b.Length) return false;
        int difference = 0;
        for (int i = 0; i < a.Length; i++) difference |= a[i] ^ b[i];
        return difference == 0;
    }

    /// Every challenge is valid once, for half a minute.
    static string NewNonce()
    {
        string nonce = Hex(Random(16));
        lock (Nonces)
        {
            DateTime now = DateTime.UtcNow;
            List<string> old = new List<string>();
            foreach (KeyValuePair<string, DateTime> pair in Nonces)
                if (pair.Value < now) old.Add(pair.Key);
            foreach (string name in old) Nonces.Remove(name);
            if (Nonces.Count > 500) Nonces.Clear();
            Nonces[nonce] = now + NonceLife;
        }
        return nonce;
    }

    static bool UseNonce(string nonce)
    {
        lock (Nonces)
        {
            DateTime until;
            return Nonces.TryGetValue(nonce, out until) && Nonces.Remove(nonce)
                && until >= DateTime.UtcNow;
        }
    }

    // ---- network

    static bool IsHome(IPAddress address)
    {
        byte[] b = address.GetAddressBytes();
        return b.Length == 4 && (b[0] == 10 || b[0] == 127
            || (b[0] == 172 && b[1] >= 16 && b[1] <= 31)
            || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254));
    }

    static void Accept(TcpListener listener)
    {
        while (true)
        {
            TcpClient client;
            try { client = listener.AcceptTcpClient(); }
            catch (SocketException) { Thread.Sleep(200); continue; }
            IPEndPoint remote = client.Client.RemoteEndPoint as IPEndPoint;
            if (remote == null || !IsHome(remote.Address) || !Slots.Wait(0))
            {
                client.Close();
                continue;
            }
            ThreadPool.QueueUserWorkItem(delegate
            {
                try { using (client) Serve(client); }
                catch (Exception) { /* a broken connection only ends itself */ }
                finally { Slots.Release(); }
            });
        }
    }

    static void Serve(TcpClient client)
    {
        client.ReceiveTimeout = 3000;
        client.SendTimeout = 3000;
        NetworkStream stream = client.GetStream();
        byte[] buffer = new byte[2048];
        int length = 0;
        string text = "";
        DateTime limit = DateTime.UtcNow.AddSeconds(4);
        while (text.IndexOf("\r\n\r\n", StringComparison.Ordinal) < 0)
        {
            if (length == buffer.Length || DateTime.UtcNow > limit) return;
            int read = stream.Read(buffer, length, buffer.Length - length);
            if (read == 0) return;
            length += read;
            text = Encoding.ASCII.GetString(buffer, 0, length);
        }
        Match hello = Regex.Match(text, @"^GET /hello\?n=([0-9a-f]{32}) HTTP/1\.1\r\n");
        Match launch = Regex.Match(text,
            @"^POST /launch\?id=([1-9][0-9]{0,19})&n=([0-9a-f]{32})&s=([0-9a-f]{64}) HTTP/1\.1\r\n");
        if (hello.Success)
        {
            string nonce = NewNonce();
            Reply(stream, 200, "{\"app\":\"rewindbox-helper\",\"version\":1,\"name\":\""
                + Regex.Replace(Environment.MachineName, "[^A-Za-z0-9_-]", "") + "\",\"nonce\":\""
                + nonce + "\",\"proof\":\""
                + Sign("hello|" + hello.Groups[1].Value + "|" + nonce) + "\"}");
        }
        else if (launch.Success)
        {
            string id = launch.Groups[1].Value, nonce = launch.Groups[2].Value;
            bool valid = Same(launch.Groups[3].Value, Sign("launch|" + nonce + "|" + id));
            if (!UseNonce(nonce) || !valid)
            {
                Reply(stream, 403, "{\"error\":\"code\"}");
                return;
            }
            string error = Launch(id);
            Reply(stream, error == null ? 200 : 500, error == null
                ? "{\"running\":" + (WaitForGame(id) ? "true" : "false") + "}"
                : "{\"error\":\"" + error + "\"}");
        }
        else Reply(stream, 404, "{\"error\":\"request\"}");
    }

    static void Reply(Stream stream, int status, string json)
    {
        byte[] body = Encoding.ASCII.GetBytes(json);
        byte[] head = Encoding.ASCII.GetBytes("HTTP/1.1 " + status
            + " -\r\nContent-Type: application/json\r\nContent-Length: " + body.Length
            + "\r\nConnection: close\r\n\r\n");
        stream.Write(head, 0, head.Length);
        stream.Write(body, 0, body.Length);
        stream.Flush();
    }

    // ---- Steam

    static object SteamValue(string name)
    {
        using (RegistryKey steam = Registry.CurrentUser.OpenSubKey(@"Software\Valve\Steam"))
            return steam == null ? null : steam.GetValue(name);
    }

    static string Launch(string id)
    {
        if (dryRun) return null;
        string steam = (SteamValue("SteamExe") as string ?? "").Replace('/', '\\');
        if (!File.Exists(steam)) return "steam";
        try
        {
            ProcessStartInfo start = new ProcessStartInfo(steam, "steam://rungameid/" + id);
            start.UseShellExecute = false;
            Process.Start(start).Dispose();
        }
        catch (Exception) { return "start"; }
        report("Last started: Steam game " + id + " at " + DateTime.Now.ToShortTimeString());
        return null;
    }

    /// Steam publishes the running game. Added non-Steam games have a longer
    /// number whose upper half is the one published.
    static bool WaitForGame(string id)
    {
        if (dryRun) return true;
        ulong number;
        if (!ulong.TryParse(id, out number)) return false;
        uint wanted = number > uint.MaxValue ? (uint)(number >> 32) : (uint)number;
        DateTime limit = DateTime.UtcNow.AddSeconds(12);
        while (DateTime.UtcNow < limit)
        {
            object running = SteamValue("RunningAppID");
            if (running is int && unchecked((uint)(int)running) == wanted) return true;
            Thread.Sleep(300);
        }
        return false;
    }

    // ---- window

    sealed class Window : Form
    {
        readonly Label code = new Label();
        readonly Label last = new Label();
        readonly NotifyIcon tray = new NotifyIcon();
        bool told;

        public Window()
        {
            Text = "RewindBox PC Helper";
            Font = new Font("Segoe UI", 10f);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(460, 330);
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.White;
            Put(new Label(), "Pairing code", 24, 20, 400, 24);
            code.Font = new Font("Consolas", 26f, FontStyle.Bold);
            Put(code, CodeText(), 18, 44, 430, 52);
            Put(new Label(), "On your iPhone, in RewindBox: Settings › Tools › RewindBox "
                + "Ultimate › Gaming PC. Enter this code once. Keep it to yourself.",
                24, 102, 412, 46);
            Put(new Label(), "Address of this PC: " + Address(), 24, 154, 412, 24);
            Put(last, "Ready. This window can be closed: the helper stays next to the clock.",
                24, 180, 412, 44);
            CheckBox start = new CheckBox();
            Put(start, "Start with Windows", 24, 232, 300, 28);
            using (RegistryKey run = Registry.CurrentUser.OpenSubKey(RunKey))
                start.Checked = run != null && run.GetValue(RunName) != null;
            start.CheckedChanged += delegate
            {
                using (RegistryKey run = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (start.Checked)
                        run.SetValue(RunName, "\"" + Application.ExecutablePath + "\" --hidden");
                    else run.DeleteValue(RunName, false);
                }
            };
            Button fresh = new Button();
            Put(fresh, "New code", 24, 276, 120, 34);
            fresh.Click += delegate
            {
                if (MessageBox.Show(this, "The paired iPhone will have to enter the new code.",
                    Text, MessageBoxButtons.OKCancel) != DialogResult.OK) return;
                NewKey();
                code.Text = CodeText();
            };
            Button quit = new Button();
            Put(quit, "Quit helper", 316, 276, 120, 34);
            quit.Click += delegate { Quit(); };

            tray.Icon = SystemIcons.Application;
            tray.Text = Text;
            tray.DoubleClick += delegate { Reveal(); };
            tray.ContextMenuStrip = new ContextMenuStrip();
            tray.ContextMenuStrip.Items.Add("Show", null, delegate { Reveal(); });
            tray.ContextMenuStrip.Items.Add("Quit helper", null, delegate { Quit(); });
        }

        void Put(Control control, string text, int x, int y, int width, int height)
        {
            control.Text = text;
            control.SetBounds(x, y, width, height);
            Controls.Add(control);
        }

        static string CodeText()
        {
            return key.Substring(0, 4) + "-" + key.Substring(4, 4) + "-" + key.Substring(8, 4);
        }

        static string Address()
        {
            foreach (NetworkInterface card in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (card.OperationalStatus != OperationalStatus.Up
                    || card.NetworkInterfaceType == NetworkInterfaceType.Loopback
                    || card.GetIPProperties().GatewayAddresses.Count == 0) continue;
                foreach (UnicastIPAddressInformation item in card.GetIPProperties().UnicastAddresses)
                    if (IsHome(item.Address)) return item.Address.ToString();
            }
            return "not connected";
        }

        public void Start(bool hidden)
        {
            IntPtr created = Handle; // Report() needs it, also while hidden
            tray.Visible = true;
            if (!hidden) Show();
        }

        void Reveal()
        {
            Show();
            WindowState = FormWindowState.Normal;
            Activate();
        }

        void Quit()
        {
            tray.Visible = false;
            Application.Exit();
        }

        public void Report(string text)
        {
            BeginInvoke((MethodInvoker)delegate { last.Text = text; });
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                Hide();
                if (!told) tray.ShowBalloonTip(4000, Text, "Still running here.", ToolTipIcon.Info);
                told = true;
            }
            base.OnFormClosing(e);
        }
    }
}
