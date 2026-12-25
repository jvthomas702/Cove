import AppKit
import ApplicationServices

/// Open the installed ChatGPT app directly. Never type in the foreground app or
/// press a generic "Call" button (which might be a phone number).
enum DotCall {
    static let bundleID = "com.openai.codex"
    static let destination = URL(string: "codex://dots")!

    enum Result: Equatable {
        case active, alreadyActive, needsAccess, unavailable, unfocused, missingPage, missingButton, disabled, pressFailed, unconfirmed

        var message: String {
            switch self {
            case .active: return "Dot call controls are open. Hang up in ChatGPT."
            case .alreadyActive: return "Your Dot call is already open in ChatGPT."
            case .needsAccess: return "Click the phone in Dot. Allow Cove Accessibility access for hands-free calls."
            case .unavailable: return "Install or update the ChatGPT desktop app and set up your Dot."
            case .unfocused: return "Keep your Dot window in front while Cove starts the call."
            case .missingPage: return "Cove couldn’t identify the ChatGPT page. Click the phone in Dot."
            case .missingButton: return "Cove couldn’t find Start call. Click the phone in Dot."
            case .disabled: return "Start call isn’t available right now. Check your Dot in ChatGPT."
            case .pressFailed: return "ChatGPT didn’t confirm the button press. Check Dot before retrying."
            case .unconfirmed: return "Cove pressed Start call but couldn’t verify a call. Check ChatGPT before retrying."
            }
        }
    }

    /// The heading button uses aria-pressed, exposed as a toggle checkbox by
    /// Chromium on macOS. A pressed or disabled toggle must never be clicked.
    enum Control: Equatable { case start, active, disabled, ignore }
    static func control(label: String, enabled: Bool, pressed: Bool = false) -> Control {
        switch label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "start call": return enabled && !pressed ? .start : .disabled
        case "hang up", "call in progress", "call controls": return .active
        default: return .ignore
        }
    }

    static func isButton(_ role: String?) -> Bool {
        role == kAXButtonRole || role == kAXCheckBoxRole
    }

    enum Scan: Equatable {
        case waiting(Result), pressed, active, failed
    }

    /// A successful accessibility action only starts an attempt. Look for the
    /// in-call controls, never a second press, even if the UI takes time to change.
    @MainActor static func handoff(scan: (_ canPress: Bool, _ deadline: TimeInterval) async -> Scan,
                                   now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                                   pause: () async -> Void = { try? await Task.sleep(for: .milliseconds(300)) }) async -> Result {
        var deadline = now() + 7
        var pressed = false
        var failure = Result.unfocused
        while !Task.isCancelled, now() < deadline {
            switch await scan(!pressed, deadline) {
            case .active: return pressed ? .active : .alreadyActive
            case .failed: return .pressFailed
            case .waiting(let reason): failure = reason
            case .pressed:
                pressed = true
                deadline = now() + 10
            }
            await pause()
        }
        return pressed ? .unconfirmed : failure
    }

    @MainActor static func start() async -> Result {
        let workspace = NSWorkspace.shared
        guard !Task.isCancelled, !SystemState.screenLocked,
              let app = workspace.urlForApplication(withBundleIdentifier: bundleID),
              let running = try? await workspace.open([destination], withApplicationAt: app, configuration: .init()),
              running.bundleIdentifier == bundleID else { return .unavailable }
        guard AXIsProcessTrusted() else { return .needsAccess }
        let pid = running.processIdentifier
        try? await Task.sleep(for: .milliseconds(450))
        return await handoff { canPress, deadline in
            guard !SystemState.screenLocked, !running.isTerminated, running.isActive else {
                return .waiting(.unfocused)
            }
            return await scanWindow(pid: pid, canPress: canPress, deadline: deadline)
        }
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func pageURL(_ area: AXUIElement) -> URL? {
        for key in [kAXURLAttribute, kAXDocumentAttribute] {
            let value = attribute(area, key)
            if let url = value as? URL { return url }
            if let text = value as? String, !text.isEmpty, let url = URL(string: text) { return url }
        }
        return nil
    }

    static func isAppPage(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil, url.port == nil else { return false }
        if url.scheme == "app", url.host == "-" { return true }
        return url.scheme == "https" && url.host == "chatgpt.com"
            && (url.path == "/dots" || url.path.hasPrefix("/dots/"))
    }

    // Some Electron versions omit the top-level URL. In that case require the
    // desktop conversation header's own class, in addition to its exact label.
    static func permitsStart(page: URL?, classes: [String]) -> Bool {
        if let page { return isAppPage(page) }
        return classes.contains("conversation-header-control")
    }

    // Accessibility IPC runs off the main actor. Stay in the focused window and
    // its top-level app web area. Skip text fields, static text and embedded pages.
    private static func scanWindow(pid: pid_t, canPress: Bool, deadline: TimeInterval) async -> Scan {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let value = attribute(app, kAXFocusedWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return .waiting(.unfocused) }
        let window = value as! AXUIElement
        var pending: [(AXUIElement, AXUIElement?)] = [(window, nil)]
        var index = 0
        var reason = Result.missingPage
        while index < pending.count {
            guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline else { break }
            let (element, parentArea) = pending[index]
            index += 1
            let role = attribute(element, kAXRoleAttribute) as? String
            if role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXStaticTextRole { continue }
            var area = parentArea
            if role == "AXWebArea" {
                guard area == nil else { continue }
                if let url = pageURL(element), !isAppPage(url) { continue }
                area = element
                reason = .missingButton
            }
            if isButton(role), let area {
                for key in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
                    guard let label = attribute(element, key) as? String, !label.isEmpty else { continue }
                    switch control(label: label, enabled: true) {
                    case .active: return .active
                    case .start:
                        guard canPress else { break }
                        let page = pageURL(area)
                        let classes = page == nil ? attribute(element, "AXDOMClassList") as? [String] ?? [] : []
                        guard permitsStart(page: page, classes: classes) else { reason = .missingPage; break }
                        let enabled = attribute(element, kAXEnabledAttribute) as? Bool == true
                        let pressed = (attribute(element, kAXValueAttribute) as? NSNumber)?.intValue == 1
                        guard control(label: label, enabled: enabled, pressed: pressed) == .start else {
                            reason = .disabled
                            break
                        }
                        guard !Task.isCancelled, !SystemState.screenLocked,
                              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                              let current = attribute(app, kAXFocusedWindowAttribute), CFEqual(window, current)
                        else { return .waiting(.unfocused) }
                        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success ? .pressed : .failed
                    case .ignore, .disabled: break
                    }
                }
                continue
            }
            if pending.count < 2400, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                pending += children.prefix(2400 - pending.count).map { ($0, area) }
            }
        }
        return .waiting(reason)
    }
}
