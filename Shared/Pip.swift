import SwiftUI

/// Pip, the Hello 5K mascot: a round orange runner in a cyan sweatband and white shoes,
/// the same character as the app icon. Drawn in code in a 180-point box (y down, as
/// on the design canvas) so it scales to any size and can move.
enum PipMood: Sendable {
    /// Smiling, eyes open.
    case happy
    /// Brows down, flat mouth: before a hard run.
    case determined
    /// Soft closed eyes and a sweat drop: after a miss or a tough day.
    case encouraging
    /// Eyes squeezed shut, open grin, sparkles: big moments.
    case cheering
}

enum PipMotion: Sendable {
    /// Legs in stride, not moving.
    case still
    /// Running in place: legs swing, body bobs.
    case run
    /// Bouncing on the spot.
    case cheer
}

enum PipPalette {
    static let yellow = Color(red: 1, green: 0.824, blue: 0.122)        // #ffd21f
    static let orange = Color(red: 1, green: 0.478, blue: 0.102)        // #ff7a1a
    static let cyan = Color(red: 0.247, green: 0.816, blue: 0.878)      // #3fd0e0
    static let ink = Color(red: 0.086, green: 0.075, blue: 0.059)       // #16130f
}

/// The app's main buttons: ink on Pip orange (or yellow), full width. White on orange
/// is about 2.3:1, too faint to read in sunlight; ink is about 7:1.
struct PipPrimaryLabel<Content: View>: View {
    var minHeight: CGFloat = 50
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.headline)
            .foregroundStyle(PipPalette.ink)
            .frame(maxWidth: .infinity, minHeight: minHeight)
    }
}

