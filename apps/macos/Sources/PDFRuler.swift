import AppKit
import PDFKit

// MARK: - Sheet scale

enum ScaleSource: Equatable {
    case calibrated(referenceMM: Double)
    case label
    case chosen
}

struct SheetScale: Equatable {
    let denominator: Double
    let source: ScaleSource
    // Paper points → building millimetres.
    func millimetres(_ points: Double) -> Double { points * 25.4 / 72 * denominator }
    var title: String {
        let value = denominator == denominator.rounded() ? String(Int(denominator)) : String(format: "%g", denominator)
        switch source {
        case .calibrated: return "1:\(value) · calibrada"
        case .label: return "1:\(value) · del rótulo"
        case .chosen: return "1:\(value) · elegida"
        }
    }
}

struct ScaleReading: Equatable {
    let denominators: [Double]
    let schematic: Bool
    // One printed scale and no diagram on the sheet: the label can be used directly.
    var single: Double? { denominators.count == 1 && !schematic ? denominators[0] : nil }

    static func read(_ text: String) -> ScaleReading {
        let upper = text.uppercased()
        let pattern = try! NSRegularExpression(pattern: "ESCALA(?:\\s+GRAFICA)?\\s+1\\s*:\\s*([0-9]+(?:[.,][0-9]+)?)")
        var values: [Double] = []
        for match in pattern.matches(in: upper, range: NSRange(upper.startIndex..., in: upper)) {
            guard let range = Range(match.range(at: 1), in: upper), let value = Double(upper[range].replacingOccurrences(of: ",", with: ".")),
                  value > 0, !values.contains(value) else { continue }
            values.append(value)
        }
        return ScaleReading(denominators: values.sorted(), schematic: upper.contains("SIN ESCALA"))
    }
}

// MARK: - Measurements

struct PDFMeasurement: Identifiable {
    let id = UUID()
    let revisionID: UUID
    let pageIndex: Int
    let a: CADPoint      // PDF page space, points
    let b: CADPoint
    let snapA: SnapKind
    let snapB: SnapKind
    var points: Double { a.distance(to: b) }
}

// Ruler state for the PDF review canvas. Measurements are temporary and never written
// to the PDF; only calibrations are kept in the library.
final class PDFRulerController: ObservableObject {
    @Published var measurements: [PDFMeasurement] = []
    @Published var pending: (point: CADPoint, kind: SnapKind, page: Int)?
    @Published var hover: SnapResult?
    @Published var hoverPage: Int?
    @Published var calibrating = false
    @Published var orthogonal = false
    @Published var chosen: [String: Double] = [:]
    // Snap radius in paper points at the current zoom (14 view points / scale factor).
    @Published var snapRadiusPoints: Double = 14
    @Published private(set) var readings: [String: ScaleReading] = [:]
    @Published private(set) var loadingGeometry = Set<String>()
    var onCalibration: ((PDFMeasurement) -> Void)?
    var onChange: (() -> Void)?
    private var geometry: [String: SnapIndex] = [:]
    private var order: [String] = []
    private let queue = DispatchQueue(label: "studio.drawings.ruler", qos: .userInitiated)

    static func key(_ revision: UUID, _ page: Int) -> String { "\(revision.uuidString)#\(page)" }

    func reading(revision: UUID, page: Int, text: @autoclosure () -> String) -> ScaleReading {
        let key = Self.key(revision, page)
        if let cached = readings[key] { return cached }
        let reading = ScaleReading.read(text())
        DispatchQueue.main.async { self.readings[key] = reading }
        return reading
    }

    func scale(revision: UUID, page: Int, calibrations: [SheetCalibration], text: @autoclosure () -> String) -> SheetScale? {
        if let c = calibrations.last(where: { $0.revisionID == revision && $0.pageIndex == page }) {
            return SheetScale(denominator: c.denominator, source: .calibrated(referenceMM: c.referenceMM))
        }
        if let value = chosen[Self.key(revision, page)] { return SheetScale(denominator: value, source: .chosen) }
        if let value = reading(revision: revision, page: page, text: text()).single { return SheetScale(denominator: value, source: .label) }
        return nil
    }

