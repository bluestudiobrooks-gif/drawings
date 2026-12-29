import AppKit
import SceneKit
import SwiftUI
import simd

// MARK: - Data (millimetres, CAD axes: X east, Y north, Z up from finished floor)

struct SolidMaterial: Codable {
    let name: String
    let spec: String
    let color: [Double]
    var nsColor: NSColor { NSColor(red: color[0], green: color[1], blue: color[2], alpha: color.count > 3 ? color[3] : 1) }
}

struct ModelSolid: Codable, Identifiable {
    var id: Int { index }
    var index = 0
    let material: String
    let name: String
    let group: String
    let center: [Double]
    let size: [Double]
    let yaw: Double
    let source: String
    let note: String?
    enum CodingKeys: String, CodingKey { case material, name, group, center, size, yaw, source, note }

    var c: SIMD3<Double> { SIMD3(center[0], center[1], center[2]) }
    var half: SIMD3<Double> { SIMD3(size[0], size[1], size[2]) / 2 }
    var bottom: Double { center[2] - size[2] / 2 }
    var top: Double { center[2] + size[2] / 2 }
    var length: Double { max(size[0], size[1]) }
    var isRepresentative: Bool { source == "representativo" }
    var isValid: Bool { center.count == 3 && size.count == 3 && (center + size + [yaw]).allSatisfy(\.isFinite) && size.allSatisfy { $0 > 0 } }

    private var rotation: (Double, Double) { let r = yaw * .pi / 180; return (cos(r), sin(r)) }
    func toWorld(_ local: SIMD3<Double>) -> SIMD3<Double> {
        let (cs, sn) = rotation
        return c + SIMD3(local.x * cs - local.y * sn, local.x * sn + local.y * cs, local.z)
    }
    func toLocal(_ world: SIMD3<Double>) -> SIMD3<Double> {
        let (cs, sn) = rotation, d = world - c
        return SIMD3(d.x * cs + d.y * sn, -d.x * sn + d.y * cs, d.z)
    }
    var corners: [SIMD3<Double>] {
        (0..<8).map { i in toWorld(SIMD3(i & 1 == 0 ? -half.x : half.x, i & 2 == 0 ? -half.y : half.y, i & 4 == 0 ? -half.z : half.z)) }
    }
    static let edgePairs = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
}

struct SolidModel {
    let materials: [String: SolidMaterial]
    let solids: [ModelSolid]

    private struct File: Codable { let units: String; let materials: [String: SolidMaterial]; let solids: [ModelSolid] }
    static func load(_ data: Data) throws -> SolidModel {
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.units == "mm" else { throw PilotError.message("El modelo 3D no declara milímetros.") }
        var solids = file.solids
        guard solids.count <= 200_000, solids.allSatisfy({ $0.isValid && file.materials[$0.material] != nil }) else {
            throw PilotError.message("El modelo 3D contiene piezas no válidas o materiales sin definir.")
        }
        for i in solids.indices { solids[i].index = i }
        return SolidModel(materials: file.materials, solids: solids)
    }
    static let empty = SolidModel(materials: [:], solids: [])
}

// MARK: - 3D measuring

enum Snap3DKind: String {
    case vertex = "Vértice", midpoint = "Punto medio de arista", edge = "Arista", face = "Cara"
    var priority: Int { switch self { case .vertex: return 0; case .midpoint: return 1; case .edge: return 2; case .face: return 3 } }
}

struct Snap3D {
    let point: SIMD3<Double>
    let kind: Snap3DKind
    let solid: Int
}

struct Measurement3D: Identifiable {
    let id = UUID()
    let a: Snap3D
    let b: Snap3D
    var delta: SIMD3<Double> { b.point - a.point }
    var length: Double { simd_length(delta) }
}

