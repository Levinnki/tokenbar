import AppKit

// Draw the menu symbol as a macOS application icon at each native size.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16,32,128,256,512] {
    for scale in 1...2 {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let scaleFactor = CGFloat(pixels) / 1024
        context.cgContext.scaleBy(x: scaleFactor, y: scaleFactor)
        let base = NSBezierPath(roundedRect: CGRect(x: 90,y: 90,width: 844,height: 844), xRadius: 198, yRadius: 198)
        NSColor.black.setFill()
        base.fill()
        let art = pixels < 64 ? ["#######", "  ###  ", "  ###  ", "  ###  "] : [
            "###################",
            "%#%#%#%#%#%#%#%#%#%",
            "+++++++#####+++++++",
            "       #WM##       ",
            "       ##MW#       ",
            "       #MW##       ",
            "       ##MW#       ",
            "       #MW##       ",
            "       ##MW#       ",
            "       #MW##       ",
            "       #####       "
        ]
        let pointSize: CGFloat = pixels < 64 ? 146 : 54
        let pitch: CGFloat = pixels < 64 ? 141 : 54
        for (i, row) in art.enumerated() {
            let text = NSAttributedString(string:row, attributes:[
                .font: NSFont.monospacedSystemFont(ofSize:pointSize, weight:.heavy),
                .foregroundColor: NSColor.white, .ligature:0
            ])
            let y = 512 + (CGFloat(art.count-1)/2-CGFloat(i))*pitch
            text.draw(at:CGPoint(x:(1024-text.size().width)/2, y:y-text.size().height/2))
        }
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(filename))
    }
}
