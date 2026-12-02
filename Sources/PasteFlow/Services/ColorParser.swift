import Foundation
import AppKit
import SwiftUI

enum ColorParser {
    /// Attempts to parse a color string (#RGB, #RRGGBB, #RRGGBBAA, rgb(...), rgba(...), hsl(...))
    /// Returns normalized hex string "#RRGGBB" if matched.
    static func parseHex(from raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 4 && s.count <= 40 else { return nil }

        // 1. Hex: #RGB, #RRGGBB, #RRGGBBAA
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            let validHex = hex.allSatisfy { $0.isHexDigit }
            guard validHex else { return nil }
            if hex.count == 3 {
                let chars = Array(hex)
                let expanded = "\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
                return "#\(expanded.uppercased())"
            } else if hex.count == 6 {
                return "#\(hex.uppercased())"
            } else if hex.count == 8 {
                return "#\(hex.prefix(6).uppercased())"
            }
            return nil
        }

        // 2. rgb(r, g, b) or rgba(r, g, b, a)
        let lower = s.lowercased()
        if (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")) && lower.hasSuffix(")") {
            guard let start = lower.firstIndex(of: "("), let end = lower.lastIndex(of: ")") else { return nil }
            let inner = lower[lower.index(after: start)..<end]
            let parts = inner.split { $0 == "," || $0 == " " || $0 == "/" }.map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard parts.count >= 3,
                  let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2]),
                  r >= 0, r <= 255, g >= 0, g <= 255, b >= 0, b <= 255 else {
                return nil
            }
            return String(format: "#%02X%02X%02X", Int(r.rounded()), Int(g.rounded()), Int(b.rounded()))
        }

        // 3. hsl(h, s%, l%)
        if (lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(")) && lower.hasSuffix(")") {
            guard let start = lower.firstIndex(of: "("), let end = lower.lastIndex(of: ")") else { return nil }
            let inner = lower[lower.index(after: start)..<end]
            let parts = inner.split { $0 == "," || $0 == " " || $0 == "/" }.map {
                String($0).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "deg", with: "")
            }.filter { !$0.isEmpty }
            guard parts.count >= 3,
                  let h = Double(parts[0]), let sat = Double(parts[1]), let light = Double(parts[2]),
                  sat >= 0, sat <= 100, light >= 0, light <= 100 else {
                return nil
            }
            let (r, g, b) = hslToRGB(h: h.truncatingRemainder(dividingBy: 360), s: sat / 100.0, l: light / 100.0)
            return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
        }

        return nil
    }

    static func nsColor(fromHex hex: String) -> NSColor? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    static func swiftUIColor(fromHex hex: String) -> Color {
        if let ns = nsColor(fromHex: hex) {
            return Color(nsColor: ns)
        }
        return Color.accentColor
    }

    static func isLightColor(hex: String) -> Bool {
        guard let ns = nsColor(fromHex: hex)?.usingColorSpace(.sRGB) else { return false }
        let luminance = 0.299 * ns.redComponent + 0.587 * ns.greenComponent + 0.114 * ns.blueComponent
        return luminance > 0.62
    }

    static func rgbString(fromHex hex: String) -> String {
        guard let ns = nsColor(fromHex: hex)?.usingColorSpace(.sRGB) else { return "" }
        return "rgb(\(Int((ns.redComponent * 255).rounded())), \(Int((ns.greenComponent * 255).rounded())), \(Int((ns.blueComponent * 255).rounded())))"
    }

    static func hslString(fromHex hex: String) -> String {
        guard let ns = nsColor(fromHex: hex)?.usingColorSpace(.sRGB) else { return "" }
        let r = Double(ns.redComponent)
        let g = Double(ns.greenComponent)
        let b = Double(ns.blueComponent)
        let maxV = max(r, g, b)
        let minV = min(r, g, b)
        let l = (maxV + minV) / 2.0
        var h = 0.0
        var s = 0.0
        if maxV != minV {
            let d = maxV - minV
            s = l > 0.5 ? d / (2.0 - maxV - minV) : d / (maxV + minV)
            if maxV == r {
                h = (g - b) / d + (g < b ? 6 : 0)
            } else if maxV == g {
                h = (b - r) / d + 2
            } else {
                h = (r - g) / d + 4
            }
            h *= 60
        }
        return String(format: "hsl(%.0f, %.0f%%, %.0f%%)", h, s * 100, l * 100)
    }

    static func swiftUICodeString(fromHex hex: String) -> String {
        guard let ns = nsColor(fromHex: hex)?.usingColorSpace(.sRGB) else { return "" }
        return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", ns.redComponent, ns.greenComponent, ns.blueComponent)
    }

    /// Computes the signature Paste.app header color from an app icon:
    /// - Dark-background icons (like Terminal / Antigravity) get their rich deep dark header color
    /// - Colorful icons (like Finder / Cloudflare / Paste / Safari) get their vibrant dominant hue
    static func dominantHex(from image: NSImage) -> String? {
        let size = NSSize(width: 32, height: 32)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        var satR = 0.0, satG = 0.0, satB = 0.0, satWeight = 0.0
        var darkR = 0.0, darkG = 0.0, darkB = 0.0, darkCount = 0.0
        var totalOpaque = 0.0

        for y in 4..<28 {
            for x in 4..<28 {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let a = Double(color.alphaComponent)
                if a < 0.7 { continue }
                totalOpaque += 1

                let r = Double(color.redComponent)
                let g = Double(color.greenComponent)
                let b = Double(color.blueComponent)
                let maxC = max(r, g, b)
                let minC = min(r, g, b)
                let sat = maxC == 0 ? 0 : (maxC - minC) / maxC

                if maxC < 0.24 {
                    darkCount += 1
                    darkR += r
                    darkG += g
                    darkB += b
                }

                // Skip pure white/near-white background pixels when accumulating vibrant hue
                if sat < 0.18 && maxC > 0.80 { continue }
                if sat >= 0.22 && maxC >= 0.20 {
                    let w = (sat * sat + 0.1) * a
                    satR += r * w
                    satG += g * w
                    satB += b * w
                    satWeight += w
                }
            }
        }

        guard totalOpaque > 10 else { return nil }

        // If >42% of the icon is deep dark (e.g. dark app icon with a small colored emblem), use its sleek dark tone!
        if darkCount / totalOpaque > 0.42 {
            let r = min(max(darkR / darkCount, 0), 1)
            let g = min(max(darkG / darkCount, 0), 1)
            let b = min(max(darkB / darkCount, 0), 1)
            return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
        }

        if satWeight > 0.5 {
            let r = min(max(satR / satWeight, 0), 1)
            let g = min(max(satG / satWeight, 0), 1)
            let b = min(max(satB / satWeight, 0), 1)
            // Refine saturation & brightness into Paste.app's luminous, soft-refined header palette
            // (e.g. Finder #6EB0F4, Chrome #5B96F4, Paste #F7BD42 instead of harsh neon colors)
            let ns = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 1
            ns.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            let refinedSat = min(max(s * 0.78, 0.48), 0.80)
            let refinedBri = min(max(v * 1.04, 0.86), 0.96)
            if let refined = NSColor(hue: h, saturation: refinedSat, brightness: refinedBri, alpha: 1.0).usingColorSpace(.sRGB) {
                return String(
                    format: "#%02X%02X%02X",
                    Int((refined.redComponent * 255).rounded()),
                    Int((refined.greenComponent * 255).rounded()),
                    Int((refined.blueComponent * 255).rounded())
                )
            }
            return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
        }

        return nil
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let x = c * (1.0 - abs((h / 60.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = l - c / 2.0
        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case 0..<60:    (r1, g1, b1) = (c, x, 0)
        case 60..<120:  (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default:        (r1, g1, b1) = (c, 0, x)
        }
        return (r1 + m, g1 + m, b1 + m)
    }
}
