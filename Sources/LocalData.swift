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
    var failures: [Source: String] = [:]
    var issues: [String] { Source.allCases.compactMap { failures[$0] } }
    var missing = Set<Source>()
    var updated = Date()
}

private enum ReadFailure: Error { case database, log, format, cli }

private func isoDate(_ text: String) -> Date? {
    if let d = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return d }
    return try? Date.ISO8601FormatStyle().parse(text)
}

private func withDatabase<T>(_ url: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
    // An inactive WAL-mode agy file may have no sidecars. Immutable mode avoids
    // creating them. Use the regular read-only connection for live databases.
    let fm = FileManager.default
    let immutable = !fm.fileExists(atPath: url.path + "-wal") &&
        !fm.fileExists(atPath: url.path + "-shm") && !fm.fileExists(atPath: url.path + "-journal")
    let path = immutable ? url.absoluteString + "?immutable=1" : url.path
    var db: OpaquePointer?
    let status = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
    defer { sqlite3_close(db) }
    guard status == SQLITE_OK, let connection = db else { throw ReadFailure.database }
    sqlite3_busy_timeout(connection, 450)
    return try body(connection)
}

private func rows(_ db: OpaquePointer, _ sql: String, row: (OpaquePointer) throws -> Void) throws {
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

private func query(_ url: URL, _ sql: String, row: (OpaquePointer) throws -> Void) throws {
    try withDatabase(url) { db in try rows(db, sql, row: row) }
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

// AGY CLI: CortexStepMetadata.model_info is a ModelInfo. Prefer the
// actual name over a numeric enum. Do not infer the model from quota groups.
private func agyModel(_ fields: WireFields, usage: [Int: Int64] = [:]) -> String? {
    let info = fields.bytes[24].flatMap { try? WireFields($0, keep: [8, 12, 20]) }
    for key in [8, 12, 20] {
        guard let data = info?.bytes[key], data.count <= 160,
              let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
        return value
    }
    if let id = [usage[1], fields.ints[11], info?.ints[1]].compactMap({ $0 }).first(where: { $0 > 0 }) {
        return "agy-\(id)"
    }
    return nil
}

func agyStep(_ data: Data) throws -> Sample? {
    let fields = try WireFields(data, keep: [1, 9, 24])
    guard let raw = fields.bytes[9] else { return nil }
    let usage = try WireFields(raw).ints
    // 2 = fresh input, 3 = total output (including thinking), 5 = cache read.
    let values = [2, 3, 5].map { usage[$0] ?? 0 }
    guard values.allSatisfy({ (0...1_000_000_000).contains($0) }),
          let stamp = fields.bytes[1], let seconds = try WireFields(stamp).ints[1],
          seconds > 0 else { throw ReadFailure.format }
    let tokens = values.reduce(0, +)
    guard tokens > 0 else { return nil }
    return Sample(source: .agy, at: Date(timeIntervalSince1970: Double(seconds)), tokens: tokens,
                  providerID: "antigravity", modelID: agyModel(fields, usage: usage))
}

private func identifier(_ raw: String?) -> String? {
    guard let raw, raw.utf8.count <= 512 else { return nil }
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty || text.rangeOfCharacter(from: .controlCharacters) != nil ? nil : text
}

// An absent or non-string model label must not discard valid usage counters.
private struct UsageLabel: Decodable {
    let value: String?
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = identifier(try? container.decode(String.self))
    }
}

private func columnText(_ row: OpaquePointer, _ index: Int32) -> String? {
    guard sqlite3_column_type(row, index) == SQLITE_TEXT,
          let raw = sqlite3_column_text(row, index) else { return nil }
    let size = Int(sqlite3_column_bytes(row, index))
    guard (1...512).contains(size) else { return nil }
    return identifier(String(decoding: UnsafeBufferPointer(start: raw, count: size), as: UTF8.self))
}

func opencodeSamples(_ url: URL) throws -> [Sample] {
    try withDatabase(url) { try opencodeRows($0) }
}

private func opencodeRows(_ db: OpaquePointer) throws -> [Sample] {
    // Check the schema explicitly. A locked or damaged modern table should
    // never fall back to stale legacy totals during a migration.
    var modern = false
    try rows(db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name='session_message'") { _ in
        modern = true
    }
    let table = modern ? "session_message" : "message"
    let kind = modern ? "type IN ('assistant','compaction')" : "json_extract(j,'$.role')='assistant'"
    // Paths and identifiers in this query are fixed schema constants.
    func label(_ path: String) -> String {
        "CASE WHEN json_type(j,'\(path)')='text' THEN nullif(trim(json_extract(j,'\(path)')),'') END"
    }
    let provider = label(modern ? "$.model.providerID" : "$.providerID")
    let model = modern ? "coalesce(\(label("$.model.modelID")), \(label("$.model.id")))" : label("$.modelID")
    let sql = """
        WITH records AS (
            SELECT time_created, \(modern ? "type," : "")
                   CASE WHEN json_valid(data) THEN data ELSE '{}' END AS j
            FROM \(table)
        )
        SELECT time_created, \(provider), \(model),
               coalesce(json_extract(j,'$.tokens.input'),0),
               coalesce(json_extract(j,'$.tokens.output'),0),
               coalesce(json_extract(j,'$.tokens.reasoning'),0),
               coalesce(json_extract(j,'$.tokens.cache.read'),0),
               coalesce(json_extract(j,'$.tokens.cache.write'),0)
        FROM records WHERE \(kind) AND json_type(j,'$.tokens')='object'
        """
    var result: [Sample] = []
    try rows(db, sql) { row in
        let timestamp = sqlite3_column_int64(row, 0)
        guard timestamp > 0 else { return }
        var amount: Int64 = 0
        for index: Int32 in 3...7 {
            guard sqlite3_column_type(row, index) == SQLITE_INTEGER else { return }
            let count = sqlite3_column_int64(row, index)
            guard count >= 0, count <= Int64.max - amount else { return }
            amount += count
        }
        guard amount > 0 else { return }
        let provider = columnText(row, 1)
        let source: Source = provider == "volcengine" ? .volcano : .opencode
        result.append(Sample(source: source, at: Date(timeIntervalSince1970: Double(timestamp) / 1000),
                             tokens: amount, providerID: provider, modelID: columnText(row, 2)))
    }
    return result
}

func volcanoSamples(_ url: URL) throws -> [Sample] {
    try opencodeSamples(url).filter { $0.source == .volcano }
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
        let type: String?
        let info: Info?
        let rate_limits: Limits?
        let model_provider: UsageLabel?
        let model: UsageLabel?
    }
    let timestamp: String?
    let type: String
    let payload: Payload
}

