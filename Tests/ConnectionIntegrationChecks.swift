import AppKit
import SwiftUI

@main enum ConnectionIntegrationChecks {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        if args[1] == "motion" {
            checkMotion()
            return
        }
        let home = URL(fileURLWithPath: args[1])
        let url = ConnectionLauncher.executable(.opencode, home: home, bins: [],
                                                applications: home.appendingPathComponent("Applications"))!
        let command = try ConnectionLauncher.prepareCommand(url, temporaryDirectory: home)
        print(command.path)
    }

    /// Inspect offscreen frames, without taking a screenshot or posting events.
    @MainActor private static func checkMotion() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let model = Dashboard()
        precondition(model.localOnly)
        model.readout = Readout(samples: [Sample(source: .claude, at: Date(), tokens: 12)])
        model.panelOpened = Date()
        let host = NSHostingView(rootView: DashboardView(model: model))
        let window = NSWindow(contentRect: NSRect(x: -5000, y: 30, width: 454, height: 632),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        func animatedView(in view: NSView) -> NSView? {
            if String(describing: type(of: view)) == "FlightLayer" { return view }
            for child in view.subviews {
                if let match = animatedView(in: child) { return match }
            }
            return nil
        }
        func frame() -> Data? {
            guard let image = animatedView(in: host)?.layer?.sublayers?.first?.contents else { return nil }
            return (image as! CGImage).dataProvider?.data as Data?
        }
        func waitFor(_ check: () -> Bool) {
            for _ in 0..<80 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
                if check() { return }
            }
            fatalError("Unexpected ASCII animation state")
        }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            precondition(animatedView(in: host) == nil)
            return
        }
        waitFor { frame() != nil }
        let original = frame()!
        waitFor { frame().map { $0 != original } ?? false }
        model.panelOpened = nil
        waitFor { animatedView(in: host) == nil }
        model.panelOpened = Date()
        waitFor { frame() != nil }
        model.open(.preferences)
        waitFor { animatedView(in: host) == nil }
    }
}
