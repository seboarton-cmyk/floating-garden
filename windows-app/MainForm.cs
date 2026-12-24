// The game's window.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Microsoft.Win32;

namespace MelodyMeadow
{
    sealed partial class MainForm : Form
    {
        static readonly Color Night = Color.FromArgb(0x23, 0x1f, 0x45);
        static readonly string WindowFile = Path.Combine(App.DataDir, "window.txt");

        readonly GameServer server = new GameServer();
        readonly WebView2 web = new WebView2 { Dock = DockStyle.Fill, DefaultBackgroundColor = Night, AllowExternalDrop = false };
        bool fullScreen, readyToClose, closing;
        FormWindowState stateBefore;

        public MainForm(WaitHandle showWindow)
        {
            Text = App.Name;
            Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            BackColor = Night;
            AutoScaleMode = AutoScaleMode.None;
            var scale = DeviceDpi / 96f;
            MinimumSize = new Size((int)(480 * scale), (int)(400 * scale));
            PlaceWindow(scale);
            Controls.Add(web);
            web.KeyDown += (s, e) => { if (e.KeyCode == Keys.F11) { SetFullScreen(!fullScreen); e.Handled = true; } };

            // Opening the app a second time brings this window to the front.
            var waiter = new Thread(() =>
            {
                try { while (showWindow.WaitOne()) BeginInvoke((Action)BringBack); }
                catch (ObjectDisposedException) { } catch (InvalidOperationException) { }
            }) { IsBackground = true };
            Load += async (s, e) => { waiter.Start(); await OpenGame(); };
        }

        // ---------- Starting up ----------
        async Task OpenGame()
        {
            try
            {
                var options = new CoreWebView2EnvironmentOptions("--autoplay-policy=no-user-gesture-required");   // music can start on its own
                var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(App.DataDir, App.IsStore ? "WebView2-Store" : "WebView2"), options);
                await web.EnsureCoreWebView2Async(env);
            }
            catch (WebView2RuntimeNotFoundException)
            {
                if (MessageBox.Show(this, "Windows is missing a part the game needs, called WebView2 Runtime. It's free, from Microsoft.\n\nOpen the download page?",
                        App.Name, MessageBoxButtons.YesNo, MessageBoxIcon.Information) == DialogResult.Yes)
                    OpenOutside("https://go.microsoft.com/fwlink/p/?LinkId=2124703");
                CloseNow();
                return;
            }
            catch (Exception e)
            {
                App.Log("window: " + e);
                MessageBox.Show(this, "Melody Meadow couldn't start.\n\n" + e.Message, App.Name, MessageBoxButtons.OK, MessageBoxIcon.Error);
                CloseNow();
                return;
            }
            if (closing) return;
            SetUpGameView();

            await ShowStartScreen();
            if (App.SelfTestOut == null) await GameUpdater.Run(SetStartStatus);
            while (!await Task.Run(() => server.Start()))
            {
                if (closing) return;
                if (MessageBox.Show(this, "Another program is using the connection Melody Meadow needs (port 5173). Close that program, then click Retry.",
                        App.Name, MessageBoxButtons.RetryCancel, MessageBoxIcon.Warning) == DialogResult.Retry) continue;
                CloseNow();
                return;
            }
            if (closing) return;
            web.CoreWebView2.Navigate(App.GameUrl);
            if (App.SelfTestOut != null) await RunSelfTest();
        }

