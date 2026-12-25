import AppKit
import SwiftUI

/// Show the conversation when available. For agents that only send lifecycle
/// updates, use the space for a timestamped activity log.
struct AIWorkWidget: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prompts: SessionPrompter

    init(model: IslandModel) {
        self.model = model
        self.prompts = model.sessionPrompts
    }

    private var current: Activity? { model.selectedAIActivity }

    var body: some View {
        Group {
            if let activity = current {
                VStack(alignment: .leading, spacing: 9) {
                    header(activity)
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    if prompts.conversations[activity.id]?.isEmpty == false || prompts.queued[activity.id] != nil {
                        SessionConversation(model: model, prompts: prompts, activity: activity)
                    } else {
                        details(activity)
                    }
                }
                .id(activity.id)
                .transition(.opacity)
            } else {
                empty
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.surface))
        .animation(Theme.snappy, value: current?.id)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai.session")
    }

    private func header(_ activity: Activity) -> some View {
        HStack(spacing: 10) {
            if model.config.buddy {
                Buddy(mood: activity.buddyMood, size: 40, badge: activity.agent)
                    .accessibilityIdentifier("ai.companion")
            } else {
                AgentTile(agent: activity.agent, animating: activity.isLive, size: 36)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(activity.title).font(Theme.Font.title).foregroundStyle(Theme.ink).help(activity.title)
                HStack(spacing: 6) {
                    Text(activity.agent.displayName)
                    Text("·")
                    Text(activity.originLabel)
                    if let tokens = activity.tokens {
                        Text("·")
                        Text(tokens.short)
                            .help("\(tokens.input.formatted()) in, \(tokens.output.formatted()) out")
                            .accessibilityIdentifier("ai.tokens")
                    }
                }.font(Theme.Font.body).foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Circle().fill(statusColor(activity)).frame(width: 6, height: 6)
                Text(activity.headerStatus)
                    .font(Theme.Font.section).foregroundStyle(statusColor(activity))
                    .help(activity.phase ?? activity.detail)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(formatDuration((activity.finishedAt ?? context.date).timeIntervalSince(activity.startedAt)))
                        .font(Theme.Font.number).foregroundStyle(Theme.inkSecondary)
                }
            }.layoutPriority(1)
            if !activity.detail.isEmpty {
                IconButton(systemImage: "doc.on.doc", size: 11, hit: 26) {
                    let answer = prompts.conversations[activity.id]?.last { $0.role == .agent }?.text
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer ?? activity.detail, forType: .string)
                }
                .help("Copy this update").accessibilityLabel("Copy update").accessibilityIdentifier("ai.copy")
            }
            if prompts.isRunning(activity.id) {
                Button { prompts.stop(activity.id) } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(PillButtonStyle(tint: Palette.red))
                    .help("Stop this turn").accessibilityIdentifier("ai.stop")
            } else {
                Button(openTitle(activity)) { model.open(activity) }
                    .buttonStyle(PillButtonStyle()).accessibilityIdentifier("ai.open")
            }
        }.lineLimit(1)
    }

    private func details(_ activity: Activity) -> some View {
        let steps = model.aiSteps[activity.id] ?? []
        let logOnly = activity.isPhaseOnly && !steps.isEmpty
        return HStack(alignment: .top, spacing: 14) {
            if !logOnly {
                ScrollView {
                    Text(activity.detail.isEmpty ? "Waiting for the next activity update" : activity.detail)
                        .font(.system(size: 12, design: Theme.isTerminal ? .monospaced : .default))
                        .foregroundStyle(Theme.ink)
                        .lineSpacing(3).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }.accessibilityIdentifier("ai.detail")
                if !steps.isEmpty { Rectangle().fill(Theme.hairline).frame(width: 1) }
            }
            if !steps.isEmpty {
                activityLog(steps, tint: statusColor(activity))
                    .frame(width: logOnly ? nil : 211)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func activityLog(_ steps: [AIActivityStep], tint: Color) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(steps.reversed()) { step in
                    let latest = step.id == steps.last?.id
                    HStack(spacing: 8) {
                        Image(systemName: symbol(for: step.state))
                            .font(.system(size: step.state == .running ? 6 : 10))
                            .frame(width: 10)
                            .foregroundStyle(latest ? tint : Theme.inkTertiary)
                        Text(step.phase).font(Theme.Font.body).lineLimit(1)
                            .foregroundStyle(latest ? Theme.ink : Theme.inkSecondary)
                        Spacer(minLength: 0)
                        Text(step.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute().second())
                            .font(Theme.Font.number).foregroundStyle(Theme.inkSecondary)
                            .fixedSize()
                    }
                    .frame(height: 23)
                    .help(step.detail)
                }
            }
        }
        .accessibilityIdentifier("ai.steps")
    }

    private func symbol(for state: ActivityState) -> String {
        switch state {
        case .failed: return "xmark.circle.fill"
        case .attention: return "hand.raised.fill"
        case .done: return "checkmark.circle.fill"
        case .running: return "circle.fill"
        }
    }

    private var empty: some View {
        HStack(spacing: 18) {
            if model.config.buddy { Buddy(mood: .sleepy, size: 54, animating: false) }
            VStack(alignment: .leading, spacing: 7) {
                Text(emptyTitle).font(Theme.Font.title)
                Text(model.aiActivities.isEmpty ? "Start a task below or connect an agent." : "Clear your filters to see the other sessions.")
                    .font(Theme.Font.body).foregroundStyle(Theme.inkSecondary)
                if model.aiActivities.isEmpty {
                    Text(model.desktopAITrackingStatus).font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary)
                }
                Button(model.aiActivities.isEmpty ? "Connect AI" : "Show all tasks") {
                    if model.aiActivities.isEmpty { model.openAIConnections() }
                    else { model.aiActivityFilter = .all; model.aiUsageSourceFilter = nil }
                }.buttonStyle(PillButtonStyle()).accessibilityIdentifier("ai.emptyAction")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain).accessibilityIdentifier("ai.empty")
    }

    private func statusColor(_ activity: Activity) -> Color {
        switch activity.state {
        case .failed: return Palette.red
        case .attention: return Palette.amber
        case .done: return Palette.codex
        case .running: return Theme.accent
        }
    }

    private func openTitle(_ activity: Activity) -> String {
        if model.cloudSessionID(for: activity) != nil { return "Open on claude.ai" }
        return prompts.isOwned(activity.id) ? "Continue in Terminal" : "Open \(activity.agent.displayName)"
    }

    private var emptyTitle: String {
        if model.aiActivities.isEmpty { return "Ready for your next task" }
        if let source = model.aiUsageSourceFilter { return "No recent \(source.title.lowercased()) tasks" }
        return model.aiActivityFilter == .live ? "Nothing working right now" : "No finished tasks yet"
    }
}

