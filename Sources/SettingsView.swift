import SwiftUI

// Only resolve IDs already on the exclusion list. Never persist this filtered view.
private struct ExcludedAppInfo: Identifiable {
    let id: String
    let name: String
    let icon: NSImage

    @MainActor init?(_ id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .isApplicationKey]),
              values.volumeIsLocal == true, values.isApplication == true,
              let actualID = Bundle(url: url)?.bundleIdentifier,
              actualID.caseInsensitiveCompare(id) == .orderedSame else { return nil }
        self.id = id
        var label = FileManager.default.displayName(atPath: url.path)
        if label.hasSuffix(".app") { label.removeLast(4) }
        name = label
        icon = NSWorkspace.shared.icon(forFile: url.path)
    }
}

// A refresh and an expiry can swap the affected clips without changing the count.
@MainActor struct RetentionPrompt {
    struct Proposal: Equatable {
        // A repeated choice with the same count is a new authorization.
        let id = UUID()
        let hours: Int
        let previousHours: Int
        let removals: Set<UUID>
        var expiring: Int { removals.count }
    }

    private(set) var proposal: Proposal?
    private(set) var countChanged = false

    private func removals(_ hours: Int, on shelf: Shelf, now: Date) -> Set<UUID> {
        let limit = min(shelf.hours, hours)
        return Set(shelf.library.clips.lazy.filter {
            Retention.expired($0.date, hours: limit, now: now)
        }.map(\.id))
    }

    mutating func select(_ index: Int, on shelf: Shelf, now: Date = Date()) {
        guard proposal == nil else { return }
        let hours: Int
        switch Retention.change(from: shelf.hours, toIndex: index, library: shelf.library, now: now) {
        case .none: return
        case .apply(let next) where next < shelf.hours:
            countChanged = false
            commit(next, on: shelf, now: now)
            return
        case .apply(let next), .confirm(let next, _): hours = next
        }
        countChanged = false
        let due = removals(hours, on: shelf, now: now)
        if !due.isEmpty || Retention.requiresNewReader(hours) {
            proposal = Proposal(hours: hours, previousHours: shelf.hours, removals: due)
        } else {
            commit(hours, on: shelf, now: now)
        }
    }

    mutating func cancel(_ shown: Proposal) {
        if proposal == shown { proposal = nil }
    }

    mutating func apply(_ shown: Proposal, on shelf: Shelf, now: Date = Date()) {
        guard proposal == shown else { return }
        proposal = nil
        countChanged = shelf.hours != shown.previousHours || removals(shown.hours, on: shelf, now: now) != shown.removals
        guard !countChanged else { return }
        commit(shown.hours, on: shelf, now: now)
    }

    private func commit(_ hours: Int, on shelf: Shelf, now: Date) {
        guard shelf.readOnly == nil, shelf.storageProblem == nil, !shelf.reviewRequired else { return }
        // No deferred view callback or second clock read between validation and pruning.
        let previous = shelf.hours
        shelf.hours = hours
        shelf.expire(now: now, previousHours: previous)
        shelf.configure()
    }
}

struct SettingsView: View {
    @ObservedObject var s: Shelf
    @State private var retention = RetentionPrompt()
    @Binding var confirmClear: Bool
    @State private var draft = 1.0
    @State private var dragging = false
    @State private var showIDs = false
    @State private var newIDs = ""
    @State private var installedExclusions: [ExcludedAppInfo] = []

