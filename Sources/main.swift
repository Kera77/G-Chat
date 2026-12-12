import AppKit
import UserNotifications

/// Ennyi idő háttérben töltés után az oldal újratöltődik (memória felszabadítása), ha közben sehol nem látszik (ChatController.reloadIfIdle).
let backgroundReloadInterval: TimeInterval = 60 * 60
/// E fölött (MB) a főablak memóriája magasnak számít: háttérben újratölt, látható ablakban jelzést mutat.
let highMemoryMB: UInt64 = 1536
/// Memóriaszűkében csak az ennél (MB) nagyobbra hízott oldal töltődik újra: egy friss oldal is kb. 900 MB, azon nem lehet spórolni.
let pressureReloadMB: UInt64 = 1200

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var chat: ChatController!
    /// A Wingmate láthatatlan olvasó ablaka (Reader.swift).
    var reader: ReaderController!
    var settings: SettingsWindowController!
    private var backgroundSince: Date?
    private var memoryPressure: DispatchSourceMemoryPressure?

    func applicationDidFinishLaunching(_ notification: Notification) {
        chat = ChatController()
        reader = ReaderController(applicationName: ChatController.applicationName)
        settings = SettingsWindowController(chat: chat)
        NSApp.mainMenu = makeMenu()
        chat.show()

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { ok, err in
            if !ok { log.error("Értesítések tiltva: \(String(describing: err), privacy: .public)") }
        }

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.backgroundSince = Date()
        }
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.backgroundSince = nil
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.chat.reloadIfIdle()
            self?.reader.reload()
        }
        // Memóriaszűkében a meghízott láthatatlan olvasó azonnal, a meghízott főablak csak nem látható állapotban és hívás nélkül töltődik újra.
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            guard let self else { return }
            let reader = self.reader.webView.memoryFootprintMB ?? 0, main = self.chat.webView.memoryFootprintMB ?? 0
            log.notice("memory pressure: reader \(reader) MB, main \(main) MB")
            if reader > pressureReloadMB { self.reader.reload() }
            if main > pressureReloadMB { self.chat.reloadIfIdle() }
        }
        pressure.resume()
        memoryPressure = pressure

        // A főablak memóriája: ha magas, háttérben újratölt, látható ablakban csak a címsor jelez.
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let high = self.chat.webView.memoryFootprintMB ?? 0 > highMemoryMB
            self.chat.showMemoryWarning(high)
            if high { self.chat.reloadIfIdle() }
        }

        Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
            guard let self, let since = self.backgroundSince,
                  Date().timeIntervalSince(since) >= backgroundReloadInterval else { return }
            self.chat.reloadIfIdle { [weak self] in self?.backgroundSince = Date() }
        }
    }

    /// Kívülről megnyitott link (pl. a Wingmate egy beszélgetésre ugrik): Google-címet a főablakban nyit meg.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if Links.isWeb(url), Links.matches(url, ["google.com"]) {
                chat.webView.load(URLRequest(url: url))
                chat.show()
            } else if Links.isWeb(url) {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        chat.show()
        return true
    }

    // MARK: Értesítések

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        DispatchQueue.main.async {
            self.chat.show()
            self.chat.notificationClicked(id: id)
            completionHandler()
        }
    }

    // MARK: Menü

    private func makeMenu() -> NSMenu {
        let main = NSMenu()

        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = m
            main.addItem(holder)
            return m
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "",
                  _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }

        _ = submenu("Google Chat", [
            item("A Google Chat névjegye", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Beállítások…", #selector(SettingsWindowController.show), ",", target: settings),
            .separator(),
            item("Google Chat elrejtése", #selector(NSApplication.hide(_:)), "h"),
            item("Egyebek elrejtése", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Az összes megjelenítése", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Kilépés a Google Chatből", #selector(NSApplication.terminate(_:)), "q"),
        ])

        _ = submenu("Szerkesztés", [
            item("Visszavonás", Selector(("undo:")), "z"),
            item("Ismétlés", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Kivágás", #selector(NSText.cut(_:)), "x"),
            item("Másolás", #selector(NSText.copy(_:)), "c"),
            item("Beillesztés", #selector(NSText.paste(_:)), "v"),
            item("Beillesztés stílus nélkül", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]),
            item("Összes kijelölése", #selector(NSText.selectAll(_:)), "a"),
        ])

        // Cmd+= is működjön (US kiosztás), de ne jelenjen meg külön sorként.
        let zoomInAlt = item("Nagyítás", #selector(ChatController.zoomIn), "=", target: chat)
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true
        _ = submenu("Nézet", [
            item("Újratöltés", #selector(ChatController.reload), "r", target: chat),
            .separator(),
            item("Nagyítás", #selector(ChatController.zoomIn), "+", target: chat),
            zoomInAlt,
            item("Kicsinyítés", #selector(ChatController.zoomOut), "-", target: chat),
            item("Eredeti méret", #selector(ChatController.resetZoom), "0", target: chat),
        ])

        let windowMenu = submenu("Ablak", [
            item("Kis méret", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Nagyítás/kicsinyítés", #selector(NSWindow.performZoom(_:))),
            item("Bezárás", #selector(NSWindow.performClose(_:)), "w"),
            .separator(),
            item("Google Chat", #selector(ChatController.show), "1", target: chat),
            item("Az összes előtérbe hozása", #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.windowsMenu = windowMenu
        return main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
