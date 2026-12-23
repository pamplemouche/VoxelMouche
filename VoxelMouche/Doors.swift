import Foundation
import simd

// MARK: - Portes interactives
//
// Une porte = un encadrement existant (ouverture déjà percée dans un
// mur par les builders) + un battant voxel d'1 voxel d'épaisseur
// (0,1 m), détaillé par panneaux/vitre/poignée selon le style.
// Fermée, le battant remplit l'encadrement (collision grille).
// Ouverte, il est plaqué à plat contre le mur, du côté d'ouverture,
// décalé d'1 voxel de la face du mur (collision réelle, passage
// libre). Pendant l'animation (~0,45 s, pivotement de 180° autour de
// la charnière), les voxels du battant sont retirés et le battant est
// rendu en BoxInstance(s) pivotantes via le pipeline boîtes existant ;
// à la fin, les voxels survivants sont reposés dans la position
// finale. Collision pendant l'animation : passage libre (les boîtes
// sont visuelles), aucun voxel fantôme après.
//
// État et sauvegardes : aucun format ne change. L'état est reconstruit
// depuis la grille au chargement (battant présent en position fermée,
// présent en position ouverte, ou absent/détruit), pour la sandbox
// VMW1 comme pour les maps VMM1. Une ancienne sauvegarde sans
// battants donne donc des portes détruites (passages ouverts), jamais
// de porte fantôme ni de crash. Les définitions des portes placées
// dans le créateur sont persistées dans les métadonnées VMM1
// (champ optionnel, anciennes maps lisibles) ; leur état est lui
// aussi reconstruit depuis la grille.
//
// Destruction : si moins de 60 % des voxels du battant subsistent
// (masse, explosif, feu, effondrement, pinceau d'éditeur), la porte
// est marquée détruite : plus d'interaction, les restes restent en
// place, elle ne ressuscite jamais. Un battant partiellement abîmé
// garde ses trous en s'ouvrant/se fermant : seules les cellules
// survivantes sont déplacées.
//
// Le coffre des missions 2/3 n'est pas une porte interactive :
// c'est un bloc de métal (dureté 5), destructible au chalumeau,
// aux explosifs ou en véhicule à haute vitesse, comme tout mur.

/// Orientation du mur porteur : `.x` = mur le long de x (ouverture
/// étalée en x, épaisseur en z), `.z` = mur le long de z.
enum DoorAxis: Int {
    case x = 0
    case z = 1
}

/// Habillage du battant voxel.
enum DoorStyle: Int {
    case wood = 0       // panneaux bois, cadre bois foncé
    case darkWood       // entrée : bois foncé + vitre haute
    case glass          // cadre bois foncé + vitrage + traverse
    case white          // panneaux blancs (salle de bain)
    case sauna          // lattes bois + petite vitre haute
}

enum DoorState {
    case closed
    case open
    case animating
    case destroyed
}

/// Une cellule du battant en coordonnées locales : `u` le long de la
/// largeur depuis la charnière (0 = côté charnière), `v` hauteur
/// depuis le seuil, `w` décalage d'épaisseur (-1/0/+1, poignées).
struct DoorLeafCell {
    var u: Int
    var v: Int
    var w: Int
    var material: UInt8
}

struct Door {
    var name: String
    var axis: DoorAxis
    /// Étendue de l'ouverture le long du mur (voxels, bornes incluses).
    var span0: Int
    var span1: Int
    /// Épaisseur du mur porteur (voxels, bornes incluses).
    var wall0: Int
    var wall1: Int
    /// Seuil (premier voxel du battant) et hauteur du battant.
    var baseY: Int
    var height: Int
    /// Charnière au début de l'ouverture (span0) ou à la fin (span1).
    var hingeAtStart: Bool
    /// Côté d'ouverture : +1 vers les coordonnées d'épaisseur
    /// croissantes, -1 vers les décroissantes.
    var swingSign: Int
    var style: DoorStyle
    /// Porte placée par le joueur dans le créateur (persistée VMM1).
    var isCustom: Bool = false
    /// Porte de la villa historique : sur une migration d'ancienne
    /// sauvegarde, son battant n'est pas reposé (passage ouvert).
    var inLegacyEstate: Bool = false
    var state: DoorState = .closed
    /// Progression visuelle 0 = fermée, 1 = ouverte à plat.
    var animProgress: Float = 0
    var animFrom: Float = 0
    var animTo: Float = 0
    var animTime: Float = 0
    /// Cellules survivantes capturées pendant l'animation.
    var animCells: [DoorLeafCell] = []

    var width: Int { span1 - span0 + 1 }

    /// Centre de l'encadrement, en mètres.
    var centerMeters: SIMD3<Float> {
        let spanC = Float(span0 + span1 + 1) * 0.5
        let wallC = Float(wall0 + wall1 + 1) * 0.5
        let y = Float(baseY) + Float(height) * 0.5
        let p = axis == .x ? SIMD3<Float>(spanC, y, wallC)
                           : SIMD3<Float>(wallC, y, spanC)
        return p * World.voxelSize
    }
}

enum DoorToggleResult {
    case started(opening: Bool)
    case blocked        // destination occupée (meuble, gravats, joueur)
    case destroyed
    case animating
    case invalid
}

/// Fin d'animation, pour le son de claquement et l'haptique.
struct DoorAnimEvent {
    var name: String
    var opened: Bool
    var center: SIMD3<Float>
}

extension World {

    /// Durée d'un pivotement complet.
    static var doorAnimDuration: Float { 0.45 }
    /// En dessous de cette fraction de battant survivant, la porte
    /// est détruite.
    static var doorIntegrityThreshold: Float { 0.60 }

    // MARK: Définitions du domaine

