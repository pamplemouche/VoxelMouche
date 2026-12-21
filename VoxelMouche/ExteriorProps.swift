import Foundation

// Passe visuelle extérieure du domaine (villa isolée, aucune ville),
// allégée : la villa reste le héros, la cour pavée et les grandes
// surfaces (piscine, terrasses, jardins) restent largement vides,
// le petit bazar extérieur est réduit de moitié environ et la
// végétation se concentre en bordures. Trois voitures seulement,
// espacées ; tout le chantier d'entretien tient dans une seule
// poche latérale, au nord de l'aile est.
//
// Appelée par buildWorld à l'échelle 1, coordonnées voxel monde
// directes, après buildEstateAdditions et buildReliefAndPort, jamais
// sur une migration de sauvegarde. Tout est original et procédural,
// destructible, posé au sol (surface jardin y4, props dès y5) et
// soutenu voxel à voxel : aucun flottant initial.
//
// Réserves respectées :
// - rien dans la bande nord z0-29 ni la bande ouest x0-29 (relief) ;
// - rien à l'est de x406 (collines, prairie, port : autre volet),
//   donc aucune voiture ni prop urbain, pas de rue de ville ;
// - pas de deuxième grue : la grue iconique est celle du quai, le
//   chantier d'entretien du domaine (poche nord de l'aile est)
//   garde conteneurs, échafaudage, palettes, planches, gravats,
//   caisses et barils, et rien n'est éparpillé ailleurs ;
// - seuils et 1,5 m devant chaque entrée libres (arc des portes
//   ouvrables), allées principales, spawn (222,299), fuite camion
//   (345,294), portails est (z280-310 et z438-456), pont de l'étang
//   (x239-249) et centre du tennis dégagés ;
// - matériaux existants uniquement (ids 1-35), pas de métal/or/
//   émeraude en masse (dureté 9) : tout se détruit aux outils.
//
// Repères monde utiles : villa x118-327 z94-223, garage x58-117
// z161-223, piscine x116-200 z226-258, terrasse x260-326 z225-255,
// allée privée gravier z273-317, aile est x332-398 z96-178,
// jardins sud x30-408 z318-483, prairie sud z484-543 (ouest).

extension World {

    func buildVisualExterior() {
        vxGroundPatterns()
        vxDrivewayAndGate()
        vxCars()
        vxWorkYard()
        vxVillaSouthPoolTerrace()
        vxEastCourt()
        vxSouthGardens()
        vxPondOrchard()
        vxLawnsAndPrairie()
        vxScatterNature()
    }

    // MARK: - Motifs de sol (remplacements à fleur de y4, aucun pas)

    /// Joints et usure à fleur de sol : ne remplace que le matériau
    /// attendu et seulement si rien ne se tient dessus (y5 libre),
    /// donc ni seuil, ni bordure, ni marquage existant n'est touché.
    private func vxGroundJoint(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                               _ step: Int, _ from: UInt8, _ to: UInt8) {
        var x = x0
        while x <= x1 {
            var z = z0
            while z <= z1 {
                if (x - x0) % step == 0 || (z - z0) % step == 0 {
                    if buildVoxel(x, 4, z) == from
                        && buildVoxel(x, 5, z) == Mat.air {
                        putRaw(x, 4, z, to)
                    }
                }
                z += 1
            }
            x += 1
        }
    }

    /// Taches d'usure déterministes à fleur de sol sur un matériau.
    private func vxGroundWear(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                              _ count: Int, _ from: UInt8, _ to: UInt8) {
        for _ in 0..<count {
            let x = x0 + Int(nextRandom() * Float(x1 - x0 + 1))
            let z = z0 + Int(nextRandom() * Float(z1 - z0 + 1))
            let w = 2 + Int(nextRandom() * 5)
            var dx = 0
            while dx < w {
                var dz = 0
                while dz < w {
                    if buildVoxel(x + dx, 4, z + dz) == from
                        && buildVoxel(x + dx, 5, z + dz) == Mat.air {
                        putRaw(x + dx, 4, z + dz, to)
                    }
                    dz += 1
                }
                dx += 1
            }
        }
    }

    private func vxGroundPatterns() {
        // Allée privée en gravier : joints de pierre et zones tassées,
        // dalles de pas du portail (pavement) intactes.
        vxGroundJoint(34, 402, 274, 316, 16, Mat.sand, Mat.stone)
        vxGroundWear(34, 402, 274, 316, 35, Mat.sand, Mat.dirt)
        vxGroundWear(34, 402, 274, 316, 25, Mat.sand, Mat.pavement)
        // Descente de garage et allée piétonne : joints sombres.
        vxGroundJoint(62, 108, 224, 262, 12, Mat.asphalt, Mat.concrete)
        vxGroundJoint(215, 230, 224, 262, 10, Mat.pavement, Mat.stone)
        // Allée principale des jardins sud et transversale : bordures
        // de pierre et joints, centre toujours franchissable à fleur.
        vxGroundJoint(216, 235, 321, 477, 12, Mat.pavement, Mat.stone)
        vxGroundJoint(40, 400, 396, 405, 14, Mat.pavement, Mat.stone)
        // Chemin de l'aile est vers l'allée privée.
        vxGroundJoint(356, 390, 183, 256, 12, Mat.pavement, Mat.stone)
        // Plage piscine et terrasse pool house : joints / lames.
        vxGroundJoint(116, 200, 226, 258, 12, Mat.pavement, Mat.stone)
        // Prolongement prairie du chemin du portail sud.
        fill(218, 233, 4, 4, 484, 540, Mat.sand)
        vxGroundJoint(218, 233, 484, 540, 12, Mat.sand, Mat.stone)
        vxGroundWear(218, 233, 484, 540, 6, Mat.sand, Mat.dirt)
    }

    // MARK: - Petits props génériques (tous posés au sol y5)

    /// Jardinière : bac, terre, arbuste ou fleurs. baseY = premier
    /// voxel du bac (5 sur pelouse/allée, 6 sur terrasse bois y5).
    private func vxPlanter(_ x: Int, _ z: Int, _ w: Int, _ d: Int,
                           _ baseY: Int, _ box: UInt8, _ flower: UInt8) {
        fill(x, x + w - 1, baseY, baseY + 4, z, z + d - 1, box)
        fill(x + 1, x + w - 2, baseY + 5, baseY + 5,
             z + 1, z + d - 2, Mat.dirt)
        fill(x, x + w - 1, baseY + 5, baseY + 5, z, z, box)
        fill(x, x + w - 1, baseY + 5, baseY + 5, z + d - 1, z + d - 1, box)
        fill(x, x, baseY + 5, baseY + 5, z, z + d - 1, box)
        fill(x + w - 1, x + w - 1, baseY + 5, baseY + 5,
             z, z + d - 1, box)
        let cx = x + w / 2
        let cz = z + d / 2
        sphere(cx, baseY + 10, cz, max(4, min(w, d) / 2), Mat.leaves)
        fill(cx - 1, cx, baseY + 5, baseY + 7, cz - 1, cz, Mat.trunk)
        var fx = x + 2
        while fx < x + w - 2 {
            putRaw(fx, baseY + 6, z + 2, flower)
            putRaw(fx, baseY + 6, z + d - 3, Mat.white)
            fx += 4
        }
    }

