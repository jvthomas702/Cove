import SwiftUI
import UniformTypeIdentifiers

/// The notch silhouette: a flat top that hugs the screen edge, soft concave "ears" where it meets the
/// menu bar, and Apple-style continuous (squircle) corners at the bottom — not plain circular arcs.
struct IslandShape: Shape {
    var ear: CGFloat
    var bottomRadius: CGFloat
    var roundedTop = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, bottomRadius) }
        set { ear = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        if roundedTop {
            return Path(roundedRect: r, cornerRadius: bottomRadius, style: .continuous)
        }
        let e = max(0, min(ear, r.width / 4))
        let radius = max(0, min(bottomRadius, (r.width - 2 * e) / 2, r.height))
        // Body: a continuous rounded rect whose top corners sit above the frame (so only the bottom ones show).
        let body = Path(
            roundedRect: CGRect(x: r.minX + e, y: r.minY - radius * 2, width: r.width - 2 * e, height: r.height + radius * 2),
            cornerRadius: radius,
            style: .continuous
        )
        guard e > 0.5 else { return body }

        var ears = Path()
        // Left ear: fills the corner between the menu bar edge and the island's side.
        ears.move(to: CGPoint(x: r.minX, y: r.minY))
        ears.addCurve(
            to: CGPoint(x: r.minX + e, y: r.minY + e),
            control1: CGPoint(x: r.minX + e * 0.62, y: r.minY),
            control2: CGPoint(x: r.minX + e, y: r.minY + e * 0.38)
        )
        ears.addLine(to: CGPoint(x: r.minX + e + 1, y: r.minY + e))
        ears.addLine(to: CGPoint(x: r.minX + e + 1, y: r.minY))
        ears.closeSubpath()
        // Right ear, mirrored.
        ears.move(to: CGPoint(x: r.maxX, y: r.minY))
        ears.addCurve(
            to: CGPoint(x: r.maxX - e, y: r.minY + e),
            control1: CGPoint(x: r.maxX - e * 0.62, y: r.minY),
            control2: CGPoint(x: r.maxX - e, y: r.minY + e * 0.38)
        )
        ears.addLine(to: CGPoint(x: r.maxX - e - 1, y: r.minY + e))
        ears.addLine(to: CGPoint(x: r.maxX - e - 1, y: r.minY))
        ears.closeSubpath()
        return body.union(ears)
    }
}

/// Shared namespace so album art (and the agent glyph) can fly between the compact wings and the open island.
private struct IslandNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var islandNamespace: Namespace.ID? {
        get { self[IslandNamespaceKey.self] }
        set { self[IslandNamespaceKey.self] = newValue }
    }
}

extension View {
    /// `matchedGeometryEffect` when a namespace is available; a no-op otherwise.
    @ViewBuilder
    func islandMatched(_ id: String, in namespace: Namespace.ID?, isSource: Bool = true) -> some View {
        if let namespace {
            matchedGeometryEffect(id: id, in: namespace, isSource: isSource)
        } else {
            self
        }
    }
}

struct IslandRootView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        IslandShell(model: model)
            .padding(.top, model.islandTopInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, model.presentation == .expanded ? model.config.islandTheme.colorScheme : .dark)
    }
}

struct IslandShell: View {
    @ObservedObject var model: IslandModel
    @Namespace private var namespace

