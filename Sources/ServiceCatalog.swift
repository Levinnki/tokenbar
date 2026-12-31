import Foundation

// The reader, the provider instance and the model are independent. A request
// for the same model via two gateways must belong to only one bill.
enum UsageDriver: String, Codable, CaseIterable {
    case agy, codex, claude, opencode
    var title: String {
        switch self {
        case .agy: return "Antigravity"
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .opencode: return "OpenCode"
        }
    }
}

struct ServiceID: Codable, Hashable {
    let driver: UsageDriver
    let providerID: String

    static let agy = Self(driver: .agy, providerID: "antigravity")
    static let codex = Self(driver: .codex, providerID: "openai")
    static let claude = Self(driver: .claude, providerID: "anthropic")
    static let volcano = Self(driver: .opencode, providerID: "volcengine")
    static let presets: [Self] = [.agy, .codex, .claude, .volcano]

    static func custom(driver: UsageDriver, text: String) -> ServiceID? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard driver == .opencode || driver == .codex, (1...128).contains(key.utf8.count),
              !key.lowercased().hasPrefix("sk-"),
              key.allSatisfy({ $0.isLetter || $0.isNumber || ".-_".contains($0) }) else { return nil }
        return Self(driver: driver, providerID: key)
    }

    var defaultName: String {
        switch self {
        case .agy: return "AGY"
        case .codex: return "GPT · Codex"
        case .claude: return "Claude Code"
        case .volcano: return "火山网关"
        default:
            let known = ["openai": "OpenAI", "anthropic": "Anthropic", "google": "Google",
                         "deepseek": "DeepSeek", "": "未知供应商"]
            return known[providerID] ?? providerID
        }
    }

    var keyLabel: String {
        driver.title + " / " + (providerID.isEmpty ? "未知供应商" : providerID)
    }

    var symbol: String {
        switch driver {
        case .agy: return "[/]"
        case .codex: return "[#]"
        case .claude: return "[*]"
        case .opencode: return self == .volcano ? "[+]" : "[=]"
        }
    }

    var order: Int { Self.presets.firstIndex(of: self) ?? Self.presets.count }
}

extension Sample {
    var serviceID: ServiceID {
        switch source {
        case .agy: return .agy
        case .claude: return .claude
        case .volcano: return .volcano
        case .codex:
            guard let providerID, !providerID.isEmpty else { return .codex }
            return ServiceID(driver: .codex, providerID: providerID)
        case .opencode: return ServiceID(driver: .opencode, providerID: providerID ?? "")
        }
    }
}

struct ServicePlan: Equatable, Codable {
    var monthly: Double
    var price: Double

    var valid: Bool {
        (0.01...100_000_000).contains(monthly) && (0.01...100_000_000).contains(price)
    }
    func balance(for tokens: Int64) -> MonthBalance {
        MonthBalance(tokens: tokens, monthlyYuan: monthly, pricePerYi: price)
    }
}

enum BillingMode: String, Codable {
    case subscription, tokens
}

struct UsageService: Identifiable, Codable, Equatable {
    let id: ServiceID
    var name: String
    var enabled = true
    var plan: ServicePlan?
    var billing: BillingMode?

    init(id: ServiceID) {
        self.id = id
        name = id.defaultName
        if id == .volcano { plan = ServicePlan(monthly: 3000, price: 15) }
        billing = nil
    }

    var resolvedBilling: BillingMode {
        if let billing { return billing }
        if plan != nil { return .tokens }
        switch id {
        case .codex, .agy, .claude: return .subscription
        default: return .tokens
        }
    }
}

struct ServiceCatalog {
    private static let key = "usageServices.v1"
    private let defaults: UserDefaults
    private var settings: [ServiceID: UsageService] = [:]

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([UsageService].self, from: data) {
            for row in saved where row.plan?.valid != false { settings[row.id] = row }
        } else {
            // Preserve the previous app's standalone Volcano budget.
            var volcano = UsageService(id: .volcano)
            let plan = ServicePlan(monthly: defaults.double(forKey: "budget"), price: defaults.double(forKey: "price"))
            if plan.valid, plan != volcano.plan {
                volcano.plan = plan
                settings[.volcano] = volcano
            }
        }
    }

    subscript(_ id: ServiceID) -> UsageService { settings[id] ?? UsageService(id: id) }
    func enabled(_ id: ServiceID) -> Bool { settings[id]?.enabled ?? true }
    func configured(_ id: ServiceID) -> Bool { settings[id] != nil }
    func list(_ discovered: Set<ServiceID>) -> [UsageService] {
        discovered.union(settings.keys).union(ServiceID.presets).map { self[$0] }.sorted {
            ($0.id.order, $0.id.keyLabel) < ($1.id.order, $1.id.keyLabel)
        }
    }

    mutating func set(_ service: UsageService?, for id: ServiceID) {
        settings[id] = service
        if let encoded = try? JSONEncoder().encode(Array(settings.values)) {
            defaults.set(encoded, forKey: Self.key)
        }
    }
}

struct ModelUsage: Encodable, Identifiable {
    let modelID: String?
    var id: String? { modelID }
    var name: String { modelID ?? "未知模型" }
    var counts = Counts()
    var estimated = false
    var lastUsed: Date
}

struct ServiceUsage: Encodable, Identifiable {
    let id: ServiceID
    let name: String
    let counts: Counts
    let models: [ModelUsage]
    let balance: MonthBalance?
    var estimated: Bool { models.contains(where: \.estimated) }

    static func modelTotals(_ services: [Self]) -> [ModelUsage] {
        var summary = [String?: ModelUsage]()
        for service in services {
            for row in service.models {
                var total = summary[row.modelID] ?? ModelUsage(modelID: row.modelID, lastUsed: row.lastUsed)
                total.lastUsed = max(row.lastUsed, total.lastUsed)
                total.estimated = total.estimated || row.estimated
                total.counts.add(row.counts)
                summary[row.modelID] = total
            }
        }
        return summary.values.sorted {
            if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
            return $0.name < $1.name
        }
    }

    static func group(_ samples: [Sample], services: [UsageService], known: Set<ServiceID>,
                      now: Date, timeZone: TimeZone) -> [ServiceUsage] {
        let period = UsagePeriod(now: now, timeZone: timeZone)
        var rows = [ServiceID: [String?: ModelUsage]]()
        for sample in samples {
            guard let delta = period.counts(sample) else { continue }
            let key = sample.serviceID
            let model = sample.modelID?.isEmpty == false ? sample.modelID : nil
            var row = rows[key]?[model] ?? ModelUsage(modelID: model, lastUsed: sample.at)
            row.counts.add(delta)
            row.lastUsed = max(row.lastUsed, sample.at)
            row.estimated = row.estimated || sample.estimated == true
            rows[key, default: [:]][model] = row
        }
        return services.compactMap { service -> ServiceUsage? in
            guard service.enabled, known.contains(service.id) else { return nil }
            let models = (rows[service.id] ?? [:]).values.sorted {
                if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
                return $0.name < $1.name
            }
            var counts = Counts()
            for model in models { counts.add(model.counts) }
            return ServiceUsage(id: service.id, name: service.name, counts: counts, models: models,
                                balance: service.activePlan?.balance(for: counts.month))
        }
    }
}

extension UsageService {
    var activePlan: ServicePlan? { resolvedBilling == .tokens ? plan : nil }
}

extension ServiceCatalog {
    func subscribed(_ id: ServiceID) -> Bool {
        enabled(id) && self[id].resolvedBilling == .subscription
    }
}
