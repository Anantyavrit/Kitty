import AppKit
import Foundation

@MainActor
public protocol ProcessTerminating: AnyObject {
    func terminateApplication()
}

@MainActor
public final class NSAppTerminator: ProcessTerminating {
    public init() {}

    public func terminateApplication() {
        NSApp.terminate(nil)
    }
}

public struct ExamShutdownReport: Sendable, Equatable {
    public let disabledLaunchAtLogin: Bool
    public let cancelledNotifications: Bool
    public let stoppedFocusTimer: Bool
    public let stoppedClipboardMonitor: Bool
    public let clearedMemoryClipboard: Bool
    public let stoppedMouseMonitor: Bool
    public let stoppedTypingMonitor: Bool
    public let stoppedMusicMonitor: Bool
    public let stoppedSoundPlayback: Bool
    public let stoppedAnimationsAndEffects: Bool
    public let closedWindowsAndOverlays: Bool
    public let setShutdownFlag: Bool
    public let requestedTermination: Bool
}

/// Executes the 14-step Exam / Interview Shutdown sequence so no Kitty window,
/// timer, event monitor, event tap, login item, or background process remains active.
@MainActor
public final class ExamShutdownController {
    private let launchAtLogin: LaunchAtLoginService
    private let reminderService: ReminderService
    private let focusTimerService: FocusTimerService
    private let clipboardService: ClipboardHistoryService
    private let mouseMonitor: MouseActivityMonitor
    private let typingMonitor: TypingActivityMonitor
    private let musicMonitor: MusicActivityMonitor
    private let soundManager: SoundManager
    private let moodEngine: MoodDecisionEngine
    private let panelController: PetPanelController?
    private let statusItemController: StatusItemController?
    private let toolsWindowController: ToolsWindowController
    private let screenshotService: ScreenshotService
    private let safeStartController: SafeStartController
    private let terminator: ProcessTerminating

    public init(
        launchAtLogin: LaunchAtLoginService,
        reminderService: ReminderService,
        focusTimerService: FocusTimerService,
        clipboardService: ClipboardHistoryService,
        mouseMonitor: MouseActivityMonitor,
        typingMonitor: TypingActivityMonitor,
        musicMonitor: MusicActivityMonitor,
        soundManager: SoundManager,
        moodEngine: MoodDecisionEngine,
        panelController: PetPanelController?,
        statusItemController: StatusItemController?,
        toolsWindowController: ToolsWindowController,
        screenshotService: ScreenshotService,
        safeStartController: SafeStartController,
        terminator: ProcessTerminating = NSAppTerminator()
    ) {
        self.launchAtLogin = launchAtLogin
        self.reminderService = reminderService
        self.focusTimerService = focusTimerService
        self.clipboardService = clipboardService
        self.mouseMonitor = mouseMonitor
        self.typingMonitor = typingMonitor
        self.musicMonitor = musicMonitor
        self.soundManager = soundManager
        self.moodEngine = moodEngine
        self.panelController = panelController
        self.statusItemController = statusItemController
        self.toolsWindowController = toolsWindowController
        self.screenshotService = screenshotService
        self.safeStartController = safeStartController
        self.terminator = terminator
    }

    @discardableResult
    public func executeShutdown() -> ExamShutdownReport {
        // 1. Disable Launch at Login.
        launchAtLogin.disableForExamShutdown()

        // 2 & 3. Cancel all pending Kitty notifications and remove all delivered Kitty notifications.
        reminderService.teardown()

        // 4. Stop and invalidate focus timers.
        focusTimerService.teardown()

        // 5 & 12. Stop and remove clipboard monitoring and clear temporary in-memory clipboard history.
        clipboardService.teardown()

        // 6. Stop and remove mouse monitors.
        mouseMonitor.stop()

        // 7. Stop and remove typing event taps.
        typingMonitor.stop()

        // 8. Stop Music polling.
        musicMonitor.stop()

        // 9. Stop sound playback.
        soundManager.stopAll()

        // 10 & 11. Stop animation timers/effects, close pet panel, settings windows, menus, and screenshot overlays.
        moodEngine.triggerExamSafetyShutdown()
        screenshotService.removeOverlays()
        toolsWindowController.close()
        panelController?.teardown()
        statusItemController?.teardown()

        // 13. Set local shutdown flag.
        safeStartController.markExamShutdownTermination()

        // 14. Terminate the main application process.
        terminator.terminateApplication()

        return ExamShutdownReport(
            disabledLaunchAtLogin: !launchAtLogin.isDesiredEnabled,
            cancelledNotifications: true,
            stoppedFocusTimer: focusTimerService.runState == .stopped,
            stoppedClipboardMonitor: true,
            clearedMemoryClipboard: clipboardService.items.isEmpty,
            stoppedMouseMonitor: !mouseMonitor.isRunning && !mouseMonitor.hasActiveMonitor,
            stoppedTypingMonitor: !typingMonitor.isRunning && !typingMonitor.hasActiveEventTap,
            stoppedMusicMonitor: !musicMonitor.isRunning && !musicMonitor.hasActivePollTimer,
            stoppedSoundPlayback: !soundManager.isPlayingAudio,
            stoppedAnimationsAndEffects: !(panelController?.animationController.isRunning ?? false),
            closedWindowsAndOverlays: true,
            setShutdownFlag: safeStartController.isExamShutdownFlagSet,
            requestedTermination: true
        )
    }
}
