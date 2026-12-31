import Foundation

@main enum ActiveMarkChecks {
    static func main() {
        typealias Mark = Flock.Mark
        let gw = ServiceID(driver: .opencode, providerID: "team")
        let cases: [(ServiceID, String?, Mark)] = [
            (.codex, "gpt-6.3-astra", .openAI), (gw, "openai/o3-mini", .openAI),
            (.agy, "Claude Sonnet 4.6", .claude), (gw, "anthropic/claude-opus", .claude),
            (.agy, "gemini-4-neon", .gemini), (.agy, "agy-4821", .agy), (.agy, nil, .agy),
            (.volcano, "ds-volc-1214", .deepSeek), (gw, "DeepSeek-V4", .deepSeek),
            (.volcano, "ep-123", .neutral), (gw, "custom-gptology", .neutral),
            (gw, "ep-claudette", .neutral), (.claude, nil, .claude), (.codex, nil, .openAI),
            (.claude, "moonshot-v2", .neutral)
        ]
        for (id, model, expected) in cases {
            precondition(Mark.resolve(id, model: model) == expected, "\(id) \(model ?? "-")")
        }
        func source(_ id: ServiceID, _ name: String, _ at: Double, day: Int64 = 1) -> ServiceUsage {
            let counts = Counts(day: day, week: 12, month: 12)
            let entry = ModelUsage(modelID: name, counts: counts, lastUsed: Date(timeIntervalSince1970: at))
            return ServiceUsage(id: id, name: id.defaultName, counts: counts, models: [entry], balance: nil)
        }
        let older = source(.agy, "gemini-4", 100)
        let latest = source(.volcano, "ds-volc-demo", 200)
        precondition(Mark.rotation([latest, older]) == [.deepSeek, .gemini])
        precondition(Mark.rotation([older, source(.agy, "gemini-3", 99), latest]) == [.deepSeek, .gemini])
        precondition(Mark.rotation([source(.codex, "gpt-6", 99, day: 0)]) == [.neutral])
        precondition(Mark.rotation([]) == [.neutral])

        var playback = Flock.Playback()
        func check(_ t: Double, _ list: [Mark], _ from: Mark, _ to: Mark) {
            let step = playback.advance(elapsed: t, marks: list)
            precondition(step.from == from && step.to == to)
        }
        let pair: [Mark] = [.gemini, .claude]
        check(0, pair, .gemini, .gemini)
        check(9.99, pair, .gemini, .gemini)
        check(10.1, pair, .gemini, .claude)
        check(12, [.openAI] + pair, .gemini, .claude)
        check(13.78, [.openAI] + pair, .claude, .claude)
        check(23.80, [.openAI] + pair, .claude, .openAI)
        check(27.56, [.openAI] + pair, .openAI, .openAI)
        check(37.58, [.openAI] + pair, .openAI, .gemini)
        check(0, [.claude], .claude, .claude)

        let scene = MarkScene()
        var faces = Set<[Int]>()
        let wings = Set("^vwm".utf8)
        for (index, mark) in Mark.allCases.enumerated() {
            let next = Mark.allCases[(index+1) % Mark.allCases.count]
            scene.draw(elapsed: 0, marks: [mark])
            let dots = scene.dots
            precondition(dots.count > (mark == .neutral ? 150 : 430))
            faces.insert(dots.map { Int($0.x * 4) + Int($0.y * 4) * 1000 })
            for time in [0.02, 5, 9.99, 10] {
                scene.draw(elapsed: time, marks: [next])
                precondition(scene.dots.count > 100 && scene.dots != dots)
                precondition(scene.dots.allSatisfy { $0.glyph < 128 && !wings.contains($0.glyph) })
            }
            scene.draw(elapsed: 11.89, marks: [next])
            precondition(scene.dots.count == Flock.birds.count && scene.dots.allSatisfy { wings.contains($0.glyph) })
            scene.draw(elapsed: 13.78, marks: [next])
            precondition(scene.dots != dots)
            let face = scene.dots
            scene.draw(elapsed: 25.67, marks: [next])
            precondition(scene.dots.count > 70 && scene.dots.count < Flock.birds.count / 2)
            precondition(scene.dots.allSatisfy { !wings.contains($0.glyph) })
            scene.draw(elapsed: 27.56, marks: [next])
            precondition(scene.dots.count > face.count * 3 / 4)
        }
        precondition(faces.count == Mark.allCases.count)
    }
}
