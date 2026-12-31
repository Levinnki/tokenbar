import Foundation
struct Query: Decodable {
    let now: Date
    let zone: String
    let samples: [Sample]
    let monthlyYuan: Double?
    let pricePerYi: Double?
}
let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .secondsSince1970
let q = try decoder.decode(Query.self, from: FileHandle.standardInput.readDataToEndOfFile())
let result = summarize(q.samples, now: q.now, timeZone: TimeZone(identifier: q.zone)!,
                       monthlyYuan: q.monthlyYuan ?? 3000, pricePerYi: q.pricePerYi ?? 15)
FileHandle.standardOutput.write(try JSONEncoder().encode(result))
