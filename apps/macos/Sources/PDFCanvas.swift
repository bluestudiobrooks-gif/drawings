import AppKit
import PDFKit
import SwiftUI

enum CanvasTool: String, CaseIterable {
    case navigate, measure, rectangle, note
    var title: String {
        switch self { case .navigate: return "Explorar"; case .measure: return "Regla · se ajusta a las líneas del plano"; case .rectangle: return "Marcar zona"; case .note: return "Nota" }
    }
    var symbol: String {
        switch self { case .navigate: return "hand.draw"; case .measure: return "ruler"; case .rectangle: return "rectangle.dashed"; case .note: return "text.bubble" }
    }
}

final class DrawingPDFView: PDFView {
    var tool = CanvasTool.navigate
    var onRegion: ((Int, CGRect, CanvasTool) -> Void)?
    var onCamera: ((SavedView) -> Void)?
    var revisionID: UUID?
    private var start: NSPoint?
    private var startPage: PDFPage?
    private var preview: PDFAnnotation?
    private var panOrigin: NSPoint?
    private var lastCameraWrite = Date.distantPast
    var ruler: PDFRulerController?
    var scaleFor: ((Int) -> SheetScale?)?
    let overlay = PDFRulerOverlay()
    private var pressLocation: NSPoint?
    private var pressMoved = false
    private var tracking: NSTrackingArea?
    private let snapRadius: CGFloat = 14
    // A click that arrived before the page lines finished loading; resolved once they arrive.
    private var deferredClick: NSPoint?

    func prefetchGeometry() {
        guard tool == .measure, let document, let revisionID, let ruler, let page = currentPage else { return }
        _ = ruler.index(revision: revisionID, page: document.index(for: page), document: document)
    }
    func geometryChanged() {
        overlay.needsDisplay = true
        guard let point = deferredClick, let revisionID, let found = snap(at: point), found.1.kind != .none || !isLoadingGeometry(at: point) else { return }
        deferredClick = nil
        ruler?.click(revision: revisionID, page: found.0, point: found.1.point, kind: found.1.kind)
    }
    private func isLoadingGeometry(at point: NSPoint) -> Bool {
        guard let document, let revisionID, let ruler, let page = page(for: point, nearest: true) else { return false }
        return ruler.loadingGeometry.contains(PDFRulerController.key(revisionID, document.index(for: page)))
    }

