import Foundation
import SQLite3

struct Quota: Codable {
    let name: String
    let remaining: Double
    let reset: Date?
    let checked: Date
    var windowMinutes: Int?

    func current(at now: Date) -> Bool {
        if let reset { return reset > now }
        return now.timeIntervalSince(checked) < Double(windowMinutes ?? 10080) * 60
    }
}

struct Readout {
    var samples: [Sample] = []
    var codex: [Quota] = []
    var issues: [String] = []
    var missing = Set<Source>()
    var updated = Date()
}

private enum ReadFailure: Error { case database, log, format, cli }

private func isoDate(_ text: String) -> Date? {
    if let d = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return d }
    return try? Date.ISO8601FormatStyle().parse(text)
}

private func query(_ url: URL, _ sql: String, row: (OpaquePointer) throws -> Void) throws {
    // An inactive WAL-mode agy file may have no sidecars. Immutable mode avoids
    // creating them. Use the regular read-only connection for live databases.
    let fm = FileManager.default
    let immutable = !fm.fileExists(atPath: url.path + "-wal") &&
        !fm.fileExists(atPath: url.path + "-shm") && !fm.fileExists(atPath: url.path + "-journal")
    let path = immutable ? url.absoluteString + "?immutable=1" : url.path
    var db: OpaquePointer?
    let status = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
    defer { sqlite3_close(db) }
    guard status == SQLITE_OK else { throw ReadFailure.database }
    sqlite3_busy_timeout(db, 450)
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
          let stmt = statement else { throw ReadFailure.database }
    defer { sqlite3_finalize(stmt) }
    while true {
        switch sqlite3_step(stmt) {
        case SQLITE_ROW: try row(stmt)
        case SQLITE_DONE: return
        default: throw ReadFailure.database
        }
    }
}

// agy CLI 1.6 stores a protobuf timestamp and usage in steps.metadata.
// Walk only the fields we need, never decode prompts, payloads or tool output.
private struct WireFields {
    var ints: [Int: Int64] = [:]
    var bytes: [Int: Data] = [:]

    init(_ data: Data, keep: Set<Int> = []) throws {
        var cursor = data.startIndex
        func variable() throws -> Int64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard cursor < data.endIndex else { throw ReadFailure.format }
                let byte = data[cursor]
                cursor += 1
                guard shift < 63 || byte < 2 else { throw ReadFailure.format }
                value |= UInt64(byte & 127) << shift
                if byte < 128 { return Int64(bitPattern: value) }
            }
            throw ReadFailure.format
        }
        while cursor < data.endIndex {
            let tag = try variable()
            guard tag > 7 else { throw ReadFailure.format }
            let number = Int(tag >> 3)
            let count: Int
            switch tag & 7 {
            case 0: ints[number] = try variable(); continue
            case 1: count = 8
            case 2: count = Int(try variable())
            case 5: count = 4
            default: throw ReadFailure.format
            }
            guard count >= 0, count <= data.endIndex - cursor else { throw ReadFailure.format }
            if keep.contains(number) { bytes[number] = data[cursor..<(cursor + count)] }
            cursor += count
        }
    }
}

func agyStep(_ data: Data) throws -> Sample? {
    let fields = try WireFields(data, keep: [1, 9])
    guard let raw = fields.bytes[9] else { return nil }
    let usage = try WireFields(raw).ints
    // 2 = fresh input, 3 = total output (including thinking), 5 = cache read.
    let values = [2, 3, 5].map { usage[$0] ?? 0 }
    guard values.allSatisfy({ (0...1_000_000_000).contains($0) }),
          let stamp = fields.bytes[1], let seconds = try WireFields(stamp).ints[1],
          seconds > 0 else { throw ReadFailure.format }
    let tokens = values.reduce(0, +)
    guard tokens > 0 else { return nil }
    return Sample(source: .agy, at: Date(timeIntervalSince1970: Double(seconds)), tokens: tokens)
}

func volcanoSamples(_ url: URL) throws -> [Sample] {
    // OpenCode v2 stores the cost of compactions separately from assistant turns.
    // Only request counters, never message text. Cache hits are disjoint from input.
    let sql = """
        SELECT time_created,
            coalesce(json_extract(data,'$.tokens.input'),0)
          + coalesce(json_extract(data,'$.tokens.output'),0)
          + coalesce(json_extract(data,'$.tokens.reasoning'),0)
          + coalesce(json_extract(data,'$.tokens.cache.read'),0)
          + coalesce(json_extract(data,'$.tokens.cache.write'),0)
        FROM session_message
        WHERE type IN ('assistant','compaction')
          AND json_extract(data,'$.model.providerID')='volcengine'
          AND json_type(data,'$.tokens')='object'
        """
    var result: [Sample] = []
    try query(url, sql) { row in
        let amount = sqlite3_column_int64(row, 1)
        if amount > 0 {
            let seconds = Double(sqlite3_column_int64(row, 0)) / 1000
            result.append(Sample(source: .volcano, at: Date(timeIntervalSince1970: seconds), tokens: amount))
        }
    }
    return result
}

