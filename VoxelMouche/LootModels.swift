import Foundation
import simd

// MARK: - Modèles 3D voxel des objets à voler
//
// Chaque butin est un vrai petit modèle en boîtes voxel détaillées
// (cadre + toile pour un tableau, boîtier + connecteur pour un
// disque, coupe sur socle, serveur avec voyants…), posé à son
// emplacement logique et orienté par son yaw. Fini la boîte orange
// tournante unique : le scintillement devient un liseré Plan de
// casse discret, et les objectifs gardent leur faisceau cyan.

enum LootModelKind: String, Codable, CaseIterable {
    case painting      // tableau encadré
    case ingot         // lingot / pile d'or
    case drive         // disque dur chiffré
    case crate         // caisse / cache
    case trophy        // trophée / coupe
    case evidence      // preuve / indice / dossier
    case key           // clé
    case server        // serveur comptable
    case reserve       // réserve de preuves (coffret)
    case sculpture     // sculpture dragon
    case bottles       // bouteilles
    case jewelry       // bijoux / montre / perles
    case console       // console / bobine / casque
    case secret        // secret Cap-Saphir (coffret émissif)
    case generic       // butin joueur / cache streamée

    var title: String {
        switch self {
        case .painting: return "Tableau"
        case .ingot: return "Lingot"
        case .drive: return "Disque dur"
        case .crate: return "Caisse"
        case .trophy: return "Trophée"
        case .evidence: return "Preuve"
        case .key: return "Clé"
        case .server: return "Serveur"
        case .reserve: return "Réserve"
        case .sculpture: return "Sculpture"
        case .bottles: return "Bouteilles"
        case .jewelry: return "Bijoux"
        case .console: return "Console"
        case .secret: return "Secret"
        case .generic: return "Butin"
        }
    }

    /// Déduction depuis le nom historique : aucun renommage, le nom
    /// reste l'identité persistée (takenLootNames / delta).
    static func inferred(fromName name: String) -> LootModelKind {
        let n = name.lowercased()
        if n.contains("secret cap-saphir") { return .secret }
        if n.contains("disque dur") { return .drive }
        if n.contains("serveur") { return .server }
        if n.contains("réserve de preuves") { return .reserve }
        if n.contains("preuve") || n.contains("indice") { return .evidence }
        if n.contains("clé") { return .key }
        if n.contains("tableau") { return .painting }
        if n.contains("lingot") { return .ingot }
        if n.contains("trophée") || n.contains("coupe") { return .trophy }
        if n.contains("sculpture") { return .sculpture }
        if n.contains("bouteille") { return .bottles }
        if n.contains("bijoux") || n.contains("montre")
            || n.contains("perles") || n.contains("argenterie") {
            return .jewelry
        }
        if n.contains("console") || n.contains("bobine")
            || n.contains("casque") { return .console }
        if n.contains("caisse") || n.contains("cache") { return .crate }
        return .generic
    }

    /// Emprise au sol (m) et hauteur du modèle : sert à l'audit de
    /// placement (jamais encastré, jamais flottant sans support).
    var footprint: SIMD2<Float> {
        switch self {
        case .painting: return SIMD2(1.15, 0.18)
        case .server, .reserve: return SIMD2(0.85, 0.65)
        case .crate, .generic, .secret: return SIMD2(0.72, 0.72)
        case .sculpture: return SIMD2(0.70, 0.55)
        default: return SIMD2(0.55, 0.45)
        }
    }
    var height: Float {
        switch self {
        case .painting: return 1.45
        case .server: return 1.25
        case .sculpture: return 1.15
        case .trophy: return 0.85
        case .reserve, .crate, .generic, .secret: return 0.72
        default: return 0.55
        }
    }
    /// Hauteur du centre au-dessus du support quand le modèle est
    /// posé dessus (tableau accroché : centre plus haut).
    var centerAboveSupport: Float {
        switch self {
        case .painting: return 0.85
        default: return height / 2
        }
    }
}

