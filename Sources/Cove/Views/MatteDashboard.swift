import AppKit
import SwiftUI

/// Home is one pool: music on the left; the live game, a timer or recent activity on the right; and a
/// single tide running under both, lit as far across as the song (or timer) has got.
/// AI connections live in the AI tab and the header, so Home stays uncluttered on a narrow island.
struct HomePane: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var sports: SportsMonitor
    init(model: IslandModel) { self.model = model; self.sports = model.sports }

    private var showsGame: Bool {
        guard sports.enabled, let game = sports.selectedGame else { return false }
        return !game.isFinal
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                Group {
                    if model.nowPlaying == nil {
                        DotControls(model: model, astra: model.astra, home: true)
                    } else {
                        MusicTile(model: model)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.musicTile")
                .entrance(0)
                Group {
                    if model.showsTimerTile {
                        QuickTimerTile(model: model).frame(maxWidth: .infinity)
                    } else if showsGame {
                        MatteSportsTile(model: model).frame(maxWidth: .infinity)
                    } else {
                        MatteContextTile(model: model).frame(maxWidth: .infinity)
                    }
                }
                .transition(.materialize)
                .entrance(1)
            }
            .padding(.horizontal, 6)
            .frame(height: 102)
            Spacer(minLength: 0)
            if case .music(let np) = source { TideClock(nowPlaying: np).padding(.horizontal, 8) }
        }
        .frame(height: 140)
        // The water runs edge to edge, past the pane's margins, into the island's rounded corners.
        .background(alignment: .bottom) {
            tide.frame(height: 56).padding(.horizontal, -14 - IslandModel.ear).padding(.bottom, -14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.matteDashboard")
    }

    // MARK: What the tide shows

    private enum Source {
        case music(NowPlaying), timer(QuickTimer), calm
    }

    /// Music that's playing, else a running timer, else a paused song. With none of those, still water.
    private var source: Source {
        let song = model.nowPlaying.flatMap { ($0.duration ?? 0) > 0 ? $0 : nil }
        if let song, song.isPlaying { return .music(song) }
        if let timer = model.timer { return .timer(timer) }
        if let song { return .music(song) }
        return .calm
    }

    private var tide: some View {
        let color: Color
        let progress: (Date) -> Double?
        let moving: Bool
        var strength = 1.0
        switch source {
        case .music(let np):
            color = Theme.isTerminal ? Theme.accent : (model.accent ?? np.appTint)
            let duration = max(np.duration ?? 1, 1)
            progress = { (np.elapsed(at: $0) ?? 0) / duration }
            moving = np.isPlaying
        case .timer(let timer):
            color = Theme.accent
            progress = { timer.fractionLeft(at: $0) }
            moving = !timer.isPaused
        case .calm:
            color = Theme.accent
            progress = { _ in nil }
            moving = false
            strength = 0.4
        }
        return Tide(color: color, progress: progress, level: { _ in 44 }, moving: moving, strength: strength)
    }
}

/// Elapsed and remaining time, resting in the water at either end of the tide.
private struct TideClock: View {
    let nowPlaying: NowPlaying

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = nowPlaying.elapsed(at: context.date) ?? 0
            let duration = nowPlaying.duration ?? 0
            HStack {
                Text(PlaybackBar.clock(elapsed))
                Spacer()
                Text("-" + PlaybackBar.clock(max(duration - elapsed, 0)))
            }
            .font(Theme.Font.number)
            .foregroundStyle(Theme.ink.opacity(0.75))
        }
    }
}

/// Home's content sits straight on the black, with no card around it.
private struct FloatingTile: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .contain)
    }
}

private struct MusicTile: View {
    @ObservedObject var model: IslandModel

    private var tint: Color {
        Theme.isTerminal ? Theme.accent : (model.accent ?? model.nowPlaying?.appTint ?? Theme.accent)
    }
    private var playing: Bool { model.nowPlaying?.isPlaying == true }