    /// Définitions des portes de la Villa Côtière 160 x 128 m,
    /// définies avec la géométrie dans VillaCotiereEstate.swift.
    /// Définitions domaine, translatées si un offset de
    /// construction est actif (villa relocalisée en open world
    /// littéral) ; offset 0 en contrat/sandbox, inchangées.
    func estateDoorDefinitions() -> [Door] {
        World.villaCotiereDoorDefinitions().map { door in
            var d = door
            let ox = buildOffsetX != 0 || buildOffsetZ != 0
                ? buildOffsetX : Int(estateOffsetMeters.x * 10)
            let oz = buildOffsetX != 0 || buildOffsetZ != 0
                ? buildOffsetZ : Int(estateOffsetMeters.z * 10)
            if d.axis == .x {
                d.span0 += ox; d.span1 += ox
                d.wall0 += oz; d.wall1 += oz
            } else {
                d.span0 += oz; d.span1 += oz
                d.wall0 += ox; d.wall1 += ox
            }
            return d
        }
    }

    /// Portes des propriétés hors domaine : ouvertures percées
    /// par building() (1,2x2,2 m, mur sud), battant interactif
    /// sans aucun verrou de propriété : visite libre avant
    /// achat, panneau à côté jamais dans le passage.
    static func propertyDoorDefinitions() -> [Door] {
        func d(_ name: String, _ span: Int, _ wall: Int,
               _ style: DoorStyle) -> Door {
            Door(name: name, axis: .x, span0: span,
                 span1: span + 11, wall0: wall, wall1: wall + 1,
                 baseY: World.groundY + 1, height: 22,
                 hingeAtStart: true, swingSign: -1, style: style)
        }
        return [
            d("Loft des Docks visite", 1464, 12699, .darkWood),
            d("Atelier de l'Est visite", 8274, 12459, .darkWood),
            d("Penthouse Centre-Ville visite", 16024, 6239, .glass),
            d("Ferme de la plaine visite", 1984, 6099, .wood),
            d("Villa du Sud visite", 12874, 13359, .glass),
            d("Villa du Cap du Phare visite", 12529, 1519, .darkWood),
            d("Villa du Cap Lointain visite", 17329, 1839, .darkWood),
        ]
    }

    private func doorLeafMaterial(_ door: Door, u: Int, v: Int) -> UInt8 {
        let w = door.width
        let h = door.height
        // Plaque de poignée dorée, côté opposé à la charnière.
        if u == w - 2 && v >= 9 && v <= 11 { return Mat.gold }
        let border = u == 0 || u == w - 1 || v == 0 || v == h - 1
        // Contour des panneaux bas/haut.
        let panelEdge = ((u == 2 || u == w - 3)
                            && ((v >= 3 && v <= 9)
                                || (v >= 12 && v <= h - 4)))
            || ((v == 3 || v == 9 || v == 12 || v == h - 4)
                && u >= 2 && u <= w - 3)
        switch door.style {
        case .wood:
            if border || panelEdge { return Mat.woodDark }
            return Mat.wood
        case .darkWood:
            if u >= 2 && u <= w - 3 && v >= 13 && v <= h - 4 {
                return Mat.glass
            }
            if panelEdge && v <= 9 { return Mat.wood }
            return Mat.woodDark
        case .glass:
            if border || v == 10 || v == 11 || u == w / 2 {
                return Mat.woodDark
            }
            return Mat.glass
        case .white:
            if border || panelEdge { return Mat.plaster }
            return Mat.white
        case .sauna:
            if border { return Mat.woodDark }
            if u >= 2 && u <= w - 3 && v >= 15 && v <= h - 4 {
                return Mat.glass
            }
            return v % 3 == 0 ? Mat.woodDark : Mat.wood
        }
    }

    /// Toutes les cellules du battant intact (plan + 2 poignées).
    func doorLeafCells(_ door: Door) -> [DoorLeafCell] {
        var cells: [DoorLeafCell] = []
        cells.reserveCapacity(door.width * door.height + 2)
        for v in 0..<door.height {
            for u in 0..<door.width {
                cells.append(DoorLeafCell(
                    u: u, v: v, w: 0,
                    material: doorLeafMaterial(door, u: u, v: v)))
            }
        }
        // Poignées saillantes des deux faces, à 1,0 m du seuil :
        // on peut viser/actionner la porte des deux côtés.
        cells.append(DoorLeafCell(u: door.width - 2, v: 10, w: -1,
                                  material: Mat.gold))
        cells.append(DoorLeafCell(u: door.width - 2, v: 10, w: 1,
                                  material: Mat.gold))
        return cells
    }

    /// Coordonnée voxel d'une cellule en position fermée ou ouverte
    /// (plaquée contre le mur, côté d'ouverture).
    func doorCellCoord(_ door: Door, _ cell: DoorLeafCell,
                       open: Bool) -> (Int, Int, Int) {
        let span: Int
        let thick: Int
        if !open {
            span = door.hingeAtStart ? door.span0 + cell.u
                                     : door.span1 - cell.u
            thick = (door.wall0 + door.wall1) / 2 + cell.w
        } else {
            span = door.hingeAtStart ? door.span0 - 1 - cell.u
                                     : door.span1 + 1 + cell.u
            let plane = door.swingSign > 0 ? door.wall1 + 1
                                           : door.wall0 - 1
            thick = plane - cell.w
        }
        let y = door.baseY + cell.v
        return door.axis == .x ? (span, y, thick) : (thick, y, span)
    }

    /// Fraction de cellules présentes au matériau exact attendu.
    private func doorLeafMatchFraction(_ door: Door,
                                       open: Bool) -> Float {
        let cells = doorLeafCells(door)
        guard !cells.isEmpty else { return 0 }
        var present = 0
        for cell in cells {
            let c = doorCellCoord(door, cell, open: open)
            if voxel(c.0, c.1, c.2) == cell.material { present += 1 }
        }
        return Float(present) / Float(cells.count)
    }

