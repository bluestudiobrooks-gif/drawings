import Foundation
import CoreGraphics

// Model space in millimetres, Y up, as stored in the source DXF after unit conversion.
struct CADPoint: Equatable {
    var x: Double
    var y: Double
    func distance(to other: CADPoint) -> Double { hypot(other.x - x, other.y - y) }
    static func + (a: CADPoint, b: CADPoint) -> CADPoint { CADPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CADPoint, b: CADPoint) -> CADPoint { CADPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CADPoint, k: Double) -> CADPoint { CADPoint(x: a.x * k, y: a.y * k) }
}

struct CADBounds: Equatable {
    var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
    var isEmpty: Bool { minX > maxX || minY > maxY }
    var width: Double { maxX - minX }
    var height: Double { maxY - minY }
    mutating func add(_ p: CADPoint) { minX = min(minX, p.x); minY = min(minY, p.y); maxX = max(maxX, p.x); maxY = max(maxY, p.y) }
}

enum CADEntity {
    case line(CADPoint, CADPoint, layer: Int)
    case circle(CADPoint, radius: Double, layer: Int)
    // Angles in degrees, counter-clockwise from +X, as in DXF.
    case arc(CADPoint, radius: Double, start: Double, end: Double, layer: Int)
    case text(CADPoint, height: Double, rotation: Double, value: String, layer: Int)

    var layer: Int {
        switch self { case .line(_, _, let l), .circle(_, _, let l), .arc(_, _, _, _, let l), .text(_, _, _, _, let l): return l }
    }
}

struct CADLayer: Identifiable, Equatable {
    let id: Int
    let name: String
    let color: Int
}

struct CADDrawing {
    let layers: [CADLayer]
    let entities: [CADEntity]
    let bounds: CADBounds
    let sourceUnits: String
    let sha256: String
}

enum DXFReader {
    static let maximumBytes = 64 * 1024 * 1024
    static let maximumEntities = 2_000_000

    // $INSUNITS → millimetres. Unitless drawings are rejected: a measurement must not guess.
    static func millimetres(forInsunits code: Int) -> (Double, String)? {
        switch code {
        case 1: return (25.4, "pulgadas")
        case 2: return (304.8, "pies")
        case 4: return (1, "mm")
        case 5: return (10, "cm")
        case 6: return (1000, "m")
        default: return nil
        }
    }

    static func read(_ data: Data, sha256: String) throws -> CADDrawing {
        guard data.count <= maximumBytes else { throw PilotError.message("El modelo supera el límite de 64 MB del visor.") }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw PilotError.message("El DXF no es texto legible. Los DXF binarios aún no están soportados.")
        }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.count % 2 == 1 { lines.removeLast() }
        var pairs: [(Int, String)] = []
        pairs.reserveCapacity(lines.count / 2)
        var i = 0
        while i + 1 < lines.count {
            guard let code = Int(lines[i]) else { throw PilotError.message("DXF mal formado cerca de la línea \(i + 1).") }
            pairs.append((code, lines[i + 1])); i += 2
        }

        var insunits: Int?
        var layerNames: [String] = []
        var layerColors: [String: Int] = [:]
        var entities: [CADEntity] = []
        var bounds = CADBounds()
        var section = ""
        var index = 0

        func layerID(_ name: String) -> Int {
            if let i = layerNames.firstIndex(of: name) { return i }
            layerNames.append(name); return layerNames.count - 1
        }
        // Collect one record: group codes until the next 0.
        func record() -> [(Int, String)] {
            var fields: [(Int, String)] = []
            index += 1
            while index < pairs.count, pairs[index].0 != 0 { fields.append(pairs[index]); index += 1 }
            return fields
        }

