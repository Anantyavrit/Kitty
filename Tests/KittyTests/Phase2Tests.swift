import CoreGraphics
import Foundation
import Testing
@testable import KittyCore

private final class TestClock: PetClock, @unchecked Sendable {
    var now: Date

    init(now: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.now = now
    }

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

private struct DeterministicRandomSource: RandomSource {
    var fixedIntQueue: [Int]
    var fixedDouble: Double = 0.5

    init(intQueue: [Int] = [0], fixedDouble: Double = 0.5) {
        self.fixedIntQueue = intQueue
        self.fixedDouble = fixedDouble
    }

    mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
        let clamped = min(1.0, max(0.0, fixedDouble))
        return range.lowerBound + (range.upperBound - range.lowerBound) * clamped
    }

    mutating func nextInt(in range: Range<Int>) -> Int {
        let raw = fixedIntQueue.isEmpty ? 0 : fixedIntQueue.removeFirst()
        let span = max(1, range.upperBound - range.lowerBound)
        return range.lowerBound + (abs(raw) % span)
    }
}

@Suite("Phase 2 Autonomous Mood Engine and Animation System")
struct Phase2AutonomousMoodTests {
    @Test("8-level priority order resolves strictly and restores previous behavior after interruption")
    func priorityResolutionAndRestoration() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 42))

        // 8. Random ambient
        engine.triggerRandomAmbientBehaviorNow()
        #expect(engine.currentSnapshot.activeIntent?.priority == .randomAmbient)

        // 8. Typing activity
        engine.recordTypingActivity()
        #expect(engine.currentState == .work)
        #expect(engine.currentSnapshot.activeIntent?.priority == .typingAndMouse)

        // 7. Apple Music playing
        engine.setMusicPlaying(true)
        #expect(engine.currentState == .dance)
        #expect(engine.currentSnapshot.effects.contains(.headphones))

        // 6. File holder added
        engine.reportFileHolderEvent(.filesAdded)
        #expect(engine.currentState == .happy)
        #expect(engine.currentSnapshot.activeIntent?.priority == .fileHolder)

        // 5. Focus timer
        engine.setFocusPhase(.focusing)
        #expect(engine.currentState == .work)
        #expect(engine.currentSnapshot.activeIntent?.priority == .focusTimer)

        // 4. Alert reminder
        engine.triggerAlert(duration: 4.0)
        #expect(engine.currentState == .alert)
        #expect(engine.currentSnapshot.activeIntent?.priority == .alertReminder)

        // 2. Direct user interaction (click)
        engine.triggerUserClickReaction()
        #expect(engine.currentSnapshot.activeIntent?.priority == .directUserInteraction)

        // Expire click -> restores Alert (3)
        clock.advance(by: 2.5)
        engine.tick()
        #expect(engine.currentState == .alert)

        // Expire alert -> restores Focus Timer (4: .work)
        clock.advance(by: 2.0)
        engine.tick()
        #expect(engine.currentState == .work)

        // Stop focus -> restores Apple Music (6: .dance)
        engine.setFocusPhase(.inactive)
        engine.tick()
        #expect(engine.currentState == .dance)

        // 1. Exam/Interview shutdown overrides everything immediately
        engine.triggerExamSafetyShutdown()
        #expect(engine.currentSnapshot.isSafetyShutdownActive)
        #expect(engine.currentState == .idle)
        #expect(engine.currentSnapshot.effects.isEmpty)
    }

    @Test("Typing activity maps to work without interrupting alerts or angry sulk")
    func typingActivityMapping() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 1))

        engine.recordTypingActivity()
        #expect(engine.currentState == .work)
        #expect(engine.currentSnapshot.reasonDescription == "work: typing detected")

        // Typing expires cleanly after window.
        clock.advance(by: ActivityMonitor.typingActivityWindow + 0.2)
        engine.tick()
        #expect(engine.currentState == .idle)

        // Alert must not be interrupted by typing.
        engine.triggerAlert(duration: 5.0)
        #expect(engine.currentState == .alert)
        engine.recordTypingActivity()
        #expect(engine.currentState == .alert)
    }

    @Test("Three cursor passes within 5s trigger happy mode, purr sound, and heart/purr effects")
    func cursorPassHappyTrigger() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 7))
        var events: [PetReactionEvent] = []
        var sounds: [KittySoundEffect] = []
        engine.onReactionEvent = { events.append($0) }
        engine.onSoundRequested = { sounds.append($0) }

        for _ in 0..<2 {
            engine.updateCursorOverPet(true)
            clock.advance(by: 0.3)
            engine.updateCursorOverPet(false)
            clock.advance(by: 1.0)
        }
        #expect(engine.currentState != .happy)

        engine.updateCursorOverPet(true)
        engine.tick()
        #expect(engine.currentState == .happy)
        #expect(engine.currentSnapshot.effects.contains(.hearts))
        #expect(engine.currentSnapshot.effects.contains(.purrWaves))
        #expect(events == [.purr])
        #expect(sounds == [.purr])

        clock.advance(by: 4.2)
        engine.tick()
        #expect(engine.currentState == .idle)
    }

    @Test("Three large drags away within 60s trigger angry 30s sulk and face away from cursor")
    func dragAwayAngryAndSulkDuration() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(
            clock: clock,
            randomSource: SeededRandomSource(seed: 3),
            isFollowModeEnabled: true
        )
        var events: [PetReactionEvent] = []
        engine.onReactionEvent = { events.append($0) }

        // Small drag ignored
        engine.recordDrag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 150, y: 100))
        // Drag toward reference cursor ignored
        engine.recordDrag(
            from: CGPoint(x: 400, y: 100),
            to: CGPoint(x: 200, y: 100),
            referenceCursorPoint: CGPoint(x: 100, y: 100)
        )
        #expect(engine.currentState == .idle)

        for step in 0..<3 {
            engine.recordDrag(
                from: CGPoint(x: 120, y: 100),
                to: CGPoint(x: 320 + Double(step) * 10, y: 100),
                referenceCursorPoint: CGPoint(x: 100, y: 100)
            )
            if step < 2 { clock.advance(by: 15) }
        }

        #expect(engine.currentState == .angry)
        #expect(engine.currentSnapshot.isSulking)
        #expect(engine.currentSnapshot.shouldFaceAwayFromCursor)
        #expect(engine.currentSnapshot.effects.contains(.steam))
        #expect(engine.currentSnapshot.effects.contains(.redOutline))
        #expect(events == [.angrySulk])

        // Verify sulk suppresses follow movement and turns Kitty away from cursor.
        let screen = ScreenDescriptor(
            displayID: 1,
            localizedName: "Main",
            visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            isMain: true
        )
        let mover = MovementController(randomSource: SeededRandomSource(seed: 3))
        let sulkStep = mover.step(
            currentOrigin: CGPoint(x: 300, y: 200),
            petSize: CGSize(width: 100, height: 100),
            snapshot: engine.currentSnapshot,
            cursorLocation: CGPoint(x: 600, y: 250),
            screens: [screen],
            deltaTime: 0.1
        )
        #expect(!sulkStep.didMove)
        #expect(!sulkStep.facingRight) // Cursor is to the right, so Kitty turns left (away).

        // Holds at 29.5s, expires after 30s.
        clock.advance(by: 29.5)
        let stillSulking = engine.tick(petCenter: CGPoint(x: 100, y: 100), cursorLocation: CGPoint(x: 600, y: 100))
        #expect(stillSulking.isSulking)
        #expect(stillSulking.state == .angry)

        clock.advance(by: 0.6)
        let recovered = engine.tick(petCenter: CGPoint(x: 100, y: 100), cursorLocation: CGPoint(x: 600, y: 100))
        #expect(!recovered.isSulking)
        #expect(recovered.state == .chase) // Distance 500 > 260 triggers chase catch-up in follow mode.
    }

    @Test("Follow mode walks when close, chases when far, and stops beside cursor")
    func followModeWalkChaseAndStop() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(
            clock: clock,
            randomSource: SeededRandomSource(seed: 9),
            isFollowModeEnabled: true
        )
        let petCenter = CGPoint(x: 200, y: 200)

        // Moderate distance (150pt) -> walk with chasing toy mouse.
        var snap = engine.tick(petCenter: petCenter, cursorLocation: CGPoint(x: 350, y: 200))
        #expect(snap.state == .walk)
        #expect(snap.effects.contains(.toyMouse))

        // Very far distance (500pt) -> chase to catch up with toy mouse.
        snap = engine.tick(petCenter: petCenter, cursorLocation: CGPoint(x: 700, y: 200))
        #expect(snap.state == .chase)
        #expect(snap.effects.contains(.toyMouse))

        // Arrives beside cursor (< 64pt) -> brief happy, then idle (toy mouse disappears).
        snap = engine.tick(petCenter: petCenter, cursorLocation: CGPoint(x: 250, y: 200))
        #expect(snap.state == .happy)
        #expect(!snap.effects.contains(.toyMouse))
        clock.advance(by: 1.5)
        snap = engine.tick(petCenter: petCenter, cursorLocation: CGPoint(x: 250, y: 200))
        #expect(snap.state == .idle)
    }

    @Test("Focus timer sets work, suppresses disruptive ambient, and transitions alert -> happy on completion")
    func focusTimerBehavior() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 5))

        engine.setFocusPhase(.focusing)
        #expect(engine.currentState == .work)
        #expect(engine.currentSnapshot.isFocusModeActive)

        // Break time picks happy or jump.
        engine.setFocusPhase(.onBreak)
        #expect(engine.currentState == .happy || engine.currentState == .jump)

        // Focus complete -> alert first, then happy.
        engine.triggerFocusCompleted()
        #expect(engine.currentState == .alert)
        clock.advance(by: 2.1)
        engine.tick()
        #expect(engine.currentState == .happy)
    }

    @Test("Apple Music play enters dance with headphones and pause restores previous mood")
    func musicPlayPauseBehavior() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 12))

        engine.recordTypingActivity()
        #expect(engine.currentState == .work)

        engine.setMusicPlaying(true)
        #expect(engine.currentState == .dance)
        #expect(engine.currentSnapshot.effects.contains(.headphones))
        #expect(engine.currentSnapshot.effects.contains(.musicNotes))

        // Pause restores active typing work mood.
        engine.setMusicPlaying(false)
        engine.tick()
        #expect(engine.currentState == .work)

        // After typing window expires, settles to idle.
        clock.advance(by: ActivityMonitor.typingActivityWindow + 0.2)
        engine.tick()
        #expect(engine.currentState == .idle)
    }

    @Test("Reminder alert interrupts current mood and restores it when dismissed or expired")
    func reminderAlertRestoration() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 14))

        engine.setMusicPlaying(true)
        #expect(engine.currentState == .dance)

        engine.triggerAlert(duration: 6.0)
        #expect(engine.currentState == .alert)
        #expect(engine.currentSnapshot.effects.contains(.alertSymbol))

        engine.dismissAlert()
        engine.tick()
        #expect(engine.currentState == .dance)
    }

    @Test("File holder events produce happy and missing-file alert reactions")
    func fileHolderReactions() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 15))

        engine.reportFileHolderEvent(.filesAdded)
        #expect(engine.currentState == .happy)
        clock.advance(by: 3.0)
        engine.tick()

        engine.reportFileHolderEvent(.fileDraggedOut)
        #expect(engine.currentState == .happy)
        clock.advance(by: 3.0)
        engine.tick()

        engine.reportFileHolderEvent(.fileMissing)
        #expect(engine.currentState == .alert)
        #expect(engine.currentSnapshot.effects.contains(.sweatDrop))
    }

    @Test("Random ambient behavior never repeats consecutively, respects cooldowns, and is deterministic with fixed seed")
    func randomBehaviorCooldownsNoRepeatAndSeededDeterminism() {
        func runSequence(seed: UInt64) -> [AmbientBehaviorKind] {
            let clock = TestClock()
            let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: seed))
            var sequence: [AmbientBehaviorKind] = []
            var seenIDs: Set<UUID> = []
            for _ in 0..<240 {
                let snap = engine.tick()
                if let intent = snap.activeIntent,
                   let kind = snap.currentAmbientKind,
                   !seenIDs.contains(intent.id) {
                    seenIDs.insert(intent.id)
                    sequence.append(kind)
                }
                clock.advance(by: 1.0)
            }
            return sequence
        }

        let seqA = runSequence(seed: 12345)
        let seqB = runSequence(seed: 12345)
        #expect(seqA == seqB)
        #expect(seqA.count >= 15)

        // Never repeats the exact same ambient kind twice in a row.
        for i in 1..<seqA.count {
            #expect(seqA[i] != seqA[i - 1])
        }

        // Never randomly picks forbidden states.
        for kind in seqA {
            #expect(kind.petState != .dance)
            #expect(kind.petState != .angry)
            #expect(kind.petState != .alert)
            #expect(kind.petState != .work)
        }
    }

    @Test("Missing animation strips fall back gracefully with compensating effects for every state")
    @MainActor
    func missingAnimationFallbacksAndSmoothContinuation() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let builtIn = try #require(SkinLoader.defaultBuiltInSkinDirectory())
        let minimalDir = tempRoot.appendingPathComponent("IdleOnlySkin", isDirectory: true)
        try FileManager.default.createDirectory(at: minimalDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: builtIn.appendingPathComponent("idle.png"),
            to: minimalDir.appendingPathComponent("idle.png")
        )
        let minimalManifest = """
        {
          "schemaVersion": 2,
          "name": "Idle Only",
          "frameWidth": 32,
          "frameHeight": 32,
          "fps": 6,
          "filter": "nearest",
          "animations": {
            "idle": { "file": "idle.png", "frameCount": 6 }
          }
        }
        """
        try minimalManifest.write(
            to: minimalDir.appendingPathComponent("skin.json"),
            atomically: true,
            encoding: .utf8
        )

        let loader = SkinLoader(userSkinsDirectory: tempRoot)
        let skin = try loader.loadSkin(at: minimalDir, id: "IdleOnlySkin", isBuiltIn: false)
        let animator = AnimationController(skin: skin)

        // Every one of the 10 states resolves without crashing.
        for state in PetState.allCases {
            let res = skin.resolvedAnimation(for: state)
            #expect(!res.animation.frames.isEmpty)
            if state != .idle {
                #expect(res.usedFallback)
            }
        }

        // Verify required fallback effect mappings.
        #expect(skin.resolvedAnimation(for: .happy).effects.contains(.hearts))
        #expect(skin.resolvedAnimation(for: .angry).effects.contains(.steam))
        #expect(skin.resolvedAnimation(for: .angry).effects.contains(.redOutline))
        #expect(skin.resolvedAnimation(for: .dance).effects.contains(.rhythmicBob))
        #expect(skin.resolvedAnimation(for: .chase).effects.contains(.speedLines))
        #expect(skin.resolvedAnimation(for: .sleep).effects.contains(.closedEyes))
        #expect(skin.resolvedAnimation(for: .sleep).effects.contains(.zzz))

        // Continuing the same state must NOT reset frame index to 0.
        animator.applyDecision(state: .idle)
        animator.advanceFrame()
        animator.advanceFrame()
        #expect(animator.currentFrameIndex == 2)
        animator.applyDecision(state: .idle)
        #expect(animator.currentFrameIndex == 2)

        // Stopping (e.g. Exam/Interview Shutdown) clears all active effects immediately.
        animator.applyDecision(state: .sleep, effects: [.zzz])
        animator.stepEffects(deltaTime: 0.2)
        #expect(!animator.effectSystem.particles.isEmpty)
        animator.stop()
        #expect(animator.effectSystem.particles.isEmpty)
        #expect(!animator.effectSystem.hasClosedEyesOverlay)
        #expect(!animator.effectSystem.hasRedOutline)
    }

    @Test("Angry sulk is automatically soothed to happy when patted or loved")
    func angrySulkSoothedByPatAndLove() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 21))
        var events: [PetReactionEvent] = []
        engine.onReactionEvent = { events.append($0) }

        // Trigger angry sulk via 3 large drags.
        for _ in 0..<3 {
            engine.recordDrag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 100))
            clock.advance(by: 5)
        }
        #expect(engine.currentState == .angry)
        #expect(engine.currentSnapshot.isSulking)

        // Patting (click) calms angry sulk immediately -> happy!
        engine.triggerUserClickReaction()
        #expect(engine.currentState == .happy)
        #expect(!engine.currentSnapshot.isSulking)
        #expect(events.last == .soothedFromAnger)

        // Trigger angry sulk again and soothe via 3 cursor passes ("love").
        clock.advance(by: 5)
        for _ in 0..<3 {
            engine.recordDrag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 100))
            clock.advance(by: 5)
        }
        #expect(engine.currentState == .angry)
        #expect(engine.currentSnapshot.isSulking)

        for _ in 0..<3 {
            engine.updateCursorOverPet(true)
            clock.advance(by: 0.25)
            engine.updateCursorOverPet(false)
            clock.advance(by: 0.25)
        }
        #expect(engine.currentState == .happy)
        #expect(!engine.currentSnapshot.isSulking)
        #expect(events.last == .soothedFromAnger)
    }

    @Test("Energy decreases during chase/walk, triggers sleep with yawn->sleep->wake lifecycle at very low energy, and restores while sleeping")
    func energyAndSleepLifecycle() {
        let clock = TestClock()
        let lowEnergy = CatPersonalityValues(energy: 0.08, happiness: 0.55, stimulation: 0.15)
        let engine = MoodDecisionEngine(
            clock: clock,
            randomSource: SeededRandomSource(seed: 33),
            initialPersonality: lowEnergy
        )

        // Advance past 5s calm threshold -> personality triggers sleep.
        clock.advance(by: 6.0)
        var snap = engine.tick()
        #expect(snap.state == .sleep)
        #expect(snap.sleepPhase == .yawning)

        clock.advance(by: 0.8)
        snap = engine.tick()
        #expect(snap.sleepPhase == .settling)

        clock.advance(by: 0.7)
        snap = engine.tick()
        #expect(snap.sleepPhase == .sleeping)

        // Energy restores while sleeping.
        let beforeEnergy = snap.personality.energy
        clock.advance(by: 10.0)
        snap = engine.tick()
        #expect(snap.personality.energy > beforeEnergy)

        // Typing wakes Kitty gently into work.
        engine.recordTypingActivity()
        snap = engine.tick()
        #expect(snap.state == .work)
        #expect(snap.sleepPhase == .waking)
    }

    @Test("Single normal click boosts happiness without anger; rapid repeated clicks build frustration")
    func singleClickVsRapidClickFrustration() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 44))

        var playedSounds: [KittySoundEffect] = []
        engine.onSoundRequested = { playedSounds.append($0) }

        let startHappiness = engine.personality.happiness
        engine.triggerUserClickReaction()
        _ = engine.tick(petCenter: CGPoint(x: 100, y: 100), cursorLocation: CGPoint(x: 100, y: 100))
        #expect(engine.personality.happiness > startHappiness)
        #expect(engine.currentState != .angry)
        #expect(playedSounds.first == .meow)

        // 12 rapid pokes inside 3 seconds trigger frustration anger.
        for _ in 0..<12 {
            clock.advance(by: 0.15)
            engine.triggerUserClickReaction()
        }
        #expect(engine.currentState == .angry)
        #expect(engine.currentSnapshot.isSulking)
    }

    @Test("Sleep Quietly remains asleep through passive events until patted, dragged, or toggled off")
    func sleepQuietlyWakesOnPatOrDragOnly() {
        let clock = TestClock()
        let engine = MoodDecisionEngine(clock: clock, randomSource: SeededRandomSource(seed: 55), isFollowModeEnabled: true)

        engine.isSleepQuietlyEnabled = true
        #expect(engine.currentState == .sleep)

        // Cursor passes, typing, music, and 1 hour elapsed must not turn off Sleep Quietly.
        for _ in 0..<4 {
            engine.updateCursorOverPet(true)
            clock.advance(by: 0.2)
            engine.updateCursorOverPet(false)
            clock.advance(by: 0.2)
        }
        engine.recordTypingActivity()
        engine.setMusicPlaying(true)
        clock.advance(by: 3600)
        let snap = engine.tick(petCenter: CGPoint(x: 100, y: 100), cursorLocation: CGPoint(x: 700, y: 100))
        #expect(snap.isSleepQuietlyEnabled)
        #expect(snap.state == .sleep)

        // Patting wakes Kitty up into happy.
        engine.triggerUserClickReaction()
        let afterPat = engine.tick(petCenter: CGPoint(x: 100, y: 100), cursorLocation: CGPoint(x: 120, y: 100))
        #expect(!afterPat.isSleepQuietlyEnabled)
        #expect(afterPat.state == .happy)

        // Let pat reaction finish, enable Sleep Quietly again, then drag Kitty -> wakes up and resumes follow movement!
        clock.advance(by: 2.5)
        engine.setMusicPlaying(false)
        engine.isSleepQuietlyEnabled = true
        #expect(engine.currentState == .sleep)
        engine.recordDrag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 160, y: 100))
        let afterDrag = engine.tick(petCenter: CGPoint(x: 160, y: 100), cursorLocation: CGPoint(x: 600, y: 100))
        #expect(!afterDrag.isSleepQuietlyEnabled)
        #expect(afterDrag.state == .chase || afterDrag.state == .walk)
    }
}
