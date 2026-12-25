import SwiftUI

/// Live-activity state: content sits in the two "wings" either side of the physical notch,
/// like the iPhone's compact leading/trailing views. Each wing holds one glanceable thing.
struct CompactView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        let wing = model.compactWing - IslandModel.ear
        HStack(spacing: 0) {
            leading
                .frame(width: wing - 8, alignment: isWide ? .leading : .center)
                .padding(.leading, 8)
            Color.clear.frame(width: model.notchSize.width)
            // The privacy dot takes the outer edge of the trailing wing, so it never widens the island.
            HStack(spacing: 0) {
                trailing
                    .id(kind)
                    .transition(.materialize)
                    .frame(maxWidth: .infinity, alignment: isWide ? .trailing : .center)
                if let dot = model.privacyDot {
                    PrivacyDotView(dot: dot)
                        .padding(.leading, 4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: wing - 8)
            .padding(.trailing, 8)
        }
        .frame(height: model.notchSize.height)
        .contentShape(Rectangle())
        .onTapGesture { model.openByClick() }
        .animation(Theme.snappy, value: model.compactItem)
        .animation(Theme.snappy, value: model.privacyDot)
    }

    private var isWide: Bool { model.compactWing > IslandModel.wing }
    private var kind: String { model.compactItem?.kind ?? "none" }

    /// Nori's mood when the leading wing shows Nori. One `Buddy` for all of these keeps it the same view
    /// as the state changes, so it springs from one face to the next instead of being swapped out.
    private var buddyMood: BuddyMood? {
        guard model.config.buddy else { return model.compactItem == .napping ? .sleepy : nil }
        switch model.compactItem {
        case .attention?: return .alert
        case .napping?: return .sleepy
        case .running?, .progress?: return .working
        case .finished(_, _, let failed)?: return failed ? .sad : .happy
        default: return nil
        }
    }

    @ViewBuilder
    private var leading: some View {
        if let mood = buddyMood {
            Buddy(mood: mood, size: model.compactBuddySize)
        } else {
            otherLeading
                .id(kind)
                .transition(.materialize)
        }
    }

    @ViewBuilder
    private var otherLeading: some View {
        switch model.compactItem {
        case .hud(let hud)?:
            Image(systemName: hud.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 20)
        case .attention(let agent)?:
            agentIcon(agent, mood: .alert)
        case .napping?:
            Buddy(mood: .sleepy, size: model.compactBuddySize)
        case .event(let event)?, .ongoing(let event)?:
            HStack(spacing: 6) {
                Capsule().fill(event.color).frame(width: 3, height: 13)
                Text(event.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        case .running(_, let agent)?:
            agentIcon(agent, mood: .working)
        case .progress(let a)?:
            agentIcon(a.agent, mood: .working)
        case .finished(_, let agent, let failed)?:
            agentIcon(agent, mood: failed ? .sad : .happy)
        case .timer(let timer)?:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                TideGauge(progress: timer.fractionLeft(at: context.date),
                          color: timer.isPaused ? Theme.inkSecondary : Theme.accent, size: 18)
                    .overlay {
                        if timer.isPaused {
                            Image(systemName: "pause.fill").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.ink)
                        }
                    }
            }
            .accessibilityHidden(true)
        case .music?:
            ArtworkView(model: model, size: 20, matchID: "art")
        case .sports(let game)?:
            compactTeam(game.away)
        case .scoreAndMusic(let game, _)?:
            compactScore(game)
        case .charging(let percent)?:
            ChargingBattery(percent: percent)
        case .ai(let activity, let count)?:
            HStack(spacing: 6) {
                if model.config.buddy { Buddy(mood: activity.buddyMood, size: 26, animating: activity.isLive) }
                else { AgentGlyph(agent: activity.agent, animating: activity.isLive) }
                Text(activity.agent.displayName).font(Theme.Font.headline).lineLimit(1).minimumScaleFactor(0.85)
                if count > 1 { Text("+\(count - 1)").font(Theme.Font.number).foregroundStyle(Theme.inkSecondary) }
            }
        case .privacy?, nil:
            EmptyView()
        }
    }

    /// Nori when the buddy is on; the agent's own glyph otherwise.
    @ViewBuilder
    private func agentIcon(_ agent: AgentKind, mood: BuddyMood) -> some View {
        if model.config.buddy {
            Buddy(mood: mood, size: model.compactBuddySize)
        } else {
            AgentGlyph(agent: agent, animating: mood == .working)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch model.compactItem {
        case .hud(let hud)?:
            LevelBar(level: hud.muted ? 0 : hud.level, tint: hud.kind == .brightness ? Palette.amber : Theme.ink)
                .frame(width: model.privacyDot == nil ? 50 : 42, height: 5)
        case .napping?:
            if let next = model.nextEventToday {
                HStack(spacing: 4) {
                    Circle().fill(next.color).frame(width: 6, height: 6)
                    Text(next.start, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                        .font(Theme.Font.number)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .help("Next: \(next.title)")
            }
        case .attention?:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Palette.amber)
                .symbolEffect(.pulse, options: .repeating, isActive: !Theme.reduceMotion)
        case .ongoing(let event)?:
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let left = max(Int((event.end.timeIntervalSince(context.date) / 60).rounded(.up)), 0)
                HStack(spacing: 5) {
                    Text(formatTimeLeft(minutes: left))
                        .font(Theme.Font.headline.monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                    TideGauge(
                        progress: min(max(context.date.timeIntervalSince(event.start) / max(event.end.timeIntervalSince(event.start), 1), 0), 1),
                        color: event.color, size: 14
                    )
                }
            }
        case .event(let event)?:
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let minutes = Int((event.start.timeIntervalSince(context.date) / 60).rounded(.up))
                Text(minutes <= 0 ? "Now" : minutes < 60 ? "in \(minutes) min" : IslandModel.relative(event.start, from: context.date))
                    .font(Theme.Font.headline.monospacedDigit())
                    .foregroundStyle(minutes <= 5 ? Palette.amber : Theme.inkSecondary)
                    .lineLimit(1)
                    .contentTransition(.numericText(countsDown: true))
            }
        case .running(let count, let agent)?:
            if count > 1 {
                Text("\(count)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(agent.tint)
                    .contentTransition(.numericText())
            } else {
                ArcSpinner(color: agent.tint, size: 13)
            }
        case .progress(let a)?:
            TideGauge(progress: a.progress ?? 0, color: a.agent.tint, size: 17)
        case .finished(let count, _, let failed)?:
            HStack(spacing: 3) {
                Image(systemName: failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(failed ? Palette.red : Palette.green)
                    .symbolEffect(.bounce, value: count)
                if count > 1 {
                    Text("\(count)").font(Theme.Font.number).foregroundStyle(Theme.inkSecondary)
                }
            }
        case .timer(let timer)?:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(QuickTimer.clock(timer.remaining(at: context.date)))
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(timer.isPaused ? Theme.inkSecondary : Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(Theme.snappy, value: Int(timer.remaining(at: context.date).rounded(.up)))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(timer.label), \(timer.isPaused ? "paused" : "counting down")")
            .accessibilityIdentifier("compact.timer")
        case .music(let np)?:
            EqualizerBars(playing: np.isPlaying, color: model.accent ?? np.appTint)
        case .scoreAndMusic(_, let np)?:
            HStack(spacing: 6) {
                EqualizerBars(playing: np.isPlaying, color: model.accent ?? np.appTint)
                ArtworkView(model: model, size: 20, matchID: "art")
            }
        case .sports(let game)?:
            HStack(spacing: 5) {
                if game.isLive { Circle().fill(Palette.green).frame(width: 5, height: 5) }
                compactTeam(game.home)
            }
        case .charging(let percent)?:
            Text("\(percent)%")
                .font(Theme.Font.headline.monospacedDigit())
                .foregroundStyle(Palette.green)
                .contentTransition(.numericText())
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel("Charging, \(percent) percent")
        case .ai(let activity, _)?:
            HStack(spacing: 5) {
                if activity.isLive { ArcSpinner(color: activity.agent.tint, size: 10) }
                else if activity.state == .failed { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.red) }
                else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green) }
                Text(activity.compactPhase)
                    .font(Theme.Font.number).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.85)
                    .help(activity.phase ?? activity.detail)
            }
        case .privacy?, nil:
            EmptyView()
        }
    }

    /// Both scores in one wing, so the other wing is free for music.
    private func compactScore(_ game: SportsGame) -> some View {
        HStack(spacing: 4) {
            if game.isLive { Circle().fill(Palette.green).frame(width: 5, height: 5) }
            Text(game.away.abbreviation).foregroundStyle(game.away.tint)
            Text("\(game.away.score)–\(game.home.score)").foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
            Text(game.home.abbreviation).foregroundStyle(game.home.tint)
        }
        .font(Theme.Font.headline.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .help("\(game.matchup) · \(game.status)")
    }

    private func compactTeam(_ team: SportsTeam) -> some View {
        HStack(spacing: 5) {
            TeamLogo(team: team, size: 18)
            Text(team.abbreviation).foregroundStyle(team.tint)
            Text(team.score).foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
        }
        .font(Theme.Font.headline.monospacedDigit())
        .lineLimit(1)
    }
}

/// The iPhone's recording indicator: green for a camera, orange for a microphone.
struct PrivacyDotView: View {
    let dot: PrivacyDot

    var body: some View {
        Circle()
            .fill(dot == .camera ? Palette.green : Palette.orange)
            .frame(width: 6, height: 6)
            .help(dot.label)
            .accessibilityElement()
            .accessibilityLabel(dot.label)
            .accessibilityIdentifier("privacy-dot")
    }
}

/// The battery from the iPhone's charging moment: a green fill that rises to the current level.
/// With Reduce Motion on, the fill simply appears at the level.
struct ChargingBattery: View {
    let percent: Int
    @State private var shown: CGFloat = 0

    private static let shell = CGSize(width: 26, height: 13)
    private static let inset: CGFloat = 2

    var body: some View {
        let level = min(max(CGFloat(percent) / 100, 0), 1)
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(Theme.inkSecondary.opacity(0.7), lineWidth: 1)
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Palette.green)
                    .frame(width: (Self.shell.width - Self.inset * 2) * shown, height: Self.shell.height - Self.inset * 2)
                    .padding(.leading, Self.inset)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
            }
            .frame(width: Self.shell.width, height: Self.shell.height)
            Capsule()
                .fill(Theme.inkSecondary.opacity(0.7))
                .frame(width: 1.5, height: 4)
        }
        .accessibilityElement()
        .accessibilityLabel("Charging")
        .onAppear {
            if Theme.reduceMotion {
                shown = level
            } else {
                withAnimation(.easeOut(duration: 1.1).delay(0.15)) { shown = level }
            }
        }
    }
}


extension Activity {
    var compactPhase: String {
        switch phase {
        case "Checking permissions": return "Checking"
        case "Running a command": return "Running"
        case "Using an app": return "Using app"
        case "Using a tool": return "Using tool"
        case "Generating response": return "Replying"
        default: return phase ?? (isLive ? "Working" : "Finished")
        }
    }
}
