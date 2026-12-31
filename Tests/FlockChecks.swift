import Foundation
import CoreGraphics

@main enum FlockChecks {
    static func checkMotion(start: Double) {
        func probe(_ x: Double, _ y: Double) -> Flock.Bird {
            let cell = Flock.Cell(x:x, y:y, code:65)
            return Flock.Bird(openAI:cell, agy:cell, secondary:false,
                              along:0, spread:0, phase:0, lane:0)
        }
        // Exercise the actual projected cells, including the edge-on views
        // where the old left/right perspective ratio divides by zero.
        for tick in 0...600 {
            let time = Double(tick) / 60
            let frame = Flock.Frame(elapsed: start + time, still: false)
            let yaw = time * .pi / 10
            for x in [-50.0, 50.0] {
                let p = frame.sample(probe(x, 0))!.position
                let expected = x * cos(yaw) * 300 / (300 + x * sin(yaw))
                precondition(abs(p.x - Flock.width / 2 - expected) < 1e-8)
                precondition(abs(p.y - Flock.height / 2) < 1e-8)
                let vertical = frame.sample(probe(0, x))!.position
                precondition(abs(vertical.y - Flock.height / 2 - x) < 1e-8)
                precondition(abs(vertical.x - Flock.width / 2) < 1e-8)
            }
        }
    }

    static func checkProjection() {
        let pose = Flock.Pose(pitch:.pi/2, yaw:.pi/2)
        // Rx maps (3,4,5) to (3,-5,4), then Ry maps it to (4,-5,-3).
        let v = SIMD3<Double>(3,4,5)
        let r = pose.rotate(v)
        precondition(abs(r.x-4) < 1e-8 && abs(r.y+5) < 1e-8 && abs(r.z+3) < 1e-8)
        let p = pose.project(v)
        precondition(abs(p.x-1200.0/303) < 1e-8 && abs(p.y+1500.0/303) < 1e-8 && abs(p.z+3) < 1e-8)
        let front = Flock.Pose(pitch:0, yaw:0)
        for z in [300.0, 350.0] {
            let near = front.project(SIMD3(1,-2,z))
            precondition(near.x.isFinite && near.y.isFinite && near.x > 0 && near.y < 0 && near.z == z)
        }
        for start in [0.0, Flock.Cycle.interval] {
            let agy = start > 0
            var previous = 1.0
            for tick in 0..<Int(ceil(Flock.Cycle.interval * 60)) {
                let t = Double(tick)/60
                let frame = Flock.Frame(elapsed:start+t, still:false)
                precondition(frame.isAGY == (agy != (t >= 11.89)))
                let level = frame.relief
                precondition((0...1).contains(level) && abs(level-previous) < 0.2)
                if t <= 10 { precondition(level == 1) }
                if (11.88...11.92).contains(t) { precondition(level == 0) }
                if t < 11.89 { precondition(level <= previous) }
                else { precondition(level >= previous) }
                previous = level
                if t <= 10 {
                    for bird in Flock.birds {
                        if frame.isAGY && bird.secondary { continue }
                        let cell = frame.isAGY ? bird.agy : bird.openAI
                        let q = frame.pose.project(SIMD3(cell.x,cell.y,0))
                        let point = frame.sample(bird)!
                        precondition(abs(point.position.x-Flock.width/2-q.x) < 1e-8)
                        precondition(abs(point.position.y-Flock.height/2-q.y) < 1e-8)
                    }
                }
            }
            precondition(previous > 0.95)
            let air = Flock.Frame(elapsed:start+11.89, still:false)
            precondition(air.relief == 0)
            let still = Flock.Frame(elapsed:start+12, still:true)
            precondition(still.isAGY == agy && still.relief == 0 && still.pose.rotate(v) == v)
            for bird in Flock.birds {
                let point = still.sample(bird)
                if still.isAGY && bird.secondary {
                    precondition(point == nil)
                } else {
                    let cell = still.isAGY ? bird.agy : bird.openAI
                    precondition(point?.glyph == cell.code)
                    precondition(point?.position == CGPoint(x:Flock.width/2+cell.x,y:Flock.height/2+cell.y))
                }
            }
            let before = Flock.Frame(elapsed:start+Flock.Cycle.interval-1e-6, still:false)
            let after = Flock.Frame(elapsed:start+Flock.Cycle.interval, still:false)
            precondition(before.isAGY == after.isAGY)
            for axis in [SIMD3<Double>(1,0,0), SIMD3<Double>(0,1,0)] {
                let delta = before.pose.rotate(axis) - after.pose.rotate(axis)
                precondition(abs(delta.x)+abs(delta.y)+abs(delta.z) < 1e-4)
            }
        }
    }

