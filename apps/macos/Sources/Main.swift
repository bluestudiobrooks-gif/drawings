import SwiftUI
import AppKit

final class PilotDelegate: NSObject, NSApplicationDelegate {
    static var model: WorkspaceModel?
    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.activate(ignoringOtherApps: true) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.model?.flush() != false else {
            let alert = NSAlert(); alert.messageText = "No se pudieron guardar los cambios"
            alert.informativeText = "La aplicación seguirá abierta para evitar perder cambios. Comprueba el espacio y los permisos de la biblioteca."
            alert.runModal(); return .terminateCancel
        }
        return .terminateNow
    }
}

struct DrawingsApplication: App {
    @NSApplicationDelegateAdaptor(PilotDelegate.self) var delegate
    @StateObject private var model: WorkspaceModel
    @StateObject private var catalog = AreaCatalog()
    init() {
        let root: URL
        if let override = ProcessInfo.processInfo.environment["DRAWINGS_DATA_DIR"] { root = URL(fileURLWithPath: override) }
        else { root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DrawingsPreview") }
        do {
            let model = try WorkspaceModel(root: root)
            if ProcessInfo.processInfo.environment["DRAWINGS_START_SPACE"] == "Modelos" { model.section = "Modelos" }
            PilotDelegate.model = model
            _model = StateObject(wrappedValue: model)
        } catch {
            let alert = NSAlert(); alert.messageText = "No se pudo abrir la biblioteca"; alert.informativeText = error.localizedDescription; alert.runModal()
            exit(1)
        }
    }
    var body: some Scene {
        WindowGroup("Drawings Preview") { WorkspaceView(model: model, catalog: catalog).preferredColorScheme(.dark) }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1440, height: 940)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Abrir PDF…") { model.choosePDF() }.keyboardShortcut("o")
                    Button("Importar revisión…") { model.choosePDF(asRevision: true) }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(model.revision == nil)
                }
                CommandGroup(after: .saveItem) {
                    Button("Guardar biblioteca") { model.persist() }.keyboardShortcut("s")
                    Button("Exportar PDF con marcas…") { model.exportPDF() }.keyboardShortcut("e", modifiers: [.command, .shift])
                    Button("Imprimir…") { model.printPDF() }.keyboardShortcut("p")
                }
                CommandMenu("Planos") {
                    Button("Cargar demostración Casa del patio") { model.loadDemo() }.disabled(model.busy)
                    Button("Cargar R01 de demostración") { model.loadDemo(revised: true) }
                        .disabled(model.busy || model.activeSet?.isDemo != true || model.activeSet?.revisions.count != 1)
                    Divider()
                    Button("Lámina siguiente") { model.step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
                    Button("Lámina anterior") { model.step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
                    Divider()
                    Button("Ajustar lámina") { model.zoom("fit") }.keyboardShortcut("0")
                    Button("Acercar") { model.zoom("in") }.keyboardShortcut("+")
                    Button("Alejar") { model.zoom("out") }.keyboardShortcut("-")
                    Button("Comparar revisiones") { model.toggleComparison() }.keyboardShortcut("d", modifiers: [.command, .shift])
                    Divider()
                    Button("Modo presentación") { model.presentationMode.toggle() }.keyboardShortcut("f",modifiers:[.command,.shift])
                    Button("Mostrar diagnóstico") { model.diagnosticsVisible.toggle() }
                }
            }
    }
}

@main enum DrawingsMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--generate-fixtures"), let index = args.firstIndex(of: "--generate-fixtures"), args.indices.contains(index + 1) {
            do { try Fixtures.generate(at: URL(fileURLWithPath: args[index + 1])); print("Planos sintéticos generados.") }
            catch { fputs("\(error)\n", stderr); exit(1) }
        } else if let index = args.firstIndex(of: "--models-self-test"), args.indices.contains(index + 1) {
            do { try ModelSelfTest.run(URL(fileURLWithPath: args[index + 1])); print("Todas las pruebas de modelos pasaron.") }
            catch { fputs("FALLO: \(error)\n", stderr); exit(1) }
        } else if args.contains("--self-test") {
            do { try PilotSelfTest.run(); print("Todas las pruebas del piloto pasaron.") }
            catch { fputs("FALLO: \(error)\n", stderr); exit(1) }
        } else if let index = args.firstIndex(of: "--benchmark"), args.indices.contains(index + 2) {
            do { try PilotSelfTest.benchmark(input: URL(fileURLWithPath: args[index + 1]), output: URL(fileURLWithPath: args[index + 2])) }
            catch { fputs("\(error)\n", stderr); exit(1) }
        } else { DrawingsApplication.main() }
    }
}
