#!/usr/bin/env swift
import AppKit

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: make_icon.swift <output_png_path>\n", stderr)
    exit(1)
}

let outPath = CommandLine.arguments[1]
let size = CGSize(width: 1024, height: 1024)

let image = NSImage(size: size)
image.lockFocus()

let ctx = NSGraphicsContext.current!.cgContext

// Outer macOS squircle padding
let rect = CGRect(x: 92, y: 92, width: 840, height: 840)
let cornerRadius: CGFloat = 190
let roundedPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: NSColor.black.withAlphaComponent(0.32).cgColor)
ctx.addPath(roundedPath)
ctx.setFillColor(NSColor(srgbRed: 0.14, green: 0.45, blue: 0.96, alpha: 1.0).cgColor)
ctx.fillPath()
ctx.restoreGState()

// Rich vibrant gradient background
ctx.saveGState()
ctx.addPath(roundedPath)
ctx.clip()
let colors = [
    NSColor(srgbRed: 0.22, green: 0.56, blue: 1.0, alpha: 1.0).cgColor,
    NSColor(srgbRed: 0.44, green: 0.25, blue: 0.92, alpha: 1.0).cgColor
] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 930), end: CGPoint(x: 920, y: 100), options: [])

// Subtle top highlight
let topGlow = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [NSColor.white.withAlphaComponent(0.28).cgColor, NSColor.clear.cgColor] as CFArray,
    locations: [0.0, 0.55]
)!
ctx.drawLinearGradient(topGlow, start: CGPoint(x: 512, y: 932), end: CGPoint(x: 512, y: 460), options: [])
ctx.restoreGState()

// Stacked floating clipboard cards inside icon
func drawCard(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, r: CGFloat, alpha: CGFloat, headerColor: NSColor?) {
    ctx.saveGState()
    let cardRect = CGRect(x: x, y: y, width: w, height: h)
    let path = CGPath(roundedRect: cardRect, cornerWidth: r, cornerHeight: r, transform: nil)
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: NSColor.black.withAlphaComponent(0.22).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    if let headerColor {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let headerRect = CGRect(x: x, y: y + h - 88, width: w, height: 88)
        ctx.setFillColor(headerColor.cgColor)
        ctx.fill(headerRect)

        // Subtle content lines inside card
        ctx.setFillColor(NSColor(srgbRed: 0.2, green: 0.24, blue: 0.34, alpha: 0.22).cgColor)
        let line1 = CGPath(roundedRect: CGRect(x: x + 46, y: y + h - 155, width: w - 92, height: 28), cornerWidth: 14, cornerHeight: 14, transform: nil)
        let line2 = CGPath(roundedRect: CGRect(x: x + 46, y: y + h - 205, width: w - 150, height: 28), cornerWidth: 14, cornerHeight: 14, transform: nil)
        let line3 = CGPath(roundedRect: CGRect(x: x + 46, y: y + h - 255, width: w - 120, height: 28), cornerWidth: 14, cornerHeight: 14, transform: nil)
        ctx.addPath(line1); ctx.fillPath()
        ctx.addPath(line2); ctx.fillPath()
        ctx.addPath(line3); ctx.fillPath()
        ctx.restoreGState()
    }
}

// Back stacked card
drawCard(x: 274, y: 310, w: 476, h: 460, r: 52, alpha: 0.42, headerColor: nil)
// Middle card
drawCard(x: 244, y: 268, w: 536, h: 465, r: 54, alpha: 0.72, headerColor: nil)
// Front hero clipboard card
drawCard(x: 214, y: 218, w: 596, h: 472, r: 56, alpha: 0.98, headerColor: NSColor(srgbRed: 1.0, green: 0.56, blue: 0.18, alpha: 1.0))

// Clipboard clip tab at top center
ctx.saveGState()
let clipRect = CGRect(x: 406, y: 654, width: 212, height: 78)
let clipPath = CGPath(roundedRect: clipRect, cornerWidth: 36, cornerHeight: 36, transform: nil)
ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: NSColor.black.withAlphaComponent(0.2).cgColor)
ctx.addPath(clipPath)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillPath()
ctx.restoreGState()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outPath))
