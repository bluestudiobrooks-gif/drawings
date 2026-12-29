import AppKit
import SwiftUI

enum ModelTool: String, CaseIterable {
    case explore, measure
    var title: String { self == .explore ? "Explorar" : "Regla inteligente" }
    var symbol: String { self == .explore ? "hand.draw" : "ruler" }
}

// View-only state shared by the plan, the 3D view and the side panels.
// Nothing here writes back to the model file.
final class ModelViewerController: ObservableObject {
    @Published var tool = ModelTool.measure
    @Published var orthogonal = false
    @Published var snapping = true
    @Published var hiddenLayers = Set<Int>()
    @Published var measurements: [Measurement] = []
    @Published var cursor: CADPoint?
    @Published var snapKind = SnapKind.none
    @Published var pending: CADPoint?
    @Published var live: Measurement?
    @Published var pixelsPerMM: Double = 0
    weak var planView: ModelPlanNSView?

    func fit() { planView?.fit() }
    func zoom(_ factor: Double) { planView?.zoom(by: factor, at: nil) }
    func clear() { measurements.removeAll(); pending = nil; live = nil; planView?.needsDisplay = true }
    func remove(_ id: UUID) { measurements.removeAll { $0.id == id }; planView?.needsDisplay = true }
    func cancelPending() { pending = nil; live = nil; planView?.needsDisplay = true }
}

enum CADColors {
    // AutoCAD Color Index subset used by the area models; unknown indexes fall back to grey.
    static func color(_ aci: Int) -> NSColor {
        switch aci {
        case 1: return NSColor(red: 1.00, green: 0.33, blue: 0.30, alpha: 1)
        case 2: return NSColor(red: 0.98, green: 0.86, blue: 0.35, alpha: 1)
        case 3: return NSColor(red: 0.55, green: 0.90, blue: 0.50, alpha: 1)
        case 4: return NSColor(red: 0.35, green: 0.85, blue: 0.95, alpha: 1)
        case 5: return NSColor(red: 0.45, green: 0.55, blue: 1.00, alpha: 1)
        case 6: return NSColor(red: 0.95, green: 0.45, blue: 0.95, alpha: 1)
        case 7: return NSColor(white: 0.92, alpha: 1)
        case 8: return NSColor(white: 0.50, alpha: 1)
        case 30: return NSColor(red: 0.95, green: 0.62, blue: 0.30, alpha: 1)
        case 40: return NSColor(red: 0.98, green: 0.75, blue: 0.25, alpha: 1)
        case 42: return NSColor(red: 0.80, green: 0.62, blue: 0.40, alpha: 1)
        case 94: return NSColor(red: 0.40, green: 0.75, blue: 0.40, alpha: 1)
        case 252: return NSColor(white: 0.40, alpha: 1)
        default: return NSColor(white: 0.70, alpha: 1)
        }
    }
}

final class ModelPlanNSView: NSView {
    var drawing: CADDrawing? { didSet { if oldValue?.sha256 != drawing?.sha256 { rebuild() } } }
    weak var controller: ModelViewerController?
    private var index: SnapIndex?
    private var layerPaths: [Int: CGPath] = [:]
    private var texts: [(CADPoint, Double, Double, String, Int)] = []
    // Screen = model * scale + offset (view points, Y up).
    private var scale: Double = 1
    private var offset = CGPoint.zero
    private var dragOrigin: NSPoint?
    private var dragMoved = false
    private var snap: SnapResult?
    private var tracking: NSTrackingArea?
    private let snapRadiusPoints: Double = 14

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    private func rebuild() {
        layerPaths = [:]; texts = []; snap = nil
        guard let drawing else { index = nil; needsDisplay = true; return }
        var paths: [Int: CGMutablePath] = [:]
        for entity in drawing.entities {
            let path = paths[entity.layer] ?? CGMutablePath()
            switch entity {
            case .line(let a, let b, _): path.move(to: CGPoint(x: a.x, y: a.y)); path.addLine(to: CGPoint(x: b.x, y: b.y))
            case .circle(let c, let r, _): path.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            case .arc(let c, let r, let s, let e, _):
                path.addArc(center: CGPoint(x: c.x, y: c.y), radius: r, startAngle: s * .pi / 180, endAngle: e * .pi / 180, clockwise: false)
            case .text(let p, let h, let rot, let value, let layer): texts.append((p, h, rot, value, layer))
            }
            paths[entity.layer] = path
        }
        layerPaths = paths
        index = SnapIndex(drawing)
        fit()
    }

