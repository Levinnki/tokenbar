import Foundation

struct ResetPost: Codable {
    let id: String
    let source: String
    let text: String
    let published: Date
}

struct ResetNotice: Codable {
    let id: String
    let source: String
    let day: String
    var isRead: Bool
}

private struct NoticeKey: Hashable {
    let source: String
    let day: String
}

private struct Clause {
    let text: String
    let isQuestion: Bool
}

private func isAllowedSource(_ source: String) -> Bool {
    source == "codex" || source == "agy"
}

private func hasUsableID(_ id: String) -> Bool {
    !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

private func padNumber(_ value: Int, width: Int) -> String {
    let digits = String(value)
    if digits.count >= width { return digits }
    return String(repeating: "0", count: width - digits.count) + digits
}

private func pacificCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")
        ?? TimeZone(secondsFromGMT: -8 * 3600)
        ?? .current
    return calendar
}

private func formatDay(_ date: Date, calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    let year = padNumber(parts.year ?? 0, width: 4)
    let month = padNumber(parts.month ?? 0, width: 2)
    let day = padNumber(parts.day ?? 0, width: 2)
    return "\(year)-\(month)-\(day)"
}

private func parseDay(_ day: String) -> (year: Int, month: Int, day: Int)? {
    let parts = day.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3,
          parts[0].count == 4,
          parts[1].count == 2,
          parts[2].count == 2 else { return nil }

    func number(_ part: Substring) -> Int? {
        guard part.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int(part)
    }

    guard let year = number(parts[0]),
          let month = number(parts[1]),
          let dayOfMonth = number(parts[2]),
          year >= 1,
          (1...12).contains(month),
          (1...31).contains(dayOfMonth) else { return nil }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = dayOfMonth
    guard let date = calendar.date(from: components) else { return nil }
    let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
    guard roundTrip.year == year,
          roundTrip.month == month,
          roundTrip.day == dayOfMonth else { return nil }
    return (year, month, dayOfMonth)
}

private func tomorrowDay(after published: Date) -> String {
    let calendar = pacificCalendar()
    let localStart = calendar.startOfDay(for: published)
    let next = calendar.date(byAdding: .day, value: 1, to: localStart)
        ?? localStart.addingTimeInterval(24 * 60 * 60)
    return formatDay(next, calendar: calendar)
}

private func containsMatch(_ text: String, pattern: String) -> Bool {
    text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
}

private func normalized(_ text: String) -> String {
    text
        .replacingOccurrences(of: "\u{2019}", with: "'")
        .replacingOccurrences(of: "\u{2018}", with: "'")
        .lowercased()
}

private func sentences(in text: String) -> [Clause] {
    let characters = Array(normalized(text))
    var result: [Clause] = []
    var buffer = ""
    var index = 0

    func finish(_ isQuestion: Bool) {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            result.append(Clause(text: trimmed, isQuestion: isQuestion))
        }
        buffer = ""
    }

    while index < characters.count {
        let character = characters[index]
        if character == "\n" || character == "\r" {
            finish(false)
            index += 1
            continue
        }
        if character == "." || character == "!" || character == "?" || character == "？" {
            if character == "." && index > 0 && index + 1 < characters.count,
               characters[index - 1].isNumber, characters[index + 1].isNumber {
                buffer.append(character)
                index += 1
                continue
            }
            var question = false
            var cursor = index
            while cursor < characters.count {
                let punctuation = characters[cursor]
                if punctuation == "!" {
                    cursor += 1
                } else if punctuation == "?" || punctuation == "？" {
                    question = true
                    cursor += 1
                } else if punctuation == "." {
                    cursor += 1
                } else {
                    break
                }
            }
            finish(question)
            index = cursor
            continue
        }
        buffer.append(character)
        index += 1
    }
    finish(false)
    return result
}

private func trimEdges(_ text: String) -> String {
    let junk = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet.punctuationCharacters)
    return text.trimmingCharacters(in: junk)
}

private func dateLikeTokens(in text: String) -> [String] {
    let pattern = "(?<![0-9A-Za-z-])[0-9]{4}-[0-9]+-[0-9]+(?![0-9A-Za-z-])"
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let nsText = text as NSString
    let fullRange = NSRange(location: 0, length: nsText.length)
    return regex.matches(in: text, range: fullRange).map {
        nsText.substring(with: $0.range)
    }
}

private func resolveDay(in text: String, published: Date) -> String? {
    var days = Set<String>()
    for token in dateLikeTokens(in: text) {
        guard parseDay(token) != nil else { return nil }
        days.insert(token)
    }
    if containsMatch(text, pattern: "\\btomorrow\\b") {
        days.insert(tomorrowDay(after: published))
    }
    guard days.count == 1 else { return nil }
    return days.first
}

