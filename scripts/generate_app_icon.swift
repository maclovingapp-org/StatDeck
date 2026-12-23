#!/usr/bin/env swift
//
//  generate_app_icon.swift
//  StatDeck
//
//  Renders the StatDeck app icon ("a living instrument deck") with CoreGraphics +
//  CoreImage only — no external assets — and writes a complete macOS
//  AppIcon.appiconset (PNGs + Contents.json).
//
//  Usage:
//    swift scripts/generate_app_icon.swift <output.appiconset> [--preview-dir <dir>]
//
//  Every pixel size is rendered natively from vector geometry (never a downscale of
//  the 1024 master). Small sizes use simplified layouts: 16 px shows two plates and a
//  heavy trace, 32 px two plates with thicker traces, 64 px three plates without
//  frosting, 128 px and up the full frosted-glass deck (backdrop blur, reference
//  lines, area fill, live-point dot, specular glints).
//
//  With --preview-dir the script additionally writes icon-preview-1024.png and
//  icon-contact-sheet.png (all sizes at 1x on light and dark backgrounds).
//

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Palette

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: sRGB,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255,
            CGFloat((hex >> 8) & 0xFF) / 255,
            CGFloat(hex & 0xFF) / 255,
            alpha,
        ])!
}

func white(_ alpha: CGFloat) -> CGColor { rgb(0xFFFFFF, alpha) }
func black(_ alpha: CGFloat) -> CGColor { rgb(0x000000, alpha) }

enum Palette {
    static let inkTop: UInt32 = 0x16243A
    static let inkBottom: UInt32 = 0x0E1726
    static let arctic: UInt32 = 0x4FB3E8
    static let jade: UInt32 = 0x3CC49A
    static let violet: UInt32 = 0x8B7CF6
    static let glass: UInt32 = 0xB9DDF7   // cool, faintly arctic frost
}

// MARK: - Geometry helpers (design space is 1024 x 1024, y pointing down)

/// Apple-style continuous-corner ("squircle") rounded rectangle.
func continuousRoundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    let limit = min(rect.width, rect.height) / 2 / 1.52866483
    let r = min(radius, limit)
    func tl(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * r, y: rect.minY + y * r) }
    func tr(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.maxX - x * r, y: rect.minY + y * r) }
    func br(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.maxX - x * r, y: rect.maxY - y * r) }
    func bl(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * r, y: rect.maxY - y * r) }

    let p = CGMutablePath()
    p.move(to: tl(1.52866483, 0))
    p.addLine(to: tr(1.52866471, 0))
    p.addCurve(to: tr(0.66993427, 0.06549600), control1: tr(1.08849323, 0), control2: tr(0.86840689, 0))
    p.addLine(to: tr(0.63149399, 0.07491100))
    p.addCurve(to: tr(0.07491176, 0.63149399), control1: tr(0.37282392, 0.16905899), control2: tr(0.16906013, 0.37282401))
    p.addCurve(to: tr(0, 1.52866483), control1: tr(0, 0.86840701), control2: tr(0, 1.08849299))
    p.addLine(to: br(0, 1.52866471))
    p.addCurve(to: br(0.06549569, 0.66993493), control1: br(0, 1.08849323), control2: br(0, 0.86840689))
    p.addLine(to: br(0.07491111, 0.63149399))
    p.addCurve(to: br(0.63149399, 0.07491111), control1: br(0.16905883, 0.37282392), control2: br(0.37282392, 0.16905883))
    p.addCurve(to: br(1.52866471, 0), control1: br(0.86840689, 0), control2: br(1.08849323, 0))
    p.addLine(to: bl(1.52866483, 0))
    p.addCurve(to: bl(0.66993397, 0.06549569), control1: bl(1.08849299, 0), control2: bl(0.86840701, 0))
    p.addLine(to: bl(0.63149399, 0.07491111))
    p.addCurve(to: bl(0.07491111, 0.63149399), control1: bl(0.37282401, 0.16905883), control2: bl(0.16905883, 0.37282401))
    p.addCurve(to: bl(0, 1.52866471), control1: bl(0, 0.86840701), control2: bl(0, 1.08849299))
    p.addLine(to: tl(0, 1.52866483))
    p.addCurve(to: tl(0.06549600, 0.66993397), control1: tl(0, 1.08849299), control2: tl(0, 0.86840701))
    p.addLine(to: tl(0.07491100, 0.63149399))
    p.addCurve(to: tl(0.63149399, 0.07491100), control1: tl(0.16906001, 0.37282401), control2: tl(0.37282401, 0.16906001))
    p.addCurve(to: tl(1.52866483, 0), control1: tl(0.86840701, 0), control2: tl(1.08849299, 0))
    p.closeSubpath()
    return p
}