enum Snap3DEngine {
    // Candidates come from the box definition in millimetres (Double), never from the
    // rendered mesh. The hit point is only used to pick the face and the nearest edge point.
    static func candidates(on solid: ModelSolid, hit: SIMD3<Double>) -> [(SIMD3<Double>, Snap3DKind)] {
        let corners = solid.corners
        var out = corners.map { ($0, Snap3DKind.vertex) }
        for (i, j) in ModelSolid.edgePairs {
            let a = corners[i], b = corners[j]
            out.append(((a + b) / 2, .midpoint))
            let d = b - a, t = max(0, min(1, simd_dot(hit - a, d) / simd_dot(d, d)))
            out.append((a + d * t, .edge))
        }
        var local = solid.toLocal(hit)
        let h = solid.half
        let gaps = [abs(abs(local.x) - h.x), abs(abs(local.y) - h.y), abs(abs(local.z) - h.z)]
        let axis = gaps.firstIndex(of: gaps.min()!)!
        local[axis] = local[axis] < 0 ? -h[axis] : h[axis]
        local = simd_clamp(local, -h, h)
        out.append((solid.toWorld(local), .face))
        return out
    }
}

// MARK: - Controller

final class Model3DController: ObservableObject {
    enum Tool { case explore, measure }
    enum Preset: String, CaseIterable { case below = "Desde abajo", iso = "Isométrica", plan = "Planta", front = "Frente" }

    @Published var model = SolidModel.empty
    @Published var tool = Tool.explore
    @Published var selected: Int?
    @Published var hiddenMaterials = Set<String>()
    @Published var isolated: Set<Int>?
    @Published var measurements: [Measurement3D] = []
    @Published var pending: Snap3D?
    @Published var hover: Snap3D?
    // Screen projections for the overlay, refreshed after each rendered frame.
    @Published var screen: [String: CGPoint] = [:]
    weak var view: ModelSceneView?

    func show(_ preset: Preset) { view?.camera(preset) }
    func frameSelection() { if let selected { view?.frame(solid: selected) } }
    func isolateSelection() { if let selected { isolated = [selected]; view?.frame(solid: selected) } }
    func isolate(material: String) { isolated = Set(model.solids.filter { $0.material == material }.map(\.index)) }
    func showAll() { isolated = nil; hiddenMaterials = [] }
    func clearMeasurements() { measurements = []; pending = nil }
    func isVisible(_ solid: ModelSolid) -> Bool { !hiddenMaterials.contains(solid.material) && (isolated?.contains(solid.index) ?? true) }

    func click(_ snap: Snap3D?) {
        switch tool {
        case .explore:
            selected = snap?.solid
        case .measure:
            guard let snap else { return }
            if let start = pending {
                if simd_length(snap.point - start.point) > 0 { measurements.append(Measurement3D(a: start, b: snap)) }
                pending = nil
            } else { pending = snap }
        }
    }
}

// MARK: - Scene view

final class ModelSceneView: SCNView, SCNSceneRendererDelegate {
    weak var controller: Model3DController?
    private var solids: [ModelSolid] = []
    private var nodes: [SCNNode] = []
    private var materials: [String: SCNMaterial] = [:]
    private var highlight: SCNMaterial = {
        let m = SCNMaterial(); m.diffuse.contents = NSColor.systemYellow; m.emission.contents = NSColor.systemYellow.withAlphaComponent(0.5); return m
    }()
    private var highlighted: Int?
    private var loadedKey = ""
    private var bounds3D = (min: SIMD3<Double>(repeating: 0), max: SIMD3<Double>(repeating: 0))
    private var pressLocation: NSPoint?
    private var tracking: NSTrackingArea?
    private var lastScreen: [String: CGPoint] = [:]

    // CAD mm (X, Y, Z-up) ↔ SceneKit metres (X, Y-up, -Z).
    static func scene(_ p: SIMD3<Double>) -> SCNVector3 { SCNVector3(p.x / 1000, p.z / 1000, -p.y / 1000) }
    static func cad(_ v: SCNVector3) -> SIMD3<Double> { SIMD3(Double(v.x) * 1000, -Double(v.z) * 1000, Double(v.y) * 1000) }

