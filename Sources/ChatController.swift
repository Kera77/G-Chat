import AppKit
import WebKit
import UserNotifications
import os

let log = Logger(subsystem: "local.gchat", category: "app")

/// A web Notification API-t natív értesítésre cserélő shim (a WKWebView nem támogatja a web értesítéseket).
let notificationShim = #"""
(() => {
  const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.gchatNotify;
  if (!h) return;
  const live = new Map();
  class GChatNotification extends EventTarget {
    constructor(title, opts = {}) {
      super();
      this.title = String(title); this.body = String(opts.body || ''); this.tag = String(opts.tag || '');
      this.data = opts.data; this.icon = opts.icon || '';
      this.onclick = this.onclose = this.onshow = this.onerror = null;
      this._id = this.tag || ('n' + Date.now() + Math.random().toString(36).slice(2));
      live.set(this._id, this);
      if (live.size > 200) live.delete(live.keys().next().value);
      h.postMessage({ type: 'show', id: this._id, title: this.title, body: this.body });
    }
    close() { live.delete(this._id); h.postMessage({ type: 'close', id: this._id }); }
    static get permission() { return 'granted'; }
    static requestPermission(cb) { if (cb) cb('granted'); return Promise.resolve('granted'); }
  }
  GChatNotification.maxActions = 0;
  window.Notification = GChatNotification;
  window.__gchatNotifClick = (id) => {
    const n = live.get(id);
    if (!n) return;
    live.delete(id);
    const e = new Event('click');
    n.dispatchEvent(e);
    if (typeof n.onclick === 'function') n.onclick(e);
  };
  if (window.ServiceWorkerRegistration) {
    ServiceWorkerRegistration.prototype.showNotification = function (title, opts) {
      new GChatNotification(title, opts); return Promise.resolve();
    };
    ServiceWorkerRegistration.prototype.getNotifications = function () { return Promise.resolve([]); };
  }
  // Badging API: a Chat így jelzi az olvasatlanokat egy telepített web appban (mint a Safari "Add to Dock").
  navigator.setAppBadge = (n) => { h.postMessage({ type: 'badge', id: '', count: n === undefined ? -1 : Number(n) || 0 }); return Promise.resolve(); };
  navigator.clearAppBadge = () => { h.postMessage({ type: 'badge', id: '', count: 0 }); return Promise.resolve(); };
  const mm = window.matchMedia.bind(window);
  window.matchMedia = (q) => /display-mode:\s*standalone/.test(String(q)) ? mm('all') : mm(q);
  const perms = navigator.permissions;
  if (perms && perms.query) {
    const q = perms.query.bind(perms);
    perms.query = (d) => (d && d.name === 'notifications')
      ? Promise.resolve({ state: 'granted', status: 'granted', onchange: null,
                          addEventListener() {}, removeEventListener() {} })
      : q(d);
  }
})();
"""#

/// Küldéskor ugró beszélgetés javítása (Beállítások → kapcsolható). Küldés után kb. 0,4 mp-cel, amikor a „Küldés…”
/// blokk véglegessé válik, WebKitben a lista egy üzenetnyit visszagörget, pedig a tartalom magassága nem változott.
/// Ha a lista az alján állt, és felhasználói mozdulat nélkül, változatlan magasság mellett mozdulna el, visszatesszük
/// az aljára (a scroll esemény a kirajzolás előtt fut, így nem látszik). A `jsname` a Google oldalához kötött.
private let sendJumpFix = #"""
(() => {
  if (window.__gchatFixJumpInstalled) return;
  window.__gchatFixJumpInstalled = true;
  let input = 0;
  const mark = (e) => { if (!(e.type === 'keydown' && e.target.closest && e.target.closest('[role=textbox]'))) input = Date.now(); };
  for (const t of ['wheel', 'touchstart', 'mousedown', 'keydown']) addEventListener(t, mark, { capture: true, passive: true });
  const state = new WeakMap();
  addEventListener('scroll', (e) => {
    const el = e.target;
    if (!(el instanceof Element) || !el.matches('[jsname="iyUusd"]')) return;
    const prev = state.get(el);
    const now = { h: el.scrollHeight, bottom: el.scrollTop + el.clientHeight >= el.scrollHeight - 2 };
    if (window.__gchatFixJump && prev && prev.bottom && !now.bottom && now.h === prev.h && Date.now() - input > 600) {
      el.scrollTop = el.scrollHeight;
      return;
    }
    state.set(el, now);
  }, true);
})();
"""#

/// Jobbklikknél a kurzor alatti kép címét elküldi a natív oldalnak (a saját Kép másolása / letöltése menühöz).
private let contextImageProbe = #"""
addEventListener('contextmenu', (e) => {
  const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.gchatNotify;
  if (!h) return;
  const img = (e.target.closest && e.target.closest('img'))
    || document.elementsFromPoint(e.clientX, e.clientY).find((el) => el.tagName === 'IMG');
  h.postMessage({ type: 'contextImage', id: '', src: img ? (img.currentSrc || img.src || '') : '' });
}, true);
"""#

/// Az oldalsáv sorai `content-visibility: auto`-k; mappa nyitása/csukása után a WebKit nem számolja újra, melyik
/// látszik, így üresek maradnak, amíg az egér rájuk nem megy. A sorokon kikapcsoljuk. A `jsname` a Google oldalához kötött.
private let sidebarRowsFix = #"""
document.documentElement.appendChild(document.createElement('style')).textContent =
  '[jsname="CmABtb"] { content-visibility: visible !important; }';
