import Foundation

/// Two 52-column transcriptions of the product marks. Each non-space character
/// is a landing point. The animation has no image assets or frame cache.
enum Flock {
    private static let blossom = """
                    :+%#%WW#M%*:
                 .*##W##%%%%#W###%: ..:::.
                *WM#*:        :*@WM#W#%#@WM#%+
               WWW*          +%WWWW%++::++%WWWW%.
              W#M:       .+#%#W#*.          .*W#M*
            .*##*     .*#W##%+.               .##W%
         :%#@#M#.    #M#W%+       .+%#M%:       #W%+
       +#W#W*W#W.    W#W       .+##W#W#W#W%:    :W#W
      %#%W:  #@#.    #@#    .*@#%WW+.  :*WW#M%+  WW#
     %##%    ###.    W## :*##W###%:       .*#W###W##
    +#%%     #%#.    #%#@WM#%::*@WM#%:       .+#@WM#.
    WWW:     #WW.    WWWW*:      .*WWWW%+        *WWW+
    %#W.     #W#.    #W#            %#W#MW%+.      #%#*
    %W#+     ###*.   W##            #W#:+%###W+     #W#:
    :#M#     :M#WW%+.#M#            @#M.   +@#M     :#M#
     *#W#.     .+%#W#W#W            #W#.    #W#      W#W
      +#%W*.       +%#@#%*.      .*#M#@.    M#@     .#@#
       .#W###+.       :%#W##*::*#W###W#.    #W#     %W#+
        @WM#W#%#*.       :%#W#%#@*: W#%.    W#%    *W#%
        WWW  +%WWWW*:  .+%WWWW*.    WWW.    WWW  :#WW%
        MW@:    :*@#%#W#MW#+.       %#W.    %#W*MW@#+
        +W##       :*W#%+        :%##W#     #W###%+
         %%##.                +%WW%#*:     +@#*.
          +W#W*.          .+#W#W#*.       .W#W
           .%#@#%%++:::+*WW#M%+.         +W#M.
              +%#W###W###W##%:        .*#W#%
                  .::::. .%#W#%#%%%%W#%#@*.
                            :*%WWWWWW%*:
    """
    private static let antigravity = """
                         :*%M#@#%*:
                       :#W###W###W##+
                     .%#@WM#W#%#@WM#W#.
                    .WWWWWWWWWWWWWWWWWW.
                   .%#W#MW@#%#W#MW@#%#W#.
                   %#W###W###W###W###W###
                  +#@#M#WW%#@#M#WW%#@#M#W*
                 .#W#W#W#W#W#W#W#W#W#W#W#W:
                 %W#M#@#%WW#M#@#%WW#M#@#%W%
                :W###W###W###W###W###W###W#+
                #WM#W#%#@WM#W#%#@WM#W#%#@WM#
               :WWWWWWWWWWWWWWWWWWWWWWWWWWWW+
               #MW@#%#W#MW@#%#W#MW@#%#W#MW@#%
              +##W###W###W###W###W###W###W###*
              M#WW%#@#M#W*:.    .:*#@#M#WW%#@#
             +#W#W#W#W#+            +W#W#W#W#W*
            .#@#%WW#M%.               %#%WW#M#@.
            *W###W##*                  *#W###W#%
           +W#%#@WM*                    +WM#W#%#+
          .WWWWWWW+                      +WWWWWWW:
         .@#%#W#M:                        +#%#W#MW:
        :W###W##.                          :#W###W#+
       *WW%#@#*                              *M#WW%#%
     :#W#W#W#:                                :W#W#W#W+
    *#@#%W#:                                    :#W#M#@*
    +##%+.                                        .*%W%+
    """

    static let stepX = 2.26, stepY = 4.2
    static let width = 212.0
    // The nearer leg of the arch projects to ±65 at the two side views.
    static let height = 136.0
    enum Ink: Int { case solid, shadow, spark }
    struct Cell {
        let x: Double
        let y: Double
        let code: UInt8
    }
    struct Bird {
        let openAI: Cell
        let agy: Cell
        let secondary: Bool
        let along: Double
        let spread: Double
        let phase: Double
        let lane: Double
    }
    struct Point {
        let position: CGPoint
        let glyph: UInt8
        let ink: Ink
    }

    private static func cells(_ art: String) -> [Cell] {
        let rows = art.split(separator: "\n")
        var points = [Cell]()
        for (row, line) in rows.enumerated() {
            for (col, code) in line.utf8.enumerated() where code != 32 {
                points.append(Cell(x: (Double(col)-25.5)*stepX,
                                   y: (Double(row)-Double(rows.count-1)/2)*stepY, code: code))
            }
        }
        return points
    }

    static let birds: [Bird] = {
        let first = cells(blossom)
        let second = cells(antigravity)
        // Some cells share a destination on the less dense mark. Draw those
        // just once after landing, then separate the birds on the next flight.
        return first.enumerated().map { i, cell in
            let index = i * second.count / first.count
            let shared = i > 0 && (i-1) * second.count / first.count == index
            let along = Double((i*137) % first.count) / Double(first.count) * 2-1
            let spread = Double((i*421 + 17*i*i) % 997) / 997 - 0.5
            return Bird(openAI:cell, agy:second[index], secondary:shared, along:along, spread:spread,
                        phase:Double((i*631) % 991)/991, lane:Double(i % 5)-2)
        }
    }()

    private static let wings = Array("^vwvmwv^".utf8)

