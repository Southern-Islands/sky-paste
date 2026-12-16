import SwiftUI

struct Card: View {
    let item: Clip
    let active: Bool
    var icon: String { item.image != nil ? "photo" : item.kind == "Link" ? "link" : "text.alignleft" }
    var tint: Color { item.image != nil ? .purple : item.kind == "Link" ? .blue : .teal }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.headline).foregroundStyle(tint)
                    .frame(width: 28, height: 28).background(tint.opacity(0.12), in: .circle)
                Text(item.kind).fontWeight(.semibold)
                Spacer()
                if item.pinned { Image(systemName: "pin.fill").foregroundStyle(.secondary).help(item.board ?? "") }
                Text(item.date, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                    .foregroundStyle(.secondary).font(.callout)
            }
            if !item.title.isEmpty { Text(verbatim: item.title).font(.headline).lineLimit(1) }
            if let data = item.image, let image = ClipImage.preview(data, size: 540) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(verbatim: String(item.text.prefix(400))).font(.system(size: 15))
                    .lineSpacing(3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
            }
            Divider()
            HStack {
                Text(verbatim: item.source).lineLimit(1)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))
            }.font(.callout).foregroundStyle(.secondary)
        }
        .padding(17).frame(width: 268, height: 233)
        .background(.background, in: .rect(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(active ? Color.accentColor : .primary.opacity(0.10), lineWidth: active ? 2.5 : 1))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}
