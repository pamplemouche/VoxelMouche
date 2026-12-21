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
// Le coffre des missions 2/3 n'est volontairement pas une porte
// interactive : il reste scellé en métal, lisible comme tel.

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

    /// Conversion coordonnées locales villa (échelle 1,6, décalage
    /// 30) vers coordonnées monde, même formule que `fill` :
    /// [30 + floor(1,6a), 30 + floor(1,6(b+1)) - 1].
    private static func villaSpan(_ a: Int, _ b: Int) -> (Int, Int) {
        (30 + (a * 16) / 10, 30 + ((b + 1) * 16) / 10 - 1)
    }

    private static func villaDoor(
        _ name: String, axis: DoorAxis,
        span: (Int, Int), wall: (Int, Int), baseY: Int,
        hingeAtStart: Bool, swingSign: Int,
        style: DoorStyle) -> Door {
        let s = villaSpan(span.0, span.1)
        let w = villaSpan(wall.0, wall.1)
        return Door(name: name, axis: axis,
                    span0: s.0, span1: s.1, wall0: w.0, wall1: w.1,
                    baseY: baseY, height: 22,
                    hingeAtStart: hingeAtStart, swingSign: swingSign,
                    style: style, inLegacyEstate: true)
    }

    /// Portes de la Villa Côtière, sur les encadrements percés par
    /// VillaCotiereComplex/VillaCotiereExterior (ouvertures 9 x 22,
    /// entrée du hall 12 x 24). Charnière/sens préférés vers
    /// l'intérieur ; le builder essaie les autres combinaisons si la
    /// position ouverte est encombrée et saute proprement la porte
    /// si aucune ne tient. Pièces secrètes incluses (battant caché
    /// derrière chariot/bibliothèque, passage latéral libre).
    static func estateDoorDefinitions() -> [Door] {
        var doors: [Door] = []
        doors.append(Door(name: "Garage pieton sud", axis: .x,
                          span0: 180, span1: 188, wall0: 309, wall1: 310,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .darkWood))
        doors.append(Door(name: "Garage secret", axis: .z,
                          span0: 196, span1: 204, wall0: 160, wall1: 161,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Garage est rez", axis: .z,
                          span0: 240, span1: 248, wall0: 199, wall1: 200,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Garage est passerelle", axis: .z,
                          span0: 240, span1: 248, wall0: 199, wall1: 200,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Hall ouest rez", axis: .z,
                          span0: 240, span1: 248, wall0: 210, wall1: 211,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Hall ouest passerelle", axis: .z,
                          span0: 240, span1: 248, wall0: 210, wall1: 211,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Hall entree sud", axis: .x,
                          span0: 265, span1: 276, wall0: 309, wall1: 310,
                          baseY: 6, height: 24, hingeAtStart: true,
                          swingSign: 1, style: .darkWood))
        doors.append(Door(name: "Hall residence rez", axis: .z,
                          span0: 235, span1: 243, wall0: 339, wall1: 340,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Hall residence etage", axis: .z,
                          span0: 235, span1: 243, wall0: 339, wall1: 340,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Residence ouest rez", axis: .z,
                          span0: 235, span1: 243, wall0: 350, wall1: 351,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Residence sud", axis: .x,
                          span0: 430, span1: 438, wall0: 319, wall1: 320,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .darkWood))
        doors.append(Door(name: "Residence service sud", axis: .x,
                          span0: 466, span1: 474, wall0: 319, wall1: 320,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Vestibule salle a manger", axis: .z,
                          span0: 240, span1: 248, wall0: 380, wall1: 381,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Salle a manger cuisine", axis: .x,
                          span0: 415, span1: 423, wall0: 229, wall1: 230,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Cuisine couloir", axis: .z,
                          span0: 195, span1: 203, wall0: 461, wall1: 462,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Salle a manger couloir", axis: .z,
                          span0: 270, span1: 278, wall0: 461, wall1: 462,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Couloir garde manger", axis: .z,
                          span0: 175, span1: 183, wall0: 481, wall1: 482,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Couloir sauna", axis: .z,
                          span0: 215, span1: 223, wall0: 481, wall1: 482,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .sauna))
        doors.append(Door(name: "Couloir bain rez", axis: .z,
                          span0: 255, span1: 263, wall0: 481, wall1: 482,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .white))
        doors.append(Door(name: "Couloir debarras", axis: .z,
                          span0: 295, span1: 303, wall0: 481, wall1: 482,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Residence ouest etage", axis: .z,
                          span0: 235, span1: 243, wall0: 350, wall1: 351,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Palier bureau", axis: .z,
                          span0: 168, span1: 176, wall0: 380, wall1: 381,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Vestibule salon tv", axis: .z,
                          span0: 240, span1: 248, wall0: 380, wall1: 381,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Bureau salon tv", axis: .x,
                          span0: 415, span1: 423, wall0: 229, wall1: 230,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Bureau couloir", axis: .z,
                          span0: 195, span1: 203, wall0: 461, wall1: 462,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Salon tv couloir", axis: .z,
                          span0: 270, span1: 278, wall0: 461, wall1: 462,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Couloir ascenseur 1", axis: .z,
                          span0: 175, span1: 183, wall0: 481, wall1: 482,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Couloir bain 1", axis: .z,
                          span0: 220, span1: 228, wall0: 481, wall1: 482,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .white))
        doors.append(Door(name: "Couloir chambre ami", axis: .z,
                          span0: 280, span1: 288, wall0: 481, wall1: 482,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Palier chambre", axis: .z,
                          span0: 240, span1: 248, wall0: 380, wall1: 381,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Annexe dressing", axis: .z,
                          span0: 168, span1: 176, wall0: 380, wall1: 381,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Chambre dressing", axis: .x,
                          span0: 415, span1: 423, wall0: 229, wall1: 230,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Dressing couloir", axis: .z,
                          span0: 195, span1: 203, wall0: 461, wall1: 462,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Chambre couloir", axis: .z,
                          span0: 270, span1: 278, wall0: 461, wall1: 462,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Couloir ascenseur 2", axis: .z,
                          span0: 175, span1: 183, wall0: 481, wall1: 482,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Couloir bain 2", axis: .z,
                          span0: 220, span1: 228, wall0: 481, wall1: 482,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .white))
        doors.append(Door(name: "Couloir spa", axis: .z,
                          span0: 280, span1: 288, wall0: 481, wall1: 482,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Gaine ascenseur cachee", axis: .z,
                          span0: 180, span1: 188, wall0: 500, wall1: 501,
                          baseY: 68, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Ado sud", axis: .x,
                          span0: 590, span1: 598, wall0: 299, wall1: 300,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .darkWood))
        doors.append(Door(name: "Ado chambre dressing", axis: .z,
                          span0: 205, span1: 213, wall0: 606, wall1: 607,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Ado chambre bain", axis: .z,
                          span0: 260, span1: 268, wall0: 606, wall1: 607,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .white))
        doors.append(Door(name: "Ado salon chambre 2", axis: .z,
                          span0: 235, span1: 243, wall0: 606, wall1: 607,
                          baseY: 37, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Cinema secret nord", axis: .x,
                          span0: 390, span1: 398, wall0: 330, wall1: 331,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .darkWood))
        doors.append(Door(name: "Atelier course sud", axis: .x,
                          span0: 82, span1: 90, wall0: 374, wall1: 375,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        doors.append(Door(name: "Maison amis ouest", axis: .z,
                          span0: 370, span1: 378, wall0: 555, wall1: 556,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .darkWood))
        doors.append(Door(name: "Jardin hiver ouest", axis: .z,
                          span0: 360, span1: 368, wall0: 460, wall1: 461,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Poste garde est", axis: .z,
                          span0: 464, span1: 472, wall0: 81, wall1: 82,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .glass))
        doors.append(Door(name: "Boite nuit sud", axis: .x,
                          span0: 250, span1: 258, wall0: 467, wall1: 468,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .darkWood))
        doors.append(Door(name: "Hangar bateaux sud", axis: .x,
                          span0: 452, span1: 460, wall0: 454, wall1: 455,
                          baseY: 6, height: 22, hingeAtStart: true,
                          swingSign: 1, style: .wood))
        return doors
    }

    // MARK: Battant voxel : motif, cellules, positions

    /// Matériau du battant en (u, v), hors poignées saillantes.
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
            let score = air - Float(i) * 0.02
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
    func buildDoors(placeLeaves: Bool = true) {
        if placeLeaves {
            clearDecorativeDoorLeaves()
        }
        doors = []
        for definition in World.estateDoorDefinitions() {
            if placeLeaves || !definition.inLegacyEstate {
                if let door = fittedDoor(definition) {
                    doors.append(door)
                    placeDoorLeaf(door, open: false)
                }
            } else {
                doors.append(reconstructedDoor(definition))
            }
        }
    }

    /// Retire les anciens battants décoratifs figés ouverts (entrée
    /// et porte-fenêtre du balcon, plaqués dans le hall/bureau) :
    /// les vraies portes les remplacent. Ne touche qu'aux voxels des
    /// matériaux du décor, dans leurs rectangles exacts convertis.
    private func clearDecorativeDoorLeaves() {
        let rects: [(x: (Int, Int), z: (Int, Int), y: (Int, Int))] = [
            // Entrée : local x108-115, z118, y7-26 (+ poignée y15).
            (World.villaSpan(108, 115), World.villaSpan(118, 118),
             (7, 26)),
            // Balcon : local x167-174, z118, y39-58.
            (World.villaSpan(167, 174), World.villaSpan(118, 118),
             (39, 58)),
        ]
        for rect in rects {
            for y in rect.y.0...rect.y.1 {
                for z in rect.z.0...rect.z.1 {
                    for x in rect.x.0...rect.x.1 {
                        let m = voxel(x, y, z)
                        if m == Mat.woodDark || m == Mat.glass
                            || m == Mat.gold {
                            setVoxelForDoor(x, y, z, Mat.air)
                        }
                    }
                }
            }
        }
    }

    /// Après chargement d'une grille (sandbox VMW1, map VMM1) :
    /// définitions du domaine et/ou portes placées, état reconstruit
    /// depuis la grille. Aucun format de sauvegarde ne change.
    func reconstructDoorsFromGrid(includeEstate: Bool,
                                  custom: [Door]) {
        var result: [Door] = []
        if includeEstate {
            for definition in World.estateDoorDefinitions() {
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
    func refreshDoorIntegrity() {
        for i in doors.indices {
            let door = doors[i]
            guard door.state == .closed || door.state == .open
            else { continue }
            if doorIntegrity(door) < World.doorIntegrityThreshold {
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
            if m == Mat.air || m == Mat.water
                || m == cell.material {
                free += 1
            }
        }
        if Float(free) / Float(max(1, destCells.count)) < 0.65 {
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
    func updateDoors(dt: Float) -> [DoorAnimEvent] {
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
        refreshDoorIntegrity()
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
        guard spanIn, wallIn, baseY >= 5,
              baseY + height <= World.height - 6,
              !doorFrameOverlaps(candidate) else { return nil }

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
            let score = air - Float(i) * 0.02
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
