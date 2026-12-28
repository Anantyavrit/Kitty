import AppKit
import Foundation

@MainActor
public final class PetPanelController {
    public let panel: PetPanel
    public let containerView: PetContainerView
    public let animationController: AnimationController
    public let moodEngine: MoodDecisionEngine
    public let movementController: MovementController
    public let soundController: SoundControlling
    private let placementStore: WindowPlacementStore

    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var behaviorTimer: Timer?
    private var lastTickDate: Date?
    private var lastPlacementSaveDate: Date = .distantPast
    private var wasMovingLastTick = false

    public var onVisibilityChanged: ((Bool) -> Void)?
    public var onStateChanged: ((MoodDecisionSnapshot) -> Void)?
    public var onFilesDropped: (([URL]) -> Void)?

    public private(set) var isHidden: Bool = false
    public private(set) var lastReactionEvent: PetReactionEvent?

    public init(
        animationController: AnimationController,
        moodEngine: MoodDecisionEngine,
        movementController: MovementController,
        soundController: SoundControlling,
        placementStore: WindowPlacementStore,
        menuProvider: @escaping () -> NSMenu
    ) {
        self.animationController = animationController
        self.moodEngine = moodEngine
        self.movementController = movementController
        self.soundController = soundController
        self.placementStore = placementStore

        let initialSize = animationController.displaySize
        let screens = WindowPlacementStore.currentScreens()
        let savedPlacement = placementStore.load()
        let resolved = WindowPlacementCalculator.resolveOrigin(
            for: savedPlacement,
            petSize: initialSize,
            screens: screens
        )

        let initialRect = NSRect(origin: resolved.origin, size: initialSize)
        self.panel = PetPanel(contentRect: initialRect)
        self.containerView = PetContainerView(animator: animationController)
        self.panel.contentView = containerView

        containerView.contextMenuProvider = menuProvider
        containerView.onLeftClick = { [weak self] in
            self?.handleLeftClick()
        }
        containerView.onDragMoved = { [weak self] proposedOrigin in
            self?.handleDragMoved(to: proposedOrigin)
        }
        containerView.onDragEnded = { [weak self] startOrigin, finalOrigin in
            self?.handleDragEnded(from: startOrigin, to: finalOrigin)
        }
        containerView.onFilesDropped = { [weak self] urls in
            self?.onFilesDropped?(urls)
        }

        moodEngine.onReactionEvent = { [weak self] event in
            self?.lastReactionEvent = event
        }
        moodEngine.onSoundRequested = { [weak self] sound in
            self?.soundController.play(sound)
        }

        registerObservers()
    }

    public func present(hidden: Bool) {
        isHidden = hidden
        if hidden {
            stopBehaviorLoop()
            panel.orderOut(nil)
            animationController.stop()
            soundController.stopAll()
        } else {
            repositionFromSavedPlacement()
            panel.orderFrontRegardless()
            animationController.start()
            startBehaviorLoop()
        }
        onVisibilityChanged?(hidden)
    }

    public func setHidden(_ hidden: Bool) {
        present(hidden: hidden)
    }

    public func setAutonomousEnabled(_ enabled: Bool) {
        moodEngine.isAutonomousEnabled = enabled
        tickBehavior(deltaTime: 0.016)
    }

    public func setBehaviorPaused(_ paused: Bool) {
        moodEngine.isBehaviorPaused = paused
        if paused {
            animationController.stop()
        } else if !isHidden {
            animationController.start()
        }
        tickBehavior(deltaTime: 0.016)
    }

    public func setFollowModeEnabled(_ enabled: Bool) {
        moodEngine.isFollowModeEnabled = enabled
        tickBehavior(deltaTime: 0.016)
    }

    public func setSleepQuietly(_ enabled: Bool) {
        moodEngine.isSleepQuietlyEnabled = enabled
        tickBehavior(deltaTime: 0.016)
    }

