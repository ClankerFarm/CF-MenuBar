// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import CoreGraphics

let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let projectDir = scriptDir.deletingLastPathComponent()
let brandDir = projectDir.appendingPathComponent("Resources/Brand")
try FileManager.default.createDirectory(at: brandDir, withIntermediateDirectories: true)

func makeBitmap(_ width: Int, _ height: Int) -> (NSBitmapImageRep, CGContext) {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: width, height: height)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    return (rep, ctx)
}

func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GenerateRoboticsBrand", code: 1)
    }
    try data.write(to: url)
}

func squirclePath(rect: CGRect, radius: CGFloat) -> CGPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).cgPath
}

// MARK: - 1. AppIcon-Default.png (1024x1024)
do {
    let size: CGFloat = 1024
    let (rep, ctx) = makeBitmap(1024, 1024)
    let cs = CGColorSpaceCreateDeviceRGB()

    // macOS icon grid margin (~100px inset on 1024 canvas)
    let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bgPath = squirclePath(rect: iconRect, radius: 186)

    // Subtle outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28,
                  color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to icon squircle for background gradient & precision grid
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let bgGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 0.13, green: 0.16, blue: 0.22, alpha: 1),
            CGColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1),
            CGColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(bgGrad,
                           start: CGPoint(x: size * 0.5, y: iconRect.maxY),
                           end: CGPoint(x: size * 0.5, y: iconRect.minY),
                           options: [])

    // Subtle cyan ambient glow behind robot chassis
    let glowGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 0.10, green: 0.78, blue: 0.96, alpha: 0.24),
            CGColor(red: 0.10, green: 0.78, blue: 0.96, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(glowGrad,
                           startCenter: CGPoint(x: 512, y: 520), startRadius: 20,
                           endCenter: CGPoint(x: 512, y: 520), endRadius: 340,
                           options: [])

    // Inner metallic rim highlight
    ctx.addPath(squirclePath(rect: iconRect.insetBy(dx: 3, dy: 3), radius: 183))
    ctx.setStrokeColor(CGColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 0.22))
    ctx.setLineWidth(5)
    ctx.strokePath()
    ctx.restoreGState()

    // Robotics Emblem: Precision chamfered robot head + antenna + glowing visor
    // Antenna stem & beacon
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setStrokeColor(CGColor(red: 0.78, green: 0.84, blue: 0.92, alpha: 1))
    ctx.setLineWidth(22)
    ctx.move(to: CGPoint(x: 512, y: 690))
    ctx.addLine(to: CGPoint(x: 512, y: 765))
    ctx.strokePath()

    // Antenna tip beacon
    let beaconRect = CGRect(x: 486, y: 764, width: 52, height: 52)
    ctx.setShadow(offset: .zero, blur: 20,
                  color: CGColor(red: 0.12, green: 0.85, blue: 1.0, alpha: 0.9))
    ctx.setFillColor(CGColor(red: 0.22, green: 0.88, blue: 1.0, alpha: 1))
    ctx.fillEllipse(in: beaconRect)
    ctx.restoreGState()

    // Side ear/sensor pods
    let leftPod = CGRect(x: 226, y: 424, width: 46, height: 156)
    let rightPod = CGRect(x: 752, y: 424, width: 46, height: 156)
    ctx.setFillColor(CGColor(red: 0.42, green: 0.49, blue: 0.60, alpha: 1))
    ctx.addPath(squirclePath(rect: leftPod, radius: 18))
    ctx.addPath(squirclePath(rect: rightPod, radius: 18))
    ctx.fillPath()

    // Main robot chassis head (chamfered metallic gradient)
    let headRect = CGRect(x: 276, y: 312, width: 472, height: 378)
    let headPath = squirclePath(rect: headRect, radius: 92)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24,
                  color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.5))
    ctx.addPath(headPath)
    ctx.setFillColor(CGColor(red: 0.82, green: 0.87, blue: 0.93, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(headPath)
    ctx.clip()
    let metalGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 0.94, green: 0.96, blue: 0.99, alpha: 1),
            CGColor(red: 0.76, green: 0.82, blue: 0.89, alpha: 1),
            CGColor(red: 0.58, green: 0.65, blue: 0.74, alpha: 1),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(metalGrad,
                           start: CGPoint(x: 512, y: headRect.maxY),
                           end: CGPoint(x: 512, y: headRect.minY),
                           options: [])
    ctx.restoreGState()

    // Recessed dark visor bay
    let visorRect = CGRect(x: 326, y: 422, width: 372, height: 174)
    let visorPath = squirclePath(rect: visorRect, radius: 56)
    ctx.addPath(visorPath)
    ctx.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.11, alpha: 1))
    ctx.fillPath()

    // Glowing dual optical sensors + visor bridge
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 22,
                  color: CGColor(red: 0.12, green: 0.85, blue: 1.0, alpha: 0.95))
    ctx.setFillColor(CGColor(red: 0.24, green: 0.90, blue: 1.0, alpha: 1))

    // Left eye
    ctx.addPath(squirclePath(rect: CGRect(x: 376, y: 472, width: 84, height: 74), radius: 28))
    // Right eye
    ctx.addPath(squirclePath(rect: CGRect(x: 564, y: 472, width: 84, height: 74), radius: 28))
    ctx.fillPath()

    // Connecting telemetry bar
    ctx.setFillColor(CGColor(red: 0.24, green: 0.90, blue: 1.0, alpha: 0.45))
    ctx.fill(CGRect(x: 474, y: 504, width: 76, height: 10))
    ctx.restoreGState()

    // Lower chin vent / mechanical grille
    for i in 0..<3 {
        let vx = CGFloat(444 + i * 54)
        let vent = CGRect(x: vx, y: 356, width: 28, height: 18)
        ctx.addPath(squirclePath(rect: vent, radius: 8))
        ctx.setFillColor(CGColor(red: 0.22, green: 0.27, blue: 0.34, alpha: 0.85))
        ctx.fillPath()
    }

    try savePNG(rep, to: brandDir.appendingPathComponent("AppIcon-Default.png"))
}

