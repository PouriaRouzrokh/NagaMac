// Draws the picture behind the icons in the download window. Usage: swift scripts/dmg-background.swift <output.tiff>
import AppKit

let size = NSSize(width: 640, height: 480)
func text(_ s: String, _ font: NSFont, _ color: NSColor, top: CGFloat, height: CGFloat = 24) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineSpacing = 3
    s.draw(in: NSRect(x: 60, y: size.height - top - height, width: size.width - 120, height: height), withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
}

let picture = NSImage(size: size)
for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640 * scale, pixelsHigh: 480 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let dark = NSColor(white: 0.12, alpha: 1), gray = NSColor(white: 0.38, alpha: 1)
    // Finder draws icon names in black on a picture, so it stays light in dark mode too.
    NSColor(white: 0.97, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: size.width, height: 200).fill()
    NSColor(white: 0.87, alpha: 1).setFill()
    NSRect(x: 0, y: 200, width: size.width, height: 1).fill()

    text("Drag Naga Mac to Applications", .systemFont(ofSize: 17, weight: .semibold), dark, top: 34)
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 286, y: 330)); arrow.line(to: NSPoint(x: 354, y: 330))
    arrow.move(to: NSPoint(x: 338, y: 346)); arrow.line(to: NSPoint(x: 354, y: 330)); arrow.line(to: NSPoint(x: 338, y: 314))
    arrow.lineWidth = 4; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    NSColor(white: 0.6, alpha: 1).setStroke()
    arrow.stroke()

    text("The first time you open it, macOS will block it", .systemFont(ofSize: 14, weight: .semibold), dark, top: 302)
    text("Click Done. Then open System Settings, choose Privacy & Security, scroll down and click Open Anyway. You only do this once.",
         .systemFont(ofSize: 13), gray, top: 330, height: 60)
    picture.addRepresentation(rep)
}
try picture.tiffRepresentation(using: .lzw, factor: 0)!.write(to: URL(filePath: CommandLine.arguments[1]))
