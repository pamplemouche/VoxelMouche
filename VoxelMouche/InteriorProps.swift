import Foundation

// Passe visuelle intérieure : densité et détail façon maison habitée
// (mobilier détaillé, petit bazar, cadres, étagères pleines, rideaux,
// plinthes/lambris, poutres, tapis à motif). Tout est procédural et
// original, en matériaux Mat existants (ids 1-35), entièrement
// destructible comme le reste du monde.
//
// Appelée par buildWorld à l'échelle 1 (coordonnées monde directes),
// après buildEstateAdditions, jamais sur une migration legacy.
//
// Coordonnées villa historique : la villa et le garage ont été
// construits à l'échelle 1,6 avec offset (30, 30). Un point local
// (x, z) des builders villa devient donc en monde
// (30 + 1,6x, 30 + 1,6z), hauteurs y inchangées (dalle y5-6,
// rez-de-chaussée y7-36, étage y39-66). Les helpers suffixés V
// prennent des coordonnées locales villa et convertissent : un
// intervalle local [a, b] devient [30 + floor(1,6a),
// 30 + floor(1,6(b + 1)) - 1], exactement comme le faisait `fill`
// pendant la construction à l'échelle 1,6. Le mobilier ajouté dans
// la villa s'aligne ainsi au voxel près sur l'existant (dessus de
// table, îlot, établi...). L'aile est, le pool house et l'orangerie
// sont déjà en coordonnées monde échelle 1 : helpers sans suffixe,
// `fill` direct.
//
// Règles de circulation respectées partout :
// - aucun meuble dans les seuils, dans l'arc de battement intérieur
//   des portes (quart de cercle d'environ la largeur de la porte,
//   côté intérieur, les deux côtés pour les portes intérieures),
//   dans le plan du battant ouvert plaqué au mur au-delà de la
//   charnière, ni à moins d'environ 1 m devant les portes
//   intérieures principales (les battants ouvrables doivent
//   pouvoir pivoter et se plaquer au mur) ;
// - tapis et motifs de sol à fleur de dalle (couche y de la dalle,
//   y6 au rez-de-chaussée, y38 à l'étage) : aucune marche créée,
//   aucun tapis épais dans les arcs de porte ;
// - les butins intérieurs restent découverts et atteignables : rien
//   n'est posé sur le piédestal du vase du salon, le bord sud de
//   l'îlot de cuisine, l'établi du garage (montre), le piédestal du
//   lingot, la commode de la chambre 1 (bijoux), le bureau
//   (tableau), le piédestal de la statue de l'aile est, le comptoir
//   du pool house (caisse) ni la table de l'orangeraie (console) ;
// - chaque prop est soutenu (sol, mur, meuble, plafond pour les
//   suspensions et poutres encastrées dans les murs) ;
// - escaliers, couloirs prouvés libres (couloir est du garage,
//   porte cuisine du garage, galerie, trémies) laissés intacts.

extension World {

    func buildVisualInterior() {
        // Villa historique (coordonnées locales converties).
        viVillaSalon()
        viVillaKitchen()
        viVillaDining()
        viVillaHall()
        viVillaVault()
        viVillaBedroom1()
        viVillaBedroom2()
        viVillaBathroom()
        viVillaOffice()
        viVillaLanding()
        viGarage()
        // Bâtiments en coordonnées monde échelle 1.
        viEastWing()
        viPoolHouse()
        viOrangery()
    }

    // MARK: - Conversion coordonnées locales villa -> monde

    /// Début monde d'un x local villa : 30 + floor(1,6x).
    func viVX(_ lx: Int) -> Int { return 30 + (lx * 16) / 10 }
    /// Fin monde (incluse) d'un x local villa.
    func viVXE(_ lx: Int) -> Int { return 30 + ((lx + 1) * 16) / 10 - 1 }
    /// Début monde d'un z local villa : 30 + floor(1,6z).
    func viVZ(_ lz: Int) -> Int { return 30 + (lz * 16) / 10 }
    /// Fin monde (incluse) d'un z local villa.
    func viVZE(_ lz: Int) -> Int { return 30 + ((lz + 1) * 16) / 10 - 1 }

    /// Pavé en coordonnées locales villa (bornes incluses, y monde).
    func viFillV(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                 _ z0: Int, _ z1: Int, _ m: UInt8) {
        fill(viVX(min(x0, x1)), viVXE(max(x0, x1)),
             y0, y1,
             viVZ(min(z0, z1)), viVZE(max(z0, z1)), m)
    }

    /// Voxel unique en coordonnées locales villa (1-2 voxels monde).
    func viPutV(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        viFillV(x, x, y, y, z, z, m)
    }

    // MARK: - Helpers génériques monde (échelle 1)

    /// Tapis à fleur de dalle : fond, double bordure, pois de motif.
    /// Remplace la couche y du sol, ne crée aucune marche.
    func viRug(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int, _ y: Int,
               _ base: UInt8, _ border: UInt8, _ accent: UInt8) {
        fill(x0, x1, y, y, z0, z1, base)
        fill(x0, x1, y, y, z0, z0 + 1, border)
        fill(x0, x1, y, y, z1 - 1, z1, border)
        fill(x0, x0 + 1, y, y, z0, z1, border)
        fill(x1 - 1, x1, y, y, z0, z1, border)
        if x1 - x0 > 10 && z1 - z0 > 10 {
            fill(x0 + 4, x1 - 4, y, y, z0 + 4, z0 + 4, accent)
            fill(x0 + 4, x1 - 4, y, y, z1 - 4, z1 - 4, accent)
            fill(x0 + 4, x0 + 4, y, y, z0 + 4, z1 - 4, accent)
            fill(x1 - 4, x1 - 4, y, y, z0 + 4, z1 - 4, accent)
            var px = x0 + 8
            while px < x1 - 6 {
                var pz = z0 + 8
                while pz < z1 - 6 {
                    fill(px, px + 1, y, y, pz, pz + 1, accent)
                    pz += 8
                }
                px += 8
            }
        }
    }

    /// Damier à fleur de dalle (cuisine, bain, coffre).
    func viChecker(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int, _ y: Int,
                   _ a: UInt8, _ b: UInt8, _ tile: Int) {
        var x = x0
        while x <= x1 {
            var z = z0
            while z <= z1 {
                let dark = ((x - x0) / tile + (z - z0) / tile) % 2 == 0
                fill(x, min(x + tile - 1, x1), y, y,
                     z, min(z + tile - 1, z1), dark ? a : b)
                z += tile
            }
            x += tile
        }
    }

    /// Parquet à fleur de dalle : lames et joints décalés.
    func viPlanks(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int, _ y: Int) {
        fill(x0, x1, y, y, z0, z1, Mat.wood)
        var z = z0 + 5
        while z <= z1 {
            fill(x0, x1, y, y, z, z, Mat.woodDark)
            z += 6
        }
        var row = 0
        var zz = z0
        while zz <= z1 {
            var x = x0 + 6 + (row % 3) * 7
            while x <= x1 {
                fill(x, x, y, y, zz, min(zz + 4, z1), Mat.woodDark)
                x += 21
            }
            zz += 6
            row += 1
        }
    }

