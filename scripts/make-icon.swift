// Draws the app icon: a white running sneaker on Pip orange, with "5K" cut into the
// shoe by the heel, and a seam line above the sole.
// Usage: swift scripts/make-icon.swift light  icon.png         (iPhone and Watch)
//        swift scripts/make-icon.swift dark   icon-dark.png    (orange shoe on near-black)
//        swift scripts/make-icon.swift tinted icon-tinted.png  (white shoe, transparent; iOS tints it)
// then copy them into iOS/ and Watch/ Assets.xcassets/AppIcon.appiconset.
// Drawn in a 180-unit box (y down). The shoe sits low and narrow enough for the watch's
// round mask.
import AppKit

let mode = CommandLine.arguments[1], out = CommandLine.arguments[2]
let size = 1024, cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let k = CGFloat(size) / 180
ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: k, y: -k)

func c(_ h: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16 & 0xff) / 255, green: CGFloat(h >> 8 & 0xff) / 255, blue: CGFloat(h & 0xff) / 255, alpha: 1)
}
let orange: UInt32 = 0xff7a1a, nearBlack: UInt32 = 0x121110
// Background (none for tinted) and shoe colour.
let (background, shoe): (UInt32?, UInt32) = switch mode {
case "dark": (nearBlack, orange)
case "tinted": (nil, 0xffffff)
default: (orange, 0xffffff)
}
if let background { ctx.setFillColor(c(background)); ctx.fill(CGRect(x: 0, y: 0, width: 180, height: 180)) }

func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
/// Cuts a line out of the shoe, showing the background through it.
func cut(_ p: CGPath, _ width: CGFloat) {
    ctx.setBlendMode(.clear); ctx.addPath(p); ctx.setStrokeColor(c(0)); ctx.setLineWidth(width)
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath(); ctx.setBlendMode(.normal)
}

// The shoe, toe to the right, sole on y = 0.
let shape = CGMutablePath()
shape.move(to: P(-58, 0)); shape.addLine(to: P(46, 0))
shape.addCurve(to: P(72, -14), control1: P(60, 0), control2: P(70, -5))
shape.addCurve(to: P(58, -32), control1: P(76, -24), control2: P(68, -32))
shape.addCurve(to: P(30, -38), control1: P(52, -33), control2: P(40, -34))
shape.addCurve(to: P(-6, -62), control1: P(16, -44), control2: P(4, -60))
shape.addCurve(to: P(-16, -60), control1: P(-10, -64), control2: P(-14, -63))
shape.addCurve(to: P(-36, -54), control1: P(-22, -55), control2: P(-30, -54))
shape.addCurve(to: P(-56, -64), control1: P(-44, -56), control2: P(-50, -64))
shape.addLine(to: P(-62, -66)); shape.addLine(to: P(-66, -58))
shape.addCurve(to: P(-66, -12), control1: P(-68, -40), control2: P(-68, -22))
shape.addCurve(to: P(-58, 0), control1: P(-65, -4), control2: P(-62, 0))
shape.closeSubpath()

// The cut-outs clear only the shoe's layer, so the background shows through them.
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
ctx.saveGState(); ctx.translateBy(x: 90, y: 126); ctx.scaleBy(x: 0.92, y: 1.14)
ctx.addPath(shape); ctx.setFillColor(c(shoe)); ctx.fillPath()

// Seam above the sole.
let soleTop: CGFloat = -18
let seam = CGMutablePath(); seam.move(to: P(-68, soleTop - 1))
seam.addCurve(to: P(74, soleTop + 1), control1: P(-20, soleTop + 2), control2: P(40, soleTop + 7))
cut(seam, 3.4)
// Laces.
for p in [P(-3, -54), P(8, -47), P(19, -40)] {
    let l = CGMutablePath(); l.addLines(between: [P(p.x + 3, p.y - 5), P(p.x - 5, p.y + 6)]); cut(l, 4)
}
// "5K" by the heel.
let base = NSFont.systemFont(ofSize: 24, weight: .black)
let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 24) } ?? base
let line = CTLineCreateWithAttributedString(NSAttributedString(string: "5K", attributes: [.font: font, .foregroundColor: NSColor.black, .kern: -0.5]))
let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
ctx.saveGState(); ctx.translateBy(x: -34, y: -36); ctx.scaleBy(x: 1, y: -1)
ctx.textPosition = P(-b.midX, -b.midY); ctx.setBlendMode(.clear); CTLineDraw(line, ctx); ctx.restoreGState()
ctx.restoreGState()
ctx.endTransparencyLayer()

let img = ctx.makeImage()!
try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
