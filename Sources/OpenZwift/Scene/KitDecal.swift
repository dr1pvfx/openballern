import CoreText
import CryptoKit
import Foundation
import ImageIO

/// Decals live on the same joint as the surface below them. Horizontal ink
/// runs are split into short strips to follow the curve of a sleeve or rim.
struct KitDecal {
    let width: Int
    let pixels: [Bool]
    var height: Int { pixels.count / width }

    static let openballern = "OpenBallern"
    static let symbols = [openballern, "Peak", "Sun", "Wings", "Chain", "Chevron", "Diamond", "Cross"]

    // Older kits can contain the built-in name or its pixels saved as custom artwork.
    private static let legacyMaskDigest = "XExt6jCmcPWYL3zpuM6AbFMR/IrnMloHm69LjDmWacw="

    static func normalizedLogo(_ value: String) -> String {
        if value == "Bolt" { return openballern }
        guard value.hasPrefix("mask:"), value.utf8.count == 177 else { return value }
        if value == openballernMask { return openballern }
        if let data = Data(base64Encoded:String(value.dropFirst(5))),
           Data(SHA256.hash(data:data)).base64EncodedString() == legacyMaskDigest { return openballern }
        return value
    }

    static let openballernMask = brandDecal.packed

    private static let brandDecal: Self = {
        let side = 32
        var ink = [UInt8](repeating: 0, count: side * side)
        ink.withUnsafeMutableBytes { pixels in
            let context = CGContext(data:pixels.baseAddress,width:side,height:side,bitsPerComponent:8,
                                    bytesPerRow:side,space:CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo:CGImageAlphaInfo.none.rawValue)!
            context.translateBy(x:1.5,y:CGFloat(side))
            context.scaleBy(x:1,y:-1)
            BallernMark.draw(in:context,side:CGFloat(side),monochrome:true)
        }
        return Self(width:side,pixels:ink.map { $0 >= 128 })
    }()

    static func logo(_ value: String) -> Self {
        let value = normalizedLogo(value)
        if value == openballern { return brandDecal }
        if let custom = unpack(value) { return custom }
        let bits = (0..<1024).map { index -> Bool in
            let x = Double(index % 32) - 15.5, y = Double(index / 32) - 15.5
            let a = abs(x), b = abs(y)
            switch value {
            case "Peak":
                return y > a*1.52-12 && y < a*1.52-4 || (y > a*1.52+1 && y < 11)
            case "Sun":
                let r = hypot(x,y)
                return r < 8 || r > 10 && r < 15 && cos(atan2(y,x)*10) > -0.15
            case "Wings":
                return a < 15 && a > 1 && y > -a*0.61-3 && y < 13-a*0.81
                    && Int(y+a*0.61+3)%6 < 4
            case "Chain":
                return abs(hypot(a-6,y)-6.5) <= 2
            case "Chevron":
                return a < 14 && (abs(y-a*0.75+11) < 3 || abs(y-a*0.75-1) < 3)
            case "Diamond":
                return a+b < 5 || (a+b >= 9 && a+b < 16)
            case "Cross":
                return (a <= 4 && b < 14) || (b <= 4 && a < 14)
            default: return false
            }
        }
        return Self(width:32, pixels:bits)
    }

    var packed: String {
        guard width == 32, height == 32 else { return "" }
        var data = Data(count:128)
        for i in pixels.indices where pixels[i] { data[i/8] |= 128 >> (i%8) }
        return "mask:" + data.base64EncodedString()
    }

    static func unpack(_ value: String) -> Self? {
        guard value.utf8.count == 177, value.hasPrefix("mask:"),
              let data = Data(base64Encoded:String(value.dropFirst(5))), data.count == 128 else { return nil }
        return Self(width:32, pixels:(0..<1024).map { data[$0/8] & (128 >> ($0%8)) != 0 })
    }

