import AppKit
import Foundation

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let iconset = destination.appendingPathComponent("EggIME.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func image(_ size: Int, menu: Bool = false) -> NSBitmapImageRep {
    // Match the system input-source badge: 22 × 16 points in a 22 × 18 slot.
    let width = menu ? Int(CGFloat(size) * 22 / 18) : size
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let previous = NSGraphicsContext.current
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let s = CGFloat(size)
    NSColor(calibratedRed: 0.97, green: 0.79, blue: 0.25, alpha: 1).setFill()
    let background = menu
        ? NSRect(x: 0, y: s / 18, width: CGFloat(width), height: s * 16 / 18)
        : NSRect(x: s * 0.055, y: s * 0.055, width: s * 0.89, height: s * 0.89)
    let radius = s * (menu ? 4.5 / 18 : 0.20)
    NSBezierPath(roundedRect: background, xRadius: radius, yRadius: radius).fill()
    let fontSize = s * (menu ? 11.5 / 18 : 0.66)
    let font = NSFont(name: "PingFangTC-Medium", size: fontSize) ?? .systemFont(ofSize: fontSize, weight: .medium)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(calibratedRed: 0.27, green: 0.20, blue: 0.07, alpha: 1)]
    let glyph = "蛋" as NSString
    let measured = glyph.size(withAttributes: attrs)
    glyph.draw(at: NSPoint(x: (CGFloat(width) - measured.width) / 2, y: (s - measured.height) / 2 + s * 0.025), withAttributes: attrs)
    NSGraphicsContext.current = previous
    if menu { bitmap.size = NSSize(width: 22, height: 18) }
    return bitmap
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let bitmap = image(size * scale)
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
try image(36, menu: true).representation(using: .tiff, properties: [:])!.write(to: destination.appendingPathComponent("EggIME-menu-yellow.tiff"))

// ICNS permits PNG representations; write the container directly so no Xcode utility is needed.
func word(_ value: Int) -> Data {
    var bigEndian = UInt32(value).bigEndian
    return withUnsafeBytes(of: &bigEndian) { Data($0) }
}
var elements = Data()
for (type, file) in [
    ("icp4", "icon_16x16.png"), ("icp5", "icon_32x32.png"),
    ("icp6", "icon_32x32@2x.png"), ("ic07", "icon_128x128.png"),
    ("ic08", "icon_256x256.png"), ("ic09", "icon_512x512.png"),
    ("ic10", "icon_512x512@2x.png"), ("ic11", "icon_16x16@2x.png"),
    ("ic12", "icon_32x32@2x.png"), ("ic13", "icon_128x128@2x.png"),
    ("ic14", "icon_256x256@2x.png"),
] {
    let png = try Data(contentsOf: iconset.appendingPathComponent(file))
    elements.append(Data(type.utf8))
    elements.append(word(png.count + 8))
    elements.append(png)
}
var icon = Data("icns".utf8)
icon.append(word(elements.count + 8))
icon.append(elements)
try icon.write(to: destination.appendingPathComponent("EggIME.icns"))
