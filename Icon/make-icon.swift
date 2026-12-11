// Draws Notch's app icon: a white outline of a notch on a plain dark background.
// Run: swift Icon/make-icon.swift Icon/AppIcon.iconset  (build.sh does this if the .icns is missing)
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)

    // Background: Apple's standard icon size (824 in a 1024 canvas), one flat colour.
    let bg = CGRect(x: 100, y: 100, width: 824, height: 824)
    ctx.addPath(CGPath(roundedRect: bg, cornerWidth: 185, cornerHeight: 185, transform: nil))
    ctx.setFillColor(CGColor(red: 0.11, green: 0.11, blue: 0.13, alpha: 1))
    ctx.fillPath()

    // The notch: the top edge of a screen, dipping down into a rounded notch in the middle.
    // (y goes up in Core Graphics, so the "top" line is the higher y.)
    let top: CGFloat = 640, bottom: CGFloat = 440
    let left: CGFloat = 250, right: CGFloat = 774      // ends of the screen edge
    let nl: CGFloat = 372, nr: CGFloat = 652            // notch's outer edges
    let r: CGFloat = 70, f: CGFloat = 34                 // bottom corner radius, small top flare
    let p = CGMutablePath()
    p.move(to: CGPoint(x: left, y: top))
    p.addLine(to: CGPoint(x: nl - f, y: top))
    p.addQuadCurve(to: CGPoint(x: nl, y: top - f), control: CGPoint(x: nl, y: top))
    p.addLine(to: CGPoint(x: nl, y: bottom + r))
    p.addQuadCurve(to: CGPoint(x: nl + r, y: bottom), control: CGPoint(x: nl, y: bottom))
    p.addLine(to: CGPoint(x: nr - r, y: bottom))
    p.addQuadCurve(to: CGPoint(x: nr, y: bottom + r), control: CGPoint(x: nr, y: bottom))
    p.addLine(to: CGPoint(x: nr, y: top - f))
    p.addQuadCurve(to: CGPoint(x: nr + f, y: top), control: CGPoint(x: nr, y: top))
    p.addLine(to: CGPoint(x: right, y: top))
    ctx.addPath(p)
    ctx.setStrokeColor(.white)
    ctx.setLineWidth(34)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size)@2x.png"))
}
