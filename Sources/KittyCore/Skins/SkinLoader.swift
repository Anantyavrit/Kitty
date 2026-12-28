import CoreGraphics
import Foundation
import ImageIO

public struct LoadedAnimation: @unchecked Sendable {
    public let frames: [CGImage]
    public let hitMasks: [AlphaHitMask]

    public init(frames: [CGImage], hitMasks: [AlphaHitMask]) {
        self.frames = frames
        self.hitMasks = hitMasks
    }
}

public struct SkinAnimationResolution: @unchecked Sendable {
    public let requestedState: PetState
    public let resolvedState: PetState
    public let animation: LoadedAnimation
    public let effects: [EffectKind]
    public let usedFallback: Bool

    public init(
        requestedState: PetState,
        resolvedState: PetState,
        animation: LoadedAnimation,
        effects: [EffectKind],
        usedFallback: Bool
    ) {
        self.requestedState = requestedState
        self.resolvedState = resolvedState
        self.animation = animation
        self.effects = effects
        self.usedFallback = usedFallback
    }
}

public struct LoadedSkin: @unchecked Sendable {
    public static let builtInID = "built-in-placeholder"

    public let id: String
    public let manifest: SkinManifest
    public let animations: [PetState: LoadedAnimation]
    public let isBuiltIn: Bool
    public let sourceURL: URL

    public init(
        id: String,
        manifest: SkinManifest,
        animations: [PetState: LoadedAnimation],
        isBuiltIn: Bool,
        sourceURL: URL
    ) {
        self.id = id
        self.manifest = manifest
        self.animations = animations
        self.isBuiltIn = isBuiltIn
        self.sourceURL = sourceURL
    }

    public func animation(for state: PetState) -> LoadedAnimation {
        resolvedAnimation(for: state).animation
    }

    public func resolvedAnimation(for state: PetState) -> SkinAnimationResolution {
        if let exact = animations[state] {
            let declaredEffects = (manifest.animations[state]?.effects ?? [])
                .compactMap { EffectKind(rawValue: $0) }
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: state,
                animation: exact,
                effects: declaredEffects,
                usedFallback: false
            )
        }

        let idleAnim = animations[.idle]!
        switch state {
        case .happy:
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.hearts, .sparkles],
                usedFallback: true
            )
        case .angry:
            if let alertAnim = animations[.alert] {
                return SkinAnimationResolution(
                    requestedState: state,
                    resolvedState: .alert,
                    animation: alertAnim,
                    effects: [.redOutline, .steam, .groundShake],
                    usedFallback: true
                )
            }
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.redOutline, .steam, .groundShake],
                usedFallback: true
            )
        case .dance:
            if let walkAnim = animations[.walk] {
                return SkinAnimationResolution(
                    requestedState: state,
                    resolvedState: .walk,
                    animation: walkAnim,
                    effects: [.rhythmicBob, .headphones, .musicNotes],
                    usedFallback: true
                )
            }
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.rhythmicBob, .headphones, .musicNotes],
                usedFallback: true
            )
        case .chase:
            if let walkAnim = animations[.walk] {
                return SkinAnimationResolution(
                    requestedState: state,
                    resolvedState: .walk,
                    animation: walkAnim,
                    effects: [.speedLines, .dust],
                    usedFallback: true
                )
            }
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.speedLines, .dust],
                usedFallback: true
            )
        case .sleep:
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.closedEyes, .zzz],
                usedFallback: true
            )
        case .alert:
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.alertSymbol],
                usedFallback: true
            )
        case .jump:
            if let walkAnim = animations[.walk] {
                return SkinAnimationResolution(
                    requestedState: state,
                    resolvedState: .walk,
                    animation: walkAnim,
                    effects: [.motionTrail, .dust],
                    usedFallback: true
                )
            }
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.motionTrail, .dust],
                usedFallback: true
            )
        case .work:
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.sparkles],
                usedFallback: true
            )
        case .walk:
            return SkinAnimationResolution(
                requestedState: state,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [.dust],
                usedFallback: true
            )
        case .idle:
            return SkinAnimationResolution(
                requestedState: .idle,
                resolvedState: .idle,
                animation: idleAnim,
                effects: [],
                usedFallback: false
            )
        }
    }

    public func normalizedAnchor(for kind: EffectKind) -> CGPoint {
        guard let point = manifest.effectAnchors[kind.rawValue] else {
            return EffectSystem.defaultAnchor(for: kind)
        }
        let nx = point.x > 1.0 ? (point.x / Double(max(1, manifest.frameWidth))) : point.x
        let ny = point.y > 1.0 ? (point.y / Double(max(1, manifest.frameHeight))) : point.y
        return CGPoint(
            x: min(1.0, max(0.0, nx)),
            y: min(1.0, max(0.0, ny))
        )
    }
}

