// Melody Meadow for Mac: a real app window for the game, with no browser.
//
// The game runs inside a WebKit view (the same engine as Safari). Behind it, the
// game's tiny private server (server.pl) runs on http://127.0.0.1:5173 only, so
// Spotify login, save backups and Spotify app control all work as before.
// Build with build.sh (needs a Mac with Xcode or the Command Line Tools).

import Cocoa
import WebKit

let appName = "Melody Meadow"
let gameURL = URL(string: "http://127.0.0.1:5173/")!
let serverVersionPath = "fgv6"   // the server in this app answers this; older ones get replaced
let selfTestOut = ProcessInfo.processInfo.environment["MM_SELFTEST"]   // used by the build checks only
let diagOut = ProcessInfo.processInfo.environment["MM_DIAG"]   // problem report: opens the game as normal, notes any errors, quits

// ---------------- The game's private server ----------------
final class GameServer {
    private var process: Process?
    private let res = Bundle.main.resourceURL!
    private let lock = NSLock()   // one start-up at a time

    private func ping(_ path: String) -> Bool {
        var req = URLRequest(url: gameURL.appendingPathComponent(path))
        req.timeoutInterval = 1
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let done = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            ok = (resp as? HTTPURLResponse)?.statusCode == 204
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 1.5)
        return ok
    }

    /// Makes sure this app's server is running. Returns false if it could not start.
    @discardableResult
    func ensureRunning() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if ping(serverVersionPath) { return true }
        // An older copy (from the old Floating Garden app) may hold the port: stop it.
        let kill = Process()
        kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        kill.arguments = ["-f", "Contents/Resources/server.pl"]
        try? kill.run(); kill.waitUntilExit()
        Thread.sleep(forTimeInterval: 0.3)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [res.appendingPathComponent("server.pl").path,
                       res.appendingPathComponent("game.html").path, "noopen"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        process = p
        for _ in 0..<20 { if ping(serverVersionPath) { return true }; Thread.sleep(forTimeInterval: 0.25) }
        return false
    }

    func stop() {
        if let p = process, p.isRunning { p.terminate() }
        process = nil
    }
}

// ---------------- Updates ----------------
/// Checks the website for a newer game before it opens, and saves it where the
/// game's server looks (the same place the server's own background check uses).
/// Offline, slow or broken downloads are simply skipped: the game you have still plays.
final class GameUpdater {
    let upd: URL
    init(dataDir: URL) { upd = dataDir.appendingPathComponent("update") }

