import SwiftUI
import CryptoKit

@MainActor final class PausedHost: CaptureHold {
    var paused = false
    var storageProblem: String?
}
@main enum InterruptedPanel {
    @MainActor static func main() async throws {
        precondition(NSApp == nil)
        let args=CommandLine.arguments
        let source=URL(fileURLWithPath:args[1]).resolvingSymlinksInPath()
        guard source.lastPathComponent == "store", source.deletingLastPathComponent().lastPathComponent.hasPrefix("exchange-test-"),
              source.deletingLastPathComponent().deletingLastPathComponent().path == URL(fileURLWithPath:args[0]).resolvingSymlinksInPath().deletingLastPathComponent().path else { exit(2) }
        let mode=args[2]
        let host=PausedHost()
        let store=ReviewStore(source:source,key:{SymmetricKey(data:Data(repeating:0xca,count:32))}, checkpoint: { point,_ in
            if mode == String(describing:point) {
                FileHandle.standardOutput.write(Data("paused\n".utf8))
                _ = readLine()
                exit(33)
            }
        })
        let model=ReviewFlow(host:host,storage:store)
        await model.start()
        precondition(model.selected == nil)
        if mode=="ambiguous" {
            guard model.phase == .blocked(.ambiguous) && model.result==nil else { print("unexpected",model.phase);return }
        } else {
            guard model.phase == .choosing else { print("unexpected",model.phase);return }
            if mode=="cancel" {await model.cancel()}
            else {
                let index=Int(mode) ?? 0
                precondition(index<model.rows.count)
                if index>2 { model.turn(1) }
                let row=model.rows[index]
                model.pick(row.id); model.advance()
                precondition(model.phase == .confirm(row.id))
                if mode=="cancel-final" {await model.cancel()}
                else {
                    await model.confirm(row.id)
                    precondition(model.phase == .prepared && model.result != nil)
                }
            }
            if mode.hasPrefix("cancel") {precondition(model.phase == .cancelled && model.result==nil)}
        }
        precondition(host.paused && host.storageProblem != nil && NSApp == nil)
        print("OK")
    }
}
