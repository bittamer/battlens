import Foundation
import Testing
@testable import battlens

@Test
func portableImageFilterRoundTripRestoresGeneratedPixels() throws {
    for seed: UInt8 in [0, 31, 62, 93, 200] {
        let image = PortableImageWorkload.syntheticImage(seed: seed)
        let encoded = PortableImageWorkload.encode(image)

        #expect(encoded.count == 12 + 96 * (1 + 160 * 4))
        #expect(try PortableImageWorkload.decode(encoded) == image)
    }
}

@Test
func portableImageMatchesTheMacOSGradient() {
    let image = PortableImageWorkload.syntheticImage(seed: 31)

    #expect(image.width == 160)
    #expect(image.height == 96)
    // Pixel (x: 10, y: 5): R = x + seed, G = 2y + seed, B = x + y + seed, A = 255.
    let offset = (5 * 160 + 10) * 4
    #expect(Array(image.pixels[offset..<offset + 4]) == [41, 41, 46, 255])
    // Pixel (x: 159, y: 95): sums wrap modulo 256.
    let last = (95 * 160 + 159) * 4
    #expect(Array(image.pixels[last..<last + 4]) == [UInt8(truncatingIfNeeded: 159 + 31), UInt8(truncatingIfNeeded: 190 + 31), UInt8(truncatingIfNeeded: 254 + 31), 255])
}

@Test
func portableImagePrepareUsesTheMacOSSeedRule() throws {
    let images = PortableImageWorkload.prepare(count: 3)

    #expect(images.count == 3)
    #expect(try PortableImageWorkload.decode(images[2]) == PortableImageWorkload.syntheticImage(seed: 62))
}

@Test
func portableImageOutputIs96By96RGBA() throws {
    let encoded = PortableImageWorkload.prepare(count: 1)[0]
    let output = try PortableImageWorkload.transform(encoded)

    #expect(output.image.width == 96)
    #expect(output.image.height == 96)
    #expect(output.image.pixels.count == 96 * 96 * 4)
    let size = try PortableImageWorkload.process(encoded)
    #expect(size.width == 96)
    #expect(size.height == 96)
}

@Test
func portableImageMirrorsHorizontally() throws {
    let source = PortableImageWorkload.syntheticImage(seed: 0)
    let encoded = PortableImageWorkload.encode(source)

    // Scaling to the source size samples each pixel exactly, so this is a pure mirror.
    let output = try PortableImageWorkload.transform(encoded, width: 160, height: 96)

    func pixel(_ image: PortableImageWorkload.Image, x: Int, y: Int) -> [UInt8] {
        let offset = (y * image.width + x) * 4
        return Array(image.pixels[offset..<offset + 4])
    }

    #expect(pixel(output.image, x: 0, y: 0) == pixel(source, x: 159, y: 0))
    #expect(pixel(output.image, x: 0, y: 0) == [159, 0, 159, 255])
    #expect(pixel(output.image, x: 159, y: 40) == pixel(source, x: 0, y: 40))
    #expect(pixel(output.image, x: 159, y: 40) == [0, 80, 40, 255])
    #expect(pixel(output.image, x: 70, y: 95) == pixel(source, x: 89, y: 95))
}

@Test
func portableImageScaledOutputKeepsMirroredOrientation() throws {
    let encoded = PortableImageWorkload.encode(PortableImageWorkload.syntheticImage(seed: 0))
    let output = try PortableImageWorkload.transform(encoded)

    // Red is x in the source, so after mirroring it falls from left to right.
    let firstRed = output.image.pixels[0]
    let lastRed = output.image.pixels[95 * 4]
    #expect(firstRed > lastRed)
    #expect(firstRed >= 155)
    #expect(lastRed <= 4)
    // Green is 2y and the height is unchanged, so rows sample exactly.
    #expect(output.image.pixels[(10 * 96 + 50) * 4 + 1] == 20)
}

@Test
func portableImageChecksumIsStableAcrossCalls() throws {
    let images = PortableImageWorkload.prepare(count: 2)
    let first = try PortableImageWorkload.transform(images[0])
    let second = try PortableImageWorkload.transform(images[0])
    let other = try PortableImageWorkload.transform(images[1])

    #expect(first.checksum == second.checksum)
    #expect(first.checksum == PortableImageWorkload.checksum(first.image.pixels))
    #expect(first.checksum != other.checksum)
}

@Test
func portableImageRejectsMalformedInput() {
    let valid = PortableImageWorkload.encode(PortableImageWorkload.syntheticImage(width: 4, height: 2, seed: 0))

    func header(width: UInt32, height: UInt32) -> Data {
        var bytes = Array("BLSF".utf8)
        for value in [width, height] {
            bytes += [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        }
        return Data(bytes)
    }

    var badFilter = valid
    badFilter[12] = 5
    var badMagic = valid
    badMagic[0] = UInt8(ascii: "X")

    let inputs: [(String, Data)] = [
        ("empty", Data()),
        ("short header", Data(valid.prefix(7))),
        ("bad magic", badMagic),
        ("truncated rows", Data(valid.dropLast())),
        ("extra bytes", valid + Data([0])),
        ("bad filter", badFilter),
        ("zero width", header(width: 0, height: 2)),
        ("huge size", header(width: UInt32.max, height: UInt32.max)),
    ]

    for (name, data) in inputs {
        #expect(throws: BattLensError.self, "\(name)") {
            try PortableImageWorkload.decode(data)
        }
        #expect(throws: BattLensError.self, "\(name)") {
            try PortableImageWorkload.process(data)
        }
    }

    #expect(throws: BattLensError.self) {
        try PortableImageWorkload.transform(valid, width: 0, height: 96)
    }
}

@Test
func portableImageDecodesSlicedData() throws {
    let encoded = PortableImageWorkload.prepare(count: 1)[0]
    let padded = Data([0xAA, 0xBB]) + encoded
    let slice = padded[2...]

    #expect(try PortableImageWorkload.decode(slice) == PortableImageWorkload.syntheticImage(seed: 0))
}
