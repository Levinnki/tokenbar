import Foundation

@main enum LunaRulesChecks {
    struct Input: Decodable {
        let posts: [PublicPost]
        let now: Date
        let response: String?
    }

    static func main() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let input = try decoder.decode(Input.self, from: FileHandle.standardInput.readDataToEndOfFile())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let output: Data
        if let response = input.response {
            let decisions = LunaRules.decode(Data(response.utf8), posts: input.posts, now: input.now)
            let saved = try encoder.encode(decisions)
            let restored = try decoder.decode([LunaDecision]?.self, from: saved)
            output = try encoder.encode(restored?.map {
                LunaDecision(id: $0.id, action: $0.action, day: $0.day)
            })
        } else {
            output = try encoder.encode(LunaRules.candidates(input.posts, now: input.now))
        }
        FileHandle.standardOutput.write(output)
    }
}
