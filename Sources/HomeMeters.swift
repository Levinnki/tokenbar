import Foundation

struct HomeMeterModelRow: Identifiable {
    let modelID: String?
    let tokens: Int64
    let estimated: Bool
    let share: Double

    var id: String? { modelID }
}

struct HomeMeterGroup: Identifiable {
    let service: UsageService
    let detail: ServiceUsage?
    let models: [HomeMeterModelRow]
    let quotas: [Quota]
    let usingCachedAGY: Bool
    let balance: MonthBalance?
    let remainingFraction: Double?

    var id: ServiceID { service.id }
    var billing: BillingMode { service.resolvedBilling }

    var subscriptionPlaceholder: String? {
        guard billing == .subscription, quotas.isEmpty else { return nil }
        return detail == nil ? "暂无数据" : "暂无额度快照"
    }
}

extension Quota {
    func remainingForMeter(at date: Date) -> Double? {
        current(at: date) ? remaining : nil
    }
}

/// Pure home-panel projection: no UI, storage or network access.
enum HomeMeters {
    static func groups(services: [UsageService], details: [ServiceUsage],
                       configured: Set<ServiceID>, codex: [Quota], weekly: [Quota],
                       usingCachedAGY: Bool) -> [HomeMeterGroup] {
        var byID = [ServiceID: ServiceUsage]()
        for detail in details { byID[detail.id] = detail }
        var seen = Set<ServiceID>()
        var result: [HomeMeterGroup] = []

        for service in services {
            guard service.enabled, seen.insert(service.id).inserted else { continue }
            let detail = byID[service.id]
            let mode = service.resolvedBilling
            let manualCustom = configured.contains(service.id) && !ServiceID.presets.contains(service.id)
            let officialCodex = service.id == .codex && mode == .subscription
            let officialAGY = service.id == .agy && mode == .subscription
            let snapshots = officialCodex ? codex : (officialAGY ? weekly : [])
            guard detail != nil || manualCustom || !snapshots.isEmpty else { continue }

            switch mode {
            case .subscription:
                result.append(HomeMeterGroup(
                    service: service, detail: detail, models: [], quotas: snapshots,
                    usingCachedAGY: officialAGY && usingCachedAGY && !snapshots.isEmpty,
                    balance: nil, remainingFraction: nil))
            case .tokens:
                let month = detail?.counts.month ?? 0
                var models = [HomeMeterModelRow]()
                if month > 0, let detail {
                    // Counts saturate at Int64.max. Sum in Double for proportions
                    // so two very large models cannot each claim the entire month.
                    let total = detail.models.reduce(0.0) { $0 + Double($1.counts.month) }
                    models = detail.models.compactMap { row in
                        guard row.counts.month > 0 else { return nil }
                        return HomeMeterModelRow(
                            modelID: row.modelID, tokens: row.counts.month,
                            estimated: row.estimated,
                            share: Double(row.counts.month) / total)
                    }
                }
                var balance: MonthBalance?
                var fraction: Double?
                if month > 0, let plan = service.plan, plan.valid, plan.monthly > 0 {
                    let value = plan.balance(for: month)
                    balance = value
                    fraction = min(1, max(0, value.left / plan.monthly))
                }
                result.append(HomeMeterGroup(
                    service: service, detail: detail, models: models, quotas: [],
                    usingCachedAGY: false, balance: balance, remainingFraction: fraction))
            }
        }
        return result
    }
}
