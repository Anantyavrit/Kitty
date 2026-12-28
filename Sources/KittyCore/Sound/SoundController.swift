import AVFoundation
import Foundation
import Observation

public enum KittySoundEffect: String, CaseIterable, Codable, Sendable {
    case meow
    case purr
    case happy
    case angry
    case alert
    case focusBreak

    public var filename: String {
        switch self {
        case .meow: return "meow.wav"
        case .purr: return "purr.wav"
        case .happy: return "happy.wav"
        case .angry: return "angry.wav"
        case .alert: return "alert.wav"
        case .focusBreak: return "focus-break.wav"
        }
    }
}

@MainActor
public protocol SoundControlling: AnyObject {
    var isMuted: Bool { get set }
    var isQuietHoursActive: Bool { get set }
    func play(_ effect: KittySoundEffect)
    func stopAll()
}

public typealias SoundController = SoundManager

/// Plays bundled local sound effects via AVAudioPlayer while respecting mute,
/// quiet hours, focus mode, and immediate Exam/Interview Shutdown cleanup.
@MainActor
@Observable
public final class SoundManager: SoundControlling {
    public var isMuted: Bool = false {
        didSet {
            if isMuted { stopAll() }
        }
    }
    public var isQuietHoursActive: Bool = false {
        didSet {
            if isQuietHoursActive { stopAll() }
        }
    }
    public var isFocusSuppressionActive: Bool = false
    public var volume: Float = 0.75

    public private(set) var playedEffects: [KittySoundEffect] = []
    public private(set) var isPlayingAudio: Bool = false

    @ObservationIgnored
    private let soundsDirectory: URL?
    @ObservationIgnored
    private var activePlayer: AVAudioPlayer?
    @ObservationIgnored
    private let clock: any PetClock
    @ObservationIgnored
    public var quietHoursProvider: (() -> QuietHoursConfig)?

    public init(
        isMuted: Bool = false,
        isQuietHoursActive: Bool = false,
        soundsDirectory: URL? = SoundManager.defaultSoundsDirectory(),
        clock: any PetClock = SystemPetClock()
    ) {
        self.isMuted = isMuted
        self.isQuietHoursActive = isQuietHoursActive
        self.soundsDirectory = soundsDirectory
        self.clock = clock
    }

    public static func defaultSoundsDirectory() -> URL? {
        if let envPath = ProcessInfo.processInfo.environment["KITTY_BUILTIN_SOUNDS_DIR"] {
            let envURL = URL(fileURLWithPath: envPath, isDirectory: true)
            if FileManager.default.fileExists(atPath: envURL.path) {
                return envURL
            }
        }
        if let mainURL = Bundle.main.resourceURL?.appendingPathComponent("Sounds", isDirectory: true),
           FileManager.default.fileExists(atPath: mainURL.path) {
            return mainURL
        }
        #if SWIFT_PACKAGE
        if let modURL = Bundle.module.url(forResource: "Sounds", withExtension: nil) {
            return modURL
        }
        #endif
        return nil
    }

    public func soundURL(for effect: KittySoundEffect) -> URL? {
        guard let soundsDirectory else { return nil }
        let url = soundsDirectory.appendingPathComponent(effect.filename, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func effectiveIsQuietNow() -> Bool {
        if isQuietHoursActive { return true }
        if let config = quietHoursProvider?() {
            return config.isQuiet(at: clock.now)
        }
        return false
    }

    public func play(_ effect: KittySoundEffect) {
        guard !isMuted && !effectiveIsQuietNow() else { return }
        if isFocusSuppressionActive && effect != .focusBreak && effect != .alert {
            return
        }

        playedEffects.append(effect)

        guard let url = soundURL(for: effect) else { return }
        do {
            activePlayer?.stop()
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = max(0.0, min(1.0, volume))
            player.prepareToPlay()
            player.play()
            activePlayer = player
            isPlayingAudio = true
        } catch {
            isPlayingAudio = false
        }
    }

    public func stopAll() {
        activePlayer?.stop()
        activePlayer = nil
        isPlayingAudio = false
    }
}
