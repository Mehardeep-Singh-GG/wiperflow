import AppKit
import CoreGraphics
import Foundation

// Generates a crisp macOS WiperFlow.icns app icon: matte obsidian rounded squircle with warm amber waveform bars.
let args = CommandLine.arguments
let outPath = args.count > 1 ? args[1] : "build/AppIcon.icns"

let fm = FileManager.default
let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wiperflow_icon_\(UUID().uuidString).iconset", isDirectory: true)
try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    // Outer inset matching macOS Big Sur / Tahoe squircle padding
    let inset = s * 0.09
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225

    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Matte obsidian base (#121216)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    ctx.setFillColor(red: 0.070, green: 0.070, blue: 0.086, alpha: 1.0)
    ctx.fill(rect)

    // Subtle matte inner rim border
    ctx.addPath(path)
    ctx.setStrokeColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.14)
    ctx.setLineWidth(max(1.5, s * 0.012))
    ctx.strokePath()

    // Crisp editorial waveform bars (7 bars centered, amber #F5A623 core + ivory outer accents)
    let barHeights: [CGFloat] = [0.16, 0.30, 0.50, 0.38, 0.56, 0.28, 0.15]
    let barColors: [(CGFloat, CGFloat, CGFloat)] = [
        (0.95, 0.94, 0.91),
        (0.95, 0.94, 0.91),
        (0.96, 0.65, 0.14),
        (0.96, 0.65, 0.14),
        (0.96, 0.65, 0.14),
        (0.95, 0.94, 0.91),
        (0.95, 0.94, 0.91)
    ]

    let count = barHeights.count
    let barWidth = rect.width * 0.068
    let gap = rect.width * 0.044
    let totalW = CGFloat(count) * barWidth + CGFloat(count - 1) * gap
    let startX = rect.midX - totalW / 2.0

    for i in 0..<count {
        let h = rect.height * barHeights[i]
        let x = startX + CGFloat(i) * (barWidth + gap)
        let y = rect.midY - h / 2.0
        let barRect = CGRect(x: x, y: y, width: barWidth, height: h)
        let barPath = CGPath(roundedRect: barRect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
        let c = barColors[i]
        ctx.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1.0)
        ctx.addPath(barPath)
        ctx.fillPath()
    }

    ctx.restoreGState()

    let cgImage = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in sizes {
    let data = renderIcon(size: px)
    try data.write(to: tmpDir.appendingPathComponent(name))
}

let outURL = URL(fileURLWithPath: outPath)
try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpDir.path, "-o", outURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated \(outURL.path)")