enum LootModels {
    // Palette Plan de casse.
    private static let ink = SIMD4<Float>(0.043, 0.051, 0.055, 1)
    private static let paper = SIMD4<Float>(0.957, 0.957, 0.941, 1)
    private static let orange = SIMD4<Float>(1, 0.353, 0, 1)
    private static let cyan = SIMD4<Float>(0, 0.85, 1, 1)
    private static let gold = SIMD4<Float>(1.00, 0.78, 0.25, 1)
    private static let steel = SIMD4<Float>(0.541, 0.573, 0.600, 1)
    private static let darkSteel = SIMD4<Float>(0.165, 0.184, 0.200, 1)
    private static let wood = SIMD4<Float>(0.45, 0.30, 0.17, 1)
    private static let woodLight = SIMD4<Float>(0.72, 0.52, 0.32, 1)
    private static let red = SIMD4<Float>(0.80, 0.18, 0.16, 1)
    private static let blue = SIMD4<Float>(0.18, 0.32, 0.75, 1)
    private static let green = SIMD4<Float>(0.15, 0.65, 0.35, 1)
    private static let glass = SIMD4<Float>(0.45, 0.75, 0.45, 0.85)

    /// Boîtes du modèle, orientées par le yaw de l'objet. Budget :
    /// ≤ 14 boîtes par butin (plafond renderer 6144, culling 130 m
    /// côté contrôleur, objectifs exemptés avec faisceau).
    static func boxes(item: LootItem, time: Float,
                      isObjective: Bool) -> [BoxInstance] {
        let kind = item.modelKind
        let yaw = item.yaw
        let c = item.pos
        let accent = isObjective ? cyan : orange
        var out: [BoxInstance] = []
        // Pièce locale : x droite, y haut, z avant (face +z local).
        func part(_ x: Float, _ y: Float, _ z: Float,
                  _ sx: Float, _ sy: Float, _ sz: Float,
                  _ color: SIMD4<Float>, emissive: Float = 0) {
            let local = SIMD3<Float>(x, y, z)
            let rotated = SIMD3<Float>(
                local.x * cos(yaw) + local.z * sin(yaw),
                local.y,
                -local.x * sin(yaw) + local.z * cos(yaw))
            out.append(BoxInstance(
                center: c + rotated, size: SIMD3(sx, sy, sz),
                yaw: yaw, pitch: 0, color: color, emissive: emissive))
        }
        // Socle Plan de casse : liseré au sol, lisible de loin.
        let fp = kind.footprint
        let baseY = -kind.centerAboveSupport + 0.03
        part(0, baseY, 0, fp.x + 0.16, 0.05, fp.y + 0.16,
             accent, emissive: isObjective ? 0.55 : 0.30)

        switch kind {
        case .painting:
            // Cadre bois doré, toile, motif abstrait en blocs.
            part(0, 0, 0, 1.15, 1.45, 0.10, wood)
            part(0, 0, 0.045, 1.02, 1.32, 0.04, gold, emissive: 0.08)
            part(0, 0, 0.07, 0.92, 1.22, 0.03, paper)
            part(-0.20, 0.22, 0.095, 0.42, 0.55, 0.02, blue)
            part(0.24, -0.18, 0.095, 0.34, 0.42, 0.02, orange)
            part(0.05, 0.42, 0.095, 0.30, 0.18, 0.02, ink)
            part(-0.28, -0.42, 0.095, 0.26, 0.20, 0.02, green)
            // Chevalet discret derrière.
            part(-0.38, -0.72, -0.16, 0.07, 0.55, 0.07, darkSteel)
            part(0.38, -0.72, -0.16, 0.07, 0.55, 0.07, darkSteel)
        case .ingot:
            // Pile de lingots trapézoïdes approchés en escalier.
            part(0, -0.16, 0, 0.62, 0.16, 0.42, gold, emissive: 0.18)
            part(-0.16, 0.0, 0.02, 0.52, 0.15, 0.36, gold, emissive: 0.22)
            part(0.14, 0.15, -0.02, 0.46, 0.15, 0.32, gold, emissive: 0.28)
            part(0.14, 0.25, -0.02, 0.30, 0.05, 0.20, paper, emissive: 0.35)
        case .drive:
            // Boîtier disque, plateau, connecteur, voyant cyan.
            part(0, -0.10, 0, 0.62, 0.34, 0.46, ink)
            part(0, 0.10, 0, 0.56, 0.07, 0.40, steel)
            part(-0.12, 0.16, 0, 0.30, 0.04, 0.30, darkSteel)
            part(0.20, -0.02, 0.25, 0.16, 0.10, 0.06, accent, emissive: 0.9)
            part(-0.20, -0.16, 0.24, 0.10, 0.06, 0.05, cyan, emissive: 1.1)
            part(0.32, -0.20, -0.10, 0.05, 0.05, 0.30, ink)
        case .crate, .generic:
            // Caisse bois cerclée, couvercle, étiquette orange.
            part(0, -0.08, 0, 0.72, 0.56, 0.72, woodLight)
            part(0, 0.24, 0, 0.78, 0.10, 0.78, wood)
            part(0, -0.08, 0.37, 0.74, 0.10, 0.03, darkSteel)
            part(0, -0.08, -0.37, 0.74, 0.10, 0.03, darkSteel)
            part(0.37, -0.08, 0, 0.03, 0.10, 0.74, darkSteel)
            part(-0.37, -0.08, 0, 0.03, 0.10, 0.74, darkSteel)
            part(0, 0.02, 0.385, 0.30, 0.20, 0.02, paper)
            part(0, 0.02, 0.40, 0.20, 0.07, 0.02, accent, emissive: 0.45)
        case .secret:
            // Coffret secret noir/or, serrure émissive.
            part(0, -0.10, 0, 0.68, 0.52, 0.68, ink)
            part(0, 0.20, 0, 0.74, 0.12, 0.74, darkSteel)
            part(0, 0.28, 0, 0.50, 0.06, 0.50, gold, emissive: 0.25)
            part(0, -0.02, 0.36, 0.16, 0.22, 0.05, gold, emissive: 0.5)
            part(0, -0.02, 0.40, 0.07, 0.10, 0.03, orange, emissive: 0.9)
        case .trophy:
            // Coupe sur socle : pied, tige, vasque, anses, plaque.
            part(0, -0.38, 0, 0.46, 0.12, 0.46, ink)
            part(0, -0.28, 0, 0.30, 0.08, 0.30, wood)
            part(0, -0.10, 0, 0.13, 0.30, 0.13, gold, emissive: 0.15)
            part(0, 0.16, 0, 0.52, 0.30, 0.52, gold, emissive: 0.22)
            part(0, 0.34, 0, 0.62, 0.08, 0.62, gold, emissive: 0.30)
            part(-0.36, 0.16, 0, 0.08, 0.24, 0.10, gold)
            part(0.36, 0.16, 0, 0.08, 0.24, 0.10, gold)
            part(0, -0.38, 0.24, 0.28, 0.08, 0.02, paper)
        case .evidence:
            // Dossier carton, feuilles, photo, trombone orange.
            part(0, -0.18, 0, 0.62, 0.10, 0.46, woodLight)
            part(0.03, -0.10, 0.02, 0.56, 0.06, 0.42, paper)
            part(-0.05, -0.03, -0.02, 0.50, 0.05, 0.38, paper)
            part(-0.12, 0.02, 0.05, 0.24, 0.03, 0.18, blue)
            part(0.16, 0.02, -0.06, 0.20, 0.03, 0.14, ink)
            part(0.24, 0.06, 0.14, 0.06, 0.10, 0.06, accent, emissive: 0.6)
            part(0, -0.24, 0, 0.66, 0.04, 0.50, red)
        case .key:
            // Grande clé dorée sur présentoir.
            part(0, -0.22, 0, 0.52, 0.08, 0.36, ink)
            part(-0.18, 0.02, 0, 0.26, 0.34, 0.07, gold, emissive: 0.25)
            part(-0.18, 0.02, 0.045, 0.14, 0.20, 0.03, ink)
            part(0.08, 0.02, 0, 0.34, 0.09, 0.07, gold, emissive: 0.25)
            part(0.20, -0.08, 0, 0.08, 0.16, 0.07, gold)
            part(0.30, -0.05, 0, 0.08, 0.12, 0.07, gold)
        case .server:
            // Baie serveur : châssis, unités, voyants, câble.
            part(0, 0, 0, 0.85, 1.25, 0.65, ink)
            for row in 0..<4 {
                let y = -0.42 + Float(row) * 0.28
                part(0, y, 0.34, 0.74, 0.20, 0.03, darkSteel)
                part(-0.28, y, 0.37, 0.07, 0.07, 0.03,
                     row % 2 == 0 ? cyan : green, emissive: 1.0)
                part(0.05, y, 0.37, 0.34, 0.05, 0.02, steel)
                part(0.30, y, 0.37, 0.07, 0.07, 0.03,
                     orange, emissive: 0.7)
            }
            part(0.48, -0.35, -0.10, 0.06, 0.55, 0.06, blue)
        case .reserve:
            // Coffret réserve scellé, bandeau preuves.
            part(0, -0.08, 0, 0.85, 0.62, 0.65, darkSteel)
            part(0, 0.26, 0, 0.90, 0.10, 0.70, steel)
            part(0, 0.02, 0.34, 0.60, 0.22, 0.03, paper)
            part(0, 0.02, 0.365, 0.44, 0.08, 0.02, red, emissive: 0.35)
            part(-0.30, -0.08, 0.34, 0.09, 0.30, 0.04, ink)
            part(0.30, -0.08, 0.34, 0.09, 0.30, 0.04, ink)
            part(0, 0.34, 0, 0.34, 0.06, 0.12, ink)
        case .sculpture:
            // Dragon stylisé sur socle marbre.
            part(0, -0.48, 0, 0.70, 0.18, 0.55, paper)
            part(0, -0.34, 0, 0.56, 0.12, 0.44, steel)
            part(-0.08, -0.05, 0, 0.58, 0.34, 0.30, green)
            part(0.30, 0.22, 0, 0.30, 0.26, 0.26, green)
            part(0.48, 0.30, 0, 0.22, 0.14, 0.18, green)
            part(-0.34, 0.12, -0.18, 0.34, 0.42, 0.06, red)
            part(-0.34, 0.12, 0.18, 0.34, 0.42, 0.06, red)
            part(0.52, 0.34, 0.08, 0.05, 0.05, 0.05, orange, emissive: 0.9)
            part(-0.42, -0.18, 0, 0.30, 0.12, 0.14, green)
        case .bottles:
            // Casier + bouteilles verre, cols et étiquettes.
            part(0, -0.20, 0, 0.66, 0.22, 0.50, wood)
            for (bx, bz) in [(-0.20, -0.12), (0.0, 0.10), (0.20, -0.10)] as [(Float, Float)] {
                part(bx, 0.02, bz, 0.17, 0.42, 0.17, glass)
                part(bx, 0.30, bz, 0.08, 0.18, 0.08, glass)
                part(bx, 0.42, bz, 0.09, 0.06, 0.09, gold)
                part(bx, -0.02, bz + 0.095, 0.11, 0.16, 0.02, paper)
            }
        case .jewelry:
            // Écrin ouvert, collier/montre, pierres émissives.
            part(0, -0.20, 0, 0.62, 0.14, 0.48, ink)
            part(0, -0.10, 0, 0.54, 0.08, 0.40, red)
            part(0, 0.08, -0.26, 0.62, 0.42, 0.07, ink)
            part(-0.16, -0.02, 0.02, 0.22, 0.08, 0.22, gold, emissive: 0.3)
            part(0.16, -0.02, 0.02, 0.20, 0.08, 0.20, steel)
            part(-0.16, 0.05, 0.02, 0.10, 0.06, 0.10, cyan, emissive: 0.9)
            part(0.16, 0.05, 0.02, 0.12, 0.05, 0.12, paper)
            part(0, -0.02, 0.18, 0.30, 0.05, 0.08, gold, emissive: 0.35)
        case .console:
            // Console / bobine : boîtier, écran, manette ou flasques.
            part(0, -0.14, 0, 0.66, 0.20, 0.48, ink)
            part(0, 0.12, -0.10, 0.58, 0.38, 0.06, darkSteel)
            part(0, 0.12, -0.06, 0.48, 0.28, 0.03, blue, emissive: 0.55)
            part(-0.18, -0.02, 0.28, 0.30, 0.09, 0.16, steel)
            part(-0.26, 0.04, 0.28, 0.06, 0.06, 0.06, red, emissive: 0.6)
            part(-0.10, 0.04, 0.28, 0.06, 0.06, 0.06, green, emissive: 0.6)
            part(0.22, -0.04, 0.24, 0.08, 0.08, 0.20, orange, emissive: 0.4)
        }
        // Étincelle Plan de casse au-dessus, sans faire tourner
        // le modèle : l'objet reste posé à sa place logique.
        let sparkle = 0.5 + 0.5 * sin(time * 3.1 + c.x * 0.7 + c.z)
        part(0, kind.centerAboveSupport + 0.22, 0,
             0.07, 0.07, 0.07, accent,
             emissive: 0.35 + sparkle * 0.55)
        if isObjective {
            out.append(BoxInstance(
                center: c + SIMD3(0, 0.95, 0),
                size: SIMD3(0.07, 1.9, 0.07), yaw: 0, pitch: 0,
                color: cyan, emissive: 0.8))
        }
        return out
    }
}
