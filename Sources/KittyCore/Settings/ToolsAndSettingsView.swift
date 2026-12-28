import AppKit
import SwiftUI
import UniformTypeIdentifiers

public enum ToolsTab: String, CaseIterable, Identifiable, Sendable {
    case holdTray = "Hold Tray"
    case clipboard = "Clipboard"
    case focusTimer = "Focus Timer"
    case reminders = "Reminders"
    case screenshots = "Screenshots"
    case shortcuts = "Shortcuts"
    case sensesAndSound = "Senses & Sound"
    case privacy = "Privacy & Settings"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .holdTray: return "tray.and.arrow.down.fill"
        case .clipboard: return "doc.on.clipboard"
        case .focusTimer: return "timer"
        case .reminders: return "bell.badge"
        case .screenshots: return "camera.viewfinder"
        case .shortcuts: return "bolt.circle"
        case .sensesAndSound: return "waveform.and.mic"
        case .privacy: return "hand.raised.fill"
        }
    }
}

public enum ShortcutDraftKind: String, CaseIterable, Identifiable, Sendable {
    case app = "Open App"
    case url = "Open URL"
    case appleShortcut = "Apple Shortcut"

    public var id: String { rawValue }
}

@MainActor
@Observable
public final class ToolsViewModel {
    public var selectedTab: ToolsTab = .holdTray
    public var diagnostics: KittyDiagnosticsSnapshot
    public var newReminderTitle: String = ""
    public var oneTimeMinutes: Int = 15
    public var repeatMinutes: Int = 45
    public var isDropTargeted: Bool = false

    public var shortcutDraftKind: ShortcutDraftKind = .app
    public var newShortcutTitle: String = ""
    public var newShortcutAppPath: String = ""
    public var newShortcutURLString: String = "https://"
    public var newShortcutAppleName: String = ""
    public var shortcutFormError: String?

    public var typingReactionsEnabled: Bool
    public var musicReactionsEnabled: Bool

    public let fileHolder: FileHolderService
    public let clipboard: ClipboardHistoryService
    public let focusTimer: FocusTimerService
    public let reminders: ReminderService
    public let screenshots: ScreenshotService
    public let shortcuts: ShortcutService
    public let typingMonitor: TypingActivityMonitor
    public let musicMonitor: MusicActivityMonitor
    public let soundManager: SoundManager
    public let launchAtLogin: LaunchAtLoginService
    public let safeStart: SafeStartController
    public let permissions: PermissionCoordinator

    public var onChooseCustomImage: () -> Void
    public var onOpenSkinsFolder: () -> Void
    public var onReloadSkins: () -> Void
    public var onResetPreferences: () -> Void
    public var onClipboardPersistenceChanged: (Bool) -> Void
    public var onIncludeKittyInScreenshotsChanged: (Bool) -> Void
    public var onTypingReactionsChanged: (Bool) -> Void
    public var onMusicReactionsChanged: (Bool) -> Void
    public var onKittyChill: () -> Void
    public var onSoundMutedChanged: (Bool) -> Void
    public var onRestoreFromSafeStart: () -> Void
    public var onPrepareForExam: () -> Void