    // A grouped form keeps a readable line width. Wider displays get two columns
    // instead, in order of importance: clip behavior first, then privacy and startup.
    var body: some View {
        Group {
            #if SHELF_GUI_FIXTURE
            Form {
                history
                Button("Add App…") { s.chooseExcludedApps() }.disabled(!s.canEditExclusions)
                chooserNotice
            }
            #if !SHELF_POINTER_SMOKE
            .onReceive(s.fixtureRetention) { draft = $0 }
            #endif
            .onChange(of: draft, initial: true) { s.fixtureSliderValue = draft }
            #else
            if s.layout.width - s.layout.leftInset - s.layout.rightInset >= 1360 {
                HStack(alignment: .top, spacing: 12) {
                    Form { primary }.formStyle(.grouped).scrollContentBackground(.hidden)
                    Form { secondary }.formStyle(.grouped).scrollContentBackground(.hidden)
                }
                .frame(maxWidth: 1500)
            } else {
                Form { primary; secondary }.formStyle(.grouped).scrollContentBackground(.hidden)
            }
            #endif
        }
        .frame(maxWidth: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            s.refreshLoginOnReturn()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            if let panel = s.panel, event.object as? NSWindow === panel { s.refreshLoginOnReturn() }
        }
        .onAppear { draft = Double(Retention.index(of: s.hours)) }
        .onChange(of: s.readingSize) {
            if !s.demo { UserDefaults.standard.set(s.readingSize, forKey: "readingSize") }
            s.updateSize()
        }
        .onChange(of: s.hours) { draft = Double(Retention.index(of: s.hours)) }
        .onChange(of: retention.proposal) {
            #if SHELF_POINTER_SMOKE
            if let shown = retention.proposal { s.fixtureWarning = shown.expiring }
            #endif
            if retention.proposal == nil { draft = Double(Retention.index(of: s.hours)) }
        }
        .alert("Change retention?", isPresented: Binding(
            get: { retention.proposal != nil },
            set: { [shown = retention.proposal] visible in
                if !visible, let shown { retention.cancel(shown) }
            }
        ), presenting: retention.proposal) { shown in
            let removes = shown.expiring > 0
            Button(removes ? "Apply and Expire" : "Apply", role: removes ? .destructive : nil) {
                retention.apply(shown, on: s)
            }
            Button("Cancel", role: .cancel) {
                retention.cancel(shown)
                #if SHELF_POINTER_SMOKE
                s.fixtureCancelled = true
                #endif
            }
        } message: { shown in
            Text(Retention.confirmation(shown.hours, expiring: shown.expiring))
        }
        .onChange(of: s.startHidden) { s.configure() }
    }

    @ViewBuilder private var primary: some View {
        if s.demo {
            Section {
                Text("Demo mode leaves your clipboard, shortcuts, login items and preferences unchanged. All clips expire, including pins.")
                    .foregroundStyle(.secondary)
            }
        }
        Section("Choosing a Clip") { pasting }
        Section("Shortcut") { shortcut }
        Section("History") { history }
    }

    @ViewBuilder private var secondary: some View {
        Section("Excluded Apps") { excluded }
            .onChange(of: s.ignored, initial: true) { refreshExclusions() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
                if let panel = s.panel, event.object as? NSWindow === panel { refreshExclusions() }
            }
        Section("Startup") { startup }
        Section("Appearance") {
            Picker("Shelf text", selection: $s.readingSize) {
                Text("Automatic").tag(100)
                Text("Larger").tag(125)
                Text("Extra Large").tag(150)
            }
        }
    }