private func mentionsVolcano(_ text: String) -> Bool {
    text.contains("火山")
        || containsMatch(text, pattern: "\\b(?:volcengine|volcano|volcanoes?|volcanic)\\b")
}

private func postHasDisqualifyingContext(_ text: String) -> Bool {
    if mentionsVolcano(text) { return true }
    let normalizedText = normalized(text)
    let strongDenial = "\\b(?:not\\s+true|false|fake|hoax|untrue|den(?:y|ies|ied)|debunk(?:s|ed|ing)?|rumou?r(?:s|ed)?|unconfirmed|misinformation|satire|parody|neither|nor|cancel(?:l?(?:ed|ing|ation|ations)|s)?|postpon(?:e|es|ed|ing)|reschedul(?:e|es|ed|ing)|suspend(?:s|ed|ing)?|call(?:s|ed|ing)?\\s+off)\\b"
    return containsMatch(normalizedText, pattern: strongDenial)
}

private func announcementDay(from clause: Clause, post: ResetPost) -> String? {
    if clause.isQuestion { return nil }
    let text = trimEdges(normalized(clause.text))
    guard !text.isEmpty,
          !text.contains("?"),
          !text.contains("？") else { return nil }

    let questionStart = "^(?:will|would|can|could|does|do|did|is|are|was|were|should|shall|has|have|had|when|what|where|why|how|who|which|any\\s+chance)\\b"
    if containsMatch(text, pattern: questionStart) { return nil }

    let negation = "\\b(?:not|never|no|none|nothing|nobody|neither|nor|without|cannot|can't|won't|wouldn't|don't|doesn't|didn't|isn't|aren't|wasn't|weren't|shouldn't|couldn't|mightn't|haven't|hasn't|hadn't|ain't|mustn't|needn't|shan't|wont|dont|doesnt|didnt|isnt|arent|wasnt|werent|shouldnt|couldnt|wouldnt|hasnt|havent|hadnt)\\b"
    if containsMatch(text, pattern: negation) { return nil }

    if containsMatch(text, pattern: "\\balready\\b") { return nil }
    let pastMarker = "\\b(?:yesterday|earlier|previously|formerly|ago|last\\s+(?:night|week|weekend|month|year)|this\\s+morning)\\b"
    if containsMatch(text, pattern: pastMarker) { return nil }
    let completedWords = "(?:(?:already|just|now|finally|officially|successfully|fully|completely|recently|also|automatically|been|got|gotten)\\s+){0,5}"
    let perfectReset = "\\b(?:have|has|had|'ve)\\s+\(completedWords)reset(?:s|ting)?\\b"
    if containsMatch(text, pattern: perfectReset) { return nil }
    let pastReset = "\\b(?:was|were|did|got|gotten)\\s+\(completedWords)reset(?:s|ting)?\\b"
    if containsMatch(text, pattern: pastReset) { return nil }
    if containsMatch(text, pattern: "\\bjust\\s+reset(?:s|ting)?\\b") { return nil }
    let stativeReset = "\\b(?:(?:was|were|am)\\s+(?:(?:now|already|just|finally|fully|completely|successfully|officially)\\s+){0,3}reset\\b|(?:is|are)\\s+(?:(?:now|already|just|finally|fully|completely|successfully|officially)\\s+){1,3}reset\\b)"
    if containsMatch(text, pattern: stativeReset) { return nil }
    let finishedReset = "\\b(?:reset(?:s|ting)?\\s+(?:(?:has|have|had|is|are|was|were)\\s+)?(?:(?:now|already|just|finally|fully|completely|officially|successfully)\\s+){0,3}(?:done|complete|completed|finished|over)|(?:(?:has|have|had|is|are|was|were)\\s+)?(?:(?:now|already|just|finally|fully|completely|officially|successfully)\\s+){0,3}(?:done|complete|completed|finished)\\s+(?:the\\s+)?reset(?:s|ting)?)\\b"
    if containsMatch(text, pattern: finishedReset) { return nil }
    let completedReset = "\\b(?:have|has|had|is|are|was|were)\\s+(?:(?:already|just|now|finally|successfully|fully|completely|officially)\\s+){0,3}(?:completed?|finished|done)\\s+(?:the\\s+)?reset(?:s|ting)?\\b"
    if containsMatch(text, pattern: completedReset) { return nil }
    let completionWord = "(?:done|complete|completed|finished|over)"
    let completionState = "(?:(?:now|already|just|finally|fully|completely|officially|successfully|been)\\s+){0,4}"
    let resetThenCompleted = "\\breset(?:s|ting)?\\b(?:(?:\\s+)(?!(?:once|when|after|before|until|while|if|unless|because|since)\\b)[a-z0-9'/-]+){0,4}\\s+(?:is|are|was|were|has|have|had)\\s+\(completionState)\(completionWord)\\b"
    if containsMatch(text, pattern: resetThenCompleted) { return nil }
    let completedBeforeReset = "\\b(?:completed?|finished|done)\\s+(?:the\\s+)?(?:[a-z0-9'/-]+\\s+){0,6}reset(?:s|ting)?\\b"
    if containsMatch(text, pattern: completedBeforeReset) { return nil }

    let cancellation = "\\b(?:cancel(?:l?(?:ed|ing|ation|ations)|s)?|postpon(?:e|es|ed|ing)|delay(?:s|ed|ing)?|suspend(?:s|ed|ing)?|scrap(?:s|ped|ping)?|drop(?:s|ped|ping)?|reschedul(?:e|es|ed|ing)|push(?:es|ed|ing)?\\s+back|call(?:s|ed|ing)?\\s+off|shelv(?:e|es|ed|ing)|halt(?:s|ed|ing)?|abort(?:s|ed|ing)?|withdraw(?:s|ing|n)?|withdrew|paus(?:e|es|ed|ing)|revok(?:e|es|ed|ing)|void(?:s|ed|ing)?)\\b"
    if containsMatch(text, pattern: cancellation) { return nil }

    if containsMatch(text, pattern: "\\b(?:if|unless|whether)\\b") { return nil }
    let uncertainModal = "\\b(?:might|may|could|would|should|can)\\s+(?:(?:probably|likely|possibly|maybe)\\s+)?(?:be\\s+)?(?:reset(?:s|ting)?|resetting)\\b"
    if containsMatch(text, pattern: uncertainModal) { return nil }
    let uncertainWord = "\\b(?:probably|possibly|perhaps|maybe|likely|unlikely|doubt(?:ful|s)?|rumou?r(?:s|ed)?|unconfirmed|reportedly|apparently|fake|false|hoax|untrue|debunk(?:s|ed|ing)?|misinformation|satire|parody|den(?:y|ies|ied))\\b"
    if containsMatch(text, pattern: uncertainWord) { return nil }
    let discussion = "\\b(?:discuss(?:es|ed|ing)?|discussions?|debate(?:s|d|ing)?|consider(?:s|ed|ing)?|speculat(?:e|es|ed|ing)|ponder(?:s|ed|ing)?|wonder(?:s|ed|ing)?|talk(?:s|ed|ing)?\\s+about|chat(?:s|ted|ting)?\\s+about|ask(?:s|ed|ing)?\\s+about|think(?:s|ing)?\\s+about|writ(?:e|es|ing|ten)\\s+about|posts?\\s+about)\\b"
    if containsMatch(text, pattern: discussion) { return nil }

    let forbiddenTarget = "(?:passwords?|passcodes?|passphrases?|passkeys?|credentials?|logins?|log\\s+in|sign\\s+in|sign-in|2fa|mfa|usernames?|emails?)"
    let targetWords = "(?:(?:the|your|my|our|their|his|her|its|all|any|new|old|current|saved|stored|account|user|site|app|service)\\s+){0,2}"
    let forbiddenBeforeReset = "\\b\(forbiddenTarget)\\b(?:\\s+[a-z0-9'-]+){0,3}\\s+reset(?:s|ting)?\\b"
    let forbiddenAfterReset = "\\breset(?:s|ting)?\\s+\(targetWords)\(forbiddenTarget)\\b"
    if containsMatch(text, pattern: forbiddenBeforeReset)
        || containsMatch(text, pattern: forbiddenAfterReset) { return nil }
    if mentionsVolcano(text) { return nil }
    if !containsMatch(text, pattern: "\\breset") { return nil }

    guard let day = resolveDay(in: text, published: post.published) else { return nil }

    let dateToken = "(?<![0-9a-z-])[0-9]{4}-[0-9]+-[0-9]+(?![0-9a-z-])"
    let timeSuffix = "(?:\\s*,?\\s*(?:(?:on|for)\\s+)?\\btomorrow\\b(?!['’]s)|\\s*,?\\s*(?:(?:on|for)\\s+)?\(dateToken))"
    let limitNoun = "(?:quotas?|limits?|allowances?|capacit(?:y|ies)|credits?|budgets?|usage)"
    let token = "[a-z0-9][a-z0-9.'/()+-]*"
    let modifier = "(?:\\s+(?:for|of|on|in|to|across|during|from)\\s+\(token)(?:\\s+\(token)){0,2}){0,2}"
    let adverb = "(?:(?:also|now|automatically|then|again|officially|soon|fully|completely|finally|still)\\s+)*"
    let predicate = "(?:(?:will|shall)\\s+\(adverb)(?:be\\s+\(adverb))?reset\\b|(?:is|are)\\s+\(adverb)(?:going|set|scheduled|due)\\s+to\\s+\(adverb)(?:be\\s+\(adverb))?reset\\b|(?:is|are)\\s+\(adverb)(?:being\\s+)?(?:reset|resetting)\\b|(?:get|gets)\\s+\(adverb)reset\\b|reset(?:s|ting)?\\b)"
    let subjectPattern = "\\b\(limitNoun)\\b\(modifier)[\\s:,;\\-–—]*\(predicate)\(timeSuffix)"
    let objectModifierWord = "(?:the|your|our|its|their|his|her|all|any|these|those|remaining|daily|weekly|monthly|hourly|extra|additional|available|codex|antigravity|openai|google|agy|rate|token|message|request|usage)"
    let objectModifier = "(?:\(objectModifierWord)\\s+){0,3}"
    let resetBeforeVerb = "(?:(?:will|shall)\\s+\(adverb)(?:be\\s+\(adverb))?reset\\b|(?:is|are)\\s+\(adverb)(?:going|set|scheduled|due)\\s+to\\s+\(adverb)(?:be\\s+\(adverb))?reset\\b|(?:is|are)\\s+\(adverb)(?:being\\s+)?resetting\\b|(?:get|gets)\\s+\(adverb)reset\\b|resets\\b)"
    let resetBeforePattern = "\\b\(resetBeforeVerb)\\s+\(objectModifier)\(limitNoun)\\b\(timeSuffix)"
    let imperativeResetPattern = "^reset\\s+\(objectModifier)\(limitNoun)\\b\(timeSuffix)"

    guard containsMatch(text, pattern: subjectPattern)
        || containsMatch(text, pattern: resetBeforePattern)
        || containsMatch(text, pattern: imperativeResetPattern) else { return nil }
    return day
}

