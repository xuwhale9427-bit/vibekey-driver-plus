import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os
import VibeKeyCore

enum ActionRunner {
    // Muse's configured tap-to-toggle shortcut (Control-Option-Command-M).
    static func museDictation() {
        let source = CGEventSource(stateID: .privateState)
        let flags: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 46, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 46, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) {
            up.post(tap: .cghidEventTap)
        }
        log.notice("AU05 Muse dictation toggle after F18 release")
    }

    static func voiceToggle() {
        let source = CGEventSource(stateID: .hidSystemState)
        func modifier(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.type = .flagsChanged
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
        modifier(56, down: true, flags: .maskShift)
        modifier(55, down: true, flags: [.maskShift, .maskCommand])
        let flags: CGEventFlags = [.maskShift, .maskCommand]
        let down = CGEvent(keyboardEventSource: source, virtualKey: 2, keyDown: true)
        down?.flags = flags
        down?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.08)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 2, keyDown: false)
        up?.flags = flags
        up?.post(tap: .cghidEventTap)
        modifier(55, down: false, flags: .maskShift)
        modifier(56, down: false, flags: [])
        log.notice("AU05 voice toggle Shift-Command-D")
    }

    static func fn(_ down: Bool) {
        log.notice("AU05 Fn down=\(down, privacy: .public)")
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: down)
        event?.type = .flagsChanged
        event?.flags = down ? .maskSecondaryFn : []
        event?.post(tap: .cghidEventTap)
    }

    private static let log = Logger(subsystem: "dev.vibekey", category: "action")

    /// Runs one action; `report` receives a short outcome line for the menu, on the main queue.
    static func run(_ action: Action, rex: RexClient, report: @escaping @Sendable (String) -> Void) {
        switch action {
        case .shell("builtin:clear-input"):
            let outcome = clearFocusedInput()
            log.notice("AU05 \(outcome, privacy: .public)")
            report(outcome)
        case .shell("builtin:show-desktop"):
            // macOS assigns Show Desktop to Fn-F11 on Apple keyboards. A bare F11
            // is delivered to the foreground app when the function row is in media mode.
            let source = CGEventSource(stateID: .hidSystemState)
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 103, keyDown: isDown)
                event?.flags = .maskSecondaryFn
                event?.post(tap: .cghidEventTap)
            }
            log.notice("AU05 show desktop (Fn-F11)")
        case .shell("builtin:scroll-up"), .shell("builtin:scroll-down"):
            let pixels: Int32 = action == .shell("builtin:scroll-up") ? 100 : -100
            let source = CGEventSource(stateID: .hidSystemState)
            guard let wheel = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: pixels, wheel2: 0, wheel3: 0) else { return }
            if let cursor = CGEvent(source: nil) {
                var location = cursor.location
                let appID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                if appID == "com.meta.endo" || appID == "com.openai.codex" {
                    let screen = CGDisplayBounds(CGMainDisplayID())
                    if location.y > screen.minY + screen.height * 0.75 {
                        location.y -= min(350, screen.height * 0.3)
                    }
                }
                wheel.location = location
            }
            wheel.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            wheel.post(tap: .cghidEventTap)
            log.notice("AU05 scroll \(pixels, privacy: .public)")
        case let .shell(command): runShell(command)
        case let .keystroke(keystroke): post(keystroke)
        case let .agent(command, app): runAgent(command, app: app, rex: rex, report: report)
        }
    }

    /// Clear only an editable element in the foreground app. Never send Cmd-A to a page.
    private static func clearFocusedInput() -> String {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "clear: no foreground app" }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        var focused: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &focused)
        guard focusStatus == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            if app.bundleIdentifier == "com.openai.codex" {
                sendSelectAllAndDelete()
                return "clear: sent keys to GPT composer (AX unavailable)"
            }
            return "clear: no AX focus (\(focusStatus.rawValue)) in \(app.bundleIdentifier ?? "unknown")"
        }
        let field = focused as! AXUIElement
        var role: CFTypeRef?
        let roleStatus = AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role)
        guard roleStatus == .success, let role = role as? String,
              [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) else {
            return "clear: focused role \(String(describing: role)) in \(app.bundleIdentifier ?? "unknown")"
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            return "clear: focus changed"
        }
        // Muse exposes its composer as a writable AX text area. Avoid visible selection.
        if app.bundleIdentifier == "com.meta.endo", role == kAXTextAreaRole {
            let key = kAXValueAttribute as CFString
            var writable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(field, key, &writable) == .success,
               writable.boolValue,
               AXUIElementSetAttributeValue(field, key, "" as CFString) == .success {
                log.notice("AU05 Muse direct clear")
                return "clear: set Muse text area to empty"
            }
            var current: CFTypeRef?
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &current) == .success,
                  let current, CFEqual(current, field) else { return "clear: focus changed" }
        }
        sendSelectAllAndDelete()
        log.notice("AU05 cleared focused input in \(app.bundleIdentifier ?? "unknown", privacy: .public)")
        return "clear: sent select all and delete"
    }

    private static func sendSelectAllAndDelete() {
        let source = CGEventSource(stateID: .hidSystemState)
        for (key, flags) in [(UInt16(0), CGEventFlags.maskCommand), (UInt16(51), CGEventFlags())] {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    /// Answers or focuses the longest-waiting agent. Status is read fresh so a stale badge never picks the target.
    private static func runAgent(_ command: AgentCommand, app: String?, rex: RexClient,
                                 report: @escaping @Sendable (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome: String
            if rex.rexPath == nil {
                outcome = "rex not found — install Rex or add it to your login PATH"
            } else if let step = AgentPicker.step(for: command, statuses: rex.statuses(), app: app) {
                rex.perform(step)
                switch step {
                case let .sendKeys(block, keys): outcome = "\(command.rawValue): sent \(keys.joined(separator: " ")) to \(block.suffix(6))"
                case let .focus(block): outcome = "\(command.rawValue): focused \(block.suffix(6))"
                }
            } else {
                outcome = "\(command.rawValue): no agent is waiting"
            }
            DispatchQueue.main.async { report(outcome) }
        }
    }

    /// Login shell, so PATH matches the user's terminal (rex, claude, etc. resolve).
    private static func runShell(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        process.terminationHandler = { finished in
            guard finished.terminationStatus != 0 else { return }
            let message = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            log.error("shell exited \(finished.terminationStatus): \(command, privacy: .public): \(message, privacy: .public)")
        }
        do {
            try process.run()
        } catch {
            log.error("could not start shell for \(command, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Needs Accessibility permission; without it macOS drops the events silently.
    private static func post(_ keystroke: Keystroke) {
        var flags = CGEventFlags()
        if keystroke.modifiers.contains(.control) { flags.insert(.maskControl) }
        if keystroke.modifiers.contains(.shift) { flags.insert(.maskShift) }
        if keystroke.modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if keystroke.modifiers.contains(.command) { flags.insert(.maskCommand) }
        let source = CGEventSource(stateID: .hidSystemState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keystroke.keyCode, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
}
