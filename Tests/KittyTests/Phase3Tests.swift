import CryptoKit
import Foundation
import Testing
@testable import KittyCore

private final class Phase3TestClock: PetClock, @unchecked Sendable {
    var now: Date

    init(now: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.now = now
    }

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

private final class InMemoryEncryptedClipboardStore: ClipboardPersistenceEncrypting, @unchecked Sendable {
    private let key = SymmetricKey(size: .bits256)
    private(set) var sealedData: Data?
    private(set) var deleteCount = 0

    func save(_ entries: [ClipboardEntry]) throws {
        let plaintext = try JSONEncoder().encode(entries)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        sealedData = sealed.combined
    }

    func load() throws -> [ClipboardEntry] {
        guard let sealedData else { return [] }
        let box = try AES.GCM.SealedBox(combined: sealedData)
        let plaintext = try AES.GCM.open(box, using: key)
        return try JSONDecoder().decode([ClipboardEntry].self, from: plaintext)
    }

    func deletePersistedData() throws {
        sealedData = nil
        deleteCount += 1
    }
}

@MainActor
private final class MockNotificationCenter: LocalNotificationCentering {
    struct ScheduledCall: Equatable {
        let id: String
        let title: String
        let body: String
        let repeatIntervalSeconds: TimeInterval?
    }

    var scheduled: [ScheduledCall] = []
    var cancelledIDs: [String] = []
    var cancelledAllCount = 0

    func scheduleNotification(
        id: String,
        title: String,
        body: String,
        triggerDate: Date?,
        repeatIntervalSeconds: TimeInterval?
    ) async {
        scheduled.append(ScheduledCall(
            id: id,
            title: title,
            body: body,
            repeatIntervalSeconds: repeatIntervalSeconds
        ))
    }

    func cancelNotifications(ids: [String]) {
        cancelledIDs.append(contentsOf: ids)
    }

    func cancelAllNotifications() {
        cancelledAllCount += 1
    }
}

@Suite("Phase 3 Tools: Focus Timer, Clipboard, File Holder, Reminders")
struct Phase3ToolsTests {
    @Test("Focus timer defaults to 25/5, supports pause/resume/reset, editable durations, and cycle transitions")
    @MainActor
    func focusTimerTransitions() {
        let clock = Phase3TestClock()
        let service = FocusTimerService(clock: clock)
        var phases: [FocusActivityPhase] = []
        var completedCount = 0
        service.onMoodPhaseChanged = { phases.append($0) }
        service.onFocusSessionCompleted = { completedCount += 1 }

        #expect(service.config.focusMinutes == 25)
        #expect(service.config.breakMinutes == 5)
        #expect(service.formattedRemainingTime == "25:00")

        // Edit durations and enable auto-advance
        service.updateConfig(focusMinutes: 10, breakMinutes: 2, autoAdvancePhases: true)
        #expect(service.formattedRemainingTime == "10:00")

        service.startFocus()
        #expect(service.phase == .focus)
        #expect(service.runState == .running)
        #expect(phases.last == .focusing)

        // Advance 4 minutes, then pause
        clock.advance(by: 240)
        service.advanceClock()
        #expect(service.formattedRemainingTime == "06:00")

        service.pause()
        #expect(service.runState == .paused)
        #expect(phases.last == .inactive)

        // Advancing clock while paused must not reduce remaining time
        clock.advance(by: 120)
        service.advanceClock()
        #expect(service.formattedRemainingTime == "06:00")

        service.resume()
        #expect(service.runState == .running)
        #expect(phases.last == .focusing)

        // Complete focus -> increments cycle and auto-advances to 2-minute break
        clock.advance(by: 361)
        service.advanceClock()
        #expect(completedCount == 1)
        #expect(service.completedCycles == 1)
        #expect(service.phase == .breakTime)
        #expect(service.runState == .running)
        #expect(phases.last == .onBreak)

        // Reset restores configured focus duration
        service.reset()
        #expect(service.phase == .idle)
        #expect(service.runState == .stopped)
        #expect(service.formattedRemainingTime == "10:00")
        #expect(phases.last == .inactive)
    }

    @Test("Clipboard history deduplicates, enforces 30-item cap, supports delete/clear/pause, and encrypts opt-in storage")
    @MainActor
    func clipboardDeduplicationLimitAndEncryption() throws {
        let store = InMemoryEncryptedClipboardStore()
        let service = ClipboardHistoryService(encryptedStore: store, persistenceEnabled: false)

        // Default is memory-only
        #expect(!service.isPersistenceEnabled)

        // Insert 35 distinct items -> capped at 30, newest first
        for i in 1...35 {
            let added = service.processSnapshot(PasteboardSnapshot(
                changeCount: i,
                typeIdentifiers: ["public.utf8-plain-text"],
                text: "item-\(i)"
            ))
            #expect(added)
        }
        #expect(service.items.count == 30)
        #expect(service.items.first?.text == "item-35")
        #expect(service.items.last?.text == "item-6")
        #expect(store.sealedData == nil)

        // Duplicate existing item promotes to top without growing count
        let deduped = service.processSnapshot(PasteboardSnapshot(
            changeCount: 36,
            typeIdentifiers: ["public.utf8-plain-text"],
            text: "item-10"
        ))
        #expect(deduped)
        #expect(service.items.count == 30)
        #expect(service.items.first?.text == "item-10")
        #expect(service.items.filter { $0.text == "item-10" }.count == 1)

        // Pausing ignores new clipboard changes
        service.isPaused = true
        let ignored = service.processSnapshot(PasteboardSnapshot(
            changeCount: 37,
            typeIdentifiers: ["public.utf8-plain-text"],
            text: "paused-ignored"
        ))
        #expect(!ignored)
        #expect(!service.items.contains { $0.text == "paused-ignored" })

        // Opt-in encrypted persistence round-trips via CryptoKit AES-GCM
        service.isPaused = false
        service.setPersistenceEnabled(true)
        #expect(store.sealedData != nil)
        let loaded = try store.load()
        #expect(loaded.count == 30)
        #expect(loaded.first?.text == "item-10")

        // Delete one & clear all
        let firstID = try #require(service.items.first?.id)
        service.deleteItem(id: firstID)
        #expect(service.items.count == 29)

        service.clearAll()
        #expect(service.items.isEmpty)
        #expect(store.sealedData == nil)
    }