    /// Pot rond approché : base terracotta, terre, boule de feuillage.
    private func vxPot(_ x: Int, _ z: Int, _ baseY: Int, _ flower: UInt8) {
        fill(x + 1, x + 5, baseY, baseY + 2, z + 1, z + 5, Mat.terracotta)
        fill(x, x + 6, baseY + 3, baseY + 5, z, z + 6, Mat.terracotta)
        fill(x + 1, x + 5, baseY + 6, baseY + 6, z + 1, z + 5, Mat.dirt)
        fill(x + 2, x + 4, baseY + 6, baseY + 9, z + 2, z + 4, Mat.trunk)
        sphere(x + 3, baseY + 13, z + 3, 6, Mat.leaves)
        putRaw(x + 1, baseY + 11, z + 3, flower)
        putRaw(x + 5, baseY + 12, z + 2, flower)
        putRaw(x + 3, baseY + 11, z + 6, Mat.white)
        putRaw(x + 4, baseY + 15, z + 5, flower)
    }

    /// Haie sculptée : bloc taillé, dessus arrondi en paliers, fleurs.
    private func vxHedgeBlock(_ x: Int, _ z: Int, _ w: Int, _ d: Int,
                              _ h: Int, _ flower: UInt8) {
        fill(x, x + w - 1, 5, 5 + h, z, z + d - 1, Mat.hedge)
        fill(x + 1, x + w - 2, 6 + h, 7 + h, z + 1, z + d - 2, Mat.hedge)
        fill(x + 2, x + w - 3, 8 + h, 8 + h, z + 2, z + d - 3, Mat.leaves)
        var fx = x + 3
        while fx < x + w - 3 {
            putRaw(fx, 6 + h, z, flower)
            putRaw(fx, 6 + h, z + d - 1, Mat.white)
            fx += 6
        }
    }

    /// Topiaire : socle pierre, tige, cône ou boule taillée.
    private func vxTopiary(_ x: Int, _ z: Int, _ cone: Bool) {
        fill(x - 3, x + 3, 5, 7, z - 3, z + 3, Mat.stone)
        fill(x - 4, x + 4, 5, 5, z - 4, z + 4, Mat.pavement)
        fill(x - 1, x + 1, 8, 13, z - 1, z + 1, Mat.trunk)
        if cone {
            var level = 0
            while level < 7 {
                let r = 8 - level
                let y = 13 + level * 3
                fill(x - r, x + r, y, y + 2, z - r, z + r, Mat.hedge)
                fill(x - r, x - r, y, y + 2, z - r, z - r, Mat.leaves)
                fill(x + r, x + r, y, y + 2, z + r, z + r, Mat.leaves)
                level += 1
            }
            putRaw(x, 35, z, Mat.leaves)
        } else {
            sphere(x, 22, z, 9, Mat.hedge)
            sphere(x, 31, z, 6, Mat.leaves)
            putRaw(x - 8, 20, z, Mat.red)
            putRaw(x + 8, 23, z + 2, Mat.yellow)
            putRaw(x, 20, z + 8, Mat.white)
        }
    }

    /// Lampadaire de jardin détaillé : socle, fût, lanterne chaude.
    private func vxLamp(_ x: Int, _ z: Int) {
        fill(x - 2, x + 2, 5, 6, z - 2, z + 2, Mat.stone)
        fill(x - 1, x + 1, 7, 9, z - 1, z + 1, Mat.black)
        fill(x, x + 1, 10, 30, z, z + 1, Mat.black)
        fill(x - 1, x + 2, 31, 31, z - 1, z + 2, Mat.black)
        fill(x - 1, x + 2, 32, 35, z - 1, z + 2, Mat.yellow)
        fill(x, x + 1, 32, 35, z, z + 1, Mat.white)
        fill(x - 2, x + 3, 36, 36, z - 2, z + 3, Mat.black)
        fill(x - 1, x + 2, 37, 37, z - 1, z + 2, Mat.black)
        putRaw(x, 38, z, Mat.black)
        putRaw(x + 1, 38, z + 1, Mat.black)
    }

    /// Banc de jardin à lattes, pieds pierre, dossier incliné en pas.
    private func vxBench(_ x: Int, _ z: Int, _ alongX: Bool) {
        if alongX {
            fill(x, x + 17, 9, 10, z, z + 5, Mat.wood)
            fill(x, x + 17, 10, 10, z + 2, z + 2, Mat.woodDark)
            fill(x + 1, x + 3, 5, 8, z, z + 5, Mat.stone)
            fill(x + 14, x + 16, 5, 8, z, z + 5, Mat.stone)
            fill(x, x + 17, 11, 14, z, z + 1, Mat.wood)
            fill(x, x + 17, 15, 17, z - 1, z, Mat.wood)
            fill(x + 1, x + 2, 11, 16, z - 1, z, Mat.woodDark)
            fill(x + 15, x + 16, 11, 16, z - 1, z, Mat.woodDark)
        } else {
            fill(x, x + 5, 9, 10, z, z + 17, Mat.wood)
            fill(x + 2, x + 2, 10, 10, z, z + 17, Mat.woodDark)
            fill(x, x + 5, 5, 8, z + 1, z + 3, Mat.stone)
            fill(x, x + 5, 5, 8, z + 14, z + 16, Mat.stone)
            fill(x, x + 1, 11, 14, z, z + 17, Mat.wood)
            fill(x - 1, x, 15, 17, z, z + 17, Mat.wood)
            fill(x - 1, x, 11, 16, z + 1, z + 2, Mat.woodDark)
            fill(x - 1, x, 11, 16, z + 15, z + 16, Mat.woodDark)
        }
    }


    /// Parasol : mât soutenu au sol, toile en couches qui se
    /// recouvrent (chaque couche touche la précédente et le mât).
    private func vxParasol(_ x: Int, _ z: Int, _ baseY: Int, _ m: UInt8) {
        fill(x, x + 1, baseY, baseY + 20, z, z + 1, Mat.woodDark)
        fill(x - 9, x + 10, baseY + 19, baseY + 19, z - 9, z + 10, m)
        fill(x - 7, x + 8, baseY + 20, baseY + 20, z - 7, z + 8, Mat.white)
        fill(x - 4, x + 5, baseY + 21, baseY + 21, z - 4, z + 5, m)
        fill(x - 1, x + 2, baseY + 22, baseY + 22, z - 1, z + 2, m)
    }

    /// Transat : lattes, dossier relevé en marches, serviette.
    private func vxLounger(_ x: Int, _ z: Int, _ baseY: Int, _ towel: UInt8) {
        fill(x, x + 5, baseY, baseY + 1, z, z + 13, Mat.wood)
        fill(x, x + 5, baseY + 2, baseY + 2, z + 3, z + 13, towel)
        fill(x, x + 5, baseY + 2, baseY + 3, z, z + 2, Mat.wood)
        fill(x, x + 5, baseY + 4, baseY + 6, z, z + 1, Mat.wood)
        fill(x + 1, x + 4, baseY + 4, baseY + 6, z, z, towel)
        fill(x, x, baseY, baseY + 3, z + 12, z + 13, Mat.woodDark)
        fill(x + 5, x + 5, baseY, baseY + 3, z + 12, z + 13, Mat.woodDark)
    }



