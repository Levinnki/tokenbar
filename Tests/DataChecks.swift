import Foundation

@main enum DataChecks {
    struct Check: Decodable {
        let at: Double
        let minimum: Int
    }
    struct Result: Encodable {
        let samples: [Sample]
        let codex: [Quota]
        let agy: [Quota]
        let issues: [String]
        let reminders: [[String]]
    }
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let scanner = MeterReader(home: root)
        let first = scanner.scan()
        let second = scanner.scan()
        guard first.samples.count == second.samples.count else { fatalError("Unstable cache") }
        let limits = try agyQuotas(Data(contentsOf: root.appendingPathComponent("limits.json")), checked: Date())
        let checks = try JSONDecoder().decode([Check].self, from: Data(CommandLine.arguments[2].utf8))
        var sent = [String: Date]()
        let reminders = checks.map { check -> [String] in
            let due = CodexReminder.due(in: second.codex, minimum: check.minimum,
                                       now: Date(timeIntervalSince1970: check.at), sent: sent)
            for entry in due { sent[entry.key] = entry.reset }
            return due.map(\.key)
        }
        let result = Result(samples: second.samples, codex: second.codex, agy: limits, issues: second.issues,
                            reminders: reminders)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        FileHandle.standardOutput.write(try encoder.encode(result))
    }
}
