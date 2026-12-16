import SwiftUI

struct ShelfView: View {
    @ObservedObject var s: Shelf
    @State private var confirmClear = false
    var detail: Clip? { s.library.clips.first { $0.id == s.inspecting } }

    var body: some View {
        VStack(spacing: 15) {
            header
            if let problem = s.storageProblem {
                ContentUnavailableView {
                    Label("History unavailable", systemImage: "lock.trianglebadge.exclamationmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Retry") { s.retryStorage() }
                    Button("Quit") { NSApp.terminate(nil) }
                }
            } else if let item = detail {
                Inspector(s: s, clip: item).id(item.id)
            } else if s.settings {
                preferences
            } else {
                history
            }
            Divider()
            footer
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: UnevenRoundedRectangle(topLeadingRadius: 23, topTrailingRadius: 23))
        .writingToolsBehavior(.disabled).autocorrectionDisabled()
        .onChange(of: s.tab) { s.selected = nil; s.boardFilter = ""; s.message = "" }
        .onChange(of: s.query) { s.selected = nil }
        .alert("Clear all clips?", isPresented: $confirmClear) {
            Button("Clear All", role: .destructive) { s.library = Library(); s.boardFilter = "" }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This also removes pinned clips and the stack. This action can’t be undone.") }
    }

    var header: some View {
        HStack(spacing: 14) {
            if s.storageProblem != nil {
                Text("Offline Clipboard").font(.title2.bold())
            } else if s.settings || detail != nil {
                Button("Back", systemImage: "chevron.left") { s.back() }.buttonStyle(.glass)
                Text(s.settings ? "Settings" : "Preview & Edit").font(.title3.bold())
            } else {
                Picker("Collection", selection: $s.tab) {
                    Text("History").tag("History")
                    Text("Pinned").tag("Pinned")
                    Text("Stack  \(s.library.stack.count)").tag("Stack")
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(width: 288)
                if s.tab == "Pinned" {
                    Picker("Pinboard", selection: $s.boardFilter) {
                        Text("All Boards").tag("")
                        ForEach(s.boards, id: \.self) { name in Text(verbatim: name).tag(name) }
                    }.labelsHidden().frame(width: 130)
                }
                Search(text: $s.query).frame(minWidth: 130, idealWidth: 274, maxWidth: 300, minHeight: 32)
                    .help("Find clips (⌘F)")
                if !s.demo {
                    Button(s.paused ? "Start Capture" : "Pause", systemImage: s.paused ? "play.fill" : "pause.fill") {
                        s.paused.toggle()
                        s.configure()
                    }.buttonStyle(.glass)
                }
            }
            Spacer()
            if s.storageProblem == nil, !s.settings, detail == nil {
                Button("Settings", systemImage: "gearshape") { s.settings = true }
                    .labelStyle(.iconOnly).buttonStyle(.glass).help("Settings (⌘,)")
            }
            Button("Close", systemImage: "xmark") { s.hide() }
                .labelStyle(.iconOnly).buttonStyle(.glass).help("Close shelf (⌘W)")
        }.controlSize(.large)
    }
    var footer: some View {
        HStack(spacing: 12) {
            if s.storageProblem == nil, !s.settings, detail == nil, let item = s.current {
                if s.canPaste || s.demo {
                    Button("Paste") { s.use(item, paste: true) }.buttonStyle(.glassProminent)
                }
                Button("Copy") { s.use(item, paste: false) }.buttonStyle(.glass)
                Button("Preview", systemImage: "eye") { s.inspecting = item.id }.buttonStyle(.glass).help("Preview and edit (Space)")
                Menu { actions(item) } label: { Label("More", systemImage: "ellipsis.circle") }.fixedSize()
                if !s.canPaste && !s.demo { Text("Copy, then press ⌘V in your app.").foregroundStyle(.secondary) }
            }
            if s.settings { Button("Quit Offline Clipboard") { NSApp.terminate(nil) } }
            if !s.message.isEmpty { Text(s.message).foregroundStyle(.secondary) }
            Spacer()
            Label(s.demo ? "Demo • Synthetic clips" : (s.paused ? "Paused" : "Capturing"),
                  systemImage: s.demo ? "play.rectangle" : (s.paused ? "pause.circle" : "clipboard"))
            if s.demo { Text("In memory • Cleared on quit").foregroundStyle(.secondary) }
            else if s.storageProblem == nil {
                Label("Encrypted on this Mac", systemImage: "lock.fill").foregroundStyle(.secondary)
            }
        }.font(s.layout.wide ? .title3 : .callout).controlSize(s.layout.wide ? .large : .regular)
    }

    @ViewBuilder var history: some View {
        let clips = s.results
        let active = clips.first { $0.id == s.selected }?.id ?? clips.first?.id
        if clips.isEmpty {
            ContentUnavailableView(s.query.isEmpty ? "No clips here" : "No matches", systemImage: "rectangle.stack",
                description: Text(emptyHint))
        } else {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: s.layout.wide ? 22 : 16) {
                        ForEach(clips) { item in
                            Card(item: item, active: item.id == active, layout: s.layout)
                                .id(item.id)
                                .onTapGesture(count: 2) { s.use(item, paste: s.canPaste || s.demo) }
                                .onTapGesture { s.selected = item.id; s.panel.makeFirstResponder(nil) }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { s.selected = item.id }
                                .accessibilityAction(named: "Preview") { s.inspecting = item.id }
                                .accessibilityAction(named: "Copy") { s.use(item, paste: false) }
                                .contextMenu { actions(item) }
                        }
                    }.padding(4)
                }
                .onChange(of: s.selected) { if let id = s.selected { scroll.scrollTo(id) } }
                .onChange(of: clips.first?.id) { if s.selected == nil, let id = clips.first?.id { scroll.scrollTo(id, anchor: .leading) } }
            }
        }
    }
    var emptyHint: String {
        if !s.query.isEmpty { return "Try another search or collection." }
        if s.tab == "Stack" { return "Choose Add to Stack from a card’s menu, then copy or paste clips in order." }
        if s.tab == "Pinned" { return "Pin a clip from its menu or name a board in Preview." }
        if s.paused && !s.demo { return "Start Capture to save new copies encrypted on this Mac. macOS may ask for clipboard access." }
        return "Newly copied text and images will appear here."
    }
    @ViewBuilder func actions(_ item: Clip) -> some View {
        Button("Preview & Edit…", systemImage: "eye") { s.inspecting = item.id }
        if item.image == nil {
            Button(s.canPaste || s.demo ? "Paste as Plain Text" : "Copy as Plain Text") { s.use(item, paste: s.canPaste, plain: true) }
        }
        Divider()
        Button(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin") {
            if let i = s.library.clips.firstIndex(where: { $0.id == item.id }) {
                s.library.clips[i].board = item.pinned ? nil : "Pinned"
                s.expire()
            }
        }
        Button(s.library.stack.contains(item.id) ? "Remove from Stack" : "Add to Stack", systemImage: "square.stack") {
            s.library.toggleStack(item.id)
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { s.library.delete(item.id); s.expire() }
    }

    var preferences: some View {
        Form {
            Picker("Open shelf", selection: $s.key) {
                ForEach(Shortcut.keys.keys.sorted(), id: \.self) { key in Text("⌃⌥" + key).tag(key) }
                Text("Off").tag("Off")
            }
            .disabled(s.demo)
            Picker("Keep clips for", selection: $s.hours) {
                Text("1 hour").tag(1)
                Text("1 day").tag(24)
                Text("1 week").tag(168)
                Text("1 month (30 days)").tag(720)
            }
            Toggle("Start in the menu bar with the shelf hidden", isOn: $s.startHidden).disabled(s.demo)
            TextField("Ignore bundle IDs", text: $s.ignored).disabled(s.demo)
            Text(s.demo ? "Demo mode leaves your clipboard, shortcuts and preferences unchanged. All clips expire, including pins." :
                    "All clips expire, including pins. Marked confidential and transient clips are skipped. App detection is approximate.").font(.callout)
            Button("Clear All Clips…", role: .destructive) { confirmClear = true }.disabled(s.library.clips.isEmpty)
        }.formStyle(.grouped).scrollContentBackground(.hidden).frame(maxWidth: 740)
        .onChange(of: s.key) { s.configure() }
        .onChange(of: s.hours) { s.expire(); s.configure() }
        .onChange(of: s.ignored) { s.configure() }
        .onChange(of: s.startHidden) { s.configure() }
    }
}