    #if DEBUG
    public func setDebugTestAnimation(_ state: PetState?) {
        moodEngine.setDebugAnimationOverride(state)
        tickBehavior(deltaTime: 0.016)
    }
    #endif

    public var currentDecisionSnapshot: MoodDecisionSnapshot {
        moodEngine.currentSnapshot
    }

    public func resetPosition() {
        placementStore.clear()
        movementController.resetWanderTarget()
        let screens = WindowPlacementStore.currentScreens()
        let resolved = WindowPlacementCalculator.resolveOrigin(
            for: nil,
            petSize: animationController.displaySize,
            screens: screens
        )
        panel.setFrame(NSRect(origin: resolved.origin, size: animationController.displaySize), display: true)
        saveCurrentFramePlacement()
    }

    public func applyDisplaySize(_ size: Double) {
        animationController.targetDisplaySize = size
        let newSize = animationController.displaySize
        let currentOrigin = panel.frame.origin
        let screens = WindowPlacementStore.currentScreens()
        let clamped = WindowPlacementCalculator.clampOrigin(currentOrigin, petSize: newSize, screens: screens)
        panel.setFrame(NSRect(origin: clamped.origin, size: newSize), display: true)
        containerView.frame = NSRect(origin: .zero, size: newSize)
        saveCurrentFramePlacement()
    }

    public func applySkin(_ skin: LoadedSkin) {
        animationController.setSkin(skin)
        let newSize = animationController.displaySize
        let screens = WindowPlacementStore.currentScreens()
        let clamped = WindowPlacementCalculator.clampOrigin(panel.frame.origin, petSize: newSize, screens: screens)
        panel.setFrame(NSRect(origin: clamped.origin, size: newSize), display: true)
        containerView.frame = NSRect(origin: .zero, size: newSize)
    }

    public func currentScreenName() -> String {
        let screens = WindowPlacementStore.currentScreens()
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        if let screen = screens.first(where: { $0.visibleFrame.contains(center) }) {
            return screen.localizedName
        }
        return screens.first(where: \.isMain)?.localizedName ?? "Default Display"
    }

    public func teardown() {
        stopBehaviorLoop()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
        animationController.stop()
        soundController.stopAll()
        panel.orderOut(nil)
        panel.close()
    }

    // MARK: - Behavior Loop

    private func startBehaviorLoop() {
        stopBehaviorLoop()
        lastTickDate = Date()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleBehaviorTimerTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        behaviorTimer = timer
    }

    private func stopBehaviorLoop() {
        behaviorTimer?.invalidate()
        behaviorTimer = nil
        lastTickDate = nil
    }

    private func handleBehaviorTimerTick() {
        let now = Date()
        let dt = lastTickDate.map { now.timeIntervalSince($0) } ?? (1.0 / 30.0)
        lastTickDate = now
        tickBehavior(deltaTime: dt)
    }

    private func tickBehavior(deltaTime: TimeInterval) {
        guard !isHidden else { return }

        let cursorLocation = NSEvent.mouseLocation
        let petFrame = panel.frame
        let petCenter = CGPoint(x: petFrame.midX, y: petFrame.midY)

        if !containerView.isCurrentlyDragging && !moodEngine.isBehaviorPaused {
            moodEngine.updateCursorOverPet(isCursorOverVisiblePet(cursorLocation, panelFrame: petFrame))
        }

        let previousState = animationController.state
        let snapshot = moodEngine.tick(petCenter: petCenter, cursorLocation: cursorLocation)

        if snapshot.isSafetyShutdownActive {
            animationController.stop()
            soundController.stopAll()
            return
        }

        animationController.applyDecision(
            state: snapshot.state,
            effects: snapshot.effects,
            sleepPhase: snapshot.sleepPhase,
            ambientKind: snapshot.currentAmbientKind,
            isSulking: snapshot.isSulking
        )
        if !moodEngine.isBehaviorPaused {
            animationController.stepEffects(deltaTime: deltaTime)
        }

        if snapshot.state != previousState {
            onStateChanged?(snapshot)
        }

        if !containerView.isCurrentlyDragging {
            let screens = WindowPlacementStore.currentScreens()
            let step = movementController.step(
                currentOrigin: petFrame.origin,
                petSize: animationController.displaySize,
                snapshot: snapshot,
                cursorLocation: cursorLocation,
                screens: screens,
                deltaTime: deltaTime
            )
            animationController.facingRight = step.facingRight

            if step.didMove {
                panel.setFrameOrigin(step.origin)
                wasMovingLastTick = true
                if Date().timeIntervalSince(lastPlacementSaveDate) >= 1.5 {
                    saveCurrentFramePlacement()
                    lastPlacementSaveDate = Date()
                }
            } else if wasMovingLastTick {
                wasMovingLastTick = false
                saveCurrentFramePlacement()
                lastPlacementSaveDate = Date()
            }
        }
    }

