import AppKit
import SwiftUI
import ServiceManagement

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = Dashboard()
    private let popover = NSPopover()
    private var status: NSStatusItem!
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            button.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let host = NSHostingController(rootView: DashboardView(model: model))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        model.updateStatus = { [weak self] in self?.displayStatus() }
        if CommandLine.arguments.contains("--enable-login"),
           [.notRegistered, .notFound].contains(SMAppService.mainApp.status) {
            model.launchAtLogin(true)
        }
        displayStatus()
        model.refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.model.refresh() }
        }
        timer?.tolerance = 4
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reload),
                         name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { showPanel() }
        return true
    }

    private func displayStatus() {
        guard let button = status.button else { return }
        let today = model.report(at: Date())
        let ready = model.readout.map { $0.missing.count < 3 } ?? false
        let partial = !(model.readout?.issues.isEmpty ?? true)
        let title = ready ? (partial ? "≈" : "") + Format.token(today.total.day) : (model.loading ? "…" : "—")
        let unread = model.inbox.unread
        let alert = model.offline || unread > 0
        let total = model.showTotal && !model.offline ? " " + title : ""
        button.title = "[=]" + (alert ? "!" : "") + total
        if model.offline {
            button.toolTip = "TokenBar · 网络连接失败，点击重新连接"
        } else {
            let reminder = unread > 0 ? " · " + String(unread) + " 条未读重置公告" : ""
            button.toolTip = "TokenBar · 今日 " + title + " tokens" + reminder + "\n" +
                Source.allCases.map { $0.title + "  " + (model.readout?.missing.contains($0) == false ? Format.token(today.counts($0).day) : "—") }
                    .joined(separator: "    ")
        }
        button.setAccessibilityLabel(button.toolTip)
    }

    @objc func reload() { model.refresh(manual: true) }
    @objc func quit() { NSApp.terminate(nil) }

    func applicationDidResignActive(_ notification: Notification) {
        if popover.isShown { popover.performClose(nil) }
    }

    func popoverDidClose(_ notification: Notification) {
        model.panelOpened = nil
        model.page = .usage
    }

    private func showPanel() {
        guard let button = status.button else { return }
        model.page = .usage
        model.selected = nil
        model.panelOpened = Date()
        if Date().timeIntervalSince(model.readout?.updated ?? .distantPast) > 5 { model.refresh() }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp, let button = status.button {
            popover.performClose(nil)
            let menu = NSMenu()
            menu.addItem(withTitle: "刷新用量", action: #selector(reload), keyEquivalent: "r").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出 TokenBar", action: #selector(quit), keyEquivalent: "q").target = self
            status.menu = menu
            button.performClick(nil)
            status.menu = nil
        } else if popover.isShown { popover.performClose(nil) }
        else { showPanel() }
    }
}

@MainActor func diagnostics() throws {
    let model = Dashboard()
    let data = MeterReader().scan()
    model.readout = data
    if CommandLine.arguments.contains("--live-quota") { model.weekly = try requestAgyQuotas() }
    if CommandLine.arguments.contains("--report") {
        struct Details: Encodable {
            let at: Date
            let report: Report
            let limits: [Quota]
            let warnings: [String]
            let announcements: [ResetNotice]
        }
        let details = Details(at: data.updated, report: model.report(at: data.updated),
                              limits: (model.weekly + [data.codex].compactMap { $0 }), warnings: data.issues, announcements: model.inbox.items.map(\.notice))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        print(String(decoding: try encoder.encode(details), as: UTF8.self))
    }
    #if DEBUG
    if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 1 {
        for mode in ["main", "history", "settings", "dark", "inbox", "offline"] {
            model.page = mode == "settings" ? .preferences : (mode == "inbox" ? .inbox : .usage)
            if mode == "offline" {
                for _ in 0..<3 { model.connection.record("Tibo", success: false) }
            }
            model.selected = mode == "history" ? Date().addingTimeInterval(-86400) : nil
            let content = DashboardView(model: model).environment(\.colorScheme, mode == "dark" ? .dark : .light)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            guard let cg = renderer.cgImage else { continue }
            let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
            try png?.write(to: URL(fileURLWithPath: CommandLine.arguments[i+1] + "-" + mode + ".png"))
        }
    }
    #endif
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    if CommandLine.arguments.contains("--login-status") {
        let status = SMAppService.mainApp.status
        print(status == .enabled ? "enabled" : (status == .requiresApproval ? "requiresApproval" : "not enabled (\(status.rawValue))"))
        exit(status == .enabled ? 0 : 1)
    }
    if CommandLine.arguments.contains("--report") || CommandLine.arguments.contains("--render") {
        do { try diagnostics() } catch { fputs("TokenBar diagnostics failed: \(error)\n", stderr); exit(1) }
    } else {
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != getpid() }) {
            other.activate()
            exit(0)
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
