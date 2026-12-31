import Foundation

@main enum InboxChecks {
    struct Input: Codable {
        var rss: String
        var channel: Channel
        var now: Date
        var read: Bool
        var refreshes: [String]
    }
    struct Result: Codable {
        var rejected: Bool
        var notices: [ResetNotice]
        var unread: Int
        var immediate: String?
        var blocks: [[String]]
    }
    static func main() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let test = try decoder.decode(Input.self, from: FileHandle.standardInput.readDataToEndOfFile())
        let posts = try? FeedParser(test.channel).parse(Data(test.rss.utf8))
        var inbox = Inbox()
        inbox.update(posts ?? [], now: test.now)
        if test.read, let first = inbox.next { inbox.markRead(first.id) }
        let encoded = try JSONEncoder().encode(inbox)
        var resumed = try JSONDecoder().decode(Inbox.self, from: encoded)
        resumed.update(posts ?? [], now: test.now)
        var state = ConnectionHealth()
        let trace = test.refreshes.map { event in
            state.record(String(event.dropFirst()), success: event.first == "+")
            return state.blocked
        }
        let result = Result(rejected: posts == nil, notices: resumed.items.map(\.notice),
                            unread: resumed.unread, immediate: resumed.recentAGY?.id, blocks: trace)
        FileHandle.standardOutput.write(try JSONEncoder().encode(result))
    }
}
