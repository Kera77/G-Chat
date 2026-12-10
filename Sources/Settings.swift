import AppKit

/// Beállítások (UserDefaults) és a kis beállítások ablak (Cmd+,).
enum Settings {
    static let fixSendJumpKey = "fixSendJump"
    /// Küldéskor ne ugorjon fel egy sort a beszélgetés (CSS-javítás a Google oldalán). Alapból be.
    static var fixSendJump: Bool {
        get { UserDefaults.standard.object(forKey: fixSendJumpKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: fixSendJumpKey) }
    }
}

final class SettingsWindowController: NSObject {
    private let chat: ChatController
    private lazy var window: NSWindow = {
        let jump = NSButton(checkboxWithTitle: "Küldéskor ne ugorjon fel a beszélgetés",
                            target: self, action: #selector(toggleJump(_:)))
        jump.state = Settings.fixSendJump ? .on : .off
        let note = NSTextField(wrappingLabelWithString:
            "A Google oldalába injektált javítás. Ha a Google átírja az oldalt, hatástalanná válhat; ilyenkor kapcsold ki.")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let stack = NSStackView(views: [jump, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.widthAnchor.constraint(equalToConstant: 420).isActive = true
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Beállítások"
        w.contentView = stack
        w.isReleasedWhenClosed = false
        w.center()
        return w
    }()

    init(chat: ChatController) { self.chat = chat }

    @objc func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func toggleJump(_ sender: NSButton) {
        Settings.fixSendJump = sender.state == .on
        chat.applyPageFixes()
    }
}