    /// Convert a user-chosen image to a single tintable badge. No original
    /// image, metadata or path survives this conversion.
    static func badge(from url: URL) throws -> Self {
        guard let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= 16_777_216,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:32] as CFDictionary),
              let ctx = CGContext(data:nil, width:32, height:32, bitsPerComponent:8, bytesPerRow:128,
                                  space:CGColorSpaceCreateDeviceRGB(), bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = ctx.data else { throw CocoaError(.fileReadCorruptFile) }
        let x = (32-image.width)/2, y = (32-image.height)/2
        defer { withExtendedLifetime(ctx) {} }
        ctx.clear(CGRect(x:0,y:0,width:32,height:32))
        ctx.draw(image, in:CGRect(x:x,y:y,width:image.width,height:image.height))
        let bytes = raw.assumingMemoryBound(to:UInt8.self)
        var mask = [Bool](repeating:false,count:1024)
        var opaque = 0, dark = 0
        for i in 0..<1024 where bytes[i*4+3] >= 100 {
            opaque += 1
            if Int(bytes[i*4])*3 + Int(bytes[i*4+1])*6 + Int(bytes[i*4+2]) < 1300 { dark += 1 }
        }
        let silhouette = opaque < image.width * image.height * 97 / 100
        for i in 0..<1024 where bytes[i*4+3] >= 100 {
            let shade = Int(bytes[i*4])*3 + Int(bytes[i*4+1])*6 + Int(bytes[i*4+2])
            mask[i] = silhouette || ((shade < 1300) == (dark <= opaque/2))
        }
        guard mask.contains(true) else { throw CocoaError(.fileReadCorruptFile) }
        return Self(width:32,pixels:mask)
    }

    static func text(_ text: String) -> Self {
        let digit = text.count <= 4 && text.allSatisfy(\.isNumber)
        let font = CTFontCreateWithName("HelveticaNeue-CondensedBlack" as CFString, digit ? 52 : 24, nil)
        let attrs: [NSAttributedString.Key:Any] = [
            .init(kCTFontAttributeName as String):font,
            .init(kCTKernAttributeName as String):digit ? 1.8:0.6,
            .init(kCTForegroundColorFromContextAttributeName as String):true
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string:String(text.prefix(24)), attributes:attrs))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).integral
        let w = min(512,max(1,Int(bounds.width))), h = min(48,max(1,Int(bounds.height)))
        guard !bounds.isEmpty,
              let ctx = CGContext(data:nil, width:w, height:h, bitsPerComponent:8, bytesPerRow:w,
                                  space:CGColorSpaceCreateDeviceGray(), bitmapInfo:CGImageAlphaInfo.none.rawValue),
              let raw = ctx.data else { return Self(width:1,pixels:[false]) }
        defer { withExtendedLifetime(ctx) {} }
        ctx.setFillColor(gray:1,alpha:1)
        ctx.textPosition = CGPoint(x:-bounds.minX,y:-bounds.minY)
        CTLineDraw(line,ctx)
        let bytes = raw.assumingMemoryBound(to:UInt8.self)
        return Self(width:w, pixels:(0..<(w*h)).map { bytes[$0] >= 108 })
    }

    func draw(_ mesh: inout WorldMesh, color: UInt32, maxWidth: Float, maxHeight: Float, normal: V3,
              surface: (Float,Float) -> V3) {
        let pitch = min(maxWidth/Float(width),maxHeight/Float(height))
        let midX = Float(width)*0.5, midY = Float(height)*0.5
        for j in 0..<height {
            let y = (midY-Float(j))*pitch
            var i = 0
            while i < width {
                guard pixels[j*width+i] else { i += 1; continue }
                let start = i
                while i < width, i-start < 5, pixels[j*width+i] { i += 1 }
                let l = (Float(start)-midX)*pitch, r = (Float(i)-midX)*pitch
                mesh.quad(surface(l,y),surface(r,y),surface(r,y-pitch),surface(l,y-pitch),color,normal)
            }
        }
    }
}
