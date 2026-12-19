import AppKit
import Carbon.HIToolbox
import SwiftUI

// A nil set means the initial keyboard highlight. An explicitly empty set selects nothing.
struct CardSelection {
    private var ids: Set<UUID>?
    private(set) var focus: UUID?
    private var anchor: UUID?

    func visible(_ order: [UUID]) -> Set<UUID> {
        ids?.intersection(order) ?? Set(order.prefix(1))
    }
    func targets(for item: UUID?, in order: [UUID]) -> Set<UUID> {
        let visible = visible(order)
        guard let item else { return visible }
        guard order.contains(item) else { return [] }
        return visible.contains(item) ? visible : [item]
    }
    mutating func select(_ id: UUID?) {
        focus = id
        anchor = id
        ids = id.map { [$0] }
    }
    mutating func retainVisible(_ order: [UUID]) {
        guard ids != nil else { return }
        let kept = visible(order)
        ids = kept
        if let focus, !kept.contains(focus) { self.focus = order.first(where: kept.contains) }
        if let anchor, !kept.contains(anchor) { self.anchor = focus }
    }
    mutating func click(_ id: UUID, in order: [UUID], flags: NSEvent.ModifierFlags) {
        guard let end = order.firstIndex(of: id) else { return }
        let command = flags.contains(.command)
        if flags.contains(.shift), let startID = anchor ?? order.first, let start = order.firstIndex(of: startID) {
            let range = order[min(start,end)...max(start,end)]
            ids = command ? visible(order).union(range) : Set(range)
            anchor = startID
            focus = id
        } else if command {
            var chosen = visible(order)
            if !chosen.insert(id).inserted { chosen.remove(id) }
            ids = chosen
            focus = chosen.contains(id) ? id : order.last(where: chosen.contains)
            anchor = focus
        } else { select(id) }
    }
    mutating func selectAll(_ order: [UUID]) {
        ids = Set(order)
        anchor = order.first
        focus = order.first
    }
    mutating func move(_ step: Int, in order: [UUID], extend: Bool) {
        guard let first = order.first else { return }
        let start = focus.flatMap { order.firstIndex(of:$0) } ?? 0
        let target = visible(order).isEmpty ? first : order[min(order.count-1,max(0,start+step))]
        click(target,in:order,flags:extend ? .shift : [])
    }
}

struct ClipDeletion: Equatable {
    let ids: Set<UUID>

    // One transaction keeps the reflow tied to the actual edit. No delayed mutation.
    static func transaction(reduceMotion: Bool) -> Transaction {
        var transaction = Transaction(animation: reduceMotion ? nil : .easeInOut(duration: 0.20))
        transaction.disablesAnimations = reduceMotion
        return transaction
    }

    func alert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = ids.count == 1 ? "Delete 1 clip?" : "Delete \(ids.count) clips?"
        alert.informativeText = "This removes the selected clips from history, pinboards and the stack. This can’t be undone."
        let cancel = alert.addButton(withTitle:"Cancel")
        let delete = alert.addButton(withTitle:"Delete")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        cancel.keyEquivalent = "\u{1b}"
        return alert
    }
}

extension Shelf {
    var selectionOrder: [UUID] { results.map(\.id) }
    var selectedIDs: Set<UUID> { selection.visible(selectionOrder) }
    func clickCard(_ id: UUID, flags: NSEvent.ModifierFlags) {
        guard pendingDeletion == nil else { return }
        selection.click(id,in:selectionOrder,flags:flags)
    }

    func requestDeletion(of item: UUID? = nil) {
        guard pendingDeletion == nil, deletionPanel.attachedSheet == nil, canDelete else { return }
        let ids = selection.targets(for:item,in:selectionOrder)
        guard !ids.isEmpty else { return }
        let plan = ClipDeletion(ids:ids)
        pendingDeletion = plan
        #if !SHELF_TEST || SHELF_GUI_FIXTURE
        plan.alert().beginSheetModal(for:deletionPanel) { [weak self] response in
            self?.resolveDeletion(plan,confirm:response == .alertSecondButtonReturn)
        }
        #endif
    }

    func resolveDeletion(_ plan: ClipDeletion, confirm: Bool) {
        guard pendingDeletion == plan else { return }
        pendingDeletion = nil
        guard confirm else { return }
        // No partial delete after expiry or a filter change. Never recompute targets by index.
        guard canDelete, plan.ids.isSubset(of:selectionOrder) else {
            message = "Selection changed. Nothing deleted."
            return
        }
        let transaction = ClipDeletion.transaction(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        withTransaction(transaction) {
            library.delete(plan.ids)
            selection.retainVisible(selectionOrder)
        }
        afterDeletion()
    }

    func handleSelectionKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, pendingDeletion == nil, deletionPanel.attachedSheet == nil,
              !(deletionPanel.firstResponder is NSTextView) else { return false }
        let flags = event.modifierFlags.intersection([.command,.shift,.control,.option])
        let key = Int(event.keyCode)
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "a" {
            selection.selectAll(selectionOrder)
            return true
        }
        if (flags.isEmpty || flags == .command) && (key == kVK_Delete || key == kVK_ForwardDelete) {
            if !event.isARepeat { requestDeletion() }
            return true
        }
        guard flags.isEmpty || flags == .shift else { return false }
        let forward = key == kVK_RightArrow || key == kVK_DownArrow
        guard forward || key == kVK_LeftArrow || key == kVK_UpArrow else { return false }
        selection.move(forward ? 1 : -1,in:selectionOrder,extend:flags == .shift)
        return true
    }
}
