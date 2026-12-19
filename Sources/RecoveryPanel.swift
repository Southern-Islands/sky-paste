import SwiftUI

@MainActor protocol CaptureHold: AnyObject {
    var paused: Bool { get set }
    var storageProblem: String? { get set }
}

// The store cannot prepare from a row UUID alone. The flow issues a permit only
// inside the second, explicit confirmation action for the current selection.
struct ConfirmedVersion: Sendable {
    let id: UUID
    fileprivate init(_ id: UUID) { self.id=id }
}

@MainActor final class ReviewFlow: ObservableObject {
    enum Phase: Equatable { case idle, loading, choosing, confirm(UUID), writing, cancelled, blocked(ReviewStop), prepared }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var rows = [VersionRow]()
    @Published private(set) var unverified = [String]()
    @Published private(set) var selected: UUID?
    @Published private(set) var page = 0
    private(set) var result: URL?
    private let storage: ReviewStore
    private weak var host: CaptureHold?
    private let hold = "Interrupted history. Keep capture paused and preserve all files."
    private func pause() { host?.paused=true; host?.storageProblem=hold }
    private var held: Bool { host?.paused == true && host?.storageProblem == hold }
    var chosen: VersionRow? { rows.first { $0.id == selected } }
    var pages: Int { rows.isEmpty ? 1 : 1 + (rows.count - 1) / 3 }
    var visible: [VersionRow] { Array(rows.dropFirst(page*3).prefix(3)) }

    init(host: CaptureHold, storage: ReviewStore) {
        self.host=host; self.storage=storage
        pause()
    }
    private func stop(_ error: Error) async {
        pause(); selected=nil; rows=[]; unverified=[]
        switch error {
        case HistoryError.memory: phase = .blocked(.memory)
        case HistoryError.disk, CocoaError.fileWriteOutOfSpace, POSIXError.ENOSPC: phase = .blocked(.disk)
        case HistoryError.changed: phase = .blocked(.changed)
        case HistoryError.length, HistoryError.invalid: phase = .blocked(.unreadable)
        default: phase = .blocked(error as? ReviewStop ?? .unsafe)
        }
        await storage.close()
    }
    func start() async {
        guard phase == .idle else { return }
        pause(); phase = .loading
        do {
            let options=try await storage.begin()
            guard held, !options.rows.isEmpty else { throw ReviewStop.pausedRequired }
            rows=options.rows; unverified=options.unverified; phase = .choosing
        } catch { await stop(error) }
    }
    func turn(_ by: Int) {
        guard phase == .choosing, (by == -1 || by == 1), (0..<pages).contains(page+by) else { return }
        selected=nil; page += by
    }
    func pick(_ id: UUID) {
        guard phase == .choosing else { return }
        selected=visible.contains(where:{$0.id==id}) ? id : nil
    }
    func advance() {
        guard phase == .choosing, let row=chosen else { return }
        phase = .confirm(row.id)
    }
    func back() {
        guard case .confirm = phase else { return }
        selected=nil; phase = .choosing
    }
    func cancel() async {
        switch phase {
        case .choosing, .confirm, .idle:
            pause(); selected=nil; rows=[]; unverified=[]; phase = .cancelled; await storage.close()
        default: return
        }
    }
    func confirm(_ id: UUID) async {
        guard phase == .confirm(id), selected == id, chosen != nil else { return }
        guard held else { await stop(ReviewStop.pausedRequired); return }
        phase = .writing
        do {
            let out=try await storage.prepare(ConfirmedVersion(id))
            guard held else { throw ReviewStop.pausedRequired }
            result=out; rows=[]; unverified=[]; selected=nil; phase = .prepared
        } catch { await stop(error) }
    }
}

extension ReviewStop {
    var message: String {
        switch self {
        case .ambiguous: return "Different versions have the same summary. The counts cannot distinguish them."
        case .missingKey: return "The matching history key is unavailable. Keep the original key and every file."
        case .unreadable: return "At least one version could not be verified. A key may be wrong or a file damaged."
        case .changed: return "A file or expiry count changed. Start a fresh review after all writers stop."
        case .busy: return "Another writer holds the history lock. Stop all writers before reviewing."
        case .memory: return "Insufficient available memory to verify history. Free memory and start a fresh review."
        case .disk: return "Cannot confirm enough free space. Free disk space and start a fresh review."
        case .output: return "The separate copy could not be verified."
        default: return "The folder or review state is unsafe. Keep every file for independent review."
        }
    }
}

extension VersionRow {
    var title: String { label + (copies>1 ? " · \(copies) identical files" : "") }
    var description: String {
        let c=counts
        return "\(c.clips) \(c.clips == 1 ? "clip" : "clips")   ·   \(c.pins) pinned   ·   \(c.stack) in Stack"
    }
    var expiry: String {
        let c=counts
        return "Keep for \(Retention.label(c.hours))   ·   \(c.expiring) due to expire now"
    }
}

