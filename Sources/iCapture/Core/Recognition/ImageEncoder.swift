import AppKit
import CoreGraphics

enum ImageEncoderError: Error, Equatable {
    case encodingFailed
    case cannotFitInLimit
}

enum ImageEncoder {
    /// Pixels per point that recognition is tuned for (a Retina capture). Captures below this are enlarged to it.
    static let targetPixelsPerPoint: CGFloat = 2

    /// Encodes as PNG.
    /// - `pixelsPerPoint`: the capture's backing scale. A 1x capture (external monitor) is enlarged to `targetPixelsPerPoint`,
    ///   because small glyphs drawn with few pixels are where l/1 and O/0 get confused.
    /// - If the long side exceeds `maxDimension`, it's scaled to that.
    /// - Above `maxBytes` (about 5 MB once base64-encoded), each retry shrinks by another 0.8x. Every retry resamples the
    ///   original image, so text isn't blurred again on each step.
    static func png(
        from image: CGImage,
        pixelsPerPoint: CGFloat = targetPixelsPerPoint,
        maxBytes: Int = 3_750_000,
        maxDimension: Int = 8000
    ) throws -> Data {
        let longSide = Double(max(image.width, image.height))
        var scale = Double(upscaleFactor(pixelsPerPoint: pixelsPerPoint))
        scale = min(scale, Double(maxDimension) / longSide)
        var previousSize: (Int, Int)?
        while true {
            let current = try resized(image, scale: scale)
            // Shrinking no longer changes the size (a few pixels wide), so it can never fit.
            if let previousSize, previousSize == (current.width, current.height) { throw ImageEncoderError.cannotFitInLimit }
            previousSize = (current.width, current.height)
            let data = try encode(current)
            if data.count <= maxBytes { return data }
            scale *= 0.8
        }
    }

    /// How much to enlarge a capture taken at `pixelsPerPoint`. Never shrinks (Retina and above stay 1).
    static func upscaleFactor(pixelsPerPoint: CGFloat) -> CGFloat {
        guard pixelsPerPoint > 0 else { return 1 }
        return max(1, targetPixelsPerPoint / pixelsPerPoint)
    }

    private static func encode(_ image: CGImage) throws -> Data {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw ImageEncoderError.encodingFailed
        }
        return data
    }

    /// Resamples `image` by `scale`. A scale that keeps the same size returns `image` as is.
    private static func resized(_ image: CGImage, scale: Double) throws -> CGImage {
        let width = Int((Double(image.width) * scale).rounded())
        let height = Int((Double(image.height) * scale).rounded())
        if (width, height) == (image.width, image.height) { return image }
        guard width >= 1, height >= 1,
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { throw ImageEncoderError.cannotFitInLimit }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw ImageEncoderError.cannotFitInLimit }
        return result
    }
}
