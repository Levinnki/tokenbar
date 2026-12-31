import Foundation
import Combine

@main
struct ChartChecks {
    @MainActor static func main() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))!
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: today)!
        }

        let updated = today.addingTimeInterval(60)
        var samples = (-9...0).map { offset in
            Sample(source: .codex, at: day(offset), tokens: Int64(10 + offset))
        }
        samples.append(Sample(source: .agy, at: today.addingTimeInterval(-1), tokens: 20))
        samples.append(Sample(source: .agy, at: updated, tokens: 30))
        samples.append(Sample(source: .agy, at: updated.addingTimeInterval(1), tokens: 500))

        let dashboard = Dashboard()
        dashboard.readout = Readout(samples: samples, updated: updated)
        var snapshots: [String: Any] = [:]
        @MainActor func capture(_ name: String) {
            let at = dashboard.asOf
            snapshots[name] = [
                "bars": dashboard.days.map { [Format.date($0.id, "yyyy-MM-dd HH:mm:ss"), $0.count] as [Any] },
                "date": Format.date(at, "yyyy-MM-dd"),
                "total": dashboard.report(at: at).total.day,
                "live": dashboard.selected == nil && at == dashboard.readout?.updated
            ] as [String: Any]
        }

        capture("initial")
        dashboard.selected = day(-1)
        capture("yesterday")
        dashboard.step(-1)
        capture("october")
        dashboard.step(1)
        capture("november")
        dashboard.step(1)
        capture("today")
        dashboard.step(-6)
        capture("leftEdge")
        dashboard.step(-1)
        capture("back")
        dashboard.step(-1)
        capture("older")
        dashboard.step(6)
        capture("rightEdge")
        dashboard.step(1)
        capture("forward")
        dashboard.step(1)
        capture("restored")
        dashboard.step(-8)
        dashboard.selected = nil
        capture("cleared")
        dashboard.step(1)
        capture("future")
        // The pointer can emit many events while crossing a single bar.
        var changes = 0
        let observation = dashboard.$selected.dropFirst().sink { _ in changes += 1 }
        dashboard.selectDay(day(-6))
        dashboard.selectDay(day(-6).addingTimeInterval(100))
        dashboard.selectDay(day(-6))
        observation.cancel()
        snapshots["selectionChanges"] = changes
        dashboard.readout = Readout(samples: samples, updated: day(1))
        capture("midnight")
        dashboard.selectDay(day(1))
        capture("newToday")

        // In São Paulo, 2018-11-04 started at 01:00, but the next day started at 00:00.
        let fourth = calendar.date(from: DateComponents(year: 2018, month: 11, day: 4, hour: 1))!
        let fifth = calendar.date(from: DateComponents(year: 2018, month: 11, day: 5))!
        let tenth = calendar.date(from: DateComponents(year: 2018, month: 11, day: 10))!
        dashboard.readout = Readout(samples: [
            Sample(source: .agy, at: fourth, tokens: 7),
            Sample(source: .agy, at: fifth.addingTimeInterval(-1), tokens: 2),
            Sample(source: .agy, at: fifth, tokens: 12)
        ], updated: tenth)
        dashboard.step(-6)
        capture("shortDay")
        dashboard.step(1)
        capture("afterShortDay")
        snapshots["touch"] = trackpadChecks()
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: snapshots))
    }
}