    func installOverlay() {
        overlay.pdfView = self
        overlay.frame = bounds; overlay.autoresizingMask = [.width, .height]
        addSubview(overlay, positioned: .above, relativeTo: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(redrawOverlay), name: .PDFViewScaleChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(redrawOverlay), name: .PDFViewPageChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(redrawOverlay), name: NSView.boundsDidChangeNotification, object: nil)
    }
    @objc func redrawOverlay(_ note: Notification? = nil) {
        if let view = note?.object as? NSView, note?.name == NSView.boundsDidChangeNotification, !view.isDescendant(of: self) { return }
        overlay.needsDisplay = true
        let radius = Double(snapRadius / max(scaleFactor, 0.01))
        if let ruler, abs(ruler.snapRadiusPoints - radius) > 1e-3 { DispatchQueue.main.async { ruler.snapRadiusPoints = radius } }
    }
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        // PDFKit adds its own views later; keep the ruler on top of them.
        if subview !== overlay, overlay.superview === self { addSubview(overlay, positioned: .above, relativeTo: nil) }
    }

    func label(for m: PDFMeasurement) -> String {
        guard let scale = scaleFor?(m.pageIndex) else { return String(format: "%.1f mm en papel · sin escala", m.points * 25.4 / 72) }
        return LengthFormat.mm(scale.millimetres(m.points))
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
        super.updateTrackingAreas()
    }

    // Snaps the cursor to the vector lines of the page under it.
    private func snap(at viewPoint: NSPoint) -> (Int, SnapResult)? {
        guard let document, let revisionID, let ruler, let page = page(for: viewPoint, nearest: true) else { return nil }
        let index = document.index(for: page)
        let p = convert(viewPoint, to: page)
        var model = CADPoint(x: Double(p.x), y: Double(p.y))
        var result = SnapResult(point: model, kind: .none, edge: nil)
        let anchor = ruler.pending.flatMap { $0.page == index ? $0.point : nil }
        if let geometry = ruler.index(revision: revisionID, page: index, document: document) {
            result = geometry.snap(model, radius: Double(snapRadius / max(scaleFactor, 0.01)), from: anchor, visible: [0])
            model = result.point
        }
        if let anchor, ruler.orthogonal || NSEvent.modifierFlags.contains(.shift), [.none, .nearest].contains(result.kind) {
            model = abs(model.x - anchor.x) >= abs(model.y - anchor.y) ? CADPoint(x: model.x, y: anchor.y) : CADPoint(x: anchor.x, y: model.y)
            result = SnapResult(point: model, kind: result.kind, edge: result.edge)
        }
        return (index, result)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard tool == .measure, let ruler else { return }
        let found = snap(at: convert(event.locationInWindow, from: nil))
        ruler.hover = found?.1; ruler.hoverPage = found?.0
        overlay.needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); ruler?.hover = nil; overlay.needsDisplay = true }
    override func keyDown(with event: NSEvent) {
        if tool == .measure, event.keyCode == 53 { ruler?.cancel(); overlay.needsDisplay = true } else { super.keyDown(with: event) }
    }
    override func rightMouseDown(with event: NSEvent) {
        if tool == .measure { ruler?.cancel(); overlay.needsDisplay = true } else { super.rightMouseDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if tool == .measure {
            // Only presses on a sheet count; an event outside the view or off the page is ignored.
            guard bounds.contains(point), page(for: point, nearest: false) != nil else { pressLocation = nil; return }
            window?.makeFirstResponder(self)
            pressLocation = event.locationInWindow; pressMoved = false; panOrigin = event.locationInWindow
            return
        }
        if tool == .navigate {
            panOrigin = event.locationInWindow
            NSCursor.closedHand.push()
            return
        }
        guard let page = page(for: point, nearest: false) else { return }
        startPage = page
        start = convert(point, to: page)
        let rect = CGRect(origin: start!, size: CGSize(width: 1, height: 1))
        let annotation = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
        annotation.color = .systemOrange
        annotation.interiorColor = NSColor.systemOrange.withAlphaComponent(0.1)
        let border = PDFBorder(); border.lineWidth = 1.5; annotation.border = border
        page.addAnnotation(annotation)
        preview = annotation
    }

    override func mouseDragged(with event: NSEvent) {
        if tool == .navigate || tool == .measure {
            if tool == .measure, let press = pressLocation, !pressMoved {
                guard hypot(event.locationInWindow.x - press.x, event.locationInWindow.y - press.y) >= 4 else { return }
                pressMoved = true; NSCursor.closedHand.push()
            }
            guard let origin = panOrigin, let scrollView = documentView?.enclosingScrollView else { return }
            let now = event.locationInWindow
            let clip = scrollView.contentView
            var target = clip.bounds.origin
            target.x -= now.x - origin.x
            target.y += now.y - origin.y
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: target, size: clip.bounds.size)).origin)
            scrollView.reflectScrolledClipView(clip)
            panOrigin = now
            captureCamera()
            return
        }
        guard let page = startPage, let start, let preview else { return }
        let end = convert(convert(event.locationInWindow, from: nil), to: page)
        preview.bounds = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        setNeedsDisplay(bounds)
    }

    override func mouseUp(with event: NSEvent) {
        if tool == .measure {
            defer { pressLocation = nil; panOrigin = nil }
            if pressMoved { NSCursor.pop(); pressMoved = false; captureCamera(force: true); return }
            // A point is taken where the button went down; a release without a press is ignored.
            let viewPoint = convert(pressLocation ?? event.locationInWindow, from: nil)
            guard pressLocation != nil, let revisionID, let found = snap(at: viewPoint) else { return }
            if found.1.kind == .none && isLoadingGeometry(at: viewPoint) { deferredClick = viewPoint; return }
            ruler?.click(revision: revisionID, page: found.0, point: found.1.point, kind: found.1.kind)
            overlay.needsDisplay = true
            return
        }
        if panOrigin != nil { NSCursor.pop(); panOrigin = nil; captureCamera(force: true); return }
        guard let page = startPage, let start, let document else { return }
        let end = convert(convert(event.locationInWindow, from: nil), to: page)
        if let preview { page.removeAnnotation(preview) }
        var rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        if rect.width < 5 || rect.height < 5 { rect = CGRect(x: start.x, y: start.y - 44, width: 160, height: 44) }
        rect = rect.intersection(page.bounds(for: .cropBox))
        self.start = nil; startPage = nil; preview = nil
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        onRegion?(document.index(for: page), rect, tool)
    }

    override func scrollWheel(with event: NSEvent) { super.scrollWheel(with: event); captureCamera() }
    override func magnify(with event: NSEvent) { super.magnify(with: event); captureCamera() }

    func captureCamera(force: Bool = false) {
        // A view without its final size reports a meaningless scale; never store it as the sheet's camera.
        guard bounds.width > 100, bounds.height > 100, force || Date().timeIntervalSince(lastCameraWrite) > 0.5,
              let document, let page = currentPage, let revisionID else { return }
        lastCameraWrite = Date()
        let center = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: page)
        onCamera?(SavedView(revisionID: revisionID, pageIndex: document.index(for: page), scale: Double(scaleFactor), centerX: center.x, centerY: center.y))
    }
}