    func load(_ model: SolidModel, key: String) {
        guard key != loadedKey else { return }
        loadedKey = key; solids = model.solids; nodes = []; highlighted = nil; materials = [:]
        // The controller resolves "isolate material" against this model; publish it outside the view update.
        DispatchQueue.main.async { [weak self] in self?.controller?.model = model }
        let scene = SCNScene()
        for (name, spec) in model.materials {
            let m = SCNMaterial()
            m.diffuse.contents = spec.nsColor.withAlphaComponent(1)
            m.lightingModel = .physicallyBased; m.roughness.contents = 0.65; m.isDoubleSided = true
            if spec.nsColor.alphaComponent < 1 { m.writesToDepthBuffer = false; m.blendMode = .alpha }
            materials[name] = m
        }
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        for solid in solids {
            let box = SCNBox(width: solid.size[0] / 1000, height: solid.size[2] / 1000, length: solid.size[1] / 1000, chamferRadius: 0)
            box.materials = [materials[solid.material] ?? SCNMaterial()]
            let node = SCNNode(geometry: box)
            node.position = Self.scene(solid.c)
            node.eulerAngles.y = CGFloat(solid.yaw * .pi / 180)
            node.name = String(solid.index)
            let alpha = model.materials[solid.material]?.nsColor.alphaComponent ?? 1
            if alpha < 1 { node.opacity = alpha; node.renderingOrder = 10 }
            scene.rootNode.addChildNode(node); nodes.append(node)
            for corner in solid.corners { lo = simd_min(lo, corner); hi = simd_max(hi, corner) }
        }
        bounds3D = (lo, hi)
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light?.type = .ambient; ambient.light?.intensity = 550
        let sun = SCNNode(); sun.light = SCNLight(); sun.light?.type = .directional; sun.light?.intensity = 800
        sun.eulerAngles = SCNVector3(-Double.pi / 3, Double.pi / 5, 0)
        let under = SCNNode(); under.light = SCNLight(); under.light?.type = .directional; under.light?.intensity = 500
        under.eulerAngles = SCNVector3(Double.pi / 2.4, -Double.pi / 6, 0)
        [ambient, sun, under].forEach(scene.rootNode.addChildNode)
        self.scene = scene
        delegate = self
        backgroundColor = NSColor(red: 0.07, green: 0.085, blue: 0.095, alpha: 1)
        allowsCameraControl = true
        defaultCameraController.interactionMode = .orbitTurntable
        defaultCameraController.inertiaEnabled = false
        apply()
        camera(.below)
        needsInitialCamera = bounds.width == 0
    }
    private var needsInitialCamera = false

