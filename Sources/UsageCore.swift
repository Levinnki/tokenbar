import Foundation

enum Source: String, Codable, CaseIterable { case agy, codex, volcano }

struct Sample: Codable {
    let source: Source
    let at: Date
    let tokens: Int64
}

struct Counts: Codable {
    var day: Int64 = 0
    var week: Int64 = 0
    var month: Int64 = 0
}

struct Report: Codable {
    var agy = Counts()
    var codex = Counts()
    var volcano = Counts()
    var monthBudget: Double = 0
    var monthSpent: Double = 0
    var monthLeft: Double = 0
    var monthTokensLeft: Int64 = 0
}

func summarize(_ samples: [Sample], now: Date, timeZone: TimeZone,
               monthlyYuan: Double = 3000, pricePerYi: Double = 15) -> Report {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    calendar.firstWeekday = 2

    let todayStart = calendar.startOfDay(for: now)
    let weekday = calendar.component(.weekday, from: now)
    let daysSinceMonday = (weekday - 2 + 7) % 7
    let weekStart = calendar.startOfDay(for: calendar.date(
        byAdding: .day, value: -daysSinceMonday, to: todayStart)!)
    let monthParts = calendar.dateComponents([.year, .month], from: now)
    let monthStart = calendar.startOfDay(for: calendar.date(from: DateComponents(
        calendar: calendar, timeZone: timeZone,
        year: monthParts.year, month: monthParts.month, day: 1))!)

    var report = Report()
    for sample in samples {
        if sample.tokens < 0 || sample.at > now {
            continue
        }
        let inDay = sample.at >= todayStart
        let inWeek = sample.at >= weekStart
        let inMonth = sample.at >= monthStart
        switch sample.source {
        case .agy:
            if inDay { report.agy.day += sample.tokens }
            if inWeek { report.agy.week += sample.tokens }
            if inMonth { report.agy.month += sample.tokens }
        case .codex:
            if inDay { report.codex.day += sample.tokens }
            if inWeek { report.codex.week += sample.tokens }
            if inMonth { report.codex.month += sample.tokens }
        case .volcano:
            if inDay { report.volcano.day += sample.tokens }
            if inWeek { report.volcano.week += sample.tokens }
            if inMonth { report.volcano.month += sample.tokens }
        }
    }

    report.monthBudget = monthlyYuan
    report.monthSpent = Double(report.volcano.month) / 100_000_000 * pricePerYi
    report.monthLeft = max(0, monthlyYuan - report.monthSpent)
    // Subtract whole tokens directly so the last token isn't lost to
    // rounding when converting a very small remaining balance back to tokens.
    if pricePerYi > 0, monthlyYuan > 0 {
        let capacity = monthlyYuan * 100_000_000 / pricePerYi
        if let tokens = Int64(exactly: capacity.rounded(.down)) {
            report.monthTokensLeft = max(0, tokens - report.volcano.month)
        }
    }
    return report
}
