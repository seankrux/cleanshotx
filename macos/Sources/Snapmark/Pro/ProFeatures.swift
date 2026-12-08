import AppKit
import Foundation

/// Original Pro features, gated behind `ProEntitlement.isEnabled`.
enum ProFeatures {
    enum ProError: Error, Equatable {
        case entitlementRequired
        case invalidInput
    }

    // MARK: - 1. Pro (original): Smart Redaction Presets

    enum RedactionStyle {
        case pixelate(blockSize: CGFloat)
        case solidBar(color: NSColor)
    }

    /// Applies a batch of redaction regions to a `Document` when `ProEntitlement.isEnabled` is true.
    static func applyRedactions(
        to doc: Document,
        regions: [CGRect],
        style: RedactionStyle = .pixelate(blockSize: 12)
    ) throws -> Document {
        guard ProEntitlement.isEnabled else { throw ProError.entitlementRequired }
        guard !regions.isEmpty else { throw ProError.invalidInput }

        var updated = doc
        for region in regions where region.width >= 2 && region.height >= 2 {
            let start = CGPoint(x: region.minX, y: region.minY)
            let end = CGPoint(x: region.maxX, y: region.maxY)
            switch style {
            case .pixelate(let blockSize):
                updated.shapes.append(
                    Shape(tool: .pixelate, start: start, end: end, color: .black, width: max(2, blockSize / 3))
                )
            case .solidBar(let color):
                updated.shapes.append(
                    Shape(tool: .rect, start: start, end: end, color: color, width: max(region.width, region.height))
                )
            }
        }
        return updated
    }

    // MARK: - 2. Pro (original): Batch Export & Watermark

    struct ExportPreset {
        var scales: [CGFloat] = [1.0, 2.0]
        var watermarkText: String? = nil
        var framed: Bool = true
    }

    /// Renders a `Document` into one or more scaled PNGs with an optional corner watermark.
    static func batchExport(doc: Document, preset: ExportPreset) throws -> [CGFloat: Data] {
        guard ProEntitlement.isEnabled else { throw ProError.entitlementRequired }
        guard !preset.scales.isEmpty else { throw ProError.invalidInput }

        let baseImage = doc.render(framed: preset.framed)
        var outputs: [CGFloat: Data] = [:]

        for scale in preset.scales where scale > 0 {
            let targetSize = CGSize(
                width: (CGFloat(baseImage.width) * scale).rounded(),
                height: (CGFloat(baseImage.height) * scale).rounded()
            )
            let scaled = Document.draw(size: targetSize) { ctx in
                Document.drawUpright(baseImage, in: CGRect(origin: .zero, size: targetSize), ctx: ctx)
                if let text = preset.watermarkText, !text.isEmpty {
                    let font = NSFont.systemFont(ofSize: max(12, 14 * scale), weight: .medium)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: NSColor.white.withAlphaComponent(0.75)
                    ]
                    let str = NSAttributedString(string: text, attributes: attrs)
                    let sz = str.size()
                    let margin = 12 * scale
                    str.draw(at: CGPoint(x: targetSize.width - sz.width - margin, y: targetSize.height - sz.height - margin))
                }
            }
            if let png = scaled.pngData() {
                outputs[scale] = png
            }
        }
        return outputs
    }

    // MARK: - 3. Pro (original): Annotation Templates

    struct AnnotationTemplate {
        var name: String
        var shapes: [Shape]
    }

    /// Applies a reusable annotation template onto a `Document`, offset by `origin`.
    static func applyTemplate(
        _ template: AnnotationTemplate,
        to doc: Document,
        offset: CGPoint = .zero
    ) throws -> Document {
        guard ProEntitlement.isEnabled else { throw ProError.entitlementRequired }
        var updated = doc
        for var shape in template.shapes {
            shape.start = CGPoint(x: shape.start.x + offset.x, y: shape.start.y + offset.y)
            shape.end = CGPoint(x: shape.end.x + offset.x, y: shape.end.y + offset.y)
            shape.points = shape.points.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) }
            updated.shapes.append(shape)
        }
        return updated
    }
}
