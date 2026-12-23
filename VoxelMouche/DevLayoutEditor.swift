import Foundation
import UIKit
import simd

// MARK: - Éditeur dev d'agencement + extraction exacte
//
// Noam agence des morceaux prêts (meubles, bâtiments, props,
// véhicules, bateaux, butins, portes, lumières, végétation,
// routes, ponts) — aucune construction voxel libre ici. Le
// bouton « Extraire » produit un fichier .vmlayout.json versionné,
// lisible par l'agent, qui décrit chaque pièce posée (type,
// position en mètres, rotation, couche, échelle, métadonnées)
// pour intégration exacte dans la map officielle, sans
// régénération ni déplacement des choix de Noam.
//
// Le brouillon vit dans Documents/VoxelMouche/Exports (visible
// dans Fichiers, exclu du conteneur .vmsave). L'import valide
// tout avant d'appliquer ; l'aller-retour extraction → réimport
// est identique (encodage canonique trié, dates préservées).

struct DevLayoutPiece: Codable, Equatable, Identifiable {
    var id: String
    var kind: String
    var category: String
    var name: String
    var position: Vec3Data      // mètres, centre au sol de la pièce
    var rotationY: Float        // radians, 0 = face vers +Z
    var layer: Int              // 0 sol, 1 étage, 2 toit, 3 sous-sol
    var scale: Float
    var metadata: [String: String]
}

struct DevLayoutDocument: Codable, Equatable {
    var format: String = "VoxelMoucheDevLayout"
    var version: Int = 1
    var builderVersion: Int
    var createdAt: Double
    var modifiedAt: Double
    var mapName: String
    var mapWidthMeters: Float
    var mapDepthMeters: Float
    var voxelSizeMeters: Float
    var origin: String
    var pieces: [DevLayoutPiece]
    var validation: [String]
    var integrationNotes: String

    static func empty(mapName: String = "Cap-Saphir — agencement Noam")
        -> DevLayoutDocument {
        let now = Date().timeIntervalSince1970
        return DevLayoutDocument(
            builderVersion: UserStorage.builderVersion,
            createdAt: now, modifiedAt: now, mapName: mapName,
            mapWidthMeters: Float(World.width) * World.voxelSize,
            mapDepthMeters: Float(World.depth) * World.voxelSize,
            voxelSizeMeters: World.voxelSize,
            origin: "x est, z sud, y haut ; position = centre au sol",
            pieces: [], validation: [],
            integrationNotes: "Intégrer chaque pièce exactement à "
                + "sa position/rotation/couche/échelle, sans "
                + "régénérer ni déplacer. kind = morceau du "
                + "catalogue DevLayoutCatalog.")
    }

    /// Encodage canonique : clés triées, lisible, stable.
    func encoded() -> Data? {
        var copy = self
        copy.validation = DevLayoutCatalog.validate(copy)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try? encoder.encode(copy)
    }

    /// Décodage validé : format, version, bornes, types connus,
    /// identifiants uniques. Refus propre, jamais de crash.
    static func decoded(_ data: Data) -> DevLayoutDocument? {
        guard data.count < 8 * 1024 * 1024,
              let doc = try? JSONDecoder().decode(
                DevLayoutDocument.self, from: data),
              doc.format == "VoxelMoucheDevLayout",
              doc.version == 1,
              doc.mapWidthMeters > 0, doc.mapDepthMeters > 0,
              doc.pieces.count <= 4000 else { return nil }
        var ids = Set<String>()
        for piece in doc.pieces {
            guard DevLayoutCatalog.definition(kind: piece.kind) != nil,
                  !ids.contains(piece.id),
                  piece.position.x >= -20,
                  piece.position.x <= doc.mapWidthMeters + 20,
                  piece.position.z >= -20,
                  piece.position.z <= doc.mapDepthMeters + 20,
                  piece.position.y >= -4, piece.position.y <= 24,
                  piece.layer >= 0, piece.layer <= 3,
                  piece.scale >= 0.4, piece.scale <= 3
            else { return nil }
            ids.insert(piece.id)
        }
        return doc
    }
}

struct DevLayoutDefinition {
    var kind: String
    var category: String
    var title: String
    var footprint: SIMD2<Float>   // mètres x/z à échelle 1
    var height: Float
    var color: SIMD4<Float>
    var solid: Bool = true
}

enum DevLayoutCatalog {
    static let categories = [
        "Meubles", "Bâtiments", "Props", "Véhicules", "Butins",
        "Portes", "Lumières", "Végétation", "Routes", "Ponts",
    ]

    private static func def(_ kind: String, _ category: String,
                            _ title: String, _ w: Float, _ d: Float,
                            _ h: Float, _ color: SIMD4<Float>,
                            solid: Bool = true) -> DevLayoutDefinition {
        DevLayoutDefinition(kind: kind, category: category, title: title,
                            footprint: SIMD2(w, d), height: h,
                            color: color, solid: solid)
    }

