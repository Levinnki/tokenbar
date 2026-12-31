import Foundation

/// Monochrome transcriptions of the product marks. Each non-space character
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

    // ASCII masks adapted from Lobe Icons 1.107.0 (MIT, see Vendor/LobeIcons).
    private static let claude = """
                +M##*           +*:
               :WW#WW%         %W#W:
                #M%W#M*       .W#M%.
                .WW#MWW+      +#MWW      .*#MW*
         .        %W%W#W:     *W%W*     +M#W%W#.
        %WWW*.     *WWWWW:    %WWW.   :WWWWWWW*
        #WMW#W%+    *WMW#W:   @##W   *%W#M@##:
        .+WWWWM#W*.  +WWWWM: .WWM+ :WWM#WWW*
           .*M#W%M#W+.+W%M#W::#W%.*W%M#W%M:
              :*#WW#WW%%W#WW#*W#WW#WW#WW*
                 :%W#W@W#W%##MMW#W@W#W%+    ..:++**%*:
                    +%MWMWMWMWMWMWMWMW%**%MWMWMWMWMWM*
    %M##%%%%%*****+++::%@W#WMM##%W#W@W#WMM##%W%**+:.
    .*%%%%%W#WW#WW#WW#WW#WW#WW#WW#WW#W%*+:.
                      :*#M%W#M%W#M%W#M%W#M%W#M%%%%**:
                  .+*WWWW#MWWWW#MWWWW*:+**%#MWWWW#MWW%
               .+%#W%W%++W##%M#W%W#WMW#+.    .:++*%%*:
            .*WWWWWW+. *WWW+*WW*WWWWW%WWW*.
         .*W#W%W#+.  :MW#%. #M@..WMW#%:*#M@*.
         *WWWW*.    *#WW+  .WWW  .WWWWM..*WWM*.
          :..     :W%M#.   *%M%    %%M#W+  +%M#*.
                 *W#W*     W#W*     +#WW#*   .*W*
               :#MM%:     :##M+      :%##M*
               %MW:       %WMW:       .%MW*
                          #WMM
                          +#W*
    """
    private static let gemini = """
                            .M#.
                            *W#%
                           :#M%W+
                          .WWWW#M.
                         .##@M#W%W.
                        .WWWWWWWWWW.
                       +#W%W#M@##WMW+
                     .%WWWM#WWWWM#WWW%.
                    +M#W%M#W%M#W%M#W%M#*
                  +#WW#WW#WW#WW#WW#WW#WW#+.
               .*MMW#W@W#W%##MMW#W@W#W%##MM*.
            .+MWMWMWMWMWMWMWMWMWMWMWMWMWMWMWMW*.
        .+*W@W#WMM##%W#W@W#WMM##%W#W@W#WMM##%W#W@%+.
    +%#WW#WW#WW#WW#WW#WW#WW#WW#WW#WW#WW#WW#WW#WW#WW#WW%+
    +%%W#M%W#M%W#M%W#M%W#M%W#M%W#M%W#M%W#M%W#M%W#M%W#M%+
        :+%WW#MWWWW#MWWWW#MWWWW#MWWWW#MWWWW#MWWWW%+:
            :*##@M#W%W#WMW##@M#W%W#WMW##@M#W%W*:
               .*WWWWWWWWWWWWWWWWWWWWWWWWWW*:
                 .+##WMW#W%W#M@##WMW#W%W#*.
                    *#WWWWM#WWWWM#WWWWM*.
                     .%W%M#W%M#W%M#W%%.
                       +W#WW#WW#WW#W+
                        .W%##MMW#W@:
                         .MWMWMWMW.
                          .WMM##%.
                           :WW#W+
                            %M%%
                            .WW.
    """
    private static let deepseek = """
                            .+++++        %#
             .:+*%%%%%%**%W#WW#W+.       *#W%:            .:
          :*#M%W#M%W#M%W#M%W#M%W.        %%W#M%%+    ...+%%W
        +WWWW#MWWWW#MWWWW#MWWWW#M%+      +W#MWWWW**WWWW#MWW*
      .%%W#WMW##@M#W%W#WMW##@M#W%W#W*.    *W%W#WMW##@M#W%W%
     .WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW*.   :WWWWWWWWWWWWW+
    .M@##WMW#W%W#M@##WMW#W%W#M@##WMW#W%W*.   +MW#W%W#%+:
    *WWW::..::+*%WWWM#WWWWM#WWWWM#WWWWM#WW%*:%WWWWM
    %M#W          .:*M#W%M#W%M#W%+. .*#W%M#W%M#W%M#
    #WW#.             :*W#WW#WW#W%*W.  *#WW#WW#WW#+
    #MMW*               .*%##MMW#W@W.   :MMW#W@W#W.
    +WMWM:                .%MWMWMWMWM*+:+WMWMWMWM:
     M##%W:                 :M##%W#W@W#WMM##%W#W+
     .#WW#W+                 .%WW#WW#WW#WW#WW#W:
      :W#M%W%.        :+.      +#M%W#M%W#M%W#%.
       .%WWWW#%:      *WW#*:    .%WWW#MWWWW#:
         :#WMW##@*:.   %MW##@*.   .%MW##@M#W*+:
           :%WWWWWWWWWWWWWWWWWWW*+::+%WWWWWWWWWW:
             .+%#M@##WMW#W%W#M@##WMW%+. .::++::.
                 .+*%%WWWWM#WWW%*+:
    """
    private static let neutral = """
    %######M#W                                MW#######%
    %######M#W                                MW#######%
    #WM#                                            #MW#
    #WM#                                            #MW#
    #WM#                                            #MW#
    #WM#                                            #MW#
    #WM#         %M#WWMW#W#MW##W#WM#W#M#WM%         #MW#
    #WM#         %M#WWMW#W#MW##W#WM#W#M#WM%         #MW#
    #WM#         %M#WWMW#W#MW##W#WM#W#M#WM%         #MW#
    #WM#                                            #MW#
    #WM#                                            #MW#
    #WM#         %M#WWMW#W#MW##W#WM#W#M#WM%         #MW#
    #WM#         %M#WWMW#W#MW##W#WM#W#M#WM%         #MW#
    #WM#         %M#WWMW#W#MW##W#WM#W#M#WM%         #MW#
    #WM#                                            #MW#
    #WM#                                            #MW#
    #WM#                                            #MW#
    #WM#                                            #MW#
    %######M#W                                MW#######%
    %######M#W                                MW#######%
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
        var opacity = 1.0
    }

    private static func cells(_ art: String, columns: Int = 52) -> [Cell] {
        let rows = art.split(separator: "\n")
        var points = [Cell]()
        for (row, line) in rows.enumerated() {
            for (col, code) in line.utf8.enumerated() where code != 32 {
                points.append(Cell(x: (Double(col)-Double(columns-1)/2)*stepX,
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

    enum Mark: CaseIterable { case openAI, agy, claude, gemini, deepSeek, neutral }

    struct Landing {
        let cell: Cell
        let duplicate: Bool
    }

    // Each model has the same number of flight paths. If several paths
    // share a landing, only the first contributes geometry after landing.
    static func landings(for mark: Mark) -> [Landing] {
        let points: [Cell]
        switch mark {
        case .openAI: return birds.map { Landing(cell: $0.openAI, duplicate: false) }
        case .agy: return birds.map { Landing(cell: $0.agy, duplicate: $0.secondary) }
        case .claude: points = cells(claude, columns: 50)
        case .gemini: points = cells(gemini)
        case .deepSeek: points = cells(deepseek, columns: 56)
        case .neutral: points = cells(neutral)
        }
        return birds.indices.map { i in
            let index = i * points.count / birds.count
            let duplicate = i > 0 && (i - 1) * points.count / birds.count == index
            return Landing(cell: points[index], duplicate: duplicate)
        }
    }

    /// Resolve the destination once, when the current half-turn ends.
    /// A newer brand arriving mid-transition takes priority on the next turn.
    struct Playback {
        private var origin = 0.0
        private var last = -1.0
        private var segment = 0.0
        private var current: Mark = .neutral
        private var lastLead: Mark = .neutral
        private var destination: Mark?

        mutating func advance(elapsed: Double, marks: [Mark]) -> (from: Mark, to: Mark, time: Double) {
            let now = elapsed.isFinite ? max(0, elapsed) : 0
            let lead = marks.first ?? .neutral
            if last < 0 || now < last || now - last > Cycle.interval {
                current = lead
                lastLead = lead
                destination = nil
                origin = now
                segment = 0
            }
            last = now
            let time = now - origin
            let cycle = Cycle(elapsed: time)
            if cycle.segment != segment {
                current = destination ?? next(marks, lead: lead)
                segment = cycle.segment
                destination = nil
            }
            if destination == nil && cycle.flight > 0 {
                destination = next(marks, lead: lead)
            }
            return (current, destination ?? current, time)
        }

        private mutating func next(_ marks: [Mark], lead: Mark) -> Mark {
            defer { lastLead = lead }
            if lead != lastLead && lead != current { return lead }
            guard let index = marks.firstIndex(of: current) else { return lead }
            return marks[(index + 1) % marks.count]
        }
    }

    enum Transition { case flock, dissolve }
    private static let dust = Array(".:+*".utf8)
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

    /// Half-turn at 18 degrees per second, followed by a transition.
    struct Cycle {
        static let turnDuration: Double = 10.0
        static let flightDuration: Double = 3.78
        static let interval: Double = turnDuration + flightDuration

        let segment: Double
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
            self.segment = segment
            agy = segment.truncatingRemainder(dividingBy: 2) != 0
            time = max(0, seconds - start)
            let turnEnd = start + Cycle.turnDuration
            let turn = seconds >= turnEnd ? 1 : min(time / Cycle.turnDuration, 1)
            pose = Pose(pitch: 0, yaw: Double.pi * turn)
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

    /// One active silhouette. Swap from the outgoing back to the incoming
    /// front only when every character has left the surface.
    struct Frame {
        let agy: Bool
        let isAGY: Bool
        let pose: Pose
        let transition: Transition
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
            transition = cycle.agy ? .dissolve : .flock
            pose = still || cycle.flight >= 0.5 ? Pose(pitch: 0, yaw: 0) : cycle.pose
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
            let first = Landing(cell: bird.openAI, duplicate: false)
            let second = Landing(cell: bird.agy, duplicate: bird.secondary)
            return sample(bird, from: agy ? second : first, to: agy ? first : second)
        }

        func sample(_ bird: Bird, from: Landing, to: Landing) -> Point? {
            let delay = (bird.along + 1 + bird.phase) * Self.stagger
            let progress = (airborne - delay) / Self.travel
            let landing = progress >= 0.5 ? to : from
            let cell = landing.cell
            let mix = min(1, max(0, min(progress,1-progress) / 0.38))
            if landing.duplicate && mix == 0 { return nil }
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
                if transition == .dissolve {
                    // A continuous drift field, seeded per character. Most
                    // grains fade away near the midpoint. Survivors trace
                    // the paths that the incoming letters gather along.
                    let t = airborne - Cycle.flightDuration * 0.5
                    let angle = bird.phase * 2 * Double.pi + t * (0.28 + bird.spread * 0.36)
                    let radius = sqrt(bird.spread + 0.5)
                    let px = 95 * radius * cos(angle) + 7 * bird.along
                    let py = 56 * radius * sin(angle) - 4 * t
                    x += k * (px - x)
                    y += k * (py - y)
                    let threshold = 0.62 + (bird.along + 1) * 0.25
                    let opacity = 1 - 0.32 * k - 0.68 * smoothstep((k - threshold) / 0.05)
                    guard opacity > 0.05 else { return nil }
                    if k > 0.18 {
                        let index = min(3, Int((1-k)*3 + (bird.spread + 0.5) * 2.6))
                        glyph = dust[index]
                    }
                    return Point(position: CGPoint(x:width/2+x, y:height/2+y), glyph:glyph,
                                 ink:ink, opacity:opacity)
                }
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
