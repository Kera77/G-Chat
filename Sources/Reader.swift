import AppKit
import WebKit

/// A Wingmate olvasó ablakának szkriptje (minden keretben, a betöltés elején):
/// - nincs hang; értesítés és Dock-szám csak akkor, amikor a főablak alszik (`__wmQuiet` hamis, setForwarding);
/// - az olvasottnak jelölő hívások (`/u/0/api/mark_group_readstate` és társai) nem mennek ki, csak a „Wingmate allow read” gomb után
///   8 mp-ig; a gomb az aktuális beszélgetés utoljára visszatartott hívását is elküldi;
/// - ha volt visszatartott hívás, a Kezdőlapon 10 mp nyugalom után újratölt, hogy a lista a Google
///   szerinti olvasatlanokat mutassa;
/// - szól a natív oldalnak, ha legalább 5 perce a Kezdőlapon áll (ilyenkor óránként új webfolyamat indul).
private let readerScript = #"""
(() => {
  let root = window;
  try { void window.top.location.href; root = window.top; } catch (e) {}
  if (!root.__wm) root.__wm = { allowUntil: 0, blocked: new Map(), dirty: false };
  const wm = root.__wm;
  const log = (m) => { try { window.webkit.messageHandlers.wmReader.postMessage(String(m)); } catch (e) {} };
  const pathOf = (u) => { try { return new URL(u, location.href).pathname; } catch (e) { return '?'; } };
  const absolute = (u) => { try { return new URL(u, location.href).href; } catch (e) { return String(u); } };
  const isReadState = (u) => /read_?state|mark_\w*read/i.test(pathOf(u));
  const allowed = () => Date.now() < wm.allowUntil;
  const where = () => { try { return root.location.pathname; } catch (e) { return ''; } };
  const hold = (request) => { wm.blocked.set(where(), request); wm.dirty = true; log('held ' + pathOf(request.url)); };

  // Értesítés, Dock-szám: csak a főablak, amíg nem alszik.
  if (window.__wmQuiet) {
    class Quiet extends EventTarget {
      close() {}
      static get permission() { return 'denied'; }
      static requestPermission(cb) { if (cb) cb('denied'); return Promise.resolve('denied'); }
    }
    window.Notification = Quiet;
    if (window.ServiceWorkerRegistration) {
      ServiceWorkerRegistration.prototype.showNotification = () => Promise.resolve();
      ServiceWorkerRegistration.prototype.getNotifications = () => Promise.resolve([]);
    }
    navigator.setAppBadge = () => Promise.resolve();
    navigator.clearAppBadge = () => Promise.resolve();
  }
  const play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function () { this.muted = true; return play.apply(this, arguments); };
  const AC = window.AudioContext || window.webkitAudioContext;
  if (AC) {
    const Silent = class extends AC {
      constructor(...a) { super(...a); super.suspend(); }
      resume() { return Promise.resolve(); }
    };
    window.AudioContext = Silent;
    window.webkitAudioContext = Silent;
  }

  // A letiltott képek hibáját az oldal ne lássa: újra beállítaná a címüket, és végtelen körben egy processzormagot használna.
  addEventListener('error', (e) => { if (e.target instanceof HTMLImageElement) e.stopImmediatePropagation(); }, true);

  // Olvasottnak jelölés csak engedéllyel.
  const nativeFetch = window.fetch;
  if (nativeFetch) {
    window.fetch = function (input, init) {
      const url = typeof input === 'string' ? input : (input && input.url) || '';
      if (isReadState(url) && !allowed()) {
        hold({ kind: 'fetch', url: absolute(url), init: Object.assign({}, init || {}, { credentials: 'include' }) });
        return new Promise(() => {});
      }
      return nativeFetch.apply(this, arguments);
    };
  }
  const xOpen = XMLHttpRequest.prototype.open;
  const xSend = XMLHttpRequest.prototype.send;
  const xHeader = XMLHttpRequest.prototype.setRequestHeader;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__wm = { method: method, url: absolute(url), headers: [] };
    return xOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.setRequestHeader = function (key, value) {
    if (this.__wm) this.__wm.headers.push([key, value]);
    return xHeader.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function (body) {
    if (this.__wm && isReadState(this.__wm.url) && !allowed()) {
      hold({ kind: 'xhr', url: this.__wm.url, method: this.__wm.method, headers: this.__wm.headers, body: body });
      return;
    }
    return xSend.apply(this, arguments);
  };

  if (window !== root) return;

  window.__wmAllow = () => {
    wm.allowUntil = Date.now() + 8000;
    const request = wm.blocked.get(where());
    wm.blocked.delete(where());
    if (!request) { log('allowed, nothing held here'); return; }
    if (request.kind === 'fetch') {
      nativeFetch(request.url, request.init).catch(() => {});
    } else {
      const x = new XMLHttpRequest();
      xOpen.call(x, request.method || 'POST', request.url, true);
      x.withCredentials = true;
      for (const [key, value] of request.headers || []) { try { xHeader.call(x, key, value); } catch (e) {} }
      xSend.call(x, request.body);
    }
    log('allowed, sent ' + pathOf(request.url));
  };

  // A Wingmate ezt a gombot nyomja meg a kisegítő felületen; látni nem kell.
  const addButton = () => {
    if (!document.body || document.getElementById('wm-allow-read')) return;
    const button = document.createElement('button');
    button.id = 'wm-allow-read';
    button.textContent = 'Wingmate allow read';
    button.style.cssText = 'position:absolute;left:0;top:0;width:1px;height:1px;overflow:hidden;'
      + 'clip:rect(0 0 0 0);white-space:nowrap;border:0;padding:0;margin:-1px;';
    button.addEventListener('click', () => window.__wmAllow());
    document.body.appendChild(button);
  };
  document.addEventListener('DOMContentLoaded', addButton);
  setInterval(addButton, 3000);

  let lastPath = where();
  let since = Date.now();
  setInterval(() => {
    const path = where();
    if (path !== lastPath) { lastPath = path; since = Date.now(); }
    if (wm.dirty && /\/home$/.test(path) && Date.now() - since > 10000 && !allowed()) {
      wm.dirty = false;
      log('reload: held reads');
    } else if (/\/home$/.test(path) && Date.now() - since > 300000 && !allowed()) {
      since = Date.now();
      log('reload: quiet');
    }
  }, 2000);
})();
"""#

/// Soha nem kap billentyűzetet, egeret, és nem jelenik meg a váltókban.
private final class ReaderPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Láthatatlan második Google Chat ablak (ugyanazzal a bejelentkezéssel) a Wingmate-nek: ebben nyit meg,
/// olvas és küld a háttérben, így a főablak sosem ugrik, és csak a Wingmate engedélyével lesz valami
/// olvasott. A Wingmate a címéről ismeri fel.
final class ReaderController: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    static let title = "Wingmate Reader"

    let panel: NSPanel
    let webView: WKWebView
    /// Mikor indult a mostani webfolyamat: óránként cseréljük, mert az oldal memóriája órák alatt GB-okra hízik.
    private var processStarted = Date()
    /// Mióta küldi az olvasó az értesítéseket és a Dock-számot a főablak helyett; nil, ha nem küldi.
    private var forwardingSince: Date?

    init(applicationName: String, notificationHandler: WKScriptMessageHandler) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = applicationName
        // A láthatatlan ablakban se lassuljon le az oldal.
        config.preferences.inactiveSchedulingPolicy = .none

        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1100, height: 800)
        let rect = NSRect(x: frame.minX, y: frame.minY, width: min(1100, frame.width), height: min(800, frame.height))
        webView = WKWebView(frame: NSRect(origin: .zero, size: rect.size), configuration: config)
        panel = ReaderPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = Self.title
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // A normál ablakok alatt: a Wingmate ablakváltója és fókuszkövetése nem látja.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.contentView = webView

        super.init()

        config.userContentController.add(self, name: "wmReader")
        config.userContentController.add(notificationHandler, name: "gchatNotify")
        installScripts()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        panel.orderFrontRegardless()
        // Képek, videók és webfontok nélkül: a Wingmate csak szöveget olvas, a dekódolt képek csak memóriát foglalnak.
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "ReaderNoImages", encodedContentRuleList: Self.noImages) { [weak self] list, error in
            guard let self else { return }
            if let list { self.webView.configuration.userContentController.add(list) }
            else { log.error("reader rule list: \(String(describing: error), privacy: .public)") }
            self.webView.load(URLRequest(url: ChatController.homeURL))
        }
    }

    private static let noImages = #"[{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]"#

    func reload() {
        if webView.url == nil { webView.load(URLRequest(url: ChatController.homeURL)) } else { webView.reloadInFreshProcess() }
    }

    private func installScripts() {
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        let forwarding = forwardingSince != nil
        let source = (forwarding ? notificationShim : "") + "\nwindow.__wmQuiet = \(!forwarding);\n" + readerScript
        ucc.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    /// Átveszi vagy visszaadja az értesítéseket. Az oldal betöltéskor kérdezi az engedélyt, ezért újra kell tölteni;
    /// ha a Wingmate épp választ ír benne, most kimarad, a következő percenkénti hívás próbálja újra.
    func setForwarding(_ on: Bool) {
        guard on != (forwardingSince != nil) else { return }
        webView.evaluateJavaScript(hasDraftJS) { [weak self] draft, _ in
            guard let self, on != (self.forwardingSince != nil), draft as? Bool != true else { return }
            log.info("reader: notifications \(on ? "on" : "off", privacy: .public)")
            self.forwardingSince = on ? Date() : nil
            self.installScripts()
            self.webView.load(URLRequest(url: ChatController.homeURL))
        }
    }

    /// Már betöltött az értesítő oldal: a főablak leállhat, nem marad ki üzenet.
    var isForwarding: Bool {
        guard let since = forwardingSince else { return false }
        return !webView.isLoading && webView.url != nil && Date().timeIntervalSince(since) > 15
    }

    /// Hálózat nélkül (pl. ébredés után) ne maradjon üres: amíg a főablak alszik, csak innen jön értesítés.
    func webView(_ wv: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).domain == NSURLErrorDomain, (error as NSError).code != NSURLErrorCancelled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            if !wv.isLoading { wv.load(URLRequest(url: ChatController.homeURL)) }
        }
    }

    /// Csak útvonalak és állapot, üzenet soha.
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let line = message.body as? String else { return }
        log.info("reader: \(line, privacy: .public)")
        guard line.hasPrefix("reload: ") else { return }
        if Date().timeIntervalSince(processStarted) > 60 * 60 {
            log.info("reader: fresh process, \(self.webView.memoryFootprintMB ?? 0) MB")
            reload()
        } else if line == "reload: held reads" {
            webView.reload()
        }
    }

    /// Csak Google- és SSO-oldalak; semmi nem nyílik ki az olvasóból.
    func webView(_ wv: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        let isFrame = !(action.targetFrame?.isMainFrame ?? true)
        let fine = ["about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") || isFrame
            || (Links.isWeb(url) && action.navigationType != .linkActivated)
        decisionHandler(fine && !action.shouldPerformDownload ? .allow : .cancel)
    }

    func webView(_ wv: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }

    func webView(_ wv: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) {
        processStarted = Date()
        wv.reload()
    }
}