    static let all: [DevLayoutDefinition] = [
        // Meubles
        def("table", "Meubles", "Table", 1.8, 1.0, 0.8, SIMD4(0.72, 0.52, 0.32, 1)),
        def("chaise", "Meubles", "Chaise", 0.55, 0.55, 0.95, SIMD4(0.45, 0.35, 0.55, 1)),
        def("canape", "Meubles", "Canapé", 2.4, 1.0, 0.9, SIMD4(0.45, 0.35, 0.55, 1)),
        def("lit", "Meubles", "Lit", 1.6, 2.2, 0.7, SIMD4(0.957, 0.957, 0.941, 1)),
        def("armoire", "Meubles", "Armoire", 1.6, 0.7, 2.3, SIMD4(0.45, 0.30, 0.17, 1)),
        def("comptoir", "Meubles", "Comptoir", 2.6, 0.9, 1.1, SIMD4(0.165, 0.184, 0.200, 1)),
        def("etagere", "Meubles", "Étagère", 2.0, 0.5, 2.1, SIMD4(0.55, 0.35, 0.60, 1)),
        def("bureau-pc", "Meubles", "Bureau + PC", 1.8, 0.9, 1.25, SIMD4(0.043, 0.051, 0.055, 1)),
        def("coffre", "Meubles", "Coffre", 1.1, 0.8, 0.8, SIMD4(0.541, 0.573, 0.600, 1)),
        // Bâtiments
        def("maison", "Bâtiments", "Maison", 12, 10, 6.5, SIMD4(0.92, 0.90, 0.85, 1)),
        def("boutique", "Bâtiments", "Boutique", 14, 10, 5.5, SIMD4(0.62, 0.30, 0.22, 1)),
        def("hangar", "Bâtiments", "Hangar", 24, 16, 8, SIMD4(0.45, 0.48, 0.52, 1)),
        def("tour", "Bâtiments", "Tour", 10, 10, 18, SIMD4(0.62, 0.62, 0.64, 1)),
        def("villa", "Bâtiments", "Villa", 28, 18, 9, SIMD4(0.88, 0.87, 0.84, 1)),
        def("phare", "Bâtiments", "Phare", 7, 7, 16, SIMD4(0.80, 0.18, 0.16, 1)),
        def("mur", "Bâtiments", "Mur", 6, 0.4, 3, SIMD4(0.62, 0.30, 0.22, 1)),
        def("escalier", "Bâtiments", "Escalier", 1.6, 5.5, 3.2, SIMD4(0.70, 0.70, 0.68, 1)),
        // Props
        def("caisse-prop", "Props", "Caisse", 1.2, 1.2, 1.2, SIMD4(0.72, 0.52, 0.32, 1)),
        def("conteneur", "Props", "Conteneur", 6.1, 2.4, 2.6, SIMD4(0.18, 0.32, 0.75, 1)),
        def("pneus", "Props", "Pile de pneus", 1.0, 1.0, 1.4, SIMD4(0.08, 0.08, 0.09, 1)),
        def("bonbonne", "Props", "Bonbonne propane", 0.7, 0.7, 1.3, SIMD4(0.80, 0.18, 0.16, 1)),
        def("rocher", "Props", "Rocher", 2.4, 2.4, 1.8, SIMD4(0.52, 0.52, 0.55, 1)),
        def("panneau", "Props", "Panneau", 1.6, 0.3, 2.4, SIMD4(1, 0.353, 0, 1)),
        def("camera", "Props", "Caméra", 0.5, 0.5, 0.4, SIMD4(0.043, 0.051, 0.055, 1), solid: false),
        def("alarme", "Props", "Panneau alarme", 0.6, 0.25, 0.8, SIMD4(0.90, 0.15, 0.12, 1), solid: false),
        // Véhicules
        def("voiture", "Véhicules", "Voiture", 4.7, 1.8, 1.5, SIMD4(0.18, 0.32, 0.75, 1)),
        def("sportive", "Véhicules", "Sportive", 4.5, 1.9, 1.25, SIMD4(0.80, 0.18, 0.16, 1)),
        def("van", "Véhicules", "Van", 5.3, 2.1, 2.1, SIMD4(0.957, 0.957, 0.941, 1)),
        def("bateau", "Véhicules", "Bateau", 7.2, 2.6, 2.2, SIMD4(0.957, 0.957, 0.941, 1)),
        def("fourgon-police", "Véhicules", "Fourgon police", 5.3, 2.1, 2.2, SIMD4(0.10, 0.22, 0.65, 1)),
        // Butins (modèles LootModels)
        def("butin-tableau", "Butins", "Tableau à voler", 1.15, 0.3, 1.45, SIMD4(1.00, 0.78, 0.25, 1), solid: false),
        def("butin-lingot", "Butins", "Lingot", 0.65, 0.5, 0.55, SIMD4(1.00, 0.78, 0.25, 1), solid: false),
        def("butin-disque", "Butins", "Disque dur", 0.65, 0.5, 0.55, SIMD4(0, 0.85, 1, 1), solid: false),
        def("butin-caisse", "Butins", "Caisse à voler", 0.8, 0.8, 0.75, SIMD4(1, 0.353, 0, 1), solid: false),
        def("butin-trophee", "Butins", "Trophée", 0.65, 0.55, 0.9, SIMD4(1.00, 0.78, 0.25, 1), solid: false),
        def("butin-preuve", "Butins", "Preuve", 0.65, 0.5, 0.4, SIMD4(0, 0.85, 1, 1), solid: false),
        def("butin-cle", "Butins", "Clé", 0.55, 0.4, 0.5, SIMD4(1.00, 0.78, 0.25, 1), solid: false),
        def("butin-serveur", "Butins", "Serveur", 0.9, 0.7, 1.3, SIMD4(0.043, 0.051, 0.055, 1)),
        def("butin-reserve", "Butins", "Réserve preuves", 0.9, 0.7, 0.8, SIMD4(0.541, 0.573, 0.600, 1)),
        // Portes / lumières / végétation / routes / ponts
        def("porte", "Portes", "Porte 0,9×2,2", 1.1, 0.35, 2.2, SIMD4(0.45, 0.30, 0.17, 1), solid: false),
        def("porte-garage", "Portes", "Porte garage", 3.4, 0.4, 2.8, SIMD4(0.541, 0.573, 0.600, 1), solid: false),
        def("lampadaire", "Lumières", "Lampadaire", 0.45, 0.45, 4.5, SIMD4(1.00, 0.80, 0.22, 1)),
        def("lampe", "Lumières", "Lampe", 0.4, 0.4, 1.6, SIMD4(1.00, 0.80, 0.22, 1), solid: false),
        def("gyrophare", "Lumières", "Gyrophare", 0.5, 0.5, 1.1, SIMD4(0.18, 0.32, 0.75, 1), solid: false),
        def("arbre", "Végétation", "Arbre", 2.6, 2.6, 6, SIMD4(0.22, 0.50, 0.22, 1)),
        def("haie", "Végétation", "Haie", 4, 0.8, 1.1, SIMD4(0.16, 0.42, 0.20, 1)),
        def("palmier", "Végétation", "Palmier", 3, 3, 7, SIMD4(0.30, 0.62, 0.25, 1)),
        def("route", "Routes", "Route 12 m", 12, 7, 0.12, SIMD4(0.22, 0.22, 0.24, 1), solid: false),
        def("trottoir", "Routes", "Trottoir", 12, 2.4, 0.18, SIMD4(0.70, 0.70, 0.68, 1), solid: false),
        def("parking", "Routes", "Parking", 14, 10, 0.12, SIMD4(0.35, 0.35, 0.37, 1), solid: false),
        def("pont", "Ponts", "Pont 24 m", 24, 8, 1.2, SIMD4(0.62, 0.62, 0.64, 1), solid: false),
        def("ponton", "Ponts", "Ponton", 14, 3, 0.5, SIMD4(0.72, 0.52, 0.32, 1), solid: false),
        def("passerelle", "Ponts", "Passerelle", 10, 2.2, 0.6, SIMD4(0.541, 0.573, 0.600, 1), solid: false),
    ]

