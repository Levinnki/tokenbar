import Foundation

@main enum MarkSceneChecks {
    static func main() {
        let scene = MarkScene()
        let wings = Set("^vwm".utf8)
        let interval = MarkScene.interval
        precondition(abs(interval - 13.78) < 1e-9, "A 10s half turn must precede 3.78s of flight")

        for offset in [0.0, interval] {
            func span(_ seconds: Double) -> Double {
                scene.draw(elapsed:offset + seconds)
                let xs = scene.dots.filter { $0.glyph != 46 && $0.glyph != 43 }.map(\.x)
                return xs.max()! - xs.min()!
            }
            for time in [0.0, 10] {
                precondition(span(time) > 125, "Front and rear must span the full mark")
                precondition(scene.dots.count > 500)
                precondition(scene.dots.contains { $0.strength < 160 })
                precondition(scene.dots.contains { $0.strength > 230 })
                precondition(!scene.dots.contains { wings.contains($0.glyph) })
            }
            for time in [5.0] {
                let width = span(time)
                precondition(width > 8 && width < 55, "Edge views must have visible depth")
            }
            scene.draw(elapsed:offset + 10 + 3.78 / 2)
            if offset == 0 {
                precondition(scene.dots.count == Flock.birds.count)
                precondition(scene.dots.allSatisfy { wings.contains($0.glyph) })
            } else {
                precondition((70..<Flock.birds.count / 2).contains(scene.dots.count))
                precondition(!scene.dots.contains { wings.contains($0.glyph) })
            }
        }

        scene.draw(elapsed:0)
        let first = scene.dots
        for tick in 1...Int(2 * interval * 60) {
            let previous = scene.dots
            let time = Double(tick)/60
            scene.draw(elapsed:time)
            let t = time.truncatingRemainder(dividingBy: interval)
            // The extruded sides have fewer visible characters than a face.
            let facing = abs(cos(min(10, t) * .pi / 10))
            let dissolving = time > interval && t > 10
            let minimum = dissolving ? 70 : (facing > 0.4 ? 500 : 200)
            precondition(scene.dots.count > minimum && previous != scene.dots,
                         "Missing or frozen frame at tick \(tick)")
            for dot in scene.dots {
                precondition(dot.x >= 2 && dot.x <= MarkScene.width - 2)
                precondition(dot.y >= 3.5 && dot.y <= MarkScene.height - 3.5)
                precondition((1...256).contains(dot.strength) && (33...126).contains(dot.glyph))
                if t <= 10 { precondition(!wings.contains(dot.glyph), "Premature takeoff") }
            }
        }
        scene.draw(elapsed:2 * interval)
        precondition(first == scene.dots)
    }
}
