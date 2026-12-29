import CryptoKit
import SwiftUI
import simd

struct AreaModel: Codable, Identifiable, Equatable {
    var id: String { code }
    let code: String
    let title: String
    let reference: String
    let plan: String
    let solids: String
    let assumed: Bool
}

private struct AreaManifest: Codable {
    let project: String
    let units: String
    let areas: [AreaModel]
}

struct LoadedArea {
    let area: AreaModel
    let drawing: CADDrawing
    let solids: SolidModel
    let fileName: String
}

// Read-only catalogue of the area models bundled with the app. The files are never
// written; each is hashed on load so the panel shows exactly which bytes are on screen.
final class AreaCatalog: ObservableObject {
    @Published var project = ""
    @Published var areas: [AreaModel] = []
    @Published var selectedCode: String?
    @Published var loaded: LoadedArea?
    @Published var loading = false
    @Published var error: String?
    private let queue = DispatchQueue(label: "studio.drawings.models", qos: .userInitiated)
    private var cache: [String: LoadedArea] = [:]
    private var generation = UUID()
    let root: URL?

    init() {
        let candidates = [ProcessInfo.processInfo.environment["DRAWINGS_MODELS_DIR"].map { URL(fileURLWithPath: $0) },
                          Bundle.main.resourceURL?.appendingPathComponent("Models")].compactMap { $0 }
        root = candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("areas.json").path) }
        guard let root else { error = "No se encontraron los modelos de área. Vuelve a compilar el paquete con los modelos."; return }
        do {
            let manifest = try JSONDecoder().decode(AreaManifest.self, from: Data(contentsOf: root.appendingPathComponent("areas.json")))
            guard manifest.units == "mm" else { throw PilotError.message("El catálogo de modelos no declara milímetros.") }
            project = manifest.project; areas = manifest.areas
        } catch { self.error = error.localizedDescription }
    }

    func select(_ code: String) {
        guard let area = areas.first(where: { $0.code == code }), let root else { return }
        selectedCode = code
        if let cached = cache[code] { loaded = cached; return }
        let token = UUID(); generation = token
        loading = true
        queue.async { [weak self] in
            let result = Result { () throws -> LoadedArea in
                let planURL = root.appendingPathComponent(URL(fileURLWithPath: area.plan).lastPathComponent)
                let data = try Data(contentsOf: planURL)
                let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                let drawing = try DXFReader.read(data, sha256: hash)
                let solidsURL = root.appendingPathComponent(URL(fileURLWithPath: area.solids).lastPathComponent)
                let solids = FileManager.default.fileExists(atPath: solidsURL.path) ? try SolidModel.load(Data(contentsOf: solidsURL)) : .empty
                return LoadedArea(area: area, drawing: drawing, solids: solids, fileName: planURL.lastPathComponent)
            }
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.loading = false
                switch result {
                case .success(let loaded): self.cache[code] = loaded; self.loaded = loaded
                case .failure(let failure): self.error = failure.localizedDescription
                }
            }
        }
    }
}

