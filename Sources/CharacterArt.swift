import SwiftUI
import AppKit
import CoreText

/// Batch an entire color into a single Core Text call. Per-frame storage is
/// bounded by the number of cells, independent of the animation duration.
private struct TypeGrid {
    private struct Run {
        var glyphs = [CGGlyph]()
        var positions = [CGPoint]()
    }
    private var runs = Array(repeating: Run(), count: 3)
    private static let face = NSFont.monospacedSystemFont(ofSize: 5, weight: .heavy)
    enum Style: Int {
        case mark, day, slash, bar
    }
    private static let fonts = [5.4, 4.9, 5.4, 5.8].map { CTFontCreateCopyWithAttributes(face, $0, nil, nil) }

    init(capacity: Int = 0) {
        if capacity > 0 {
            for i in runs.indices {
                let count = i == 0 ? capacity : capacity/4
                runs[i].glyphs.reserveCapacity(count)
                runs[i].positions.reserveCapacity(count)
            }
        }
    }
    private static let lookup: [CGGlyph] = {
        let chars = (0..<128).map { UniChar($0) }
        var glyphs = [CGGlyph](repeating: 0, count: 128)
        CTFontGetGlyphsForCharacters(face, chars, &glyphs, chars.count)
        return glyphs
    }()
    mutating func add(_ code: UInt8, _ x: Double, _ y: Double, ink: Int) {
        runs[ink].glyphs.append(Self.lookup[Int(code)])
        runs[ink].positions.append(CGPoint(x:x, y:-y))
    }
    func paint(_ context: inout GraphicsContext, style: Style, colors: [Color]) {
        let font = Self.fonts[style.rawValue]
        let size = CTFontGetSize(font)
        let dx = -size * 0.3, dy = -size * 0.36
        context.withCGContext { cg in
            cg.scaleBy(x: 1, y: -1)
            cg.translateBy(x: dx, y: dy)
            cg.textMatrix = .identity
            cg.setShouldSubpixelPositionFonts(true)
            cg.setShouldSubpixelQuantizeFonts(false)
            for (index, run) in runs.enumerated() where !run.glyphs.isEmpty {
                cg.setFillColor(NSColor(colors[index]).cgColor)
                CTFontDrawGlyphs(font, run.glyphs, run.positions, run.glyphs.count, cg)
            }
        }
    }
}

/// Pre-rasterize the tiny ASCII alphabet once, then stamp its coverage into
/// one 2x grayscale bitmap. No network assets, image sequence or glyph views.
private enum GlyphAtlas {
    static let width = 8, height = 14
    struct Pixel {
        let x: Int
        let y: Int
        let weight: Int
    }

    // Skip empty pixels in the letter boxes. Cache just the ASCII font,
    // never the animation frames.
    static let letters: [[Pixel]] = {
        let span = 128 * width
        var bitmap = [UInt8](repeating: 0, count: span * height)
        bitmap.withUnsafeMutableBytes { bytes in
            guard let cg = CGContext(data:bytes.baseAddress, width:span, height:height, bitsPerComponent:8,
                                     bytesPerRow:span, space:CGColorSpaceCreateDeviceGray(), bitmapInfo:0) else { return }
            let font = NSFont.monospacedSystemFont(ofSize:10.8, weight:.heavy)
            let chars = (0..<128).map { UniChar($0) }
            var glyphs = [CGGlyph](repeating:0, count:chars.count)
            let positions = chars.indices.map { CGPoint(x:Double($0 * width)+0.7, y:3) }
            CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count)
            cg.setFillColor(gray:1,alpha:1)
            CTFontDrawGlyphs(font, glyphs, positions, chars.count, cg)
        }
        return (0..<128).map { glyph in
            var mark = [Pixel]()
            for row in 0..<height {
                for col in 0..<width {
                    let alpha = bitmap[row*span + glyph*width + col]
                    if alpha > 0 { mark.append(Pixel(x:col,y:row,weight:Int(alpha))) }
                }
            }
            return mark
        }
    }()

    static func render(_ cg: CGContext, dark: Bool, dots:[MarkScene.Dot]) {
        let pitch = cg.bytesPerRow, right = cg.width-width, bottom = cg.height-height
        // Draw into the context before accessing its buffer so Core Graphics
        // detaches any image still being displayed by the previous frame.
        cg.setFillColor(gray:dark ? 0 : 1, alpha:1)
        cg.fill(CGRect(x:0,y:0,width:cg.width,height:cg.height))
        guard let data = cg.data else { return }
        let pixels = data.assumingMemoryBound(to:UInt8.self)
        for point in dots {
            let x = Int((point.x*2).rounded()) - width/2
            let y = Int((point.y*2).rounded()) - height/2
            guard x >= 0, y >= 0, x <= right, y <= bottom else { continue }
            let origin = pixels + y*pitch + x
            for pixel in letters[Int(point.glyph)] {
                let offset = pixel.y*pitch + pixel.x
                let amount = UInt8((pixel.weight * point.strength) >> 8)
                origin[offset] = dark ? max(origin[offset], amount) : min(origin[offset], 255-amount)
            }
        }
    }
}

