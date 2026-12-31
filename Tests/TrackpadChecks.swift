import AppKit
import SwiftUI

// Deliver scroll events only to this test app, without posting to the system.
private final class FingerScroll: NSEvent {
    var target: NSWindow?
    var point: NSPoint = .zero
    var delta: CGSize = .zero
    var state: NSEvent.Phase = .began

    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { target }
    override var windowNumber: Int { MainActor.assumeIsolated { target!.windowNumber } }
    override var locationInWindow: NSPoint { point }
    override var scrollingDeltaX: CGFloat { delta.width }
    override var scrollingDeltaY: CGFloat { delta.height }
    override var phase: NSEvent.Phase { state }
    override var momentumPhase: NSEvent.Phase { [] }
    override var hasPreciseScrollingDeltas: Bool { true }
}

@MainActor func trackpadChecks() -> [String: Int] {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let model = Dashboard()
    let today = Calendar.current.startOfDay(for: Date())
    let samples = (-28...0).map { day in
        Sample(source: .codex, at: Calendar.current.date(byAdding: .day, value: day, to: today)!,
               tokens: Int64(40 + day))
    }
    model.readout = Readout(samples: samples, updated: today)
    model.panelOpened = Date()
    let host = NSHostingView(rootView: DashboardView(model: model))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    var states = [String: Int]()
    func scroll(_ dx: CGFloat, dy: CGFloat = 0, y: CGFloat = 255, phase: NSEvent.Phase = .began) {
        let event = FingerScroll()
        event.target = window
        event.point = host.convert(NSPoint(x: 224, y: y), to: nil)
        event.delta = CGSize(width: dx, height: dy)
        event.state = phase
        app.sendEvent(event)
    }
    func record(_ name: String) {
        let calendar = Calendar.current
        states[name + ".selected"] = calendar.dateComponents([.day], from: today, to: model.selected ?? today).day
        states[name + ".end"] = calendar.dateComponents([.day], from: today, to: model.days.last!.id).day
        states[name + ".tokens"] = Int(model.days.last!.count)
        states[name + ".points"] = Int((model.chart.offset * (host.bounds.width - 36) / 7).rounded())
    }

    // Move the contents right to reveal history, without clicking any date.
    scroll(12)
    record("partial")
    scroll(50, phase: .changed)
    record("older")
    scroll(420, phase: .changed)
    record("pastWeek")
    scroll(0, phase: .ended)
    scroll(85, dy: 112)
    scroll(100, y: 120)
    record("ignored")
    model.readout = Readout(samples: samples, updated: today.addingTimeInterval(1))
    record("refresh")
    scroll(-180)
    record("newer")
    model.selectDay(model.days[2].id)
    record("clicked")
    scroll(-800)
    record("panHome")
    model.selected = nil
    scroll(8000)
    record("oldest")
    model.selected = nil
    record("today")
    scroll(37)
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
    model.readout = Readout(samples: samples, updated: tomorrow)
    record("midnight")
    model.selected = nil
    model.readout = Readout(samples: samples, updated: today)
    model.panelOpened = nil
    scroll(120)
    record("closed")
    return states
}