        var pendingScale = 1.0
        var entitiesRaw: [(String, [(Int, String)])] = []
        while index < pairs.count {
            let (code, value) = pairs[index]
            guard code == 0 else {
                if section == "HEADER", code == 9, value == "$INSUNITS", index + 1 < pairs.count { insunits = Int(pairs[index + 1].1) }
                if code == 2, index > 0, pairs[index - 1] == (0, "SECTION") { section = value }
                index += 1; continue
            }
            switch value {
            case "SECTION": index += 1
            case "ENDSEC": section = ""; index += 1
            case "EOF": index = pairs.count
            default:
                let fields = record()
                if section == "TABLES", value == "LAYER", let name = fields.first(where: { $0.0 == 2 })?.1 {
                    layerColors[name] = abs(Int(fields.first(where: { $0.0 == 62 })?.1 ?? "7") ?? 7)
                    _ = layerID(name)
                } else if section == "ENTITIES" {
                    entitiesRaw.append((value, fields))
                    guard entitiesRaw.count <= maximumEntities else { throw PilotError.message("El modelo supera 2.000.000 de entidades.") }
                }
            }
        }
        guard let insunits, let (scale, unitName) = millimetres(forInsunits: insunits) else {
            throw PilotError.message("El DXF no declara unidades métricas o imperiales ($INSUNITS). No se puede medir sin unidades explícitas.")
        }
        pendingScale = scale

        func number(_ fields: [(Int, String)], _ code: Int) -> Double? { fields.first(where: { $0.0 == code }).flatMap { Double($0.1) } }
        func point(_ fields: [(Int, String)], _ x: Int, _ y: Int) -> CADPoint? {
            guard let px = number(fields, x), let py = number(fields, y), px.isFinite, py.isFinite else { return nil }
            return CADPoint(x: px * pendingScale, y: py * pendingScale)
        }
        for (kind, fields) in entitiesRaw {
            let layer = layerID(fields.first(where: { $0.0 == 8 })?.1 ?? "0")
            switch kind {
            case "LINE":
                if let a = point(fields, 10, 20), let b = point(fields, 11, 21) { entities.append(.line(a, b, layer: layer)); bounds.add(a); bounds.add(b) }
            case "CIRCLE", "ARC":
                guard let c = point(fields, 10, 20), let r = number(fields, 40), r > 0, r.isFinite else { continue }
                let radius = r * pendingScale
                if kind == "CIRCLE" { entities.append(.circle(c, radius: radius, layer: layer)) }
                else { entities.append(.arc(c, radius: radius, start: number(fields, 50) ?? 0, end: number(fields, 51) ?? 360, layer: layer)) }
                bounds.add(CADPoint(x: c.x - radius, y: c.y - radius)); bounds.add(CADPoint(x: c.x + radius, y: c.y + radius))
            case "LWPOLYLINE":
                // Straight segments only; bulges are drawn as chords and reported by the viewer as unsupported.
                let xs = fields.filter { $0.0 == 10 }.compactMap { Double($0.1) }
                let ys = fields.filter { $0.0 == 20 }.compactMap { Double($0.1) }
                let points = zip(xs, ys).map { CADPoint(x: $0 * pendingScale, y: $1 * pendingScale) }
                let closed = (Int(fields.first(where: { $0.0 == 70 })?.1 ?? "0") ?? 0) & 1 == 1
                for (a, b) in zip(points, points.dropFirst() + (closed ? Array(points.prefix(1)) : [])) {
                    entities.append(.line(a, b, layer: layer)); bounds.add(a); bounds.add(b)
                }
            case "TEXT", "MTEXT":
                if let p = point(fields, 10, 20), let value = fields.first(where: { $0.0 == 1 })?.1 {
                    let height = (number(fields, 40) ?? 100) * pendingScale
                    entities.append(.text(p, height: height, rotation: number(fields, 50) ?? 0, value: value, layer: layer)); bounds.add(p)
                }
            default: continue
            }
        }
        guard !entities.isEmpty, !bounds.isEmpty else { throw PilotError.message("El DXF no contiene geometría visible.") }
        let layers = layerNames.enumerated().map { CADLayer(id: $0.offset, name: $0.element, color: layerColors[$0.element] ?? 7) }
        return CADDrawing(layers: layers, entities: entities, bounds: bounds, sourceUnits: unitName, sha256: sha256)
    }
}

// MARK: - Snapping

enum SnapKind: String {
    case endpoint = "Extremo", intersection = "Intersección", midpoint = "Punto medio", center = "Centro"
    case quadrant = "Cuadrante", perpendicular = "Perpendicular", nearest = "Borde más cercano", none = "Libre"
    var priority: Int {
        switch self {
        case .endpoint, .intersection: return 0
        case .center, .midpoint, .quadrant, .perpendicular: return 1
        case .nearest: return 2
        case .none: return 3
        }
    }
}

struct SnapResult {
    let point: CADPoint
    let kind: SnapKind
    // The edge the point lies on, when there is one, for display.
    let edge: (CADPoint, CADPoint)?
}

