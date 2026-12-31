import Foundation

/// Curved face and extruded contours of an ASCII mark.
/// Normals are in model space. Positive Z is towards the viewer.
struct MarkSurface {
    typealias Vec = SIMD3<Double>
    struct Vertex {
        let position: Vec
        let normal: Vec
        let glyph: UInt8
        let phase: Double
        let base: Double
    }

    let mark: Flock.Mark
    let landings: [Flock.Landing]
    let face: [Vertex]
    let walls: [Vertex]
    let motes: [Vertex]
    let depth: Double

    init(_ mark: Flock.Mark) {
        self.mark = mark
        let agy = mark == .agy
        let samples = Flock.landings(for: mark)
        landings = samples
        let pitchX = Flock.stepX, pitchY = Flock.stepY
        let thickness = agy ? 16.0 : (mark == .openAI ? 9.5 : 12.0)
        depth = thickness
        // Reconstruct the antialiased contour, including the inner holes of
        // the knot. Boundary samples are interpolated between character cells.
        let cells = samples.map(\.cell)
        let left = cells.map(\.x).min() ?? 0
        let top = cells.map(\.y).min() ?? 0
        let width = Int((((cells.map(\.x).max() ?? 0)-left)/pitchX).rounded()) + 5
        let height = Int((((cells.map(\.y).max() ?? 0)-top)/pitchY).rounded()) + 5
        var mask = [Double](repeating:0, count:width*height)
        func index(_ cell: Flock.Cell) -> Int {
            let x = Int(((cell.x-left)/pitchX).rounded())+2
            let y = Int(((cell.y-top)/pitchY).rounded())+2
            return y*width+x
        }
        for cell in cells {
            let value: Double
            switch cell.code {
            case 46: value = 0.19
            case 58: value = 0.32
            case 43: value = 0.46
            case 42: value = 0.60
            case 37: value = 0.81
            default: value = 1
            }
            mask[index(cell)] = value
        }
        func gradient(_ i: Int) -> Vec {
            let above = i-width, below = i+width
            let x = 2*(mask[i-1]-mask[i+1]) + mask[above-1]-mask[above+1] + mask[below-1]-mask[below+1]
            let y = 2*(mask[above]-mask[below]) + mask[above-1]-mask[below-1] + mask[above+1]-mask[below+1]
            return Vec(x/(2*pitchX),y/(2*pitchY),0)
        }
        func unit(_ v: Vec) -> Vec {
            let length = sqrt(v.x*v.x + v.y*v.y + v.z*v.z)
            return v / max(0.00001,length)
        }
        var front = [Vertex](), sides = [Vertex](), dust = [Vertex]()
        let directions = [(1,Vec(pitchX,0,0)),(-1,Vec(-pitchX,0,0)),
                          (width,Vec(0,pitchY,0)),(-width,Vec(0,-pitchY,0))]
        for (n, cell) in cells.enumerated() {
            let i = index(cell)
            let value = mask[i]
            let plane = Vec(cell.x,cell.y,0)
            let bevel = gradient(i)
            let seed = Flock.birds[n].phase
            let crown = agy ? max(0,1 - (cell.x*cell.x/1300 + (cell.y+15)*(cell.y+15)/3100)) : 0
            let normal = unit(bevel * 0.95 + Vec(cell.x * crown/65, (cell.y+15)*crown/100, 1))
            let point = plane + Vec(0,0,(value-0.5)*2.2 + crown*5)
            front.append(Vertex(position:point,normal:normal,glyph:cell.code,phase:seed,base:value))
            if samples[n].duplicate || value < 0.50 { continue }
            for (step,delta) in directions where mask[i+step] < 0.50 {
                let f = (value-0.5) / (value-mask[i+step])
                let edge = plane + delta*f
                let out = unit(bevel*(1-f) + gradient(i+step)*f + delta*0.02)
                let layers = agy ? 6 : 4
                for j in 0...layers {
                    let u = Double(j)/Double(layers)
                    let v = edge + Vec(0,0,-u*thickness)
                    let rim = j == layers
                    sides.append(Vertex(position:v, normal:out, glyph:rim ? 43 : 58,
                                        phase:seed, base:rim ? 0.8 : 1 - 0.5*u))
                }
                if seed < 0.14 && edge.x*out.x + edge.y*out.y > 25 {
                    dust.append(Vertex(position:edge,normal:out,glyph:seed < 0.025 ? 43 : 46,
                                       phase:seed*44,base:value))
                }
            }
        }
        face = front
        walls = sides
        motes = dust
    }
}

/// The visible samples use a small character-sized depth buffer, reused for
/// every frame. Its dimensions depend only on the area reserved for the mark.
final class MarkScene {
    typealias Vec = SIMD3<Double>
    struct Dot: Equatable {
        let x: Double
        let y: Double
        let glyph: UInt8
        let strength: Int
    }
    static let width = 244.0, height = 180.0
    static let zoom = 1.32
    static let interval = Flock.Cycle.interval
    private static let stride = Int(width/2.5)+1
    private static let bins = stride * Int(height/4)
    private var z = [Double](repeating: -.infinity, count:bins)
    private var slots = [Int](repeating: 0, count:bins)
    private(set) var dots = [Dot]()
    private static let wallInk = Array("..::=/+".utf8)

    init() { dots.reserveCapacity(1500) }

