import Foundation
import Observation

/// Manages Safe-Start crash recovery and the Exam/Interview Shutdown marker locally.
@MainActor
@Observable
public final class SafeStartController {
    private let userDefaults: UserDefaults
    private let sessionActiveKey = "dev.kitty.sessionActive.v1"
    private let examShutdownFlagKey = "dev.kitty.examShutdownFlag.v1"

    public private(set) var isSafeStartActive: Bool = false
    public private(set) var didRecoverFromExamShutdown: Bool = false

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public var isExamShutdownFlagSet: Bool {
        userDefaults.bool(forKey: examShutdownFlagKey)
    }

    /// Evaluates startup state on manual app launch.
    /// - Clears any previous Exam/Interview Shutdown flag (manual launch resumes cleanly).
    /// - Enters Safe-Start mode if the previous session did not shut down cleanly.
    public func beginSession() {
        let wasExamShutdown = userDefaults.bool(forKey: examShutdownFlagKey)
        let wasSessionActive = userDefaults.bool(forKey: sessionActiveKey)

        if wasExamShutdown {
            userDefaults.set(false, forKey: examShutdownFlagKey)
            didRecoverFromExamShutdown = true
            isSafeStartActive = false
        } else if wasSessionActive {
            // Previous launch crashed or was terminated abruptly without cleanup.
            isSafeStartActive = true
            didRecoverFromExamShutdown = false
        } else {
            isSafeStartActive = false
            didRecoverFromExamShutdown = false
        }

        userDefaults.set(true, forKey: sessionActiveKey)
    }

    public func exitSafeStartMode() {
        isSafeStartActive = false
    }

    public func markCleanTermination() {
        userDefaults.set(false, forKey: sessionActiveKey)
    }

    public func markExamShutdownTermination() {
        userDefaults.set(true, forKey: examShutdownFlagKey)
        userDefaults.set(false, forKey: sessionActiveKey)
    }
}