/// Smooth curve through points (uniform Catmull-Rom converted to cubic Béziers).
func smoothPath(through pts: [CGPoint]) -> CGMutablePath {
    let path = CGMutablePath()
    guard let first = pts.first else { return path }
    path.move(to: first)
    guard pts.count > 1 else { return path }
    for i in 0..<(pts.count - 1) {
        let p0 = pts[max(i - 1, 0)]
        let p1 = pts[i]
        let p2 = pts[i + 1]
        let p3 = pts[min(i + 2, pts.count - 1)]
        let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
        let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
        path.addCurve(to: p2, control1: c1, control2: c2)
    }
    return path
}

// MARK: - Icon specification

/// The macOS 11+ icon grid: an 824 pt squircle centred on a 1024 canvas.
let iconBody = CGRect(x: 100, y: 100, width: 824, height: 824)
let iconRadius: CGFloat = 185.4

struct Trace {
    var values: [CGFloat]          // normalised samples, 0 = bottom of band, 1 = top
    var color: UInt32
    var bandTop: CGFloat           // fraction of plate height
    var bandBottom: CGFloat
    var insetX: CGFloat = 0.10     // fraction of plate width
    var areaFill: Bool = false
    var liveDot: Bool = false
    var widthScale: CGFloat = 1    // relative to the layout line width
}

struct Plate {
    var rect: CGRect
    var radius: CGFloat
    var trace: Trace
}

struct Layout {
    var plates: [Plate]
    var shear: CGFloat              // vertical shear, gives the "cards at an angle" feel
    var lineWidth: CGFloat          // design units at 1024
    var minLinePx: CGFloat          // never thinner than this many device pixels
    var glow: CGFloat               // blur radius (design units) of the trace glow
    var frost: Bool                 // backdrop blur behind each plate
    var detail: Bool                // grid, gridlines, area fill, specular gradients
    var minEdgePx: CGFloat          // minimum plate edge stroke width in pixels
    var edgeAlpha: CGFloat
    var plateFill: CGFloat
}

// Signal data. Distinct shapes so each plate reads as a different metric.
let arcticSignal: [CGFloat] = [0.20, 0.26, 0.22, 0.34, 0.30, 0.52, 0.90, 0.62, 0.44, 0.50, 0.40, 0.56, 0.70]
let jadeSignal: [CGFloat] = [0.40, 0.58, 0.66, 0.56, 0.38, 0.30, 0.42, 0.62, 0.70, 0.60]
let violetSignal: [CGFloat] = [0.46, 0.54, 0.50, 0.40, 0.46, 0.62, 0.58, 0.48, 0.52]