    /// Fraction de cellules occupées par un solide quelconque
    /// (intégrité en jeu : un battant repeint ou couvert de gravats
    /// compte encore comme présent tant qu'il bouche le passage).
    private func doorLeafSolidFraction(_ door: Door,
                                       open: Bool) -> Float {
        let cells = doorLeafCells(door)
        guard !cells.isEmpty else { return 0 }
        var present = 0
        for cell in cells {
            let c = doorCellCoord(door, cell, open: open)
            if Mat.isSolid(voxel(c.0, c.1, c.2)) { present += 1 }
        }
        return Float(present) / Float(cells.count)
    }

    /// Fraction de cellules libres (air) à la destination : sert à
    /// choisir charnière/sens et à refuser une ouverture bloquée.
    private func doorDestinationAirFraction(_ door: Door,
                                            open: Bool) -> Float {
        let cells = doorLeafCells(door)
        guard !cells.isEmpty else { return 0 }
        var free = 0
        for cell in cells {
            let c = doorCellCoord(door, cell, open: open)
            let m = voxel(c.0, c.1, c.2)
            if m == Mat.air || m == Mat.water { free += 1 }
        }
        return Float(free) / Float(cells.count)
    }

    /// Pose des cellules du battant, uniquement dans l'air (jamais
    /// d'écrasement de meuble/gravats). Retourne le nombre posé.
    @discardableResult
    private func placeDoorLeaf(_ door: Door, open: Bool,
                               cells: [DoorLeafCell]? = nil) -> Int {
        var placed = 0
        for cell in cells ?? doorLeafCells(door) {
            let c = doorCellCoord(door, cell, open: open)
            let m = voxel(c.0, c.1, c.2)
            if m == Mat.air || m == Mat.water {
                setVoxelForDoor(c.0, c.1, c.2, cell.material)
                placed += 1
            }
        }
        return placed
    }

    /// Retire les cellules exactes du battant et les retourne
    /// (capture des survivants avant animation). Tout le reste
    /// (gravats, blocs posés, restes repeints) reste en place.
    private func captureDoorLeaf(_ door: Door,
                                 open: Bool) -> [DoorLeafCell] {
        var captured: [DoorLeafCell] = []
        for cell in doorLeafCells(door) {
            let c = doorCellCoord(door, cell, open: open)
            if voxel(c.0, c.1, c.2) == cell.material {
                setVoxelForDoor(c.0, c.1, c.2, Mat.air)
                captured.append(cell)
            }
        }
        return captured
    }

    // MARK: Construction / reconstruction

    /// Fraction du battant ouvert reposant sur un sol solide
    /// (dalle en baseY-1). Une porte terrasse ouverte vers
    /// l'extérieur ou une porte de hall ouverte au-dessus d'une
    /// trémie n'a aucun support : elle paraît volante.
    private func doorOpenSupportFraction(_ door: Door) -> Float {
        var supported = 0
        var total = 0
        for u in 0..<door.width {
            let cell = DoorLeafCell(u: u, v: 0, w: 0,
                                    material: Mat.air)
            let c = doorCellCoord(door, cell, open: true)
            total += 1
            if Mat.isSolid(voxel(c.0, door.baseY - 1, c.2)) {
                supported += 1
            }
        }
        return total == 0 ? 0 : Float(supported) / Float(total)
    }

    /// Vrai si le battant ouvert recouvre l'emprise d'une volée
    /// déclarée au même niveau : il barrerait la circulation.
    private func doorOpenOverlapsStair(_ door: Door) -> Bool {
        let a = doorCellCoord(
            door, DoorLeafCell(u: 0, v: 0, w: 0,
                               material: Mat.air), open: true)
        let b = doorCellCoord(
            door, DoorLeafCell(u: door.width - 1, v: 0, w: 0,
                               material: Mat.air), open: true)
        let minX = Float(min(a.0, b.0)) / 10
        let maxX = Float(max(a.0, b.0) + 1) / 10
        let minZ = Float(min(a.2, b.2)) / 10
        let maxZ = Float(max(a.2, b.2) + 1) / 10
        let base = Float(door.baseY) / 10
        for spec in stairSpecs {
            let yLo = min(spec.start.y, spec.end.y) - 0.2
            let yHi = max(spec.start.y, spec.end.y) + 0.2
            guard base >= yLo && base <= yHi else { continue }
            let half = spec.widthMeters / 2
            let sMinX = min(spec.start.x, spec.end.x) - half
            let sMaxX = max(spec.start.x, spec.end.x) + half
            let sMinZ = min(spec.start.z, spec.end.z) - half
            let sMaxZ = max(spec.start.z, spec.end.z) + half
            if minX < sMaxX && sMinX < maxX
                && minZ < sMaxZ && sMinZ < maxZ {
                return true
            }
        }
        return false
    }

    /// Score d'une combinaison : air à destination, support du
    /// battant ouvert, pénalité recouvrement d'escalier.
    private func doorComboScore(_ door: Door, index: Int) -> Float {
        let air = doorDestinationAirFraction(door, open: true)
        let support = doorOpenSupportFraction(door)
        var score = air + support * 0.35 - Float(index) * 0.02
        if doorOpenOverlapsStair(door) { score -= 0.5 }
        return score
    }

