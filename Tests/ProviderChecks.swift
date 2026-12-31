import Foundation

@main enum ProviderChecks {
    struct Result: Encodable {
        let first: [Sample]
        let samples: [Sample]
        let issues: [String]
        let codex: [Quota]
        let volcano: [Sample]?
        let report: Report
    }

    static func main() throws {
        let home = URL(fileURLWithPath: CommandLine.arguments[1])
        let reader = MeterReader(home: home)
        let first = reader.scan()
        let replacement = home.appendingPathComponent("replacement")
        if FileManager.default.fileExists(atPath: replacement.path) {
            try Data(contentsOf: replacement).write(to: home.appendingPathComponent(".claude/projects/a.jsonl"))
        }
        let second = reader.scan()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let legacy = try decoder.decode([Sample].self, from: FileHandle.standardInput.readDataToEndOfFile())
        let report = summarize(second.samples + legacy,
                               now: Date(timeIntervalSince1970: Double(CommandLine.arguments[2])!),
                               timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let db = home.appendingPathComponent(".local/share/opencode/opencode.db")
        let result = Result(first: first.samples, samples: second.samples, issues: second.issues,
                            codex: second.codex, volcano: try? volcanoSamples(db), report: report)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        FileHandle.standardOutput.write(try encoder.encode(result))
    }
}
