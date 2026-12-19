import CoreGraphics

// Only for artwork from a known local bundle whose ID matches the attributed app.
// The app name, clip contents and the appearance never enter the classifier.
enum IconHue {
    static let side = 32
    static func classify(_ image: CGImage?, backgrounds: (CardTag) -> [[UInt8]] = { _ in [] }) -> CardTag {
        guard let image, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return .gray }
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { pixels -> Bool in
            guard let canvas = CGContext(data: pixels.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: 4 * side, space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            canvas.interpolationQuality = .high
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return .gray }
        var counts: [CardTag: Int] = [:]
        var votes = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            guard bytes[i + 3] >= 192 else { continue }
            let r = Double(bytes[i]), g = Double(bytes[i + 1]), b = Double(bytes[i + 2])
            let peak = max(r, g, b)
            let spread = peak - min(r, g, b)
            guard spread >= 48 else { continue } // Ignore near-grays, shadows and white.
            let sector: Double
            if peak == r { sector = (g - b) / spread }
            else if peak == g { sector = 2 + (b - r) / spread }
            else { sector = 4 + (r - g) / spread }
            let degrees = (sector < 0 ? sector + 6 : sector) * 60
            let tag: CardTag
            switch degrees {
            case 15..<44: tag = .orange
            case 44..<75: tag = .yellow
            case 75..<170: tag = .green
            case 170..<255: tag = .blue
            case 255..<335: tag = .purple
            default: tag = .red
            }
            counts[tag, default: 0] += 1
            votes += 1
        }
        // A tiny accent or evenly split palette is insufficient evidence for one color.
        guard votes * 100 >= side * side * 4 else { return .gray }
        guard let tag = CardTag.allCases.first(where: { counts[$0, default: 0] * 5 >= votes * 3 })
        else { return .gray }
        // Avoid losing a nearly solid icon against its matching system hue.
        // Keep the artwork untouched and use the neutral surface in every appearance.
        for rgb in backgrounds(tag) {
            var solid = 0, distinct = 0
            for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] >= 192 {
                solid += 1
                if (0..<3).contains(where: { abs(Int(bytes[i + $0]) - Int(rgb[$0])) > 48 }) {
                    distinct += 1
                }
            }
            if distinct * 6 < solid { return .gray }
        }
        return tag
    }
}
