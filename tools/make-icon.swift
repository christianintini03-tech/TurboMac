// Disegna l'icona di TurboMac (uguale a TurboPC) in tutte le misure dell'AppIcon.
// Uso: make-icon <cartella.iconset>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let s = CGFloat(px)
    // Griglia delle icone macOS: quadrato arrotondato di 824/1024 centrato.
    let inset = s * 100 / 1024
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = rect.width * 0.225
    let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    if px >= 64 {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
        shadow.shadowBlurRadius = s * 0.02
        shadow.shadowOffset = NSSize(width: 0, height: -s * 0.008)
        shadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSShadow().set()
    }

    // Gradiente diagonale #4C8DFF → #8A5CFF (dall'alto a sinistra al basso a destra).
    let g = NSGradient(starting: color(0x4C8DFF), ending: color(0x8A5CFF))!
    g.draw(in: shape, angle: -45)

    // Fulmine bianco: coordinate 0–1 con origine in alto a sinistra.
    let pts: [(CGFloat, CGFloat)] = [(0.60, 0.02), (0.16, 0.58), (0.46, 0.58), (0.36, 0.98), (0.84, 0.40), (0.53, 0.40), (0.66, 0.02)]
    let boltBox = rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.2)
    let bolt = NSBezierPath()
    for (i, p) in pts.enumerated() {
        let pt = NSPoint(x: boltBox.minX + p.0 * boltBox.width, y: boltBox.maxY - p.1 * boltBox.height)
        if i == 0 { bolt.move(to: pt) } else { bolt.line(to: pt) }
    }
    bolt.close()
    NSColor.white.setFill()
    bolt.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! render(px).write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
    }
}
if out.hasSuffix(".appiconset") {
    // Catalogo per Xcode: stesse immagini più il Contents.json.
    var images: [String] = []
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            images.append("{\"filename\":\"\(name)\",\"idiom\":\"mac\",\"scale\":\"\(scale)x\",\"size\":\"\(base)x\(base)\"}")
        }
    }
    let json = "{\"images\":[" + images.joined(separator: ",") + "],\"info\":{\"author\":\"xcode\",\"version\":1}}"
    try! json.write(to: URL(fileURLWithPath: out).appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
} else {
    let preview = URL(fileURLWithPath: out).deletingLastPathComponent().appendingPathComponent("AppIcon-1024.png")
    try! render(1024).write(to: preview)
}
print("Icona generata in \(out)")