    var body: some View {
        let np = model.nowPlaying
        HStack(spacing: 14) {
            artwork
            VStack(alignment: .leading, spacing: 2) {
                Text(np?.title ?? "Nothing playing")
                    .font(.system(size: 15, weight: .semibold, design: Theme.isTerminal ? .monospaced : .rounded))
                    .foregroundStyle(Theme.ink).lineLimit(1)
                Text(np?.artist ?? "Play something in Music or Spotify")
                    .font(Theme.Font.body).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    GlassIconButton(systemImage: "backward.fill", size: 12, diameter: 28, tint: tint) { model.media("previous track") }
                        .help("Previous track").accessibilityLabel("Previous track")
                    GlassIconButton(systemImage: playing ? "pause.fill" : "play.fill", size: 14, diameter: 34, prominent: true, tint: tint) {
                        model.media("playpause")
                    }
                    .help(playing ? "Pause" : "Play").accessibilityLabel("Play or pause")
                    GlassIconButton(systemImage: "forward.fill", size: 12, diameter: 28, tint: tint) { model.media("next track") }
                        .help("Next track").accessibilityLabel("Next track")
                }
                .padding(.leading, -7)   // the first glyph, not its hit area, lines up with the title
                .disabled(np == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 82)
            .help(np.map { "\($0.title), \($0.artist)" } ?? "")
        }
        .padding(.top, 6)
        .animation(.easeInOut(duration: 0.6), value: model.accent)
        .modifier(FloatingTile())
        .accessibilityIdentifier("home.playback")
    }

    private var artwork: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.isTerminal ? 4 : 16, style: .continuous)
        return Group {
            if let image = model.artwork {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.08)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "music.note").font(.system(size: 26, weight: .semibold)).foregroundStyle(tint)
                }
            }
        }
        .frame(width: 82, height: 82)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5) }
        .shadow(color: tint.opacity(playing ? 0.35 : 0), radius: 14, y: 6)
        .scaleEffect(playing || model.nowPlaying == nil ? 1 : 0.92)
        .animation(Theme.morph, value: playing)
    }
}

private struct MatteSportsTile: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var sports: SportsMonitor
    init(model: IslandModel) { self.model = model; self.sports = model.sports }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "sportscourt.fill").foregroundStyle(Theme.accent)
                Text("Sports").font(Theme.Font.headline)
                Spacer(minLength: 0)
                if let game = sports.selectedGame, sports.enabled {
                    Text(game.isLive ? "LIVE" : game.isFinal ? "FINAL" : "NEXT")
                        .font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.accent.opacity(0.12)))
                }
            }.font(Theme.Font.caption)
            if sports.enabled, let game = sports.selectedGame {
                HStack(spacing: 10) {
                    score(game.away, upcoming: game.state == "pre")
                    Text("–").foregroundStyle(Theme.inkTertiary)
                    score(game.home, upcoming: game.state == "pre")
                }
                // One line: the game clock, or why updates stopped. The latest play is a click away.
                Text(sports.detailError ?? game.status)
                    .font(Theme.Font.number).foregroundStyle(sports.detailError == nil ? Theme.inkSecondary : Palette.amber)
                    .lineLimit(1).help(sports.detailError ?? sports.plays.first?.text ?? "")
            } else {
                Text(!sports.enabled ? "Sports is turned off" : sports.loading ? "Loading games…" : "Follow a game")
                    .font(Theme.Font.headline)
                Text(!sports.enabled ? "Enable sports in Settings" : sports.detailError ?? "NBA, NFL & college football")
                    .font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack {
                Button(sports.selectedGame == nil ? "Choose game" : "Play-by-play") { model.navigate(to: .sports) }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier("home.openGamecast")
                Spacer(minLength: 0)
                Text(sports.detailError == nil ? "ESPN" : "Updates paused")
                    .font(.system(size: 9)).foregroundStyle(Theme.inkTertiary)
            }
        }
        .modifier(FloatingTile())
        .accessibilityIdentifier("home.sportsTile")
    }

    private func score(_ team: SportsTeam, upcoming: Bool) -> some View {
        HStack(spacing: 6) {
            TeamLogo(team: team, size: 24)
            Text(team.abbreviation).font(Theme.Font.headline).lineLimit(1)
            Spacer(minLength: 0)
            Text(upcoming ? "–" : team.score)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(team.name), \(upcoming ? "upcoming" : team.score)")
    }
}

