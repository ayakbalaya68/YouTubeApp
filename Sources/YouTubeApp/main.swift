import AppKit
import WebKit

private let homeURL = URL(string: "https://www.youtube.com")!
// Safari user agent so YouTube serves the full desktop site. It names the installed Safari's
// version so YouTube serves its current, leaner build instead of one for an older browser.
private let safariUA: String = {
    let version =
        (NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist")?[
            "CFBundleShortVersionString"] as? String) ?? "18.0"
    return
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"
}()

final class BrowserWindowController: NSWindowController, WKNavigationDelegate, WKUIDelegate,
    WKScriptMessageHandler
{
    let webView: WKWebView
    /// Called with "cast" or "pair" from the injected player menu.
    var onPlayerMessage: ((String) -> Void)?
    /// Called with the now-playing state reported by the page.
    var onNowPlaying: (([String: Any]) -> Void)?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if type == "np" { onNowPlaying?(body); return }
        onPlayerMessage?(type)
    }

    init(url: URL = homeURL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()  // persistent cookies -> stay signed in
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = safariUA
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        // Restore the last zoom level (controls how many videos fit per row).
        if let z = UserDefaults.standard.object(forKey: zoomDefaultsKey) as? Double, z > 0 {
            webView.pageZoom = CGFloat(z)
        }
        // Keep playing when the lid closes or the display sleeps: by default WebKit treats an
        // occluded window as a hidden page and suspends its media.
        if webView.responds(to: NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")) {
            webView.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = "YouTube"
        window.setFrameAutosaveName("YouTubeMainWindow")
        window.collectionBehavior.insert(.fullScreenPrimary)

        // Web view, with a thin progress bar on top and a status overlay for slow/failed loads.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
        statusOverlay.frame = container.bounds
        statusOverlay.autoresizingMask = [.width, .height]
        statusOverlay.isHidden = true
        container.addSubview(statusOverlay)
        progressBar.frame = NSRect(x: 0, y: container.bounds.height - 3, width: container.bounds.width, height: 3)
        progressBar.autoresizingMask = [.width, .minYMargin]
        progressBar.isHidden = true
        container.addSubview(progressBar)
        window.contentView = container
        window.center()
        super.init(window: window)

        statusOverlay.onRetry = { [weak self] in self?.retryNow() }
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] web, _ in
            DispatchQueue.main.async { self?.progressBar.progress = web.estimatedProgress }
        }
        loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] web, _ in
            DispatchQueue.main.async { self?.progressBar.isHidden = !web.isLoading }
        }

        webView.navigationDelegate = self
        webView.uiDelegate = self
        let ucc = webView.configuration.userContentController
        ucc.addUserScript(
            WKUserScript(source: alwaysVisibleScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(
            WKUserScript(source: preconnectScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addUserScript(
            WKUserScript(source: playerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        ucc.addUserScript(
            WKUserScript(source: resumePositionScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        ucc.addUserScript(
            WKUserScript(source: nowPlayingScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        ucc.add(self, name: "tv")
        load(url)
    }

    required init?(coder: NSCoder) { fatalError() }

    // Keep YouTube / Google sign-in inside the app; send other links to the default browser.
    private func isInternal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        let allowed = ["youtube.com", "youtu.be", "google.com", "gstatic.com", "googleusercontent.com", "ytimg.com", "googlevideo.com", "youtube-nocookie.com", "accounts.google.com", "google.com.tr"]
        return allowed.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        if let url = action.request.url, action.targetFrame?.isMainFrame ?? true,
            url.scheme?.hasPrefix("http") == true, !isInternal(url)
        {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // target=_blank links: open in the same view (or externally).
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url {
            if isInternal(url) { webView.load(URLRequest(url: url)) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    private let progressBar = LoadProgressBar()
    private let statusOverlay = LoadStatusOverlay()
    private var progressObservation: NSKeyValueObservation?
    private var loadingObservation: NSKeyValueObservation?
    /// True once a page has been committed, so later failures don't hide a usable page.
    private var hasContent = false
    /// The last main-frame URL we tried to load, used by retries.
    private var targetURL = homeURL
    private var slowTimer: Timer?
    private var pendingRetry: DispatchWorkItem?

    private func load(_ url: URL) {
        targetURL = url
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        webView.load(req)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        NSLog("[YT] start %@", webView.url?.absoluteString ?? "-")
        if let url = webView.url { targetURL = url }
        slowTimer?.invalidate()
        guard !hasContent else { return }
        // Nothing on screen yet: after a few seconds, say that we're still loading.
        slowTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            guard let self, !self.hasContent, self.statusOverlay.isHidden else { return }
            self.statusOverlay.show(.slow)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        NSLog("[YT] commit %@", webView.url?.absoluteString ?? "-")
        hasContent = true
        slowTimer?.invalidate()
        statusOverlay.hide()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        NSLog("[YT] finish %@", webView.url?.absoluteString ?? "-")
        retries = 0
        window?.title = webView.title?.isEmpty == false ? webView.title! : "YouTube"
    }

    /// Cancellations (a newer navigation replaced this one) are not real failures.
    private func isCancellation(_ error: Error) -> Bool {
        let ns = error as NSError
        return (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled)
            || (ns.domain == "WebKitErrorDomain" && ns.code == 102)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        NSLog("[YT] fail provisional %@", error.localizedDescription)
        guard !isCancellation(error) else { return }
        slowTimer?.invalidate()
        if !hasContent { statusOverlay.show(.failed(loadErrorMessage(error))) }
        retryLater()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        NSLog("[YT] fail %@", error.localizedDescription)
    }

    // A crashed web content process leaves a blank white view: reload it.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        NSLog("[YT] web content process terminated, reloading")
        hasContent = false
        if webView.url != nil { webView.reload() } else { load(homeURL) }
    }

    private var retries = 0
    private func retryLater() {
        retries += 1
        let delay = Double(min(retries, 5)) * 2
        NSLog("[YT] retry #%d in %.0fs", retries, delay)
        pendingRetry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.webView.stopLoading()
            self.load(self.targetURL)
        }
        pendingRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func loadHome() { load(homeURL) }

    /// "Tekrar Dene": retry immediately and reset the backoff.
    private func retryNow() {
        pendingRetry?.cancel()
        retries = 0
        statusOverlay.show(.slow)
        webView.stopLoading()
        load(targetURL)
    }
}

let zoomDefaultsKey = "pageZoom"

private extension NSToolbarItem.Identifier {
    static let back = Self("back"), forward = Self("forward"), home = Self("home"), tv = Self("tv")
    static let zoomOut = Self("zoomOut"), zoomIn = Self("zoomIn")
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSToolbarDelegate, NSMenuItemValidation {
    var controller: BrowserWindowController!
    private let tv = LoungeClient.shared
    private let nowPlaying = NowPlayingManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Show the logo as-is in the Dock (no light rounded-square background).
        if let path = Bundle.main.path(forResource: "Logo", ofType: "png"), let logo = NSImage(contentsOfFile: path) {
            let side: CGFloat = 512
            NSApp.applicationIconImage = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
                let box = side * 0.92
                let scale = min(box / logo.size.width, box / logo.size.height)
                let w = logo.size.width * scale, h = logo.size.height * scale
                logo.draw(in: NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
                return true
            }
        }
        buildMenu()
        // Optional start URL: `YouTube https://www.youtube.com/watch?v=...`
        let startURL = CommandLine.arguments.dropFirst().compactMap(URL.init(string:))
            .first { $0.scheme?.hasPrefix("http") == true }
        controller = BrowserWindowController(url: startURL ?? homeURL)
        if ProcessInfo.processInfo.environment["YT_DEBUG"] != nil {
            Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                self?.web.evaluateJavaScript(
                    "JSON.stringify({tv: document.querySelectorAll('.yt-tv-cast').length, installed: !!window.__ytTVInstalled, airplay: [...document.querySelectorAll('.ytp-right-controls button')].map(b => (b.className + '|' + (b.getAttribute('aria-label')||b.title||'')).slice(0,80))})"
                ) { r, e in NSLog("[YT] debug %@", (r as? String) ?? e?.localizedDescription ?? "-") }
            }
        }
        controller.onPlayerMessage = { [weak self] type in
            switch type {
            case "cast": self?.castToTV()
            case "pair": self?.pairTV(thenCast: true)
            default: break
            }
        }
        controller.onNowPlaying = { [weak self] body in
            self?.nowPlaying.update(
                title: (body["title"] as? String) ?? "YouTube",
                artist: "YouTube",
                playing: (body["playing"] as? Bool) ?? false,
                time: (body["time"] as? Double) ?? 0,
                duration: (body["duration"] as? Double) ?? 0)
        }
        nowPlaying.onCommand = { [weak self] cmd in
            guard let self else { return }
            let js: String
            switch cmd {
            case "play": js = "document.querySelector('video')?.play()"
            case "pause": js = "document.querySelector('video')?.pause()"
            case "toggle":
                js = "(() => { const v = document.querySelector('video'); if (v) { v.paused ? v.play() : v.pause(); } })()"
            case "next": js = "document.querySelector('.ytp-next-button')?.click()"
            case "previous": js = "document.querySelector('.ytp-prev-button')?.click()"
            default: js = ""
            }
            if !js.isEmpty { self.web.evaluateJavaScript(js) }
        }
        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        controller.window?.toolbar = toolbar
        controller.window?.toolbarStyle = .unified
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.back, .forward, .home, .zoomOut, .zoomIn, .flexibleSpace, .tv]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let specs: [NSToolbarItem.Identifier: (String, String, Selector)] = [
            .back: ("Geri", "chevron.left", #selector(goBack)),
            .forward: ("İleri", "chevron.right", #selector(goForward)),
            .home: ("Ana Sayfa", "house", #selector(goHome)),
            .zoomOut: ("Küçült", "minus.magnifyingglass", #selector(zoomOut)),
            .zoomIn: ("Büyüt", "plus.magnifyingglass", #selector(zoomIn)),
            .tv: ("TV'de Oynat", "tv", #selector(castToTV)),
        ]
        guard let (label, symbol, action) = specs[id] else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = label
        let tips: [NSToolbarItem.Identifier: String] = [
            .tv: "Bu videoyu TizenTube / YouTube TV'de oynat",
            .zoomOut: "Küçült — satırda daha çok video (⌘−)",
            .zoomIn: "Büyüt — satırda daha az video (⌘+)",
        ]
        item.toolTip = tips[id] ?? label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.target = self
        item.action = action
        item.isBordered = true
        return item
    }

    // MARK: TV (TizenTube via "Link with TV code")

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    @objc func pairTVMenu() { pairTV(thenCast: false) }

    func pairTV(thenCast: Bool) {
        let a = NSAlert()
        a.messageText = "TV'ye Bağlan (TizenTube)"
        a.informativeText =
            "TV'de TizenTube'u açın: Ayarlar → \"TV kodu ile bağla\" (Link with TV code). Ekranda görünen 12 haneli kodu girin."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "123 456 789 012"
        a.accessoryView = field
        a.addButton(withTitle: "Bağlan")
        a.addButton(withTitle: "Vazgeç")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let code = field.stringValue
        Task { @MainActor in
            do {
                let s = try await tv.pair(code: code)
                if thenCast, youTubeIDs(from: web.url) != nil {
                    castToTV()
                } else {
                    alert("Bağlandı", "\"\(s.name)\" ile bağlantı kuruldu. Bir video açıp TV düğmesine (⌘⇧T) basın.")
                }
            } catch {
                alert("Bağlanamadı", error.localizedDescription)
            }
        }
    }

    @objc func castToTV() {
        guard tv.screen != nil else { return pairTV(thenCast: true) }
        guard let ids = youTubeIDs(from: web.url) else {
            return alert("Video yok", "Önce oynatmak istediğiniz videoyu açın.")
        }
        // Take the current position and pause locally, then hand off to the TV.
        web.evaluateJavaScript(
            "(() => { const v = document.querySelector('video'); if (!v) return 0; v.pause(); return v.currentTime; })()"
        ) { [weak self] result, _ in
            guard let self else { return }
            let t = (result as? Double) ?? 0
            Task { @MainActor in
                do {
                    try await self.tv.play(videoId: ids.video, at: t, listId: ids.list)
                } catch {
                    self.alert("TV'de oynatılamadı", error.localizedDescription)
                }
            }
        }
    }

    private func tvCommand(_ cmd: String) {
        guard tv.screen != nil else { return pairTV(thenCast: false) }
        Task { @MainActor in
            do { try await tv.send(cmd) } catch { alert("TV komutu başarısız", error.localizedDescription) }
        }
    }
    @objc func tvPlay() { tvCommand("play") }
    @objc func tvPause() { tvCommand("pause") }
    @objc func tvNext() { tvCommand("next") }
    @objc func tvPrevious() { tvCommand("previous") }

    @objc func unpairTV() {
        let name = tv.screen?.name ?? "TV"
        tv.screen = nil
        alert("Bağlantı kaldırıldı", "\"\(name)\" ile bağlantı kaldırıldı.")
    }

    @objc func airPlayHelp() {
        alert(
            "AirPlay",
            "Videoyu Samsung TV'nin AirPlay alıcısına göndermek için oynatıcıdaki AirPlay simgesini kullanın. TizenTube'da oynatmak için TV düğmesini (⌘⇧T) kullanın; bu, TV'deki TizenTube uygulamasını doğrudan kontrol eder."
        )
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(unpairTV), #selector(tvPlay), #selector(tvPause), #selector(tvNext), #selector(tvPrevious):
            return tv.screen != nil
        case #selector(pairTVMenu):
            item.title = tv.screen.map { "Bağlı: \($0.name) — Başka TV'ye Bağlan…" } ?? "TV'ye Bağlan (TizenTube)…"
            return true
        default:
            return true
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { controller.showWindow(nil) }
        return true
    }

    private var web: WKWebView { controller.webView }

    @objc func goBack() { web.goBack() }
    @objc func goForward() { web.goForward() }
    @objc func reload() { web.reload() }
    @objc func goHome() { controller.loadHome() }
    private func saveZoom() { UserDefaults.standard.set(Double(web.pageZoom), forKey: zoomDefaultsKey) }
    @objc func zoomIn() { web.pageZoom = min(3.0, web.pageZoom + 0.1); saveZoom() }
    @objc func zoomOut() { web.pageZoom = max(0.3, web.pageZoom - 0.1); saveZoom() }
    @objc func zoomReset() { web.pageZoom = 1; saveZoom() }
    @objc func copyURL() {
        guard let url = web.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }
    @objc func openInBrowser() { if let url = web.url { NSWorkspace.shared.open(url) } }

    /// ⌘Q: pause playback and hide instead of quitting, so the next open is instant (the page
    /// stays loaded). ⌥⌘Q, the Dock's Quit, logout and shutdown still quit for real.
    @objc func closeToBackground() {
        web.evaluateJavaScript("document.querySelectorAll('video').forEach(v => v.pause())")
        NSApp.hide(nil)
    }
    @objc func focusSearch() {
        web.evaluateJavaScript(
            "document.querySelector('input[name=search_query]')?.focus()")
    }

    private func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            main.addItem(item)
        }
        func mi(_ t: String, _ s: Selector?, _ k: String, _ m: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: k)
            i.keyEquivalentModifierMask = m
            return i
        }

        add("YouTube", [
            mi("Hide YouTube", #selector(NSApplication.hide(_:)), "h"),
            mi("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            mi("Quit YouTube", #selector(closeToBackground), "q"),
            mi("Tamamen Çık", #selector(NSApplication.terminate(_:)), "q", [.command, .option]),
        ])
        add("Edit", [
            mi("Undo", Selector(("undo:")), "z"),
            mi("Redo", Selector(("redo:")), "Z"),
            .separator(),
            mi("Cut", #selector(NSText.cut(_:)), "x"),
            mi("Copy", #selector(NSText.copy(_:)), "c"),
            mi("Paste", #selector(NSText.paste(_:)), "v"),
            mi("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            mi("Search YouTube", #selector(focusSearch), "f"),
            mi("Copy Page Link", #selector(copyURL), "c", [.command, .shift]),
        ])
        add("View", [
            mi("Reload", #selector(reload), "r"),
            .separator(),
            mi("Zoom In", #selector(zoomIn), "+"),
            mi("Zoom Out", #selector(zoomOut), "-"),
            mi("Actual Size", #selector(zoomReset), "0"),
            .separator(),
            mi("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        add("History", [
            mi("Back", #selector(goBack), "["),
            mi("Forward", #selector(goForward), "]"),
            mi("Home", #selector(goHome), "H", [.command, .shift]),
            .separator(),
            mi("Open in Default Browser", #selector(openInBrowser), "o", [.command, .shift]),
        ])
        add("TV", [
            mi("TV'ye Bağlan (TizenTube)…", #selector(pairTVMenu), ""),
            mi("Bu Videoyu TV'de Oynat", #selector(castToTV), "T", [.command, .shift]),
            .separator(),
            mi("TV: Oynat", #selector(tvPlay), ""),
            mi("TV: Duraklat", #selector(tvPause), ""),
            mi("TV: Sonraki", #selector(tvNext), ""),
            mi("TV: Önceki", #selector(tvPrevious), ""),
            .separator(),
            mi("AirPlay Hakkında", #selector(airPlayHelp), ""),
            mi("TV Bağlantısını Kaldır", #selector(unpairTV), ""),
        ])
        add("Window", [
            mi("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            mi("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
