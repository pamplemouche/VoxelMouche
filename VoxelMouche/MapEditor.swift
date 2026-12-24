import Foundation
import simd

// MARK: - Créateur de map : modèle, format, validation
//
// Une map du joueur = la grille voxel existante (3200 x 192 x 2560, aucun
// second monde en mémoire) + des objets de gameplay (spawn, fuite,
// butins, caméras, panneaux d'alarme) + des réglages de mission.
// Le tout est sauvegardé dans Documents/Maps/<id>.vmm, format « VMM1 »
// versionné : en-tête + métadonnées JSON + grille au format RLE « VMW1 »
// inchangé. Les sauvegardes sandbox (voxelmouche-sandbox-N.bin) et la
// progression histoire ne sont jamais touchées par ce format.

/// Panneau d'alarme placé par le joueur (objet de gameplay, pas un
/// voxel : on peut le déplacer/supprimer sans abîmer le mur derrière).
/// En mission, le détruire à la masse remet la détection à zéro, ou
/// ajoute 20 s au chrono si l'alarme sonne déjà.
struct AlarmPanel {
    var pos: SIMD3<Float>      // mètres, centre du panneau
    var yaw: Float             // radians, 0 = face vers -Z
    var alive: Bool = true
}

/// Emprise éditable/jouable d'une map, en voxels (bornes incluses).
/// Terrain vide : parcelle délimitée au centre de la grille voxel.
/// Copie du domaine : grille entière.
struct MapBounds: Codable, Equatable {
    var minX: Int
    var minZ: Int
    var maxX: Int
    var maxZ: Int

    static let full = MapBounds(minX: 0, minZ: 0,
                                maxX: World.width - 1, maxZ: World.depth - 1)
    /// Parcelle du terrain vide : 360 x 320 voxels = 36 x 32 m, centrée.
    /// La grille reste 3200 x 192 x 2560 (renderer/DDA inchangés) ; hors
    /// parcelle c'est le vide, contenu par la haie périmétrale.
    static let emptyPlot = MapBounds(minX: 620, minZ: 480,
                                     maxX: 979, maxZ: 799)

    var widthMeters: Float { Float(maxX - minX + 1) * World.voxelSize }
    var depthMeters: Float { Float(maxZ - minZ + 1) * World.voxelSize }
    var centerMeters: SIMD3<Float> {
        SIMD3(Float(minX + maxX + 1) * 0.5 * World.voxelSize, World.groundMeters,
              Float(minZ + maxZ + 1) * 0.5 * World.voxelSize)
    }

    func contains(voxelX x: Int, z: Int) -> Bool {
        x >= minX && x <= maxX && z >= minZ && z <= maxZ
    }

    func contains(point p: SIMD3<Float>) -> Bool {
        let x = Int((p.x / World.voxelSize).rounded(.down))
        let z = Int((p.z / World.voxelSize).rounded(.down))
        return contains(voxelX: x, z: z)
    }
}

struct Vec3Data: Codable, Equatable {
    var x: Float
    var y: Float
    var z: Float
    init(_ v: SIMD3<Float>) { x = v.x; y = v.y; z = v.z }
    var simd: SIMD3<Float> { SIMD3(x, y, z) }
}

struct LootData: Codable {
    var pos: Vec3Data
    var name: String
    var value: Int
    /// Modèle 3D et orientation ; optionnels pour relire les
    /// anciennes maps VMM1 sans ces clés.
    var kind: String? = nil
    var yaw: Float? = nil
}

struct CameraData: Codable {
    var pos: Vec3Data
    var baseYaw: Float
    var phase: Float
}

struct PanelData: Codable {
    var pos: Vec3Data
    var yaw: Float
}

/// Définition d'une porte placée dans le créateur. Seule la
/// géométrie est persistée : l'état (fermée/ouverte/détruite) est
/// reconstruit depuis la grille au chargement, comme les portes du
/// domaine (voir Doors.swift).
struct DoorData: Codable {
    var name: String
    var axis: Int          // DoorAxis.rawValue
    var span0: Int
    var span1: Int
    var wall0: Int
    var wall1: Int
    var baseY: Int
    var height: Int
    var hingeAtStart: Bool
    var swingSign: Int
    var style: Int         // DoorStyle.rawValue