    /// Clôture basse en bois le long de x (portillon exclu : on
    /// appelle la fonction par tronçons, passages toujours libres).
    private func vxFenceX(_ x0: Int, _ x1: Int, _ z: Int) {
        var x = x0
        while x <= x1 {
            fill(x, x + 1, 5, 14, z, z + 1, Mat.woodDark)
            x += 16
        }
        fill(x1 - 1, x1, 5, 14, z, z + 1, Mat.woodDark)
        fill(x0, x1, 8, 9, z, z + 1, Mat.wood)
        fill(x0, x1, 12, 13, z, z + 1, Mat.wood)
    }



    // MARK: - Végétation et rochers

    /// Grand arbre feuillu : tronc évasé, branches en marches qui
    /// rejoignent les sphères, canopée multi-sphères, fruits/fleurs
    /// posés dans le feuillage existant (jamais en l'air).
    private func vxTree(_ x: Int, _ z: Int, _ tall: Int, _ fruit: UInt8) {
        fill(x - 2, x + 2, 5, 9, z - 2, z + 2, Mat.trunk)
        fill(x - 1, x + 1, 5, 24 + tall, z - 1, z + 1, Mat.trunk)
        // Racines apparentes.
        fill(x - 4, x - 2, 5, 5, z, z + 1, Mat.trunk)
        fill(x + 2, x + 4, 5, 5, z - 1, z, Mat.trunk)
        fill(x, x + 1, 5, 5, z - 4, z - 2, Mat.trunk)
        fill(x - 1, x, 5, 5, z + 2, z + 4, Mat.trunk)
        // Branches diagonales en marches adjacentes.
        var step = 0
        while step < 6 {
            let bx = x + 2 + step * 2
            let by = 20 + tall + step * 2
            fill(bx, bx + 1, by, by + 1, z - 1, z + 1, Mat.trunk)
            fill(x - 3 - step * 2, x - 2 - step * 2, by, by + 1,
                 z - 1, z + 1, Mat.trunk)
            fill(x - 1, x + 1, by, by + 1, z + 2 + step * 2,
                 z + 3 + step * 2, Mat.trunk)
            fill(x - 1, x + 1, by + 1, by + 2, z - 3 - step * 2,
                 z - 2 - step * 2, Mat.trunk)
            step += 1
        }
        sphere(x, 40 + tall, z, 14, Mat.leaves)
        sphere(x + 11, 34 + tall, z + 6, 10, Mat.leaves)
        sphere(x - 11, 35 + tall, z - 6, 10, Mat.hedge)
        sphere(x + 4, 48 + tall, z - 5, 9, Mat.leaves)
        sphere(x - 5, 33 + tall, z + 10, 8, Mat.leaves)
        for _ in 0..<26 {
            let fx = x + Int(nextRandom() * 27) - 13
            let fy = 30 + tall + Int(nextRandom() * 20)
            let fz = z + Int(nextRandom() * 27) - 13
            if buildVoxel(fx, fy, fz) == Mat.leaves {
                putRaw(fx, fy, fz, fruit)
            }
        }
    }

    /// Pin : tronc droit, étages coniques de plus en plus étroits,
    /// chaque étage touche le tronc et l'étage inférieur.
    private func vxPine(_ x: Int, _ z: Int, _ tall: Int) {
        fill(x - 1, x + 1, 5, 18 + tall, z - 1, z + 1, Mat.trunk)
        fill(x - 2, x + 2, 5, 7, z - 2, z + 2, Mat.trunk)
        var level = 0
        while level < 9 {
            let r = 12 - level
            let y = 16 + tall + level * 4
            var dx = -r
            while dx <= r {
                var dz = -r
                while dz <= r {
                    if dx * dx + dz * dz <= r * r {
                        fill(x + dx, x + dx, y, y + 2, z + dz, z + dz,
                             level % 2 == 0 ? Mat.hedge : Mat.leaves)
                    }
                    dz += 1
                }
                dx += 1
            }
            level += 1
        }
        fill(x, x, 52 + tall, 55 + tall, z, z, Mat.leaves)
    }

    /// Bouleau : tronc blanc rayé de noir, feuillage léger en hauteur.
    private func vxBirch(_ x: Int, _ z: Int) {
        fill(x - 1, x + 1, 5, 34, z - 1, z + 1, Mat.white)
        var y = 8
        while y < 32 {
            fill(x - 1, x + 1, y, y, z + 1, z + 1, Mat.black)
            fill(x + 1, x + 1, y + 2, y + 2, z - 1, z + 1, Mat.black)
            y += 6
        }
        fill(x + 2, x + 7, 30, 31, z - 1, z, Mat.white)
        fill(x - 7, x - 2, 32, 33, z, z + 1, Mat.white)
        sphere(x, 44, z, 11, Mat.leaves)
        sphere(x + 8, 38, z + 4, 8, Mat.leaves)
        sphere(x - 8, 39, z - 4, 8, Mat.leaves)
    }

    /// Arbuste fleuri posé au sol, cœur soutenu par un petit tronc.
    private func vxShrub(_ x: Int, _ z: Int, _ r: Int, _ flower: UInt8) {
        fill(x - 1, x + 1, 5, 7, z - 1, z + 1, Mat.trunk)
        sphere(x, 6 + r, z, r, Mat.hedge)
        sphere(x + r / 2, 8 + r, z - r / 3, max(3, r - 3), Mat.leaves)
        for _ in 0..<14 {
            let fx = x + Int(nextRandom() * Float(2 * r + 1)) - r
            let fy = 6 + Int(nextRandom() * Float(2 * r))
            let fz = z + Int(nextRandom() * Float(2 * r + 1)) - r
            let m = buildVoxel(fx, fy, fz)
            if m == Mat.hedge || m == Mat.leaves {
                putRaw(fx, fy, fz, flower)
            }
        }
    }

    /// Rochers groupés, à moitié enterrés donc soutenus par le sol.
    private func vxRocks(_ x: Int, _ z: Int, _ big: Bool) {
        sphere(x, 5, z, big ? 6 : 4, Mat.stone)
        sphere(x + 6, 5, z + 3, 4, Mat.concrete)
        sphere(x - 5, 5, z + 4, 3, Mat.stone)
        putRaw(x + 2, 5, z - 5, Mat.stone)
        putRaw(x - 3, 5, z - 4, Mat.concrete)
        if big {
            sphere(x + 2, 9, z - 1, 4, Mat.stone)
            putRaw(x + 2, 13, z - 1, Mat.leaves)
        }
    }

    // MARK: - Voiture sculptée (44 x 18, nez selon dir)
    // dir 0 = nez est, 1 = nez ouest, 2 = nez sud, 3 = nez nord.
    // (x, z) = coin nord-ouest de l'emprise. Le volume y5-24 de
    // l'emprise est d'abord vidé : remplace proprement les voitures
    // carX/carZ existantes au même emplacement, sans toucher le sol.

    private func vxCarFill(_ x: Int, _ z: Int, _ dir: Int,
                           _ u0: Int, _ u1: Int, _ y0: Int, _ y1: Int,
                           _ v0: Int, _ v1: Int, _ m: UInt8) {
        if dir == 0 {
            fill(x + u0, x + u1, y0, y1, z + v0, z + v1, m)
        } else if dir == 1 {
            fill(x + 43 - u1, x + 43 - u0, y0, y1, z + v0, z + v1, m)
        } else if dir == 2 {
            fill(x + v0, x + v1, y0, y1, z + u0, z + u1, m)
        } else {
            fill(x + v0, x + v1, y0, y1, z + 43 - u1, z + 43 - u0, m)
        }
    }

