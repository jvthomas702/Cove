import AppKit
import SwiftUI

// Sea glass: the island's button material. Glass on black has nothing behind it to refract, and plain
// white frost turns grey, so this is tinted with Cove's own blue: a dark blue body with a rim that
// catches the light at the top-left.

extension Theme {
    /// The rim of a glass surface: bright where the light hits (top-left), almost gone below.
    static var glassRim: LinearGradient {
        let light = Color(hex: 0xBFE6FF)
        return LinearGradient(stops: [.init(color: light.opacity(0.55), location: 0),
                                      .init(color: accent.opacity(0.18), location: 0.5),
                                      .init(color: accent.opacity(0.32), location: 1)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The sheen across the top of a glass surface.
    static var glassSheen: LinearGradient {
        LinearGradient(stops: [.init(color: accent.opacity(0.16), location: 0),
                               .init(color: accent.opacity(0.03), location: 0.5),
                               .init(color: .clear, location: 0.7)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// A round playback control. `prominent` (play / pause) is a solid disc in the music's own color;
/// the others are bare glyphs that gain a disc under the pointer.
struct GlassIconButton: View {
    var systemImage: String
    var size: CGFloat = 12
    var diameter: CGFloat = 26
    var prominent = false
    var tint: Color = Theme.accent
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let lit = hovering && enabled
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(prominent ? Color.black : (lit ? Theme.ink : Theme.ink.opacity(0.8)))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: diameter, height: diameter)
                .background {
                    if prominent {
                        Circle().fill(tint).brightness(lit ? 0.08 : 0)
                    } else {
                        Circle().fill(tint.opacity(lit ? 0.2 : 0))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .opacity(enabled ? 1 : 0.4)
        .onHover { hovering = $0 }
        .animation(Theme.snappy, value: hovering)
    }
}
