// Melody Meadow for Windows: a real app window for the game, with no browser.
//
// The game runs inside a WebView2 view (built into Windows). Behind it, the game's
// tiny private server (GameServer.cs) runs on http://127.0.0.1:5173 only, so Spotify
// login, save backups and Spotify app control all work the same as in the Mac app.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace MelodyMeadow
{
    static class App
    {
        public const string Name = "Melody Meadow";
        public const string GameUrl = "http://127.0.0.1:5173/";
        public const string UserAgentTag = "MelodyMeadowApp";   // how the server knows it's the app asking, not a browser

        /// The game file and version number that came with the app.
        public static readonly string InstallDir = AppDomain.CurrentDomain.BaseDirectory;
        static readonly string LocalAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        static readonly string NormalDataDir = Path.Combine(LocalAppData, Name);
        static readonly string StoreFamily = PackageFamily();
        /// True for the Microsoft Store version. Store games may only be updated by the Store, so the app's own updater is off.
        public static readonly bool IsStore = StoreFamily != null;
        /// Saves, updates and settings. Kept when the app is updated. Uninstalling keeps them too, except in the
        /// Store version, whose folder belongs to Windows and is deleted with the app.
        public static readonly string DataDir = Environment.GetEnvironmentVariable("MM_DATA")
            ?? (IsStore ? Path.Combine(LocalAppData, "Packages", StoreFamily, "LocalState") : NormalDataDir);
        public static readonly string UpdateDir = Path.Combine(DataDir, "update");
        /// Used by the build checks only.
        public static readonly string SelfTestOut = Environment.GetEnvironmentVariable("MM_SELFTEST");

        public static string ReadText(string path)
        {
            try { return File.ReadAllText(path).Trim(); } catch (Exception) { return ""; }
        }

        public static long ReadVersion(string path) => long.TryParse(ReadText(path), out var v) ? v : 0;

        /// Replaces a file in one go, so a crash or power cut can't leave half a file.
        public static void WriteSafely(string path, byte[] data)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            var tmp = path + ".tmp";
            using (var f = new FileStream(tmp, FileMode.Create)) { f.Write(data, 0, data.Length); f.Flush(true); }
            if (File.Exists(path)) File.Replace(tmp, path, null); else File.Move(tmp, path);
        }

        public static void WriteSafely(string path, string text) => WriteSafely(path, new System.Text.UTF8Encoding(false).GetBytes(text));

        static readonly object logLock = new object();
        public static void Log(string text)
        {
            try
            {
                lock (logLock)
                {
                    Directory.CreateDirectory(DataDir);
                    var log = Path.Combine(DataDir, "log.txt");
                    if (File.Exists(log) && new FileInfo(log).Length > 500_000) File.Delete(log);
                    File.AppendAllText(log, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {text}\r\n");
                }
            }
            catch (Exception) { /* a full disk must not stop the game */ }
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern int GetCurrentPackageFamilyName(ref int length, System.Text.StringBuilder name);

        /// The Store package's name for its folder, or null for the normal app.
        static string PackageFamily()
        {
            var length = 256;
            var name = new System.Text.StringBuilder(length);
            return GetCurrentPackageFamilyName(ref length, name) == 0 ? name.ToString() : null;
        }

        /// The first time the Store version opens, it starts with a copy of the normal app's garden, if there is one.
        static void BringGardenAlong()
        {
            string from = Path.Combine(NormalDataDir, "saves.json"), to = Path.Combine(DataDir, "saves.json");
            try { if (IsStore && !File.Exists(to) && File.Exists(from)) WriteSafely(to, File.ReadAllBytes(from)); }
            catch (Exception e) { Log("could not copy the garden: " + e.Message); }
        }

        [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int processId);

        [STAThread]
        static void Main()
        {
            // Only one copy at a time: opening it again brings the open window to the front.
            using (var showWindow = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\MelodyMeadowShow"))
            using (var single = new Mutex(true, @"Local\MelodyMeadowApp", out var first))
            {
                if (!first)
                {
                    AllowSetForegroundWindow(-1);
                    showWindow.Set();
                    return;
                }
                BringGardenAlong();
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new MainForm(showWindow));
                GC.KeepAlive(single);
            }
        }
    }
}
