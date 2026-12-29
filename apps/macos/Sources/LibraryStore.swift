import Foundation
import CryptoKit
import Darwin

final class ImportCancellation {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func check() throws { if isCancelled { throw PilotError.message("Importación cancelada. El historial no se modificó.") } }
}

final class LibraryStore {
    let root: URL
    let manifest: URL
    private let files = FileManager.default
    private var lockFD: Int32 = -1

    init(root: URL) throws {
        self.root = root
        self.manifest = root.appendingPathComponent("workspace.json")
        try files.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try files.createDirectory(at: root.appendingPathComponent("incoming"), withIntermediateDirectories: true)
        lockFD = Darwin.open(root.appendingPathComponent("library.lock").path, O_CREAT | O_RDWR, 0o600)
        guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            if lockFD >= 0 { Darwin.close(lockFD); lockFD = -1 }
            throw PilotError.message("Esta biblioteca ya está abierta en otra instancia, o no se pudo bloquear. Usa el piloto existente o una carpeta de datos diferente.")
        }
    }
    deinit { if lockFD >= 0 { flock(lockFD, LOCK_UN); Darwin.close(lockFD) } }

    func load() throws -> Workspace {
        guard files.fileExists(atPath: manifest.path) else { return Workspace() }
        let workspace = try Self.decoder.decode(Workspace.self, from: Data(contentsOf: manifest))
        try workspace.validate()
        for revision in workspace.sets.flatMap(\.revisions) {
            guard files.fileExists(atPath: assetURL(revision.assetHash).path) else {
                throw PilotError.message("Falta un original de la biblioteca: \(revision.sourceName). No se sobrescribió el índice.")
            }
        }
        return workspace
    }

    func save(_ workspace: Workspace) throws {
        try workspace.validate()
        let data = try Self.encoder.encode(workspace)
        // Keep a recoverable last manifest before the atomic replacement.
        if files.fileExists(atPath: manifest.path) {
            let previous = try Data(contentsOf: manifest)
            try previous.write(to: root.appendingPathComponent("workspace.previous.json"), options: .atomic)
        }
        try data.write(to: manifest, options: .atomic)
    }

    func assetURL(_ hash: String) -> URL {
        root.appendingPathComponent("assets").appendingPathComponent(hash + ".pdf")
    }

    // Copy first, then hash the completed snapshot. The selected source is never modified.
    func stage(_ source: URL, cancellation: ImportCancellation? = nil) throws -> (url: URL, hash: String) {
        let temporary = root.appendingPathComponent("incoming").appendingPathComponent(UUID().uuidString + ".pdf")
        guard files.createFile(atPath: temporary.path, contents: nil) else { throw PilotError.message("No se pudo crear la copia temporal.") }
        do {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: temporary)
            defer { try? output.close() }
            var digest = SHA256()
            while let data = try input.read(upToCount: 1_048_576), !data.isEmpty {
                try cancellation?.check()
                try output.write(contentsOf: data)
                digest.update(data: data)
            }
            try cancellation?.check()
            try output.synchronize()
            return (temporary, digest.finalize().map { String(format: "%02x", $0) }.joined())
        } catch { try? files.removeItem(at: temporary); throw error }
    }

    func commitAsset(_ staged: URL, hash: String) throws -> URL {
        let destination = assetURL(hash)
        if files.fileExists(atPath: destination.path) {
            guard try Self.hash(destination) == hash else { throw PilotError.message("La copia almacenada no supera la comprobación de integridad.") }
            try files.removeItem(at: staged)
        } else {
            try files.moveItem(at: staged, to: destination)
        }
        return destination
    }

    static func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { digest.update(data: data) }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
