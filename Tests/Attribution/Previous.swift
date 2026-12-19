// Test-only snapshot of the captured baseline before badge changes.
import SwiftUI

// Finder-style categories. These are dynamic system hues, independent of Finder preferences.
enum OldTag: CaseIterable {
    case red, orange, yellow, green, blue, purple, gray
    var color: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .gray: .systemGray
        }
    }

    // Only the symbol sits on saturated color. Pick the higher-contrast foreground.
    func symbolColor(in appearance: NSAppearance) -> NSColor {
        var result = NSColor.black
        appearance.performAsCurrentDrawingAppearance {
            guard let rgb = color.usingColorSpace(.sRGB) else { return }
            func linear(_ x: CGFloat) -> CGFloat {
                x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
            if 1.05 / (luminance + 0.05) > (luminance + 0.05) / 0.05 { result = .white }
        }
        return result
    }
}

struct OldCard: View {
    let item: Clip
    let active: Bool
    let layout: Placement
    var number: Int? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var style: (String, OldTag) {
        if item.image != nil { return ("photo", .purple) }
        if item.kind == "Link" { return ("link", .blue) }
        if item.rich != nil { return ("textformat", .orange) }
        switch item.source {
        case "Notes": return ("note.text", .yellow)
        case "Xcode": return ("chevron.left.forwardslash.chevron.right", .green)
        case "Calendar": return ("calendar", .red)
        case "Mail": return ("envelope", .blue)
        default: return ("text.alignleft", .gray)
        }
    }
    var body: some View {
        let (icon, tint) = style
        let dark = scheme == .dark
        let appearance = NSAppearance(named: contrast == .increased
            ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (dark ? .darkAqua : .aqua)) ?? NSApp.effectiveAppearance
        let radius: CGFloat = layout.wide ? 19 : 16
        let inset: CGFloat = layout.wide ? 16 : 13
        let label = Font.system(size: layout.labelSize)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: layout.labelSize, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(Color(nsColor: tint.symbolColor(in: appearance)))
                    .frame(width: ceil(28 * layout.scale), height: ceil(28 * layout.scale))
                    .background(Color(nsColor: tint.color), in: .circle)
                    .accessibilityHidden(true)
                Text(item.kind).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 2)
                if item.pinned { Image(systemName: "pin.fill").help(item.board ?? "") }
                ZStack(alignment: .trailing) {
                    Text(item.date, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                        .font(label).lineLimit(1).opacity(number == nil ? 1 : 0)
                    if let number {
                        Text("⌘\(number)").monospacedDigit().fontWeight(.bold)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(.background, in: .capsule)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.10), value: number)
            }
            .font(.system(size: layout.labelSize + 2))
            .padding(.horizontal, inset)
            .frame(height: ceil(46 * layout.scale))
            .foregroundStyle(Color(nsColor: .labelColor))
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .bottom) { Divider() }
            VStack(alignment: .leading, spacing: 6) {
                if !item.title.isEmpty {
                    Text(verbatim: item.title).font(label.bold()).lineLimit(1)
                }
                if let data = item.image, let image = ClipImage.preview(data, size: 760) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    if let host = item.linkHost {
                        Label { Text(verbatim: host).lineLimit(1) } icon: { Image(systemName: "globe") }
                            .font(.system(size: layout.previewSize, weight: .semibold))
                    }
                    Text(verbatim: String(item.text.prefix(400)))
                        .font(.system(size: layout.previewSize))
                        .lineSpacing(3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
                }
                HStack {
                    Text(verbatim: item.source).lineLimit(1)
                    if let name = item.board {
                        Text("·")
                        Text(verbatim: name).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))
                        .fixedSize()
                }.font(label).foregroundStyle(.secondary)
            }.padding(inset)
        }
        .frame(width: layout.cardWidth, height: layout.cardHeight)
        .background(.background)
        .clipShape(.rect(cornerRadius: radius))
        .overlay(RoundedRectangle(cornerRadius: radius).stroke(active ? Color.accentColor : .primary.opacity(contrast == .increased ? 0.65 : 0.15), lineWidth: active ? 3 : 1))
        .contentShape(.rect)
    }
}