    var body: some View {
        let p = model.presentation
        let size = model.currentSize
        // Square at the top, flush with the screen edge like the notch it grows out of; only the bottom
        // corners curve. Without a hardware notch the island floats below the top edge as a free pill,
        // so there every state is rounded all round.
        let floating = !model.hasHardwareNotch
        let shape = IslandShape(ear: 0, bottomRadius: radius(for: p), roundedTop: floating)
        let isOpen = p == .expanded || p == .banner || p == .approval || p == .voice

        ZStack(alignment: .top) {
            shape
                .fill(p == .expanded ? Theme.background : Color.black)
                .shadow(color: .black.opacity(isOpen ? 0.5 : 0), radius: 18, y: 8)

            content(for: p)
                .padding(.horizontal, p == .idle ? 0 : IslandModel.ear)
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
                .transition(.islandMorph)
                .id(p)
        }
        .overlay(alignment: .top) {
            // Covers the real notch; a display without one gets no fake cutout.
            if p == .expanded && !floating {
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                    .fill(Color.black).frame(width: model.notchSize.width, height: model.notchSize.height)
                    .allowsHitTesting(false)
            }
        }
        // The lower edge catches the light of whatever is in the island, brightest along the bottom
        // and gone before the top, so no line runs along the screen edge.
        .overlay {
            if isOpen {
                shape.stroke(rimColor(for: p), lineWidth: 1)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                 .init(color: .white.opacity(0.22), location: 0.45),
                                                 .init(color: .white.opacity(0.6), location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let glow = glowColor(for: p) {
                GlowRim(shape: shape, color: glow, fadeTop: !floating)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        // Hover is handled by IslandHostingView's tracking area (see NotchWindow.swift).
        // One drop handler for the whole island; the AirDrop and Keep targets report their frames to it.
        .coordinateSpace(name: DropRouting.space)
        .onPreferenceChange(DropTargetFramesKey.self) { [model] frames in
            MainActor.assumeIsolated { model.dropFrames = frames }
        }
        .onDrop(of: [UTType.fileURL], delegate: IslandDropDelegate(model: model))
        .onChange(of: p) { _, next in
            if next == .expanded || next == .approval { Haptics.tap() }
        }
        .animation(isOpen ? Theme.open : Theme.close, value: p)
        .animation(isOpen ? Theme.open : (model.hoverPeek ? Theme.peek : Theme.close), value: size)
        .environment(\.islandNamespace, namespace)
    }

    private func radius(for p: IslandModel.Presentation) -> CGFloat {
        switch p {
        case .idle: return model.hasHardwareNotch ? 10 : model.notchSize.height / 2
        case .compact: return model.notchSize.height / 2   // a full pill
        case .banner, .voice: return Theme.Radius.islandBanner
        case .expanded, .approval: return Theme.Radius.islandExpanded
        }
    }

    private func rimColor(for p: IslandModel.Presentation) -> Color {
        if Theme.isTerminal { return Theme.accent }
        switch p {
        case .banner: return model.banner?.style.tint ?? Theme.accent
        case .expanded where model.tab == .home && model.nowPlaying?.isPlaying == true:
            return model.accent ?? model.nowPlaying?.appTint ?? Theme.accent
        default: return Theme.accent
        }
    }

    private func glowColor(for p: IslandModel.Presentation) -> Color? {
        switch p {
        case .banner:
            // Only what needs you breathes; good news just has its water (see BannerView).
            guard let style = model.banner?.style, style == .attention || style == .failure else { return nil }
            return style.tint
        case .compact:
            if case .attention? = model.compactItem { return Palette.amber }
            return nil
        case .approval:
            return Palette.amber
        case .voice:
            // A soft accent glow while it listens, like Siri's edge light.
            return model.voice.phase == .listening ? Theme.accent : nil
        default:
            return nil
        }
    }

    @ViewBuilder
    private func content(for p: IslandModel.Presentation) -> some View {
        switch p {
        case .idle:
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { model.openByClick() }
        case .compact:
            CompactView(model: model)
        case .banner:
            if let banner = model.banner {
                // A fresh view per banner, so a half-typed reply never carries over to the next one.
                BannerView(model: model, banner: banner).id(banner.id)
            } else {
                Color.clear
            }
        case .expanded:
            ExpandedView(model: model)
        case .voice:
            VoiceView(model: model, voice: model.voice)
        case .approval:
            if let request = model.approvals.first {
                ApprovalView(model: model, request: request)
            } else {
                Color.clear
            }
        }
    }
}

/// A slow "breathing" outline for states that need you (permission prompts, alerts).
private struct GlowRim: View {
    let shape: IslandShape
    let color: Color
    /// The top edge is the screen edge, so the glow fades out there instead of drawing a line.
    var fadeTop = false
    @State private var bright = false

    var body: some View {
        shape
            .stroke(color.opacity(bright ? 0.75 : 0.3), lineWidth: 1.2)
            .shadow(color: color.opacity(bright ? 0.45 : 0.15), radius: bright ? 8 : 4)
            .mask(LinearGradient(stops: [.init(color: fadeTop ? .clear : .white, location: 0),
                                         .init(color: .white, location: 0.35)],
                                 startPoint: .top, endPoint: .bottom)
                // Reach past the island so the glow's soft outer shadow isn't cut off.
                .padding(-16))
            .allowsHitTesting(false)
            .onAppear {
                guard !Theme.reduceMotion else { bright = true; return }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { bright = true }
            }
    }
}
