import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import PDFKit

// Checks the measuring chain against the known dimensions of the synthetic demo models:
// DXF units → model mm → snap → distance. Run with --models-self-test <Models dir>.
enum ModelSelfTest {
    static func run(_ directory: URL) throws {
        let require = PilotSelfTest.require
        func load(_ name: String) throws -> CADDrawing {
            let data = try Data(contentsOf: directory.appendingPathComponent(name))
            return try DXFReader.read(data, sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        }
        func all(_ d: CADDrawing) -> Set<Int> { Set(d.layers.map(\.id)) }

        // Geometry primitives.
        let x = SnapIndex.intersection((CADPoint(x: 0, y: 0), CADPoint(x: 10, y: 10)), (CADPoint(x: 0, y: 10), CADPoint(x: 10, y: 0)))
        try require(x == CADPoint(x: 5, y: 5), "Intersección incorrecta")
        try require(SnapIndex.intersection((CADPoint(x: 0, y: 0), CADPoint(x: 10, y: 0)), (CADPoint(x: 0, y: 1), CADPoint(x: 10, y: 1))) == nil, "Paralelas no deben cortarse")
        try require(LengthFormat.feetInches(3023) == "9' 11\"", "Conversión pies-pulgadas: \(LengthFormat.feetInches(3023))")
        try require(LengthFormat.feetInches(25.4) == "0' 1\"", "Conversión de 1 pulgada")
        try require(LengthFormat.feetInches(304.8 + 25.4 * 1.5) == "1' 1-1/2\"", "Fracción de pulgada")
        try PilotSelfTest.rejects({ _ = try DXFReader.read(Data("0\nSECTION\n2\nENTITIES\n0\nLINE\n8\n0\n10\n0\n20\n0\n11\n1\n21\n1\n0\nENDSEC\n0\nEOF\n".utf8), sha256: "") }, "Se aceptó un DXF sin unidades")
        print("PASS · geometría, formato y rechazo de DXF sin unidades")

        // DM-01: 9,000 × 6,000 mm interior, origin at the inner south-west corner.
        let plan = try load("DM-01-estancia.dxf")
        let index = SnapIndex(plan)
        let a = index.snap(CADPoint(x: 3, y: -2), radius: 20, from: nil, visible: all(plan))
        let b = index.snap(CADPoint(x: 8998, y: 3), radius: 20, from: nil, visible: all(plan))
        let top = index.snap(CADPoint(x: 2, y: 5998), radius: 20, from: a.point, visible: all(plan))
        try require(a.kind == .endpoint && a.point == CADPoint(x: 0, y: 0), "No se ajustó a la esquina: \(a.kind) \(a.point)")
        try require(abs(a.point.distance(to: b.point) - 9000) < 0.01, "Ancho DM-01 = \(a.point.distance(to: b.point))")
        try require(abs(a.point.distance(to: top.point) - 6000) < 0.01, "Fondo DM-01 = \(a.point.distance(to: top.point))")
        // Free cursor in the middle of an edge snaps to the edge, not to the cursor.
        let edge = index.snap(CADPoint(x: 4000, y: 6), radius: 10, from: nil, visible: all(plan))
        try require(edge.kind == .nearest && abs(edge.point.y) < 1e-9, "Borde más cercano: \(edge.kind) \(edge.point)")
        let perpendicular = index.snap(CADPoint(x: 4000, y: 6001), radius: 20, from: CADPoint(x: 4000, y: 0), visible: all(plan))
        try require([.perpendicular, .nearest].contains(perpendicular.kind) && abs(perpendicular.point.distance(to: CADPoint(x: 4000, y: 0)) - 6000) < 0.01, "Perpendicular: \(perpendicular.kind)")
        let hiddenLayers = Set(plan.layers.filter { ["MUROS", "LIMITE"].contains($0.name) }.map(\.id))
        let hidden = index.snap(CADPoint(x: 3, y: -2), radius: 20, from: nil, visible: all(plan).subtracting(hiddenLayers))
        try require(hidden.kind == .none, "Una capa oculta atrajo la regla: \(hidden.kind)")
        print("PASS · DM-01 mide 9.000 × 6.000 mm con el imán; las capas ocultas no atraen la regla")

        for (name, slats) in [("DM-01-estancia", 29), ("DM-02-estudio", 19)] {
            let drawing = try load("\(name).dxf")
            let model = try SolidModel.load(Data(contentsOf: directory.appendingPathComponent("\(name).solids.json")))
            let blades = model.solids.filter { $0.material == "liston" }
            try require(blades.count == slats, "\(name): \(blades.count) listones 3D")
            // Both long edges of every 3D slat coincide with a line of the 2D plan.
            let layer = drawing.layers.first { $0.name == "LISTONES" }!.id
            var planEdges = Set<Int>()
            for case let .line(p, q, l) in drawing.entities where l == layer && abs(p.x - q.x) < 1e-6 { planEdges.insert(Int((p.x * 100).rounded())) }
            let modelEdges = Set(blades.flatMap { [$0.center[0] - $0.half.x, $0.center[0] + $0.half.x] }.map { Int(($0 * 100).rounded()) })
            try require(modelEdges == planEdges, "\(name): los listones 3D no coinciden con el plano 2D")
            // Vertex-to-face measurement through the 3D snap engine.
            let floor = model.solids.first { $0.material == "piso" }!
            let vertex = Snap3DEngine.candidates(on: blades[0], hit: blades[0].c - blades[0].half).first { $0.1 == .vertex }!.0
            let face = Snap3DEngine.candidates(on: floor, hit: SIMD3(vertex.x, vertex.y, 5)).first { $0.1 == .face }!.0
            try require(abs(vertex.z - face.z - 2600) < 1e-6, "\(name): piso → listón = \(vertex.z - face.z)")
        }
        print("PASS · 2 áreas con plano 2D y modelo 3D coincidentes; piso a listón 2.600 mm")

        try checkPrintedScale()

        // Libraries saved before calibrations existed must still open.
        let legacy = #"{"schemaVersion":1,"sets":[],"markups":[],"bookmarks":[],"activePage":0,"savedViews":[]}"#
        let decoded = try LibraryStore.decoder.decode(Workspace.self, from: Data(legacy.utf8))
        try require(decoded.calibrations.isEmpty, "Biblioteca anterior sin calibraciones")
        try decoded.validate()
        print("PASS · biblioteca anterior sin calibraciones se abre")
    }

    // Draws a 9,000 × 6,000 mm room at 1:50 on a temporary PDF and measures it back with
    // the sheet ruler: printed label → scale, cursor near a corner → snapped vertex → mm.
    static func checkPrintedScale() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("drawings-scale-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 1190.55, height: 841.89)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw PilotError.message("No se creó el PDF de escala") }
        let k = PDFVectorScan.pointsPerMM(scale: 50)
        let room = CGRect(x: 100, y: 200, width: 9000 * k, height: 6000 * k)
        context.beginPDFPage(nil)
        context.stroke(room, width: 0.5)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        context.textPosition = CGPoint(x: 100, y: 100)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "ESCALA 1:50", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
        context.endPDFPage(); context.closePDF()

        guard let text = PDFDocument(url: url)?.page(at: 0)?.string, let page = CGPDFDocument(url as CFURL)?.page(at: 1),
              let index = PDFRulerController.snapIndex(PDFVectorScan.segments(of: page)) else { throw PilotError.message("Sin geometría para la regla PDF") }
        let reading = ScaleReading.read(text)
        try PilotSelfTest.require(reading.single == 50, "El rótulo no se leyó como 1:50 (\(reading))")
        try PilotSelfTest.require(ScaleReading.read("ESCALA 1:50 · DETALLE SIN ESCALA").single == nil, "Una lámina con detalles sin escala no debe tener escala automática")
        let a = index.snap(CADPoint(x: room.minX - 1.5, y: room.minY - 1.2), radius: 4, from: nil, visible: [0])
        let b = index.snap(CADPoint(x: room.maxX + 1.1, y: room.minY - 1.4), radius: 4, from: a.point, visible: [0])
        let ruled = SheetScale(denominator: 50, source: .label).millimetres(a.point.distance(to: b.point))
        try PilotSelfTest.require(abs(ruled - 9000) < 0.5, String(format: "Regla PDF: %.2f mm en lugar de 9000", ruled))
        print(String(format: "PASS · regla PDF: %.2f mm de esquina a esquina con la escala del rótulo", ruled))
    }
}