func layout(forPixelSize px: Int) -> Layout {
    switch px {
    case ...16:
        // Two plates, one bold trace, no shear so the plate edges land on pixels.
        return Layout(
            plates: [
                Plate(rect: CGRect(x: 320, y: 192, width: 512, height: 384), radius: 96,
                      trace: Trace(values: [0.2, 0.9, 0.3, 0.8], color: Palette.jade,
                                   bandTop: 0.17, bandBottom: 0.50, insetX: 0.16, widthScale: 0.72)),
                Plate(rect: CGRect(x: 192, y: 448, width: 576, height: 384), radius: 96,
                      trace: Trace(values: [0.10, 0.25, 1.0, 0.35, 0.60], color: Palette.arctic,
                                   bandTop: 0.20, bandBottom: 0.80, insetX: 0.15)),
            ],
            shear: 0, lineWidth: 96, minLinePx: 1.5, glow: 0, frost: false, detail: false,
            minEdgePx: 0, edgeAlpha: 0.0, plateFill: 0.20)
    case ...32:
        return Layout(
            plates: [
                Plate(rect: CGRect(x: 304, y: 224, width: 528, height: 352), radius: 80,
                      trace: Trace(values: [0.40, 0.70, 0.45, 0.60], color: Palette.jade,
                                   bandTop: 0.22, bandBottom: 0.52, insetX: 0.14)),
                Plate(rect: CGRect(x: 192, y: 416, width: 576, height: 384), radius: 80,
                      trace: Trace(values: [0.15, 0.25, 0.95, 0.40, 0.60], color: Palette.arctic,
                                   bandTop: 0.20, bandBottom: 0.80, insetX: 0.13)),
            ],
            shear: 0, lineWidth: 52, minLinePx: 1.6, glow: 20, frost: false, detail: false,
            minEdgePx: 1, edgeAlpha: 0.20, plateFill: 0.12)
    case ...64:
        return Layout(
            plates: fullPlates(simplified: true),
            shear: -0.07, lineWidth: 30, minLinePx: 1.8, glow: 24, frost: false, detail: false,
            minEdgePx: 1, edgeAlpha: 0.18, plateFill: 0.10)
    default:
        return Layout(
            plates: fullPlates(simplified: px < 256),
            shear: -0.07, lineWidth: 12, minLinePx: 1.4, glow: 30, frost: true, detail: true,
            minEdgePx: 0.75, edgeAlpha: 0.16, plateFill: 0.07)
    }
}

func fullPlates(simplified: Bool) -> [Plate] {
    let size = CGSize(width: 540, height: 300)
    let arctic = simplified ? [0.20, 0.30, 0.52, 0.90, 0.50, 0.44, 0.66] : arcticSignal
    let jade = simplified ? [0.40, 0.66, 0.36, 0.62, 0.58] : jadeSignal
    let violet = simplified ? [0.46, 0.54, 0.42, 0.60, 0.50] : violetSignal
    return [
        Plate(rect: CGRect(origin: CGPoint(x: 322, y: 206), size: size), radius: 64,
              trace: Trace(values: violet, color: Palette.violet, bandTop: 0.14, bandBottom: 0.42, insetX: 0.09)),
        Plate(rect: CGRect(origin: CGPoint(x: 242, y: 356), size: size), radius: 64,
              trace: Trace(values: jade, color: Palette.jade, bandTop: 0.13, bandBottom: 0.45, insetX: 0.09)),
        Plate(rect: CGRect(origin: CGPoint(x: 162, y: 506), size: size), radius: 64,
              trace: Trace(values: arctic, color: Palette.arctic, bandTop: 0.20, bandBottom: 0.80,
                           insetX: 0.09, areaFill: true, liveDot: true)),
    ]
}

// MARK: - Rendering

let ciContext = CIContext(options: [.workingColorSpace: sRGB, .outputColorSpace: sRGB])

