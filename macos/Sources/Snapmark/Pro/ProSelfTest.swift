import AppKit

/// Unit tests for `Pro (original)` features, verifying gating and behavior.
enum ProSelfTest {
    static func run(base: CGImage, check: (String, Bool) -> Void) {
        let doc = Document(base: base)

        // 1. Verify gating when ProEntitlement.isEnabled == false
        let previous = ProEntitlement.isEnabled
        ProEntitlement.isEnabled = false
        defer { ProEntitlement.isEnabled = previous }

        var gatedRedaction = false
        do {
            _ = try ProFeatures.applyRedactions(to: doc, regions: [CGRect(x: 10, y: 10, width: 40, height: 20)])
        } catch ProFeatures.ProError.entitlementRequired {
            gatedRedaction = true
        } catch {}
        check("Pro: Smart Redaction gated when disabled", gatedRedaction)

        var gatedExport = false
        do {
            _ = try ProFeatures.batchExport(doc: doc, preset: .init())
        } catch ProFeatures.ProError.entitlementRequired {
            gatedExport = true
        } catch {}
        check("Pro: Batch Export gated when disabled", gatedExport)

        // 2. Enable ProEntitlement and verify each Pro feature
        ProEntitlement.isEnabled = true

        let redacted = try? ProFeatures.applyRedactions(
            to: doc,
            regions: [CGRect(x: 210, y: 10, width: 100, height: 100)],
            style: .pixelate(blockSize: 12)
        )
        let redactedOK = redacted.map { d in
            let img = d.render()
            return img.pixel(250, 50) == img.pixel(252, 50)
        } ?? false
        check("Pro: Smart Redaction pixelates target region", redactedOK)

        let exported = try? ProFeatures.batchExport(
            doc: doc,
            preset: .init(scales: [1.0, 2.0], watermarkText: "Snapmark Pro", framed: false)
        )
        let exportOK = (exported?[1.0]?.starts(with: [0x89, 0x50, 0x4E, 0x47]) ?? false)
            && (exported?[2.0]?.starts(with: [0x89, 0x50, 0x4E, 0x47]) ?? false)
        check("Pro: Batch Export produces 1x and 2x PNGs", exportOK)

        let template = ProFeatures.AnnotationTemplate(
            name: "Callout",
            shapes: [
                Shape(tool: .step, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 20, y: 20), color: .systemBlue, width: 4, number: 1),
                Shape(tool: .arrow, start: CGPoint(x: 35, y: 20), end: CGPoint(x: 80, y: 60), color: .systemBlue, width: 4)
            ]
        )
        let templated = try? ProFeatures.applyTemplate(template, to: doc, offset: CGPoint(x: 10, y: 10))
        check("Pro: Annotation Template applies offset shapes", templated?.shapes.count == 2 && templated?.shapes.first?.start == CGPoint(x: 30, y: 30))
    }
}
