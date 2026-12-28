import Foundation

/// Represents the ten discrete behavioral states of Kitty.
/// This type intentionally has no dependency on AppKit or SwiftUI.
public enum PetState: String, CaseIterable, Codable, Sendable {
    case idle
    case walk
    case chase
    case jump
    case sleep
    case work
    case dance
    case happy
    case angry
    case alert
}
