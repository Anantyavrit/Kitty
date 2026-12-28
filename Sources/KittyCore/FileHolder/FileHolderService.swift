import AppKit
import Foundation
import Observation

public struct HeldFileItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var url: URL
    public var bookmarkData: Data?
    public var displayName: String
    public var byteSize: Int64?
    public var isDirectory: Bool
    public var isMissing: Bool
    public var isBookmarkStale: Bool
    public let addedAt: Date

    public init(
        id: UUID = UUID(),
        url: URL,
        bookmarkData: Data? = nil,
        displayName: String,
        byteSize: Int64?,
        isDirectory: Bool,
        isMissing: Bool = false,
        isBookmarkStale: Bool = false,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.url = url
        self.bookmarkData = bookmarkData
        self.displayName = displayName
        self.byteSize = byteSize
        self.isDirectory = isDirectory
        self.isMissing = isMissing
        self.isBookmarkStale = isBookmarkStale
        self.addedAt = addedAt
    }

    public var formattedSize: String {
        if isMissing { return "Missing" }
        if isDirectory { return "Folder" }
        guard let byteSize else { return "—" }
        return ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }
}

@MainActor
@Observable
public final class FileHolderService {
    public private(set) var items: [HeldFileItem] = []
    public private(set) var lastStatusMessage: String?

    @ObservationIgnored
    private let storageURL: URL
    @ObservationIgnored
    public var onEvent: ((FileHolderActivityEvent) -> Void)?

    public init(storageURL: URL = FileHolderService.defaultStorageURL()) {
        self.storageURL = storageURL
        load()
        refreshStatuses(notifyIfMissing: false)
    }

    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Kitty", isDirectory: true)
            .appendingPathComponent("held-files.json", isDirectory: false)
    }

    @discardableResult
    public func holdFilesFromPasteboard(_ pasteboard: NSPasteboard = .general) -> Int {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else {
            lastStatusMessage = "No files found on clipboard."
            return 0
        }
        return addFiles(urls)
    }

    @discardableResult
    public func addFiles(_ urls: [URL]) -> Int {
        var addedCount = 0
        for rawURL in urls where rawURL.isFileURL {
            let standardized = rawURL.standardizedFileURL
            if items.contains(where: { $0.url.standardizedFileURL == standardized }) {
                continue
            }
            let item = makeHeldItem(for: standardized)
            items.append(item)
            addedCount += 1
        }
        if addedCount > 0 {
            save()
            lastStatusMessage = "Holding \(addedCount) \(addedCount == 1 ? "item" : "items")."
            onEvent?(.filesAdded)
        }
        refreshStatuses(notifyIfMissing: true)
        return addedCount
    }

    public func refreshStatuses(notifyIfMissing: Bool = true) {
        var newlyMissing = false
        var changed = false

        for idx in items.indices {
            var item = items[idx]
            var resolvedURL = item.url
            var stale = false

            if let bookmark = item.bookmarkData {
                if let resolved = try? URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withoutUI, .withoutMounting],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                ) {
                    resolvedURL = resolved.standardizedFileURL
                    if stale, let refreshed = try? resolvedURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                        item.bookmarkData = refreshed
                        changed = true
                    }
                }
            }

            let exists = FileManager.default.fileExists(atPath: resolvedURL.path)
            if !exists && !item.isMissing {
                newlyMissing = true
            }
            if item.url != resolvedURL || item.isMissing != !exists || item.isBookmarkStale != stale {
                item.url = resolvedURL
                item.isMissing = !exists
                item.isBookmarkStale = stale
                if exists {
                    let meta = readFileMetadata(for: resolvedURL)
                    item.byteSize = meta.size
                    item.isDirectory = meta.isDirectory
                }
                items[idx] = item
                changed = true
            }
        }

        if changed {
            save()
        }
        if newlyMissing && notifyIfMissing {
            lastStatusMessage = "One or more held files can no longer be found at their original location."
            onEvent?(.fileMissing)
        }
    }

    public func markDraggedOut(id: UUID) {
        refreshStatuses(notifyIfMissing: true)
        if let item = items.first(where: { $0.id == id }), !item.isMissing {
            lastStatusMessage = "Delivered reference to '\(item.displayName)'."
            onEvent?(.fileDraggedOut)
        }
    }

    public func removeItem(id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    public func clearAll() {
        items.removeAll()
        lastStatusMessage = nil
        try? FileManager.default.removeItem(at: storageURL)
    }

    @discardableResult
    public func copyHeldFilesToClipboard(_ pasteboard: NSPasteboard = .general) -> Int {
        refreshStatuses(notifyIfMissing: true)
        let validURLs = items.filter { !$0.isMissing }.map { $0.url as NSURL }
        guard !validURLs.isEmpty else {
            lastStatusMessage = "No valid held files available to copy."
            return 0
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(validURLs)
        lastStatusMessage = "Copied \(validURLs.count) held \(validURLs.count == 1 ? "file" : "files") to clipboard."
        return validURLs.count
    }

    public func icon(for item: HeldFileItem) -> NSImage {
        if item.isMissing {
            return NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Missing")
                ?? NSWorkspace.shared.icon(forFile: item.url.path)
        }
        return NSWorkspace.shared.icon(forFile: item.url.path)
    }

    // MARK: - Private Helpers

    private func makeHeldItem(for url: URL) -> HeldFileItem {
        let meta = readFileMetadata(for: url)
        let bookmark = try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        return HeldFileItem(
            url: url,
            bookmarkData: bookmark,
            displayName: url.lastPathComponent,
            byteSize: meta.size,
            isDirectory: meta.isDirectory,
            isMissing: !meta.exists,
            isBookmarkStale: false
        )
    }

    private func readFileMetadata(for url: URL) -> (exists: Bool, size: Int64?, isDirectory: Bool) {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        guard exists else { return (false, nil, false) }
        if isDir.boolValue {
            return (true, nil, true)
        }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let size = values?.fileSize.map { Int64($0) }
        return (true, size, false)
    }

    private struct PersistedHoldTray: Codable {
        let schemaVersion: Int
        let items: [HeldFileItem]
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path),
              let data = try? Data(contentsOf: storageURL),
              let payload = try? JSONDecoder().decode(PersistedHoldTray.self, from: data) else {
            return
        }
        items = payload.items
    }

    private func save() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload = PersistedHoldTray(schemaVersion: 1, items: items)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: storageURL, options: [.atomic])
        }
    }
}
