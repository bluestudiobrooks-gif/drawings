import SwiftUI

// Scale chip and options shown in the review toolbar while the ruler is active.
struct RulerBar: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var ruler: PDFRulerController
    var body: some View {
        let scale = model.sheetScale(model.pageIndex)
        let reading = model.scaleReading(model.pageIndex)
        HStack(spacing: 8) {
            Menu {
                if let reading {
                    ForEach(reading.denominators, id: \.self) { value in
                        Button("Usar 1:\(format(value)) del rótulo") {
                            if let id = model.revision?.id { ruler.chosen[PDFRulerController.key(id, model.pageIndex)] = value }
                        }
                    }
                }
                Button("Calibrar con una cota conocida…") { ruler.pending = nil; ruler.calibrating = true }
                if case .calibrated = scale?.source { Button("Quitar calibración de esta lámina") { model.removeCalibration(model.pageIndex) } }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(scale == nil ? Color.orange : Palette.accent).frame(width: 5, height: 5)
                    Text(scale.map { "Escala \($0.title)" } ?? (reading?.schematic == true ? "Esquema sin escala · calibrar" : "Sin escala · calibrar"))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                }.foregroundStyle(scale == nil ? .orange : Palette.accent)
            }.menuStyle(.borderlessButton).fixedSize()
            if let scale {
                let tolerance = scale.millimetres(ruler.snapRadiusPoints)
                Text(tolerance > 25 ? "Imán ±\(Int(tolerance.rounded())) mm · acerca para distinguir líneas" : "Imán ±\(String(format: "%.0f", tolerance)) mm")
                    .font(.system(size: 9, design: .monospaced)).foregroundStyle(tolerance > 25 ? .orange : Palette.muted)
                    .help("Distancia máxima a la que la regla se ajusta a una línea a este zoom. Con más zoom, el ajuste distingue líneas más cercanas.")
            }
            Button { ruler.orthogonal.toggle() } label: {
                Label("Ortogonal", systemImage: "angle").font(.system(size: 10)).foregroundStyle(ruler.orthogonal ? Palette.accent : Palette.muted)
            }.buttonStyle(.plain).help("Medidas horizontales o verticales · mantener ⇧")
            if ruler.calibrating {
                Text("CALIBRANDO · mide una cota conocida").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(.orange)
            }
        }
    }
    private func format(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%g", v) }
}

// Measurements of the current revision in the context panel.
struct RulerPanel: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var ruler: PDFRulerController
    var body: some View {
        let revisionID = model.revision?.id
        let items = ruler.measurements.filter { $0.revisionID == revisionID && $0.pageIndex == model.pageIndex }
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("MEDIDAS · \(items.count)").font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1.5).foregroundStyle(Palette.muted)
                Spacer()
                if !items.isEmpty, let revisionID {
                    Button("Borrar") { ruler.clear(revision: revisionID) }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
            }
            if let scale = model.sheetScale(model.pageIndex) {
                if case .calibrated(let reference) = scale.source {
                    Text("Calibrada con una cota de \(LengthFormat.mm(reference)).").font(.system(size: 10)).foregroundStyle(Palette.muted)
                } else if scale.source == .label {
                    Text("Escala tomada del rótulo de la lámina. Para obra, confírmala midiendo una cota conocida.").font(.system(size: 10)).foregroundStyle(Palette.muted).lineSpacing(3)
                }
            } else {
                Text("Esta lámina no tiene una escala única. Mide una cota conocida con «Calibrar» o elige la escala del detalle.").font(.system(size: 10)).foregroundStyle(.orange).lineSpacing(3)
            }
            if items.isEmpty {
                Text("Clic en dos puntos del plano. La regla se ajusta a extremos, intersecciones, puntos medios y a la línea más cercana. Arrastra para desplazar; Esc cancela.")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(4)
            }
            ForEach(Array(items.enumerated().reversed()), id: \.element.id) { offset, m in
                let scale = model.sheetScale(m.pageIndex)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("#\(offset + 1)").font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                        Text(scale.map { LengthFormat.mm($0.millimetres(m.points)) } ?? "—").font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(Palette.accent)
                        Spacer()
                        Button { ruler.remove(m.id) } label: { Image(systemName: "xmark").font(.system(size: 8)).foregroundStyle(Palette.muted) }.buttonStyle(.plain)
                    }
                    if let scale { Text(LengthFormat.feetInches(scale.millimetres(m.points))).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted) }
                    Text(String(format: "Papel %.2f mm · %@", m.points * 25.4 / 72, scale?.title ?? "sin escala")).font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                    Text("\(m.snapA.rawValue) → \(m.snapB.rawValue)").font(.system(size: 9)).foregroundStyle(m.snapA == .none || m.snapB == .none ? .orange : Palette.muted)
                }.padding(11).background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
            }
            Text("La precisión depende de cómo se dibujó el PDF. Para cortar, usa las cotas escritas o los modelos de área.").font(.system(size: 9)).foregroundStyle(Palette.muted).lineSpacing(3)
        }
    }
}
