import Foundation
import Observation
@preconcurrency import UserNotifications

public enum ReminderKind: String, Codable, Sendable, Equatable {
    case oneTime
    case repeating
    case wellness
}

public struct QuietHoursConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var startHour: Int
    public var endHour: Int

    public init(enabled: Bool = false, startHour: Int = 22, endHour: Int = 7) {
        self.enabled = enabled
        self.startHour = max(0, min(23, startHour))
        self.endHour = max(0, min(23, endHour))
    }

    public func isQuiet(at date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let hour = calendar.component(.hour, from: date)
        if startHour == endHour {
            return true
        }
        if startHour < endHour {
            return hour >= startHour && hour < endHour
        } else {
            // Overnight span (e.g. 22:00 -> 07:00)
            return hour >= startHour || hour < endHour
        }
    }
}

public struct KittyReminder: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var kind: ReminderKind
    public var triggerDate: Date?
    public var repeatIntervalMinutes: Int?
    public var isEnabled: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        kind: ReminderKind,
        triggerDate: Date? = nil,
        repeatIntervalMinutes: Int? = nil,
        isEnabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.triggerDate = triggerDate
        self.repeatIntervalMinutes = repeatIntervalMinutes
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }

    public var scheduleSummary: String {
        switch kind {
        case .oneTime:
            if let triggerDate {
                return "Once · \(DateFormatter.localizedString(from: triggerDate, dateStyle: .none, timeStyle: .short))"
            }
            return "Once"
        case .repeating, .wellness:
            let mins = repeatIntervalMinutes ?? 60
            return "Every \(mins) min"
        }
    }
}

@MainActor
public protocol LocalNotificationCentering: AnyObject {
    func scheduleNotification(
        id: String,
        title: String,
        body: String,
        triggerDate: Date?,
        repeatIntervalSeconds: TimeInterval?
    ) async
    func cancelNotifications(ids: [String])
    func cancelAllNotifications()
}

@MainActor
public final class SystemNotificationCenterAdapter: LocalNotificationCentering {
    public init() {}

    private var hasBundleID: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return !id.isEmpty
    }

    public func scheduleNotification(
        id: String,
        title: String,
        body: String,
        triggerDate: Date?,
        repeatIntervalSeconds: TimeInterval?
    ) async {
        guard hasBundleID else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let trigger: UNNotificationTrigger?
        if let interval = repeatIntervalSeconds {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(60.0, interval), repeats: true)
        } else if let triggerDate {
            let delay = max(1.0, triggerDate.timeIntervalSinceNow)
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        } else {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.0, repeats: false)
        }

        let request = UNNotificationRequest(identifier: "kitty.\(id)", content: content, trigger: trigger)
        try? await center.add(request)
    }

    public func cancelNotifications(ids: [String]) {
        guard hasBundleID else { return }
        let prefixed = ids.map { "kitty.\($0)" }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: prefixed)
        center.removeDeliveredNotifications(withIdentifiers: prefixed)
    }

    public func cancelAllNotifications() {
        guard hasBundleID else { return }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
}

@MainActor
@Observable
public final class ReminderService {
    public private(set) var reminders: [KittyReminder] = []
    public var quietHours: QuietHoursConfig = QuietHoursConfig() {
        didSet { save() }
    }
    public var isMuted: Bool = false {
        didSet {
            save()
            if isMuted {
                notificationCenter.cancelAllNotifications()
            } else {
                Task { await rescheduleEnabledReminders() }
            }
        }
    }

    @ObservationIgnored
    private let storageURL: URL
    @ObservationIgnored
    private let permissionCoordinator: PermissionCoordinator
    @ObservationIgnored
    private let notificationCenter: LocalNotificationCentering
    @ObservationIgnored
    private let clock: any PetClock
    @ObservationIgnored
    private var checkTimer: Timer?
    @ObservationIgnored
    private var lastFiredRepeatingAt: [UUID: Date] = [:]

    @ObservationIgnored
    public var onReminderTriggered: ((KittyReminder) -> Void)?