private final class Rollout {
    let decoder = JSONDecoder()
    var previous: Int64?
    var providerID: String?
    var modelID: String?
    var quotas: [Quota] = []
    var samples: [Sample] = []

    func consume(_ line: Data) {
        guard let event = try? decoder.decode(CodexEvent.self, from: line) else { return }
        if event.type == "session_meta" {
            providerID = event.payload.model_provider?.value
            modelID = event.payload.model?.value
            return
        }
        if event.type == "turn_context" {
            modelID = event.payload.model?.value ?? modelID
            return
        }
        guard event.type == "event_msg", event.payload.type == "token_count",
              let timestamp = event.timestamp, let at = isoDate(timestamp) else { return }
        if let limits = event.payload.rate_limits, (limits.limit_id ?? "codex") == "codex",
           at >= (quotas.first?.checked ?? .distantPast) {
            let snapshot = limits.snapshot(at: at)
            if !snapshot.isEmpty { quotas = snapshot }
        }
        guard let info = event.payload.info else { return }
        let cumulative = info.total_token_usage?.total_tokens
        if let total = cumulative, total < 0 || total == previous { return }
        // A fork can inherit a large cumulative count on its first event.
        // An unchanged total is just a quota update.
        let prior = previous ?? 0
        previous = cumulative
        let delta = (cumulative ?? 0) >= prior ? (cumulative ?? 0) - prior : (cumulative ?? 0)
        let tokens = info.last_token_usage?.total_tokens ?? delta
        if tokens > 0 {
            samples.append(Sample(source: .codex, at: at, tokens: tokens,
                                  providerID: event.payload.model_provider?.value ?? providerID,
                                  modelID: event.payload.model?.value ?? modelID))
        }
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

func agyQuotas(_ data: Data, checked: Date, includeFiveHour: Bool = false) throws -> [Quota] {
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
    let windows = includeFiveHour ? ["weekly", "5h"] : ["weekly"]
    let quotas = groups.flatMap { group -> [Quota] in
        let name = group.name.replacingOccurrences(of: " Models", with: "")
            .replacingOccurrences(of: " models", with: "").replacingOccurrences(of: " and ", with: " / ")
        return windows.compactMap { window -> Quota? in
            guard let bucket = group.buckets.first(where: { $0.window == window }),
                  let left = bucket.remaining_fraction, (0...1).contains(left) else { return nil }
            return Quota(name: "AGY · " + name, remaining: left, reset: bucket.reset_time.flatMap(isoDate),
                         checked: checked, windowMinutes: window == "5h" ? 300 : 10080)
        }
    }
    guard !quotas.isEmpty else { throw ReadFailure.format }
    return quotas
}

var agyExecutable: URL {
    let fm = FileManager.default
    let local = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy")
    return [local, URL(fileURLWithPath: "/opt/homebrew/bin/agy"), URL(fileURLWithPath: "/usr/local/bin/agy")]
        .first { fm.isExecutableFile(atPath: $0.path) } ?? local
}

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
    return try agyQuotas(pipe.fileHandleForReading.readDataToEndOfFile(), checked: Date(), includeFiveHour: true)
}

private func readAgy(_ url: URL) throws -> [Sample] {
    var result: [Sample] = []
    try query(url, "SELECT metadata,status,length(step_payload) FROM steps WHERE step_type=15") { row in
        guard let raw = sqlite3_column_blob(row, 0) else { return }
        let data = Data(bytes: raw, count: Int(sqlite3_column_bytes(row, 0)))
        if let sample = try agyStep(data) {
            result.append(sample)
        } else if [3, 8].contains(sqlite3_column_int(row, 1)),
                  let fields = try? WireFields(data, keep: [1, 24]), let stamp = fields.bytes[1],
                  let seconds = try WireFields(stamp).ints[1] {
            // Fallback for a response without counters. Only the stored payload's
            // byte length is requested, so unseen context cannot be recovered.
            let bytes = sqlite3_column_int64(row, 2)
            if bytes > 0 {
                result.append(Sample(source: .agy, at: Date(timeIntervalSince1970: Double(seconds)), tokens: (bytes + 2) / 3,
                                     providerID: "antigravity", modelID: agyModel(fields), estimated: true))
            }
        }
    }
    return result
}

private struct ClaudeCandidate {
    let id: String?
    let sample: Sample
}

private struct ClaudeEvent: Decodable {
    struct Message: Decodable {
        struct Usage: Decodable {
            let input_tokens: Int64?
            let output_tokens: Int64?
            let cache_creation_input_tokens: Int64?
            let cache_read_input_tokens: Int64?
        }
        let id: String?
        let model: UsageLabel?
        let usage: Usage?
    }
    let type: String
    let timestamp: String?
    let message: Message?
}

private final class ClaudeCollector {
    let decoder = JSONDecoder()
    var candidates: [ClaudeCandidate] = []
    private var indices: [String: Int] = [:]