    private func stamp(_ p: Vec, _ code: UInt8, _ light: Double, occlude: Bool) {
        let x = p.x*Self.zoom+Self.width/2, y = p.y*Self.zoom+Self.height/2
        guard x >= 2, x < Self.width-2, y >= 3.5, y < Self.height-3.5, light > 0.025 else { return }
        let dot = Dot(x:x,y:y,glyph:code,strength:min(256,Int(light*256)))
        if occlude {
            let id = Int(y/4)*Self.stride+Int(x/2.5)
            guard p.z > z[id] else { return }
            if z[id] != -.infinity {
                z[id] = p.z
                dots[slots[id]] = dot
                return
            }
            slots[id] = dots.count
            z[id] = p.z
        }
        dots.append(dot)
    }

    private var playback = Flock.Playback()
    private var active: MarkSurface?
    private var destination: MarkSurface?

    // The app supplies a live target. Without one, render the deterministic
    // two-mark sequence used by the standalone animation preview.
    func draw(elapsed: Double, marks: [Flock.Mark]? = nil) {
        let from: Flock.Mark, to: Flock.Mark, phase: Double
        let frame: Flock.Frame
        if let marks {
            let step = playback.advance(elapsed: elapsed, marks: marks)
            from = step.from
            to = step.to
            frame = Flock.Frame(elapsed: step.time, still: false)
            phase = elapsed.isFinite ? elapsed : 0
        } else {
            frame = Flock.Frame(elapsed: elapsed, still: false)
            from = frame.agy ? .agy : .openAI
            to = frame.agy ? .openAI : .agy
            phase = frame.time
        }
        // Retain geometry for at most two shapes, never animation frames.
        if active?.mark != from {
            active = destination?.mark == from ? destination : MarkSurface(from)
            destination = nil
        }
        if from != to && destination?.mark != to { destination = MarkSurface(to) }
        guard let first = active else { return }
        let second = destination ?? first
        let model = frame.isAGY == frame.agy ? first : second
        let pose = frame.pose, relief = frame.relief
        dots.removeAll(keepingCapacity:true)
        z.withUnsafeMutableBufferPointer { $0.update(repeating: -.infinity) }
        let center = Vec(0,0,model.depth*0.5)
        // Three orbits per half-turn and transition, close to the original tempo.
        let phaseTime = phase * (6 * Double.pi / Self.interval)
        let scale = 0.98
        // Tilted surfaces catch a fixed upper-left light. Distant walls use
        // lighter ink, with a fine rim along the rear edge.
        if relief > 0 {
            for side in model.walls {
                let n = pose.rotate(side.normal)
                let q = pose.project((side.position+center)*scale)
                guard n.z*(300-q.z) - n.x*q.x - n.y*q.y > 0 else { continue }
                let diffuse = min(1,max(0, -0.64*n.x-0.6*n.y+0.48*n.z))
                let level = 0.23 + 0.26*diffuse + side.base*0.21
                let glyph = side.glyph == 43 ? side.glyph : Self.wallInk[Int(2+diffuse*3+side.base)]
                stamp(q, glyph, level*relief, occlude:true)
            }
            for m in model.motes {
                let phase = phaseTime + m.phase
                let distance = 6 + 10*(1+sin(phase))
                let p = m.position + m.normal*distance + Vec(2*cos(phase),4*sin(phase*2),8*cos(phase))
                let q = pose.project(p)
                let fade = min(1,max(0,(65-abs(q.y))/12))
                stamp(q, m.glyph, relief*fade*(0.57+0.23*cos(phase)), occlude:true)
            }
        }
        // Mirror the relief across the middle of the extrusion for the rear
        // face. At grazing angles let the side walls carry the silhouette.
        let facing = pose.rotate(Vec(0,0,1)).z
        let rear = facing < 0
        let faceVisibility = min(1, abs(facing) * 10)
        for (i, bird) in Flock.birds.enumerated() {
            let vertex = model.face[i]
            var raw = Vec.zero, glyph = vertex.glyph, light = 1.0
            if relief < 1 {
                guard let point = frame.sample(bird, from: first.landings[i], to: second.landings[i]) else { continue }
                raw = Vec((point.position.x-Flock.width/2)*0.87,point.position.y-Flock.height/2,0)
                glyph = point.glyph
                light = point.opacity * (point.ink == .solid ? 1 : (point.ink == .shadow ? 0.68 : 0.47))
            } else if model.landings[i].duplicate { continue }
            if relief == 0 {
                stamp(raw,glyph,light,occlude:false)
                continue
            }
            // Sub-cell ripples follow a continuous wave, with a stable seed
            // per character to avoid flicker and keep the outline readable.
            let phi = phaseTime*2+vertex.position.x*0.07+vertex.position.y*0.11+vertex.phase*1.4
            let wave = Vec(0.28*cos(phi),0.38*sin(phi),0.31*sin(phi))
            var position = vertex.position + center + wave
            var normal = vertex.normal
            if rear {
                position.z = -position.z
                normal.z = -normal.z
            }
            let q = pose.project(position*scale)
            let n = pose.rotate(normal)
            let diffuse = max(0, -0.5*n.x-0.58*n.y+0.64*n.z)
            let level = min(1,0.73+0.38*diffuse+q.z*0.0012)
            if relief > 0.5 {
                glyph = vertex.glyph
            }
            stamp(raw+(q-raw)*relief, glyph, light+(level*faceVisibility-light)*relief, occlude:relief > 0.9)
        }
    }
}
