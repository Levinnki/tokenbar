import Foundation

@main enum BillingChecks {
    @MainActor static func main() throws {
        let suite = "local.tokenbar.billing." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Dashboard(serviceDefaults: defaults)
        let now = Date(timeIntervalSince1970: 1_806_000_000)
        let data = Data(#"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.5},{"window":"weekly","remaining_fraction":0.45},{"window":"monthly","remaining_fraction":0.1}]},{"name":"Claude","buckets":[{"window":"weekly","remaining_fraction":0.71}]}]}}}"#.utf8)
        let quotas = try agyQuotas(data, checked: now, includeFiveHour: true)
        precondition(quotas.map(\.remaining) == [0.45, 0.5, 0.71])
        precondition(quotas.map(\.windowMinutes) == [10080, 300, 10080])
        precondition(!quotas[1].current(at: now.addingTimeInterval(18001)))
        // Expiration, zero remaining, and missing data have distinct UI states.
        let zero = Quota(name: "Codex", remaining: 0, reset: now.addingTimeInterval(1),
                         checked: now, windowMinutes: 300)
        precondition(zero.remainingForMeter(at: now) == 0)
        precondition(zero.remainingForMeter(at: now.addingTimeInterval(1)) == nil)
        var custom = UsageService(id: ServiceID(driver: .opencode, providerID: "staging"))
        custom.billing = .subscription
        let gateway = UsageService(id: .volcano)
        let samples = [Sample(source: .volcano, at: now, tokens: .max, modelID: "test1"),
                       Sample(source: .volcano, at: now, tokens: .max, modelID: "test2")]
        let services = [custom, UsageService(id: .claude), gateway, UsageService(id: .agy)]
        let details = ServiceUsage.group(samples, services: services, known: [.claude, .volcano],
                                         now: now, timeZone: .current)
        let groups = HomeMeters.groups(services: services, details: details, configured: [custom.id],
                                       codex: [zero], weekly: quotas, usingCachedAGY: true)
        precondition(groups.count == 4)
        precondition(groups[0].subscriptionPlaceholder == "暂无数据")
        precondition(groups[1].subscriptionPlaceholder == "暂无额度快照")
        precondition(groups[2].remainingFraction == 0 && groups[2].models.map(\.share) == [0.5, 0.5])
        precondition(groups[3].subscriptionPlaceholder == nil && groups[3].quotas.count == 3)
        let agyService = UsageService(id: .agy)
        let local = ServiceUsage.group([], services: [agyService], known: [.agy], now: now, timeZone: .current)
        let offline = HomeMeters.groups(services: [agyService], details: local, configured: [],
                                        codex: [], weekly: [], usingCachedAGY: true)
        precondition(!offline[0].usingCachedAGY && offline[0].subscriptionPlaceholder == "暂无额度快照")
        let q = Quota(name: "Codex", remaining: 0.9, reset: now.addingTimeInterval(90), checked: now, windowMinutes: 300)
        model.readout = Readout(samples: [Sample(source: .volcano, at: now, tokens: 71, modelID: "ds-volc-test"),
                                          Sample(source: .codex, at: now, tokens: 29, modelID: "gpt-6")],
                                codex: [q], updated: now)
        var volcano = model.catalog[.volcano]
        precondition(volcano.resolvedBilling == .tokens && model.summary.monthTokensLeft == 19_999_999_929)
        volcano.billing = .subscription
        model.saveService(volcano)
        precondition(model.summary.monthTokensLeft == 0 && model.summary.total.month == 100)
        precondition(model.details.first(where: { $0.id == .volcano })?.balance == nil)
        var codex = model.catalog[.codex]
        codex.billing = .tokens
        model.saveService(codex)
        precondition(model.visible?.codex.isEmpty == true)
        precondition(model.summary.total.month == 100 && model.details.count == 2)
        let second = Dashboard(serviceDefaults: defaults)
        second.readout = model.readout
        precondition(second.catalog[.volcano].resolvedBilling == .subscription && second.catalog[.codex].resolvedBilling == .tokens)
        precondition(second.catalog[.volcano].plan != nil && second.visible?.codex.isEmpty == true)
        volcano.billing = .tokens
        second.saveService(volcano)
        second.resetService(.codex)
        precondition(second.summary.monthTokensLeft == 19_999_999_929 && second.visible?.codex.count == 1)
    }
}
