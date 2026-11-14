// Renders SF Symbols to PNGs (black on transparent, 2×), for previewing icon choices: swift render-symbols.swift out name…
import AppKit
let args = Array(CommandLine.arguments.dropFirst())
let out = URL(fileURLWithPath: args[0])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for name in args.dropFirst() {
    let cfg = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { print("missing: \(name)"); continue }
    let side: CGFloat = 64
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side * 2), pixelsHigh: Int(side * 2), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: side, height: side)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = img.size
    img.draw(in: NSRect(x: (side - s.width) / 2, y: (side - s.height) / 2, width: s.width, height: s.height))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(name).png"))
    print("ok: \(name)")
}