    // Vector lines of a page, extracted off the main thread and kept for the last few pages.
    func index(revision: UUID, page: Int, document: PDFDocument) -> SnapIndex? {
        let key = Self.key(revision, page)
        if let cached = geometry[key] { return cached }
        guard !loadingGeometry.contains(key) else { return nil }
        // The library original is immutable on disk; read it there instead of copying the document here.
        let url = document.documentURL
        let data = url == nil ? document.dataRepresentation() : nil
        loadingGeometry.insert(key)
        queue.async { [weak self] in
            let index: SnapIndex? = autoreleasepool {
                let pdf = url.flatMap { CGPDFDocument($0 as CFURL) } ?? data.flatMap { CGDataProvider(data: $0 as CFData) }.flatMap { CGPDFDocument($0) }
                guard let cgPage = pdf?.page(at: page + 1) else { return nil }
                return Self.snapIndex(PDFVectorScan.segments(of: cgPage))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.loadingGeometry.remove(key)
                if let index {
                    self.geometry[key] = index; self.order.append(key)
                    while self.order.count > 6 { self.geometry.removeValue(forKey: self.order.removeFirst()) }
                }
                self.onChange?()
            }
        }
        return nil
    }

    static func snapIndex(_ segments: [PDFVectorScan.Segment]) -> SnapIndex? {
        var seen = Set<[Int]>()
        var entities: [CADEntity] = []
        var bounds = CADBounds()
        for s in segments {
            let a = CADPoint(x: Double(s.a.x), y: Double(s.a.y)), b = CADPoint(x: Double(s.b.x), y: Double(s.b.y))
            guard a != b else { continue }
            // Fill and stroke of the same rectangle produce identical edges.
            let q = [a.x, a.y, b.x, b.y].map { Int(($0 * 1000).rounded()) }
            let key = q[0] < q[2] || (q[0] == q[2] && q[1] <= q[3]) ? q : [q[2], q[3], q[0], q[1]]
            guard seen.insert(key).inserted else { continue }
            entities.append(.line(a, b, layer: 0)); bounds.add(a); bounds.add(b)
        }
        guard !entities.isEmpty else { return nil }
        return SnapIndex(CADDrawing(layers: [CADLayer(id: 0, name: "PDF", color: 7)], entities: entities, bounds: bounds, sourceUnits: "pt", sha256: ""))
    }

    func cancel() { pending = nil; calibrating = false; onChange?() }
    func clear(revision: UUID) { measurements.removeAll { $0.revisionID == revision }; pending = nil; onChange?() }
    func remove(_ id: UUID) { measurements.removeAll { $0.id == id }; onChange?() }

    func click(revision: UUID, page: Int, point: CADPoint, kind: SnapKind) {
        if let start = pending, start.page == page {
            pending = nil
            guard point.distance(to: start.point) > 0 else { return }
            let m = PDFMeasurement(revisionID: revision, pageIndex: page, a: start.point, b: point, snapA: start.kind, snapB: kind)
            if calibrating { calibrating = false; onCalibration?(m) } else { measurements.append(m) }
        } else { pending = (point, kind, page) }
        onChange?()
    }
}

// MARK: - Overlay

