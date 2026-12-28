import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Observation
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

@MainActor
@Observable
public final class ScreenshotService {
    public private(set) var saveFolderURL: URL
    public var includeKittyInScreenshots: Bool = false
    public private(set) var lastSavedURL: URL?
    public private(set) var lastErrorMessage: String?

    @ObservationIgnored
    private let permissionCoordinator: PermissionCoordinator
    @ObservationIgnored
    private var activeOverlayWindow: AreaSelectionOverlayWindow?

    public var onFolderChanged: ((URL) -> Void)?

    public init(
        permissionCoordinator: PermissionCoordinator,
        initialSaveFolderURL: URL? = nil,
        includeKitty: Bool = false
    ) {
        self.permissionCoordinator = permissionCoordinator
        self.saveFolderURL = initialSaveFolderURL ?? Self.defaultSaveFolderURL()
        self.includeKittyInScreenshots = includeKitty
    }

    public static func defaultSaveFolderURL() -> URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures", isDirectory: true)
        return pictures.appendingPathComponent("Kitty Screenshots", isDirectory: true)
    }

    public func setSaveFolderURL(_ url: URL) {
        saveFolderURL = url
        onFolderChanged?(url)
    }

    @discardableResult
    public func chooseSaveFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose Screenshot Save Folder"
        panel.message = "Screenshots will be saved as PNG files in this folder."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = saveFolderURL

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        setSaveFolderURL(url)
        return url
    }

    public func captureFullDisplay(targetScreen: NSScreen? = nil) async -> URL? {
        lastErrorMessage = nil
        guard permissionCoordinator.ensureScreenCapturePermission() else {
            lastErrorMessage = permissionCoordinator.lastDiagnosticMessage
                ?? "Screen Recording permission was denied. Enable Kitty in System Settings → Privacy & Security → Screen & System Audio Recording."
            return nil
        }

        let screen = targetScreen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else {
            lastErrorMessage = "No active display available to capture."
            return nil
        }

        return await performCapture(screen: screen, cropRectInDisplayPoints: nil)
    }

    public func captureSelectedArea(targetScreen: NSScreen? = nil) async -> URL? {
        lastErrorMessage = nil
        guard permissionCoordinator.ensureScreenCapturePermission() else {
            lastErrorMessage = permissionCoordinator.lastDiagnosticMessage
                ?? "Screen Recording permission was denied. Enable Kitty in System Settings → Privacy & Security → Screen & System Audio Recording."
            return nil
        }

        let screen = targetScreen ?? screenUnderMouse() ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else {
            lastErrorMessage = "No active display available for area selection."
            return nil
        }

        guard let selectedScreenRect = await presentAreaOverlay(on: screen) else {
            // User cancelled selection with Escape or tiny click.
            return nil
        }

        // Convert AppKit screen coordinates (bottom-left origin) to ScreenCaptureKit display-local top-left points.
        let displayOrigin = screen.frame.origin
        let localX = selectedScreenRect.minX - displayOrigin.x
        let localYTopDown = screen.frame.maxY - selectedScreenRect.maxY
        let sourceRect = CGRect(
            x: max(0, localX),
            y: max(0, localYTopDown),
            width: selectedScreenRect.width,
            height: selectedScreenRect.height
        )
        return await performCapture(screen: screen, cropRectInDisplayPoints: sourceRect)
    }

    public func removeOverlays() {
        activeOverlayWindow?.cancelAndClose()
        activeOverlayWindow = nil
    }

    // MARK: - ScreenCaptureKit Capture

    private func performCapture(screen: NSScreen, cropRectInDisplayPoints: CGRect?) async -> URL? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let targetDisplayID = screen.kittyDisplayID
            guard let scDisplay = content.displays.first(where: { $0.displayID == targetDisplayID })
                ?? content.displays.first else {
                lastErrorMessage = "Could not match display for ScreenCaptureKit."
                return nil
            }

            let excludedWindows: [SCWindow]
            if includeKittyInScreenshots {
                excludedWindows = []
            } else {
                let kittyPID = ProcessInfo.processInfo.processIdentifier
                excludedWindows = content.windows.filter { $0.owningApplication?.processID == kittyPID }
            }

            let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)
            let config = SCStreamConfiguration()
            let scaleFactor = screen.backingScaleFactor
            config.scalesToFit = false
            config.showsCursor = false

            if let cropRect = cropRectInDisplayPoints {
                config.sourceRect = cropRect
                config.width = max(1, Int((cropRect.width * scaleFactor).rounded()))
                config.height = max(1, Int((cropRect.height * scaleFactor).rounded()))
            } else {
                config.width = max(1, Int((Double(scDisplay.width) * scaleFactor).rounded()))
                config.height = max(1, Int((Double(scDisplay.height) * scaleFactor).rounded()))
            }

            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )

            try FileManager.default.createDirectory(at: saveFolderURL, withIntermediateDirectories: true)
            let outputURL = saveFolderURL.appendingPathComponent(Self.makeTimestampFilename(), isDirectory: false)
            try writePNG(cgImage, to: outputURL)
            lastSavedURL = outputURL
            lastErrorMessage = nil
            return outputURL
        } catch {
            lastErrorMessage = "Screenshot failed: \(error.localizedDescription)"
            return nil
        }
    }

    private func presentAreaOverlay(on screen: NSScreen) async -> CGRect? {
        removeOverlays()
        return await withCheckedContinuation { continuation in
            let overlay = AreaSelectionOverlayWindow(screen: screen) { [weak self] rect in
                self?.activeOverlayWindow = nil
                continuation.resume(returning: rect)
            }
            self.activeOverlayWindow = overlay
            overlay.presentOverlay()
        }
    }

    private func screenUnderMouse() -> NSScreen? {
        let loc = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(loc) })
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func makeTimestampFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "kitty-screenshot-\(formatter.string(from: Date())).png"
    }
}

