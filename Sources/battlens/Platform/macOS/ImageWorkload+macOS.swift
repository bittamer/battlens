#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The per-image step of the browser-media image phase, using CoreGraphics
/// and ImageIO. `WorkloadPrimitives.runImageProcessing` owns the loop and
/// the counters.
enum ImageWorkload {
    /// Builds the encoded images the phase decodes on every pass.
    static func prepare(count imageCount: Int) throws -> [Data] {
        var encodedImages: [Data] = []
        encodedImages.reserveCapacity(imageCount)

        for index in 0..<imageCount {
            encodedImages.append(try syntheticPNGData(width: 160, height: 96, seed: UInt8(truncatingIfNeeded: index * 31)))
        }

        return encodedImages
    }

    /// Decodes one image, mirrors and scales it, and returns the output size.
    static func process(_ data: Data) throws -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw BattLensError.message("Failed to decode generated browser-media image.")
        }

        let transformed = try transformedImage(from: image)
        return (width: transformed.width, height: transformed.height)
    }

    private static func syntheticPNGData(width: Int, height: Int, seed: UInt8) throws -> Data {
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)

        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * bytesPerRow) + (x * bytesPerPixel)
                pixels[offset] = UInt8(truncatingIfNeeded: x) &+ seed
                pixels[offset + 1] = UInt8(truncatingIfNeeded: y * 2) &+ seed
                pixels[offset + 2] = UInt8(truncatingIfNeeded: x + y) &+ seed
                pixels[offset + 3] = 255
            }
        }

        let pixelData = Data(pixels)
        guard let provider = CGDataProvider(data: pixelData as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw BattLensError.message("Failed to create generated browser-media image.")
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw BattLensError.message("Failed to create image encoder.")
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw BattLensError.message("Failed to encode generated browser-media image.")
        }

        return output as Data
    }

    private static func transformedImage(from image: CGImage) throws -> CGImage {
        let width = 96
        let height = 96
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw BattLensError.message("Failed to create image transform context.")
        }

        context.translateBy(x: CGFloat(width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let transformed = context.makeImage() else {
            throw BattLensError.message("Failed to transform generated browser-media image.")
        }

        return transformed
    }
}
#endif