    private func vxCar(_ x: Int, _ z: Int, _ dir: Int,
                       _ body: UInt8, _ accent: UInt8, _ rack: Bool) {
        if dir == 0 || dir == 1 {
            fill(x, x + 43, 5, 26, z, z + 17, Mat.air)
        } else {
            fill(x, x + 17, 5, 26, z, z + 43, Mat.air)
        }
        // Roues noires, enjoliveurs clairs sur les faces extérieures.
        vxCarFill(x, z, dir, 5, 10, 5, 10, 0, 3, Mat.black)
        vxCarFill(x, z, dir, 5, 10, 5, 10, 14, 17, Mat.black)
        vxCarFill(x, z, dir, 33, 38, 5, 10, 0, 3, Mat.black)
        vxCarFill(x, z, dir, 33, 38, 5, 10, 14, 17, Mat.black)
        vxCarFill(x, z, dir, 6, 9, 7, 8, 0, 0, Mat.stone)
        vxCarFill(x, z, dir, 6, 9, 7, 8, 17, 17, Mat.stone)
        vxCarFill(x, z, dir, 34, 37, 7, 8, 0, 0, Mat.stone)
        vxCarFill(x, z, dir, 34, 37, 7, 8, 17, 17, Mat.stone)
        vxCarFill(x, z, dir, 7, 8, 6, 9, 0, 0, Mat.white)
        vxCarFill(x, z, dir, 35, 36, 6, 9, 17, 17, Mat.white)
        // Châssis et bas de caisse reliant les roues.
        vxCarFill(x, z, dir, 4, 39, 8, 8, 3, 14, Mat.black)
        vxCarFill(x, z, dir, 2, 41, 9, 9, 1, 16, Mat.black)
        // Carrosserie galbée par paliers (coins rentrés en bas/haut).
        vxCarFill(x, z, dir, 3, 40, 10, 10, 1, 16, body)
        vxCarFill(x, z, dir, 1, 42, 11, 11, 1, 16, body)
        vxCarFill(x, z, dir, 0, 43, 12, 13, 2, 15, body)
        vxCarFill(x, z, dir, 2, 41, 12, 13, 1, 16, body)
        vxCarFill(x, z, dir, 1, 42, 14, 14, 2, 15, body)
        // Coffre incliné et capot incliné vers le nez.
        vxCarFill(x, z, dir, 2, 12, 15, 15, 3, 14, body)
        vxCarFill(x, z, dir, 3, 11, 16, 16, 4, 13, body)
        vxCarFill(x, z, dir, 31, 41, 15, 15, 3, 14, body)
        vxCarFill(x, z, dir, 32, 38, 16, 16, 4, 13, body)
        vxCarFill(x, z, dir, 39, 40, 15, 15, 4, 13, body)
        // Bande latérale et poignées de portes.
        vxCarFill(x, z, dir, 12, 32, 11, 11, 1, 1, accent)
        vxCarFill(x, z, dir, 12, 32, 11, 11, 16, 16, accent)
        vxCarFill(x, z, dir, 18, 20, 14, 14, 1, 1, Mat.black)
        vxCarFill(x, z, dir, 24, 26, 14, 14, 1, 1, Mat.black)
        vxCarFill(x, z, dir, 18, 20, 14, 14, 16, 16, Mat.black)
        vxCarFill(x, z, dir, 24, 26, 14, 14, 16, 16, Mat.black)
        // Plancher d'habitacle, sièges et volant visibles au travers.
        vxCarFill(x, z, dir, 13, 30, 15, 16, 2, 15, body)
        vxCarFill(x, z, dir, 14, 29, 16, 16, 3, 14, Mat.black)
        vxCarFill(x, z, dir, 17, 20, 17, 18, 4, 7, Mat.fabric)
        vxCarFill(x, z, dir, 17, 20, 17, 18, 10, 13, Mat.fabric)
        vxCarFill(x, z, dir, 16, 17, 19, 21, 4, 7, Mat.fabric)
        vxCarFill(x, z, dir, 16, 17, 19, 21, 10, 13, Mat.fabric)
        vxCarFill(x, z, dir, 14, 16, 17, 19, 4, 13, Mat.fabric)
        vxCarFill(x, z, dir, 25, 26, 19, 20, 5, 6, Mat.black)
        vxCarFill(x, z, dir, 24, 24, 17, 18, 5, 6, Mat.black)
        // Vitrage en coque (côtés, pare-brise et lunette en marches).
        vxCarFill(x, z, dir, 15, 28, 17, 21, 3, 3, Mat.glass)
        vxCarFill(x, z, dir, 15, 28, 17, 21, 14, 14, Mat.glass)
        vxCarFill(x, z, dir, 28, 28, 17, 21, 4, 13, Mat.glass)
        vxCarFill(x, z, dir, 15, 15, 17, 21, 4, 13, Mat.glass)
        vxCarFill(x, z, dir, 29, 30, 17, 17, 4, 13, Mat.glass)
        vxCarFill(x, z, dir, 29, 29, 18, 18, 4, 13, Mat.glass)
        vxCarFill(x, z, dir, 13, 14, 17, 17, 4, 13, Mat.glass)
        vxCarFill(x, z, dir, 14, 14, 18, 18, 4, 13, Mat.glass)
        // Montants avant/arrière en marches, reliés au toit.
        vxCarFill(x, z, dir, 30, 30, 17, 17, 3, 3, body)
        vxCarFill(x, z, dir, 30, 30, 17, 17, 14, 14, body)
        vxCarFill(x, z, dir, 29, 29, 18, 19, 3, 3, body)
        vxCarFill(x, z, dir, 29, 29, 18, 19, 14, 14, body)
        vxCarFill(x, z, dir, 28, 28, 20, 21, 3, 3, body)
        vxCarFill(x, z, dir, 28, 28, 20, 21, 14, 14, body)
        vxCarFill(x, z, dir, 13, 13, 17, 18, 3, 3, body)
        vxCarFill(x, z, dir, 13, 13, 17, 18, 14, 14, body)
        vxCarFill(x, z, dir, 14, 14, 19, 21, 3, 3, body)
        vxCarFill(x, z, dir, 14, 14, 19, 21, 14, 14, body)
        vxCarFill(x, z, dir, 21, 21, 17, 21, 3, 3, body)
        vxCarFill(x, z, dir, 21, 21, 17, 21, 14, 14, body)
        // Toit arrondi en deux couches.
        vxCarFill(x, z, dir, 14, 29, 22, 22, 3, 14, body)
        vxCarFill(x, z, dir, 15, 28, 23, 23, 4, 13, body)
        if rack {
            vxCarFill(x, z, dir, 16, 27, 24, 24, 4, 5, Mat.black)
            vxCarFill(x, z, dir, 16, 27, 24, 24, 12, 13, Mat.black)
            vxCarFill(x, z, dir, 17, 26, 25, 27, 5, 12, Mat.wood)
            vxCarFill(x, z, dir, 17, 26, 28, 28, 6, 11, Mat.fabric)
            vxCarFill(x, z, dir, 20, 20, 25, 28, 5, 12, Mat.black)
            vxCarFill(x, z, dir, 24, 24, 25, 28, 5, 12, Mat.black)
        }
        // Rétroviseurs reliés aux montants avant.
        vxCarFill(x, z, dir, 28, 30, 18, 19, 0, 2, body)
        vxCarFill(x, z, dir, 28, 30, 18, 19, 15, 17, body)
        vxCarFill(x, z, dir, 28, 28, 18, 19, 0, 0, Mat.glass)
        vxCarFill(x, z, dir, 28, 28, 18, 19, 17, 17, Mat.glass)
        // Face avant : pare-chocs, calandre, phares, plaque.
        vxCarFill(x, z, dir, 43, 43, 10, 11, 2, 15, Mat.black)
        vxCarFill(x, z, dir, 43, 43, 12, 13, 6, 11, Mat.black)
        vxCarFill(x, z, dir, 43, 43, 12, 14, 2, 5, Mat.yellow)
        vxCarFill(x, z, dir, 43, 43, 12, 14, 12, 15, Mat.yellow)
        vxCarFill(x, z, dir, 43, 43, 14, 14, 3, 4, Mat.white)
        vxCarFill(x, z, dir, 43, 43, 14, 14, 13, 14, Mat.white)
        vxCarFill(x, z, dir, 43, 43, 11, 11, 7, 10, Mat.white)
        // Face arrière : pare-chocs, feux rouges, plaque, échappement.
        vxCarFill(x, z, dir, 0, 0, 10, 11, 2, 15, Mat.black)
        vxCarFill(x, z, dir, 0, 0, 12, 14, 2, 5, Mat.red)
        vxCarFill(x, z, dir, 0, 0, 12, 14, 12, 15, Mat.red)
        vxCarFill(x, z, dir, 0, 0, 11, 11, 7, 10, Mat.white)
        vxCarFill(x, z, dir, 0, 1, 8, 8, 4, 5, Mat.stone)
    }