    public init(
        diagnostics: KittyDiagnosticsSnapshot,
        typingReactionsEnabled: Bool,
        musicReactionsEnabled: Bool,
        fileHolder: FileHolderService,
        clipboard: ClipboardHistoryService,
        focusTimer: FocusTimerService,
        reminders: ReminderService,
        screenshots: ScreenshotService,
        shortcuts: ShortcutService,
        typingMonitor: TypingActivityMonitor,
        musicMonitor: MusicActivityMonitor,
        soundManager: SoundManager,
        launchAtLogin: LaunchAtLoginService,
        safeStart: SafeStartController,
        permissions: PermissionCoordinator,
        onChooseCustomImage: @escaping () -> Void,
        onOpenSkinsFolder: @escaping () -> Void,
        onReloadSkins: @escaping () -> Void,
        onResetPreferences: @escaping () -> Void,
        onClipboardPersistenceChanged: @escaping (Bool) -> Void,
        onIncludeKittyInScreenshotsChanged: @escaping (Bool) -> Void,
        onTypingReactionsChanged: @escaping (Bool) -> Void,
        onMusicReactionsChanged: @escaping (Bool) -> Void,
        onKittyChill: @escaping () -> Void = {},
        onSoundMutedChanged: @escaping (Bool) -> Void,
        onRestoreFromSafeStart: @escaping () -> Void,
        onPrepareForExam: @escaping () -> Void
    ) {
        self.diagnostics = diagnostics
        self.typingReactionsEnabled = typingReactionsEnabled
        self.musicReactionsEnabled = musicReactionsEnabled
        self.fileHolder = fileHolder
        self.clipboard = clipboard
        self.focusTimer = focusTimer
        self.reminders = reminders
        self.screenshots = screenshots
        self.shortcuts = shortcuts
        self.typingMonitor = typingMonitor
        self.musicMonitor = musicMonitor
        self.soundManager = soundManager
        self.launchAtLogin = launchAtLogin
        self.safeStart = safeStart
        self.permissions = permissions
        self.onChooseCustomImage = onChooseCustomImage
        self.onOpenSkinsFolder = onOpenSkinsFolder
        self.onReloadSkins = onReloadSkins
        self.onResetPreferences = onResetPreferences
        self.onClipboardPersistenceChanged = onClipboardPersistenceChanged
        self.onIncludeKittyInScreenshotsChanged = onIncludeKittyInScreenshotsChanged
        self.onTypingReactionsChanged = onTypingReactionsChanged
        self.onMusicReactionsChanged = onMusicReactionsChanged
        self.onKittyChill = onKittyChill
        self.onSoundMutedChanged = onSoundMutedChanged
        self.onRestoreFromSafeStart = onRestoreFromSafeStart
        self.onPrepareForExam = onPrepareForExam
    }
}

public struct ToolsAndSettingsView: View {
    @Bindable public var model: ToolsViewModel