    static func definition(kind: String) -> DevLayoutDefinition? {
        all.first { $0.kind == kind }
    }

    /// Emprise orientée approchée en AABB (rotation incluse).
    static func bounds(of piece: DevLayoutPiece,
                       inflate: Float = 0) -> MapRect {
        guard let def = definition(kind: piece.kind) else {
            return MapRect(minX: piece.position.x, maxX: piece.position.x,
                           minZ: piece.position.z, maxZ: piece.position.z)
        }
        let w = def.footprint.x * piece.scale
        let d = def.footprint.y * piece.scale
        let c = abs(cos(piece.rotationY))
        let s = abs(sin(piece.rotationY))
        let hw = (w * c + d * s) / 2 + inflate
        let hd = (w * s + d * c) / 2 + inflate
        return MapRect(minX: piece.position.x - hw,
                       maxX: piece.position.x + hw,
                       minZ: piece.position.z - hd,
                       maxZ: piece.position.z + hd)
    }

    /// Validation d'agencement : bornes, chevauchements solides
    /// même couche, dégagement des portes (circulation 1,2 m).
    static func validate(_ doc: DevLayoutDocument) -> [String] {
        var issues: [String] = []
        for piece in doc.pieces {
            let b = bounds(of: piece)
            if b.minX < 0 || b.minZ < 0
                || b.maxX > doc.mapWidthMeters
                || b.maxZ > doc.mapDepthMeters {
                issues.append("\(piece.name) : hors map")
            }
        }
        for i in doc.pieces.indices {
            for j in doc.pieces.indices where j > i {
                let a = doc.pieces[i]
                let b = doc.pieces[j]
                guard a.layer == b.layer,
                      let da = definition(kind: a.kind),
                      let db = definition(kind: b.kind),
                      da.solid, db.solid,
                      bounds(of: a).intersects(bounds(of: b))
                else { continue }
                issues.append("\(a.name) chevauche \(b.name)")
                if issues.count >= 40 { return issues }
            }
        }
        for door in doc.pieces where door.category == "Portes" {
            let clear = bounds(of: door, inflate: 1.2)
            for other in doc.pieces where other.id != door.id
                && other.layer == door.layer {
                guard let def = definition(kind: other.kind),
                      def.solid,
                      other.category != "Routes",
                      other.category != "Ponts",
                      clear.intersects(bounds(of: other))
                else { continue }
                issues.append(
                    "\(other.name) bloque la circulation de \(door.name)")
                if issues.count >= 40 { return issues }
            }
        }
        return issues
    }

    /// Rendu 3D des pièces posées (aperçu dans le monde) : corps
    /// principal + détails lisibles par catégorie, culling 180 m,
    /// plafond 900 boîtes pour protéger le budget renderer.
    static func boxes(document: DevLayoutDocument,
                      cameraPos: SIMD3<Float>) -> [BoxInstance] {
        var out: [BoxInstance] = []
        for piece in document.pieces {
            let dx = piece.position.x - cameraPos.x
            let dz = piece.position.z - cameraPos.z
            guard dx * dx + dz * dz <= 180 * 180,
                  let def = definition(kind: piece.kind)
            else { continue }
            let s = piece.scale
            let base = SIMD3<Float>(piece.position.x,
                                    piece.position.y,
                                    piece.position.z)
            func part(_ x: Float, _ y: Float, _ z: Float,
                      _ sx: Float, _ sy: Float, _ sz: Float,
                      _ color: SIMD4<Float>, emissive: Float = 0) {
                let local = SIMD3<Float>(x * s, y * s, z * s)
                let rotated = SIMD3<Float>(
                    local.x * cos(piece.rotationY)
                        + local.z * sin(piece.rotationY),
                    local.y,
                    -local.x * sin(piece.rotationY)
                        + local.z * cos(piece.rotationY))
                out.append(BoxInstance(
                    center: base + rotated,
                    size: SIMD3(sx * s, sy * s, sz * s),
                    yaw: piece.rotationY, pitch: 0,
                    color: color, emissive: emissive))
            }
            let ink = SIMD4<Float>(0.043, 0.051, 0.055, 1)
            let paper = SIMD4<Float>(0.957, 0.957, 0.941, 1)
            let orange = SIMD4<Float>(1, 0.353, 0, 1)
            if piece.category == "Butins" {
                let lootKind: LootModelKind
                switch piece.kind {
                case "butin-tableau": lootKind = .painting
                case "butin-lingot": lootKind = .ingot
                case "butin-disque": lootKind = .drive
                case "butin-trophee": lootKind = .trophy
                case "butin-preuve": lootKind = .evidence
                case "butin-cle": lootKind = .key
                case "butin-serveur": lootKind = .server
                case "butin-reserve": lootKind = .reserve
                default: lootKind = .crate
                }
                let item = LootItem(
                    pos: base + SIMD3(0, lootKind.centerAboveSupport * s, 0),
                    name: piece.name, value: 0,
                    kind: lootKind, yaw: piece.rotationY)
                out.append(contentsOf: LootModels.boxes(
                    item: item, time: 0, isObjective: false))
                continue
            }
            // Corps principal posé au sol.
            part(0, def.height / 2, 0,
                 def.footprint.x, def.height, def.footprint.y, def.color)
            // Liseré Plan de casse + face avant orange.
            part(0, 0.05, 0, def.footprint.x + 0.14, 0.09,
                 def.footprint.y + 0.14, orange, emissive: 0.25)
            part(0, def.height * 0.62, def.footprint.y / 2 + 0.03,
                 min(def.footprint.x * 0.55, 2.2), def.height * 0.28,
                 0.06, paper, emissive: 0.12)
            switch piece.category {
            case "Bâtiments":
                part(0, def.height + 0.22, 0, def.footprint.x + 0.5,
                     0.42, def.footprint.y + 0.5, ink)
                part(0, 1.1, def.footprint.y / 2 + 0.05, 1.0, 2.2,
                     0.08, ink)
            case "Véhicules":
                part(0, def.height + 0.28, -def.footprint.y * 0.08,
                     def.footprint.x * 0.52, 0.55,
                     def.footprint.y * 0.82, ink)
                for wx in [-0.36, 0.36] as [Float] {
                    for wz in [-0.42, 0.42] as [Float] {
                        part(def.footprint.x * wx, 0.32,
                             def.footprint.y * wz, 0.62, 0.62, 0.24, ink)
                    }
                }
            case "Lumières":
                part(0, def.height + 0.18, 0, 0.42, 0.34, 0.42,
                     def.color, emissive: 1.2)
            case "Végétation":
                part(0, def.height * 0.78, 0, def.footprint.x,
                     def.height * 0.5, def.footprint.y, def.color)
                part(0, def.height * 0.32, 0, 0.34,
                     def.height * 0.64, 0.34,
                     SIMD4(0.38, 0.26, 0.15, 1))
            case "Routes":
                part(0, 0.16, 0, def.footprint.x * 0.92, 0.05,
                     0.22, paper, emissive: 0.15)
            case "Ponts":
                part(0, def.height + 0.35, def.footprint.y / 2,
                     def.footprint.x, 0.14, 0.14, orange)
                part(0, def.height + 0.35, -def.footprint.y / 2,
                     def.footprint.x, 0.14, 0.14, orange)
            case "Portes":
                part(0, def.height / 2, 0.10, def.footprint.x * 0.82,
                     def.height * 0.92, 0.08, paper)
                part(def.footprint.x * 0.32, def.height * 0.48, 0.18,
                     0.12, 0.12, 0.08, orange, emissive: 0.5)
            default:
                break
            }
            if out.count >= 900 { return Array(out.prefix(900)) }
        }
        return out
    }
}