    init(door: Door) {
        name = door.name
        axis = door.axis.rawValue
        span0 = door.span0
        span1 = door.span1
        wall0 = door.wall0
        wall1 = door.wall1
        baseY = door.baseY
        height = door.height
        hingeAtStart = door.hingeAtStart
        swingSign = door.swingSign
        style = door.style.rawValue
    }

    /// Définition validée, nil si les valeurs sont incohérentes
    /// (map corrompue ou éditée à la main : on ignore la porte,
    /// jamais de crash).
    var door: Door? {
        guard let axisValue = DoorAxis(rawValue: axis),
              let styleValue = DoorStyle(rawValue: style),
              span1 >= span0, span1 - span0 < 40,
              wall1 >= wall0, wall1 - wall0 < 8,
              height >= 8, height <= 40,
              baseY >= 0, baseY + height <= World.height,
              span0 >= 0, wall0 >= 0,
              span1 < (axisValue == .x ? World.width : World.depth),
              wall1 < (axisValue == .x ? World.depth : World.width)
        else { return nil }
        return Door(name: name, axis: axisValue,
                    span0: span0, span1: span1,
                    wall0: wall0, wall1: wall1,
                    baseY: baseY, height: height,
                    hingeAtStart: hingeAtStart,
                    swingSign: swingSign >= 0 ? 1 : -1,
                    style: styleValue, isCustom: true)
    }
}

/// Métadonnées d'une map joueur (JSON dans l'en-tête VMM1).
/// `version` permet de faire évoluer le format sans casser les maps
/// déjà sauvegardées : un lecteur refuse proprement une version future.
struct CustomMapMeta: Codable {
    var version: Int = 1
    var id: String
    var name: String
    var createdAt: Double          // secondes depuis 1970
    var modifiedAt: Double
    var source: String             // "vide" ou "domaine"
    var bounds: MapBounds
    var spawn: Vec3Data
    var spawnYaw: Float
    var escape: Vec3Data
    var requiredLoot: Int
    var timeLimit: Float           // secondes d'alarme en mission test
    var daylight: Float            // 1 jour, 0,55 crépuscule, 0,15 nuit
    var loot: [LootData]
    var cameras: [CameraData]
    var panels: [PanelData]
    /// Portes placées. Optionnel : les maps VMM1 d'avant les portes
    /// (sans cette clé) restent lisibles, et un ancien lecteur ignore
    /// simplement la clé. La version du format ne change pas.
    var doors: [DoorData]? = nil
}

struct MapListEntry {
    var meta: CustomMapMeta
    var url: URL
    var fileSize: Int
}

/// Stockage des maps joueur : un fichier .vmm par map dans
/// Documents/Maps/. La liste ne lit que les en-têtes (métadonnées),
/// jamais les grilles entières.
enum MapStore {
    static let maxMaps = 12
    static let maxLoot = 64
    static let maxCameras = 32
    static let maxPanels = 32
    static let maxDoors = 32

    static var directory: URL {
        // Documents/VoxelMouche/Maps, visible dans Fichiers ;
        // anciennes maps migrées par copie.
        UserStorage.mapsDirectory
    }

    static func fileURL(id: String) -> URL {
        directory.appendingPathComponent("\(id).vmm")
    }

