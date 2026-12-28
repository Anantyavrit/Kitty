import AppKit
import SwiftUI

public struct KittyDiagnosticsSnapshot: Sendable, Equatable {
    public let appVersion: String
    public let activeSkinName: String
    public let activeSkinID: String
    public let isUsingBuiltInFallback: Bool
    public let lastSkinError: String?
    public let userSkinsFolderPath: String
    public let currentScreenName: String
    public let panelFrame: CGRect
    public let currentStateName: String
    public let isFollowModeEnabled: Bool

    public init(
        appVersion: String,
        activeSkinName: String,
        activeSkinID: String,
        isUsingBuiltInFallback: Bool,
        lastSkinError: String?,
        userSkinsFolderPath: String,
        currentScreenName: String,
        panelFrame: CGRect,
        currentStateName: String,
        isFollowModeEnabled: Bool
    ) {
        self.appVersion = appVersion
        self.activeSkinName = activeSkinName
        self.activeSkinID = activeSkinID
        self.isUsingBuiltInFallback = isUsingBuiltInFallback
        self.lastSkinError = lastSkinError
        self.userSkinsFolderPath = userSkinsFolderPath
        self.currentScreenName = currentScreenName
        self.panelFrame = panelFrame
        self.currentStateName = currentStateName
        self.isFollowModeEnabled = isFollowModeEnabled
    }
}

public struct AboutPrivacyView: View {
    public let snapshot: KittyDiagnosticsSnapshot
    public let onChooseCustomImage: () -> Void
    public let onOpenSkinsFolder: () -> Void
    public let onReloadSkins: () -> Void

    public init(
        snapshot: KittyDiagnosticsSnapshot,
        onChooseCustomImage: @escaping () -> Void,
        onOpenSkinsFolder: @escaping () -> Void,
        onReloadSkins: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.onChooseCustomImage = onChooseCustomImage
        self.onOpenSkinsFolder = onOpenSkinsFolder
        self.onReloadSkins = onReloadSkins
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "cat.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Kitty Desktop Pet")
                        .font(.title2.weight(.semibold))
                    Text("Phase 2 · Version \(snapshot.appVersion) · Local-Only (arm64)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            GroupBox("Privacy & Local-Only Guarantees") {
                VStack(alignment: .leading, spacing: 6) {
                    Label("No network access, servers, analytics, or telemetry.", systemImage: "wifi.slash")
                    Label("No background daemons, launch agents, or XPC helpers.", systemImage: "checkmark.shield")
                    Label("No permissions requested at launch.", systemImage: "hand.raised")
                    Label("Settings and window placement are stored strictly locally.", systemImage: "internaldrive")
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }

            GroupBox("Active Skin & Window") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("State: \(snapshot.currentStateName) · Follow Cursor: \(snapshot.isFollowModeEnabled ? "On" : "Off")")
                    Text("Skin: \(snapshot.activeSkinName) (\(snapshot.activeSkinID))")
                    Text("Display: \(snapshot.currentScreenName)")
                    Text("Panel: \(Int(snapshot.panelFrame.origin.x)), \(Int(snapshot.panelFrame.origin.y)) · \(Int(snapshot.panelFrame.width))×\(Int(snapshot.panelFrame.height)) pt")
                        .foregroundStyle(.secondary)
                    Text("User Skins Folder: \(snapshot.userSkinsFolderPath)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    if let error = snapshot.lastSkinError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }

            HStack {
                Button("Choose Custom Image…", action: onChooseCustomImage)
                Button("Open Skins Folder…", action: onOpenSkinsFolder)
                Button("Reload Skins", action: onReloadSkins)
                Spacer()
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

@MainActor
public final class AboutWindowController {
    private var window: NSWindow?

    public init() {}

    public func show(
        snapshot: KittyDiagnosticsSnapshot,
        onChooseCustomImage: @escaping () -> Void,
        onOpenSkinsFolder: @escaping () -> Void,
        onReloadSkins: @escaping () -> Void
    ) {
        let view = AboutPrivacyView(
            snapshot: snapshot,
            onChooseCustomImage: onChooseCustomImage,
            onOpenSkinsFolder: onOpenSkinsFolder,
            onReloadSkins: onReloadSkins
        )

        if let existing = window {
            existing.contentView = NSHostingView(rootView: view)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hostingView = NSHostingView(rootView: view)
        let fittingSize = hostingView.fittingSize
        let panel = NSWindow(
            contentRect: NSRect(origin: .zero, size: fittingSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "About Kitty & Privacy"
        panel.contentView = hostingView
        panel.isReleasedWhenClosed = false
        panel.center()
        window = panel

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    public func close() {
        window?.close()
        window = nil
    }
}