    /// 3D rotation with cached trig values. Coordinates
    /// are relative to the mark center, +z toward the viewer.
    struct Pose {
        let pitch: Double
        let yaw: Double
        private let cp: Double
        private let sp: Double
        private let cy: Double
        private let sy: Double

        init(pitch: Double, yaw: Double) {
            self.pitch = pitch
            self.yaw = yaw
            self.cp = cos(pitch)
            self.sp = sin(pitch)
            self.cy = cos(yaw)
            self.sy = sin(yaw)
        }

        func rotate(_ v: SIMD3<Double>) -> SIMD3<Double> {
            let y = v.y * cp - v.z * sp
            let z = v.y * sp + v.z * cp
            return SIMD3<Double>(v.x * cy + z * sy, y, -v.x * sy + z * cy)
        }

        func project(_ v: SIMD3<Double>) -> SIMD3<Double> {
            let rotated = rotate(v)
            let scale = 300 / max(300 - rotated.z, 1)
            return SIMD3<Double>(rotated.x * scale, rotated.y * scale, rotated.z)
        }
    }

    /// One full turn about the vertical axis, followed by the flight to the
    /// next mark. Two segments alternate between OpenAI and AGY.
    struct Cycle {
        static let turnDuration: Double = 20.0
        static let flightDuration: Double = 3.78
        static let interval: Double = turnDuration + flightDuration

        let agy: Bool
        let time: Double  // Seconds since this logo finished assembling.
        let pose: Pose
        let flight: Double

        init(elapsed: Double) {
            let seconds = elapsed.isFinite && elapsed > 0 ? elapsed : 0
            // Align the raw clock to absolute segment boundaries so repeated
            // periods cannot drift across a turn or flight boundary.
            var segment = (seconds / Cycle.interval).rounded(.down)
            var start = segment * Cycle.interval
            if start > seconds {
                segment -= 1
                start = segment * Cycle.interval
            } else {
                let next = (segment + 1) * Cycle.interval
                if next <= seconds {
                    segment += 1
                    start = next
                }
            }
            agy = segment.truncatingRemainder(dividingBy: 2) != 0
            time = max(0, seconds - start)
            let turnEnd = start + Cycle.turnDuration
            let turn = seconds >= turnEnd ? 1 : min(time / Cycle.turnDuration, 1)
            pose = Pose(pitch: 0, yaw: 2 * Double.pi * turn)
            if seconds <= turnEnd {
                flight = 0
            } else {
                flight = min((seconds - turnEnd) / Cycle.flightDuration, Double(1).nextDown)
            }
        }
    }

    private static func smoothstep(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    /// One active silhouette per frame. Every bird leaves before any bird
    /// lands. During the crossing, five winding streams follow a shared turn.
    struct Frame {
        let agy: Bool
        let isAGY: Bool
        let pose: Pose
        let relief: Double
        let time: Double
        private let airborne: Double
        private let still: Bool
        // A stagger of up to 0.72s leaves 3.06s of flight for each bird.
        private static let stagger = 0.24
        private static let travel = Cycle.flightDuration - 3 * stagger
        // Match the original turn and wing rates of the slowed flight.
        private static let turnRate = 3.4 / 1.2
        private static let wingRate = 7.0 / 1.2
        // Fade out the solid model just before the flock swaps destinations.
        private static let fadeEnd = Cycle.flightDuration / 2 - 0.03

        init(elapsed: Double, still: Bool) {
            let cycle = Cycle(elapsed: elapsed)
            self.still = still
            agy = cycle.agy
            time = cycle.time
            airborne = still ? 0 : cycle.flight * Cycle.flightDuration
            pose = still ? Pose(pitch: 0, yaw: 0) : cycle.pose
            isAGY = !still && cycle.flight >= 0.5 ? !agy : agy
            if still {
                relief = 0
            } else if airborne < Self.fadeEnd {
                relief = 1 - Flock.smoothstep(airborne / Self.fadeEnd)
            } else {
                relief = Flock.smoothstep((airborne - Self.travel) / (Cycle.flightDuration - Self.travel))
            }
        }

        func sample(_ bird: Bird) -> Point? {
            let delay = (bird.along + 1 + bird.phase) * Self.stagger
            let progress = (airborne - delay) / Self.travel
            let arrive = progress >= 0.5
            let useAGY = arrive ? !agy : agy
            let cell = useAGY ? bird.agy : bird.openAI
            let mix = min(1, max(0, min(progress,1-progress) / 0.38))
            if bird.secondary && useAGY && mix == 0 { return nil }
            var x = cell.x
            var y = cell.y
            if !still {
                let projected = pose.project(SIMD3<Double>(cell.x, cell.y, 0))
                x = projected.x
                y = projected.y
            }
            var glyph = cell.code
            var ink: Ink = bird.phase < 0.2 ? .shadow : .solid
            if mix > 0 {
                let k = mix * mix * (3-2*mix)
                let turn = (airborne - Self.fadeEnd) * Self.turnRate
                let wave = bird.along*3.6 + turn + bird.lane*0.21
                let cx = 88*bird.along + 9*cos(wave) + bird.spread*10
                let cy = 25*sin(wave) + 11*cos(2.1*wave - turn) + bird.lane*5 + bird.spread*25
                x += k * ((agy ? -cx : cx) - x)
                y += k * (cy - y)
                if k > 0.15 {
                    glyph = wings[Int(airborne * Self.wingRate + bird.phase*8) % wings.count]
                    if bird.phase < 0.19 { ink = .spark }
                }
            }
            return Point(position: CGPoint(x:width/2+x,y:height/2+y), glyph:glyph, ink:ink)
        }
    }
}