private func standaloneShortDay(for post: ResetPost) -> String? {
    guard post.source == "codex" else { return nil }
    let full = normalized(post.text)
    guard !full.contains("?"),
          !full.contains("？") else { return nil }
    let trimmed = trimEdges(full)
    guard !trimmed.isEmpty else { return nil }
    let shortReset = "^reset\\s+(?:tomorrow|(?:on\\s+|for\\s+)?[0-9]{4}-[0-9]{2}-[0-9]{2})$"
    guard containsMatch(trimmed, pattern: shortReset) else { return nil }
    return resolveDay(in: trimmed, published: post.published)
}

func mergeNotices(_ saved: [ResetNotice], posts: [ResetPost], now: Date) -> [ResetNotice] {
    let today = formatDay(now, calendar: pacificCalendar())
    var merged: [NoticeKey: ResetNotice] = [:]

    for notice in saved {
        guard isAllowedSource(notice.source),
              hasUsableID(notice.id),
              parseDay(notice.day) != nil,
              notice.day >= today else { continue }
        let key = NoticeKey(source: notice.source, day: notice.day)
        if let existing = merged[key] {
            if !existing.isRead && notice.isRead {
                merged[key] = notice
            }
        } else {
            merged[key] = notice
        }
    }

    for post in posts {
        guard isAllowedSource(post.source),
              hasUsableID(post.id),
              post.published <= now,
              !postHasDisqualifyingContext(post.text) else { continue }
        for clause in sentences(in: post.text) {
            guard let day = announcementDay(from: clause, post: post),
                  day >= today else { continue }
            let key = NoticeKey(source: post.source, day: day)
            if merged[key] == nil {
                merged[key] = ResetNotice(id: post.id, source: post.source, day: day, isRead: false)
            }
        }
        if let day = standaloneShortDay(for: post), day >= today {
            let key = NoticeKey(source: post.source, day: day)
            if merged[key] == nil {
                merged[key] = ResetNotice(id: post.id, source: post.source, day: day, isRead: false)
            }
        }
    }

    return merged.values.sorted {
        if $0.day != $1.day { return $0.day < $1.day }
        if $0.source != $1.source { return $0.source < $1.source }
        return $0.id < $1.id
    }
}

func logoFrame(_ tick: Int, reducedMotion: Bool) -> String {
    let frames = ["[=  ]", "[== ]", "[===]", "[== ]"]
    if reducedMotion { return frames[0] }
    let remainder = tick % frames.count
    let index = remainder >= 0 ? remainder : remainder + frames.count
    return frames[index]
}
