import CoreGraphics

/// Bounds the snapshots kept by one editor. Annotation-only edits share the active bitmap.
struct EditorHistory {
    private struct Snapshot {
        let document: Document
        let annotationBytes: Int

        init(_ document: Document) {
            self.document = document
            annotationBytes = document.shapes.reduce(0) { total, shape in
                total + MemoryLayout<Shape>.stride + shape.points.count * MemoryLayout<CGPoint>.stride
                    + shape.text.utf8.count
            }
        }
    }

    private let maxSteps: Int
    private let maxBytes: Int
    private var past: [Snapshot] = []
    private var future: [Snapshot] = []

    init(maxSteps: Int = 40, maxBytes: Int = 128 * 1024 * 1024) {
        self.maxSteps = maxSteps
        self.maxBytes = maxBytes
    }

    mutating func record(previous: Document, current: Document) {
        past.append(Snapshot(previous))
        future.removeAll()
        trim(relativeTo: current)
    }

    mutating func undo(current: Document) -> Document? {
        guard let previous = past.popLast() else { return nil }
        future.append(Snapshot(current))
        trim(relativeTo: previous.document)
        return previous.document
    }

    mutating func redo(current: Document) -> Document? {
        guard let next = future.popLast() else { return nil }
        past.append(Snapshot(current))
        trim(relativeTo: next.document)
        return next.document
    }

    private mutating func trim(relativeTo current: Document) {
        var count = past.count + future.count
        // A single oversized step still has to be reversible.
        while count > maxSteps || (count > 1 && bytesRetained(relativeTo: current) > maxBytes) {
            // Evict from the far end of a stack so the remaining actions stay contiguous.
            if past.count >= future.count {
                past.removeFirst()
            } else {
                future.removeFirst()
            }
            count -= 1
        }
    }

    private func bytesRetained(relativeTo current: Document) -> Int {
        var bases = Set([ObjectIdentifier(current.base)])
        var bytes = 0
        for snapshot in past + future {
            let base = snapshot.document.base
            if bases.insert(ObjectIdentifier(base)).inserted {
                bytes += base.bytesPerRow * base.height
            }
            bytes += snapshot.annotationBytes
        }
        return bytes
    }
}