        void SetUpGameView()
        {
            var core = web.CoreWebView2;
            var set = core.Settings;
            // Nothing that makes it feel like a browser: no refresh keys, link bar, zoom keys or password pop-ups.
            set.AreBrowserAcceleratorKeysEnabled = false;
            set.IsStatusBarEnabled = false;
            set.IsSwipeNavigationEnabled = false;
            set.IsGeneralAutofillEnabled = false;
            set.IsPasswordAutosaveEnabled = false;
            set.AreDefaultScriptDialogsEnabled = false;
            set.AreDevToolsEnabled = false;
            set.UserAgent += " " + App.UserAgentTag;

            core.ScriptDialogOpening += OnDialog;
            core.ContextMenuRequested += (s, e) => { if (!e.ContextMenuTarget.IsEditable) e.Handled = true; };   // keep Copy and Paste in text boxes
            core.NewWindowRequested += (s, e) => { e.Handled = true; OpenOutside(e.Uri); };
            core.NavigationStarting += (s, e) =>
            {
                if (IsGame(e.Uri) || IsSpotifyLogin(e.Uri) || e.Uri.StartsWith("about:") || e.Uri.StartsWith("data:")) return;
                e.Cancel = true;
                OpenOutside(e.Uri);
            };
            core.NavigationCompleted += async (s, e) =>
            {
                if (App.SelfTestOut != null || !e.IsSuccess || !IsGame(web.Source?.ToString())) return;
                await Task.Delay(6000);
                await CheckGarden();
            };
            core.ContainsFullScreenElementChanged += (s, e) => SetFullScreen(core.ContainsFullScreenElement);
            core.ProcessFailed += (s, e) =>
            {
                App.Log("game view stopped: " + e.ProcessFailedKind);
                if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessExited) BeginInvoke((Action)(() => core.Reload()));
                else if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.BrowserProcessExited && !closing)
                    BeginInvoke((Action)(() =>
                    {
                        MessageBox.Show(this, "The game stopped working. Please open Melody Meadow again. Your garden is saved.", App.Name);
                        CloseNow();
                    }));
            };
            core.WebMessageReceived += (s, e) =>
            {
                if (IsGame(e.Source)) App.Log("game: " + e.TryGetWebMessageAsString());
            };
        }

        // Notes any error in the game (kept in log.txt, and used by the blank-screen check below).
        const string ErrorCatcher = "if(location.host==='127.0.0.1:5173'&&self===top){window.__errs=[];const note=m=>{__errs.push(m);if(__errs.length<50)chrome.webview.postMessage(m)};" +
            "addEventListener('error',e=>note(String(e.message)+' @'+e.lineno+':'+e.colno));addEventListener('unhandledrejection',e=>note('promise: '+String(e.reason)))}";

        // Spotify doesn't let games use its account login (rule III.2 of its developer policy), so the Store version
        // leaves that part out. Finding songs and controlling the Spotify app doesn't use the login and stays.
        const string HideSpotifyLogin = "if(location.host==='127.0.0.1:5173'&&self===top)addEventListener('DOMContentLoaded',()=>{" +
            "const s=document.createElement('style');s.textContent='.bar.spot{display:none!important}';document.head.append(s)})";

        async Task ShowStartScreen()
        {
            await web.CoreWebView2.AddScriptToExecuteOnDocumentCreatedAsync(ErrorCatcher);
            if (App.IsStore) await web.CoreWebView2.AddScriptToExecuteOnDocumentCreatedAsync(HideSpotifyLogin);
            var loaded = new TaskCompletionSource<bool>();
            void Done(object s, CoreWebView2NavigationCompletedEventArgs e) => loaded.TrySetResult(true);
            web.CoreWebView2.NavigationCompleted += Done;
            web.CoreWebView2.NavigateToString(@"<!DOCTYPE html><html><head><meta charset='utf-8'><style>
                html,body{margin:0;height:100%;background:#231f45;color:#f3f0ff;font:600 18px 'Segoe UI',system-ui,sans-serif;user-select:none}
                body{display:grid;place-items:center;text-align:center}
                h1{font-weight:800;font-size:44px;margin:0 0 14px;color:#ffd54f;letter-spacing:1px}h1 span{color:#9ccc65}
                #s{color:#bdb5e6;min-height:24px}
                .dots::after{content:'';animation:d 1.2s steps(4) infinite}@keyframes d{0%{content:''}25%{content:'.'}50%{content:'..'}75%{content:'...'}}
                </style></head><body><div><h1>Melody <span>Meadow</span></h1><div id='s' class='dots'>Starting</div></div></body></html>");
            await Task.WhenAny(loaded.Task, Task.Delay(3000));
            web.CoreWebView2.NavigationCompleted -= Done;
        }

        async void SetStartStatus(string text)
        {
            if (closing) return;
            try { await web.CoreWebView2.ExecuteScriptAsync("document.getElementById('s').textContent=" + Js.Quote(text)); }
            catch (Exception e) { App.Log("start screen: " + e.Message); }
        }

        // ---------- Links ----------
        static bool IsGame(string url) => url != null && (url + "/").StartsWith(App.GameUrl, StringComparison.OrdinalIgnoreCase);

        // Spotify's login pages, and the Google/Facebook/Apple sign-in buttons on them.
        static readonly HashSet<string> loginHosts = new HashSet<string> {
            "accounts.spotify.com", "challenge.spotify.com", "www.spotify.com", "spotify.com",
            "accounts.google.com", "www.facebook.com", "m.facebook.com", "appleid.apple.com" };
        static bool IsSpotifyLogin(string url) =>
            Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Scheme == "https" && loginHosts.Contains(u.Host);

        /// Opens a link outside the game. Spotify links go straight to the Spotify app when it is installed.
        static void OpenOutside(string url)
        {
            if (!Uri.TryCreate(url, UriKind.Absolute, out var u)) return;
            if (u.Scheme != "https" && u.Scheme != "http" && u.Scheme != "spotify") return;   // never start other programs from a link
            var open = u.AbsoluteUri;
            if (u.Host == "open.spotify.com" && SpotifyInstalled())
                open = "spotify:" + string.Join(":", u.AbsolutePath.Split('/').Where(p => p != "" && !p.StartsWith("intl-")));
            try { Process.Start(open); } catch (Exception e) { App.Log("link: " + e.Message); }
        }

        static bool SpotifyInstalled()
        {
            using (var k = Registry.ClassesRoot.OpenSubKey(@"spotify\shell\open\command")) return k != null;
        }

        // ---------- The game's pop-up questions, as normal Windows ones ----------
        void OnDialog(object sender, CoreWebView2ScriptDialogOpeningEventArgs e)
        {
            var wait = e.GetDeferral();
            // Shown after this event returns, because a pop-up inside it would freeze the game view.
            BeginInvoke((Action)(() =>
            {
                using (wait)
                    switch (e.Kind)
                    {
                        case CoreWebView2ScriptDialogKind.Alert:
                            MessageBox.Show(this, e.Message, App.Name);
                            break;
                        case CoreWebView2ScriptDialogKind.Confirm:
                            if (MessageBox.Show(this, e.Message, App.Name, MessageBoxButtons.OKCancel) == DialogResult.OK) e.Accept();
                            break;
                        case CoreWebView2ScriptDialogKind.Prompt:
                            var typed = AskText(e.Message, e.DefaultText);
                            if (typed != null) { e.ResultText = typed; e.Accept(); }
                            break;
                        default:
                            e.Accept();   // leaving the page: the game has already saved
                            break;
                    }
            }));
        }

        string AskText(string question, string start)
        {
            using (var f = new Form { Text = App.Name, FormBorderStyle = FormBorderStyle.FixedDialog, StartPosition = FormStartPosition.CenterParent,
                       MinimizeBox = false, MaximizeBox = false, ShowInTaskbar = false, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Font = SystemFonts.MessageBoxFont })
            {
                var width = 340 * DeviceDpi / 96;
                var rows = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, Padding = new Padding(12) };
                var box = new TextBox { Text = start, Width = width };
                var buttons = new FlowLayoutPanel { FlowDirection = FlowDirection.RightToLeft, AutoSize = true, Anchor = AnchorStyles.Right };
                var ok = new Button { Text = "OK", DialogResult = DialogResult.OK, AutoSize = true };
                var cancel = new Button { Text = "Cancel", DialogResult = DialogResult.Cancel, AutoSize = true };
                buttons.Controls.AddRange(new Control[] { cancel, ok });
                rows.Controls.AddRange(new Control[] { new Label { Text = question, AutoSize = true, MaximumSize = new Size(width, 0) }, box, buttons });
                f.Controls.Add(rows);
                f.AcceptButton = ok;
                f.CancelButton = cancel;
                return f.ShowDialog(this) == DialogResult.OK ? box.Text : null;
            }
        }

        // ---------- Never a blank garden ----------
        const string LitScript = "(()=>{const c=document.querySelector('canvas');if(!c)return{lit:-1,errs:window.__errs||[]};let lit=1;try{const d=c.getContext('2d').getImageData(0,0,c.width,c.height).data;let n=0;for(let i=0;i<d.length;i+=16)if(d[i]+d[i+1]+d[i+2]>30)n++;lit=n/(d.length/16)}catch(e){}return{lit,errs:window.__errs||[]}})()";
        sealed class LitResult { public double lit { get; set; } public string[] errs { get; set; } }

        /// If the garden is still blank a few seconds after loading, a downloaded update is set aside and
        /// the copy built into the app is used. If that is blank too, the error is shown so it can be fixed.
        async Task CheckGarden()
        {
            try
            {
                if (closing || !IsGame(web.Source?.ToString())) return;
                var r = Js.Parse<LitResult>(await web.CoreWebView2.ExecuteScriptAsync(LitScript));
                if (r == null || r.lit >= 0.01) return;   // the garden is drawing: all good
                App.Log("blank garden");
                if (GameUpdater.SkipCurrent()) { web.CoreWebView2.Navigate(App.GameUrl); return; }
                if (MessageBox.Show(this, "The garden didn't load. Please take a screenshot of this message and send it so it can be fixed.\n\n" +
                        (r.errs.Length == 0 ? "No error message was given." : string.Join("\n", r.errs.Take(4))) + "\n\n" + Environment.OSVersion,
                        App.Name, MessageBoxButtons.RetryCancel, MessageBoxIcon.Warning) == DialogResult.Retry) web.CoreWebView2.Reload();
            }
            catch (Exception e) { App.Log("garden check: " + e.Message); }
        }

        // ---------- Window size, place and full screen ----------
        void PlaceWindow(float scale)
        {
            var screen = Screen.PrimaryScreen.WorkingArea;
            var size = new Size(Math.Min((int)(1120 * scale), screen.Width), Math.Min((int)(860 * scale), screen.Height));
            StartPosition = FormStartPosition.Manual;
            Bounds = new Rectangle(screen.X + (screen.Width - size.Width) / 2, screen.Y + (screen.Height - size.Height) / 2, size.Width, size.Height);
            var n = App.ReadText(WindowFile).Split(' ').Select(t => int.TryParse(t, out var v) ? v : -99999).ToArray();
            if (n.Length != 5 || n.Contains(-99999)) return;
            var last = new Rectangle(n[0], n[1], n[2], n[3]);
            // Only if that place is still on a screen (a second monitor may be unplugged).
            if (last.Width >= MinimumSize.Width && last.Height >= MinimumSize.Height &&
                Screen.AllScreens.Any(s => s.WorkingArea.Contains(new Point(last.X + last.Width / 2, last.Y + 20)))) Bounds = last;
            if (n[4] == 1) WindowState = FormWindowState.Maximized;
        }

        void SaveWindowPlace()
        {
            if (fullScreen) SetFullScreen(false);
            var b = WindowState == FormWindowState.Normal ? Bounds : RestoreBounds;
            try { App.WriteSafely(WindowFile, $"{b.X} {b.Y} {b.Width} {b.Height} {(WindowState == FormWindowState.Maximized ? 1 : 0)}"); }
            catch (Exception e) { App.Log("window place: " + e.Message); }
        }

        void SetFullScreen(bool on)
        {
            if (on == fullScreen) return;
            fullScreen = on;
            if (on)
            {
                stateBefore = WindowState;
                WindowState = FormWindowState.Normal;   // otherwise a maximised window keeps the taskbar showing
                FormBorderStyle = FormBorderStyle.None;
                WindowState = FormWindowState.Maximized;
            }
            else
            {
                WindowState = FormWindowState.Normal;
                FormBorderStyle = FormBorderStyle.Sizable;
                WindowState = stateBefore;
            }
        }

        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr window, int how);
        void BringBack()
        {
            if (WindowState == FormWindowState.Minimized) ShowWindow(Handle, 9);   // 9 = as it was before
            SetForegroundWindow(Handle);
        }

        // ---------- Closing: let the game save first ----------
        protected override async void OnFormClosing(FormClosingEventArgs e)
        {
            base.OnFormClosing(e);
            if (readyToClose) return;
            if (!closing) SaveWindowPlace();
            var saving = !closing && web.CoreWebView2 != null && IsGame(web.Source?.ToString());
            if (closing || saving) e.Cancel = true;
            if (closing) return;
            closing = true;
            if (!saving) { server.Stop(); return; }
            try
            {
                // The game saves on "pagehide". Wait until that save is in the file, but never more than 2 seconds.
                GameServer.Saved.Reset();
                _ = web.CoreWebView2.ExecuteScriptAsync("dispatchEvent(new Event('pagehide'))");
                if (!await Task.Run(() => GameServer.Saved.WaitOne(2000))) App.Log("save on close: no answer from the game");
            }
            catch (Exception x) { App.Log("save on close: " + x.Message); }
            CloseNow();
        }

        void CloseNow()
        {
            closing = readyToClose = true;
            server.Stop();
            Close();
        }
    }
}
