import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import KittyCore

@Suite("Phase 1 Skin Validation and Loading")
struct SkinLoaderTests {
    @Test("Built-in placeholder skin loads all ten states")
    func builtInSkinLoadsAllStates() throws {
        let loader = SkinLoader()
        let skin = try loader.loadBuiltInPlaceholderSkin()

        #expect(skin.isBuiltIn)
        #expect(skin.manifest.frameWidth == 32)
        #expect(skin.manifest.frameHeight == 32)
        #expect(skin.manifest.filter == .nearest)
        #expect(skin.manifest.fps == 7)

        for state in PetState.allCases {
            let anim = skin.animations[state]
            #expect(anim != nil, "Missing animation for state \(state.rawValue)")
            if let anim {
                #expect(!anim.frames.isEmpty)
                #expect(anim.frames.count == anim.hitMasks.count)
                #expect(anim.frames.first?.width == 32)
                #expect(anim.frames.first?.height == 32)
            }
        }
    }

    @Test("Malformed skin JSON triggers fallback to placeholder skin")
    func malformedJSONFallsBack() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let badSkinDir = tempRoot.appendingPathComponent("BrokenSkin", isDirectory: true)
        try FileManager.default.createDirectory(at: badSkinDir, withIntermediateDirectories: true)
        try "{ not valid json".write(
            to: badSkinDir.appendingPathComponent("skin.json"),
            atomically: true,
            encoding: .utf8
        )

        let loader = SkinLoader(userSkinsDirectory: tempRoot)
        let result = try loader.loadSelectedSkinOrFallback(preferredSkinID: "BrokenSkin")

        #expect(result.fellBackToPlaceholder)
        #expect(result.skin.isBuiltIn)
        #expect(result.errorMessage != nil)
    }

    @Test("Missing required idle animation fails skin validation")
    func missingIdleStateFailsValidation() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let incompleteDir = tempRoot.appendingPathComponent("IncompleteSkin", isDirectory: true)
        try FileManager.default.createDirectory(at: incompleteDir, withIntermediateDirectories: true)

        let partialJSON = """
        {
          "schemaVersion": 2,
          "name": "NoIdle",
          "frameWidth": 32,
          "frameHeight": 32,
          "fps": 6,
          "filter": "nearest",
          "animations": {
            "walk": { "file": "walk.png", "frameCount": 1 }
          }
        }
        """
        try partialJSON.write(
            to: incompleteDir.appendingPathComponent("skin.json"),
            atomically: true,
            encoding: .utf8
        )

        let loader = SkinLoader(userSkinsDirectory: tempRoot)
        let result = try loader.loadSelectedSkinOrFallback(preferredSkinID: "IncompleteSkin")
        #expect(result.fellBackToPlaceholder)
        #expect(result.errorMessage?.contains("missing required animation state 'idle'") == true)
    }

    @Test("Unsafe path traversal in strip filename is rejected")
    func pathTraversalRejected() throws {
        var anims: [PetState: SkinAnimationSpec] = [:]
        for state in PetState.allCases {
            anims[state] = SkinAnimationSpec(file: "\(state.rawValue).png", frames: 1)
        }
        anims[.idle] = SkinAnimationSpec(file: "../secret.png", frames: 1)

        let manifest = SkinManifest(
            name: "Unsafe",
            frameWidth: 32,
            frameHeight: 32,
            fps: 6,
            filter: .nearest,
            animations: anims
        )

        #expect(throws: SkinValidationError.unsafeAssetFilename(state: "idle", filename: "../secret.png")) {
            try manifest.validateMetadata()
        }
    }

    @Test("Legacy skin manifest without schemaVersion migrates to current schema")
    func legacyManifestMigrates() throws {
        var animsDict: [String: [String: Any]] = [:]
        for state in PetState.allCases {
            animsDict[state.rawValue] = ["file": "\(state.rawValue).png", "frames": 2]
        }
        let rawObj: [String: Any] = [
            "name": "Legacy Kitty",
            "frameWidth": 32,
            "frameHeight": 32,
            "fps": 8,
            "filter": "linear",
            "animations": animsDict
        ]
        let data = try JSONSerialization.data(withJSONObject: rawObj)
        let decoded = try JSONDecoder().decode(SkinManifest.self, from: data)
        #expect(decoded.schemaVersion == SkinManifest.currentSchemaVersion)
        #expect(decoded.filter == .linear)
        try decoded.validateMetadata()
    }

    @Test("Unsupported future schema version is rejected")
    func futureSchemaVersionRejected() throws {
        var animsDict: [String: [String: Any]] = [:]
        for state in PetState.allCases {
            animsDict[state.rawValue] = ["file": "\(state.rawValue).png", "frames": 1]
        }
        let rawObj: [String: Any] = [
            "schemaVersion": 99,
            "name": "Future Kitty",
            "frameWidth": 32,
            "frameHeight": 32,
            "fps": 6,
            "filter": "nearest",
            "animations": animsDict
        ]
        let data = try JSONSerialization.data(withJSONObject: rawObj)

        #expect(throws: SkinValidationError.unsupportedSchemaVersion(99)) {
            _ = try JSONDecoder().decode(SkinManifest.self, from: data)
        }
    }

    @Test("Strip dimension mismatch fails loading and falls back")
    func stripDimensionMismatchFallsBack() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let builtIn = SkinLoader.defaultBuiltInSkinDirectory()!
        let badDir = tempRoot.appendingPathComponent("WrongSizeSkin", isDirectory: true)
        try FileManager.default.copyItem(at: builtIn, to: badDir)

        // Override manifest to claim 10 frames for idle.png (which only has 6 frames = 192px wide)
        let manifestURL = badDir.appendingPathComponent("skin.json")
        var manifest = try JSONDecoder().decode(SkinManifest.self, from: Data(contentsOf: manifestURL))
        var anims = manifest.animations
        anims[.idle] = SkinAnimationSpec(file: "idle.png", frames: 10)
        manifest = SkinManifest(
            name: "WrongSize",
            frameWidth: manifest.frameWidth,
            frameHeight: manifest.frameHeight,
            fps: manifest.fps,
            filter: manifest.filter,
            animations: anims
        )
        try JSONEncoder().encode(manifest).write(to: manifestURL)

        let loader = SkinLoader(userSkinsDirectory: tempRoot)
        let result = try loader.loadSelectedSkinOrFallback(preferredSkinID: "WrongSizeSkin")
        #expect(result.fellBackToPlaceholder)
        #expect(result.errorMessage?.contains("expected 320x32") == true)
    }
}