    /// Tableau détaillé contre un mur nord/sud : cadre, ciel, horizon,
    /// soleil et bandeau. Le plan z doit toucher le mur.
    func viPaintZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int, _ z: Int,
                  _ canvas: UInt8, _ accent: UInt8) {
        fill(x0, x1, y0, y1, z, z, Mat.woodDark)
        if x1 - x0 < 4 || y1 - y0 < 4 { return }
        fill(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z, z, canvas)
        let horizon = y0 + (y1 - y0) / 3
        fill(x0 + 1, x1 - 1, y0 + 1, horizon, z, z, accent)
        fill(x0 + 2, x0 + 4, y1 - 4, y1 - 2, z, z, Mat.yellow)
        fill(x1 - 5, x1 - 2, horizon + 1, horizon + 2, z, z, Mat.white)
    }

    /// Tableau détaillé contre un mur est/ouest.
    func viPaintX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int, _ x: Int,
                  _ canvas: UInt8, _ accent: UInt8) {
        fill(x, x, y0, y1, z0, z1, Mat.woodDark)
        if z1 - z0 < 4 || y1 - y0 < 4 { return }
        fill(x, x, y0 + 1, y1 - 1, z0 + 1, z1 - 1, canvas)
        let horizon = y0 + (y1 - y0) / 3
        fill(x, x, y0 + 1, horizon, z0 + 1, z1 - 1, accent)
        fill(x, x, y1 - 4, y1 - 2, z0 + 2, z0 + 4, Mat.yellow)
        fill(x, x, horizon + 1, horizon + 2, z1 - 5, z1 - 2, Mat.white)
    }

    /// Horloge murale 8 x 8 contre un mur nord/sud.
    func viClockZ(_ x: Int, _ y: Int, _ z: Int) {
        fill(x, x + 7, y, y + 7, z, z, Mat.woodDark)
        fill(x + 1, x + 6, y + 1, y + 6, z, z, Mat.white)
        fill(x + 3, x + 4, y + 3, y + 6, z, z, Mat.black)
        fill(x + 4, x + 6, y + 3, y + 4, z, z, Mat.black)
        putRaw(x + 3, y + 3, z, Mat.gold)
    }

    /// Horloge murale 8 x 8 contre un mur est/ouest.
    func viClockX(_ z: Int, _ y: Int, _ x: Int) {
        fill(x, x, y, y + 7, z, z + 7, Mat.woodDark)
        fill(x, x, y + 1, y + 6, z + 1, z + 6, Mat.white)
        fill(x, x, y + 3, y + 6, z + 3, z + 4, Mat.black)
        fill(x, x, y + 3, y + 4, z + 4, z + 6, Mat.black)
        putRaw(x, y + 3, z + 3, Mat.gold)
    }

    /// Applique murale nord/sud : platine au mur (plan z), bras et
    /// abat-jour vers l'intérieur (dir = +1 sud, -1 nord).
    func viSconceZ(_ x: Int, _ y: Int, _ z: Int, _ dir: Int) {
        fill(x, x + 1, y, y + 5, z, z, Mat.metal)
        fill(x, x + 1, y + 4, y + 4, z + dir, z + dir * 2, Mat.metal)
        fill(x - 1, x + 2, y + 5, y + 6, z + dir * 2, z + dir * 3,
             Mat.yellow)
        fill(x, x + 1, y + 7, y + 7, z + dir * 2, z + dir * 3,
             Mat.woodDark)
    }

    /// Applique murale est/ouest (dir = +1 est, -1 ouest).
    func viSconceX(_ z: Int, _ y: Int, _ x: Int, _ dir: Int) {
        fill(x, x, y, y + 5, z, z + 1, Mat.metal)
        fill(x + dir, x + dir * 2, y + 4, y + 4, z, z + 1, Mat.metal)
        fill(x + dir * 2, x + dir * 3, y + 5, y + 6, z - 1, z + 2,
             Mat.yellow)
        fill(x + dir * 2, x + dir * 3, y + 7, y + 7, z, z + 1,
             Mat.woodDark)
    }

    /// Rideaux d'une baie nord/sud : tringle, cantonnière haute et
    /// deux panneaux latéraux à plis. Le centre de la baie reste
    /// ouvert ; les panneaux pendent dans le plan z, contre le mur.
    func viCurtainZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int, _ z: Int,
                    _ m: UInt8) {
        fill(x0 - 2, x1 + 2, y1 + 1, y1 + 1, z, z, Mat.metal)
        putRaw(x0 - 3, y1 + 1, z, Mat.gold)
        putRaw(x1 + 3, y1 + 1, z, Mat.gold)
        fill(x0, x1, y1 - 2, y1, z, z, m)
        fill(x0, x0 + 3, y0, y1 - 3, z, z, m)
        fill(x1 - 3, x1, y0, y1 - 3, z, z, m)
        fill(x0 + 1, x0 + 1, y0, y1 - 3, z, z, Mat.woodDark)
        fill(x1 - 1, x1 - 1, y0, y1 - 3, z, z, Mat.woodDark)
        let tie = y0 + (y1 - y0) / 3
        fill(x0, x0 + 3, tie, tie, z, z, Mat.gold)
        fill(x1 - 3, x1, tie, tie, z, z, Mat.gold)
    }

    /// Rideaux d'une baie est/ouest, même principe.
    func viCurtainX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int, _ x: Int,
                    _ m: UInt8) {
        fill(x, x, y1 + 1, y1 + 1, z0 - 2, z1 + 2, Mat.metal)
        putRaw(x, y1 + 1, z0 - 3, Mat.gold)
        putRaw(x, y1 + 1, z1 + 3, Mat.gold)
        fill(x, x, y1 - 2, y1, z0, z1, m)
        fill(x, x, y0, y1 - 3, z0, z0 + 3, m)
        fill(x, x, y0, y1 - 3, z1 - 3, z1, m)
        fill(x, x, y0, y1 - 3, z0 + 1, z0 + 1, Mat.woodDark)
        fill(x, x, y0, y1 - 3, z1 - 1, z1 - 1, Mat.woodDark)
        let tie = y0 + (y1 - y0) / 3
        fill(x, x, tie, tie, z0, z0 + 3, Mat.gold)
        fill(x, x, tie, tie, z1 - 3, z1, Mat.gold)
    }

    /// Lambris / soubassement mural nord/sud dans le plan z (face
    /// intérieure du mur) : panneau, plinthe, cimaise, montants.
    func viWainsZ(_ x0: Int, _ x1: Int, _ z: Int, _ y0: Int, _ y1: Int,
                  _ m: UInt8) {
        fill(x0, x1, y0, y1, z, z, m)
        fill(x0, x1, y0, y0 + 1, z, z, Mat.woodDark)
        fill(x0, x1, y1 - 1, y1, z, z, Mat.woodDark)
        var x = x0 + 4
        while x < x1 - 2 {
            fill(x, x, y0 + 2, y1 - 2, z, z, Mat.woodDark)
            x += 9
        }
    }

    /// Lambris mural est/ouest dans le plan x.
    func viWainsX(_ z0: Int, _ z1: Int, _ x: Int, _ y0: Int, _ y1: Int,
                  _ m: UInt8) {
        fill(x, x, y0, y1, z0, z1, m)
        fill(x, x, y0, y0 + 1, z0, z1, Mat.woodDark)
        fill(x, x, y1 - 1, y1, z0, z1, Mat.woodDark)
        var z = z0 + 4
        while z < z1 - 2 {
            fill(x, x, y0 + 2, y1 - 2, z, z, Mat.woodDark)
            z += 9
        }
    }

    /// Corniche nord/sud sous plafond, plan z contre le mur.
    func viCorniceZ(_ x0: Int, _ x1: Int, _ z: Int, _ y: Int) {
        fill(x0, x1, y, y + 2, z, z, Mat.plaster)
        fill(x0, x1, y, y, z, z, Mat.gold)
    }

    /// Corniche est/ouest sous plafond, plan x contre le mur.
    func viCorniceX(_ z0: Int, _ z1: Int, _ x: Int, _ y: Int) {
        fill(x, x, y, y + 2, z0, z1, Mat.plaster)
        fill(x, x, y, y, z0, z1, Mat.gold)
    }

    /// Poutre de plafond le long de x (3 x 3), encastrée dans les
    /// murs aux deux bouts, corbeaux sous les extrémités.
    func viBeamX(_ x0: Int, _ x1: Int, _ z: Int, _ y: Int) {
        fill(x0, x1, y, y + 2, z, z + 2, Mat.woodDark)
        fill(x0, x0 + 2, y - 2, y - 1, z, z + 2, Mat.wood)
        fill(x1 - 2, x1, y - 2, y - 1, z, z + 2, Mat.wood)
        var x = x0 + 8
        while x < x1 - 4 {
            fill(x, x, y, y + 2, z, z + 2, Mat.wood)
            x += 12
        }
    }

    /// Poutre de plafond le long de z.
    func viBeamZ(_ z0: Int, _ z1: Int, _ x: Int, _ y: Int) {
        fill(x, x + 2, y, y + 2, z0, z1, Mat.woodDark)
        fill(x, x + 2, y - 2, y - 1, z0, z0 + 2, Mat.wood)
        fill(x, x + 2, y - 2, y - 1, z1 - 2, z1, Mat.wood)
        var z = z0 + 8
        while z < z1 - 4 {
            fill(x, x + 2, y, y + 2, z, z, Mat.wood)
            z += 12
        }
    }

    /// Radiateur contre un mur nord/sud : panneau à ailettes,
    /// tuyaux au sol. dir = sens de l'intérieur de la pièce.
    func viRadiatorZ(_ x0: Int, _ x1: Int, _ z: Int, _ y0: Int,
                     _ dir: Int) {
        fill(x0, x1, y0 + 1, y0 + 7, z, z + dir, Mat.white)
        var x = x0 + 2
        while x < x1 {
            fill(x, x, y0 + 1, y0 + 7, z + dir, z + dir, Mat.metal)
            x += 3
        }
        fill(x0 + 1, x0 + 1, y0, y0, z, z, Mat.metal)
        fill(x1 - 1, x1 - 1, y0, y0, z, z, Mat.metal)
    }

    /// Radiateur contre un mur est/ouest.
    func viRadiatorX(_ z0: Int, _ z1: Int, _ x: Int, _ y0: Int,
                     _ dir: Int) {
        fill(x, x + dir, y0 + 1, y0 + 7, z0, z1, Mat.white)
        var z = z0 + 2
        while z < z1 {
            fill(x + dir, x + dir, y0 + 1, y0 + 7, z, z, Mat.metal)
            z += 3
        }
        fill(x, x, y0, y0, z0 + 1, z0 + 1, Mat.metal)
        fill(x, x, y0, y0, z1 - 1, z1 - 1, Mat.metal)
    }

    /// Bibliothèque pleine contre un mur nord/sud : fond au plan z,
    /// profondeur vers l'intérieur (dir), étagères de livres aux
    /// hauteurs et couleurs variées, piles couchées, vases, boîtes.
    func viShelfZ(_ x0: Int, _ x1: Int, _ z: Int, _ baseY: Int,
                  _ height: Int, _ depth: Int, _ dir: Int) {
        let zFront = z + dir * (depth - 1)
        let za = min(z, zFront)
        let zb = max(z, zFront)
        let top = baseY + height - 1
        fill(x0, x1, baseY, top, z, z, Mat.woodDark)
        fill(x0, x0 + 1, baseY, top, za, zb, Mat.woodDark)
        fill(x1 - 1, x1, baseY, top, za, zb, Mat.woodDark)
        fill(x0, x1, top - 1, top, za, zb, Mat.woodDark)
        fill(x0, x1, baseY, baseY + 1, za, zb, Mat.woodDark)
        let palette: [UInt8] = [Mat.books, Mat.red, Mat.blue, Mat.emerald,
                                Mat.yellow, Mat.fabric, Mat.terracotta,
                                Mat.white]
        var shelfY = baseY + 2
        var level = 0
        while shelfY + 5 <= top - 2 {
            fill(x0 + 2, x1 - 2, shelfY, shelfY, za, zb, Mat.wood)
            var x = x0 + 2
            var seg = 0
            while x < x1 - 3 {
                let pick = Int(nextRandom() * 10)
                if pick == 0 {
                    // Jour dans la rangée : vase ou boîte.
                    let w = min(4, x1 - 2 - x)
                    if w >= 3 {
                        fill(x, x + w - 1, shelfY + 1, shelfY + 3,
                             za, zb, level % 2 == 0 ? Mat.emerald
                                 : Mat.terracotta)
                        putRaw(x + 1, shelfY + 4, zFront, Mat.gold)
                    }
                    x += w + 1
                } else if pick == 1 {
                    // Pile de livres couchés.
                    let w = min(6, x1 - 2 - x)
                    if w >= 4 {
                        fill(x, x + w - 1, shelfY + 1, shelfY + 1,
                             za, zb, Mat.books)
                        fill(x + 1, x + w - 2, shelfY + 2, shelfY + 2,
                             za, zb, Mat.red)
                        fill(x + 1, x + w - 3, shelfY + 3, shelfY + 3,
                             za, zb, Mat.white)
                    }
                    x += w + 1
                } else {
                    let w = min(3 + Int(nextRandom() * 5), x1 - 2 - x)
                    let h = 4 + Int(nextRandom() * 2)
                    let m = palette[(level * 3 + seg) % palette.count]
                    fill(x, x + w - 1, shelfY + 1, shelfY + h,
                         za, zb, m)
                    // Dos doré sur un livre de la série.
                    fill(x + w / 2, x + w / 2, shelfY + 2, shelfY + 3,
                         zFront, zFront, Mat.gold)
                    x += w
                }
                seg += 1
            }
            shelfY += 7
            level += 1
        }
    }

    /// Bibliothèque pleine contre un mur est/ouest, fond au plan x.
    func viShelfX(_ z0: Int, _ z1: Int, _ x: Int, _ baseY: Int,
                  _ height: Int, _ depth: Int, _ dir: Int) {
        let xFront = x + dir * (depth - 1)
        let xa = min(x, xFront)
        let xb = max(x, xFront)
        let top = baseY + height - 1
        fill(x, x, baseY, top, z0, z1, Mat.woodDark)
        fill(xa, xb, baseY, top, z0, z0 + 1, Mat.woodDark)
        fill(xa, xb, baseY, top, z1 - 1, z1, Mat.woodDark)
        fill(xa, xb, top - 1, top, z0, z1, Mat.woodDark)
        fill(xa, xb, baseY, baseY + 1, z0, z1, Mat.woodDark)
        let palette: [UInt8] = [Mat.books, Mat.blue, Mat.red, Mat.yellow,
                                Mat.emerald, Mat.white, Mat.fabric,
                                Mat.terracotta]
        var shelfY = baseY + 2
        var level = 0
        while shelfY + 5 <= top - 2 {
            fill(xa, xb, shelfY, shelfY, z0 + 2, z1 - 2, Mat.wood)
            var z = z0 + 2
            var seg = 0
            while z < z1 - 3 {
                let pick = Int(nextRandom() * 10)
                if pick == 0 {
                    let w = min(4, z1 - 2 - z)
                    if w >= 3 {
                        fill(xa, xb, shelfY + 1, shelfY + 3,
                             z, z + w - 1, level % 2 == 0 ? Mat.blue
                                 : Mat.terracotta)
                        putRaw(xFront, shelfY + 4, z + 1, Mat.gold)
                    }
                    z += w + 1
                } else if pick == 1 {
                    let w = min(6, z1 - 2 - z)
                    if w >= 4 {
                        fill(xa, xb, shelfY + 1, shelfY + 1,
                             z, z + w - 1, Mat.books)
                        fill(xa, xb, shelfY + 2, shelfY + 2,
                             z + 1, z + w - 2, Mat.emerald)
                        fill(xa, xb, shelfY + 3, shelfY + 3,
                             z + 1, z + w - 3, Mat.white)
                    }
                    z += w + 1
                } else {
                    let w = min(3 + Int(nextRandom() * 5), z1 - 2 - z)
                    let h = 4 + Int(nextRandom() * 2)
                    let m = palette[(level * 5 + seg) % palette.count]
                    fill(xa, xb, shelfY + 1, shelfY + h,
                         z, z + w - 1, m)
                    fill(xFront, xFront, shelfY + 2, shelfY + 3,
                         z + w / 2, z + w / 2, Mat.gold)
                    z += w
                }
                seg += 1
            }
            shelfY += 7
            level += 1
        }
    }

    /// Armoire pleine contre un mur nord/sud : portes, poignées,
    /// corniche, un vantail miroir.
    func viWardrobeZ(_ x0: Int, _ x1: Int, _ z: Int, _ baseY: Int,
                     _ height: Int, _ depth: Int, _ dir: Int,
                     _ m: UInt8) {
        let zFront = z + dir * (depth - 1)
        let za = min(z, zFront)
        let zb = max(z, zFront)
        let top = baseY + height - 1
        fill(x0, x1, baseY, top, za, zb, m)
        fill(x0 - 1, x1 + 1, top, top, za, zb, Mat.woodDark)
        fill(x0, x1, baseY, baseY + 1, zFront, zFront, Mat.woodDark)
        var x = x0 + 8
        while x < x1 - 3 {
            fill(x, x, baseY + 2, top - 2, zFront, zFront, Mat.woodDark)
            putRaw(x - 1, baseY + height / 2, zFront, Mat.gold)
            putRaw(x + 1, baseY + height / 2, zFront, Mat.gold)
            x += 9
        }
        if x1 - x0 >= 18 {
            fill(x0 + 2, x0 + 7, baseY + 4, top - 4, zFront, zFront,
                 Mat.glass)
        }
    }

    /// Armoire pleine contre un mur est/ouest.
    func viWardrobeX(_ z0: Int, _ z1: Int, _ x: Int, _ baseY: Int,
                     _ height: Int, _ depth: Int, _ dir: Int,
                     _ m: UInt8) {
        let xFront = x + dir * (depth - 1)
        let xa = min(x, xFront)
        let xb = max(x, xFront)
        let top = baseY + height - 1
        fill(xa, xb, baseY, top, z0, z1, m)
        fill(xa, xb, top, top, z0 - 1, z1 + 1, Mat.woodDark)
        fill(xFront, xFront, baseY, baseY + 1, z0, z1, Mat.woodDark)
        var z = z0 + 8
        while z < z1 - 3 {
            fill(xFront, xFront, baseY + 2, top - 2, z, z, Mat.woodDark)
            putRaw(xFront, baseY + height / 2, z - 1, Mat.gold)
            putRaw(xFront, baseY + height / 2, z + 1, Mat.gold)
            z += 9
        }
        if z1 - z0 >= 18 {
            fill(xFront, xFront, baseY + 4, top - 4, z0 + 2, z0 + 7,
                 Mat.glass)
        }
    }

    /// Plante en pot au sol (emprise 5 x 5), feuillage en sphère,
    /// quelques fleurs. `big` pour les coins de pièce.
    func viPlant(_ x: Int, _ z: Int, _ baseY: Int, _ big: Bool) {
        fill(x, x + 4, baseY, baseY + 3, z, z + 4, Mat.terracotta)
        fill(x - 0, x + 4, baseY + 3, baseY + 3, z, z + 4, Mat.woodDark)
        fill(x + 1, x + 3, baseY + 4, baseY + 4, z + 1, z + 3, Mat.dirt)
        fill(x + 2, x + 2, baseY + 5, baseY + 8, z + 2, z + 2, Mat.trunk)
        let r = big ? 7 : 5
        sphere(x + 2, baseY + 8 + r - 2, z + 2, r, Mat.leaves)
        sphere(x + 2, baseY + 6 + r, z + 2, r - 2, Mat.leaves)
        putRaw(x, baseY + 9, z + 2, Mat.red)
        putRaw(x + 4, baseY + 10, z + 1, Mat.yellow)
        putRaw(x + 2, baseY + 8, z, Mat.white)
        putRaw(x + 3, baseY + 12, z + 4, Mat.red)
    }

    /// Petite plante posée sur un meuble (emprise 3 x 3).
    func viPlantSmall(_ x: Int, _ z: Int, _ surfaceY: Int) {
        fill(x, x + 2, surfaceY + 1, surfaceY + 2, z, z + 2,
             Mat.terracotta)
        sphere(x + 1, surfaceY + 6, z + 1, 3, Mat.leaves)
        putRaw(x + 1, surfaceY + 8, z + 1, Mat.red)
    }

    /// Lampadaire : pied, fût, abat-jour évasé, ampoule.
    func viFloorLamp(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x, x + 4, baseY, baseY, z, z + 4, Mat.black)
        fill(x + 2, x + 2, baseY + 1, baseY + 13, z + 2, z + 2, Mat.metal)
        fill(x, x + 4, baseY + 14, baseY + 15, z, z + 4, Mat.yellow)
        fill(x + 1, x + 3, baseY + 16, baseY + 17, z + 1, z + 3,
             Mat.yellow)
        putRaw(x + 2, baseY + 13, z + 2, Mat.white)
    }

    /// Lampe de table / chevet posée sur une surface.
    func viTableLamp(_ x: Int, _ z: Int, _ surfaceY: Int) {
        fill(x, x + 2, surfaceY + 1, surfaceY + 1, z, z + 2, Mat.metal)
        putRaw(x + 1, surfaceY + 2, z + 1, Mat.metal)
        putRaw(x + 1, surfaceY + 3, z + 1, Mat.metal)
        fill(x, x + 2, surfaceY + 4, surfaceY + 5, z, z + 2, Mat.yellow)
        fill(x, x + 2, surfaceY + 6, surfaceY + 6, z, z + 2, Mat.white)
    }

    /// Suspension : chaîne depuis le plafond, abat-jour, ampoule.
    func viPendant(_ x: Int, _ z: Int, _ ceilingY: Int, _ shadeY: Int) {
        fill(x, x, shadeY + 3, ceilingY, z, z, Mat.black)
        fill(x - 2, x + 2, shadeY + 1, shadeY + 2, z - 2, z + 2,
             Mat.black)
        fill(x - 3, x + 3, shadeY, shadeY, z - 3, z + 3, Mat.yellow)
        putRaw(x, shadeY - 1, z, Mat.white)
    }

    /// Chaise 6 x 6 à dossier ajouré (back : 0 nord, 1 sud,
    /// 2 ouest, 3 est), coussin d'assise.
    func viChair(_ x: Int, _ z: Int, _ baseY: Int, _ back: Int,
                 _ m: UInt8, _ cushion: UInt8) {
        fill(x, x, baseY, baseY + 3, z, z, Mat.woodDark)
        fill(x + 5, x + 5, baseY, baseY + 3, z, z, Mat.woodDark)
        fill(x, x, baseY, baseY + 3, z + 5, z + 5, Mat.woodDark)
        fill(x + 5, x + 5, baseY, baseY + 3, z + 5, z + 5, Mat.woodDark)
        fill(x, x + 5, baseY + 4, baseY + 4, z, z + 5, m)
        fill(x + 1, x + 4, baseY + 5, baseY + 5, z + 1, z + 4, cushion)
        if back == 0 {
            fill(x, x, baseY + 5, baseY + 11, z, z, m)
            fill(x + 5, x + 5, baseY + 5, baseY + 11, z, z, m)
            fill(x, x + 5, baseY + 9, baseY + 11, z, z, m)
            fill(x, x + 5, baseY + 6, baseY + 7, z, z, m)
        } else if back == 1 {
            fill(x, x, baseY + 5, baseY + 11, z + 5, z + 5, m)
            fill(x + 5, x + 5, baseY + 5, baseY + 11, z + 5, z + 5, m)
            fill(x, x + 5, baseY + 9, baseY + 11, z + 5, z + 5, m)
            fill(x, x + 5, baseY + 6, baseY + 7, z + 5, z + 5, m)
        } else if back == 2 {
            fill(x, x, baseY + 5, baseY + 11, z, z, m)
            fill(x, x, baseY + 5, baseY + 11, z + 5, z + 5, m)
            fill(x, x, baseY + 9, baseY + 11, z, z + 5, m)
            fill(x, x, baseY + 6, baseY + 7, z, z + 5, m)
        } else {
            fill(x + 5, x + 5, baseY + 5, baseY + 11, z, z, m)
            fill(x + 5, x + 5, baseY + 5, baseY + 11, z + 5, z + 5, m)
            fill(x + 5, x + 5, baseY + 9, baseY + 11, z, z + 5, m)
            fill(x + 5, x + 5, baseY + 6, baseY + 7, z, z + 5, m)
        }
    }

    /// Tabouret haut 6 x 6 (îlot, bar) : assise rembourrée,
    /// repose-pieds, petit dossier.
    func viStool(_ x: Int, _ z: Int, _ baseY: Int, _ back: Int,
                 _ m: UInt8) {
        fill(x, x, baseY, baseY + 6, z, z, Mat.metal)
        fill(x + 5, x + 5, baseY, baseY + 6, z, z, Mat.metal)
        fill(x, x, baseY, baseY + 6, z + 5, z + 5, Mat.metal)
        fill(x + 5, x + 5, baseY, baseY + 6, z + 5, z + 5, Mat.metal)
        fill(x, x + 5, baseY + 2, baseY + 2, z, z, Mat.metal)
        fill(x, x + 5, baseY + 2, baseY + 2, z + 5, z + 5, Mat.metal)
        fill(x, x + 5, baseY + 7, baseY + 8, z, z + 5, m)
        if back == 0 {
            fill(x, x + 5, baseY + 9, baseY + 12, z, z, m)
        } else if back == 1 {
            fill(x, x + 5, baseY + 9, baseY + 12, z + 5, z + 5, m)
        } else if back == 2 {
            fill(x, x, baseY + 9, baseY + 12, z, z + 5, m)
        } else {
            fill(x + 5, x + 5, baseY + 9, baseY + 12, z, z + 5, m)
        }
    }

    /// Fauteuil 9 x 9 : accoudoirs, coussin, oreiller.
    func viArmchair(_ x: Int, _ z: Int, _ baseY: Int, _ back: Int,
                    _ m: UInt8, _ accent: UInt8) {
        fill(x, x + 8, baseY, baseY + 3, z, z + 8, m)
        fill(x + 2, x + 6, baseY + 4, baseY + 4, z + 2, z + 6, accent)
        if back == 0 || back == 1 {
            fill(x, x + 1, baseY + 4, baseY + 7, z, z + 8, m)
            fill(x + 7, x + 8, baseY + 4, baseY + 7, z, z + 8, m)
            let bz = back == 0 ? z : z + 6
            fill(x, x + 8, baseY + 4, baseY + 10, bz, bz + 2, m)
            fill(x + 3, x + 5, baseY + 5, baseY + 8,
                 back == 0 ? z + 3 : z + 3, back == 0 ? z + 4 : z + 5,
                 accent)
        } else {
            fill(x, x + 8, baseY + 4, baseY + 7, z, z + 1, m)
            fill(x, x + 8, baseY + 4, baseY + 7, z + 7, z + 8, m)
            let bx = back == 2 ? x : x + 6
            fill(bx, bx + 2, baseY + 4, baseY + 10, z, z + 8, m)
            fill(back == 2 ? x + 3 : x + 4, back == 2 ? x + 4 : x + 5,
                 baseY + 5, baseY + 8, z + 3, z + 5, accent)
        }
    }

    /// Canapé le long de x, dossier au nord ou au sud : assises
    /// séparées, coussins de dossier, oreillers, plaid sur un bras.
    func viSofaX(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                 _ baseY: Int, _ backNorth: Bool, _ m: UInt8,
                 _ accent: UInt8) {
        fill(x0, x1, baseY, baseY + 3, z0, z1, m)
        fill(x0, x0 + 2, baseY + 4, baseY + 7, z0, z1, m)
        fill(x1 - 2, x1, baseY + 4, baseY + 7, z0, z1, m)
        let seatZ0 = backNorth ? z0 + 3 : z0
        let seatZ1 = backNorth ? z1 : z1 - 3
        fill(x0 + 3, x1 - 3, baseY + 4, baseY + 4, seatZ0, seatZ1,
             Mat.white)
        var seam = x0 + 11
        while seam < x1 - 4 {
            fill(seam, seam, baseY + 4, baseY + 4, seatZ0, seatZ1, m)
            seam += 9
        }
        if backNorth {
            fill(x0, x1, baseY + 4, baseY + 10, z0, z0 + 2, m)
            fill(x0 + 4, x0 + 7, baseY + 5, baseY + 8, z0 + 3, z0 + 4,
                 accent)
            fill(x1 - 7, x1 - 4, baseY + 5, baseY + 8, z0 + 3, z0 + 4,
                 Mat.yellow)
        } else {
            fill(x0, x1, baseY + 4, baseY + 10, z1 - 2, z1, m)
            fill(x0 + 4, x0 + 7, baseY + 5, baseY + 8, z1 - 4, z1 - 3,
                 accent)
            fill(x1 - 7, x1 - 4, baseY + 5, baseY + 8, z1 - 4, z1 - 3,
                 Mat.yellow)
        }
        // Plaid plié sur l'accoudoir ouest.
        fill(x0, x0 + 2, baseY + 8, baseY + 8, z0 + 2, z1 - 2, accent)
        fill(x0, x0, baseY + 4, baseY + 7, z0 + 2, z1 - 2, accent)
    }

    /// Canapé le long de z, dossier à l'ouest ou à l'est.
    func viSofaZ(_ z0: Int, _ z1: Int, _ x0: Int, _ x1: Int,
                 _ baseY: Int, _ backWest: Bool, _ m: UInt8,
                 _ accent: UInt8) {
        fill(x0, x1, baseY, baseY + 3, z0, z1, m)
        fill(x0, x1, baseY + 4, baseY + 7, z0, z0 + 2, m)
        fill(x0, x1, baseY + 4, baseY + 7, z1 - 2, z1, m)
        let seatX0 = backWest ? x0 + 3 : x0
        let seatX1 = backWest ? x1 : x1 - 3
        fill(seatX0, seatX1, baseY + 4, baseY + 4, z0 + 3, z1 - 3,
             Mat.white)
        var seam = z0 + 11
        while seam < z1 - 4 {
            fill(seatX0, seatX1, baseY + 4, baseY + 4, seam, seam, m)
            seam += 9
        }
        if backWest {
            fill(x0, x0 + 2, baseY + 4, baseY + 10, z0, z1, m)
            fill(x0 + 3, x0 + 4, baseY + 5, baseY + 8, z0 + 4, z0 + 7,
                 accent)
            fill(x0 + 3, x0 + 4, baseY + 5, baseY + 8, z1 - 7, z1 - 4,
                 Mat.yellow)
        } else {
            fill(x1 - 2, x1, baseY + 4, baseY + 10, z0, z1, m)
            fill(x1 - 4, x1 - 3, baseY + 5, baseY + 8, z0 + 4, z0 + 7,
                 accent)
            fill(x1 - 4, x1 - 3, baseY + 5, baseY + 8, z1 - 7, z1 - 4,
                 Mat.yellow)
        }
        fill(x0 + 2, x1 - 2, baseY + 8, baseY + 8, z0, z0 + 2, accent)
    }

    /// Table : plateau, ceinture, pieds, étagère basse.
    func viTable(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                 _ baseY: Int, _ topY: Int, _ m: UInt8) {
        fill(x0, x1, topY - 1, topY, z0, z1, m)
        fill(x0 + 1, x1 - 1, topY - 3, topY - 2, z0 + 1, z0 + 1,
             Mat.woodDark)
        fill(x0 + 1, x1 - 1, topY - 3, topY - 2, z1 - 1, z1 - 1,
             Mat.woodDark)
        fill(x0 + 1, x0 + 2, baseY, topY - 2, z0 + 1, z0 + 2,
             Mat.woodDark)
        fill(x1 - 2, x1 - 1, baseY, topY - 2, z0 + 1, z0 + 2,
             Mat.woodDark)
        fill(x0 + 1, x0 + 2, baseY, topY - 2, z1 - 2, z1 - 1,
             Mat.woodDark)
        fill(x1 - 2, x1 - 1, baseY, topY - 2, z1 - 2, z1 - 1,
             Mat.woodDark)
        if topY - baseY >= 7 {
            fill(x0 + 2, x1 - 2, baseY + 2, baseY + 2, z0 + 2, z1 - 2,
                 Mat.wood)
        }
    }

    /// Lit double 16 x 22, tête au nord : sommier, tête capitonnée,
    /// matelas, couverture repliée, oreillers, coussins, plaid.
    func viBed(_ x: Int, _ z: Int, _ baseY: Int, _ blanket: UInt8,
               _ accent: UInt8) {
        fill(x, x + 15, baseY, baseY + 3, z, z + 21, Mat.woodDark)
        fill(x, x + 15, baseY, baseY + 12, z, z + 1, Mat.woodDark)
        fill(x + 1, x + 14, baseY + 6, baseY + 11, z + 2, z + 2, accent)
        var tuft = x + 3
        while tuft < x + 14 {
            putRaw(tuft, baseY + 8, z + 2, Mat.gold)
            putRaw(tuft, baseY + 10, z + 2, Mat.gold)
            tuft += 3
        }
        fill(x, x + 15, baseY + 4, baseY + 5, z + 2, z + 21, Mat.white)
        fill(x, x + 15, baseY + 6, baseY + 6, z + 9, z + 21, blanket)
        fill(x, x + 15, baseY + 7, baseY + 7, z + 9, z + 10, Mat.white)
        fill(x + 1, x + 6, baseY + 6, baseY + 7, z + 3, z + 7, Mat.white)
        fill(x + 9, x + 14, baseY + 6, baseY + 7, z + 3, z + 7, Mat.white)
        fill(x + 2, x + 5, baseY + 7, baseY + 9, z + 7, z + 8, accent)
        fill(x + 10, x + 13, baseY + 7, baseY + 9, z + 7, z + 8, accent)
        fill(x, x + 15, baseY + 7, baseY + 7, z + 18, z + 20, accent)
        fill(x, x + 15, baseY + 4, baseY + 6, z + 21, z + 21, Mat.woodDark)
    }

    /// Table de nuit 6 x 6 à deux tiroirs (face sud par défaut,
    /// poignées sur les quatre faces pour rester lisible).
    func viNightstand(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x, x + 5, baseY, baseY + 5, z, z + 5, Mat.wood)
        fill(x - 0, x + 5, baseY + 5, baseY + 5, z, z + 5, Mat.woodDark)
        fill(x, x + 5, baseY + 3, baseY + 3, z + 5, z + 5, Mat.woodDark)
        putRaw(x + 2, baseY + 4, z + 5, Mat.gold)
        putRaw(x + 2, baseY + 1, z + 5, Mat.gold)
        putRaw(x + 2, baseY + 4, z, Mat.gold)
        putRaw(x + 2, baseY + 1, z, Mat.gold)
    }

    /// Pile de livres posée sur une surface.
    func viBooksStack(_ x: Int, _ z: Int, _ surfaceY: Int, _ n: Int) {
        let palette: [UInt8] = [Mat.books, Mat.red, Mat.blue,
                                Mat.emerald, Mat.yellow, Mat.white]
        var i = 0
        while i < n {
            let inset = i % 2
            fill(x + inset, x + 5 - inset, surfaceY + 1 + i,
                 surfaceY + 1 + i, z + inset, z + 4 - inset,
                 palette[i % palette.count])
            i += 1
        }
    }

    /// Rangée de bouteilles posées sur une surface.
    func viBottles(_ x: Int, _ z: Int, _ surfaceY: Int, _ n: Int,
                   _ alongX: Bool) {
        let palette: [UInt8] = [Mat.emerald, Mat.red, Mat.gold,
                                Mat.blue, Mat.emerald, Mat.yellow]
        var i = 0
        while i < n {
            let bx = alongX ? x + i * 3 : x
            let bz = alongX ? z : z + i * 3
            let m = palette[i % palette.count]
            fill(bx, bx + 1, surfaceY + 1, surfaceY + 4, bz, bz + 1, m)
            putRaw(bx, surfaceY + 5, bz, m)
            putRaw(bx, surfaceY + 6, bz, Mat.gold)
            fill(bx, bx + 1, surfaceY + 2, surfaceY + 3,
                 alongX ? bz + 1 : bz, alongX ? bz + 1 : bz + 1,
                 Mat.white)
            i += 1
        }
    }

    /// Bocaux / pots à épices posés sur une surface.
    func viJars(_ x: Int, _ z: Int, _ surfaceY: Int, _ n: Int,
                _ alongX: Bool) {
        let palette: [UInt8] = [Mat.white, Mat.glass, Mat.yellow,
                                Mat.red, Mat.emerald, Mat.terracotta]
        var i = 0
        while i < n {
            let bx = alongX ? x + i * 3 : x
            let bz = alongX ? z : z + i * 3
            fill(bx, bx + 1, surfaceY + 1, surfaceY + 3, bz, bz + 1,
                 palette[i % palette.count])
            fill(bx, bx + 1, surfaceY + 4, surfaceY + 4, bz, bz + 1,
                 Mat.woodDark)
            i += 1
        }
    }

    /// Corbeille de fruits posée sur une surface (emprise 6 x 6).
    func viFruitBowl(_ x: Int, _ z: Int, _ surfaceY: Int) {
        fill(x + 1, x + 4, surfaceY + 1, surfaceY + 1, z + 1, z + 4,
             Mat.woodDark)
        fill(x, x + 5, surfaceY + 2, surfaceY + 2, z, z, Mat.wood)
        fill(x, x + 5, surfaceY + 2, surfaceY + 2, z + 5, z + 5, Mat.wood)
        fill(x, x, surfaceY + 2, surfaceY + 2, z, z + 5, Mat.wood)
        fill(x + 5, x + 5, surfaceY + 2, surfaceY + 2, z, z + 5, Mat.wood)
        fill(x + 1, x + 2, surfaceY + 3, surfaceY + 4, z + 1, z + 2,
             Mat.red)
        fill(x + 3, x + 4, surfaceY + 3, surfaceY + 4, z + 1, z + 2,
             Mat.yellow)
        fill(x + 1, x + 2, surfaceY + 3, surfaceY + 4, z + 3, z + 4,
             Mat.emerald)
        fill(x + 3, x + 4, surfaceY + 3, surfaceY + 5, z + 3, z + 4,
             Mat.red)
        putRaw(x + 4, surfaceY + 6, z + 4, Mat.leaves)
    }

    /// Mug / tasse posé sur une surface.
    func viMug(_ x: Int, _ z: Int, _ surfaceY: Int, _ m: UInt8) {
        fill(x, x + 1, surfaceY + 1, surfaceY + 2, z, z + 1, m)
        putRaw(x + 2, surfaceY + 1, z, m)
        fill(x, x + 1, surfaceY + 2, surfaceY + 2, z, z + 1, Mat.black)
    }

    /// Couverts dressés sur un plateau de table (emprise 6 x 5) :
    /// assiette, serviette, couteau/fourchette, verre.
    func viPlaceSetting(_ x: Int, _ z: Int, _ topY: Int,
                        _ napkin: UInt8) {
        fill(x + 1, x + 4, topY + 1, topY + 1, z + 1, z + 4, Mat.white)
        fill(x + 2, x + 3, topY + 1, topY + 1, z + 2, z + 3, napkin)
        fill(x, x, topY + 1, topY + 1, z + 1, z + 4, Mat.metal)
        fill(x + 5, x + 5, topY + 1, topY + 1, z + 1, z + 4, Mat.metal)
        fill(x + 4, x + 5, topY + 1, topY + 3, z, z + 1, Mat.glass)
    }

    /// Caisse en bois renforcée posée au sol ou empilée.
    func viCrate(_ x: Int, _ y: Int, _ z: Int, _ size: Int) {
        fill(x, x + size - 1, y, y + size - 1, z, z + size - 1, Mat.wood)
        fill(x, x + size - 1, y + size - 1, y + size - 1, z, z,
             Mat.woodDark)
        fill(x, x + size - 1, y + size - 1, y + size - 1,
             z + size - 1, z + size - 1, Mat.woodDark)
        fill(x, x, y, y + size - 1, z, z, Mat.woodDark)
        fill(x + size - 1, x + size - 1, y, y + size - 1, z, z,
             Mat.woodDark)
        fill(x, x, y, y + size - 1, z + size - 1, z + size - 1,
             Mat.woodDark)
        fill(x + size - 1, x + size - 1, y, y + size - 1,
             z + size - 1, z + size - 1, Mat.woodDark)
        fill(x, x + size - 1, y + size / 2, y + size / 2,
             z + size - 1, z + size - 1, Mat.woodDark)
    }

    /// Carton de déménagement : ruban adhésif, étiquette.
    func viCardboard(_ x: Int, _ y: Int, _ z: Int, _ w: Int, _ h: Int,
                     _ d: Int) {
        fill(x, x + w - 1, y, y + h - 1, z, z + d - 1, Mat.wood)
        fill(x + w / 2, x + w / 2, y + h - 1, y + h - 1, z, z + d - 1,
             Mat.woodDark)
        fill(x, x + w - 1, y + h - 1, y + h - 1, z + d / 2, z + d / 2,
             Mat.woodDark)
        fill(x + 1, x + 3, y + h - 3, y + h - 2, z + d - 1, z + d - 1,
             Mat.white)
        fill(x + 1, x + 2, y + 1, y + 2, z + d - 1, z + d - 1, Mat.red)
    }

    /// Pneu couché (pile) : anneau noir, moyeu métal. Emprise 8 x 8,
    /// hauteur 3, centre creux.
    func viTire(_ x: Int, _ y: Int, _ z: Int) {
        fill(x, x + 7, y, y + 2, z, z + 1, Mat.black)
        fill(x, x + 7, y, y + 2, z + 6, z + 7, Mat.black)
        fill(x, x + 1, y, y + 2, z + 2, z + 5, Mat.black)
        fill(x + 6, x + 7, y, y + 2, z + 2, z + 5, Mat.black)
        fill(x + 3, x + 4, y + 1, y + 1, z + 2, z + 5, Mat.metal)
        fill(x + 2, x + 5, y + 1, y + 1, z + 3, z + 4, Mat.metal)
    }

    /// Écran TV mural nord/sud : cadre, image, barre de son dessous.
    /// dir = sens de l'intérieur de la pièce.
    func viTVZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int, _ z: Int,
               _ dir: Int) {
        fill(x0, x1, y0, y1, z, z, Mat.black)
        fill(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z + dir, z + dir, Mat.blue)
        fill(x0 + 1, x1 - 1, y0 + 1, y0 + 3, z + dir, z + dir, Mat.emerald)
        fill(x0 + 3, x0 + 6, y1 - 5, y1 - 3, z + dir, z + dir, Mat.yellow)
        fill(x1 - 8, x1 - 3, y0 + 4, y0 + 6, z + dir, z + dir, Mat.white)
        let mid = (x0 + x1) / 2
        fill(mid - 6, mid + 6, y0 - 3, y0 - 2, z, z + dir, Mat.black)
        putRaw(mid, y0 - 2, z + dir, Mat.red)
    }

    /// Écran TV mural est/ouest.
    func viTVX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int, _ x: Int,
               _ dir: Int) {
        fill(x, x, y0, y1, z0, z1, Mat.black)
        fill(x + dir, x + dir, y0 + 1, y1 - 1, z0 + 1, z1 - 1, Mat.blue)
        fill(x + dir, x + dir, y0 + 1, y0 + 3, z0 + 1, z1 - 1, Mat.emerald)
        fill(x + dir, x + dir, y1 - 5, y1 - 3, z0 + 3, z0 + 6, Mat.yellow)
        fill(x + dir, x + dir, y0 + 4, y0 + 6, z1 - 8, z1 - 3, Mat.white)
        let mid = (z0 + z1) / 2
        fill(x, x + dir, y0 - 3, y0 - 2, mid - 6, mid + 6, Mat.black)
        putRaw(x + dir, y0 - 2, mid, Mat.red)
    }

    /// Vélo appuyé contre un mur est/ouest, roues le long de z :
    /// anneaux, cadre triangulaire en marches, selle, guidon.
    /// Emprise x..x+2, z..z+19, hauteur 13.
    func viBikeZ(_ x: Int, _ z: Int, _ baseY: Int, _ m: UInt8) {
        // Roues : anneaux octogonaux dans le plan y-z.
        for wheelZ in [z + 4, z + 15] {
            fill(x, x, baseY + 8, baseY + 8, wheelZ - 2, wheelZ + 2,
                 Mat.black)
            fill(x, x, baseY, baseY, wheelZ - 2, wheelZ + 2, Mat.black)
            fill(x, x, baseY + 2, baseY + 6, wheelZ - 4, wheelZ - 4,
                 Mat.black)
            fill(x, x, baseY + 2, baseY + 6, wheelZ + 4, wheelZ + 4,
                 Mat.black)
            fill(x, x, baseY + 1, baseY + 1, wheelZ - 3, wheelZ - 3,
                 Mat.black)
            fill(x, x, baseY + 7, baseY + 7, wheelZ - 3, wheelZ - 3,
                 Mat.black)
            fill(x, x, baseY + 1, baseY + 1, wheelZ + 3, wheelZ + 3,
                 Mat.black)
            fill(x, x, baseY + 7, baseY + 7, wheelZ + 3, wheelZ + 3,
                 Mat.black)
            putRaw(x, baseY + 4, wheelZ, Mat.metal)
            fill(x, x, baseY + 4, baseY + 4, wheelZ - 3, wheelZ + 3,
                 Mat.metal)
            fill(x, x, baseY + 1, baseY + 7, wheelZ, wheelZ, Mat.metal)
        }
        // Cadre : tube diagonal, tube horizontal, fourche, tige selle.
        var i = 0
        while i <= 6 {
            putRaw(x + 1, baseY + 4 + i, z + 9 - i, m)
            putRaw(x + 1, baseY + 4 + i, z + 10 + i, m)
            i += 1
        }
        fill(x + 1, x + 1, baseY + 10, baseY + 10, z + 4, z + 15, m)
        fill(x + 1, x + 1, baseY + 4, baseY + 10, z + 9, z + 9, m)
        putRaw(x + 1, baseY + 3, z + 9, Mat.metal)
        // Selle, guidon, panier avant.
        fill(x, x + 2, baseY + 11, baseY + 11, z + 2, z + 5, Mat.black)
        fill(x, x + 2, baseY + 12, baseY + 12, z + 14, z + 15, Mat.metal)
        fill(x, x + 2, baseY + 8, baseY + 10, z + 17, z + 19, Mat.wood)
    }

    /// Transat d'intérieur : cadre bois, toile rayée, dossier relevé
    /// au nord, coussin. Emprise 8 x 16.
    func viTransat(_ x: Int, _ z: Int, _ baseY: Int, _ m: UInt8) {
        fill(x, x + 7, baseY, baseY + 1, z + 6, z + 15, Mat.wood)
        fill(x + 1, x + 6, baseY + 2, baseY + 2, z + 6, z + 15, m)
        var stripe = z + 7
        while stripe < z + 15 {
            fill(x + 1, x + 6, baseY + 2, baseY + 2, stripe, stripe,
                 Mat.white)
            stripe += 3
        }
        var i = 0
        while i <= 5 {
            fill(x, x + 7, baseY + 2 + i, baseY + 2 + i,
                 z + 5 - i, z + 5 - i, Mat.wood)
            fill(x + 1, x + 6, baseY + 3 + i, baseY + 3 + i,
                 z + 5 - i, z + 5 - i, m)
            i += 1
        }
        fill(x + 2, x + 5, baseY + 3, baseY + 4, z + 12, z + 14,
             Mat.white)
    }

    // MARK: - Helpers villa (coordonnées locales, converties)

    /// Tapis à fleur de dalle en coordonnées locales villa.
    func viRugV(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int, _ y: Int,
                _ base: UInt8, _ border: UInt8, _ accent: UInt8) {
        viFillV(x0, x1, y, y, z0, z1, base)
        viFillV(x0, x1, y, y, z0, z0, border)
        viFillV(x0, x1, y, y, z1, z1, border)
        viFillV(x0, x0, y, y, z0, z1, border)
        viFillV(x1, x1, y, y, z0, z1, border)
        if x1 - x0 > 8 && z1 - z0 > 8 {
            viFillV(x0 + 2, x1 - 2, y, y, z0 + 2, z0 + 2, accent)
            viFillV(x0 + 2, x1 - 2, y, y, z1 - 2, z1 - 2, accent)
            viFillV(x0 + 2, x0 + 2, y, y, z0 + 2, z1 - 2, accent)
            viFillV(x1 - 2, x1 - 2, y, y, z0 + 2, z1 - 2, accent)
            var px = x0 + 5
            while px < x1 - 3 {
                var pz = z0 + 5
                while pz < z1 - 3 {
                    viPutV(px, y, pz, accent)
                    pz += 5
                }
                px += 5
            }
        }
    }

    /// Damier à fleur de dalle, coordonnées locales villa.
    func viCheckerV(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                    _ y: Int, _ a: UInt8, _ b: UInt8, _ tile: Int) {
        var x = x0
        while x <= x1 {
            var z = z0
            while z <= z1 {
                let dark = ((x - x0) / tile + (z - z0) / tile) % 2 == 0
                viFillV(x, min(x + tile - 1, x1), y, y,
                        z, min(z + tile - 1, z1), dark ? a : b)
                z += tile
            }
            x += tile
        }
    }

    /// Tableau détaillé villa contre un mur nord/sud (plan z local).
    func viPaintZV(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int, _ z: Int,
                   _ canvas: UInt8, _ accent: UInt8) {
        viFillV(x0, x1, y0, y1, z, z, Mat.woodDark)
        if x1 - x0 < 3 || y1 - y0 < 3 { return }
        viFillV(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z, z, canvas)
        let horizon = y0 + (y1 - y0) / 3
        viFillV(x0 + 1, x1 - 1, y0 + 1, horizon, z, z, accent)
        viFillV(x0 + 2, x0 + 3, y1 - 3, y1 - 2, z, z, Mat.yellow)
    }

    /// Tableau détaillé villa contre un mur est/ouest (plan x local).
    func viPaintXV(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int, _ x: Int,
                   _ canvas: UInt8, _ accent: UInt8) {
        viFillV(x, x, y0, y1, z0, z1, Mat.woodDark)
        if z1 - z0 < 3 || y1 - y0 < 3 { return }
        viFillV(x, x, y0 + 1, y1 - 1, z0 + 1, z1 - 1, canvas)
        let horizon = y0 + (y1 - y0) / 3
        viFillV(x, x, y0 + 1, horizon, z0 + 1, z1 - 1, accent)
        viFillV(x, x, y1 - 3, y1 - 2, z0 + 2, z0 + 3, Mat.yellow)
    }

    /// Horloge villa 5 x 5 locale contre un mur nord/sud.
    func viClockZV(_ x: Int, _ y: Int, _ z: Int) {
        viFillV(x, x + 4, y, y + 4, z, z, Mat.woodDark)
        viFillV(x + 1, x + 3, y + 1, y + 3, z, z, Mat.white)
        viPutV(x + 2, y + 3, z, Mat.black)
        viPutV(x + 3, y + 2, z, Mat.black)
        viPutV(x + 2, y + 2, z, Mat.gold)
    }

    /// Horloge villa contre un mur est/ouest.
    func viClockXV(_ z: Int, _ y: Int, _ x: Int) {
        viFillV(x, x, y, y + 4, z, z + 4, Mat.woodDark)
        viFillV(x, x, y + 1, y + 3, z + 1, z + 3, Mat.white)
        viPutV(x, y + 3, z + 2, Mat.black)
        viPutV(x, y + 2, z + 3, Mat.black)
        viPutV(x, y + 2, z + 2, Mat.gold)
    }

    /// Applique villa nord/sud (dir = +1 vers le sud, -1 vers le nord,
    /// en coordonnées locales).
    func viSconceZV(_ x: Int, _ y: Int, _ z: Int, _ dir: Int) {
        viFillV(x, x, y, y + 3, z, z, Mat.metal)
        viFillV(x, x, y + 3, y + 3, z + dir, z + dir, Mat.metal)
        viFillV(x - 1, x + 1, y + 4, y + 5, z + dir, z + dir * 2,
                Mat.yellow)
    }

    /// Applique villa est/ouest.
    func viSconceXV(_ z: Int, _ y: Int, _ x: Int, _ dir: Int) {
        viFillV(x, x, y, y + 3, z, z, Mat.metal)
        viFillV(x + dir, x + dir, y + 3, y + 3, z, z, Mat.metal)
        viFillV(x + dir, x + dir * 2, y + 4, y + 5, z - 1, z + 1,
                Mat.yellow)
    }

    /// Rideaux villa d'une baie nord/sud : panneaux latéraux et
    /// cantonnière, centre ouvert. Plan z local contre le mur.
    func viCurtainZV(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                     _ z: Int, _ m: UInt8) {
        viFillV(x0 - 1, x1 + 1, y1 + 1, y1 + 1, z, z, Mat.metal)
        viPutV(x0 - 2, y1 + 1, z, Mat.gold)
        viPutV(x1 + 2, y1 + 1, z, Mat.gold)
        viFillV(x0, x1, y1 - 1, y1, z, z, m)
        viFillV(x0, x0 + 2, y0, y1 - 2, z, z, m)
        viFillV(x1 - 2, x1, y0, y1 - 2, z, z, m)
        viFillV(x0 + 1, x0 + 1, y0, y1 - 2, z, z, Mat.woodDark)
        viFillV(x1 - 1, x1 - 1, y0, y1 - 2, z, z, Mat.woodDark)
        let tie = y0 + (y1 - y0) / 3
        viFillV(x0, x0 + 2, tie, tie, z, z, Mat.gold)
        viFillV(x1 - 2, x1, tie, tie, z, z, Mat.gold)
    }

    /// Rideaux villa d'une baie est/ouest.
    func viCurtainXV(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int,
                     _ x: Int, _ m: UInt8) {
        viFillV(x, x, y1 + 1, y1 + 1, z0 - 1, z1 + 1, Mat.metal)
        viPutV(x, y1 + 1, z0 - 2, Mat.gold)
        viPutV(x, y1 + 1, z1 + 2, Mat.gold)
        viFillV(x, x, y1 - 1, y1, z0, z1, m)
        viFillV(x, x, y0, y1 - 2, z0, z0 + 2, m)
        viFillV(x, x, y0, y1 - 2, z1 - 2, z1, m)
        viFillV(x, x, y0, y1 - 2, z0 + 1, z0 + 1, Mat.woodDark)
        viFillV(x, x, y0, y1 - 2, z1 - 1, z1 - 1, Mat.woodDark)
        let tie = y0 + (y1 - y0) / 3
        viFillV(x, x, tie, tie, z0, z0 + 2, Mat.gold)
        viFillV(x, x, tie, tie, z1 - 2, z1, Mat.gold)
    }

    /// Lambris villa nord/sud dans le plan z local.
    func viWainsZV(_ x0: Int, _ x1: Int, _ z: Int, _ y0: Int, _ y1: Int,
                   _ m: UInt8) {
        viFillV(x0, x1, y0, y1, z, z, m)
        viFillV(x0, x1, y0, y0 + 1, z, z, Mat.woodDark)
        viFillV(x0, x1, y1 - 1, y1, z, z, Mat.woodDark)
        var x = x0 + 3
        while x < x1 - 1 {
            viFillV(x, x, y0 + 2, y1 - 2, z, z, Mat.woodDark)
            x += 6
        }
    }

    /// Lambris villa est/ouest dans le plan x local.
    func viWainsXV(_ z0: Int, _ z1: Int, _ x: Int, _ y0: Int, _ y1: Int,
                   _ m: UInt8) {
        viFillV(x, x, y0, y1, z0, z1, m)
        viFillV(x, x, y0, y0 + 1, z0, z1, Mat.woodDark)
        viFillV(x, x, y1 - 1, y1, z0, z1, Mat.woodDark)
        var z = z0 + 3
        while z < z1 - 1 {
            viFillV(x, x, y0 + 2, y1 - 2, z, z, Mat.woodDark)
            z += 6
        }
    }

    /// Corniche villa nord/sud sous plafond.
    func viCorniceZV(_ x0: Int, _ x1: Int, _ z: Int, _ y: Int) {
        viFillV(x0, x1, y, y + 2, z, z, Mat.plaster)
        viFillV(x0, x1, y, y, z, z, Mat.gold)
    }

    /// Corniche villa est/ouest sous plafond.
    func viCorniceXV(_ z0: Int, _ z1: Int, _ x: Int, _ y: Int) {
        viFillV(x, x, y, y + 2, z0, z1, Mat.plaster)
        viFillV(x, x, y, y, z0, z1, Mat.gold)
    }

    /// Poutre de plafond villa le long de x (2 local x 3 de haut,
    /// encastrée dans les murs).
    func viBeamXV(_ x0: Int, _ x1: Int, _ z: Int, _ y: Int) {
        viFillV(x0, x1, y, y + 2, z, z + 1, Mat.woodDark)
        viFillV(x0, x0 + 1, y - 2, y - 1, z, z + 1, Mat.wood)
        viFillV(x1 - 1, x1, y - 2, y - 1, z, z + 1, Mat.wood)
        var x = x0 + 6
        while x < x1 - 3 {
            viFillV(x, x, y, y + 2, z, z + 1, Mat.wood)
            x += 8
        }
    }

    /// Poutre de plafond villa le long de z.
    func viBeamZV(_ z0: Int, _ z1: Int, _ x: Int, _ y: Int) {
        viFillV(x, x + 1, y, y + 2, z0, z1, Mat.woodDark)
        viFillV(x, x + 1, y - 2, y - 1, z0, z0 + 1, Mat.wood)
        viFillV(x, x + 1, y - 2, y - 1, z1 - 1, z1, Mat.wood)
        var z = z0 + 6
        while z < z1 - 3 {
            viFillV(x, x + 1, y, y + 2, z, z, Mat.wood)
            z += 8
        }
    }

    /// Radiateur villa contre un mur nord/sud (dir local).
    func viRadiatorZV(_ x0: Int, _ x1: Int, _ z: Int, _ y0: Int,
                      _ dir: Int) {
        viFillV(x0, x1, y0 + 1, y0 + 6, z, z + dir, Mat.white)
        var x = x0 + 1
        while x < x1 {
            viFillV(x, x, y0 + 1, y0 + 6, z + dir, z + dir, Mat.metal)
            x += 2
        }
    }

    /// Radiateur villa contre un mur est/ouest.
    func viRadiatorXV(_ z0: Int, _ z1: Int, _ x: Int, _ y0: Int,
                      _ dir: Int) {
        viFillV(x, x + dir, y0 + 1, y0 + 6, z0, z1, Mat.white)
        var z = z0 + 1
        while z < z1 {
            viFillV(x + dir, x + dir, y0 + 1, y0 + 6, z, z, Mat.metal)
            z += 2
        }
    }

    /// Plante en pot villa (emprise locale 4 x 4), feuillage monde
    /// en sphère centrée sur le pot converti.
    func viPlantV(_ x: Int, _ z: Int, _ baseY: Int, _ big: Bool) {
        viFillV(x, x + 3, baseY, baseY + 3, z, z + 3, Mat.terracotta)
        viFillV(x, x + 3, baseY + 3, baseY + 3, z, z + 3, Mat.woodDark)
        viFillV(x + 1, x + 2, baseY + 4, baseY + 4, z + 1, z + 2, Mat.dirt)
        viFillV(x + 1, x + 2, baseY + 5, baseY + 8, z + 1, z + 2,
                Mat.trunk)
        let cx = (viVX(x) + viVXE(x + 3)) / 2
        let cz = (viVZ(z) + viVZE(z + 3)) / 2
        let r = big ? 8 : 6
        sphere(cx, baseY + 8 + r - 2, cz, r, Mat.leaves)
        sphere(cx, baseY + 6 + r, cz, r - 2, Mat.leaves)
        putRaw(cx - r + 1, baseY + 10, cz, Mat.red)
        putRaw(cx + r - 1, baseY + 11, cz - 2, Mat.yellow)
        putRaw(cx, baseY + 9, cz - r + 1, Mat.white)
    }

    /// Petite plante villa posée sur un meuble (emprise locale 2 x 2).
    func viPlantSmallV(_ x: Int, _ z: Int, _ surfaceY: Int) {
        viFillV(x, x + 1, surfaceY + 1, surfaceY + 2, z, z + 1,
                Mat.terracotta)
        let cx = (viVX(x) + viVXE(x + 1)) / 2
        let cz = (viVZ(z) + viVZE(z + 1)) / 2
        sphere(cx, surfaceY + 6, cz, 3, Mat.leaves)
        putRaw(cx, surfaceY + 8, cz, Mat.red)
    }

    /// Lampadaire villa (emprise locale 3 x 3).
    func viFloorLampV(_ x: Int, _ z: Int, _ baseY: Int) {
        viFillV(x, x + 2, baseY, baseY, z, z + 2, Mat.black)
        viFillV(x + 1, x + 1, baseY + 1, baseY + 13, z + 1, z + 1,
                Mat.metal)
        viFillV(x, x + 2, baseY + 14, baseY + 15, z, z + 2, Mat.yellow)
        viFillV(x, x + 2, baseY + 16, baseY + 16, z, z + 2, Mat.white)
    }

    /// Lampe de table villa posée sur une surface.
    func viTableLampV(_ x: Int, _ z: Int, _ surfaceY: Int) {
        viFillV(x, x + 1, surfaceY + 1, surfaceY + 1, z, z + 1, Mat.metal)
        viPutV(x, surfaceY + 2, z, Mat.metal)
        viFillV(x, x + 1, surfaceY + 3, surfaceY + 4, z, z + 1, Mat.yellow)
        viFillV(x, x + 1, surfaceY + 5, surfaceY + 5, z, z + 1, Mat.white)
    }

    /// Pile de livres villa posée sur une surface.
    func viBooksStackV(_ x: Int, _ z: Int, _ surfaceY: Int, _ n: Int) {
        let palette: [UInt8] = [Mat.books, Mat.red, Mat.blue,
                                Mat.emerald, Mat.yellow, Mat.white]
        var i = 0
        while i < n {
            let inset = i % 2
            viFillV(x + inset, x + 3 - inset, surfaceY + 1 + i,
                    surfaceY + 1 + i, z + inset, z + 2 - inset,
                    palette[i % palette.count])
            i += 1
        }
    }

    /// Rangée de bouteilles villa posées sur une surface.
    func viBottlesV(_ x: Int, _ z: Int, _ surfaceY: Int, _ n: Int,
                    _ alongX: Bool) {
        let palette: [UInt8] = [Mat.emerald, Mat.red, Mat.gold,
                                Mat.blue, Mat.emerald, Mat.yellow]
        var i = 0
        while i < n {
            let bx = alongX ? x + i * 2 : x
            let bz = alongX ? z : z + i * 2
            let m = palette[i % palette.count]
            viFillV(bx, bx, surfaceY + 1, surfaceY + 4, bz, bz, m)
            viPutV(bx, surfaceY + 5, bz, Mat.gold)
            viPutV(bx, surfaceY + 2, bz, Mat.white)
            i += 1
        }
    }

    /// Corbeille de fruits villa (emprise locale 4 x 4).
    func viFruitBowlV(_ x: Int, _ z: Int, _ surfaceY: Int) {
        viFillV(x + 1, x + 2, surfaceY + 1, surfaceY + 1, z + 1, z + 2,
                Mat.woodDark)
        viFillV(x, x + 3, surfaceY + 2, surfaceY + 2, z, z, Mat.wood)
        viFillV(x, x + 3, surfaceY + 2, surfaceY + 2, z + 3, z + 3,
                Mat.wood)
        viFillV(x, x, surfaceY + 2, surfaceY + 2, z, z + 3, Mat.wood)
        viFillV(x + 3, x + 3, surfaceY + 2, surfaceY + 2, z, z + 3,
                Mat.wood)
        viFillV(x + 1, x + 1, surfaceY + 3, surfaceY + 4, z + 1, z + 1,
                Mat.red)
        viFillV(x + 2, x + 2, surfaceY + 3, surfaceY + 4, z + 1, z + 1,
                Mat.yellow)
        viFillV(x + 1, x + 1, surfaceY + 3, surfaceY + 4, z + 2, z + 2,
                Mat.emerald)
        viFillV(x + 2, x + 2, surfaceY + 3, surfaceY + 5, z + 2, z + 2,
                Mat.red)
    }

    /// Mug villa posé sur une surface.
    func viMugV(_ x: Int, _ z: Int, _ surfaceY: Int, _ m: UInt8) {
        viFillV(x, x, surfaceY + 1, surfaceY + 2, z, z, m)
        viPutV(x, surfaceY + 2, z, Mat.black)
        viPutV(x + 1, surfaceY + 1, z, m)
    }

    /// Caisse villa renforcée (coordonnées locales).
    func viCrateV(_ x: Int, _ y: Int, _ z: Int, _ size: Int) {
        viFillV(x, x + size - 1, y, y + size - 1, z, z + size - 1,
                Mat.wood)
        viFillV(x, x + size - 1, y + size - 1, y + size - 1, z, z,
                Mat.woodDark)
        viFillV(x, x + size - 1, y + size - 1, y + size - 1,
                z + size - 1, z + size - 1, Mat.woodDark)
        viFillV(x, x, y, y + size - 1, z, z, Mat.woodDark)
        viFillV(x + size - 1, x + size - 1, y, y + size - 1, z, z,
                Mat.woodDark)
    }

    /// Carton villa : ruban, étiquette (coordonnées locales).
    func viCardboardV(_ x: Int, _ y: Int, _ z: Int, _ w: Int, _ h: Int,
                      _ d: Int) {
        viFillV(x, x + w - 1, y, y + h - 1, z, z + d - 1, Mat.wood)
        viFillV(x + w / 2, x + w / 2, y + h - 1, y + h - 1, z, z + d - 1,
                Mat.woodDark)
        viFillV(x + 1, x + 2, y + h - 3, y + h - 2, z + d - 1, z + d - 1,
                Mat.white)
    }

    /// Bibliothèque villa pleine contre un mur nord/sud (fond au
    /// plan z local, profondeur locale vers l'intérieur).
    func viShelfZV(_ x0: Int, _ x1: Int, _ z: Int, _ baseY: Int,
                   _ height: Int, _ depth: Int, _ dir: Int) {
        let zFront = z + dir * (depth - 1)
        let za = min(z, zFront)
        let zb = max(z, zFront)
        let top = baseY + height - 1
        viFillV(x0, x1, baseY, top, z, z, Mat.woodDark)
        viFillV(x0, x0, baseY, top, za, zb, Mat.woodDark)
        viFillV(x1, x1, baseY, top, za, zb, Mat.woodDark)
        viFillV(x0, x1, top - 1, top, za, zb, Mat.woodDark)
        viFillV(x0, x1, baseY, baseY + 1, za, zb, Mat.woodDark)
        let palette: [UInt8] = [Mat.books, Mat.red, Mat.blue, Mat.emerald,
                                Mat.yellow, Mat.fabric, Mat.white]
        var shelfY = baseY + 2
        var level = 0
        while shelfY + 5 <= top - 2 {
            viFillV(x0 + 1, x1 - 1, shelfY, shelfY, za, zb, Mat.wood)
            var x = x0 + 1
            var seg = 0
            while x < x1 - 1 {
                let pick = Int(nextRandom() * 10)
                if pick == 0 {
                    let w = min(3, x1 - x)
                    viFillV(x, x + w - 1, shelfY + 1, shelfY + 3, za, zb,
                            level % 2 == 0 ? Mat.emerald : Mat.terracotta)
                    x += w + 1
                } else if pick == 1 {
                    let w = min(4, x1 - x)
                    viFillV(x, x + w - 1, shelfY + 1, shelfY + 1, za, zb,
                            Mat.books)
                    viFillV(x, x + w - 2, shelfY + 2, shelfY + 2, za, zb,
                            Mat.red)
                    x += w + 1
                } else {
                    let w = min(2 + Int(nextRandom() * 3), x1 - x)
                    let h = 4 + Int(nextRandom() * 2)
                    viFillV(x, x + w - 1, shelfY + 1, shelfY + h, za, zb,
                            palette[(level * 3 + seg) % palette.count])
                    x += w
                }
                seg += 1
            }
            shelfY += 7
            level += 1
        }
    }

    /// Bibliothèque villa pleine contre un mur est/ouest.
    func viShelfXV(_ z0: Int, _ z1: Int, _ x: Int, _ baseY: Int,
                   _ height: Int, _ depth: Int, _ dir: Int) {
        let xFront = x + dir * (depth - 1)
        let xa = min(x, xFront)
        let xb = max(x, xFront)
        let top = baseY + height - 1
        viFillV(x, x, baseY, top, z0, z1, Mat.woodDark)
        viFillV(xa, xb, baseY, top, z0, z0, Mat.woodDark)
        viFillV(xa, xb, baseY, top, z1, z1, Mat.woodDark)
        viFillV(xa, xb, top - 1, top, z0, z1, Mat.woodDark)
        viFillV(xa, xb, baseY, baseY + 1, z0, z1, Mat.woodDark)
        let palette: [UInt8] = [Mat.books, Mat.blue, Mat.red, Mat.yellow,
                                Mat.emerald, Mat.white, Mat.fabric]
        var shelfY = baseY + 2
        var level = 0
        while shelfY + 5 <= top - 2 {
            viFillV(xa, xb, shelfY, shelfY, z0 + 1, z1 - 1, Mat.wood)
            var z = z0 + 1
            var seg = 0
            while z < z1 - 1 {
                let pick = Int(nextRandom() * 10)
                if pick == 0 {
                    let w = min(3, z1 - z)
                    viFillV(xa, xb, shelfY + 1, shelfY + 3, z, z + w - 1,
                            level % 2 == 0 ? Mat.blue : Mat.terracotta)
                    z += w + 1
                } else if pick == 1 {
                    let w = min(4, z1 - z)
                    viFillV(xa, xb, shelfY + 1, shelfY + 1, z, z + w - 1,
                            Mat.books)
                    viFillV(xa, xb, shelfY + 2, shelfY + 2, z, z + w - 2,
                            Mat.emerald)
                    z += w + 1
                } else {
                    let w = min(2 + Int(nextRandom() * 3), z1 - z)
                    let h = 4 + Int(nextRandom() * 2)
                    viFillV(xa, xb, shelfY + 1, shelfY + h, z, z + w - 1,
                            palette[(level * 5 + seg) % palette.count])
                    z += w
                }
                seg += 1
            }
            shelfY += 7
            level += 1
        }
    }

    // MARK: - Villa rez-de-chaussée (coordonnées locales)

    /// Salon nord-ouest x57-99, z42-82. Portes : est x100 z60-67,
    /// sud x76-83 z83. Arcs gardés libres : x92-99 z60-67 côté
    /// salon et x76-83 z75-82. Vase du butin sur piédestal
    /// x78-81 z60-63 : rien posé dessus ni contre.
    func viVillaSalon() {
        // Tapis à motif à fleur de dalle, hors arcs de porte.
        viRugV(63, 90, 48, 74, 6, Mat.carpet, Mat.red, Mat.yellow)
        // Lambris et corniches (segments hors portes et cheminée).
        viWainsZV(57, 82, 42, 7, 15, Mat.plaster)
        viWainsZV(84, 94, 82, 7, 15, Mat.plaster)
        viWainsXV(42, 50, 57, 7, 15, Mat.plaster)
        viWainsXV(74, 82, 57, 7, 15, Mat.plaster)
        viWainsXV(42, 51, 99, 7, 15, Mat.plaster)
        viCorniceZV(57, 83, 42, 33)
        viCorniceZV(57, 99, 82, 33)
        viCorniceXV(42, 82, 57, 33)
        viCorniceXV(42, 58, 99, 33)
        viCorniceXV(68, 82, 99, 33)
        // Poutres de plafond encastrées, hors lustre (78, 62).
        viBeamXV(57, 99, 50, 34)
        viBeamXV(57, 99, 72, 34)
        // Radiateur sous la fenêtre nord, cadre entre tableau et
        // cheminée, appliques sur la cloison est.
        viRadiatorZV(68, 82, 42, 7, 1)
        viPaintZV(72, 80, 19, 27, 42, Mat.emerald, Mat.blue)
        viSconceXV(48, 20, 99, -1)
        viSconceXV(76, 20, 99, -1)
        viClockXV(44, 22, 99)
        // Canapé existant détaillé : coussins, plaid, coutures.
        viFillV(86, 88, 12, 15, 55, 59, Mat.red)
        viFillV(86, 88, 12, 15, 65, 69, Mat.blue)
        viFillV(84, 91, 16, 16, 69, 72, Mat.yellow)
        viFillV(84, 84, 12, 15, 69, 72, Mat.yellow)
        viFillV(84, 88, 11, 11, 57, 57, Mat.woodDark)
        viFillV(84, 88, 11, 11, 63, 63, Mat.woodDark)
        // Fauteuils existants : coussins d'assise.
        viFillV(75, 77, 13, 13, 47, 49, Mat.red)
        viFillV(75, 77, 13, 13, 75, 77, Mat.blue)
        // Table basse : plateau, corbeille, mugs, télécommande,
        // magazines. Le piédestal du vase (x78-81) reste dégagé.
        viFruitBowlV(72, 59, 11)
        viMugV(67, 64, 11, Mat.red)
        viMugV(70, 64, 11, Mat.blue)
        viFillV(66, 68, 12, 12, 58, 58, Mat.black)
        viPutV(67, 12, 58, Mat.red)
        viBooksStackV(66, 60, 11, 3)
        // Pouf devant la table basse, panier et livres au sol.
        viFillV(68, 73, 7, 10, 68, 72, Mat.fabric)
        viFillV(69, 72, 11, 11, 69, 71, Mat.red)
        viFillV(63, 66, 7, 9, 74, 77, Mat.wood)
        viFillV(64, 65, 10, 10, 75, 76, Mat.fabric)
        viBooksStackV(63, 44, 6, 4)
        // Meuble TV détaillé : portes, console de jeu, manettes,
        // enceintes colonnes de part et d'autre de l'écran.
        viFillV(61, 61, 7, 11, 56, 56, Mat.wood)
        viFillV(61, 61, 7, 11, 64, 64, Mat.wood)
        viPutV(61, 9, 55, Mat.gold)
        viPutV(61, 9, 63, Mat.gold)
        viFillV(58, 60, 12, 13, 56, 58, Mat.black)
        viPutV(59, 14, 57, Mat.blue)
        viFillV(59, 60, 12, 12, 66, 67, Mat.black)
        viPutV(59, 13, 66, Mat.red)
        viFillV(62, 64, 7, 20, 49, 51, Mat.black)
        viFillV(62, 64, 7, 20, 73, 75, Mat.black)
        viFillV(64, 64, 15, 18, 49, 51, Mat.metal)
        viFillV(64, 64, 15, 18, 73, 75, Mat.metal)
        viFillV(64, 64, 9, 12, 49, 51, Mat.yellow)
        viFillV(64, 64, 9, 12, 73, 75, Mat.yellow)
        // Cheminée : horloge et cadres sur le manteau, braises,
        // panier à bûches, serviteur.
        viClockZV(88, 19, 44)
        viFillV(89, 91, 10, 12, 45, 46, Mat.yellow)
        viFillV(88, 92, 7, 9, 45, 45, Mat.red)
        viFillV(80, 83, 7, 10, 47, 50, Mat.wood)
        viFillV(81, 82, 11, 12, 48, 49, Mat.trunk)
        viFillV(97, 98, 7, 16, 47, 48, Mat.metal)
        viPutV(97, 17, 47, Mat.black)
        viPutV(98, 17, 48, Mat.gold)
        // Bibliothèque sud : objets sur le dessus, guitare appuyée
        // au mur entre bibliothèque et porte sud (hors arc x76-83).
        viPlantSmallV(60, 80, 28)
        viBooksStackV(66, 80, 28, 3)
        viFillV(73, 75, 7, 13, 80, 81, Mat.wood)
        viFillV(74, 74, 14, 20, 81, 81, Mat.woodDark)
        viFillV(74, 74, 11, 12, 80, 80, Mat.black)
        // Lampadaire au nord du canapé, table d'appoint et lampe
        // près du fauteuil nord, plante d'angle renforcée.
        viFloorLampV(92, 48, 7)
        viFillV(79, 82, 7, 11, 43, 46, Mat.woodDark)
        viFillV(78, 83, 12, 12, 42, 47, Mat.wood)
        viTableLampV(80, 44, 12)
        viBooksStackV(79, 45, 12, 2)
        viPlantV(57, 44, 7, false)
        // Piano : partition, métronome, tabouret.
        viFillV(94, 94, 14, 18, 74, 78, Mat.white)
        viFillV(96, 97, 20, 22, 71, 72, Mat.woodDark)
        viPutV(96, 23, 71, Mat.gold)
        viFillV(90, 93, 7, 10, 74, 78, Mat.black)
        viFillV(90, 93, 11, 11, 74, 78, Mat.fabric)
    }

    /// Cuisine sud-ouest x57-99, z85-118. Portes : est x100
    /// z96-103, nord x76-83 z83, ouest (garage) x55 z96-103.
    /// Arcs gardés libres des trois côtés. Bouteilles du butin au
    /// bord sud de l'îlot (x~82, z~102, dessus y14) : le dessus
    /// sud de l'îlot reste dégagé.
    func viVillaKitchen() {
        // Damier à fleur de dalle sur toute la pièce.
        viCheckerV(57, 99, 85, 118, 6, Mat.marble, Mat.poolTile, 4)
        // Crédence carrelée au-dessus des plans ouest et sud,
        // lambris et corniches hors portes, poutres.
        viCheckerV(57, 57, 85, 95, 15, Mat.poolTile, Mat.white, 2)
        viFillV(57, 57, 16, 21, 85, 95, Mat.poolTile)
        viFillV(57, 57, 18, 18, 85, 95, Mat.white)
        viWainsXV(85, 94, 99, 7, 15, Mat.plaster)
        viWainsXV(112, 118, 99, 7, 15, Mat.plaster)
        viWainsZV(57, 67, 85, 7, 15, Mat.plaster)
        viWainsZV(84, 99, 85, 7, 15, Mat.plaster)
        viCorniceXV(85, 118, 99, 33)
        viCorniceZV(57, 99, 85, 33)
        viCorniceZV(57, 99, 118, 33)
        viBeamXV(57, 99, 90, 34)
        viBeamXV(57, 99, 108, 34)
        // Façades de meubles bas : portes, tiroirs, poignées.
        var kz = 87
        while kz < 118 {
            if kz < 94 || kz > 104 {
                viFillV(63, 63, 7, 13, kz, kz, Mat.woodDark)
                viPutV(63, 12, kz + 1, Mat.metal)
            }
            kz += 5
        }
        var kx = 66
        while kx < 99 {
            viFillV(kx, kx, 7, 13, 112, 112, Mat.woodDark)
            viPutV(kx + 1, 12, 112, Mat.metal)
            kx += 5
        }
        // Four et plaque : boutons, foyers, bouilloire, casserole.
        viFillV(72, 79, 13, 13, 112, 112, Mat.metal)
        viPutV(73, 13, 112, Mat.red)
        viPutV(76, 13, 112, Mat.black)
        viFillV(73, 74, 15, 15, 114, 115, Mat.metal)
        viFillV(77, 78, 15, 15, 114, 115, Mat.metal)
        viFillV(73, 75, 15, 18, 113, 115, Mat.metal)
        viFillV(74, 74, 19, 19, 113, 115, Mat.black)
        viFillV(77, 79, 15, 17, 113, 115, Mat.black)
        viFillV(77, 79, 18, 18, 113, 115, Mat.metal)
        // Micro-ondes, grille-pain, machine à café, bloc couteaux,
        // pot à ustensiles, planche appuyée au mur sud.
        viFillV(88, 93, 15, 20, 114, 117, Mat.black)
        viFillV(89, 91, 16, 19, 114, 114, Mat.glass)
        viPutV(92, 18, 114, Mat.red)
        viPutV(92, 16, 114, Mat.yellow)
        viFillV(66, 69, 15, 17, 114, 116, Mat.metal)
        viFillV(67, 68, 18, 19, 114, 115, Mat.yellow)
        viFillV(58, 61, 15, 20, 112, 115, Mat.black)
        viFillV(59, 60, 15, 16, 116, 117, Mat.white)
        viPutV(59, 21, 113, Mat.red)
        viFillV(82, 84, 15, 18, 115, 117, Mat.woodDark)
        viFillV(83, 83, 19, 21, 115, 115, Mat.metal)
        viFillV(83, 83, 19, 20, 117, 117, Mat.metal)
        viFillV(85, 87, 15, 17, 115, 117, Mat.terracotta)
        viFillV(85, 87, 18, 21, 115, 115, Mat.wood)
        viFillV(85, 87, 18, 20, 117, 117, Mat.metal)
        viFillV(64, 65, 15, 20, 117, 118, Mat.wood)
        // Évier détaillé : cuve, égouttoir, liquide vaisselle,
        // éponge. Herbes sur le rebord de fenêtre sud.
        viFillV(58, 62, 14, 14, 92, 98, Mat.metal)
        viFillV(59, 61, 14, 14, 93, 97, Mat.poolTile)
        viFillV(58, 60, 15, 15, 104, 106, Mat.white)
        viPutV(62, 15, 91, Mat.emerald)
        viPutV(62, 15, 99, Mat.yellow)
        viPlantSmallV(66, 117, 14)
        viPlantSmallV(84, 117, 14)
        // Frigo américain : distributeur, aimants, cartons dessus.
        viFillV(91, 92, 14, 18, 92, 92, Mat.black)
        viPutV(96, 22, 92, Mat.red)
        viPutV(97, 20, 92, Mat.yellow)
        viPutV(95, 24, 92, Mat.blue)
        viPutV(91, 24, 92, Mat.white)
        viCardboardV(91, 28, 86, 6, 4, 5)
        viCrateV(92, 28, 91, 4)
        // Îlot détaillé : lambris de façade, corbeaux, dessus nord
        // habité (livre de cuisine, planche à pain, mugs, essuie-
        // tout) ; bord sud libre pour le butin.
        var ix = 74
        while ix < 92 {
            viFillV(ix, ix, 7, 13, 101, 101, Mat.woodDark)
            viFillV(ix, ix, 7, 13, 94, 94, Mat.woodDark)
            ix += 4
        }
        viFillV(72, 92, 7, 7, 94, 101, Mat.woodDark)
        viFillV(84, 87, 15, 18, 94, 95, Mat.white)
        viFillV(85, 86, 16, 17, 94, 94, Mat.red)
        viFillV(72, 74, 15, 15, 98, 100, Mat.wood)
        viFillV(72, 73, 16, 17, 98, 99, Mat.yellow)
        viMugV(89, 94, 14, Mat.blue)
        viMugV(91, 96, 14, Mat.red)
        viFillV(90, 91, 15, 19, 99, 100, Mat.white)
        viPutV(90, 20, 99, Mat.woodDark)
        // Tabourets existants : coussins.
        viFillV(74, 78, 12, 12, 104, 108, Mat.red)
        viFillV(82, 86, 12, 12, 104, 108, Mat.blue)
        // Horloge et cadres au nord, étagère à bocaux, radiateur
        // est au sud de la porte (hors arc), balai et seau au coin
        // sud-ouest, poubelle de tri contre le mur sud.
        viClockXV(88, 22, 99)
        viPaintZV(58, 66, 18, 26, 85, Mat.yellow, Mat.emerald)
        viFillV(86, 89, 20, 20, 85, 86, Mat.wood)
        viBottlesV(86, 85, 20, 2, true)
        viRadiatorXV(112, 117, 99, 7, -1)
        viFillV(57, 57, 7, 20, 116, 116, Mat.wood)
        viFillV(57, 58, 7, 9, 117, 118, Mat.yellow)
        viFillV(59, 61, 7, 10, 115, 117, Mat.blue)
        viFillV(95, 98, 7, 12, 93, 95, Mat.metal)
        viFillV(95, 98, 13, 13, 93, 95, Mat.black)
        // Rideaux sud existants : cantonnière et embrasses dorées.
        viFillV(66, 86, 30, 31, 118, 118, Mat.fabric)
        viFillV(66, 69, 20, 20, 118, 118, Mat.gold)
        viFillV(83, 86, 20, 20, 118, 118, Mat.gold)
        // Ampoules sous les suspensions de l'îlot.
        viPutV(76, 24, 97, Mat.white)
        viPutV(88, 24, 97, Mat.white)
    }

    /// Salle à manger sud-est x142-183, z85-118. Portes : ouest
    /// x140 z96-103, nord x143-150 z83, galerie à l'est vers
    /// x175-185 z84-92. Arcs et passage galerie gardés libres.
    func viVillaDining() {
        viRugV(150, 178, 88, 113, 6, Mat.carpet, Mat.blue, Mat.yellow)
        viWainsZV(142, 183, 118, 7, 14, Mat.plaster)
        viWainsXV(85, 94, 142, 7, 15, Mat.plaster)
        viWainsXV(112, 118, 142, 7, 15, Mat.plaster)
        viWainsZV(159, 183, 85, 7, 15, Mat.plaster)
        viWainsXV(93, 118, 183, 7, 15, Mat.plaster)
        viCorniceZV(142, 183, 118, 33)
        viCorniceZV(142, 183, 85, 33)
        viCorniceXV(85, 118, 142, 33)
        viCorniceXV(93, 118, 183, 33)
        viBeamXV(142, 183, 90, 34)
        viBeamXV(142, 183, 108, 34)
        // Table dressée pour huit : chemin de table, assiettes,
        // serviettes, verres, chandeliers autour du vase existant.
        viFillV(152, 174, 15, 15, 98, 100, Mat.red)
        for px in [155, 162, 169] {
            viFillV(px, px + 2, 15, 15, 95, 97, Mat.white)
            viPutV(px + 1, 15, 96, Mat.blue)
            viFillV(px + 3, px + 3, 15, 17, 95, 95, Mat.glass)
            viFillV(px, px + 2, 15, 15, 101, 103, Mat.white)
            viPutV(px + 1, 15, 102, Mat.yellow)
            viFillV(px + 3, px + 3, 15, 17, 103, 103, Mat.glass)
        }
        viFillV(153, 155, 15, 15, 98, 100, Mat.white)
        viFillV(171, 173, 15, 15, 98, 100, Mat.white)
        viFillV(156, 156, 15, 18, 99, 99, Mat.gold)
        viPutV(156, 19, 99, Mat.yellow)
        viFillV(170, 170, 15, 18, 99, 99, Mat.gold)
        viPutV(170, 19, 99, Mat.yellow)
        viFruitBowlV(158, 97, 15)
        // Chaises existantes : coussins.
        for cx in [154, 161, 168] {
            viFillV(cx, cx + 4, 13, 13, 88, 92, Mat.red)
            viFillV(cx, cx + 4, 13, 13, 106, 110, Mat.blue)
        }
        // Buffet est détaillé : portes, plateau, pile d'assiettes,
        // carafe et verres, petite plante.
        var bz = 94
        while bz < 112 {
            viFillV(178, 178, 7, 15, bz, bz, Mat.woodDark)
            viPutV(178, 12, bz + 1, Mat.gold)
            bz += 5
        }
        viFillV(179, 182, 17, 17, 101, 103, Mat.metal)
        viFillV(180, 181, 18, 20, 101, 102, Mat.white)
        viBottlesV(180, 106, 16, 2, false)
        viPlantSmallV(180, 93, 16)
        // Bahut bas au nord sous le tableau, objets dessus.
        viFillV(160, 176, 7, 13, 85, 88, Mat.wood)
        viFillV(159, 177, 14, 14, 85, 88, Mat.marble)
        var nx = 162
        while nx < 176 {
            viFillV(nx, nx, 7, 13, 88, 88, Mat.woodDark)
            viPutV(nx + 1, 11, 88, Mat.gold)
            nx += 5
        }
        viBooksStackV(162, 86, 14, 3)
        viBottlesV(170, 86, 14, 2, true)
        // Cave à vin basse sous la fenêtre sud, banquette fenêtre.
        viFillV(146, 160, 7, 13, 115, 118, Mat.woodDark)
        var wx = 147
        while wx < 160 {
            viFillV(wx, wx, 8, 12, 115, 115, Mat.wood)
            viPutV(wx + 1, 10, 115, Mat.emerald)
            viPutV(wx + 1, 8, 115, Mat.red)
            wx += 3
        }
        viFillV(162, 176, 7, 10, 115, 118, Mat.wood)
        viFillV(163, 175, 11, 11, 115, 118, Mat.fabric)
        viFillV(164, 167, 12, 14, 116, 118, Mat.red)
        viFillV(171, 174, 12, 14, 116, 118, Mat.blue)
        viBooksStackV(168, 116, 11, 2)
        // Desserte ouest détaillée, horloge, appliques, lampadaire
        // sud-est, radiateur est, cantonnière sud.
        viFillV(144, 150, 7, 7, 106, 110, Mat.woodDark)
        viClockXV(88, 22, 142)
        viSconceZV(150, 20, 85, 1)
        viSconceZV(176, 20, 85, 1)
        viFloorLampV(179, 114, 7)
        viRadiatorXV(114, 117, 183, 7, -1)
        viFillV(152, 174, 30, 31, 118, 118, Mat.fabric)
        viFillV(152, 155, 20, 20, 118, 118, Mat.gold)
        viFillV(171, 174, 20, 20, 118, 118, Mat.gold)
        viPaintXV(106, 114, 18, 27, 183, Mat.emerald, Mat.yellow)
    }

    /// Hall central x102-139, z42-118, escalier x118-125. Portes
    /// ouest z60-67 et z96-103, est z52-59 et z96-103, entrée sud
    /// x117-124. Aucun meuble dans les arcs ni sur l'escalier ;
    /// runners à fleur de dalle dans les couloirs latéraux.
    func viVillaHall() {
        viRugV(104, 115, 44, 117, 6, Mat.carpet, Mat.red, Mat.gold)
        viRugV(128, 138, 44, 117, 6, Mat.carpet, Mat.red, Mat.gold)
        // Paillasson à fleur de dalle devant l'entrée, au sud du
        // pied d'escalier.
        viFillV(116, 125, 6, 6, 114, 118, Mat.fabric)
        viFillV(117, 124, 6, 6, 115, 117, Mat.woodDark)
        // Lambris et corniches, segments hors portes.
        viWainsXV(42, 58, 102, 7, 15, Mat.plaster)
        viWainsXV(68, 94, 102, 7, 15, Mat.plaster)
        viWainsXV(104, 118, 102, 7, 15, Mat.plaster)
        viWainsXV(60, 94, 139, 7, 15, Mat.plaster)
        viWainsXV(104, 118, 139, 7, 15, Mat.plaster)
        viWainsZV(102, 139, 42, 7, 15, Mat.plaster)
        viWainsZV(102, 107, 118, 7, 15, Mat.plaster)
        viWainsZV(126, 139, 118, 7, 15, Mat.plaster)
        viCorniceXV(42, 118, 102, 33)
        viCorniceXV(42, 118, 139, 33)
        viCorniceZV(102, 139, 42, 33)
        viCorniceZV(102, 115, 118, 33)
        viCorniceZV(126, 139, 118, 33)
        // Poutres nord et sud, jamais au-dessus de la volée.
        viBeamXV(102, 139, 46, 34)
        viBeamXV(102, 139, 114, 34)
        // Console ouest détaillée : tiroirs, lampe, courrier, clés,
        // vase fleuri ; appliques de part et d'autre du miroir.
        viFillV(108, 108, 7, 13, 89, 89, Mat.wood)
        viPutV(108, 11, 88, Mat.gold)
        viPutV(108, 11, 90, Mat.gold)
        viTableLampV(103, 87, 14)
        viFillV(104, 106, 15, 15, 90, 91, Mat.white)
        viFillV(105, 106, 16, 16, 90, 91, Mat.white)
        viFillV(107, 107, 15, 15, 87, 88, Mat.metal)
        viPutV(107, 15, 87, Mat.gold)
        viPlantSmallV(106, 86, 14)
        viSconceXV(84, 20, 102, 1)
        viSconceXV(94, 20, 102, 1)
        // Vestiaire est détaillé : patères, manteaux colorés,
        // chapeaux dessus, porte-parapluies au sud (hors arc de la
        // porte est z96-103).
        viFillV(134, 134, 7, 24, 88, 88, Mat.woodDark)
        viFillV(135, 137, 10, 20, 87, 87, Mat.red)
        viFillV(135, 137, 10, 19, 89, 89, Mat.blue)
        viFillV(135, 137, 25, 25, 86, 88, Mat.yellow)
        viFillV(136, 137, 26, 26, 87, 87, Mat.black)
        viFillV(135, 137, 7, 13, 92, 94, Mat.metal)
        viFillV(136, 136, 14, 22, 93, 93, Mat.woodDark)
        viFillV(135, 137, 20, 24, 92, 94, Mat.blue)
        viFillV(136, 136, 14, 20, 92, 92, Mat.black)
        // Banc d'entrée : coussin, chaussures dessous et devant,
        // sac posé dessus.
        viFillV(129, 136, 11, 11, 114, 117, Mat.fabric)
        viFillV(130, 132, 7, 8, 118, 118, Mat.black)
        viFillV(134, 136, 7, 8, 118, 118, Mat.white)
        viFillV(131, 134, 12, 15, 115, 117, Mat.red)
        viFillV(132, 133, 16, 16, 116, 116, Mat.woodDark)
        // Galerie de cadres ouest et est, horloge est, radiateur
        // nord, valises empilées au nord-ouest (hors arc z60-67).
        viPaintXV(44, 52, 18, 26, 102, Mat.blue, Mat.emerald)
        viPaintXV(70, 78, 18, 26, 102, Mat.yellow, Mat.red)
        viPaintXV(62, 70, 18, 26, 139, Mat.emerald, Mat.blue)
        viPaintXV(72, 80, 18, 26, 139, Mat.red, Mat.yellow)
        viClockXV(80, 22, 139)
        viRadiatorZV(108, 116, 42, 7, 1)
        viFillV(103, 109, 7, 11, 50, 55, Mat.red)
        viFillV(106, 106, 7, 11, 50, 55, Mat.woodDark)
        viFillV(104, 108, 12, 15, 51, 54, Mat.blue)
        viFillV(106, 106, 12, 15, 51, 54, Mat.woodDark)
        viFillV(105, 107, 16, 16, 52, 53, Mat.black)
        // Plantes d'angle renforcées, corbeille à courrier au sol
        // près de la console (hors arc de la porte ouest z96-103).
        viPlantV(103, 44, 7, true)
        viPlantV(133, 44, 7, true)
        viFillV(103, 106, 7, 10, 93, 95, Mat.wood)
        viFillV(104, 105, 11, 12, 94, 94, Mat.white)
    }

    /// Antichambre + WC x142-155 et salle du coffre x158-181,
    /// z42-82. Portes : ouest z52-59, sud x143-150, coffre
    /// x156-157 z52-59. Lingot du butin sur piédestal x168-175
    /// z57-60 : dessus et accès dégagés.
    func viVillaVault() {
        // Antichambre : runner à fleur de dalle côté est, lambris,
        // étagère au-dessus du lavabo, serviette, savon, papier.
        viRugV(151, 155, 60, 80, 6, Mat.carpet, Mat.blue, Mat.white)
        viWainsZV(142, 155, 42, 7, 15, Mat.plaster)
        viCorniceXV(42, 82, 142, 33)
        viCorniceZV(142, 155, 42, 33)
        viFillV(142, 144, 20, 20, 66, 71, Mat.wood)
        viBottlesV(143, 66, 20, 3, false)
        viFillV(143, 144, 14, 14, 67, 68, Mat.white)
        viPutV(146, 14, 70, Mat.emerald)
        viFillV(142, 142, 16, 21, 72, 73, Mat.fabric)
        viFillV(147, 147, 12, 14, 76, 77, Mat.white)
        viFillV(142, 146, 12, 12, 74, 79, Mat.woodDark)
        viPlantV(143, 44, 7, false)
        viPaintZV(147, 153, 18, 26, 42, Mat.blue, Mat.yellow)
        // Clavier et lecteur près de la porte du coffre, côté
        // antichambre, hors arc (x148-155, z52-59 gardés libres
        // au sol ; le clavier est mural, au nord de la porte).
        viFillV(155, 155, 14, 18, 48, 50, Mat.black)
        viPutV(155, 16, 49, Mat.red)
        viPutV(155, 15, 49, Mat.emerald)
        // Salle du coffre : damier métal/béton à fleur de dalle,
        // doublage mural, poutres métal, néon renforcé.
        viCheckerV(158, 181, 44, 69, 6, Mat.concrete, Mat.metal, 3)
        viFillV(158, 181, 7, 20, 44, 44, Mat.metal)
        viFillV(158, 165, 7, 20, 69, 69, Mat.metal)
        viFillV(170, 181, 7, 20, 69, 69, Mat.metal)
        viFillV(181, 181, 21, 32, 44, 69, Mat.concrete)
        viBeamXV(158, 181, 50, 33)
        viBeamXV(158, 181, 62, 33)
        viFillV(160, 174, 34, 34, 54, 55, Mat.white)
        // Coffre-fort détaillé : charnières, volant à rayons,
        // bandeau d'avertissement à fleur de dalle devant (hors
        // piédestal du lingot), caisses de documents dessus.
        viFillV(166, 167, 9, 19, 55, 55, Mat.metal)
        viFillV(179, 180, 9, 19, 55, 55, Mat.metal)
        viFillV(172, 174, 10, 10, 56, 56, Mat.gold)
        viFillV(172, 174, 16, 16, 56, 56, Mat.gold)
        viFillV(170, 170, 12, 14, 56, 56, Mat.gold)
        viFillV(176, 176, 12, 14, 56, 56, Mat.gold)
        var stripeX = 166
        while stripeX < 180 {
            viFillV(stripeX, stripeX + 1, 6, 6, 55, 56,
                    (stripeX / 2) % 2 == 0 ? Mat.yellow : Mat.black)
            stripeX += 2
        }
        viCardboardV(168, 22, 45, 6, 4, 5)
        viCardboardV(175, 22, 46, 5, 3, 4)
        viFillV(169, 172, 22, 23, 51, 53, Mat.emerald)
        // Étagères est : étiquettes, coffrets supplémentaires,
        // échelle appuyée au sud des étagères.
        viFillV(176, 176, 10, 10, 63, 63, Mat.white)
        viFillV(176, 176, 16, 16, 63, 63, Mat.white)
        viFillV(177, 179, 22, 23, 59, 62, Mat.red)
        viFillV(177, 179, 22, 23, 64, 67, Mat.blue)
        viFillV(174, 175, 7, 22, 66, 66, Mat.metal)
        viFillV(174, 175, 7, 22, 69, 69, Mat.metal)
        var rung = 9
        while rung < 22 {
            viFillV(174, 175, rung, rung, 66, 69, Mat.metal)
            rung += 3
        }
        // Sacs de billets et balance au sud, hors accès au lingot.
        viFillV(159, 162, 7, 10, 66, 69, Mat.fabric)
        viFillV(160, 161, 11, 12, 67, 68, Mat.emerald)
        viFillV(163, 166, 7, 9, 66, 69, Mat.fabric)
        viPutV(164, 10, 67, Mat.gold)
        viClockZV(160, 24, 44)
        viSconceZV(178, 24, 44, 1)
    }

    /// Chambre 1 nord-ouest x57-99, z42-82, pieds y39. Portes :
    /// est x100 z60-67, sud x76-83 z83. Bijoux du butin sur la
    /// commode nord x84-96 z42-46 (dessus y46) : rien ajouté
    /// dessus, miroir au mur seulement.
    func viVillaBedroom1() {
        viRugV(62, 90, 48, 74, 38, Mat.carpet, Mat.red, Mat.yellow)
        viWainsZV(57, 61, 42, 39, 47, Mat.plaster)
        viWainsZV(97, 99, 42, 39, 47, Mat.plaster)
        viWainsXV(42, 48, 57, 39, 47, Mat.plaster)
        viWainsXV(68, 82, 57, 39, 47, Mat.plaster)
        viWainsXV(42, 51, 99, 39, 47, Mat.plaster)
        viWainsXV(68, 82, 99, 39, 47, Mat.plaster)
        viWainsZV(57, 74, 82, 39, 47, Mat.plaster)
        viCorniceZV(57, 99, 42, 64)
        viCorniceZV(57, 99, 82, 64)
        viCorniceXV(42, 82, 57, 64)
        viCorniceXV(42, 58, 99, 64)
        viCorniceXV(68, 82, 99, 64)
        viBeamXV(57, 99, 50, 64)
        viBeamXV(57, 99, 72, 64)
        // Lit existant détaillé : plaid au pied, coussins, tête
        // capitonnée au-dessus de la tête de lit.
        viFillV(62, 75, 46, 46, 60, 63, Mat.red)
        viFillV(62, 75, 46, 46, 61, 61, Mat.white)
        viFillV(64, 67, 46, 48, 48, 50, Mat.yellow)
        viFillV(70, 73, 46, 48, 48, 50, Mat.blue)
        viFillV(62, 75, 51, 58, 42, 42, Mat.fabric)
        var tuft = 64
        while tuft < 75 {
            viPutV(tuft, 54, 42, Mat.gold)
            viPutV(tuft, 57, 42, Mat.gold)
            tuft += 3
        }
        // Tables de nuit : tiroirs, livres, réveil, verre d'eau,
        // abat-jour évasés sur les lampes existantes.
        viFillV(58, 60, 42, 42, 48, 48, Mat.woodDark)
        viPutV(59, 43, 48, Mat.gold)
        viFillV(77, 80, 42, 42, 48, 48, Mat.woodDark)
        viPutV(78, 43, 48, Mat.gold)
        viBooksStackV(58, 47, 44, 2)
        viFillV(77, 78, 45, 46, 47, 48, Mat.black)
        viPutV(77, 46, 48, Mat.red)
        viFillV(57, 60, 49, 49, 44, 47, Mat.white)
        viFillV(77, 80, 49, 49, 44, 47, Mat.white)
        viSconceZV(59, 52, 42, 1)
        viSconceZV(76, 52, 42, 1)
        // Commode : poignées, miroir mural, tabouret devant
        // (hors arc de la porte est).
        var dx = 86
        while dx < 96 {
            viFillV(dx, dx, 39, 45, 46, 46, Mat.woodDark)
            viPutV(dx + 1, 43, 46, Mat.gold)
            dx += 4
        }
        viPaintZV(89, 96, 52, 62, 42, Mat.glass, Mat.white)
        viFillV(88, 92, 39, 42, 48, 50, Mat.wood)
        viFillV(88, 92, 43, 43, 48, 50, Mat.fabric)
        // Armoire sud-est détaillée, cartons dessus.
        var wx = 87
        while wx < 98 {
            viFillV(wx, wx, 39, 60, 78, 78, Mat.woodDark)
            viPutV(wx - 1, 50, 78, Mat.gold)
            wx += 5
        }
        viFillV(85, 88, 42, 58, 78, 78, Mat.glass)
        viCardboardV(86, 62, 78, 5, 3, 3)
        viCardboardV(92, 62, 78, 5, 3, 3)
        // Coin lecture : coussin, livres et mug sur la table,
        // lampadaire ouest. Coiffeuse : flacons, miroir mural.
        viFillV(61, 63, 44, 44, 73, 75, Mat.red)
        viBooksStackV(69, 73, 45, 3)
        viMugV(72, 75, 45, Mat.blue)
        viFloorLampV(57, 69, 39)
        viBottlesV(58, 56, 45, 3, false)
        viPaintXV(57, 59, 48, 56, 57, Mat.glass, Mat.white)
        // Rideaux nord et ouest, cadres est et sud, corbeille à
        // linge au sud-est (hors arcs), plante renforcée.
        viCurtainZV(66, 88, 46, 62, 42, Mat.fabric)
        viCurtainXV(50, 66, 46, 62, 57, Mat.fabric)
        viPaintXV(43, 51, 50, 58, 99, Mat.blue, Mat.yellow)
        viPaintZV(60, 70, 50, 58, 82, Mat.emerald, Mat.red)
        viFillV(92, 95, 39, 43, 72, 75, Mat.wood)
        viFillV(93, 94, 44, 44, 73, 74, Mat.fabric)
        viPlantV(92, 68, 39, false)
        viRadiatorXV(70, 78, 57, 39, 1)
    }

    /// Chambre 2 sud-ouest x57-99, z85-118, pieds y39. Portes :
    /// est x100 z96-103, nord x76-83 z83. Arcs gardés libres.
    func viVillaBedroom2() {
        viRugV(62, 90, 106, 112, 38, Mat.carpet, Mat.blue, Mat.yellow)
        viFillV(72, 73, 38, 38, 88, 104, Mat.red)
        viWainsXV(85, 118, 57, 39, 47, Mat.plaster)
        viWainsXV(85, 94, 99, 39, 47, Mat.plaster)
        viWainsXV(112, 118, 99, 39, 47, Mat.plaster)
        viWainsZV(57, 63, 118, 39, 47, Mat.plaster)
        viWainsZV(87, 99, 118, 39, 47, Mat.plaster)
        viWainsZV(57, 74, 85, 39, 47, Mat.plaster)
        viCorniceXV(85, 118, 57, 64)
        viCorniceXV(85, 94, 99, 64)
        viCorniceXV(104, 118, 99, 64)
        viCorniceZV(57, 99, 118, 64)
        viCorniceZV(57, 74, 85, 64)
        viCorniceZV(84, 99, 85, 64)
        viBeamXV(57, 99, 92, 64)
        viBeamXV(57, 99, 108, 64)
        // Lits existants détaillés : plaids, coussins, peluche.
        viFillV(58, 71, 46, 46, 100, 103, Mat.yellow)
        viFillV(74, 87, 46, 46, 100, 103, Mat.emerald)
        viFillV(60, 63, 46, 48, 90, 92, Mat.red)
        viFillV(76, 79, 46, 48, 90, 92, Mat.blue)
        viFillV(64, 66, 47, 49, 96, 98, Mat.terracotta)
        viFillV(64, 66, 50, 51, 96, 98, Mat.terracotta)
        viPutV(64, 52, 96, Mat.terracotta)
        viPutV(66, 52, 98, Mat.terracotta)
        viPutV(65, 50, 98, Mat.black)
        // Table de nuit nord-est : tiroir, livre, réveil, abat-jour.
        viFillV(88, 92, 42, 42, 88, 88, Mat.woodDark)
        viPutV(90, 43, 88, Mat.gold)
        viBooksStackV(88, 86, 44, 2)
        viFillV(91, 92, 45, 46, 87, 88, Mat.black)
        viFillV(88, 91, 49, 49, 84, 87, Mat.white)
        // Bureau d'enfant : portable, lampe, pot à crayons, mug,
        // étagère murale sud avec livres et jouets.
        viFillV(90, 94, 46, 46, 112, 115, Mat.black)
        viFillV(90, 94, 47, 51, 115, 115, Mat.blue)
        viTableLampV(94, 110, 45)
        viFillV(84, 85, 46, 48, 115, 116, Mat.red)
        viPutV(84, 49, 115, Mat.yellow)
        viPutV(85, 49, 116, Mat.blue)
        viMugV(88, 110, 45, Mat.yellow)
        viFillV(88, 96, 52, 52, 117, 118, Mat.wood)
        viBooksStackV(89, 117, 52, 3)
        viFillV(93, 95, 53, 55, 117, 118, Mat.red)
        viPutV(94, 56, 117, Mat.black)
        // Bazar d'enfant au sol, contre le coffre à jouets :
        // cubes colorés, ballon, petit train. Hors circulation
        // centrale et hors arcs.
        viFillV(61, 62, 39, 40, 109, 110, Mat.red)
        viFillV(63, 64, 39, 40, 109, 110, Mat.blue)
        viFillV(62, 63, 41, 42, 109, 110, Mat.yellow)
        viFillV(66, 68, 39, 41, 108, 110, Mat.emerald)
        viFillV(67, 67, 42, 42, 109, 109, Mat.white)
        viFillV(70, 74, 39, 40, 110, 111, Mat.red)
        viFillV(71, 72, 41, 42, 110, 111, Mat.black)
        viFillV(75, 77, 39, 40, 110, 111, Mat.blue)
        viPutV(70, 39, 112, Mat.black)
        viPutV(74, 39, 112, Mat.black)
        // Armoire sud détaillée, cartons dessus, bibliothèque est
        // coiffée d'une plante et de boîtes.
        var wx = 61
        while wx < 74 {
            viFillV(wx, wx, 39, 60, 114, 114, Mat.woodDark)
            viPutV(wx - 1, 50, 114, Mat.gold)
            wx += 5
        }
        viCardboardV(60, 62, 114, 5, 3, 3)
        viCardboardV(67, 62, 114, 5, 3, 3)
        viPlantSmallV(97, 108, 60)
        viCrateV(97, 61, 113, 3)
        // Cadres, rideaux ouest, cantonnière sud, lampadaire
        // nord-est (hors arc de la porte est), radiateur ouest.
        viPaintXV(90, 100, 50, 58, 57, Mat.yellow, Mat.blue)
        viPaintZV(60, 70, 52, 60, 85, Mat.blue, Mat.red)
        viPaintXV(86, 92, 50, 58, 99, Mat.red, Mat.emerald)
        viCurtainXV(94, 110, 46, 62, 57, Mat.blue)
        viFillV(66, 86, 62, 63, 118, 118, Mat.fabric)
        viFillV(66, 69, 52, 52, 118, 118, Mat.gold)
        viFillV(83, 86, 52, 52, 118, 118, Mat.gold)
        viFloorLampV(94, 86, 39)
        viRadiatorXV(112, 117, 57, 39, 1)
        viClockZV(90, 54, 118)
    }

    /// Salle de bain nord-est x142-183, z42-82, pieds y39.
    /// Portes : ouest x140 z52-59, sud x143-150 z83. Arcs libres.
    func viVillaBathroom() {
        // Carrelage damier à fleur de dalle, tapis de bain à motif.
        viCheckerV(142, 183, 42, 82, 38, Mat.marble, Mat.poolTile, 3)
        viRugV(160, 170, 52, 68, 38, Mat.fabric, Mat.blue, Mat.white)
        // Soubassement carrelé, corniches, poutres.
        viWainsXV(60, 82, 142, 39, 47, Mat.poolTile)
        viWainsZV(151, 183, 82, 39, 47, Mat.poolTile)
        viWainsXV(73, 82, 183, 39, 47, Mat.poolTile)
        viWainsZV(171, 183, 42, 39, 47, Mat.poolTile)
        viCorniceXV(42, 82, 142, 64)
        viCorniceXV(42, 82, 183, 64)
        viCorniceZV(142, 183, 42, 64)
        viCorniceZV(151, 183, 82, 64)
        viBeamXV(142, 183, 56, 64)
        viBeamXV(142, 183, 70, 64)
        // Baignoire détaillée : rebord, robinetterie, flacons,
        // serviette drapée, canard, bougies.
        viFillV(172, 182, 46, 46, 46, 72, Mat.white)
        viFillV(174, 180, 46, 46, 48, 70, Mat.water)
        viFillV(176, 178, 47, 50, 46, 46, Mat.metal)
        viFillV(176, 178, 50, 50, 47, 48, Mat.metal)
        viBottlesV(180, 48, 46, 3, false)
        viFillV(171, 172, 40, 47, 56, 60, Mat.fabric)
        viFillV(171, 171, 40, 44, 57, 59, Mat.blue)
        viFillV(176, 177, 46, 47, 58, 59, Mat.yellow)
        viPutV(177, 48, 58, Mat.red)
        viFillV(173, 173, 47, 49, 70, 70, Mat.white)
        viPutV(173, 50, 70, Mat.yellow)
        viFillV(181, 181, 47, 49, 70, 70, Mat.white)
        viPutV(181, 50, 70, Mat.yellow)
        // Double vasque détaillée : robinets, savon, gobelets,
        // plateau parfums, tiroirs, appliques des miroirs.
        viFillV(159, 160, 47, 49, 42, 43, Mat.metal)
        viFillV(165, 166, 47, 49, 42, 43, Mat.metal)
        viPutV(162, 47, 44, Mat.emerald)
        viFillV(157, 158, 47, 48, 45, 46, Mat.blue)
        viPutV(157, 49, 45, Mat.red)
        viPutV(158, 49, 46, Mat.yellow)
        viFillV(168, 170, 47, 47, 44, 46, Mat.woodDark)
        viBottlesV(168, 44, 47, 2, true)
        var vx = 158
        while vx < 170 {
            viFillV(vx, vx, 39, 45, 47, 47, Mat.woodDark)
            viPutV(vx + 1, 43, 47, Mat.gold)
            vx += 4
        }
        viSconceZV(155, 52, 42, 1)
        viSconceZV(171, 52, 42, 1)
        // Douche : étagère à flacons, serviette sur la paroi,
        // tapis antidérapant à fleur de dalle.
        viFillV(143, 145, 48, 48, 48, 49, Mat.metal)
        viBottlesV(143, 48, 48, 2, true)
        viFillV(154, 154, 48, 56, 44, 47, Mat.fabric)
        viFillV(143, 152, 38, 38, 43, 49, Mat.poolTile)
        // WC et bidet : abattant, papier, brosse, serviette.
        viFillV(176, 181, 44, 44, 76, 79, Mat.white)
        viFillV(174, 175, 44, 46, 78, 79, Mat.white)
        viFillV(173, 173, 39, 44, 80, 81, Mat.metal)
        viPutV(173, 45, 80, Mat.blue)
        viFillV(166, 171, 44, 44, 76, 79, Mat.white)
        viFillV(172, 172, 44, 48, 77, 79, Mat.fabric)
        // Sèche-serviettes sud, panier à linge, tabouret à
        // serviettes pliées, plante suspendue au coin nord-est
        // (chaîne au plafond), cadres, rideaux de la fenêtre est.
        viFillV(168, 174, 42, 52, 81, 82, Mat.metal)
        viFillV(169, 173, 44, 50, 81, 81, Mat.white)
        viFillV(156, 160, 39, 43, 74, 78, Mat.wood)
        viFillV(157, 159, 44, 44, 75, 77, Mat.fabric)
        viFillV(160, 164, 39, 42, 50, 53, Mat.wood)
        viFillV(160, 164, 43, 43, 50, 53, Mat.white)
        viFillV(161, 163, 44, 45, 51, 52, Mat.blue)
        viFillV(179, 179, 60, 66, 44, 44, Mat.metal)
        viFillV(178, 180, 57, 59, 43, 45, Mat.terracotta)
        viPlantSmallV(178, 43, 59)
        viPaintXV(74, 80, 52, 60, 183, Mat.blue, Mat.emerald)
        viPaintXV(62, 72, 52, 60, 142, Mat.emerald, Mat.yellow)
        viCurtainXV(52, 68, 49, 62, 183, Mat.white)
        viPlantV(144, 76, 39, false)
        viClockXV(76, 54, 142)
    }

    /// Bureau sud-est x142-183, z85-118, pieds y39. Portes :
    /// ouest x140 z96-103, nord x143-150 z83, porte-fenêtre sud
    /// x158-165. Tableau du butin au bout du bureau x180-182
    /// z114-115 : dessus du bureau dégagé à l'est.
    func viVillaOffice() {
        viRugV(146, 176, 90, 112, 38, Mat.carpet, Mat.blue, Mat.gold)
        viWainsXV(85, 94, 142, 39, 47, Mat.plaster)
        viWainsXV(112, 118, 142, 39, 47, Mat.plaster)
        viWainsZV(142, 156, 118, 39, 47, Mat.plaster)
        viWainsZV(174, 183, 118, 39, 47, Mat.plaster)
        viWainsXV(85, 118, 183, 39, 47, Mat.plaster)
        viCorniceXV(85, 118, 142, 64)
        viCorniceXV(85, 118, 183, 64)
        viCorniceZV(142, 183, 118, 64)
        viCorniceZV(142, 183, 85, 64)
        viBeamXV(142, 183, 94, 64)
        viBeamXV(142, 183, 108, 64)
        // Bureau détaillé : clavier, souris, papiers, mug, lampe
        // articulée à l'ouest, tiroirs. Écran existant x170-174.
        viFillV(170, 174, 46, 46, 109, 110, Mat.black)
        viFillV(171, 173, 46, 46, 109, 109, Mat.white)
        viPutV(176, 46, 110, Mat.black)
        viFillV(168, 169, 46, 46, 109, 111, Mat.white)
        viMugV(168, 113, 45, Mat.red)
        viFillV(168, 168, 46, 52, 114, 114, Mat.metal)
        viFillV(168, 170, 53, 54, 112, 114, Mat.yellow)
        var dx = 170
        while dx < 182 {
            viFillV(dx, dx, 39, 44, 108, 108, Mat.woodDark)
            viPutV(dx + 1, 42, 108, Mat.gold)
            dx += 4
        }
        // Fauteuil de bureau : accoudoirs, appuie-tête, roulettes.
        viFillV(172, 172, 46, 47, 102, 105, Mat.black)
        viFillV(178, 178, 46, 47, 102, 105, Mat.black)
        viFillV(174, 176, 51, 52, 106, 106, Mat.black)
        viPutV(173, 39, 102, Mat.metal)
        viPutV(177, 39, 102, Mat.metal)
        viPutV(173, 39, 106, Mat.metal)
        viPutV(177, 39, 106, Mat.metal)
        // Canapé et table basse détaillés : coussins, plaid,
        // livres, mug, portable fermé.
        viFillV(149, 152, 45, 48, 93, 95, Mat.red)
        viFillV(159, 162, 45, 48, 93, 95, Mat.yellow)
        viFillV(146, 148, 45, 45, 92, 99, Mat.blue)
        viBooksStackV(151, 103, 44, 3)
        viMugV(156, 105, 44, Mat.blue)
        viFillV(157, 160, 45, 45, 103, 106, Mat.metal)
        viPutV(158, 46, 104, Mat.white)
        // Bibliothèques nord : objets sur le dessus, échelle
        // appuyée devant (hors arc de la porte nord x143-150).
        viCardboardV(154, 61, 85, 5, 3, 3)
        viPlantSmallV(162, 85, 60)
        viFillV(170, 173, 61, 63, 85, 87, Mat.blue)
        viPutV(171, 64, 86, Mat.emerald)
        viCardboardV(176, 61, 85, 5, 3, 3)
        viFillV(160, 160, 39, 58, 88, 88, Mat.wood)
        viFillV(163, 163, 39, 58, 88, 88, Mat.wood)
        var rung = 42
        while rung < 58 {
            viFillV(160, 163, rung, rung, 88, 88, Mat.woodDark)
            rung += 3
        }
        // Classeur et imprimante à l'est, cartons au sud-ouest
        // (hors arc de la porte-fenêtre), lampadaire est.
        viFillV(180, 182, 39, 52, 104, 107, Mat.metal)
        var fy = 42
        while fy < 52 {
            viFillV(180, 180, fy, fy, 104, 107, Mat.woodDark)
            viPutV(180, fy + 1, 105, Mat.black)
            fy += 3
        }
        viFillV(179, 182, 53, 56, 104, 107, Mat.white)
        viFillV(180, 181, 57, 57, 105, 106, Mat.white)
        viPutV(179, 55, 104, Mat.red)
        viCardboardV(146, 39, 113, 6, 5, 5)
        viCardboardV(147, 44, 114, 5, 4, 4)
        viCrateV(153, 39, 114, 4)
        viFloorLampV(179, 100, 39)
        // Tableau blanc ouest, panneau de liège sud, horloge est,
        // tringle et panneau de rideau ouest de la porte-fenêtre
        // (le battant ouvert occupe l'est, x167-174).
        viPaintXV(86, 94, 48, 60, 142, Mat.white, Mat.blue)
        viFillV(142, 142, 52, 52, 88, 92, Mat.red)
        viFillV(142, 142, 56, 56, 87, 90, Mat.emerald)
        viPaintZV(146, 156, 48, 58, 118, Mat.wood, Mat.yellow)
        viPutV(148, 54, 118, Mat.red)
        viPutV(151, 51, 118, Mat.blue)
        viPutV(154, 55, 118, Mat.white)
        viClockXV(110, 52, 183)
        viFillV(155, 167, 62, 62, 117, 117, Mat.metal)
        viFillV(155, 157, 39, 61, 117, 117, Mat.fabric)
        viFillV(155, 157, 48, 48, 117, 117, Mat.gold)
        viPlantV(142, 114, 39, false)
        viRadiatorXV(112, 117, 142, 39, 1)
    }

    /// Palier et couloir de l'étage x102-139, z42-118, pieds y39,
    /// trémie d'escalier x117-126 z64-114. Portes ouest z60-67 et
    /// z96-103, est z52-59 et z96-103 : arcs gardés libres.
    func viVillaLanding() {
        viRugV(104, 115, 44, 117, 38, Mat.carpet, Mat.red, Mat.gold)
        viRugV(128, 138, 44, 117, 38, Mat.carpet, Mat.red, Mat.gold)
        viWainsXV(42, 58, 102, 39, 47, Mat.plaster)
        viWainsXV(68, 94, 102, 39, 47, Mat.plaster)
        viWainsXV(112, 118, 102, 39, 47, Mat.plaster)
        viWainsXV(60, 94, 139, 39, 47, Mat.plaster)
        viWainsXV(104, 118, 139, 39, 47, Mat.plaster)
        viWainsZV(102, 139, 42, 39, 47, Mat.plaster)
        viWainsZV(102, 139, 118, 39, 47, Mat.plaster)
        viCorniceXV(42, 118, 102, 64)
        viCorniceXV(42, 118, 139, 64)
        viCorniceZV(102, 139, 42, 64)
        viCorniceZV(102, 139, 118, 64)
        viBeamXV(102, 139, 48, 64)
        viBeamXV(102, 139, 114, 64)
        // Console ouest existante détaillée, appliques, cadres.
        viFillV(107, 107, 39, 45, 73, 73, Mat.wood)
        viPutV(107, 43, 72, Mat.gold)
        viTableLampV(103, 71, 45)
        viBooksStackV(104, 74, 45, 2)
        viSconceXV(68, 52, 102, 1)
        viSconceXV(80, 52, 102, 1)
        viPaintXV(44, 52, 50, 58, 102, Mat.red, Mat.blue)
        viPaintXV(62, 70, 50, 58, 139, Mat.blue, Mat.yellow)
        viPaintXV(72, 80, 50, 58, 139, Mat.yellow, Mat.emerald)
        viClockXV(84, 54, 139)
        // Banc de palier nord-ouest, bibliothèque nord-est
        // (hors arc de la porte est z52-59), radiateur sud.
        viFillV(103, 110, 39, 42, 46, 49, Mat.wood)
        viFillV(103, 110, 43, 43, 46, 49, Mat.fabric)
        viFillV(104, 106, 44, 46, 47, 49, Mat.red)
        viBooksStackV(107, 47, 43, 2)
        viShelfZV(130, 138, 42, 39, 20, 3, 1)
        viPlantSmallV(132, 42, 58)
        viRadiatorZV(104, 112, 118, 39, -1)
        viPlantV(103, 112, 39, false)
        viPlantV(133, 112, 39, false)
        // Valise et carton au sud-est, hors arc z96-103.
        viFillV(130, 136, 39, 43, 106, 110, Mat.blue)
        viFillV(133, 133, 39, 43, 106, 110, Mat.woodDark)
        viCardboardV(131, 44, 107, 5, 3, 3)
    }

    /// Garage attenant x18-54, z82-120 (local). Ouverture sud
    /// x24-48, porte cuisine est x53-56 z96-103. Couloir est
    /// x48-52 z97-118 et arc de la porte cuisine gardés libres ;
    /// montre du butin sur l'établi x48-52 z86-96 (dessus y13,
    /// côté sud z93-96 dégagé).
    func viGarage() {
        // Marquages au sol à fleur de dalle : place de parking,
        // cheminement est rayé, taches d'huile sous la voiture.
        viFillV(22, 22, 6, 6, 84, 116, Mat.white)
        viFillV(50, 50, 6, 6, 84, 95, Mat.white)
        viFillV(22, 50, 6, 6, 84, 84, Mat.white)
        var stripeZ = 104
        while stripeZ < 118 {
            viFillV(48, 52, 6, 6, stripeZ, stripeZ + 1, Mat.yellow)
            stripeZ += 4
        }
        viFillV(30, 38, 6, 6, 94, 100, Mat.black)
        viFillV(32, 40, 6, 6, 104, 110, Mat.black)
        // Établi détaillé : tiroirs, étau au nord, lampe, bacs à
        // vis, panneau à outils au mur est au-dessus du plateau.
        var dz = 87
        while dz < 96 {
            viFillV(48, 48, 7, 12, dz, dz, Mat.woodDark)
            viPutV(48, 11, dz + 1, Mat.metal)
            dz += 3
        }
        viFillV(48, 50, 14, 17, 86, 88, Mat.metal)
        viFillV(49, 49, 18, 18, 86, 88, Mat.black)
        viFillV(51, 52, 14, 20, 89, 90, Mat.metal)
        viFillV(50, 52, 21, 22, 88, 91, Mat.yellow)
        viFillV(50, 51, 14, 15, 91, 92, Mat.red)
        viFillV(50, 51, 14, 15, 92, 92, Mat.blue)
        viFillV(52, 52, 16, 27, 86, 95, Mat.woodDark)
        var toolZ = 87
        while toolZ < 95 {
            viFillV(51, 51, 18, 24, toolZ, toolZ, Mat.metal)
            viPutV(51, 25, toolZ, Mat.red)
            viPutV(51, 17, toolZ, Mat.yellow)
            toolZ += 2
        }
        viFillV(51, 51, 20, 20, 86, 95, Mat.wood)
        // Étagères nord : étiquettes, pots de peinture et cartons
        // sur le dessus.
        viFillV(24, 26, 25, 27, 84, 86, Mat.metal)
        viPutV(25, 28, 85, Mat.red)
        viFillV(28, 30, 25, 27, 84, 86, Mat.metal)
        viPutV(29, 28, 85, Mat.blue)
        viCardboardV(33, 25, 84, 6, 4, 3)
        viCardboardV(40, 25, 84, 5, 3, 3)
        viFillV(23, 43, 14, 14, 86, 86, Mat.white)
        // Rangement mural ouest : placards hauts et étagères,
        // hors fenêtre ouest z92-104.
        viFillV(20, 22, 19, 27, 105, 111, Mat.wood)
        viFillV(22, 22, 19, 27, 108, 108, Mat.woodDark)
        viPutV(22, 23, 107, Mat.gold)
        viPutV(22, 23, 109, Mat.gold)
        viFillV(20, 22, 20, 20, 112, 118, Mat.wood)
        viCardboardV(20, 21, 112, 3, 4, 3)
        viCrateV(20, 21, 116, 3)
        viFillV(20, 22, 20, 20, 85, 91, Mat.wood)
        viBottlesV(20, 86, 20, 3, false)
        // Vélo existant détaillé contre le mur ouest : roues,
        // cadre, selle, guidon. Nettoyeur haute pression et
        // tuyau enroulé entre vélo et pneus.
        viFillV(22, 22, 7, 13, 90, 90, Mat.black)
        viFillV(22, 22, 7, 13, 95, 95, Mat.black)
        viFillV(22, 22, 13, 13, 90, 95, Mat.black)
        viFillV(22, 22, 7, 7, 90, 95, Mat.black)
        viPutV(22, 10, 90, Mat.metal)
        viPutV(22, 10, 95, Mat.metal)
        viFillV(22, 22, 14, 14, 91, 94, Mat.blue)
        viFillV(21, 23, 15, 15, 90, 91, Mat.black)
        viFillV(21, 23, 15, 15, 94, 95, Mat.metal)
        viFillV(20, 22, 7, 12, 96, 99, Mat.yellow)
        viFillV(20, 22, 13, 13, 96, 99, Mat.black)
        viFillV(20, 20, 15, 20, 97, 98, Mat.black)
        viPutV(21, 21, 97, Mat.metal)
        // Pneus : troisième pneu sur la pile, pneu appuyé au mur.
        viFillV(20, 25, 13, 15, 100, 105, Mat.black)
        viFillV(22, 23, 13, 15, 102, 103, Mat.metal)
        viFillV(20, 21, 7, 13, 106, 111, Mat.black)
        viFillV(20, 21, 9, 11, 108, 109, Mat.metal)
        // Poutres et suspensions, palan au-dessus de la voiture,
        // horloge nord, poster ouest, congélateur détaillé.
        viBeamXV(18, 54, 92, 32)
        viBeamXV(18, 54, 106, 32)
        viFillV(34, 36, 25, 31, 100, 102, Mat.metal)
        viFillV(34, 36, 24, 24, 100, 102, Mat.black)
        viPutV(35, 23, 101, Mat.gold)
        viClockZV(46, 24, 84)
        viPaintXV(112, 118, 18, 26, 20, Mat.red, Mat.blue)
        viFillV(48, 52, 18, 18, 84, 85, Mat.metal)
        viPutV(50, 12, 85, Mat.red)
        viFillV(20, 24, 26, 26, 84, 88, Mat.metal)
        // Cric et caisse à outils au sud-ouest, hors couloir est
        // et hors ouverture sud centrale.
        viFillV(20, 23, 7, 9, 118, 119, Mat.red)
        viFillV(21, 22, 10, 11, 118, 118, Mat.metal)
    }

    // MARK: - Aile est (coordonnées monde)

    /// Aile est x332-398, z96-178. Rez-de-chaussée : gym ouest
    /// x334-363, bibliothèque est x366-396, cloison x364-365
    /// porte z132-140, escalier nord z100-109, galerie ouest
    /// z166-174, porte sud bibliothèque x378-386. Étage : sauna
    /// et bain ouest, chambre est. Statue du butin sur piédestal
    /// x368-374 z106-112 : dessus et accès dégagés.
    func viEastWing() {
        // ---------- Gym ----------
        // Sol caoutchouc à fleur de dalle, lignes de terrain.
        viChecker(334, 363, 114, 176, 6, Mat.black, Mat.fabric, 6)
        fill(336, 360, 6, 6, 118, 140, Mat.fabric)
        fill(338, 358, 6, 6, 120, 120, Mat.white)
        fill(338, 358, 6, 6, 138, 138, Mat.white)
        viWainsX(114, 176, 334, 7, 14, Mat.plaster)
        viWainsZ(334, 363, 176, 7, 14, Mat.plaster)
        viWainsX(114, 130, 363, 7, 14, Mat.plaster)
        viWainsX(142, 176, 363, 7, 14, Mat.plaster)
        viCorniceX(114, 176, 334, 33)
        viCorniceZ(334, 363, 176, 33)
        viBeamX(334, 363, 124, 34)
        viBeamX(334, 363, 144, 34)
        viBeamX(334, 363, 164, 34)
        // Rack à haltères le long du mur sud, à l'est de l'arc de
        // la galerie (x334-342, z166-174 gardés libres).
        fill(344, 362, 7, 8, 171, 175, Mat.metal)
        fill(344, 362, 12, 12, 172, 174, Mat.metal)
        fill(344, 345, 7, 12, 171, 175, Mat.metal)
        fill(361, 362, 7, 12, 171, 175, Mat.metal)
        var dumbX = 346
        while dumbX < 360 {
            fill(dumbX, dumbX + 1, 9, 11, 172, 174, Mat.black)
            fill(dumbX, dumbX + 1, 13, 14, 172, 173, Mat.black)
            putRaw(dumbX, 10, 175, Mat.metal)
            dumbX += 4
        }
        // Kettlebells au nord-ouest, disques sur support ouest,
        // cage à squat au nord-est du gym (sud du garde-corps).
        var kbZ = 114
        while kbZ < 122 {
            fill(334, 337, 7, 10, kbZ, kbZ + 2, Mat.black)
            fill(335, 336, 11, 12, kbZ, kbZ + 2, Mat.metal)
            kbZ += 4
        }
        fill(334, 336, 7, 18, 134, 135, Mat.metal)
        var plateY = 8
        while plateY < 18 {
            fill(334, 335, plateY, plateY + 1, 137, 143, Mat.black)
            plateY += 4
        }
        fill(352, 353, 7, 26, 114, 115, Mat.metal)
        fill(352, 353, 7, 26, 121, 122, Mat.metal)
        fill(361, 362, 7, 26, 114, 115, Mat.metal)
        fill(361, 362, 7, 26, 121, 122, Mat.metal)
        fill(352, 362, 26, 26, 114, 115, Mat.metal)
        fill(352, 362, 26, 26, 121, 122, Mat.metal)
        fill(349, 362, 20, 20, 117, 118, Mat.metal)
        fill(349, 350, 17, 23, 116, 119, Mat.black)
        fill(361, 362, 17, 23, 116, 119, Mat.black)
        // Rameur au centre-ouest, sac de frappe suspendu au sud
        // du banc de musculation, tapis de yoga roulés à l'est.
        fill(336, 350, 7, 8, 136, 138, Mat.metal)
        fill(336, 339, 7, 13, 134, 140, Mat.black)
        fill(342, 345, 9, 10, 135, 139, Mat.fabric)
        fill(348, 350, 9, 9, 135, 139, Mat.wood)
        fill(357, 357, 29, 36, 155, 155, Mat.metal)
        fill(355, 359, 14, 28, 153, 157, Mat.red)
        fill(355, 359, 20, 22, 153, 157, Mat.black)
        fill(355, 359, 27, 28, 153, 157, Mat.black)
        var matX = 359
        while matX <= 362 {
            fill(matX, matX, 7, 20, 160, 161,
                 matX % 2 == 0 ? Mat.blue : Mat.emerald)
            matX += 1
        }
        fill(359, 362, 7, 9, 163, 165, Mat.fabric)
        // Miroir sur la cloison, TV sud au-dessus du rack,
        // horloge et posters ouest, sac de sport et chaussures.
        fill(363, 363, 15, 28, 118, 130, Mat.glass)
        fill(363, 363, 14, 14, 118, 130, Mat.woodDark)
        fill(363, 363, 29, 29, 118, 130, Mat.woodDark)
        viTVZ(344, 356, 19, 28, 176, -1)
        viClockX(142, 22, 334)
        viPaintX(152, 164, 16, 27, 334, Mat.red, Mat.yellow)
        fill(344, 349, 7, 11, 152, 155, Mat.fabric)
        fill(345, 348, 12, 12, 153, 154, Mat.red)
        fill(351, 353, 7, 8, 153, 155, Mat.white)
        fill(351, 353, 7, 8, 157, 159, Mat.blue)
        // Tapis de course et banc existants détaillés : console,
        // serviette, gourdes, disques du banc.
        fill(334, 340, 17, 19, 146, 147, Mat.black)
        fill(335, 339, 18, 18, 146, 146, Mat.blue)
        viMug(355, 149, 14, Mat.blue)
        fill(358, 361, 15, 15, 149, 151, Mat.white)
        fill(352, 353, 11, 16, 148, 152, Mat.black)
        fill(362, 363, 11, 16, 148, 152, Mat.black)
        viPlant(358, 166, 7, false)

        // ---------- Bibliothèque ----------
        viRug(370, 392, 122, 158, 6, Mat.carpet, Mat.red, Mat.gold)
        viWainsZ(366, 396, 98, 7, 14, Mat.plaster)
        viWainsZ(366, 368, 176, 7, 14, Mat.plaster)
        viWainsZ(388, 396, 176, 7, 14, Mat.plaster)
        viWainsX(98, 118, 396, 7, 14, Mat.plaster)
        viWainsX(154, 176, 396, 7, 14, Mat.plaster)
        viCorniceZ(366, 396, 98, 33)
        viCorniceZ(366, 396, 176, 33)
        viCorniceX(98, 176, 396, 33)
        viBeamX(366, 396, 124, 34)
        viBeamX(366, 396, 144, 34)
        viBeamX(366, 396, 164, 34)
        // Bibliothèques pleines sur la cloison ouest, de part et
        // d'autre de la porte z132-140 (arcs libres), et au sud
        // à l'ouest de la porte sud.
        viShelfX(114, 130, 366, 7, 24, 3, 1)
        // Bibliothèque est existante coiffée, échelle appuyée.
        viCardboard(394, 29, 128, 3, 4, 6)
        viPlantSmall(394, 142, 28)
        fill(390, 390, 7, 27, 132, 132, Mat.wood)
        fill(390, 390, 7, 27, 136, 136, Mat.wood)
        var rung = 10
        while rung < 27 {
            fill(390, 390, rung, rung, 132, 136, Mat.woodDark)
            rung += 3
        }
        // Fauteuil de lecture nord-ouest, globe, pouf, table
        // d'appoint ouest du canapé, lampadaire est du canapé
        // (hors arc de la porte sud x378-386, z168-176).
        viArmchair(370, 117, 7, 0, Mat.fabric, Mat.red)
        fill(386, 390, 7, 12, 120, 124, Mat.woodDark)
        sphere(388, 17, 122, 4, Mat.blue)
        putRaw(386, 18, 120, Mat.emerald)
        putRaw(390, 15, 124, Mat.emerald)
        fill(388, 392, 7, 10, 154, 157, Mat.fabric)
        fill(389, 391, 11, 11, 155, 156, Mat.yellow)
        viTable(376, 380, 126, 130, 7, 12, Mat.wood)
        viBooksStack(377, 127, 12, 3)
        viMug(378, 129, 12, Mat.red)
        viFloorLamp(392, 162, 7)
        // Canapé et table existants détaillés : coussins, plaid,
        // échiquier, théière, livres.
        fill(377, 380, 12, 15, 161, 163, Mat.red)
        fill(384, 387, 12, 15, 161, 163, Mat.blue)
        fill(374, 376, 12, 12, 160, 168, Mat.yellow)
        viChecker(379, 386, 147, 152, 13, Mat.white, Mat.black, 1)
        fill(380, 380, 14, 15, 148, 148, Mat.white)
        fill(385, 385, 14, 15, 151, 151, Mat.black)
        viBooksStack(378, 146, 13, 2)
        viMug(384, 146, 13, Mat.emerald)
        // Rideaux sud et nord (centre ouvert, porte sud libre),
        // appliques, horloge, plante renforcée.
        // Panneaux seuls au sud : pas de cantonnière au-dessus
        // de la porte x378-386, arc et hauteur libres.
        fill(370, 370, 30, 30, 176, 176, Mat.metal)
        fill(392, 392, 30, 30, 176, 176, Mat.metal)
        fill(366, 368, 15, 29, 176, 176, Mat.fabric)
        fill(387, 390, 15, 29, 176, 176, Mat.fabric)
        fill(367, 367, 15, 29, 176, 176, Mat.woodDark)
        fill(388, 388, 15, 29, 176, 176, Mat.woodDark)
        fill(366, 368, 19, 19, 176, 176, Mat.gold)
        fill(387, 390, 19, 19, 176, 176, Mat.gold)
        viCurtainZ(372, 390, 15, 29, 98, Mat.fabric)
        viSconceX(116, 20, 396, -1)
        viSconceX(160, 20, 396, -1)
        viClockZ(388, 22, 98)
        viPlant(390, 116, 7, false)

        // ---------- Étage : sauna et bain ouest ----------
        viChecker(334, 363, 148, 176, 38, Mat.marble, Mat.poolTile, 4)
        viRug(356, 362, 148, 166, 38, Mat.fabric, Mat.blue, Mat.white)
        viWainsZ(334, 363, 176, 39, 47, Mat.poolTile)
        viWainsX(148, 176, 334, 39, 47, Mat.poolTile)
        viCorniceZ(334, 363, 176, 64)
        viCorniceX(114, 176, 334, 64)
        viBeamX(334, 363, 124, 64)
        viBeamX(334, 363, 144, 64)
        viBeamX(334, 363, 164, 64)
        // Sauna : banquette basse sud, dossiers à lattes, poêle
        // et pierres, seau et louche, thermomètre.
        fill(339, 351, 39, 43, 138, 143, Mat.woodDark)
        fill(339, 351, 44, 46, 138, 143, Mat.wood)
        var slatX = 339
        while slatX <= 351 {
            fill(slatX, slatX, 47, 56, 143, 143, Mat.wood)
            slatX += 2
        }
        fill(348, 352, 39, 47, 140, 144, Mat.metal)
        fill(348, 352, 48, 49, 140, 144, Mat.black)
        putRaw(350, 50, 142, Mat.stone)
        putRaw(349, 50, 141, Mat.stone)
        fill(343, 346, 39, 42, 132, 135, Mat.wood)
        fill(344, 345, 43, 43, 133, 134, Mat.water)
        fill(338, 338, 52, 55, 130, 132, Mat.white)
        putRaw(338, 54, 131, Mat.red)
        // Serviettes et peignoirs hors sauna, pantoufles au sol
        // du couloir (hors arc de la porte du sauna z131-137 :
        // patères au nord, z124-129).
        fill(356, 356, 48, 58, 124, 126, Mat.white)
        fill(356, 356, 48, 56, 127, 129, Mat.fabric)
        fill(357, 359, 39, 40, 124, 126, Mat.white)
        fill(357, 359, 39, 40, 128, 130, Mat.blue)
        // Bain : rebord, robinetterie, flacons, serviette, canard,
        // sèche-serviettes sud, panier à linge.
        fill(336, 352, 46, 46, 154, 172, Mat.white)
        fill(338, 350, 46, 46, 156, 170, Mat.water)
        fill(342, 344, 47, 50, 154, 155, Mat.metal)
        viBottles(348, 156, 46, 3, false)
        fill(335, 336, 40, 47, 160, 164, Mat.fabric)
        fill(343, 344, 46, 47, 162, 163, Mat.yellow)
        putRaw(344, 48, 162, Mat.red)
        fill(340, 350, 42, 52, 175, 176, Mat.metal)
        fill(342, 348, 44, 50, 175, 175, Mat.white)
        fill(334, 337, 39, 43, 173, 176, Mat.wood)
        fill(335, 336, 44, 44, 174, 175, Mat.fabric)
        // Vasque au sud-est du couloir, miroir sur la cloison,
        // tabouret, plante renforcée.
        fill(358, 363, 39, 45, 168, 175, Mat.wood)
        fill(358, 363, 46, 46, 168, 175, Mat.marble)
        fill(359, 362, 46, 46, 170, 173, Mat.white)
        fill(362, 363, 47, 49, 171, 172, Mat.metal)
        viPaintX(168, 175, 50, 60, 363, Mat.glass, Mat.white)
        viBottles(358, 168, 46, 2, false)
        fill(356, 359, 39, 42, 160, 163, Mat.wood)
        fill(356, 359, 43, 43, 160, 163, Mat.white)
        viPlant(334, 148, 39, false)

        // ---------- Étage : chambre est ----------
        viPlanks(366, 396, 98, 176, 38)
        viRug(368, 392, 118, 148, 38, Mat.carpet, Mat.blue, Mat.yellow)
        viWainsZ(366, 396, 98, 39, 47, Mat.plaster)
        viWainsZ(366, 396, 176, 39, 47, Mat.plaster)
        viWainsX(98, 118, 396, 39, 47, Mat.plaster)
        viWainsX(142, 176, 396, 39, 47, Mat.plaster)
        viCorniceZ(366, 396, 98, 64)
        viCorniceZ(366, 396, 176, 64)
        viCorniceX(98, 176, 396, 64)
        viBeamX(366, 396, 124, 64)
        viBeamX(366, 396, 144, 64)
        viBeamX(366, 396, 164, 64)
        // Lit existant détaillé, tables de nuit et lampes.
        fill(372, 385, 46, 46, 134, 138, Mat.blue)
        fill(374, 377, 46, 48, 126, 128, Mat.yellow)
        fill(380, 383, 46, 48, 126, 128, Mat.red)
        viNightstand(366, 120, 39)
        viNightstand(387, 120, 39)
        viTableLamp(367, 121, 44)
        viTableLamp(388, 121, 44)
        viBooksStack(366, 124, 44, 2)
        fill(390, 392, 45, 46, 124, 125, Mat.black)
        // Bureau existant détaillé : écran, clavier, lampe, livres.
        fill(388, 392, 46, 50, 152, 153, Mat.black)
        fill(389, 391, 47, 49, 152, 152, Mat.blue)
        fill(388, 392, 46, 46, 149, 150, Mat.black)
        viMug(393, 149, 45, Mat.red)
        viTableLamp(386, 152, 45)
        fill(386, 387, 46, 46, 149, 151, Mat.white)
        // Armoire sud détaillée, cartons dessus, bibliothèque
        // nord-est, fauteuil et lampadaire sud-est.
        var wx = 371
        while wx < 384 {
            fill(wx, wx, 39, 60, 170, 170, Mat.woodDark)
            putRaw(wx - 1, 50, 170, Mat.gold)
            wx += 5
        }
        viCardboard(370, 62, 170, 6, 3, 3)
        viCardboard(378, 62, 170, 5, 3, 3)
        viShelfZ(388, 394, 98, 39, 22, 3, 1)
        viArmchair(388, 160, 39, 3, Mat.fabric, Mat.blue)
        viFloorLamp(367, 150, 39)
        viTable(388, 392, 170, 174, 39, 44, Mat.wood)
        viBooksStack(389, 171, 44, 2)
        // Rideaux nord et est, cadres, horloge, radiateur sud.
        viCurtainZ(372, 390, 47, 61, 98, Mat.fabric)
        viCurtainX(120, 140, 47, 61, 396, Mat.fabric)
        viPaintX(148, 158, 50, 60, 396, Mat.emerald, Mat.yellow)
        viClockZ(368, 54, 176)
        viRadiatorZ(386, 394, 176, 39, -1)
        viPlant(368, 168, 39, false)
    }

    // MARK: - Pool house et orangerie (coordonnées monde)

    /// Pool house x196-296, z340-404, pieds y7, plafond y33.
    /// Portes nord et sud x244-252. Caisse du butin sur le
    /// comptoir du bar x230-262 z368-374 (dessus y14, centre
    /// x240-252 gardé dégagé). Arc de la porte du sauna
    /// x260-267, z359-365 gardé libre.
    func viPoolHouse() {
        // Sol : parquet à fleur de dalle, tapis du salon ouest et
        // du coin transats, carrelage autour du bar.
        viPlanks(198, 294, 342, 402, 6)
        viRug(200, 230, 346, 370, 6, Mat.carpet, Mat.blue, Mat.white)
        viRug(266, 292, 388, 400, 6, Mat.fabric, Mat.red, Mat.white)
        viChecker(228, 264, 364, 382, 6, Mat.marble, Mat.poolTile, 4)
        viWainsZ(198, 234, 342, 7, 14, Mat.plaster)
        viWainsZ(254, 294, 342, 7, 14, Mat.plaster)
        viWainsZ(198, 242, 402, 7, 14, Mat.plaster)
        viWainsZ(262, 294, 402, 7, 14, Mat.plaster)
        viWainsX(342, 402, 198, 7, 14, Mat.plaster)
        viWainsX(374, 402, 294, 7, 14, Mat.plaster)
        viCorniceZ(198, 294, 342, 29)
        viCorniceZ(198, 294, 402, 29)
        viCorniceX(342, 402, 198, 29)
        viCorniceX(342, 402, 294, 29)
        viBeamX(198, 294, 356, 30)
        viBeamX(198, 294, 380, 30)
        // Bar détaillé : lambris de façade sud, repose-pieds,
        // dessus habité aux extrémités (centre libre pour le
        // butin), tireuse à l'est, suspensions aux extrémités.
        var barX = 232
        while barX < 262 {
            fill(barX, barX, 7, 13, 374, 374, Mat.woodDark)
            barX += 4
        }
        fill(232, 260, 9, 9, 376, 376, Mat.metal)
        fill(232, 232, 7, 9, 375, 376, Mat.metal)
        fill(260, 260, 7, 9, 375, 376, Mat.metal)
        viFruitBowl(231, 368, 14)
        viBottles(254, 368, 14, 2, true)
        fill(260, 262, 15, 20, 371, 373, Mat.metal)
        fill(260, 262, 21, 21, 370, 374, Mat.black)
        putRaw(261, 19, 370, Mat.gold)
        viMug(238, 372, 14, Mat.blue)
        viMug(255, 372, 14, Mat.red)
        fill(236, 239, 15, 15, 368, 370, Mat.white)
        viPendant(234, 371, 32, 23)
        viPendant(258, 371, 32, 23)
        // Tabourets existants : coussins.
        for sx in [234, 242, 250] {
            fill(sx, sx + 4, 12, 12, 378, 382, Mat.red)
        }
        // Arrière-bar : étagères à bouteilles et verres au mur
        // nord, de part et d'autre de la porte, horloge, menu.
        for shelfY in [18, 25] {
            fill(206, 234, shelfY, shelfY, 342, 344, Mat.wood)
            fill(256, 266, shelfY, shelfY, 342, 344, Mat.wood)
            viBottles(208, 342, shelfY, 9, true)
            viBottles(257, 342, shelfY, 3, true)
        }
        fill(210, 232, 19, 19, 344, 344, Mat.glass)
        viPaintZ(268, 272, 16, 24, 342, Mat.black, Mat.white)
        viClockZ(280, 20, 342)
        // Salon ouest : canapé détaillé, table basse habitée,
        // fauteuils face au canapé, TV mur ouest, lampadaire,
        // bibliothèque ouest, plante nord.
        fill(205, 208, 12, 15, 349, 351, Mat.red)
        fill(219, 222, 12, 15, 349, 351, Mat.blue)
        fill(202, 204, 12, 12, 348, 356, Mat.yellow)
        viBooksStack(207, 361, 12, 3)
        viMug(214, 364, 12, Mat.blue)
        fill(210, 216, 13, 13, 362, 365, Mat.woodDark)
        putRaw(212, 14, 363, Mat.red)
        putRaw(214, 14, 364, Mat.white)
        viArmchair(206, 368, 7, 1, Mat.fabric, Mat.red)
        viArmchair(218, 368, 7, 1, Mat.fabric, Mat.blue)
        viTVX(352, 364, 16, 26, 198, 1)
        fill(198, 201, 7, 11, 350, 366, Mat.woodDark)
        fill(199, 201, 12, 13, 354, 356, Mat.black)
        viFloorLamp(200, 344, 7)
        viShelfX(378, 392, 198, 7, 20, 3, 1)
        viPlant(229, 343, 7, false)
        viPlant(202, 390, 7, true)
        // Baby-foot au sud-est du bar, hors chemin de la porte sud.
        fill(268, 284, 7, 12, 378, 386, Mat.woodDark)
        fill(269, 283, 13, 13, 379, 385, Mat.emerald)
        fill(275, 277, 13, 13, 379, 385, Mat.white)
        var rodZ = 380
        while rodZ < 386 {
            fill(266, 286, 14, 14, rodZ, rodZ, Mat.metal)
            putRaw(272, 15, rodZ, Mat.red)
            putRaw(280, 15, rodZ, Mat.blue)
            rodZ += 2
        }
        fill(268, 269, 7, 7, 378, 379, Mat.black)
        fill(283, 284, 7, 7, 385, 386, Mat.black)
        // Transats d'intérieur, table d'appoint, lampadaire,
        // plante sud-est, peignoirs et banc au mur est.
        viTransat(270, 388, 7, Mat.blue)
        viTransat(282, 388, 7, Mat.red)
        viTable(278, 281, 396, 400, 7, 12, Mat.wood)
        viMug(279, 397, 12, Mat.yellow)
        viFloorLamp(264, 390, 7)
        viPlant(289, 396, 7, false)
        fill(294, 294, 14, 24, 378, 380, Mat.white)
        fill(294, 294, 14, 24, 382, 384, Mat.fabric)
        fill(294, 294, 14, 22, 386, 388, Mat.blue)
        fill(291, 294, 7, 10, 378, 388, Mat.wood)
        fill(291, 294, 11, 11, 378, 388, Mat.fabric)
        // Planche de surf appuyée au mur est, au sud du sauna.
        fill(293, 294, 7, 26, 374, 377, Mat.blue)
        fill(293, 293, 7, 26, 375, 376, Mat.white)
        fill(293, 294, 24, 26, 374, 377, Mat.yellow)
        // Sauna : banquette basse sud, poêle, seau, dossiers,
        // serviettes et pantoufles dehors (nord de l'arc).
        fill(272, 289, 7, 11, 364, 369, Mat.woodDark)
        fill(272, 289, 12, 14, 364, 369, Mat.wood)
        fill(286, 290, 7, 15, 352, 356, Mat.metal)
        fill(286, 290, 16, 17, 352, 356, Mat.black)
        putRaw(288, 18, 354, Mat.stone)
        fill(280, 283, 7, 10, 358, 361, Mat.wood)
        fill(281, 282, 11, 11, 359, 360, Mat.water)
        var slatX = 272
        while slatX <= 289 {
            fill(slatX, slatX, 15, 22, 369, 369, Mat.wood)
            slatX += 2
        }
        fill(264, 266, 14, 24, 352, 354, Mat.white)
        fill(264, 266, 14, 22, 355, 357, Mat.fabric)
        fill(262, 264, 7, 8, 352, 354, Mat.white)
        fill(262, 264, 7, 8, 356, 358, Mat.blue)
        // Rideaux des baies sud, centre ouvert. Au nord,
        // l'arrière-bar occupe la baie : pas de rideau.
        viCurtainZ(210, 240, 11, 28, 402, Mat.fabric)
        // Panneau ouest décalé à l'est du battant ouvert de la
        // porte sud (x253-261, plan z402 gardé libre).
        fill(262, 287, 29, 29, 402, 402, Mat.metal)
        fill(262, 285, 26, 28, 402, 402, Mat.fabric)
        fill(262, 265, 11, 25, 402, 402, Mat.fabric)
        fill(282, 285, 11, 25, 402, 402, Mat.fabric)
        fill(263, 263, 11, 25, 402, 402, Mat.woodDark)
        fill(284, 284, 11, 25, 402, 402, Mat.woodDark)
        fill(262, 265, 15, 15, 402, 402, Mat.gold)
        fill(282, 285, 15, 15, 402, 402, Mat.gold)
        viPaintX(392, 400, 16, 26, 294, Mat.blue, Mat.yellow)
        viSconceX(348, 20, 198, 1)
        viSconceX(396, 20, 198, 1)
    }

    /// Orangerie x316-400, z336-408, pieds y7, porte ouest
    /// x316 z362-370. Console du butin près de la table sud
    /// x340-352, z388-394 (dessus y12) : dessus de table et
    /// accès gardés dégagés, rien posé sur la table.
    func viOrangery() {
        // Allées à fleur de dalle : gravier clair et bordures,
        // tapis sous la table sud (à fleur, hors accès au butin).
        viChecker(318, 398, 338, 406, 6, Mat.pavement, Mat.sand, 8)
        viRug(336, 356, 384, 398, 6, Mat.fabric, Mat.emerald, Mat.white)
        fill(318, 348, 6, 6, 362, 362, Mat.terracotta)
        fill(318, 348, 6, 6, 370, 370, Mat.terracotta)
        // Établi de rempotage au nord : plateau, pots, outils,
        // sac de terreau, arrosoirs.
        viTable(324, 344, 340, 346, 7, 13, Mat.wood)
        fill(324, 344, 14, 14, 340, 346, Mat.woodDark)
        viPlantSmall(326, 341, 14)
        viPlantSmall(331, 341, 14)
        viPlantSmall(336, 341, 14)
        fill(340, 343, 15, 17, 341, 344, Mat.terracotta)
        fill(341, 342, 18, 18, 342, 343, Mat.dirt)
        fill(326, 329, 7, 11, 348, 351, Mat.dirt)
        fill(326, 329, 12, 12, 348, 351, Mat.emerald)
        fill(332, 335, 7, 11, 348, 350, Mat.blue)
        fill(335, 337, 9, 10, 349, 349, Mat.blue)
        fill(338, 341, 7, 11, 348, 350, Mat.red)
        fill(341, 343, 9, 10, 349, 349, Mat.red)
        // Étagères à plantes au mur est vitré, pots étagés.
        for shelfY in [12, 19, 26] {
            fill(394, 397, shelfY, shelfY, 352, 384, Mat.wood)
            var potZ = 354
            while potZ < 382 {
                fill(395, 396, shelfY + 1, shelfY + 2, potZ, potZ + 1,
                     Mat.terracotta)
                sphere(395, shelfY + 5, potZ, 2, Mat.leaves)
                potZ += 7
            }
        }
        fill(394, 394, 7, 26, 352, 352, Mat.woodDark)
        fill(394, 394, 7, 26, 384, 384, Mat.woodDark)
        // Pots en terre cuite empilés au sud-ouest, caisses,
        // banc de jardin sud-est avec coussins.
        fill(322, 327, 7, 11, 392, 397, Mat.terracotta)
        fill(323, 326, 12, 15, 393, 396, Mat.terracotta)
        fill(329, 333, 7, 10, 394, 398, Mat.terracotta)
        viCrate(322, 7, 400, 6)
        viCardboard(330, 7, 400, 7, 5, 6)
        fill(368, 386, 7, 10, 396, 402, Mat.wood)
        fill(368, 386, 11, 11, 396, 402, Mat.fabric)
        fill(368, 386, 12, 17, 400, 402, Mat.wood)
        fill(370, 374, 12, 15, 397, 399, Mat.red)
        fill(380, 384, 12, 15, 397, 399, Mat.yellow)
        viBooksStack(376, 397, 11, 2)
        // Chaises de bistrot autour de la table sud, décalées
        // pour laisser l'accès au butin par l'ouest et le sud.
        viChair(342, 380, 7, 0, Mat.metal, Mat.fabric)
        viChair(354, 390, 7, 3, Mat.metal, Mat.fabric)
        // Fontaine détaillée : margelle, nénuphars, sphère au
        // centre, plantes aux coins du bassin.
        fill(350, 366, 11, 11, 364, 365, Mat.stone)
        fill(350, 366, 11, 11, 379, 380, Mat.stone)
        fill(350, 351, 11, 11, 364, 380, Mat.stone)
        fill(365, 366, 11, 11, 364, 380, Mat.stone)
        fill(353, 356, 11, 11, 367, 369, Mat.leaves)
        putRaw(354, 12, 368, Mat.red)
        fill(360, 363, 11, 11, 374, 376, Mat.leaves)
        putRaw(362, 12, 375, Mat.white)
        sphere(358, 15, 372, 3, Mat.metal)
        viPlant(346, 354, 7, false)
        viPlant(368, 382, 7, false)
        // Agrumes : fruits dans les feuillages existants,
        // étiquettes au pied des rangées de plantes.
        putRaw(338, 16, 348, Mat.yellow)
        putRaw(346, 20, 356, Mat.yellow)
        putRaw(370, 16, 348, Mat.yellow)
        putRaw(378, 20, 356, Mat.yellow)
        for labelZ in [352, 370, 388] {
            fill(331, 331, 7, 10, labelZ, labelZ, Mat.woodDark)
            fill(330, 332, 11, 12, labelZ, labelZ, Mat.white)
            fill(391, 391, 7, 10, labelZ, labelZ, Mat.woodDark)
            fill(390, 392, 11, 12, labelZ, labelZ, Mat.white)
        }
        // Plantes suspendues aux poutres vitrées, feuillage bas
        // à y25 (1,8 m au-dessus du sol), hors allée de la porte.
        for hangX in [332, 384] {
            for hangZ in [352, 392] {
                fill(hangX, hangX, 29, 30, hangZ, hangZ, Mat.metal)
                fill(hangX - 2, hangX + 2, 28, 29, hangZ - 2, hangZ + 2,
                     Mat.terracotta)
                sphere(hangX, 27, hangZ, 2, Mat.leaves)
            }
        }
        // Brouette et outils au nord-est, thermomètre au mur nord.
        fill(376, 386, 9, 12, 342, 348, Mat.emerald)
        fill(376, 386, 13, 13, 342, 348, Mat.dirt)
        fill(380, 382, 7, 8, 349, 350, Mat.black)
        fill(377, 377, 7, 9, 340, 342, Mat.wood)
        fill(385, 385, 7, 9, 340, 342, Mat.wood)
        fill(348, 350, 16, 22, 338, 338, Mat.white)
        putRaw(349, 20, 338, Mat.red)
        viClockZ(360, 20, 338)
    }
}
