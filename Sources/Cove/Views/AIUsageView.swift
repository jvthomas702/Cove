import SwiftUI

struct AIUsageView: View {
    @ObservedObject var model: IslandModel
    @State private var showsLimits = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("Today").font(.system(size: 16, weight: .semibold, design: Theme.isTerminal ? .monospaced : .rounded))
                if model.aiUsageSourceFilter != nil {
                    Button("Show all") { model.aiUsageSourceFilter = nil }
                        .buttonStyle(.plain).font(Theme.Font.body).foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("ai.usage.all")
                }
                Spacer(minLength: 4)
                Button { showsLimits.toggle() } label: {
                    Label("Account limits", systemImage: "gauge.with.dots.needle.50percent")
                        .font(Theme.Font.body.weight(.medium)).foregroundStyle(Theme.ink)
                        .frame(height: 26).contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("ai.limits.open")
                .popover(isPresented: $showsLimits, arrowEdge: .bottom) {
                    AccountLimitsView(limits: model.accountLimits, port: model.config.port)
                        .onAppear { model.setMenuTracking(true) }
                        .onDisappear { model.setMenuTracking(false) }
                }
                Rectangle().fill(Theme.hairline).frame(width: 1, height: 14)
                DotControls(model: model, astra: model.astra)
            }
            HStack(spacing: 8) {
                ForEach(AIUsageSource.allCases, id: \.self) { source in
                    SourceCard(source: source, summary: model.aiUsage.summary(for: source),
                               live: model.aiActivities.filter { $0.usageSource == source && $0.isLive }.count,
                               selected: model.aiUsageSourceFilter == source) {
                        model.aiUsageSourceFilter = model.aiUsageSourceFilter == source ? nil : source
                    }
                }
            }
        }
        .frame(height: IslandModel.usageHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai.usage")
    }
}

private struct SourceCard: View {
    let source: AIUsageSource
    let summary: AIUsageSummary
    let live: Int
    let selected: Bool
    let select: () -> Void
    @State private var hovered = false

    private var tint: Color {
        if Theme.isTerminal { return Theme.accent }
        switch source {
        case .cloud: return Color(hex: 0xB6A2FF)
        case .desktop: return Theme.accent
        case .terminal: return Palette.codex
        }
    }

    private var description: String {
        let sessions = summary.sessions == 1 ? "1 session" : "\(summary.sessions) sessions"
        let counts = summary.tokens.map { " \($0.input.formatted()) input, \($0.output.formatted()) output." } ?? ""
        return "\(sessions) observed today. \(summary.reportingSessions) with token counts.\(counts) Totals cover whole sessions."
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
        Button(action: select) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: source.symbol).foregroundStyle(tint)
                    Text(source.title).font(Theme.Font.headline).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    if live > 0 {
                        HStack(spacing: 4) {
                            Circle().fill(tint).frame(width: 5, height: 5)
                            Text("\(live) live").font(Theme.Font.number).foregroundStyle(tint)
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(summary.sessions.formatted())
                        .font(.system(size: 21, weight: .semibold, design: Theme.isTerminal ? .monospaced : .rounded).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                    Text(summary.sessions == 1 ? "session" : "sessions")
                    Spacer(minLength: 0)
                    if let tokens = summary.tokens {
                        Text((summary.reportingSessions < summary.sessions ? "≥ " : "") + tokens.short)
                            .foregroundStyle(tint).monospacedDigit()
                    } else if summary.sessions > 0 {
                        Text("Tokens —")
                    }
                }
                .font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary)
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 66)
            .background {
                shape.fill(Theme.surface)
                shape.fill(LinearGradient(colors: [tint.opacity(selected ? 0.22 : hovered ? 0.16 : 0.085), .clear],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.strokeBorder(selected ? tint : hovered ? tint.opacity(0.45) : Theme.hairline, lineWidth: 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
        .onHover { hovered = $0 }
        .animation(Theme.snappy, value: hovered)
        .animation(Theme.snappy, value: selected)
        .accessibilityIdentifier("ai.usage.\(source.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue("\(summary.sessions) sessions, \(live) live, \(summary.tokenLabel)")
        .help(description + (selected ? " Click to show all sources." : " Click to filter recent tasks."))
    }
}
