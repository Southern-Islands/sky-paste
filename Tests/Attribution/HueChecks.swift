import AppKit

@main enum HueChecks {
    static func sample(_ left: [UInt8], _ right: [UInt8], _ count: Int) -> CardTag {
        let pixels = (0..<1024).flatMap { $0 < count ? left : right }
        let cg = CGImage(width: 32, height: 32, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 128,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil,
                         shouldInterpolate: false, intent: .defaultIntent)!
        return IconHue.classify(cg)
    }
    @MainActor static func main() {
        precondition(NSApp == nil)
        let white: [UInt8] = [255,255,255,255], red: [UInt8] = [240,20,25,255], blue: [UInt8] = [0,125,255,255]
        let colors: [(CardTag,[UInt8])] = [
            (.blue,blue),(.red,red),(.yellow,[245,215,0,255]),(.orange,[252,137,0,255]),
            (.purple,[161,35,196,255]),(.green,[20,230,90,255]),(.gray,[110,111,125,255])
        ]
        for (tag, color) in colors { precondition(sample(color, white, 640) == tag) }
        precondition(IconHue.classify(nil) == .gray)
        precondition(sample(red, white, 40) == .gray)
        precondition(sample(red, white, 41) == .red)
        precondition(sample(red, blue, 512) == .gray)
        precondition(sample(red, blue, 614) == .gray)
        precondition(sample(red, blue, 615) == .red)
        precondition(sample([150,0,0,150], blue, 900) == .blue)
        precondition(sample([0,0,0,0], white, 980) == .gray)
        print("15 synthetic hue cases passed")
        precondition(NSApp == nil)
    }
}
