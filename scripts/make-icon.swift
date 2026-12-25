// Draws the app icon: swift scripts/make-icon.swift Margin/Resources/AppIcon.icns
import AppKit

func draw(_ side: CGFloat) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = side / 1024
    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(
            roundedRect: NSRect(x: x * scale, y: y * scale, width: width * scale, height: height * scale),
            xRadius: radius * scale, yRadius: radius * scale
        )
    }
    func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha
        )
    }

    let tile = box(100, 100, 824, 824, 185)
    NSGradient(starting: color(0x3A3447), ending: color(0x1E1C24))!.draw(in: tile, angle: -90)
    box(300, 290, 40, 444, 20).fill(with: color(0xA88BFA))
    for (y, width) in [(674, 340), (542, 280), (410, 310), (290, 170)] as [(CGFloat, CGFloat)] {
        box(410, y, width, 60, 30).fill(with: color(0xDADADA, y == 674 ? 1 : 0.62))
    }
    return bitmap.representation(using: .png, properties: [:])!
}

extension NSBezierPath {
    func fill(with color: NSColor) {
        color.setFill()
        fill()
    }
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let folder = FileManager.default.temporaryDirectory.appending(path: "margin-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }
for points in [16, 32, 128, 256, 512] {
    try draw(CGFloat(points)).write(to: folder.appending(path: "icon_\(points)x\(points).png"))
    try draw(CGFloat(points * 2)).write(to: folder.appending(path: "icon_\(points)x\(points)@2x.png"))
}
let iconutil = try Process.run(
    URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", folder.path, "-o", output.path]
)
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