    public init(
        storageURL: URL = ReminderService.defaultStorageURL(),
        permissionCoordinator: PermissionCoordinator,
        notificationCenter: LocalNotificationCentering = SystemNotificationCenterAdapter(),
        clock: any PetClock = SystemPetClock()
    ) {
        self.storageURL = storageURL
        self.permissionCoordinator = permissionCoordinator
        self.notificationCenter = notificationCenter
        self.clock = clock
        load()
    }

    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Kitty", isDirectory: true)
            .appendingPathComponent("reminders.json", isDirectory: false)
    }

    public func startForegroundMonitoring() {
        stopForegroundMonitoring()
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateDueReminders()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        checkTimer = timer
    }

    public func stopForegroundMonitoring() {
        checkTimer?.invalidate()
        checkTimer = nil
    }

    public func teardown() {
        stopForegroundMonitoring()
        notificationCenter.cancelAllNotifications()
    }

    @discardableResult
    public func addOneTimeReminder(title: String, inMinutes minutes: Int) async -> KittyReminder {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = trimmed.isEmpty ? "Kitty Reminder" : trimmed
        let fireAt = clock.now.addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        let reminder = KittyReminder(
            title: finalTitle,
            kind: .oneTime,
            triggerDate: fireAt,
            createdAt: clock.now
        )
        reminders.append(reminder)
        save()

        _ = await permissionCoordinator.requestNotificationPermissionIfNeeded()
        if !isMuted {
            await notificationCenter.scheduleNotification(
                id: reminder.id.uuidString,
                title: "Kitty Reminder",
                body: reminder.title,
                triggerDate: fireAt,
                repeatIntervalSeconds: nil
            )
        }
        return reminder
    }

    @discardableResult
    public func addRepeatingReminder(title: String, everyMinutes minutes: Int, kind: ReminderKind = .repeating) async -> KittyReminder {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = trimmed.isEmpty ? "Kitty Wellness Reminder" : trimmed
        let intervalMinutes = max(1, min(720, minutes))
        let reminder = KittyReminder(
            title: finalTitle,
            kind: kind,
            repeatIntervalMinutes: intervalMinutes,
            createdAt: clock.now
        )
        lastFiredRepeatingAt[reminder.id] = clock.now
        reminders.append(reminder)
        save()

        _ = await permissionCoordinator.requestNotificationPermissionIfNeeded()
        if !isMuted {
            await notificationCenter.scheduleNotification(
                id: reminder.id.uuidString,
                title: kind == .wellness ? "Kitty Wellness" : "Kitty Reminder",
                body: reminder.title,
                triggerDate: nil,
                repeatIntervalSeconds: TimeInterval(intervalMinutes * 60)
            )
        }
        return reminder
    }

    public func addWellnessPreset(title: String, everyMinutes: Int) async {
        _ = await addRepeatingReminder(title: title, everyMinutes: everyMinutes, kind: .wellness)
    }

    public func sendImmediateNotification(title: String, body: String) {
        let now = clock.now
        guard !isMuted && !quietHours.isQuiet(at: now) else { return }
        Task {
            let granted = await permissionCoordinator.requestNotificationPermissionIfNeeded()
            if granted {
                await notificationCenter.scheduleNotification(
                    id: UUID().uuidString,
                    title: title,
                    body: body,
                    triggerDate: now.addingTimeInterval(1.0),
                    repeatIntervalSeconds: nil
                )
            }
        }
    }

    public func cancelReminder(id: UUID) {
        reminders.removeAll { $0.id == id }
        lastFiredRepeatingAt.removeValue(forKey: id)
        notificationCenter.cancelNotifications(ids: [id.uuidString])
        save()
    }

    public func cancelAllReminders() {
        let ids = reminders.map { $0.id.uuidString }
        reminders.removeAll()
        lastFiredRepeatingAt.removeAll()
        notificationCenter.cancelNotifications(ids: ids)
        notificationCenter.cancelAllNotifications()
        try? FileManager.default.removeItem(at: storageURL)
    }

    public func evaluateDueReminders() {
        let now = clock.now
        let quiet = isMuted || quietHours.isQuiet(at: now)
        var modified = false

        for idx in reminders.indices {
            var reminder = reminders[idx]
            guard reminder.isEnabled else { continue }

            switch reminder.kind {
            case .oneTime:
                if let target = reminder.triggerDate, now >= target {
                    reminder.isEnabled = false
                    reminders[idx] = reminder
                    modified = true
                    if !quiet {
                        onReminderTriggered?(reminder)
                    }
                }
            case .repeating, .wellness:
                let interval = TimeInterval((reminder.repeatIntervalMinutes ?? 60) * 60)
                let last = lastFiredRepeatingAt[reminder.id] ?? reminder.createdAt
                if now.timeIntervalSince(last) >= interval {
                    lastFiredRepeatingAt[reminder.id] = now
                    if !quiet {
                        onReminderTriggered?(reminder)
                    }
                }
            }
        }

        if modified {
            save()
        }
    }

    private func rescheduleEnabledReminders() async {
        for reminder in reminders where reminder.isEnabled {
            switch reminder.kind {
            case .oneTime:
                if let target = reminder.triggerDate, target > clock.now {
                    await notificationCenter.scheduleNotification(
                        id: reminder.id.uuidString,
                        title: "Kitty Reminder",
                        body: reminder.title,
                        triggerDate: target,
                        repeatIntervalSeconds: nil
                    )
                }
            case .repeating, .wellness:
                let interval = TimeInterval(max(1, reminder.repeatIntervalMinutes ?? 60) * 60)
                await notificationCenter.scheduleNotification(
                    id: reminder.id.uuidString,
                    title: reminder.kind == .wellness ? "Kitty Wellness" : "Kitty Reminder",
                    body: reminder.title,
                    triggerDate: nil,
                    repeatIntervalSeconds: interval
                )
            }
        }
    }

    private struct PersistedReminders: Codable {
        let schemaVersion: Int
        let reminders: [KittyReminder]
        let quietHours: QuietHoursConfig
        let isMuted: Bool
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path),
              let data = try? Data(contentsOf: storageURL),
              let payload = try? JSONDecoder().decode(PersistedReminders.self, from: data) else {
            return
        }
        reminders = payload.reminders
        quietHours = payload.quietHours
        isMuted = payload.isMuted
    }

    private func save() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload = PersistedReminders(
            schemaVersion: 1,
            reminders: reminders,
            quietHours: quietHours,
            isMuted: isMuted
        )
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: storageURL, options: [.atomic])
        }
    }
}
