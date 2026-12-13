// Draws the app icon: Pip, the Hello 5K mascot, running over a "HELLO 5K" label band.
// Usage: swift scripts/make-icon.swift ios icon.png
//        swift scripts/make-icon.swift watch icon.png
// then copy each into iOS/ or Watch/ Assets.xcassets/AppIcon.appiconset.
// Drawn in a 180-unit box (y down) to match the design canvas. The watch version
// raises the band and shrinks Pip so the circular mask doesn't clip the lettering.
import AppKit

let watch = CommandLine.arguments[1] == "watch"
let out = CommandLine.arguments[2]
let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let k = CGFloat(size) / 180
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: k, y: -k)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
let ink = rgb(0x16130f), orange = rgb(0xff7a1a), cyan = rgb(0x3fd0e0), yellow = rgb(0xffd21f)

func stroke(_ color: CGColor, _ width: CGFloat, _ build: (CGMutablePath) -> Void) {
    let p = CGMutablePath(); build(p)
    ctx.addPath(p); ctx.setStrokeColor(color); ctx.setLineWidth(width)
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath()
}
func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
    ctx.setFillColor(color); ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}
func shoe(_ x: CGFloat, _ y: CGFloat, _ degrees: CGFloat) {
    ctx.saveGState()
    ctx.translateBy(x: x, y: y); ctx.rotate(by: degrees * .pi / 180); ctx.translateBy(x: -2, y: 10)
    let upper = CGMutablePath()
    upper.move(to: CGPoint(x: -6, y: 2)); upper.addLine(to: CGPoint(x: -6, y: -8))
    upper.addQuadCurve(to: CGPoint(x: 2, y: -14), control: CGPoint(x: -6, y: -14))
    upper.addLine(to: CGPoint(x: 10, y: -14))
    upper.addQuadCurve(to: CGPoint(x: 24, y: -5), control: CGPoint(x: 14, y: -6))
    upper.addQuadCurve(to: CGPoint(x: 32, y: 2), control: CGPoint(x: 32, y: -4))
    upper.closeSubpath()
    ctx.addPath(upper); ctx.setFillColor(rgb(0xffffff)); ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: CGRect(x: -7, y: 1, width: 40, height: 6), cornerWidth: 3, cornerHeight: 3, transform: nil))
    ctx.setFillColor(cyan); ctx.fillPath()
    ctx.restoreGState()
}
func pip() {
    stroke(ink, 10) { p in
        p.move(to: CGPoint(x: 82, y: 128)); p.addLine(to: CGPoint(x: 64, y: 154))
        p.move(to: CGPoint(x: 106, y: 128)); p.addLine(to: CGPoint(x: 124, y: 154))
    }
    shoe(64, 154, 15); shoe(124, 154, -15)
    dot(94, 86, 50, orange)
    stroke(cyan, 12) { p in
        p.move(to: CGPoint(x: 48, y: 70)); p.addQuadCurve(to: CGPoint(x: 140, y: 70), control: CGPoint(x: 94, y: 52))
    }
    dot(104, 92, 11, rgb(0xffffff)); dot(128, 92, 11, rgb(0xffffff))
    dot(108, 93, 5, ink); dot(132, 93, 5, ink)
    stroke(ink, 5) { p in
        p.move(to: CGPoint(x: 108, y: 114)); p.addQuadCurve(to: CGPoint(x: 128, y: 114), control: CGPoint(x: 118, y: 122))
    }
}
func label(_ text: String, size: CGFloat, centreX: CGFloat, baseline: CGFloat) {
    let base = NSFont.systemFont(ofSize: size, weight: .heavy)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(cgColor: yellow)!, .kern: 1])
    let line = CTLineCreateWithAttributedString(str)
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    ctx.saveGState()
    ctx.translateBy(x: centreX, y: baseline); ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = CGPoint(x: -width / 2, y: 0)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

// Ground
ctx.setFillColor(yellow); ctx.fill(CGRect(x: 0, y: 0, width: 180, height: 180))

// Layout: (speed-line y's and x-range, Pip offset and scale, band top, text size and baseline)
let lines: [(y: CGFloat, x0: CGFloat, x1: CGFloat)] = watch
    ? [(34, 34, 52), (48, 28, 50), (62, 34, 52)]
    : [(40, 22, 46), (56, 14, 42), (72, 22, 46)]
let (tx, ty, sc): (CGFloat, CGFloat, CGFloat) = watch ? (27, -10, 0.72) : (24, -14, 0.8)
let bandTop: CGFloat = watch ? 122 : 134
let (textSize, baseline): (CGFloat, CGFloat) = watch ? (19, 146) : (28, 167)

// Speed lines
stroke(rgb(0x16130f, 0.3), 6) { p in
    for l in lines { p.move(to: CGPoint(x: l.x0, y: l.y)); p.addLine(to: CGPoint(x: l.x1, y: l.y)) }
}
// Pip
ctx.saveGState(); ctx.translateBy(x: tx, y: ty); ctx.scaleBy(x: sc, y: sc); pip(); ctx.restoreGState()
// Label band
ctx.setFillColor(ink); ctx.fill(CGRect(x: 0, y: bandTop, width: 180, height: 180 - bandTop))
label("HELLO 5K", size: textSize, centreX: 90, baseline: baseline)

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