    func consume(_ line: Data) {
        guard let event = try? decoder.decode(ClaudeEvent.self, from: line),
              event.type == "assistant",
              let timestamp = event.timestamp, let at = isoDate(timestamp),
              let message = event.message, let usage = message.usage else { return }
        let values = [usage.input_tokens ?? 0, usage.output_tokens ?? 0,
                      usage.cache_creation_input_tokens ?? 0,
                      usage.cache_read_input_tokens ?? 0]
        var total: Int64 = 0
        for value in values {
            guard value >= 0 else { return }
            let (sum, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return }
            total = sum
        }
        guard total > 0 else { return }
        let sample = Sample(source: .claude, at: at, tokens: total,
                            providerID: "anthropic", modelID: message.model?.value)
        add(ClaudeCandidate(id: message.id.flatMap { $0.isEmpty ? nil : $0 }, sample: sample))
    }

    // Apply the same snapshot rule within one log and across cached files.
    func add(_ entry: ClaudeCandidate) {
        if let id = entry.id {
            if let index = indices[id] {
                if entry.sample.tokens > candidates[index].sample.tokens { candidates[index] = entry }
                return
            }
            indices[id] = candidates.count
        }
        candidates.append(entry)
    }
}

private func claudeCandidates(_ url: URL) throws -> [ClaudeCandidate] {
    let collector = ClaudeCollector()
    let ok = readTokenLines(url.path, 0, Unmanaged.passUnretained(collector).toOpaque()) { ctx, bytes, size in
        guard let ctx, let bytes else { return }
        Unmanaged<ClaudeCollector>.fromOpaque(ctx).takeUnretainedValue().consume(Data(bytes: bytes, count: size))
    }
    guard ok == 1 else { throw ReadFailure.log }
    return collector.candidates
}

/// Cache only usage metadata and identifiers needed for deduplication.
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
        let claude: [ClaudeCandidate]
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