@Suite("Phase 1 Alpha Hit Mask")
struct AlphaHitMaskTests {
    @Test("Transparent corners pass through while opaque center accepts hits")
    func placeholderHitMaskAccuracy() throws {
        let loader = SkinLoader()
        let skin = try loader.loadBuiltInPlaceholderSkin()
        let mask = try #require(skin.animations[.idle]?.hitMasks.first)

        let viewSize = CGSize(width: 96, height: 96)
        // Top-left corner (AppKit y near 95) should be transparent.
        #expect(!mask.hitTest(pointInView: CGPoint(x: 2, y: 94), viewSize: viewSize, tolerancePixels: 1))
        // Bottom-left corner should be transparent.
        #expect(!mask.hitTest(pointInView: CGPoint(x: 2, y: 2), viewSize: viewSize, tolerancePixels: 1))
        // Center of kitty body/head should be opaque.
        #expect(mask.hitTest(pointInView: CGPoint(x: 48, y: 42), viewSize: viewSize, tolerancePixels: 1))
    }

    @Test("Out-of-bounds point always returns false")
    func outOfBoundsReturnsFalse() {
        let mask = AlphaHitMask(width: 4, height: 4, opaquePixels: [Bool](repeating: true, count: 16))
        #expect(!mask.hitTest(pointInView: CGPoint(x: -1, y: 10), viewSize: CGSize(width: 40, height: 40)))
        #expect(!mask.hitTest(pointInView: CGPoint(x: 40, y: 10), viewSize: CGSize(width: 40, height: 40)))
    }
}