struct ModelsSpace: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var catalog: AreaCatalog
    @StateObject private var viewer = ModelViewerController()
    @StateObject private var scene = Model3DController()
    @State private var threeD = false

    var body: some View {
        HStack(spacing: 0) {
            if !model.presentationMode { areaList.frame(width: 254); Divider().overlay(Palette.line) }
            VStack(spacing: 0) {
                titleBar
                toolbar
                ZStack {
                    Color(red: 0.07, green: 0.085, blue: 0.095)
                    if let loaded = catalog.loaded {
                        if threeD { Model3DCanvas(model: loaded.solids, key: loaded.area.code, controller: scene); Measure3DOverlay(controller: scene) }
                        else { ModelPlanCanvas(drawing: loaded.drawing, controller: viewer) }
                    }
                    if catalog.loading { ProgressView().controlSize(.small).padding(20).background(Palette.panel.opacity(0.95), in: RoundedRectangle(cornerRadius: 8)) }
                    if threeD, catalog.loaded?.solids.solids.isEmpty == true { Text("Esta área no tiene modelo 3D.").foregroundStyle(Palette.muted) }
                }
                statusBar
            }
            if !model.presentationMode { Divider().overlay(Palette.line); inspector.frame(width: 286) }
        }
        .onAppear { if catalog.selectedCode == nil, let first = catalog.areas.first { catalog.select(first.code) } }
        .onChange(of: catalog.selectedCode) { _, _ in viewer.clear(); viewer.hiddenLayers = []; scene.selected = nil; scene.clearMeasurements(); scene.isolated = nil }
        .onChange(of: viewer.hiddenLayers) { _, _ in viewer.planView?.needsDisplay = true }
        .onChange(of: viewer.tool) { _, _ in viewer.cancelPending() }
        .alert("Modelos", isPresented: Binding(get: { catalog.error != nil }, set: { if !$0 { catalog.error = nil } })) {
            Button("Entendido", role: .cancel) { catalog.error = nil }
        } message: { Text(catalog.error ?? "") }
    }

    private var areaList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { eyebrow("MODELOS POR ÁREA"); Spacer(); Text("\(catalog.areas.count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted) }
                .padding(.horizontal, 19).padding(.top, 23)
            Text(catalog.project).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 19).padding(.top, 12)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(catalog.areas) { area in
                        Button { catalog.select(area.code) } label: { areaRow(area) }.buttonStyle(.plain)
                    }
                }.padding(10)
            }
            Spacer()
            Divider().overlay(Palette.line)
            VStack(alignment: .leading, spacing: 7) {
                Label("Solo lectura", systemImage: "lock").font(.system(size: 10, weight: .medium))
                Text("Los modelos no se editan. Las medidas son temporales y no modifican el archivo.").font(.system(size: 10)).foregroundStyle(Palette.muted).lineSpacing(3)
            }.padding(18)
        }.background(Palette.panel)
    }

    private func areaRow(_ area: AreaModel) -> some View {
        let selected = catalog.selectedCode == area.code
        return HStack(spacing: 11) {
            Text(area.code).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(selected ? Palette.base : Palette.accent)
                .frame(width: 50, height: 36).background(selected ? Palette.accent : Palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 4) {
                Text(area.title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                Text(area.reference).font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(1)
                if area.assumed { Text("ANCHOS ASUMIDOS · VERIFICAR").font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundStyle(.orange) }
            }
            Spacer(minLength: 0)
        }.padding(9).background(selected ? Palette.accent.opacity(0.065) : Palette.raised.opacity(0.4), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
    }

    private var titleBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "cube.transparent").foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 4) {
                Text(catalog.loaded.map { "\($0.area.code) · \($0.area.title)" } ?? "Modelos").font(.system(size: 13, weight: .semibold))
                Text(catalog.loaded.map { "\($0.fileName) · unidades del archivo: \($0.drawing.sourceUnits) · escala 1:1" } ?? "Selecciona un área").font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
            Spacer()
            HStack(spacing: 2) { mode("2D", selected: !threeD) { threeD = false }; mode("3D", selected: threeD) { threeD = true } }
                .padding(3).background(Palette.base, in: RoundedRectangle(cornerRadius: 6))
        }.padding(.horizontal, 20).frame(height: 67).background(Palette.panel)
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            if !threeD {
                ForEach(ModelTool.allCases, id: \.self) { tool in
                    Button { viewer.tool = tool } label: {
                        Label(tool.title, systemImage: tool.symbol).font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).frame(height: 30)
                            .foregroundStyle(viewer.tool == tool ? Palette.accent : Palette.muted)
                            .background(viewer.tool == tool ? Palette.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    }.buttonStyle(.plain).help(tool == .measure ? "Clic en dos puntos; la regla se ajusta al borde más cercano · M" : "Arrastra para desplazar · E")
                }
                Rectangle().fill(Palette.line).frame(width: 1, height: 19).padding(.horizontal, 7)
                toggle("Imán", "scope", viewer.snapping) { viewer.snapping.toggle() }.help("Ajuste automático a extremos, intersecciones, medios, centros y borde más cercano")
                toggle("Ortogonal", "angle", viewer.orthogonal) { viewer.orthogonal.toggle() }.help("Fuerza medidas horizontales o verticales · mantener ⇧")
                Rectangle().fill(Palette.line).frame(width: 1, height: 19).padding(.horizontal, 7)
                icon("minus.magnifyingglass", "Alejar") { viewer.zoom(0.8) }
                icon("plus.magnifyingglass", "Acercar") { viewer.zoom(1.25) }
                icon("arrow.up.left.and.arrow.down.right", "Ajustar modelo · F") { viewer.fit() }
                Spacer()
                Button { viewer.clear() } label: { Label("Borrar medidas", systemImage: "trash").font(.system(size: 11)).foregroundStyle(Palette.muted) }
                    .buttonStyle(.plain).disabled(viewer.measurements.isEmpty)
            } else {
                toggle("Explorar piezas", "cursorarrow.click", scene.tool == .explore) { scene.tool = .explore; scene.pending = nil; scene.hover = nil }
                    .help("Clic en una pieza para ver material y dimensiones · doble clic para acercarse")
                toggle("Medir en 3D", "ruler", scene.tool == .measure) { scene.tool = .measure }
                    .help("Clic en dos puntos; se ajusta a vértices, puntos medios, aristas y caras")
                Rectangle().fill(Palette.line).frame(width: 1, height: 19).padding(.horizontal, 7)
                ForEach(Model3DController.Preset.allCases, id: \.self) { preset in
                    Button(preset.rawValue) { scene.show(preset) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.muted).padding(.horizontal, 6)
                }
                Spacer()
                if scene.isolated != nil || !scene.hiddenMaterials.isEmpty {
                    Button { scene.showAll() } label: { Label("Mostrar todo", systemImage: "eye").font(.system(size: 11)).foregroundStyle(Palette.accent) }.buttonStyle(.plain)
                }
                Button { scene.clearMeasurements() } label: { Label("Borrar medidas", systemImage: "trash").font(.system(size: 11)).foregroundStyle(Palette.muted) }
                    .buttonStyle(.plain).disabled(scene.measurements.isEmpty && scene.pending == nil)
            }
        }.padding(.horizontal, 12).frame(height: 46).background(Palette.base)
    }

    private var statusBar: some View {
        HStack(spacing: 14) {
            if !threeD {
                Circle().fill(viewer.snapKind == .none ? Palette.muted : Color.yellow).frame(width: 5, height: 5)
                Text(viewer.tool == .measure ? "Imán: \(viewer.snapKind.rawValue)" : "Explorar").font(.system(size: 10)).foregroundStyle(Palette.muted).frame(width: 170, alignment: .leading)
                if let c = viewer.cursor { Text(String(format: "X %.1f  Y %.1f mm", c.x, c.y)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted) }
                Spacer()
                if let live = viewer.live { Text("\(LengthFormat.mm(live.length)) · \(LengthFormat.feetInches(live.length))").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.orange) }
                else if viewer.tool == .measure { Text(viewer.pending == nil ? "Clic en el primer punto" : "Clic en el segundo punto · Esc cancela").font(.system(size: 10)).foregroundStyle(Palette.muted) }
            } else {
                Circle().fill(scene.hover == nil ? Palette.muted : Color.yellow).frame(width: 5, height: 5)
                if scene.tool == .measure {
                    Text("Imán 3D: \(scene.hover?.kind.rawValue ?? "—")").font(.system(size: 10)).foregroundStyle(Palette.muted).frame(width: 190, alignment: .leading)
                    if let h = scene.hover { Text(String(format: "X %.1f  Y %.1f  Z %.1f mm", h.point.x, h.point.y, h.point.z)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted) }
                    Spacer()
                    if let a = scene.pending, let b = scene.hover { Text("\(LengthFormat.mm(simd_length(b.point - a.point))) · \(LengthFormat.feetInches(simd_length(b.point - a.point)))").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.orange) }
                    else { Text(scene.pending == nil ? "Clic en el primer punto" : "Clic en el segundo punto · Esc cancela").font(.system(size: 10)).foregroundStyle(Palette.muted) }
                } else {
                    Text("Arrastra para orbitar · pellizca o desplaza para acercar · clic en una pieza").font(.system(size: 10)).foregroundStyle(Palette.muted)
                    Spacer()
                }
            }
        }.padding(.horizontal, 14).frame(height: 35).background(Palette.base)
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if threeD { solidPanel } else { measurementPanel; Divider().overlay(Palette.line); layerPanel }
                Divider().overlay(Palette.line)
                provenance
            }.padding(21)
        }.background(Palette.panel)
    }

    private var measurementPanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack { eyebrow("MEDIDAS · \(viewer.measurements.count)"); Spacer() }
            if viewer.measurements.isEmpty {
                Text("Haz clic en dos puntos del modelo. La regla se ajusta sola al extremo, intersección, punto medio, centro o borde más cercano.").font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(4)
            }
            ForEach(Array(viewer.measurements.enumerated().reversed()), id: \.element.id) { offset, m in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("#\(offset + 1)").font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                        Text(LengthFormat.mm(m.length)).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(Palette.accent)
                        Spacer()
                        Button { viewer.remove(m.id) } label: { Image(systemName: "xmark").font(.system(size: 8)).foregroundStyle(Palette.muted) }.buttonStyle(.plain)
                    }
                    Text(LengthFormat.feetInches(m.length)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                    Text(String(format: "ΔX %.1f · ΔY %.1f mm", m.dx, m.dy)).font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                    Text("\(m.snapA.rawValue) → \(m.snapB.rawValue)").font(.system(size: 9)).foregroundStyle(m.snapA == .none || m.snapB == .none ? .orange : Palette.muted)
                }.padding(11).background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
            }
            if viewer.measurements.contains(where: { $0.snapA == .none || $0.snapB == .none }) {
                Text("Un extremo libre no está ajustado a la geometría; su precisión depende del zoom.").font(.system(size: 9)).foregroundStyle(.orange).lineSpacing(3)
            }
        }
    }

    private var layerPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            eyebrow("CAPAS")
            ForEach(catalog.loaded?.drawing.layers ?? []) { layer in
                let visible = !viewer.hiddenLayers.contains(layer.id)
                Button {
                    if visible { viewer.hiddenLayers.insert(layer.id) } else { viewer.hiddenLayers.remove(layer.id) }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: visible ? "eye" : "eye.slash").font(.system(size: 10)).foregroundStyle(visible ? Palette.accent : Palette.muted).frame(width: 16)
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: CADColors.color(layer.color))).frame(width: 9, height: 9)
                        Text(layer.name).font(.system(size: 10, design: .monospaced)).foregroundStyle(visible ? Color.white.opacity(0.9) : Palette.muted)
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Text("Las capas ocultas no atraen la regla.").font(.system(size: 9)).foregroundStyle(Palette.muted)
        }
    }

    private var solidPanel: some View {
        let model = catalog.loaded?.solids ?? .empty
        return VStack(alignment: .leading, spacing: 14) {
            if scene.tool == .measure || !scene.measurements.isEmpty { measure3DPanel; Divider().overlay(Palette.line) }
            eyebrow("PIEZA SELECCIONADA")
            if let index = scene.selected, model.solids.indices.contains(index) {
                let s = model.solids[index]
                let material = model.materials[s.material]
                VStack(alignment: .leading, spacing: 5) {
                    Text(s.name).font(.system(size: 14, weight: .semibold))
                    Text(s.group).font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                info("Material", material?.name ?? s.material)
                Text(material?.spec ?? "").font(.system(size: 9)).foregroundStyle(Palette.muted)
                info("Largo", LengthFormat.mm(s.length))
                info("Ancho", LengthFormat.mm(min(s.size[0], s.size[1])))
                info("Alto", LengthFormat.mm(s.size[2]))
                info("Cara inferior", "+\(LengthFormat.mm(s.bottom)) AFF")
                info("Cara superior", "+\(LengthFormat.mm(s.top)) AFF")
                info("Centro (X, Y)", String(format: "%.1f, %.1f", s.center[0], s.center[1]))
                if s.yaw != 0 { info("Giro en planta", String(format: "%.2f°", s.yaw)) }
                sourceBadge(s.source)
                if let note = s.note { Text(note).font(.system(size: 10)).foregroundStyle(s.material == "ventilador" || s.material == "rociador" ? .orange : Palette.muted).lineSpacing(3) }
                HStack(spacing: 12) {
                    Button("Acercar") { scene.frameSelection() }
                    Button("Aislar") { scene.isolateSelection() }
                    Button("Mismo material") { scene.isolate(material: s.material) }
                }.buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.accent)
            } else { Text("Haz clic en una pieza para ver su material, medidas y elevación.").font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(3) }
            Divider().overlay(Palette.line)
            eyebrow("MATERIALES Y PIEZAS")
            ForEach(model.materials.keys.sorted { (model.materials[$0]?.name ?? "") < (model.materials[$1]?.name ?? "") }, id: \.self) { key in
                let pieces = model.solids.filter { $0.material == key }
                if !pieces.isEmpty, let material = model.materials[key] {
                    let visible = !scene.hiddenMaterials.contains(key)
                    HStack(spacing: 8) {
                        Button { if visible { scene.hiddenMaterials.insert(key) } else { scene.hiddenMaterials.remove(key) } } label: {
                            Image(systemName: visible ? "eye" : "eye.slash").font(.system(size: 10)).foregroundStyle(visible ? Palette.accent : Palette.muted).frame(width: 16)
                        }.buttonStyle(.plain)
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: material.nsColor.withAlphaComponent(1))).frame(width: 9, height: 9)
                        Button { scene.isolate(material: key) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(material.name).font(.system(size: 10, weight: .medium))
                                if key == "liston" || key == "respaldo" || key == "tbar" {
                                    Text(String(format: "%.2f m lineales", pieces.reduce(0) { $0 + $1.length } / 1000)).font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                                }
                            }
                        }.buttonStyle(.plain).help("Aislar este material")
                        Spacer()
                        Text("\(pieces.count)").font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                    }
                }
            }
            Text("Clic en el nombre para aislar. Las cantidades salen de las piezas del modelo, no de una lista de compra.").font(.system(size: 9)).foregroundStyle(Palette.muted).lineSpacing(3)
        }
    }

    private var measure3DPanel: some View {
        let model = catalog.loaded?.solids ?? .empty
        return VStack(alignment: .leading, spacing: 10) {
            eyebrow("MEDIDAS 3D · \(scene.measurements.count)")
            if scene.measurements.isEmpty {
                Text("Clic en dos puntos de las piezas. La regla se ajusta a vértices, puntos medios, aristas y caras; los valores salen de las cotas del modelo, no de la imagen.").font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(4)
            }
            ForEach(Array(scene.measurements.enumerated().reversed()), id: \.element.id) { offset, m in
                let representative = [m.a.solid, m.b.solid].contains { model.solids.indices.contains($0) && model.solids[$0].isRepresentative }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("#\(offset + 1)").font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                        Text(LengthFormat.mm(m.length)).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(Palette.accent)
                        Spacer()
                        Button { scene.measurements.removeAll { $0.id == m.id } } label: { Image(systemName: "xmark").font(.system(size: 8)).foregroundStyle(Palette.muted) }.buttonStyle(.plain)
                    }
                    Text(LengthFormat.feetInches(m.length)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                    Text(String(format: "ΔX %.1f · ΔY %.1f · ΔZ %.1f mm", m.delta.x, m.delta.y, m.delta.z)).font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                    Text("\(m.a.kind.rawValue) → \(m.b.kind.rawValue)").font(.system(size: 9)).foregroundStyle(Palette.muted)
                    if model.solids.indices.contains(m.a.solid), model.solids.indices.contains(m.b.solid) {
                        Text("\(model.solids[m.a.solid].name) → \(model.solids[m.b.solid].name)").font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(2)
                    }
                    if representative { Text("Incluye un elemento representativo: no usar para corte.").font(.system(size: 9)).foregroundStyle(.orange) }
                }.padding(10).background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private func sourceBadge(_ source: String) -> some View {
        let (text, color): (String, Color) = switch source {
        case "plano": ("FUENTE · PLANO 2D (POSICIÓN EXACTA)", Palette.accent)
        case "especificacion": ("FUENTE · ESPECIFICACIÓN DEL PRODUCTO", Palette.accent)
        default: ("REPRESENTATIVO · NO MEDIR PARA CORTE", .orange)
        }
        return Text(text).font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundStyle(color)
    }

    private var provenance: some View {
        VStack(alignment: .leading, spacing: 9) {
            eyebrow("PROCEDENCIA")
            if let loaded = catalog.loaded {
                info("Archivo", loaded.fileName)
                info("Unidades", "\(loaded.drawing.sourceUnits) → mm")
                info("Entidades", "\(loaded.drawing.entities.count)")
                info("Extensión", String(format: "%.0f × %.0f mm", loaded.drawing.bounds.width, loaded.drawing.bounds.height))
                Text("SHA-256 \(loaded.drawing.sha256.prefix(16))…").font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted).textSelection(.enabled)
                Text("Los modelos incluidos son sintéticos. Con modelos propios, verifica contra la emisión vigente antes de cortar o instalar.").font(.system(size: 9)).foregroundStyle(Palette.muted).lineSpacing(3)
            }
        }
    }

    private func mode(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(name).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(selected ? Palette.accent : Palette.muted).padding(.horizontal, 13).padding(.vertical, 7).background(selected ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: 4)) }.buttonStyle(.plain)
    }
    private func toggle(_ title: String, _ symbol: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).font(.system(size: 11)).padding(.horizontal, 9).frame(height: 30).foregroundStyle(on ? Palette.accent : Palette.muted).background(on ? Palette.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 4)) }.buttonStyle(.plain)
    }
    private func icon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Palette.muted).frame(width: 29, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).help(help)
    }
    private func eyebrow(_ text: String) -> some View { Text(text).font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1.5).foregroundStyle(Palette.muted) }
    private func info(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) { Text(label).foregroundStyle(Palette.muted); Spacer(); Text(value).multilineTextAlignment(.trailing) }.font(.system(size: 10))
    }
}
