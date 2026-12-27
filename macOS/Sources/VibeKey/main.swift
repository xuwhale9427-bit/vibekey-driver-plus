import Carbon.HIToolbox
import AppKit
import ApplicationServices
import os
import VibeKeyCore

let configURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/vibekey/config.json")

// AU05 F18 through F23. First launch only; never overwrite an existing profile.
let defaultConfig = """
{
  "schema_version": 1,
  "hold_ms": 500,
  "double_tap_ms": 300,
  "controls": [
    {
      "name": "mic",
      "usage": "0x6d",
      "actions": {
        "tap": {
          "shell": "builtin:voice"
        }
      }
    },
    {
      "name": "approve",
      "usage": "0x6e",
      "actions": {
        "tap": {
          "keystroke": "return"
        }
      }
    },
    {
      "name": "deny",
      "usage": "0x6f",
      "actions": {
        "tap": {
          "shell": "builtin:clear-input"
        },
        "hold": {
          "keystroke": "ctrl+option+cmd+s"
        },
        "doubleTap": {
          "shell": "builtin:show-desktop"
        }
      }
    },
    {
      "name": "dial-left",
      "usage": "0x70",
      "actions": {
        "tap": {
          "shell": "builtin:scroll-up"
        }
      }
    },
    {
      "name": "dial-right",
      "usage": "0x71",
      "actions": {
        "tap": {
          "shell": "builtin:scroll-down"
        }
      }
    },
    {
      "name": "dial-click",
      "usage": "0x72",
      "actions": {
        "tap": {
          "keystroke": "ctrl+option+cmd+n"
        }
      }
    }
  ]
}
"""

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private static let pollInterval: TimeInterval = 3

    private let log = Logger(subsystem: "dev.vibekey", category: "app")
    // Reserve only bare F20 while Muse is active. HID handles the gesture.
    private var museF20: EventHotKeyRef?
    @objc private func updateMuseShortcut(_ notification: Notification? = nil) {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.meta.endo" else {
            if let ref = museF20 {
                UnregisterEventHotKey(ref)
                museF20 = nil
            }
            return
        }
        guard museF20 == nil else { return }
        let id = EventHotKeyID(signature: 0x564B3230, id: 20)
        let status = RegisterEventHotKey(UInt32(kVK_F20), 0, id, GetApplicationEventTarget(), 0, &museF20)
        log.notice("Muse F20 reservation status \(status, privacy: .public)")
    }

    private var pendingMusePID: pid_t?
    private var fnHeld = false
    private func releaseFn() {
        if fnHeld { ActionRunner.fn(false); fnHeld = false }
    }
    func applicationWillTerminate(_ notification: Notification) { releaseFn() }

    private let listener = HIDListener()
    private let rex = RexClient()
    private var engine: Engine?
    private var tickTimer: Timer?
    private var pollTimer: Timer?
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let statusLine = NSMenuItem(title: "VibeKey: waiting for device", action: nil, keyEquivalent: "")
    private let lastLine = NSMenuItem(title: "Last: —", action: nil, keyEquivalent: "")
    private let waitingHeader = NSMenuItem(title: "No agents waiting", action: nil, keyEquivalent: "")
    private var waitingItems: [NSMenuItem] = []
    private lazy var controlCenter = ControlCenterWindowController { [weak self] in self?.reloadConfig() }
    /// Separate decoder so the control center sees raw key edges independent of gesture timing.
    private var liveDecoder = ReportDecoder()

    func applicationDidFinishLaunching(_: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateMuseShortcut(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        updateMuseShortcut()
        buildMenu()
        reloadConfig()
        listener.onReport = { [weak self] bytes in
            MainActor.assumeIsolated { self?.handle(bytes) }
        }
        listener.onConnectionChange = { [weak self] connected in
            MainActor.assumeIsolated {
                if !connected {
                    self?.pendingMusePID = nil
                    self?.releaseFn()
                    self?.liveDecoder = ReportDecoder()
                    self?.reloadConfig()
                }
                self?.statusLine.title = connected ? "VibeKey: connected" : "VibeKey: disconnected"
                self?.controlCenter.model.connected = connected
                self?.refreshPanel()
            }
        }
        if !listener.start() {
            statusLine.title = "No Input Monitoring access — grant it in System Settings, then relaunch"
        }
        if !AXIsProcessTrusted() {
            log.notice("Accessibility not granted; keystroke actions will be dropped")
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollAgents() }
        }
        pollAgents()
        if CommandLine.arguments.contains("--show-panel") { showPanel() }
    }

    private var miniPanel: NSPanel?
    private let miniStatus = NSTextField(labelWithString: "")
    private let miniAction = NSTextField(labelWithString: "")

    private func refreshPanel() {
        miniStatus.stringValue = statusLine.title
        miniAction.stringValue = lastLine.title
    }

    @objc private func showPanel() {
        if miniPanel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 270, height: 104),
                                styleMask: [.titled, .closable, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = "VibeKey"
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.center()
            panel.setFrameAutosaveName("VibeKeyStatusPanel")
            miniStatus.font = .boldSystemFont(ofSize: 14)
            miniAction.textColor = .secondaryLabelColor
            miniAction.lineBreakMode = .byTruncatingTail
            let button = NSButton(title: "打开控制中心", target: self, action: #selector(showControlCenter))
            let stack = NSStackView(views: [miniStatus, miniAction, button])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 8
            stack.frame = NSRect(x: 14, y: 10, width: 242, height: 84)
            panel.contentView?.addSubview(stack)
            miniPanel = panel
        }
        refreshPanel()
        miniPanel?.orderFrontRegardless()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "dial.medium", accessibilityDescription: "VibeKey")
        statusItem.button?.imagePosition = .imageLeading
        menu.addItem(withTitle: "显示状态小窗", action: #selector(showPanel), keyEquivalent: "").target = self
        menu.addItem(statusLine)
        menu.addItem(lastLine)
        menu.addItem(.separator())
        menu.addItem(waitingHeader)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Customize VibeKey…", action: #selector(showControlCenter), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Open Config", action: #selector(openConfig), keyEquivalent: "o").target = self
        menu.addItem(withTitle: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "Grant Accessibility…", action: #selector(requestAccessibility), keyEquivalent: "")
            .target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit VibeKey", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func reloadConfig() {
        do {
            if !FileManager.default.fileExists(atPath: configURL.path) {
                try FileManager.default.createDirectory(
                    at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try defaultConfig.write(to: configURL, atomically: true, encoding: .utf8)
            }
            engine = Engine(config: try Config(json: Data(contentsOf: configURL)))
            lastLine.title = "Config loaded"
            controlCenter.model.loadConfig()
        } catch {
            lastLine.title = "Config error: \(error) — fix \(configURL.path) and Reload"
            log.error("config: \(String(describing: error), privacy: .public)")
        }
    }

    @objc private func openConfig() { NSWorkspace.shared.open(configURL) }

    @objc private func showControlCenter() { controlCenter.show() }

    @objc private func requestAccessibility() {
        // Literal value of kAXTrustedCheckOptionPrompt; the imported global is not concurrency-safe in Swift 6.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    @objc private func focusWaiting(_ sender: NSMenuItem) {
        guard let block = sender.representedObject as? String else { return }
        let rex = rex
        DispatchQueue.global(qos: .userInitiated).async { rex.perform(.focus(blockID: block)) }
    }

    private func pollAgents() {
        let rex = rex
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let waiting = AgentPicker.waiting(rex.statuses())
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.showWaiting(waiting) }
            }
        }
    }

    private func showWaiting(_ waiting: [AgentStatus]) {
        statusItem.button?.title = waiting.isEmpty ? "" : " \(waiting.count)"
        waitingHeader.title = waiting.isEmpty ? "No agents waiting" : "Waiting agents (oldest first):"
        waitingItems.forEach(menu.removeItem)
        waitingItems = waiting.map { agent in
            let title = "\(agent.app ?? "agent") · \(agent.message ?? agent.kind ?? agent.state)"
            let item = NSMenuItem(title: String(title.prefix(80)), action: #selector(focusWaiting(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = agent.blockID
            return item
        }
        let headerIndex = menu.index(of: waitingHeader)
        for (offset, item) in waitingItems.enumerated() {
            menu.insertItem(item, at: headerIndex + 1 + offset)
        }
    }

    private func handle(_ bytes: [UInt8]) {
        if let report = KeyboardReport(bytes: bytes) {
            for edge in liveDecoder.decode(report) {
                if edge.usage == 0x6d && edge.phase == .up {
                    releaseFn()
                    if let pid = pendingMusePID {
                        pendingMusePID = nil
                        // Allow the physical F18 release to reach Muse before dictation.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                            ActionRunner.museDictation()
                        }
                    }
                }
                controlCenter.model.handle(edge)
            }
        }
        guard var engine else { return }
        let unmappedBefore = engine.unmappedPresses
        let firings = engine.handle(report: bytes, at: ProcessInfo.processInfo.systemUptime)
        self.engine = engine
        if engine.unmappedPresses != unmappedBefore, let unmapped = engine.lastUnmapped {
            lastLine.title = "Last: unmapped key \(String(format: "0x%02x", unmapped.usage))\(describe(unmapped.modifiers))"
        }
        run(firings)
        scheduleTick()
    }

    private func describe(_ modifiers: ModifierSet) -> String {
        var names: [String] = []
        if modifiers.contains(.control) { names.append("ctrl") }
        if modifiers.contains(.option) { names.append("option") }
        if modifiers.contains(.shift) { names.append("shift") }
        if modifiers.contains(.command) { names.append("cmd") }
        return names.isEmpty ? "" : " + " + names.joined(separator: "+")
    }

    private func scheduleTick() {
        tickTimer?.invalidate()
        guard let deadline = engine?.deadline else { return }
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime) + 0.005
        tickTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, var engine = self.engine else { return }
                let firings = engine.tick(at: ProcessInfo.processInfo.systemUptime)
                self.engine = engine
                self.run(firings)
                self.scheduleTick()
            }
        }
    }

    private func run(_ firings: [Firing]) {
        for firing in firings {
            defer { refreshPanel() }
            lastLine.title = "Last: \(firing.control) \(firing.gesture.rawValue)"
            if firing.action == .shell("builtin:fn") || firing.action == .shell("builtin:voice") {
                if firing.action == .shell("builtin:fn") {
                    if !fnHeld { ActionRunner.fn(true); fnHeld = true }
                } else if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.meta.endo" {
                    pendingMusePID = app.processIdentifier
                } else {
                    ActionRunner.voiceToggle()
                }
                continue
            }
            ActionRunner.run(firing.action, rex: rex) { [weak self] outcome in
                MainActor.assumeIsolated {
                    self?.lastLine.title = "Last: \(firing.control) \(firing.gesture.rawValue) — \(outcome)"
                    self?.pollAgents()
                }
            }
        }
    }
}

