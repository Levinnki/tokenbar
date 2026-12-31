import Foundation

@main enum ServiceChecks {
    @MainActor static func main() throws {
        let date = ISO8601DateFormatter()
        let now = date.date(from: "2027-01-01T00:30:00+08:00")!
        let yesterday = now.addingTimeInterval(-3600)
        let home = URL(fileURLWithPath: CommandLine.arguments[1])
        let large = MeterReader(home: home.appendingPathComponent("more")).scan()
        precondition(large.samples.count == 7 && large.issues.isEmpty)
        precondition(large.samples.contains { $0.modelID == "large-context" && $0.providerID == "lab" && $0.tokens == 10 })
        precondition(large.samples.contains { $0.modelID == "claude" && $0.tokens == 19 })
        let deltas = large.samples.filter { $0.source == .codex && $0.providerID == nil }
        precondition(deltas.map(\.tokens).sorted() == [2, 17])
        let fallback = large.samples.filter { $0.source == .opencode }
        precondition(fallback.count == 3 && fallback.allSatisfy { $0.modelID == "fallback" && $0.providerID == nil })
        let broken = MeterReader(home: home.appendingPathComponent("broken")).scan()
        precondition(broken.samples.isEmpty && broken.issues.count == 1)
        var data = MeterReader(home: home).scan()
        precondition(data.samples.count == 2)
        precondition(Set(data.samples.compactMap(\.modelID)) == ["gemini-test", "agy-4821"])
        precondition(data.samples.first(where: { $0.tokens == 7 })?.estimated == true)

        let gateway = ServiceID(driver: .opencode, providerID: "lab")
        let codex = ServiceID(driver: .codex, providerID: "lab")
        let suite = "local.tokenbar.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(37.5, forKey: "budget")
        defaults.set(7.5, forKey: "price")
        let model = Dashboard(serviceDefaults: defaults)
        let legacy = model.catalog[.volcano].plan
        precondition(legacy?.monthly == 37.5 && legacy?.price == 7.5)
        precondition(ServiceID.custom(driver: .opencode, text: " lab ") == gateway)
        for invalid in ["", " ", "https://x.invalid", "a\nb", "sk-test-key"] {
            precondition(ServiceID.custom(driver: .opencode, text: invalid) == nil)
        }

        data.samples += [
            Sample(source: .claude, at: now, tokens: 10, modelID: "claude-sonnet"),
            Sample(source: .codex, at: now, tokens: 20, modelID: "gpt-6"),
            Sample(source: .codex, at: now, tokens: 30, providerID: "lab", modelID: "gpt-6"),
            Sample(source: .opencode, at: now, tokens: 40, providerID: "lab", modelID: "gpt-6"),
            Sample(source: .opencode, at: yesterday, tokens: 50, providerID: "lab", modelID: "other"),
            Sample(source: .opencode, at: now, tokens: 60, providerID: "lab"),
            Sample(source: .volcano, at: now, tokens: 70, providerID: "volcengine", modelID: "deepseek"),
            Sample(source: .claude, at: now.addingTimeInterval(1), tokens: 1000, modelID: "future")
        ]
        data.updated = now
        data.failures = [:]
        data.missing = []
        model.readout = data
        precondition(model.summary.total.day == 247 && model.days.last?.count == 247)
        precondition(model.summary.monthTokensLeft == 500_000_000 - 70)
        let entries = model.details
        let totals = ServiceUsage.modelTotals(entries)
        precondition(totals.first { $0.modelID == "gpt-6" }?.counts.day == 90)
        precondition(totals.reduce(Int64(0)) { $0 + $1.counts.day } == 247)
        let lab = entries.first { $0.id == gateway }!
        precondition(lab.counts.day == 100 && lab.counts.week == 150 && lab.counts.month == 100)
        precondition(lab.models.count == 3 && lab.models.contains { $0.modelID == nil && $0.counts.day == 60 })
        precondition(entries.first { $0.id == codex }?.counts.month == 30)
        precondition(entries.first { $0.id == .agy }?.estimated == true)
        precondition(entries.first { $0.id == .claude }?.models.count == 1)
        precondition(entries.flatMap(\.models).reduce(Int64(0)) { $0 + $1.counts.day } == 247)

        var setting = model.catalog[gateway]
        setting.name = "实验网关"
        setting.plan = ServicePlan(monthly: 15, price: 15)
        model.saveService(setting)
        precondition(model.details.first { $0.id == gateway }?.balance?.tokensLeft == 99_999_900)
        precondition(model.summary.monthTokensLeft == 500_000_000 - 70)
        model.selectDay(yesterday)
        precondition(model.summary.total.day == 50)
        precondition(model.details.first { $0.id == gateway }?.models.map(\.modelID) == ["other"])
        setting.enabled = false
        model.saveService(setting)
        precondition(model.summary.total.day == 0)
        precondition(model.days.dropLast().last?.count == 0)
        model.selected = nil
        precondition(model.summary.total.day == 147 && model.days.last?.count == 147)
        precondition(!model.details.contains { $0.id == gateway })
        let second = Dashboard(serviceDefaults: defaults)
        second.readout = data
        precondition(second.catalog[gateway].name == "实验网关" && !second.catalog[gateway].enabled)
        precondition(second.summary.total.day == 147 && second.summary.codex.day == 50)
        second.resetService(gateway)
        precondition(second.summary.total.day == 247 && second.catalog[gateway].plan == nil)
        for service in second.services { second.toggleService(service.id) }
        precondition(second.summary.total.day == 0 && second.details.isEmpty && second.days.last?.count == 0)
        let fresh = UsageService(id: ServiceID(driver: .opencode, providerID: "unseen"))
        second.saveService(fresh)
        precondition(second.services.contains(fresh) && !second.hasUsage)
        data.samples.append(Sample(source: .opencode, at: now, tokens: 9, providerID: "unseen", modelID: "new"))
        second.readout = data
        precondition(second.details.first?.models.first?.modelID == "new" && second.days.last?.count == 9)
        second.resetService(fresh.id)
        precondition(second.summary.total.day == 9 && !second.catalog.configured(fresh.id))
        second.toggleService(.volcano)
        precondition(second.summary.monthTokensLeft == 500_000_000 - 70)

        let overflow = Readout(samples: [
            Sample(source: .claude, at: now, tokens: .max, modelID: "shared"),
            Sample(source: .claude, at: now, tokens: 1, modelID: "shared"),
            Sample(source: .codex, at: now, tokens: 1, modelID: "shared")
        ], updated: now)
        model.readout = overflow
        precondition(model.summary.claude.day == .max && model.summary.total.day == .max)
        precondition(model.days.last?.count == .max)
        precondition(ServiceUsage.modelTotals(model.details).first?.counts.month == .max)
    }
}
