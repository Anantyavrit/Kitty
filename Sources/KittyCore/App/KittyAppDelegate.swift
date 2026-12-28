import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
public final class KittyAppDelegate: NSObject, NSApplicationDelegate, KittyMenuActions {
    private let preferencesStore = LocalPreferencesStore()
    private let placementStore = WindowPlacementStore()
    private let skinLoader = SkinLoader()
    private let toolsWindowController = ToolsWindowController()
    private let safeStartController = SafeStartController()

    private let permissionCoordinator = PermissionCoordinator()
    private var clipboardService: ClipboardHistoryService?
    private var fileHolderService: FileHolderService?
    private var screenshotService: ScreenshotService?
    private var focusTimerService: FocusTimerService?
    private var reminderService: ReminderService?
    private var shortcutService: ShortcutService?
    private var typingMonitor: TypingActivityMonitor?
    private var mouseMonitor: MouseActivityMonitor?
    private var musicMonitor: MusicActivityMonitor?
    private var soundManager: SoundManager?
    private var launchAtLoginService: LaunchAtLoginService?
    private var examShutdownController: ExamShutdownController?

    private var preferences = KittyPreferences()
    private var animationController: AnimationController?
    private var moodEngine: MoodDecisionEngine?
    private var movementController: MovementController?
    private var panelController: PetPanelController?
    private var statusItemController: StatusItemController?
    private var menuBuilder: KittyMenuBuilder?

    private var activeSkinID: String = LoadedSkin.builtInID
    private var activeSkinName: String = "Classic Kitty (Built-in)"
    private var lastSkinError: String?
    private var isUsingBuiltInFallback: Bool = false
    private var didExecuteExamShutdown = false

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure agent-style behavior (no Dock icon) in all launch modes.
        NSApp.setActivationPolicy(.accessory)

        safeStartController.beginSession()
        preferences = preferencesStore.load()

        let initialSkinResult: SkinLoadResult
        do {
            initialSkinResult = try skinLoader.loadSelectedSkinOrFallback(preferredSkinID: preferences.selectedSkinID)
        } catch {
            showFatalStartupError(error.localizedDescription)
            NSApp.terminate(nil)
            return
        }

        updateSkinStatus(from: initialSkinResult)

        let animator = AnimationController(
            skin: initialSkinResult.skin,
            initialState: .idle,
            targetDisplaySize: preferences.petDisplaySize
        )
        self.animationController = animator

        let engine = MoodDecisionEngine(
            isFollowModeEnabled: preferences.isFollowModeEnabled,
            isAutonomousEnabled: preferences.isAutonomousBehaviorEnabled
        )
        self.moodEngine = engine

        let mover = MovementController()
        self.movementController = mover

        let sound = SoundManager(isMuted: preferences.isSoundMuted || safeStartController.isSafeStartActive)
        self.soundManager = sound

        // Launch at Login (off by default, re-checked on every launch, never enabled silently)
        let loginService = LaunchAtLoginService(desiredEnabled: preferences.launchAtLoginDesired)
        loginService.onDesiredChanged = { [weak self] desired in
            self?.preferences.launchAtLoginDesired = desired
            if let prefs = self?.preferences {
                self?.preferencesStore.save(prefs)
            }
        }
        self.launchAtLoginService = loginService

        // Phase 3 Tools
        let clipboard = ClipboardHistoryService(persistenceEnabled: preferences.clipboardPersistenceEnabled)
        if !safeStartController.isSafeStartActive {
            clipboard.startMonitoring()
        }
        self.clipboardService = clipboard

        let fileHolder = FileHolderService()
        fileHolder.onEvent = { [weak engine] event in
            engine?.reportFileHolderEvent(event)
        }
        self.fileHolderService = fileHolder

        let initialFolder = preferences.screenshotFolderPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let screenshots = ScreenshotService(
            permissionCoordinator: permissionCoordinator,
            initialSaveFolderURL: initialFolder,
            includeKitty: preferences.includeKittyInScreenshots
        )
        screenshots.onFolderChanged = { [weak self] newFolder in
            self?.preferences.screenshotFolderPath = newFolder.path
            if let prefs = self?.preferences {
                self?.preferencesStore.save(prefs)
            }
        }
        self.screenshotService = screenshots