private struct MatteContextTile: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.config.homeWidget {
            case .calendar:
                Text("Up next").font(Theme.Font.headline)
                if let event = model.schedule.nextEvent() {
                    Text(event.title).font(Theme.Font.body).lineLimit(2)
                    Text(IslandModel.relative(event.start)).font(Theme.Font.caption).foregroundStyle(Theme.accent)
                } else { Text("No upcoming events").font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary) }
                Spacer(minLength: 0)
                Button("Schedule") { model.navigate(to: .schedule) }.buttonStyle(PillButtonStyle())
            case .focus:
                Text("Focus").font(Theme.Font.headline)
                if let timer = model.timer {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(QuickTimer.clock(timer.remaining(at: context.date)))
                            .font(.system(size: 28, weight: .medium).monospacedDigit())
                    }
                    Button("End session") { model.stopFocus() }.buttonStyle(PillButtonStyle(tint: Palette.red))
                } else {
                    Text("A little room to concentrate").font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary)
                    Spacer(minLength: 0)
                    Button("Start 25 min") { model.startFocus(minutes: 25) }.buttonStyle(PillButtonStyle())
                }
            default:
                HStack {
                    Text("Activity").font(Theme.Font.title)
                    if !model.activities.isEmpty {
                        Text("\(model.activities.count)").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.accent).padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent.opacity(0.12)))
                    }
                    Spacer()
                }
                if model.activities.isEmpty {
                    Text(model.history.first?.title ?? "All quiet for now")
                        .font(Theme.Font.body).lineLimit(1)
                    Text(model.history.first?.body ?? "Tasks and notifications appear here")
                        .font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Connections") { model.openAIConnections() }
                        .buttonStyle(PillButtonStyle())
                } else {
                    ForEach(model.activities.prefix(2)) { activity in
                        HStack(spacing: 6) {
                            Button {
                                if activity.agent.isAI {
                                    model.selectAIActivity(activity)
                                    model.navigate(to: .ai)
                                } else { model.open(activity) }
                            } label: {
                                HStack(spacing: 7) {
                                    AIAgentAvatar(activity: activity, showBuddy: model.config.buddy, size: 27)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(activity.agent.displayName).font(Theme.Font.headline)
                                            Spacer()
                                            Text(activity.phase ?? (activity.isLive ? "Working" : "Finished"))
                                                .font(.system(size: 9)).foregroundStyle(Theme.accent).lineLimit(1)
                                        }
                                        Text(activity.title).font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                                    }.contentShape(Rectangle())
                                }
                            }.buttonStyle(.plain)
                            .accessibilityIdentifier("home.activity.\(activity.id)")
                            if model.ciActionsAvailable(activity.id) {
                                CIActionButtons(model: model, activityID: activity.id)
                            }
                        }
                    }
                }
            }
        }
        .modifier(FloatingTile())
        .accessibilityIdentifier("home.activityTile")
    }
}

/// Re-run on a failed CI run, Run <deploy workflow> on a passed one, and their progress in place of the button.
struct CIActionButtons: View {
    @ObservedObject var model: IslandModel
    let activityID: String

    var body: some View {
        if let state = model.ciActionStates[activityID] {
            HStack(spacing: 4) {
                switch state {
                case .working: ArcSpinner(color: Theme.accent, size: 9)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.red)
                }
                Text(state.label).lineLimit(1)
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: 110, alignment: .trailing)
            .help(detail(state))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ci.status")
        } else if let run = model.ciRuns[activityID] {
            if run.state == .failed {
                Button { model.ciRerun(activityID) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .bold))
                        Text("Re-run")
                    }
                }
                .buttonStyle(PillButtonStyle(compact: true))
                .fixedSize()
                .help("Re-run the failed jobs of \(run.workflow) on \(run.branch)")
                .accessibilityIdentifier("ci.rerun")
            } else if run.state == .passed, let workflow = model.ciDeploys[activityID]?.first {
                Button { model.ciDeploy(activityID, workflow: workflow) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "paperplane.fill").font(.system(size: 9, weight: .bold))
                        Text("Run \(workflow.name)")
                    }
                }
                .buttonStyle(PillButtonStyle(compact: true))
                .frame(maxWidth: 120)
                .help("Start \(workflow.name) (\(workflow.fileName)) on \(run.branch)")
                .accessibilityIdentifier("ci.deploy")
            }
        }
    }

    private func detail(_ state: CIActionState) -> String {
        if case .failed(let message) = state { return message }
        return state.label
    }
}

/// Quick timers: 5 / 10 / 25 minute chips and a field for "3", "90s", "1h 15m" or "12:30";
/// while one runs, its countdown with Pause and Cancel.
private struct QuickTimerTile: View {
    @ObservedObject var model: IslandModel
    @State private var draft = ""
    @State private var invalid = false
    @FocusState private var typing: Bool

