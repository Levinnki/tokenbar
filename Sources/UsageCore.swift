import Foundation

enum Source: String, Codable, CaseIterable { case agy, codex, volcano, claude, opencode }

struct Sample: Codable {
    let source: Source
    let at: Date
    let tokens: Int64
    var providerID: String?
    var modelID: String?
    var estimated: Bool?
}

func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
    let (sum, overflow) = lhs.addingReportingOverflow(rhs)
    if overflow { return rhs > 0 ? Int64.max : Int64.min }
    return sum
}

struct Counts: Codable {
    var day: Int64 = 0
    var week: Int64 = 0
    var month: Int64 = 0

    mutating func add(_ value: Counts) {
        day = saturatingAdd(day, value.day)
        week = saturatingAdd(week, value.week)
        month = saturatingAdd(month, value.month)
    }
}

struct Report: Codable {
    var agy = Counts()
    var codex = Counts()
    var volcano = Counts()
    var claude = Counts()
    var opencode = Counts()
    var monthBudget: Double = 0
    var monthSpent: Double = 0
    var monthLeft: Double = 0
    var monthTokensLeft: Int64 = 0

    var total: Counts {
        var result = Counts()
        for counts in [agy, codex, volcano, claude, opencode] { result.add(counts) }
        return result
    }
}

/// Both per-model totals and the legacy CLI report use identical boundaries.
struct UsagePeriod {
    let now: Date
    let day: Date
    let week: Date
    let month: Date

    init(now: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        self.now = now
        day = calendar.startOfDay(for: now)
        let elapsed = (calendar.component(.weekday, from: now) - 2 + 7) % 7
        week = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -elapsed, to: day)!)
        month = calendar.dateInterval(of: .month, for: now)!.start
    }

    func counts(_ sample: Sample) -> Counts? {
        guard sample.tokens > 0, sample.at <= now, sample.at >= min(week, month) else { return nil }
        return Counts(day: sample.at >= day ? sample.tokens : 0,
                      week: sample.at >= week ? sample.tokens : 0,
                      month: sample.at >= month ? sample.tokens : 0)
    }
}

struct MonthBalance: Encodable {
    let spent: Double
    let left: Double
    let tokensLeft: Int64

    init(tokens: Int64, monthlyYuan: Double, pricePerYi: Double) {
        spent = Double(tokens) / 100_000_000 * pricePerYi
        left = max(0, monthlyYuan - spent)
        // Subtract whole tokens to avoid a rounding loss near the last token.
        let capacity = pricePerYi > 0 && monthlyYuan > 0 ? monthlyYuan * 100_000_000 / pricePerYi : 0
        tokensLeft = max(0, (Int64(exactly: capacity.rounded(.down)) ?? 0) - tokens)
    }
}

func summarize(_ samples: [Sample], now: Date, timeZone: TimeZone,
               monthlyYuan: Double = 3000, pricePerYi: Double = 15) -> Report {
    let period = UsagePeriod(now: now, timeZone: timeZone)
    var report = Report()
    for sample in samples {
        guard let counts = period.counts(sample) else { continue }
        switch sample.source {
        case .agy: report.agy.add(counts)
        case .codex: report.codex.add(counts)
        case .volcano: report.volcano.add(counts)
        case .claude: report.claude.add(counts)
        case .opencode: report.opencode.add(counts)
        }
    }

    let balance = MonthBalance(tokens: report.volcano.month, monthlyYuan: monthlyYuan, pricePerYi: pricePerYi)
    report.monthBudget = monthlyYuan
    report.monthSpent = balance.spent
    report.monthLeft = balance.left
    report.monthTokensLeft = balance.tokensLeft
    return report
}
