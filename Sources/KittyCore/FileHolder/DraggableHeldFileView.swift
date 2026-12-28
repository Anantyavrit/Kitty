import AppKit
import SwiftUI

/// AppKit-backed row enabling native Finder/application drag-out for held file references
/// without copying, moving, or deleting the original files.
public struct DraggableHeldFileRow: NSViewRepresentable {
    public let item: HeldFileItem
    public let icon: NSImage
    public let onDraggedOut: () -> Void

    public init(item: HeldFileItem, icon: NSImage, onDraggedOut: @escaping () -> Void) {
        self.item = item
        self.icon = icon
        self.onDraggedOut = onDraggedOut
    }

    public func makeNSView(context: Context) -> DraggableFileRowNSView {
        let view = DraggableFileRowNSView()
        view.configure(item: item, icon: icon, onDraggedOut: onDraggedOut)
        return view
    }

    public func updateNSView(_ nsView: DraggableFileRowNSView, context: Context) {
        nsView.configure(item: item, icon: icon, onDraggedOut: onDraggedOut)
    }
}

@MainActor
public final class DraggableFileRowNSView: NSView, NSDraggingSource {
    private var item: HeldFileItem?
    private var onDraggedOut: (() -> Void)?
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private var dragStartPoint: CGPoint?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupSubviews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func configure(item: HeldFileItem, icon: NSImage, onDraggedOut: @escaping () -> Void) {
        self.item = item
        self.onDraggedOut = onDraggedOut
        iconView.image = icon
        titleLabel.stringValue = item.displayName
        titleLabel.textColor = item.isMissing ? .systemRed : .labelColor
        let statusTag = item.isMissing ? "Missing · " : (item.isBookmarkStale ? "Updated · " : "")
        subtitleLabel.stringValue = "\(statusTag)\(item.formattedSize) · Drag out to Finder or app"
        toolTip = item.url.path
    }

    private func setupSubviews() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingMiddle

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
    }

    public override func mouseDown(with event: NSEvent) {
        dragStartPoint = convert(event.locationInWindow, from: nil)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let item, !item.isMissing, let dragStartPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - dragStartPoint.x, current.y - dragStartPoint.y) >= 4.0 else { return }
        self.dragStartPoint = nil

        let draggingItem = NSDraggingItem(pasteboardWriter: item.url as NSURL)
        let previewImage = iconView.image ?? NSWorkspace.shared.icon(forFile: item.url.path)
        draggingItem.setDraggingFrame(
            NSRect(x: current.x - 16, y: current.y - 16, width: 32, height: 32),
            contents: previewImage
        )
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    public nonisolated func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : [.copy]
    }

    public nonisolated func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        guard operation != [] else { return }
        Task { @MainActor [weak self] in
            self?.onDraggedOut?()
        }
    }
}
