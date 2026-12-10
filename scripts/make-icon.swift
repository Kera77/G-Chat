// Saját ikon generálása: swift scripts/make-icon.swift
// Zöld-türkiz lekerekített négyzet, benne fehér beszédbuborék három ponttal.
import AppKit

let outDir = "Resources/Assets.xcassets/AppIcon.appiconset"
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)

    // macOS ikonrács: 824×824-es alap 100 px margóval
    let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(red: 0.13, green: 0.70, blue: 0.45, alpha: 1),
               ending: NSColor(red: 0.05, green: 0.45, blue: 0.55, alpha: 1))!.draw(in: bg, angle: -90)

    let bubble = NSBezierPath(roundedRect: NSRect(x: 230, y: 340, width: 564, height: 400), xRadius: 120, yRadius: 120)
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: 330, y: 380))
    tail.line(to: NSPoint(x: 290, y: 250))
    tail.line(to: NSPoint(x: 450, y: 345))
    tail.close()
    NSColor.white.setFill()
    bubble.fill()
    tail.fill()

    NSColor(red: 0.09, green: 0.58, blue: 0.50, alpha: 1).setFill()
    for x in [370.0, 512.0, 654.0] {
        NSBezierPath(ovalIn: NSRect(x: x - 42, y: 498, width: 84, height: 84)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
        try render(pt * scale).write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
        images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["version": 1, "author": "xcode"]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: URL(fileURLWithPath: "\(outDir)/Contents.json"))
try #"{"info":{"version":1,"author":"xcode"}}"#.write(toFile: "Resources/Assets.xcassets/Contents.json", atomically: true, encoding: .utf8)
print("Ikon kész: \(outDir)")