@Suite("Phase 1 Window Placement and Screen Handling")
struct WindowPlacementTests {
    let primary = ScreenDescriptor(
        displayID: 1,
        localizedName: "Built-in Retina Display",
        visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 805),
        isMain: true
    )
    let secondary = ScreenDescriptor(
        displayID: 2,
        localizedName: "Studio Display",
        visibleFrame: CGRect(x: 1440, y: 0, width: 2560, height: 1415),
        isMain: false
    )

    @Test("Default placement sits inside main screen visibleFrame")
    func defaultPlacementInsideMainScreen() {
        let petSize = CGSize(width: 96, height: 96)
        let resolved = WindowPlacementCalculator.resolveOrigin(
            for: nil,
            petSize: petSize,
            screens: [primary, secondary]
        )
        #expect(resolved.screen?.displayID == 1)
        let frame = CGRect(origin: resolved.origin, size: petSize)
        #expect(primary.visibleFrame.contains(frame))
    }

    @Test("Removing external monitor gracefully moves Kitty back to main screen")
    func screenRemovalFallsBackToMain() {
        let petSize = CGSize(width: 96, height: 96)
        let savedOnExternal = WindowPlacement(
            displayID: 2,
            screenName: "Studio Display",
            normalizedX: 0.8,
            normalizedY: 0.6
        )

        let resolved = WindowPlacementCalculator.resolveOrigin(
            for: savedOnExternal,
            petSize: petSize,
            screens: [primary]
        )
        #expect(resolved.screen?.displayID == 1)
        let frame = CGRect(origin: resolved.origin, size: petSize)
        #expect(primary.visibleFrame.contains(frame))
    }

    @Test("Display ID change matches by screen name")
    func displayIDChangeMatchesScreenName() {
        let petSize = CGSize(width: 96, height: 96)
        let renamedIDSecondary = ScreenDescriptor(
            displayID: 99,
            localizedName: "Studio Display",
            visibleFrame: secondary.visibleFrame,
            isMain: false
        )
        let saved = WindowPlacement(
            displayID: 2,
            screenName: "Studio Display",
            normalizedX: 0.5,
            normalizedY: 0.5
        )
        let resolved = WindowPlacementCalculator.resolveOrigin(
            for: saved,
            petSize: petSize,
            screens: [primary, renamedIDSecondary]
        )
        #expect(resolved.screen?.displayID == 99)
    }

    @Test("Clamping prevents dragging Kitty off-screen")
    func clampingKeepsPetVisible() {
        let petSize = CGSize(width: 96, height: 96)
        let clamped = WindowPlacementCalculator.clampOrigin(
            CGPoint(x: -500, y: -500),
            petSize: petSize,
            screens: [primary]
        )
        let frame = CGRect(origin: clamped.origin, size: petSize)
        #expect(primary.visibleFrame.contains(frame))
    }
}

@Suite("Phase 1 Panel, Animator, and Preferences")
struct Phase1PanelAndAnimatorTests {
    @Test("PetPanel is borderless, transparent, floating, non-activating, and joins all Spaces")
    @MainActor
    func panelConfiguration() {
        let panel = PetPanel(contentRect: NSRect(x: 100, y: 100, width: 96, height: 96))
        #expect(!panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(!panel.isOpaque)
        #expect(panel.backgroundColor == .clear)
        #expect(!panel.hasShadow)
        #expect(panel.level == .floating)
        #expect(panel.styleMask.contains(.borderless))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        panel.close()
    }

    @Test("SpriteAnimator advances idle frames and stops cleanly")
    @MainActor
    func animatorIdleProgression() throws {
        let skin = try SkinLoader().loadBuiltInPlaceholderSkin()
        let animator = SpriteAnimator(skin: skin, initialState: .idle, targetDisplaySize: 160.0)

        #expect(animator.state == .idle)
        #expect(animator.currentFrameIndex == 0)
        #expect(animator.displaySize == CGSize(width: 160, height: 160))

        animator.start()
        #expect(animator.isRunning)

        let expectedCount = skin.animation(for: .idle).frames.count
        for step in 1...expectedCount {
            animator.advanceFrame()
            #expect(animator.currentFrameIndex == (step % expectedCount))
        }

        animator.stop()
        #expect(!animator.isRunning)
    }