struct PipView: View {
    var mood: PipMood = .happy
    var motion: PipMotion = .still
    /// Leg colour: ink on light grounds, white on black (the watch).
    var legColor: Color = PipPalette.ink
    /// False for a single drawing, as widgets need.
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if animated {
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    drawing(t: reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate)
                }
            } else {
                drawing(t: 0)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func drawing(t: Double) -> some View {
        Canvas { gc, size in
            gc.scaleBy(x: size.width / 180, y: size.height / 180)
            draw(in: &gc, t: t)
        }
    }

    private func draw(in gc: inout GraphicsContext, t: Double) {
        let animate = animated && !reduceMotion
        // Legs: angle from vertical in degrees, positive = foot forward (to the right).
        var front = 35.0, back = -35.0, lift = 0.0
        if animate {
            switch motion {
            case .run:
                let s = sin(t * 2 * .pi * 1.6)
                front = 35 * s; back = -35 * s
                lift = -4 * abs(s)
            case .cheer:
                lift = -10 * abs(sin(t * 2 * .pi * 1.1))
            case .still: break
            }
        }
        gc.translateBy(x: 0, y: lift)

        for (hipX, angle) in [(82.0, back), (106.0, front)] {
            let hip = CGPoint(x: hipX, y: 124)
            let r = angle * .pi / 180
            let foot = CGPoint(x: hip.x + 32 * sin(r), y: hip.y + 32 * cos(r))
            var leg = Path(); leg.move(to: hip); leg.addLine(to: foot)
            gc.stroke(leg, with: .color(legColor), style: StrokeStyle(lineWidth: 10, lineCap: .round))
            shoe(&gc, at: foot, degrees: -angle * 15 / 35)
        }

        gc.fill(Path(ellipseIn: CGRect(x: 44, y: 36, width: 100, height: 100)), with: .color(PipPalette.orange))
        var band = Path()
        band.move(to: CGPoint(x: 48, y: 70)); band.addQuadCurve(to: CGPoint(x: 140, y: 70), control: CGPoint(x: 94, y: 52))
        gc.stroke(band, with: .color(PipPalette.cyan), style: StrokeStyle(lineWidth: 12, lineCap: .round))

        let ink = GraphicsContext.Shading.color(PipPalette.ink)
        let line = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
        switch mood {
        case .happy, .determined:
            // Blink for a moment every 4 seconds.
            let open = animate && t.truncatingRemainder(dividingBy: 4) < 0.14 ? 0.12 : 1.0
            for (x, px) in [(104.0, 108.0), (128.0, 132.0)] {
                gc.fill(Path(ellipseIn: CGRect(x: x - 11, y: 92 - 11 * open, width: 22, height: 22 * open)), with: .color(.white))
                gc.fill(Path(ellipseIn: CGRect(x: px - 5, y: 93 - 5 * open, width: 10, height: 10 * open)), with: ink)
            }
            var mouth = Path()
            if mood == .happy {
                mouth.move(to: CGPoint(x: 108, y: 114)); mouth.addQuadCurve(to: CGPoint(x: 128, y: 114), control: CGPoint(x: 118, y: 122))
            } else {
                mouth.move(to: CGPoint(x: 110, y: 116)); mouth.addLine(to: CGPoint(x: 126, y: 116))
                var brows = Path()
                brows.move(to: CGPoint(x: 94, y: 75)); brows.addLine(to: CGPoint(x: 112, y: 80))
                brows.move(to: CGPoint(x: 138, y: 75)); brows.addLine(to: CGPoint(x: 120, y: 80))
                gc.stroke(brows, with: ink, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            gc.stroke(mouth, with: ink, style: line)
        case .encouraging, .cheering:
            var eyes = Path()
            eyes.move(to: CGPoint(x: 96, y: 95)); eyes.addQuadCurve(to: CGPoint(x: 112, y: 95), control: CGPoint(x: 104, y: 86))
            eyes.move(to: CGPoint(x: 120, y: 95)); eyes.addQuadCurve(to: CGPoint(x: 136, y: 95), control: CGPoint(x: 128, y: 86))
            gc.stroke(eyes, with: ink, style: line)
            if mood == .encouraging {
                var smile = Path()
                smile.move(to: CGPoint(x: 108, y: 113)); smile.addQuadCurve(to: CGPoint(x: 128, y: 113), control: CGPoint(x: 118, y: 120))
                gc.stroke(smile, with: ink, style: line)
                var drop = Path()
                drop.move(to: CGPoint(x: 146, y: 50))
                drop.addQuadCurve(to: CGPoint(x: 146, y: 68), control: CGPoint(x: 155, y: 64))
                drop.addQuadCurve(to: CGPoint(x: 146, y: 50), control: CGPoint(x: 137, y: 64))
                gc.fill(drop, with: .color(PipPalette.cyan))
            } else {
                var grin = Path()
                grin.move(to: CGPoint(x: 104, y: 107)); grin.addQuadCurve(to: CGPoint(x: 132, y: 107), control: CGPoint(x: 118, y: 132))
                grin.closeSubpath()
                gc.fill(grin, with: ink)
                // Sparkles that pulse with the bounce.
                let pulse = animate ? 0.75 + 0.25 * abs(sin(t * 2 * .pi * 1.1)) : 1
                var rays = Path()
                for (a, b) in [((40.0, 30.0), (48.0, 40.0)), ((94.0, 8.0), (94.0, 22.0)), ((148.0, 30.0), (140.0, 40.0))] {
                    let mid = CGPoint(x: (a.0 + b.0) / 2, y: (a.1 + b.1) / 2)
                    rays.move(to: CGPoint(x: mid.x + (a.0 - mid.x) * pulse, y: mid.y + (a.1 - mid.y) * pulse))
                    rays.addLine(to: CGPoint(x: mid.x + (b.0 - mid.x) * pulse, y: mid.y + (b.1 - mid.y) * pulse))
                }
                gc.stroke(rays, with: .color(PipPalette.cyan), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
        }
    }

    private func shoe(_ gc: inout GraphicsContext, at p: CGPoint, degrees: Double) {
        var g = gc
        g.translateBy(x: p.x, y: p.y)
        g.rotate(by: .degrees(degrees))
        g.translateBy(x: -2, y: 10)
        var upper = Path()
        upper.move(to: CGPoint(x: -6, y: 2)); upper.addLine(to: CGPoint(x: -6, y: -8))
        upper.addQuadCurve(to: CGPoint(x: 2, y: -14), control: CGPoint(x: -6, y: -14))
        upper.addLine(to: CGPoint(x: 10, y: -14))
        upper.addQuadCurve(to: CGPoint(x: 24, y: -5), control: CGPoint(x: 14, y: -6))
        upper.addQuadCurve(to: CGPoint(x: 32, y: 2), control: CGPoint(x: 32, y: -4))
        upper.closeSubpath()
        g.fill(upper, with: .color(.white))
        g.fill(Path(roundedRect: CGRect(x: -7, y: 1, width: 40, height: 6), cornerRadius: 3), with: .color(PipPalette.cyan))
    }
}
