import AppKit
import Foundation

func renderIcon(size: Int, to url: URL) throws {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // 1. macOS squircle base
    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let bgGrad = NSGradient(colors: [
        NSColor(calibratedRed: 0.04, green: 0.09, blue: 0.19, alpha: 1.0),
        NSColor(calibratedRed: 0.07, green: 0.16, blue: 0.31, alpha: 1.0),
        NSColor(calibratedRed: 0.09, green: 0.24, blue: 0.44, alpha: 1.0)
    ])!
    bgGrad.draw(in: squircle, angle: -55)

    // Subtle glass border
    NSColor.white.withAlphaComponent(0.18).setStroke()
    squircle.lineWidth = max(1.0, s * 0.015)
    squircle.stroke()

    // Helper for coordinate mapping in a 100x100 normalized design box (origin bottom-left)
    // Centered in the squircle, slightly lifted to leave room for the pulse bar below
    func pt(_ nx: CGFloat, _ ny: CGFloat) -> NSPoint {
        let boxSize = rect.width * 0.54
        let ox = rect.midX - boxSize * 0.4925
        let oy = rect.midY - boxSize * 0.33
        return NSPoint(x: ox + (nx / 100.0) * boxSize, y: oy + (ny / 100.0) * boxSize)
    }

    // 2. Flutter-inspired geometric double-ribbon mark (in AppKit bottom-left coordinates)
    // Top long diagonal ribbon (top-right down to mid-left)
    let topRibbon = NSBezierPath()
    topRibbon.move(to: pt(60, 96))
    topRibbon.line(to: pt(85, 96))
    topRibbon.line(to: pt(26, 37))
    topRibbon.line(to: pt(13.5, 49.5))
    topRibbon.close()

    let skyGrad = NSGradient(colors: [
        NSColor(calibratedRed: 0.38, green: 0.84, blue: 1.0, alpha: 1.0),
        NSColor(calibratedRed: 0.24, green: 0.74, blue: 0.98, alpha: 1.0)
    ])!
    skyGrad.draw(in: topRibbon, angle: -45)

    // Lower-right upper diagonal wing
    let upperWing = NSBezierPath()
    upperWing.move(to: pt(60, 56))
    upperWing.line(to: pt(85, 56))
    upperWing.line(to: pt(47.5, 18.5))
    upperWing.line(to: pt(35, 31))
    upperWing.close()
    NSColor(calibratedRed: 0.25, green: 0.76, blue: 0.99, alpha: 1.0).setFill()
    upperWing.fill()

    // Center diamond junction
    let junction = NSBezierPath()
    junction.move(to: pt(35, 31))
    junction.line(to: pt(47.5, 43.5))
    junction.line(to: pt(60, 31))
    junction.line(to: pt(47.5, 18.5))
    junction.close()
    NSColor(calibratedRed: 0.16, green: 0.65, blue: 0.94, alpha: 1.0).setFill()
    junction.fill()

    // Bottom-right lower leg
    let lowerWing = NSBezierPath()
    lowerWing.move(to: pt(47.5, 18.5))
    lowerWing.line(to: pt(60, 31))
    lowerWing.line(to: pt(85, 6))
    lowerWing.line(to: pt(60, 6))
    lowerWing.close()
    NSColor(calibratedRed: 0.02, green: 0.45, blue: 0.78, alpha: 1.0).setFill()
    lowerWing.fill()

    // Crisp fold shadow triangle neatly inside the lower leg
    let shadowFold = NSBezierPath()
    shadowFold.move(to: pt(47.5, 18.5))
    shadowFold.line(to: pt(60, 31))
    shadowFold.line(to: pt(68.5, 22.5))
    shadowFold.close()
    NSColor(calibratedRed: 0.01, green: 0.31, blue: 0.58, alpha: 1.0).setFill()
    shadowFold.fill()

    // 3. Sleek Mint-Emerald Pulse ECG Accent along bottom of icon
    let pulse = NSBezierPath()
    let py = rect.minY + rect.height * 0.145
    pulse.move(to: NSPoint(x: rect.minX + rect.width * 0.15, y: py))
    pulse.line(to: NSPoint(x: rect.minX + rect.width * 0.34, y: py))
    pulse.line(to: NSPoint(x: rect.minX + rect.width * 0.40, y: py + rect.height * 0.07))
    pulse.line(to: NSPoint(x: rect.minX + rect.width * 0.47, y: py - rect.height * 0.065))
    pulse.line(to: NSPoint(x: rect.minX + rect.width * 0.54, y: py + rect.height * 0.085))
    pulse.line(to: NSPoint(x: rect.minX + rect.width * 0.60, y: py - rect.height * 0.03))
    pulse.line(to: NSPoint(x: rect.minX + rect.width * 0.65, y: py))
    pulse.line(to: NSPoint(x: rect.minX + rect.width * 0.85, y: py))
    pulse.lineCapStyle = .round
    pulse.lineJoinStyle = .round

    let glow = pulse.copy() as! NSBezierPath
    glow.lineWidth = max(2.5, s * 0.055)
    NSColor(calibratedRed: 0.18, green: 0.92, blue: 0.68, alpha: 0.32).setStroke()
    glow.stroke()

    pulse.lineWidth = max(1.5, s * 0.028)
    NSColor(calibratedRed: 0.35, green: 0.97, blue: 0.78, alpha: 1.0).setStroke()
    pulse.stroke()

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 1)
    }
    try png.write(to: url)
}

let outUrl = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
try renderIcon(size: 1024, to: outUrl)
print("Generated Flutter icon at \(outUrl.path)")