    @Test("Clipboard skips concealed, transient, auto-generated, file-URL, and NUL binary pasteboard items")
    @MainActor
    func clipboardMarkerFiltering() {
        let store = InMemoryEncryptedClipboardStore()
        let service = ClipboardHistoryService(encryptedStore: store)

        let ignoredCases: [(Int, Set<String>, String?)] = [
            (1, ["org.nspasteboard.ConcealedType", "public.utf8-plain-text"], "secret-password"),
            (2, ["org.nspasteboard.TransientType", "public.utf8-plain-text"], "transient-snippet"),
            (3, ["org.nspasteboard.AutoGeneratedType", "public.utf8-plain-text"], "auto-snippet"),
            (4, ["public.file-url", "public.utf8-plain-text"], "file.txt"),
            (5, ["public.utf8-plain-text"], "binary\0blob"),
            (6, ["public.png"], nil)
        ]

        for (count, types, text) in ignoredCases {
            let accepted = service.processSnapshot(PasteboardSnapshot(
                changeCount: count,
                typeIdentifiers: types,
                text: text
            ))
            #expect(!accepted)
        }
        #expect(service.items.isEmpty)
    }

    @Test("File holder stores references without modifying originals and detects missing/stale files")
    @MainActor
    func fileHolderStaleAndMissingHandling() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyPhase3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileA = tempDir.appendingPathComponent("notes.txt")
        try "hello kitty".write(to: fileA, atomically: true, encoding: .utf8)

        let storageURL = tempDir.appendingPathComponent("held-files.json")
        let holder = FileHolderService(storageURL: storageURL)
        var events: [FileHolderActivityEvent] = []
        holder.onEvent = { events.append($0) }

        let added = holder.addFiles([fileA])
        #expect(added == 1)
        #expect(holder.items.count == 1)
        #expect(holder.items[0].displayName == "notes.txt")
        #expect(!holder.items[0].isMissing)
        #expect(events == [.filesAdded])
        // Original file still exists untouched
        #expect(FileManager.default.fileExists(atPath: fileA.path))

        // Dragged out notifies happy event without deleting original file
        holder.markDraggedOut(id: holder.items[0].id)
        #expect(events.last == .fileDraggedOut)
        #expect(FileManager.default.fileExists(atPath: fileA.path))

        // Simulate user deleting the original file externally -> refresh detects missing status
        try FileManager.default.removeItem(at: fileA)
        holder.refreshStatuses(notifyIfMissing: true)
        #expect(holder.items[0].isMissing)
        #expect(events.last == .fileMissing)

        holder.removeItem(id: holder.items[0].id)
        #expect(holder.items.isEmpty)
    }

    @Test("Reminders support one-time, repeating, quiet hours, mute, cancel one, and cancel all")
    @MainActor
    func remindersAndQuietHours() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyReminders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = Phase3TestClock()
        let permissions = PermissionCoordinator()
        let mockCenter = MockNotificationCenter()
        let service = ReminderService(
            storageURL: tempDir.appendingPathComponent("reminders.json"),
            permissionCoordinator: permissions,
            notificationCenter: mockCenter,
            clock: clock
        )

        var firedTitles: [String] = []
        service.onReminderTriggered = { firedTitles.append($0.title) }

        let oneTime = await service.addOneTimeReminder(title: "Stand up", inMinutes: 10)
        let repeating = await service.addRepeatingReminder(title: "Hydrate", everyMinutes: 30)
        #expect(service.reminders.count == 2)
        #expect(mockCenter.scheduled.count == 2)

        // Advance 11 minutes -> oneTime fires, repeating does not yet
        clock.advance(by: 660)
        service.evaluateDueReminders()
        #expect(firedTitles == ["Stand up"])

        // Quiet hours overnight check (22:00 -> 07:00)
        let quietConfig = QuietHoursConfig(enabled: true, startHour: 22, endHour: 7)
        var comps = DateComponents(year: 2026, month: 12, day: 29, hour: 23, minute: 30)
        let lateNight = try #require(Calendar.current.date(from: comps))
        comps.hour = 14
        let afternoon = try #require(Calendar.current.date(from: comps))
        #expect(quietConfig.isQuiet(at: lateNight))
        #expect(!quietConfig.isQuiet(at: afternoon))

        // Mute suppresses notifications & cancels pending
        service.isMuted = true
        #expect(mockCenter.cancelledAllCount >= 1)

        // Cancel one & cancel all
        service.cancelReminder(id: oneTime.id)
        #expect(service.reminders.map(\.id) == [repeating.id])

        service.cancelAllReminders()
        #expect(service.reminders.isEmpty)
    }
}
