import Foundation

@main enum MarkSceneChecks {
    static func main() {
        let scene = MarkScene()
        let wings = Set("^vwm".utf8)
        precondition(abs(MarkScene.interval - 7.2) < 1e-9)
        for offset in [0.0, MarkScene.interval] {
            scene.draw(elapsed:offset)
            precondition(scene.dots.count > 500)
            precondition(scene.dots.contains { $0.strength < 160 })
            precondition(scene.dots.contains { $0.strength > 230 })
            precondition(!scene.dots.contains { wings.contains($0.glyph) })
            scene.draw(elapsed:offset + MarkScene.interval * 4.425 / Flock.interval)
            precondition(scene.dots.count == Flock.birds.count)
            precondition(scene.dots.allSatisfy { wings.contains($0.glyph) })
        }

        scene.draw(elapsed:0)
        let first = scene.dots
        for tick in 1...864 {
            let previous = scene.dots
            scene.draw(elapsed:Double(tick)/60)
            precondition(scene.dots.count > 500 && previous != scene.dots, "Frozen frame at tick \(tick)")
            for dot in scene.dots {
                precondition(dot.x >= 2 && dot.x <= MarkScene.width - 2)
                precondition(dot.y >= 3.5 && dot.y <= MarkScene.height - 3.5)
                precondition((1...256).contains(dot.strength) && (33...126).contains(dot.glyph))
            }
        }
        scene.draw(elapsed:2 * MarkScene.interval)
        precondition(first == scene.dots)
    }
}
