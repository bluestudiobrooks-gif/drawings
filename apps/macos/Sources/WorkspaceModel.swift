import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

final class WorkspaceModel: ObservableObject {
    @Published var workspace: Workspace
    @Published var document: PDFDocument?
    @Published var comparisonDocument: PDFDocument?
    @Published var comparisonRevisionID: UUID?
    @Published var comparing = false
    @Published var search = ""
    @Published var tool = CanvasTool.navigate
    @Published var section = "Revisión"
    @Published var busy = false
    @Published var canCancelImport = false
    @Published var status = "Listo para abrir planos"
    @Published var errorMessage: String?
    @Published var preparationMS: Double?
    @Published var commandID = 0
    @Published var command = ""
    @Published var showFavorites = false
    @Published var inspectorVisible = true
    @Published var presentationMode = false
    @Published var diagnosticsVisible = false
    let store: LibraryStore
    let ruler = PDFRulerController()
    let worker = DispatchQueue(label: "studio.drawings.pdf", qos: .userInitiated)
    let indexer = DispatchQueue(label: "studio.drawings.index", qos: .utility)
    let writer = DispatchQueue(label: "studio.drawings.persistence", qos: .userInitiated)
    private var documents: [UUID: PDFDocument] = [:]
    private var access: [UUID] = []
    private var openGeneration = UUID()
    private var saveWork: DispatchWorkItem?
    private var saveGeneration = 0
    private var storageUnavailable = false
    private var importCancellation: ImportCancellation?

    var activeSet: DrawingSet? { workspace.sets.first { $0.id == workspace.activeSetID } }
    var revision: DrawingRevision? { activeSet?.revisions.first { $0.id == workspace.activeRevisionID } }
    var pageIndex: Int { workspace.activePage }
    var currentSheet: Sheet? { revision?.sheets.first { $0.index == pageIndex } }
    var currentMarks: [Markup] { workspace.markups.filter { $0.revisionID == revision?.id } }
    var pageMarks: [Markup] { currentMarks.filter { $0.pageIndex == pageIndex } }
    var visibleSheets: [Sheet] {
        (revision?.sheets ?? []).filter { sheet in
            let matches = search.isEmpty || "\(sheet.title) \(sheet.searchText) \(sheet.index + 1)".localizedCaseInsensitiveContains(search)
            return matches && (!showFavorites || isFavorite(sheet.index))
        }
    }
    var comparisonRevision: DrawingRevision? { activeSet?.revisions.first { $0.id == comparisonRevisionID } }
    var savedView: SavedView? { workspace.savedViews.first { $0.revisionID == revision?.id && $0.pageIndex == pageIndex } }

    init(root: URL) throws {
        store = try LibraryStore(root: root)
        do { workspace = try store.load() }
        catch { workspace = Workspace(); storageUnavailable = true; errorMessage = error.localizedDescription }
        if let revision { openRevision(revision) }
        ruler.onCalibration = { [weak self] m in self?.calibrate(m) }
    }

    // MARK: Ruler scale

    func sheetScale(_ pageIndex: Int) -> SheetScale? {
        guard let revision else { return nil }
        return ruler.scale(revision: revision.id, page: pageIndex, calibrations: workspace.calibrations, text: self.pageText(pageIndex))
    }
    func scaleReading(_ pageIndex: Int) -> ScaleReading? {
        guard let revision else { return nil }
        return ruler.reading(revision: revision.id, page: pageIndex, text: self.pageText(pageIndex))
    }
    private func pageText(_ index: Int) -> String {
        if let text = revision?.sheets.first(where: { $0.index == index })?.searchText, !text.isEmpty { return text }
        return document?.page(at: index)?.string ?? ""
    }

