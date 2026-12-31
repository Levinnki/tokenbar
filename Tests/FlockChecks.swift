import Foundation
import CoreGraphics

@main enum FlockChecks {
    static func checkMotion(start: Double) {
        func probe(_ x: Double, _ y: Double) -> Flock.Bird {
            let cell = Flock.Cell(x:x, y:y, code:65)
            return Flock.Bird(openAI:cell, agy:cell, secondary:false,
                              along:0, spread:0, phase:0, lane:0)
        }
        var yaw = [Double]()
        var pitch = [Double]()
        for tick in 0...171 {
            let frame = Flock.Frame(elapsed:start + Double(tick)/60, still:false)
            func offset(_ x: Double, _ y: Double) -> SIMD2<Double> {
                let p = frame.sample(probe(x,y))!.position
                return SIMD2(p.x-Flock.width/2, p.y-Flock.height/2)
            }
            let left = offset(-50,0), right = offset(50,0)
            let top = offset(0,-50), bottom = offset(0,50)
            precondition(abs(left.y) < 1e-8 && abs(right.y) < 1e-8,
                         "The central X axis must stay horizontal at \(start + Double(tick)/60)")
            // Opposite radii have different perspective scales. Normalizing
            // their difference cancels the common foreshortening factor.
            yaw.append(6 * (right.x + left.x) / (right.x - left.x))
            pitch.append(6 * (bottom.y + top.y) / (bottom.y - top.y))
        }
        precondition(yaw.max()! > 0.5 && yaw.min()! < -0.5, "The mark must rotate through front view")
        precondition(pitch.allSatisfy { abs($0) < 1e-9 }, "The logo must stay upright")
        precondition(zip(yaw,yaw.dropFirst()).allSatisfy { a, b in b < a && a-b < 0.008 },
                     "Yaw must advance slowly in one direction without pausing")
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
        for start in [0.0, 6.0] {
            var previous = 1.0
            for tick in 0..<360 {
                let t = Double(tick)/60
                let frame = Flock.Frame(elapsed:start+t, still:false)
                precondition(frame.isAGY == ((start == 6) != (t >= 4.425)))
                let level = frame.relief
                precondition((0...1).contains(level) && abs(level-previous) < 0.2)
                if t <= 2.85 { precondition(level == 1) }
                if tick == 265 || tick == 266 { precondition(level == 0) }
                if t < 4.425 { precondition(level <= previous) }
                else { precondition(level >= previous) }
                previous = level
                if t <= 2.85 {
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
            let air = Flock.Frame(elapsed:start+4.425, still:false)
            precondition(air.relief == 0)
            let still = Flock.Frame(elapsed:start+5, still:true)
            precondition(still.isAGY == (start == 6) && still.relief == 0 && still.pose.rotate(v) == v)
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
            let before = Flock.Frame(elapsed:start+6-1e-6, still:false)
            let after = Flock.Frame(elapsed:start+6, still:false)
            precondition(before.isAGY == after.isAGY)
            for axis in [SIMD3<Double>(1,0,0), SIMD3<Double>(0,1,0)] {
                let delta = before.pose.rotate(axis) - after.pose.rotate(axis)
                precondition(abs(delta.x)+abs(delta.y)+abs(delta.z) < 1e-4)
            }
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

        let first = points(0)
        let second = points(Flock.interval)
        precondition(first.count >= 600 && second.count >= 500 && first.count != second.count)
        precondition(signature(0) == signature(Flock.interval*2))
        precondition(signature(0) != signature(1))
        precondition(signature(6) != signature(7))
        precondition(signature(0,still:true) == signature(4,still:true))
        precondition(signature(6,still:true) == signature(10,still:true))
        for mark in [first, second] {
            let middle = mark.map(\.position.x).reduce(0,+) / Double(mark.count)
            precondition(abs(middle-Flock.width/2) < 2)
            precondition(mark.allSatisfy { abs($0.position.x-Flock.width/2) < 70 })
        }
        let wings = Set("^vwm".utf8)
        for time in [4.425,10.425] {
            let air = points(time)
            precondition(air.count == Flock.birds.count && air.allSatisfy { wings.contains($0.glyph) })
        }
        for tick in 0..<720 {
            for item in points(Double(tick)/60) {
                precondition((33...126).contains(item.glyph))
                precondition((1...Flock.width-1).contains(item.position.x))
                precondition((2...Flock.height-2).contains(item.position.y))
            }
        }
        checkMotion(start:0)
        checkMotion(start:6)
        checkProjection()
    }
}