    /// Les 4 combinaisons charnière/sens, préférée d'abord.
    private func doorCombos(_ door: Door) -> [Door] {
        var combos: [Door] = []
        for (hinge, swing) in [(door.hingeAtStart, door.swingSign),
                               (!door.hingeAtStart, door.swingSign),
                               (door.hingeAtStart, -door.swingSign),
                               (!door.hingeAtStart, -door.swingSign)] {
            var d = door
            d.hingeAtStart = hinge
            d.swingSign = swing
            combos.append(d)
        }
        return combos
    }

    /// Choisit la combinaison dont la position ouverte est la plus
    /// libre (petite pénalité d'écart à la préférence), ou nil si
    /// l'encadrement ou toutes les positions ouvertes sont bouchés :
    /// la porte est alors sautée proprement, passage laissé ouvert.
    private func fittedDoor(_ definition: Door) -> Door? {
        guard doorDestinationAirFraction(definition, open: false)
                >= 0.90 else { return nil }
        var best: Door? = nil
        var bestScore: Float = -1
        var bestAir: Float = 0
        for (i, combo) in doorCombos(definition).enumerated() {
            let air = doorDestinationAirFraction(combo, open: true)
            let score = doorComboScore(combo, index: i)
            if score > bestScore {
                bestScore = score
                bestAir = air
                best = combo
            }
        }
        // Seuil à 0,82 : plinthes/lambris le long du mur peuvent
        // occuper le bas du plan ouvert sans empêcher la porte
        // (le battant se pose dans l'air restant, l'intégrité
        // compte ces voxels comme présents).
        guard bestAir >= 0.82, var door = best else { return nil }
        door.state = .closed
        door.animProgress = 0
        door.animCells = []
        return door
    }

    /// Reconstruit l'état d'une porte depuis la grille : battant
    /// exact en position ouverte, fermée, ou détruit. Essaie les 4
    /// combinaisons, donc une porte ouverte sur sa charnière/sens de
    /// repli est retrouvée telle quelle après sauvegarde.
    private func reconstructedDoor(_ definition: Door) -> Door {
        var bestOpen: Door? = nil
        var bestOpenFrac: Float = 0
        var bestClosed: Door? = nil
        var bestClosedFrac: Float = 0
        for combo in doorCombos(definition) {
            let openFrac = doorLeafMatchFraction(combo, open: true)
            if openFrac > bestOpenFrac {
                bestOpenFrac = openFrac
                bestOpen = combo
            }
            let closedFrac = doorLeafMatchFraction(combo, open: false)
            if closedFrac > bestClosedFrac {
                bestClosedFrac = closedFrac
                bestClosed = combo
            }
        }
        let threshold = World.doorIntegrityThreshold
        if bestOpenFrac >= threshold, bestOpenFrac > bestClosedFrac,
           var door = bestOpen {
            door.state = .open
            door.animProgress = 1
            door.animCells = []
            return door
        }
        if bestClosedFrac >= threshold, var door = bestClosed {
            // Sens d'ouverture : préféré s'il est libre, sinon l'autre.
            let preferredAir = doorDestinationAirFraction(door,
                                                          open: true)
            if preferredAir < 0.80 {
                var flipped = door
                flipped.swingSign = -door.swingSign
                if doorDestinationAirFraction(flipped, open: true)
                    > preferredAir {
                    door = flipped
                }
            }
            door.state = .closed
            door.animProgress = 0
            door.animCells = []
            return door
        }
        var door = definition
        door.state = .destroyed
        door.animProgress = 0
        door.animCells = []
        return door
    }

    /// Point d'entrée appelé par `buildWorld` après la passe
    /// visuelle. `placeLeaves` faux sur migration d'ancienne
    /// sauvegarde : les portes de la villa historique sont
    /// reconstruites depuis la grille recollée (absentes = détruites,
    /// passages ouverts comme avant), celles des bâtiments neufs
    /// (aile est, pool house, orangeraie, galerie) sont posées.
    /// Validation géométrique des portes posées : seuil sur sol
    /// solide, montant charnière et linteau présents, battant
    /// ouvert supporté et hors emprise d'escalier. Toute failure
    /// devient une violation d'architecture nommée.
    func validateDoorArchitecture() {
        for door in doors where door.state == .closed
            || door.state == .open {
            var floorSolid = 0
            for span in door.span0...door.span1 {
                let thick = (door.wall0 + door.wall1) / 2
                let m = door.axis == .x
                    ? voxel(span, door.baseY - 1, thick)
                    : voxel(thick, door.baseY - 1, span)
                if Mat.isSolid(m) { floorSolid += 1 }
            }
            if Float(floorSolid) / Float(door.width) < 0.8 {
                recordArchitectureViolation(
                    "Porte sans sol au seuil: \(door.name)")
            }
            let jambSpan = door.hingeAtStart ? door.span0 - 1
                                             : door.span1 + 1
            let thick = (door.wall0 + door.wall1) / 2
            var jamb = 0
            for v in 0..<door.height {
                let m = door.axis == .x
                    ? voxel(jambSpan, door.baseY + v, thick)
                    : voxel(thick, door.baseY + v, jambSpan)
                if Mat.isSolid(m) { jamb += 1 }
            }
            var lintel = 0
            for span in door.span0...door.span1 {
                let m = door.axis == .x
                    ? voxel(span, door.baseY + door.height, thick)
                    : voxel(thick, door.baseY + door.height, span)
                if Mat.isSolid(m) { lintel += 1 }
            }
            if Float(jamb) / Float(door.height) < 0.8
                || Float(lintel) / Float(door.width) < 0.8 {
                recordArchitectureViolation(
                    "Porte sans encadrement: \(door.name)")
            }
            if doorOpenSupportFraction(door) < 0.5 {
                recordArchitectureViolation(
                    "Battant ouvert sans support: \(door.name)")
            }
            if doorOpenOverlapsStair(door) {
                recordArchitectureViolation(
                    "Battant ouvert sur escalier: \(door.name)")
            }
        }
    }