    func fit() {
        guard let b = drawing?.bounds, !b.isEmpty, bounds.width > 0 else { return }
        let margin = 40.0
        scale = min((bounds.width - 2 * margin) / max(b.width, 1), (bounds.height - 2 * margin) / max(b.height, 1))
        offset = CGPoint(x: bounds.midX - (b.minX + b.width / 2) * scale, y: bounds.midY - (b.minY + b.height / 2) * scale)
        publishScale(); needsDisplay = true
    }

    func zoom(by factor: Double, at point: NSPoint?) {
        let anchor = point ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let model = toModel(anchor)
        scale = min(max(scale * factor, 1e-4), 400)
        offset = CGPoint(x: anchor.x - model.x * scale, y: anchor.y - model.y * scale)
        publishScale(); refreshSnap(at: anchor); needsDisplay = true
    }

    private func publishScale() { let s = scale; DispatchQueue.main.async { self.controller?.pixelsPerMM = s } }
    func toModel(_ p: NSPoint) -> CADPoint { CADPoint(x: (p.x - offset.x) / scale, y: (p.y - offset.y) / scale) }
    func toView(_ p: CADPoint) -> CGPoint { CGPoint(x: p.x * scale + offset.x, y: p.y * scale + offset.y) }

    override func setFrameSize(_ newSize: NSSize) {
        let first = bounds.width == 0
        super.setFrameSize(newSize)
        if first { fit() }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
        super.updateTrackingAreas()
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(NSColor(red: 0.07, green: 0.085, blue: 0.095, alpha: 1).cgColor)
        context.fill(bounds)
        guard let drawing, let controller else { return }
        let hidden = controller.hiddenLayers
        context.saveGState()
        context.translateBy(x: offset.x, y: offset.y)
        context.scaleBy(x: scale, y: scale)
        context.setLineWidth(1 / scale)
        context.setLineCap(.round)
        for layer in drawing.layers where !hidden.contains(layer.id) {
            guard let path = layerPaths[layer.id] else { continue }
            context.addPath(path)
            context.setStrokeColor(CADColors.color(layer.color).cgColor)
            context.strokePath()
        }
        context.restoreGState()
        drawTexts(context, drawing: drawing, hidden: hidden)
        for m in controller.measurements { drawMeasurement(context, m, active: false) }
        if let live = controller.live { drawMeasurement(context, live, active: true) }
        else if let pending = controller.pending { drawMarker(context, at: toView(pending), kind: .endpoint, color: .systemOrange) }
        if controller.tool == .measure, let snap { drawSnap(context, snap) }
    }

