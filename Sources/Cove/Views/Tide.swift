import SwiftUI

// Cove's signature: the island is a pool of black water, and whatever is live is the tide in it.
// A wave means something is moving (music playing, a voice, a countdown); still water means it's
// paused or quiet. How far the lit water reaches is how far along it is. The color says whose it is:
// the album's, the agent's, or Cove's own blue.

/// The shape of the water's surface, kept apart from the drawing so it can be tested.
enum TideMath {
    /// How far (in points) the surface sits above or below its resting line at `x`. Never more than `amplitude`.
    static func offset(x: Double, time: Double, amplitude: Double) -> Double {
        let long: Double = sin(x / 23 + time * 1.5)
        let short: Double = sin(x / 11 - time * 1.1)
        return amplitude * (0.68 * long + 0.32 * short)
    }

    /// 1 behind the playhead (lit, moving water), easing to 0.3 ahead of it (calm water still to come).
    static func swell(x: Double, head: Double) -> Double {
        let ahead: Double = min(max((x - head) / 28, 0), 1)
        return 1 - 0.7 * ahead
    }
}

/// Water along the bottom of whatever it's behind. Purely decoration: never takes clicks.
struct Tide: View {
    var color: Color
    /// 0...1, how far across the lit water reaches. nil lights the whole surface evenly.
    var progress: (Date) -> Double? = { _ in nil }
    /// How high the surface sits, in points from the bottom.
    var level: (Date) -> CGFloat
    var amplitude: CGFloat = 3
    /// Whether the water moves. Still water costs nothing to draw.
    var moving: Bool
    /// Overall strength, so quiet water stays in the background.
    var strength: Double = 1

    var body: some View {
        let animates = moving && !Theme.reduceMotion
        // Reduce Motion: the wave holds still and the picture steps once a second. Paused is flat either way.
        TimelineView(.animation(minimumInterval: Theme.reduceMotion ? 1 : 1.0 / 24, paused: !moving)) { timeline in
            TideSurface(color: color, progress: progress(timeline.date), level: level(timeline.date),
                        amplitude: moving ? amplitude : 0, strength: strength,
                        time: animates ? timeline.date.timeIntervalSinceReferenceDate : 0)
                .animation(Theme.settle, value: moving)
                .animation(Theme.snappy, value: amplitude)
        }
        .animation(.easeInOut(duration: 0.6), value: color)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One frame of water. `amplitude` animates, so pausing lets the wave settle flat instead of freezing.
private struct TideSurface: View, Animatable {
    var color: Color
    var progress: Double?
    var level: CGFloat
    var amplitude: CGFloat
    var strength: Double
    var time: Double

    var animatableData: CGFloat {
        get { amplitude }
        set { amplitude = newValue }
    }

    var body: some View {
        Canvas { context, size in draw(in: context, size: size) }
    }

    private func height(at x: Double, head: Double, size: CGSize) -> CGFloat {
        let swell: Double = TideMath.swell(x: x, head: head)
        let offset: Double = TideMath.offset(x: x, time: time, amplitude: Double(amplitude) * swell)
        return size.height - level + CGFloat(offset)
    }

    private func surface(head: Double, size: CGSize) -> Path {
        var path = Path()
        var x: Double = -3
        path.move(to: CGPoint(x: CGFloat(x), y: height(at: x, head: head, size: size)))
        while x < Double(size.width) + 3 {
            x += 3
            path.addLine(to: CGPoint(x: CGFloat(x), y: height(at: x, head: head, size: size)))
        }
        return path
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        guard level > 0.5, size.width > 0 else { return }
        let width = Double(size.width)
        let head: Double = progress.map { min(max($0, 0), 1) * width } ?? width * 2
        let line: Path = surface(head: head, size: size)
        var water: Path = line
        water.addLine(to: CGPoint(x: size.width + 3, y: size.height + 3))
        water.addLine(to: CGPoint(x: -3, y: size.height + 3))
        water.closeSubpath()

        let top = CGPoint(x: 0, y: size.height - level - amplitude)
        let bottom = CGPoint(x: 0, y: size.height)
        // Water still to come: barely there.
        fill(water, line: line, in: context, from: top, to: bottom, body: 0.12, edge: 0.32)

        // Water behind the playhead: lit, with a soft leading edge.
        var lit = context
        let edge: Double = progress == nil ? 0 : 36
        let mask = Gradient(stops: [.init(color: .black, location: 0), .init(color: .clear, location: 1)])
        lit.clipToLayer { layer in
            layer.fill(Path(CGRect(origin: .zero, size: size)),
                       with: .linearGradient(mask, startPoint: CGPoint(x: head - edge, y: 0), endPoint: CGPoint(x: head + 1, y: 0)))
        }
        fill(water, line: line, in: lit, from: top, to: bottom, body: 0.62, edge: 1)

        guard progress != nil else { return }
        // A bead of light riding the surface marks where things are now.
        let center = CGPoint(x: min(max(CGFloat(head), 14), size.width - 14), y: height(at: min(max(head, 14), width - 14), head: head, size: size))
        let halo = CGRect(x: center.x - 14, y: center.y - 14, width: 28, height: 28)
        let glow = Gradient(colors: [color.opacity(0.6 * strength), color.opacity(0)])
        context.fill(Path(ellipseIn: halo), with: .radialGradient(glow, center: center, startRadius: 0, endRadius: 14))
        context.fill(Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)), with: .color(.white.opacity(strength)))
    }

    private func fill(_ water: Path, line: Path, in context: GraphicsContext, from top: CGPoint, to bottom: CGPoint,
                      body: Double, edge: Double) {
        let depth = Gradient(stops: [.init(color: color.opacity(body * strength), location: 0),
                                     .init(color: color.opacity(body * 0.35 * strength), location: 0.45),
                                     .init(color: color.opacity(0.02 * strength), location: 1)])
        context.fill(water, with: .linearGradient(depth, startPoint: top, endPoint: bottom))
        context.stroke(line, with: .color(color.opacity(edge * strength)), lineWidth: 1.5)
        // Light catching the crest.
        context.stroke(line, with: .color(.white.opacity(edge * 0.35 * strength)), lineWidth: 0.75)
    }
}

/// A round porthole that fills with water: how much of a timer, a class or a job is left or done.
struct TideGauge: View {
    var progress: Double
    var color: Color
    var size: CGFloat = 16

    var body: some View {
        let value = min(max(progress, 0), 1)
        ZStack {
            Circle().fill(color.opacity(0.14))
            GaugeWater(level: value)
                .fill(LinearGradient(colors: [color, color.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                .clipShape(Circle())
                .padding(size > 20 ? 2.5 : 1.5)
            Circle().strokeBorder(color.opacity(0.55), lineWidth: size > 20 ? 1.25 : 1)
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.4), value: value)
        .accessibilityHidden(true)
    }
}

private struct GaugeWater: Shape {
    var level: Double
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let full: Bool = level >= 0.995
        // The wave shifts along as the level changes, so it reads as liquid without animating all day.
        let phase: Double = level * 40
        let swing: Double = full ? 0 : Double(rect.height) * 0.06
        let rest: Double = Double(rect.maxY) - Double(rect.height) * level
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for step in 0...12 {
            let along = Double(step) / 12
            let y: Double = rest + swing * sin(along * 2 * Double.pi + phase)
            path.addLine(to: CGPoint(x: rect.minX + rect.width * CGFloat(along), y: CGFloat(y)))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