    func buildDoors(placeLeaves: Bool = true) {
        doors = []
        for definition in estateDoorDefinitions() {
            if placeLeaves || !definition.inLegacyEstate {
                if let door = fittedDoor(definition) {
                    doors.append(door)
                    placeDoorLeaf(door, open: false)
                } else {
                    // Plus de skip silencieux : une ouverture
                    // bouchée par l'intérieur est une violation
                    // d'architecture nommée et testable.
                    recordArchitectureViolation(
                        "Porte rejetée: \(definition.name)")
                }
            } else {
                doors.append(reconstructedDoor(definition))
            }
        }
        validateDoorArchitecture()
    }

    /// Battants des propriétés posés après construction des
    /// bâtiments (jamais avant : building() perce l'air).
    func buildPropertyDoors() {
        for definition in World.propertyDoorDefinitions() {
            if let door = fittedDoor(definition) {
                doors.append(door)
                placeDoorLeaf(door, open: false)
            } else {
                recordArchitectureViolation(
                    "Porte propriété rejetée: \(definition.name)")
            }
        }
    }

    /// Après chargement d'une grille (sandbox VMW1, map VMM1) :
    /// définitions du domaine et/ou portes placées, état reconstruit
    /// depuis la grille. Aucun format de sauvegarde ne change.
    func reconstructDoorsFromGrid(includeEstate: Bool,
                                  includeProperties: Bool = false,
                                  custom: [Door]) {
        var result: [Door] = []
        if includeEstate {
            for definition in estateDoorDefinitions() {
                result.append(reconstructedDoor(definition))
            }
        }
        if includeProperties {
            for definition in World.propertyDoorDefinitions() {
                result.append(reconstructedDoor(definition))
            }
        }
        for definition in custom {
            result.append(reconstructedDoor(definition))
        }
        doors = result
    }

    // MARK: Intégrité, visée, bascule, animation

    /// Fraction de battant survivant (1 pendant l'animation,
    /// 0 si détruite).
    func doorIntegrity(_ door: Door) -> Float {
        switch door.state {
        case .closed: return doorLeafSolidFraction(door, open: false)
        case .open: return doorLeafSolidFraction(door, open: true)
        case .animating: return 1
        case .destroyed: return 0
        }
    }

    /// Marque détruites les portes dont le battant a été emporté
    /// (masse, explosif, feu, effondrement). Les restes restent.
    /// Phase 0 : si l'encadrement porteur (montant côté charnière
    /// + linteau) a disparu, le battant ne flotte plus : il tombe
    /// en gravats au seuil et la porte passe détruite.
    func refreshDoorIntegrity(avoidingPlayer: SIMD3<Float>) {
        for i in doors.indices {
            let door = doors[i]
            guard door.state == .closed || door.state == .open
            else { continue }
            if doorIntegrity(door) < World.doorIntegrityThreshold {
                doors[i].state = .destroyed
                doors[i].animCells = []
                continue
            }
            // Échantillon d'appui : 3 points du montant charnière,
            // 3 points du linteau. Moins de 2 appuis solides sur 6
            // = encadrement emporté.
            let jambSpan = door.hingeAtStart ? door.span0 - 1
                                             : door.span1 + 1
            let thick = (door.wall0 + door.wall1) / 2
            var supports = 0
            for v in [2, door.height / 2, door.height - 3] {
                let y = door.baseY + v
                let m = door.axis == .x
                    ? voxel(jambSpan, y, thick)
                    : voxel(thick, y, jambSpan)
                if Mat.isSolid(m) { supports += 1 }
            }
            for span in [door.span0, (door.span0 + door.span1) / 2,
                         door.span1] {
                let y = door.baseY + door.height
                let m = door.axis == .x
                    ? voxel(span, y, thick)
                    : voxel(thick, y, span)
                if Mat.isSolid(m) { supports += 1 }
            }
            if supports < 2 {
                let captured = captureDoorLeaf(
                    door, open: door.state == .open)
                if !captured.isEmpty {
                    let c = door.centerMeters
                    depositRubble(
                        center: SIMD3<Float>(
                            c.x,
                            Float(door.baseY) * World.voxelSize,
                            c.z),
                        material: Mat.wood,
                        voxelCount: min(240, captured.count),
                        avoidingPlayer: avoidingPlayer)
                }
                doors[i].state = .destroyed
                doors[i].animCells = []
            }
        }
    }

    /// Porte visée par un voxel du battant (des deux faces), ou nil.
    /// Vérifie l'intégrité au passage : un battant trop abîmé passe
    /// détruit et l'outil reprend la main.
    func doorIndex(atVoxel voxelCoord: (Int, Int, Int)) -> Int? {
        for i in doors.indices {
            let door = doors[i]
            guard door.state == .closed || door.state == .open
            else { continue }
            guard voxelCoord.1 >= door.baseY,
                  voxelCoord.1 < door.baseY + door.height
            else { continue }
            let open = door.state == .open
            var hit = false
            for cell in doorLeafCells(door) {
                let c = doorCellCoord(door, cell, open: open)
                if c.0 == voxelCoord.0 && c.1 == voxelCoord.1
                    && c.2 == voxelCoord.2 {
                    hit = true
                    break
                }
            }
            guard hit else { continue }
            if doorIntegrity(door) < World.doorIntegrityThreshold {
                doors[i].state = .destroyed
                return nil
            }
            return i
        }
        return nil
    }