        let reminders = ReminderService(permissionCoordinator: permissionCoordinator)
        reminders.onReminderTriggered = { [weak engine] reminder in
            engine?.triggerAlert(duration: 5.0, description: "alert: \(reminder.title)")
        }
        reminders.startForegroundMonitoring()
        self.reminderService = reminders

        sound.quietHoursProvider = { [weak reminders] in
            reminders?.quietHours ?? QuietHoursConfig()
        }

        let focusTimer = FocusTimerService(config: preferences.focusTimerConfig)
        focusTimer.onMoodPhaseChanged = { [weak engine, weak sound] phase in
            engine?.setFocusPhase(phase)
            sound?.isFocusSuppressionActive = (phase == .focusing)
        }
        focusTimer.onFocusSessionCompleted = { [weak engine, weak sound] in
            sound?.isFocusSuppressionActive = false
            engine?.triggerFocusCompleted()
        }
        focusTimer.onSendNotification = { [weak reminders] title, body in
            reminders?.sendImmediateNotification(title: title, body: body)
        }
        focusTimer.onConfigChanged = { [weak self] newConfig in
            self?.preferences.focusTimerConfig = newConfig
            if let prefs = self?.preferences {
                self?.preferencesStore.save(prefs)
            }
        }
        self.focusTimerService = focusTimer

        // Phase 4 Shortcuts
        let shortcuts = ShortcutService(permissionCoordinator: permissionCoordinator)
        shortcuts.onShortcutExecuted = { [weak engine] shortcut in
            guard let engine else { return }
            engine.pushIntent(BehaviorIntent(
                state: .happy,
                reason: .userClick,
                reasonDescription: "happy: ran shortcut \(shortcut.title)",
                priority: .typingAndMouse,
                duration: 1.8,
                canBeInterrupted: true,
                effects: [.sparkles],
                createdAt: Date()
            ))
        }
        shortcuts.onShortcutFailed = { [weak engine] shortcut, _ in
            engine?.triggerAlert(duration: 3.0, description: "alert: shortcut \(shortcut.title) failed")
        }
        self.shortcutService = shortcuts

        // Phase 5 Senses (never request permissions at launch)
        let mouseMon = MouseActivityMonitor()
        mouseMon.onCursorMoved = { [weak engine] loc in
            engine?.activityMonitor.sampleCursorLocation(loc, at: Date())
        }
        if !safeStartController.isSafeStartActive {
            mouseMon.start()
        }
        self.mouseMonitor = mouseMon

        let typingMon = TypingActivityMonitor(permissionCoordinator: permissionCoordinator)
        typingMon.onTypingDetected = { [weak engine] in
            engine?.recordTypingActivity()
        }
        if preferences.typingReactionsEnabled && !safeStartController.isSafeStartActive {
            _ = typingMon.start(requestPermissionIfNeeded: false)
        }
        self.typingMonitor = typingMon

        let musicMon = MusicActivityMonitor(permissionCoordinator: permissionCoordinator)
        musicMon.onPlaybackChanged = { [weak engine] isPlaying in
            engine?.setMusicPlaying(isPlaying)
        }
        musicMon.onPermissionDenied = { [weak self] _ in
            self?.preferences.musicReactionsEnabled = false
            if let prefs = self?.preferences {
                self?.preferencesStore.save(prefs)
            }
            self?.statusItemController?.refresh()
        }
        if preferences.musicReactionsEnabled && !safeStartController.isSafeStartActive {
            musicMon.start()
        }
        self.musicMonitor = musicMon

        let builder = KittyMenuBuilder(actions: self)
        self.menuBuilder = builder

