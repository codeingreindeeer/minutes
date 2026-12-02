// Draws Minutes's app icon (white waveform on fjord blue) into the asset
// catalog. Run from the project folder: xcrun swift scripts/make-icon.swift
import AppKit

let catalog = URL(fileURLWithPath: "Minutes/Assets.xcassets")
let iconSet = catalog.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)

func drawIcon(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(pixels) / 1024

    // macOS icon grid: an 824 pt square with rounded corners, centred.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824).applying(scale)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * scale, yRadius: 185 * scale)
    NSColor(srgbRed: 0.106, green: 0.325, blue: 0.443, alpha: 1).setFill()
    shape.fill()

    // Waveform bars.
    let heights: [CGFloat] = [150, 290, 440, 330, 520, 360, 230, 120]
    let barWidth: CGFloat = 46
    let gap: CGFloat = 30
    let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    var x = 512 - total / 2
    NSColor.white.setFill()
    for height in heights {
        let bar = NSRect(x: x, y: 512 - height / 2, width: barWidth, height: height).applying(scale)
        NSBezierPath(roundedRect: bar, xRadius: barWidth / 2 * scale, yRadius: barWidth / 2 * scale).fill()
        x += barWidth + gap
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

extension NSRect {
    func applying(_ scale: CGFloat) -> NSRect {
        NSRect(x: minX * scale, y: minY * scale, width: width * scale, height: height * scale)
    }
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let pixels = points * factor
        let name = "icon_\(points)x\(points)\(factor == 2 ? "@2x" : "").png"
        try drawIcon(pixels: pixels).write(to: iconSet.appendingPathComponent(name))
        images.append(["idiom": "mac", "scale": "\(factor)x", "size": "\(points)x\(points)", "filename": name])
    }
}

let info = ["author": "xcode", "version": 1] as [String: Any]
let iconJSON = try JSONSerialization.data(withJSONObject: ["images": images, "info": info], options: [.prettyPrinted, .sortedKeys])
try iconJSON.write(to: iconSet.appendingPathComponent("Contents.json"))
let catalogJSON = try JSONSerialization.data(withJSONObject: ["info": info], options: [.prettyPrinted, .sortedKeys])
try catalogJSON.write(to: catalog.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icon sizes to \(iconSet.path)")
