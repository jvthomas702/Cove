import AppKit
import SwiftUI

/// The AI tab's prompt box. It aims at the session you're looking at; the chip above the field says where
/// a prompt goes and picks another session, a Codex chat, a cloud session, or a new task.
struct AgentComposer: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var launcher: AgentLauncher
    @ObservedObject var chats: CodexChats
    @ObservedObject var cloud: CloudAgents
    @ObservedObject var sessions: SessionPrompter
    @FocusState private var focused: Bool
    @State private var addingLink = false

    init(model: IslandModel) {
        self.model = model
        self.launcher = model.agentLauncher
        self.chats = model.codexChats
        self.cloud = model.cloudAgents
        self.sessions = model.sessionPrompts
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                destinationMenu
                if model.composeTarget == .newTask { folderButton }
                Text(status)
                    .font(.system(size: 10, design: Theme.isTerminal ? .monospaced : .default))
                    .foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.tail)
                    .help(status)
                    .accessibilityIdentifier(statusID)
                Spacer(minLength: 0)
                accessories
            }
            promptRow
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.surface))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card)
                .strokeBorder(focused ? Theme.accent.opacity(0.55) : Theme.hairline, lineWidth: 1)
        }
        .animation(Theme.snappy, value: focused)
        .onAppear { model.aimComposerIfIdle() }
        .onChange(of: model.selectedAIActivity?.id) { _, _ in if !focused { model.aimComposerIfIdle() } }
        .onChange(of: model.composeTarget) { _, target in if target != .cloud { addingLink = false } }
        .onChange(of: focused) { _, active in
            guard active else { return }
            model.openByClick()
            model.holdComposer()
        }
    }

    // MARK: Where it goes

    private var destinationName: String {
        switch model.composeTarget {
        case .session: return model.selectedAIActivity.map(model.sessionTitle) ?? "Choose a session"
        case .chat: return chats.selectedChat?.title ?? "Choose a Codex chat"
        case .cloud: return addingLink ? "Add a cloud session" : cloud.selected?.title ?? "Add a cloud session"
        case .newTask: return Self.newTaskTitle(launcher.agent)
        }
    }

    private var destinationSymbol: String {
        switch model.composeTarget {
        case .session: return AgentKind.claude.symbol
        case .chat: return AgentKind.codex.symbol
        case .cloud: return "cloud.fill"
        case .newTask: return "plus"
        }
    }

    private var destinationTint: Color {
        switch model.composeTarget {
        case .session, .cloud: return AgentKind.claude.tint
        case .chat: return AgentKind.codex.tint
        case .newTask: return Theme.accent
        }
    }

    static func newTaskTitle(_ agent: LaunchAgent) -> String {
        switch agent {
        case .claude: return "New Claude task"
        case .codex: return "New Codex task"
        case .claudeCloud: return "New cloud task"
        }
    }

    private var destinationMenu: some View {
        Menu {
            let local = model.aiActivities.filter { model.composeTarget(for: $0) == .session }
            if !local.isEmpty {
                Section("Claude Code") {
                    ForEach(local) { activity in
                        Button(short(model.sessionTitle(activity))) { model.selectAIActivity(activity) }
                    }
                }
            }
            if !chats.chats.isEmpty {
                Section("Codex chats") {
                    ForEach(chats.chats.prefix(8)) { chat in
                        Button(short(chat.title)) { chats.selectedID = chat.id; model.chooseComposer(.chat) }
                    }
                }
            }
            Section("Claude cloud") {
                ForEach(cloud.sessions.prefix(8)) { session in
                    Button(short(session.title)) { cloud.selectedID = session.id; model.chooseComposer(.cloud) }
                }
                Button("Add a cloud session…") { model.chooseComposer(.cloud); addingLink = true }
            }
            Section("Start something new") {
                ForEach([LaunchAgent.claude, .codex, .claudeCloud], id: \.self) { agent in
                    Button(Self.newTaskTitle(agent)) { model.chooseComposer(.newTask, agent: agent) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: destinationSymbol).font(.system(size: 9, weight: .bold)).foregroundStyle(destinationTint)
                Text(short(destinationName)).font(Theme.Font.section).foregroundStyle(Theme.ink).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 9).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: Theme.isTerminal ? 3 : 11).fill(Theme.accent.opacity(0.10)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().layoutPriority(1)
        .help("Where your prompt goes")
        .accessibilityLabel("Send to \(destinationName)")
        .accessibilityIdentifier("agent.destination")
    }

    private var folderButton: some View {
        Button { model.openByClick(); launcher.chooseFolder() } label: {
            Label(launcher.folder?.lastPathComponent ?? "Choose folder", systemImage: "folder").lineLimit(1)
        }
        .buttonStyle(PillButtonStyle(compact: true)).fixedSize()
        .help(launcher.folder?.path ?? "Choose the folder the agent will work in")
        .accessibilityIdentifier("agent.folder")
    }

    @ViewBuilder private var accessories: some View {
        switch model.composeTarget {
        case .cloud:
            if addingLink {
                IconButton(systemImage: "xmark", size: 10, hit: 22) { addingLink = false }
                    .help("Cancel").accessibilityLabel("Cancel adding a session").accessibilityIdentifier("cloud.add")
            } else if let selected = cloud.selected {
                IconButton(systemImage: "arrow.up.forward.app", size: 10, hit: 22) { NSWorkspace.shared.open(selected.url) }
                    .help("Open this session on claude.ai").accessibilityLabel("Open session on claude.ai")
                    .accessibilityIdentifier("cloud.open")
                    .contextMenu { Button("Forget \(short(selected.title))") { cloud.remove(selected.id) } }
            }
        case .chat:
            IconButton(systemImage: "arrow.up.forward.app", size: 10, hit: 22) { model.openByClick(); chats.openSelected() }
                .help("Open this chat in Codex").accessibilityLabel("Open chat")
                .disabled(chats.selectedChat == nil).accessibilityIdentifier("chat.open")
            IconButton(systemImage: "arrow.clockwise", size: 10, hit: 22) { chats.refresh() }
                .help("Refresh chats").accessibilityLabel("Refresh chats").accessibilityIdentifier("chat.refresh")
        case .session, .newTask:
            EmptyView()
        }
    }

    private var status: String {
        switch model.composeTarget {
        case .session:
            if !sessions.status.isEmpty { return sessions.status }
            return model.selectedAIActivity?.isLive == true ? "Working. Your prompt waits for this turn to end." : "Continues this conversation."
        case .chat: return chats.status
        case .cloud: return cloud.status
        case .newTask:
            guard launcher.agent == .claude else { return launcher.status }
            if launcher.folder == nil { return "Pick the folder Claude works in." }
            return sessions.status.isEmpty ? "Claude works here and answers above." : sessions.status
        }
    }

    private var statusID: String {
        switch model.composeTarget {
        case .session: return "session.status"
        case .chat: return "chat.status"
        case .cloud: return "cloud.status"
        case .newTask: return "agent.status"
        }
    }

    // MARK: What you type

    @ViewBuilder private var promptRow: some View {
        switch model.composeTarget {
        case .session:
            promptField("Ask a follow-up or give the next step…", text: $sessions.prompt, id: "session.prompt",
                        sendID: "session.send", canSend: sessions.hasDraft && model.selectedAIActivity != nil) { model.sendToSelectedSession() }
        case .chat:
            promptField("Message this Codex chat…", text: $chats.prompt, id: "chat.prompt",
                        sendID: "chat.send", canSend: chats.canSend, busy: chats.sending) { chats.send() }
        case .cloud where addingLink || cloud.sessions.isEmpty:
            promptField("Paste a claude.ai/code session link", text: $cloud.linkDraft, id: "cloud.link",
                        sendID: "cloud.addLink", canSend: CloudAgents.sessionID(in: cloud.linkDraft) != nil, symbol: "plus", label: "Add") {
                if cloud.addFromDraft() { addingLink = false }
            }
        case .cloud:
            promptField("Message this cloud session…", text: $cloud.prompt, id: "cloud.prompt",
                        sendID: "cloud.send", canSend: cloud.canSend, busy: cloud.sending) { cloud.send() }
        case .newTask:
            promptField("What should \(launcher.agent == .codex ? "Codex" : "Claude") do?", text: $launcher.prompt, id: "agent.prompt",
                        sendID: "agent.start", canSend: launcher.canLaunch, busy: launcher.launching, label: "Start") { model.startTask() }
        }
    }

    private func promptField(_ placeholder: String, text: Binding<String>, id: String, sendID: String, canSend: Bool,
                             busy: Bool = false, symbol: String = "arrow.up", label: String = "Send",
                             action: @escaping () -> Void) -> some View {
        let submit = { guard canSend, !busy else { return }; model.openByClick(); action() }
        return HStack(alignment: .bottom, spacing: 8) {
            if Theme.isTerminal {
                Text("›").font(Theme.Font.code.weight(.bold)).foregroundStyle(Theme.accent).padding(.bottom, 5)
            }
            TextField(placeholder, text: text, prompt: Text(placeholder).foregroundColor(Theme.inkSecondary), axis: .vertical)
                .textFieldStyle(.plain).font(Theme.isTerminal ? Theme.Font.code : .system(size: 12)).lineLimit(1...3)
                .focused($focused).accessibilityIdentifier(id)
                .onSubmit(submit)
                .padding(.vertical, 5)
            Button(action: submit) {
                Group {
                    if busy { ProgressView().controlSize(.mini) } else { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
                }
                .foregroundStyle(canSend ? Theme.background : Theme.accent.opacity(0.6))
                .frame(width: 26, height: 26)
                .background(Circle().fill(canSend ? Theme.accent : Theme.accent.opacity(0.14)))
                .contentShape(Circle())
            }
            .buttonStyle(PressableStyle()).disabled(!canSend || busy)
            .help(label).accessibilityLabel(label).accessibilityIdentifier(sendID)
        }
        .padding(.leading, 2)
    }

    private func short(_ title: String) -> String { title.count > 30 ? String(title.prefix(29)) + "…" : title }
}