private struct CodexEvent: Decodable {
    struct Payload: Decodable {
        struct Info: Decodable {
            struct Usage: Decodable { let total_tokens: Int64? }
            let total_token_usage: Usage?
            let last_token_usage: Usage?
        }
        struct Limits: Decodable {
            struct Window: Decodable {
                let used_percent: Double?
                let resets_at: Double?
                let window_minutes: Int?
            }
            let limit_id: String?
            let primary: Window?
            let secondary: Window?

            // Keep both windows from one event, even when their order changes.
            func snapshot(at date: Date) -> [Quota] {
                let windows = [primary, secondary].compactMap { $0 }
                return [10080, 300].compactMap { minutes in
                    guard let window = windows.first(where: { $0.window_minutes == minutes }),
                          let used = window.used_percent, (0...100).contains(used) else { return nil }
                    return Quota(name: minutes == 10080 ? "GPT · Codex" : "GPT · Codex 5h",
                                 remaining: (100 - used) / 100,
                                 reset: window.resets_at.map(Date.init(timeIntervalSince1970:)),
                                 checked: date, windowMinutes: minutes)
                }
            }
        }
        let type: String
        let info: Info?
        let rate_limits: Limits?
    }
    let timestamp: String
    let type: String
    let payload: Payload
}

private final class Rollout {
    let decoder = JSONDecoder()
    var previous: Int64?
    var quotas: [Quota] = []
    var samples: [Sample] = []

    func consume(_ line: Data) {
        guard let event = try? decoder.decode(CodexEvent.self, from: line),
              event.type == "event_msg", event.payload.type == "token_count",
              let at = isoDate(event.timestamp) else { return }
        if let limits = event.payload.rate_limits, (limits.limit_id ?? "codex") == "codex",
           at >= (quotas.first?.checked ?? .distantPast) {
            let snapshot = limits.snapshot(at: at)
            if !snapshot.isEmpty { quotas = snapshot }
        }
        guard let info = event.payload.info else { return }
        let cumulative = info.total_token_usage?.total_tokens
        if let total = cumulative, total == previous { return }
        // A fork can inherit a large cumulative count on its first event.
        // An unchanged total is just a quota update.
        let prior = previous ?? 0
        previous = cumulative
        guard (cumulative ?? 0) >= 0 else { return }
        let delta = (cumulative ?? 0) >= prior ? (cumulative ?? 0) - prior : (cumulative ?? 0)
        let tokens = info.last_token_usage?.total_tokens ?? delta
        if tokens > 0 { samples.append(Sample(source: .codex, at: at, tokens: tokens)) }
    }
}

func codexSamples(_ url: URL) throws -> ([Sample], [Quota]) {
    let reader = Rollout()
    let ok = readTokenLines(url.path, url.pathExtension == "zst" ? 1 : 0,
                            Unmanaged.passUnretained(reader).toOpaque()) { ctx, bytes, size in
        guard let ctx, let bytes else { return }
        Unmanaged<Rollout>.fromOpaque(ctx).takeUnretainedValue().consume(Data(bytes: bytes, count: size))
    }
    guard ok == 1 else { throw ReadFailure.log }
    return (reader.samples, reader.quotas)
}

func agyQuotas(_ data: Data, checked: Date) throws -> [Quota] {
    struct Reply: Decodable {
        struct Command: Decodable {
            struct Body: Decodable {
                struct Group: Decodable {
                    struct Bucket: Decodable {
                        let window: String
                        let remaining_fraction: Double?
                        let reset_time: String?
                    }
                    let name: String
                    let buckets: [Bucket]
                }
                let groups: [Group]
            }
            let data: Body
        }
        let command: Command
    }
    let groups = try JSONDecoder().decode(Reply.self, from: data).command.data.groups
    let quotas = groups.compactMap { group -> Quota? in
        guard let week = group.buckets.first(where: { $0.window == "weekly" }),
              let left = week.remaining_fraction, (0...1).contains(left) else { return nil }
        let name = group.name.replacingOccurrences(of: " Models", with: "")
            .replacingOccurrences(of: " models", with: "").replacingOccurrences(of: " and ", with: " / ")
        return Quota(name: "AGY · " + name, remaining: left, reset: week.reset_time.flatMap(isoDate), checked: checked)
    }
    guard !quotas.isEmpty else { throw ReadFailure.format }
    return quotas
}

let agyExecutable = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy")

