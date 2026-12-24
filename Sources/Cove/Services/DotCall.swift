import AppKit
import ApplicationServices

/// Open the installed ChatGPT app directly. Never send transcripts through a URL, type in
/// the foreground app, or press a generic "Call" button (which might be a phone number).
enum DotCall {
    static let bundleID = "com.openai.codex"
    static let destination = URL(string: "codex://dots")!

    enum Result: Equatable {
        case requested, alreadyActive, needsAccess, manual, unavailable

        var message: String {
            switch self {
            case .requested: return "Speak when your Dot connects. Hang up in ChatGPT."
            case .alreadyActive: return "Your Dot call is already open in ChatGPT."
            case .needsAccess: return "Click the phone in Dot. Allow Cove Accessibility access for hands-free calls."
            case .manual: return "Choose your Dot and click the phone in ChatGPT to talk."
            case .unavailable: return "Install or update the ChatGPT desktop app and set up your Dot."
            }
        }
    }

    @MainActor static func start() async -> Result {
        let workspace = NSWorkspace.shared
        guard !Task.isCancelled, !SystemState.screenLocked,
              let app = workspace.urlForApplication(withBundleIdentifier: bundleID),
              let running = try? await workspace.open([destination], withApplicationAt: app, configuration: .init()),
              running.bundleIdentifier == bundleID else { return .unavailable }
        guard AXIsProcessTrusted() else { return .needsAccess }
        let pid = running.processIdentifier
        // Launch Services can return while the previous chat is still in the window.
        try? await Task.sleep(for: .milliseconds(450))
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        while !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline {
            guard !SystemState.screenLocked, !running.isTerminated else { break }
            if running.isActive {
                if let result = await pressCallIfReady(pid: pid, deadline: deadline) { return result }
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return .manual
    }

    /// The Dot conversation's phone has the accessible name "Start call". A busy control
    /// or a call in progress must never be toggled, redialled or hung up.
    enum Control: Equatable { case start, active, ignore }
    static func control(label: String, enabled: Bool) -> Control {
        switch label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "start call": return enabled ? .start : .ignore
        case "hang up", "call in progress", "call controls": return .active
        default: return .ignore
        }
    }

    // Accessibility IPC runs off the main actor. Only inspect the focused window of the
    // app returned by Launch Services. Skip embedded browser pages and text fields.
    private static func pressCallIfReady(pid: pid_t, deadline: TimeInterval) async -> Result? {
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        // Electron can otherwise expose only the window chrome until VoiceOver starts.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let value = attribute(app, kAXFocusedWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let window = value as! AXUIElement
        var pending = [(window, false)]
        var index = 0
        while index < pending.count {
            guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            let (element, inWebArea) = pending[index]
            index += 1
            let role = attribute(element, kAXRoleAttribute) as? String
            if role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXStaticTextRole { continue }
            if role == "AXWebArea" {
                if inWebArea { continue }
                let address = attribute(element, kAXURLAttribute)
                let url = (address as? URL) ?? (address as? String).flatMap(URL.init(string:))
                guard let url, isAppPage(url) else { continue }
            }
            if role == kAXButtonRole {
                guard inWebArea else { continue }
                let description = attribute(element, kAXDescriptionAttribute) as? String ?? ""
                let label = description.isEmpty ? attribute(element, kAXTitleAttribute) as? String ?? "" : description
                let enabled = attribute(element, kAXEnabledAttribute) as? Bool == true
                switch control(label: label, enabled: enabled) {
                case .ignore: continue
                case .active: return .alreadyActive
                case .start:
                    guard !Task.isCancelled, !SystemState.screenLocked,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                          let current = attribute(app, kAXFocusedWindowAttribute), CFEqual(window, current)
                    else { return .manual }
                    // Never retry a press with an ambiguous result.
                    return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success ? .requested : .manual
                }
            }
            if pending.count < 1400, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                pending += children.prefix(1400 - pending.count).map { ($0, inWebArea || role == "AXWebArea") }
            }
        }
        return nil
    }

    static func isAppPage(_ url: URL) -> Bool {
        if url.scheme == "app", url.host == "-" { return true }
        return url.scheme == "https" && url.host == "chatgpt.com"
            && (url.path == "/dots" || url.path.hasPrefix("/dots/"))
    }
}
