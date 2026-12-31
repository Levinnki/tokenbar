import Foundation

/// Keep verdicts across refreshes and launches. An unsent or failed post stays
/// pending and can never create a reminder via the less strict legacy parser.
struct LunaArchive: Codable {
    private struct Entry: Codable {
        let post: PublicPost
        var decision: LunaDecision?
        var failures = 0
    }
    private var entries: [String: Entry] = [:]
    private var retryAfter: Date?
    private var read = Set<String>()

    private var newest: [Entry] {
        entries.values.sorted {
            if $0.post.published == $1.post.published {
                if ($0.decision?.action == .cancel) != ($1.decision?.action == .cancel) {
                    return $0.decision?.action == .cancel
                }
                return $0.post.id > $1.post.id
            }
            return $0.post.published > $1.post.published
        }
    }

    var review: [PublicPost] {
        newest.filter { $0.decision?.action == .review || $0.decision == nil }.map(\.post)
    }

    mutating func ingest(_ posts: [PublicPost], now: Date) {
        let today = Pacific.day(now)
        entries = entries.filter { _, entry in
            if let d = entry.decision, [.confirm, .cancel].contains(d.action), d.day >= today { return true }
            let keep = entry.decision?.action == .immediate ? 30 : 14
            return now.timeIntervalSince(entry.post.published) <= Double(keep) * 86400
        }
        // Invalidate edited text even when the new version no longer mentions
        // a reset. Never reclassify unchanged posts or replace a newer version.
        var incoming = [String: PublicPost]()
        for post in posts where post.published <= now {
            if let other = incoming[post.id], other.published >= post.published { continue }
            if let old = entries[post.id]?.post,
               old.channel != post.channel || old.published > post.published { continue }
            incoming[post.id] = post
        }
        let changed = incoming.values.filter { post in
            guard let old = entries[post.id]?.post else { return true }
            return old.text != post.text || old.published != post.published
        }
        for post in changed { entries.removeValue(forKey: post.id) }
        for post in LunaRules.candidates(changed, now: now) {
            entries[post.id] = Entry(post: post)
        }
        // Bound the cache even on a noisy mirror. Keep active confirmations
        // and cancellations until their day expires.
        for entry in newest.dropFirst(96) {
            if let d = entry.decision, [.confirm, .cancel].contains(d.action), d.day >= today { continue }
            entries.removeValue(forKey: entry.post.id)
        }
        read = read.filter { String($0.suffix(10)) >= today }
    }

    func batch(now: Date, manual: Bool) -> [PublicPost] {
        if !manual, let retryAfter, retryAfter > now { return [] }
        return newest.lazy.filter { $0.decision == nil && (manual || $0.failures < 3) }
            .prefix(8).map(\.post)
    }

    mutating func failed(_ batch: [PublicPost], now: Date) {
        retryAfter = now.addingTimeInterval(900)
        for post in batch where entries[post.id]?.post.text == post.text {
            entries[post.id]?.failures += 1
        }
    }

    mutating func apply(_ decisions: [LunaDecision], for batch: [PublicPost]) {
        retryAfter = nil
        for decision in decisions {
            guard let post = entries[decision.id]?.post,
                  batch.contains(where: { $0.id == decision.id && $0.channel == post.channel &&
                                          $0.text == post.text && $0.published == post.published }) else { continue }
            entries[decision.id]?.decision = decision
        }
    }

    mutating func rememberRead(_ inbox: Inbox) {
        read.formUnion(inbox.items.filter(\.notice.isRead).map(\.id))
    }

    func inbox(now: Date) -> Inbox {
        var handled = Set<String>()
        var items = [Bulletin]()
        var immediate: PublicPost?
        let today = Pacific.day(now)
        // Newest announcement per product and date wins, including withdrawals.
        for entry in newest {
            guard let d = entry.decision, entry.post.published <= now else { continue }
            let source = entry.post.channel.provider
            if d.action == .immediate, source == "agy", immediate == nil {
                immediate = entry.post
            }
            guard [.confirm, .cancel].contains(d.action), d.day >= today else { continue }
            let key = source + "-" + d.day
            guard handled.insert(key).inserted, d.action == .confirm else { continue }
            let notice = ResetNotice(id: d.id, source: source, day: d.day, isRead: read.contains(key))
            items.append(Bulletin(notice: notice, post: entry.post))
        }
        items.sort { ($0.notice.day, $0.notice.source) < ($1.notice.day, $1.notice.source) }
        return Inbox(recentAGY: immediate, items: items)
    }
}
