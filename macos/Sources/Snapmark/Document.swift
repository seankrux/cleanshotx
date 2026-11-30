import AppKit
import CoreImage

enum Tool: String, CaseIterable {
    case arrow, rect, ellipse, line, pen, highlight, text, step, pixelate, crop
    var label: String { rawValue.capitalized }
}

/// One annotation, in image pixel coordinates (origin top-left).
struct Shape {
    var tool: Tool
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var color: NSColor
    var width: CGFloat
    var text: String = ""
    var number: Int = 0

    var textPointSize: CGFloat { width * 5 + 10 }

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }
}

/// Immutable base image plus vector shapes; edits produce new values for undo.
struct Document {
    var base: CGImage
    var shapes: [Shape] = []

    var size: CGSize { CGSize(width: base.width, height: base.height) }

    func render(framed: Bool = false) -> CGImage {
        let flat = render(region: CGRect(origin: .zero, size: size))
        return framed ? Document.frame(flat) : flat
    }

    func cropped(to r: CGRect) -> Document {
        let region = r.integral.intersection(CGRect(origin: .zero, size: size))
        guard !region.isEmpty else { return self }
        return Document(base: render(region: region))
    }

    private func render(region: CGRect) -> CGImage {
        // Draw into an independent, crop-sized buffer in the original image coordinates.
        Document.draw(size: region.size) { ctx in
            ctx.translateBy(x: -region.minX, y: -region.minY)
            Document.drawUpright(base, in: CGRect(origin: .zero, size: size), ctx: ctx)
            for shape in shapes { Document.drawShape(shape, base: base, in: ctx) }
        }
    }

    /// Draws into a top-left-origin bitmap context the size of the image.
    static func draw(size: CGSize, _ body: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                            bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        body(ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    /// Draws a CGImage upright inside a top-left-origin (flipped) context.
    static func drawUpright(_ img: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    static func drawShape(_ s: Shape, base: CGImage, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(s.color.cgColor)
        ctx.setFillColor(s.color.cgColor)
        ctx.setLineWidth(s.width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let r = s.rect
        switch s.tool {
        case .arrow:
            ctx.strokeLineSegments(between: [s.start, s.end])
            let a = atan2(s.end.y - s.start.y, s.end.x - s.start.x)
            let len = max(12, s.width * 4)
            ctx.move(to: s.end)
            ctx.addLine(to: CGPoint(x: s.end.x - len * cos(a - 0.45), y: s.end.y - len * sin(a - 0.45)))
            ctx.addLine(to: CGPoint(x: s.end.x - len * cos(a + 0.45), y: s.end.y - len * sin(a + 0.45)))
            ctx.closePath()
            ctx.fillPath()
        case .line:
            ctx.strokeLineSegments(between: [s.start, s.end])
        case .rect:
            ctx.stroke(r)
        case .ellipse:
            ctx.strokeEllipse(in: r)
        case .pen, .highlight:
            guard let first = s.points.first else { return }
            if s.tool == .highlight { ctx.setAlpha(0.35); ctx.setLineWidth(s.width * 4) }
            ctx.move(to: first)
            for p in s.points.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
        case .text:
            let font = NSFont.systemFont(ofSize: s.textPointSize, weight: .semibold)
            (s.text as NSString).draw(at: s.start, withAttributes: [.font: font, .foregroundColor: s.color])
        case .step:
            let rad = s.width * 2 + 12
            ctx.fillEllipse(in: CGRect(x: s.start.x - rad, y: s.start.y - rad, width: rad * 2, height: rad * 2))
            let font = NSFont.systemFont(ofSize: rad, weight: .bold)
            let str = NSAttributedString(string: "\(s.number)", attributes: [.font: font, .foregroundColor: NSColor.white])
            let sz = str.size()
            str.draw(at: CGPoint(x: s.start.x - sz.width / 2, y: s.start.y - sz.height / 2))
        case .pixelate:
            guard r.width >= 2, r.height >= 2, let px = pixelated(base, rect: r, block: max(6, s.width * 3)) else { return }
            ctx.interpolationQuality = .none
            drawUpright(px, in: r, ctx: ctx)
        case .crop:
            break // Crop is applied on commit, not drawn.
        }
    }

    /// Downsamples the region to blocks and returns the small image; drawing it scaled up gives pixelation.
    static func pixelated(_ base: CGImage, rect r: CGRect, block: CGFloat) -> CGImage? {
        guard let region = base.cropping(to: r.integral) else { return nil }
        let w = max(1, Int((r.width / block).rounded())), h = max(1, Int((r.height / block).rounded()))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .medium
        ctx.draw(region, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    static func frame(_ img: CGImage) -> CGImage {
        let pad = (CGFloat(max(img.width, img.height)) * 0.08).rounded()
        let size = CGSize(width: CGFloat(img.width) + pad * 2, height: CGFloat(img.height) + pad * 2)
        return draw(size: size) { ctx in
            let colors = [NSColor(srgbRed: 0.50, green: 0.50, blue: 0.84, alpha: 1).cgColor,
                          NSColor(srgbRed: 0.53, green: 0.66, blue: 0.91, alpha: 1).cgColor,
                          NSColor(srgbRed: 0.57, green: 0.92, blue: 0.89, alpha: 1).cgColor] as CFArray
            let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.5, 1])!
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            ctx.setShadow(offset: CGSize(width: 0, height: pad / 8), blur: pad / 2,
                          color: NSColor.black.withAlphaComponent(0.3).cgColor)
            drawUpright(img, in: CGRect(x: pad, y: pad, width: CGFloat(img.width), height: CGFloat(img.height)), ctx: ctx)
        }
    }
}

extension CGImage {
    func pngData() -> Data? {
        NSBitmapImageRep(cgImage: self).representation(using: .png, properties: [:])
    }

    /// RGBA at a top-left-origin pixel.
    func pixel(_ x: Int, _ y: Int) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(self, in: CGRect(x: -x, y: -(height - 1 - y), width: width, height: height))
        return buf
    }
}