// Draws ruler lines over the PDF view in view coordinates; never receives mouse events.
final class PDFRulerOverlay: NSView {
    weak var pdfView: DrawingPDFView?
    override var isFlipped: Bool { superview?.isFlipped ?? false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let pdfView, let ruler = pdfView.ruler, let document = pdfView.document, let revision = pdfView.revisionID,
              let context = NSGraphicsContext.current?.cgContext else { return }
        func view(_ p: CADPoint, _ page: Int) -> CGPoint? {
            guard let pdfPage = document.page(at: page) else { return nil }
            return convert(pdfView.convert(CGPoint(x: p.x, y: p.y), from: pdfPage), from: pdfView)
        }
        let lime = NSColor(red: 0.45, green: 0.62, blue: 0.10, alpha: 1)
        for m in ruler.measurements where m.revisionID == revision {
            guard let a = view(m.a, m.pageIndex), let b = view(m.b, m.pageIndex) else { continue }
            segment(context, a, b, lime, pdfView.label(for: m))
        }
        if let start = ruler.pending, let a = view(start.point, start.page) {
            if let hover = ruler.hover, ruler.hoverPage == start.page, let b = view(hover.point, start.page) {
                let live = PDFMeasurement(revisionID: revision, pageIndex: start.page, a: start.point, b: hover.point, snapA: start.kind, snapB: hover.kind)
                segment(context, a, b, .systemOrange, pdfView.label(for: live))
            }
            marker(context, a, .endpoint, .systemOrange)
        }
        if pdfView.tool == .measure, let hover = ruler.hover, let page = ruler.hoverPage, let p = view(hover.point, page) {
            if let edge = hover.edge, hover.kind != .none, let e0 = view(edge.0, page), let e1 = view(edge.1, page) {
                context.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.6).cgColor); context.setLineWidth(3)
                context.move(to: e0); context.addLine(to: e1); context.strokePath()
            }
            marker(context, p, hover.kind, hover.kind == .none ? .gray : NSColor(red: 0.85, green: 0.6, blue: 0, alpha: 1))
        }
    }

    private func segment(_ context: CGContext, _ a: CGPoint, _ b: CGPoint, _ color: NSColor, _ label: String) {
        context.setStrokeColor(color.cgColor); context.setLineWidth(1.8)
        context.move(to: a); context.addLine(to: b); context.strokePath()
        let angle = atan2(b.y - a.y, b.x - a.x), n = CGPoint(x: -sin(angle) * 7, y: cos(angle) * 7)
        for p in [a, b] { context.move(to: CGPoint(x: p.x - n.x, y: p.y - n.y)); context.addLine(to: CGPoint(x: p.x + n.x, y: p.y + n.y)) }
        context.strokePath()
        let text = label as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]
        let size = text.size(withAttributes: attributes)
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let box = CGRect(x: mid.x - size.width / 2 - 6, y: mid.y + (isFlipped ? -size.height - 12 : 8), width: size.width + 12, height: size.height + 4)
        context.setFillColor(color.cgColor)
        context.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)); context.fillPath()
        text.draw(at: NSPoint(x: box.minX + 6, y: box.minY + 2), withAttributes: attributes)
    }

    private func marker(_ context: CGContext, _ p: CGPoint, _ kind: SnapKind, _ color: NSColor) {
        let s: CGFloat = 6
        context.setStrokeColor(color.cgColor); context.setLineWidth(1.8)
        switch kind {
        case .endpoint: context.stroke(CGRect(x: p.x - s, y: p.y - s, width: 2 * s, height: 2 * s))
        case .intersection:
            context.move(to: CGPoint(x: p.x - s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y + s))
            context.move(to: CGPoint(x: p.x - s, y: p.y + s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y - s)); context.strokePath()
        case .midpoint:
            context.move(to: CGPoint(x: p.x - s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x, y: p.y + s)); context.closePath(); context.strokePath()
        case .perpendicular:
            context.move(to: CGPoint(x: p.x - s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y - s))
            context.move(to: CGPoint(x: p.x, y: p.y - s)); context.addLine(to: CGPoint(x: p.x, y: p.y + s)); context.strokePath()
        case .nearest, .center, .quadrant:
            context.move(to: CGPoint(x: p.x - s, y: p.y + s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y + s)); context.addLine(to: CGPoint(x: p.x - s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y - s)); context.closePath(); context.strokePath()
        case .none:
            context.move(to: CGPoint(x: p.x - 10, y: p.y)); context.addLine(to: CGPoint(x: p.x + 10, y: p.y))
            context.move(to: CGPoint(x: p.x, y: p.y - 10)); context.addLine(to: CGPoint(x: p.x, y: p.y + 10)); context.strokePath()
        }
    }
}