    // MARK: - Chantier d'entretien (conteneurs, échafaudage, stocks)

    /// Conteneur ondulé le long de x : coque creuse, rainures en
    /// relief, montants d'angle, portes d'extrémité à barres.
    /// baseY = sol du conteneur (5 au sol, 31 empilé sur un autre).
    private func vxContainer(_ x: Int, _ z: Int, _ baseY: Int, _ m: UInt8) {
        let top = baseY + 25
        fill(x, x + 59, baseY, baseY + 1, z, z + 23, Mat.woodDark)
        fill(x, x + 59, top - 1, top, z, z + 23, m)
        fill(x + 2, x + 57, top + 1, top + 1, z + 2, z + 21, m)
        // Parois longues rainurées (relief tous les 4 voxels).
        fill(x, x + 59, baseY + 2, top - 2, z, z, m)
        fill(x, x + 59, baseY + 2, top - 2, z + 23, z + 23, m)
        var rib = x + 2
        while rib < x + 58 {
            fill(rib, rib + 1, baseY + 2, top - 2, z - 1, z - 1, m)
            fill(rib, rib + 1, baseY + 2, top - 2, z + 24, z + 24, m)
            rib += 4
        }
        // Extrémités : fond plein, portes à barres verticales.
        fill(x, x, baseY + 2, top - 2, z, z + 23, m)
        fill(x + 59, x + 59, baseY + 2, top - 2, z, z + 23, m)
        fill(x + 60, x + 60, baseY + 3, top - 3, z + 3, z + 3, Mat.black)
        fill(x + 60, x + 60, baseY + 3, top - 3, z + 8, z + 8, Mat.black)
        fill(x + 60, x + 60, baseY + 3, top - 3, z + 15, z + 15, Mat.black)
        fill(x + 60, x + 60, baseY + 3, top - 3, z + 20, z + 20, Mat.black)
        fill(x + 60, x + 60, baseY + 12, baseY + 14, z + 10, z + 13, Mat.black)
        // Montants d'angle et longerons.
        fill(x - 1, x, baseY, top, z - 1, z, Mat.black)
        fill(x - 1, x, baseY, top, z + 23, z + 24, Mat.black)
        fill(x + 59, x + 60, baseY, top, z - 1, z, Mat.black)
        fill(x + 59, x + 60, baseY, top, z + 23, z + 24, Mat.black)
        fill(x, x + 59, baseY + 2, baseY + 3, z - 1, z - 1, Mat.black)
        fill(x, x + 59, baseY + 2, baseY + 3, z + 24, z + 24, Mat.black)
        // Marquage clair sur le flanc sud.
        fill(x + 8, x + 24, baseY + 15, baseY + 19, z + 24, z + 24, Mat.white)
        fill(x + 10, x + 20, baseY + 17, baseY + 17, z + 24, z + 24, m)
    }

    /// Échafaudage le long de x contre un mur : poteaux au sol,
    /// longerons, planchers à trois niveaux, garde-corps, échelle.
    private func vxScaffold(_ x0: Int, _ x1: Int, _ z: Int) {
        var x = x0
        while x <= x1 {
            fill(x, x + 1, 5, 46, z, z + 1, Mat.woodDark)
            fill(x, x + 1, 5, 46, z + 6, z + 7, Mat.woodDark)
            fill(x - 1, x + 2, 5, 5, z - 1, z + 8, Mat.stone)
            x += 13
        }
        fill(x1 - 1, x1, 5, 46, z, z + 1, Mat.woodDark)
        fill(x1 - 1, x1, 5, 46, z + 6, z + 7, Mat.woodDark)
        var level = 0
        while level < 3 {
            let y = 16 + level * 13
            fill(x0, x1, y, y + 1, z, z + 7, Mat.wood)
            fill(x0, x1, y - 1, y - 1, z, z + 1, Mat.woodDark)
            fill(x0, x1, y - 1, y - 1, z + 6, z + 7, Mat.woodDark)
            fill(x0, x1, y + 8, y + 8, z + 6, z + 7, Mat.yellow)
            fill(x0, x1, y + 4, y + 4, z + 6, z + 7, Mat.woodDark)
            level += 1
        }
        fill(x0, x1, 45, 46, z, z + 1, Mat.woodDark)
        fill(x0, x1, 45, 46, z + 6, z + 7, Mat.woodDark)
        // Diagonales en marches entre poteaux, niveau bas.
        var brace = 0
        while brace < 10 {
            let bx = x0 + brace * 5
            fill(bx, bx + 4, 6 + brace, 7 + brace, z + 7, z + 7, Mat.yellow)
            brace += 1
        }
        // Échelle d'accès à l'extrémité ouest, pieds au sol.
        fill(x0 - 3, x0 - 3, 5, 44, z + 2, z + 2, Mat.black)
        fill(x0 - 3, x0 - 3, 5, 44, z + 5, z + 5, Mat.black)
        var rung = 7
        while rung < 44 {
            fill(x0 - 3, x0 - 3, rung, rung, z + 2, z + 5, Mat.black)
            rung += 3
        }
        // Seaux et planches posés sur le plancher bas.
        fill(x0 + 8, x0 + 11, 18, 21, z + 2, z + 5, Mat.blue)
        fill(x0 + 30, x0 + 44, 18, 19, z + 1, z + 4, Mat.wood)
        fill(x0 + 32, x0 + 42, 20, 20, z + 2, z + 3, Mat.woodDark)
    }

