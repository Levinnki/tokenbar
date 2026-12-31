import Foundation
import Combine

/// The horizontal offset is measured in column widths back from today. Only the
/// chart observes it, so a pixel of scrolling never rebuilds the usage report.
@MainActor final class ChartViewport: ObservableObject {
    @Published private(set) var offset: CGFloat = 0
    @Published private(set) var strip: [DayPoint] = []
    private var calendar = Calendar(identifier: .gregorian)
    private var today = Date()
    private var totals: [Date: Int64] = [:]
    private var limit: CGFloat = 7

    private func date(_ daysAgo: Int) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: -daysAgo, to: today)!)
    }

    private func age(_ day: Date) -> CGFloat {
        // Day ordinals also cover a midnight skipped by a daylight saving transition.
        CGFloat(calendar.ordinality(of: .day, in: .era, for: today)! -
                calendar.ordinality(of: .day, in: .era, for: day)!)
    }

    func update(_ readout: Readout?, selected: Date?) {
        calendar.timeZone = .current
        let previous = today
        let preserve = !strip.isEmpty && (offset > 0 || selected != nil)
        let cutoff = readout?.updated ?? Date()
        today = calendar.startOfDay(for: cutoff)

        // Build once per data refresh. Consecutive records commonly share a
        // local day, so only look up its boundaries again when leaving it.
        totals.removeAll(keepingCapacity: true)
        var start = Date.distantPast
        var end = start
        for sample in readout?.samples ?? [] where sample.at <= cutoff && sample.tokens > 0 {
            if sample.at < start || sample.at >= end {
                guard let interval = calendar.dateInterval(of: .day, for: sample.at) else { continue }
                start = interval.start
                end = interval.end
            }
            totals[start] = saturatingAdd(totals[start] ?? 0, sample.tokens)
        }
        let oldest = totals.keys.min() ?? today
        // Even a fresh install has a previous week to pan into.
        limit = max(7, age(oldest) - 6)
        if let selected { limit = max(limit, age(selected) - 6) }
        let next = preserve ? max(0, offset + age(previous)) : 0
        offset = min(next, limit)
        rebuild()
    }

    func reveal(_ selection: Date?) {
        guard let selection else { move(to: 0); return }
        let day = max(0, age(selection))
        limit = max(limit, day - 6)
        move(to: min(day, max(day - 6, offset)))
    }

    func move(to value: CGFloat) {
        let next = min(limit, max(0, value))
        guard next != offset else { return }
        let changedDay = Int(next) != Int(offset)
        offset = next
        if changedDay { rebuild() }
    }

    private func rebuild() {
        // Seven complete columns plus the one entering from the left.
        let end = Int(offset)
        strip = (0...7).map { index in
            let day = date(end + 7 - index)
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let sameMonth = calendar.isDate(day, equalTo: today, toGranularity: .month)
            let label = sameMonth ? String(format: "%02d", parts.day!) :
                String(format: "%02d/%02d", parts.month!, parts.day!)
            let count = totals[day] ?? 0
            let tooltip = "\(parts.year!)年\(parts.month!)月\(parts.day!)日 · \(count.formatted()) tokens"
            return DayPoint(id: day, count: count, label: label, tooltip: tooltip)
        }
    }
}
