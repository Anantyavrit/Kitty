import AppKit
import CryptoKit
import Foundation
import Observation
import Security

public struct ClipboardEntry: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let text: String
    public let capturedAt: Date

    public init(id: UUID = UUID(), text: String, capturedAt: Date = Date()) {
        self.id = id
        self.text = text
        self.capturedAt = capturedAt
    }

    public var preview: String {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ⏎ ")
        if singleLine.count <= 120 { return singleLine }
        return String(singleLine.prefix(120)) + "…"
    }
}

public struct PasteboardSnapshot: Sendable, Equatable {
    public let changeCount: Int
    public let typeIdentifiers: Set<String>
    public let text: String?

    public init(changeCount: Int, typeIdentifiers: Set<String>, text: String?) {
        self.changeCount = changeCount
        self.typeIdentifiers = typeIdentifiers
        self.text = text
    }
}

public protocol ClipboardPersistenceEncrypting: Sendable {
    func save(_ entries: [ClipboardEntry]) throws
    func load() throws -> [ClipboardEntry]
    func deletePersistedData() throws
}

/// Local-only AES-GCM encrypted store backed by a Keychain-resident symmetric key.
public final class CryptoKitClipboardStore: ClipboardPersistenceEncrypting, Sendable {
    private let fileURL: URL
    private let keychainService: String
    private let keychainAccount: String

    public init(
        fileURL: URL = CryptoKitClipboardStore.defaultFileURL(),
        keychainService: String = "dev.kitty.desktoppet.clipboard",
        keychainAccount: String = "clipboard-history-aes256"
    ) {
        self.fileURL = fileURL
        self.keychainService = keychainService
        self.keychainAccount = keychainAccount
    }

    public static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Kitty", isDirectory: true)
            .appendingPathComponent("clipboard-history.enc", isDirectory: false)
    }

    public func save(_ entries: [ClipboardEntry]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let payload = PersistedClipboardPayload(schemaVersion: 1, entries: entries)
        let plaintext = try JSONEncoder().encode(payload)
        let key = try loadOrCreateSymmetricKey()
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw CocoaError(.fileWriteUnknown)
        }
        try combined.write(to: fileURL, options: [.atomic])
    }

    public func load() throws -> [ClipboardEntry] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let combined = try Data(contentsOf: fileURL)
        let key = try loadOrCreateSymmetricKey()
        let box = try AES.GCM.SealedBox(combined: combined)
        let plaintext = try AES.GCM.open(box, using: key)
        let payload = try JSONDecoder().decode(PersistedClipboardPayload.self, from: plaintext)
        return payload.entries
    }

    public func deletePersistedData() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    private func loadOrCreateSymmetricKey() throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let keyData = item as? Data, keyData.count == 32 {
            return SymmetricKey(data: keyData)
        }

        let newKey = SymmetricKey(size: .bits256)
        let rawKeyData = newKey.withUnsafeBytes { Data($0) }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: rawKeyData
        ]
        SecItemDelete(addQuery as CFDictionary)
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(addStatus))
        }
        return newKey
    }

    private struct PersistedClipboardPayload: Codable {
        let schemaVersion: Int
        let entries: [ClipboardEntry]
    }
}

