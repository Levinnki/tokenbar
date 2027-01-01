import AppKit
import SwiftUI
import ServiceManagement
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private let model = Dashboard()
    private let popover = NSPopover()
    private var status: NSStatusItem!
    private var timer: Timer?
    private var setupWindow: AccountSetupWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let welcome = SetupPreferences.needsWelcome(.standard)
        UNUserNotificationCenter.current().delegate = self
        if CommandLine.arguments.contains("--local-only") { model.localOnly = true }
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
        model.showAccountSetup = { [weak self] in self?.presentAccounts(fromPanel: true) }
        if CommandLine.arguments.contains("--enable-login"),
           [.notRegistered, .notFound].contains(SMAppService.mainApp.status) {
            model.launchAtLogin(true)
        }
        displayStatus()
        if welcome {
            UserDefaults.standard.set(false, forKey: SetupPreferences.key)
            presentAccounts(firstRun: true)
        } else {
            startMonitoring()
        }
    }

    private var startWithTxray: Bool {
        CommandLine.arguments.contains("--txray") || CommandLine.arguments.contains("--txray-test")
    }

    private func startMonitoring() {
        guard timer == nil else { return }
        model.refresh()
        timer = Timer.scheduledTimer(timeInterval: 60, target: self, selector: #selector(tick),
                                     userInfo: nil, repeats: true)
        timer?.tolerance = 4
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reload),
                         name: NSWorkspace.didWakeNotification, object: nil)
        if startWithTxray {
            DispatchQueue.main.async {
                self.showPanel(txray: true, test: CommandLine.arguments.contains("--txray-test"))
            }
        }
    }

    @objc private func openAccounts() {
        DispatchQueue.main.async { self.presentAccounts() }
    }

    private func presentAccounts(firstRun: Bool = false, fromPanel: Bool = false) {
        if let setupWindow { setupWindow.present(); return }
        let setup = AccountSetup(locate: { provider in
            switch provider {
            case .codex: return LunaClient.executable
            case .claude, .opencode: return ConnectionLauncher.executable(provider)
            case .agy:
                let url = agyExecutable
                return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
            }
        }, openTerminal: { await ConnectionLauncher.openPicker($0) })
        setupWindow = AccountSetupWindow(model: model, firstRun: firstRun, setup: setup) { [weak self] choice in
            guard let self else { return }
            self.setupWindow = nil
            if firstRun {
                // Closing the welcome window without choosing online access stays offline.
                self.model.localOnly = choice ?? true
                UserDefaults.standard.set(true, forKey: SetupPreferences.key)
                self.startMonitoring()
            } else if choice != nil {
                self.model.refresh(manual: true)
            }
            if fromPanel || (firstRun && choice != nil && !self.startWithTxray) {
                DispatchQueue.main.async { self.showPanel(resuming: fromPanel) }
            }
        }
        if popover.isShown { popover.performClose(nil) }
        setupWindow?.present()
    }

    func applicationWillTerminate(_ notification: Notification) { ManagedSubprocesses.shutdown() }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                             withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { showPanel() }
        return true
    }

    private func displayStatus() {
        guard let button = status.button else { return }
        let now = Date()
        let today = model.report(at: now)
        let ready = model.hasUsage
        let partial = !(model.visible?.issues.isEmpty ?? true)
        let title = ready ? (partial ? "≈" : "") + Format.token(today.total.day) : (model.loading ? "…" : "—")
        let unread = model.inbox.unread
        let indicator = unread > 0 ? "!" : (model.failedSources.isEmpty ? "" : "?")
        let windows = (model.visible?.codex ?? []).filter { $0.current(at: now) }
        let balances = windows.map { quota in
            let label = quota.windowMinutes == 300 ? "5h" : "周"
            return label + (quota.stale(at: now) ? "≈" : " ") + Format.percent(quota.remaining)
        }
        let suffix = model.showCodex && model.catalog.subscribed(.codex) ? " " + (balances.isEmpty ? "CX —" : balances.joined(separator: "  ")) : ""
        button.title = "[=]" + indicator + (model.showTotal ? " " + title : "") + suffix
        let reminder = unread > 0 ? " · " + String(unread) + " 条未读重置公告" : ""
        let mode = model.localOnly ? "\n仅本机模式" :
            (model.failedSources.isEmpty ? "" : "\n刷新失败 · " + model.failedSources)
        let resets = zip(windows, balances).map { quota, balance in
            "\nCodex " + balance + (quota.countdown(at: now).map { " · " + $0 + " 后重置" } ?? "")
        }.joined()
        let sources = model.selected == nil ? model.details : model.details(at: now)
        button.toolTip = "TokenBar · 今日 " + title + " tokens" + reminder + "\n" +
            sources.map { $0.name + "  " + Format.token($0.counts.day) }
                .joined(separator: "    ") + resets + mode
        button.setAccessibilityLabel(button.toolTip)
    }

    @objc private func tick() { model.refresh() }
    @objc func reload() { model.refresh(manual: true) }
    @objc private func toggleLocalOnly() { model.localOnly.toggle() }
    @objc private func showTxray() {
        // Let the status menu finish tracking before presenting the popover.
        DispatchQueue.main.async { self.showPanel(txray: true) }
    }
    @objc private func openTxray(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
    @objc func quit() { NSApp.terminate(nil) }

    func applicationDidResignActive(_ notification: Notification) {
        if popover.isShown { popover.performClose(nil) }
    }

    func popoverDidClose(_ notification: Notification) {
        model.panelOpened = nil
        if setupWindow == nil { model.resetNavigation() }
    }

    private func showPanel(txray: Bool = false, test: Bool = false, resuming: Bool = false) {
        if let setupWindow { setupWindow.present(); return }
        guard let button = status.button else { return }
        if !resuming {
            model.resetNavigation()
            if txray { model.openTxray(test: test) }
            model.selected = nil
        }
        model.panelOpened = Date()
        if Date().timeIntervalSince(model.readout?.updated ?? .distantPast) > 5 { model.refresh() }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc func toggle() {
        if let setupWindow { setupWindow.present(); return }
        if NSApp.currentEvent?.type == .rightMouseUp, let button = status.button {
            popover.performClose(nil)
            let menu = NSMenu()
            menu.addItem(withTitle: "刷新用量", action: #selector(reload), keyEquivalent: "r").target = self
            menu.addItem(withTitle: "账号与权限…", action: #selector(openAccounts), keyEquivalent: "").target = self
            let local = menu.addItem(withTitle: "仅本机模式", action: #selector(toggleLocalOnly), keyEquivalent: "")
            local.target = self
            local.state = model.localOnly ? .on : .off
            menu.addItem(.separator())
            menu.addItem(withTitle: "Txray · 协议、配置与测试…", action: #selector(showTxray), keyEquivalent: "").target = self
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.txray.macos") {
                let item = menu.addItem(withTitle: "打开 Txray 控制中心…", action: #selector(openTxray(_:)), keyEquivalent: "")
                item.representedObject = url
                item.target = self
            }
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
    if model.catalog.subscribed(.agy), CommandLine.arguments.contains("--live-quota") && !CommandLine.arguments.contains("--local-only") {
        model.weekly = try requestAgyQuotas()
    }
    if CommandLine.arguments.contains("--report") {
        struct Details: Encodable {
            let at: Date
            let report: Report
            let services: [ServiceUsage]
            let models: [ModelUsage]
            let limits: [Quota]
            let warnings: [String]
            let announcements: [ResetNotice]
        }
        let limits = (model.catalog.subscribed(.agy) ? model.weekly : []) + (model.visible?.codex ?? [])
        let details = Details(at: data.updated, report: model.summary, services: model.details,
                              models: ServiceUsage.modelTotals(model.details), limits: limits,
                              warnings: model.visible?.issues ?? [], announcements: model.inbox.items.map(\.notice))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        print(String(decoding: try encoder.encode(details), as: UTF8.self))
    }
    #if DEBUG
    if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 1 {
        for mode in ["main", "history", "settings", "dark", "inbox", "offline"] {
            model.resetNavigation()
            if mode == "settings" { model.open(.preferences) }
            else if mode == "inbox" { model.open(.inbox) }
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

@main enum TokenBar {
    @MainActor static func main() {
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
            if CommandLine.arguments.contains("--enable-luna") {
                UserDefaults.standard.set(true, forKey: "lunaEnabled")
            }
            let delegate = AppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
