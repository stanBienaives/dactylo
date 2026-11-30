// Génère l'icône du menu des sources de saisie :
//   swift tools/make_icon.swift <sortie.tiff> [aperçu.png]
// TIFF multi-résolution : 16×16 pt en @1x et @2x, comme les icônes système.
import AppKit

let points: CGFloat = 16

func render(scale: CGFloat) -> NSBitmapImageRep {
    let pixels = Int(points * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: points, height: points)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: points, height: points)
    let line: CGFloat = 1.25
    let box = NSBezierPath(roundedRect: rect.insetBy(dx: 1 + line / 2, dy: 1 + line / 2),
                           xRadius: 3, yRadius: 3)
    box.lineWidth = line
    NSColor.black.setStroke()
    box.stroke()

    // Centrage optique : sur la hauteur des capitales, pas sur la hauteur de ligne.
    let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
    let text = NSAttributedString(string: "D", attributes: [.font: font, .foregroundColor: NSColor.black])
    let glyph = text.boundingRect(with: rect.size, options: [.usesDeviceMetrics])
    let baseline = (points - font.capHeight) / 2
    let x = (points - glyph.width) / 2 - glyph.minX
    text.draw(at: NSPoint(x: x, y: baseline + font.descender))

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let reps = [render(scale: 1), render(scale: 2)]
let args = CommandLine.arguments
try! NSBitmapImageRep.tiffRepresentationOfImageReps(in: reps, using: .none, factor: 0)!
    .write(to: URL(fileURLWithPath: args[1]))

if args.count > 2 {
    // Aperçu agrandi ×8 sur fond blanc, avec un repère de centre, pour vérifier le centrage.
    let big = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { r in
        NSColor.white.setFill(); r.fill()
        NSGraphicsContext.current?.imageInterpolation = .none
        reps[1].draw(in: r)
        NSColor.red.withAlphaComponent(0.5).setStroke()
        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: 128, y: 0)); cross.line(to: NSPoint(x: 128, y: 256))
        cross.move(to: NSPoint(x: 0, y: 128)); cross.line(to: NSPoint(x: 256, y: 128))
        cross.stroke()
        return true
    }
    let png = NSBitmapImageRep(data: big.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: args[2]))
}