        let panelCtrl = PetPanelController(
            animationController: animator,
            moodEngine: engine,
            movementController: mover,
            soundController: sound,
            placementStore: placementStore,
            menuProvider: { [weak self] in
                self?.buildCurrentMenu() ?? NSMenu()
            }
        )
        panelCtrl.onVisibilityChanged = { [weak self] hidden in
            self?.preferences.isPetHidden = hidden
            self?.preferencesStore.save(self?.preferences ?? KittyPreferences())
            self?.statusItemController?.refresh()
        }
        panelCtrl.onStateChanged = { [weak self] _ in
            self?.statusItemController?.refresh()
        }
        panelCtrl.onFilesDropped = { [weak fileHolder] urls in
            _ = fileHolder?.addFiles(urls)
        }
        self.panelController = panelCtrl

        let statusCtrl = StatusItemController(menuProvider: { [weak self] in
            self?.buildCurrentMenu() ?? NSMenu()
        })
        self.statusItemController = statusCtrl

        self.examShutdownController = ExamShutdownController(
            launchAtLogin: loginService,
            reminderService: reminders,
            focusTimerService: focusTimer,
            clipboardService: clipboard,
            mouseMonitor: mouseMon,
            typingMonitor: typingMon,
            musicMonitor: musicMon,
            soundManager: sound,
            moodEngine: engine,
            panelController: panelCtrl,
            statusItemController: statusCtrl,
            toolsWindowController: toolsWindowController,
            screenshotService: screenshots,
            safeStartController: safeStartController
        )

        panelCtrl.present(hidden: preferences.isPetHidden)