// MARK: - 2. logo.png (512x512 monochrome black-on-transparent for MenuBarIcon template)
do {
    let (rep, ctx) = makeBitmap(512, 512)
    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))

    // Crisp geometric robot silhouette scaled for 12.5pt menu bar template clarity
    // Antenna
    ctx.setLineCap(.round)
    ctx.setLineWidth(28)
    ctx.move(to: CGPoint(x: 256, y: 388))
    ctx.addLine(to: CGPoint(x: 256, y: 446))
    ctx.strokePath()
    ctx.fillEllipse(in: CGRect(x: 228, y: 438, width: 56, height: 56))

    // Side sensor ears
    ctx.addPath(squirclePath(rect: CGRect(x: 18, y: 170, width: 42, height: 136), radius: 18))
    ctx.addPath(squirclePath(rect: CGRect(x: 452, y: 170, width: 42, height: 136), radius: 18))
    ctx.fillPath()

    // Robot head block
    let headRect = CGRect(x: 68, y: 68, width: 376, height: 324)
    ctx.addPath(squirclePath(rect: headRect, radius: 84))
    ctx.fillPath()

    // Cut out visor + dual eyes cleanly with clear blend mode so template icon is crisp
    ctx.saveGState()
    ctx.setBlendMode(.clear)
    ctx.addPath(squirclePath(rect: CGRect(x: 120, y: 168, width: 104, height: 96), radius: 34))
    ctx.addPath(squirclePath(rect: CGRect(x: 288, y: 168, width: 104, height: 96), radius: 34))
    ctx.addPath(squirclePath(rect: CGRect(x: 190, y: 106, width: 132, height: 24), radius: 12))
    ctx.fillPath()
    ctx.restoreGState()

    try savePNG(rep, to: brandDir.appendingPathComponent("logo.png"))
}

print("Generated Robotics brand assets in \(brandDir.path)")
