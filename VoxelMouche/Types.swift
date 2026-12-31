import Foundation
import simd

/// Matériaux voxel. L'indice est stocké tel quel dans la grille (UInt8)
/// et dans la texture 3D lue par le shader Metal. Ne jamais réordonner :
/// les sauvegardes sandbox dépendent de ces valeurs.
enum Mat {
    static let air: UInt8 = 0
    static let grass: UInt8 = 1
    static let dirt: UInt8 = 2
    static let concrete: UInt8 = 3
    static let wallWhite: UInt8 = 4
    static let brick: UInt8 = 5
    static let wood: UInt8 = 6
    static let woodDark: UInt8 = 7
    static let glass: UInt8 = 8
    static let roof: UInt8 = 9
    static let marble: UInt8 = 10
    static let gold: UInt8 = 11
    static let metal: UInt8 = 12
    static let leaves: UInt8 = 13
    static let water: UInt8 = 14
    static let carpet: UInt8 = 15
    static let asphalt: UInt8 = 16
    static let sand: UInt8 = 17
    static let terracotta: UInt8 = 18
    static let emerald: UInt8 = 19
    static let alarm: UInt8 = 20
    static let cameraDark: UInt8 = 21
    static let fabric: UInt8 = 22
    static let plaster: UInt8 = 23
    static let pavement: UInt8 = 24
    static let poolTile: UInt8 = 25
    static let books: UInt8 = 26
    static let fire: UInt8 = 27
    static let trunk: UInt8 = 28
    static let white: UInt8 = 29
    static let black: UInt8 = 30
    static let red: UInt8 = 31
    static let blue: UInt8 = 32
    static let yellow: UInt8 = 33
    static let stone: UInt8 = 34
    static let hedge: UInt8 = 35
    /// Gravats génériques (anciennes sauvegardes). Solide, facile à
    /// dégager à la masse, jamais inflammable.
    static let rubble: UInt8 = 36
    /// Cendre laissée par le feu quand le voxel brûlé était soutenu.
    static let ash: UInt8 = 37
    /// Variantes gravats à texture d'origine : un voxel non brûlé qui
    /// tombe puis se pose garde le rendu de son matériau d'origine
    /// (motif procédural du shader), mais avec les propriétés des
    /// gravats (dureté 1, jamais inflammable). Variante = original + 37,
    /// donc ids 38...72 pour les originaux 1...35. Les indices existants
    /// ne bougent pas : anciennes sauvegardes compatibles.
    static let rubbleVariantOffset: UInt8 = 37
    static let maxMaterial: UInt8 = 72

    static func isRubbleVariant(_ m: UInt8) -> Bool {
        return m > ash && m <= maxMaterial
    }

    /// Matériau d'origine d'une variante gravats (identité sinon).
    static func originalMaterial(for m: UInt8) -> UInt8 {
        return isRubbleVariant(m) ? m - rubbleVariantOffset : m
    }

    /// Matériau déposé au sol pour un morceau tombé. Non brûlé : variante
    /// à texture d'origine. Brûlé (feu/cendre) : cendre. Une variante
    /// retombée reste elle-même, les gravats génériques restent génériques.
    static func rubbleVariant(for original: UInt8) -> UInt8 {
        if isRubbleVariant(original) { return original }
        switch original {
        case fire, ash:
            return ash
        case rubble:
            return rubble
        case air, water:
            return rubble
        default:
            return original >= grass && original <= hedge
                ? original + rubbleVariantOffset
                : rubble
        }
    }

    /// Solide pour les collisions et la connectivité structurelle.
    /// L'eau et le feu se traversent.
    static func isSolid(_ m: UInt8) -> Bool {
        return m != air && m != water && m != fire
    }

    static func isFlammable(_ m: UInt8) -> Bool {
        switch m {
        case wood, woodDark, leaves, carpet, fabric, books, trunk, hedge:
            return true
        default:
            return false
        }
    }

    /// Dureté : un outil ne détruit que les matériaux de dureté <= sa limite.
    /// Aucun matériau visible n'est indestructible : le maximum est 5
    /// (métal, or, émeraude), franchissable au chalumeau, aux
    /// explosifs et en véhicule à haute vitesse ou en impacts répétés.
    static func hardness(_ m: UInt8) -> Int {
        // Un tas de gravats se dégage facilement, même en brique/béton
        // d'origine : ce n'est plus un mur.
        if isRubbleVariant(m) { return 1 }
        switch m {
        case air, water, fire:
            return 0
        case grass, dirt, leaves, glass, carpet, fabric, sand, hedge, books,
             rubble, ash:
            return 1
        case wood, woodDark, plaster, trunk, terracotta, roof, white, red, blue, yellow:
            return 2
        case brick, pavement, poolTile, black, alarm, cameraDark:
            return 3
        case concrete, wallWhite, marble, stone, asphalt:
            return 4
        case metal, gold, emerald:
            return 5
        default:
            return 2
        }
    }

