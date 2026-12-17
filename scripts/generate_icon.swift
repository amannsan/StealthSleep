#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

/// Generates a minimal macOS-style app icon for StealthSleep:
/// - Deep obsidian squircle (pitch-black display)
/// - Crisp silver-white crescent moon (fake sleep)
/// - Single quiet cyan 4-point spark inside the crescent (AI awake underneath)
func renderIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Scale coordinate system to canonical 1024x1024 canvas
    let scale = s / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    // 1. Apple HIG standard icon bounds: 824x824 centered inside 1024x1024
    let inset: CGFloat = 100.0
    let box = CGRect(x: inset, y: inset, width: 824.0, height: 824.0)
    let cornerRadius: CGFloat = 185.0
    let squircle = CGPath(roundedRect: box, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.42))
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip inside squircle for background gradient & glow
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Deep obsidian-midnight vertical gradient
    let bgColors = [
        CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0), // Top (#1C212E)
        CGColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)  // Bottom (#0A0D14)
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100),
        options: []
    )

    // Subtle radial ambient glow behind the AI spark
    let sparkCenter = CGPoint(x: 618, y: 598)
    let glowColors = [
        CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.26), // Cyan glow
        CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.0)
    ] as CFArray
    let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glowGrad,
        startCenter: sparkCenter,
        startRadius: 8,
        endCenter: sparkCenter,
        endRadius: 230,
        options: []
    )

    // 2. Crescent Moon (computed cleanly by rendering offscreen mask or exact circle intersection)
    // Using an offscreen alpha layer so the cutout is 100% razor-sharp at any resolution.
    ctx.saveGState()
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    let moonCenter = CGPoint(x: 492, y: 504)
    let moonRadius: CGFloat = 226.0
    let moonRect = CGRect(
        x: moonCenter.x - moonRadius,
        y: moonCenter.y - moonRadius,
        width: moonRadius * 2,
        height: moonRadius * 2
    )

    // Draw full moon with subtle cool-white gradient
    ctx.saveGState()
    ctx.addEllipse(in: moonRect)
    ctx.clip()
    let moonColors = [
        CGColor(red: 0.98, green: 0.99, blue: 1.00, alpha: 1.0),
        CGColor(red: 0.78, green: 0.84, blue: 0.91, alpha: 1.0)
    ] as CFArray
    let moonGrad = CGGradient(colorsSpace: colorSpace, colors: moonColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        moonGrad,
        start: CGPoint(x: 340, y: 720),
        end: CGPoint(x: 640, y: 280),
        options: []
    )
    ctx.restoreGState()

    // Carve out inner circle with clear blend mode to form a crisp crescent
    let cutCenter = CGPoint(x: 582, y: 584)
    let cutRadius: CGFloat = 192.0
    let cutRect = CGRect(
        x: cutCenter.x - cutRadius,
        y: cutCenter.y - cutRadius,
        width: cutRadius * 2,
        height: cutRadius * 2
    )
    ctx.setBlendMode(.clear)
    ctx.fillEllipse(in: cutRect)

    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // 3. Minimal 4-point AI spark inside the crescent hollow
    let sparkR: CGFloat = 68.0
    let sparkPath = CGMutablePath()
    let cx = sparkCenter.x
    let cy = sparkCenter.y
    let ctrl: CGFloat = sparkR * 0.22

    sparkPath.move(to: CGPoint(x: cx, y: cy + sparkR))
    sparkPath.addQuadCurve(to: CGPoint(x: cx + sparkR, y: cy), control: CGPoint(x: cx + ctrl, y: cy + ctrl))
    sparkPath.addQuadCurve(to: CGPoint(x: cx, y: cy - sparkR), control: CGPoint(x: cx + ctrl, y: cy - ctrl))
    sparkPath.addQuadCurve(to: CGPoint(x: cx - sparkR, y: cy), control: CGPoint(x: cx - ctrl, y: cy - ctrl))
    sparkPath.addQuadCurve(to: CGPoint(x: cx, y: cy + sparkR), control: CGPoint(x: cx - ctrl, y: cy + ctrl))
    sparkPath.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 22, color: CGColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 0.85))
    ctx.addPath(sparkPath)
    ctx.setFillColor(CGColor(red: 0.45, green: 0.87, blue: 1.0, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(sparkPath)
    ctx.clip()
    let sparkColors = [
        CGColor(red: 0.94, green: 0.99, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
    ] as CFArray
    let sparkGrad = CGGradient(colorsSpace: colorSpace, colors: sparkColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        sparkGrad,
        start: CGPoint(x: cx, y: cy + sparkR),
        end: CGPoint(x: cx, y: cy - sparkR),
        options: []
    )
    ctx.restoreGState()

    // Crisp inner hairline border so the obsidian icon stands out cleanly in Dark Mode
    let borderBox = box.insetBy(dx: 1.5, dy: 1.5)
    let borderPath = CGPath(roundedRect: borderBox, cornerWidth: cornerRadius - 1.5, cornerHeight: cornerRadius - 1.5, transform: nil)
    ctx.addPath(borderPath)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.11))
    ctx.setLineWidth(3.0)
    ctx.strokePath()

    ctx.restoreGState() // End squircle clip

    return ctx.makeImage()!
}

func savePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url)
}

// Entry point
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let rootDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = rootDir.appendingPathComponent("Resources")
let iconsetDir = FileManager.default.temporaryDirectory.appendingPathComponent("StealthSleep-\(getpid()).iconset")

try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
try? FileManager.default.removeItem(at: iconsetDir)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconsetDir) }

let iconSpecs: [(String, Int)] = [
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

for (filename, px) in iconSpecs {
    let img = renderIcon(size: px)
    try savePNG(img, to: iconsetDir.appendingPathComponent(filename))
}

// Export 512px PNG for GitHub README
let readmeImg = renderIcon(size: 512)
let readmePNG = resourcesDir.appendingPathComponent("icon.png")
try savePNG(readmeImg, to: readmePNG)

// Build .icns via macOS iconutil
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try proc.run()
proc.waitUntilExit()

guard proc.terminationStatus == 0 else {
    fputs("Error: iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}

print("Generated:", icnsURL.path)
print("Generated:", readmePNG.path)
