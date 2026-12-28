import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum CustomImageImportError: LocalizedError, Equatable, Sendable {
    case unreadableImage(String)
    case imageTooSmall(width: Int, height: Int)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .unreadableImage(let name):
            return "Could not decode '\(name)' as a supported image."
        case .imageTooSmall(let width, let height):
            return "Image is too small (\(width)×\(height)). Minimum size is 8×8 pixels."
        case .encodingFailed:
            return "Failed to save the converted custom skin PNG strip."
        }
    }
}

public final class CustomImageSkinImporter: Sendable {
    private let skinLoader: SkinLoader

    public init(skinLoader: SkinLoader = SkinLoader()) {
        self.skinLoader = skinLoader
    }

    public func importImage(
        from imageURL: URL,
        customName: String? = nil,
        removeUniformBackground: Bool = true
    ) throws -> SkinDescriptor {
        try skinLoader.ensureUserSkinsDirectoryExists()

        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil) else {
            throw CustomImageImportError.unreadableImage(imageURL.lastPathComponent)
        }
        let frameCountInSource = max(1, CGImageSourceGetCount(source))
        guard let rawImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CustomImageImportError.unreadableImage(imageURL.lastPathComponent)
        }

        let srcW = rawImage.width
        let srcH = rawImage.height
        guard srcW >= 8, srcH >= 8 else {
            throw CustomImageImportError.imageTooSmall(width: srcW, height: srcH)
        }

        let preparedBase = try prepareSpriteImageAndCrop(
            from: rawImage,
            removeUniformBackground: removeUniformBackground
        )
        let processedSprite = preparedBase.image

        var animatedSourceSprites: [CGImage] = []
        if frameCountInSource > 1 {
            let maxFrames = min(12, frameCountInSource)
            for idx in 0..<maxFrames {
                if idx == 0 {
                    animatedSourceSprites.append(processedSprite)
                } else if let frameImg = CGImageSourceCreateImageAtIndex(source, idx, nil) {
                    let cleaned = (try? prepareSpriteImageAndCrop(
                        from: frameImg,
                        removeUniformBackground: removeUniformBackground,
                        forcedCropRect: preparedBase.cropRect
                    ).image) ?? processedSprite
                    animatedSourceSprites.append(cleaned)
                }
            }
        }

        let spriteW = processedSprite.width
        let spriteH = processedSprite.height
        let maxDimension = 256.0
        let scaleFactor = min(1.0, (maxDimension * 0.84) / Double(max(spriteW, spriteH)))
        let innerW = max(8, Int((Double(spriteW) * scaleFactor).rounded()))
        let innerH = max(8, Int((Double(spriteH) * scaleFactor).rounded()))
        let padX = max(6, Int((Double(innerW) * 0.10).rounded()))
        let padY = max(8, Int((Double(innerH) * 0.14).rounded()))
        let frameWidth = innerW + padX * 2
        let frameHeight = innerH + padY * 2

        let filter: SkinFilter = max(spriteW, spriteH) <= 64 ? .nearest : .linear
        let interpolation: CGInterpolationQuality = filter == .nearest ? .none : .high

        let rawBaseName = customName ?? imageURL.deletingPathExtension().lastPathComponent
        let displayName = rawBaseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Custom Kitty"
            : rawBaseName
        let folderID = uniqueFolderName(base: sanitizeFolderName(displayName))
        let targetDir = skinLoader.userSkinsDirectory.appendingPathComponent(folderID, isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let frameSize = (width: frameWidth, height: frameHeight)
        let innerSize = CGSize(width: innerW, height: innerH)

        // Variant face/prop sprites derived cleanly from the base sprite
        let sleepingSprite = applyFaceExpression(to: processedSprite, expression: .sleepClosedEyes)
        let happySprite = applyFaceExpression(to: processedSprite, expression: .happyCrescentEyes)
        let angrySprite = applyFaceExpression(to: processedSprite, expression: .angryBrows)
        let workSprite = applyWorkDeskOverlay(to: processedSprite)
        let workBlinkSprite = applyWorkDeskOverlay(to: sleepingSprite)

        let baseParts = buildArticulatedParts(from: processedSprite)
        let blinkParts = buildArticulatedParts(from: sleepingSprite)
        let happyParts = buildArticulatedParts(from: happySprite)
        let angryParts = buildArticulatedParts(from: angrySprite)
        let workParts = buildArticulatedParts(from: workSprite)
        let workBlinkParts = buildArticulatedParts(from: workBlinkSprite)

        // 1. idle.png (8 frames: gentle breathing + natural head nod/tilt + blink + planted feet)
        try writePNG(makeArticulatedStrip(
            parts: baseParts,
            blinkParts: blinkParts,
            sourceFrames: animatedSourceSprites,
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDY: 0, headAngleDeg: 0.0, torsoScaleX: 1.00, torsoScaleY: 1.00),
                ArticulatedKeyframe(headDY: 2, headAngleDeg: -1.8, torsoScaleX: 0.985, torsoScaleY: 1.025),
                ArticulatedKeyframe(headDY: 3, headAngleDeg: -2.5, torsoScaleX: 0.98, torsoScaleY: 1.035),
                ArticulatedKeyframe(headDY: 1, headAngleDeg: 0.5, torsoScaleX: 1.01, torsoScaleY: 0.99),
                ArticulatedKeyframe(headDY: 0, headAngleDeg: 2.2, torsoScaleX: 1.025, torsoScaleY: 0.97, useBlinkEyes: true),
                ArticulatedKeyframe(headDY: 0, headAngleDeg: 2.0, torsoScaleX: 1.02, torsoScaleY: 0.975, useBlinkEyes: true),
                ArticulatedKeyframe(headDY: 2, headAngleDeg: 1.0, torsoScaleX: 1.00, torsoScaleY: 1.01),
                ArticulatedKeyframe(headDY: 1, headAngleDeg: 0.0, torsoScaleX: 1.00, torsoScaleY: 1.00)
            ]
        ), to: targetDir.appendingPathComponent("idle.png", isDirectory: false))

        // 2. walk.png (6 frames: alternating left/right paw steps + torso bounce + head bob)
        try writePNG(makeArticulatedStrip(
            parts: baseParts,
            blinkParts: blinkParts,
            sourceFrames: animatedSourceSprites,
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDX: 1, headDY: 1, headAngleDeg: 2.5, torsoScaleX: 1.02, torsoScaleY: 0.98, leftFootDX: 5, leftFootDY: 7, rightFootDX: -3, rightFootDY: 0, wholeDY: 1),
                ArticulatedKeyframe(headDX: 2, headDY: 5, headAngleDeg: 4.0, torsoScaleX: 0.98, torsoScaleY: 1.03, leftFootDX: 7, leftFootDY: 3, rightFootDX: -5, rightFootDY: 0, wholeDY: 5),
                ArticulatedKeyframe(headDX: 1, headDY: 2, headAngleDeg: 1.0, torsoScaleX: 1.02, torsoScaleY: 0.98, leftFootDX: 2, leftFootDY: 0, rightFootDX: -1, rightFootDY: 3, wholeDY: 2),
                ArticulatedKeyframe(headDX: 1, headDY: 1, headAngleDeg: -2.0, torsoScaleX: 1.02, torsoScaleY: 0.98, leftFootDX: -3, leftFootDY: 0, rightFootDX: 5, rightFootDY: 7, wholeDY: 1),
                ArticulatedKeyframe(headDX: 2, headDY: 5, headAngleDeg: -3.5, torsoScaleX: 0.98, torsoScaleY: 1.03, leftFootDX: -5, leftFootDY: 0, rightFootDX: 7, rightFootDY: 3, wholeDY: 5),
                ArticulatedKeyframe(headDX: 0, headDY: 2, headAngleDeg: 0.0, torsoScaleX: 1.01, torsoScaleY: 0.99, leftFootDX: -1, leftFootDY: 3, rightFootDX: 2, rightFootDY: 0, wholeDY: 2)
            ]
        ), to: targetDir.appendingPathComponent("walk.png", isDirectory: false))

        // 3. chase.png (8 frames: crouched forward lean + fast alternating strides)
        try writePNG(makeArticulatedStrip(
            parts: baseParts,
            blinkParts: blinkParts,
            sourceFrames: animatedSourceSprites,
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDX: 4, headDY: -1, headAngleDeg: 6.5, torsoScaleX: 1.07, torsoScaleY: 0.90, leftFootDX: 8, leftFootDY: 9, rightFootDX: -6, rightFootDY: 0, wholeDY: 0, wholeAngleDeg: 4.5),
                ArticulatedKeyframe(headDX: 5, headDY: 5, headAngleDeg: 8.5, torsoScaleX: 1.04, torsoScaleY: 0.94, leftFootDX: 10, leftFootDY: 5, rightFootDX: -8, rightFootDY: 3, wholeDY: 7, wholeAngleDeg: 6.5),
                ArticulatedKeyframe(headDX: 4, headDY: 7, headAngleDeg: 9.0, torsoScaleX: 1.02, torsoScaleY: 0.96, leftFootDX: 5, leftFootDY: 0, rightFootDX: 3, rightFootDY: 8, wholeDY: 8, wholeAngleDeg: 7.0),
                ArticulatedKeyframe(headDX: 3, headDY: 0, headAngleDeg: 5.5, torsoScaleX: 1.08, torsoScaleY: 0.89, leftFootDX: -5, leftFootDY: 0, rightFootDX: 8, rightFootDY: 9, wholeDY: 1, wholeAngleDeg: 4.5),
                ArticulatedKeyframe(headDX: 4, headDY: -1, headAngleDeg: 6.5, torsoScaleX: 1.07, torsoScaleY: 0.90, leftFootDX: -7, leftFootDY: 2, rightFootDX: 9, rightFootDY: 6, wholeDY: 0, wholeAngleDeg: 5.0),
                ArticulatedKeyframe(headDX: 5, headDY: 6, headAngleDeg: 8.5, torsoScaleX: 1.03, torsoScaleY: 0.95, leftFootDX: 3, leftFootDY: 8, rightFootDX: -5, rightFootDY: 2, wholeDY: 7, wholeAngleDeg: 7.0),
                ArticulatedKeyframe(headDX: 4, headDY: 7, headAngleDeg: 9.0, torsoScaleX: 1.02, torsoScaleY: 0.96, leftFootDX: 8, leftFootDY: 4, rightFootDX: -7, rightFootDY: 0, wholeDY: 8, wholeAngleDeg: 7.0),
                ArticulatedKeyframe(headDX: 3, headDY: 1, headAngleDeg: 5.5, torsoScaleX: 1.07, torsoScaleY: 0.90, leftFootDX: 2, leftFootDY: 0, rightFootDX: 2, rightFootDY: 3, wholeDY: 1, wholeAngleDeg: 4.0)
            ]
        ), to: targetDir.appendingPathComponent("chase.png", isDirectory: false))

        // 4. jump.png (8 frames: crouch anticipation -> stretched airborne leap -> landing squash)
        try writePNG(makeArticulatedStrip(
            parts: baseParts,
            blinkParts: blinkParts,
            sourceFrames: animatedSourceSprites,
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDY: -4, headAngleDeg: -2.0, torsoScaleX: 1.08, torsoScaleY: 0.88, leftFootDY: -2, rightFootDY: -2, wholeScaleX: 1.06, wholeScaleY: 0.90, wholeDY: -2),
                ArticulatedKeyframe(headDY: -6, headAngleDeg: -3.5, torsoScaleX: 1.12, torsoScaleY: 0.84, leftFootDY: -3, rightFootDY: -3, wholeScaleX: 1.10, wholeScaleY: 0.86, wholeDY: -3),
                ArticulatedKeyframe(headDY: 6, headAngleDeg: 3.0, torsoScaleX: 0.93, torsoScaleY: 1.08, leftFootDX: -3, leftFootDY: 4, rightFootDX: 3, rightFootDY: 6, wholeScaleX: 0.94, wholeScaleY: 1.07, wholeDY: 11),
                ArticulatedKeyframe(headDY: 7, headAngleDeg: 1.0, torsoScaleX: 0.94, torsoScaleY: 1.07, leftFootDX: -4, leftFootDY: 5, rightFootDX: 4, rightFootDY: 5, wholeScaleX: 0.95, wholeScaleY: 1.06, wholeDY: 18),
                ArticulatedKeyframe(headDY: 6, headAngleDeg: -2.0, torsoScaleX: 0.96, torsoScaleY: 1.05, leftFootDX: -3, leftFootDY: 3, rightFootDX: 3, rightFootDY: 4, wholeScaleX: 0.96, wholeScaleY: 1.05, wholeDY: 17),
                ArticulatedKeyframe(headDY: 3, headAngleDeg: 2.0, torsoScaleX: 0.96, torsoScaleY: 1.04, leftFootDY: 1, rightFootDY: 2, wholeScaleX: 0.96, wholeScaleY: 1.04, wholeDY: 8),
                ArticulatedKeyframe(headDY: -5, headAngleDeg: 0.0, torsoScaleX: 1.10, torsoScaleY: 0.87, leftFootDY: -2, rightFootDY: -2, wholeScaleX: 1.09, wholeScaleY: 0.88, wholeDY: -2),
                ArticulatedKeyframe(headDY: 0, headAngleDeg: 0.0, torsoScaleX: 1.02, torsoScaleY: 0.98, wholeScaleX: 1.02, wholeScaleY: 0.98, wholeDY: 0)
            ]
        ), to: targetDir.appendingPathComponent("jump.png", isDirectory: false))

        // 5. sleep.png (6 frames: closed eyes + lowered chest breathing + subtle ear/head tilt)
        try writePNG(makeArticulatedStrip(
            parts: blinkParts,
            blinkParts: blinkParts,
            sourceFrames: [],
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDY: -4, headAngleDeg: -2.0, torsoScaleX: 1.03, torsoScaleY: 0.92, wholeDY: -2),
                ArticulatedKeyframe(headDY: -3, headAngleDeg: -3.0, torsoScaleX: 1.05, torsoScaleY: 0.90, wholeDY: -2),
                ArticulatedKeyframe(headDY: -2, headAngleDeg: -1.5, torsoScaleX: 1.02, torsoScaleY: 0.94, wholeDY: -1),
                ArticulatedKeyframe(headDY: -2, headAngleDeg: 0.5, torsoScaleX: 1.00, torsoScaleY: 0.95, wholeDY: -1),
                ArticulatedKeyframe(headDY: -3, headAngleDeg: -1.0, torsoScaleX: 1.02, torsoScaleY: 0.93, wholeDY: -2),
                ArticulatedKeyframe(headDY: -4, headAngleDeg: -2.0, torsoScaleX: 1.03, torsoScaleY: 0.92, wholeDY: -2)
            ]
        ), to: targetDir.appendingPathComponent("sleep.png", isDirectory: false))

        // 6. work.png (6 frames: desk/laptop prop + focused head nod + alternating paw taps + blink)
        try writePNG(makeArticulatedStrip(
            parts: workParts,
            blinkParts: workBlinkParts,
            sourceFrames: [],
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDY: 0, headAngleDeg: 2.0, torsoScaleX: 1.00, torsoScaleY: 1.00, leftFootDY: 3, rightFootDY: 0),
                ArticulatedKeyframe(headDY: 2, headAngleDeg: 3.5, torsoScaleX: 1.01, torsoScaleY: 0.99, leftFootDY: 0, rightFootDY: 3),
                ArticulatedKeyframe(headDX: 1, headDY: 0, headAngleDeg: 1.0, torsoScaleX: 1.00, torsoScaleY: 1.00, leftFootDY: 3, rightFootDY: 0),
                ArticulatedKeyframe(headDY: 2, headAngleDeg: 3.0, torsoScaleX: 1.01, torsoScaleY: 0.99, leftFootDY: 0, rightFootDY: 3, useBlinkEyes: true),
                ArticulatedKeyframe(headDX: -1, headDY: 0, headAngleDeg: -1.0, torsoScaleX: 1.00, torsoScaleY: 1.00, leftFootDY: 3, rightFootDY: 0),
                ArticulatedKeyframe(headDY: 1, headAngleDeg: 2.0, torsoScaleX: 1.01, torsoScaleY: 0.99, leftFootDY: 0, rightFootDY: 2)
            ]
        ), to: targetDir.appendingPathComponent("work.png", isDirectory: false))

        // 7. dance.png (8 frames: happy eyes + rhythmic head sway + bouncing torso + alternating foot taps)
        try writePNG(makeArticulatedStrip(
            parts: happyParts,
            blinkParts: blinkParts,
            sourceFrames: [],
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDX: -5, headDY: 4, headAngleDeg: -9.5, torsoDX: -3, torsoScaleX: 0.97, torsoScaleY: 1.04, leftFootDY: 6, rightFootDY: 0, wholeDY: 4, wholeAngleDeg: -3.5),
                ArticulatedKeyframe(headDX: 0, headDY: -1, headAngleDeg: 0.0, torsoDX: 0, torsoScaleX: 1.05, torsoScaleY: 0.94, leftFootDY: 0, rightFootDY: 0, wholeDY: 0, wholeAngleDeg: 0.0),
                ArticulatedKeyframe(headDX: 5, headDY: 4, headAngleDeg: 9.5, torsoDX: 3, torsoScaleX: 0.97, torsoScaleY: 1.04, leftFootDY: 0, rightFootDY: 6, wholeDY: 4, wholeAngleDeg: 3.5),
                ArticulatedKeyframe(headDX: 0, headDY: -1, headAngleDeg: 0.0, torsoDX: 0, torsoScaleX: 1.05, torsoScaleY: 0.94, leftFootDY: 0, rightFootDY: 0, wholeDY: 0, wholeAngleDeg: 0.0),
                ArticulatedKeyframe(headDX: -4, headDY: 6, headAngleDeg: -8.5, torsoDX: -2, torsoScaleX: 0.96, torsoScaleY: 1.05, leftFootDY: 7, rightFootDY: 0, wholeDY: 6, wholeAngleDeg: -3.0),
                ArticulatedKeyframe(headDX: 0, headDY: 0, headAngleDeg: 0.0, torsoDX: 0, torsoScaleX: 1.04, torsoScaleY: 0.95, leftFootDY: 0, rightFootDY: 0, wholeDY: 0, wholeAngleDeg: 0.0),
                ArticulatedKeyframe(headDX: 4, headDY: 6, headAngleDeg: 8.5, torsoDX: 2, torsoScaleX: 0.96, torsoScaleY: 1.05, leftFootDY: 0, rightFootDY: 7, wholeDY: 6, wholeAngleDeg: 3.0),
                ArticulatedKeyframe(headDX: 0, headDY: 0, headAngleDeg: 0.0, torsoDX: 0, torsoScaleX: 1.04, torsoScaleY: 0.95, leftFootDY: 0, rightFootDY: 0, wholeDY: 0, wholeAngleDeg: 0.0)
            ]
        ), to: targetDir.appendingPathComponent("dance.png", isDirectory: false))

        // 8. happy.png (6 frames: happy crescent eyes + rosy blush + bouncy wiggles)
        try writePNG(makeArticulatedStrip(
            parts: happyParts,
            blinkParts: blinkParts,
            sourceFrames: [],
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDY: 0, headAngleDeg: -4.5, torsoScaleX: 1.05, torsoScaleY: 0.95, leftFootDY: 0, rightFootDY: 0, wholeDY: 0),
                ArticulatedKeyframe(headDY: 5, headAngleDeg: 4.5, torsoScaleX: 0.96, torsoScaleY: 1.05, leftFootDY: 4, rightFootDY: 4, wholeDY: 9),
                ArticulatedKeyframe(headDY: 1, headAngleDeg: -3.0, torsoScaleX: 1.02, torsoScaleY: 0.98, leftFootDY: 0, rightFootDY: 0, wholeDY: 2),
                ArticulatedKeyframe(headDY: 6, headAngleDeg: 5.0, torsoScaleX: 0.96, torsoScaleY: 1.05, leftFootDY: 5, rightFootDY: 5, wholeDY: 10),
                ArticulatedKeyframe(headDY: 2, headAngleDeg: 0.0, torsoScaleX: 1.01, torsoScaleY: 0.99, leftFootDY: 0, rightFootDY: 0, wholeDY: 3),
                ArticulatedKeyframe(headDY: 0, headAngleDeg: -3.0, torsoScaleX: 1.04, torsoScaleY: 0.96, leftFootDY: 0, rightFootDY: 0, wholeDY: 0)
            ]
        ), to: targetDir.appendingPathComponent("happy.png", isDirectory: false))

        // 9. angry.png (6 frames: furrowed brows + puffed fur + alternating foot stomps & shake)
        try writePNG(makeArticulatedStrip(
            parts: angryParts,
            blinkParts: blinkParts,
            sourceFrames: [],
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDX: -2, headDY: -1, headAngleDeg: -4.5, torsoScaleX: 1.07, torsoScaleY: 0.97, leftFootDY: 6, rightFootDY: 0, wholeDY: 0),
                ArticulatedKeyframe(headDX: 2, headDY: 2, headAngleDeg: 3.5, torsoScaleX: 1.05, torsoScaleY: 1.00, leftFootDY: -2, rightFootDY: 0, wholeDY: 2),
                ArticulatedKeyframe(headDX: -2, headDY: -2, headAngleDeg: -3.5, torsoScaleX: 1.09, torsoScaleY: 0.93, leftFootDY: 0, rightFootDY: 6, wholeDY: -2),
                ArticulatedKeyframe(headDX: 2, headDY: 1, headAngleDeg: 3.0, torsoScaleX: 1.06, torsoScaleY: 0.98, leftFootDY: 0, rightFootDY: -2, wholeDY: 1),
                ArticulatedKeyframe(headDX: -1, headDY: -2, headAngleDeg: -3.0, torsoScaleX: 1.08, torsoScaleY: 0.94, leftFootDY: 4, rightFootDY: 0, wholeDY: -2),
                ArticulatedKeyframe(headDX: 1, headDY: 0, headAngleDeg: 2.0, torsoScaleX: 1.05, torsoScaleY: 0.98, leftFootDY: 0, rightFootDY: 0, wholeDY: 0)
            ]
        ), to: targetDir.appendingPathComponent("angry.png", isDirectory: false))

        // 10. alert.png (4 frames: crisp upright perked ears/head pop)
        try writePNG(makeArticulatedStrip(
            parts: baseParts,
            blinkParts: blinkParts,
            sourceFrames: [],
            frameSize: frameSize,
            innerSize: innerSize,
            interpolation: interpolation,
            keyframes: [
                ArticulatedKeyframe(headDY: 5, headAngleDeg: 0.0, torsoScaleX: 0.95, torsoScaleY: 1.07, wholeDY: 8),
                ArticulatedKeyframe(headDY: 2, headAngleDeg: -2.0, torsoScaleX: 0.97, torsoScaleY: 1.04, wholeDY: 4),
                ArticulatedKeyframe(headDY: 4, headAngleDeg: 2.0, torsoScaleX: 0.96, torsoScaleY: 1.05, wholeDY: 6),
                ArticulatedKeyframe(headDY: 2, headAngleDeg: 0.0, torsoScaleX: 0.98, torsoScaleY: 1.03, wholeDY: 4)
            ]
        ), to: targetDir.appendingPathComponent("alert.png", isDirectory: false))

        let animations: [PetState: SkinAnimationSpec] = [
            .idle: SkinAnimationSpec(file: "idle.png", frames: 8),
            .walk: SkinAnimationSpec(file: "walk.png", frames: 6, effects: ["dust"]),
            .chase: SkinAnimationSpec(file: "chase.png", frames: 8, effects: ["dust", "speedLines"]),
            .jump: SkinAnimationSpec(file: "jump.png", frames: 8, effects: ["dust", "motionTrail"]),
            .sleep: SkinAnimationSpec(file: "sleep.png", frames: 6, effects: ["zzz"]),
            .work: SkinAnimationSpec(file: "work.png", frames: 6),
            .dance: SkinAnimationSpec(file: "dance.png", frames: 8, effects: ["headphones", "musicNotes", "rhythmicBob"]),
            .happy: SkinAnimationSpec(file: "happy.png", frames: 6, effects: ["hearts", "sparkles"]),
            .angry: SkinAnimationSpec(file: "angry.png", frames: 6, effects: ["steam", "redOutline", "groundShake", "rainCloud"]),
            .alert: SkinAnimationSpec(file: "alert.png", frames: 4, effects: ["alertSymbol"])
        ]

        let manifest = SkinManifest(
            schemaVersion: SkinManifest.currentSchemaVersion,
            name: displayName,
            author: "Custom Image",
            frameWidth: frameWidth,
            frameHeight: frameHeight,
            fps: 7,
            filter: filter,
            animations: animations
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: targetDir.appendingPathComponent("skin.json", isDirectory: false))

        let loaded = try skinLoader.loadSkin(at: targetDir, id: folderID, isBuiltIn: false)
        return SkinDescriptor(
            id: loaded.id,
            displayName: loaded.manifest.name,
            folderURL: targetDir,
            isBuiltIn: false
        )
    }

    // MARK: - Background Removal & Trimming

    private struct PreparedSprite {
        let image: CGImage
        let cropRect: CGRect?
    }

    private func prepareSpriteImageAndCrop(
        from rawImage: CGImage,
        removeUniformBackground: Bool,
        forcedCropRect: CGRect? = nil
    ) throws -> PreparedSprite {
        let w = rawImage.width
        let h = rawImage.height
        let bytesPerRow = w * 4
        var buffer = [UInt8](repeating: 0, count: h * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw CustomImageImportError.encodingFailed
        }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(rawImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var transparentCount = 0
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let a = buffer[i + 3]
            if a < 250 {
                transparentCount += 1
            }
            if a > 0 && a < 255 {
                let af = Double(a) / 255.0
                buffer[i] = UInt8(min(255, Int((Double(buffer[i]) / af).rounded())))
                buffer[i + 1] = UInt8(min(255, Int((Double(buffer[i + 1]) / af).rounded())))
                buffer[i + 2] = UInt8(min(255, Int((Double(buffer[i + 2]) / af).rounded())))
            }
        }

        let alreadyHasTransparency = Double(transparentCount) / Double(w * h) > 0.01
        if removeUniformBackground && !alreadyHasTransparency {
            let floodResult = removeEdgeConnectedBackground(buffer: &buffer, width: w, height: h)
            if !floodResult.matchedUniformBorder || floodResult.clearedRatio < 0.08 {
                if #available(macOS 14.0, *),
                   let segmented = segmentForegroundWithVision(rawImage),
                   let segDecoded = decodeStraightRGBA(segmented),
                   segDecoded.width == w,
                   segDecoded.height == h {
                    buffer = segDecoded.buffer
                }
            }
        }

        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w {
                let idx = (y * w + x) * 4
                let a = buffer[idx + 3]
                if a >= 16 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
                if a == 0 {
                    buffer[idx] = 0
                    buffer[idx + 1] = 0
                    buffer[idx + 2] = 0
                } else if a < 255 {
                    let af = Double(a) / 255.0
                    buffer[idx] = UInt8(min(255, Int((Double(buffer[idx]) * af).rounded())))
                    buffer[idx + 1] = UInt8(min(255, Int((Double(buffer[idx + 1]) * af).rounded())))
                    buffer[idx + 2] = UInt8(min(255, Int((Double(buffer[idx + 2]) * af).rounded())))
                }
            }
        }

        guard let fullOut = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )?.makeImage() else {
            throw CustomImageImportError.encodingFailed
        }

        if let forcedCropRect,
           let cropped = fullOut.cropping(to: forcedCropRect) {
            return PreparedSprite(image: cropped, cropRect: forcedCropRect)
        }

        if maxX >= minX && maxY >= minY {
            let cropW = maxX - minX + 1
            let cropH = maxY - minY + 1
            if cropW >= 8 && cropH >= 8 {
                let cropRect = CGRect(x: minX, y: minY, width: cropW, height: cropH)
                if let cropped = fullOut.cropping(to: cropRect) {
                    return PreparedSprite(image: cropped, cropRect: cropRect)
                }
            }
        }
        return PreparedSprite(image: fullOut, cropRect: nil)
    }

    @available(macOS 14.0, *)
    private func segmentForegroundWithVision(_ cgImage: CGImage) -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first,
                  !observation.allInstances.isEmpty else {
                return nil
            }
            let maskedBuffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances,
                from: handler,
                croppedToInstancesExtent: false
            )
            let ciImage = CIImage(cvPixelBuffer: maskedBuffer)
            let ciContext = CIContext(options: nil)
            return ciContext.createCGImage(ciImage, from: ciImage.extent)
        } catch {
            return nil
        }
    }

    private func removeEdgeConnectedBackground(buffer: inout [UInt8], width w: Int, height h: Int) -> (matchedUniformBorder: Bool, clearedRatio: Double) {
        func rgb(at index: Int) -> (Int, Int, Int) {
            let i = index * 4
            return (Int(buffer[i]), Int(buffer[i + 1]), Int(buffer[i + 2]))
        }

        let corners = [0, w - 1, (h - 1) * w, h * w - 1].map { rgb(at: $0) }
        let rs = corners.map(\.0).sorted()
        let gs = corners.map(\.1).sorted()
        let bs = corners.map(\.2).sorted()
        let bgR = (rs[1] + rs[2]) / 2
        let bgG = (gs[1] + gs[2]) / 2
        let bgB = (bs[1] + bs[2]) / 2

        func colorDistance(_ c: (Int, Int, Int)) -> Double {
            let dr = Double(c.0 - bgR)
            let dg = Double(c.1 - bgG)
            let db = Double(c.2 - bgB)
            return sqrt(dr * dr + dg * dg + db * db)
        }

        var perimeterCount = 0
        var perimeterMatch = 0
        for x in 0..<w {
            perimeterCount += 2
            if colorDistance(rgb(at: x)) <= 34 { perimeterMatch += 1 }
            if colorDistance(rgb(at: (h - 1) * w + x)) <= 34 { perimeterMatch += 1 }
        }
        for y in 1..<(h - 1) {
            perimeterCount += 2
            if colorDistance(rgb(at: y * w)) <= 34 { perimeterMatch += 1 }
            if colorDistance(rgb(at: y * w + (w - 1))) <= 34 { perimeterMatch += 1 }
        }
        guard perimeterCount > 0, Double(perimeterMatch) / Double(perimeterCount) >= 0.80 else {
            return (false, 0.0)
        }

        let total = w * h
        var visited = [Bool](repeating: false, count: total)
        var queue = [Int]()
        queue.reserveCapacity(w * 2 + h * 2)

        let floodThreshold = 26.0

        func tryEnqueue(_ idx: Int) {
            if !visited[idx] && colorDistance(rgb(at: idx)) <= floodThreshold {
                visited[idx] = true
                queue.append(idx)
            }
        }

        for x in 0..<w {
            tryEnqueue(x)
            tryEnqueue((h - 1) * w + x)
        }
        for y in 0..<h {
            tryEnqueue(y * w)
            tryEnqueue(y * w + (w - 1))
        }

        var head = 0
        while head < queue.count {
            let idx = queue[head]
            head += 1
            buffer[idx * 4 + 3] = 0

            let x = idx % w
            let y = idx / w
            if x > 0 { tryEnqueue(idx - 1) }
            if x + 1 < w { tryEnqueue(idx + 1) }
            if y > 0 { tryEnqueue(idx - w) }
            if y + 1 < h { tryEnqueue(idx + w) }
        }

        var fringeUpdates: [(Int, UInt8)] = []
        for y in 0..<h {
            for x in 0..<w {
                let idx = y * w + x
                guard buffer[idx * 4 + 3] > 0 else { continue }
                let hasClearedNeighbor =
                    (x > 0 && buffer[(idx - 1) * 4 + 3] == 0) ||
                    (x + 1 < w && buffer[(idx + 1) * 4 + 3] == 0) ||
                    (y > 0 && buffer[(idx - w) * 4 + 3] == 0) ||
                    (y + 1 < h && buffer[(idx + w) * 4 + 3] == 0)
                if hasClearedNeighbor {
                    let dist = colorDistance(rgb(at: idx))
                    if dist <= 52.0 {
                        let ratio = max(0.0, min(1.0, (dist - floodThreshold) / (52.0 - floodThreshold)))
                        fringeUpdates.append((idx, UInt8((ratio * 255.0).rounded())))
                    }
                }
            }
        }
        for (idx, newAlpha) in fringeUpdates {
            buffer[idx * 4 + 3] = newAlpha
        }

        return (true, Double(head) / Double(max(1, total)))
    }

    // MARK: - Facial Micro-Expressions & Desk Prop

    private enum FaceExpression {
        case sleepClosedEyes
        case happyCrescentEyes
        case angryBrows
    }

    private struct EyeBox {
        var minX: Int
        var maxX: Int
        var minY: Int
        var maxY: Int
        var area: Int
        var midX: Double { Double(minX + maxX) * 0.5 }
        var midY: Double { Double(minY + maxY) * 0.5 }
        var width: Int { maxX - minX + 1 }
        var height: Int { maxY - minY + 1 }
    }

    private func decodeStraightRGBA(_ sprite: CGImage) -> (buffer: [UInt8], width: Int, height: Int)? {
        let w = sprite.width
        let h = sprite.height
        let bytesPerRow = w * 4
        var buffer = [UInt8](repeating: 0, count: h * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &buffer, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(sprite, in: CGRect(x: 0, y: 0, width: w, height: h))
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let a = buffer[i + 3]
            if a > 0 && a < 255 {
                let af = Double(a) / 255.0
                buffer[i] = UInt8(min(255, Int((Double(buffer[i]) / af).rounded())))
                buffer[i + 1] = UInt8(min(255, Int((Double(buffer[i + 1]) / af).rounded())))
                buffer[i + 2] = UInt8(min(255, Int((Double(buffer[i + 2]) / af).rounded())))
            }
        }
        return (buffer, w, h)
    }

    private func encodePremultipliedCGImage(buffer: inout [UInt8], width w: Int, height h: Int) -> CGImage? {
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let a = buffer[i + 3]
            if a == 0 {
                buffer[i] = 0
                buffer[i + 1] = 0
                buffer[i + 2] = 0
            } else if a < 255 {
                let af = Double(a) / 255.0
                buffer[i] = UInt8(min(255, Int((Double(buffer[i]) * af).rounded())))
                buffer[i + 1] = UInt8(min(255, Int((Double(buffer[i + 1]) * af).rounded())))
                buffer[i + 2] = UInt8(min(255, Int((Double(buffer[i + 2]) * af).rounded())))
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGContext(
            data: &buffer, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: colorSpace, bitmapInfo: bitmapInfo
        )?.makeImage()
    }

    private func detectSymmetricEyes(in buffer: [UInt8], width w: Int, height h: Int) -> (EyeBox, EyeBox)? {
        func isDarkOpaque(x: Int, y: Int) -> Bool {
            let idx = (y * w + x) * 4
            let a = buffer[idx + 3]
            guard a >= 140 else { return false }
            let lum = 0.299 * Double(buffer[idx]) + 0.587 * Double(buffer[idx + 1]) + 0.114 * Double(buffer[idx + 2])
            return lum < 95.0
        }

        let searchMinX = Int(Double(w) * 0.26)
        let searchMaxX = Int(Double(w) * 0.74)
        let searchMinY = Int(Double(h) * 0.42)
        let searchMaxY = Int(Double(h) * 0.68)

        var visited = [Bool](repeating: false, count: w * h)
        var candidates: [EyeBox] = []

        for y in searchMinY...min(h - 1, searchMaxY) {
            for x in searchMinX...min(w - 1, searchMaxX) {
                let startIdx = y * w + x
                guard !visited[startIdx], isDarkOpaque(x: x, y: y) else { continue }

                var queue = [startIdx]
                visited[startIdx] = true
                var head = 0
                var box = EyeBox(minX: x, maxX: x, minY: y, maxY: y, area: 0)

                while head < queue.count {
                    let cur = queue[head]
                    head += 1
                    let cx = cur % w
                    let cy = cur / w
                    box.minX = min(box.minX, cx)
                    box.maxX = max(box.maxX, cx)
                    box.minY = min(box.minY, cy)
                    box.maxY = max(box.maxY, cy)
                    box.area += 1

                    for (nx, ny) in [(cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)] {
                        guard nx >= 0, nx < w, ny >= 0, ny < h else { continue }
                        let nIdx = ny * w + nx
                        if !visited[nIdx] && isDarkOpaque(x: nx, y: ny) {
                            visited[nIdx] = true
                            queue.append(nIdx)
                        }
                    }
                }

                let insideX = box.minX > Int(Double(w) * 0.24) && box.maxX < Int(Double(w) * 0.76)
                let insideY = box.minY > Int(Double(h) * 0.40) && box.maxY < Int(Double(h) * 0.70)
                let compact = box.width <= max(6, Int(Double(w) * 0.14))
                    && box.height <= max(6, Int(Double(h) * 0.16))
                    && box.area >= 12
                if insideX && insideY && compact {
                    candidates.append(box)
                }
            }
        }

        let leftCandidates = candidates.filter { $0.midX < Double(w) * 0.47 }
        let rightCandidates = candidates.filter { $0.midX > Double(w) * 0.53 }

        var bestPair: (EyeBox, EyeBox)?
        var bestScore = Double.greatestFiniteMagnitude
        for left in leftCandidates {
            for right in rightCandidates {
                let yDiff = abs(left.midY - right.midY)
                let symDiff = abs((left.midX - Double(w) * 0.5) + (right.midX - Double(w) * 0.5))
                let sizeDiff = abs(Double(left.area - right.area)) / Double(max(1, max(left.area, right.area)))
                guard yDiff <= Double(h) * 0.06, symDiff <= Double(w) * 0.08, sizeDiff <= 0.55 else { continue }
                let score = yDiff + symDiff
                if score < bestScore {
                    bestScore = score
                    bestPair = (left, right)
                }
            }
        }
        return bestPair
    }

    private func applyFaceExpression(to sprite: CGImage, expression: FaceExpression) -> CGImage {
        guard var decoded = decodeStraightRGBA(sprite) else { return sprite }
        let w = decoded.width
        let h = decoded.height
        guard let (leftEye, rightEye) = detectSymmetricEyes(in: decoded.buffer, width: w, height: h) else {
            return sprite
        }

        for (eyeIndex, eye) in [leftEye, rightEye].enumerated() {
            let pad = max(1, eye.width / 8)
            let ex0 = max(0, eye.minX - pad)
            let ex1 = min(w - 1, eye.maxX + pad)
            let ey0 = max(0, eye.minY - pad)
            let ey1 = min(h - 1, eye.maxY + pad)

            var sumR = 0, sumG = 0, sumB = 0, count = 0
            for sy in max(0, ey0 - 2)...min(h - 1, ey1 + 2) {
                for sx in max(0, ex0 - 2)...min(w - 1, ex1 + 2) {
                    if sx >= ex0 && sx <= ex1 && sy >= ey0 && sy <= ey1 { continue }
                    let idx = (sy * w + sx) * 4
                    let a = decoded.buffer[idx + 3]
                    let lum = 0.299 * Double(decoded.buffer[idx]) + 0.587 * Double(decoded.buffer[idx + 1]) + 0.114 * Double(decoded.buffer[idx + 2])
                    if a >= 200 && lum >= 150 {
                        sumR += Int(decoded.buffer[idx])
                        sumG += Int(decoded.buffer[idx + 1])
                        sumB += Int(decoded.buffer[idx + 2])
                        count += 1
                    }
                }
            }
            let faceR = UInt8(count > 0 ? sumR / count : 252)
            let faceG = UInt8(count > 0 ? sumG / count : 246)
            let faceB = UInt8(count > 0 ? sumB / count : 242)

            switch expression {
            case .sleepClosedEyes, .happyCrescentEyes:
                for py in ey0...ey1 {
                    for px in ex0...ex1 {
                        let idx = (py * w + px) * 4
                        if decoded.buffer[idx + 3] >= 120 {
                            decoded.buffer[idx] = faceR
                            decoded.buffer[idx + 1] = faceG
                            decoded.buffer[idx + 2] = faceB
                            decoded.buffer[idx + 3] = 255
                        }
                    }
                }

                let lidWidth = max(4, eye.width + 2)
                let lidThickness = max(2, eye.height / 5)
                let centerX = Double(eye.minX + eye.maxX) * 0.5
                let halfSpan = Double(lidWidth) * 0.5
                let isHappy = (expression == .happyCrescentEyes)
                let baseY = Double(eye.minY) + Double(eye.height) * (isHappy ? 0.55 : 0.62)
                let curveSign = isHappy ? -1.0 : 1.0
                for px in max(0, Int(centerX - halfSpan))...min(w - 1, Int(centerX + halfSpan)) {
                    let t = (Double(px) - centerX) / max(1.0, halfSpan)
                    let curveY = Int((baseY + curveSign * (1.0 - t * t) * Double(max(2, lidThickness + 1))).rounded())
                    for dy in 0..<lidThickness {
                        let py = min(h - 1, max(0, curveY + dy))
                        let idx = (py * w + px) * 4
                        decoded.buffer[idx] = 42
                        decoded.buffer[idx + 1] = 34
                        decoded.buffer[idx + 2] = 44
                        decoded.buffer[idx + 3] = 255
                    }
                }

                // Add rosy cheek blush below happy eyes
                if isHappy {
                    let blushY0 = min(h - 1, eye.maxY + max(2, eye.height / 4))
                    let blushY1 = min(h - 1, blushY0 + max(3, eye.height / 3))
                    let shiftX = (eyeIndex == 0 ? -max(2, eye.width / 2) : max(2, eye.width / 2))
                    let blushX0 = max(0, eye.minX + shiftX)
                    let blushX1 = min(w - 1, eye.maxX + shiftX + 2)
                    for py in blushY0...blushY1 {
                        for px in blushX0...blushX1 {
                            let idx = (py * w + px) * 4
                            if decoded.buffer[idx + 3] >= 200 {
                                decoded.buffer[idx] = UInt8((Int(decoded.buffer[idx]) * 2 + 248) / 3)
                                decoded.buffer[idx + 1] = UInt8((Int(decoded.buffer[idx + 1]) * 2 + 152) / 3)
                                decoded.buffer[idx + 2] = UInt8((Int(decoded.buffer[idx + 2]) * 2 + 172) / 3)
                            }
                        }
                    }
                }

            case .angryBrows:
                // Slanted furrowed angry brow above each eye (\ on left, / on right)
                let browThickness = max(2, eye.height / 5)
                let bx0 = max(0, eye.minX - 2)
                let bx1 = min(w - 1, eye.maxX + 2)
                let topY = max(0, eye.minY - max(2, eye.height / 3))
                let innerDrop = max(3, eye.height / 2)
                for px in bx0...bx1 {
                    let t = Double(px - bx0) / Double(max(1, bx1 - bx0))
                    let slope = (eyeIndex == 0) ? t : (1.0 - t)
                    let browY = topY + Int((slope * Double(innerDrop)).rounded())
                    for dy in 0..<browThickness {
                        let py = min(h - 1, max(0, browY + dy))
                        let idx = (py * w + px) * 4
                        decoded.buffer[idx] = 48
                        decoded.buffer[idx + 1] = 28
                        decoded.buffer[idx + 2] = 36
                        decoded.buffer[idx + 3] = 255
                    }
                }
            }
        }

        return encodePremultipliedCGImage(buffer: &decoded.buffer, width: w, height: h) ?? sprite
    }

    private func applyWorkDeskOverlay(to sprite: CGImage) -> CGImage {
        guard var decoded = decodeStraightRGBA(sprite) else { return sprite }
        let w = decoded.width
        let h = decoded.height

        func paintRect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, r: UInt8, g: UInt8, b: UInt8) {
            for py in max(0, y0)...min(h - 1, y1) {
                for px in max(0, x0)...min(w - 1, x1) {
                    let idx = (py * w + px) * 4
                    decoded.buffer[idx] = r
                    decoded.buffer[idx + 1] = g
                    decoded.buffer[idx + 2] = b
                    decoded.buffer[idx + 3] = 255
                }
            }
        }

        // Compact pixel laptop & desk strip at the bottom center of the character
        let deskW = max(12, Int(Double(w) * 0.48))
        let deskH = max(3, Int(Double(h) * 0.05))
        let deskX0 = (w - deskW) / 2
        let deskX1 = deskX0 + deskW
        let deskY1 = h - 2
        let deskY0 = deskY1 - deskH

        let lapW = max(8, Int(Double(deskW) * 0.68))
        let lapH = max(6, Int(Double(h) * 0.14))
        let lapX0 = (w - lapW) / 2
        let lapX1 = lapX0 + lapW
        let lapY1 = deskY0
        let lapY0 = max(0, lapY1 - lapH)

        // Laptop outer casing + glowing screen + desk surface
        paintRect(lapX0, lapY0, lapX1, lapY1, r: 62, g: 70, b: 84)
        paintRect(lapX0 + 2, lapY0 + 2, lapX1 - 2, lapY1 - 2, r: 168, g: 224, b: 248)
        paintRect(deskX0, deskY0, deskX1, deskY1, r: 158, g: 108, b: 72)

        return encodePremultipliedCGImage(buffer: &decoded.buffer, width: w, height: h) ?? sprite
    }

    // MARK: - Articulated Body-Part Strip Generation

    private struct ArticulatedParts {
        let full: CGImage
        let head: CGImage
        let torso: CGImage
        let leftFoot: CGImage
        let rightFoot: CGImage
    }

    private struct ArticulatedKeyframe {
        var headDX: Double = 0
        var headDY: Double = 0
        var headAngleDeg: Double = 0
        var torsoDX: Double = 0
        var torsoDY: Double = 0
        var torsoScaleX: Double = 1.0
        var torsoScaleY: Double = 1.0
        var leftFootDX: Double = 0
        var leftFootDY: Double = 0
        var rightFootDX: Double = 0
        var rightFootDY: Double = 0
        var useBlinkEyes: Bool = false
        var wholeScaleX: Double = 1.0
        var wholeScaleY: Double = 1.0
        var wholeDY: Double = 0
        var wholeAngleDeg: Double = 0
    }

    private func smoothRamp(_ value: Double, edge0: Double, edge1: Double) -> Double {
        let t = max(0.0, min(1.0, (value - edge0) / max(0.0001, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    private func buildArticulatedParts(from sprite: CGImage) -> ArticulatedParts {
        guard let decoded = decodeStraightRGBA(sprite) else {
            return ArticulatedParts(full: sprite, head: sprite, torso: sprite, leftFoot: sprite, rightFoot: sprite)
        }
        let w = decoded.width
        let h = decoded.height
        let byteCount = w * h * 4

        var headBuf = [UInt8](repeating: 0, count: byteCount)
        var torsoBuf = [UInt8](repeating: 0, count: byteCount)
        var leftFootBuf = [UInt8](repeating: 0, count: byteCount)
        var rightFootBuf = [UInt8](repeating: 0, count: byteCount)

        for y in 0..<h {
            let yn = Double(y) / Double(max(1, h - 1))
            // Soft vertical partition: Head (0..0.46), Torso (0.44..0.72), Feet (0.70..1.0)
            let wHead = 1.0 - smoothRamp(yn, edge0: 0.41, edge1: 0.51)
            let wFeet = smoothRamp(yn, edge0: 0.65, edge1: 0.75)
            let wTorso = max(0.0, 1.0 - wHead - wFeet)

            for x in 0..<w {
                let idx = (y * w + x) * 4
                let a = Double(decoded.buffer[idx + 3])
                guard a > 0 else { continue }
                let r = decoded.buffer[idx]
                let g = decoded.buffer[idx + 1]
                let b = decoded.buffer[idx + 2]

                let xn = Double(x) / Double(max(1, w - 1))
                let rightWeight = smoothRamp(xn, edge0: 0.45, edge1: 0.55)
                let leftWeight = 1.0 - rightWeight

                func writePart(_ buf: inout [UInt8], weight: Double) {
                    guard weight > 0.002 else { return }
                    buf[idx] = r
                    buf[idx + 1] = g
                    buf[idx + 2] = b
                    buf[idx + 3] = UInt8(max(0, min(255, Int((a * weight).rounded()))))
                }

                writePart(&headBuf, weight: wHead)
                writePart(&torsoBuf, weight: wTorso)
                writePart(&leftFootBuf, weight: wFeet * leftWeight)
                writePart(&rightFootBuf, weight: wFeet * rightWeight)
            }
        }

        let headImg = encodePremultipliedCGImage(buffer: &headBuf, width: w, height: h) ?? sprite
        let torsoImg = encodePremultipliedCGImage(buffer: &torsoBuf, width: w, height: h) ?? sprite
        let leftImg = encodePremultipliedCGImage(buffer: &leftFootBuf, width: w, height: h) ?? sprite
        let rightImg = encodePremultipliedCGImage(buffer: &rightFootBuf, width: w, height: h) ?? sprite

        return ArticulatedParts(full: sprite, head: headImg, torso: torsoImg, leftFoot: leftImg, rightFoot: rightImg)
    }

    private func makeArticulatedStrip(
        parts: ArticulatedParts,
        blinkParts: ArticulatedParts,
        sourceFrames: [CGImage],
        frameSize: (width: Int, height: Int),
        innerSize: CGSize,
        interpolation: CGInterpolationQuality,
        keyframes: [ArticulatedKeyframe]
    ) throws -> CGImage {
        let frameWidth = frameSize.width
        let frameHeight = frameSize.height
        let stripWidth = frameWidth * keyframes.count
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let context = CGContext(
            data: nil,
            width: stripWidth,
            height: frameHeight,
            bitsPerComponent: 8,
            bytesPerRow: stripWidth * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw CustomImageImportError.encodingFailed
        }

        context.interpolationQuality = interpolation
        context.clear(CGRect(x: 0, y: 0, width: stripWidth, height: frameHeight))

        let motionScale = Double(frameHeight) / 160.0
        let drawOrigin = CGPoint(x: -innerSize.width * 0.5, y: 0)
        let drawRect = CGRect(origin: drawOrigin, size: innerSize)

        for (index, kf) in keyframes.enumerated() {
            context.saveGState()
            let frameOriginX = Double(index * frameWidth)
            let baseX = frameOriginX + Double(frameWidth) * 0.5
            let baseY = Double(frameHeight) * 0.10 + kf.wholeDY * motionScale

            context.translateBy(x: baseX, y: baseY)
            context.rotate(by: kf.wholeAngleDeg * .pi / 180.0)
            context.scaleBy(x: kf.wholeScaleX, y: kf.wholeScaleY)

            if sourceFrames.count >= 2 {
                let frameSprite = sourceFrames[index % sourceFrames.count]
                context.draw(frameSprite, in: drawRect)
                context.restoreGState()
                continue
            }

            let activeHead = kf.useBlinkEyes ? blinkParts.head : parts.head

            // 1. Left & right planted/stepping feet
            for (footImage, fdx, fdy, pivotX) in [
                (parts.leftFoot, kf.leftFootDX, kf.leftFootDY, -innerSize.width * 0.22),
                (parts.rightFoot, kf.rightFootDX, kf.rightFootDY, innerSize.width * 0.22)
            ] {
                context.saveGState()
                context.translateBy(x: pivotX + fdx * motionScale, y: fdy * motionScale)
                context.draw(footImage, in: CGRect(x: drawOrigin.x - pivotX, y: 0, width: innerSize.width, height: innerSize.height))
                context.restoreGState()
            }

            // 2. Breathing torso scaled around waist pivot
            context.saveGState()
            let waistY = innerSize.height * 0.34
            context.translateBy(x: kf.torsoDX * motionScale, y: waistY + kf.torsoDY * motionScale)
            context.scaleBy(x: kf.torsoScaleX, y: kf.torsoScaleY)
            context.draw(parts.torso, in: CGRect(x: drawOrigin.x, y: -waistY, width: innerSize.width, height: innerSize.height))
            context.restoreGState()

            // 3. Head/ears nodding & tilting around neck pivot
            context.saveGState()
            let neckY = innerSize.height * 0.50
            context.translateBy(x: kf.headDX * motionScale, y: neckY + kf.headDY * motionScale)
            context.rotate(by: kf.headAngleDeg * .pi / 180.0)
            context.draw(activeHead, in: CGRect(x: drawOrigin.x, y: -neckY, width: innerSize.width, height: innerSize.height))
            context.restoreGState()

            context.restoreGState()
        }

        guard let output = context.makeImage() else {
            throw CustomImageImportError.encodingFailed
        }
        return output
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw CustomImageImportError.encodingFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CustomImageImportError.encodingFailed
        }
    }

    private func sanitizeFolderName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned)
            .replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if collapsed.isEmpty || collapsed == LoadedSkin.builtInID {
            return "custom-kitty"
        }
        return collapsed
    }

    private func uniqueFolderName(base: String) -> String {
        let fm = FileManager.default
        var candidate = base
        var suffix = 2
        while fm.fileExists(atPath: skinLoader.userSkinsDirectory.appendingPathComponent(candidate).path) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        return candidate
    }
}