    @Test("LocalPreferencesStore saves, loads, and migrates v1 scale to v2 display size")
    @MainActor
    func preferencesPersistenceAndMigration() throws {
        let suiteName = "dev.kitty.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LocalPreferencesStore(userDefaults: defaults)
        var prefs = store.load()
        #expect(prefs.selectedSkinID == LoadedSkin.builtInID)
        #expect(prefs.petDisplaySize == 160.0)

        prefs.petDisplaySize = 192.0
        prefs.isPetHidden = true
        store.save(prefs)

        let reloaded = store.load()
        #expect(reloaded.petDisplaySize == 192.0)
        #expect(reloaded.isPetHidden)

        // Verify v1 legacy JSON migration.
        let legacyJSON = """
        {"schemaVersion":1,"selectedSkinID":"built-in-placeholder","displayScale":4.0,"isPetHidden":false}
        """.data(using: .utf8)!
        defaults.set(legacyJSON, forKey: "dev.kitty.localPreferences.v1")
        let migrated = store.load()
        #expect(migrated.schemaVersion == KittyPreferences.currentSchemaVersion)
        #expect(migrated.petDisplaySize == 128.0)
        #expect(!migrated.isFollowModeEnabled)
    }

    @Test("CustomImageSkinImporter converts a local image into a valid 10-state skin")
    func customImageSkinImport() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let skinsDir = tempRoot.appendingPathComponent("Skins", isDirectory: true)
        let loader = SkinLoader(userSkinsDirectory: skinsDir)
        let importer = CustomImageSkinImporter(skinLoader: loader)

        // Use one of the bundled PNGs as a valid local test image (192x32 -> aspect preserved).
        let builtInIdleURL = try #require(SkinLoader.defaultBuiltInSkinDirectory())
            .appendingPathComponent("idle.png")
        let descriptor = try importer.importImage(from: builtInIdleURL, customName: "My Custom Cat")

        #expect(descriptor.displayName == "My Custom Cat")
        #expect(!descriptor.isBuiltIn)

        let loaded = try loader.loadSkin(at: descriptor.folderURL, id: descriptor.id, isBuiltIn: false)
        #expect(loaded.animations[.idle]?.frames.count == 6)
        #expect(loaded.animations[.sleep]?.frames.count == 6)
        for state in PetState.allCases {
            #expect(loaded.resolvedAnimation(for: state).animation.frames.isEmpty == false)
        }
    }

    @Test("CustomImageSkinImporter removes uniform outer background while preserving white interior inside outline")
    func customImageUniformBackgroundRemoval() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("KittyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Build an opaque 64x64 image: white background, black hollow square outline, white interior.
        let w = 64, h = 64
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        for y in 16..<48 {
            for x in 16..<48 {
                let isBorder = (x == 16 || x == 47 || y == 16 || y == 47)
                if isBorder {
                    let i = (y * w + x) * 4
                    pixels[i] = 0
                    pixels[i + 1] = 0
                    pixels[i + 2] = 0
                    pixels[i + 3] = 255
                }
            }
        }
        let ctx = try #require(CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        let cgImage = try #require(ctx.makeImage())
        let imgURL = tempRoot.appendingPathComponent("opaque-kitty.png")
        let dest = try #require(CGImageDestinationCreateWithURL(imgURL as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        #expect(CGImageDestinationFinalize(dest))

        let loader = SkinLoader(userSkinsDirectory: tempRoot.appendingPathComponent("Skins"))
        let importer = CustomImageSkinImporter(skinLoader: loader)
        let desc = try importer.importImage(from: imgURL, customName: "MooTest")
        let loaded = try loader.loadSkin(at: desc.folderURL, id: desc.id, isBuiltIn: false)
        let mask = try #require(loaded.animations[.idle]?.hitMasks.first)

        let viewSize = CGSize(width: 100, height: 100)
        // Outer corner must be transparent (removed white background).
        #expect(!mask.hitTest(pointInView: CGPoint(x: 2, y: 98), viewSize: viewSize, tolerancePixels: 0))
        // White center inside black outline must remain opaque.
        #expect(mask.hitTest(pointInView: CGPoint(x: 50, y: 50), viewSize: viewSize, tolerancePixels: 0))
    }
}
