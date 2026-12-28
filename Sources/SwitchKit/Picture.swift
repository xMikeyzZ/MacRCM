import CoreGraphics
import Foundation
import ImageIO

/// How a picture with another shape is brought to the size of the screen.
public enum Fit: String, CaseIterable {
    case fill, contain, stretch
    public var explanation: String {
        switch self {
        case .fill: return "fills the screen, edges are cut off"
        case .contain: return "shows everything, with black bars"
        case .stretch: return "shows everything, distorted"
        }
    }
}

/// Pixels as blue, green, red, alpha, from top to bottom. Always opaque.
public struct Picture: Equatable {
    public let width: Int, height: Int
    public private(set) var pixels: [UInt8]

    public static let screen = (width: 1280, height: 720)

    /// Reads any image macOS knows, turned the way the camera meant it.
    public static func open(_ url: URL) throws -> CGImage {
        let data = try Files.read(url, limit: 256 << 20)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 8192,
              ] as CFDictionary)
        else { throw AppError.failed("This is not an image macOS can read: \(url.lastPathComponent)") }
        return image
    }

    public init(_ image: CGImage, width: Int, height: Int, fit: Fit) throws {
        self.width = width; self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let w = CGFloat(width), h = CGFloat(height), iw = CGFloat(image.width), ih = CGFloat(image.height)
        var size = CGSize(width: w, height: h)
        if fit != .stretch {
            let s = fit == .fill ? max(w / iw, h / ih) : min(w / iw, h / ih)
            size = CGSize(width: iw * s, height: ih * s)
        }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        let ok = pixels.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info) else { return false }
            c.setFillColor(red: 0, green: 0, blue: 0, alpha: 1) // behind bars and transparent parts
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: (w - size.width) / 2, y: (h - size.height) / 2, width: size.width, height: size.height))
            return true
        }
        guard ok else { throw AppError.failed("The image could not be converted.") }
        for i in stride(from: 3, to: pixels.count, by: 4) { pixels[i] = 255 }
    }

    private init(width: Int, height: Int, pixels: [UInt8]) { self.width = width; self.height = height; self.pixels = pixels }

    /// The console's screen is built in upright, so hekate wants its boot logo turned.
    public func turnedCounterclockwise() -> Picture {
        var out = [UInt8](repeating: 0, count: pixels.count)
        for y in 0..<height {
            for x in 0..<width {
                let from = (y * width + x) * 4, to = ((width - 1 - x) * height + y) * 4
                for i in 0..<4 { out[to + i] = pixels[from + i] }
            }
        }
        return Picture(width: height, height: width, pixels: out)
    }

    /// 32-bit BMP with the last line first, the only kind hekate's boot logo accepts.
    public var bmp: Data {
        var d = Data("BM".utf8)
        func u32(_ v: Int) { for i in 0..<4 { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
        func u16(_ v: Int) { for i in 0..<2 { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
        u32(54 + pixels.count); u32(0); u32(54)
        u32(40); u32(width); u32(height); u16(1); u16(32); u32(0); u32(pixels.count); u32(2834); u32(2834); u32(0); u32(0)
        for y in (0..<height).reversed() { d.append(contentsOf: pixels[(y * width * 4)..<((y + 1) * width * 4)]) }
        return d
    }

    /// Baseline JPEG; the theme installer can't read progressive ones.
    public func jpeg(quality: Double = 0.92) throws -> Data {
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
        let out = NSMutableData()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)
        else { throw AppError.failed("The image could not be converted.") }
        CGImageDestinationAddImage(dest, image, [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: false],
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw AppError.failed("The image could not be converted.") }
        guard JPEG(out as Data)?.baseline == true else { throw AppError.failed("macOS did not write a baseline JPEG.") }
        return out as Data
    }
}

/// Just enough of a JPEG to check what the installer needs.
public struct JPEG {
    public let width: Int, height: Int, baseline: Bool
    public init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var i = 2
        while i + 9 < b.count {
            guard b[i] == 0xFF else { return nil }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }
            // The frame headers C0 to CF, without C4, C8 and CC, which are tables.
            if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                height = Int(b[i + 5]) << 8 | Int(b[i + 6]); width = Int(b[i + 7]) << 8 | Int(b[i + 8])
                baseline = marker == 0xC0
                return
            }
            i += 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
        }
        return nil
    }
}

/// Reads the size of a BMP that hekate would accept.
public func bmpSize(_ data: Data) -> (width: Int, height: Int)? {
    let b = [UInt8](data.prefix(54))
    guard b.count == 54, b[0] == 0x42, b[1] == 0x4D, b[28] == 32 else { return nil }
    func u32(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
    let w = u32(18), h = u32(22)
    guard w > 0, h > 0, w <= 1280, h <= 1280, u32(2) <= data.count, u32(2) - u32(10) >= w * h * 4 else { return nil }
    return (w, h)
}
