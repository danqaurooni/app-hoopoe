// Renders "Ab" in each named font at the language chip's size (14 pt, 2×), for previewing type choices:
// swift render-text.swift out "Font Name"…   Also prints which fonts exist.
import AppKit
let args = Array(CommandLine.arguments.dropFirst())
let out = URL(fileURLWithPath: args[0])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (i, name) in args.dropFirst().enumerated() {
    guard let font = NSFont(name: name, size: 15) else { print("missing: \(name)"); continue }
    let s = NSAttributedString(string: "Ab", attributes: [.font: font, .foregroundColor: NSColor.black])
    let w: CGFloat = 40, h: CGFloat = 28
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * 4), pixelsHigh: Int(h * 4), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: w, height: h)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let b = s.boundingRect(with: NSSize(width: 200, height: 100), options: [.usesLineFragmentOrigin])
    s.draw(at: NSPoint(x: (w - b.width) / 2, y: (h - b.height) / 2))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(String(format: "%02d.png", i)))
    print("ok: \(i) \(name)")
}