    // The stored Copy Only choice is unchanged. This only presents it as two outcomes.
    @ViewBuilder private var pasting: some View {
        if s.demo {
            Text("Demo clips are never copied or pasted.").foregroundStyle(.secondary)
        } else {
            Picker("Return and double-click", selection: Binding(get: { s.copyOnly }, set: { value in
                s.copyOnly = value
                UserDefaults.standard.set(value, forKey: "copyOnly")
            })) {
                Text("Copy the clip. I’ll paste with ⌘V.").tag(true)
                Text("Copy the clip, then try to paste it for me.").tag(false)
            }
            .pickerStyle(.radioGroup)
            Text(s.copyOnly
                 ? "Nothing is typed into other apps. The clip stays on the clipboard for you to paste."
                 : "After copying, Sky Paste sends ⌘V to the app that was in front when you opened the shelf. If that app changed, the clip stays copied and you can paste it yourself.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !s.copyOnly {
                LabeledContent("Automatic paste access") {
                    Button("Check Access…") { s.enableAutomaticPaste() }
                }
                Text(s.pasteAccessMessage ?? "Sending ⌘V needs your permission in macOS. Checking can show a system prompt. Without it, clips are still copied.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var shortcut: some View {
        let current = s.hotKey?.label ?? "Off"
        LabeledContent("Open the shelf") {
            HStack(spacing: 8) {
                Button {
                    s.shortcutProblem = nil
                    s.recordingShortcut.toggle()
                } label: {
                    Text(verbatim: s.recordingShortcut ? "Type a shortcut…" : current)
                        .monospaced(!s.recordingShortcut).frame(minWidth: 130)
                }
                .accessibilityLabel(s.recordingShortcut ? "Recording shortcut" : "Shortcut \(current)")
                .accessibilityHint(s.recordingShortcut ? "Type the new shortcut, or press Escape to cancel."
                                                       : "Record a new shortcut")
                if s.recordingShortcut {
                    Button("Cancel") { s.recordingShortcut = false; s.shortcutProblem = nil }
                } else if s.hotKey != nil {
                    Button("Turn Off") { s.setShortcut(nil) }
                }
            }
        }
        .disabled(s.demo)
        LabeledContent("Suggestions") {
            HStack(spacing: 8) {
                ForEach(HotKey.presets.indices, id: \.self) { index in
                    let key = HotKey.presets[index]
                    Button(key.label) { s.setShortcut(key) }
                        .disabled(s.demo || s.hotKey == key)
                        .help(key.modifiers == [.shift, .command]
                              ? "Replaces Paste and Match Style in other apps while this app runs."
                              : "Use \(key.label)")
                }
            }
        }
        if let problem = s.shortcutProblem {
            Label(problem, systemImage: "exclamationmark.triangle").font(.callout)
        } else if !s.demo, s.hotKey != nil, s.shortcut.active != s.hotKey {
            Label("\(current) isn’t active. Another app may already use it. Choose another shortcut.",
                  systemImage: "exclamationmark.triangle").font(.callout)
        }
        if !s.demo, let extra = s.shortcut.pendingRelease {
            Text("The additional shortcut \(extra.label) may remain active. Retry the change or quit to release it.")
                .font(.callout)
        } else {
            Text("Only one shortcut is active. Use two modifiers including Control or Option, or Shift-Command. A conflict with another app’s global shortcut is reported, but app menu shortcuts and some macOS shortcuts can’t be detected.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var stop: Int { Retention.stops[max(0, min(Retention.stops.count - 1, Int(draft.rounded())))] }

    private func commit() {
        retention.select(Int(draft.rounded()), on: s)
    }

    @ViewBuilder private var history: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Keep clips for") { Text(Retention.label(stop)).monospacedDigit() }
            Slider(value: $draft, in: 0...Double(Retention.stops.count - 1), step: 1) {
                Text("Keep clips for")
            } onEditingChanged: { editing in
                #if SHELF_POINTER_SMOKE
                if dragging && !editing && stop == 1 { s.fixtureDragged = true }
                #endif
                dragging = editing
                if !editing { commit() }
            }
            .labelsHidden()
            .accessibilityValue(Retention.label(stop))
            .onChange(of: draft) { if !dragging { commit() } }
            // Each name sits under its tick. The slider insets its first and last tick
            // by about the knob radius.
            GeometryReader { geometry in
                let inset: CGFloat = 10
                let step = (geometry.size.width - 2 * inset) / CGFloat(Retention.stops.count - 1)
                ForEach(Array(Retention.stops.enumerated()), id: \.offset) { index, hours in
                    Text(Retention.short(hours)).font(.caption).foregroundStyle(.secondary).fixedSize()
                        .position(x: inset + CGFloat(index) * step, y: geometry.size.height / 2)
                }
            }
            .frame(height: 16)
            .accessibilityHidden(true)
        }
        .disabled(s.readOnly != nil)
        if retention.countChanged {
            Text("The clips due to expire or the retention setting changed. Select the duration again to review it.")
                .fixedSize(horizontal: false, vertical: true)
        }
        Text(s.hours == Retention.unlimited
             ? "Clips aren’t removed by age. They stay until you delete them. If storage runs short, capture pauses instead."
             : "Clips older than this are removed, including pinned clips. Shortening asks first, then removes older clips and their Stack entries right away.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        LabeledContent("Storage") {
            Text("\(s.library.clips.count) clips · \(ByteCountFormatter.string(fromByteCount: Int64(s.library.payloadBytes), countStyle: .binary))")
        }
        Text("Capture needs memory and disk space for encrypted history.")
            .font(.callout).foregroundStyle(.secondary)
        if let notice = s.capacityNotice { Text(notice) }
        Button("Clear All Clips…", role: .destructive) { confirmClear = true }
            .disabled(s.library.clips.isEmpty || s.readOnly != nil)
    }

    @ViewBuilder private var chooserNotice: some View {
        if let feedback = s.inlineChooserFeedback {
            Text(verbatim: feedback).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func refreshExclusions() {
        installedExclusions = ExcludedApps.ids(s.ignored).compactMap { ExcludedAppInfo($0) }
    }

    @ViewBuilder private var excluded: some View {
        if s.readOnly != nil {
            Text("Exclusions are read-only. Retry history storage before changing this list.")
        }
        if installedExclusions.isEmpty {
            Text("No installed apps are excluded.").foregroundStyle(.secondary)
        }
        ForEach(installedExclusions) { info in
            HStack(spacing: 10) {
                Image(nsImage: info.icon).resizable().scaledToFit().frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: info.name)
                    if showIDs {
                        Text(verbatim: info.id).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { s.setExclusions(ExcludedApps.removing(info.id, from: s.ignored)) } label: {
                    Image(systemName: "minus.circle").imageScale(.large)
                }
                .buttonStyle(.borderless)
                .frame(minWidth: 28, minHeight: 28)
                .disabled(!s.canEditExclusions)
                .accessibilityLabel("Remove \(info.name)")
                .help("Stop excluding \(info.name)")
            }
            .accessibilityElement(children: .combine)
        }
        Button { s.chooseExcludedApps() } label: { Label("Add App…", systemImage: "plus") }
            .disabled(!s.canEditExclusions)
            .accessibilityLabel("Add an app to exclude")
        chooserNotice
        if !s.exclusionAdditions.isEmpty {
            Text("Undo Add is available only during this Settings session.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(s.exclusionAdditions) { addition in
                HStack {
                    Text(verbatim: addition.identifier).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Undo Add") { s.undoExclusionAdd(addition) }
                        .buttonStyle(.borderless)
                        .disabled(!s.canEditExclusions)
                        .accessibilityLabel("Undo adding \(addition.identifier)")
                }
            }
        }
        DisclosureGroup("Bundle identifiers", isExpanded: $showIDs) {
            let ids = ExcludedApps.ids(newIDs)
            let valid = ids.allSatisfy(ExcludedApps.validID)
            HStack {
                TextField("Add bundle IDs, separated by commas", text: $newIDs)
                Button("Add") {
                    guard s.canEditExclusions, valid else { return }
                    s.addExclusions(ids)
                    newIDs = ""
                    refreshExclusions()
                }
                .disabled(ids.isEmpty || !valid)
            }
            .disabled(!s.canEditExclusions)
            if !valid {
                Text("Use 1–255 ASCII letters, digits, periods, hyphens or underscores per ID. Include a letter or digit.")
                    .font(.callout)
            }
            Text("The app list shows only installed apps. Other exclusions stay in effect if you install those apps later.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Text("A copy is skipped when the app in front at that moment is excluded. Detection is approximate: the clipboard is checked about every 0.6 seconds, so a copy made just before switching apps, or by a background helper, can still be saved. Items an app marks as confidential or transient are always skipped.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var startup: some View {
        Toggle("Open at login", isOn: Binding(get: { s.loginItem.isOn }, set: { s.setOpenAtLogin($0) }))
            .disabled(s.demo || Shelf.trialBuild)
        if Shelf.trialBuild {
            Text("Not available in the paused trial.").font(.callout).foregroundStyle(.secondary)
        } else if let note = s.loginItem.note, !s.demo {
            Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if s.loginItem.status == .requiresApproval {
                Button("Open Login Items Settings…") { s.openLoginItemsSettings() }
            }
        }
        Toggle("Run in background", isOn: Binding(
            get: { s.access.runInBackground }, set: { s.setBackground($0) }
        )).disabled(s.demo)
        Text("Hide the Dock icon and keep running when the shelf closes.")
            .font(.callout).foregroundStyle(.secondary)
        Toggle("Show in menu bar", isOn: Binding(
            get: { s.access.showMenuIcon }, set: { s.setMenuIcon($0) }
        )).disabled(s.demo || !s.access.shortcutAvailable)
        if !s.demo {
            Text(s.access.shortcutAvailable
                 ? "Use \(s.hotKey?.label ?? "the shortcut") to open the shelf, then ⌘, for Settings or ⌘Q to quit."
                 : "Choose a working shortcut before hiding the menu bar icon.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Toggle("Start with the shelf hidden", isOn: $s.startHidden).disabled(s.demo)
    }
}
