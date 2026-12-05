// Draws the app icon. Usage: swift scripts/make-icon.swift icon.png
// then copy icon.png into iOS/ and Watch/ Assets.xcassets/AppIcon.appiconset.
import AppKit
let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let s = CGFloat(size)
// Background gradient: warm orange to red-orange
let grad = CGGradient(colorsSpace: cs, colors: [
    CGColor(srgbRed: 1.0, green: 0.62, blue: 0.16, alpha: 1),
    CGColor(srgbRed: 0.96, green: 0.33, blue: 0.10, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
// Progress ring
let c = CGPoint(x: s/2, y: s/2), r = s * 0.33
ctx.setLineWidth(s * 0.07); ctx.setLineCap(.round)
ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.28))
ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false); ctx.strokePath()
ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
ctx.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - .pi * 2 * 0.72, clockwise: true); ctx.strokePath()
// "5K"
let base = NSFont.systemFont(ofSize: s * 0.27, weight: .heavy)
let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: s * 0.27) } ?? base
let str = NSAttributedString(string: "5K", attributes: [.font: font, .foregroundColor: NSColor.white])
let line = CTLineCreateWithAttributedString(str)
let b = CTLineGetImageBounds(line, ctx)
ctx.textPosition = CGPoint(x: c.x - b.width/2 - b.minX, y: c.y - b.height/2 - b.minY)
CTLineDraw(line, ctx)
let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