    /// "VMM1" + version UInt16 LE + longueur métadonnées UInt32 LE
    /// + JSON métadonnées + grille VMW1 (World.encodeSave()).
    static func encode(meta: CustomMapMeta, gridData: Data) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let metaData = try? encoder.encode(meta) else { return nil }
        var data = Data()
        data.append(contentsOf: [0x56, 0x4D, 0x4D, 0x31])  // "VMM1"
        data.append(UInt8(meta.version & 0xFF))
        data.append(UInt8((meta.version >> 8) & 0xFF))
        let len = UInt32(metaData.count)
        data.append(UInt8(len & 0xFF))
        data.append(UInt8((len >> 8) & 0xFF))
        data.append(UInt8((len >> 16) & 0xFF))
        data.append(UInt8((len >> 24) & 0xFF))
        data.append(metaData)
        data.append(gridData)
        return data
    }

    /// Décode un fichier complet. Refuse version future, longueurs
    /// incohérentes et JSON illisible (map corrompue = refus propre,
    /// jamais de crash ni de grille à moitié chargée).
    static func decode(_ data: Data) -> (meta: CustomMapMeta, gridData: Data)? {
        let bytes = [UInt8](data.prefix(10))
        guard bytes.count == 10,
              bytes[0] == 0x56, bytes[1] == 0x4D,
              bytes[2] == 0x4D, bytes[3] == 0x31 else { return nil }
        let version = Int(bytes[4]) | (Int(bytes[5]) << 8)
        guard version >= 1 && version <= 1 else { return nil }
        let metaLen = Int(bytes[6]) | (Int(bytes[7]) << 8)
            | (Int(bytes[8]) << 16) | (Int(bytes[9]) << 24)
        guard metaLen > 0, 10 + metaLen < data.count else { return nil }
        let metaData = data.subdata(in: 10..<(10 + metaLen))
        guard let meta = try? JSONDecoder().decode(CustomMapMeta.self,
                                                   from: metaData),
              meta.version == version else { return nil }
        return (meta, data.subdata(in: (10 + metaLen)..<data.count))
    }

    /// Lit seulement l'en-tête d'un fichier map (pour la liste).
    static func readMeta(url: URL) -> CustomMapMeta? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 10),
              head.count == 10 else { return nil }
        let bytes = [UInt8](head)
        guard bytes[0] == 0x56, bytes[1] == 0x4D,
              bytes[2] == 0x4D, bytes[3] == 0x31 else { return nil }
        let metaLen = Int(bytes[6]) | (Int(bytes[7]) << 8)
            | (Int(bytes[8]) << 16) | (Int(bytes[9]) << 24)
        guard metaLen > 0, metaLen < 1_000_000,
              let metaData = try? handle.read(upToCount: metaLen),
              metaData.count == metaLen else { return nil }
        return try? JSONDecoder().decode(CustomMapMeta.self, from: metaData)
    }

    static func list() -> [MapListEntry] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey])
        else { return [] }
        var entries: [MapListEntry] = []
        for url in urls where url.pathExtension == "vmm" {
            guard let meta = readMeta(url: url) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?
                .fileSize ?? 0
            entries.append(MapListEntry(meta: meta, url: url, fileSize: size))
        }
        return entries.sorted { $0.meta.modifiedAt > $1.meta.modifiedAt }
    }

    @discardableResult
    static func save(meta: CustomMapMeta, gridData: Data) -> Bool {
        guard let data = encode(meta: meta, gridData: gridData) else {
            return false
        }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(id: meta.id), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func load(url: URL) -> (meta: CustomMapMeta, gridData: Data)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    @discardableResult
    static func delete(url: URL) -> Bool {
        (try? FileManager.default.removeItem(at: url)) != nil
    }
}

// MARK: - Validation avant de jouer

struct MapValidation {
    var errors: [String] = []      // bloquent le test mission
    var warnings: [String] = []    // jouable, mais à signaler
    var canPlayMission: Bool { errors.isEmpty }
    /// Le sandbox n'exige ni butin ni objectif : seuls le spawn et la
    /// fuite doivent être sains (sinon on réapparaît dans un mur).
    var canPlaySandbox: Bool = false
}

