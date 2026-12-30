// Draws the app icon. Usage: swift icon.swift out.png
import AppKit

let S = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: S, pixelsHigh: S, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func c(_ h: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255)/255, green: CGFloat(h >> 8 & 255)/255, blue: CGFloat(h & 255)/255, alpha: a)
}
func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func shadowed(_ blur: CGFloat, _ dy: CGFloat, _ a: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: dy)
    s.shadowColor = c(0x04201F, a); s.set(); draw()
    NSGraphicsContext.restoreGraphicsState()
}

// Background tile
let tile = rr(100, 100, 824, 824, 186)
shadowed(24, -10, 0.35) { c(0x2B2F77).setFill(); tile.fill() }
NSGradient(starting: c(0x6C7BEA), ending: c(0x272A6B))!.draw(in: tile, angle: -90)

// E-reader
shadowed(44, -20, 0.45) { c(0x20282B).setFill(); rr(292, 176, 440, 588, 48).fill() }
NSGradient(starting: c(0x3A4549), ending: c(0x1D2527))!.draw(in: rr(292, 176, 440, 588, 48), angle: -90)
NSGradient(starting: c(0xFFF9EA), ending: c(0xF1E4C6))!.draw(in: rr(328, 248, 368, 480, 16), angle: -90)
c(0x8B979A).setFill(); rr(476, 204, 72, 16, 8).fill()

// Lines of text
c(0xB9A985).setFill()
for (i, w) in [288, 288, 180].enumerated() { rr(368, 380 - CGFloat(i) * 44, CGFloat(w), 18, 9).fill() }

// Arrow dropping into the page
let a = NSBezierPath()
a.move(to: NSPoint(x: 462, y: 850)); a.line(to: NSPoint(x: 562, y: 850))
a.line(to: NSPoint(x: 562, y: 610)); a.line(to: NSPoint(x: 648, y: 610))
a.line(to: NSPoint(x: 512, y: 456)); a.line(to: NSPoint(x: 376, y: 610))
a.line(to: NSPoint(x: 462, y: 610)); a.close()
a.lineJoinStyle = .round; a.lineWidth = 28
shadowed(22, -10, 0.35) { c(0xFFB52E).set(); a.fill(); a.stroke() }
c(0xFFB52E).set(); a.fill(); a.stroke()

try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
