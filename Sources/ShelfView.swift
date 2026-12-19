import SwiftUI

struct ShelfView: View {
    @ObservedObject var s: Shelf
    @ObservedObject private var artwork = SourceArtwork.shared
    @State private var confirmClear = false
    @State private var dropHint: DropHint?
    @ScaledMetric(relativeTo: .body) private var metricScale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var overflow = EdgeOverflow()
    var detail: Clip? { s.library.clips.first { $0.id == s.inspecting } }

    var body: some View {
        VStack(spacing: 8) {
            #if SHELF_GUI_FIXTURE
            // No header menus, search field, recovery, cards or drag destinations.
            if let item = detail, let draft = s.inspectorDraft {
                Inspector(s: s, clip: item, draft: draft).id(item.id)
            } else if s.settings {
                SettingsView(s: s, confirmClear: $confirmClear)
            }
            #else
            // Search starts 3 pt inside the row. Keep the total padding fixed for the cards.
            let topInset: CGFloat = s.storageProblem == nil && !s.settings && detail == nil ? 9 : 4
            header.frame(height: s.layout.toolbarHeight, alignment: .top)
                .padding(.top, topInset).padding(.bottom, 12 - topInset)
            if showsDraftNotice && (!s.settings || s.storageProblem != nil) {
                HStack {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    if s.draftQuitCancelled {
                        Text("Quit was cancelled to protect your draft. Try quitting again after Retry.")
                    }
                    if s.draftExpired {
                        Text("A clip expired. Its unsaved edits were discarded.")
                    }
                    Button("Dismiss") { s.dismissDraftNotice() }
                }
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if s.loading {
                ProgressView("Opening encrypted history…")
            } else if let flow = s.review {
                RecoveryPanel(flow: flow, scale: s.textScale, done: { s.finishReview() })
            } else if let problem = s.storageProblem {
                ContentUnavailableView {
                    Label("History unavailable", systemImage: "lock.trianglebadge.exclamationmark")
                } description: {
                    Text(problem)
                } actions: {
                    if s.reviewRequired {
                        Button("Review versions…") { s.reviewHistory() }
                    } else {
                        Button("Retry") { s.retryStorage() }
                    }
                    Button("Quit") { NSApp.terminate(nil) }
                }
            } else if let item = detail, let draft = s.inspectorDraft {
                Inspector(s: s, clip: item, draft: draft).id(item.id)
            } else if s.settings {
                SettingsView(s: s, confirmClear: $confirmClear)
            } else {
                history
            }
            #endif
        }
        #if SHELF_GUI_FIXTURE
        .padding(.top, 12)
        #endif
        .padding(.horizontal, 16).padding(.bottom, 12)
        .padding(.leading, s.layout.leftInset).padding(.trailing, s.layout.rightInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The frosted material stays. Reduce Transparency gets an opaque surface.
        .background {
            let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
            if reduceTransparency { shape.fill(Color(nsColor: .windowBackgroundColor)) }
            else { shape.fill(.regularMaterial) }
        }
        // VoiceOver's escape gesture follows the same route as the Escape key.
        .accessibilityAction(.escape) { s.back() }
        .overlay(alignment: .topLeading) {
            if let dropHint {
                Text(verbatim: dropHint.status.feedback(for: dropHint.destination)).font(.callout.bold())
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.leading, 20 + s.layout.leftInset)
                    .padding(.top, 16 + s.layout.toolbarHeight)
                    .allowsHitTesting(false)
            }
        }
        .writingToolsBehavior(.disabled).autocorrectionDisabled()
        .onChange(of: metricScale, initial: true) {
            guard s.metricScale != metricScale else { return }
            s.metricScale = metricScale
            #if !SHELF_GUI_FIXTURE
            if s.open { s.updateSize() }
            #endif
        }
        .onChange(of: s.tab) { s.message = "" }
        .alert("Couldn’t confirm copy", isPresented: Binding(
            get: { s.copyFailure != nil }, set: { if !$0 { s.copyFailure = nil } }
        ), presenting: s.copyFailure) { _ in
            Button("OK", role: .cancel) { s.copyFailure = nil }
        } message: { problem in
            Text(problem.explanation)
        }
        .alert("Clear all clips?", isPresented: $confirmClear) {
            Button("Clear All", role: .destructive) { s.library = Library(); s.boardFilter = "" }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This also removes pinned clips and the stack. This action can’t be undone.") }
    }

    private var showsDraftNotice: Bool { s.draftExpired || s.draftQuitCancelled }

    // A centered control group with status at the leading edge and actions at the
    // trailing edge. Both edges share the remaining width, which keeps the group centered.
    var header: some View {
        HStack(spacing: 12) {
            if s.storageProblem != nil {
                Spacer(minLength: 0).frame(maxWidth: .infinity)
                if let guidance = s.storageDraftGuidance {
                    Text(guidance).font(.callout.bold()).multilineTextAlignment(.center)
                        .layoutPriority(1)
                } else {
                    Text("Sky Paste").font(.title3.bold())
                }
                Spacer(minLength: 0).frame(maxWidth: .infinity)
            } else if s.settings || detail != nil {
                HStack(spacing: 10) {
                    Button { s.back() } label: { Label("Back", systemImage: "chevron.left") }
                        .buttonStyle(HeaderButtonStyle()).help("Back (Esc)")
                    // Messages, capacity, read-only and paused state stay visible here too.
                    status
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(s.settings ? "Settings" : s.readOnly == nil ? "Preview & Edit" : "Preview")
                    .font(.title3.bold()).fixedSize()
                HStack {
                    if s.settings { Button("Quit Sky Paste") { NSApp.terminate(nil) }.buttonStyle(HeaderButtonStyle()) }
                }.frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                status.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) {
                    collections
                    if s.tab == "Pinned" {
                        HStack(spacing: 0) {
                            if s.library.boardColors[s.boardFilter] != nil {
                                BoardColorPicker(shelf: s, name: s.boardFilter).frame(width: 28, height: 32)
                            }
                            Picker("Pinboard", selection: $s.boardFilter) {
                                Text("All Boards").tag("")
                                ForEach(s.boards, id: \.self) { name in Text(verbatim: name).tag(name) }
                            }.labelsHidden()
                        }.frame(maxWidth: 155)
                    }
                    Search(text: $s.query).frame(minWidth: 140, idealWidth: 240, maxWidth: 280)
                        .help("Find clips (⌘F)")
                }.layoutPriority(1)
                trailing.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }.controlSize(.large)
    }

    @ViewBuilder var status: some View {
        HStack(spacing: 10) {
            if s.demo {
                Text("Demo · In memory").foregroundStyle(.secondary).lineLimit(1)
                    .help("Synthetic clips only. Quitting clears the demo.")
            } else if s.paused {
                // Capture controls live in the ⋯ menu. The state stays visible here.
                Label("Paused", systemImage: "pause.circle.fill").foregroundStyle(.secondary).fixedSize()
                    .help("Capture is paused. Choose Resume Capture from the ⋯ menu.")
                    .accessibilityLabel("Capture paused")
            }
            if let readOnly = s.readOnly, s.storageProblem == nil {
                Label("Read-only", systemImage: "lock").fixedSize().help(readOnly).accessibilityHint(readOnly)
                Button("Retry") { s.retryStorage() }.buttonStyle(HeaderButtonStyle()).help(readOnly)
            }
            if let notice = s.capacityNotice {
                Menu {
                    Text(notice)
                    Button("Review Storage…") { s.showSettings() }
                    Button("Dismiss") { s.capacityNotice = nil }
                } label: {
                    Label(s.paused ? "Capture paused" : "Copy skipped", systemImage: "exclamationmark.triangle")
                }.menuStyle(.borderlessButton).fixedSize().help(notice).accessibilityHint(notice)
            } else if !s.message.isEmpty {
                Text(s.message).font(.callout).lineLimit(1).truncationMode(.tail).help(s.message)
            }
        }
    }

    @ViewBuilder var trailing: some View {
        HStack(spacing: 6) {
            if !s.demo, s.selectedIDs.count == 1 {
                ViewThatFits(in: .horizontal) {
                    Text(s.returnAction).fixedSize()
                    Text(s.canPaste ? "↩ Attempt paste" : "↩ Copy only").fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .accessibilityLabel(s.returnAction)
                .help(Text(s.returnHelp))
                .accessibilityHint(Text(s.returnHelp))
            }
            if s.canDelete && s.selectedIDs.count > 1 {
                Button("Delete \(s.selectedIDs.count) Clips…", systemImage: "trash") { s.requestDeletion() }
                    .buttonStyle(HeaderButtonStyle()).fixedSize()
            }
            Menu {
                if s.selectedIDs.count > 1 {
                    if s.canDelete {
                        Button("Delete \(s.selectedIDs.count) Clips…",systemImage:"trash",role:.destructive) { s.requestDeletion() }
                        Divider()
                    }
                } else if let item = s.current {
                    actions(item)
                    Divider()
                }
                if !s.demo {
                    Button(s.paused ? "Resume Capture" : "Pause Capture", systemImage: s.paused ? "play.fill" : "pause.fill") {
                        s.setCapture(s.paused)
                    }.disabled(s.readOnly != nil)
                }
                Button("Settings…", systemImage: "gearshape") { s.settings = true }
                Button("Close Shelf", systemImage: "xmark") { s.hide() }
                Divider()
                Button("Quit Sky Paste") { NSApp.terminate(nil) }
            } label: {
                // The label itself is the full hit target, not only the glyph.
                Image(systemName: "ellipsis").imageScale(.large).fontWeight(.medium)
                    .frame(width: 34, height: 34).contentShape(Rectangle())
                    .accessibilityLabel("Actions and Settings")
            }
            .menuStyle(.button).buttonStyle(HeaderButtonStyle()).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Actions and Settings")
            .help("Clip actions, capture, Settings (⌘,) and Close (⌘W)")
        }
    }

    @ViewBuilder var collections: some View {
        HStack(spacing: 4) {
            Button("History") { s.tab = "History" }
                .buttonStyle(CollectionStyle(selected: s.tab == "History"))
            CollectionTab(s: s, destination: .board("Pinned"), hint: $dropHint)
            CollectionTab(s: s, destination: .stack, hint: $dropHint)
        }.fixedSize()
        let names = s.boards.filter { $0 != "Pinned" }
        if s.tab == "History", !names.isEmpty {
            // Board tabs take only the width they need. When space is short they scroll.
            ViewThatFits(in: .horizontal) {
                boardTabs(names).fixedSize()
                ScrollView(.horizontal) { boardTabs(names) }
                    .scrollIndicators(.hidden)
                    .frame(width: max(84, min(420, s.layout.width * 0.26)))
            }
        }
    }

    private func boardTabs(_ names: [String]) -> some View {
        HStack(spacing: 4) {
            ForEach(names, id: \.self) { name in
                CollectionTab(s: s, destination: .board(name), hint: $dropHint)
            }
        }
    }

    private struct ScrollContext: Equatable {
        let query, tab, board: String
        let first: UUID?
    }

    @ViewBuilder var history: some View {
        let clips = s.results
        let active = s.selection.visible(clips.map(\.id))
        let context = ScrollContext(query: s.query, tab: s.tab, board: s.boardFilter, first: clips.first?.id)
        if clips.isEmpty {
            ContentUnavailableView(s.query.isEmpty ? "No clips here" : "No matches", systemImage: "rectangle.stack",
                description: Text(emptyHint))
        } else {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: s.layout.wide ? 20 : 14) {
                        ForEach(Array(clips.enumerated()), id: \.element.id) { index, item in
                            cardButton(item, selected: active.contains(item.id), number: NumberKeys.number(at: index))
                                .id(item.id)
                                .transition(cardTransition)
                        }
                    }.padding(4)
                }
                .onScrollGeometryChange(for: EdgeOverflow.self) { geometry in
                    EdgeOverflow(offset: geometry.contentOffset.x, visible: geometry.containerSize.width,
                                 content: geometry.contentSize.width)
                } action: { _, value in overflow = value }
                .mask { edgeFade }
                .onChange(of: s.open, initial: true) {
                    // Closing resets selection, but the panel retains its scroll position.
                    guard s.open else { return }
                    if let selected = s.selected, active.contains(selected) {
                        scroll.scrollTo(selected)
                    } else if let first = context.first, active.contains(first) {
                        scroll.scrollTo(first, anchor: .leading)
                    }
                }
                .onChange(of: s.selected) { if let id = s.selected { scroll.scrollTo(id) } }
                .onChange(of: context) { old, new in
                    guard s.selected == nil, let id = new.first else { return }
                    // Expiry or deletion can clear a vanished board without a user switch.
                    let switchedBoard = old.board != new.board &&
                        (!new.board.isEmpty || s.boards.contains(old.board))
                    if s.open && (old.query != new.query || old.tab != new.tab || switchedBoard) {
                        if active.contains(id) { scroll.scrollTo(id, anchor: .leading) }
                        return
                    }
                    // Passive arrivals follow only from the leading edge.
                    guard old.first != new.first, !overflow.leading else { return }
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.12)) {
                        scroll.scrollTo(id, anchor: .leading)
                    }
                }
            }
        }
    }
    // History arrivals slide in from the leading edge. Other lists and Reduce Motion fade.
    private var cardTransition: AnyTransition {
        guard s.tab == "History" else { return .asymmetric(insertion: .identity, removal: .opacity) }
        return .asymmetric(insertion: reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity),
                           removal: .opacity)
    }

    // A subtle fade only at an edge with more cards beyond it. It never drops below
    // 40 percent, so a selected card at the edge stays visible, and it leaves the
    // overlay scroll bar strip untouched. Reduce Transparency turns it off.
    private var edgeFade: some View {
        let width: CGFloat = 28
        let low = 0.4
        let leading = overflow.leading && !reduceTransparency ? low : 1
        let trailing = overflow.trailing && !reduceTransparency ? low : 1
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(leading), .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width)
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(trailing)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width)
            }
            Rectangle().frame(height: 16)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: overflow)
    }

    private func cardButton(_ item: Clip, selected: Bool, number: Int?) -> some View {
        let request = artwork.request(for: item)
        let fresh = s.arrival == item.id && s.tab == "History"
        return Card(item: item, active: selected, layout: s.layout,
                    number: s.commandHeld ? number : nil, badge: artwork.badge(for: item),
                    focusHint: s.focusHints[item.id], target: s, fitHeight: showsDraftNotice)
        // A brief, quiet tint marks a new arrival. It is a fade, not motion.
        .overlay {
            Card.shape(for: s.layout).fill(Color.accentColor.opacity(fresh ? 0.12 : 0))
                .allowsHitTesting(false)
                .animation(.easeOut(duration: fresh ? 0.15 : 0.9), value: fresh)
        }
        .task(id: request) { await artwork.load(request) }
        .accessibilityHint(Text(number.map { "Command-\($0) copies this clip" } ?? "Select this clip"))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityAction(named: "Preview") { s.inspecting = item.id }
        .accessibilityAction(named: "Copy") { s.use(item, paste: false) }
        .draggable(ClipDrag.self) { s.dragPayload(for: item.id) }
        .dragConfiguration(.init(allowMove: false, allowDelete: false))
        .onDragSessionUpdated { session in
            switch session.phase {
            case .initial, .active: s.draggingCard = item.id
            case .ended:
                s.draggingCard = nil
                dropHint = nil
            default: break
            }
        }
        .onDisappear {
            if s.draggingCard == item.id { s.draggingCard = nil; dropHint = nil }
        }
        .contextMenu {
            if selected && s.selectedIDs.count > 1 {
                if s.canDelete {
                    Button("Delete \(s.selectedIDs.count) Clips…", systemImage:"trash", role:.destructive) {
                        s.requestDeletion(of:item.id)
                    }
                }
            } else { actions(item) }
        }
    }

    var emptyHint: String {
        if !s.query.isEmpty { return "Try another search or collection." }
        if s.tab == "Stack" { return "Choose Add to Stack from a card’s menu, then copy or paste clips in order." }
        if s.tab == "Pinned" { return "Pin a clip from its menu or name a board in Preview." }
        if s.paused && !s.demo { return "Choose Resume Capture from the ⋯ menu to start saving encrypted copies on this Mac. macOS may ask for clipboard access." }
        return "Newly copied text and images will appear here."
    }
    @ViewBuilder func actions(_ item: Clip) -> some View {
        Button("Copy", systemImage: "doc.on.doc") { s.use(item, paste: false) }
        if s.canPaste || s.demo {
            Button("Attempt Paste", systemImage: "clipboard") { s.use(item, paste: true) }
        }
        Button(s.readOnly == nil ? "Preview & Edit…" : "Preview…", systemImage: "eye") { s.inspecting = item.id }
        if item.image == nil {
            Button(s.canPaste || s.demo ? "Attempt Paste as Plain Text" : "Copy as Plain Text") { s.use(item, paste: s.canPaste, plain: true) }
        }
        if s.readOnly == nil {
            Divider()
            Button(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin") {
                if let i = s.library.clips.firstIndex(where: { $0.id == item.id }) {
                    s.library.togglePin(at: i)
                    s.expire()
                }
            }
            Button(s.library.stack.contains(item.id) ? "Remove from Stack" : "Add to Stack", systemImage: "square.stack") {
                s.library.toggleStack(item.id)
            }
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) { s.requestDeletion(of:item.id) }
        }
    }

}

