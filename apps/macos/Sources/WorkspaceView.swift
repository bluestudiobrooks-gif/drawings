import SwiftUI
import PDFKit
import AppKit

enum Palette {
    static let base = Color(red: 0.060, green: 0.073, blue: 0.083)
    static let panel = Color(red: 0.086, green: 0.100, blue: 0.111)
    static let raised = Color(red: 0.125, green: 0.145, blue: 0.155)
    static let line = Color.white.opacity(0.085)
    static let muted = Color(red: 0.57, green: 0.62, blue: 0.64)
    static let accent = Color(red: 0.78, green: 0.93, blue: 0.40)
}

struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var catalog: AreaCatalog
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.line)
            HStack(spacing: 0) {
                if model.section == "Revisión" && !model.presentationMode {
                    sidebar.frame(width: 254)
                    Divider().overlay(Palette.line)
                }
                if model.section == "Revisión" {
                    VStack(spacing: 0) { documentBar; tools; canvas; statusBar }
                    if model.inspectorVisible && !model.presentationMode { Divider().overlay(Palette.line); inspector.frame(width: 272) }
                } else if model.section == "Modelos" { ModelsSpace(model: model, catalog: catalog) }
                else { roadmapSpace }
            }
        }
        .background(Palette.base)
        .foregroundStyle(Color.white.opacity(0.91))
        .frame(minWidth: 1080, minHeight: 700)
        .alert("Drawings", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("Entendido", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
        .onAppear { if model.workspace.sets.isEmpty && model.errorMessage == nil { model.loadDemo() } }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up").font(.system(size: 23, weight: .medium)).foregroundStyle(Palette.accent)
            Text("drawings").font(.system(size: 24, weight: .semibold, design: .rounded)).tracking(-0.8)
            Text("PREVIEW").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.5)
                .foregroundStyle(Palette.muted).padding(.horizontal, 8).padding(.vertical, 5).overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.line))
            Spacer().frame(width: 24)
            ForEach([("Revisión", "square.on.square"), ("Modelos", "cube.transparent"), ("RFI Arena", "bubble.left.and.bubble.right")], id: \.0) { name, symbol in
                Button { model.section = name } label: {
                    Label(name, systemImage: symbol).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.section == name ? Palette.accent : Palette.muted)
                        .padding(.horizontal, 13).padding(.vertical, 9)
                        .background(model.section == name ? Palette.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain)
            }
            Spacer()
            iconButton(model.presentationMode ? "rectangle.compress.vertical" : "rectangle.expand.vertical", "Modo presentación") { model.presentationMode.toggle() }
            HStack(spacing: 6) { Circle().fill(Palette.accent).frame(width: 5, height: 5); Text("LOCAL").tracking(1.3) }
                .font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(Palette.muted)
            Button { model.choosePDF() } label: {
                Label("Abrir PDF", systemImage: "plus").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.base).padding(.horizontal, 15).padding(.vertical, 9)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain).disabled(model.busy).help("Abrir un PDF local · ⌘O")
        }.padding(.horizontal, 22).frame(height: 70).background(Palette.base)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { eyebrow("BIBLIOTECA"); Spacer(); Text("\(model.workspace.sets.count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted) }
                .padding(.horizontal, 19).padding(.top, 23)
            Menu {
                ForEach(model.workspace.sets) { set in Button(set.title) { model.selectSet(set.id) } }
                Divider()
                Button("Cargar demostración Casa del patio") { model.loadDemo() }
                Button("Abrir otro paquete…") { model.choosePDF() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder").foregroundStyle(Palette.accent)
                    Text(model.activeSet?.title ?? "Sin proyecto").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(); Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(Palette.muted)
                }.padding(12).background(Palette.raised, in: RoundedRectangle(cornerRadius: 7))
            }.menuStyle(.borderlessButton).padding(.horizontal, 15).padding(.top, 13)
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField("Buscar lámina o texto…", text: $model.search).textFieldStyle(.plain).font(.system(size: 12))
            }.padding(10).background(Palette.base, in: RoundedRectangle(cornerRadius: 6)).padding(.horizontal, 15).padding(.top, 16)
            HStack(spacing: 0) {
                filterButton("Láminas", selected: !model.showFavorites) { model.showFavorites = false }
                filterButton("Favoritos", selected: model.showFavorites) { model.showFavorites = true }
                Spacer()
                Text("\(model.visibleSheets.count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
            }.padding(.horizontal, 15).padding(.top, 16).padding(.bottom, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(model.visibleSheets) { sheet in
                            // Row identity includes the revision: sheet numbers repeat across projects.
                            Button { model.go(sheet.index); model.section = "Revisión" } label: { sheetRow(sheet) }
                                .buttonStyle(.plain).id(rowID(sheet.index))
                        }
                        if model.visibleSheets.isEmpty { Text("No hay láminas para este filtro").font(.system(size: 12)).foregroundStyle(Palette.muted).padding(25) }
                    }.padding(.horizontal, 10).padding(.bottom, 15)
                }.onChange(of: model.pageIndex) { _, index in withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(rowID(index), anchor: .center) } }
            }
            Divider().overlay(Palette.line)
            VStack(alignment: .leading, spacing: 7) {
                Label("Biblioteca privada en este equipo", systemImage: "externaldrive").font(.system(size: 10, weight: .medium))
                Text("Originales conservados. Las marcas se guardan por revisión.").font(.system(size: 10)).foregroundStyle(Palette.muted).lineSpacing(3)
            }.padding(18)
        }.background(Palette.panel)
    }

    private func rowID(_ index: Int) -> String { "\(model.revision?.id.uuidString ?? "")#\(index)" }

    private func filterButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(selected ? Palette.accent : Palette.muted).padding(.vertical, 7).padding(.horizontal, 9) }.buttonStyle(.plain)
    }

    private func sheetRow(_ sheet: Sheet) -> some View {
        let selected = model.pageIndex == sheet.index
        return HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).stroke(selected ? Palette.accent.opacity(0.5) : Palette.line, lineWidth: 1).frame(width: 37, height: 44)
                VStack(spacing: 4) {
                    Image(systemName: "square.split.2x2").font(.system(size: 15, weight: .ultraLight))
                    Text(String(format: "%02d", sheet.index + 1)).font(.system(size: 8, design: .monospaced))
                }.foregroundStyle(selected ? Palette.accent : Palette.muted)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(sheet.title).font(.system(size: 11, weight: selected ? .semibold : .medium)).lineLimit(2)
                Text("Lámina \(sheet.index + 1)  ·  \(model.revision?.label ?? "")").font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            if model.isFavorite(sheet.index) { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Palette.accent) }
            if selected { RoundedRectangle(cornerRadius: 2).fill(Palette.accent).frame(width: 3, height: 24) }
        }.padding(.horizontal, 9).padding(.vertical, 10)
            .background(selected ? Palette.accent.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }

    private var documentBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.richtext").foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.currentSheet?.title ?? "Tu espacio de revisión").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(model.revision?.sourceName ?? "Abre un paquete de planos para comenzar").font(.system(size: 10)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer()
            if let revision = model.revision {
                Menu {
                    ForEach(model.activeSet?.revisions ?? []) { item in
                        Button("\(item.label) · \(item.sourceName)") { model.selectRevision(item.id) }
                    }
                } label: {
                    HStack(spacing: 7) { Circle().fill(Palette.accent).frame(width: 5, height: 5); Text("RECIBIDA · \(revision.label)").font(.system(size: 9, weight: .semibold, design: .monospaced)); Image(systemName: "chevron.down").font(.system(size: 8)) }
                        .foregroundStyle(Palette.accent).padding(9).overlay(RoundedRectangle(cornerRadius: 5).stroke(Palette.accent.opacity(0.2)))
                }.menuStyle(.borderlessButton).fixedSize()
            }
            iconButton("sidebar.right", "Mostrar u ocultar contexto") { model.inspectorVisible.toggle() }
        }.padding(.horizontal, 20).frame(height: 67).background(Palette.panel)
    }

    private var tools: some View {
        HStack(spacing: 4) {
            ForEach(CanvasTool.allCases, id: \.self) { tool in
                Button { model.tool = tool } label: {
                    Image(systemName: tool.symbol).font(.system(size: 14)).frame(width: 34, height: 30)
                        .foregroundStyle(model.tool == tool ? Palette.accent : Palette.muted)
                        .background(model.tool == tool ? Palette.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 4))
                }.buttonStyle(.plain).help(tool.title).accessibilityLabel(tool.title)
            }
            Rectangle().fill(Palette.line).frame(width: 1, height: 19).padding(.horizontal, 9)
            iconButton("minus.magnifyingglass", "Alejar") { model.zoom("out") }
            iconButton("plus.magnifyingglass", "Acercar") { model.zoom("in") }
            iconButton("arrow.up.left.and.arrow.down.right", "Ajustar lámina") { model.zoom("fit") }
            if model.tool == .measure && model.revision != nil {
                Rectangle().fill(Palette.line).frame(width: 1, height: 19).padding(.horizontal, 9)
                RulerBar(model: model, ruler: model.ruler)
            }
            Spacer()
            Button { model.toggleComparison() } label: {
                Label("Comparar", systemImage: "rectangle.split.2x1").font(.system(size: 11)).foregroundStyle(model.comparing ? Palette.accent : Palette.muted).padding(.horizontal, 9)
            }.buttonStyle(.plain).disabled(model.revision == nil).help("Comparar revisiones lado a lado")
            iconButton(model.isFavorite(model.pageIndex) ? "star.fill" : "star", "Guardar en favoritos") { model.toggleFavorite() }
            iconButton("square.and.arrow.up", "Exportar PDF con marcas") { model.exportPDF() }
            iconButton("printer", "Imprimir con diálogo del sistema") { model.printPDF() }
        }.padding(.horizontal, 12).frame(height: 46).background(Palette.base)
    }

    private var canvas: some View {
        ZStack {
            Color(red: 0.10, green: 0.12, blue: 0.14)
            if let document = model.document, let revision = model.revision {
                HStack(spacing: 1) {
                    if model.comparing, let comparison = model.comparisonDocument, let previous = model.comparisonRevision {
                        VStack(spacing: 0) {
                            comparisonLabel("\(previous.label) · referencia", color: Palette.muted)
                            pdfView(comparison, revision: previous, editable: false)
                        }
                    }
                    VStack(spacing: 0) {
                        if model.comparing { comparisonLabel("\(revision.label) · revisión seleccionada", color: Palette.accent) }
                        pdfView(document, revision: revision, editable: true)
                    }
                }
            } else if !model.busy {
                VStack(spacing: 18) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 45, weight: .ultraLight)).foregroundStyle(Palette.accent)
                    Text("Un plano. Todo su contexto.").font(.system(size: 26, weight: .medium))
                    Text("Abre un PDF o explora el proyecto de demostración.").foregroundStyle(Palette.muted)
                    Button("Explorar demostración") { model.loadDemo() }.buttonStyle(.borderedProminent).tint(Palette.accent).foregroundStyle(Palette.base)
                }
            }
            if model.busy {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(model.status).font(.system(size: 12))
                    if model.canCancelImport { Button("Cancelar importación") { model.cancelImport() }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.accent) }
                }
                    .padding(24).background(Palette.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func pdfView(_ document: PDFDocument, revision: DrawingRevision, editable: Bool) -> some View {
        PDFCanvas(document: document, revisionID: revision.id, pageIndex: min(model.pageIndex, revision.sheets.count - 1),
                  tool: editable ? model.tool : .navigate,
                  marks: model.workspace.markups.filter { $0.revisionID == revision.id },
                  savedView: editable ? model.savedView : nil,
                  commandID: model.commandID, command: model.command,
                  onPage: { index in if editable { model.go(index) } },
                  onRegion: { index, rect, tool in if editable { model.addRegion(pageIndex: index, rect: rect, tool: tool) } },
                  onCamera: { view in if editable { DispatchQueue.main.async { model.captureCamera(view) } } },
                  ruler: editable ? model.ruler : nil,
                  scaleFor: editable ? { model.sheetScale($0) } : nil)
    }

    private func comparisonLabel(_ text: String, color: Color) -> some View {
        HStack { Text(text).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(color); Spacer() }.padding(.horizontal, 14).frame(height: 31).background(Palette.panel)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle().fill(model.status.contains("sin guardar") ? Color.orange : Palette.accent).frame(width: 4, height: 4)
            Text(model.status).font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(1)
            Spacer()
            iconButton("chevron.left", "Lámina anterior · ←") { model.step(-1) }.disabled(model.pageIndex == 0)
            Text("\(model.revision == nil ? 0 : model.pageIndex + 1) / \(model.revision?.sheets.count ?? 0)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted).frame(minWidth: 52)
            iconButton("chevron.right", "Lámina siguiente · →") { model.step(1) }.disabled(model.pageIndex + 1 >= (model.revision?.sheets.count ?? 0))
        }.padding(.horizontal, 14).frame(height: 35).background(Palette.base)
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack { eyebrow("CONTEXTO"); Spacer(); Image(systemName: "slider.horizontal.3").font(.system(size: 12)).foregroundStyle(Palette.muted) }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Cada cambio,\nen su lugar.").font(.system(size: 23, weight: .medium)).tracking(-0.7).lineSpacing(2)
                    Text("Consulta, marca y compara sin perder la revisión de origen.").font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(4)
                }
                if model.activeSet?.isDemo == true {
                    Label("PROYECTO DE DEMOSTRACIÓN", systemImage: "sparkle").font(.system(size: 8, weight: .medium, design: .monospaced)).foregroundStyle(Palette.accent)
                    Text("Planos sintéticos para explorar el piloto. No son documentación constructiva.").font(.system(size: 10)).foregroundStyle(Palette.muted).lineSpacing(3)
                }
                Divider().overlay(Palette.line)
                VStack(alignment: .leading, spacing: 12) {
                    eyebrow("LÁMINA ACTUAL")
                    infoRow("Revisión", model.revision?.label ?? "—")
                    infoRow("Estado", "Recibida · no emitida")
                    if let page = model.document?.page(at: model.pageIndex) {
                        let bounds = page.bounds(for: .mediaBox)
                        infoRow("Papel", "\(Int((bounds.width * 25.4 / 72).rounded())) × \(Int((bounds.height * 25.4 / 72).rounded())) mm")
                    }
                    infoRow("Marcas", "\(model.pageMarks.count)")
                    infoRow("Escala", model.sheetScale(model.pageIndex)?.title ?? "Sin escala única")
                }
                if model.tool == .measure || model.ruler.measurements.contains(where: { $0.revisionID == model.revision?.id }) {
                    Divider().overlay(Palette.line)
                    RulerPanel(model: model, ruler: model.ruler)
                }
                Divider().overlay(Palette.line)
                VStack(alignment: .leading, spacing: 12) {
                    HStack { eyebrow("HISTORIAL"); Spacer(); Text("\(model.activeSet?.revisions.count ?? 0)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted) }
                    ForEach((model.activeSet?.revisions ?? []).reversed()) { item in
                        Button { model.selectRevision(item.id) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Circle().fill(item.id == model.revision?.id ? Palette.accent : Palette.muted.opacity(0.4)).frame(width: 6, height: 6).padding(.top, 4)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.label).font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    Text(item.receivedAt.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 10)).foregroundStyle(Palette.muted)
                                }
                                Spacer()
                                if item.id == model.revision?.id { Text("ACTIVA").font(.system(size: 8, design: .monospaced)).foregroundStyle(Palette.accent) }
                            }
                        }.buttonStyle(.plain)
                    }
                    Button { model.choosePDF(asRevision: true) } label: {
                        Label("Importar revisión…", systemImage: "plus.circle").font(.system(size: 11)).foregroundStyle(Palette.accent)
                    }.buttonStyle(.plain).disabled(model.busy || model.revision == nil)
                    if model.activeSet?.isDemo == true && model.activeSet?.revisions.count == 1 {
                        Button("Cargar R01 de demostración") { model.loadDemo(revised: true) }.font(.system(size: 10)).buttonStyle(.plain).foregroundStyle(Palette.muted)
                    }
                    if model.comparing {
                        Text("Correspondencia por posición. Las vistas se navegan juntas por lámina; zoom y desplazamiento son independientes.").font(.system(size: 10)).foregroundStyle(Palette.muted).lineSpacing(3)
                    }
                }
                Divider().overlay(Palette.line)
                VStack(alignment: .leading, spacing: 11) {
                    eyebrow("OBSERVACIONES · \(model.pageMarks.count)")
                    if model.pageMarks.isEmpty {
                        Text("Usa Marcar zona o Nota y arrastra sobre el plano. Tus observaciones quedarán en esta revisión.").font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(4)
                    }
                    ForEach(model.pageMarks) { mark in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: mark.kind == "note" ? "text.bubble" : "rectangle.dashed").foregroundStyle(Color.orange).font(.system(size: 12))
                            Text(mark.text).font(.system(size: 11)).lineSpacing(3)
                            Spacer()
                            Button { model.deleteMarkup(mark.id) } label: { Image(systemName: "xmark").font(.system(size: 8)).foregroundStyle(Palette.muted) }.buttonStyle(.plain).help("Eliminar marca local")
                        }.padding(11).background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                if model.diagnosticsVisible, let milliseconds = model.preparationMS {
                    Divider().overlay(Palette.line)
                    VStack(alignment: .leading, spacing: 7) {
                        eyebrow("INSTRUMENTACIÓN")
                        infoRow("Preparación PDF", "\(Int(milliseconds)) ms")
                        Text("Incluye carga del documento; no mide el primer frame ni acredita superioridad de renderizado.").font(.system(size: 9)).foregroundStyle(Palette.muted).lineSpacing(3)
                    }
                }
            }.padding(21)
        }.background(Palette.panel)
    }

    private var roadmapSpace: some View {
        VStack(alignment: .leading, spacing: 25) {
            Text("DRAWINGS / RFI ARENA").font(.system(size: 10, design: .monospaced)).tracking(2).foregroundStyle(Palette.accent)
            Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 65, weight: .ultraLight)).foregroundStyle(Palette.accent)
            Text("Preguntas con contexto.").font(.system(size: 38, weight: .medium)).tracking(-1.2)
            Text("RFI Arena vinculará cada pregunta y respuesta a una lámina, una zona y una revisión exacta.").font(.system(size: 16)).foregroundStyle(Palette.muted).lineSpacing(6).frame(maxWidth: 560, alignment: .leading)
            Text("EN DESARROLLO · NO DISPONIBLE EN ESTE PILOTO").font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(1).foregroundStyle(Palette.muted).padding(.vertical, 15)
            Button("Volver a los planos") { model.section = "Revisión" }.buttonStyle(.bordered).tint(Palette.accent)
            Spacer()
        }.padding(65).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Palette.base)
    }

    private func eyebrow(_ text: String) -> some View { Text(text).font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1.5).foregroundStyle(Palette.muted) }
    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) { Text(label).foregroundStyle(Palette.muted); Spacer(); Text(value).multilineTextAlignment(.trailing) }.font(.system(size: 10))
    }
    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Palette.muted).frame(width: 29, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}
