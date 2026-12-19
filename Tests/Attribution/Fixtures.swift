import AppKit

// In-process items and scripted observations only. No workspace or pasteboard instance.
enum Fixture {
    static let origin = Date(timeIntervalSince1970: 1_800_000_000)
    static let prior = RevisionSample(count: 41, time: origin)
    static func identity(_ app: SourceApp, pid: Int32 = 100) -> CaptureIdentity {
        .init(pid: pid, launched: origin - 10, id: app.rawValue, name: app.name, path: app.path, unique: true)
    }
    static func item(_ marker: String?, _ text: String = "Synthetic note") -> NSPasteboardItem {
        let value = NSPasteboardItem()
        precondition(value.setString(text, forType: .string))
        if let marker { precondition(value.setString(marker, forType: .init("org.nspasteboard.source"))) }
        return value
    }
    static func run(_ app: CaptureIdentity?, _ marker: String?, prior: RevisionSample? = prior,
                    age: Double = 0.6, text: String = "Synthetic note", ignored: String = "") -> Clip? {
        Clipboard.capture(ignored: ignored, revision: 42, previous: prior, ownPID: 99, identity: { app },
                          count: { 42 }, items: { [item(marker, text)] }, now: { origin + age }, verify:verify)
    }
    static func sample(_ app: SourceApp, _ text: String = "Synthetic note") -> Clip {
        run(identity(app),app.rawValue,text:text)!
    }
}

// Test values only. Paths are strings compared by the mock, never opened.
extension SourceApp {
    static let safari = SourceApp(rawValue:"com.apple.Safari",name:"Safari")!
    static let notes = SourceApp(rawValue:"com.apple.Notes",name:"Notes")!
    static let mail = SourceApp(rawValue:"com.apple.mail",name:"Mail")!
    static let finder = SourceApp(rawValue:"com.apple.finder",name:"Finder")!
    static let messages = SourceApp(rawValue:"com.apple.MobileSMS",name:"Messages")!
    static let calendar = SourceApp(rawValue:"com.apple.iCal",name:"Calendar")!
    static let calculator = SourceApp(rawValue:"com.apple.calculator",name:"Calculator")!
    static let claude = SourceApp(rawValue:"com.anthropic.claudefordesktop",name:"Claude")!
    static let arbitrary = SourceApp(rawValue:"dev.fixture.writer-42",name:"Atelier 夜")!
    static let textEditor = SourceApp(rawValue:"com.apple.TextEdit",name:"TextEdit")!
    static let samples: [SourceApp] = [.finder,.safari,.mail,.messages,.notes,.claude,.calendar,.calculator,.arbitrary,.textEditor]
    var path:String { "/Applications/" + name + ".app" }
}

extension Fixture {
    static func verify(_ app:SourceApp, _ path:String) -> Bool {
        SourceApp.samples.contains(app) && path == app.path
    }
    // Small transparent ICNS containing one PNG. Never read installed artwork.
    static func icon(red:Bool = false, nearBlue:Bool = false) -> Data {
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:128,pixelsHigh:128,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
            colorSpaceName:.deviceRGB,bytesPerRow:512,bitsPerPixel:32)!
        let pixels=rep.bitmapData!
        pixels.initialize(repeating:0,count:128*512)
        for y in 8..<120 {
            for x in 8..<120 where x < 54 || x > 74 || y < 42 {
                let i=y*512+x*4
                pixels[i]=red ? 136 : 0
                pixels[i+1]=red ? 32 : (nearBlue ? 110 : 65)
                pixels[i+2]=red ? 22 : (nearBlue ? 255 : 158)
                pixels[i+3]=255
            }
        }
        let png = rep.representation(using:.png,properties:[:])!
        func size(_ n:Int) -> Data { withUnsafeBytes(of:UInt32(n).bigEndian){ Data($0) } }
        return Data("icns".utf8) + size(png.count+16) + Data("ic07".utf8) + size(png.count+8) + png
    }
    static let bytes = icon()
}
