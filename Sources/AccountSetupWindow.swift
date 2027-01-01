import AppKit
import SwiftUI
import ServiceManagement

/// A real window stays available when focus moves to the provider's browser.
@MainActor final class AccountSetupWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: Dashboard
    private let setup: AccountSetup
    private var completed: Bool?
    private let onClose: (Bool?) -> Void

    init(model: Dashboard, firstRun: Bool, setup: AccountSetup, onClose: @escaping (Bool?) -> Void) {
        self.model = model
        self.setup = setup
        self.onClose = onClose
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        let view = AccountSetupView(model: model, setup: setup, firstRun: firstRun) { [weak self] localOnly in
            self?.completed = localOnly
            self?.window.close()
        }
        window.title = firstRun ? "设置 TokenBar" : "TokenBar · 账号与权限"
        window.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize, .minSize]
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        window.center()
        window.delegate = self
        setup.check(localOnly: model.localOnly)
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.service = SMAppService.mainApp.status
        setup.returnedFromTerminal()
    }

    func windowWillClose(_ notification: Notification) {
        setup.stop()
        onClose(completed)
    }
}
