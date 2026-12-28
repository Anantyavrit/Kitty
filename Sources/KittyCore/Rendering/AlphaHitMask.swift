import CoreGraphics
import Foundation

/// Compact 1-bit-per-pixel alpha mask derived from a sprite frame for fast,
/// pixel-accurate mouse hit-testing on Kitty's transparent panel.
public struct AlphaHitMask: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// Row-major top-down alpha flags (true = opaque enough to accept mouse events).
    private let opaquePixels: [Bool]

    public init(width: Int, height: Int, opaquePixels: [Bool]) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.opaquePixels = opaquePixels
    }

    public init?(cgImage: CGImage, alphaThreshold: UInt8 = 16) {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var mask = [Bool](repeating: false, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let alphaIndex = y * bytesPerRow + x * bytesPerPixel + 3
                mask[y * width + x] = buffer[alphaIndex] >= alphaThreshold
            }
        }

        self.width = width
        self.height = height
        self.opaquePixels = mask
    }

    public func isOpaquePixel(x: Int, yTopDown: Int) -> Bool {
        guard x >= 0, x < width, yTopDown >= 0, yTopDown < height else {
            return false
        }
        return opaquePixels[yTopDown * width + x]
    }

    /// Evaluates whether a point in AppKit bottom-up view coordinates hits Kitty's visible silhouette.
    public func hitTest(pointInView: CGPoint, viewSize: CGSize, tolerancePixels: Int = 1) -> Bool {
        guard width > 0, height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return false
        }
        guard pointInView.x >= 0, pointInView.x < viewSize.width,
              pointInView.y >= 0, pointInView.y < viewSize.height else {
            return false
        }

        let normX = pointInView.x / viewSize.width
        let normYBottomUp = pointInView.y / viewSize.height
        let px = min(width - 1, max(0, Int(normX * Double(width))))
        let py = min(height - 1, max(0, Int((1.0 - normYBottomUp) * Double(height))))

        let r = max(0, tolerancePixels)
        for dy in -r...r {
            for dx in -r...r {
                if isOpaquePixel(x: px + dx, yTopDown: py + dy) {
                    return true
                }
            }
        }
        return false
    }
}