enum DevLayoutStore {
    static var draftURL: URL {
        UserStorage.ensureDirectories()
        return UserStorage.exports.appendingPathComponent(
            "dev-layout-brouillon.vmlayout.json")
    }
    static func loadDraft() -> DevLayoutDocument {
        if let data = try? Data(contentsOf: draftURL),
           let doc = DevLayoutDocument.decoded(data) {
            return doc
        }
        return .empty()
    }
    @discardableResult
    static func saveDraft(_ doc: DevLayoutDocument) -> Bool {
        guard let data = doc.encoded() else { return false }
        return (try? data.write(to: draftURL, options: .atomic)) != nil
    }
    /// Bouton Extraire : fichier horodaté dans Exports, prêt à
    /// partager à l'agent tel quel.
    static func writeExtraction(_ doc: DevLayoutDocument) -> URL? {
        UserStorage.ensureDirectories()
        guard let data = doc.encoded() else { return nil }
        let stamp = Int(Date().timeIntervalSince1970)
        let url = UserStorage.exports.appendingPathComponent(
            "voxelmouche-layout-\(stamp).vmlayout.json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - Vue éditeur dev (vue dessus + aperçu 3D)

final class DevLayoutEditorView: UIView {
    var onClose: (() -> Void)?
    var onExtract: ((DevLayoutDocument) -> Void)?
    var onImportRequest: (() -> Void)?
    var onDocumentChanged: ((DevLayoutDocument) -> Void)?

    private(set) var document: DevLayoutDocument
    private var selectedID: String?
    private var paletteKind: String = "table"
    private var centerMeters = SIMD2<Float>(944, 745)
    private var pointsPerMeter: CGFloat = 2.2
    private var layerIndex = 0
    private var snapEnabled = true
    private var undoStack: [DevLayoutDocument] = []
    private var redoStack: [DevLayoutDocument] = []
    private var preview3D = false

    private let canvas = DevLayoutCanvasView()
    private let topBar = UIView()
    private let paletteScroll = UIScrollView()
    private let paletteStack = UIStackView()
    private let actionBar = UIView()
    private let statusLabel = UILabel()
    private let selectedLabel = UILabel()
    private var paletteButtons: [UIButton] = []
    private var previewButton: UIButton?
    private var dragPieceID: String?
    private var dragStartCenter = SIMD2<Float>(0, 0)
    private var dragStartPoint = CGPoint.zero
    private var dragMoved = false
    private var pinchStartScale: CGFloat = 2.2

    init(document: DevLayoutDocument) {
        self.document = document
        super.init(frame: .zero)
        backgroundColor = .clear
        buildUI()
        refresh()
    }
    required init?(coder: NSCoder) { nil }

    /// En aperçu 3D, seuls les panneaux captent les touches :
    /// le jeu reste jouable dessous pour vérifier l'agencement.
    override func hitTest(_ point: CGPoint, with event: UIEvent?)
        -> UIView? {
        guard preview3D else { return super.hitTest(point, with: event) }
        for sub in [topBar, actionBar] {
            let local = convert(point, to: sub)
            if sub.bounds.contains(local) {
                return sub.hitTest(local, with: event)
            }
        }
        return nil
    }

    func open(centeredAt pos: SIMD3<Float>) {
        centerMeters = SIMD2(pos.x, pos.z)
        isHidden = false
        preview3D = false
        applyPreviewMode()
        refresh()
    }

    func setDocument(_ doc: DevLayoutDocument) {
        pushUndo()
        document = doc
        selectedID = nil
        persist()
        refresh()
    }

    // MARK: Construction UI

    private func makeButton(_ title: String, primary: Bool = false)
        -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title.uppercased(), for: .normal)
        b.titleLabel?.font = .monospacedSystemFont(
            ofSize: 11, weight: .bold)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.titleLabel?.minimumScaleFactor = 0.7
        b.setTitleColor(primary ? .black : .white, for: .normal)
        b.backgroundColor = primary
            ? UIColor(red: 1, green: 0.353, blue: 0, alpha: 1)
            : UIColor(white: 0.10, alpha: 0.92)
        b.layer.borderWidth = 1
        b.layer.borderColor = UIColor.white.withAlphaComponent(0.55).cgColor
        b.contentEdgeInsets = UIEdgeInsets(
            top: 5, left: 7, bottom: 5, right: 7)
        return b
    }

    private func buildUI() {
        // Barre du haut : titre, statut, actions fichier.
        topBar.backgroundColor = UIColor(white: 0.05, alpha: 0.94)
        topBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(topBar)
        let title = UILabel()
        title.text = "ÉDITEUR DEV — AGENCEMENT"
        title.font = .monospacedSystemFont(ofSize: 14, weight: .black)
        title.textColor = .white
        statusLabel.font = .monospacedSystemFont(ofSize: 10, weight: .bold)
        statusLabel.textColor = UIColor(red: 1, green: 0.353, blue: 0, alpha: 1)
        statusLabel.numberOfLines = 2
        let topStack = UIStackView(arrangedSubviews: [title, statusLabel])
        topStack.axis = .vertical
        topStack.spacing = 2
        let close = makeButton("Fermer")
        close.addTarget(self, action: #selector(closeTapped),
                        for: .touchUpInside)
        let preview = makeButton("Vue 3D", primary: true)
        preview.addTarget(self, action: #selector(previewTapped),
                          for: .touchUpInside)
        previewButton = preview
        let importButton = makeButton("Importer")
        importButton.addTarget(self, action: #selector(importTapped),
                               for: .touchUpInside)
        let extract = makeButton("Extraire", primary: true)
        extract.addTarget(self, action: #selector(extractTapped),
                          for: .touchUpInside)
        let topRow = UIStackView(arrangedSubviews: [
            topStack, preview, importButton, extract, close])
        topRow.axis = .horizontal
        topRow.spacing = 7
        topRow.alignment = .center
        topRow.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(topRow)
        NSLayoutConstraint.activate([
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            topBar.topAnchor.constraint(equalTo: topAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 58),
            topRow.leadingAnchor.constraint(
                equalTo: topBar.leadingAnchor, constant: 10),
            topRow.trailingAnchor.constraint(
                equalTo: topBar.trailingAnchor, constant: -10),
            topRow.centerYAnchor.constraint(
                equalTo: topBar.centerYAnchor),
        ])

        // Palette de morceaux prêts, par catégorie.
        paletteScroll.backgroundColor = UIColor(white: 0.05, alpha: 0.92)
        paletteScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(paletteScroll)
        paletteStack.axis = .vertical
        paletteStack.spacing = 5
        paletteStack.translatesAutoresizingMaskIntoConstraints = false
        paletteScroll.addSubview(paletteStack)
        for category in DevLayoutCatalog.categories {
            let header = UILabel()
            header.text = category.uppercased()
            header.font = .monospacedSystemFont(ofSize: 10, weight: .black)
            header.textColor = UIColor(
                red: 1, green: 0.353, blue: 0, alpha: 1)
            paletteStack.addArrangedSubview(header)
            for def in DevLayoutCatalog.all
            where def.category == category {
                let b = makeButton(def.title)
                b.tag = DevLayoutCatalog.all.firstIndex {
                    $0.kind == def.kind
                } ?? 0
                b.addTarget(self, action: #selector(paletteTapped(_:)),
                            for: .touchUpInside)
                paletteButtons.append(b)
                paletteStack.addArrangedSubview(b)
            }
        }
        NSLayoutConstraint.activate([
            paletteScroll.leadingAnchor.constraint(
                equalTo: leadingAnchor),
            paletteScroll.topAnchor.constraint(
                equalTo: topBar.bottomAnchor),
            paletteScroll.bottomAnchor.constraint(
                equalTo: bottomAnchor, constant: -64),
            paletteScroll.widthAnchor.constraint(equalToConstant: 168),
            paletteStack.leadingAnchor.constraint(
                equalTo: paletteScroll.contentLayoutGuide.leadingAnchor,
                constant: 7),
            paletteStack.trailingAnchor.constraint(
                equalTo: paletteScroll.contentLayoutGuide.trailingAnchor,
                constant: -7),
            paletteStack.topAnchor.constraint(
                equalTo: paletteScroll.contentLayoutGuide.topAnchor,
                constant: 7),
            paletteStack.bottomAnchor.constraint(
                equalTo: paletteScroll.contentLayoutGuide.bottomAnchor,
                constant: -7),
            paletteStack.widthAnchor.constraint(
                equalTo: paletteScroll.frameLayoutGuide.widthAnchor,
                constant: -14),
        ])

        // Canvas vue dessus.
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.backgroundColor = UIColor(
            red: 0.07, green: 0.10, blue: 0.09, alpha: 0.96)
        addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(
                equalTo: paletteScroll.trailingAnchor),
            canvas.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvas.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            canvas.bottomAnchor.constraint(
                equalTo: bottomAnchor, constant: -64),
        ])
        let tap = UITapGestureRecognizer(
            target: self, action: #selector(canvasTapped(_:)))
        canvas.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(
            target: self, action: #selector(canvasPanned(_:)))
        canvas.addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(
            target: self, action: #selector(canvasPinched(_:)))
        canvas.addGestureRecognizer(pinch)

        // Barre d'actions sélection.
        actionBar.backgroundColor = UIColor(white: 0.05, alpha: 0.94)
        actionBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionBar)
        selectedLabel.font = .monospacedSystemFont(
            ofSize: 10, weight: .bold)
        selectedLabel.textColor = .white
        selectedLabel.numberOfLines = 2
        selectedLabel.widthAnchor.constraint(
            equalToConstant: 210).isActive = true
        let actions: [(String, Selector)] = [
            ("↩", #selector(undoTapped)),
            ("↪", #selector(redoTapped)),
            ("Rotation", #selector(rotateTapped)),
            ("Dupliquer", #selector(duplicateTapped)),
            ("Supprimer", #selector(deleteTapped)),
            ("Hauteur +", #selector(heightUpTapped)),
            ("Hauteur −", #selector(heightDownTapped)),
            ("Couche", #selector(layerTapped)),
            ("Taille +", #selector(scaleUpTapped)),
            ("Taille −", #selector(scaleDownTapped)),
            ("Aimant", #selector(snapTapped)),
            ("Zoom +", #selector(zoomInTapped)),
            ("Zoom −", #selector(zoomOutTapped)),
        ]
        var views: [UIView] = [selectedLabel]
        for (title, selector) in actions {
            let b = makeButton(title)
            b.addTarget(self, action: selector, for: .touchUpInside)
            views.append(b)
        }
        let actionScroll = UIScrollView()
        actionScroll.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(actionScroll)
        let actionStack = UIStackView(arrangedSubviews: views)
        actionStack.axis = .horizontal
        actionStack.spacing = 6
        actionStack.alignment = .center
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        actionScroll.addSubview(actionStack)
        NSLayoutConstraint.activate([
            actionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            actionBar.heightAnchor.constraint(equalToConstant: 64),
            actionScroll.leadingAnchor.constraint(
                equalTo: actionBar.leadingAnchor, constant: 8),
            actionScroll.trailingAnchor.constraint(
                equalTo: actionBar.trailingAnchor, constant: -8),
            actionScroll.topAnchor.constraint(
                equalTo: actionBar.topAnchor),
            actionScroll.bottomAnchor.constraint(
                equalTo: actionBar.bottomAnchor),
            actionStack.leadingAnchor.constraint(
                equalTo: actionScroll.contentLayoutGuide.leadingAnchor),
            actionStack.trailingAnchor.constraint(
                equalTo: actionScroll.contentLayoutGuide.trailingAnchor),
            actionStack.centerYAnchor.constraint(
                equalTo: actionScroll.frameLayoutGuide.centerYAnchor),
            actionStack.heightAnchor.constraint(
                equalTo: actionScroll.frameLayoutGuide.heightAnchor),
        ])
    }

    // MARK: État / persistance

    private func pushUndo() {
        undoStack.append(document)
        if undoStack.count > 50 { undoStack.removeFirst() }
        redoStack.removeAll()
    }
    private func persist() {
        document.modifiedAt = Date().timeIntervalSince1970
        document.validation = DevLayoutCatalog.validate(document)
        DevLayoutStore.saveDraft(document)
        onDocumentChanged?(document)
    }
    private func mutate(_ change: () -> Void) {
        pushUndo()
        change()
        persist()
        refresh()
    }
    private var selectedPiece: DevLayoutPiece? {
        document.pieces.first { $0.id == selectedID }
    }
    private func refresh() {
        canvas.document = document
        canvas.centerMeters = centerMeters
        canvas.pointsPerMeter = pointsPerMeter
        canvas.selectedID = selectedID
        canvas.layerFilter = layerIndex
        canvas.setNeedsDisplay()
        let issues = DevLayoutCatalog.validate(document)
        statusLabel.text = "\(document.pieces.count) pièce(s) · "
            + "couche \(layerIndex) · aimant \(snapEnabled ? "oui" : "non") · "
            + (issues.isEmpty ? "validation OK"
               : "\(issues.count) alerte(s) : \(issues.first ?? "")")
        if let piece = selectedPiece,
           let def = DevLayoutCatalog.definition(kind: piece.kind) {
            selectedLabel.text = "\(piece.name)\n\(def.category) · "
                + "x \(Int(piece.position.x)) z \(Int(piece.position.z)) "
                + "y \(String(format: "%.1f", piece.position.y)) · "
                + "\(Int(piece.rotationY * 180 / .pi))° · "
                + "échelle \(String(format: "%.2f", piece.scale))"
        } else {
            let def = DevLayoutCatalog.definition(kind: paletteKind)
            selectedLabel.text = "Palette : \(def?.title ?? paletteKind)\n"
                + "Toucher le plan pour poser · glisser pour déplacer"
        }
        for button in paletteButtons {
            let active = DevLayoutCatalog.all.indices
                .contains(button.tag)
                && DevLayoutCatalog.all[button.tag].kind == paletteKind
            button.backgroundColor = active
                ? UIColor(red: 1, green: 0.353, blue: 0, alpha: 1)
                : UIColor(white: 0.10, alpha: 0.92)
            button.setTitleColor(active ? .black : .white, for: .normal)
        }
    }
    private func applyPreviewMode() {
        canvas.isHidden = preview3D
        paletteScroll.isHidden = preview3D
        previewButton?.setTitle(
            preview3D ? "VUE DESSUS" : "VUE 3D", for: .normal)
        if preview3D {
            statusLabel.text = "Aperçu 3D — pièces posées dans le monde"
        } else {
            refresh()
        }
    }

    // MARK: Coordonnées plan

    private func worldPoint(from viewPoint: CGPoint) -> SIMD2<Float> {
        let dx = Float((viewPoint.x - canvas.bounds.midX)
                       / pointsPerMeter)
        let dz = Float((viewPoint.y - canvas.bounds.midY)
                       / pointsPerMeter)
        var p = SIMD2(centerMeters.x + dx, centerMeters.y + dz)
        if snapEnabled {
            p.x = (p.x * 2).rounded() / 2
            p.y = (p.y * 2).rounded() / 2
        }
        return p
    }
    private func piece(at p: SIMD2<Float>) -> DevLayoutPiece? {
        document.pieces.reversed().first {
            $0.layer == layerIndex
                && DevLayoutCatalog.bounds(of: $0, inflate: 0.35)
                    .contains(x: p.x, z: p.y)
        }
    }
    private func defaultY(for def: DevLayoutDefinition) -> Float {
        if def.category == "Butins" {
            return World.groundMeters + 0.1
        }
        return World.groundMeters
    }
    private func place(kind: String, at p: SIMD2<Float>) {
        guard let def = DevLayoutCatalog.definition(kind: kind)
        else { return }
        let count = document.pieces.filter { $0.kind == kind }.count + 1
        var metadata: [String: String] = [:]
        if def.category == "Butins" {
            metadata["value"] = "1000"
            metadata["lootKind"] = kind.replacingOccurrences(
                of: "butin-", with: "")
        }
        if def.category == "Véhicules" {
            metadata["drivable"] = "true"
        }
        if def.category == "Portes" {
            metadata["openable"] = "true"
        }
        let piece = DevLayoutPiece(
            id: UUID().uuidString, kind: kind, category: def.category,
            name: "\(def.title) \(count)",
            position: Vec3Data(SIMD3(p.x, defaultY(for: def), p.y)),
            rotationY: 0, layer: layerIndex, scale: 1, metadata: metadata)
        mutate {
            document.pieces.append(piece)
            selectedID = piece.id
        }
    }

    // MARK: Gestes canvas

    @objc private func canvasTapped(_ gesture: UITapGestureRecognizer) {
        let p = worldPoint(from: gesture.location(in: canvas))
        if let hit = piece(at: p) {
            selectedID = hit.id
            refresh()
        } else {
            place(kind: paletteKind, at: p)
        }
    }
    @objc private func canvasPanned(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: canvas)
        switch gesture.state {
        case .began:
            dragMoved = false
            dragStartPoint = point
            dragStartCenter = centerMeters
            let p = worldPoint(from: point)
            if let hit = piece(at: p) {
                selectedID = hit.id
                dragPieceID = hit.id
                pushUndo()
            } else {
                dragPieceID = nil
            }
        case .changed:
            dragMoved = true
            if let id = dragPieceID,
               let index = document.pieces.firstIndex(
                where: { $0.id == id }) {
                let p = worldPoint(from: point)
                document.pieces[index].position.x = p.x
                document.pieces[index].position.z = p.y
                refresh()
            } else {
                let dx = Float((point.x - dragStartPoint.x)
                               / pointsPerMeter)
                let dz = Float((point.y - dragStartPoint.y)
                               / pointsPerMeter)
                centerMeters = SIMD2(dragStartCenter.x - dx,
                               dragStartCenter.y - dz)
                refresh()
            }
        case .ended, .cancelled:
            if dragPieceID != nil {
                if dragMoved {
                    persist()
                } else {
                    _ = undoStack.popLast()
                }
            }
            dragPieceID = nil
            refresh()
        default:
            break
        }
    }
    @objc private func canvasPinched(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began {
            pinchStartScale = pointsPerMeter
        }
        pointsPerMeter = min(14, max(0.18,
                                     pinchStartScale * gesture.scale))
        refresh()
    }

    // MARK: Actions

    @objc private func paletteTapped(_ sender: UIButton) {
        guard DevLayoutCatalog.all.indices.contains(sender.tag)
        else { return }
        paletteKind = DevLayoutCatalog.all[sender.tag].kind
        selectedID = nil
        refresh()
    }
    @objc private func closeTapped() {
        persist()
        isHidden = true
        onClose?()
    }
    @objc private func previewTapped() {
        preview3D = !preview3D
        applyPreviewMode()
    }
    @objc private func importTapped() { onImportRequest?() }
    @objc private func extractTapped() {
        persist()
        onExtract?(document)
    }
    @objc private func undoTapped() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        document = previous
        selectedID = nil
        persist()
        refresh()
    }
    @objc private func redoTapped() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
        selectedID = nil
        persist()
        refresh()
    }
    @objc private func rotateTapped() {
        guard let id = selectedID else { return }
        mutate {
            if let i = document.pieces.firstIndex(
                where: { $0.id == id }) {
                document.pieces[i].rotationY += Float.pi / 12
                if document.pieces[i].rotationY > Float.pi * 2 {
                    document.pieces[i].rotationY -= Float.pi * 2
                }
            }
        }
    }
    @objc private func duplicateTapped() {
        guard let piece = selectedPiece else { return }
        var copy = piece
        copy.id = UUID().uuidString
        copy.name = piece.name + " copie"
        copy.position.x += 2
        copy.position.z += 2
        mutate {
            document.pieces.append(copy)
            selectedID = copy.id
        }
    }
    @objc private func deleteTapped() {
        guard let id = selectedID else { return }
        mutate {
            document.pieces.removeAll { $0.id == id }
            selectedID = nil
        }
    }
    @objc private func heightUpTapped() { adjustHeight(0.5) }
    @objc private func heightDownTapped() { adjustHeight(-0.5) }
    private func adjustHeight(_ delta: Float) {
        guard let id = selectedID else { return }
        mutate {
            if let i = document.pieces.firstIndex(
                where: { $0.id == id }) {
                document.pieces[i].position.y = min(
                    24, max(-4, document.pieces[i].position.y + delta))
            }
        }
    }
    @objc private func layerTapped() {
        layerIndex = (layerIndex + 1) % 4
        if let id = selectedID {
            mutate {
                if let i = document.pieces.firstIndex(
                    where: { $0.id == id }) {
                    document.pieces[i].layer = layerIndex
                }
            }
        } else {
            refresh()
        }
    }
    @objc private func scaleUpTapped() { adjustScale(1.1) }
    @objc private func scaleDownTapped() { adjustScale(0.9) }
    private func adjustScale(_ factor: Float) {
        guard let id = selectedID else { return }
        mutate {
            if let i = document.pieces.firstIndex(
                where: { $0.id == id }) {
                document.pieces[i].scale = min(
                    3, max(0.4, document.pieces[i].scale * factor))
            }
        }
    }
    @objc private func snapTapped() {
        snapEnabled = !snapEnabled
        refresh()
    }
    @objc private func zoomInTapped() {
        pointsPerMeter = min(14, pointsPerMeter * 1.35)
        refresh()
    }
    @objc private func zoomOutTapped() {
        pointsPerMeter = max(0.18, pointsPerMeter / 1.35)
        refresh()
    }
}

/// Plan vue dessus : grille 10 m, bornes map, pièces orientées.
final class DevLayoutCanvasView: UIView {
    var document: DevLayoutDocument?
    var centerMeters = SIMD2<Float>(944, 745)
    var pointsPerMeter: CGFloat = 2.2
    var selectedID: String?
    var layerFilter = 0

    private func point(x: Float, z: Float) -> CGPoint {
        CGPoint(
            x: bounds.midX + CGFloat(x - centerMeters.x) * pointsPerMeter,
            y: bounds.midY + CGFloat(z - centerMeters.y) * pointsPerMeter)
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setFillColor(UIColor(
            red: 0.07, green: 0.10, blue: 0.09, alpha: 1).cgColor)
        ctx.fill(bounds)
        // Grille 10 m / 50 m.
        let minX = centerMeters.x - Float(bounds.width / pointsPerMeter) / 2
        let maxX = centerMeters.x + Float(bounds.width / pointsPerMeter) / 2
        let minZ = centerMeters.y - Float(bounds.height / pointsPerMeter) / 2
        let maxZ = centerMeters.y + Float(bounds.height / pointsPerMeter) / 2
        for gx in stride(from: (minX / 10).rounded(.down) * 10,
                         through: maxX, by: 10) {
            let major = Int(gx).isMultiple(of: 50)
            ctx.setStrokeColor(UIColor(
                white: 1, alpha: major ? 0.20 : 0.07).cgColor)
            ctx.setLineWidth(major ? 1.2 : 0.6)
            let a = point(x: gx, z: minZ)
            let b = point(x: gx, z: maxZ)
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()
        }
        for gz in stride(from: (minZ / 10).rounded(.down) * 10,
                         through: maxZ, by: 10) {
            let major = Int(gz).isMultiple(of: 50)
            ctx.setStrokeColor(UIColor(
                white: 1, alpha: major ? 0.20 : 0.07).cgColor)
            ctx.setLineWidth(major ? 1.2 : 0.6)
            let a = point(x: minX, z: gz)
            let b = point(x: maxX, z: gz)
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()
        }
        guard let document = document else { return }
        // Bornes de la map.
        let mapRect = CGRect(
            x: point(x: 0, z: 0).x, y: point(x: 0, z: 0).y,
            width: CGFloat(document.mapWidthMeters) * pointsPerMeter,
            height: CGFloat(document.mapDepthMeters) * pointsPerMeter)
        ctx.setStrokeColor(UIColor(
            red: 1, green: 0.353, blue: 0, alpha: 0.8).cgColor)
        ctx.setLineWidth(2)
        ctx.stroke(mapRect)
        // Pièces de la couche active (autres couches en fantôme).
        for piece in document.pieces {
            guard let def = DevLayoutCatalog.definition(kind: piece.kind)
            else { continue }
            let active = piece.layer == layerFilter
            let w = def.footprint.x * piece.scale / 2
            let d = def.footprint.y * piece.scale / 2
            let corners: [(Float, Float)] = [
                (-w, -d), (w, -d), (w, d), (-w, d)]
            let path = UIBezierPath()
            for (index, corner) in corners.enumerated() {
                let rx = corner.0 * cos(piece.rotationY)
                    + corner.1 * sin(piece.rotationY)
                let rz = -corner.0 * sin(piece.rotationY)
                    + corner.1 * cos(piece.rotationY)
                let p = point(x: piece.position.x + rx,
                              z: piece.position.z + rz)
                if index == 0 { path.move(to: p) }
                else { path.addLine(to: p) }
            }
            path.close()
            let color = UIColor(
                red: CGFloat(def.color.x), green: CGFloat(def.color.y),
                blue: CGFloat(def.color.z),
                alpha: active ? 0.88 : 0.22)
            color.setFill()
            path.fill()
            let selected = piece.id == selectedID
            (selected
                ? UIColor(red: 1, green: 0.353, blue: 0, alpha: 1)
                : UIColor.white.withAlphaComponent(active ? 0.75 : 0.25))
                .setStroke()
            path.lineWidth = selected ? 3 : 1.2
            path.stroke()
            // Flèche d'orientation + nom si assez grand.
            let front = point(
                x: piece.position.x + sin(piece.rotationY) * d,
                z: piece.position.z + cos(piece.rotationY) * d)
            let centerPoint = point(x: piece.position.x,
                                    z: piece.position.z)
            ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.65).cgColor)
            ctx.setLineWidth(1.6)
            ctx.move(to: centerPoint)
            ctx.addLine(to: front)
            ctx.strokePath()
            if active, pointsPerMeter > 1.1 {
                let text = piece.name as NSString
                text.draw(
                    at: CGPoint(x: centerPoint.x + 4,
                                y: centerPoint.y - 7),
                    withAttributes: [
                        .font: UIFont.monospacedSystemFont(
                            ofSize: 9, weight: .bold),
                        .foregroundColor: UIColor.white,
                    ])
            }
        }
        // Croix du centre + nord.
        ctx.setStrokeColor(UIColor(
            red: 1, green: 0.353, blue: 0, alpha: 0.9).cgColor)
        ctx.setLineWidth(1.4)
        ctx.move(to: CGPoint(x: bounds.midX - 12, y: bounds.midY))
        ctx.addLine(to: CGPoint(x: bounds.midX + 12, y: bounds.midY))
        ctx.move(to: CGPoint(x: bounds.midX, y: bounds.midY - 12))
        ctx.addLine(to: CGPoint(x: bounds.midX, y: bounds.midY + 12))
        ctx.strokePath()
        ("N ↑" as NSString).draw(
            at: CGPoint(x: bounds.maxX - 42, y: 8),
            withAttributes: [
                .font: UIFont.monospacedSystemFont(
                    ofSize: 13, weight: .black),
                .foregroundColor: UIColor.white,
            ])
    }
}