func requestAgyQuotas() throws -> [Quota] {
    let process = Process()
    process.executableURL = agyExecutable
    process.arguments = ["usage", "--json"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    try process.run()
    if finished.wait(timeout: .now() + 20) == .timedOut {
        if process.isRunning { process.terminate() }
        throw ReadFailure.cli
    }
    guard process.terminationStatus == 0 else { throw ReadFailure.cli }
    return try agyQuotas(pipe.fileHandleForReading.readDataToEndOfFile(), checked: Date())
}

private func readAgy(_ url: URL) throws -> [Sample] {
    var result: [Sample] = []
    try query(url, "SELECT metadata,status,length(step_payload) FROM steps WHERE step_type=15") { row in
        guard let raw = sqlite3_column_blob(row, 0) else { return }
        let data = Data(bytes: raw, count: Int(sqlite3_column_bytes(row, 0)))
        if let sample = try agyStep(data) {
            result.append(sample)
        } else if [3, 8].contains(sqlite3_column_int(row, 1)),
                  let stamp = try WireFields(data, keep: [1]).bytes[1],
                  let seconds = try WireFields(stamp).ints[1] {
            // Fallback for a response without counters. Only the stored payload's
            // byte length is requested, so unseen context cannot be recovered.
            let bytes = sqlite3_column_int64(row, 2)
            if bytes > 0 {
                result.append(Sample(source: .agy, at: Date(timeIntervalSince1970: Double(seconds)), tokens: (bytes + 2) / 3))
            }
        }
    }
    return result
}

/// Used by one utility queue. Keep only counts and timestamps between refreshes.
final class MeterReader: @unchecked Sendable {
    private let lock = NSLock()
    private struct Stamp: Equatable {
        let modified: Date?
        let size: Int?
        init(_ url: URL) {
            let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            modified = attrs?.contentModificationDate
            size = attrs?.fileSize
        }
    }
    private struct Cached {
        let stamp: [Stamp]
        let samples: [Sample]
        let quotas: [Quota]
    }
    private var cache: [URL: Cached] = [:]
    private let fm = FileManager.default
    private let home: URL
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    private func files(under folder: URL, matching: (URL) -> Bool) -> [URL] {
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        return enumerator.compactMap { ($0 as? URL).flatMap { matching($0) ? $0 : nil } }
    }

    private func rollouts() -> [URL] {
        var byName: [String: URL] = [:]
        for root in [".codex/sessions", ".codex/archived_sessions"] {
            let found = files(under: home.appendingPathComponent(root)) {
                $0.lastPathComponent.hasSuffix(".jsonl") || $0.lastPathComponent.hasSuffix(".jsonl.zst")
            }
            for url in found {
                let name = url.lastPathComponent.replacingOccurrences(of: ".zst", with: "")
                if byName[name] == nil || url.pathExtension == "jsonl" { byName[name] = url }
            }
        }
        return Array(byName.values)
    }

    private func agyConversations() -> [URL] {
        let t3 = home.appendingPathComponent(".t3/userdata/providers/antigravity")
        let profiles = (try? fm.contentsOfDirectory(at: t3, includingPropertiesForKeys: nil)) ?? []
        let roots = [home.appendingPathComponent(".gemini/antigravity-cli/conversations")] +
            profiles.map { $0.appendingPathComponent("antigravity-acp/conversations") }
        var byID: [String: URL] = [:]
        for root in roots {
            for url in files(under: root, matching: { $0.pathExtension == "db" }) {
                byID[url.lastPathComponent] = url
            }
        }
        return Array(byID.values)
    }

    func scan() -> Readout {
        lock.lock()
        defer { lock.unlock() }
        var readout = Readout()
        var fresh: [URL: Cached] = [:]
        func load(_ source: Source, _ name: String, _ paths: [URL]) {
            var failed = 0
            for url in paths {
                let stamp = [Stamp(url)] + (source == .codex ? [] : [Stamp(URL(fileURLWithPath: url.path + "-wal"))])
                do {
                    let entry: Cached
                    if let old = cache[url], old.stamp == stamp { entry = old }
                    else {
                        let rows: ([Sample], [Quota])
                        switch source {
                        case .codex: rows = try codexSamples(url)
                        case .agy: rows = (try readAgy(url), [])
                        case .volcano: rows = (try volcanoSamples(url), [])
                        }
                        entry = Cached(stamp: stamp, samples: rows.0, quotas: rows.1)
                    }
                    fresh[url] = entry
                    readout.samples.append(contentsOf: entry.samples)
                    if let q = entry.quotas.first, q.checked > (readout.codex.first?.checked ?? .distantPast) {
                        readout.codex = entry.quotas
                    }
                } catch { failed += 1 }
            }
            if paths.count == failed {
                readout.missing.insert(source)
                readout.issues.append(name + " 数据不可用")
            } else if failed > 0 {
                readout.issues.append(name + " 有 \(failed) 份记录暂时无法读取")
            }
        }
        load(.codex, "GPT", rollouts())
        load(.agy, "AGY", agyConversations())
        load(.volcano, "火山", [home.appendingPathComponent(".local/share/opencode/opencode.db")])
        cache = fresh
        readout.updated = Date()
        return readout
    }
}