    private static let presets = [5, 10, 25]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let timer = model.timer { running(timer) } else { picker }
        }
        .modifier(FloatingTile())
        .accessibilityIdentifier("home.timerTile")
        .onChange(of: typing) { _, active in if active { model.openByClick() } }
    }

    private var picker: some View {
        Group {
            HStack(spacing: 5) {
                Image(systemName: "timer").foregroundStyle(Theme.accent)
                Text(model.config.homeWidget == .focus ? "Focus" : "Timer").font(Theme.Font.headline)
                Spacer(minLength: 0)
                if model.timerPickerOpen {
                    IconButton(systemImage: "xmark", size: 8, hit: 20) { model.timerPickerOpen = false }
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("Close timer").accessibilityIdentifier("timer.close")
                }
            }
            HStack(spacing: 5) {
                ForEach(Self.presets, id: \.self) { minutes in
                    ChipButton(title: "\(minutes) min", tint: Theme.accent) {
                        model.startTimer(seconds: TimeInterval(minutes * 60),
                                         label: model.config.homeWidget == .focus ? "Focus" : "Timer")
                    }
                    .accessibilityIdentifier("timer.preset.\(minutes)")
                }
            }
            HStack(spacing: 6) {
                TextField("90s, 1h 15m, 12:30", text: $draft)
                    .textFieldStyle(.plain).font(Theme.Font.body)
                    .padding(.horizontal, 9).frame(height: 24)
                    .background(Capsule().fill(Theme.surfaceRaised))
                    .overlay { if invalid { Capsule().strokeBorder(Palette.red.opacity(0.7), lineWidth: 1) } }
                    .focused($typing)
                    .onSubmit(start)
                    .onChange(of: draft) { _, _ in invalid = false }
                    .accessibilityIdentifier("timer.field")
                Button("Start", action: start)
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("timer.start")
            }
            Text(hint)
                .font(.system(size: 9.5)).foregroundStyle(invalid ? Palette.red : Theme.inkTertiary).lineLimit(1)
        }
    }

    private var hint: String {
        if invalid { return "Try 3, 90s, 1h 15m or 12:30" }
        if let seconds = QuickTimer.parse(draft) { return QuickTimer.name(seconds) }
        return "Minutes, or a time to count down to"
    }

    private func running(_ timer: QuickTimer) -> some View {
        Group {
            HStack(spacing: 5) {
                Text(timer.label).font(Theme.Font.headline)
                Spacer(minLength: 0)
                if let end = timer.endDate {
                    Text("Ends \(end.formatted(date: .omitted, time: .shortened))")
                        .font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                } else {
                    Text("Paused").font(Theme.Font.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 10) {
                    TideGauge(progress: timer.fractionLeft(at: context.date),
                              color: timer.isPaused ? Theme.inkSecondary : Theme.accent, size: 30)
                    Text(QuickTimer.clock(timer.remaining(at: context.date)))
                        .font(.system(size: 26, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(timer.isPaused ? Theme.inkSecondary : Theme.ink)
                        .accessibilityIdentifier("timer.remaining")
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if timer.isPaused {
                    Button { model.resumeTimer() } label: { Label("Resume", systemImage: "play.fill") }
                        .buttonStyle(PillButtonStyle())
                        .accessibilityIdentifier("timer.resume")
                } else {
                    Button { model.pauseTimer() } label: { Label("Pause", systemImage: "pause.fill") }
                        .buttonStyle(PillButtonStyle())
                        .accessibilityIdentifier("timer.pause")
                }
                Button { model.cancelTimer() } label: { Label("Cancel", systemImage: "xmark") }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier("timer.cancel")
            }
            .labelStyle(.titleAndIcon)
        }
    }

    private func start() {
        if model.startTimer(text: draft) {
            draft = ""
            typing = false
        } else {
            invalid = true
        }
    }
}

/// Explicit shortcuts to macOS settings, rather than switches with guessed state.
struct DeviceSettingsMenu: View {
    @State private var hovering = false

    var body: some View {
        Menu {
            Button("Sound & volume…") { settings("com.apple.Sound-Settings.extension") }
            Button("Display & brightness…") { settings("com.apple.Displays-Settings.extension") }
            Button("Wi-Fi…") { settings("com.apple.wifi-settings-extension") }
            Button("AirDrop…") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app"))
            }
        } label: {
            Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .semibold))
        }
        .tint(Theme.isTerminal ? Theme.accent : Theme.ink).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .frame(width: 28, height: 28)
        .background {
            if Theme.buttonLook == .outline || Theme.isTerminal {
                Circle().strokeBorder(Theme.accent.opacity(0.3), lineWidth: 1)
            } else {
                Circle().fill(Theme.accent.opacity(Theme.buttonLook == .tinted || hovering ? 0.14 : 0))
            }
        }
        .onHover { hovering = $0 }
        .animation(Theme.snappy, value: hovering)
        .help("Device settings").accessibilityLabel("Device settings").accessibilityIdentifier("device.settings")
    }
    private func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }
}