    /// Couleur approximative côté CPU (particules, objets posés).
    /// Le rendu voxel utilise la palette du shader, qui doit rester proche.
    static func color(_ m: UInt8) -> SIMD4<Float> {
        // Variante gravats : couleur exacte du matériau d'origine.
        if isRubbleVariant(m) { return color(originalMaterial(for: m)) }
        switch m {
        case grass: return SIMD4(0.30, 0.62, 0.25, 1)
        case dirt: return SIMD4(0.42, 0.30, 0.19, 1)
        case concrete: return SIMD4(0.62, 0.62, 0.64, 1)
        case wallWhite: return SIMD4(0.92, 0.90, 0.85, 1)
        case brick: return SIMD4(0.62, 0.30, 0.22, 1)
        case wood: return SIMD4(0.72, 0.52, 0.32, 1)
        case woodDark: return SIMD4(0.45, 0.30, 0.17, 1)
        case glass: return SIMD4(0.65, 0.85, 0.95, 0.35)
        case roof: return SIMD4(0.55, 0.28, 0.20, 1)
        case marble: return SIMD4(0.88, 0.87, 0.84, 1)
        case gold: return SIMD4(1.00, 0.78, 0.25, 1)
        case metal: return SIMD4(0.45, 0.48, 0.52, 1)
        case leaves: return SIMD4(0.22, 0.50, 0.22, 1)
        case water: return SIMD4(0.15, 0.45, 0.85, 0.55)
        case carpet: return SIMD4(0.65, 0.16, 0.20, 1)
        case asphalt: return SIMD4(0.22, 0.22, 0.24, 1)
        case sand: return SIMD4(0.85, 0.75, 0.52, 1)
        case terracotta: return SIMD4(0.72, 0.42, 0.28, 1)
        case emerald: return SIMD4(0.15, 0.85, 0.45, 1)
        case alarm: return SIMD4(0.90, 0.15, 0.12, 1)
        case cameraDark: return SIMD4(0.12, 0.12, 0.14, 1)
        case fabric: return SIMD4(0.45, 0.35, 0.55, 1)
        case plaster: return SIMD4(0.85, 0.78, 0.66, 1)
        case pavement: return SIMD4(0.70, 0.70, 0.68, 1)
        case poolTile: return SIMD4(0.35, 0.75, 0.85, 1)
        case books: return SIMD4(0.55, 0.35, 0.60, 1)
        case fire: return SIMD4(1.00, 0.50, 0.10, 1)
        case trunk: return SIMD4(0.38, 0.26, 0.15, 1)
        case white: return SIMD4(0.96, 0.96, 0.96, 1)
        case black: return SIMD4(0.08, 0.08, 0.09, 1)
        case red: return SIMD4(0.80, 0.18, 0.16, 1)
        case blue: return SIMD4(0.18, 0.32, 0.75, 1)
        case yellow: return SIMD4(0.95, 0.80, 0.22, 1)
        case stone: return SIMD4(0.52, 0.52, 0.55, 1)
        case hedge: return SIMD4(0.16, 0.42, 0.20, 1)
        case rubble: return SIMD4(0.48, 0.42, 0.36, 1)
        case ash: return SIMD4(0.30, 0.29, 0.28, 1)
        default: return SIMD4(1, 0, 1, 1)
        }
    }
}

struct AlarmPanel { var pos: SIMD3<Float>; var yaw: Float; var alive: Bool = true }; struct LootItem {
    var pos: SIMD3<Float>      // mètres, centre du modèle 3D
    var name: String
    var value: Int             // euros
    var taken: Bool = false
    /// Modèle 3D explicite ; nil = déduit du nom historique.
    var kind: LootModelKind? = nil
    /// Orientation du modèle posé (radians, 0 = face vers +Z).
    var yaw: Float = 0

    var modelKind: LootModelKind {
        kind ?? LootModelKind.inferred(fromName: name)
    }
}

struct CameraUnit {
    var pos: SIMD3<Float>      // mètres
    var baseYaw: Float         // radians, 0 = regarde vers -Z
    var phase: Float
    var alive: Bool = true
}