    static func checkRepeatedTurns() {
        let step = Flock.Cycle.interval
        // Absolute segment boundaries are sensitive to floating-point
        // rounding after multiple laps of the two-logo sequence.
        for count in [1, 2, 11, 13, 43, 86, 101, 1000, 10000] {
            let start = Double(count) * step
            let takeoff = start + Flock.Cycle.turnDuration
            let agy = !count.isMultiple(of: 2)
            let previous = Flock.Cycle(elapsed: start.nextDown)
            precondition(previous.agy != agy && previous.flight > 0.9999 && previous.flight < 1)
            for t in [start, start.nextUp, takeoff.nextDown, takeoff] {
                let cycle = Flock.Cycle(elapsed: t)
                let frame = Flock.Frame(elapsed: t, still: false)
                precondition(cycle.agy == agy && cycle.flight == 0)
                precondition(frame.isAGY == agy && frame.relief == 1)
            }
            precondition(Flock.Cycle(elapsed: start).pose.yaw == 0)
            precondition(Flock.Cycle(elapsed: takeoff).pose.yaw == .pi)
            precondition(Flock.Cycle(elapsed: takeoff.nextUp).flight > 0)
        }
    }

    static func main() {
        func points(_ seconds: Double, still: Bool = false) -> [Flock.Point] {
            let frame = Flock.Frame(elapsed:seconds, still:still)
            return Flock.birds.compactMap { frame.sample($0) }
        }
        func signature(_ seconds: Double, still: Bool = false) -> [String] {
            points(seconds, still:still).map { "\($0.glyph) \($0.position.x) \($0.position.y)" }
        }

        let interval = Flock.Cycle.interval
        let first = points(0)
        let second = points(interval)
        precondition(first.count >= 600 && second.count >= 500 && first.count != second.count)
        precondition(signature(0) == signature(interval*2))
        precondition(signature(0) != signature(1))
        precondition(signature(interval) != signature(interval+1))
        precondition(signature(0,still:true) == signature(4,still:true))
        precondition(signature(interval,still:true) == signature(interval+12,still:true))
        for mark in [first, second] {
            let middle = mark.map(\.position.x).reduce(0,+) / Double(mark.count)
            precondition(abs(middle-Flock.width/2) < 2)
            precondition(mark.allSatisfy { abs($0.position.x-Flock.width/2) < 70 })
        }
        let wings = Set("^vwm".utf8)
        let air = points(11.89)
        precondition(air.count == Flock.birds.count && air.allSatisfy { wings.contains($0.glyph) })
        let dust = points(interval + 11.89)
        precondition(dust.count > 70 && dust.count < Flock.birds.count / 2)
        precondition(dust.allSatisfy { !wings.contains($0.glyph) })
        precondition(dust.map(\.position.x).max()! - dust.map(\.position.x).min()! > 150)
        for tick in 0..<Int(ceil(2 * interval * 60)) {
            for item in points(Double(tick)/60) {
                precondition((33...126).contains(item.glyph))
                precondition((1...Flock.width-1).contains(item.position.x))
                precondition((2...Flock.height-2).contains(item.position.y))
            }
        }
        checkMotion(start:0)
        checkMotion(start:interval)
        checkProjection()
        checkRepeatedTurns()
    }
}