@MainActor
private final class AreaSelectionOverlayWindow: NSPanel {
    private var completion: ((CGRect?) -> Void)?
    private var finished = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, completion: @escaping (CGRect?) -> Void) {
        self.completion = completion
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let selectionView = AreaSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
        selectionView.onSelectionCompleted = { [weak self] localRect in
            guard let self else { return }
            if let localRect, localRect.width >= 6, localRect.height >= 6 {
                let screenRect = CGRect(
                    x: screen.frame.minX + localRect.minX,
                    y: screen.frame.minY + localRect.minY,
                    width: localRect.width,
                    height: localRect.height
                )
                self.finish(with: screenRect)
            } else {
                self.finish(with: nil)
            }
        }
        selectionView.onCancelled = { [weak self] in
            self?.finish(with: nil)
        }
        contentView = selectionView
    }

    func presentOverlay() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        if let contentView {
            makeFirstResponder(contentView)
        }
        NSCursor.crosshair.push()
    }

    func cancelAndClose() {
        finish(with: nil)
    }

    private func finish(with rect: CGRect?) {
        guard !finished else { return }
        finished = true
        NSCursor.pop()
        orderOut(nil)
        close()
        let cb = completion
        completion = nil
        cb?(rect)
    }
}

@MainActor
private final class AreaSelectionView: NSView {
    var onSelectionCompleted: ((CGRect?) -> Void)?
    var onCancelled: (() -> Void)?

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancelled?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancelled?()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        startPoint = pt
        currentPoint = pt
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        let rect = selectedRect
        startPoint = nil
        currentPoint = nil
        onSelectionCompleted?(rect)
    }

    private var selectedRect: CGRect? {
        guard let startPoint, let currentPoint else { return nil }
        return CGRect(
            x: min(startPoint.x, currentPoint.x),
            y: min(startPoint.y, currentPoint.y),
            width: abs(currentPoint.x - startPoint.x),
            height: abs(currentPoint.y - startPoint.y)
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.22).setFill()
        bounds.fill()

        guard let rect = selectedRect, rect.width > 1, rect.height > 1 else { return }
        NSColor.clear.setFill()
        rect.fill(using: .copy)

        NSColor.white.withAlphaComponent(0.95).setStroke()
        let border = NSBezierPath(rect: rect)
        border.lineWidth = 1.5
        border.stroke()

        let label = "\(Int(rect.width)) × \(Int(rect.height))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let labelSize = label.size(withAttributes: attrs)
        let badgeRect = CGRect(
            x: rect.minX,
            y: max(4, rect.minY - labelSize.height - 6),
            width: labelSize.width + 10,
            height: labelSize.height + 4
        )
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4).fill()
        label.draw(at: CGPoint(x: badgeRect.minX + 5, y: badgeRect.minY + 2), withAttributes: attrs)
    }
}
