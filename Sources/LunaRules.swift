import Foundation

enum LunaAction: String, Codable {
    case confirm, review, cancel, immediate, ignore
}

struct LunaDecision: Codable {
    let id: String
    let action: LunaAction
    let day: String
}

enum LunaRules {
    private struct JSONKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ value: String) { stringValue = value }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    private struct Envelope: Decodable {
        let results: [Row]
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: JSONKey.self)
            let keys: Set<String> = ["results"]
            guard Set(c.allKeys.map(\.stringValue)) == keys else {
                throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "unexpected keys"))
            }
            results = try c.decode([Row].self, forKey: JSONKey("results"))
        }
    }

    private enum Scope: String, Decodable, Equatable {
        case all, limited, unclear
    }

    private enum Confidence: String, Decodable, Equatable {
        case high, low
    }

    private struct Row: Decodable {
        let id: String
        let provider: String
        let action: LunaAction
        let day: String
        let scope: Scope
        let confidence: Confidence

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: JSONKey.self)
            let keys: Set<String> = ["id", "provider", "action", "day", "scope", "confidence"]
            guard Set(c.allKeys.map(\.stringValue)) == keys else {
                throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "unexpected keys"))
            }
            id = try c.decode(String.self, forKey: JSONKey("id"))
            provider = try c.decode(String.self, forKey: JSONKey("provider"))
            action = try c.decode(LunaAction.self, forKey: JSONKey("action"))
            day = try c.decode(String.self, forKey: JSONKey("day"))
            scope = try c.decode(Scope.self, forKey: JSONKey("scope"))
            confidence = try c.decode(Confidence.self, forKey: JSONKey("confidence"))
        }
    }

    static func candidates(_ posts: [PublicPost], now: Date) -> [PublicPost] {
        let window: TimeInterval = 14 * 24 * 60 * 60
        let eligible = posts.enumerated().filter { item in
            let post = item.element
            guard validID(post.id),
                  post.published <= now,
                  now.timeIntervalSince(post.published) <= window else { return false }
            let trimmed = post.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowered = trimmed.lowercased()
            guard !trimmed.isEmpty,
                  !lowered.hasPrefix("rt by "),
                  !lowered.hasPrefix("rt @"),
                  relevant(lowered) else { return false }
            return true
        }
        let ordered = eligible.sorted { left, right in
            if left.element.published != right.element.published {
                return left.element.published > right.element.published
            }
            return left.offset < right.offset
        }
        var seen = Set<String>()
        return ordered.compactMap { item in
            seen.insert(item.element.id).inserted ? item.element : nil
        }
    }

    static func decode(_ data: Data, posts: [PublicPost], now: Date) -> [LunaDecision]? {
        guard data.count <= 65_536,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { return nil }

        var postByID: [String: PublicPost] = [:]
        for post in posts {
            if let existing = postByID[post.id], existing.channel.provider != post.channel.provider {
                return nil
            }
            if postByID[post.id] == nil { postByID[post.id] = post }
        }
        let rows = envelope.results
        guard rows.count == postByID.count else { return nil }
        var rowByID: [String: Row] = [:]
        for row in rows {
            guard postByID[row.id] != nil, rowByID[row.id] == nil else { return nil }
            rowByID[row.id] = row
        }

        let calendar = Pacific.calendar
        let today = Pacific.day(now)
        guard let todayStart = Pacific.start(today),
              let lastDate = calendar.date(byAdding: .day, value: 45, to: todayStart) else { return nil }
        let lastDay = Pacific.day(lastDate)

        var decisions: [LunaDecision] = []
        var emitted = Set<String>()
        for post in posts {
            guard emitted.insert(post.id).inserted else { continue }
            guard let row = rowByID[post.id], row.provider == post.channel.provider else { return nil }
            if !row.day.isEmpty, !validDay(row.day) { return nil }

            let action: LunaAction
            switch row.action {
            case .confirm, .cancel:
                if row.day.isEmpty {
                    action = .review
                } else if row.day < today {
                    action = .ignore
                } else if row.day > lastDay || row.scope != .all || row.confidence != .high {
                    action = .review
                } else {
                    action = row.action
                }
            case .immediate:
                action = post.channel.provider == "agy" && row.scope == .all && row.confidence == .high
                    ? .immediate : .review
            case .review, .ignore:
                action = row.action
            }
            decisions.append(LunaDecision(id: row.id, action: action, day: row.day))
        }
        return decisions
    }

    private static func validID(_ id: String) -> Bool {
        let bytes = Array(id.utf8)
        return (1...20).contains(bytes.count) && bytes.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    private static func validDay(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return false }
        for (index, byte) in bytes.enumerated() where index != 4 && index != 7 {
            guard byte >= 48 && byte <= 57 else { return false }
        }
        guard let year = Int(String(decoding: bytes[0..<4], as: UTF8.self)),
              let month = Int(String(decoding: bytes[5..<7], as: UTF8.self)),
              let day = Int(String(decoding: bytes[8..<10], as: UTF8.self)),
              year >= 1, (1...12).contains(month), (1...31).contains(day) else { return false }
        return Pacific.start(value) != nil
    }

    // Keep the local gate permissive. Only mask an unrelated reset phrase,
    // so "server maintenance" or "model launch" elsewhere can't veto a refill.
    private static let event = #"\b(?:reset(?:s|ting)?|refresh(?:es|ing|ed)?|refill(?:s|ing|ed)?|replenish(?:es|ing|ed|ment)?|top(?:s|ping|ped)?[ -]+up)\b"#
    private static let nonQuotaReset: String = {
        let object = #"\b(?:passwords?|passcodes?|passphrases?|credentials?|logins?|2fa|mfa|servers?|routers?|modems?|wi-?fi|networks?|dns|caches?|databases?|devices?|laptops?|phones?|browsers?|clocks?|pages?|tabs?|screens?|dashboards?|logos?|themes?|visual|ui|ux|(?:user\s+)?interfaces?|designs?|websites?)\b"#
        let article = #"(?:\s+(?:the|a|an|your|our|my|their|its|all|account|login|codex|google|is|are|was|were|will|has|have|to|be|been|being)){0,3}\s+"#
        let docs = #"\s+(?:guides?|tutorials?|dashboards?|trackers?|checkers?|documentation|forms?|pages?|tools?)\b"#
        return object + article + event + "|" + event + article + object + "|" + event + docs
    }()

    private static func relevant(_ raw: String) -> Bool {
        func matches(_ text: String, _ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        let text = raw.replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
        guard matches(text, event) else { return false }
        let news = text.replacingOccurrences(of: nonQuotaReset, with: " ", options: .regularExpression)
        guard matches(news, event) else { return false }

        let service = #"\b(?:codex|openai|chatgpt|gpt|antigravity|agy|gemini|google)\b"#
        if matches(news, service) { return true }
        if matches(news, #"\b(?:volcengine|volcano)\b|火山"#) { return false }
        let quota = #"\b(?:quotas?|limits?|credits?|allowances?|usage|tokens?|requests?|messages?|budget|capacity|weekly|monthly|hourly|rate[ -]?limits?)\b"#
        let timing = #"\b(?:tomorrow|today|tonight|midnight|noon|soon|shortly|later|next|this week|monday|tuesday|wednesday|thursday|friday|saturday|sunday|in \d+ (?:minutes?|hours?|days?|weeks?)|jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|\d{4}-\d{1,2}-\d{1,2}|\d{1,2}(?::\d{2})?\s*(?:am|pm|utc|pt|pst|pdt))\b"#
        let change = #"\b(?:cancel\w*|postpon\w*|delay\w*|reschedul\w*|call(?:s|ed|ing)?\s+off|push(?:es|ed|ing)?\b[^.!?\n]{0,50}\bback|withdraw\w*|withdrew|suspend\w*|scrap\w*|revok\w*)\b"#
        return matches(news, quota) || matches(news, timing) || matches(news, change)
    }
}