    /// Palette de chantier : lattes et plots, charge optionnelle.
    private func vxPallet(_ x: Int, _ z: Int, _ baseY: Int, _ load: UInt8?) {
        fill(x, x + 11, baseY, baseY, z, z + 9, Mat.woodDark)
        fill(x, x + 11, baseY + 2, baseY + 3, z, z + 9, Mat.wood)
        var slat = z + 1
        while slat < z + 9 {
            fill(x, x + 11, baseY + 3, baseY + 3, slat, slat, Mat.woodDark)
            slat += 2
        }
        fill(x, x + 2, baseY + 1, baseY + 1, z, z + 2, Mat.woodDark)
        fill(x + 9, x + 11, baseY + 1, baseY + 1, z, z + 2, Mat.woodDark)
        fill(x, x + 2, baseY + 1, baseY + 1, z + 7, z + 9, Mat.woodDark)
        fill(x + 9, x + 11, baseY + 1, baseY + 1, z + 7, z + 9, Mat.woodDark)
        if let m = load {
            fill(x + 1, x + 10, baseY + 4, baseY + 11, z + 1, z + 8, m)
            fill(x + 1, x + 10, baseY + 12, baseY + 12, z + 1, z + 8, Mat.woodDark)
            fill(x + 5, x + 6, baseY + 4, baseY + 12, z + 1, z + 8, Mat.black)
        }
    }

    /// Caisse détaillée : corps bois, renforts, couvercle, poignées.
    private func vxCrate(_ x: Int, _ z: Int, _ baseY: Int, _ s: Int,
                         _ m: UInt8) {
        fill(x, x + s - 1, baseY, baseY + s - 1, z, z + s - 1, m)
        fill(x, x + s - 1, baseY + s - 1, baseY + s - 1, z, z, Mat.woodDark)
        fill(x, x + s - 1, baseY + s - 1, baseY + s - 1,
             z + s - 1, z + s - 1, Mat.woodDark)
        fill(x, x, baseY, baseY + s - 1, z, z, Mat.woodDark)
        fill(x + s - 1, x + s - 1, baseY, baseY + s - 1, z, z, Mat.woodDark)
        fill(x, x, baseY, baseY + s - 1, z + s - 1, z + s - 1, Mat.woodDark)
        fill(x + s - 1, x + s - 1, baseY, baseY + s - 1,
             z + s - 1, z + s - 1, Mat.woodDark)
        fill(x, x + s - 1, baseY, baseY, z + s - 1, z + s - 1, Mat.woodDark)
        putRaw(x + s / 2, baseY + s / 2, z + s - 1, Mat.black)
    }

    /// Baril : corps approché en couches, cerclages, couvercle.
    private func vxBarrel(_ x: Int, _ z: Int, _ baseY: Int, _ m: UInt8) {
        fill(x + 1, x + 5, baseY, baseY + 8, z + 1, z + 5, m)
        fill(x, x + 6, baseY + 1, baseY + 7, z + 2, z + 4, m)
        fill(x + 2, x + 4, baseY + 1, baseY + 7, z, z + 6, m)
        fill(x, x + 6, baseY + 3, baseY + 3, z + 2, z + 4, Mat.black)
        fill(x + 2, x + 4, baseY + 3, baseY + 3, z, z + 6, Mat.black)
        fill(x, x + 6, baseY + 6, baseY + 6, z + 2, z + 4, Mat.black)
        fill(x + 2, x + 4, baseY + 6, baseY + 6, z, z + 6, Mat.black)
        fill(x + 1, x + 5, baseY + 9, baseY + 9, z + 1, z + 5, Mat.stone)
    }

    /// Cône de chantier orange (rouge/jaune), base carrée au sol.
    private func vxCone(_ x: Int, _ z: Int) {
        fill(x, x + 5, 5, 5, z, z + 5, Mat.red)
        fill(x + 1, x + 4, 6, 7, z + 1, z + 4, Mat.red)
        fill(x + 1, x + 4, 8, 8, z + 1, z + 4, Mat.white)
        fill(x + 2, x + 3, 9, 11, z + 2, z + 3, Mat.yellow)
        fill(x + 2, x + 3, 12, 12, z + 2, z + 3, Mat.red)
    }

    /// Tas de gravats soutenu : couches qui rétrécissent, éclats
    /// brique/pierre/terre, quelques planches posées dessus.
    private func vxRubblePile(_ x: Int, _ z: Int, _ w: Int, _ d: Int) {
        fill(x, x + w - 1, 5, 6, z, z + d - 1, Mat.stone)
        fill(x + 2, x + w - 3, 7, 8, z + 2, z + d - 3, Mat.brick)
        fill(x + 4, x + w - 5, 9, 10, z + 4, z + d - 5, Mat.stone)
        fill(x + 6, x + w - 7, 11, 11, z + 5, z + d - 6, Mat.dirt)
        var i = 0
        while i < 22 {
            let rx = x + Int(nextRandom() * Float(w))
            let rz = z + Int(nextRandom() * Float(d))
            let pick = nextRandom()
            putRaw(rx, 7, rz, pick < 0.4 ? Mat.brick
                : (pick < 0.8 ? Mat.concrete : Mat.dirt))
            i += 1
        }
        fill(x + 3, x + w - 6, 12, 12, z + d / 2, z + d / 2 + 2, Mat.wood)
        fill(x + 5, x + w - 8, 13, 13, z + d / 2, z + d / 2 + 1, Mat.woodDark)
        putRaw(x - 2, 5, z + 3, Mat.brick)
        putRaw(x + w + 1, 5, z + d - 4, Mat.stone)
        putRaw(x + 4, 5, z - 2, Mat.concrete)
    }

    /// Planches empilées sur tasseaux.
    private func vxPlankStack(_ x: Int, _ z: Int, _ length: Int) {
        fill(x + 2, x + 4, 5, 6, z, z + 9, Mat.woodDark)
        fill(x + length - 5, x + length - 3, 5, 6, z, z + 9, Mat.woodDark)
        var layer = 0
        while layer < 4 {
            let y = 7 + layer * 2
            fill(x, x + length - 1, y, y + 1, z, z + 3, Mat.wood)
            fill(x, x + length - 1, y, y + 1, z + 5, z + 8, Mat.wood)
            fill(x + 1, x + length - 2, y + 1, y + 1, z + 4, z + 4, Mat.woodDark)
            layer += 1
        }
    }



    /// Projecteur de chantier sur trépied, tête reliée au mât.
    private func vxFloodlight(_ x: Int, _ z: Int) {
        fill(x - 3, x - 2, 5, 8, z, z + 1, Mat.black)
        fill(x + 3, x + 4, 5, 8, z, z + 1, Mat.black)
        fill(x, x + 1, 5, 8, z + 4, z + 5, Mat.black)
        fill(x, x + 1, 9, 22, z, z + 1, Mat.black)
        fill(x - 4, x + 5, 23, 28, z, z + 2, Mat.black)
        fill(x - 3, x + 4, 24, 27, z + 2, z + 2, Mat.yellow)
        fill(x - 1, x + 2, 25, 26, z + 2, z + 2, Mat.white)
    }

    // MARK: - Allée privée, portail, composition depuis le spawn

