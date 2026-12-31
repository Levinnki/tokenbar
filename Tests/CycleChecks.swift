import Foundation

@main enum CycleChecks {
    typealias Cycle = Flock.Cycle
    typealias Vector = SIMD3<Double>
    static let halfTurn = Double.pi

    static func near(_ actual: Double, _ expected: Double, at time: Double) {
        precondition(abs(actual - expected) < 1e-10,
                     "At \(time)s expected \(expected), got \(actual)")
    }

    static func checkAxes(start: Double) {
        let front = Vector(0, 0, 1), right = Vector(1, 0, 0), up = Vector(0, 1, 0)
        for (quarter, direction) in [front, right, -front].enumerated() {
            let time = start + Double(quarter) * 5
            let pose = Cycle(elapsed: time).pose
            let facing = pose.rotate(front), vertical = pose.rotate(up)
            for axis in 0..<3 {
                near(facing[axis], direction[axis], at: time)
                near(vertical[axis], up[axis], at: time)
            }
        }
    }

    static func checkSegment(start: Double, agy: Bool) {
        checkAxes(start: start)
        var previous = Cycle(elapsed: start)
        for tick in 0...826 { // Last 60 Hz sample before 13.78 seconds.
            let local = Double(tick) / 60
            let time = start + local
            let cycle = Cycle(elapsed: time)
            precondition(cycle.agy == agy && cycle.pose.pitch == 0, "Wrong mark or tilt at \(time)s")
            if tick <= 600 {
                precondition(cycle.flight == 0, "Early departure at \(time)s")
                near(cycle.pose.yaw, halfTurn * local / 10, at: time)
                if tick > 0 {
                    near(cycle.pose.yaw - previous.pose.yaw, halfTurn / 600, at: time)
                }
            } else {
                near(cycle.pose.yaw, halfTurn, at: time)
                precondition(cycle.flight > previous.flight && cycle.flight < 1)
                near(cycle.flight, (local - 10) / 3.78, at: time)
            }
            previous = cycle
        }

        let end = start + 10
        precondition(Cycle(elapsed: end.nextDown).flight == 0)
        precondition(Cycle(elapsed: end.nextUp).flight > 0)
        let boundary = start + 13.78
        let last = Cycle(elapsed: boundary.nextDown)
        precondition(last.agy == agy && last.flight < 1)
        near(last.flight, 1, at: boundary.nextDown)
        near(last.pose.yaw, halfTurn, at: boundary.nextDown)
        for time in [boundary, boundary.nextUp] {
            let next = Cycle(elapsed: time)
            precondition(next.agy != agy && next.flight == 0)
            near(next.pose.yaw, 0, at: time)
        }
    }

    static func main() {
        checkSegment(start: 0, agy: false)
        checkSegment(start: 13.78, agy: true)
        precondition(Cycle.turnDuration == 10 && Cycle.flightDuration == 3.78)
        precondition(Cycle.interval == Cycle.turnDuration + Cycle.flightDuration)
        for time in [-1.0, Double.nan, Double.infinity, -Double.infinity, 27.56, 55.12] {
            let cycle = Cycle(elapsed: time)
            precondition(!cycle.agy && cycle.flight == 0)
            precondition(cycle.pose.pitch == 0 && cycle.pose.yaw == 0)
        }
        for time in [5.0, 11.89, 18.78, 25.67] {
            let first = Cycle(elapsed: time), repeated = Cycle(elapsed: time + 55.12)
            precondition(first.agy == repeated.agy)
            near(repeated.pose.yaw, first.pose.yaw, at: time)
            near(repeated.flight, first.flight, at: time)
        }
    }
}