// Invalidate only this small layer. A SwiftUI timer on the entire dashboard
// causes extra layout passes even though no text values have changed.
private final class FlightLayer: NSView {
    var ink: Color = .black
    var start = Date()
    private var timer: Timer?
    private let art = CALayer()
    private let scene = MarkScene()
    private let scale = 2.0
    private lazy var bitmap = CGContext(data:nil, width:Int(MarkScene.width*scale), height:Int(MarkScene.height*scale),
        bitsPerComponent:8, bytesPerRow:0, space:CGColorSpaceCreateDeviceGray(), bitmapInfo:CGImageAlphaInfo.none.rawValue)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        art.frame = CGRect(x:0, y:0, width:MarkScene.width, height:MarkScene.height)
        art.contentsScale = scale
        art.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(art)
        let tick = Timer(timeInterval: 1.0/60, repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.isVisible == true else { return }
                self.drawFrame()
            }
        }
        timer = tick
        RunLoop.main.add(tick, forMode:.common)
        drawFrame()
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        art.removeFromSuperlayer()
    }
    func drawFrame() {
        guard let cg = bitmap else { return }
        scene.draw(elapsed: Date().timeIntervalSince(start))
        GlyphAtlas.render(cg, dark:ink == .white, dots:scene.dots)
        art.contents = cg.makeImage()
    }
    // Offscreen display and printing do not composite the presentation layer.
    override func draw(_ dirtyRect:NSRect) {
        guard let ctx = NSGraphicsContext.current, !ctx.isDrawingToScreen,
              let image = bitmap?.makeImage() else { return }
        ctx.cgContext.draw(image, in:bounds)
    }
}

private struct LiveMark: NSViewRepresentable {
    let start: Date
    let ink: Color
    func makeNSView(context: Context) -> FlightLayer {
        let view = FlightLayer()
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .onSetNeedsDisplay
        return view
    }
    func updateNSView(_ view: FlightLayer, context: Context) {
        view.start = start
        view.ink = ink
        view.drawFrame()
    }
    static func dismantleNSView(_ view: FlightLayer, coordinator: ()) { view.stop() }
}

struct FlockView: View {
    let ink: Color
    let opened: Date?
    let motion: Bool

    var body: some View {
        Group {
            if let opened, motion {
                LiveMark(start:opened, ink:ink)
            } else {
                Canvas { context, _ in
                    // Use a single fixed view of the same relief for Reduce Motion.
                    let still = MarkScene()
                    still.draw(elapsed:0.25)
                    var grid = TypeGrid(capacity:still.dots.count)
                    for point in still.dots {
                        let shade = point.strength >= 210 ? 0 : (point.strength >= 145 ? 1 : 2)
                        grid.add(point.glyph, point.x, point.y, ink:shade)
                    }
                    grid.paint(&context, style:.mark, colors:[ink, ink.opacity(0.68), ink.opacity(0.47)])
                }
            }
        }
        .frame(width:MarkScene.width, height:MarkScene.height)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("OpenAI 与 Google Antigravity")
    }
}

struct CharacterMeter: View {
    let value: Double
    let columns: Int
    var rows: Int = 2
    var vertical = false
    var source: Source?
    let ink: Color
    let accent: Color

    var body: some View {
        Canvas { context, size in
            var grid = TypeGrid()
            let width = size.width / Double(columns)
            let height = size.height / Double(rows)
            let levels = vertical ? rows : columns
            let fill = min(1, max(0, value)) * Double(levels)
            let pixels: [UInt8]
            switch source {
            case .agy: pixels = Array("///X".utf8)
            case .codex: pixels = Array("##%#".utf8)
            case .volcano: pixels = Array("++*+".utf8)
            case nil: pixels = Array("MWM#".utf8)
            }
            for y in 0..<rows {
                for x in 0..<columns {
                    let index = vertical ? rows - y - 1 : x
                    let coverage = fill - Double(index)
                    let point: UInt8 = coverage <= 0 ? 58 :
                        (coverage < 0.33 ? 43 : (coverage < 0.67 ? 42 : pixels[(x+3*y) % pixels.count]))
                    let highlight = coverage > 0 && coverage <= (vertical ? 1.0 : 2.0)
                    grid.add(point, (Double(x)+0.5)*width, (Double(y)+0.5)*height,
                             ink: coverage <= 0 ? 1 : (highlight ? 2 : 0))
                }
            }
            grid.paint(&context, style: vertical ? .day : (source == .agy ? .slash : .bar),
                       colors: [ink, ink.opacity(0.32), accent])
        }.accessibilityHidden(true)
    }
}