    public init(model: ToolsViewModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedTab) {
                Section("Functions") {
                    ForEach([ToolsTab.holdTray, .clipboard, .focusTimer, .reminders, .screenshots, .shortcuts]) { tab in
                        Label(tab.rawValue, systemImage: tab.systemImage)
                            .tag(tab)
                    }
                }
                Section("Settings") {
                    ForEach([ToolsTab.sensesAndSound, .privacy]) { tab in
                        Label(tab.rawValue, systemImage: tab.systemImage)
                            .tag(tab)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 185, max: 210)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch model.selectedTab {
                    case .holdTray:
                        holdTraySection
                    case .clipboard:
                        clipboardSection
                    case .focusTimer:
                        focusTimerSection
                    case .reminders:
                        remindersSection
                    case .screenshots:
                        screenshotsSection
                    case .shortcuts:
                        shortcutsSection
                    case .sensesAndSound:
                        sensesAndSoundSection
                    case .privacy:
                        privacySection
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        .task {
            await model.permissions.refreshStatusesWithoutPrompting()
        }
    }

    // MARK: - Hold Tray

    private var holdTraySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Kitty Hold Tray")
                .font(.title2.weight(.semibold))
            Text("Holds references to original files without copying, moving, renaming, or deleting them. Drag items out of the tray into Finder or any app.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button("Hold Files from Clipboard") {
                    _ = model.fileHolder.holdFilesFromPasteboard()
                }
                Button("Copy Held Files to Clipboard") {
                    _ = model.fileHolder.copyHeldFilesToClipboard()
                }
                .disabled(model.fileHolder.items.isEmpty)

                Button("Refresh") {
                    model.fileHolder.refreshStatuses()
                }
                Spacer()
                Button("Clear All", role: .destructive) {
                    model.fileHolder.clearAll()
                }
                .disabled(model.fileHolder.items.isEmpty)
            }

            if let status = model.fileHolder.lastStatusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            GroupBox {
                if model.fileHolder.items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "tray")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text("No held files yet")
                            .font(.headline)
                        Text("Drag files onto Kitty, drop them here, or use Hold Files from Clipboard.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    VStack(spacing: 8) {
                        ForEach(model.fileHolder.items) { item in
                            HStack(spacing: 8) {
                                DraggableHeldFileRow(
                                    item: item,
                                    icon: model.fileHolder.icon(for: item),
                                    onDraggedOut: {
                                        model.fileHolder.markDraggedOut(id: item.id)
                                    }
                                )
                                .frame(height: 44)

                                Button {
                                    model.fileHolder.removeItem(id: item.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove from Hold Tray")
                            }
                            if item.id != model.fileHolder.items.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(model.isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
                handleDroppedFileProviders(providers)
            }
        }
    }

    private func handleDroppedFileProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = item as? URL
                }
                if let url {
                    Task { @MainActor in
                        _ = model.fileHolder.addFiles([url])
                    }
                }
            }
        }
        return accepted
    }

    // MARK: - Clipboard History

    private var clipboardSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Clipboard History (Last 30 Text Items)")
                .font(.title2.weight(.semibold))
            Text("Memory-only by default. Skips concealed, transient, auto-generated, file, and binary pasteboard items.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Toggle("Pause Clipboard History", isOn: Bindable(model.clipboard).isPaused)
                Spacer()
                Button("Clear All", role: .destructive) {
                    model.clipboard.clearAll()
                }
                .disabled(model.clipboard.items.isEmpty)
            }

            Toggle(
                "Persist Encrypted History Locally (CryptoKit + Keychain)",
                isOn: Binding(
                    get: { model.clipboard.isPersistenceEnabled },
                    set: { enabled in
                        model.clipboard.setPersistenceEnabled(enabled)
                        model.onClipboardPersistenceChanged(enabled)
                    }
                )
            )
            .font(.callout)

            if let err = model.clipboard.lastErrorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            GroupBox {
                if model.clipboard.items.isEmpty {
                    Text(model.clipboard.isPaused ? "Clipboard monitoring is paused." : "No text clipboard items captured yet.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 150)
                } else {
                    VStack(spacing: 6) {
                        ForEach(model.clipboard.items) { entry in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.preview)
                                        .font(.system(.callout, design: .monospaced))
                                        .lineLimit(2)
                                    Text(DateFormatter.localizedString(from: entry.capturedAt, dateStyle: .none, timeStyle: .short))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Copy") {
                                    model.clipboard.copyAgain(id: entry.id)
                                }
                                Button {
                                    model.clipboard.deleteItem(id: entry.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 3)
                            if entry.id != model.clipboard.items.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    // MARK: - Focus Timer

    private var focusTimerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Focus Timer")
                .font(.title2.weight(.semibold))

            GroupBox {
                VStack(spacing: 12) {
                    Text(phaseLabel)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(model.focusTimer.formattedRemainingTime)
                        .font(.system(size: 46, weight: .bold, design: .monospaced))
                    Text("Completed Focus Cycles: \(model.focusTimer.completedCycles)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        if model.focusTimer.runState == .running {
                            Button("Pause") { model.focusTimer.pause() }
                        } else if model.focusTimer.runState == .paused {
                            Button("Resume") { model.focusTimer.resume() }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Button("Start Focus") { model.focusTimer.startFocus() }
                                .buttonStyle(.borderedProminent)
                            Button("Start Break") { model.focusTimer.startBreak() }
                        }
                        Button("Reset") { model.focusTimer.reset() }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }

            GroupBox("Durations & Behavior") {
                VStack(alignment: .leading, spacing: 10) {
                    Stepper(
                        "Focus Duration: \(model.focusTimer.config.focusMinutes) min",
                        value: Binding(
                            get: { model.focusTimer.config.focusMinutes },
                            set: { model.focusTimer.updateConfig(focusMinutes: $0) }
                        ),
                        in: 1...180
                    )
                    Stepper(
                        "Break Duration: \(model.focusTimer.config.breakMinutes) min",
                        value: Binding(
                            get: { model.focusTimer.config.breakMinutes },
                            set: { model.focusTimer.updateConfig(breakMinutes: $0) }
                        ),
                        in: 1...60
                    )
                    Toggle(
                        "Automatically advance to next phase",
                        isOn: Binding(
                            get: { model.focusTimer.config.autoAdvancePhases },
                            set: { model.focusTimer.updateConfig(autoAdvancePhases: $0) }
                        )
                    )
                    Toggle(
                        "Send local notification when phase finishes",
                        isOn: Binding(
                            get: { model.focusTimer.config.notifyOnCompletion },
                            set: { enabled in
                                model.focusTimer.updateConfig(notifyOnCompletion: enabled)
                                if enabled {
                                    Task { _ = await model.permissions.requestNotificationPermissionIfNeeded() }
                                }
                            }
                        )
                    )
                }
                .padding(6)
            }
        }
    }

    private var phaseLabel: String {
        switch model.focusTimer.phase {
        case .idle: return "Ready to Focus"
        case .focus: return model.focusTimer.runState == .paused ? "Focus Paused" : "Focusing"
        case .breakTime: return model.focusTimer.runState == .paused ? "Break Paused" : "Break Time"
        }
    }

    // MARK: - Reminders & Quiet Hours

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reminders & Wellness Alerts")
                .font(.title2.weight(.semibold))

            HStack {
                Text("Notifications Permission: \(model.permissions.notificationStatus.rawValue)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                if model.permissions.notificationStatus == .notDetermined {
                    Button("Enable Notifications…") {
                        Task { _ = await model.permissions.requestNotificationPermissionIfNeeded() }
                    }
                } else if model.permissions.notificationStatus == .denied {
                    Button("Open System Settings…") {
                        model.permissions.openSystemSettingsNotifications()
                    }
                }
            }

            GroupBox("Add Reminder") {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Reminder title (e.g. Drink water)", text: $model.newReminderTitle)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        Stepper("One-time in \(model.oneTimeMinutes) min", value: $model.oneTimeMinutes, in: 1...240)
                        Button("Add One-Time") {
                            let title = model.newReminderTitle
                            let mins = model.oneTimeMinutes
                            model.newReminderTitle = ""
                            Task { _ = await model.reminders.addOneTimeReminder(title: title, inMinutes: mins) }
                        }
                    }

                    HStack {
                        Stepper("Repeat every \(model.repeatMinutes) min", value: $model.repeatMinutes, in: 5...360, step: 5)
                        Button("Add Repeating") {
                            let title = model.newReminderTitle
                            let mins = model.repeatMinutes
                            model.newReminderTitle = ""
                            Task { _ = await model.reminders.addRepeatingReminder(title: title, everyMinutes: mins) }
                        }
                    }

                    HStack(spacing: 8) {
                        Text("Wellness Presets:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Hydrate (45m)") {
                            Task { await model.reminders.addWellnessPreset(title: "Drink some water", everyMinutes: 45) }
                        }
                        Button("Posture (30m)") {
                            Task { await model.reminders.addWellnessPreset(title: "Check posture & stretch", everyMinutes: 30) }
                        }
                        Button("Eye Rest (20m)") {
                            Task { await model.reminders.addWellnessPreset(title: "Look 20ft away for 20s", everyMinutes: 20) }
                        }
                    }
                }
                .padding(6)
            }

            GroupBox("Quiet Hours & Mute") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Mute All Reminders & Notifications", isOn: Bindable(model.reminders).isMuted)
                    Toggle("Enable Quiet Hours", isOn: Bindable(model.reminders).quietHours.enabled)
                    if model.reminders.quietHours.enabled {
                        HStack(spacing: 16) {
                            Stepper("Start Hour: \(model.reminders.quietHours.startHour):00", value: Bindable(model.reminders).quietHours.startHour, in: 0...23)
                            Stepper("End Hour: \(model.reminders.quietHours.endHour):00", value: Bindable(model.reminders).quietHours.endHour, in: 0...23)
                        }
                    }
                }
                .padding(6)
            }

            GroupBox("Scheduled Reminders") {
                if model.reminders.reminders.isEmpty {
                    Text("No reminders scheduled.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    VStack(spacing: 6) {
                        ForEach(model.reminders.reminders) { reminder in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(reminder.title)
                                        .font(.callout.weight(.medium))
                                    Text(reminder.scheduleSummary + (reminder.isEnabled ? "" : " · Completed"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Cancel", role: .destructive) {
                                    model.reminders.cancelReminder(id: reminder.id)
                                }
                            }
                            if reminder.id != model.reminders.reminders.last?.id {
                                Divider()
                            }
                        }
                        HStack {
                            Spacer()
                            Button("Cancel All Kitty Reminders", role: .destructive) {
                                model.reminders.cancelAllReminders()
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(6)
                }
            }
        }
    }

    // MARK: - Screenshots

    private var screenshotsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Screenshots (ScreenCaptureKit)")
                .font(.title2.weight(.semibold))
            Text("Saves PNG screenshots locally to your chosen folder. Kitty is excluded unless enabled below.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Select Area…") {
                    Task { _ = await model.screenshots.captureSelectedArea() }
                }
                .buttonStyle(.borderedProminent)

                Button("Full Display") {
                    Task { _ = await model.screenshots.captureFullDisplay() }
                }

                Button("Choose Save Folder…") {
                    _ = model.screenshots.chooseSaveFolder()
                }
            }

            GroupBox("Options & Status") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(
                        "Include Kitty in Screenshots",
                        isOn: Binding(
                            get: { model.screenshots.includeKittyInScreenshots },
                            set: { enabled in
                                model.screenshots.includeKittyInScreenshots = enabled
                                model.onIncludeKittyInScreenshotsChanged(enabled)
                            }
                        )
                    )

                    HStack {
                        Text("Save Folder: \(model.screenshots.saveFolderURL.path)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Open in Finder") {
                            try? FileManager.default.createDirectory(at: model.screenshots.saveFolderURL, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(model.screenshots.saveFolderURL)
                        }
                    }

                    Text("Screen Recording Permission: \(model.permissions.screenRecordingStatus.rawValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if model.permissions.screenRecordingStatus == .denied {
                        Button("Open Screen Recording Settings…") {
                            model.permissions.openSystemSettingsPrivacyScreenCapture()
                        }
                    }

                    if let lastSaved = model.screenshots.lastSavedURL {
                        Text("Last saved: \(lastSaved.lastPathComponent)")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    if let err = model.screenshots.lastErrorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(6)
            }
        }
    }

    // MARK: - Shortcuts

    private var shortcutsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Shortcuts Menu")
                .font(.title2.weight(.semibold))
            Text("Launch local apps, ask macOS to open URLs without Kitty fetching them, or run Apple Shortcuts by name.")
                .font(.callout)
                .foregroundStyle(.secondary)

            GroupBox("Add Shortcut") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Type", selection: $model.shortcutDraftKind) {
                        ForEach(ShortcutDraftKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("Menu label (optional for apps/Apple Shortcuts)", text: $model.newShortcutTitle)
                        .textFieldStyle(.roundedBorder)

                    switch model.shortcutDraftKind {
                    case .app:
                        HStack {
                            TextField("/Applications/Notes.app", text: $model.newShortcutAppPath)
                                .textFieldStyle(.roundedBorder)
                            Button("Choose App…") {
                                if let url = model.shortcuts.chooseApplicationURL() {
                                    model.newShortcutAppPath = url.path
                                    if model.newShortcutTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        model.newShortcutTitle = url.deletingPathExtension().lastPathComponent
                                    }
                                }
                            }
                        }

                    case .url:
                        TextField("https://example.com", text: $model.newShortcutURLString)
                            .textFieldStyle(.roundedBorder)

                    case .appleShortcut:
                        TextField("Exact Apple Shortcut name", text: $model.newShortcutAppleName)
                            .textFieldStyle(.roundedBorder)
                    }

                    if let err = model.shortcutFormError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    HStack {
                        Button("Add Shortcut") {
                            addShortcutFromDraft()
                        }
                        .buttonStyle(.borderedProminent)
                        Spacer()
                    }
                }
                .padding(6)
            }

            if let execError = model.shortcuts.lastErrorMessage {
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(execError)
                            .font(.caption)
                            .foregroundStyle(.red)
                        if model.permissions.shortcutsAutomationStatus == .denied {
                            Button("Open Automation Settings…") {
                                model.permissions.openSystemSettingsAutomation()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
            }

            GroupBox("Saved Shortcuts") {
                if model.shortcuts.shortcuts.isEmpty {
                    Text("No shortcuts added yet.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 90)
                } else {
                    VStack(spacing: 6) {
                        ForEach(model.shortcuts.shortcuts) { item in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.callout.weight(.medium))
                                    Text("\(item.kind.kindLabel) · \(item.kind.targetSummary)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("Run") {
                                    Task { _ = await model.shortcuts.runShortcut(id: item.id) }
                                }
                                Button(role: .destructive) {
                                    model.shortcuts.removeShortcut(id: item.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            if item.id != model.shortcuts.shortcuts.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    private func addShortcutFromDraft() {
        model.shortcutFormError = nil
        do {
            switch model.shortcutDraftKind {
            case .app:
                let url = URL(fileURLWithPath: model.newShortcutAppPath.trimmingCharacters(in: .whitespacesAndNewlines))
                _ = try model.shortcuts.addAppShortcut(title: model.newShortcutTitle, appURL: url)
                model.newShortcutAppPath = ""
            case .url:
                _ = try model.shortcuts.addURLShortcut(title: model.newShortcutTitle, urlString: model.newShortcutURLString)
                model.newShortcutURLString = "https://"
            case .appleShortcut:
                _ = try model.shortcuts.addAppleShortcut(title: model.newShortcutTitle, shortcutName: model.newShortcutAppleName)
                model.newShortcutAppleName = ""
            }
            model.newShortcutTitle = ""
        } catch {
            model.shortcutFormError = error.localizedDescription
        }
    }

    // MARK: - Senses & Sound

    private var sensesAndSoundSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Senses & Sound")
                .font(.title2.weight(.semibold))

            if model.safeStart.isSafeStartActive {
                GroupBox {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Safe-Start Mode Active")
                                .font(.headline)
                                .foregroundStyle(.orange)
                            Text("Optional monitors, Music polling, sound, and clipboard monitoring were paused after an incomplete shutdown.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore Normal Monitors") {
                            model.onRestoreFromSafeStart()
                        }
                    }
                    .padding(4)
                }
            }

            GroupBox("Typing Activity Reactions (Passive)") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(
                        "React to typing activity (Work mood — never reads key identity)",
                        isOn: Binding(
                            get: { model.typingReactionsEnabled },
                            set: { enabled in
                                model.typingReactionsEnabled = enabled
                                model.onTypingReactionsChanged(enabled)
                            }
                        )
                    )
                    Text("Input Monitoring Permission: \(model.permissions.inputMonitoringStatus.rawValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let diag = model.typingMonitor.lastDiagnosticMessage {
                        Text(diag)
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if model.typingReactionsEnabled && !model.typingMonitor.isRunning {
                        Text("Waiting for macOS Input Monitoring permission. Toggle Kitty off and back on in System Settings → Input Monitoring, then reopen Kitty.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if model.permissions.inputMonitoringStatus != .granted || (model.typingReactionsEnabled && !model.typingMonitor.isRunning) {
                        Button("Open Input Monitoring Settings…") {
                            model.permissions.openSystemSettingsInputMonitoring()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            GroupBox("Apple Music Integration") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(
                        "Wear headphones & dance when Apple Music is playing",
                        isOn: Binding(
                            get: { model.musicReactionsEnabled },
                            set: { enabled in
                                model.musicReactionsEnabled = enabled
                                model.onMusicReactionsChanged(enabled)
                            }
                        )
                    )
                    Text("Reads only play/pause state when Music is running. Never reads song titles, artists, or listening history, and never launches Music automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Kitty Chill (Open Apple Music & Dance)") {
                        model.musicReactionsEnabled = true
                        model.onKittyChill()
                    }
                    Text("Music Automation Status: \(model.permissions.musicAutomationStatus.rawValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let diag = model.musicMonitor.lastDiagnosticMessage {
                        Text(diag)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    if model.permissions.musicAutomationStatus == .denied {
                        Button("Open Automation Settings…") {
                            model.permissions.openSystemSettingsAutomation()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            GroupBox("Local Sound Effects") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(
                        "Mute All Kitty Sounds",
                        isOn: Binding(
                            get: { model.soundManager.isMuted },
                            set: { muted in
                                model.soundManager.isMuted = muted
                                model.onSoundMutedChanged(muted)
                            }
                        )
                    )

                    HStack {
                        Text("Volume")
                        Slider(
                            value: Binding(
                                get: { Double(model.soundManager.volume) },
                                set: { model.soundManager.volume = Float($0) }
                            ),
                            in: 0.0...1.0
                        )
                    }

                    Text("Quiet hours (configured in Reminders) also mute Kitty sounds automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Text("Preview:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(KittySoundEffect.allCases, id: \.self) { effect in
                            Button(effect.rawValue) {
                                model.soundManager.play(effect)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }
        }
    }

    // MARK: - Privacy & Local Settings

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Privacy & Local Settings")
                .font(.title2.weight(.semibold))

            GroupBox("Launch at Login & Exam / Interview Safety") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(
                        "Launch Kitty at Login (SMAppService.mainApp)",
                        isOn: Binding(
                            get: { model.launchAtLogin.isDesiredEnabled },
                            set: { enabled in
                                _ = model.launchAtLogin.setEnabled(enabled)
                            }
                        )
                    )
                    HStack {
                        Text("macOS Login Item Status: \(model.launchAtLogin.systemStatus.rawValue)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Refresh") {
                            model.launchAtLogin.refreshStatus()
                        }
                        if model.launchAtLogin.isDesiredEnabled && model.launchAtLogin.systemStatus != .enabled {
                            Button("Repair Login Item") {
                                _ = model.launchAtLogin.repairIfNeeded()
                            }
                        }
                        Button("Login Items Settings…") {
                            model.launchAtLogin.openLoginItemsSystemSettings()
                        }
                    }
                    if let loginDiag = model.launchAtLogin.lastDiagnosticMessage {
                        Text(loginDiag)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Exam / Interview Safety")
                                .font(.callout.weight(.semibold))
                            Text("Hide is temporary only. Complete shutdown disables Launch at Login, cancels notifications, stops all monitors/timers/audio, and quits Kitty. Compatibility ultimately depends on your exam or interview provider's rules.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Prepare for Exam / Interview…", role: .destructive) {
                            model.onPrepareForExam()
                        }
                    }
                }
                .padding(6)
            }

            GroupBox("Privacy & Local-Only Guarantees") {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Kitty has no network access, servers, analytics, or telemetry.", systemImage: "wifi.slash")
                    Label("Typing reactions never read, store, or display key identity.", systemImage: "keyboard")
                    Label("Clipboard history is local, pauseable, clearable, and memory-only unless encrypted persistence is opted in.", systemImage: "lock.shield")
                    Label("Music integration reads only play/pause state.", systemImage: "music.note")
                    Label("File holding stores references only and never copies or deletes files automatically.", systemImage: "folder")
                    Label("Optional permissions can be denied without breaking the core pet.", systemImage: "checkmark.shield")
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            GroupBox("Active Skin & Display") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Version \(model.diagnostics.appVersion) · Local-Only (arm64)")
                    Text("Skin: \(model.diagnostics.activeSkinName) (\(model.diagnostics.activeSkinID))")
                    Text("Display: \(model.diagnostics.currentScreenName)")
                    Text("Panel: \(Int(model.diagnostics.panelFrame.origin.x)), \(Int(model.diagnostics.panelFrame.origin.y)) · \(Int(model.diagnostics.panelFrame.width))×\(Int(model.diagnostics.panelFrame.height)) pt")
                        .foregroundStyle(.secondary)

                    if let error = model.diagnostics.lastSkinError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    HStack {
                        Button("Choose Custom Image…", action: model.onChooseCustomImage)
                        Button("Open Skins Folder…", action: model.onOpenSkinsFolder)
                        Button("Reload Skins", action: model.onReloadSkins)
                    }
                    .padding(.top, 4)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            GroupBox("Clear Local Kitty Data") {
                HStack(spacing: 10) {
                    Button("Clear Clipboard History", role: .destructive) {
                        model.clipboard.clearAll()
                    }
                    Button("Clear Held Files", role: .destructive) {
                        model.fileHolder.clearAll()
                    }
                    Button("Cancel All Reminders", role: .destructive) {
                        model.reminders.cancelAllReminders()
                    }
                    Button("Clear Shortcuts", role: .destructive) {
                        model.shortcuts.clearAll()
                    }
                    Button("Reset Preferences", role: .destructive) {
                        model.onResetPreferences()
                    }
                }
                .padding(6)
            }
        }
    }
}

@MainActor
public final class ToolsWindowController {
    private var window: NSWindow?
    private var model: ToolsViewModel?

    public init() {}

    public func show(tab: ToolsTab, model: ToolsViewModel) {
        model.selectedTab = tab
        self.model = model

        if let existing = window {
            existing.contentView = NSHostingView(rootView: ToolsAndSettingsView(model: model))
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingView(rootView: ToolsAndSettingsView(model: model))
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Kitty — Tools & Settings"
        win.contentView = hosting
        win.isReleasedWhenClosed = false
        win.center()
        window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    public func close() {
        window?.close()
        window = nil
    }
}
