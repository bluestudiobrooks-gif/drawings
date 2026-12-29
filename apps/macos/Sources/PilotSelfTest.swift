import Foundation
import PDFKit
import CoreGraphics
import ImageIO
import AppKit

enum PilotSelfTest {
    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw PilotError.message(message) }
    }
    static func rejects(_ block: () throws -> Void, _ message: String) throws {
        do { try block() } catch { return }
        throw PilotError.message(message)
    }

    static func run() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drawings-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Fixtures.generate(at: root)
        let source = root.appendingPathComponent("demo-r0.pdf")
        let sourceHash = try LibraryStore.hash(source)
        let store = try LibraryStore(root: root.appendingPathComponent("library"))
        let staged = try store.stage(source)
        try require(staged.hash == sourceHash, "El snapshot cambió el contenido original")
        let asset = try store.commitAsset(staged.url, hash: staged.hash)
        try require(try LibraryStore.hash(source) == LibraryStore.hash(asset), "Original y copia difieren")
        print("PASS · importación conserva original y hash")

        let date = Date(timeIntervalSince1970: 1_793_200_000)
        let sheets = (0..<6).map { Sheet(id: UUID(), index: $0, title: Fixtures.titles[$0], searchText: "") }
        let r0 = DrawingRevision(id: UUID(), assetHash: staged.hash, sourceName: "r0.pdf", receivedAt: date, number: 0, sheets: sheets)
        var set = DrawingSet(id: UUID(), title: "Prueba", isDemo: true, revisions: [r0])
        let stagedR1 = try store.stage(root.appendingPathComponent("demo-r1.pdf"))
        _ = try store.commitAsset(stagedR1.url, hash: stagedR1.hash)
        let r1 = DrawingRevision(id: UUID(), assetHash: stagedR1.hash, sourceName: "r1.pdf", receivedAt: date, number: 1,
                                 sheets: sheets.map { Sheet(id: UUID(), index: $0.index, title: $0.title, searchText: "") })
        try rejects({ try RevisionRules.append(r1, to: &set, positionalMatchConfirmed: false) }, "Se aceptó emparejamiento sin confirmación")
        try require(set.revisions == [r0], "Un rechazo modificó el historial")
        try RevisionRules.append(r1, to: &set, positionalMatchConfirmed: true)
        try require(set.revisions.first == r0, "La revisión anterior fue modificada")
        try require(set.revisions[1].sheets.map(\.id) == sheets.map(\.id), "Se perdió la identidad de las láminas")
        try rejects({ try RevisionRules.append(r1, to: &set, positionalMatchConfirmed: true) }, "Se duplicó el mismo archivo")
        var partial = r1; partial.sheets.removeLast()
        try rejects({ try RevisionRules.append(partial, to: &set, positionalMatchConfirmed: true) }, "Se aceptó un paquete parcial por posición")
        print("PASS · confirmación, identidad, historial inmutable y rechazo de duplicados/parciales")

        let mark = Markup(id: UUID(), revisionID: r0.id, sheetID: sheets[0].id, pageIndex: 0,
                          rect: PageRect(x: 665, y: 345, width: 80, height: 130), text: "Verificar el nuevo tabique", createdAt: date, kind: "rectangle")
        var workspace = Workspace()
        workspace.sets = [set]; workspace.activeSetID = set.id; workspace.activeRevisionID = r1.id; workspace.activePage = 2
        workspace.markups = [mark]; workspace.bookmarks = [Bookmark(revisionID: r0.id, pageIndex: 0)]
        workspace.savedViews = [SavedView(revisionID: r1.id, pageIndex: 2, scale: 1.3, centerX: 480, centerY: 350)]
        try store.save(workspace)
        let restored = try store.load()
        try require(restored == workspace, "No se recuperó todo el contexto persistido")
        try require(restored.markups[0].revisionID == r0.id, "Una marca migró a otra revisión")
        print("PASS · reinicio recupera revisión, página, cámara, favoritos y marcas de origen")

        var invalid = workspace
        invalid.markups[0] = Markup(id: mark.id, revisionID: r1.id, sheetID: UUID(), pageIndex: 0, rect: mark.rect, text: "inválida", createdAt: date, kind: "rectangle")
        let before = try Data(contentsOf: store.manifest)
        try rejects({ try store.save(invalid) }, "Se guardó una referencia de lámina inválida")
        try require(try Data(contentsOf: store.manifest) == before, "Una escritura inválida dañó el índice")
        invalid = workspace; invalid.schemaVersion = 99
        try rejects({ try store.save(invalid) }, "Se aceptó un esquema desconocido")
        invalid = workspace; invalid.savedViews[0].scale = -.infinity
        try rejects({ try store.save(invalid) }, "Se aceptó una cámara no finita")
        print("PASS · escrituras inválidas conservan el índice confirmado")

        // Simulate a process stopping after asset commit, before manifest commit.
        let orphan = try store.stage(source); _ = try store.commitAsset(orphan.url, hash: orphan.hash)
        try require(try store.load() == restored, "Una importación sin commit modificó el índice")
        try store.save(workspace)
        let previous = try LibraryStore.decoder.decode(Workspace.self, from: Data(contentsOf: store.root.appendingPathComponent("workspace.previous.json")))
        try require(previous == restored, "No existe una copia recuperable del índice previo")
        print("PASS · importación interrumpida y respaldo del último índice")

        guard let pdf = PDFDocument(url: asset) else { throw PilotError.message("Fixture PDF inválido") }
        PDFCanvas.apply(mark, to: pdf)
        let note = Markup(id: UUID(), revisionID: r0.id, sheetID: sheets[1].id, pageIndex: 1,
                          rect: PageRect(x: 200, y: 230, width: 180, height: 45), text: "Nota de prueba", createdAt: date, kind: "note")
        PDFCanvas.apply(note, to: pdf)
        let exported = root.appendingPathComponent("export.pdf")
        try require(pdf.write(to: exported), "No se exportó el PDF")
        guard let reopened = PDFDocument(url: exported), let independent = CGPDFDocument(exported as CFURL) else { throw PilotError.message("No se reabrió la exportación") }
        try require(reopened.pageCount == 6 && independent.numberOfPages == 6, "Cambió el número de páginas")
        for i in 0..<6 {
            try require(independent.page(at: i + 1)?.getBoxRect(.mediaBox) == pdf.page(at: i)?.bounds(for: .mediaBox), "Cambió el tamaño de papel")
        }
        try require(reopened.page(at: 0)?.annotations.contains(where: { $0.contents == mark.text }) == true, "Falta la marca en la salida")
        try require(reopened.page(at: 1)?.annotations.contains(where: { $0.contents == note.text }) == true, "Falta la nota en la salida")
        try require(reopened.page(at: 0)?.string?.contains("A-101") == true, "Se perdió el texto vectorial")
        try require(try LibraryStore.hash(asset) == sourceHash, "La anotación cambió el original almacenado")
        print("PASS · PDF exportado reabre con páginas, papel, texto y marcas; original intacto")

        // Non-zero crop origin and rotated source exercise immutable page geometry.
        if let page = pdf.page(at: 2) { page.setBounds(CGRect(x: 35, y: 40, width: 1000, height: 700), for: .cropBox); page.rotation = 90 }
        let rotated = root.appendingPathComponent("rotated.pdf"); try require(pdf.write(to: rotated), "Falló salida rotada")
        guard let rotatedDoc = PDFDocument(url: rotated), let page = rotatedDoc.page(at: 2) else { throw PilotError.message("No reabre página rotada") }
        try require(page.rotation == 90 && page.bounds(for: .cropBox).origin == CGPoint(x: 35, y: 40), "Se perdió CropBox o rotación")
        print("PASS · CropBox no nulo y rotación preservados")

        let corrupt = store.root.appendingPathComponent("workspace.json")
        try Data("{incompleto".utf8).write(to: corrupt, options: .atomic)
        try rejects({ _ = try store.load() }, "Se aceptó un índice incompleto")
        try require(try String(contentsOf: corrupt) == "{incompleto", "El índice corrupto se sobrescribió al leer")
        print("PASS · lectura de índice corrupto conserva evidencia y falla explícitamente")
    }

    static func benchmark(input: URL, output: URL) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var loadTimes: [Double] = [], renderTimes: [Double] = []
        let width = 1440, height = 1018
        guard let original = PDFDocument(url: input), original.pageCount > 0 else { throw PilotError.message("PDF no válido para benchmark") }
        for sample in 0..<30 {
            try autoreleasepool {
                let start = CFAbsoluteTimeGetCurrent()
                guard let doc = PDFDocument(url: input), let page = doc.page(at: sample % doc.pageCount) else { throw PilotError.message("No se abrió una página del benchmark") }
                loadTimes.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw PilotError.message("No se creó el raster de prueba") }
                context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                let bounds = page.bounds(for: .mediaBox)
                let renderStart = CFAbsoluteTimeGetCurrent()
                let scale = min(CGFloat(width) / bounds.width, CGFloat(height) / bounds.height)
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -bounds.minX, y: -bounds.minY)
                page.draw(with: .mediaBox, to: context)
                renderTimes.append((CFAbsoluteTimeGetCurrent() - renderStart) * 1000)
                if sample < min(6, original.pageCount), let image = context.makeImage() {
                    let file = output.appendingPathComponent("page-\(sample + 1).png")
                    guard let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else { throw PilotError.message("No se creó la imagen de inspección") }
                    CGImageDestinationAddImage(destination, image, nil)
                    try require(CGImageDestinationFinalize(destination), "No se escribió la imagen")
                }
            }
        }
        func summary(_ values: [Double]) -> [String: Any] {
            let sorted = values.sorted()
            return ["samples_ms": values, "p50_ms": sorted[Int(ceil(Double(sorted.count) * 0.5)) - 1],
                    "p95_ms": sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1], "max_ms": sorted.last ?? 0]
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: input.path)
        let result: [String: Any] = [
            "schema_version": 1, "app_version": Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "development", "engine": "Apple PDFKit / Quartz", "input_sha256": try LibraryStore.hash(input),
            "page_count": original.pageCount, "input_bytes": attributes[.size] ?? 0,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "cpu_count": ProcessInfo.processInfo.processorCount, "physical_memory_bytes": ProcessInfo.processInfo.physicalMemory,
            "generated_at": ISO8601DateFormatter().string(from: Date()), "raster_width_px": width, "raster_height_px": height,
            "conditions": "30 sequential samples, page cycling, uncontrolled OS file cache. Offscreen load and raster only. Not first useful frame, UI FPS, pan latency, cold-disk access, or a competitor benchmark.",
            "document_and_page_load": summary(loadTimes), "page_raster": summary(renderTimes)
        ]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("metrics.json"), options: .atomic)
        print("Benchmark: \(output.path)")
        print("Carga p95: \(summary(loadTimes)["p95_ms"]!) ms; raster p95: \(summary(renderTimes)["p95_ms"]!) ms")
    }
}
