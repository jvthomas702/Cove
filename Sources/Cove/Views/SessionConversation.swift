import SwiftUI

/// What you asked a session and what it answered, oldest first. The original prompt stays pinned on top.
struct SessionConversation: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prompts: SessionPrompter
    let activity: Activity

    private var turns: [ChatTurn] { prompts.conversations[activity.id] ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if turns.count > 2, let first = turns.first, first.role == .you {
                HStack(spacing: 5) {
                    Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(Theme.accent)
                    Text(first.text.oneLine(max: 120)).font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                .help(first.text)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ai.originalPrompt")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(turns) { turn in row(turn) }
                        if activity.isLive {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(activity.detail).font(Theme.Font.code).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                            }
                        } else if activity.state == .failed {
                            Text(activity.detail).font(Theme.Font.body).foregroundStyle(Palette.red)
                        }
                        if let waiting = prompts.queued[activity.id] { queuedRow(waiting) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .accessibilityIdentifier("ai.detail")
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: turns.last) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: prompts.queued[activity.id]) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder private func row(_ turn: ChatTurn) -> some View {
        switch turn.role {
        case .you:
            Text(turn.text)
                .font(Theme.Font.body).foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.accent.opacity(0.16)))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 36)
        case .agent:
            Text(Self.styled(turn.text))
                .font(Theme.Font.body).foregroundStyle(Theme.ink.opacity(0.88))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func queuedRow(_ text: String) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(text)
                .font(Theme.Font.body).foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            HStack(spacing: 6) {
                Text("Waiting for this turn to end").font(Theme.Font.caption).foregroundStyle(Theme.inkTertiary)
                if !prompts.isRunning(activity.id) {
                    Button("Send now") { prompts.sendQueuedNow(activity.id) }
                        .buttonStyle(PillButtonStyle(compact: true)).accessibilityIdentifier("session.sendNow")
                }
                Button("Edit") { prompts.unqueue(activity.id) }
                    .buttonStyle(PillButtonStyle(compact: true)).accessibilityIdentifier("session.unqueue")
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 36)
    }

    /// Bold, italics, code and links from Claude's Markdown; line breaks stay as written.
    static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