    private func drawTexts(_ context: CGContext, drawing: CADDrawing, hidden: Set<Int>) {
        for (p, h, rotation, value, layer) in texts where !hidden.contains(layer) {
            let size = h * scale
            guard size >= 4 else { continue }
            let origin = toView(p)
            guard bounds.insetBy(dx: -2000, dy: -200).contains(origin) else { continue }
            let color = CADColors.color(drawing.layers[layer].color)
            let string = NSAttributedString(string: value, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color])
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y)
            context.rotate(by: rotation * .pi / 180)
            string.draw(at: NSPoint(x: 0, y: -size * 0.22))
            context.restoreGState()
        }
    }

    private func drawMeasurement(_ context: CGContext, _ m: Measurement, active: Bool) {
        let a = toView(m.a), b = toView(m.b)
        let color = active ? NSColor.systemOrange : NSColor(red: 0.78, green: 0.93, blue: 0.40, alpha: 1)
        context.setStrokeColor(color.cgColor); context.setLineWidth(1.6)
        context.move(to: a); context.addLine(to: b); context.strokePath()
        let angle = atan2(b.y - a.y, b.x - a.x), n = CGPoint(x: -sin(angle) * 7, y: cos(angle) * 7)
        for p in [a, b] { context.move(to: CGPoint(x: p.x - n.x, y: p.y - n.y)); context.addLine(to: CGPoint(x: p.x + n.x, y: p.y + n.y)) }
        context.strokePath()
        drawMarker(context, at: a, kind: m.snapA, color: color); drawMarker(context, at: b, kind: m.snapB, color: color)
        let label = LengthFormat.mm(m.length) as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.black]
        let size = label.size(withAttributes: attributes)
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let box = CGRect(x: mid.x - size.width / 2 - 6, y: mid.y + 8, width: size.width + 12, height: size.height + 4)
        context.setFillColor(color.cgColor)
        context.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)); context.fillPath()
        label.draw(at: NSPoint(x: box.minX + 6, y: box.minY + 2), withAttributes: attributes)
    }

    private func drawSnap(_ context: CGContext, _ snap: SnapResult) {
        let color = snap.kind == .none ? NSColor(white: 0.85, alpha: 0.8) : NSColor.systemYellow
        if let edge = snap.edge, snap.kind != .none {
            context.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.55).cgColor); context.setLineWidth(3)
            context.move(to: toView(edge.0)); context.addLine(to: toView(edge.1)); context.strokePath()
        }
        drawMarker(context, at: toView(snap.point), kind: snap.kind, color: color)
    }

    // Glyphs follow the usual CAD object-snap conventions so field crews recognise them.
    private func drawMarker(_ context: CGContext, at p: CGPoint, kind: SnapKind, color: NSColor) {
        let s: CGFloat = 6
        context.setStrokeColor(color.cgColor); context.setLineWidth(1.6)
        switch kind {
        case .endpoint: context.stroke(CGRect(x: p.x - s, y: p.y - s, width: 2 * s, height: 2 * s))
        case .midpoint:
            context.move(to: CGPoint(x: p.x - s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x, y: p.y + s)); context.closePath(); context.strokePath()
        case .center: context.strokeEllipse(in: CGRect(x: p.x - s, y: p.y - s, width: 2 * s, height: 2 * s))
        case .quadrant:
            context.move(to: CGPoint(x: p.x, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y)); context.addLine(to: CGPoint(x: p.x, y: p.y + s)); context.addLine(to: CGPoint(x: p.x - s, y: p.y)); context.closePath(); context.strokePath()
        case .intersection:
            context.move(to: CGPoint(x: p.x - s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y + s))
            context.move(to: CGPoint(x: p.x - s, y: p.y + s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y - s)); context.strokePath()
        case .perpendicular:
            context.move(to: CGPoint(x: p.x - s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y - s))
            context.move(to: CGPoint(x: p.x, y: p.y - s)); context.addLine(to: CGPoint(x: p.x, y: p.y + s)); context.strokePath()
        case .nearest:
            context.move(to: CGPoint(x: p.x - s, y: p.y + s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y + s)); context.addLine(to: CGPoint(x: p.x - s, y: p.y - s)); context.addLine(to: CGPoint(x: p.x + s, y: p.y - s)); context.closePath(); context.strokePath()
        case .none:
            context.move(to: CGPoint(x: p.x - 10, y: p.y)); context.addLine(to: CGPoint(x: p.x + 10, y: p.y))
            context.move(to: CGPoint(x: p.x, y: p.y - 10)); context.addLine(to: CGPoint(x: p.x, y: p.y + 10)); context.strokePath()
        }
    }

    // MARK: Interaction

    private func refreshSnap(at viewPoint: NSPoint) {
        guard let controller else { return }
        var model = toModel(viewPoint)
        let anchor = controller.pending
        if controller.tool == .measure, controller.snapping, let index {
            let visible = Set(drawing?.layers.map(\.id) ?? []).subtracting(controller.hiddenLayers)
            snap = index.snap(model, radius: snapRadiusPoints / scale, from: anchor, visible: visible)
        } else { snap = SnapResult(point: model, kind: .none, edge: nil) }
        model = snap?.point ?? model
        if let anchor, controller.orthogonal || NSEvent.modifierFlags.contains(.shift), snap?.kind == SnapKind.none || snap?.kind == .nearest {
            model = abs(model.x - anchor.x) >= abs(model.y - anchor.y) ? CADPoint(x: model.x, y: anchor.y) : CADPoint(x: anchor.x, y: model.y)
            snap = SnapResult(point: model, kind: snap?.kind ?? .none, edge: snap?.edge)
        }
        let kind = snap?.kind ?? .none
        let live = anchor.map { Measurement(a: $0, b: model, snapA: .endpoint, snapB: kind) }
        controller.cursor = model; controller.snapKind = kind; controller.live = live
    }

    override func mouseMoved(with event: NSEvent) { refreshSnap(at: convert(event.locationInWindow, from: nil)); needsDisplay = true }
    override func mouseExited(with event: NSEvent) { snap = nil; controller?.cursor = nil; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { pressLocation = nil; dragOrigin = nil; return }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 && controller?.tool == .explore { fit(); return }
        dragOrigin = event.locationInWindow; pressLocation = event.locationInWindow; dragMoved = false
    }
    private var pressLocation: NSPoint?

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        let now = event.locationInWindow
        if !dragMoved && hypot(now.x - origin.x, now.y - origin.y) < 4 { return }
        if !dragMoved { NSCursor.closedHand.push() }
        dragMoved = true
        offset.x += now.x - origin.x; offset.y += now.y - origin.y
        dragOrigin = now; needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragOrigin = nil; pressLocation = nil }
        if dragMoved { NSCursor.pop(); dragMoved = false; return }
        // A point is taken where the button went down; a release without a press is ignored.
        guard let press = pressLocation, let controller, controller.tool == .measure else { return }
        let p = convert(press, from: nil)
        refreshSnap(at: p)
        guard let point = controller.cursor else { return }
        if let start = controller.pending {
            if point.distance(to: start) > 0 {
                let kindA = startKind
                controller.measurements.append(Measurement(a: start, b: point, snapA: kindA, snapB: controller.snapKind))
            }
            controller.pending = nil; controller.live = nil
        } else { controller.pending = point; startKind = controller.snapKind }
        needsDisplay = true
    }
    private var startKind = SnapKind.none

    override func rightMouseDown(with event: NSEvent) { controller?.cancelPending() }

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            offset.x += event.scrollingDeltaX; offset.y -= event.scrollingDeltaY
            refreshSnap(at: p); needsDisplay = true
        } else {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            zoom(by: CoreGraphics.exp(delta), at: p)
        }
    }
    override func magnify(with event: NSEvent) { zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil)) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: controller?.cancelPending()                                   // Esc
        case 51, 117: if let last = controller?.measurements.last { controller?.remove(last.id) }  // Delete
        default:
            switch event.charactersIgnoringModifiers {
            case "f": fit()
            case "+", "=": zoom(by: 1.25, at: nil)
            case "-": zoom(by: 0.8, at: nil)
            case "m": controller?.tool = .measure
            case "e": controller?.tool = .explore
            default: super.keyDown(with: event)
            }
        }
        needsDisplay = true
    }
    override func flagsChanged(with event: NSEvent) {
        if let window { refreshSnap(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)); needsDisplay = true }
    }
}

struct ModelPlanCanvas: NSViewRepresentable {
    let drawing: CADDrawing
    @ObservedObject var controller: ModelViewerController
    func makeNSView(context: Context) -> ModelPlanNSView {
        let view = ModelPlanNSView()
        view.controller = controller
        controller.planView = view
        view.drawing = drawing
        return view
    }
    func updateNSView(_ view: ModelPlanNSView, context: Context) {
        view.controller = controller
        controller.planView = view
        view.drawing = drawing
        view.needsDisplay = true
    }
}