struct RecoveryPanel: View {
    @ObservedObject var flow: ReviewFlow
    var scale: CGFloat = 1
    var done: () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? .white : .black }
    private var fill: Color { scheme == .dark ? Color(white:0.13) : Color(white:0.975) }
    private var blue: Color { scheme == .dark ? Color(red:0.48,green:0.79,blue:1) : Color(red:0.02,green:0.29,blue:0.61) }
    private var subtitle: Color { scheme == .dark ? Color(white:0.81) : Color(white:0.29) }
    private var title: String {
        switch flow.phase {
        case .confirm: return "Prepare this version?"
        case .blocked: return "Review stopped"
        case .prepared: return "Encrypted copy prepared"
        case .cancelled: return "Review cancelled"
        default: return "Review interrupted history"
        }
    }
    private func action(_ text: String, primary: Bool = false, enabled: Bool = true,
                        run: @escaping () -> Void) -> some View {
        Button(action:run) {
            Text(text).fontWeight(.semibold).padding(.horizontal,14).padding(.vertical,10)
                .foregroundStyle(primary && enabled ? fill : ink)
                .background(primary && enabled ? blue : ink.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.55)
    }
    private func info(_ row: VersionRow, selected: Bool) -> some View {
        HStack(spacing:14) {
            Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size:21*scale)).foregroundStyle(selected ? blue : subtitle).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text(row.title).fontWeight(.semibold)
                Text(row.description)
                Text(row.expiry).foregroundStyle(subtitle)
            }
            Spacer(minLength:0)
        }
        .padding(14)
        .background(selected ? blue.opacity(0.09) : ink.opacity(0.035),in:RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).stroke(selected ? blue : subtitle.opacity(0.5),lineWidth:selected ? 2 : 1))
        .contentShape(Rectangle())
    }
    var body: some View {
        ScrollView {
            content.frame(maxWidth:.infinity)
        }
        .id(title + String(flow.page))
    }
    private var content: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Image(systemName:"lock.shield.fill").foregroundStyle(blue).font(.system(size:24*scale)).accessibilityHidden(true)
                Text(title).font(.system(size:22*scale,weight:.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Label("Capture paused",systemImage:"pause.circle.fill").font(.system(size:12*scale,weight:.semibold))
                    .foregroundStyle(subtitle)
            }
            switch flow.phase {
            case .choosing:
                Text("Choose only a version you recognize. File roles and counts cannot tell you which is correct. If unsure, cancel.")
                ForEach(flow.visible) { row in
                    let picked = row.id == flow.selected
                    Button { flow.pick(row.id) } label: { info(row,selected:picked) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text([row.title,row.description,row.expiry].joined(separator:", ")))
                        .accessibilityAddTraits(picked ? [.isSelected] : [])
                }
                if flow.pages>1 {
                    HStack {
                        action("Previous",enabled:flow.page>0) { flow.turn(-1) }
                        Text("Page \(flow.page+1) of \(flow.pages)")
                        action("Next",enabled:flow.page+1<flow.pages) { flow.turn(1) }
                    }
                }
                ForEach(Array(flow.unverified.enumerated()), id: \.offset) { _, label in
                    Text(label + " · could not be verified and can’t be chosen. It stays in place.")
                        .foregroundStyle(subtitle)
                }
                Text("All files stay in place. Expiry applies to pinned clips and Stack entries too.").foregroundStyle(subtitle)
                Divider()
                HStack {
                    action("Cancel") { Task { await flow.cancel() } }
                    Spacer()
                    action("Review selection…",primary:true,enabled:flow.chosen != nil) { flow.advance() }
                }
            case .confirm(let id):
                if let row=flow.chosen {
                    info(row,selected:true)
                    Text("Prepare a separate encrypted copy of this version. Only files on disk are reviewed. Unsaved edits may be missing. The copy stays inactive.")
                    Text("Opening it later will remove clips that have expired by then, including pins.").foregroundStyle(subtitle)
                    Divider()
                    HStack {
                        action("Cancel") { Task { await flow.cancel() } }
                        action("Back") { flow.back() }
                        Spacer()
                        action("Prepare separate copy",primary:true) { Task { await flow.confirm(id) } }
                    }
                }
            case .blocked(let reason):
                Text(reason.message)
                Text("Keep the entire folder. Do not use any partial or unconfirmed output.").foregroundStyle(subtitle)
            case .cancelled: Text("No copy was made. Keep the entire folder for a later review.")
            case .prepared:
                Text("All original files remain in place. Verify the separate copy independently before considering a restore.")
                if let result=flow.result {
                    Text("Output next to the original history folder in Application Support").fontWeight(.semibold)
                    Text(verbatim:result.lastPathComponent).font(.system(size:13*scale,design:.monospaced))
                }
                Text("Nothing has been activated.").foregroundStyle(subtitle)
            default: Text(flow.phase == .writing ? "Checking and preparing a separate copy…" : "Checking encrypted versions…")
            }
            switch flow.phase {
            case .blocked, .cancelled, .prepared:
                action("Done",run:done)
            default: EmptyView()
            }
        }
        .font(.system(size:14*scale)).foregroundStyle(ink)
        .fixedSize(horizontal:false,vertical:true).padding(26).frame(maxWidth:620*scale,alignment:.leading)
        .background(fill)
    }
}
