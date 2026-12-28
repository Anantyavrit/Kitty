import Foundation

public enum SkinFilter: String, Codable, Sendable, Equatable {
    case nearest
    case linear
}

public struct SkinPoint: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct SkinAnimationSpec: Codable, Sendable, Equatable {
    public let file: String
    public let frameCount: Int
    public let effects: [String]

    public var frames: Int { frameCount }

    enum CodingKeys: String, CodingKey {
        case file
        case frameCount
        case frames
        case effects
    }

    public init(file: String, frames: Int, effects: [String] = []) {
        self.file = file
        self.frameCount = frames
        self.effects = effects
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.file = try container.decode(String.self, forKey: .file)
        if let count = try container.decodeIfPresent(Int.self, forKey: .frameCount) {
            self.frameCount = count
        } else if let legacyFrames = try container.decodeIfPresent(Int.self, forKey: .frames) {
            self.frameCount = legacyFrames
        } else {
            throw DecodingError.keyNotFound(
                CodingKeys.frameCount,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Missing 'frameCount' or 'frames'.")
            )
        }
        self.effects = try container.decodeIfPresent([String].self, forKey: .effects) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(file, forKey: .file)
        try container.encode(frameCount, forKey: .frameCount)
        if !effects.isEmpty {
            try container.encode(effects, forKey: .effects)
        }
    }
}

public struct SkinManifest: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let name: String
    public let author: String?
    public let frameWidth: Int
    public let frameHeight: Int
    public let fps: Double
    public let filter: SkinFilter
    public let animations: [PetState: SkinAnimationSpec]
    public let effectAnchors: [String: SkinPoint]

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case name
        case author
        case frameWidth
        case frameHeight
        case fps
        case filter
        case animations
        case effectAnchors
    }

    public init(
        schemaVersion: Int = SkinManifest.currentSchemaVersion,
        name: String,
        author: String? = nil,
        frameWidth: Int,
        frameHeight: Int,
        fps: Double,
        filter: SkinFilter,
        animations: [PetState: SkinAnimationSpec],
        effectAnchors: [String: SkinPoint] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.author = author
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.fps = fps
        self.filter = filter
        self.animations = animations
        self.effectAnchors = effectAnchors
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Migrate v1 or unversioned manifests to current schema.
        let rawVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard rawVersion >= 1 && rawVersion <= Self.currentSchemaVersion else {
            throw SkinValidationError.unsupportedSchemaVersion(rawVersion)
        }

        let name = try container.decode(String.self, forKey: .name)
        let author = try container.decodeIfPresent(String.self, forKey: .author)
        let frameWidth = try container.decode(Int.self, forKey: .frameWidth)
        let frameHeight = try container.decode(Int.self, forKey: .frameHeight)
        let fps = try container.decode(Double.self, forKey: .fps)
        let filter = try container.decode(SkinFilter.self, forKey: .filter)
        let rawAnimations = try container.decode([String: SkinAnimationSpec].self, forKey: .animations)
        let anchors = try container.decodeIfPresent([String: SkinPoint].self, forKey: .effectAnchors) ?? [:]

        var mapped: [PetState: SkinAnimationSpec] = [:]
        for state in PetState.allCases {
            if let spec = rawAnimations[state.rawValue] {
                mapped[state] = spec
            }
        }

        guard mapped[.idle] != nil else {
            throw SkinValidationError.missingAnimationState(PetState.idle.rawValue)
        }

        self.schemaVersion = Self.currentSchemaVersion
        self.name = name
        self.author = author
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.fps = fps
        self.filter = filter
        self.animations = mapped
        self.effectAnchors = anchors
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(author, forKey: .author)
        try container.encode(frameWidth, forKey: .frameWidth)
        try container.encode(frameHeight, forKey: .frameHeight)
        try container.encode(fps, forKey: .fps)
        try container.encode(filter, forKey: .filter)
        let rawAnimations = Dictionary(uniqueKeysWithValues: animations.map { ($0.key.rawValue, $0.value) })
        try container.encode(rawAnimations, forKey: .animations)
        if !effectAnchors.isEmpty {
            try container.encode(effectAnchors, forKey: .effectAnchors)
        }
    }

    public func validateMetadata() throws {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SkinValidationError.invalidField("Skin name must not be empty.")
        }
        guard (8...1024).contains(frameWidth), (8...1024).contains(frameHeight) else {
            throw SkinValidationError.invalidDimensions(width: frameWidth, height: frameHeight)
        }
        guard fps.isFinite, fps > 0, fps <= 120 else {
            throw SkinValidationError.invalidFPS(fps)
        }
        guard animations[.idle] != nil else {
            throw SkinValidationError.missingAnimationState(PetState.idle.rawValue)
        }

        for (state, spec) in animations {
            guard spec.frameCount >= 1 && spec.frameCount <= 256 else {
                throw SkinValidationError.invalidFrameCount(state: state.rawValue, frames: spec.frameCount)
            }
            guard Self.isSafeRelativePNGFilename(spec.file) else {
                throw SkinValidationError.unsafeAssetFilename(state: state.rawValue, filename: spec.file)
            }
        }
    }

    private static func isSafeRelativePNGFilename(_ filename: String) -> Bool {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains(".."),
              !trimmed.contains("\\") else {
            return false
        }
        return trimmed.lowercased().hasSuffix(".png")
    }
}

public enum SkinValidationError: LocalizedError, Equatable, Sendable {
    case missingManifest(String)
    case malformedJSON(String)
    case unsupportedSchemaVersion(Int)
    case missingAnimationState(String)
    case invalidField(String)
    case invalidDimensions(width: Int, height: Int)
    case invalidFPS(Double)
    case invalidFrameCount(state: String, frames: Int)
    case unsafeAssetFilename(state: String, filename: String)
    case missingStripImage(state: String, filename: String)
    case invalidStripImage(state: String, filename: String)
    case stripDimensionMismatch(
        state: String,
        expectedWidth: Int,
        expectedHeight: Int,
        actualWidth: Int,
        actualHeight: Int
    )
    case builtInSkinUnavailable

    public var errorDescription: String? {
        switch self {
        case .missingManifest(let folder):
            return "Missing skin.json in \(folder)."
        case .malformedJSON(let detail):
            return "Malformed skin.json: \(detail)"
        case .unsupportedSchemaVersion(let version):
            return "Unsupported skin schema version \(version)."
        case .missingAnimationState(let state):
            return "Skin manifest is missing required animation state '\(state)'."
        case .invalidField(let message):
            return message
        case .invalidDimensions(let width, let height):
            return "Invalid frame dimensions \(width)x\(height) (expected 8..1024)."
        case .invalidFPS(let fps):
            return "Invalid FPS value \(fps) (expected > 0 and <= 120)."
        case .invalidFrameCount(let state, let frames):
            return "Invalid frame count \(frames) for state '\(state)'."
        case .unsafeAssetFilename(let state, let filename):
            return "Invalid strip filename '\(filename)' for state '\(state)'."
        case .missingStripImage(let state, let filename):
            return "Missing sprite strip '\(filename)' for state '\(state)'."
        case .invalidStripImage(let state, let filename):
            return "Could not decode PNG sprite strip '\(filename)' for state '\(state)'."
        case .stripDimensionMismatch(let state, let ew, let eh, let aw, let ah):
            return "Sprite strip for '\(state)' has size \(aw)x\(ah), expected \(ew)x\(eh)."
        case .builtInSkinUnavailable:
            return "Built-in placeholder skin resources could not be found."
        }
    }
}