/// `VibeKey --bind <control> <keys>` writes what a control types to the device itself, e.g. `--bind check f16`.
if let flag = CommandLine.arguments.firstIndex(of: "--bind") {
    let usage = "usage: VibeKey --bind mic|check|x|dial-click|dial-right|dial-left <keys, e.g. f16 or ctrl+option+space>\n"
    guard CommandLine.arguments.indices.contains(flag + 2),
          let control = DeviceControl(name: CommandLine.arguments[flag + 1])
    else {
        FileHandle.standardError.write(Data(usage.utf8))
        exit(2)
    }
    do {
        let binding = try DeviceBinding(parse: CommandLine.arguments[flag + 2])
        let acks = try DeviceWriter().bind(control, to: binding)
        for ack in acks { print("ack " + ack.map { String(format: "%02x", $0) }.joined(separator: " ")) }
        print("\(CommandLine.arguments[flag + 1]) now types \(CommandLine.arguments[flag + 2]) (HID usage 0x\(String(binding.usage, radix: 16)))")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("VibeKey --bind: \(error)\n".utf8))
        exit(1)
    }
}

/// `VibeKey --preset claude-code|codex|agents` writes a preset's keys to the device and its actions to config.json.
if let flag = CommandLine.arguments.firstIndex(of: "--preset") {
    let ids = Presets.all.map(\.id).joined(separator: "|")
    guard CommandLine.arguments.indices.contains(flag + 1), let preset = Presets.named(CommandLine.arguments[flag + 1]) else {
        FileHandle.standardError.write(Data("usage: VibeKey --preset \(ids)\n".utf8))
        exit(2)
    }
    do {
        try PresetInstaller.install(preset) { print($0) }
        print("\(preset.title) preset applied — reload the menu-bar app's config (menu → Reload Config) if it is running")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("VibeKey --preset: \(error)\n".utf8))
        exit(1)
    }
}

/// `VibeKey --agent <command> [app]` runs one agent action and exits — for scripts, Stream Deck keys and testing.
if let flag = CommandLine.arguments.firstIndex(of: "--agent") {
    let commands = AgentCommand.allCases.map(\.rawValue).joined(separator: "|")
    guard CommandLine.arguments.indices.contains(flag + 1),
          let command = AgentCommand(rawValue: CommandLine.arguments[flag + 1])
    else {
        FileHandle.standardError.write(Data("usage: VibeKey --agent \(commands) [claude-code|codex]\n".utf8))
        exit(2)
    }
    let app = CommandLine.arguments.indices.contains(flag + 2) ? CommandLine.arguments[flag + 2] : nil
    let rex = RexClient()
    guard rex.rexPath != nil else {
        FileHandle.standardError.write(Data("rex not found on the login-shell PATH — install Rex first\n".utf8))
        exit(1)
    }
    guard let step = AgentPicker.step(for: command, statuses: rex.statuses(), app: app) else {
        print("no agent is waiting")
        exit(0)
    }
    rex.perform(step)
    print(step)
    exit(0)
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