final class SnapIndex {
    private enum Shape { case segment(CADPoint, CADPoint); case circle(CADPoint, Double); case arc(CADPoint, Double, Double, Double) }
    private var shapes: [(shape: Shape, layer: Int)] = []
    private var cells: [Int64: [Int]] = [:]
    private let cell: Double
    private let origin: CADPoint

    init(_ drawing: CADDrawing) {
        cell = max(max(drawing.bounds.width, drawing.bounds.height) / 256, 1)
        origin = CADPoint(x: drawing.bounds.minX, y: drawing.bounds.minY)
        for entity in drawing.entities {
            switch entity {
            case .line(let a, let b, let l): if a != b { insert(.segment(a, b), layer: l, a, b) }
            case .circle(let c, let r, let l): insert(.circle(c, r), layer: l, CADPoint(x: c.x - r, y: c.y - r), CADPoint(x: c.x + r, y: c.y + r))
            case .arc(let c, let r, let s, let e, let l): insert(.arc(c, r, s, e), layer: l, CADPoint(x: c.x - r, y: c.y - r), CADPoint(x: c.x + r, y: c.y + r))
            case .text: continue
            }
        }
    }

    private func key(_ i: Int, _ j: Int) -> Int64 { Int64(i) << 32 | Int64(UInt32(bitPattern: Int32(j))) }
    private func cellRange(_ a: CADPoint, _ b: CADPoint) -> (ClosedRange<Int>, ClosedRange<Int>) {
        let i0 = Int(floor((min(a.x, b.x) - origin.x) / cell)), i1 = Int(floor((max(a.x, b.x) - origin.x) / cell))
        let j0 = Int(floor((min(a.y, b.y) - origin.y) / cell)), j1 = Int(floor((max(a.y, b.y) - origin.y) / cell))
        return (i0...max(i0, i1), j0...max(j0, j1))
    }
    private func insert(_ shape: Shape, layer: Int, _ a: CADPoint, _ b: CADPoint) {
        let id = shapes.count; shapes.append((shape, layer))
        let (ri, rj) = cellRange(a, b)
        // Long segments touch many cells; a segment crossing a 256-cell grid stays bounded.
        for i in ri { for j in rj { cells[key(i, j), default: []].append(id) } }
    }

    // Finds the best snap within `radius` (model units). Precise points win over the
    // nearest edge; among equals, the closest wins. Hidden layers never snap.
    func snap(_ p: CADPoint, radius: Double, from anchor: CADPoint?, visible: Set<Int>) -> SnapResult {
        let (ri, rj) = cellRange(CADPoint(x: p.x - radius, y: p.y - radius), CADPoint(x: p.x + radius, y: p.y + radius))
        var ids = Set<Int>()
        for i in ri { for j in rj { if let list = cells[key(i, j)] { ids.formUnion(list) } } }
        let nearby = ids.filter { visible.contains(shapes[$0].layer) }.map { shapes[$0].shape }
        var best: SnapResult?
        var bestDistance = Double.infinity
        func consider(_ q: CADPoint, _ kind: SnapKind, _ edge: (CADPoint, CADPoint)? = nil) {
            let d = q.distance(to: p)
            guard d <= radius else { return }
            if let current = best {
                if kind.priority > current.kind.priority { return }
                if kind.priority == current.kind.priority && d >= bestDistance { return }
            }
            best = SnapResult(point: q, kind: kind, edge: edge); bestDistance = d
        }
        var segments: [(CADPoint, CADPoint)] = []
        for shape in nearby {
            switch shape {
            case .segment(let a, let b):
                segments.append((a, b))
                consider(a, .endpoint, (a, b)); consider(b, .endpoint, (a, b))
                consider((a + b) * 0.5, .midpoint, (a, b))
                consider(Self.closest(on: a, b, to: p), .nearest, (a, b))
                if let anchor, let foot = Self.foot(of: anchor, on: a, b) { consider(foot, .perpendicular, (a, b)) }
            case .circle(let c, let r):
                consider(c, .center)
                for k in 0..<4 { let t = Double(k) * .pi / 2; consider(CADPoint(x: c.x + r * cos(t), y: c.y + r * sin(t)), .quadrant) }
                consider(Self.closest(onCircle: c, r, to: p), .nearest)
            case .arc(let c, let r, let s, let e):
                consider(c, .center)
                let start = CADPoint(x: c.x + r * cos(s * .pi / 180), y: c.y + r * sin(s * .pi / 180))
                let end = CADPoint(x: c.x + r * cos(e * .pi / 180), y: c.y + r * sin(e * .pi / 180))
                consider(start, .endpoint); consider(end, .endpoint)
                let q = Self.closest(onCircle: c, r, to: p)
                if Self.angle(atan2(q.y - c.y, q.x - c.x) * 180 / .pi, within: s, e) { consider(q, .nearest) }
            }
        }
        // Intersections are only computed among the few nearby segments.
        if segments.count <= 400 {
            for i in segments.indices { for j in segments.indices where j > i {
                if let q = Self.intersection(segments[i], segments[j]) { consider(q, .intersection, segments[i]) }
            } }
        }
        return best ?? SnapResult(point: p, kind: .none, edge: nil)
    }