public struct SkinDescriptor: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let folderURL: URL
    public let isBuiltIn: Bool
    public let validationError: String?

    public init(
        id: String,
        displayName: String,
        folderURL: URL,
        isBuiltIn: Bool,
        validationError: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.folderURL = folderURL
        self.isBuiltIn = isBuiltIn
        self.validationError = validationError
    }
}

public struct SkinLoadResult: @unchecked Sendable {
    public let skin: LoadedSkin
    public let errorMessage: String?
    public let fellBackToPlaceholder: Bool

    public init(skin: LoadedSkin, errorMessage: String?, fellBackToPlaceholder: Bool) {
        self.skin = skin
        self.errorMessage = errorMessage
        self.fellBackToPlaceholder = fellBackToPlaceholder
    }
}

public final class SkinLoader: Sendable {
    public let userSkinsDirectory: URL
    public let builtInSkinDirectory: URL?

    public init(
        userSkinsDirectory: URL = SkinLoader.defaultUserSkinsDirectory(),
        builtInSkinDirectory: URL? = SkinLoader.defaultBuiltInSkinDirectory()
    ) {
        self.userSkinsDirectory = userSkinsDirectory
        self.builtInSkinDirectory = builtInSkinDirectory
    }

    public static func defaultUserSkinsDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Kitty", isDirectory: true)
            .appendingPathComponent("Skins", isDirectory: true)
    }

    public static func defaultBuiltInSkinDirectory() -> URL? {
        if let envPath = ProcessInfo.processInfo.environment["KITTY_BUILTIN_SKIN_DIR"] {
            let envURL = URL(fileURLWithPath: envPath, isDirectory: true)
            if FileManager.default.fileExists(atPath: envURL.appendingPathComponent("skin.json").path) {
                return envURL
            }
        }
        if let mainBundleURL = Bundle.main.resourceURL?.appendingPathComponent("PlaceholderSkin", isDirectory: true),
           FileManager.default.fileExists(atPath: mainBundleURL.appendingPathComponent("skin.json").path) {
            return mainBundleURL
        }
        if let frameworkBundleURL = Bundle(for: SkinLoader.self).resourceURL?.appendingPathComponent("PlaceholderSkin", isDirectory: true),
           FileManager.default.fileExists(atPath: frameworkBundleURL.appendingPathComponent("skin.json").path) {
            return frameworkBundleURL
        }
        #if SWIFT_PACKAGE
        if let moduleURL = Bundle.module.url(forResource: "PlaceholderSkin", withExtension: nil),
           FileManager.default.fileExists(atPath: moduleURL.appendingPathComponent("skin.json").path) {
            return moduleURL
        }
        #endif
        return nil
    }

    public func ensureUserSkinsDirectoryExists() throws {
        try FileManager.default.createDirectory(at: userSkinsDirectory, withIntermediateDirectories: true)
    }

    public func loadBuiltInPlaceholderSkin() throws -> LoadedSkin {
        guard let dir = builtInSkinDirectory else {
            throw SkinValidationError.builtInSkinUnavailable
        }
        return try loadSkin(at: dir, id: LoadedSkin.builtInID, isBuiltIn: true)
    }

    public func loadSelectedSkinOrFallback(preferredSkinID: String?) throws -> SkinLoadResult {
        if let preferredSkinID,
           preferredSkinID != LoadedSkin.builtInID {
            let candidateURL = userSkinsDirectory.appendingPathComponent(preferredSkinID, isDirectory: true)
            do {
                let skin = try loadSkin(at: candidateURL, id: preferredSkinID, isBuiltIn: false)
                return SkinLoadResult(skin: skin, errorMessage: nil, fellBackToPlaceholder: false)
            } catch {
                let fallback = try loadBuiltInPlaceholderSkin()
                let message = "Failed to load skin '\(preferredSkinID)': \(error.localizedDescription) Fell back to built-in placeholder skin."
                return SkinLoadResult(skin: fallback, errorMessage: message, fellBackToPlaceholder: true)
            }
        }

        let builtIn = try loadBuiltInPlaceholderSkin()
        return SkinLoadResult(skin: builtIn, errorMessage: nil, fellBackToPlaceholder: false)
    }

    public func discoverAvailableSkins() -> [SkinDescriptor] {
        var results: [SkinDescriptor] = []
        if let builtInURL = builtInSkinDirectory {
            let name = (try? decodeManifest(at: builtInURL).name) ?? "Classic Kitty (Built-in)"
            results.append(SkinDescriptor(
                id: LoadedSkin.builtInID,
                displayName: name,
                folderURL: builtInURL,
                isBuiltIn: true
            ))
        }

        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: userSkinsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return results
        }

        let sorted = entries.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
        for entry in sorted {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let id = entry.lastPathComponent
            do {
                let manifest = try decodeManifest(at: entry)
                try manifest.validateMetadata()
                results.append(SkinDescriptor(
                    id: id,
                    displayName: manifest.name,
                    folderURL: entry,
                    isBuiltIn: false
                ))
            } catch {
                results.append(SkinDescriptor(
                    id: id,
                    displayName: id,
                    folderURL: entry,
                    isBuiltIn: false,
                    validationError: error.localizedDescription
                ))
            }
        }

        return results
    }

    public func decodeManifest(at folderURL: URL) throws -> SkinManifest {
        let manifestURL = folderURL.appendingPathComponent("skin.json", isDirectory: false)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw SkinValidationError.missingManifest(folderURL.lastPathComponent)
        }

        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
        } catch {
            throw SkinValidationError.malformedJSON(error.localizedDescription)
        }

        do {
            return try JSONDecoder().decode(SkinManifest.self, from: data)
        } catch let validationError as SkinValidationError {
            throw validationError
        } catch {
            throw SkinValidationError.malformedJSON(error.localizedDescription)
        }
    }

    public func loadSkin(at folderURL: URL, id: String, isBuiltIn: Bool) throws -> LoadedSkin {
        let manifest = try decodeManifest(at: folderURL)
        try manifest.validateMetadata()

        var loadedAnimations: [PetState: LoadedAnimation] = [:]
        let standardizedFolder = folderURL.standardizedFileURL

        for state in PetState.allCases {
            guard let spec = manifest.animations[state] else { continue }

            let stripURL = folderURL.appendingPathComponent(spec.file, isDirectory: false).standardizedFileURL
            guard stripURL.path.hasPrefix(standardizedFolder.path + "/") else {
                throw SkinValidationError.unsafeAssetFilename(state: state.rawValue, filename: spec.file)
            }
            guard FileManager.default.fileExists(atPath: stripURL.path) else {
                throw SkinValidationError.missingStripImage(state: state.rawValue, filename: spec.file)
            }

            guard let source = CGImageSourceCreateWithURL(stripURL as CFURL, nil),
                  let stripImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw SkinValidationError.invalidStripImage(state: state.rawValue, filename: spec.file)
            }

            let expectedWidth = manifest.frameWidth * spec.frameCount
            let expectedHeight = manifest.frameHeight
            guard stripImage.width == expectedWidth, stripImage.height == expectedHeight else {
                throw SkinValidationError.stripDimensionMismatch(
                    state: state.rawValue,
                    expectedWidth: expectedWidth,
                    expectedHeight: expectedHeight,
                    actualWidth: stripImage.width,
                    actualHeight: stripImage.height
                )
            }

            var frames: [CGImage] = []
            var masks: [AlphaHitMask] = []
            frames.reserveCapacity(spec.frameCount)
            masks.reserveCapacity(spec.frameCount)

            for index in 0..<spec.frameCount {
                let cropRect = CGRect(
                    x: index * manifest.frameWidth,
                    y: 0,
                    width: manifest.frameWidth,
                    height: manifest.frameHeight
                )
                guard let frameImage = stripImage.cropping(to: cropRect) else {
                    throw SkinValidationError.invalidStripImage(state: state.rawValue, filename: spec.file)
                }
                let mask = AlphaHitMask(cgImage: frameImage) ?? AlphaHitMask(
                    width: manifest.frameWidth,
                    height: manifest.frameHeight,
                    opaquePixels: [Bool](repeating: true, count: manifest.frameWidth * manifest.frameHeight)
                )
                frames.append(frameImage)
                masks.append(mask)
            }

            loadedAnimations[state] = LoadedAnimation(frames: frames, hitMasks: masks)
        }

        guard loadedAnimations[.idle] != nil else {
            throw SkinValidationError.missingAnimationState(PetState.idle.rawValue)
        }

        return LoadedSkin(
            id: id,
            manifest: manifest,
            animations: loadedAnimations,
            isBuiltIn: isBuiltIn,
            sourceURL: folderURL
        )
    }
}