    /// Boîte englobante (mètres) de la position de destination, pour
    /// refuser de fermer/ouvrir sur le joueur.
    func doorDestinationBounds(index: Int)
        -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        guard doors.indices.contains(index) else { return nil }
        let door = doors[index]
        guard door.state == .closed || door.state == .open
        else { return nil }
        let open = door.state == .closed
        var lo = (Int.max, Int.max, Int.max)
        var hi = (Int.min, Int.min, Int.min)
        for cell in doorLeafCells(door) {
            let c = doorCellCoord(door, cell, open: open)
            lo = (min(lo.0, c.0), min(lo.1, c.1), min(lo.2, c.2))
            hi = (max(hi.0, c.0), max(hi.1, c.1), max(hi.2, c.2))
        }
        let s = World.voxelSize
        return (SIMD3(Float(lo.0), Float(lo.1), Float(lo.2)) * s,
                SIMD3(Float(hi.0 + 1), Float(hi.1 + 1),
                      Float(hi.2 + 1)) * s)
    }

    /// Ouvre ou ferme la porte : capture les cellules survivantes,
    /// retire les voxels, lance le pivotement. Refuse si la
    /// destination est trop occupée (meuble, gravats, blocs posés).
    func toggleDoor(index: Int) -> DoorToggleResult {
        guard doors.indices.contains(index) else { return .invalid }
        var door = doors[index]
        switch door.state {
        case .animating: return .animating
        case .destroyed: return .destroyed
        case .closed, .open: break
        }
        if doorIntegrity(door) < World.doorIntegrityThreshold {
            doors[index].state = .destroyed
            return .destroyed
        }
        let opening = door.state == .closed
        // Destination libre ? Les cellules encore occupées par le
        // battant actuel (recouvrement poignée) comptent comme libres.
        let destCells = doorLeafCells(door)
        var free = 0
        for cell in destCells {
            let c = doorCellCoord(door, cell, open: opening)
            let m = voxel(c.0, c.1, c.2)
            // Même matériau ne compte pas libre : la cellule ne
            // serait pas écrasée et le battant perdrait des voxels.
            if m == Mat.air || m == Mat.water {
                free += 1
            }
        }
        if Float(free) / Float(max(1, destCells.count)) < 0.85 {
            return .blocked
        }
        let captured = captureDoorLeaf(door, open: !opening)
        if Float(captured.count) / Float(max(1, destCells.count))
            < World.doorIntegrityThreshold {
            // Battant méconnaissable (repeint/recouvert) : on repose
            // ce qui a été retiré et la porte est déclarée détruite,
            // plutôt que de faire disparaître des blocs du joueur.
            placeDoorLeaf(door, open: !opening, cells: captured)
            doors[index].state = .destroyed
            return .destroyed
        }
        door.state = .animating
        door.animFrom = opening ? 0 : 1
        door.animTo = opening ? 1 : 0
        door.animProgress = door.animFrom
        door.animTime = 0
        door.animCells = captured
        doors[index] = door
        return .started(opening: opening)
    }

    /// Avance les pivotements ; à la fin repose les voxels
    /// survivants dans la position finale et émet un événement
    /// (claquement). Vérifie aussi l'intégrité des portes au repos.
    func updateDoors(dt: Float,
                     avoidingPlayer: SIMD3<Float>) -> [DoorAnimEvent] {
        var events: [DoorAnimEvent] = []
        for i in doors.indices where doors[i].state == .animating {
            doors[i].animTime += dt
            let t = clampf(doors[i].animTime
                           / World.doorAnimDuration, 0, 1)
            let eased = t * t * (3 - 2 * t)
            doors[i].animProgress = doors[i].animFrom
                + (doors[i].animTo - doors[i].animFrom) * eased
            if t >= 1 {
                let door = doors[i]
                let opened = door.animTo > 0.5
                placeDoorLeaf(door, open: opened,
                              cells: door.animCells)
                doors[i].state = opened ? .open : .closed
                doors[i].animProgress = door.animTo
                doors[i].animCells = []
                if doorIntegrity(doors[i])
                    < World.doorIntegrityThreshold {
                    doors[i].state = .destroyed
                }
                events.append(DoorAnimEvent(name: door.name,
                                            opened: opened,
                                            center: door.centerMeters))
            }
        }
        refreshDoorIntegrity(avoidingPlayer: avoidingPlayer)
        return events
    }

    /// Termine immédiatement les animations (sauvegarde, test de
    /// map) : le battant se repose dans sa position de destination,
    /// jamais perdu entre deux états dans un fichier.
    func finalizeDoorAnimations() {
        for i in doors.indices where doors[i].state == .animating {
            let door = doors[i]
            let opened = door.animTo > 0.5
            placeDoorLeaf(door, open: opened, cells: door.animCells)
            doors[i].state = opened ? .open : .closed
            doors[i].animProgress = door.animTo
            doors[i].animCells = []
        }
    }

    // MARK: Rendu du battant pendant le pivotement

    /// Boîtes du battant en cours de pivotement : une par colonne et
    /// par tronçon vertical survivant (les trous de dégâts se
    /// voient), plus les poignées. Base explicite partagée par
    /// colonne : le battant tourne comme un seul objet rigide autour
    /// de la charnière.
    func doorAnimationBoxes() -> [BoxInstance] {
        var boxes: [BoxInstance] = []
        for door in doors where door.state == .animating {
            // Tronçons verticaux par colonne (plan w = 0).
            var columns: [Int: [DoorLeafCell]] = [:]
            for cell in door.animCells where cell.w == 0 {
                columns[cell.u, default: []].append(cell)
            }
            for (u, column) in columns {
                let sorted = column.sorted { $0.v < $1.v }
                var runStart = sorted[0].v
                var runEnd = sorted[0].v
                var runMat = sorted[0].material
                func emitRun() {
                    let vCenter = Float(runStart + runEnd + 1) * 0.5
                    let (center, basis) = doorLeafTransform(
                        door, u: Float(u) + 0.5, v: vCenter, w: 0)
                    var color = Mat.color(runMat)
                    if runMat == Mat.glass { color.w = 0.55 }
                    boxes.append(BoxInstance(
                        center: center,
                        size: SIMD3(0.095,
                                    Float(runEnd - runStart + 1) * 0.1,
                                    0.095),
                        basis: basis, color: color, emissive: 0))
                }
                for cell in sorted.dropFirst() {
                    if cell.v == runEnd + 1
                        && cell.material == runMat {
                        runEnd = cell.v
                    } else {
                        emitRun()
                        runStart = cell.v
                        runEnd = cell.v
                        runMat = cell.material
                    }
                }
                emitRun()
            }
            // Poignées saillantes.
            for cell in door.animCells where cell.w != 0 {
                let (center, basis) = doorLeafTransform(
                    door, u: Float(cell.u) + 0.5,
                    v: Float(cell.v) + 0.5, w: Float(cell.w))
                boxes.append(BoxInstance(
                    center: center, size: SIMD3(0.09, 0.09, 0.09),
                    basis: basis, color: Mat.color(cell.material),
                    emissive: 0))
            }
        }
        return boxes
    }

    /// Centre + base d'orientation d'un point du battant pendant le
    /// pivotement. `u` = distance à la charnière en voxels, `v` =
    /// hauteur depuis le seuil en voxels, `w` = décalage d'épaisseur.
    /// Le pivot est à mi-chemin entre le plan fermé (centre du mur)
    /// et le plan ouvert (plaqué contre la face du mur) : à 180° le
    /// battant retombe exactement sur ses voxels ouverts.
    private func doorLeafTransform(
        _ door: Door, u: Float, v: Float, w: Float)
        -> (SIMD3<Float>, simd_float3x3) {
        let hingeEdge = door.hingeAtStart ? Float(door.span0)
                                          : Float(door.span1 + 1)
        let dirSpan: Float = door.hingeAtStart ? 1 : -1
        let closedT = Float((door.wall0 + door.wall1) / 2) + 0.5
        let openPlane = door.swingSign > 0
            ? Float(door.wall1 + 1) + 0.5
            : Float(door.wall0 - 1) + 0.5
        let pivotT = (closedT + openPlane) * 0.5
        let s0 = dirSpan * u
        let t0 = (closedT + w) - pivotT
        let angle = Float(door.swingSign) * dirSpan
            * door.animProgress * Float.pi
        let cosA = cos(angle)
        let sinA = sin(angle)
        let s = hingeEdge + s0 * cosA - t0 * sinA
        let t = pivotT + s0 * sinA + t0 * cosA
        let y = Float(door.baseY) + v
        let centerVoxel = door.axis == .x
            ? SIMD3<Float>(s, y, t) : SIMD3<Float>(t, y, s)
        // Direction du battant (charnière → bord libre) dans le plan
        // (span, épaisseur), puis dans le monde.
        let leafS = dirSpan * cosA
        let leafT = dirSpan * sinA
        let xAxis = door.axis == .x
            ? SIMD3<Float>(leafS, 0, leafT)
            : SIMD3<Float>(leafT, 0, leafS)
        let yAxis = SIMD3<Float>(0, 1, 0)
        let zAxis = simd_cross(xAxis, yAxis)
        var basis = matrix_identity_float3x3
        basis.columns.0 = xAxis
        basis.columns.1 = yAxis
        basis.columns.2 = zAxis
        return (centerVoxel * World.voxelSize, basis)
    }

    // MARK: Créateur de map : portes placées

    /// Index grille d'un voxel (même formule que `World.index`),
    /// pour les changements annulables de l'éditeur.
    private func doorGridIndex(_ x: Int, _ y: Int, _ z: Int) -> Int {
        (y * World.depth + z) * World.width + x
    }

    /// Une porte placée chevauche-t-elle un encadrement existant ?
    private func doorFrameOverlaps(_ candidate: Door) -> Bool {
        for door in doors {
            let yOverlap = candidate.baseY < door.baseY + door.height
                && door.baseY < candidate.baseY + candidate.height
            guard yOverlap else { continue }
            // Rectangles au sol (x, z) des encadrements.
            func rect(_ d: Door) -> (Int, Int, Int, Int) {
                d.axis == .x
                    ? (d.span0, d.span1, d.wall0, d.wall1)
                    : (d.wall0, d.wall1, d.span0, d.span1)
            }
            let a = rect(candidate)
            let b = rect(door)
            if a.0 <= b.1 && b.0 <= a.1 && a.2 <= b.3 && b.2 <= a.3 {
                return true
            }
        }
        return false
    }

    /// Pose une porte du créateur dans un mur visé : perce
    /// l'ouverture (0,9 × 2,2 m) dans l'épaisseur du mur, choisit la
    /// charnière/sens dont la position ouverte est la plus libre,
    /// pose le battant fermé. Retourne l'index, les changements
    /// voxel annulables et la liberté de la position ouverte
    /// (pour avertir si le battant est encombré), ou nil si refusé
    /// (hors terrain, chevauchement, hauteur impossible).
    func addEditorDoor(name: String, axis: DoorAxis,
                       centerSpan: Int, wall0: Int, wall1: Int,
                       baseY: Int, preferredSwing: Int,
                       bounds: MapBounds)
        -> (index: Int, changes: [EditorVoxelChange],
            openAirFraction: Float)? {
        let width = 9
        let height = 22
        var candidate = Door(
            name: name, axis: axis,
            span0: centerSpan - width / 2,
            span1: centerSpan - width / 2 + width - 1,
            wall0: min(wall0, wall1), wall1: max(wall0, wall1),
            baseY: baseY, height: height,
            hingeAtStart: true,
            swingSign: preferredSwing >= 0 ? 1 : -1,
            style: .wood, isCustom: true)
        // Emprise et hauteur saines.
        let spanIn = candidate.span0 >= (axis == .x
                                         ? bounds.minX : bounds.minZ)
            && candidate.span1 <= (axis == .x
                                   ? bounds.maxX : bounds.maxZ)
        let wallIn = candidate.wall0 >= (axis == .x
                                         ? bounds.minZ : bounds.minX)
            && candidate.wall1 <= (axis == .x
                                   ? bounds.maxZ : bounds.maxX)
        guard spanIn, wallIn, baseY >= 6,
              baseY + height <= World.height - 6,
              !doorFrameOverlaps(candidate) else { return nil }
        // Encadrement réel exigé : sol sous le seuil, au moins un
        // montant et un linteau solides. Une porte du créateur ne
        // flotte plus dans l'air ni sans support.
        func frameSolid(span: Int, y: Int) -> Bool {
            let thick = (candidate.wall0 + candidate.wall1) / 2
            let m = axis == .x ? voxel(span, y, thick)
                               : voxel(thick, y, span)
            return Mat.isSolid(m)
        }
        var floorCount = 0
        var lintelCount = 0
        for span in candidate.span0...candidate.span1 {
            if frameSolid(span: span, y: baseY - 1) {
                floorCount += 1
            }
            if frameSolid(span: span, y: baseY + height) {
                lintelCount += 1
            }
        }
        func jambCount(_ span: Int) -> Int {
            var n = 0
            for v in 0..<height
            where frameSolid(span: span, y: baseY + v) { n += 1 }
            return n
        }
        guard Float(floorCount) / Float(width) >= 0.8,
              Float(lintelCount) / Float(width) >= 0.8,
              max(jambCount(candidate.span0 - 1),
                  jambCount(candidate.span1 + 1)) * 5 >= height * 4
        else { return nil }

        var changes: [EditorVoxelChange] = []
        // Perce l'ouverture dans l'épaisseur du mur.
        for v in 0..<height {
            for span in candidate.span0...candidate.span1 {
                for wall in candidate.wall0...candidate.wall1 {
                    let c = axis == .x
                        ? (span, baseY + v, wall)
                        : (wall, baseY + v, span)
                    let old = voxel(c.0, c.1, c.2)
                    if old != Mat.air {
                        changes.append(EditorVoxelChange(
                            index: doorGridIndex(c.0, c.1, c.2),
                            old: old, new: Mat.air))
                        setVoxelForDoor(c.0, c.1, c.2, Mat.air)
                    }
                }
            }
        }
        // Meilleure combinaison charnière/sens (position ouverte).
        var best = candidate
        var bestScore: Float = -1
        var bestAir: Float = 0
        for (i, combo) in doorCombos(candidate).enumerated() {
            let air = doorDestinationAirFraction(combo, open: true)
            let score = doorComboScore(combo, index: i)
            if score > bestScore {
                bestScore = score
                bestAir = air
                best = combo
            }
        }
        candidate = best
        candidate.state = .closed
        candidate.animProgress = 0
        // Pose le battant fermé, changements annulables compris.
        for cell in doorLeafCells(candidate) {
            let c = doorCellCoord(candidate, cell, open: false)
            let old = voxel(c.0, c.1, c.2)
            if old == Mat.air || old == Mat.water {
                changes.append(EditorVoxelChange(
                    index: doorGridIndex(c.0, c.1, c.2),
                    old: old, new: cell.material))
                setVoxelForDoor(c.0, c.1, c.2, cell.material)
            }
        }
        doors.append(candidate)
        return (doors.count - 1, changes, bestAir)
    }

    /// Supprime une porte placée : retire les restes exacts du
    /// battant (positions fermée et ouverte) et la définition.
    /// L'ouverture percée reste (c'est un trou dans le mur, rebouchable
    /// au pinceau). Retourne les changements annulables.
    func removeEditorDoor(index: Int) -> [EditorVoxelChange]? {
        guard doors.indices.contains(index), doors[index].isCustom
        else { return nil }
        let door = doors[index]
        var changes: [EditorVoxelChange] = []
        var seen: Set<Int> = []
        for open in [false, true] {
            for cell in doorLeafCells(door) {
                let c = doorCellCoord(door, cell, open: open)
                let idx = doorGridIndex(c.0, c.1, c.2)
                guard !seen.contains(idx),
                      voxel(c.0, c.1, c.2) == cell.material
                else { continue }
                seen.insert(idx)
                changes.append(EditorVoxelChange(
                    index: idx, old: cell.material, new: Mat.air))
                setVoxelForDoor(c.0, c.1, c.2, Mat.air)
            }
        }
        doors.remove(at: index)
        return changes
    }

    /// Fait tourner charnière/sens d'une porte placée (bouton
    /// Rotation de l'éditeur) : le battant fermé ne bouge pas, seule
    /// la position ouverte change. Retourne une description courte.
    func cycleEditorDoorSwing(index: Int) -> String? {
        guard doors.indices.contains(index), doors[index].isCustom
        else { return nil }
        let door = doors[index]
        let combos: [(Bool, Int)] = [(true, 1), (false, 1),
                                     (false, -1), (true, -1)]
        let current = combos.firstIndex {
            $0.0 == door.hingeAtStart && $0.1 == door.swingSign
        } ?? 0
        let next = combos[(current + 1) % combos.count]
        doors[index].hingeAtStart = next.0
        doors[index].swingSign = next.1
        let air = doorDestinationAirFraction(doors[index], open: true)
        return air >= 0.90
            ? "Charnière/sens d'ouverture modifié"
            : "Charnière/sens modifié — position ouverte encombrée"
    }
}