    // A known dimension measured on the sheet fixes its scale for this revision.
    private func calibrate(_ m: PDFMeasurement) {
        guard let revision, revision.id == m.revisionID, m.points > 0.5 else { return }
        let alert = NSAlert()
        alert.messageText = "Calibrar la escala de la lámina \(m.pageIndex + 1)"
        alert.informativeText = String(format: "Mediste %.2f mm sobre el papel. Escribe la medida real de esa cota en milímetros (por ejemplo, una cota acotada del plano).", m.points * 25.4 / 72)
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        input.placeholderString = "Medida real en mm"
        alert.accessoryView = input
        alert.addButton(withTitle: "Calibrar"); alert.addButton(withTitle: "Cancelar")
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let real = Double(input.stringValue.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)), real.isFinite, real > 0 else {
            errorMessage = "Escribe la medida real como número en milímetros."; return
        }
        let denominator = real / (m.points * 25.4 / 72)
        workspace.calibrations.removeAll { $0.revisionID == m.revisionID && $0.pageIndex == m.pageIndex }
        workspace.calibrations.append(SheetCalibration(revisionID: m.revisionID, pageIndex: m.pageIndex, denominator: denominator,
                                                       referenceMM: real, measuredPoints: m.points, createdAt: Date()))
        persist()
        if let label = scaleReading(m.pageIndex)?.single, abs(denominator / label - 1) > 0.005 {
            errorMessage = String(format: "La lámina dice 1:%g, pero la cota indica 1:%.2f (%.1f %% de diferencia). Se usará la calibración; revisa el rótulo o la cota antes de medir.", label, denominator, (denominator / label - 1) * 100)
        }
    }
    func removeCalibration(_ pageIndex: Int) {
        guard let revision else { return }
        workspace.calibrations.removeAll { $0.revisionID == revision.id && $0.pageIndex == pageIndex }
        persist()
    }

    func choosePDF(asRevision: Bool = false) {
        guard !busy, !storageUnavailable else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = asRevision ? "El piloto relaciona las láminas por posición, con confirmación. Conserva el original anterior." : "El PDF se copiará a tu biblioteca local. El original no se modifica."
        if panel.runModal() == .OK, let url = panel.url { importPDF(url, asRevision: asRevision) }
    }

    func loadDemo(revised: Bool = false) {
        guard let url = Bundle.main.url(forResource: revised ? "demo-r1" : "demo-r0", withExtension: "pdf") else {
            errorMessage = "Faltan los planos de demostración. Ejecuta de nuevo la compilación."
            return
        }
        importPDF(url, asRevision: revised, demo: true)
    }

    func importPDF(_ source: URL, asRevision: Bool, demo: Bool = false) {
        guard !busy, !storageUnavailable else { return }
        let setID = asRevision ? activeSet?.id : nil
        if asRevision && setID == nil { return }
        let existing = activeSet
        let cancellation = ImportCancellation()
        importCancellation = cancellation; canCancelImport = true
        busy = true; status = "Copiando y verificando el PDF…"
        let started = CFAbsoluteTimeGetCurrent()
        worker.async { [weak self] in
            guard let self else { return }
            var staged: URL?
            do {
                let snapshot = try self.store.stage(source, cancellation: cancellation); staged = snapshot.url
                try cancellation.check()
                guard let pdf = PDFDocument(url: snapshot.url), !pdf.isLocked, pdf.pageCount > 0 else {
                    throw PilotError.message("No se pudo abrir el PDF. Comprueba que no esté dañado ni protegido con contraseña.")
                }
                guard pdf.pageCount <= 5000 else { throw PilotError.message("Este piloto admite hasta 5.000 páginas por archivo. No se importó el paquete.") }
                if asRevision, existing?.revisions.last?.sheets.count != pdf.pageCount {
                    throw PilotError.message("El número de láminas no coincide. Este piloto no empareja paquetes parciales; ábrelo como otro paquete.")
                }
                let sheets = (0..<pdf.pageCount).map { Sheet(id: UUID(), index: $0, title: String(format: "Lámina %03d", $0 + 1), searchText: "") }
                try cancellation.check()
                let number = asRevision ? (existing?.revisions.map(\.number).max() ?? 0) + 1 : 0
                let imported = DrawingRevision(id: UUID(), assetHash: snapshot.hash, sourceName: source.lastPathComponent, receivedAt: Date(), number: number, sheets: sheets)
                // The move commits immutable bytes only. No manifest references them yet.
                let finalURL = try self.store.commitAsset(snapshot.url, hash: snapshot.hash); staged = nil
                let loadMS = (CFAbsoluteTimeGetCurrent() - started) * 1000
                DispatchQueue.main.async {
                    self.busy = false; self.canCancelImport = false; self.importCancellation = nil
                    if cancellation.isCancelled { self.status = "Importación cancelada; no se cambió el historial"; return }
                    if asRevision {
                        let alert = NSAlert()
                        alert.messageText = "Confirmar correspondencia de láminas"
                        alert.informativeText = "Se relacionarán \(sheets.count) láminas por su posición: página 1 con página 1, etc. Comprueba que el orden es el mismo. El piloto no detecta reordenamientos. La revisión anterior se conserva."
                        alert.addButton(withTitle: "Confirmar y registrar")
                        alert.addButton(withTitle: "Cancelar")
                        guard alert.runModal() == .alertFirstButtonReturn else { self.status = "Importación cancelada; no se cambió el historial"; return }
                    }
                    do {
                        if let setID, let index = self.workspace.sets.firstIndex(where: { $0.id == setID }) {
                            try RevisionRules.append(imported, to: &self.workspace.sets[index], positionalMatchConfirmed: true)
                            self.workspace.activeSetID = setID
                        } else {
                            let set = DrawingSet(id: UUID(), title: demo ? "Casa del patio" : source.deletingPathExtension().lastPathComponent, isDemo: demo, revisions: [imported])
                            self.workspace.sets.append(set)
                            self.workspace.activeSetID = set.id
                        }
                        self.workspace.activeRevisionID = imported.id
                        self.workspace.activePage = min(self.workspace.activePage, sheets.count - 1)
                        self.document = pdf
                        self.cache(pdf, id: imported.id)
                        self.preparationMS = loadMS
                        self.comparing = false; self.comparisonDocument = nil
                        self.status = "PDF disponible · preparando índice de búsqueda"
                        self.persist()
                        self.indexPages(revisionID: imported.id, url: finalURL)
                    } catch { self.errorMessage = error.localizedDescription }
                }
            } catch {
                if let staged { try? FileManager.default.removeItem(at: staged) }
                DispatchQueue.main.async {
                    self.busy = false; self.canCancelImport = false; self.importCancellation = nil
                    self.status = cancellation.isCancelled ? "Importación cancelada; no se cambió el historial" : "No se importó el PDF"
                    if !cancellation.isCancelled { self.errorMessage = error.localizedDescription }
                }
            }
        }
    }
    func cancelImport() { importCancellation?.cancel(); canCancelImport = false; status = "Cancelando importación…" }

    private func indexPages(revisionID: UUID, url: URL) {
        indexer.async { [weak self] in
            // A separate PDFDocument avoids sharing PDFKit mutable state between queues.
            guard let self, let indexed = PDFDocument(url: url) else { return }
            for start in stride(from: 0, to: indexed.pageCount, by: 12) {
                let batch: [(Int, String, String)] = autoreleasepool {
                    (start..<min(start + 12, indexed.pageCount)).map { index in
                        let text = String((indexed.page(at: index)?.string ?? "").prefix(40_000))
                        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        let title = lines.first(where: { $0.range(of: "^[A-Z]{1,3}[-.]?[0-9]{2,4}.*", options: .regularExpression) != nil }) ?? String(format: "Lámina %03d", index + 1)
                        return (index, String(title.prefix(80)), text)
                    }
                }
                DispatchQueue.main.async {
                    guard let setIndex = self.workspace.sets.firstIndex(where: { $0.revisions.contains { $0.id == revisionID } }),
                          let revisionIndex = self.workspace.sets[setIndex].revisions.firstIndex(where: { $0.id == revisionID }) else { return }
                    for (index, title, text) in batch {
                        self.workspace.sets[setIndex].revisions[revisionIndex].sheets[index].title = title
                        self.workspace.sets[setIndex].revisions[revisionIndex].sheets[index].searchText = text
                    }
                    if start + 12 >= indexed.pageCount { self.persist() }
                }
            }
        }
    }

    func selectSet(_ id: UUID) {
        guard let set = workspace.sets.first(where: { $0.id == id }), let revision = set.revisions.last else { return }
        workspace.activeSetID = id; workspace.activePage = 0; search = ""
        selectRevision(revision.id)
    }

    func selectRevision(_ id: UUID) {
        guard let revision = activeSet?.revisions.first(where: { $0.id == id }) else { return }
        workspace.activeRevisionID = id
        workspace.activePage = min(workspace.activePage, revision.sheets.count - 1)
        comparing = false; comparisonDocument = nil
        openRevision(revision); persistSoon()
    }

    private func openRevision(_ revision: DrawingRevision) {
        openGeneration = UUID()
        if let cached = documents[revision.id] { document = cached; touch(revision.id); return }
        let generation = openGeneration
        document = nil; busy = true; status = "Abriendo revisión…"
        let started = CFAbsoluteTimeGetCurrent()
        worker.async { [weak self] in
            guard let self else { return }
            let pdf = PDFDocument(url: self.store.assetURL(revision.assetHash))
            DispatchQueue.main.async {
                guard self.openGeneration == generation else { return }
                self.busy = false
                guard let pdf, !pdf.isLocked, pdf.pageCount == revision.sheets.count else { self.errorMessage = "No se pudo abrir la revisión almacenada."; return }
                self.document = pdf; self.cache(pdf, id: revision.id)
                self.preparationMS = (CFAbsoluteTimeGetCurrent() - started) * 1000
                self.status = "Original local disponible"
            }
        }
    }

    private func touch(_ id: UUID) { access.removeAll { $0 == id }; access.append(id) }
    private func cache(_ pdf: PDFDocument, id: UUID) {
        documents[id] = pdf; touch(id)
        while access.count > 3 { let old = access.removeFirst(); documents.removeValue(forKey: old) }
    }

    func go(_ index: Int) {
        guard let revision, revision.sheets.indices.contains(index), index != workspace.activePage else { return }
        workspace.activePage = index; persistSoon()
    }
    func step(_ delta: Int) { go(pageIndex + delta) }
    func zoom(_ action: String) { command = action; commandID += 1 }

    func isFavorite(_ index: Int) -> Bool { workspace.bookmarks.contains { $0.revisionID == revision?.id && $0.pageIndex == index } }
    func toggleFavorite() {
        guard let revision else { return }
        let bookmark = Bookmark(revisionID: revision.id, pageIndex: pageIndex)
        if let index = workspace.bookmarks.firstIndex(of: bookmark) { workspace.bookmarks.remove(at: index) }
        else { workspace.bookmarks.append(bookmark) }
        persist()
    }

    func addRegion(pageIndex: Int, rect: CGRect, tool: CanvasTool) {
        guard let revision, revision.sheets.indices.contains(pageIndex) else { return }
        let alert = NSAlert()
        alert.messageText = tool == .note ? "Añadir nota" : "Describir la observación"
        alert.informativeText = "La marca quedará vinculada a \(revision.label), lámina \(pageIndex + 1)."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 48))
        input.placeholderString = "Escribe una observación…"
        input.lineBreakMode = .byWordWrapping
        alert.accessoryView = input
        alert.addButton(withTitle: "Guardar marca"); alert.addButton(withTitle: "Cancelar")
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let mark = Markup(id: UUID(), revisionID: revision.id, sheetID: revision.sheets[pageIndex].id, pageIndex: pageIndex,
                          rect: PageRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height),
                          text: text.isEmpty ? "Observación" : text, createdAt: Date(), kind: tool == .note ? "note" : "rectangle")
        workspace.markups.append(mark); self.tool = .navigate; persist()
    }

    func deleteMarkup(_ id: UUID) { workspace.markups.removeAll { $0.id == id }; persist() }
    func captureCamera(_ view: SavedView) {
        guard revision?.id == view.revisionID, pageIndex == view.pageIndex else { return }
        if let index = workspace.savedViews.firstIndex(where: { $0.revisionID == view.revisionID && $0.pageIndex == view.pageIndex }) {
            if workspace.savedViews[index] == view { return }; workspace.savedViews[index] = view
        } else { workspace.savedViews.append(view) }
        persistSoon()
    }

    func toggleComparison() {
        if comparing { comparing = false; comparisonDocument = nil; return }
        guard let revision, let previous = activeSet?.revisions.last(where: { $0.id != revision.id }) else {
            errorMessage = "Importa otra revisión del paquete para compararla. En la demostración puedes cargar la revisión R01 desde el panel de contexto."
            return
        }
        loadComparison(previous.id)
    }
    func loadComparison(_ id: UUID) {
        guard let previous = activeSet?.revisions.first(where: { $0.id == id }), id != revision?.id else { return }
        comparisonRevisionID = id; comparing = true
        if let cached = documents[id] { comparisonDocument = cached; return }
        comparisonDocument = nil
        worker.async { [weak self] in
            guard let self else { return }
            let pdf = PDFDocument(url: self.store.assetURL(previous.assetHash))
            DispatchQueue.main.async {
                guard self.comparing, self.comparisonRevisionID == id else { return }
                guard let pdf else { self.errorMessage = "No se pudo cargar la comparación."; self.comparing = false; return }
                self.comparisonDocument = pdf; self.cache(pdf, id: id)
            }
        }
    }

    func exportPDF() {
        guard let revision else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(activeSet?.title ?? "Drawings")-\(revision.label)-marcas.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let protectedRoot = store.root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard !url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(protectedRoot) else {
            errorMessage = "Exporta fuera de la carpeta de biblioteca para conservar sus originales y su índice."
            return
        }
        let marks = currentMarks
        busy = true; status = "Exportando copia con marcas…"
        worker.async { [weak self] in
            guard let self else { return }
            do {
                guard let copy = PDFDocument(url: self.store.assetURL(revision.assetHash)) else { throw PilotError.message("No se pudo abrir el original.") }
                for mark in marks { PDFCanvas.apply(mark, to: copy) }
                let temporary = url.deletingLastPathComponent().appendingPathComponent(".drawings-export-\(UUID().uuidString).pdf")
                defer { try? FileManager.default.removeItem(at: temporary) }
                guard copy.write(to: temporary), let reopened = PDFDocument(url: temporary), reopened.pageCount == revision.sheets.count else {
                    throw PilotError.message("La salida no superó la verificación de páginas.")
                }
                for i in 0..<copy.pageCount {
                    guard copy.page(at: i)?.bounds(for: .mediaBox) == reopened.page(at: i)?.bounds(for: .mediaBox) else { throw PilotError.message("La salida cambió el tamaño de una página.") }
                }
                if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary) }
                else { try FileManager.default.moveItem(at: temporary, to: url) }
                DispatchQueue.main.async { self.busy = false; self.status = "Copia exportada · páginas y tamaños verificados" }
            } catch { DispatchQueue.main.async { self.busy = false; self.errorMessage = error.localizedDescription } }
        }
    }

    func printPDF() {
        guard let document else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .automatic; info.verticalPagination = .automatic
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: true) else { return }
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
    }

    func persistSoon() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persist() }
        saveWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
    func persist() {
        guard !storageUnavailable else { return }
        saveWork?.cancel(); saveGeneration += 1
        let generation = saveGeneration
        let snapshot = workspace
        status = "Guardando en este equipo…"
        writer.async { [weak self] in
            guard let self else { return }
            do {
                try self.store.save(snapshot)
                DispatchQueue.main.async { if self.saveGeneration == generation { self.status = "Guardado local · sin conexión requerida" } }
            } catch { DispatchQueue.main.async { self.status = "Cambios sin guardar"; self.errorMessage = error.localizedDescription } }
        }
    }
    func flush() -> Bool {
        saveWork?.cancel()
        guard !storageUnavailable else { return true }
        let snapshot = workspace
        return writer.sync {
            do { try store.save(snapshot); return true }
            catch { errorMessage = error.localizedDescription; return false }
        }
    }
}
