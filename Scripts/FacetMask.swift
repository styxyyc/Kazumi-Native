// Construct opacity masks for the two 30-degree folds and the 90-degree paper edge.
// No reference pixels are used. Each foreground face remains an editable vector.
import AppKit
import Foundation

enum MaskError: Error { case arguments, rasterization }

struct PaperLight {
    let edge: Double
    let spread: Double
    let value: Double
    let contact: Double
    let radius: Double
    let offset: Double
    let wide: Bool

    static let variants = [
        "a": Self(edge: 1.25, spread: 26, value: 0.226, contact: 0.245, radius: 12, offset: 0, wide: false),
        "b": Self(edge: 5.2, spread: 35, value: 0.167, contact: 0.16, radius: 19, offset: 0, wide: false),
        "c": Self(edge: 2.6, spread: 37, value: 0.285, contact: 0.19, radius: 14, offset: 0, wide: false),
        "d": Self(edge: 26, spread: 38, value: 0.362, contact: 0.22, radius: 17, offset: 7, wide: true),
        "e": Self(edge: 11, spread: 54, value: 0.247, contact: 0.20, radius: 15, offset: 9, wide: true),
        "f": Self(edge: 29, spread: 47, value: 0.384, contact: 0.22, radius: 16, offset: 6, wide: true),
        // Final pairs, with G7d's silhouette at 1.56× opacity in daylight.
        // The night appearance uses the original "f" silhouette and color-specific lighting.
        "p": Self(edge: 26, spread: 38, value: 0.362 * 1.56, contact: 0.22, radius: 17, offset: 7, wide: true),
    ]
    // The triangle has a vertical half-span of 340 pt before corner rounding.
    let stem = 282.0
    let span = 340.0
    let direction = sqrt(3.0) / 2

    func smooth(_ value: Double) -> Double {
        let t = max(0, min(1, value))
        return t * t * (3 - 2 * t)
    }

    func beam(_ n: Double, _ distance: Double, vertical: Bool = false) -> Double {
        let t = max(0, distance)
        guard t < 1 else { return 0 }
        let width = spread * (vertical ? 1.06 : 1) * (1 - 0.35 * t * t)
        let fade = 1 - smooth((t - (wide ? 0.15 : 0.02)) / (wide ? 0.85 : 0.98))
        let relative = n - offset * (1 - t)
        let zone = wide ? min(16, 0.48 * edge) * (1 - t * t) : 0
        let u = max(0, abs(relative) - zone) / (relative < 0 ? edge + 6 * t * t : width)
        let broad = exp(-0.5 * u * u)
        let crease = exp(-abs(n) / (wide ? 20 : 6))
        let mix = wide ? 0.08 : 0.23
        return value * fade * (broad * (1 - mix) + crease * mix)
    }

    func coverage(_ x: Double, _ y: Double) -> (Double, Double) {
        let v = abs(y)
        let safety = smooth((475 - v) / 65) * smooth((463 - abs(x + stem - 512)) / 60)
        let upright = beam(-x, (v - span + 88) / 213, vertical: true)
        let axial = direction * x + v / 2
        let normal = (direction * v - x / 2) * (y >= 0 ? 1 : -1)
        let side = beam(normal, (axial - span) / (wide ? 390 : 369)) * smooth((axial - span + 115) / 100)
        let behind = max(upright, side) * safety
        guard x > 0 else { return (behind, 0) }
        let inside = (span - v) * direction - x / 2
        let interior = smooth(inside / 2) * smooth(x / 2)
        let lower = direction * y - x / 2
        let crease = lower >= 0 ? lower : direction * y + x / 2
        let shadow = 0.68 * exp(-abs(crease) / radius) + 0.32 * exp(-abs(crease) / 3.2)
        let strength = contact * (1 - 0.25 * smooth(axial / span))
        return (behind, strength * shadow * smooth(crease + 0.5) * interior)
    }
}

func raster() throws -> NSBitmapImageRep {
    guard
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bitmapFormat: .alphaNonpremultiplied, bytesPerRow: 4096, bitsPerPixel: 32
        ), image.bitmapData != nil
    else { throw MaskError.rasterization }
    return image
}

func write(_ image: NSBitmapImageRep, at file: URL) throws {
    guard let data = image.representation(using: .png, properties: [:]) else { throw MaskError.rasterization }
    try data.write(to: file, options: .atomic)
}

let arguments = CommandLine.arguments
guard arguments.count == 3, let light = PaperLight.variants[arguments[1]] else { throw MaskError.arguments }
let destination = URL(filePath: arguments[2], directoryHint: .isDirectory)
let beam = try raster()
let fold = try raster()
guard let a = beam.bitmapData, let b = fold.bitmapData else { throw MaskError.rasterization }

for row in 0..<1024 {
    for column in 0..<1024 {
        let offset = (row * 1024 + column) * 4
        let values = light.coverage(Double(column) + 0.5 - light.stem, Double(row) + 0.5 - 512)
        a[offset] = 43
        a[offset + 1] = 59
        a[offset + 2] = 84
        a[offset + 3] = UInt8(clamping: Int((values.0 * 255).rounded()))
        b[offset] = 10
        b[offset + 1] = 32
        b[offset + 2] = 80
        b[offset + 3] = UInt8(clamping: Int((values.1 * 255).rounded()))
    }
}
try write(beam, at: destination.appending(path: "Light.png"))
try write(fold, at: destination.appending(path: "Fold.png"))
