// Checks the website for a newer game before the game opens, like the Mac app does.
// Offline, slow or broken downloads are simply skipped: the game you have still plays.
using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;

namespace MelodyMeadow
{
    static class GameUpdater
    {
        static string Built(string f) => Path.Combine(App.InstallDir, f);
        static string Saved(string f) => Path.Combine(App.UpdateDir, f);

        /// The newest working game on this PC: a downloaded update, or the one that came with the app.
        /// An update that turned out blank is listed in skip.txt and not used.
        public static (string File, long Version) Current()
        {
            // Even an update left behind by the normal Windows app must not be used in the Store version.
            if (App.IsStore) return (Built("game.html"), App.ReadVersion(Built("version.txt")));
            long built = App.ReadVersion(Built("version.txt")), saved = App.ReadVersion(Saved("version.txt"));
            return saved > built && saved != App.ReadVersion(Saved("skip.txt")) && File.Exists(Saved("game.html"))
                ? (Saved("game.html"), saved) : (Built("game.html"), built);
        }

        /// Sets the update in use aside. Returns false if the game in use is the built-in one.
        public static bool SkipCurrent()
        {
            var cur = Current();
            if (cur.File == Built("game.html")) return false;
            App.WriteSafely(Saved("skip.txt"), cur.Version.ToString());
            return true;
        }

        public static async Task Run(Action<string> status)
        {
            if (App.IsStore) return;
            try { await Check(status); }
            catch (Exception e) { App.Log("update skipped: " + e.Message); }
        }

        static async Task Check(Action<string> status)
        {
            // The build checks point this at a pretend website on the same computer.
            var site = Environment.GetEnvironmentVariable("MM_UPDATE_URL") ?? App.ReadText(Built("update-url.txt"));
            if (!Regex.IsMatch(site, @"^(https://|http://127\.0\.0\.1:)")) return;
            if (!site.EndsWith("/")) site += "/";
            var have = Current();

            status("Checking for updates");
            long remote;
            using (var quick = new HttpClient { Timeout = TimeSpan.FromSeconds(4) })
                long.TryParse((await quick.GetStringAsync(site + "version.txt")).Trim(), out remote);
            App.Log($"update: website has {remote}, this PC has {have.Version}");
            if (remote <= 0 || remote < have.Version) return;
            if (remote <= App.ReadVersion(Saved("skip.txt"))) return;   // that one was blank here: wait for a newer one
            if (remote > have.Version) status("Updating Melody Meadow");

            // Same number: ask only whether the file changed, in case someone forgot to raise the number.
            var req = new HttpRequestMessage(HttpMethod.Get, site + "game.html");
            var etag = App.ReadText(Saved("etag.txt"));
            if (remote == have.Version && etag != "") req.Headers.TryAddWithoutValidation("If-None-Match", etag);
            byte[] game;
            string newTag;
            using (var web = new HttpClient { Timeout = TimeSpan.FromSeconds(20) })
            using (var resp = await web.SendAsync(req))
            {
                if (resp.StatusCode == HttpStatusCode.NotModified) return;
                resp.EnsureSuccessStatusCode();
                game = await resp.Content.ReadAsByteArrayAsync();
                newTag = resp.Headers.ETag?.ToString() ?? "";
            }
            if (game.Length < 50000 || !Regex.IsMatch(Encoding.UTF8.GetString(game), "<title>(Floating Garden|Melody Meadow)"))
                throw new InvalidDataException("the download wasn't the game");

            if (!game.SequenceEqual(File.ReadAllBytes(have.File)))
            {
                status("Updating Melody Meadow");
                var version = Math.Max(remote, Math.Max(have.Version, App.ReadVersion(Saved("version.txt"))) + (remote > have.Version ? 0 : 1));
                App.WriteSafely(Saved("game.html"), game);
                App.WriteSafely(Saved("version.txt"), version.ToString());
                File.Delete(Saved("skip.txt"));
                App.Log("update: saved version " + version);
                status("Starting the new version");
            }
            App.WriteSafely(Saved("etag.txt"), newTag);
        }
    }
}
