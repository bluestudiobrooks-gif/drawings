import Foundation

struct Sheet: Codable, Identifiable, Equatable {
    var id: UUID
    var index: Int
    var title: String
    var searchText: String
}

struct DrawingRevision: Codable, Identifiable, Equatable {
    let id: UUID
    let assetHash: String
    let sourceName: String
    let receivedAt: Date
    let number: Int
    var sheets: [Sheet]
    var label: String { String(format: "R%02d", number) }
}

struct DrawingSet: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var isDemo: Bool
    var revisions: [DrawingRevision]
}

// PDF user space: points, bottom-left origin, before display rotation.
// CropBox and page rotation belong to the immutable source page.
struct PageRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var isValid: Bool {
        [x, y, width, height].allSatisfy(\.isFinite) && width > 0 && height > 0
    }
}

struct Markup: Codable, Identifiable, Equatable {
    let id: UUID
    let revisionID: UUID
    let sheetID: UUID
    let pageIndex: Int
    let rect: PageRect
    let text: String
    let createdAt: Date
    let kind: String
}

struct SavedView: Codable, Equatable {
    var revisionID: UUID
    var pageIndex: Int
    var scale: Double
    var centerX: Double
    var centerY: Double
}

struct Bookmark: Codable, Equatable {
    let revisionID: UUID
    let pageIndex: Int
}

// Scale of one sheet, fixed by measuring a known dimension on it. Belongs to a revision:
// a new revision of the same sheet must be calibrated again.
struct SheetCalibration: Codable, Equatable {
    let revisionID: UUID
    let pageIndex: Int
    let denominator: Double
    let referenceMM: Double
    let measuredPoints: Double
    let createdAt: Date
}

struct Workspace: Codable, Equatable {
    var schemaVersion = 1
    var sets: [DrawingSet] = []
    var markups: [Markup] = []
    var bookmarks: [Bookmark] = []
    var activeSetID: UUID?
    var activeRevisionID: UUID?
    var activePage = 0
    var savedViews: [SavedView] = []
    var calibrations: [SheetCalibration] = []

    func validate() throws {
        guard schemaVersion == 1 else { throw PilotError.message("Versión de biblioteca no compatible. Se conservó el archivo original.") }
        var identities = Set<UUID>()
        var references: [UUID: [Sheet]] = [:]
        for set in sets {
            guard identities.insert(set.id).inserted, !set.revisions.isEmpty else { throw PilotError.invalidLibrary }
            var revisionNumbers = Set<Int>()
            for revision in set.revisions {
                guard identities.insert(revision.id).inserted,
                      revisionNumbers.insert(revision.number).inserted,
                      revision.number >= 0,
                      revision.assetHash.count == 64,
                      revision.assetHash.allSatisfy({ $0.isHexDigit }),
                      !revision.sheets.isEmpty else { throw PilotError.invalidLibrary }
                let ids = Set(revision.sheets.map(\.id))
                guard ids.count == revision.sheets.count,
                      revision.sheets.enumerated().allSatisfy({ $0.offset == $0.element.index }) else { throw PilotError.invalidLibrary }
                references[revision.id] = revision.sheets
            }
        }
        var markupIDs = Set<UUID>()
        for markup in markups {
            guard markupIDs.insert(markup.id).inserted,
                  let sheets = references[markup.revisionID],
                  sheets.indices.contains(markup.pageIndex),
                  sheets[markup.pageIndex].id == markup.sheetID,
                  markup.rect.isValid,
                  ["rectangle", "note"].contains(markup.kind) else { throw PilotError.invalidLibrary }
        }
        for bookmark in bookmarks {
            guard let sheets = references[bookmark.revisionID], sheets.indices.contains(bookmark.pageIndex) else { throw PilotError.invalidLibrary }
        }
        for view in savedViews {
            guard let sheets = references[view.revisionID], sheets.indices.contains(view.pageIndex),
                  view.scale.isFinite, view.scale > 0, view.centerX.isFinite, view.centerY.isFinite else { throw PilotError.invalidLibrary }
        }
        for calibration in calibrations {
            guard let sheets = references[calibration.revisionID], sheets.indices.contains(calibration.pageIndex),
                  [calibration.denominator, calibration.referenceMM, calibration.measuredPoints].allSatisfy({ $0.isFinite && $0 > 0 }) else { throw PilotError.invalidLibrary }
        }
        if let activeSetID {
            guard let set = sets.first(where: { $0.id == activeSetID }),
                  let revision = set.revisions.first(where: { $0.id == activeRevisionID }),
                  revision.sheets.indices.contains(activePage) else { throw PilotError.invalidLibrary }
        } else if activeRevisionID != nil { throw PilotError.invalidLibrary }
    }
}

// Libraries written before a field existed stay readable; the field starts empty.
extension Workspace {
    enum CodingKeys: String, CodingKey { case schemaVersion, sets, markups, bookmarks, activeSetID, activeRevisionID, activePage, savedViews, calibrations }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        sets = try c.decode([DrawingSet].self, forKey: .sets)
        markups = try c.decode([Markup].self, forKey: .markups)
        bookmarks = try c.decode([Bookmark].self, forKey: .bookmarks)
        activeSetID = try c.decodeIfPresent(UUID.self, forKey: .activeSetID)
        activeRevisionID = try c.decodeIfPresent(UUID.self, forKey: .activeRevisionID)
        activePage = try c.decode(Int.self, forKey: .activePage)
        savedViews = try c.decodeIfPresent([SavedView].self, forKey: .savedViews) ?? []
        calibrations = try c.decodeIfPresent([SheetCalibration].self, forKey: .calibrations) ?? []
    }
}

enum PilotError: LocalizedError {
    case message(String)
    case invalidLibrary
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .invalidLibrary: return "La biblioteca contiene referencias inválidas. Se conservó el archivo para recuperación."
        }
    }
}

enum RevisionRules {
    static func append(_ incoming: DrawingRevision, to set: inout DrawingSet, positionalMatchConfirmed: Bool) throws {
        guard let previous = set.revisions.last else { throw PilotError.invalidLibrary }
        guard positionalMatchConfirmed, incoming.sheets.count == previous.sheets.count else {
            throw PilotError.message("El piloto requiere igual número de láminas y confirmar la correspondencia por posición. Para otros paquetes, importa una biblioteca independiente.")
        }
        guard !set.revisions.contains(where: { $0.assetHash == incoming.assetHash }) else {
            throw PilotError.message("Este mismo archivo ya está registrado en el historial.")
        }
        var revision = incoming
        revision.sheets = zip(incoming.sheets, previous.sheets).map { sheet, old in
            Sheet(id: old.id, index: sheet.index, title: sheet.title, searchText: sheet.searchText)
        }
        set.revisions.append(revision)
    }
}