    static func closest(on a: CADPoint, _ b: CADPoint, to p: CADPoint) -> CADPoint {
        let d = b - a, len2 = d.x * d.x + d.y * d.y
        guard len2 > 0 else { return a }
        let t = max(0, min(1, ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / len2))
        return a + d * t
    }
    static func foot(of p: CADPoint, on a: CADPoint, _ b: CADPoint) -> CADPoint? {
        let d = b - a, len2 = d.x * d.x + d.y * d.y
        guard len2 > 0 else { return nil }
        let t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / len2
        return (t >= 0 && t <= 1) ? a + d * t : nil
    }
    static func closest(onCircle c: CADPoint, _ r: Double, to p: CADPoint) -> CADPoint {
        let d = p.distance(to: c)
        guard d > 0 else { return CADPoint(x: c.x + r, y: c.y) }
        return c + (p - c) * (r / d)
    }
    static func angle(_ a: Double, within start: Double, _ end: Double) -> Bool {
        func norm(_ v: Double) -> Double { let m = v.truncatingRemainder(dividingBy: 360); return m < 0 ? m + 360 : m }
        let s = norm(start), e = norm(end), x = norm(a)
        return s <= e ? (x >= s && x <= e) : (x >= s || x <= e)
    }
    static func intersection(_ s: (CADPoint, CADPoint), _ t: (CADPoint, CADPoint)) -> CADPoint? {
        let r = s.1 - s.0, q = t.1 - t.0
        let den = r.x * q.y - r.y * q.x
        let scale = max(hypot(r.x, r.y) * hypot(q.x, q.y), 1e-12)
        guard abs(den) / scale > 1e-9 else { return nil }
        let w = t.0 - s.0
        let u = (w.x * q.y - w.y * q.x) / den, v = (w.x * r.y - w.y * r.x) / den
        let eps = 1e-9
        guard u >= -eps, u <= 1 + eps, v >= -eps, v <= 1 + eps else { return nil }
        return s.0 + r * u
    }
}

// MARK: - Measurements

struct Measurement: Identifiable, Equatable {
    let id = UUID()
    let a: CADPoint
    let b: CADPoint
    let snapA: SnapKind
    let snapB: SnapKind
    var length: Double { a.distance(to: b) }
    var dx: Double { b.x - a.x }
    var dy: Double { b.y - a.y }
    static func == (l: Measurement, r: Measurement) -> Bool { l.id == r.id }
}

enum LengthFormat {
    static func mm(_ value: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.minimumFractionDigits = 1; f.maximumFractionDigits = 2
        f.locale = Locale(identifier: "es_MX")
        return "\(f.string(from: NSNumber(value: value)) ?? String(format: "%.1f", value)) mm"
    }
    // Feet-inches rounded to the nearest 1/16", the usual field tape resolution.
    static func feetInches(_ value: Double) -> String {
        let sixteenths = Int((abs(value) / 25.4 * 16).rounded())
        let feet = sixteenths / (12 * 16), rest = sixteenths % (12 * 16)
        let inches = rest / 16
        var fraction = rest % 16, denominator = 16
        while fraction > 0 && fraction % 2 == 0 { fraction /= 2; denominator /= 2 }
        let inchText = fraction == 0 ? "\(inches)" : "\(inches)-\(fraction)/\(denominator)"
        return "\(value < 0 ? "-" : "")\(feet)' \(inchText)\""
    }
}
