import Foundation
import Testing
@testable import KittyCore

private final class Phase5TestClock: PetClock, @unchecked Sendable {
    var now: Date

    init(now: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.now = now
    }
}

@MainActor
private final class MockLoginController: MainAppLoginItemControlling {
    var status: LaunchAtLoginStatus = .notRegistered
    var registerCalls = 0
    var unregisterCalls = 0
    var shouldThrowOnRegister = false

    func register() throws {
        registerCalls += 1
        if shouldThrowOnRegister {
            throw NSError(domain: "TestLoginError", code: 1)
        }
        status = .enabled
    }

    func unregister() throws {
        unregisterCalls += 1
        status = .notRegistered
    }
}

@MainActor
private final class MockMusicQuerier: MusicPlaybackQuerying {
    var nextResult: MusicPlayerQueryResult = .notRunning

    func queryPlayerState() -> MusicPlayerQueryResult {
        nextResult
    }
}

@MainActor
private final class MockNotificationCleanupCenter: LocalNotificationCentering {
    var cancelledAllCount = 0

    func scheduleNotification(
        id: String,
        title: String,
        body: String,
        triggerDate: Date?,
        repeatIntervalSeconds: TimeInterval?
    ) async {}

    func cancelNotifications(ids: [String]) {}

    func cancelAllNotifications() {
        cancelledAllCount += 1
    }
}

@MainActor
private final class MockTerminator: ProcessTerminating {
    private(set) var terminateCalledCount = 0

    func terminateApplication() {
        terminateCalledCount += 1
    }
}

@Suite("Phase 5 Senses, Sound, Launch at Login, Safe-Start, and Exam Shutdown")
struct Phase5SensesAndSafetyTests {
    @Test("SoundManager locates all 6 bundled WAVs and respects mute, quiet hours, and focus suppression")
    @MainActor
    func soundManagerMuteQuietAndFocus() {
        var comps = DateComponents(year: 2026, month: 12, day: 29, hour: 23, minute: 0)
        let nightDate = Calendar.current.date(from: comps)!
        comps.hour = 14
        let dayDate = Calendar.current.date(from: comps)!
        let clock = Phase5TestClock(now: dayDate)

        let manager = SoundManager(clock: clock)
        for effect in KittySoundEffect.allCases {
            #expect(manager.soundURL(for: effect) != nil, "Missing sound file for \(effect.rawValue)")
        }

        // Normal daytime play
        manager.play(.meow)
        #expect(manager.playedEffects == [.meow])

        // Mute blocks sound
        manager.isMuted = true
        manager.play(.happy)
        #expect(manager.playedEffects == [.meow])
        manager.isMuted = false

        // Quiet hours block sound
        manager.quietHoursProvider = { QuietHoursConfig(enabled: true, startHour: 22, endHour: 7) }
        clock.now = nightDate
        manager.play(.purr)
        #expect(manager.playedEffects == [.meow])

        // Focus mode suppresses playful sounds, allows focusBreak & alert
        clock.now = dayDate
        manager.isFocusSuppressionActive = true
        manager.play(.happy)
        #expect(manager.playedEffects == [.meow])
        manager.play(.focusBreak)
        #expect(manager.playedEffects == [.meow, .focusBreak])
        manager.stopAll()
        #expect(!manager.isPlayingAudio)
    }

    @Test("MusicActivityMonitor toggles dance state and disables only itself on Automation denial")
    @MainActor
    func musicMonitorAndPermissionDenial() {
        let permissions = PermissionCoordinator()
        let querier = MockMusicQuerier()
        let monitor = MusicActivityMonitor(permissionCoordinator: permissions, querier: querier)
        let engine = MoodDecisionEngine()
        monitor.onPlaybackChanged = { playing in
            engine.setMusicPlaying(playing)
        }

        querier.nextResult = .playing
        monitor.start()
        #expect(monitor.isRunning)
        #expect(monitor.isMusicPlaying)
        #expect(engine.currentState == .dance)
        #expect(engine.currentSnapshot.effects.contains(.headphones))

        querier.nextResult = .pausedOrStopped
        monitor.pollNow()
        #expect(!monitor.isMusicPlaying)
        #expect(engine.currentState == .idle)

        // Automation denied disables Music reactions only without throwing or breaking Kitty
        querier.nextResult = .permissionDenied("Not authorized (-1743)")
        monitor.pollNow()
        #expect(!monitor.isRunning)
        #expect(!monitor.hasActivePollTimer)
        #expect(permissions.musicAutomationStatus == .denied)
    }

    @Test("LaunchAtLoginService defaults off, handles repair/failure diagnostics, and disables cleanly")
    @MainActor
    func launchAtLoginBehavior() {
        let controller = MockLoginController()
        let service = LaunchAtLoginService(desiredEnabled: false, controller: controller)
        #expect(!service.isDesiredEnabled)
        #expect(service.systemStatus == .notRegistered)

        // Enable succeeds
        #expect(service.setEnabled(true))
        #expect(service.isDesiredEnabled)
        #expect(service.systemStatus == .enabled)
        #expect(controller.registerCalls == 1)

        // Failure surfaces local explanation
        controller.shouldThrowOnRegister = true
        #expect(!service.setEnabled(true))
        #expect(service.lastDiagnosticMessage?.contains("Login Items") == true)

        // Shutdown disables cleanly
        service.disableForExamShutdown()
        #expect(!service.isDesiredEnabled)
        #expect(controller.unregisterCalls >= 1)
    }

