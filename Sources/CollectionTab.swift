import SwiftUI

struct CollectionStyle: ButtonStyle {
    let selected: Bool
    var targeted = false
    var split = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .font(.body.weight(.medium))
            .padding(.leading, split ? 0 : 12)
            .padding(.trailing, 12)
            .frame(minWidth: split ? 32 : nil)
            .frame(height: 32)
            .foregroundStyle(selected || targeted ? Color.white : .primary)
            .background(split && !configuration.isPressed ? Color.clear :
                selected || targeted ? Color.accentColor : .primary.opacity(configuration.isPressed ? 0.18 : 0.07), in: Capsule())
            .contentShape(Capsule())
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DropHint: Equatable {
    let destination: ClipDestination
    let status: ClipDrop
}

struct CollectionTab: View {
    @ObservedObject var s: Shelf
    let destination: ClipDestination
    @Binding var hint: DropHint?
    private var hover: ClipDrop? { hint?.destination == destination ? hint?.status : nil }

    private var isStack: Bool { destination == .stack }
    private var isPinned: Bool { destination == .board("Pinned") }

    private func source(_ session: DropSession) -> [UUID] {
        guard session.itemsCount == 1 else { return [] }
        return session.localSession?.draggedItemIDs(for: UUID.self) ?? []
    }

    private var custom: Bool { !isStack && !isPinned }
    private var selected: Bool {
        if custom { return s.tab == "Pinned" && s.boardFilter == destination.name }
        return s.tab == (isStack ? "Stack" : "Pinned")
    }

    private var title: some View {
        Button {
            s.tab = isStack ? "Stack" : "Pinned"
            s.boardFilter = isStack || isPinned ? "" : destination.name
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: destination.name).frame(maxWidth: 150)
                if isStack {
                    Text("\(s.library.stack.count)").monospacedDigit()
                        .padding(.horizontal, 5)
                        .frame(minWidth: 20, minHeight: 18)
                        .background(selected || hover == .add ? Color.black.opacity(0.19) : Color.primary.opacity(0.10),
                                    in: Capsule())
                }
            }.fixedSize()
        }
        .buttonStyle(CollectionStyle(selected: selected, targeted: hover == .add, split: custom))
    }

    var body: some View {
        HStack(spacing: 0) {
            if custom {
                BoardColorPicker(shelf: s, name: destination.name, selected: selected || hover == .add)
                    .frame(width: 28, height: 32)
            }
            title
        }
        .background(custom ? (selected || hover == .add ? Color.accentColor : .primary.opacity(0.07)) : .clear, in: Capsule())
        .overlay {
            if hover != nil {
                Capsule().strokeBorder(hover == .add ? Color.primary : .orange, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .help(s.tab == "History" ? "Drag a History card here to add it to \(destination.name)" : destination.name)
        .dropDestination(for: HistoryCardDrop.self, isEnabled: s.tab == "History") { items, session in
            guard items.count == 1 else { return }
            s.acceptDrop(source(session), into: destination)
        }
        .dropConfiguration { session in
            let ids = source(session)
            guard !ids.isEmpty else { return DropConfiguration(operation: .cancel) }
            let status = s.dropStatus(for: ids, into: destination)
            return DropConfiguration(operation: status == .add ? .copy : .forbidden)
        }
        .onDropSessionUpdated { session in
            switch session.phase {
            case .entering, .active:
                let ids = source(session)
                guard !ids.isEmpty else { return }
                let status = s.dropStatus(for: ids, into: destination)
                if status != hover {
                    hint = DropHint(destination: destination, status: status)
                }
            default:
                if hover != nil { hint = nil }
            }
        }
    }
}
