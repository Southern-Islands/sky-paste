"""Prepare a reviewable test program. Never compile or execute it here."""
from pathlib import Path
import hashlib
import os
import tempfile

here = Path(__file__).resolve().parent
sources = here.parents[1] / "Sources"


def read(name):
    return (sources / (name + ".swift")).read_text()


def part(text, start, stop):
    left = text.index(start)
    return text[left:text.index(stop, left)]


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Review fixture seam: " + old)
    return text.replace(old, new)


# Only include the required branches. Never link the application, persistence,
# shortcut, capture, drop, editing or paste implementations.
app = read("App")
tabs = read("CollectionTab")
view = read("ShelfView")
selection = read("Selection")
model = read("Library")
model = part(model, "enum Capacity", "    static func available()") + """
    static func available() -> Int { 128 << 20 }
""" + part(model, "    static func fits(", "// Retention stops") + part(
    model, "struct SourceApp:", "    enum Admission:") + part(
    model, "    var clips: [Clip]", "    @discardableResult") + model[model.index("    var queued:"):]

# Native menus and rename fields, but never enter application-wide event tracking.
picker = read("BoardColorPicker")
picker = once(picker, "    @objc func showColors() {", """    var presented: NSMenu?
    var respond: ((NSTextField) -> NSApplication.ModalResponse)?
    @objc func showColors() {""")
picker = once(picker, part(picker, "        colorMenu()?.popUp", "\n"), "        presented = colorMenu()")
picker = once(picker, "alert.beginSheetModal(for: window) { [weak shelf] response in",
              "let complete: (NSApplication.ModalResponse) -> Void = { [weak shelf] response in")
picker = once(picker, "if shelf.boardFilter == name { shelf.boardFilter = next }\n        }",
              """if shelf.boardFilter == name { shelf.boardFilter = next }
        }
        guard let respond else { preconditionFailure("Missing synthetic response") }
        complete(respond(field))""")

# Keep the actual selection closure. A transparent geometry probe exposes the
# same closure to the local pointer driver without tracking a real mouse.
title = part(tabs, "    private var custom:", "        .overlay {")
title = once(title, "        Button {", "        let activate = { [s, isStack, isPinned, destination] in")
title = once(title, "        } label: {", "        }\n        return Button(action: activate) {")
title = once(title, "split: custom))", """split: custom))
        .background(Target(name: destination.name, activate: activate))""")
title = title.replace("hover == .add", "false")
header = part(view, "                status.frame(maxWidth:", "            }\n        }.controlSize")
# ForEach supplies identity. Explicit SwiftUI tag metadata requires a symbol
# absent from the unsigned interpreter. No picker selection is driven here.
header = once(header, '.tag("")', '').replace('.tag(name)', '')
collections = part(view, "    @ViewBuilder var collections:", "    @ViewBuilder var history:")
collections = collections.replace(", hint: $dropHint", "")
collections = once(collections, 'Button("History") { s.tab = "History" }',
                   'let home = { [s] in s.tab = "History" }\n            Button("History", action: home)')
collections = once(collections, 'selected: s.tab == "History"))',
                   'selected: s.tab == "History"))\n                .background(Target(name: "History", activate: home))')
# The synthetic data has two short names. Use the production fitting branch.
collections = once(collections, part(collections, "            ViewThatFits(in: .horizontal)", "\n        }\n    }"),
                   "            boardTabs(names).fixedSize()")
blocks = {
    "model": model,
    "placement": part(read("Placement"), "struct Placement", "    static func layout(") + "}",
    "selection": part(selection, "struct CardSelection", "struct ClipDeletion"),
    "destination": part(read("ClipDrag"), "enum ClipDestination", "enum ClipDrop"),
    "search": part(read("Search"), "final class ShelfSearchField", "        func controlTextDidChange") + "    }\n}",
    "picker": picker,
    "style": part(tabs, "struct CollectionStyle", "struct DropHint"),
    "title": part(tabs, "    private var isStack:", "    private func source") + title,
    "boards": part(app, "    var boards:", "    @Published var access"),
    "tab": part(app, "    @Published var tab =", "    var draggingCard:").replace("                resetPasteRequest()", ""),
    "filter": part(app, "    @Published var boardFilter", "    @Published var startHidden"),
    "results": part(app, "    var results:", "    var current:"),
    "dotKeys": part(app, "        if flags.isEmpty, let button", "        if flags == .command, let index"),
    "arrows": part(selection, "        guard flags.isEmpty || flags == .shift", "\n    }\n}"),
    "inset": part(view, "            let topInset:", "            if s.loading"),
    "surface": part(view, "        .padding(.horizontal, 16).padding(.bottom, 12)", "        // VoiceOver"),
    "header": header,
    "collections": collections,
    "overflow": part(view, "                // The label itself", "        }\n    }\n\n    @ViewBuilder var collections"),
    "chrome": view[view.index("struct HeaderChrome:"):],
}
text = (here / "Driver.swift.in").read_text()
for key, block in blocks.items():
    text = once(text, "/*@" + key + "*/", block.rstrip())
if "/*@" in text:
    raise ValueError("Missing fixture code")
out = Path(tempfile.mkdtemp(prefix="SkyShelfIntegrated.", dir="/private/tmp"))
for sub in ("home", "tmp", "modules", "output"):
    (out / sub).mkdir(mode=0o700)
path = out / "Fixture.swift"
path.write_text(text)
os.chmod(path, 0o400)
print(out, hashlib.sha256(path.read_bytes()).hexdigest())