    private func isCursorOverVisiblePet(_ cursorScreenPoint: CGPoint, panelFrame: CGRect) -> Bool {
        guard panelFrame.contains(cursorScreenPoint) else { return false }
        let localPoint = CGPoint(
            x: cursorScreenPoint.x - panelFrame.minX,
            y: cursorScreenPoint.y - panelFrame.minY
        )
        guard let mask = animationController.currentHitMask else { return true }
        let adjustedX = animationController.facingRight ? localPoint.x : (panelFrame.width - localPoint.x)
        return mask.hitTest(
            pointInView: CGPoint(x: adjustedX, y: localPoint.y),
            viewSize: panelFrame.size,
            tolerancePixels: 2
        )
    }

    // MARK: - Pointer Interactions

    private func handleLeftClick() {
        moodEngine.triggerUserClickReaction()
        tickBehavior(deltaTime: 0.016)
    }

    private func handleDragMoved(to proposedOrigin: CGPoint) {
        let size = animationController.displaySize
        let screens = WindowPlacementStore.currentScreens()
        let clamped = WindowPlacementCalculator.clampOrigin(proposedOrigin, petSize: size, screens: screens)
        panel.setFrameOrigin(clamped.origin)
    }

    private func handleDragEnded(from startOrigin: CGPoint, to finalOrigin: CGPoint) {
        let size = animationController.displaySize
        let screens = WindowPlacementStore.currentScreens()
        let clamped = WindowPlacementCalculator.clampOrigin(finalOrigin, petSize: size, screens: screens)
        panel.setFrameOrigin(clamped.origin)
        saveCurrentFramePlacement()

        let startCenter = CGPoint(x: startOrigin.x + size.width * 0.5, y: startOrigin.y + size.height * 0.5)
        let endCenter = CGPoint(x: clamped.origin.x + size.width * 0.5, y: clamped.origin.y + size.height * 0.5)
        moodEngine.recordDrag(from: startCenter, to: endCenter)
        tickBehavior(deltaTime: 0.016)
    }

    private func repositionFromSavedPlacement() {
        let screens = WindowPlacementStore.currentScreens()
        let saved = placementStore.load()
        let resolved = WindowPlacementCalculator.resolveOrigin(
            for: saved,
            petSize: animationController.displaySize,
            screens: screens
        )
        panel.setFrame(NSRect(origin: resolved.origin, size: animationController.displaySize), display: true)
        containerView.frame = NSRect(origin: .zero, size: animationController.displaySize)
    }

    private func saveCurrentFramePlacement() {
        let screens = WindowPlacementStore.currentScreens()
        if let placement = WindowPlacementCalculator.placement(fromFrame: panel.frame, screens: screens) {
            placementStore.save(placement)
        }
    }

    private func registerObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.repositionFromSavedPlacement()
            }
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isHidden else { return }
                self.repositionFromSavedPlacement()
                self.panel.orderFrontRegardless()
            }
        }
    }
}
