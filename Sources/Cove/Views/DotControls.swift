import SwiftUI

/// Listening and starting a call are separate capabilities. The Mac can have
/// granted the microphone while the phone button is still out of reach.
struct DotPresentation: Equatable {
    let state: Astra.State
    let hasAccess: Bool

    var action: String {
        if state == .opening { return "Opening…" }
        return hasAccess ? "Call Dot" : "Open Dot"
    }

    var status: String {
        switch state {
        case .off: return "Hands-free off"
        case .listening: return "Listening"
        case .paused: return "Listening paused"
        case .opening: return "Opening Dot"
        case .waiting: return "Waiting for mic"
        case .retrying: return "Reconnecting mic"
        case .authorizing: return "Waiting for access"
        case .blocked: return "Check settings"
        }
    }

    var needsSetup: Bool {
        if case .blocked = state { return true }
        return !hasAccess
    }

    var hint: String {
        if case .blocked = state { return state.label }
        guard hasAccess else { return "Allow Accessibility to start calls automatically." }
        return state.label
    }
}

struct DotControls: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var astra: Astra
    var home = false

    var body: some View {
        // Refresh when the user returns from System Settings without reopening the island.
        TimelineView(.periodic(from: .now, by: 3)) { _ in
            let info = DotPresentation(state: astra.state, hasAccess: Permission.accessibility.isGranted)
            if home {
                HStack(spacing: 12) {
                    DotWave(listening: astra.state == .listening)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("ChatGPT Dot")
                            .font(.system(size: 15, weight: .semibold, design: Theme.isTerminal ? .monospaced : .rounded))
                        Text(astra.state == .listening ? "Listening for “Hey Astra” or “Hey Dot”" : info.status)
                            .font(Theme.Font.body).foregroundStyle(Theme.inkSecondary)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 9) {
                            call(info)
                            settings(info, title: info.needsSetup ? "Set up" : "Settings")
                        }.padding(.top, 2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) {
                    settings(info, title: info.needsSetup ? "Set up calls" : info.status)
                    call(info)
                }
            }
        }
    }

    private func settings(_ info: DotPresentation, title: String) -> some View {
        Button {
            model.setExpanded(false)
            model.openSettings?(.agents)
        } label: {
            HStack(spacing: 5) {
                if !home {
                    Image(systemName: info.needsSetup ? "exclamationmark.circle" : astra.state == .listening ? "waveform" : "mic.slash")
                }
                Text(title)
            }
            .foregroundStyle(info.needsSetup ? Palette.amber : Theme.inkSecondary)
            .font(Theme.Font.body.weight(.medium)).lineLimit(1)
            .frame(height: 26).contentShape(Rectangle())
        }.buttonStyle(PressableStyle())
            .help(info.hint).accessibilityLabel("Dot settings. " + info.hint)
            .accessibilityIdentifier(home ? "home.dot.settings" : "ai.dot.settings")
    }

    private func call(_ info: DotPresentation) -> some View {
        Button {
            model.setExpanded(false)
            astra.callDot()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: info.hasAccess ? "phone.fill" : "arrow.up.right")
                Text(info.action)
            }
        }
        .buttonStyle(PillButtonStyle(prominent: true))
        .disabled(astra.state == .opening || model.voice.isActive)
        .accessibilityIdentifier(home ? "home.dot.call" : "ai.dot.call")
        .help(info.hasAccess ? "Start a voice call with your Dot in ChatGPT" : "Open ChatGPT and click the phone in Dot")
    }
}

/// Decorative voice emblem. The bars never sample the microphone.
struct DotWave: View {
    var listening: Bool
    var size: CGFloat = 68

    var body: some View {
        let color = Theme.accent
        ZStack {
            Circle().fill(RadialGradient(colors: [color.opacity(0.32), color.opacity(0.05)],
                                         center: .center, startRadius: 0, endRadius: size / 2))
            Circle().stroke(color.opacity(0.22), lineWidth: 0.75)
            Circle().inset(by: size * 0.09).stroke(Theme.glassRim, lineWidth: 1)
            HStack(spacing: size * 0.05) {
                ForEach([0.14, 0.31, 0.49, 0.24, 0.38, 0.17], id: \.self) { height in
                    Capsule().fill(LinearGradient(colors: [Theme.ink, color], startPoint: .top, endPoint: .bottom))
                        .frame(width: size * 0.05, height: size * height)
                }
            }
            .shadow(color: color.opacity(listening ? 0.8 : 0), radius: 6)
        }
        .frame(width: size, height: size)
        .opacity(listening ? 1 : 0.75)
        .accessibilityHidden(true)
    }
}
