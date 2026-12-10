import AppKit
import UserNotifications

/// Olvasatlan-szám a Dock-ikonon. A badgeLabel mindig beáll (más appok, pl. a Wingmate, ezt olvassák),
/// de a macOS nem mutatja, ha az app értesítései nincsenek engedélyezve; ilyenkor az ikonra mi rajzoljuk.
enum DockBadge {
    private static let view = BadgeTileView()

    static func set(_ label: String?) {
        NSApp.dockTile.badgeLabel = label
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let systemShows = settings.authorizationStatus == .authorized && settings.badgeSetting == .enabled
            DispatchQueue.main.async {
                view.frame = NSRect(origin: .zero, size: NSApp.dockTile.size)
                view.label = systemShows ? nil : label
                NSApp.dockTile.contentView = view.label == nil ? nil : view
                NSApp.dockTile.display()
            }
        }
    }
}

private final class BadgeTileView: NSView {
    var label: String?

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage.draw(in: bounds)
        guard let label else { return }
        let h = bounds.height * 0.36
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: h * 0.62, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let text = label as NSString
        let size = text.size(withAttributes: attrs)
        let w = max(h, size.width + h * 0.55)
        let pill = NSRect(x: bounds.maxX - w, y: bounds.maxY - h, width: w, height: h)
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: pill, xRadius: h / 2, yRadius: h / 2).fill()
        text.draw(at: NSPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2), withAttributes: attrs)
    }
}
