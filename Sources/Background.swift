import AppKit

enum MenuBarIcon {
    static let cards: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            // Leave a point of clear space between the three tiers, even at 1×.
            let back = NSRect(x: 4, y: 14, width: 10, height: 2)
            let middle = NSRect(x: 2, y: 11, width: 14, height: 2)
            NSBezierPath(roundedRect: back, xRadius: 1, yRadius: 1).fill()
            NSBezierPath(roundedRect: middle, xRadius: 1, yRadius: 1).fill()
            let front = NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 16, height: 9),
                                     xRadius: 2.5, yRadius: 2.5)
            front.append(NSBezierPath(roundedRect: NSRect(x: 3, y: 3, width: 12, height: 5),
                                      xRadius: 1, yRadius: 1))
            front.windingRule = .evenOdd
            front.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Sky Paste"
        return image
    }()
}

extension Shelf {
    func installMenuAccess() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            button.image = MenuBarIcon.cards
            button.toolTip = "Sky Paste • Click for the shelf, right-click for settings and quit"
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        let main = NSMenu()
        let appItem = main.addItem(withTitle: "Sky Paste", action: nil, keyEquivalent: "")
        appItem.submenu = commands()
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = Self.editMenu()
        NSApp.mainMenu = main
    }

    // Leave every target nil so AppKit routes these to the focused field editor.
    // With nothing being edited, no responder handles them and they do nothing.
    // The panel claims shelf shortcuts, including Command-C on cards, first.
    static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return edit
    }

    private func commands() -> NSMenu {
        let menu = NSMenu(title: "Sky Paste")
        let showItem = menu.addItem(withTitle: "Show Sky Paste", action: #selector(revealShelf), keyEquivalent: "")
        showItem.target = self
        menu.addItem(withTitle: "Settings…", action: #selector(revealSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Sky Paste", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
        return menu
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            commands().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
        } else {
            toggle()
        }
    }

    @objc private func revealShelf() {
        if !open { show() }
        else { panel.makeKeyAndOrderFront(nil) }
    }

    @objc private func revealSettings() {
        revealShelf()
        showSettings()
    }

    // Finder and Dock reopen requests remain a fallback even with the status item hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if panel != nil { revealShelf() }
        return false
    }

    func setBackground(_ enabled: Bool) {
        guard !demo else { return }
        let policy: NSApplication.ActivationPolicy = enabled ? .accessory : .regular
        if NSApp.activationPolicy() == policy || NSApp.setActivationPolicy(policy) {
            access.runInBackground = enabled
            UserDefaults.standard.set(enabled, forKey: "runInBackground")
        } else {
            access.runInBackground = NSApp.activationPolicy() == .accessory
            message = "Couldn’t change Dock visibility."
        }
    }

    func setMenuIcon(_ visible: Bool) {
        guard !demo else { return }
        access.setMenuIcon(visible)
        status.isVisible = access.showMenuIcon
        UserDefaults.standard.set(access.showMenuIcon, forKey: "showMenuIcon")
    }

    func configureShortcut() {
        guard !demo else { return }
        // Reveal the status item before any registration can fail.
        status.isVisible = true
        shortcut.action = { [weak self] in self?.shortcutPressed() }
        // Launch never rewrites the saved choice, even when registration fails.
        if case .failed = shortcut.apply(hotKey) {
            message = "Shortcut unavailable. Choose another in Settings."
        } else {
            message = ""
        }
        updateShortcutAccess()
    }

    func updateShortcutAccess() {
        guard !demo else { return }
        let wantsIcon = UserDefaults.standard.object(forKey: "showMenuIcon") as? Bool ?? true
        let registered = shortcut.active != nil
        access.applyShortcut(enabled: registered, registered: registered, wantsMenuIcon: wantsIcon)
        setMenuIcon(access.showMenuIcon)
    }
}