extension Shelf: CardButtonTarget {
    func activateCard(_ item: Clip) {
        let event = NSApp.currentEvent
        let mouse = event?.type == .leftMouseUp || event?.type == .leftMouseDown
        let flags = mouse ? event!.modifierFlags.intersection([.command,.shift]) : []
        panel.makeFirstResponder(nil)
        clickCard(item.id,flags:flags)
        if mouse && flags.isEmpty && event?.clickCount == 2 { use(item, paste: true) }
    }
}

// Plain glyphs at rest. A subtle capsule appears on hover, keyboard focus or press.
// The minimum side keeps a generous hit target at every text size.
struct HeaderChrome: ViewModifier {
    var minSide: CGFloat = 34
    var padding: CGFloat = 8
    var pressed = false
    @State private var hovering = false
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let strength = pressed ? 0.16 : (hovering || focused) ? 0.08 : 0
        content
            .padding(.horizontal, padding)
            .frame(minWidth: minSide, minHeight: minSide)
            .background(.primary.opacity(contrast == .increased && strength > 0 ? strength * 2 : strength), in: Capsule())
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .opacity(enabled ? 1 : 0.45)
    }
}

struct HeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(.body.weight(.medium))
            .modifier(HeaderChrome(pressed: configuration.isPressed))
    }
}
