// Erzeugt das DockFix-App-Icon aus design/dockfix-logo.svg (Apple-Raster: 824 px Körper auf 1024 px, Radius 185).
// Verwendung: swift design/make_icon.swift design/dockfix-logo.svg <ausgabe.iconset>
// Danach:     iconutil -c icns <ausgabe.iconset> -o macos/AppIcon.icns   (erledigt design/make_icon.sh)
import Cocoa

let args = CommandLine.arguments
guard args.count > 2, let logo = NSImage(contentsOf: URL(fileURLWithPath: args[1])) else {
    print("Aufruf: swift make_icon.swift <logo.svg> <ausgabe.iconset>")
    exit(1)
}
let outDir = args[2]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let k = s / 1024

    // Schatten unter dem Körper (wie bei EasyKitchen); das Logo selbst füllt den 824er Körper
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.28)
    shadow.shadowBlurRadius = 18 * k
    shadow.shadowOffset = NSSize(width: 0, height: -6 * k)
    shadow.set()
    logo.draw(in: NSRect(x: 0, y: 0, width: s, height: s), from: .zero, operation: .sourceOver, fraction: 1)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, size) in specs {
    guard let data = renderIcon(size: size) else { continue }
    try? data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
}
print("Iconset geschrieben: \(outDir)")