    private func get(_ url: URL, timeout: TimeInterval, etag: String? = nil) -> (Data?, HTTPURLResponse?) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        if let e = etag { req.setValue(e, forHTTPHeaderField: "If-None-Match") }
        let done = DispatchSemaphore(value: 0)
        var out: (Data?, HTTPURLResponse?) = (nil, nil)
        URLSession.shared.dataTask(with: req) { d, r, _ in out = (d, r as? HTTPURLResponse); done.signal() }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)
        return out
    }
    private func num(_ s: String?) -> Int { Int((s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
    private func read(_ u: URL) -> String? { try? String(contentsOf: u, encoding: .utf8) }

    private func log(_ t: String) { FileHandle.standardError.write(("update: " + t + "\n").data(using: .utf8)!) }

    func run(status: (String) -> Void) {
        let res = Bundle.main.resourceURL!
        guard let baseText = read(res.appendingPathComponent("update-url.txt"))?.trimmingCharacters(in: .whitespacesAndNewlines),
              baseText.hasPrefix("https://") || (ProcessInfo.processInfo.environment["MM_UPDATE_HTTP_OK"] != nil && baseText.hasPrefix("http://127.0.0.1:")),
              let base = URL(string: baseText.hasSuffix("/") ? baseText : baseText + "/") else { log("no update address"); return }
        let bundledV = num(read(res.appendingPathComponent("version.txt")))
        let cachedV = num(read(upd.appendingPathComponent("version.txt")))
        let skipV = num(read(upd.appendingPathComponent("skip.txt")))
        let usingCache = cachedV > bundledV && cachedV != skipV && FileManager.default.fileExists(atPath: upd.appendingPathComponent("game.html").path)
        let haveV = usingCache ? cachedV : bundledV
        let haveGame = (try? Data(contentsOf: usingCache ? upd.appendingPathComponent("game.html") : res.appendingPathComponent("game.html"))) ?? Data()

        status("Checking for updates")
        let (vd, vr) = get(base.appendingPathComponent("version.txt"), timeout: 4)
        guard vr?.statusCode == 200, let vdata = vd else { log("version check failed \(vr?.statusCode ?? -1)"); return }   // offline: play what we have
        let remoteV = num(String(data: vdata, encoding: .utf8))
        log("remote \(remoteV), have \(haveV)")
        guard remoteV > 0, remoteV >= haveV else { return }   // the app already has a newer game
        if remoteV > haveV { status("Updating Melody Meadow") }
        let etagKey = "gameETag"
        let etag = remoteV > haveV ? nil : UserDefaults.standard.string(forKey: etagKey)
        let (gd, gr) = get(base.appendingPathComponent("game.html"), timeout: 20, etag: etag)
        guard gr?.statusCode == 200, let game = gd, game.count > 50000,
              let text = String(data: game, encoding: .utf8),
              text.range(of: "<title>(Floating Garden|Melody Meadow)", options: .regularExpression) != nil else { log("game download failed \(gr?.statusCode ?? -1) \(gd?.count ?? -1)"); return }
        if let e = gr?.value(forHTTPHeaderField: "ETag") { UserDefaults.standard.set(e, forKey: etagKey) }
        guard game != haveGame else { return }   // already have this one
        status("Updating Melody Meadow")
        // Same number but a changed game counts one higher, so it's the one that opens.
        let newV = max(remoteV, haveV + 1, cachedV + 1)
        try? FileManager.default.createDirectory(at: upd, withIntermediateDirectories: true)
        do {
            try game.write(to: upd.appendingPathComponent("g.tmp"), options: .atomic)
            try? FileManager.default.removeItem(at: upd.appendingPathComponent("game.html"))
            try FileManager.default.moveItem(at: upd.appendingPathComponent("g.tmp"), to: upd.appendingPathComponent("game.html"))
            try "\(newV)\n".write(to: upd.appendingPathComponent("version.txt"), atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: upd.appendingPathComponent("skip.txt"))
            status("Starting the new version")
            log("saved version \(newV)")
        } catch { log("save failed \(error)") }
    }
}

// ---------------- The window ----------------
final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let server = GameServer()
    var window: NSWindow!
    var web: WKWebView!
    var keepAlive: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()

        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []   // music can start on its own
        cfg.websiteDataStore = .default()                   // saves are kept between launches
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        if #available(macOS 12.3, *) { cfg.preferences.isElementFullscreenEnabled = true }

        // Notes any error in the game (kept in errors.log, and used by the blank-screen check below).
        let catcher = "window.__errs=[];const __note=m=>{__errs.push(m);try{webkit.messageHandlers.mmerr.postMessage(m)}catch(e){}};addEventListener('error',e=>__note(String(e.message)+' @'+e.lineno+':'+e.colno));addEventListener('unhandledrejection',e=>__note('promise: '+String(e.reason)));"
        cfg.userContentController.addUserScript(WKUserScript(source: catcher, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController.add(self, name: "mmerr")
        web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        web.allowsMagnification = true
        web.setValue(false, forKey: "drawsBackground")       // no white flash while loading
        if #available(macOS 13.3, *) { web.isInspectable = true }

        window = GameWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 860),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = appName
        window.minSize = NSSize(width: 480, height: 400)
        window.backgroundColor = NSColor(calibratedRed: 0.07, green: 0.06, blue: 0.14, alpha: 1)
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = web
        window.center()
        window.setFrameAutosaveName("MelodyMeadowWindow")   // remembers size and place
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        showStartScreen()
        DispatchQueue.global(qos: .userInitiated).async {
            // First get the newest game (if there is one and we're online), so it opens straight away.
            if selfTestOut == nil && diagOut == nil {
                GameUpdater(dataDir: self.dataDir).run { text in
                    DispatchQueue.main.async { self.setStartStatus(text) }
                }
            }
            let ok = self.server.ensureRunning()
            DispatchQueue.main.async {
                if ok {
                    self.web.load(URLRequest(url: gameURL))
                } else {
                    // No server (very unusual): play from the file. Spotify login needs the server.
                    let f = Bundle.main.resourceURL!.appendingPathComponent("game.html")
                    self.web.loadFileURL(f, allowingReadAccessTo: f.deletingLastPathComponent())
                }
                if selfTestOut != nil { self.runSelfTest(serverOK: ok) }
                if diagOut != nil { self.runDiag(serverOK: ok) }
            }
        }

        // Keep the server awake while the app is open (the game pings it too, but a
        // hidden window's timers can be slowed down), and restart it if it stopped.
        keepAlive = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            DispatchQueue.global(qos: .utility).async { self?.server.ensureRunning() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ note: Notification) {
        // Give the game a moment to save, then stop the server.
        let done = DispatchSemaphore(value: 0)
        web?.evaluateJavaScript("try{dispatchEvent(new Event('pagehide'))}catch(e){}") { _, _ in done.signal() }
        let deadline = Date().addingTimeInterval(1.0)
        while done.wait(timeout: .now()) == .timedOut && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        Thread.sleep(forTimeInterval: 0.3)
        server.stop()
    }

    // ---------- Links and Spotify login ----------
    private func isGame(_ url: URL) -> Bool {
        ((url.host == "127.0.0.1" || url.host == "localhost") && url.port == 5173) || url.isFileURL
    }
    private func isSpotifyLogin(_ url: URL) -> Bool {
        guard let h = url.host else { return false }
        // Spotify's login pages, and the Google/Facebook/Apple sign-in buttons on them
        let hosts = ["accounts.spotify.com", "challenge.spotify.com", "www.spotify.com", "spotify.com",
                     "accounts.google.com", "www.facebook.com", "m.facebook.com", "appleid.apple.com"]
        return hosts.contains(h)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" || scheme == "data" || scheme == "blob" { return decisionHandler(.allow) }
        // Frames inside the game (YouTube, SoundCloud and Spotify players) load as normal.
        if action.targetFrame != nil && action.targetFrame?.isMainFrame == false { return decisionHandler(.allow) }
        if isGame(url) || isSpotifyLogin(url) { return decisionHandler(.allow) }
        // Everything else (spotify: links, web pages) opens in its own app or the browser.
        openOutside(url)
        decisionHandler(.cancel)
    }

    /// Opens a link outside the game. Spotify web links go straight to the Spotify
    /// app when it is installed, so the game never sends you to a website for it.
    func openOutside(_ url: URL) {
        if url.host == "open.spotify.com",
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil {
            let parts = url.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
                .filter { !$0.hasPrefix("intl-") }
            var uri = "spotify:" + parts.map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0 }.joined(separator: ":")
            if parts.isEmpty { uri = "spotify:" }
            if let s = URL(string: uri) { NSWorkspace.shared.open(s); return }
        }
        NSWorkspace.shared.open(url)
    }

    // window.open / links that open a new tab: show them in the browser instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, url.scheme != "about" { openOutside(url) }
        return nil
    }

    // If the page ever fails to load (for example the server was stopped), try again.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation nav: WKNavigation!, withError error: Error) {
        let e = error as NSError
        let failed = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL
        guard e.domain == NSURLErrorDomain, e.code != NSURLErrorCancelled, let u = failed, isGame(u) else { return }
        DispatchQueue.global().async {
            if self.server.ensureRunning() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { webView.load(URLRequest(url: gameURL)) }
            }
        }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // ---------- Start screen ("Updating Melody Meadow…") ----------
    func showStartScreen() {
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        html,body{margin:0;height:100%;background:#231f45;color:#f3f0ff;font:600 18px -apple-system,system-ui,sans-serif}
        body{display:grid;place-items:center;text-align:center}
        h1{font:800 44px/1.05 -apple-system,system-ui,sans-serif;margin:0 0 14px;color:#ffd54f;letter-spacing:1px}
        h1 span{color:#9ccc65}
        #s{color:#bdb5e6;min-height:24px}
        .dots::after{content:'';animation:d 1.2s steps(4) infinite}@keyframes d{0%{content:''}25%{content:'.'}50%{content:'..'}75%{content:'...'}}
        </style></head><body><div><h1>Melody <span>Meadow</span></h1><div id="s" class="dots">Starting</div></div>
        <script>function setS(t){document.getElementById('s').textContent=t}</script></body></html>
        """
        web.loadHTMLString(html, baseURL: nil)
    }
    func setStartStatus(_ text: String) {
        let safe = text.replacingOccurrences(of: "'", with: "")
        web.evaluateJavaScript("setS('\(safe)')", completionHandler: nil)
    }

    // ---------- Never a blank garden ----------
    let dataDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Floating Garden")
    var triedBundled = false

    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "mmerr", let text = message.body as? String else { return }
        let line = "\(Date()) \(text)\n"
        let log = dataDir.appendingPathComponent("errors.log")
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
        else { try? line.write(to: log, atomically: true, encoding: .utf8) }
    }

    func webView(_ webView: WKWebView, didFinish nav: WKNavigation!) {
        guard selfTestOut == nil, diagOut == nil, webView.url.map(isGame) == true else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.checkGarden() }
    }

    /// If the garden is still blank a few seconds after loading, the game hit a problem.
    /// A downloaded update is set aside and the copy built into the app is used instead;
    /// if that is blank too, the error is shown so it can be fixed.
    func checkGarden() {
        let js = "(()=>{const c=document.querySelector('canvas');if(!c)return JSON.stringify({lit:-1,errs:window.__errs||[]});let lit=1;try{const d=c.getContext('2d').getImageData(0,0,c.width,c.height).data;let n=0;for(let i=0;i<d.length;i+=16)if(d[i]+d[i+1]+d[i+2]>30)n++;lit=n/(d.length/16)}catch(e){}return JSON.stringify({lit,errs:window.__errs||[]})})()"
        web.evaluateJavaScript(js) { v, _ in
            guard let s = v as? String, let d = s.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
            let lit = (o["lit"] as? Double) ?? 1
            let errs = (o["errs"] as? [String]) ?? []
            guard lit < 0.01 else { return }   // the garden is drawing: all good
            let bundled = (try? String(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("version.txt"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            URLSession.shared.dataTask(with: gameURL.appendingPathComponent("fgver")) { data, _, _ in
                let served = data.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                DispatchQueue.main.async {
                    if !self.triedBundled && !served.isEmpty && served != bundled {
                        self.triedBundled = true
                        let upd = self.dataDir.appendingPathComponent("update")
                        try? FileManager.default.createDirectory(at: upd, withIntermediateDirectories: true)
                        try? served.write(to: upd.appendingPathComponent("skip.txt"), atomically: true, encoding: .utf8)
                        self.web.load(URLRequest(url: gameURL))
                    } else {
                        self.showProblem(errs)
                    }
                }
            }.resume()
        }
    }

    func showProblem(_ errs: [String]) {
        let a = NSAlert()
        a.messageText = "The garden didn't load"
        a.informativeText = "Melody Meadow hit a problem drawing the garden. Please take a screenshot of this message and send it so it can be fixed.\n\n" +
            (errs.isEmpty ? "No error message was given." : errs.prefix(4).joined(separator: "\n")) +
            "\n\nmacOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        a.addButton(withTitle: "Reload"); a.addButton(withTitle: "Close")
        a.beginSheetModal(for: window) { r in if r == .alertFirstButtonReturn { self.reloadGame() } }
    }

    // ---------- Pop-ups and file pickers the game uses ----------
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = appName; a.informativeText = message
        a.addButton(withTitle: "OK")
        a.beginSheetModal(for: window) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = appName; a.informativeText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { r in completionHandler(r == .alertFirstButtonReturn) }
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let a = NSAlert(); a.messageText = appName; a.informativeText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultText ?? ""
        a.accessoryView = field
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { r in completionHandler(r == .alertFirstButtonReturn ? field.stringValue : nil) }
    }
    // "Add songs" and "Add a folder" buttons
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        p.canChooseFiles = !parameters.allowsDirectories
        p.beginSheetModal(for: window) { r in completionHandler(r == .OK ? p.urls : nil) }
    }

    // ---------- Menus (Copy/Paste need these, for pasting links) ----------
    private func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(); let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }; top.submenu = m; main.addItem(top)
            if title == "Window" { NSApp.windowsMenu = m }
        }
        func item(_ t: String, _ a: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
        }
        sub(appName, [
            item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""),
            .separator(),
            item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q"),
        ])
        sub("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        sub("View", [
            item("Reload Game", #selector(reloadGame), "r"),
            item("Actual Size", #selector(zoomReset), "0"),
            item("Zoom In", #selector(zoomIn), "="),
            item("Zoom Out", #selector(zoomOut), "-"),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        sub("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:)), ""),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        NSApp.mainMenu = main
    }
    @objc func reloadGame() { web.load(URLRequest(url: gameURL)) }
    @objc func zoomReset() { web.pageZoom = 1 }
    @objc func zoomIn() { web.pageZoom = min(web.pageZoom + 0.1, 2) }
    @objc func zoomOut() { web.pageZoom = max(web.pageZoom - 0.1, 0.5) }

    // ---------- Build check (only when MM_SELFTEST is set) ----------
    // Waits for the game to load, checks it from the inside, saves a picture of
    // the window next to the report, then quits.
    private func runSelfTest(serverOK: Bool) {
        let out = URL(fileURLWithPath: selfTestOut!)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            let js = """
            (async () => {
              const r = { title: document.title, url: location.href,
                          app: location.protocol === 'http:' && /^(127\\.0\\.0\\.1|localhost)$/.test(location.hostname),
                          canvas: !!document.querySelector('canvas'), slots: !!document.getElementById('slots') };
              try { r.ping = (await fetch('/ping', {cache:'no-store'})).status; } catch (e) { r.ping = String(e); }
              try { r.sp = (await fetch('/sp/state', {headers:{'X-FG':'1'}, cache:'no-store'})).status; } catch (e) { r.sp = String(e); }
              try { const rb = await fetch('/fgsave', {method:'GET', headers:{'X-FG':'1'}, cache:'no-store'}); const body = await rb.text(); r.backup = (await fetch('/fgsave', {method:'POST', headers:{'X-FG':'1','Content-Type':'application/json'}, body: body.startsWith('{') ? body : '{}'})).ok; } catch (e) { r.backup = String(e); }
              try { r.saveGet = (await fetch('/fgsave', {headers:{'X-FG':'1'}, cache:'no-store'})).status; } catch (e) { r.saveGet = String(e); }
              try { localStorage.setItem('mm-test', '1'); r.storage = localStorage.getItem('mm-test') === '1'; localStorage.removeItem('mm-test'); } catch (e) { r.storage = String(e); }
              try { await navigator.requestMediaKeySystemAccess('com.widevine.alpha', [{videoCapabilities:[{contentType:'video/mp4; codecs="avc1.42E01E"'}]}]); r.widevine = true; } catch (e) { r.widevine = false; }
              r.audio = new Audio().canPlayType('audio/mpeg');
              return JSON.stringify(r);
            })()
            """
            self.web.callAsyncJavaScript("return await \(js)", arguments: [:], in: nil, in: .page) { result in
                var report = "serverOK=\(serverOK)\n"
                switch result {
                case .success(let v): report += "js=\(v)\n"
                case .failure(let e): report += "jsError=\(e)\n"
                }
                try? report.write(to: out, atomically: true, encoding: .utf8)
                self.web.takeSnapshot(with: nil) { img, _ in
                    self.savePNG(img, out.deletingPathExtension().appendingPathExtension("png"))
                    self.themeTests(["glow", "cute", "classic", "tuff"], out: out)
                }
            }
        }
    }
}

extension AppDelegate {
    /// Writes what the game looks like from the inside (errors, version, canvas) without changing anything.
    func runDiag(serverOK: Bool) {
        let out = URL(fileURLWithPath: diagOut!)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            let js = "(()=>{const c=document.querySelector('canvas');let lit='?';try{const d=c.getContext('2d').getImageData(0,0,c.width,c.height).data;let n=0;for(let i=0;i<d.length;i+=4)if(d[i]+d[i+1]+d[i+2]>60)n++;lit=(n/(d.length/4)).toFixed(3)}catch(e){lit='err '+e}const ls={};try{for(let i=0;i<localStorage.length;i++){const k=localStorage.key(i);ls[k]=k==='fg-theme'||k==='fg-seen-ver'?localStorage.getItem(k):localStorage.getItem(k).length}}catch(e){}let gv='?';try{gv=GAME_VERSION}catch(e){gv='err '+e}return JSON.stringify({title:document.title,gv,ua:navigator.userAgent,dpr:devicePixelRatio,w:innerWidth,h:innerHeight,cw:c&&c.width,ch:c&&c.height,lit,errs:window.__errs||[],ls,buttons:[...document.querySelectorAll('#tools button')].map(b=>b.textContent).slice(0,12)})})()"
            self.web.evaluateJavaScript(js) { v, e in
                let txt = "serverOK=\(serverOK)\nmacOS=\(ProcessInfo.processInfo.operatingSystemVersionString)\ndiag=\(v ?? "nil")\nerr=\(e.map { "\($0)" } ?? "")\n"
                try? txt.write(to: out, atomically: true, encoding: .utf8)
                self.web.takeSnapshot(with: nil) { img, _ in
                    self.savePNG(img, out.deletingPathExtension().appendingPathExtension("png"))
                    NSApp.terminate(nil)
                }
            }
        }
    }

    func savePNG(_ img: NSImage?, _ url: URL) {
        if let img = img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: url) }
    }
    func appendReport(_ line: String, _ out: URL) {
        let old = (try? String(contentsOf: out, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: out, atomically: true, encoding: .utf8)
    }
    /// Plays a game in each theme and checks the garden really draws (not a black box).
    func themeTests(_ themes: [String], out: URL) {
        guard let th = themes.first else { NSApp.terminate(nil); return }
        let setup = "localStorage.setItem('fg-theme','\(th)');localStorage.setItem('fg-tut-done','1');localStorage.setItem('fg-intro-seen','1');try{localStorage.setItem('fg-seen-ver',GAME_VERSION)}catch(e){};1"
        web.evaluateJavaScript(setup) { _, _ in
            self.web.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                let start = "(()=>{const b=[...document.querySelectorAll('#slotlist button')][0];if(b)b.click();return 1})()"
                self.web.evaluateJavaScript(start) { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        let check = "(()=>{const c=document.querySelector('canvas');let lit='?';try{const d=c.getContext('2d').getImageData(0,0,c.width,c.height).data;let n=0;for(let i=0;i<d.length;i+=4)if(d[i]+d[i+1]+d[i+2]>60)n++;lit=(n/(d.length/4)).toFixed(3)}catch(e){lit='err '+e}return JSON.stringify({theme:document.body.className,lit,errs:(window.__errs||[]).slice(0,8)})})()"
                        self.web.evaluateJavaScript(check) { v, e in
                            self.appendReport("theme-\(th)=\(v ?? "nil") \(e.map { "\($0)" } ?? "")", out)
                            self.web.takeSnapshot(with: nil) { img, _ in
                                self.savePNG(img, out.deletingLastPathComponent().appendingPathComponent("selftest-\(th).png"))
                                self.themeTests(Array(themes.dropFirst()), out: out)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A window that doesn't beep when a game key (W, A, S, D...) isn't used by anything else.
final class GameWindow: NSWindow {
    override func noResponder(for eventSelector: Selector) {
        if eventSelector == #selector(NSResponder.keyDown(with:)) { return }
        super.noResponder(for: eventSelector)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)   // its own Dock icon and menu bar
let delegate = AppDelegate()
app.delegate = delegate
app.run()
