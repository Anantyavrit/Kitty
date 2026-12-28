import AppKit
import Foundation

@MainActor
public final class StatusItemController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let menuProvider: () -> NSMenu

    public init(menuProvider: @escaping () -> NSMenu) {
        self.menuProvider = menuProvider
        super.init()
        configureStatusItem()
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.makeStatusBarIcon()
            button.imagePosition = .imageOnly
            button.toolTip = "Kitty"
        }

        let placeholderMenu = NSMenu()
        placeholderMenu.delegate = self
        item.menu = placeholderMenu
        statusItem = item
    }

    public func refresh() {
        // Menu contents are regenerated dynamically in menuNeedsUpdate(_:).
        if let button = statusItem?.button {
            button.toolTip = "Kitty"
        }
    }

    public func teardown() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        let fresh = menuProvider()
        menu.removeAllItems()
        for item in fresh.items {
            fresh.removeItem(item)
            menu.addItem(item)
        }
    }

    private static func makeStatusBarIcon() -> NSImage {
        if let symbol = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "Kitty") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            let configured = symbol.withSymbolConfiguration(config) ?? symbol
            configured.isTemplate = true
            return configured
        }

        // Fallback drawn template cat silhouette (18x18 pt).
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            let path = NSBezierPath()
            // Simple cat head + ears silhouette
            path.move(to: NSPoint(x: 4, y: 15))
            path.line(to: NSPoint(x: 6.5, y: 11.5))
            path.line(to: NSPoint(x: 11.5, y: 11.5))
            path.line(to: NSPoint(x: 14, y: 15))
            path.line(to: NSPoint(x: 14.5, y: 6.5))
            path.curve(to: NSPoint(x: 9, y: 3), controlPoint1: NSPoint(x: 14.5, y: 4), controlPoint2: NSPoint(x: 12, y: 3))
            path.curve(to: NSPoint(x: 3.5, y: 6.5), controlPoint1: NSPoint(x: 6, y: 3), controlPoint2: NSPoint(x: 3.5, y: 4))
            path.close()
            path.fill()
            return rect.width > 0
        }
        image.isTemplate = true
        return image
    }
}