        // First-run setup question for Launch at Login (never enables silently).
        if !preferences.hasAskedLaunchAtLoginSetup {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.presentFirstRunLaunchAtLoginChoice()
            }
        }
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        if preferences.typingReactionsEnabled,
           !(typingMonitor?.isRunning ?? false),
           !safeStartController.isSafeStartActive {
            if typingMonitor?.start(requestPermissionIfNeeded: false) == true {
                statusItemController?.refresh()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if !didExecuteExamShutdown {
            safeStartController.markCleanTermination()
            toolsWindowController.close()
            screenshotService?.removeOverlays()
            focusTimerService?.teardown()
            clipboardService?.stopMonitoring()
            reminderService?.stopForegroundMonitoring()
            mouseMonitor?.stop()
            typingMonitor?.stop()
            musicMonitor?.stop()
            soundManager?.stopAll()
            panelController?.teardown()
            statusItemController?.teardown()
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - KittyMenuActions

    public func togglePetVisibility() {
        guard let panelController else { return }
        panelController.setHidden(!panelController.isHidden)
    }

    public func toggleAutonomousBehavior() {
        preferences.isAutonomousBehaviorEnabled.toggle()
        preferencesStore.save(preferences)
        panelController?.setAutonomousEnabled(preferences.isAutonomousBehaviorEnabled)
        statusItemController?.refresh()
    }

    public func toggleBehaviorPaused() {
        guard let moodEngine else { return }
        panelController?.setBehaviorPaused(!moodEngine.isBehaviorPaused)
        statusItemController?.refresh()
    }

    public func toggleFollowMode() {
        preferences.isFollowModeEnabled.toggle()
        preferencesStore.save(preferences)
        panelController?.setFollowModeEnabled(preferences.isFollowModeEnabled)
        statusItemController?.refresh()
    }

    public func toggleSleepQuietly() {
        guard let moodEngine else { return }
        panelController?.setSleepQuietly(!moodEngine.isSleepQuietlyEnabled)
        statusItemController?.refresh()
    }

    #if DEBUG
    public func setDebugTestAnimation(_ state: PetState?) {
        panelController?.setDebugTestAnimation(state)
        statusItemController?.refresh()
    }
    #endif

    public func holdFilesFromClipboard() {
        guard let fileHolderService else { return }
        let added = fileHolderService.holdFilesFromPasteboard()
        if added == 0 {
            showLocalErrorAlert(
                title: "No Files on Clipboard",
                message: "Copy one or more files in Finder first, then choose Hold Files from Clipboard."
            )
        }
        statusItemController?.refresh()
    }

    public func copyHeldFilesToClipboard() {
        _ = fileHolderService?.copyHeldFilesToClipboard()
    }

    public func openToolsWindow(tab: ToolsTab) {
        guard let fileHolderService,
              let clipboardService,
              let focusTimerService,
              let reminderService,
              let screenshotService,
              let shortcutService,
              let typingMonitor,
              let musicMonitor,
              let soundManager,
              let launchAtLoginService else { return }

        let model = ToolsViewModel(
            diagnostics: buildDiagnosticsSnapshot(),
            typingReactionsEnabled: preferences.typingReactionsEnabled,
            musicReactionsEnabled: preferences.musicReactionsEnabled,
            fileHolder: fileHolderService,
            clipboard: clipboardService,
            focusTimer: focusTimerService,
            reminders: reminderService,
            screenshots: screenshotService,
            shortcuts: shortcutService,
            typingMonitor: typingMonitor,
            musicMonitor: musicMonitor,
            soundManager: soundManager,
            launchAtLogin: launchAtLoginService,
            safeStart: safeStartController,
            permissions: permissionCoordinator,
            onChooseCustomImage: { [weak self] in
                self?.chooseCustomImageSkin()
            },
            onOpenSkinsFolder: { [weak self] in
                self?.openSkinsFolder()
            },
            onReloadSkins: { [weak self] in
                self?.reloadSkins()
            },
            onResetPreferences: { [weak self] in
                self?.resetAllLocalPreferences()
            },
            onClipboardPersistenceChanged: { [weak self] enabled in
                self?.preferences.clipboardPersistenceEnabled = enabled
                if let prefs = self?.preferences {
                    self?.preferencesStore.save(prefs)
                }
            },
            onIncludeKittyInScreenshotsChanged: { [weak self] enabled in
                self?.preferences.includeKittyInScreenshots = enabled
                if let prefs = self?.preferences {
                    self?.preferencesStore.save(prefs)
                }
            },
            onTypingReactionsChanged: { [weak self] enabled in
                self?.setTypingReactionsEnabled(enabled)
            },
            onMusicReactionsChanged: { [weak self] enabled in
                self?.setMusicReactionsEnabled(enabled)
            },
            onKittyChill: { [weak self] in
                self?.kittyChill()
            },
            onSoundMutedChanged: { [weak self] muted in
                self?.setSoundMuted(muted)
            },
            onRestoreFromSafeStart: { [weak self] in
                self?.restoreNormalMonitorsFromSafeStart()
            },
            onPrepareForExam: { [weak self] in
                self?.prepareForExamOrInterview()
            }
        )
        toolsWindowController.show(tab: tab, model: model)
    }

    public func startFocusTimer() {
        focusTimerService?.startFocus()
        statusItemController?.refresh()
    }

    public func togglePauseFocusTimer() {
        guard let focusTimerService else { return }
        if focusTimerService.runState == .running {
            focusTimerService.pause()
        } else if focusTimerService.runState == .paused {
            focusTimerService.resume()
        }
        statusItemController?.refresh()
    }

    public func resetFocusTimer() {
        focusTimerService?.reset()
        statusItemController?.refresh()
    }

    public func captureScreenshotArea() {
        guard let screenshotService else { return }
        Task { @MainActor in
            let savedURL = await screenshotService.captureSelectedArea()
            if savedURL == nil, let err = screenshotService.lastErrorMessage {
                showLocalErrorAlert(title: "Screenshot Error", message: err)
            }
        }
    }

    public func captureScreenshotFullDisplay() {
        guard let screenshotService else { return }
        Task { @MainActor in
            let savedURL = await screenshotService.captureFullDisplay()
            if savedURL == nil, let err = screenshotService.lastErrorMessage {
                showLocalErrorAlert(title: "Screenshot Error", message: err)
            }
        }
    }

    public func chooseScreenshotFolder() {
        _ = screenshotService?.chooseSaveFolder()
    }

    public func toggleIncludeKittyInScreenshots() {
        guard let screenshotService else { return }
        screenshotService.includeKittyInScreenshots.toggle()
        preferences.includeKittyInScreenshots = screenshotService.includeKittyInScreenshots
        preferencesStore.save(preferences)
    }

    public func runShortcut(id: UUID) {
        guard let shortcutService else { return }
        Task { @MainActor in
            let result = await shortcutService.runShortcut(id: id)
            if case .failure(let err) = result {
                showLocalErrorAlert(title: "Shortcut Error", message: err.localizedDescription)
            }
        }
    }

    public func toggleTypingReactions() {
        setTypingReactionsEnabled(!preferences.typingReactionsEnabled)
    }

    public func toggleMusicReactions() {
        setMusicReactionsEnabled(!preferences.musicReactionsEnabled)
    }

    public func kittyChill() {
        if !preferences.musicReactionsEnabled || !(musicMonitor?.isRunning ?? false) {
            setMusicReactionsEnabled(true)
        }

        guard let musicURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") else {
            showLocalErrorAlert(
                title: "Apple Music Not Found",
                message: "Could not locate Apple Music on this Mac."
            )
            return
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: musicURL, configuration: config) { [weak self] _, error in
            if let error {
                Task { @MainActor [weak self] in
                    self?.showLocalErrorAlert(
                        title: "Could Not Open Apple Music",
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    public func toggleSoundMuted() {
        setSoundMuted(!preferences.isSoundMuted)
    }

    public func toggleLaunchAtLogin() {
        guard let launchAtLoginService else { return }
        let target = !launchAtLoginService.isDesiredEnabled
        let ok = launchAtLoginService.setEnabled(target)
        if !ok, let diag = launchAtLoginService.lastDiagnosticMessage {
            showLocalErrorAlert(title: "Launch at Login", message: diag)
        }
        statusItemController?.refresh()
    }

    public func prepareForExamOrInterview() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Prepare for Exam / Interview?"
        alert.informativeText = """
        Complete shutdown is the safest mode for proctored sessions (Hide is temporary only).

        Continuing will immediately:
        • Turn off Launch at Login
        • Cancel and clear all Kitty notifications
        • Stop timers, clipboard, mouse, typing, and Apple Music monitors
        • Stop audio, close all Kitty windows, and quit Kitty completely
        """
        alert.addButton(withTitle: "Shut Down Kitty Now")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        didExecuteExamShutdown = true
        examShutdownController?.executeShutdown()
    }

    public func resetPetPosition() {
        panelController?.resetPosition()
    }

    public func selectDisplaySize(_ size: Double) {
        preferences.petDisplaySize = KittyPreferences.clampDisplaySize(size)
        preferencesStore.save(preferences)
        panelController?.applyDisplaySize(preferences.petDisplaySize)
        statusItemController?.refresh()
    }

    public func selectSkin(id: String) {
        loadAndApplySkin(preferredID: id, showErrorAlertIfFailed: true)
    }

    public func chooseCustomImageSkin() {
        let openPanel = NSOpenPanel()
        openPanel.title = "Choose a Kitty Design Image"
        openPanel.message = "Select a PNG, JPEG, WebP, HEIC, or GIF image. Kitty will convert it into a local skin."
        openPanel.allowedContentTypes = [.image]
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false
        openPanel.canChooseFiles = true

        NSApp.activate(ignoringOtherApps: true)
        guard openPanel.runModal() == .OK, let imageURL = openPanel.url else {
            return
        }

        do {
            let importer = CustomImageSkinImporter(skinLoader: skinLoader)
            let descriptor = try importer.importImage(from: imageURL)
            loadAndApplySkin(preferredID: descriptor.id, showErrorAlertIfFailed: true)
        } catch {
            showLocalErrorAlert(
                title: "Could Not Import Custom Image",
                message: error.localizedDescription
            )
        }
    }

    public func openSkinsFolder() {
        do {
            try skinLoader.ensureUserSkinsDirectoryExists()
            NSWorkspace.shared.open(skinLoader.userSkinsDirectory)
        } catch {
            showLocalErrorAlert(
                title: "Could Not Open Skins Folder",
                message: error.localizedDescription
            )
        }
    }

    public func reloadSkins() {
        loadAndApplySkin(preferredID: preferences.selectedSkinID, showErrorAlertIfFailed: true)
    }

    public func quitApplication() {
        NSApp.terminate(nil)
    }

    // MARK: - Senses & Setup Helpers

    private func setTypingReactionsEnabled(_ enabled: Bool) {
        guard let typingMonitor else { return }
        if enabled {
            preferences.typingReactionsEnabled = true
            preferencesStore.save(preferences)
            if !typingMonitor.start(requestPermissionIfNeeded: true) {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = "Input Monitoring Permission Needed"
                alert.informativeText = (typingMonitor.lastDiagnosticMessage ?? "Enable Kitty in System Settings → Privacy & Security → Input Monitoring.") + "\n\nTyping Reactions will stay enabled and start automatically as soon as permission is granted."
                alert.addButton(withTitle: "Open Input Monitoring Settings…")
                alert.addButton(withTitle: "OK")
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn {
                    permissionCoordinator.openSystemSettingsInputMonitoring()
                }
            }
        } else {
            typingMonitor.stop()
            preferences.typingReactionsEnabled = false
            preferencesStore.save(preferences)
        }
        statusItemController?.refresh()
    }

    private func setMusicReactionsEnabled(_ enabled: Bool) {
        guard let musicMonitor else { return }
        preferences.musicReactionsEnabled = enabled
        preferencesStore.save(preferences)
        if enabled {
            musicMonitor.start()
        } else {
            musicMonitor.stop()
        }
        statusItemController?.refresh()
    }

    private func setSoundMuted(_ muted: Bool) {
        preferences.isSoundMuted = muted
        preferencesStore.save(preferences)
        soundManager?.isMuted = muted
        statusItemController?.refresh()
    }

    private func restoreNormalMonitorsFromSafeStart() {
        safeStartController.exitSafeStartMode()
        clipboardService?.startMonitoring()
        mouseMonitor?.start()
        soundManager?.isMuted = preferences.isSoundMuted
        if preferences.typingReactionsEnabled {
            _ = typingMonitor?.start(requestPermissionIfNeeded: false)
        }
        if preferences.musicReactionsEnabled {
            musicMonitor?.start()
        }
        statusItemController?.refresh()
    }

    private func presentFirstRunLaunchAtLoginChoice() {
        guard !preferences.hasAskedLaunchAtLoginSetup else { return }
        preferences.hasAskedLaunchAtLoginSetup = true
        preferencesStore.save(preferences)

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Launch Kitty at Login?"
        alert.informativeText = "Kitty is off at login by default. Would you like Kitty to start automatically when you log in using macOS Login Items? You can change this anytime in Settings or the menu bar."
        alert.addButton(withTitle: "Keep Off (Recommended)")
        alert.addButton(withTitle: "Enable Launch at Login")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            _ = launchAtLoginService?.setEnabled(true)
            statusItemController?.refresh()
        }
    }

    // MARK: - Helpers

    private func resetAllLocalPreferences() {
        preferencesStore.resetAll()
        placementStore.clear()
        preferences = KittyPreferences()
        _ = launchAtLoginService?.setEnabled(false)
        setTypingReactionsEnabled(false)
        setMusicReactionsEnabled(false)
        setSoundMuted(false)
        panelController?.applyDisplaySize(preferences.petDisplaySize)
        panelController?.setFollowModeEnabled(false)
        panelController?.setAutonomousEnabled(true)
        panelController?.resetPosition()
        loadAndApplySkin(preferredID: LoadedSkin.builtInID, showErrorAlertIfFailed: false)
    }

    private func buildDiagnosticsSnapshot() -> KittyDiagnosticsSnapshot {
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        let snap = panelController?.currentDecisionSnapshot
        let stateDesc = snap?.isSulking == true
            ? "Angry (Sulking)"
            : (snap?.state.rawValue.capitalized ?? "Idle")

        return KittyDiagnosticsSnapshot(
            appVersion: version,
            activeSkinName: activeSkinName,
            activeSkinID: activeSkinID,
            isUsingBuiltInFallback: isUsingBuiltInFallback,
            lastSkinError: lastSkinError,
            userSkinsFolderPath: skinLoader.userSkinsDirectory.path,
            currentScreenName: panelController?.currentScreenName() ?? "Unknown Display",
            panelFrame: panelController?.panel.frame ?? .zero,
            currentStateName: stateDesc,
            isFollowModeEnabled: preferences.isFollowModeEnabled
        )
    }

    private func buildCurrentMenu() -> NSMenu {
        guard let menuBuilder else { return NSMenu() }
        let snap = panelController?.currentDecisionSnapshot
        let overrideState: PetState? = (snap?.activeIntent?.reason == .debugAnimationTest)
            ? snap?.activeIntent?.state
            : nil
        let context = KittyMenuContext(
            isPetHidden: panelController?.isHidden ?? preferences.isPetHidden,
            isAutonomousEnabled: preferences.isAutonomousBehaviorEnabled,
            isBehaviorPaused: snap?.isBehaviorPaused ?? false,
            isFollowModeEnabled: preferences.isFollowModeEnabled,
            isSleepQuietlyEnabled: snap?.isSleepQuietlyEnabled ?? false,
            currentState: snap?.state ?? .idle,
            debugReasonDescription: snap?.reasonDescription ?? "idle",
            debugOverrideState: overrideState,
            currentDisplaySize: preferences.petDisplaySize,
            activeSkinID: activeSkinID,
            activeSkinName: activeSkinName,
            lastSkinError: lastSkinError,
            availableSkins: skinLoader.discoverAvailableSkins(),
            heldFileCount: fileHolderService?.items.count ?? 0,
            clipboardItemCount: clipboardService?.items.count ?? 0,
            isClipboardPaused: clipboardService?.isPaused ?? false,
            focusTimerPhase: focusTimerService?.phase ?? .idle,
            focusTimerRunState: focusTimerService?.runState ?? .stopped,
            focusTimerRemainingText: focusTimerService?.formattedRemainingTime ?? "25:00",
            reminderCount: reminderService?.reminders.filter(\.isEnabled).count ?? 0,
            includeKittyInScreenshots: screenshotService?.includeKittyInScreenshots ?? false,
            shortcuts: shortcutService?.shortcuts ?? [],
            typingReactionsEnabled: preferences.typingReactionsEnabled,
            isTypingMonitorActive: typingMonitor?.isRunning ?? false,
            musicReactionsEnabled: preferences.musicReactionsEnabled,
            isSoundMuted: preferences.isSoundMuted,
            launchAtLoginEnabled: launchAtLoginService?.isDesiredEnabled ?? false,
            isSafeStartActive: safeStartController.isSafeStartActive
        )
        return menuBuilder.buildMenu(context: context)
    }

    private func loadAndApplySkin(preferredID: String, showErrorAlertIfFailed: Bool) {
        do {
            let result = try skinLoader.loadSelectedSkinOrFallback(preferredSkinID: preferredID)
            updateSkinStatus(from: result)

            if !result.fellBackToPlaceholder {
                preferences.selectedSkinID = preferredID
            } else {
                preferences.selectedSkinID = LoadedSkin.builtInID
            }
            preferencesStore.save(preferences)

            panelController?.applySkin(result.skin)
            statusItemController?.refresh()

            if showErrorAlertIfFailed, let errorMessage = result.errorMessage {
                showLocalErrorAlert(title: "Skin Validation Error", message: errorMessage)
            }
        } catch {
            showLocalErrorAlert(
                title: "Skin Load Error",
                message: error.localizedDescription
            )
        }
    }

    private func updateSkinStatus(from result: SkinLoadResult) {
        activeSkinID = result.skin.id
        activeSkinName = result.skin.manifest.name
        lastSkinError = result.errorMessage
        isUsingBuiltInFallback = result.fellBackToPlaceholder
    }

    private func showLocalErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func showFatalStartupError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Kitty Failed to Start"
        alert.informativeText = message
        alert.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