    // The first preset is placed before the view has a size; place it again once it does.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if needsInitialCamera && newSize.width > 0 { needsInitialCamera = false; camera(.below) }
    }

    func apply() {
        guard let controller else { return }
        for solid in solids { nodes[solid.index].isHidden = !controller.isVisible(solid) }
        if highlighted != controller.selected {
            if let old = highlighted, old < nodes.count { nodes[old].geometry?.materials = [materials[solids[old].material] ?? SCNMaterial()] }
            if let new = controller.selected, new < nodes.count { nodes[new].geometry?.materials = [highlight] }
            highlighted = controller.selected
        }
        needsDisplay = true
    }

    private func place(eye: SIMD3<Double>, target: SIMD3<Double>) {
        guard let scene else { return }
        scene.rootNode.childNodes.filter { $0.camera != nil }.forEach { $0.removeFromParentNode() }
        let node = SCNNode(); node.camera = SCNCamera()
        node.camera?.zNear = 0.01; node.camera?.zFar = 1000; node.camera?.fieldOfView = 40
        node.position = Self.scene(eye)
        scene.rootNode.addChildNode(node)
        node.look(at: Self.scene(target), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        pointOfView = node
        defaultCameraController.target = Self.scene(target)
    }

    func camera(_ preset: Model3DController.Preset) {
        let (lo, hi) = bounds3D
        let center = (lo + hi) / 2, span = max(hi.x - lo.x, hi.y - lo.y)
        let ceiling = solids.filter { $0.material == "liston" }.map(\.bottom).min() ?? center.z
        switch preset {
        // From the open south side at eye height; never from behind a wall on the west.
        case .below: place(eye: SIMD3(center.x - span * 0.1, lo.y - span * 0.55, 1600), target: SIMD3(center.x, center.y + span * 0.1, ceiling))
        case .iso: place(eye: SIMD3(lo.x - span * 0.45, lo.y - span * 0.55, hi.z + span * 0.55), target: center)
        case .plan: place(eye: SIMD3(center.x, center.y - 1, hi.z + span * 1.3), target: SIMD3(center.x, center.y, ceiling))
        case .front: place(eye: SIMD3(center.x, lo.y - span * 1.2, ceiling - 300), target: SIMD3(center.x, center.y, ceiling - 300))
        }
    }

    func frame(solid index: Int) {
        guard solids.indices.contains(index) else { return }
        let s = solids[index], reach = max(s.length * 0.9, 600)
        place(eye: s.c + SIMD3(-reach * 0.4, -reach * 0.8, -max(reach * 0.5, 400)), target: s.c)
    }

    // MARK: Picking

    private func snap(at point: NSPoint) -> Snap3D? {
        let hits = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
        // Transparent reference solids (slab, floor) lose against any opaque piece behind them.
        let opaque = hits.first { $0.node.opacity >= 1 }
        guard let hit = opaque ?? hits.first, let index = hit.node.name.flatMap(Int.init), solids.indices.contains(index) else { return nil }
        let solid = solids[index]
        let world = Self.cad(hit.worldCoordinates)
        var best: (SIMD3<Double>, Snap3DKind)?
        var bestDistance = CGFloat.infinity
        for (p, kind) in Snap3DEngine.candidates(on: solid, hit: world) {
            let projected = projectPoint(Self.scene(p))
            let d = hypot(CGFloat(projected.x) - point.x, CGFloat(projected.y) - point.y)
            guard kind == .face || d <= 14 else { continue }
            if let current = best, kind.priority > current.1.priority || (kind.priority == current.1.priority && d >= bestDistance) { continue }
            best = (p, kind); bestDistance = d
        }
        return best.map { Snap3D(point: $0.0, kind: $0.1, solid: index) }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard controller?.tool == .measure else { if controller?.hover != nil { controller?.hover = nil }; return }
        controller?.hover = snap(at: convert(event.locationInWindow, from: nil))
        refreshOverlay()
    }

    override func mouseDown(with event: NSEvent) {
        // Events outside the view (synthetic or stray) must not pick or measure.
        pressLocation = bounds.contains(convert(event.locationInWindow, from: nil)) ? event.locationInWindow : nil
        super.mouseDown(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        defer { pressLocation = nil }
        // A drag orbits the camera; only a still click picks or measures.
        guard let press = pressLocation, hypot(event.locationInWindow.x - press.x, event.locationInWindow.y - press.y) < 4 else { return }
        if event.clickCount == 2, let selected = controller?.selected { frame(solid: selected); return }
        controller?.click(snap(at: convert(press, from: nil)))
        refreshOverlay()
    }
    override func rightMouseDown(with event: NSEvent) { controller?.pending = nil; refreshOverlay() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { controller?.pending = nil; refreshOverlay() } else { super.keyDown(with: event) }
    }

    // MARK: Overlay projection

    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        DispatchQueue.main.async { [weak self] in self?.refreshOverlay() }
    }

    func refreshOverlay() {
        guard let controller else { return }
        var points: [String: CGPoint] = [:]
        func put(_ key: String, _ p: SIMD3<Double>) {
            let v = projectPoint(Self.scene(p))
            guard v.z > 0, v.z < 1 else { return }
            points[key] = CGPoint(x: CGFloat(v.x), y: bounds.height - CGFloat(v.y))
        }
        for m in controller.measurements { put("\(m.id)-a", m.a.point); put("\(m.id)-b", m.b.point) }
        if let p = controller.pending { put("pending", p.point) }
        if let h = controller.hover { put("hover", h.point) }
        if points != lastScreen { lastScreen = points; controller.screen = points }
    }
}

