// Draws Listen's app icon and writes Resources/AppIcon.icns (and AppIcon.png).
// Run with: swift scripts/make-icon.swift
//
// A sound wave that ends in a text cursor: what you say lands where you're typing. Ink
// bars and a cobalt caret on warm white. The artwork fills the whole square; macOS masks
// it to the rounded app-icon shape. The same shapes, as a template image, are the menu
// bar icon (Sources/Listen/MenuIcon.swift).
import AppKit
import CoreGraphics

let canvas = 1024
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func makeContext(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

/// The mark, in its 220 × 176 design units (origin top-left, as in the SVG).
let bars: [CGRect] = [
    CGRect(x: 0, y: 70, width: 18, height: 36), CGRect(x: 30, y: 44, width: 18, height: 88),
    CGRect(x: 60, y: 20, width: 18, height: 136), CGRect(x: 90, y: 52, width: 18, height: 72),
    CGRect(x: 120, y: 34, width: 18, height: 108), CGRect(x: 150, y: 62, width: 18, height: 52),
]
let caret: [CGRect] = [
    CGRect(x: 194, y: 8, width: 14, height: 160), CGRect(x: 182, y: 8, width: 38, height: 14),
    CGRect(x: 182, y: 154, width: 38, height: 14),
]

func drawIcon() -> CGImage {
    let ctx = makeContext(canvas)
    ctx.setFillColor(color(0xF7F5F0))
    ctx.fill(CGRect(x: 0, y: 0, width: canvas, height: canvas))

    // The mark takes about 60% of the width, centred, like the canvas design.
    let scale: CGFloat = 2.8
    let size = CGSize(width: 220 * scale, height: 176 * scale)
    let origin = CGPoint(x: (CGFloat(canvas) - size.width) / 2, y: (CGFloat(canvas) - size.height) / 2)
    func place(_ r: CGRect) -> CGRect {
        // Flip from top-left design units to bottom-left pixels.
        CGRect(x: origin.x + r.minX * scale, y: origin.y + (176 - r.maxY) * scale,
               width: r.width * scale, height: r.height * scale)
    }
    func fill(_ rects: [CGRect], _ hex: UInt32) {
        ctx.setFillColor(color(hex))
        for r in rects.map(place) {
            let radius = min(r.width, r.height) / 2
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        }
        ctx.fillPath()
    }
    fill(bars, 0x16181D)
    fill(caret, 0x3B5BFD)
    return ctx.makeImage()!
}

func resized(_ image: CGImage, to size: Int) -> CGImage {
    let ctx = makeContext(size)
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let master = drawIcon()
writePNG(master, to: root.appendingPathComponent("Resources/AppIcon.png"))
for points in [16, 32, 128, 256, 512] {
    writePNG(resized(master, to: points), to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(resized(master, to: points * 2), to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try! iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
