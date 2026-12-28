import Foundation
import Testing
@testable import KittyCore

@MainActor
private final class MockAppLauncher: AppLaunching {
    private(set) var launchedURLs: [URL] = []

    func launchApp(at url: URL) async throws {
        launchedURLs.append(url)
    }
}

@MainActor
private final class MockURLOpener: URLOpening {
    private(set) var openedURLs: [URL] = []
    var shouldSucceed = true

    func openURL(_ url: URL) -> Bool {
        openedURLs.append(url)
        return shouldSucceed
    }
}

@MainActor
private final class MockAppleShortcutExecutor: AppleShortcutExecuting {
    private(set) var ranNames: [String] = []
    var errorToThrow: ShortcutExecutionError?

    func runShortcut(named name: String) throws {
        if let errorToThrow {
            throw errorToThrow
        }
        ranNames.append(name)
    }
}

@Suite("Phase 4 Shortcuts: App Launch, URL Opening, Apple Shortcuts")
struct Phase4ShortcutsTests {
    @Test("ShortcutService adds, launches, persists, and migrates app/URL/Apple shortcuts")
    @MainActor
    func shortcutLifecycleAndExecution() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyPhase4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakeApp = tempDir.appendingPathComponent("Demo.app", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeApp, withIntermediateDirectories: true)

        let storageURL = tempDir.appendingPathComponent("shortcuts.json")
        let permissions = PermissionCoordinator()
        let appLauncher = MockAppLauncher()
        let urlOpener = MockURLOpener()
        let appleExec = MockAppleShortcutExecutor()

        let service = ShortcutService(
            storageURL: storageURL,
            permissionCoordinator: permissions,
            appLauncher: appLauncher,
            urlOpener: urlOpener,
            appleShortcutExecutor: appleExec
        )

        let appItem = try service.addAppShortcut(title: "", appURL: fakeApp)
        #expect(appItem.title == "Demo")
        let urlItem = try service.addURLShortcut(title: "Docs", urlString: "https://example.com/guide")
        let appleItem = try service.addAppleShortcut(title: "Morning", shortcutName: "Morning Routine")

        #expect(service.shortcuts.count == 3)

        // Execute all 3
        let r1 = await service.runShortcut(id: appItem.id)
        let r2 = await service.runShortcut(id: urlItem.id)
        let r3 = await service.runShortcut(id: appleItem.id)
        try r1.get()
        try r2.get()
        try r3.get()

        #expect(appLauncher.launchedURLs == [fakeApp])
        #expect(urlOpener.openedURLs.map(\.absoluteString) == ["https://example.com/guide"])
        #expect(appleExec.ranNames == ["Morning Routine"])
        #expect(permissions.shortcutsAutomationStatus == .granted)

        // Reload from disk verifies local JSON persistence
        let reloaded = ShortcutService(
            storageURL: storageURL,
            permissionCoordinator: permissions,
            appLauncher: appLauncher,
            urlOpener: urlOpener,
            appleShortcutExecutor: appleExec
        )
        #expect(reloaded.shortcuts.count == 3)
        #expect(reloaded.shortcuts.map(\.title) == ["Demo", "Docs", "Morning"])

        reloaded.removeShortcut(id: urlItem.id)
        #expect(reloaded.shortcuts.count == 2)
        reloaded.clearAll()
        #expect(reloaded.shortcuts.isEmpty)
    }

    @Test("Automation permission denied surfaces clear local diagnostic and updates PermissionCoordinator")
    @MainActor
    func automationPermissionDeniedHandling() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyPhase4Denied-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let permissions = PermissionCoordinator()
        let appleExec = MockAppleShortcutExecutor()
        appleExec.errorToThrow = .automationPermissionDenied("Not authorized to send Apple events to Shortcuts Events (-1743).")

        let service = ShortcutService(
            storageURL: tempDir.appendingPathComponent("shortcuts.json"),
            permissionCoordinator: permissions,
            appLauncher: MockAppLauncher(),
            urlOpener: MockURLOpener(),
            appleShortcutExecutor: appleExec
        )

        let item = try service.addAppleShortcut(title: "Focus", shortcutName: "Start Focus")
        let result = await service.runShortcut(id: item.id)

        if case .failure(let error) = result {
            #expect(error.localizedDescription.contains("Automation permission"))
        } else {
            Issue.record("Expected automationPermissionDenied failure")
        }
        #expect(permissions.shortcutsAutomationStatus == .denied)
        #expect(service.lastErrorMessage?.contains("System Settings") == true)
    }

    @Test("Invalid URLs, missing apps, and AppleScript string escaping are handled safely")
    @MainActor
    func validationAndEscaping() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyPhase4Val-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let permissions = PermissionCoordinator()
        let service = ShortcutService(
            storageURL: tempDir.appendingPathComponent("shortcuts.json"),
            permissionCoordinator: permissions,
            appLauncher: MockAppLauncher(),
            urlOpener: MockURLOpener(),
            appleShortcutExecutor: MockAppleShortcutExecutor()
        )

        #expect(ShortcutService.validatedExternalURL(from: "file:///etc/passwd") == nil)
        #expect(ShortcutService.validatedExternalURL(from: "https://") == nil)
        #expect(ShortcutService.validatedExternalURL(from: "not a url") == nil)
        #expect(ShortcutService.validatedExternalURL(from: "https://apple.com") != nil)

        #expect(throws: ShortcutExecutionError.appNotFound("/nonexistent/NoSuch.app")) {
            _ = try service.addAppShortcut(title: "Missing", appURL: URL(fileURLWithPath: "/nonexistent/NoSuch.app"))
        }
        #expect(throws: ShortcutExecutionError.emptyShortcutName) {
            _ = try service.addAppleShortcut(title: "Empty", shortcutName: "   ")
        }

        let escaped = ShortcutsEventsExecutor.escapeAppleScriptString("My \"Cool\" \\ Shortcut")
        #expect(escaped == "My \\\"Cool\\\" \\\\ Shortcut")
    }
}
