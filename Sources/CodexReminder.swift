import Foundation

extension Quota {
    var windowTitle: String { windowMinutes == 300 ? "5 小时" : "周" }

    func stale(at now: Date) -> Bool { now.timeIntervalSince(checked) > 3600 }

    func countdown(at now: Date) -> String? {
        guard let reset, reset > now, let minutes = Int(exactly: ceil(reset.timeIntervalSince(now) / 60))
        else { return nil }
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes / 60 % 24)h" }
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}

/// The latest observation may arrive after sleep or a restart. Pick only the
/// closest milestone for each live window and tolerate small reset-time shifts.
struct CodexReminder {
    let quota: Quota
    let reset: Date
    let key: String

    static func due(in quotas: [Quota], minimum: Int, now: Date, sent: [String: Date]) -> [CodexReminder] {
        let active = quotas.filter { $0.checked <= now && $0.current(at: now) }
        guard (0...100).contains(minimum),
              active.allSatisfy({ $0.remaining >= Double(minimum) / 100 }) else { return [] }
        return active.compactMap { quota in
            guard let reset = quota.reset, let minutes = quota.windowMinutes else { return nil }
            let marks = minutes == 10080 ? [1, 6, 24] : [1]
            guard let hours = marks.first(where: { reset.timeIntervalSince(now) <= Double($0 * 3600) })
            else { return nil }
            // A closer milestone already delivered also covers earlier ones.
            for mark in marks where mark <= hours {
                if let last = sent["\(minutes)-\(mark)"], abs(last.timeIntervalSince(reset)) < 300 { return nil }
            }
            return CodexReminder(quota: quota, reset: reset, key: "\(minutes)-\(hours)")
        }
    }
}