@MainActor
@Observable
public final class ClipboardHistoryService {
    public static let maxItems = 30
    public static let ignoredTypeMarkers: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "public.file-url",
        "NSFilenamesPboardType"
    ]

    public private(set) var items: [ClipboardEntry] = []
    public var isPaused: Bool = false {
        didSet {
            if isPaused {
                stopMonitoring()
            } else if isMonitoringEnabled {
                lastChangeCount = NSPasteboard.general.changeCount
                startMonitoring()
            }
        }
    }

    public private(set) var isPersistenceEnabled: Bool = false
    public private(set) var lastErrorMessage: String?

    @ObservationIgnored
    private let encryptedStore: ClipboardPersistenceEncrypting
    @ObservationIgnored
    private var pollTimer: Timer?
    @ObservationIgnored
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    @ObservationIgnored
    private var isMonitoringEnabled = false

    public init(
        encryptedStore: ClipboardPersistenceEncrypting = CryptoKitClipboardStore(),
        persistenceEnabled: Bool = false
    ) {
        self.encryptedStore = encryptedStore
        self.isPersistenceEnabled = persistenceEnabled
        if persistenceEnabled {
            loadPersistedIfEnabled()
        }
    }

    public func startMonitoring() {
        isMonitoringEnabled = true
        guard !isPaused else { return }
        stopMonitoringTimerOnly()
        lastChangeCount = NSPasteboard.general.changeCount

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollGeneralPasteboard()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    public func stopMonitoring() {
        stopMonitoringTimerOnly()
    }

    public func teardown() {
        isMonitoringEnabled = false
        stopMonitoringTimerOnly()
        items.removeAll()
    }

    public func setPersistenceEnabled(_ enabled: Bool) {
        isPersistenceEnabled = enabled
        if enabled {
            persistIfEnabled()
        } else {
            do {
                try encryptedStore.deletePersistedData()
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func pollGeneralPasteboard() {
        guard !isPaused else { return }
        let pb = NSPasteboard.general
        let currentCount = pb.changeCount
        guard currentCount != lastChangeCount else { return }

        var allTypes = Set<String>()
        if let topTypes = pb.types {
            for t in topTypes { allTypes.insert(t.rawValue) }
        }
        if let pbItems = pb.pasteboardItems {
            for item in pbItems {
                for t in item.types { allTypes.insert(t.rawValue) }
            }
        }

        let snapshot = PasteboardSnapshot(
            changeCount: currentCount,
            typeIdentifiers: allTypes,
            text: pb.string(forType: .string)
        )
        processSnapshot(snapshot)
    }

    @discardableResult
    public func processSnapshot(_ snapshot: PasteboardSnapshot, now: Date = Date()) -> Bool {
        guard !isPaused else {
            lastChangeCount = snapshot.changeCount
            return false
        }
        guard snapshot.changeCount != lastChangeCount else {
            return false
        }
        lastChangeCount = snapshot.changeCount

        // Skip concealed, transient, auto-generated, and file-URL pasteboard entries.
        if !snapshot.typeIdentifiers.isDisjoint(with: Self.ignoredTypeMarkers) {
            return false
        }

        guard let text = snapshot.text, !text.isEmpty else {
            return false
        }

        // Skip binary/non-text blobs where text contains only replacement characters or NUL bytes.
        if text.contains("\0") {
            return false
        }

        // Deduplicate: move existing identical string to the front.
        items.removeAll { $0.text == text }
        items.insert(ClipboardEntry(text: text, capturedAt: now), at: 0)
        if items.count > Self.maxItems {
            items.removeLast(items.count - Self.maxItems)
        }

        persistIfEnabled()
        return true
    }

    public func copyAgain(id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.text, forType: .string)
        lastChangeCount = pb.changeCount

        // Promote re-copied entry to top.
        items.removeAll { $0.id == id }
        items.insert(ClipboardEntry(id: id, text: item.text, capturedAt: Date()), at: 0)
        persistIfEnabled()
    }

    public func deleteItem(id: UUID) {
        items.removeAll { $0.id == id }
        persistIfEnabled()
    }

    public func clearAll() {
        items.removeAll()
        do {
            try encryptedStore.deletePersistedData()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    private func loadPersistedIfEnabled() {
        do {
            let loaded = try encryptedStore.load()
            items = Array(loaded.prefix(Self.maxItems))
        } catch {
            lastErrorMessage = "Could not load local encrypted clipboard history: \(error.localizedDescription)"
        }
    }

    private func persistIfEnabled() {
        guard isPersistenceEnabled else { return }
        do {
            try encryptedStore.save(items)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "Could not persist encrypted clipboard history: \(error.localizedDescription)"
        }
    }

    private func stopMonitoringTimerOnly() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
