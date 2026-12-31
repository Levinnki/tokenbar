import Foundation

@main struct LunaClientChecks {
    static let now = ISO8601DateFormatter().date(from:"2026-12-29T18:00:00Z")!
    static func post(_ id: String, _ channel: Channel = .tibo, text: String = "Extra quota reset tomorrow.",
                     seconds: Double = 0) -> PublicPost {
        PublicPost(channel: channel, id: id, text: text, published: now.addingTimeInterval(seconds))
    }

    static func main() throws {
        if let executable = CommandLine.arguments.dropFirst().first {
            let timeout = Double(CommandLine.arguments.last!)!
            do {
                let data = try LunaClient.Session().run([post("1")], executable: URL(fileURLWithPath: executable),
                                                       timeout: timeout)
                let result = LunaRules.decode(data, posts: [post("1")], now: now)
                print(result?.first?.action.rawValue ?? "invalid")
            } catch { print(error) }
            return
        }

        let day = "2026-12-30"
        let first = post("1", seconds: -90)
        let cancellation = post("2", text:"The extra quota reset on Dec 30 was cancelled.", seconds: -30)
        let second = post("3", .google, text:"Antigravity quotas reset tomorrow.")
        let unclear = post("4", text:"Quota reset for some accounts tomorrow.")
        let irrelevant = post("5", text:"Quota reset tomorrow? I hope so.")
        let original = [first, second, unclear, irrelevant]
        var cache = LunaArchive()
        cache.ingest(original, now: now)
        var state = [String: Int]()
        state["pending"] = cache.batch(now: now, manual: false).count
        state["unverified"] = cache.inbox(now: now).unread
        cache.failed(original, now: now)
        state["badgedOnFailure"] = cache.inbox(now: now).unread
        state["throttled"] = cache.batch(now: now.addingTimeInterval(899), manual: false).count
        state["retry"] = cache.batch(now: now.addingTimeInterval(900), manual: false).count
        state["manual"] = cache.batch(now: now, manual: true).count
        cache.failed(original, now: now)
        cache.failed(original, now: now)
        state["stopped"] = cache.batch(now: now.addingTimeInterval(901), manual: false).count
        state["override"] = cache.batch(now: now.addingTimeInterval(901), manual: true).count
        cache.apply([LunaDecision(id: "1", action: .confirm, day: day),
                     LunaDecision(id: "3", action: .confirm, day: day),
                     LunaDecision(id: "4", action: .review, day: day),
                     LunaDecision(id: "5", action: .ignore, day: "")], for: original)
        var inbox = cache.inbox(now: now)
        state["unread"] = inbox.unread
        state["review"] = cache.review.count
        inbox.markRead("agy-" + day)
        cache.rememberRead(inbox)
        let data = try JSONEncoder().encode(cache)
        cache = try JSONDecoder().decode(LunaArchive.self, from: data)
        cache.ingest(original, now: now)
        state["repeat"] = cache.batch(now: now, manual: true).count
        state["restored"] = cache.inbox(now: now).unread
        var edited = cache
        edited.ingest([post("1", text: "Update: new model available now.")], now: now)
        state["removedByEdit"] = edited.inbox(now: now).unread
        state["ignoredEdit"] = edited.batch(now: now, manual: true).count
        cache.ingest([cancellation], now: now)
        cache.apply([LunaDecision(id:"2", action:.cancel, day:day)], for:[cancellation])
        cache.ingest(original, now: now)
        state["withdrawn"] = cache.inbox(now: now).items.count
        state["otherRead"] = cache.inbox(now: now).unread
        state["expired"] = cache.inbox(now: now.addingTimeInterval(2 * 86400)).items.count
        let replacement = post("2", text:"Correction: extra quota reset on December 30.")
        cache.ingest([replacement], now: now)
        cache.apply([LunaDecision(id:"2", action:.cancel, day:day)], for:[cancellation])
        state["edited"] = cache.batch(now: now, manual: false).count
        cache.ingest((10...30).map { post(String($0)) }, now: now)
        state["boundedBatch"] = cache.batch(now: now, manual: false).count
        // Genuine reset news often shares a sentence with a product launch
        // or a service incident. A URL alone is not a reset announcement.
        var launch = LunaArchive()
        let announcements = [
            "We're resetting Codex usage for all models tomorrow.",
            "To celebrate the new model launch we'll reset all Codex quotas tomorrow.",
            "We are rolling out a Codex quota reset for all app users tomorrow.",
            "Rolling out a Gemini quota refresh across all models tomorrow.",
            "We just released a new model and are resetting Codex quota tomorrow.",
            "We're rolling out an update to refresh everyone's Codex limits tomorrow.",
            "We are resetting Codex usage for the new model tomorrow.",
            "Codex weekly usage resets tomorrow for all desktop app users.",
            "We're refilling Codex tokens in the app tomorrow.",
            "Tomorrow's Codex reset is postponed due to a server issue.",
            "https://openai.com/models Codex usage resets tomorrow.",
            "Server reset tomorrow restores capacity. We'll also refill Codex quotas for everyone.",
            "We will reset Codex usage limits for all models tomorrow.",
            "We're topping up everyone's Codex credits tomorrow.",
            "We're resetting your password and refilling your Codex quota tomorrow.",
            "We are resetting Codex app limits tomorrow.",
            "We are resetting Gemini model quota in Antigravity tomorrow.",
            "Codex weekly limits reset tomorrow — check your dashboard.",
            "Sorry for the server outage earlier — we're resetting everyone's Codex limits tomorrow.",
            "We just launched a new Gemini model and are resetting Antigravity quota tomorrow.",
            "We just released the new Codex app and are resetting everyone's limits tomorrow.",
            "Postponing the quota reset due to a server issue.",
            "We had to push back the reset."
        ]
        let unrelated = ["The new Codex model launches tomorrow.",
                         "Check out https://openai.com/codex-reset tomorrow",
                         "Codex limits reset guide launches tomorrow.",
                         "Password reset requests are delayed.",
                         "Server reset tomorrow restores capacity.",
                         "Codex gets a visual refresh tomorrow.",
                         "Codex will refresh its user interface tomorrow."]
        let feed = (announcements + unrelated).enumerated().map { i, text in
            post(String(61+i), [3,16,19].contains(i) ? .google : .tibo, text: text)
        }
        launch.ingest(feed, now: now)
        let pending = Set(launch.review.map(\.text))
        state["combinedNews"] = pending.intersection(announcements).count
        state["unrelated"] = pending.intersection(unrelated).count
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:state))
    }
}