    @Test("SafeStartController detects incomplete shutdown and clears Exam Shutdown flag on manual launch")
    @MainActor
    func safeStartAndShutdownFlagLifecycle() {
        let suiteName = "dev.kitty.safeStartTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let s1 = SafeStartController(userDefaults: defaults)
        s1.beginSession()
        #expect(!s1.isSafeStartActive)

        // Simulate crash (beginSession called again without markCleanTermination)
        let s2 = SafeStartController(userDefaults: defaults)
        s2.beginSession()
        #expect(s2.isSafeStartActive)
        s2.exitSafeStartMode()
        #expect(!s2.isSafeStartActive)

        // Exam shutdown sets flag; manual reopen clears it cleanly without entering crash Safe-Start
        s2.markExamShutdownTermination()
        #expect(s2.isExamShutdownFlagSet)
        let s3 = SafeStartController(userDefaults: defaults)
        s3.beginSession()
        #expect(!s3.isExamShutdownFlagSet)
        #expect(s3.didRecoverFromExamShutdown)
        #expect(!s3.isSafeStartActive)
    }

    @Test("Exam/Interview Shutdown disables Launch at Login, cancels notifications, stops timers/monitors/audio, closes windows, sets flag, and terminates")
    @MainActor
    func examShutdownCompleteCleanup() throws {
        let suiteName = "dev.kitty.examTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyExamTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let permissions = PermissionCoordinator()
        let loginCtrl = MockLoginController()
        let launchAtLogin = LaunchAtLoginService(desiredEnabled: true, controller: loginCtrl)
        _ = launchAtLogin.setEnabled(true)

        let notifCenter = MockNotificationCleanupCenter()
        let reminders = ReminderService(
            storageURL: tempDir.appendingPathComponent("reminders.json"),
            permissionCoordinator: permissions,
            notificationCenter: notifCenter
        )
        reminders.startForegroundMonitoring()

        let focusTimer = FocusTimerService()
        focusTimer.startFocus()

        let clipboard = ClipboardHistoryService(persistenceEnabled: false)
        clipboard.startMonitoring()
        _ = clipboard.processSnapshot(PasteboardSnapshot(
            changeCount: 999,
            typeIdentifiers: ["public.utf8-plain-text"],
            text: "temporary secret"
        ))
        #expect(clipboard.items.count == 1)

        let mouseMonitor = MouseActivityMonitor()
        mouseMonitor.start()

        let typingMonitor = TypingActivityMonitor(permissionCoordinator: permissions)
        let musicQuerier = MockMusicQuerier()
        musicQuerier.nextResult = .playing
        let musicMonitor = MusicActivityMonitor(permissionCoordinator: permissions, querier: musicQuerier)
        musicMonitor.start()

        let soundManager = SoundManager()
        soundManager.play(.meow)

        let skin = try SkinLoader().loadBuiltInPlaceholderSkin()
        let animator = AnimationController(skin: skin)
        let moodEngine = MoodDecisionEngine()
        let panelCtrl = PetPanelController(
            animationController: animator,
            moodEngine: moodEngine,
            movementController: MovementController(),
            soundController: soundManager,
            placementStore: WindowPlacementStore(userDefaults: defaults),
            menuProvider: { .init() }
        )
        panelCtrl.present(hidden: false)
        #expect(animator.isRunning)

        let screenshots = ScreenshotService(permissionCoordinator: permissions)
        let safeStart = SafeStartController(userDefaults: defaults)
        safeStart.beginSession()
        let terminator = MockTerminator()

        let shutdown = ExamShutdownController(
            launchAtLogin: launchAtLogin,
            reminderService: reminders,
            focusTimerService: focusTimer,
            clipboardService: clipboard,
            mouseMonitor: mouseMonitor,
            typingMonitor: typingMonitor,
            musicMonitor: musicMonitor,
            soundManager: soundManager,
            moodEngine: moodEngine,
            panelController: panelCtrl,
            statusItemController: nil,
            toolsWindowController: ToolsWindowController(),
            screenshotService: screenshots,
            safeStartController: safeStart,
            terminator: terminator
        )

        let report = shutdown.executeShutdown()

        #expect(report.disabledLaunchAtLogin)
        #expect(loginCtrl.unregisterCalls >= 1)
        #expect(report.cancelledNotifications)
        #expect(notifCenter.cancelledAllCount >= 1)
        #expect(report.stoppedFocusTimer)
        #expect(focusTimer.runState == .stopped)
        #expect(report.stoppedClipboardMonitor)
        #expect(report.clearedMemoryClipboard)
        #expect(clipboard.items.isEmpty)
        #expect(report.stoppedMouseMonitor)
        #expect(!mouseMonitor.hasActiveMonitor)
        #expect(report.stoppedTypingMonitor)
        #expect(!typingMonitor.hasActiveEventTap)
        #expect(report.stoppedMusicMonitor)
        #expect(!musicMonitor.hasActivePollTimer)
        #expect(report.stoppedSoundPlayback)
        #expect(!soundManager.isPlayingAudio)
        #expect(report.stoppedAnimationsAndEffects)
        #expect(!animator.isRunning)
        #expect(moodEngine.currentSnapshot.isSafetyShutdownActive)
        #expect(!panelCtrl.panel.isVisible)
        #expect(report.setShutdownFlag)
        #expect(safeStart.isExamShutdownFlagSet)
        #expect(report.requestedTermination)
        #expect(terminator.terminateCalledCount == 1)
    }
}