/// Morceau de débris dynamique : tombe, rebondit, puis se convertit en
/// gravats voxel persistants dans la grille à l'atterrissage. Il ne
/// disparaît jamais en simple particule.
struct RubbleChunk {
    var pos: SIMD3<Float>        // mètres, centre du morceau
    var vel: SIMD3<Float>        // m/s
    var material: UInt8          // matériau d'origine (couleur + dépôt)
    var size: Float              // mètres, côté du cube rendu
    var voxelCount: Int          // voxels de gravats déposés à l'arrivée
    var yaw: Float = 0
    var pitch: Float = 0
    var spinYaw: Float = 0       // rad/s
    var spinPitch: Float = 0     // rad/s
    var bounces: Int = 0
    var age: Float = 0
    /// Graine du motif procédural pendant la chute : stable pour ce
    /// morceau, la texture ne nage pas pendant qu'il tombe/tourne.
    var textureSeed: Float = Float.random(in: 0...64)
}

struct Particle {
    var pos: SIMD3<Float>
    var vel: SIMD3<Float>
    var life: Float
    var maxLife: Float
    var size: Float            // mètres
    var color: SIMD4<Float>
    var gravity: Float         // m/s², négatif = monte (fumée, flammes)
    /// Freinage aérodynamique (1/s) : la poussière et la fumée
    /// ralentissent puis dérivent avec le vent au lieu de filer en
    /// ligne droite. 0 = éclat balistique classique.
    var drag: Float = 0
    /// Gonflement (m/s) : un nuage de poussière/fumée s'élargit en
    /// vieillissant pendant que son alpha retombe.
    var growth: Float = 0
    /// Fumée : budget séparé plafonné (overdraw transparent).
    var isSmoke: Bool = false
}

/// Boîte rendue par le pipeline instancié (butin, caméras, charges,
/// roquettes, zone de fuite, outil en main).
struct BoxInstance {
    var center: SIMD3<Float>
    var size: SIMD3<Float>
    var yaw: Float = 0
    var pitch: Float = 0
    /// Base d'orientation explicite (colonnes = axes locaux x/y/z dans
    /// le monde). Utilisée par le viewmodel : toutes les pièces partagent
    /// la même transform de groupe caméra, donc elles tournent comme un
    /// seul objet rigide. Nil = orientation yaw/pitch classique du monde.
    var basis: simd_float3x3? = nil
    var color: SIMD4<Float> = SIMD4(1, 1, 1, 1)
    var emissive: Float = 0
    /// Matériau dont le shader applique la texture procédurale d'origine
    /// (morceaux de débris en chute). -1 = couleur unie.
    var textureMaterial: Float = -1
    var textureSeed: Float = 0
}

/// Cône de vision d'une caméra de surveillance.
struct ConeMesh {
    var apex: SIMD3<Float>
    var direction: SIMD3<Float>  // normalisée
    var length: Float
    var radius: Float
    var color: SIMD4<Float>
}

struct RenderParams {
    var cameraPos: SIMD3<Float>  // mètres (œil)
    var yaw: Float
    var pitch: Float
    var time: Float
    var daylight: Float          // 1 = plein jour, 0 = nuit
    var sunDirection: SIMD3<Float>
    var fovY: Float              // radians
    var alarmActive: Bool
}

/// Direction regardée pour un yaw/pitch donnés. yaw 0 = -Z, pitch > 0 = haut.
func forwardVector(yaw: Float, pitch: Float) -> SIMD3<Float> {
    let cp = cos(pitch)
    return SIMD3(sin(yaw) * cp, sin(pitch), -cos(yaw) * cp)
}

func clampf(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
    return min(max(v, lo), hi)
}

/// Rectangle au sol en mètres : routes, zones protégées et
/// réservations d'architecture partagent la même géométrie.
struct MapRect: Equatable {
    var minX: Float
    var maxX: Float
    var minZ: Float
    var maxZ: Float
    var center: SIMD3<Float> {
        SIMD3((minX + maxX) / 2, World.groundMeters,
              (minZ + maxZ) / 2)
    }
    func contains(x: Float, z: Float, margin: Float = 0) -> Bool {
        x >= minX - margin && x <= maxX + margin
            && z >= minZ - margin && z <= maxZ + margin
    }
    func intersects(_ other: MapRect, margin: Float = 0) -> Bool {
        minX - margin <= other.maxX && maxX + margin >= other.minX
            && minZ - margin <= other.maxZ
            && maxZ + margin >= other.minZ
    }
    func inflated(_ margin: Float) -> MapRect {
        MapRect(minX: minX - margin, maxX: maxX + margin,
                minZ: minZ - margin, maxZ: maxZ + margin)
    }
}

struct ProtectedRect {
    var rect: MapRect
    var kind: String
}

