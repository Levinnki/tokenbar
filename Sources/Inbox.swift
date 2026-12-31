import Foundation

/// Normalize the short forms used in replies, keeping the original post for verification.
extension PublicPost {
    var candidate: ResetPost? {
        func post(_ line: String) -> ResetPost {
            ResetPost(id: id, source: channel.provider, text: line, published: published)
        }
        let body = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        func matches(_ pattern: String, in s: String) -> Bool {
            s.range(of: pattern, options: .regularExpression) != nil
        }
        let verb = #"\b(resets?|resetting|refresh(?:es|ing)?)\b"#
        guard matches(verb, in:body), !body.contains("火山"),
              !matches(#"\b(volcano|volcengine|hoax|unconfirmed|untrue|rumou?r|false|fake|cancelled|canceled|postponed)\b"#, in:body) else { return nil }
        if channel == .tibo && matches(#"^\s*tomorrow\s*(?:=|:|is)\s*(?:a )?reset[.!\s]*$"#, in:body) {
            return post("Reset tomorrow.")
        }
        if channel == .varun && !matches(#"\b(gemini|antigravity)\b"#, in:body) { return nil }
        let lines = body.replacingOccurrences(of: #"([.!?])\s+"#, with: "$1\n", options: .regularExpression)
            .components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }

        // Only adapt unambiguous shorthand. Keep the subject, tense and
        // modifiers intact so ResetCore can reject questions and denials.
        let unrelated = #"\b(passwords?|passcodes?|credentials?|passphrases?|servers?|caches?|routers?|logins?|emails?|storage|maintenance|billing|guide|announcement|discussion|webinar|release|documentation|tutorial|poll)\b"#
        let uncertain = #"\b(hope|wish|would|might|could|probably|maybe|tomorrow's|earlier|yesterday|every|usually|normally|regularly|once a|last week|ago|done|completed?|successfully|already|without|delayed|cancelled|just)\b"#
        let parts = lines.compactMap { original -> String? in
            guard matches(verb, in:original), !matches(unrelated, in:original),
                  !matches(uncertain, in:original), !original.contains("?"), !original.contains("？") else { return nil }
            var line = original.replacingOccurrences(of: #"\brefresh\b"#, with:"reset", options:.regularExpression)
                .replacingOccurrences(of: "refreshes", with:"resets")
                .replacingOccurrences(of: "refreshing", with:"resetting")
            // Preserve the quoted time in the original post. The date
            // classifier expects its day immediately after the reset verb.
            line = line.replacingOccurrences(
                of: #"\bat\s+\d{1,2}(?::\d{2})?\s*(?:am|pm)?\s*(?:p[ds]?t|e[ds]?t|utc|gmt)?\s+(?=(?:tomorrow|today|on|for|\d{4}-)\b)"#,
                with:"", options:.regularExpression)
            if let date = spelledDate(in:line) {
                guard !matches(#"\btomorrow\b|\b\d{4}-\d{2}-\d{2}\b"#, in:line) else { return nil }
                line = line.replacingOccurrences(of: Self.monthPattern, with: date, options:.regularExpression)
            } else if matches(#"\btoday\b"#, in:line), !matches(#"\btomorrow\b|\b\d{4}-\d{2}-\d{2}\b"#, in:line) {
                line = line.replacingOccurrences(of: #"\btoday\b"#, with: Pacific.day(published), options:.regularExpression)
            }
            guard matches(#"\btomorrow\b|\b\d{4}-\d{2}-\d{2}\b"#, in:line) else { return nil }
            if matches(#"\b(quotas?|limits?|credits?)\b"#, in:line) { return line }
            guard channel == .tibo, lines.count == 1 else { return nil }
            return line.replacingOccurrences(of: #"^(?:another |next |extra |full |second )?reset (?:coming |lands |scheduled |will land )?(?:on |for )?(tomorrow|\d{4}-\d{2}-\d{2})[.!]*$"#, with: "Reset $1", options:.regularExpression)
        }
        return parts.isEmpty ? nil : post(parts.joined(separator:"\n"))
    }

    // AGY also announces one-off refreshes as they happen. Keep these
    // separate from scheduled dates and never count them as unread forecasts.
    var isImmediateAGY: Bool {
        guard channel.provider == "agy" else { return false }
        let t = text.lowercased()
        guard candidate == nil else { return false }
        return t.range(of: #"\b(?:antigravity|gemini)\b"#, options: .regularExpression) != nil &&
            t.range(of: #"\b(?:resetting (?:the )?(?:gemini )?(?:quota|limits)|(?:gemini )?quota (?:has been|is now) reset)\b"#, options: .regularExpression) != nil &&
            t.range(of: #"\?|\b(?:not|no|tomorrow|will|maybe|if|without resetting|consider|discuss|plan|planning|scheduled|next|might|thinking)\b"#, options: .regularExpression) == nil
    }

    private static let monthPattern = #"\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(\d{4}))?"#
    private func spelledDate(in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern:Self.monthPattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        func group(_ n: Int) -> String? { Range(match.range(at: n), in: line).map { String(line[$0]) } }
        let names = ["jan","feb","mar","apr","may","jun","jul","aug","sep","oct","nov","dec"]
        guard let word = group(1), let index = names.firstIndex(of: String(word.prefix(3))),
              let digits = group(2), let d = Int(digits) else { return nil }
        let c = Pacific.calendar
        var year = c.component(.year, from: published)
        if let explicit = group(3), let y = Int(explicit) { year = y }
        else if index == 0 && c.component(.month, from: published) == 12 { year += 1 }
        let day = String(format: "%04d-%02d-%02d", year, index+1, d)
        return Pacific.start(day) == nil ? nil : day
    }
}

struct Bulletin: Codable, Identifiable {
    var notice: ResetNotice
    let post: PublicPost
    var id: String { notice.source + "-" + notice.day }
    var product: String { notice.source == "agy" ? "AGY" : "Codex" }
    var displayDay: String { notice.day.replacingOccurrences(of: "-", with: "/") }
}

struct Inbox: Codable {
    private(set) var recentAGY: PublicPost?
    private(set) var items: [Bulletin] = []
    var unread: Int { items.filter { !$0.notice.isRead }.count }
    var next: Bulletin? { items.first(where: { !$0.notice.isRead }) ?? items.first }

    mutating func update(_ fetched: [PublicPost], now: Date) {
        let recent = fetched + [recentAGY].compactMap { $0 }
        recentAGY = recent.filter {
            $0.published <= now && now.timeIntervalSince($0.published) < 30 * 86400 && $0.isImmediateAGY
        }.max(by: { $0.published < $1.published })
        var byID: [String: PublicPost] = [:]
        for item in items { byID[item.post.id] = item.post }
        let candidates = fetched.sorted { $0.published > $1.published }.compactMap { post -> ResetPost? in
            guard post.published <= now, let candidate = post.candidate else { return nil }
            if byID[post.id] == nil { byID[post.id] = post }
            return candidate
        }
        let merged = mergeNotices(items.map(\.notice), posts: candidates, now: now)
        items = merged.compactMap { notice -> Bulletin? in
            guard let original = byID[notice.id], original.channel.provider == notice.source else { return nil }
            return Bulletin(notice: notice, post: original)
        }
    }

    mutating func markRead(_ id: String) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].notice.isRead = true }
    }
}
