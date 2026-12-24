// Used by the build checks only (when MM_SELFTEST is set): plays the game a little,
// writes what happened to a text file, takes pictures, then quits.
using System;
using System.IO;
using System.Threading.Tasks;
using Microsoft.Web.WebView2.Core;

namespace MelodyMeadow
{
    sealed partial class MainForm
    {
        const string BasicChecks = @"(async () => {
            const r = { title: document.title, canvas: !!document.querySelector('canvas') };
            const get = (p, o) => fetch(p, { cache: 'no-store', headers: { 'X-FG': '1' }, ...o });
            const tryIt = async (k, f) => { try { r[k] = await f(); } catch (e) { r[k] = String(e); } };
            await tryIt('ping', async () => (await get('/ping')).status);
            await tryIt('sp', async () => (await get('/sp/state')).json());
            await tryIt('noHeader', async () => (await fetch('/fgsave')).status);
            dispatchEvent(new Event('pagehide'));   // the game saves when its page closes
            await new Promise(r => setTimeout(r, 1000));
            await tryIt('saveGet', async () => 'data' in await (await get('/fgsave')).json());
            await tryIt('widevine', async () => !!await navigator.requestMediaKeySystemAccess('com.widevine.alpha', [{ videoCapabilities: [{ contentType: 'video/mp4; codecs=""avc1.42E01E""' }] }]));
            document.querySelectorAll('#mtabs button')[1].click();   // the Spotify tab
            r.spotifyLogin = getComputedStyle(document.querySelector('.bar.spot')).display;
            r.spotifyApp = document.querySelector('.bar.free').offsetHeight > 0;
            r.mp3 = new Audio().canPlayType('audio/mpeg');
            return JSON.stringify(r);
        })()";

        sealed class EvalAnswer { public EvalResult result { get; set; } }
        sealed class EvalResult { public string value { get; set; } }

        async Task<string> Eval(string js)
        {
            var arg = "{\"awaitPromise\":true,\"returnByValue\":true,\"expression\":" + Js.Quote(js) + "}";
            var answer = await web.CoreWebView2.CallDevToolsProtocolMethodAsync("Runtime.evaluate", arg);
            if (answer.Contains("\"exceptionDetails\"")) throw new InvalidOperationException(answer);
            return answer;
        }

        async Task RunSelfTest()
        {
            void Note(string line) => File.AppendAllText(App.SelfTestOut, line + "\n");
            async Task Picture(string name)
            {
                using (var f = File.Create(Path.Combine(Path.GetDirectoryName(App.SelfTestOut), name)))
                    await web.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, f);
            }
            try
            {
                await Task.Delay(5000);
                Note("basic=" + Js.Parse<EvalAnswer>(await Eval(BasicChecks)).result.value);
                Note("app={\"store\":" + (App.IsStore ? "true" : "false") + "}");
                await Picture("selftest.png");
                foreach (var theme in new[] { "glow", "cute", "tuff", "classic" })
                {
                    await Eval($"localStorage.setItem('fg-theme','{theme}');localStorage.setItem('fg-tut-done','1');localStorage.setItem('fg-intro-seen','1')");
                    web.CoreWebView2.Reload();
                    await Task.Delay(4000);
                    await Eval("document.querySelector('#slotlist button').click()");
                    await Task.Delay(3000);
                    Note($"theme-{theme}=" + await web.CoreWebView2.ExecuteScriptAsync(LitScript));
                    await Picture($"selftest-{theme}.png");
                }
                // Only a save made while closing can hold this, and test.ps1 looks for it in the file.
                await Eval("localStorage.setItem('fg-close-test','1')");
                Note("finished");
            }
            catch (Exception e) { Note("failed: " + e); }
            Close();   // the normal way out, so saving on close is tested too
        }
    }
}
