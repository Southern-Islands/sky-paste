import SwiftUI

struct Card: View {
    let item: Clip
    let active: Bool
    let layout: Placement
    @Environment(\.colorSchemeContrast) private var contrast
    var style: (String, Color) {
        if item.image != nil { return ("photo", .purple) }
        if item.kind == "Link" { return ("link", .blue) }
        if item.rich != nil { return ("textformat", .pink) }
        switch item.source {
        case "Notes": return ("note.text", .orange)
        case "Xcode": return ("chevron.left.forwardslash.chevron.right", .indigo)
        case "Calendar": return ("calendar", .red)
        case "Mail": return ("envelope", .blue)
        default: return ("text.alignleft", .teal)
        }
    }
    var body: some View {
        let wide = layout.wide
        let (icon, tint) = style
        let radius: CGFloat = wide ? 23 : 18
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: wide ? 21 : 17, weight: .semibold))
                    .frame(width: wide ? 44 : 34, height: wide ? 44 : 34)
                    .background(tint.opacity(0.24), in: .rect(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.kind).font(.system(size: wide ? 19 : 16, weight: .semibold))
                    Text(verbatim: item.source).font(.system(size: wide ? 15 : 13)).lineLimit(1)
                }
                Spacer(minLength: 2)
                if item.pinned { Image(systemName: "pin.fill").help(item.board ?? "") }
                Text(item.date, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                    .font(.system(size: wide ? 15 : 13)).lineLimit(1)
            }
            .padding(.horizontal, wide ? 20 : 14).padding(.vertical, wide ? 14 : 10)
            .background(tint.opacity(0.19))
            VStack(alignment: .leading, spacing: 8) {
                if !item.title.isEmpty { Text(verbatim: item.title).font(.title3.bold()).lineLimit(1) }
                if let data = item.image, let image = ClipImage.preview(data, size: 760) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    if let host = item.linkHost {
                        Label { Text(verbatim: host).lineLimit(1) } icon: { Image(systemName: "globe") }
                            .font(.system(size: wide ? 20 : 17, weight: .semibold))
                    }
                    Text(verbatim: String(item.text.prefix(400)))
                        .font(.system(size: wide ? 21 : 17))
                        .lineSpacing(wide ? 5 : 3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
                }
                HStack {
                    if let name = item.board { Text(verbatim: name).lineLimit(1) }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))
                }.font(.system(size: wide ? 15 : 13)).foregroundStyle(.secondary)
            }.padding(wide ? 20 : 15)
        }
        .frame(width: layout.cardWidth, height: layout.cardHeight)
        .background(.background)
        .clipShape(.rect(cornerRadius: radius))
        .overlay(RoundedRectangle(cornerRadius: radius).stroke(active ? Color.accentColor : .primary.opacity(contrast == .increased ? 0.65 : 0.15), lineWidth: active ? 3 : 1))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(item.kind), \(item.source), \(item.title.isEmpty ? String(item.text.prefix(90)) : item.title)"))
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}
