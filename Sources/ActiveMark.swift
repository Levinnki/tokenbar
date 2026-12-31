import Foundation

extension Flock.Mark {
    var title: String {
        switch self {
        case .openAI: return "OpenAI"
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .deepSeek: return "DeepSeek"
        case .agy: return "Antigravity"
        case .neutral: return "TokenBar"
        }
    }

    // Match the model before the reader or gateway. A single AGY or OpenCode
    // installation can switch between several vendors in the same day.
    static func resolve(_ service: ServiceID, model: String?) -> Self {
        let value = (model ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let name = value.split(separator: "/").last.map(String.init) ?? value
        let parts = name.split { !$0.isLetter && !$0.isNumber }
        switch parts.first {
        case "gpt", "chatgpt", "o1", "o3", "o4", "codex", "openai": return .openAI
        case "claude", "anthropic": return .claude
        case "gemini": return .gemini
        case "deepseek": return .deepSeek
        default: break
        }
        if service == .volcano && name.hasPrefix("ds-volc-") { return .deepSeek }
        if service == .agy { return .agy }
        if value.isEmpty {
            switch service {
            case .codex: return .openAI
            case .claude: return .claude
            default: break
            }
        }
        return .neutral
    }

    // One slot per brand seen on the selected day. Recency breaks ties
    // between providers, so a model used via two gateways still appears once.
    static func rotation(_ sources: [ServiceUsage]) -> [Self] {
        var dates: [Self: Date] = [:]
        for service in sources {
            for item in service.models where item.counts.day > 0 {
                let mark = resolve(service.id, model: item.modelID)
                dates[mark] = max(dates[mark] ?? .distantPast, item.lastUsed)
            }
        }
        let marks = allCases.filter { dates[$0] != nil }
        return marks.isEmpty ? [.neutral] : marks.sorted {
            dates[$0, default: .distantPast] > dates[$1, default: .distantPast]
        }
    }
}
