import Foundation

/// Time boundaries for public announcements are independent of local accounting days.
enum Pacific {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }
    static func day(_ date: Date) -> String {
        let c = calendar.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    static func start(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let d = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              day(d) == key else { return nil }
        return d
    }
}

enum Channel: String, Codable, CaseIterable {
    case tibo, google, varun
    var handle: String {
        switch self {
        case .tibo: return "thsottiaux"
        case .google: return "antigravity"
        case .varun: return "_mohansolo"
        }
    }
    var provider: String { self == .tibo ? "codex" : "agy" }
    var name: String {
        switch self {
        case .tibo: return "Tibo"
        case .google: return "Antigravity"
        case .varun: return "Varun Mohan"
        }
    }
    var profile: URL { URL(string: "https://x.com/" + handle)! }
}

struct PublicPost: Codable {
    let channel: Channel
    let id: String
    let text: String
    let published: Date
    var link: URL { channel.profile.appendingPathComponent("status").appendingPathComponent(id) }
}

/// Only read original text for an allowlisted author. The HTML in a feed is
/// never rendered. No supplied URL is ever opened or used to make requests.
final class FeedParser: NSObject, XMLParserDelegate {
    enum Failure: Error { case invalid, unavailable }
    private let channel: Channel
    private var item: [String: String]?
    private var field = ""
    private var results: [PublicPost] = []
    private let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return f
    }()

    init(_ channel: Channel) { self.channel = channel }

    func parse(_ data: Data) throws -> [PublicPost] {
        guard data.count <= 1_500_000, let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { throw Failure.invalid }
        results = []
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), !results.isEmpty else { throw Failure.invalid }
        return results
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if name == "item" { item = [:] }
        field = name
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        item?[field, default: ""] += string
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        item?[field, default: ""] += String(decoding: CDATABlock, as: UTF8.self)
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        field = ""
        guard name == "item", let row = item else { return }
        item = nil
        func value(_ key: String) -> String { row[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let id = value("guid")
        guard value("dc:creator").lowercased() == "@" + channel.handle,
              let link = URL(string: value("link")),
              link.path.lowercased() == "/\(channel.handle)/status/\(id)",
              id.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil,
              let published = date.date(from: value("pubDate")),
              !value("title").hasPrefix("RT by ") else { return }
        let description = value("description")
        let raw = description.isEmpty ? value("title") : description
        let text = raw.replacingOccurrences(of: #"(?is)<(?:hr\b|blockquote\b).*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>|</p>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { results.append(PublicPost(channel: channel, id: id, text: String(text.prefix(7500)), published: published)) }
    }
}

struct FeedResult {
    var posts: [PublicPost] = []
    var failed: [Channel] = []
}

enum FeedClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config)
    }()

    static func fetch(_ channels: [Channel], backup: Bool) async -> FeedResult {
        await withTaskGroup(of: (Channel,[PublicPost]?).self) { group in
            for channel in channels {
                group.addTask {
                    let host = backup ? "www.xitter.cf" : "www.nitter.cf"
                    let url = URL(string: "https://\(host)/\(channel.handle)/with_replies/rss")!
                    do {
                        let (data, response) = try await session.data(from: url)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FeedParser.Failure.unavailable }
                        return (channel, try FeedParser(channel).parse(data))
                    } catch { return (channel, nil) }
                }
            }
            var result = FeedResult()
            for await (channel, items) in group {
                if let items { result.posts += items }
                else { result.failed.append(channel) }
            }
            return result
        }
    }
}

/// A successful fetch of an unchanged feed is a success. A partial fetch
/// cannot hide a failing source, and an unrelated failure cannot increment it.
struct ConnectionHealth {
    private(set) var attempts: [String: Int] = [:]
    mutating func record(_ key: String, success: Bool) {
        if success { attempts.removeValue(forKey: key) }
        else { attempts[key] = min(3, (attempts[key] ?? 0) + 1) }
    }
    var blocked: [String] { attempts.filter { $0.value >= 3 }.keys.sorted() }
    var highest: Int { attempts.values.max() ?? 0 }
}
