import Foundation

@main enum DataChecks {
    struct Result: Encodable {
        let samples: [Sample]
        let codex: Quota?
        let agy: [Quota]
        let issues: [String]
    }
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let scanner = MeterReader(home: root)
        let first = scanner.scan()
        let second = scanner.scan()
        guard first.samples.count == second.samples.count else { fatalError("Unstable cache") }
        let limits = try agyQuotas(Data(contentsOf: root.appendingPathComponent("limits.json")), checked: Date())
        let result = Result(samples: second.samples, codex: second.codex, agy: limits, issues: second.issues)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        FileHandle.standardOutput.write(try encoder.encode(result))
    }
}