extension Activity {
    var headerStatus: String {
        if state == .running && isPhaseOnly { return "Live" }
        if let phase, !phase.isEmpty { return phase }
        switch state {
        case .running: return "Working"
        case .done: return "Finished"
        case .attention: return "Needs input"
        case .failed: return "Failed"
        }
    }

    var isPhaseOnly: Bool {
        guard let phase, !phase.isEmpty else { return false }
        return detail == phase || detail == "\(agent.displayName) · \(phase)"
    }
}

/// One row across the top: a Live/Done/All filter, then a chip per agent. Picking a chip shows its
/// session below. A strip instead of a side column leaves the session the full width.
struct AIWorkOverview: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prompts: SessionPrompter
    @Namespace private var filterPill
    private var visible: [Activity] { model.filteredAIActivities }

    init(model: IslandModel) {
        self.model = model
        self.prompts = model.sessionPrompts
    }

    private var selectedID: String? { model.selectedAIActivity?.id }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(AIActivityFilter.allCases, id: \.self) { filter in
                    Button { model.aiActivityFilter = filter } label: {
                        Text(filter.rawValue).font(Theme.Font.body.weight(.medium))
                            .foregroundStyle(model.aiActivityFilter == filter ? Theme.ink : Theme.inkSecondary)
                            .padding(.horizontal, 8).frame(height: 24)
                            .background {
                                if model.aiActivityFilter == filter {
                                    RoundedRectangle(cornerRadius: Theme.isTerminal ? 3 : 12)
                                        .fill(Theme.surfaceRaised).matchedGeometryEffect(id: "filter", in: filterPill)
                                }
                            }.contentShape(Rectangle())
                    }.buttonStyle(PressableStyle())
                        .accessibilityIdentifier("ai.filter.\(filter.rawValue.lowercased())")
                        .accessibilityAddTraits(model.aiActivityFilter == filter ? .isSelected : [])
                }
            }
            .padding(2).background(RoundedRectangle(cornerRadius: Theme.isTerminal ? 4 : 14).fill(Theme.surface))
            .animation(Theme.snappy, value: model.aiActivityFilter)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, activity in
                        Button { model.selectAIActivity(activity) } label: {
                            HStack(spacing: 6) {
                                AIAgentAvatar(activity: activity, showBuddy: false, size: 19)
                                // The task, not just the agent: three Claude Code sessions shouldn't read alike.
                                Text(model.sessionTitle(activity)).font(Theme.Font.body.weight(.medium))
                                    .foregroundStyle(Theme.ink).lineLimit(1).frame(maxWidth: 120, alignment: .leading)
                                Circle().fill(statusColor(activity)).frame(width: 5, height: 5)
                            }
                            .padding(.leading, 3).padding(.trailing, 9).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: Theme.isTerminal ? 3 : 12, style: .circular)
                                .fill(activity.id == selectedID ? Theme.surfaceRaised : Theme.surface))
                            .overlay { RoundedRectangle(cornerRadius: Theme.isTerminal ? 3 : 12, style: .circular)
                                .strokeBorder(activity.id == selectedID ? Theme.accent.opacity(0.5) : Theme.hairline, lineWidth: 1) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .help("\(activity.agent.displayName) · \(activity.title) · \(activity.phase ?? (activity.isLive ? "Working" : "Finished"))")
                        .accessibilityIdentifier("ai.task.\(activity.id)")
                        .accessibilityAddTraits(activity.id == selectedID ? .isSelected : [])
                        .entrance(index)
                    }
                    if visible.isEmpty {
                        Text("No matching sessions")
                            .font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary)
                    }
                }
            }
            .scrollIndicators(.never)
            .accessibilityIdentifier("ai.overview")
        }
        .frame(height: 32)
    }

    private func statusColor(_ activity: Activity) -> Color {
        activity.state == .failed ? Palette.red : activity.state == .attention ? Palette.amber : activity.isLive ? Theme.accent : Palette.green
    }
}

struct AIAgentAvatar: View {
    let activity: Activity
    var showBuddy = true
    var size: CGFloat = 30
    var body: some View {
        Group {
            if showBuddy { Buddy(mood: activity.buddyMood, size: size * 0.88, animating: false) }
            else { Image(systemName: activity.agent.symbol).font(.system(size: size * 0.4)).foregroundStyle(.white) }
        }
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: size * 0.30).fill(activity.agent.tint))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(activity.agent.displayName), \(activity.phase ?? "AI activity")")
    }
}
