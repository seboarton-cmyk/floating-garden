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
        /// Saves, updates and settings. Kept when the app is updated or uninstalled.
        public static readonly string DataDir = Environment.GetEnvironmentVariable("MM_DATA")
            ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Name);
        public static readonly string UpdateDir = Path.Combine(DataDir, "update");
        /// True for the Microsoft Store version. Store games may only be updated by the Store, so the app's own updater is off.
        public static readonly bool IsStore = InPackage();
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

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern int GetCurrentPackageFullName(ref int length, System.Text.StringBuilder name);
        static bool InPackage()
        {
            var length = 0;
            return GetCurrentPackageFullName(ref length, null) != 15700;   // 15700 = this app isn't in a package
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
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new MainForm(showWindow));
                GC.KeepAlive(single);
            }
        }
    }
}