enum MapValidator {
    /// Contrôles lisibles, dans l'ordre où le joueur peut les corriger.
    /// L'accessibilité complète (chemin spawn → butins → fuite) n'est
    /// pas prouvée automatiquement : c'est le rôle du test mission.
    static func validate(meta: CustomMapMeta, world: World) -> MapValidation {
        var result = MapValidation()
        var spawnEscapeOK = true

        if meta.name.trimmingCharacters(in: .whitespaces).isEmpty {
            result.errors.append("La map n'a pas de nom.")
        }
        // Spawn obligatoire et sain.
        if !meta.bounds.contains(point: meta.spawn.simd) {
            result.errors.append("Le spawn est hors du terrain.")
            spawnEscapeOK = false
        } else if isInsideSolid(meta.spawn.simd, world: world) {
            result.errors.append("Le spawn est dans un bloc : déplace-le.")
            spawnEscapeOK = false
        } else if !hasGroundBelow(meta.spawn.simd, world: world) {
            result.warnings.append("Rien sous le spawn : chute à l'arrivée.")
        }
        // Fuite obligatoire et saine.
        if !meta.bounds.contains(point: meta.escape.simd) {
            result.errors.append("Le point de fuite est hors du terrain.")
            spawnEscapeOK = false
        } else if isInsideSolid(meta.escape.simd, world: world) {
            result.errors.append("Le point de fuite est dans un bloc.")
            spawnEscapeOK = false
        } else if !hasGroundBelow(meta.escape.simd, world: world) {
            result.warnings.append("Rien sous le point de fuite.")
        }
        let dx = meta.spawn.x - meta.escape.x
        let dz = meta.spawn.z - meta.escape.z
        if dx * dx + dz * dz < 2.3 * 2.3 {
            result.errors.append(
                "Spawn et fuite trop proches : on fuirait sans jouer.")
            spawnEscapeOK = false
        }
        // Butins et objectif.
        if meta.loot.isEmpty {
            result.errors.append(
                "Aucun butin : place au moins un objet à voler.")
        } else if meta.requiredLoot < 1 {
            result.errors.append("Objectif de butin à zéro.")
        } else if meta.requiredLoot > meta.loot.count {
            result.errors.append(
                "Objectif \(meta.requiredLoot) butins, mais seulement "
                + "\(meta.loot.count) placé(s).")
        }
        if meta.timeLimit < 30 {
            result.warnings.append("Chrono d'alarme très court (< 30 s).")
        }
        if meta.cameras.isEmpty {
            result.warnings.append(
                "Aucune caméra : rien ne surveille le butin.")
        }
        if meta.panels.isEmpty {
            result.warnings.append(
                "Aucun panneau d'alarme à désactiver.")
        }
        // Objets hors terrain / enfouis.
        for item in meta.loot {
            if !meta.bounds.contains(point: item.pos.simd) {
                result.errors.append("Un butin est hors du terrain.")
                break
            }
        }
        for cam in meta.cameras {
            if !meta.bounds.contains(point: cam.pos.simd) {
                result.errors.append("Une caméra est hors du terrain.")
                break
            }
        }
        for panel in meta.panels {
            if !meta.bounds.contains(point: panel.pos.simd) {
                result.errors.append("Un panneau est hors du terrain.")
                break
            }
        }
        if meta.loot.contains(where: { world.isSolidAt($0.pos.simd) }) {
            result.warnings.append("Un butin est enfoui dans un bloc.")
        }
        if meta.cameras.contains(where: { world.isSolidAt($0.pos.simd) }) {
            result.warnings.append("Une caméra est dans un bloc.")
        }
        // Portes placées dont le battant a été effacé/recouvert au
        // pinceau : au test, ce seront des passages ouverts (ou
        // bouchés), pas des portes. Les portes du domaine copié
        // suivent la même règle, sans avertissement (destruction
        // volontaire possible).
        let brokenDoors = world.doors.filter {
            $0.isCustom
                && world.doorIntegrity($0)
                    < World.doorIntegrityThreshold
        }.count
        if brokenDoors > 0 {
            result.warnings.append(
                "\(brokenDoors) porte(s) placée(s) sans battant : "
                + "passage ouvert au test, pas une porte.")
        }
        result.canPlaySandbox = spawnEscapeOK
        return result
    }

    /// Le corps du joueur (0,6 x 1,8 m) tient-il à cette position pieds ?
    private static func isInsideSolid(_ feet: SIMD3<Float>,
                                      world: World) -> Bool {
        for dy in [0.2, 0.9, 1.6] as [Float] {
            if world.isSolidAt(feet + SIMD3(0, dy, 0)) { return true }
        }
        return false
    }

    private static func hasGroundBelow(_ feet: SIMD3<Float>,
                                       world: World) -> Bool {
        var y = feet.y - 0.05
        while y > feet.y - 3.0 && y > 0 {
            if world.isSolidAt(SIMD3(feet.x, y, feet.z)) { return true }
            y -= 0.1
        }
        return feet.y <= World.groundMeters + 0.05
    }
}

// MARK: - Outils d'édition

enum EditorTool {
    case build, erase, paint, objects
}

enum EditorBrushMode {
    case build   // remplit l'air/l'eau seulement
    case erase   // retire tout sauf le sol de base (y <= 4)
    case paint   // recolore les solides existants (sol compris, y >= 4)
}

enum EditorObjectType {
    case spawn, escape, loot, camera, panel, door

    var name: String {
        switch self {
        case .spawn: return "Spawn"
        case .escape: return "Fuite"
        case .loot: return "Butin"
        case .camera: return "Caméra"
        case .panel: return "Panneau"
        case .door: return "Porte"
        }
    }
}

