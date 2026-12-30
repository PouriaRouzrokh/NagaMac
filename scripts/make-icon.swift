// Draws the app icon. Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit
let folder = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = points * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(px) / 1024)
    t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.19, blue: 0.21, alpha: 1), ending: NSColor(srgbRed: 0.06, green: 0.08, blue: 0.09, alpha: 1))!.draw(in: tile, angle: -90)
    // Thumb grid: three columns, four rows, one key lit.
    for row in 0..<4 {
        for column in 0..<3 {
            let key = NSBezierPath(roundedRect: NSRect(x: 262 + CGFloat(column) * 175, y: 226 + CGFloat(row) * 148, width: 150, height: 122), xRadius: 30, yRadius: 30)
            (row == 2 && column == 1 ? NSColor(srgbRed: 0.27, green: 0.87, blue: 0.38, alpha: 1) : NSColor(white: 1, alpha: 0.2)).setFill()
            key.fill()
        }
    }
    try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(folder)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}