    private func vxDrivewayAndGate() {
        // Jardinières et topiaires flanquant le portail piéton, hors
        // de l'ouverture (x215-230) et de l'allée (x215-230, z223+).
        // La cour pavée devant la villa reste vide : seuls le seuil
        // planté, deux lanternes et les haies de bordure subsistent.
        vxPlanter(196, 263, 14, 8, 5, Mat.terracotta, Mat.red)
        vxPlanter(238, 263, 14, 8, 5, Mat.terracotta, Mat.yellow)
        vxTopiary(202, 282, true)
        vxTopiary(246, 282, true)
        vxLamp(192, 292)
        vxLamp(258, 292)
        // Boîte aux lettres détaillée, côté est du portail, sur le
        // bord de l'allée (passage libre).
        fill(256, 257, 5, 13, 266, 267, Mat.black)
        fill(253, 260, 14, 19, 264, 269, Mat.blue)
        fill(253, 260, 20, 20, 264, 269, Mat.black)
        fill(255, 258, 16, 17, 269, 269, Mat.white)
        putRaw(260, 18, 267, Mat.red)
        // Haies basses en bordure nord de l'allée, voie centrale,
        // spawn et fuite entièrement dégagés.
        vxHedgeBlock(120, 266, 34, 6, 5, Mat.red)
        vxHedgeBlock(282, 266, 40, 6, 5, Mat.yellow)
    }

    private func vxCars() {
        // Trois voitures seulement, très espacées : deux visibles
        // aux deux bouts de l'allée privée (bord sud, voie nord
        // z273-296, spawn (222,299), dalles du portail (x215-230),
        // camion de fuite (x273-338) et portail est libres), la
        // troisième sous le carport des jardins sud.
        vxCar(110, 297, 0, Mat.blue, Mat.white, false)
        // Extrémité est de l'allée, bord sud : passage du portail
        // est (z280-310) libre par la voie nord, fuite dégagée.
        vxCar(356, 300, 0, Mat.white, Mat.blue, false)
        // Carport : remplacement sculpté de la voiture bleue
        // existante, même emprise, établi intact ; le reste du
        // carport et le portail est (z438-456) restent vides.
        vxCar(338, 438, 0, Mat.blue, Mat.white, true)
    }

    // MARK: - Chantier d'entretien : poche unique nord de l'aile est

    private func vxWorkYard() {
        // Tout le chantier tient ici, en poche latérale au nord de
        // l'aile est : conteneurs, échafaudage, palettes, planches,
        // gravats, caisse et barils. Plus rien sur l'allée privée
        // ni sous le carport, qui redeviennent des surfaces vides.
        // Conteneurs empilés alignés (le haut repose sur le bas),
        // aucune porte sur cette façade.
        vxContainer(334, 38, 5, Mat.blue)
        vxContainer(334, 38, 31, Mat.terracotta)
        // Échafaudage contre la façade nord de l'aile est (mur z96),
        // planchers et échelle, fenêtres en rénovation derrière.
        vxScaffold(338, 390, 88)
        // Stocks groupés entre conteneurs et échafaudage : palettes
        // à l'ouest, planches le long de l'échafaudage, gravats à
        // l'est, barils et projecteur au bout de la poche. Un
        // passage piéton subsiste au centre (x362-367, z64-87).
        vxPallet(336, 66, 5, Mat.brick)
        vxPallet(350, 66, 5, Mat.wood)
        vxPlankStack(336, 78, 28)
        vxRubblePile(368, 66, 20, 14)
        vxCrate(364, 80, 5, 7, Mat.wood)
        vxBarrel(390, 72, 5, Mat.blue)
        vxBarrel(390, 80, 5, Mat.yellow)
        vxCone(330, 80)
        vxFloodlight(398, 70)
    }

    // MARK: - Façade sud villa, piscine, terrasse

    private func vxVillaSouthPoolTerrace() {
        // Pots flanquant la terrasse, seuil de la porte d'entrée
        // (x217-230, z223+) entièrement libre. Terrasse et plage
        // piscine restent de grandes surfaces vides : un barbecue,
        // une guirlande, deux transats et un parasol, rien d'autre.
        vxPot(248, 228, 5, Mat.red)
        vxPot(328, 228, 5, Mat.yellow)
        // Barbecue détaillé à l'ouest de la terrasse, guirlande
        // unique sous la pergola.
        fill(268, 275, 6, 13, 228, 234, Mat.black)
        fill(268, 275, 14, 15, 228, 234, Mat.stone)
        fill(269, 274, 16, 16, 229, 233, Mat.black)
        fill(270, 273, 17, 17, 230, 232, Mat.red)
        fill(271, 272, 18, 20, 231, 231, Mat.concrete)
        vxStringLights(266, 232, 318, 232, 29)
        // Piscine calme : deux transats et un parasol sur la plage
        // nord-ouest, échelle déjà existante intacte, le reste de
        // la plage et l'eau sans aucun prop.
        vxLounger(119, 228, 5, Mat.blue)
        vxLounger(119, 244, 5, Mat.red)
        vxParasol(122, 240, 5, Mat.blue)
    }

    /// Guirlande : câble en marches adjacentes entre deux poteaux
    /// de pergola, ampoules jaunes pendues au câble (touchent le
    /// câble, aucun flottant).
    private func vxStringLights(_ x0: Int, _ z: Int, _ x1: Int,
                                _ z1: Int, _ topY: Int) {
        let span = x1 - x0
        var x = x0
        while x < x1 {
            let t = Float(x - x0) / Float(span)
            let sag = Int(4.0 * 4.0 * t * (1.0 - t))
            let y = topY - sag
            fill(x, x + 2, y, y, z, z1, Mat.black)
            if (x - x0) % 8 == 4 {
                putRaw(x + 1, y - 1, z, Mat.yellow)
                putRaw(x + 1, y - 2, z, Mat.yellow)
            }
            x += 2
        }
        fill(x1 - 1, x1, topY, topY, z, z1, Mat.black)
    }

    // MARK: - Cour est et aile est (sud)

    private func vxEastCourt() {
        // Bande est entre villa (x327), chemin de l'aile est
        // (x356-390) et haie est : un topiaire, un banc et la
        // végétation en bordures, sans toucher la porte sud de
        // l'aile est (x378-386, z178) ni les portails est
        // (z280-310, z438-456). Le centre de la cour reste vide.
        vxTopiary(340, 188, true)
        vxHedgeBlock(330, 210, 6, 20, 5, Mat.white)
        vxBench(330, 232, true)
        vxShrub(398, 238, 6, Mat.yellow)
        vxHedgeBlock(392, 210, 8, 22, 6, Mat.red)
    }

    // MARK: - Jardins sud : tennis, pool house, orangeraie

    private func vxSouthGardens() {
        // Jardins calmés : de grandes pelouses et surfaces vides,
        // quelques points focaux espacés, végétation en bordures.
        // Tennis : un seul banc hors des haies, centre du court
        // libre, ouverture est (z396-405) dégagée.
        vxBench(70, 322, true)
        // Une lanterne au sud de l'étang, accès du pont libre.
        vxLamp(206, 470)
        // Pool house : deux transats et un parasol à l'ouest de la
        // terrasse sud, porte sud (x244-252) et table existante
        // dégagées, reste de la terrasse vide.
        vxLounger(204, 410, 6, Mat.blue)
        vxLounger(212, 410, 6, Mat.white)
        vxParasol(216, 414, 6, Mat.red)
        vxPlanter(198, 328, 16, 7, 5, Mat.stone, Mat.red)
        // Orangeraie : jardinières en bordure nord seulement. Le
        // couloir ouest (x297-315) entre pool house et orangeraie
        // reste entièrement libre : c'est le seul accès à la porte
        // ouest (x316, z362-370), un arbuste à chaque bout le
        // fermait au joueur de 0,6 m (prouvé par simulation BFS).
        vxPlanter(322, 326, 20, 7, 5, Mat.terracotta, Mat.yellow)
        vxPlanter(362, 326, 20, 7, 5, Mat.terracotta, Mat.red)
        // Fontaine entre tennis et étang, hors du pont et de
        // l'ouverture du tennis : seul point focal du secteur.
        vxFountain(186, 446)
    }