enum EditorSelection: Equatable {
    case spawn
    case escape
    case loot(Int)
    case camera(Int)
    case panel(Int)
    /// Index dans `world.doors` (portes placées uniquement).
    case door(Int)
}

/// Un voxel modifié par un coup de pinceau (annulation/rétablissement).
/// Plafonds dans le contrôleur : 12 coups, 250 000 voxels au total
/// (~4 Mo), jamais une copie de la grille.
struct EditorVoxelChange {
    var index: Int
    var old: UInt8
    var new: UInt8
}

/// Instantané des objets/réglages avant une opération d'objet.
struct EditorObjectSnapshot {
    var loot: [LootItem]
    var cameras: [CameraUnit]
    var panels: [AlarmPanel]
    var doors: [Door]
    var spawn: SIMD3<Float>
    var spawnYaw: Float
    var escape: SIMD3<Float>
    var requiredLoot: Int
    var timeLimit: Float
    var daylight: Float
}

enum EditorUndoEntry {
    case voxels([EditorVoxelChange])
    case objects(EditorObjectSnapshot)
    /// Pose/suppression de porte : objets + voxels (ouverture
    /// percée et battant) annulés/rétablis ensemble.
    case door(objects: EditorObjectSnapshot,
              voxels: [EditorVoxelChange])
}

/// Tailles de pinceau (rayon en voxels) et libellés en mètres.
enum EditorBrush {
    static let radii = [0, 1, 2, 4, 7]
    static let labels = ["0,1 m", "0,3 m", "0,5 m", "0,9 m", "1,5 m"]
}

struct EditorMaterial {
    var mat: UInt8
    var name: String
}

/// Palette complète et lisible : tous les matériaux de construction.
/// Exclus volontairement : feu (pas un matériau), panneau d'alarme et
/// caméra (ce sont des objets de gameplay, onglet OBJETS).
enum EditorPalette {
    static let all: [EditorMaterial] = [
        EditorMaterial(mat: Mat.grass, name: "Herbe"),
        EditorMaterial(mat: Mat.dirt, name: "Terre"),
        EditorMaterial(mat: Mat.concrete, name: "Béton"),
        EditorMaterial(mat: Mat.wallWhite, name: "Mur blanc"),
        EditorMaterial(mat: Mat.brick, name: "Brique"),
        EditorMaterial(mat: Mat.wood, name: "Bois"),
        EditorMaterial(mat: Mat.woodDark, name: "Bois foncé"),
        EditorMaterial(mat: Mat.glass, name: "Verre"),
        EditorMaterial(mat: Mat.roof, name: "Tuile"),
        EditorMaterial(mat: Mat.marble, name: "Marbre"),
        EditorMaterial(mat: Mat.gold, name: "Or"),
        EditorMaterial(mat: Mat.metal, name: "Métal"),
        EditorMaterial(mat: Mat.leaves, name: "Feuillage"),
        EditorMaterial(mat: Mat.water, name: "Eau"),
        EditorMaterial(mat: Mat.carpet, name: "Moquette"),
        EditorMaterial(mat: Mat.asphalt, name: "Asphalte"),
        EditorMaterial(mat: Mat.sand, name: "Sable"),
        EditorMaterial(mat: Mat.terracotta, name: "Terre cuite"),
        EditorMaterial(mat: Mat.emerald, name: "Émeraude"),
        EditorMaterial(mat: Mat.fabric, name: "Tissu"),
        EditorMaterial(mat: Mat.plaster, name: "Enduit"),
        EditorMaterial(mat: Mat.pavement, name: "Dallage"),
        EditorMaterial(mat: Mat.poolTile, name: "Carrelage"),
        EditorMaterial(mat: Mat.books, name: "Livres"),
        EditorMaterial(mat: Mat.trunk, name: "Tronc"),
        EditorMaterial(mat: Mat.white, name: "Blanc"),
        EditorMaterial(mat: Mat.black, name: "Noir"),
        EditorMaterial(mat: Mat.red, name: "Rouge"),
        EditorMaterial(mat: Mat.blue, name: "Bleu"),
        EditorMaterial(mat: Mat.yellow, name: "Jaune"),
        EditorMaterial(mat: Mat.stone, name: "Pierre"),
        EditorMaterial(mat: Mat.hedge, name: "Haie"),
        EditorMaterial(mat: Mat.rubble, name: "Gravats"),
        EditorMaterial(mat: Mat.ash, name: "Cendre"),
    ]
}
