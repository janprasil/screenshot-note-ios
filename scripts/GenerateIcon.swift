// Generates the app icon variants and the launch logo.
// Usage: swift scripts/GenerateIcon.swift
// Motif matches the Mac app icon (screenshot-note/Assets/GenerateIcon.swift).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let assets = URL(fileURLWithPath: "App/Resources/Assets.xcassets")
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

enum Style { case light, dark, tinted, tile }

struct Palette {
    var gradient: (CGColor, CGColor)?
    var corners: CGColor
    var paper: CGColor
    var lines: CGColor
    var pencil: CGColor
    var tip: CGColor
}

func palette(_ style: Style) -> Palette {
    let mint = rgb(0.24, 0.91, 0.77), tip = rgb(0.88, 1, 0.96)
    let violet = (rgb(0.37, 0.25, 0.91), rgb(0.12, 0.12, 0.43))
    switch style {
    case .light, .tile:
        return Palette(gradient: violet, corners: rgb(1, 1, 1, 0.95), paper: rgb(1, 1, 1),
                       lines: rgb(0.43, 0.39, 0.72), pencil: mint, tip: tip)
    case .dark:
        // Dark icon: transparent background, the system adds a dark one.
        return Palette(gradient: nil, corners: rgb(0.62, 0.55, 1), paper: rgb(0.93, 0.92, 0.98),
                       lines: rgb(0.43, 0.39, 0.72), pencil: mint, tip: tip)
    case .tinted:
        // Tinted icon: grayscale on black, the system applies the tint.
        return Palette(gradient: (rgb(0, 0, 0), rgb(0, 0, 0)), corners: rgb(0.7, 0.7, 0.7),
                       paper: rgb(1, 1, 1), lines: rgb(0.35, 0.35, 0.35),
                       pencil: rgb(0.85, 0.85, 0.85), tip: rgb(1, 1, 1))
    }
}

/// Draws the motif in a 1024 unit space. Origin is bottom left.
func drawMotif(_ c: CGContext, _ p: Palette, tile: Bool) {
    let full = CGRect(x: 0, y: 0, width: 1024, height: 1024)
    if let (start, end) = p.gradient {
        c.saveGState()
        if tile {
            // Launch logo: rounded tile like the Mac icon.
            c.addPath(CGPath(roundedRect: full.insetBy(dx: 24, dy: 24), cornerWidth: 218, cornerHeight: 218, transform: nil))
            c.clip()
        }
        let g = CGGradient(colorsSpace: space, colors: [start, end] as CFArray, locations: [0, 1])!
        // Same direction as NSGradient angle -60: top left to bottom right.
        c.drawLinearGradient(g, start: CGPoint(x: 256, y: 955), end: CGPoint(x: 768, y: 69), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    // Four capture corners.
    c.setStrokeColor(p.corners)
    c.setLineWidth(30); c.setLineCap(.round); c.setLineJoin(.round)
    for (x, y, sx, sy) in [(CGFloat(180), CGFloat(820), CGFloat(1), CGFloat(-1)), (844, 820, -1, -1), (180, 204, 1, 1), (844, 204, -1, 1)] {
        c.move(to: CGPoint(x: x, y: y + sy * 90))
        c.addLine(to: CGPoint(x: x, y: y))
        c.addLine(to: CGPoint(x: x + sx * 90, y: y))
        c.strokePath()
    }
    // Note sheet.
    c.setFillColor(p.paper)
    c.addPath(CGPath(roundedRect: CGRect(x: 306, y: 260, width: 416, height: 510), cornerWidth: 48, cornerHeight: 48, transform: nil))
    c.fillPath()
    c.setStrokeColor(p.lines); c.setLineWidth(25)
    for (y, length) in [(CGFloat(660), CGFloat(222)), (564, 222), (468, 140)] {
        c.move(to: CGPoint(x: 368, y: y)); c.addLine(to: CGPoint(x: 368 + length, y: y)); c.strokePath()
    }
    // Annotation pencil.
    c.saveGState()
    c.translateBy(x: 684, y: 310); c.rotate(by: -42 * .pi / 180)
    c.setFillColor(p.pencil)
    c.addPath(CGPath(roundedRect: CGRect(x: -47, y: 0, width: 94, height: 320), cornerWidth: 20, cornerHeight: 20, transform: nil))
    c.fillPath()
    c.setFillColor(p.tip)
    c.move(to: CGPoint(x: -47, y: 20)); c.addLine(to: CGPoint(x: 0, y: -65)); c.addLine(to: CGPoint(x: 47, y: 20)); c.closePath()
    c.fillPath()
    c.restoreGState()
}

func render(_ style: Style, pixels: Int, opaque: Bool, to url: URL) throws {
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: alpha.rawValue)!
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawMotif(c, palette(style), tile: style == .tile)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, c.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

// App icon: full bleed, the system applies the mask. Light must be opaque.
let icon = assets.appendingPathComponent("AppIcon.appiconset")
try render(.light, pixels: 1024, opaque: true, to: icon.appendingPathComponent("AppIcon.png"))
try render(.dark, pixels: 1024, opaque: false, to: icon.appendingPathComponent("AppIcon-Dark.png"))
try render(.tinted, pixels: 1024, opaque: true, to: icon.appendingPathComponent("AppIcon-Tinted.png"))

// Launch logo: 120 pt rounded tile on the LaunchBackground color.
let launch = assets.appendingPathComponent("LaunchLogo.imageset")
try FileManager.default.createDirectory(at: launch, withIntermediateDirectories: true)
for scale in 1...3 {
    let suffix = scale == 1 ? "" : "@\(scale)x"
    try render(.tile, pixels: 120 * scale, opaque: false, to: launch.appendingPathComponent("LaunchLogo\(suffix).png"))
}