    /// Fontaine de jardin : bassin pierre, eau, colonne, vasque
    /// haute soutenue par la colonne, jet en voxels d'eau reliés.
    private func vxFountain(_ cx: Int, _ cz: Int) {
        fill(cx - 9, cx + 9, 5, 7, cz - 9, cz + 9, Mat.stone)
        fill(cx - 7, cx + 7, 8, 8, cz - 7, cz + 7, Mat.water)
        fill(cx - 9, cx + 9, 8, 9, cz - 9, cz - 8, Mat.pavement)
        fill(cx - 9, cx + 9, 8, 9, cz + 8, cz + 9, Mat.pavement)
        fill(cx - 9, cx - 8, 8, 9, cz - 9, cz + 9, Mat.pavement)
        fill(cx + 8, cx + 9, 8, 9, cz - 9, cz + 9, Mat.pavement)
        fill(cx - 1, cx + 1, 8, 17, cz - 1, cz + 1, Mat.stone)
        fill(cx - 4, cx + 4, 18, 19, cz - 4, cz + 4, Mat.pavement)
        fill(cx - 3, cx + 3, 20, 20, cz - 3, cz + 3, Mat.water)
        fill(cx, cx, 20, 24, cz, cz, Mat.water)
        putRaw(cx, 25, cz, Mat.water)
        putRaw(cx - 2, 22, cz, Mat.water)
        putRaw(cx + 2, 22, cz, Mat.water)
        putRaw(cx, 22, cz - 2, Mat.water)
        putRaw(cx, 22, cz + 2, Mat.water)
        putRaw(cx - 3, 20, cz, Mat.water)
        putRaw(cx + 3, 20, cz, Mat.water)
        putRaw(cx, 20, cz - 3, Mat.water)
        putRaw(cx, 20, cz + 3, Mat.water)
    }

    // MARK: - Étang, verger

    private func vxPondOrchard() {
        // Étang calme : quelques roseaux espacés sur la margelle
        // pierre, un nénuphar relié à la margelle, un groupe de
        // rochers. Pont (x239-249, z424-470) et ses accès libres.
        var reed = 0
        while reed < 8 {
            let rx = 204 + reed * 11
            if rx < 232 || rx > 256 {
                fill(rx, rx + 1, 6, 13, 427, 428, Mat.hedge)
                putRaw(rx, 14, 427, Mat.terracotta)
                fill(rx + 4, rx + 5, 6, 11, 466, 467, Mat.leaves)
                putRaw(rx + 4, 12, 466, Mat.terracotta)
            }
            reed += 2
        }
        fill(198, 206, 5, 5, 432, 436, Mat.leaves)
        putRaw(203, 6, 434, Mat.red)
        vxRocks(298, 424, false)
        // Verger : deux fruitiers en bordure sud, une seule ruche,
        // clôture basse au sud (portail libre), pelouse vide.
        vxTree(88, 470, -4, Mat.yellow)
        vxTree(132, 470, -4, Mat.red)
        vxBeehive(52, 446)
        vxFenceX(40, 200, 474)
        vxFenceX(252, 400, 474)
    }

    /// Ruche : corps empilés blanc/jaune, toit, entrée sombre.
    private func vxBeehive(_ x: Int, _ z: Int) {
        fill(x, x + 7, 5, 6, z, z + 7, Mat.woodDark)
        fill(x, x + 7, 7, 11, z, z + 7, Mat.white)
        fill(x, x + 7, 12, 16, z, z + 7, Mat.yellow)
        fill(x - 1, x + 8, 17, 18, z - 1, z + 8, Mat.woodDark)
        fill(x + 3, x + 4, 7, 8, z + 7, z + 7, Mat.black)
    }


    // MARK: - Pelouses du domaine et prairie sud (ouest)

    private func vxLawnsAndPrairie() {
        // Nord de la villa et ouest du garage : quelques grands
        // arbres en bordure, pelouse centrale vide, hors des
        // bandes relief (x>=40, z>=40 ici).
        vxTree(70, 110, 6, Mat.red)
        vxPine(52, 70, 4)
        vxTree(150, 62, 2, Mat.white)
        vxPine(250, 58, 0)
        // Est de la villa, sud de l'aile est : un arbre et un
        // arbuste le long de la haie est, portails (z280-310) libres.
        vxTree(338, 246, -2, Mat.yellow)
        vxShrub(398, 326, 5, Mat.red)
        // Jardins sud, bordure ouest : pins et un arbre, tennis
        // et allées libres, pelouses vides.
        vxPine(44, 360, 0)
        vxPine(44, 410, 4)
        vxTree(52, 326, -4, Mat.white)
        // Prairie sud-ouest (z>483) : villa isolée dans la nature,
        // chemin de gravier du portail prolongé, clôture basse de
        // part et d'autre du chemin, arbres épars en bordures.
        vxFenceX(40, 206, 486)
        vxFenceX(246, 400, 486)
        vxTree(70, 516, 4, Mat.red)
        vxBirch(300, 520)
        vxTree(360, 512, 0, Mat.yellow)
        vxShrub(110, 500, 7, Mat.white)
        vxRocks(180, 536, true)
    }

    // MARK: - Dispersion nature déterministe (fleurs et herbes)

    /// Fleurs et touffes sur pelouse libre uniquement : vérifie le
    /// sol (grass en y4) et l'air au-dessus (y5) avant de poser,
    /// donc jamais sur une allée, un seuil ou un prop existant.
    private func vxScatterFlowers(_ x0: Int, _ x1: Int, _ z0: Int,
                                  _ z1: Int, _ count: Int) {
        for _ in 0..<count {
            let x = x0 + Int(nextRandom() * Float(x1 - x0 + 1))
            let z = z0 + Int(nextRandom() * Float(z1 - z0 + 1))
            if buildVoxel(x, 4, z) != Mat.grass { continue }
            if buildVoxel(x, 5, z) != Mat.air { continue }
            let pick = nextRandom()
            if pick < 0.35 {
                putRaw(x, 5, z, Mat.red)
            } else if pick < 0.6 {
                putRaw(x, 5, z, Mat.yellow)
            } else if pick < 0.8 {
                putRaw(x, 5, z, Mat.white)
            } else {
                putRaw(x, 5, z, Mat.leaves)
                if buildVoxel(x, 6, z) == Mat.air {
                    putRaw(x, 6, z, Mat.leaves)
                }
            }
        }
    }


    private func vxScatterNature() {
        // Fleurs et touffes clairsemées sur les pelouses (zones
        // choisies hors bâtiments/allées, le test grass+air écarte
        // tout le reste). Aucun débris épars : les surfaces pavées
        // et l'allée restent nettes.
        vxScatterFlowers(40, 405, 34, 92, 200)
        vxScatterFlowers(40, 112, 96, 258, 200)
        vxScatterFlowers(330, 405, 182, 270, 140)
        vxScatterFlowers(34, 405, 322, 476, 360)
        vxScatterFlowers(34, 405, 488, 540, 280)
    }
}
