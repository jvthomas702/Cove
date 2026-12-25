import AppKit
import SwiftUI

struct AccountLimitsView: View {
    @ObservedObject var limits: AccountLimits
    var port: UInt16
    @State private var claudeConnected = ClaudeUsageSetup.isInstalled
    @State private var setupError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Account limits").font(.system(size: 16, weight: .semibold, design: Theme.isTerminal ? .monospaced : .rounded))
                    Text("Shared across all sources").font(Theme.Font.body).foregroundStyle(Theme.inkSecondary)
                }
                Spacer()
                Button { Task { await limits.refresh() } } label: {
                    Label(limits.refreshing ? "Refreshing…" : "Refresh Codex", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PillButtonStyle()).disabled(limits.refreshing)
                .accessibilityIdentifier("ai.limits.refresh")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    provider(.codex, windows: limits.codex, status: limits.codexStatus, updated: limits.codexUpdatedAt)
                    provider(.claude, windows: limits.claude, status: limits.claudeStatus, updated: limits.claudeUpdatedAt)
                    HStack {
                        Button(claudeConnected ? "Disconnect Claude limits" : "Connect Claude limits") {
                            do {
                                try ClaudeUsageSetup.set(installed: !claudeConnected, port: port)
                                claudeConnected = ClaudeUsageSetup.isInstalled
                                setupError = nil
                            } catch { setupError = error.localizedDescription }
                        }.buttonStyle(PillButtonStyle()).accessibilityIdentifier("ai.limits.claudeConnect")
                        Spacer()
                        Link("Open Claude usage ↗", destination: URL(string: "https://claude.ai/settings/usage")!)
                            .font(Theme.Font.body)
                    }
                    Text("Claude reports limits after a reply. Connecting keeps your current status line and disconnecting restores it.")
                        .font(Theme.Font.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    if let setupError { Text(setupError).font(Theme.Font.body).foregroundStyle(Palette.red) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16).frame(width: 400, height: 440)
        .foregroundStyle(Theme.ink).background(Theme.background)
        .environment(\.colorScheme, .dark)
        .task { await limits.refresh() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai.limits")
    }

    private func provider(_ agent: AgentKind, windows: [QuotaWindow], status: String, updated: Date?) -> some View {
        let tint = Theme.isTerminal ? Theme.accent : agent.tint
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: agent.symbol).foregroundStyle(tint)
                Text(agent.displayName).font(Theme.Font.title)
                Spacer()
                if let updated {
                    Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                        .font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary)
                        .help(updated.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if windows.isEmpty {
                Text(agent == .codex && limits.refreshing ? "Checking limits…" : status)
                    .font(Theme.Font.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(windows) { window in
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let expired = window.expired(at: context.date)
                    let color = window.remainingPercent < 15 ? Palette.amber : tint
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(window.title).font(Theme.Font.body)
                            Spacer()
                            Text(expired ? "Awaiting update" : "\(Int(window.remainingPercent.rounded(.down)))% remaining")
                                .font(Theme.Font.section.monospacedDigit()).foregroundStyle(expired ? Theme.inkSecondary : color)
                        }
                        if !expired {
                            GeometryReader { proxy in
                                Capsule().fill(Theme.surfaceRaised)
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(color.gradient)
                                            .frame(width: proxy.size.width * min(window.remainingPercent, 100) / 100)
                                    }
                            }.frame(height: 6).accessibilityHidden(true)
                        }
                        if let reset = window.resetsAt {
                            Text(expired ? "Reset time passed. Refresh for current limits." : "Resets \(reset.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                                .font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary)
                        }
                    }
                }.accessibilityIdentifier("ai.limits.\(agent.rawValue).\(window.id)")
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.surface))
    }
}
