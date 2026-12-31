import Foundation

@main
struct ResetChecks {
    struct Input: Decodable {
        let saved: [ResetNotice]
        let posts: [ResetPost]
        let now: Date
        let ticks: [Int]
    }

    struct Output: Encodable {
        let notices: [ResetNotice]
        let animated: [String]
        let reduced: [String]
    }

    static func main() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let input = try decoder.decode(Input.self, from: FileHandle.standardInput.readDataToEndOfFile())
        let output = Output(
            notices: mergeNotices(input.saved, posts: input.posts, now: input.now),
            animated: input.ticks.map { logoFrame($0, reducedMotion: false) },
            reduced: input.ticks.map { logoFrame($0, reducedMotion: true) }
        )
        FileHandle.standardOutput.write(try JSONEncoder().encode(output))
    }
}