    private func claudeFiles() -> [URL] {
        files(under: home.appendingPathComponent(".claude/projects")) {
            $0.pathExtension == "jsonl"
        }.sorted { $0.path < $1.path }
    }

    func scan() -> Readout {
        lock.lock()
        defer { lock.unlock() }
        var readout = Readout()
        var fresh: [URL: Cached] = [:]
        let claudeEntries = ClaudeCollector()
        func load(_ source: Source, _ name: String, _ paths: [URL]) {
            if paths.isEmpty { return }
            var failed = 0
            for url in paths {
                let stamp = [Stamp(url)] + (source == .codex || source == .claude ? [] :
                    [Stamp(URL(fileURLWithPath: url.path + "-wal"))])
                do {
                    let entry: Cached
                    if let old = cache[url], old.stamp == stamp { entry = old }
                    else {
                        let rows: ([Sample], [Quota])
                        var claude: [ClaudeCandidate] = []
                        switch source {
                        case .codex: rows = try codexSamples(url)
                        case .agy: rows = (try readAgy(url), [])
                        case .volcano, .opencode: rows = (try opencodeSamples(url), [])
                        case .claude:
                            claude = try claudeCandidates(url)
                            rows = ([], [])
                        }
                        entry = Cached(stamp: stamp, samples: rows.0, quotas: rows.1, claude: claude)
                    }
                    fresh[url] = entry
                    if source == .claude {
                        entry.claude.forEach(claudeEntries.add)
                    } else {
                        readout.samples.append(contentsOf: entry.samples)
                        if let q = entry.quotas.first, q.checked > (readout.codex.first?.checked ?? .distantPast) {
                            readout.codex = entry.quotas
                        }
                    }
                } catch { failed += 1 }
            }
            if paths.count == failed {
                readout.missing.insert(source)
                readout.failures[source] = name + " 数据不可用"
            } else if failed > 0 {
                readout.failures[source] = name + " 有 \(failed) 份记录暂时无法读取"
            }
        }
        load(.codex, "GPT", rollouts())
        load(.agy, "AGY", agyConversations())
        let root = home.appendingPathComponent(".local/share/opencode")
        if fm.fileExists(atPath: root.path) {
            load(.opencode, "OpenCode", [root.appendingPathComponent("opencode.db")])
        }
        load(.claude, "Claude", claudeFiles())
        readout.samples.append(contentsOf: claudeEntries.candidates.lazy.map(\.sample))
        cache = fresh
        readout.updated = Date()
        return readout
    }
}
