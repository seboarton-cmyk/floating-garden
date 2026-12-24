// The game's private web server. It listens on 127.0.0.1:5173 only, so nobody else
// on the network can reach it, and it runs inside the app, so it stops with the app.
// The Mac app's version of this is mac-app/server.pl: keep the two answering the same.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Management;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace MelodyMeadow
{
    sealed class GameServer
    {
        const int Port = 5173, MaxSave = 4_000_000, MaxHeaders = 64 * 1024;
        static readonly string SaveFile = Path.Combine(App.DataDir, "saves.json");
        static readonly object saveLock = new object();
        TcpListener listener;

        /// Signalled each time the game's save has been written to the file.
        public static readonly AutoResetEvent Saved = new AutoResetEvent(false);

        /// Starts the server. Returns false if another program is using its port.
        public bool Start()
        {
            if (TryListen()) return true;
            StopOldFloatingGarden();
            for (var i = 0; i < 10; i++)
            {
                Thread.Sleep(300);
                if (TryListen()) return true;
            }
            return false;
        }

        public void Stop() { try { listener?.Stop(); } catch (SocketException) { } }

        bool TryListen()
        {
            var l = new TcpListener(IPAddress.Loopback, Port) { ExclusiveAddressUse = true };
            try { l.Start(); } catch (SocketException) { return false; }
            listener = l;
            new Thread(() => AcceptLoop(l)) { IsBackground = true, Name = "game server" }.Start();
            return true;
        }

        /// The old browser version leaves a hidden server on the same port for a few minutes.
        static void StopOldFloatingGarden()
        {
            try
            {
                using (var search = new ManagementObjectSearcher("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='powershell.exe'"))
                    foreach (var p in search.Get())
                    {
                        var cmd = p["CommandLine"] as string ?? "";
                        // "-File" too, so a script that only mentions the name is left alone.
                        if (!Regex.IsMatch(cmd, @"-File\s+""?[^""]*start-server\.ps1", RegexOptions.IgnoreCase)) continue;
                        using (var old = Process.GetProcessById(Convert.ToInt32(p["ProcessId"]))) old.Kill();
                        App.Log("stopped the old Floating Garden server");
                    }
            }
            catch (Exception e) { App.Log("could not stop the old server: " + e.Message); }
        }

        static void AcceptLoop(TcpListener l)
        {
            while (true)
            {
                TcpClient c;
                try { c = l.AcceptTcpClient(); }
                catch (SocketException) { return; }            // stopped
                catch (ObjectDisposedException) { return; }
                catch (InvalidOperationException) { return; }
                ThreadPool.QueueUserWorkItem(_ =>
                {
                    using (c)
                        try { Answer(c); }
                        catch (IOException) { }                // the page went away: nothing to answer
                        catch (Exception e) { App.Log("server: " + e.Message); }
                });
            }
        }

        // ---------- One request ----------
        static void Answer(TcpClient client)
        {
            client.ReceiveTimeout = client.SendTimeout = 15000;
            var s = client.GetStream();
            var buf = new MemoryStream();
            var chunk = new byte[16384];
            int headEnd;
            while ((headEnd = FindHeadEnd(buf)) < 0)
            {
                var n = s.Read(chunk, 0, chunk.Length);
                if (n == 0 || buf.Length > MaxHeaders) return;
                buf.Write(chunk, 0, n);
            }
            var lines = Encoding.ASCII.GetString(buf.GetBuffer(), 0, headEnd).Split(new[] { "\r\n" }, StringSplitOptions.None);
            var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var line in lines.Skip(1))
            {
                var i = line.IndexOf(':');
                if (i > 0) headers[line.Substring(0, i).Trim()] = line.Substring(i + 1).Trim();
            }
            string Header(string k) => headers.TryGetValue(k, out var v) ? v : "";

            var first = lines[0].Split(' ');
            if (first.Length < 2) return;
            var method = first[0];
            var parts = first[1].Split(new[] { '?' }, 2);
            var path = parts[0];
            var query = parts.Length > 1 ? parts[1] : "";
            // Saves and Spotify control are for the game itself. Other websites can't add
            // the X-FG header without the browser asking first, and we never say yes.
            var fromGame = Header("X-FG") == "1" && Regex.IsMatch(Header("Host"), @"^(127\.0\.0\.1|localhost):5173$");

            if (path == "/ping") Reply(s, "204 No Content", null, (byte[])null);
            else if (path == "/fgsave" || path.StartsWith("/sp/"))
            {
                if (!fromGame) Reply(s, "403 Forbidden", "text/plain", "no");
                else if (path == "/fgsave" && method == "POST")
                {
                    if (!int.TryParse(Header("Content-Length"), out var len) || len < 0 || len > MaxSave)
                    {
                        Reply(s, "413 Too Big", "text/plain", "no");
                        return;
                    }
                    var body = new byte[len];
                    var have = Math.Min(len, (int)buf.Length - headEnd - 4);
                    Array.Copy(buf.GetBuffer(), headEnd + 4, body, 0, have);
                    while (have < len)
                    {
                        var n = s.Read(body, have, len - have);
                        if (n == 0) return;                    // cut off: keep the last good save
                        have += n;
                    }
                    if (len == 0 || body[0] != '{') { Reply(s, "400 Bad Request", "text/plain", "bad"); return; }
                    lock (saveLock) App.WriteSafely(SaveFile, body);
                    Saved.Set();
                    Reply(s, "200 OK", "application/json", "{\"ok\":true}");
                }
                else if (path == "/fgsave")
                {
                    byte[] save;
                    lock (saveLock) save = File.Exists(SaveFile) ? File.ReadAllBytes(SaveFile) : new byte[0];
                    Reply(s, "200 OK", "application/json", save.Length > 0 ? save : Encoding.UTF8.GetBytes("{}"));
                }
                else
                {
                    var r = Spotify.Answer(path.Substring(4), query);
                    Reply(s, r == null ? "400 Bad Request" : "200 OK", "application/json", r ?? "{\"err\":\"bad\"}");
                }
            }
            else if (path == "/fgver") Reply(s, "200 OK", "text/plain", GameUpdater.Current().Version.ToString());
            else if (path != "/") Reply(s, "404 Not Found", "text/plain", "not found");
            // An old browser tab or bookmark gets a note, not a second copy of the game with its own saves.
            else if (!Header("User-Agent").Contains(App.UserAgentTag)) Reply(s, "200 OK", "text/html; charset=utf-8", BrowserNote);
            else Reply(s, "200 OK", "text/html; charset=utf-8", File.ReadAllBytes(GameUpdater.Current().File));
        }

        const string BrowserNote = "<!DOCTYPE html><meta charset=utf-8><title>Melody Meadow</title>" +
            "<body style='background:#231f45;color:#f3f0ff;font:600 20px system-ui;display:grid;place-items:center;height:90vh;text-align:center'>" +
            "<div><h1 style='color:#ffd54f'>Melody Meadow is an app now</h1>It's open in its own window. You can close this tab.</div>";

        static int FindHeadEnd(MemoryStream m)
        {
            var b = m.GetBuffer();
            for (var i = 0; i + 3 < m.Length; i++)
                if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i;
            return -1;
        }

        static void Reply(Stream s, string code, string type, string body) =>
            Reply(s, code, type, body == null ? null : Encoding.UTF8.GetBytes(body));

        static void Reply(Stream s, string code, string type, byte[] body)
        {
            var head = "HTTP/1.1 " + code + "\r\n" +
                (body == null ? "" : $"Content-Type: {type}\r\nContent-Length: {body.Length}\r\n") +
                "Cache-Control: no-store\r\nConnection: close\r\n\r\n";
            var h = Encoding.ASCII.GetBytes(head);
            s.Write(h, 0, h.Length);
            if (body != null) s.Write(body, 0, body.Length);
        }
    }

    /// Controls the Spotify app on this PC (free accounts too).
    static class Spotify
    {
        [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);

        /// Returns the JSON answer, or null for a request that makes no sense.
        public static string Answer(string what, string query)
        {
            try
            {
                if (what == "state") return State();
                Match m;
                if (what == "do" && (m = Regex.Match(query, @"(?:^|&)c=(\w+)")).Success)
                {
                    byte key;
                    switch (m.Groups[1].Value)
                    {
                        case "playpause": case "play": case "pause": key = 0xB3; break;
                        case "next": key = 0xB0; break;
                        case "previous": key = 0xB1; break;
                        default: return null;
                    }
                    keybd_event(key, 0, 1, UIntPtr.Zero);   // the media keys on a keyboard
                    keybd_event(key, 0, 3, UIntPtr.Zero);
                    return "{\"ok\":true}";
                }
                // Only plain Spotify ids get through, nothing else.
                if (what == "play" && (m = Regex.Match(query, @"(?:^|&)u=(spotify(?::|%3A)(?:track|album|playlist|artist)(?::|%3A)[A-Za-z0-9]{10,40})(?:&|$)")).Success)
                {
                    Process.Start(Uri.UnescapeDataString(m.Groups[1].Value));
                    return "{\"ok\":true}";
                }
                if (what == "find" && (m = Regex.Match(query, @"(?:^|&)q=([^&]{1,300})")).Success)
                {
                    var words = Regex.Replace(Uri.UnescapeDataString(m.Groups[1].Value.Replace('+', ' ')), @"[\x00-\x1f]", "");
                    Process.Start("spotify:search:" + Uri.EscapeDataString(words));
                    return "{\"ok\":true}";
                }
                return null;
            }
            catch (Exception e)   // most often: the Spotify app isn't installed
            {
                App.Log("spotify: " + e.Message);
                return "{\"ok\":false,\"err\":\"fail\"}";
            }
        }

        /// While a song plays, the Spotify window is titled "Artist - Song".
        static string State()
        {
            string title = null;
            foreach (var p in Process.GetProcessesByName("Spotify"))
                using (p)
                    if (title == null && p.MainWindowTitle != "") title = p.MainWindowTitle;
            if (title == null) return "{\"state\":\"off\"}";
            var i = title.IndexOf(" - ", StringComparison.Ordinal);
            if (i <= 0) return "{\"state\":\"paused\"}";
            return "{\"state\":\"playing\",\"artist\":" + Js.Quote(title.Substring(0, i)) + ",\"name\":" + Js.Quote(title.Substring(i + 3)) + "}";
        }
    }

    static class Js
    {
        static readonly System.Web.Script.Serialization.JavaScriptSerializer json = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        public static string Quote(string s) => json.Serialize(s);
        public static T Parse<T>(string s) => json.Deserialize<T>(s);
    }
}
