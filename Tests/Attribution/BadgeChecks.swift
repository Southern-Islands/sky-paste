import SwiftUI

@MainActor enum BadgeChecks {
    // This test renders a plain NSImage separately on the same opaque header.
    // Match the entire icon slot against the local ICNS reference.
    static func region<V: View>(_ view: V, density: Int, area: CGRect) -> [UInt8] {
        let renderer = ImageRenderer(content: view)
        renderer.scale = CGFloat(density)
        let crop = renderer.cgImage!.cropping(to: area)!
        let w = crop.width, h = crop.height
        precondition(w == Int(area.width) && h == Int(area.height))
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        rgba.withUnsafeMutableBytes { bytes in
            let buffer = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)!
            buffer.draw(crop, in: CGRect(x:0,y:0,width:w,height:h))
        }
        return rgba
    }

    static func verify(_ clip: Clip, scale: CGFloat, dark: Bool, increased: Bool, density: Int) {
        let layout = Placement(width:1024,height:740,scale:scale)
        // The source icon now leads the header, in place of the type glyph.
        let size = ceil(26 * scale)
        let height = ceil(42 * scale)
        let inset: CGFloat = layout.wide ? 15 : 12
        let scheme: ColorScheme = dark ? .dark : .light
        let contrast: ColorSchemeContrast = increased ? .increased : .standard
        let appearance = NSAppearance(named: increased
            ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (dark ? .darkAqua : .aqua))!
        let badge = Compare.mock.badge(for:clip)
        let color = CardHeader(tag:badge?.tag ?? .gray,appearance:appearance,increased:increased).surface
        let after = Card(item:clip,active:false,layout:layout,badge:badge,fixtureContrast:contrast)
            .environment(\.colorScheme,scheme)
        // Include a margin outside the image to catch shadows or a halo as well.
        let frame = CGRect(x:inset-2,y:floor((height-size)/2)-2,
                           width:size+4,height:size+5).applying(CGAffineTransform(scaleX:CGFloat(density),y:CGFloat(density)))
        let current = region(after,density:density,area:frame)
        guard clip.sourceApp != nil else {
            let other = Card(item:Clip(text:clip.text,source:"Unknown",date:clip.date),
                             active:false,layout:layout,fixtureContrast:contrast)
                .environment(\.colorScheme,scheme)
            precondition(badge == nil && current == region(other,density:density,area:frame))
            return
        }
        let artwork = NSImage(data:Compare.reference(clip.sourceApp!))!
        let plain = Image(nsImage:artwork).renderingMode(.original).resizable().aspectRatio(contentMode:.fit)
            .frame(width:size,height:size)
            .padding(.leading,inset)
            .frame(width:layout.cardWidth,height:height,alignment:.leading)
            .background(Color(nsColor:color))
            // Match the card canvas so native rasterization uses the same pixel origin.
            .frame(width:layout.cardWidth,height:layout.cardHeight,alignment:.top)
            .background(.background)
            .clipShape(Card.shape(for: layout))
            .environment(\.colorScheme,scheme)
        let expected = region(plain,density:density,area:frame)
        let changes = zip(current,expected).filter { $0 != $1 }.count
        precondition(changes == 0, "\(scale) \(density)x \(dark) \(increased) \(changes) channels differ from native")
    }
}