struct Model3DCanvas: NSViewRepresentable {
    let model: SolidModel
    let key: String
    @ObservedObject var controller: Model3DController
    func makeNSView(context: Context) -> ModelSceneView {
        let view = ModelSceneView(frame: .zero, options: nil)
        view.antialiasingMode = .multisampling4X
        view.controller = controller; controller.view = view
        view.load(model, key: key)
        return view
    }
    func updateNSView(_ view: ModelSceneView, context: Context) {
        view.controller = controller; controller.view = view
        view.load(model, key: key)
        view.apply()
    }
}

// Lines, snap markers and labels drawn over the 3D view in screen space.
struct Measure3DOverlay: View {
    @ObservedObject var controller: Model3DController
    var body: some View {
        Canvas { context, _ in
            let lime = Color(red: 0.78, green: 0.93, blue: 0.40)
            for m in controller.measurements {
                guard let a = controller.screen["\(m.id)-a"], let b = controller.screen["\(m.id)-b"] else { continue }
                segment(&context, a, b, lime, LengthFormat.mm(m.length))
            }
            if let p = controller.screen["pending"] {
                if let h = controller.screen["hover"], let start = controller.pending, let end = controller.hover {
                    segment(&context, p, h, .orange, LengthFormat.mm(simd_length(end.point - start.point)))
                }
                marker(&context, p, .orange, .vertex)
            }
            if let h = controller.screen["hover"], let kind = controller.hover?.kind { marker(&context, h, .yellow, kind) }
        }.allowsHitTesting(false)
    }

    private func segment(_ context: inout GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ color: Color, _ label: String) {
        var path = Path(); path.move(to: a); path.addLine(to: b)
        context.stroke(path, with: .color(color), lineWidth: 2)
        let text = context.resolve(Text(label).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundColor(.black))
        let size = text.measure(in: CGSize(width: 400, height: 40))
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - 14)
        let box = CGRect(x: mid.x - size.width / 2 - 6, y: mid.y - size.height / 2 - 2, width: size.width + 12, height: size.height + 4)
        context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(color))
        context.draw(text, at: mid)
        for p in [a, b] { context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(color)) }
    }

    private func marker(_ context: inout GraphicsContext, _ p: CGPoint, _ color: Color, _ kind: Snap3DKind) {
        let s: CGFloat = 6
        var path = Path()
        switch kind {
        case .vertex: path.addRect(CGRect(x: p.x - s, y: p.y - s, width: 2 * s, height: 2 * s))
        case .midpoint: path.move(to: CGPoint(x: p.x - s, y: p.y + s)); path.addLine(to: CGPoint(x: p.x + s, y: p.y + s)); path.addLine(to: CGPoint(x: p.x, y: p.y - s)); path.closeSubpath()
        case .edge: path.move(to: CGPoint(x: p.x - s, y: p.y - s)); path.addLine(to: CGPoint(x: p.x + s, y: p.y - s)); path.addLine(to: CGPoint(x: p.x - s, y: p.y + s)); path.addLine(to: CGPoint(x: p.x + s, y: p.y + s)); path.closeSubpath()
        case .face: path.addEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
        }
        context.stroke(path, with: .color(color), lineWidth: 1.6)
    }
}
