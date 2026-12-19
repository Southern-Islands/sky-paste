import SwiftUI

// Finder-style categories. These are dynamic system hues, independent of Finder preferences.
enum CardTag: CaseIterable {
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

}

// Resolve once in the requested appearance. Use the same opaque surface for drawing
// and contrast calculations, even when rendering light cards on a dark desktop.
struct CardHeader {
    let surface: NSColor
    let ink: NSColor
    let chipSurface: NSColor
    let increased: Bool
    var labelSurface: NSColor { increased ? chipSurface : surface }

    @ViewBuilder func backplate(scale: CGFloat) -> some View {
        if increased {
            RoundedRectangle(cornerRadius: 4 * scale)
                .fill(Color(nsColor: chipSurface)).padding(-2 * scale)
        }
    }

    init(tag hue: CardTag, appearance: NSAppearance, increased: Bool) {
        // NSAppearance.name can normalize increased contrast to the base appearance.
        self.increased = increased
        var resolved: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            resolved = hue.color.usingColorSpace(.sRGB)
        }
        guard let rgb = resolved else {
            surface = .gray
            ink = .black
            chipSurface = .white
            return
        }
        surface = rgb.withAlphaComponent(1)
        func linear(_ x: CGFloat) -> CGFloat {
            x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
        let useWhite = 1.05 / (luminance + 0.05) > (luminance + 0.05) / 0.05
        ink = useWhite ? .white : .black
        chipSurface = useWhite ? .black : .white
    }
}

// A stable target keeps a new action closure from invalidating unchanged cards.
@MainActor protocol CardButtonTarget: AnyObject {
    func activateCard(_ item: Clip)
}

private extension ClipImage {
    var spokenDimensions: String { "\(pixelWidth) by \(pixelHeight) pixels" }
}

struct Card: View {
    let item: Clip
    let active: Bool
    let layout: Placement
    var number: Int? = nil
    var badge: SourceBadge? = nil
    var focusHint: String? = nil
    var target: CardButtonTarget? = nil
    var fitHeight = false // Leave room for an inline shelf notice.
    @Environment(\.colorSchemeContrast) private var systemContrast
    #if OFFSCREEN
    var fixtureContrast: ColorSchemeContrast? = nil
    private var contrast: ColorSchemeContrast { fixtureContrast ?? systemContrast }
    #else
    private var contrast: ColorSchemeContrast { systemContrast }
    #endif
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // One shape for the clip, border, hit area and drag preview, so every corner matches.
    static func shape(for layout: Placement) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: layout.wide ? 19 : 16, style: .continuous)
    }

    var typeSymbol: String {
        if item.image != nil { return "photo" }
        if item.kind == "Link" { return "link" }
        if item.rich != nil { return "textformat" }
        return "text.alignleft"
    }

    // Decode only from body, once for both the card face and the native button.
    func makePresentation() -> (preview: ClipImage?, buttonLabel: String) {
        let label = SourcePresentation(item, badge, focusHint: focusHint).accessibilityLabel(for: item)
        guard let data = item.image, let preview = ClipImage(data, size: 760) else {
            return (nil, label)
        }
        return (preview, label + ", " + preview.spokenDimensions)
    }

    var body: some View {
        let presentation = makePresentation()
        if let target {
            Button { target.activateCard(item) } label: { face(presentation.preview) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: presentation.buttonLabel))
        } else {
            face(presentation.preview)
        }
    }

    @ViewBuilder private func face(_ preview: ClipImage?) -> some View {
        let dark = scheme == .dark
        let iconSize = ceil(26 * layout.scale)
        let appearance = NSAppearance(named: contrast == .increased
            ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (dark ? .darkAqua : .aqua)) ?? NSApp.effectiveAppearance
        let source = SourcePresentation(item, badge, focusHint: focusHint)
        let header = CardHeader(tag: source.tag, appearance: appearance, increased: contrast == .increased)
        let shape = Self.shape(for: layout)
        let inset: CGFloat = layout.wide ? 15 : 12
        let label = Font.system(size: layout.labelSize)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7 * layout.scale) {
                // A corroborated source icon when there is one. Otherwise a quiet type glyph
                // on the neutral header. The type label is always shown.
                Group {
                    if let badge = source.badge {
                        Image(nsImage: badge.icon).renderingMode(.original).resizable().scaledToFit()
                            .help(source.label)
                    } else {
                        Image(systemName: typeSymbol).font(.system(size: layout.labelSize, weight: .semibold))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(Color(nsColor: header.ink).opacity(header.increased ? 1 : 0.8))
                    }
                }
                .frame(width: iconSize, height: iconSize)
                .accessibilityHidden(true)
                Text(item.kind).fontWeight(.semibold).lineLimit(1).layoutPriority(1)
                    .background { header.backplate(scale: layout.scale) }
                Spacer(minLength: 2)
                if item.pinned {
                    Image(systemName: "pin.fill").help(item.board ?? "")
                        .background { header.backplate(scale: layout.scale) }
                }
                ZStack(alignment: .trailing) {
                    // Refresh on the clip's own minute boundaries while the card is shown.
                    TimelineView(.periodic(from: item.date, by: 60)) { _ in
                        Text(verbatim: AgeLabel.text(for: item.date, now: Date()))
                    }
                    .font(label).lineLimit(1)
                    .background { header.backplate(scale: layout.scale) }
                    .opacity(number == nil ? 1 : 0)
                    if let number {
                        Text("⌘\(number)").monospacedDigit().fontWeight(.bold).fixedSize()
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(Color(nsColor: header.chipSurface), in: .capsule)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.10), value: number)
            }
            .font(.system(size: layout.labelSize + 1))
            .padding(.horizontal, inset)
            .frame(height: ceil(42 * layout.scale))
            .foregroundStyle(Color(nsColor: header.ink))
            .background(Color(nsColor: header.surface))
            .overlay(alignment: .bottom) { Divider() }
            VStack(alignment: .leading, spacing: 6) {
                if !item.title.isEmpty {
                    Text(verbatim: item.title).font(label.bold()).lineLimit(1)
                }
                if let preview {
                    Image(nsImage: preview.image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    Text(verbatim: preview.dimensions)
                        .font(label).foregroundStyle(.primary.opacity(header.increased ? 1 : 0.82))
                        .lineLimit(1).frame(maxWidth: .infinity)
                        .accessibilityLabel(Text(verbatim: preview.spokenDimensions))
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
                    let details = source.label + (item.board.map { " · " + $0 } ?? "")
                    Text(verbatim: details).lineLimit(1).help(details)
                    Spacer(minLength: 2)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))
                        .fixedSize()
                }.font(label).foregroundStyle(.primary.opacity(header.increased ? 1 : 0.82))
            }.padding(inset)
        }
        .frame(width: layout.cardWidth, height: fitHeight ? nil : layout.cardHeight)
        .frame(maxHeight: fitHeight ? layout.cardHeight : nil)
        .background(.background)
        .clipShape(shape)
        // Drawn inside the card bounds, so selection never grows the card or gets clipped.
        .overlay(shape.strokeBorder(active ? Color.accentColor : .primary.opacity(contrast == .increased ? 0.65 : 0.15),
                                    lineWidth: active ? 3 : 1))
        .contentShape(.interaction, shape)
        .contentShape(.dragPreview, shape)
    }
}