struct PDFCanvas: NSViewRepresentable {
    let document: PDFDocument
    let revisionID: UUID
    let pageIndex: Int
    let tool: CanvasTool
    let marks: [Markup]
    let savedView: SavedView?
    let commandID: Int
    let command: String
    let onPage: (Int) -> Void
    let onRegion: (Int, CGRect, CanvasTool) -> Void
    let onCamera: (SavedView) -> Void
    var ruler: PDFRulerController? = nil
    var scaleFor: ((Int) -> SheetScale?)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> DrawingPDFView {
        let view = DrawingPDFView()
        view.displayMode = .singlePage
        view.displayDirection = .vertical
        view.displaysPageBreaks = false
        view.displayBox = .cropBox
        view.backgroundColor = NSColor(red: 0.10, green: 0.12, blue: 0.14, alpha: 1)
        view.autoScales = true
        view.minScaleFactor = 0.05
        view.maxScaleFactor = 12
        context.coordinator.observe(view, callback: onPage)
        view.installOverlay()
        return view
    }

    func updateNSView(_ view: DrawingPDFView, context: Context) {
        let changed = view.document !== document
        context.coordinator.updating = true
        view.onRegion = onRegion
        view.onCamera = onCamera
        view.revisionID = revisionID
        if view.tool != tool { ruler?.hover = nil }
        view.tool = tool
        view.ruler = ruler
        view.scaleFor = scaleFor
        view.ruler?.onChange = { [weak view] in view?.geometryChanged() }
        view.overlay.needsDisplay = true
        DispatchQueue.main.async { view.prefetchGeometry() }
        if changed {
            context.coordinator.clearAnnotations()
            view.document = document
            view.autoScales = true
            context.coordinator.appliedMarks = []
        }
        if let page = document.page(at: pageIndex), view.currentPage !== page {
            view.go(to: page)
        }
        if changed, let savedView, let page = document.page(at: savedView.pageIndex) {
            view.autoScales = false
            view.scaleFactor = CGFloat(savedView.scale)
            let point = NSPoint(x: savedView.centerX - view.bounds.width / view.scaleFactor / 2,
                                y: savedView.centerY + view.bounds.height / view.scaleFactor / 2)
            view.go(to: PDFDestination(page: page, at: point))
        }
        let currentIDs = Set(marks.map(\.id))
        if context.coordinator.appliedMarks != currentIDs {
            // Touch only previously added annotations, never scan every page on the UI thread.
            context.coordinator.clearAnnotations()
            for mark in marks {
                if let annotation = Self.apply(mark, to: document) { context.coordinator.annotations.append(annotation) }
            }
            context.coordinator.appliedMarks = currentIDs
        }
        if context.coordinator.lastCommand != commandID {
            context.coordinator.lastCommand = commandID
            switch command {
            case "in": view.zoomIn(nil)
            case "out": view.zoomOut(nil)
            case "fit": view.autoScales = true; view.scaleFactor = view.scaleFactorForSizeToFit
            case "actual": view.autoScales = false; view.scaleFactor = 1
            default: break
            }
            view.captureCamera(force: true)
        }
        context.coordinator.updating = false
    }

    static func dismantleNSView(_ view: DrawingPDFView, coordinator: Coordinator) { coordinator.clearAnnotations() }

    @discardableResult static func apply(_ mark: Markup, to document: PDFDocument) -> PDFAnnotation? {
        guard let page = document.page(at: mark.pageIndex) else { return nil }
        let rect = NSRect(x: mark.rect.x, y: mark.rect.y, width: mark.rect.width, height: mark.rect.height)
        let annotation: PDFAnnotation
        if mark.kind == "note" {
            annotation = PDFAnnotation(bounds: rect, forType: .freeText, withProperties: nil)
            annotation.font = .systemFont(ofSize: 10)
            annotation.fontColor = NSColor(red: 0.20, green: 0.15, blue: 0.04, alpha: 1)
            annotation.color = NSColor(red: 1, green: 0.91, blue: 0.56, alpha: 1)
        } else {
            annotation = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
            annotation.color = NSColor(red: 0.95, green: 0.35, blue: 0.13, alpha: 1)
            annotation.interiorColor = NSColor.systemOrange.withAlphaComponent(0.06)
            let border = PDFBorder(); border.lineWidth = 1.7; border.style = .dashed; border.dashPattern = [5, 3]; annotation.border = border
        }
        annotation.userName = "DrawingsPilot"
        annotation.contents = mark.text
        annotation.modificationDate = mark.createdAt
        page.addAnnotation(annotation)
        return annotation
    }

    class Coordinator {
        var updating = false
        var appliedMarks = Set<UUID>()
        var annotations: [PDFAnnotation] = []
        var lastCommand = -1
        var token: NSObjectProtocol?
        func clearAnnotations() {
            for annotation in annotations { annotation.page?.removeAnnotation(annotation) }
            annotations.removeAll()
        }
        func observe(_ view: PDFView, callback: @escaping (Int) -> Void) {
            token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                guard self?.updating == false, let document = view?.document, let page = view?.currentPage else { return }
                callback(document.index(for: page))
            }
        }
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }
}