func makeContext(_ px: Int) -> CGContext {
    let ctx = CGContext(
        data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    return ctx
}

func blurred(_ image: CGImage, radius: CGFloat) -> CGImage {
    let input = CIImage(cgImage: image)
    let blur = CIFilter(name: "CIGaussianBlur")!
    blur.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
    blur.setValue(radius, forKey: kCIInputRadiusKey)
    return ciContext.createCGImage(blur.outputImage!.cropped(to: input.extent), from: input.extent)!
}

/// Fill a path with a vertical linear gradient.
func fillVertical(_ ctx: CGContext, _ path: CGPath, top: CGFloat, bottom: CGFloat, colors: [CGColor], locations: [CGFloat]) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let g = CGGradient(colorsSpace: sRGB, colors: colors as CFArray, locations: locations)!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

/// Stroke a path (clipped to its own interior) with a vertical gradient.
func strokeInsideVertical(_ ctx: CGContext, _ path: CGPath, width: CGFloat, top: CGFloat, bottom: CGFloat,
                          colors: [CGColor], locations: [CGFloat]) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.addPath(path)
    ctx.setLineWidth(width * 2)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let g = CGGradient(colorsSpace: sRGB, colors: colors as CFArray, locations: locations)!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func renderArtwork(px: Int) -> CGImage {
    let L = layout(forPixelSize: px)
    let k = CGFloat(px) / 1024          // device pixels per design unit
    let unitsPerPx = 1 / k
    let ctx = makeContext(px)

    // Flip to a y-down 1024-unit design space.
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: k, y: -k)

    let body = continuousRoundedRect(iconBody, radius: iconRadius)
    ctx.addPath(body)
    ctx.clip()

    // Base: deep ink-navy, lighter at the top.
    fillVertical(ctx, body, top: iconBody.minY, bottom: iconBody.maxY,
                 colors: [rgb(Palette.inkTop), rgb(Palette.inkBottom)], locations: [0, 1])

    // Faint arctic ambience behind the deck.
    do {
        let g = CGGradient(colorsSpace: sRGB,
                           colors: [rgb(Palette.arctic, 0.10), rgb(Palette.arctic, 0)] as CFArray,
                           locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: 560, y: 430), startRadius: 0,
                               endCenter: CGPoint(x: 560, y: 430), endRadius: 460, options: [])
    }

    if L.detail {
        // Instrument graph paper: very faint, only perceptible at large sizes.
        ctx.saveGState()
        ctx.setStrokeColor(white(0.028))
        ctx.setLineWidth(max(1.5, unitsPerPx * 0.6))
        var v: CGFloat = 164
        while v < 924 {
            ctx.move(to: CGPoint(x: v, y: 100)); ctx.addLine(to: CGPoint(x: v, y: 924))
            ctx.move(to: CGPoint(x: 100, y: v)); ctx.addLine(to: CGPoint(x: 924, y: v))
            v += 64
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Group transform: vertical shear about the canvas centre.
    let group = CGAffineTransform(translationX: -512, y: -512)
        .concatenating(CGAffineTransform(a: 1, b: L.shear, c: 0, d: 1, tx: 0, ty: 0))
        .concatenating(CGAffineTransform(translationX: 512, y: 512))

    let lineWidth = max(L.lineWidth, L.minLinePx * unitsPerPx)

    for (index, plate) in L.plates.enumerated() {
        // Atmospheric depth: plates further back carry slightly quieter traces.
        let depth = CGFloat(L.plates.count - 1 - index)
        let traceAlpha = 1 - 0.1 * depth
        let local = continuousRoundedRect(plate.rect, radius: plate.radius)
        var g = group
        let platePath = local.copy(using: &g)!

        // 1. Sample the backdrop *before* this plate casts its shadow, so the glass stays luminous.
        let backdrop = L.frost ? ctx.makeImage().map { blurred($0, radius: 26 * k) } : nil

        // 2. Soft contact shadow cast onto whatever is behind (drawn off-canvas, shadow shifted back).
        ctx.saveGState()
        let far: CGFloat = 4096
        ctx.setShadow(offset: CGSize(width: -far * k, height: -18 * k), blur: 46 * k, color: black(0.45))
        ctx.translateBy(x: far, y: 0)
        ctx.addPath(platePath)
        ctx.setFillColor(black(1))
        ctx.fillPath()
        ctx.restoreGState()

        // 3. Frosted backdrop clipped to the plate.
        if let backdrop {
            ctx.saveGState()
            ctx.addPath(platePath)
            ctx.clip()
            ctx.concatenate(ctx.ctm.inverted())
            ctx.draw(backdrop, in: CGRect(x: 0, y: 0, width: px, height: px))
            ctx.restoreGState()
        } else {
            // Opaque-ish substitute at small sizes so plates separate cleanly.
            ctx.saveGState()
            ctx.addPath(platePath)
            ctx.setFillColor(rgb(Palette.inkTop, 0.85))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 4. Glass veil: slightly lit from above, cooler at the bottom.
        ctx.saveGState()
        ctx.concatenate(group)
        fillVertical(ctx, local, top: plate.rect.minY, bottom: plate.rect.maxY,
                     colors: [rgb(Palette.glass, L.plateFill * 1.9), rgb(Palette.glass, L.plateFill), rgb(Palette.glass, L.plateFill * 0.75)],
                     locations: [0, 0.55, 1])

        // 5. Signal trace, living inside the glass.
        let t = plate.trace
        let r = plate.rect
        let x0 = r.minX + r.width * t.insetX
        let x1 = r.maxX - r.width * t.insetX
        let yTop = r.minY + r.height * t.bandTop
        let yBot = r.minY + r.height * t.bandBottom
        let pts = t.values.enumerated().map { i, v -> CGPoint in
            let fx = t.values.count > 1 ? CGFloat(i) / CGFloat(t.values.count - 1) : 0
            return CGPoint(x: x0 + (x1 - x0) * fx, y: yBot - (yBot - yTop) * v)
        }
        let curve = smoothPath(through: pts)

        ctx.saveGState()
        ctx.addPath(local)
        ctx.clip()

        if L.detail && t.areaFill {
            // Horizontal reference lines (precise, quiet).
            ctx.saveGState()
            ctx.setStrokeColor(white(0.07))
            ctx.setLineWidth(max(2, unitsPerPx * 0.75))
            ctx.setLineDash(phase: 0, lengths: [6, 10])
            for f in [0.20, 0.50, 0.80] as [CGFloat] {
                let y = r.minY + r.height * f
                ctx.move(to: CGPoint(x: x0, y: y)); ctx.addLine(to: CGPoint(x: x1, y: y))
            }
            ctx.strokePath()
            ctx.restoreGState()

            // Area under the curve, fading down.
            let area = curve.mutableCopy()!
            area.addLine(to: CGPoint(x: x1, y: r.maxY))
            area.addLine(to: CGPoint(x: x0, y: r.maxY))
            area.closeSubpath()
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            fillVertical(ctx, area, top: yTop, bottom: r.maxY,
                         colors: [rgb(t.color, 0.28), rgb(t.color, 0.08), rgb(t.color, 0)], locations: [0, 0.55, 1])
            ctx.setBlendMode(.destinationIn)
            let fade = CGGradient(colorsSpace: sRGB, colors: [white(0), white(1)] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(fade, start: CGPoint(x: x0, y: 0), end: CGPoint(x: x0 + (x1 - x0) * 0.45, y: 0),
                                   options: [.drawsAfterEndLocation])
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }

        if t.values.count > 1 {
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setLineWidth(lineWidth * t.widthScale)
            if L.glow > 0 {
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: L.glow * k, color: rgb(t.color, 0.75 * traceAlpha))
                ctx.addPath(curve)
                ctx.setStrokeColor(rgb(t.color, traceAlpha))
                ctx.strokePath()
                ctx.restoreGState()
            } else {
                ctx.addPath(curve)
                ctx.setStrokeColor(rgb(t.color, traceAlpha))
                ctx.strokePath()
            }
        }

        if t.liveDot, let end = pts.last {
            let dotR = max(lineWidth * 1.35, 1.2 * unitsPerPx)
            // halo
            let halo = CGGradient(colorsSpace: sRGB,
                                  colors: [rgb(t.color, 0.45), rgb(t.color, 0)] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(halo, startCenter: end, startRadius: 0, endCenter: end, endRadius: dotR * 3.6, options: [])
            ctx.setFillColor(rgb(t.color))
            ctx.fillEllipse(in: CGRect(x: end.x - dotR, y: end.y - dotR, width: dotR * 2, height: dotR * 2))
            ctx.setFillColor(white(0.92))
            let core = dotR * 0.48
            ctx.fillEllipse(in: CGRect(x: end.x - core, y: end.y - core, width: core * 2, height: core * 2))
        }
        ctx.restoreGState()

        // 6. Edges: hairline all round plus a specular highlight along the top edge.
        let edge = max(2, L.minEdgePx * unitsPerPx)
        if L.edgeAlpha > 0 {
            strokeInsideVertical(ctx, local, width: edge, top: r.minY, bottom: r.maxY,
                                 colors: [white(min(1, L.edgeAlpha * 3.6)), white(L.edgeAlpha), white(L.edgeAlpha * 0.6)],
                                 locations: [0, 0.35, 1])
        }
        if L.detail {
            // Brighter specular glint concentrated at the top-left shoulder.
            ctx.saveGState()
            ctx.addPath(local)
            ctx.clip()
            ctx.addPath(local)
            ctx.setLineWidth(edge * 2.6)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            let glint = CGGradient(colorsSpace: sRGB,
                                   colors: [white(0.55), white(0.0)] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(glint, startCenter: CGPoint(x: r.minX + r.width * 0.22, y: r.minY),
                                   startRadius: 0,
                                   endCenter: CGPoint(x: r.minX + r.width * 0.22, y: r.minY),
                                   endRadius: r.width * 0.55, options: [])
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    // Icon rim: a quiet glass bezel, brighter at the top.
    let rimWidth = max(3, 0.75 * unitsPerPx)
    strokeInsideVertical(ctx, body, width: rimWidth, top: iconBody.minY, bottom: iconBody.maxY,
                         colors: [white(0.22), white(0.05), white(0.03), white(0.08)],
                         locations: [0, 0.25, 0.8, 1])

    return ctx.makeImage()!
}

/// Final icon: artwork composited with the standard macOS drop shadow on a transparent canvas.
func renderIcon(px: Int) -> CGImage {
    let art = renderArtwork(px: px)
    let k = CGFloat(px) / 1024
    let ctx = makeContext(px)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 22 * k, color: black(px <= 32 ? 0.22 : 0.32))
    ctx.draw(art, in: CGRect(x: 0, y: 0, width: px, height: px))
    ctx.restoreGState()
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create \(url.path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot write \(url.path)"])
    }
}

// MARK: - Contact sheet

func renderContactSheet(sizes: [Int]) -> CGImage {
    let gap = 40, pad = 48
    let rowH = (sizes.max() ?? 512) + pad * 2
    let width = sizes.reduce(0, +) + gap * (sizes.count - 1) + pad * 2
    let height = rowH * 2
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let backgrounds: [UInt32] = [0xF2F2F5, 0x1C1C1F]   // top row light, bottom row dark
    for (row, bg) in backgrounds.enumerated() {
        let rowY = height - rowH * (row + 1)           // CG origin is bottom-left
        ctx.setFillColor(rgb(bg))
        ctx.fill(CGRect(x: 0, y: rowY, width: width, height: rowH))
        var x = pad
        for s in sizes {
            let img = renderIcon(px: s)
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: x, y: rowY + pad, width: s, height: s))  // exact 1x, bottom aligned
            x += s + gap
        }
    }
    return ctx.makeImage()!
}

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())
guard let outArg = args.first, !outArg.hasPrefix("--") else {
    FileHandle.standardError.write("usage: swift generate_app_icon.swift <output.appiconset> [--preview-dir <dir>]\n".data(using: .utf8)!)
    exit(64)
}
var previewDir: URL?
if let i = args.firstIndex(of: "--preview-dir"), i + 1 < args.count {
    previewDir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
}

let outDir = URL(fileURLWithPath: outArg, isDirectory: true)
let fm = FileManager.default
try fm.createDirectory(at: outDir, withIntermediateDirectories: true)

struct Slot { let points: Int; let scale: Int }
let slots = [16, 32, 128, 256, 512].flatMap { [Slot(points: $0, scale: 1), Slot(points: $0, scale: 2)] }

var cache: [Int: CGImage] = [:]
var images: [[String: String]] = []
for slot in slots {
    let px = slot.points * slot.scale
    let image = cache[px] ?? renderIcon(px: px)
    cache[px] = image
    let name = "icon_\(slot.points)x\(slot.points)\(slot.scale == 2 ? "@2x" : "").png"
    try writePNG(image, to: outDir.appendingPathComponent(name))
    images.append(["filename": name, "idiom": "mac", "scale": "\(slot.scale)x", "size": "\(slot.points)x\(slot.points)"])
    print("wrote \(name) (\(px)px)")
}

let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: outDir.appendingPathComponent("Contents.json"))
print("wrote Contents.json")

if let previewDir {
    try fm.createDirectory(at: previewDir, withIntermediateDirectories: true)
    try writePNG(cache[1024] ?? renderIcon(px: 1024), to: previewDir.appendingPathComponent("icon-preview-1024.png"))
    try writePNG(renderContactSheet(sizes: [16, 32, 64, 128, 256, 512]),
                 to: previewDir.appendingPathComponent("icon-contact-sheet.png"))
    print("wrote previews to \(previewDir.path)")
}
