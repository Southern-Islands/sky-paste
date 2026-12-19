import SwiftUI

@main enum PaletteChecks {
    static func rgb(_ color: NSColor) -> [CGFloat] {
        let c = color.usingColorSpace(.sRGB)!
        return [c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent]
    }
    static func ratio(_ ink: NSColor, _ surface: NSColor) -> CGFloat {
        func luminance(_ values: [CGFloat]) -> CGFloat {
            let c = values.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return c[0]*0.2126 + c[1]*0.7152 + c[2]*0.0722
        }
        let a = rgb(ink), b = rgb(surface)
        let front = luminance((0..<3).map { a[$0]*a[3] + b[$0]*(1-a[3]) })
        let back = luminance(b)
        return (max(front,back)+0.05)/(min(front,back)+0.05)
    }
    @MainActor static func main() {
        precondition(NSApp == nil)
        let symbols = [
            "clipboard","exclamationmark.triangle","photo","link","textformat","note.text",
            "chevron.left.forwardslash.chevron.right","calendar","envelope","text.alignleft",
            "pin.fill","globe","mountain.2.fill","lock.trianglebadge.exclamationmark",
            "chevron.left","play.fill","pause.fill","trash","gearshape","ellipsis.circle",
            "xmark","rectangle.stack","doc.on.doc","eye","pin.slash","pin","square.stack","chevron.down"
        ]
        for symbol in symbols {
            precondition(NSImage(systemSymbolName:symbol, accessibilityDescription:nil) != nil, "Missing symbol: \(symbol)")
        }
        print("Resolved",symbols.count,"SF Symbols through AppKit")
        for name: NSAppearance.Name in [.aqua,.darkAqua,.accessibilityHighContrastAqua,.accessibilityHighContrastDarkAqua] {
            let appearance = NSAppearance(named:name)!
            appearance.performAsCurrentDrawingAppearance {
                let high = name == .accessibilityHighContrastAqua || name == .accessibilityHighContrastDarkAqua
                let colors: [NSColor] = [.systemRed,.systemOrange,.systemYellow,.systemGreen,.systemBlue,.systemPurple,.systemGray]
                var minimum: CGFloat = 21
                for (tag, native) in zip(CardTag.allCases, colors) {
                    let header = CardHeader(tag: tag, appearance: appearance, increased: high)
                    precondition(rgb(header.surface) == rgb(native))
                    let label = ratio(header.ink,header.labelSurface)
                    let chip = ratio(header.ink,header.chipSurface)
                    precondition(label >= (high ? 7 : 4.5) && chip >= 4.5)
                    minimum = min(minimum,label)
                    print(name.rawValue,tag,String(format:"label %.3f chip %.3f",label,chip))
                }
                print(name.rawValue,String(format:"palette minimum %.3f",minimum))
            }
        }
        let items = [Clip(text:"Market list",source:"Notes"),Clip(text:"https://synthetic.invalid",source:"Safari"),
                     Clip(text:"Sample",source:"Xcode"),Clip(text:"Meeting",source:"Calendar")]
        for scheme: ColorScheme in [.light,.dark] {
            let view = HStack {
                ForEach(items) { Card(item:$0,active:false,layout:Placement(width:1440,height:900)) }
            }.padding(8).environment(\.colorScheme,scheme)
            let cg = ImageRenderer(content:view).cgImage!
            let png = NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!
            try! png.write(to:URL(fileURLWithPath:".build/preview/\(scheme).png"))
        }
        checkSelectedCorners()
        precondition(NSApp == nil)
    }

    // The selected border is one shape with the card. Its four corners must mirror
    // each other, and nothing may be drawn outside the card bounds.
    @MainActor static func checkSelectedCorners() {
        let clips = [Clip(text:"Fictional last card",source:"Notes"),
                     Clip(text:"https://synthetic.invalid/route",source:"Safari", board:"Pinned")]
        for scale: CGFloat in [1, 1.5] {
            for scheme: ColorScheme in [.light, .dark] {
                for clip in clips {
                    let layout = Placement(width:1440, height:900, scale:scale)
                    let pad = 4
                    let view = Card(item:clip, active:true, layout:layout)
                        .padding(CGFloat(pad)).background(Color(nsColor:.windowBackgroundColor))
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content:view)
                    renderer.scale = 2
                    let cg = renderer.cgImage!
                    let w = cg.width, h = cg.height
                    var rgba = [UInt8](repeating:0, count:w*h*4)
                    rgba.withUnsafeMutableBytes { bytes in
                        let context = CGContext(data:bytes.baseAddress, width:w, height:h, bitsPerComponent:8, bytesPerRow:w*4,
                            space:CGColorSpace(name:CGColorSpace.sRGB)!,
                            bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)!
                        context.draw(cg, in:CGRect(x:0,y:0,width:w,height:h))
                    }
                    func px(_ x:Int,_ y:Int) -> [Int] { let b = (y*w+x)*4; return [Int(rgba[b]),Int(rgba[b+1]),Int(rgba[b+2])] }
                    let edge = pad*2
                    // Reference: the border's middle on the left edge.
                    let accent = px(edge+2, h/2)
                    let background = px(1, 1)
                    func near(_ a:[Int],_ b:[Int]) -> Bool { zip(a,b).allSatisfy { abs($0-$1) <= 40 } }
                    precondition(!near(accent, background), "Selection border missing")
                    // Outside the card: only background, including around the last card's corners.
                    for y in 0..<h { for x in 0..<w where x < edge-1 || y < edge-1 || x >= w-edge+1 || y >= h-edge+1 {
                        precondition(near(px(x,y), background), "Drawn outside card at \(x),\(y)")
                    } }
                    // Ring masks in each corner, mirrored to the top-left orientation.
                    let side = Int(40*scale)
                    func mask(flipX:Bool, flipY:Bool) -> [Bool] {
                        var out = [Bool]()
                        for j in 0..<side { for i in 0..<side {
                            let x = flipX ? w-edge-1-i : edge+i
                            let y = flipY ? h-edge-1-j : edge+j
                            out.append(near(px(x,y), accent))
                        } }
                        return out
                    }
                    let corners = [mask(flipX:false,flipY:false), mask(flipX:true,flipY:false),
                                   mask(flipX:false,flipY:true), mask(flipX:true,flipY:true)]
                    for (index, corner) in corners.enumerated().dropFirst() {
                        let differing = zip(corners[0], corner).filter { $0 != $1 }.count
                        precondition(differing <= side/2, "Corner \(index) differs by \(differing) pixels at \(scale) \(scheme)")
                    }
                    if clip.board == nil {
                        let png = NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!
                        let url = URL(fileURLWithPath:".build/preview/selected-\(Int(scale*100))-\(scheme).png")
                        precondition((try? png.write(to:url)) != nil, "Preview write failed")
                    }
                }
            }
        }
        print("Selected card corners match at 100 and 150 percent, light and dark, with nothing drawn outside")
    }
}
