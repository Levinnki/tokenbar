import Foundation

@main enum HomeMetersChecks {
    static let now = ISO8601DateFormatter().date(from: "2027-01-02T12:00:00Z")!
    static let lab = ServiceID(driver: .codex, providerID: "lab")
    static let other = ServiceID(driver: .opencode, providerID: "lab")
    static let free = ServiceID(driver: .opencode, providerID: "openai")
    static let plan = ServicePlan(monthly: 10, price: 10)

    static func service(_ id: ServiceID, _ budget: ServicePlan? = nil) -> UsageService {
        var s = UsageService(id: id)
        s.name = "同名"
        s.plan = budget
        return s
    }

    static func project(_ services: [UsageService], _ samples: [Sample] = [],
                        configured: Set<ServiceID> = [], at date: Date = now,
                        codex: [Quota] = [], weekly: [Quota] = [], cached: Bool = false) -> [[String: Any]] {
        // Keep details independent of the current switches and service order.
        let details = ServiceUsage.group(samples, services: services.reversed().map {
            var copy = $0
            copy.enabled = true
            return copy
        }, known: Set(samples.map(\.serviceID)), now: date, timeZone: TimeZone(secondsFromGMT: 0)!)
        #if EMPTY_HOME_METERS
        return []
        #else
        let groups = HomeMeters.groups(services: services, details: details, configured: configured,
                                       codex: codex, weekly: weekly, usingCachedAGY: cached)
        return groups.map { group in
            let models: [[String: Any]] = group.models.map { row in
                ["id": row.modelID ?? "<unknown>", "tokens": row.tokens,
                 "estimated": row.estimated, "share": row.share]
            }
            let quotas: [[String: Any]] = group.quotas.map { q in
                ["name": q.name, "remaining": q.remaining, "window": q.windowTitle,
                 "current": q.current(at: now), "old": q.stale(at: now),
                 "countdown": q.countdown(at: now) ?? "-"]
            }
            var result: [String: Any] = ["id": group.service.id.keyLabel,
                "billing": group.service.resolvedBilling.rawValue, "models": models,
                "quotas": quotas, "cached": group.usingCachedAGY]
            if let balance = group.balance {
                result["tokensLeft"] = balance.tokensLeft
                result["left"] = balance.left
                result["price"] = group.service.plan?.price
                result["fraction"] = group.remainingFraction
            }
            return result
        }
        #endif
    }

    static func main() throws {
        let legacy = #"[{"id":{"driver":"codex","providerID":"openai"},"name":"legacy","enabled":true},{"id":{"driver":"codex","providerID":"lab"},"name":"lab","enabled":true,"plan":{"monthly":10,"price":10},"billing":"subscription"},{"id":{"driver":"agy","providerID":"antigravity"},"name":"agy","enabled":true,"billing":"tokens"}]"#
        let saved = try JSONDecoder().decode([UsageService].self, from: Data(legacy.utf8))
        let roundTrip = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved))
        var output: [String: Any] = ["saved": roundTrip]
        #if !EMPTY_HOME_METERS
        let defaults = [ServiceID.codex, .agy, .claude, .volcano, lab, other, free].map { service($0) }
        output["modes"] = (defaults + [service(.claude, plan)] + saved).map { $0.resolvedBilling.rawValue }
        #endif

        let gateways = [service(lab, plan), service(other, ServicePlan(monthly: 40, price: 20)), service(free)]
        let samples = [
            Sample(source: .codex, at: now, tokens: 15_000_000, providerID: "lab", modelID: "shared"),
            Sample(source: .codex, at: now.addingTimeInterval(-86400), tokens: 5_000_000,
                   providerID: "lab", estimated: true),
            Sample(source: .opencode, at: now, tokens: 50_000_000, providerID: "lab", modelID: "shared"),
            Sample(source: .opencode, at: now, tokens: 42, providerID: "openai", modelID: "shared"),
            Sample(source: .codex, at: now.addingTimeInterval(-172800), tokens: 999,
                   providerID: "lab", modelID: "December"),
            Sample(source: .codex, at: now.addingTimeInterval(1), tokens: 999,
                   providerID: "lab", modelID: "future")
        ]
        output["gateways"] = project(gateways, samples)
        output["history"] = project(gateways, samples, at: now.addingTimeInterval(-86400))
        output["weekOnly"] = project([gateways[0]], [samples[4]])
        var off = gateways[0]
        off.enabled = false
        output["disabled"] = project([off, gateways[1]], samples, configured: [lab])
        output["manual"] = project(gateways + [service(.volcano)], configured: [lab, .volcano])
        output["removed"] = project(gateways)

        let week = Quota(name: "week", remaining: 0.6, reset: now.addingTimeInterval(7200),
                         checked: now.addingTimeInterval(-4000), windowMinutes: 10080)
        let short = Quota(name: "short", remaining: 0.4, reset: now,
                          checked: now.addingTimeInterval(-600), windowMinutes: 300)
        let weekly = (1...4).map { Quota(name: "AGY-\($0)", remaining: Double($0)/10,
                                         reset: nil, checked: now) }
        var official = [service(.agy), service(.codex)]
        output["snapshots"] = project(official, at: now.addingTimeInterval(-86400),
                                      codex: [week, short], weekly: weekly, cached: true)
        official[0].enabled = false
        official[1].enabled = false
        output["hidden"] = project(official, codex: [week], weekly: weekly)
        let subscriptions = [
            Sample(source: .claude, at: now, tokens: 12, modelID: "a"),
            Sample(source: .claude, at: now, tokens: 15, modelID: "b"),
            Sample(source: .agy, at: now, tokens: 20, modelID: "c")
        ]
        output["override"] = project([service(.claude), saved[1], saved[2], service(free)],
                                     subscriptions + samples, codex: [week], weekly: weekly)
        let data = try JSONSerialization.data(withJSONObject: output)
        print(String(decoding: data, as: UTF8.self))
    }
}
