import AppKit
import SwiftUI

@MainActor
public final class PetPanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isMovable = false
        isMovableByWindowBackground = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
    }
}

@MainActor
public final class TransparentPetHostingView<Content: View>: NSHostingView<Content> {
    public override var isOpaque: Bool { false }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

@MainActor
public final class PetContainerView: NSView {
    private let animator: SpriteAnimator
    private let hostingView: TransparentPetHostingView<PetView>

    public var contextMenuProvider: (() -> NSMenu)?
    public var onLeftClick: (() -> Void)?
    public var onDragMoved: ((CGPoint) -> Void)?
    public var onDragEnded: ((CGPoint, CGPoint) -> Void)?
    public var onFilesDropped: (([URL]) -> Void)?

    private var dragStartMouseLocation: CGPoint = .zero
    private var dragStartWindowOrigin: CGPoint = .zero
    public private(set) var isCurrentlyDragging = false

    public override var isOpaque: Bool { false }

    public init(animator: SpriteAnimator) {
        self.animator = animator
        self.hostingView = TransparentPetHostingView(rootView: PetView(animator: animator))
        super.init(frame: CGRect(origin: .zero, size: animator.displaySize))

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        registerForDraggedTypes([.fileURL])

        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard bounds.contains(localPoint) else { return nil }

        guard let mask = animator.currentHitMask else {
            return self
        }

        let adjustedX = animator.facingRight ? localPoint.x : (bounds.width - localPoint.x)
        let adjustedPoint = CGPoint(x: adjustedX, y: localPoint.y)
        return mask.hitTest(pointInView: adjustedPoint, viewSize: bounds.size, tolerancePixels: 1) ? self : nil
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?()
    }

    public override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = contextMenuProvider?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        dragStartMouseLocation = NSEvent.mouseLocation
        dragStartWindowOrigin = window?.frame.origin ?? .zero
        isCurrentlyDragging = false
    }

    public override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouseLocation.x
        let dy = current.y - dragStartMouseLocation.y
        if !isCurrentlyDragging && hypot(dx, dy) >= 3.0 {
            isCurrentlyDragging = true
        }
        guard isCurrentlyDragging else { return }
        let proposedOrigin = CGPoint(x: dragStartWindowOrigin.x + dx, y: dragStartWindowOrigin.y + dy)
        onDragMoved?(proposedOrigin)
    }

    public override func mouseUp(with event: NSEvent) {
        if isCurrentlyDragging {
            isCurrentlyDragging = false
            let finalOrigin = window?.frame.origin ?? dragStartWindowOrigin
            onDragEnded?(dragStartWindowOrigin, finalOrigin)
        } else if event.clickCount == 1 {
            onLeftClick?()
        }
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        extractFileURLs(from: sender).isEmpty ? [] : .copy
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        extractFileURLs(from: sender).isEmpty ? [] : .copy
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractFileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }

    private func extractFileURLs(from draggingInfo: NSDraggingInfo) -> [URL] {
        let pb = draggingInfo.draggingPasteboard
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }
}