"""#

/// Van-e elküldetlen szöveg valamelyik üzenetmezőben.
let hasDraftJS = #"""
[...document.querySelectorAll('[role=textbox][contenteditable=true]')].some((el) => el.innerText.replace(/[\s\u200b\ufeff]/g, '') !== '')
"""#

extension WKWebView {
    /// Az oldal webfolyamatának valós memóriája MB-ban, a tömörített és lemezre tett résszel együtt.
    /// shortcut: privát WebKit-hívások (a sandbox mást nem enged); ha eltűnnek, nil, és nincs memóriajelzés.
    var memoryFootprintMB: UInt64? {
        let list = Selector(("_webContentProcessInfo")), footprint = "physicalFootprint"
        let pool = WKProcessPool.self as AnyObject
        guard responds(to: Selector(("_webProcessIdentifier"))), pool.responds(to: list),
              let pid = value(forKey: "_webProcessIdentifier") as? NSNumber,
              let all = pool.perform(list)?.takeUnretainedValue() as? [NSObject],
              let info = all.first(where: {
                  $0.responds(to: Selector(("pid"))) && $0.value(forKey: "pid") as? NSNumber == pid
              }), info.responds(to: Selector((footprint))) else { return nil }
        return (info.value(forKey: footprint) as? NSNumber).map { $0.uint64Value >> 20 }
    }

    /// Új webfolyamatban tölti újra az oldalt: a sima reload() ugyanabban a folyamatban marad, és a memóriát nem adja vissza.
    /// A betöltést a webViewWebContentProcessDidTerminate indítja.
    /// shortcut: privát WebKit-hívás; ha eltűnik, sima újratöltés.
    func reloadInFreshProcess() {
        let kill = Selector(("_killWebContentProcessAndResetState"))
        if responds(to: kill) { perform(kill) } else { reload() }
    }
}

/// WKWebView, amely megnyitás előtt átadja a jobbklikk-menüt a vezérlőnek.
final class ChatWebView: WKWebView {
    var onContextMenu: ((NSMenu) -> Void)?
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        onContextMenu?(menu)
    }
}

final class ChatController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate,
                            WKScriptMessageHandler, WKDownloadDelegate {
    static let homeURL = URL(string: "https://chat.google.com/")!

    let window: NSWindow
    let webView: ChatWebView
    /// A címsor jobb szélén: Újraindítás gomb, előtte felirat, ha a G-Chat memóriája magas (látható ablakot nem töltünk újra magától).
    private let memoryBanner = NSTitlebarAccessoryViewController()
    private let memoryLabel = NSTextField(labelWithString: "Magas memóriahasználat")
    private var popups: [NSWindow] = []
    private var notificationFrames: [String: WKFrameInfo] = [:]
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    /// Vágólapra szánt képletöltések (ideiglenes fájlba mennek, nem a Letöltések mappába).
    private var clipboardDownloads: Set<ObjectIdentifier> = []
    private var contextImage: URL?
    /// Alszik: a webfolyamat leállítva, az értesítéseket és a Dock-számot addig az olvasó ablak adja.
    private var asleep = false
    /// Leálláskor a web view elfelejti a címét; ébredéskor ezt tölti vissza.
    private var sleepingURL: URL?
    /// Az ablak kis méretre váltott vagy visszajött.
    var onMiniaturizeChange: (() -> Void)?
    private var titleObservation: NSKeyValueObservation?
    /// Ha az oldal a Badging API-t használja, az a pontos szám; a címből olvasás csak tartalék.
    private var usesAppBadge = false

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()  // perzisztens sütik → megmarad a bejelentkezés
        config.applicationNameForUserAgent = Self.applicationName
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = ChatWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Google Chat"
        window.isReleasedWhenClosed = false
        memoryLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        memoryLabel.isHidden = true
        let restart = NSButton(title: "Újraindítás", target: nil, action: #selector(reload))
        restart.controlSize = .small
        restart.bezelStyle = .rounded
        let bannerView = NSStackView(views: [memoryLabel, restart])
        bannerView.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 8)
        bannerView.frame.size = bannerView.fittingSize
        memoryBanner.view = bannerView
        memoryBanner.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(memoryBanner)
        window.contentView = webView
        window.center()
        window.setFrameAutosaveName("GoogleChatMain")

        super.init()

        // A user content controller erősen tartja a handlert; az app teljes élettartamára él, ez rendben van.
        config.userContentController.add(self, name: "gchatNotify")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        window.delegate = self
        restart.target = self
        webView.onContextMenu = { [weak self] in self?.addImageItems(to: $0) }
        applyPageFixes()

        // Az ablak címe az oldalé, mint a Safari web appnál (a Wingmate cím alapján találja meg az ablakot).
        titleObservation = webView.observe(\.title, options: [.initial, .new]) { [weak self] wv, _ in
            guard let self else { return }
            let title = wv.title ?? ""
            self.window.title = title.isEmpty ? "Google Chat" : title
            if !self.usesAppBadge, !self.asleep { DockBadge.set(Self.unreadCount(in: title)) }
        }
        webView.load(URLRequest(url: Self.homeURL))
    }

    /// A User-Agent vége: pontosan olyan, mint a Safarié (az olvasó ablak is ezt használja).
    static var applicationName: String { "Version/\(safariVersion) Safari/605.1.15" }

    /// Az aktuális Safari verziója; ha nem olvasható, a macOS főverziója (Safari 26 óta együtt léptetnek).
    private static var safariVersion: String {
        if let v = Bundle(path: "/Applications/Safari.app")?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            return v
        }
        return "\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0"
    }

    /// "(3) Chat" / "Chat (12)" / "(99+)" → "3" / "12" / "99+"; ha nincs szám, nil.
    static func unreadCount(in title: String) -> String? {
        guard let r = title.range(of: #"\((\d+\+?)\)"#, options: .regularExpression) else { return nil }
        let n = String(title[r].dropFirst().dropLast())
        return n.hasPrefix("0") ? nil : n
    }

    /// Felhasználói szkriptek a beállítások szerint; a betöltött oldalon azonnal is be-/kikapcsolja a javítást.
    func applyPageFixes() {
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: notificationShim, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: contextImageProbe, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: sidebarRowsFix, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let flag = "window.__gchatFixJump = \(Settings.fixSendJump);"
        ucc.addUserScript(WKUserScript(source: flag + sendJumpFix, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView.evaluateJavaScript(flag + sendJumpFix, in: nil, in: .page)
    }

    // MARK: Ablak, menüakciók

    @objc func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    var inCall: Bool {
        webView.cameraCaptureState != .none || webView.microphoneCaptureState != .none
    }

    /// Az ablak olyan Space-en van, amely most valamelyik monitoron látszik (akkor is, ha más ablak takarja).
    var onScreen: Bool {
        guard let id = CGWindowID(exactly: window.windowNumber),
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] else { return false }
        return info.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    func showMemoryWarning(_ show: Bool) {
        guard memoryLabel.isHidden == show else { return }
        memoryLabel.isHidden = !show
        memoryBanner.view.frame.size = memoryBanner.view.fittingSize
    }

    @objc func reload() {
        showMemoryWarning(false)
        if webView.url == nil {
            webView.load(URLRequest(url: Self.homeURL))
        } else if popups.isEmpty {
            webView.reloadInFreshProcess()
        } else {
            webView.reload()  // a felugró ablakok ugyanabban a folyamatban futnak, azok nem állhatnak le
        }
    }

    private var isIdle: Bool { !asleep && !inCall && !onScreen && popups.isEmpty }

    /// Újratölt, ha az ablak egyik monitoron sem látszik, nincs hívás, felugró ablak vagy elküldetlen szöveg.
    func reloadIfIdle(then done: @escaping () -> Void = {}) {
        whenIdle { [weak self] in
            guard let self else { return }
            log.info("main: reload in a fresh process, \(self.webView.memoryFootprintMB ?? 0) MB")
            self.reload()
            done()
        }
    }

    private func whenIdle(_ action: @escaping () -> Void) {
        guard isIdle else { return }
        webView.evaluateJavaScript(hasDraftJS) { [weak self] draft, _ in
            guard let self, self.isIdle, draft as? Bool != true else { return }
            action()
        }
    }

    /// Kis méretben és másik app mögött az oldalra nincs szükség. Aktív appnál kell: a Wingmate ilyenkor a főablakban nyit meg beszélgetést.
    var wantsSleep: Bool { window.isMiniaturized && !NSApp.isActive }

    /// Leállítja a webfolyamatot, ha nincs hívás, felugró ablak vagy elküldetlen szöveg.
    /// shortcut: privát WebKit-hívás; ha eltűnik, az oldal nem alszik el, minden más működik tovább.
    func sleepIfIdle() {
        let kill = Selector(("_killWebContentProcessAndResetState"))
        guard webView.responds(to: kill) else { return }
        whenIdle { [weak self] in
            guard let self, self.wantsSleep else { return }
            log.info("main: asleep, freed \(self.webView.memoryFootprintMB ?? 0) MB")
            self.asleep = true
            self.sleepingURL = self.webView.url
            self.showMemoryWarning(false)
            self.webView.perform(kill)
        }
    }

    /// Ugyanazt az oldalt tölti vissza, amelyiken elaludt.
    func wake() {
        guard asleep else { return }
        log.info("main: awake")
        open(sleepingURL ?? Self.homeURL)
    }

    func open(_ url: URL) {
        asleep = false
        webView.load(URLRequest(url: url))
    }

    func windowDidMiniaturize(_ notification: Notification) { onMiniaturizeChange?() }
    func windowDidDeminiaturize(_ notification: Notification) { onMiniaturizeChange?() }

    @objc func zoomIn() { webView.pageZoom = min(webView.pageZoom + 0.1, 3) }
    @objc func zoomOut() { webView.pageZoom = max(webView.pageZoom - 0.1, 0.5) }
    @objc func resetZoom() { webView.pageZoom = 1 }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        window.orderOut(nil)  // a fő ablak bezárása csak elrejt
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w !== window else { return }
        (w.contentView as? WKWebView)?.stopLoading()
        popups.removeAll { $0 === w }
    }

    // MARK: Értesítések

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let id = body["id"] as? String,
              let type = body["type"] as? String else { return }
        if type == "contextImage" {
            contextImage = (body["src"] as? String).flatMap(URL.init(string:))
            return
        }
        let center = UNUserNotificationCenter.current()
        if type == "badge" {
            let count = body["count"] as? Int ?? 0
            usesAppBadge = true
            DockBadge.set(count < 0 ? "•" : (count == 0 ? nil : "\(count)"))
            return
        }
        if type == "close" {
            center.removeDeliveredNotifications(withIdentifiers: [id])
            notificationFrames[id] = nil
            return
        }
        let content = UNMutableNotificationContent()
        content.title = body["title"] as? String ?? "Google Chat"
        content.body = body["body"] as? String ?? ""
        content.sound = .default
        if notificationFrames.count > 200 { notificationFrames.removeAll() }
        notificationFrames[id] = message.frameInfo
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func notificationClicked(id: String) {
        guard let literal = try? String(data: JSONEncoder().encode(id), encoding: .utf8) else { return }
        let js = "window.__gchatNotifClick && window.__gchatNotifClick(\(literal))"
        let frame = notificationFrames.removeValue(forKey: id)
        guard let reader = frame?.webView, reader !== webView else {
            return webView.evaluateJavaScript(js, in: frame, in: .page)
        }
        // Alvás közben az olvasó ablak küldte: ott ugrik a beszélgetésre, a címét a főablak nyitja meg, az olvasó visszamegy a Kezdőlapra.
        reader.evaluateJavaScript(js, in: frame, in: .page)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let url = reader.url, url.path.contains("/app/"), !url.path.hasSuffix("/home") else { return }
            self.open(url)
            reader.load(URLRequest(url: Self.homeURL))
        }
    }

    // MARK: Navigáció

    private func openExternally(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func webView(_ wv: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        guard action.targetFrame?.isMainFrame ?? true, let url = action.request.url else {
            return decisionHandler(.allow)
        }
        if !Links.isWeb(url), !["about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") {
            openExternally(url)  // mailto:, tel:, zoommtg: stb.
            closeIfEmptyPopup(wv)
            return decisionHandler(.cancel)
        }
        if let target = Links.redirectTarget(url) {
            openExternally(target)
            closeIfEmptyPopup(wv)
            return decisionHandler(.cancel)
        }
        // Szkriptből nyitott üres ablak, amely utólag kap külső címet: az is a böngészőbe megy.
        if wv !== webView, wv.backForwardList.currentItem == nil, Links.isWeb(url), !Links.isInApp(url) {
            openExternally(url)
            closeIfEmptyPopup(wv)
            return decisionHandler(.cancel)
        }
        // A fő ablakban csak a kattintott külső link megy ki; az SSO-átirányítások (bármely domain) maradnak.
        if wv === webView, action.navigationType == .linkActivated, !Links.isInApp(url) {
            openExternally(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ wv: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        if disposition.lowercased().hasPrefix("attachment") || !response.canShowMIMEType {
            return decisionHandler(.download)
        }
        decisionHandler(.allow)
    }

    func webView(_ wv: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
        closeIfEmptyPopup(wv)
    }

    func webView(_ wv: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
        closeIfEmptyPopup(wv)
    }

    /// A felugró ablak csak akkor jelenik meg, ha tényleg oldal tölt be benne (letöltésnél soha).
    func webView(_ wv: WKWebView, didCommit navigation: WKNavigation!) {
        if wv !== webView, let w = wv.window, !w.isVisible { w.makeKeyAndOrderFront(nil) }
    }

    func webView(_ wv: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        closeIfEmptyPopup(wv)
    }

    /// Letöltés vagy kifelé nyitott link után az üres felugró ablak bezárul.
    private func closeIfEmptyPopup(_ wv: WKWebView) {
        if wv !== webView, wv.backForwardList.currentItem == nil { wv.window?.close() }
    }

    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) {
        if wv === webView, asleep { return }
        wv.reload()
    }

    // MARK: Felugró ablakok (window.open, target=_blank)

    func webView(_ wv: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if let target = Links.redirectTarget(url) { openExternally(target); return nil }
            if Links.isWeb(url), !Links.isInApp(url) { openExternally(url); return nil }
        }
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        let size = NSSize(width: windowFeatures.width?.doubleValue ?? 600,
                          height: windowFeatures.height?.doubleValue ?? 720)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = popup
        w.delegate = self
        w.title = "Google Chat"
        w.center()
        // Üres (szkriptből írt) ablak azonnal látszik; URL-esnél a didCommit mutatja meg.
        if action.request.url.map({ $0.absoluteString.isEmpty || $0.scheme == "about" }) ?? true {
            w.makeKeyAndOrderFront(nil)
        }
        popups.append(w)
        return popup
    }

    func webViewDidClose(_ wv: WKWebView) {
        if wv !== webView { wv.window?.close() }
    }

    // MARK: Fájlfeltöltés

    func webView(_ wv: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        if let w = wv.window {
            panel.beginSheetModal(for: w) { completionHandler($0 == .OK ? panel.urls : nil) }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }

    // MARK: Kamera / mikrofon

    func webView(_ wv: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // Google-oldalaknak megadjuk; a rendszer TCC-ablaka első alkalommal így is rákérdez.
        let trusted = origin.protocol == "https"
            && URL(string: "https://\(origin.host)").map { Links.matches($0, Links.internalDomains) } == true
        decisionHandler(trusted ? .grant : .prompt)
    }

    // MARK: Kép a jobbklikk-menüből

    /// A WebKit saját „Kép letöltése” / „Kép másolása” pontja az appban nem működik: sajátra cseréljük.
    private func addImageItems(to menu: NSMenu) {
        guard let src = contextImage else { return }
        contextImage = nil
        let ours: Set<String> = ["WKMenuItemIdentifierCopyImage", "WKMenuItemIdentifierDownloadImage"]  // a WebKit menüpont-azonosítói (macOS-en nincs rájuk konstans)
        let at = menu.items.firstIndex { ours.contains($0.identifier?.rawValue ?? "") }
        menu.items.filter { ours.contains($0.identifier?.rawValue ?? "") }.forEach(menu.removeItem)
        var i = at ?? 0
        if at == nil, !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
        for (title, action) in [("Kép másolása", #selector(copyImage(_:))), ("Kép letöltése", #selector(downloadImage(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = src
            menu.insertItem(item, at: i)
            i += 1
        }
    }

    // shortcut: a blob:/data: képek is a WebKit letöltésén mennek át; ha ott elakadnak, JS-ből kell kiolvasni.
    @objc private func copyImage(_ sender: NSMenuItem) { fetchImage(sender, toClipboard: true) }
    @objc private func downloadImage(_ sender: NSMenuItem) { fetchImage(sender, toClipboard: false) }

    /// A web view letöltésével kéri le, így a Google-sütik is mennek vele.
    private func fetchImage(_ sender: NSMenuItem, toClipboard: Bool) {
        guard let url = sender.representedObject as? URL else { return }
        webView.startDownload(using: URLRequest(url: url)) { [weak self] download in
            guard let self else { return }
            download.delegate = self
            if toClipboard { self.clipboardDownloads.insert(ObjectIdentifier(download)) }
        }
    }

    // MARK: Letöltés

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        if clipboardDownloads.contains(ObjectIdentifier(download)) {
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            downloadDestinations[ObjectIdentifier(download)] = dest
            return completionHandler(dest)
        }
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var name = (suggestedFilename as NSString).lastPathComponent  // ne lehessen kilépni a mappából
        if name.isEmpty || name.hasPrefix(".") { name = "letoltes" + name }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var dest = dir.appendingPathComponent(name)
        var i = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)")
            i += 1
        }
        downloadDestinations[ObjectIdentifier(download)] = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let dest = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        if clipboardDownloads.remove(ObjectIdentifier(download)) != nil {
            defer { try? FileManager.default.removeItem(at: dest) }
            guard let image = NSImage(contentsOf: dest) else { return NSSound.beep() }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Letöltés kész"
        content.body = dest.lastPathComponent
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDestinations[ObjectIdentifier(download)] = nil
        clipboardDownloads.remove(ObjectIdentifier(download))
        NSSound.beep()
    }
}