/// Phases strictes de génération, dans cet ordre et jamais
/// dans un autre : 1 murs/coques/ouvertures, 2 escaliers et
/// trémies, 3 meubles hors circulation, 4 véhicules/bateaux,
/// 5 objets à voler en modèles 3D. Chaque transition valide
/// la phase qui se termine avant d'ouvrir la suivante.
enum GenerationPhase: Int, Comparable {
    case walls = 1, stairs, furniture, vehicles, loot
    static func < (a: GenerationPhase,
                   b: GenerationPhase) -> Bool {
        a.rawValue < b.rawValue
    }
    var label: String {
        switch self {
        case .walls: return "1-murs"
        case .stairs: return "2-escaliers"
        case .furniture: return "3-meubles"
        case .vehicles: return "4-véhicules"
        case .loot: return "5-butins"
        }
    }
}

struct BuildingArchitectureSpec {
    var name: String
    var footprint: MapRect
    var door: SIMD3<Float>
    var enterable: Bool = true
    var floors: Int = 1
}

/// Pièce déclarée avant l'intérieur : centre libre et
/// connexions nommées. Le BFS de validateArchitecture prouve
/// qu'aucune porte ne donne sur une salle inaccessible.
struct RoomArchitectureSpec {
    var name: String
    var level: String
    var center: SIMD3<Float>
    var connections: [String]
}

struct StairArchitectureSpec {
    var name: String
    var start: SIMD3<Float>
    var end: SIMD3<Float>
    var widthMeters: Float
    var headroomMeters: Float
}

/// États IA police partagés fourgons et policiers à pied.
enum PoliceAIState: String {
    case patrol, pursuit, search, abandon
}

/// Humain voxel dynamique (civil, police à pied, personnage nommé).
/// Corps rendu en boîtes instanciées animées, santé propre, sang en
/// particules voxel rouges à l'impact, chute en débris à la mort.
enum PersonRole: String {
    case civilian, police, milo, nora, krol, varenne, delorme
}

struct PersonState {
    var name: String
    var role: PersonRole
    var pos: SIMD3<Float>          // pieds, mètres
    var vel: SIMD3<Float> = .zero  // vitesse lissée (steering)
    var yaw: Float = 0
    var health: Float = 100
    var speed: Float = 1.4
    var phase: Float = 0           // phase de marche
    var wanderTarget: SIMD3<Float>
    var wanderTimer: Float = 0
    var panicTimer: Float = 0
    var deadTimer: Float = -1      // >=0 : mort, retrait après débris
    var shirt: SIMD4<Float>
    var pants: SIMD4<Float>
    var skin: SIMD4<Float> = SIMD4(0.85, 0.62, 0.45, 1)
    var hair: SIMD4<Float> = SIMD4(0.16, 0.12, 0.08, 1)
    var shootTimer: Float = 0
    /// Blessure ouverte : saignement continu (santé/s), gouttes et
    /// traces voxel au sol, boiterie proportionnelle.
    var bleedRate: Float = 0
    var bleedTimer: Float = 0
    var bloodTrailTimer: Float = 0
    /// Point de contournement quand un mur bloque la ligne directe.
    var avoidTarget: SIMD3<Float>? = nil
    var avoidTimer: Float = 0
    var stuckTimer: Float = 0
    var lastPos: SIMD3<Float> = .zero
    /// Mort = explosion en morceaux voxel, plus de corps au sol.
    var explodedBody: Bool = false
    /// IA police : identité stable, état et cible mémoire. Les
    /// gardes scriptés ne sont jamais despawnés comme renforts.
    var policeID: Int? = nil
    var policeScripted: Bool = false
    var policeState: PoliceAIState = .patrol
    var policeTarget: SIMD3<Float>? = nil
    var policeHome: SIMD3<Float>? = nil
    var policeSearchSlot: Int = 0
    var policeLostTimer: Float = 0
    var policeStateTimer: Float = 0
    var alive: Bool { health > 0 }
}

/// Trace de sang voxel posée au sol par un blessé qui marche.
struct BloodTrailMark {
    var pos: SIMD3<Float>
    var yaw: Float
    var size: Float
    var life: Float = 45
}

/// Un voxel d'un corps rigide, relatif au centre (unités voxel).
struct BodyVoxel {
    var dx: Int16
    var dy: Int16
    var dz: Int16
    var material: UInt8
}

/// Morceau structurel rigide : composante connexe non soutenue
/// (disque découpé, toit après piliers, pan de mur) qui tombe et
/// tourne d'une pièce, puis se pose entier ou se fracture selon
/// l'énergie d'impact. Rendu en runs fusionnés, jamais voxel par
/// voxel en instances séparées au-delà du plafond de runs.
struct VoxelBody {
    var voxels: [BodyVoxel]
    var pos: SIMD3<Float>          // centre, mètres
    var vel: SIMD3<Float> = .zero
    var orientation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    var angularVel: SIMD3<Float> = .zero  // rad/s, axe monde
    var radius: Float = 0.5
    var age: Float = 0
    var burning: Bool = false
    var voxelCount: Int { voxels.count }
}
