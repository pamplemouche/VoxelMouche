import Foundation

// MARK: - Villa Côtière : extérieur et annexes
//
// Extension autonome, appelée par le coordinateur à l'échelle 1
// (buildScale = 1, offsets 0) : coordonnées voxel absolues de la
// grille 704 x 128 x 544, voxel = 0,1 m. Elle ne construit RIEN du
// complexe principal et ne touche ses emprises qu'au sol (y <= 4) :
//   garage    x70-200  z180-310      hall      x210-340 z180-310
//   résidence x350-530 z160-320      aile ado  x540-650 z180-300
//   cinéma    x350-450 z330-380      passerelle x202-208 z235-255
// Le sol général (terre y0-3, herbe y4) passe donc sous le complexe
// sans jamais écrire à y5 ou au-dessus dans ces emprises : l'ordre
// d'appel par rapport au builder du complexe est indifférent.
//
// Conventions : pieds extérieur y5 (sol y4), dalles d'annexes y5,
// pieds intérieur y6, murs y6-35 (épaisseur 2), toit y36-38.
// Tout est soutenu voxel à voxel, destructible, matériaux Mat.*
// existants, aucun métal/or/émeraude en masse (dureté 9).
//
// Emprises finales des annexes (ajustées pour éviter tout
// chevauchement, espaces vides entre bâtiments) :
//   circuit        anneau nord z35-75 x40-665 (2 chicanes),
//                  ouest x35-65 z75-454, est x655-685 z75-440,
//                  raccord sud z456-469 x35-214 (sous les piscines :
//                  le tracé z430-455 traversait les bassins),
//                  promenade sud z456-469 x301-570, liaison est
//                  z441-454 x551-685, bande piétonne z469-475
//                  x205-310 devant la boîte de nuit
//   cour           pavement x205-545 z321-432 (cinéma et jardin
//                  d'hiver posés dessus, 1 voiture, 2 jardinières,
//                  kiosque et tente), allées x205-214 / x541-554
//   atelier course x70-200  z320-375   piscines x70-210 z380-454
//   kiosque        x215-255 z335-370   tente    x300-390 z385-430
//   jardin d'hiver x460-540 z335-395   hangar   x440-550 z400-455
//   maison d'amis  x555-650 z320-395   son garage x555-610 z400-440
//   boîte de nuit  x215-300 z438-468   poste de garde x35-82 z455-485
//   aire d'arrivée x35-145  z455-489 (asphalte, spawn suggéré
//                  voxel x105 z480, pieds y5, devant la barrière)
//   quai           x420-570 z455-475   bateau   x470-545 z478-505
//   plage          sable z470-489      mer      z490-543, eau y4,
//                  chenal marina x455-565 z476-489
//
// Ouvertures de portes piétonnes des annexes (vides, 9 x 22,
// baseY 6, hauteur 22 ; axis .x = ouverture étalée en x, épaisseur
// en z ; axis .z = étalée en z, épaisseur en x ; aucun prop dans
// l'arc d'ouverture, panneaux d'alarme décalés hors battant) :
//   Atelier course   axis .x span x82-90   wall z374-375 style .wood
//   Maison d'amis    axis .z span z370-378 wall x555-556 style .darkWood
//   Jardin d'hiver   axis .z span z360-368 wall x460-461 style .glass
//   Poste de garde   axis .z span z464-472 wall x81-82   style .glass
//   Boîte de nuit    axis .x span x250-258 wall z467-468 style .darkWood
//   Hangar bateaux   axis .x span x452-460 wall z454-455 style .wood
// Grandes ouvertures sans battant interactif :
//   atelier sud x115-175 z374-375 y6-29 (ouverte),
//   hangar sud x475-530 z454-455 y6-31 (ouverte, face quai/mer),
//   garage maison d'amis sud x565-600 z439-440 y6-27 (panneaux
//   fermés destructibles, voiture de luxe visible après casse).
//
// Tableaux décoratifs (cadre + toile, 14 x 10) :
//   atelier mur nord intérieur x122-135 y14-23 z322,
//   poste de garde mur nord intérieur x50-63 y16-25 z457,
//   boîte de nuit mur ouest intérieur x217 y14-23 z448-461,
//   tente sur chevalet x338-351 y12-21 z398 (face sud).
// Panneaux Mat.alarm aux entrées : atelier x104-106 z376,
// maison d'amis x612-614 z396, jardin d'hiver x514-516 z396,
// poste de garde x60-62 z486, boîte de nuit x272-274 z469,
// hangar x535-537 z456 (tous y14-17).

extension World {

    func buildVillaCotiereExterior(variant: Int) {
        let v = ((variant % 3) + 3) % 3
        let accent: UInt8 = [Mat.red, Mat.blue, Mat.terracotta][v]
        let accent2: UInt8 = [Mat.yellow, Mat.white, Mat.emerald][v]

        vxEGroundAndSea()
        vxECircuitAndRoads()
        vxECourtyard()
        vxEPools(accent: accent)
        vxERaceWorkshop(accent: accent)
        vxEGazeboAndTent(accent: accent, accent2: accent2)
        vxEWinterGarden(accent: accent)
        vxEHangarAndBoat(accent: accent)
        vxEGuestHouse(accent: accent)
        vxENightclub(accent: accent, accent2: accent2)
        vxEGuardPost()
        vxEConstructionVehicles(accent: accent)
        vxEVegetationAndFences()
    }

    // MARK: - Helpers génériques (préfixe vxE, fichier autonome)

    /// Périmètre de murs d'épaisseur 2 (faces extérieures incluses).
    private func vxEWalls(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                          _ y0: Int, _ y1: Int, _ m: UInt8) {
        fill(x0, x1, y0, y1, z0, z0 + 1, m)
        fill(x0, x1, y0, y1, z1 - 1, z1, m)
        fill(x0, x0 + 1, y0, y1, z0, z1, m)
        fill(x1 - 1, x1, y0, y1, z0, z1, m)
    }

    /// Coque d'annexe 1 niveau : dalle y5, murs y6-35, toit plat
    /// y36 + acrotère y37-38, bande de soubassement optionnelle.
    private func vxEShell(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                          wall: UInt8, base: UInt8, roofMat: UInt8,
                          slab: UInt8) {
        fill(x0, x1, 5, 5, z0, z1, slab)
        vxEWalls(x0, x1, z0, z1, 6, 35, wall)
        if base != wall {
            vxEWalls(x0, x1, z0, z1, 6, 9, base)
        }
        fill(x0, x1, 36, 36, z0, z1, roofMat)
        vxEWalls(x0, x1, z0, z1, 37, 38, roofMat)
        // Corniche claire sous le toit, lisible de loin.
        vxEWalls(x0, x1, z0, z1, 34, 35, Mat.wallWhite)
    }

    /// Fenêtre dans un mur nord/sud (épaisseur z0-z1) : cadre
    /// woodDark, verre, croisillon si large. Ne touche pas y6-13.
    private func vxEWindowZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                            _ z0: Int, _ z1: Int) {
        fill(x0, x1, y0, y1, z0, z1, Mat.woodDark)
        fill(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z0, z1, Mat.glass)
        if x1 - x0 >= 14 {
            let mid = (x0 + x1) / 2
            fill(mid, mid, y0 + 1, y1 - 1, z0, z1, Mat.woodDark)
        }
        fill(x0 - 1, x1 + 1, y0 - 1, y0 - 1, z0, z1, Mat.marble)
    }

    /// Fenêtre dans un mur est/ouest (épaisseur x0-x1).
    private func vxEWindowX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int,
                            _ x0: Int, _ x1: Int) {
        fill(x0, x1, y0, y1, z0, z1, Mat.woodDark)
        fill(x0, x1, y0 + 1, y1 - 1, z0 + 1, z1 - 1, Mat.glass)
        if z1 - z0 >= 14 {
            let mid = (z0 + z1) / 2
            fill(x0, x1, y0 + 1, y1 - 1, mid, mid, Mat.woodDark)
        }
        fill(x0, x1, y0 - 1, y0 - 1, z0 - 1, z1 + 1, Mat.marble)
    }

    /// Ouverture piétonne vide 9 x 22, baseY 6, mur nord/sud.
    /// Linteau bois au-dessus (y28), rien dans l'ouverture.
    private func vxEDoorZ(_ span0: Int, _ z0: Int, _ z1: Int) {
        fill(span0, span0 + 8, 6, 27, z0, z1, Mat.air)
        fill(span0 - 1, span0 + 9, 28, 28, z0, z1, Mat.woodDark)
    }

    /// Ouverture piétonne vide 9 x 22, baseY 6, mur est/ouest.
    private func vxEDoorX(_ span0: Int, _ x0: Int, _ x1: Int) {
        fill(x0, x1, 6, 27, span0, span0 + 8, Mat.air)
        fill(x0, x1, 28, 28, span0 - 1, span0 + 9, Mat.woodDark)
    }

    /// Panneau d'alarme 3 x 4 plaqué sur une face nord/sud (z fixe).
    private func vxEAlarmZ(_ x: Int, _ z: Int) {
        fill(x, x + 2, 14, 17, z, z, Mat.alarm)
        fill(x + 1, x + 1, 18, 18, z, z, Mat.black)
    }

    /// Tableau 14 x 10 sur face nord/sud : cadre doré/bois, ciel,
    /// soleil, collines, mer. (x, y) = coin bas-gauche de la toile.
    private func vxEPaintingZ(_ x: Int, _ y: Int, _ z: Int,
                              _ accent: UInt8) {
        fill(x - 1, x + 14, y - 1, y + 10, z, z, Mat.woodDark)
        fill(x, x + 13, y, y + 9, z, z, Mat.blue)
        fill(x, x + 13, y, y + 2, z, z, Mat.leaves)
        fill(x, x + 13, y + 3, y + 3, z, z, Mat.poolTile)
        fill(x + 9, x + 11, y + 6, y + 8, z, z, Mat.yellow)
        fill(x + 2, x + 5, y + 1, y + 4, z, z, accent)
        fill(x - 1, x + 14, y + 10, y + 10, z, z, Mat.gold)
    }

    /// Tableau 14 x 10 sur face est/ouest (x fixe, étalé en z).
    private func vxEPaintingX(_ z: Int, _ y: Int, _ x: Int,
                              _ accent: UInt8) {
        fill(x, x, y - 1, y + 10, z - 1, z + 14, Mat.woodDark)
        fill(x, x, y, y + 9, z, z + 13, Mat.blue)
        fill(x, x, y, y + 2, z, z + 13, Mat.leaves)
        fill(x, x, y + 3, y + 3, z, z + 13, Mat.poolTile)
        fill(x, x, y + 6, y + 8, z + 9, z + 11, Mat.yellow)
        fill(x, x, y + 1, y + 4, z + 2, z + 5, accent)
        fill(x, x, y + 10, y + 10, z - 1, z + 14, Mat.gold)
    }

    private func vxECrate(_ x: Int, _ z: Int, _ baseY: Int, _ s: Int) {
        fill(x, x + s - 1, baseY, baseY + s - 1, z, z + s - 1, Mat.wood)
        fill(x, x + s - 1, baseY + s - 1, baseY + s - 1, z, z, Mat.woodDark)
        fill(x, x + s - 1, baseY + s - 1, baseY + s - 1,
             z + s - 1, z + s - 1, Mat.woodDark)
        fill(x, x, baseY, baseY + s - 1, z, z + s - 1, Mat.woodDark)
        fill(x + s - 1, x + s - 1, baseY, baseY + s - 1,
             z, z + s - 1, Mat.woodDark)
    }

    private func vxEBarrel(_ x: Int, _ z: Int, _ baseY: Int, _ m: UInt8) {
        fill(x, x + 5, baseY, baseY + 8, z, z + 5, m)
        fill(x, x + 5, baseY + 2, baseY + 2, z, z + 5, Mat.black)
        fill(x, x + 5, baseY + 6, baseY + 6, z, z + 5, Mat.black)
        fill(x + 1, x + 4, baseY + 9, baseY + 9, z + 1, z + 4, Mat.metal)
    }

    /// Pile de pneus : anneaux noirs 7 x 7, 3 couches.
    private func vxETyreStack(_ x: Int, _ z: Int, _ baseY: Int) {
        for layer in 0..<3 {
            let y = baseY + layer * 3
            fill(x, x + 6, y, y + 2, z, z + 6, Mat.black)
            fill(x + 2, x + 4, y, y + 2, z + 2, z + 4, Mat.air)
        }
    }

    private func vxEChair(_ x: Int, _ z: Int, _ baseY: Int, _ m: UInt8) {
        fill(x, x + 4, baseY + 4, baseY + 4, z, z + 4, m)
        fill(x, x, baseY, baseY + 3, z, z, Mat.woodDark)
        fill(x + 4, x + 4, baseY, baseY + 3, z, z, Mat.woodDark)
        fill(x, x, baseY, baseY + 3, z + 4, z + 4, Mat.woodDark)
        fill(x + 4, x + 4, baseY, baseY + 3, z + 4, z + 4, Mat.woodDark)
        fill(x, x + 4, baseY + 5, baseY + 9, z, z, m)
    }

    /// Table ronde : plateau cylindrique + pied central.
    private func vxERoundTable(_ cx: Int, _ cz: Int, _ baseY: Int,
                               _ r: Int, _ top: UInt8) {
        fill(cx - 1, cx + 1, baseY, baseY + 6, cz - 1, cz + 1,
             Mat.woodDark)
        for dz in -r...r {
            for dx in -r...r {
                if dx * dx + dz * dz <= r * r {
                    putRaw(cx + dx, baseY + 7, cz + dz, top)
                }
            }
        }
    }

    private func vxELampPost(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x, x + 1, baseY, baseY + 16, z, z + 1, Mat.black)
        fill(x - 1, x + 2, baseY + 17, baseY + 18, z - 1, z + 2,
             Mat.yellow)
        fill(x - 2, x + 3, baseY + 19, baseY + 19, z - 2, z + 3,
             Mat.black)
    }

    // MARK: - Véhicules props (destructibles, silhouettes lisibles)
    //
    // Repère local : u le long du véhicule (0 = arrière, len-1 =
    // avant), v en travers (0..wid-1). dir : 0 avant +x, 1 avant -x,
    // 2 avant +z, 3 avant -z. (ox, oz) = coin min de l'emprise.

    private func vxEVehBox(_ ox: Int, _ oz: Int, _ dir: Int,
                           _ len: Int, _ wid: Int,
                           _ u0: Int, _ u1: Int, _ y0: Int, _ y1: Int,
                           _ v0: Int, _ v1: Int, _ m: UInt8) {
        var u = u0
        while u <= u1 {
            var v = v0
            while v <= v1 {
                var x = ox
                var z = oz
                if dir == 0 { x = ox + u; z = oz + v }
                if dir == 1 { x = ox + (len - 1 - u); z = oz + v }
                if dir == 2 { x = ox + v; z = oz + u }
                if dir == 3 { x = ox + v; z = oz + (len - 1 - u) }
                fill(x, x, y0, y1, z, z, m)
                v += 1
            }
            u += 1
        }
    }

    private func vxEWheel(_ ox: Int, _ oz: Int, _ dir: Int,
                          _ len: Int, _ wid: Int, _ u: Int, _ v: Int,
                          _ baseY: Int, _ r: Int) {
        vxEVehBox(ox, oz, dir, len, wid, u, u + r * 2, baseY,
                  baseY + r * 2, v, v + 2, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, u + r - 1, u + r + 1,
                  baseY + r - 1, baseY + r + 1, v, v + 2, Mat.metal)
    }

    /// Voiture 45 x 18 : caisse profilée, habitacle vitré, roues,
    /// phares/feux, rétros, aileron si sport, bande centrale.
    /// wheels = false : voiture de course sur chandelles (baseY =
    /// dessus des chandelles posées par l'appelant).
    private func vxECar(_ ox: Int, _ oz: Int, _ dir: Int, _ baseY: Int,
                        _ body: UInt8, _ sport: Bool, _ wheels: Bool) {
        let len = 45
        let wid = 18
        // Caisse basse, museau et arrière effilés par paliers.
        vxEVehBox(ox, oz, dir, len, wid, 2, 42, baseY + 2, baseY + 5,
                  1, 16, body)
        vxEVehBox(ox, oz, dir, len, wid, 0, 3, baseY + 3, baseY + 5,
                  2, 15, body)
        vxEVehBox(ox, oz, dir, len, wid, 41, 44, baseY + 2, baseY + 4,
                  2, 15, body)
        vxEVehBox(ox, oz, dir, len, wid, 43, 44, baseY + 2, baseY + 3,
                  3, 14, body)
        // Bas de caisse sombre et bande de course.
        vxEVehBox(ox, oz, dir, len, wid, 2, 42, baseY + 2, baseY + 2,
                  0, 17, Mat.black)
        if sport {
            vxEVehBox(ox, oz, dir, len, wid, 2, 42, baseY + 6,
                      baseY + 6, 7, 10, Mat.white)
        }
        // Capot et coffre.
        vxEVehBox(ox, oz, dir, len, wid, 30, 40, baseY + 6, baseY + 6,
                  2, 15, body)
        vxEVehBox(ox, oz, dir, len, wid, 3, 12, baseY + 6, baseY + 6,
                  2, 15, body)
        // Habitacle : vitres, montants, toit.
        vxEVehBox(ox, oz, dir, len, wid, 13, 29, baseY + 7, baseY + 10,
                  2, 15, Mat.glass)
        vxEVehBox(ox, oz, dir, len, wid, 13, 14, baseY + 7, baseY + 11,
                  2, 3, body)
        vxEVehBox(ox, oz, dir, len, wid, 13, 14, baseY + 7, baseY + 11,
                  14, 15, body)
        vxEVehBox(ox, oz, dir, len, wid, 28, 29, baseY + 7, baseY + 11,
                  2, 3, body)
        vxEVehBox(ox, oz, dir, len, wid, 28, 29, baseY + 7, baseY + 11,
                  14, 15, body)
        vxEVehBox(ox, oz, dir, len, wid, 20, 21, baseY + 7, baseY + 11,
                  2, 2, body)
        vxEVehBox(ox, oz, dir, len, wid, 20, 21, baseY + 7, baseY + 11,
                  15, 15, body)
        vxEVehBox(ox, oz, dir, len, wid, 14, 28, baseY + 11, baseY + 11,
                  2, 15, body)
        vxEVehBox(ox, oz, dir, len, wid, 15, 27, baseY + 12, baseY + 12,
                  3, 14, body)
        // Pare-brise et lunette inclinés par paliers.
        vxEVehBox(ox, oz, dir, len, wid, 29, 30, baseY + 7, baseY + 8,
                  3, 14, Mat.glass)
        vxEVehBox(ox, oz, dir, len, wid, 12, 13, baseY + 7, baseY + 8,
                  3, 14, Mat.glass)
        // Phares, feux, calandre, plaques, rétros, échappement.
        vxEVehBox(ox, oz, dir, len, wid, 44, 44, baseY + 4, baseY + 5,
                  2, 5, Mat.yellow)
        vxEVehBox(ox, oz, dir, len, wid, 44, 44, baseY + 4, baseY + 5,
                  12, 15, Mat.yellow)
        vxEVehBox(ox, oz, dir, len, wid, 44, 44, baseY + 2, baseY + 3,
                  6, 11, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, 0, 0, baseY + 4, baseY + 5,
                  2, 5, Mat.red)
        vxEVehBox(ox, oz, dir, len, wid, 0, 0, baseY + 4, baseY + 5,
                  12, 15, Mat.red)
        vxEVehBox(ox, oz, dir, len, wid, 27, 29, baseY + 8, baseY + 9,
                  0, 1, body)
        vxEVehBox(ox, oz, dir, len, wid, 27, 29, baseY + 8, baseY + 9,
                  16, 17, body)
        vxEVehBox(ox, oz, dir, len, wid, 0, 1, baseY + 2, baseY + 2,
                  13, 14, Mat.metal)
        // Portières suggérées par un joint sombre.
        vxEVehBox(ox, oz, dir, len, wid, 15, 15, baseY + 3, baseY + 6,
                  1, 1, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, 15, 15, baseY + 3, baseY + 6,
                  16, 16, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, 26, 26, baseY + 3, baseY + 6,
                  1, 1, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, 26, 26, baseY + 3, baseY + 6,
                  16, 16, Mat.black)
        if sport {
            // Aileron arrière sur deux pieds.
            vxEVehBox(ox, oz, dir, len, wid, 1, 3, baseY + 7, baseY + 9,
                      3, 4, Mat.black)
            vxEVehBox(ox, oz, dir, len, wid, 1, 3, baseY + 7, baseY + 9,
                      13, 14, Mat.black)
            vxEVehBox(ox, oz, dir, len, wid, 0, 4, baseY + 10,
                      baseY + 10, 1, 16, Mat.black)
        }
        if wheels {
            vxEWheel(ox, oz, dir, len, wid, 5, 0, baseY, 3)
            vxEWheel(ox, oz, dir, len, wid, 5, 15, baseY, 3)
            vxEWheel(ox, oz, dir, len, wid, 33, 0, baseY, 3)
            vxEWheel(ox, oz, dir, len, wid, 33, 15, baseY, 3)
        }
    }

    /// Cabine de camion/utilitaire partagée (avant en u haut),
    /// hauteur 22 voxels (2,2 m) : au-dessus du joueur (1,8 m),
    /// cohérente avec le van de référence Teardown (53 x 21).
    private func vxETruckCab(_ ox: Int, _ oz: Int, _ dir: Int,
                             _ len: Int, _ wid: Int, _ baseY: Int,
                             _ u0: Int, _ body: UInt8) {
        vxEVehBox(ox, oz, dir, len, wid, u0, len - 1, baseY + 3,
                  baseY + 10, 1, wid - 2, body)
        vxEVehBox(ox, oz, dir, len, wid, u0 + 2, len - 3, baseY + 11,
                  baseY + 20, 1, wid - 2, body)
        vxEVehBox(ox, oz, dir, len, wid, len - 3, len - 3, baseY + 13,
                  baseY + 19, 2, wid - 3, Mat.glass)
        vxEVehBox(ox, oz, dir, len, wid, u0 + 4, len - 5, baseY + 13,
                  baseY + 19, 1, 1, Mat.glass)
        vxEVehBox(ox, oz, dir, len, wid, u0 + 4, len - 5, baseY + 13,
                  baseY + 19, wid - 2, wid - 2, Mat.glass)
        vxEVehBox(ox, oz, dir, len, wid, u0 + 1, len - 2, baseY + 21,
                  baseY + 21, 1, wid - 2, body)
        vxEVehBox(ox, oz, dir, len, wid, len - 1, len - 1, baseY + 4,
                  baseY + 6, 2, 5, Mat.yellow)
        vxEVehBox(ox, oz, dir, len, wid, len - 1, len - 1, baseY + 4,
                  baseY + 6, wid - 6, wid - 3, Mat.yellow)
        vxEVehBox(ox, oz, dir, len, wid, len - 1, len - 1, baseY + 3,
                  baseY + 3, 3, wid - 4, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, len - 4, len - 2, baseY + 14,
                  baseY + 17, 0, 0, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, len - 4, len - 2, baseY + 14,
                  baseY + 17, wid - 1, wid - 1, Mat.black)
    }

    /// Camion-benne 60 x 20 x 22 (6,0 x 2,0 x 2,2 m), benne chargée.
    private func vxEDumpTruck(_ ox: Int, _ oz: Int, _ dir: Int,
                              _ baseY: Int, _ body: UInt8) {
        let len = 60
        let wid = 20
        vxEVehBox(ox, oz, dir, len, wid, 2, 57, baseY + 4, baseY + 5,
                  3, 16, Mat.black)
        vxETruckCab(ox, oz, dir, len, wid, baseY, 44, body)
        // Benne : parois, fond, hayon, renforts, chargement.
        vxEVehBox(ox, oz, dir, len, wid, 1, 42, baseY + 6, baseY + 6,
                  1, 18, Mat.metal)
        vxEVehBox(ox, oz, dir, len, wid, 1, 42, baseY + 7, baseY + 19,
                  1, 2, body)
        vxEVehBox(ox, oz, dir, len, wid, 1, 42, baseY + 7, baseY + 19,
                  17, 18, body)
        vxEVehBox(ox, oz, dir, len, wid, 1, 2, baseY + 7, baseY + 19,
                  1, 18, body)
        vxEVehBox(ox, oz, dir, len, wid, 41, 42, baseY + 7, baseY + 20,
                  1, 18, body)
        var u = 6
        while u <= 38 {
            vxEVehBox(ox, oz, dir, len, wid, u, u + 1, baseY + 7,
                      baseY + 19, 0, 0, Mat.black)
            vxEVehBox(ox, oz, dir, len, wid, u, u + 1, baseY + 7,
                      baseY + 19, 19, 19, Mat.black)
            u += 8
        }
        vxEVehBox(ox, oz, dir, len, wid, 4, 39, baseY + 17, baseY + 19,
                  3, 16, Mat.dirt)
        vxEVehBox(ox, oz, dir, len, wid, 10, 33, baseY + 20, baseY + 20,
                  5, 14, Mat.dirt)
        vxEVehBox(ox, oz, dir, len, wid, 16, 27, baseY + 21, baseY + 21,
                  7, 12, Mat.sand)
        vxEWheel(ox, oz, dir, len, wid, 6, 0, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 6, 17, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 17, 0, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 17, 17, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 47, 0, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 47, 17, baseY, 4)
    }

    /// Toupie béton 60 x 20 : tambour incliné par paliers, goulotte.
    private func vxEMixer(_ ox: Int, _ oz: Int, _ dir: Int,
                          _ baseY: Int, _ body: UInt8) {
        let len = 60
        let wid = 20
        vxEVehBox(ox, oz, dir, len, wid, 2, 57, baseY + 4, baseY + 5,
                  3, 16, Mat.black)
        vxETruckCab(ox, oz, dir, len, wid, baseY, 44, body)
        // Tambour : sections de plus en plus larges puis cône arrière.
        let sections: [(Int, Int, Int)] = [
            (36, 40, 5), (29, 35, 7), (20, 28, 8), (12, 19, 7),
            (6, 11, 5), (2, 5, 3)
        ]
        for s in sections {
            let half = s.2
            vxEVehBox(ox, oz, dir, len, wid, s.0, s.1, baseY + 13 - half,
                      baseY + 13 + half, 10 - half, 9 + half, Mat.white)
            vxEVehBox(ox, oz, dir, len, wid, s.0, s.0, baseY + 13 - half,
                      baseY + 13 + half, 10 - half, 9 + half, body)
        }
        // Supports du tambour et goulotte arrière inclinée.
        vxEVehBox(ox, oz, dir, len, wid, 34, 37, baseY + 6, baseY + 12,
                  4, 15, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, 8, 11, baseY + 6, baseY + 10,
                  5, 14, Mat.black)
        var i = 0
        while i < 8 {
            vxEVehBox(ox, oz, dir, len, wid, 1 - i / 2, 1 - i / 2,
                      baseY + 12 - i, baseY + 12 - i, 8, 11, Mat.metal)
            i += 1
        }
        vxEWheel(ox, oz, dir, len, wid, 8, 0, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 8, 17, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 19, 0, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 19, 17, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 47, 0, baseY, 4)
        vxEWheel(ox, oz, dir, len, wid, 47, 17, baseY, 4)
    }

    /// Camionnette 53 x 21 x 22 (5,3 x 2,1 x 2,2 m) : dimensions
    /// exactes du Van de référence Teardown, caisse fermée et
    /// portes arrière.
    private func vxEVan(_ ox: Int, _ oz: Int, _ dir: Int, _ baseY: Int,
                        _ body: UInt8) {
        let len = 53
        let wid = 21
        vxEVehBox(ox, oz, dir, len, wid, 1, 38, baseY + 3, baseY + 19,
                  1, 19, body)
        vxEVehBox(ox, oz, dir, len, wid, 1, 38, baseY + 20, baseY + 20,
                  1, 19, Mat.white)
        vxEVehBox(ox, oz, dir, len, wid, 1, 1, baseY + 5, baseY + 18,
                  10, 10, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, 4, 35, baseY + 9, baseY + 9,
                  1, 1, Mat.black)
        vxEVehBox(ox, oz, dir, len, wid, 4, 35, baseY + 9, baseY + 9,
                  19, 19, Mat.black)
        vxETruckCab(ox, oz, dir, len, wid, baseY, 39, body)
        vxEWheel(ox, oz, dir, len, wid, 6, 0, baseY, 3)
        vxEWheel(ox, oz, dir, len, wid, 6, 18, baseY, 3)
        vxEWheel(ox, oz, dir, len, wid, 42, 0, baseY, 3)
        vxEWheel(ox, oz, dir, len, wid, 42, 18, baseY, 3)
    }

    /// Mini-pelle : chenilles, tourelle, flèche + balancier + godet
    /// déployés vers +x (emprise x..x+47, z..z+21).
    private func vxEExcavator(_ x: Int, _ z: Int, _ baseY: Int,
                              _ body: UInt8) {
        fill(x, x + 21, baseY, baseY + 4, z, z + 4, Mat.black)
        fill(x, x + 21, baseY, baseY + 4, z + 16, z + 20, Mat.black)
        fill(x + 2, x + 19, baseY + 5, baseY + 6, z + 2, z + 18,
             Mat.black)
        // Tourelle et cabine vitrée.
        fill(x + 3, x + 20, baseY + 7, baseY + 13, z + 3, z + 17, body)
        fill(x + 12, x + 20, baseY + 14, baseY + 20, z + 3, z + 11, body)
        fill(x + 13, x + 19, baseY + 15, baseY + 19, z + 4, z + 10,
             Mat.glass)
        fill(x + 11, x + 21, baseY + 21, baseY + 21, z + 2, z + 12, body)
        fill(x + 3, x + 9, baseY + 14, baseY + 16, z + 5, z + 15,
             Mat.black)
        // Flèche diagonale, balancier redescendant, godet au sol.
        var i = 0
        while i < 14 {
            fill(x + 20 + i, x + 22 + i, baseY + 12 + i, baseY + 14 + i,
                 z + 13, z + 16, body)
            i += 1
        }
        i = 0
        while i < 12 {
            fill(x + 34 + i, x + 36 + i, baseY + 25 - i * 2,
                 baseY + 27 - i * 2, z + 13, z + 16, body)
            i += 1
        }
        fill(x + 43, x + 47, baseY, baseY + 5, z + 11, z + 18, Mat.black)
        fill(x + 43, x + 47, baseY + 6, baseY + 6, z + 11, z + 18,
             Mat.metal)
        fill(x + 44, x + 46, baseY + 1, baseY + 4, z + 12, z + 17,
             Mat.dirt)
    }

    /// Chargeur frontal : grandes roues, cabine, bras, godet avant
    /// vers +x (emprise x..x+51, z..z+21).
    private func vxELoader(_ x: Int, _ z: Int, _ baseY: Int,
                           _ body: UInt8) {
        fill(x + 4, x + 34, baseY + 6, baseY + 11, z + 3, z + 17, body)
        fill(x + 4, x + 14, baseY + 12, baseY + 16, z + 4, z + 16,
             Mat.black)
        // Cabine vitrée.
        fill(x + 16, x + 27, baseY + 12, baseY + 21, z + 4, z + 16, body)
        fill(x + 17, x + 26, baseY + 14, baseY + 20, z + 5, z + 15,
             Mat.glass)
        fill(x + 15, x + 28, baseY + 22, baseY + 22, z + 3, z + 17, body)
        // Roues avant/arrière.
        for wx in [x + 6, x + 26] {
            fill(wx, wx + 10, baseY, baseY + 10, z, z + 3, Mat.black)
            fill(wx, wx + 10, baseY, baseY + 10, z + 17, z + 20,
                 Mat.black)
            fill(wx + 4, wx + 6, baseY + 4, baseY + 6, z, z + 3, Mat.metal)
            fill(wx + 4, wx + 6, baseY + 4, baseY + 6, z + 17, z + 20,
                 Mat.metal)
        }
        // Bras relevés et godet chargé de sable.
        var i = 0
        while i < 12 {
            fill(x + 30 + i, x + 32 + i, baseY + 12 + i / 2,
                 baseY + 14 + i / 2, z + 2, z + 4, body)
            fill(x + 30 + i, x + 32 + i, baseY + 12 + i / 2,
                 baseY + 14 + i / 2, z + 16, z + 18, body)
            i += 1
        }
        fill(x + 42, x + 51, baseY + 8, baseY + 15, z + 1, z + 19,
             Mat.black)
        fill(x + 43, x + 50, baseY + 16, baseY + 17, z + 3, z + 17,
             Mat.sand)
        fill(x + 51, x + 51, baseY + 7, baseY + 7, z + 1, z + 19,
             Mat.metal)
    }

    /// Nacelle : châssis sur stabilisateurs, flèche télescopique
    /// diagonale, panier en hauteur (emprise x..x+44, z..z+19).
    private func vxEBoomLift(_ x: Int, _ z: Int, _ baseY: Int,
                             _ body: UInt8) {
        fill(x, x + 27, baseY + 4, baseY + 8, z + 3, z + 15, body)
        fill(x + 2, x + 10, baseY + 9, baseY + 13, z + 5, z + 13,
             Mat.black)
        for wx in [x + 3, x + 19] {
            fill(wx, wx + 6, baseY, baseY + 6, z + 1, z + 3, Mat.black)
            fill(wx, wx + 6, baseY, baseY + 6, z + 15, z + 17, Mat.black)
        }
        // Stabilisateurs déployés.
        fill(x + 1, x + 3, baseY, baseY + 4, z, z + 2, Mat.metal)
        fill(x + 1, x + 3, baseY, baseY + 4, z + 16, z + 18, Mat.metal)
        fill(x + 24, x + 26, baseY, baseY + 4, z, z + 2, Mat.metal)
        fill(x + 24, x + 26, baseY, baseY + 4, z + 16, z + 18, Mat.metal)
        // Tourelle et flèche en deux sections.
        fill(x + 11, x + 18, baseY + 9, baseY + 14, z + 5, z + 13, body)
        var i = 0
        while i < 16 {
            fill(x + 17 + i, x + 19 + i, baseY + 14 + i, baseY + 16 + i,
                 z + 7, z + 11, body)
            i += 1
        }
        i = 0
        while i < 10 {
            fill(x + 31 + i, x + 32 + i, baseY + 29 + i, baseY + 30 + i,
                 z + 8, z + 10, Mat.white)
            i += 1
        }
        // Panier : plancher, garde-corps, console.
        fill(x + 38, x + 44, baseY + 38, baseY + 38, z + 4, z + 14,
             Mat.metal)
        fill(x + 38, x + 44, baseY + 39, baseY + 43, z + 4, z + 4, body)
        fill(x + 38, x + 44, baseY + 39, baseY + 43, z + 14, z + 14, body)
        fill(x + 38, x + 38, baseY + 39, baseY + 43, z + 4, z + 14, body)
        fill(x + 44, x + 44, baseY + 39, baseY + 43, z + 4, z + 14, body)
        fill(x + 39, x + 43, baseY + 40, baseY + 42, z + 5, z + 13,
             Mat.air)
        fill(x + 42, x + 43, baseY + 39, baseY + 41, z + 8, z + 10,
             Mat.black)
    }

    // MARK: - Sol général, plage, mer

    private func vxEGroundAndSea() {
        // Terre y0-3, herbe y4 partout (sol sous le complexe inclus).
        fill(0, 703, 0, 3, 0, 543, Mat.dirt)
        fill(0, 703, 4, 4, 0, 543, Mat.grass)
        // Pelouses calmes : taches de terre battue à fleur de sol,
        // hors emprises réservées et hors circuit.
        let patches: [(Int, Int, Int, Int)] = [
            (90, 150, 120, 145), (240, 320, 95, 130), (430, 510, 100, 140),
            (580, 640, 105, 125), (90, 180, 130, 160), (560, 645, 130, 165)
        ]
        for p in patches {
            fill(p.0, p.1, 4, 4, p.2, p.3, Mat.dirt)
            fill(p.0 + 6, p.1 - 6, 4, 4, p.2 + 4, p.3 - 4, Mat.grass)
        }
        // Plage de sable z470-489 (les surfaces dures la recouvrent
        // ensuite : arrivée, quai, promenade, baie de stationnement).
        fill(0, 703, 3, 4, 470, 489, Mat.sand)
        fill(0, 703, 4, 4, 466, 469, Mat.sand)
        // Mer z490-543 : surface d'eau y4 (non solide), fond de sable
        // en pente douce, sortie à pied partout.
        fill(0, 703, 0, 0, 490, 543, Mat.dirt)
        fill(0, 703, 1, 3, 490, 505, Mat.sand)
        fill(0, 703, 4, 4, 490, 505, Mat.water)
        fill(0, 703, 1, 2, 506, 525, Mat.sand)
        fill(0, 703, 3, 4, 506, 525, Mat.water)
        fill(0, 703, 1, 1, 526, 543, Mat.sand)
        fill(0, 703, 2, 4, 526, 543, Mat.water)
        // Chenal de marina devant le hangar : eau jusqu'au quai.
        fill(455, 565, 1, 2, 476, 489, Mat.sand)
        fill(455, 565, 3, 4, 476, 489, Mat.water)
        // Bouées rouge/blanc posées sur l'eau.
        for b in [(180, 512), (350, 526), (625, 514), (95, 528)] {
            fill(b.0, b.0 + 3, 5, 6, b.1, b.1 + 3, Mat.red)
            fill(b.0, b.0 + 3, 7, 7, b.1, b.1 + 3, Mat.white)
            fill(b.0 + 1, b.0 + 2, 8, 9, b.1 + 1, b.1 + 2, Mat.black)
        }
        // Serviettes et parasols de plage, espacés, hors accès.
        for t in [(205, 480), (330, 481), (405, 480), (605, 481),
                  (662, 480)] {
            fill(t.0, t.0 + 9, 5, 5, t.1, t.1 + 5, Mat.fabric)
            fill(t.0 + 4, t.0 + 4, 5, 13, t.1 + 2, t.1 + 2, Mat.woodDark)
            fill(t.0 - 2, t.0 + 11, 14, 14, t.1 - 3, t.1 + 7, Mat.white)
            fill(t.0 + 1, t.0 + 8, 15, 15, t.1, t.1 + 4, Mat.red)
        }
    }

    // MARK: - Circuit privé et routes d'accès

    /// Bordure rouge/blanc à fleur de sol (y4) le long d'une ligne.
    private func vxEKerbX(_ x0: Int, _ x1: Int, _ z: Int) {
        var x = x0
        while x <= x1 {
            let m: UInt8 = ((x / 6) % 2 == 0) ? Mat.red : Mat.white
            fill(x, min(x + 5, x1), 4, 4, z, z, m)
            x += 6
        }
    }

    private func vxEKerbZ(_ z0: Int, _ z1: Int, _ x: Int) {
        var z = z0
        while z <= z1 {
            let m: UInt8 = ((z / 6) % 2 == 0) ? Mat.red : Mat.white
            fill(x, x, 4, 4, z, min(z + 5, z1), m)
            z += 6
        }
    }

    /// Tirets centraux blancs à fleur de sol.
    private func vxEDashesX(_ x0: Int, _ x1: Int, _ z: Int) {
        var x = x0
        while x + 7 <= x1 {
            fill(x, x + 7, 4, 4, z, z + 1, Mat.white)
            x += 16
        }
    }

    private func vxEDashesZ(_ z0: Int, _ z1: Int, _ x: Int) {
        var z = z0
        while z + 7 <= z1 {
            fill(x, x + 1, 4, 4, z, z + 7, Mat.white)
            z += 16
        }
    }

    private func vxECircuitAndRoads() {
        // Anneau nord, lignes droites ouest/est (asphalte y4).
        fill(40, 665, 4, 4, 35, 75, Mat.asphalt)
        fill(35, 65, 4, 4, 75, 454, Mat.asphalt)
        fill(655, 685, 4, 4, 75, 440, Mat.asphalt)
        // Raccord sud sous les piscines, promenade sud, liaison est,
        // bande piétonne devant la boîte de nuit, aire d'arrivée.
        fill(35, 214, 4, 4, 456, 469, Mat.asphalt)
        fill(301, 570, 4, 4, 456, 469, Mat.asphalt)
        fill(551, 685, 4, 4, 441, 454, Mat.asphalt)
        fill(205, 310, 4, 4, 469, 475, Mat.pavement)
        fill(35, 145, 4, 4, 455, 489, Mat.asphalt)
        // Baie de stationnement de la voiture piscine (sur la plage).
        fill(148, 202, 4, 4, 470, 489, Mat.asphalt)
        // Allées latérales de la cour et accès atelier/piscines.
        fill(205, 214, 4, 4, 311, 437, Mat.pavement)
        fill(541, 554, 4, 4, 311, 399, Mat.pavement)
        fill(551, 554, 4, 4, 400, 440, Mat.pavement)
        fill(70, 210, 4, 4, 376, 379, Mat.pavement)
        fill(205, 348, 4, 4, 311, 320, Mat.pavement)
        // Deux chicanes dans l'anneau nord : terre-pleins herbe
        // alternés, voie restante de 29 voxels (2,9 m, plus large
        // que le van de référence 2,1 m, proche des droites 3,1 m).
        fill(230, 285, 4, 4, 35, 46, Mat.grass)
        fill(230, 285, 5, 6, 38, 43, Mat.hedge)
        fill(430, 485, 4, 4, 64, 75, Mat.grass)
        fill(430, 485, 5, 6, 67, 72, Mat.hedge)
        // Bordures rouge/blanc des bords de piste et des chicanes.
        vxEKerbX(40, 665, 35)
        vxEKerbX(40, 665, 75)
        vxEKerbZ(75, 440, 35)
        vxEKerbZ(75, 454, 65)
        vxEKerbZ(75, 440, 655)
        vxEKerbZ(75, 440, 685)
        vxEKerbX(230, 285, 46)
        vxEKerbZ(35, 46, 230)
        vxEKerbZ(35, 46, 285)
        vxEKerbX(430, 485, 64)
        vxEKerbZ(64, 75, 430)
        vxEKerbZ(64, 75, 485)
        // Ligne de départ en damier sur l'anneau nord, x90-95.
        for dx in 0..<6 {
            for dz in 0..<41 {
                let m: UInt8 = ((dx / 3 + dz / 3) % 2 == 0)
                    ? Mat.white : Mat.black
                putRaw(90 + dx, 4, 35 + dz, m)
            }
        }
        // Marquages centraux des routes d'accès.
        vxEDashesX(90, 200, 462)
        vxEDashesX(315, 555, 462)
        vxEDashesX(565, 670, 447)
        vxEDashesZ(460, 488, 104)
        // Piles de pneus aux virages et aux chicanes (hors piste).
        vxETyreStack(70, 80, 5)
        vxETyreStack(645, 80, 5)
        vxETyreStack(638, 422, 5)
        vxETyreStack(222, 56, 5)
        vxETyreStack(288, 56, 5)
        vxETyreStack(422, 38, 5)
        vxETyreStack(488, 38, 5)
        // Lampadaires des accès, espacés, hors voies et seuils.
        vxELampPost(150, 452, 5)
        vxELampPost(320, 452, 5)
        vxELampPost(648, 458, 5)
        vxELampPost(140, 486, 5)
    }

    // MARK: - Cour principale (espace de respiration)

    private func vxECourtyard() {
        // Pavement clair, presque vide : le cinéma (réservé) et les
        // annexes de cour se posent dessus, sol y4 uniquement.
        fill(205, 545, 4, 4, 321, 432, Mat.pavement)
        // Joints de pierre à fleur de sol, hors emprise cinéma.
        var x = 205
        while x <= 545 {
            var z = 321
            while z <= 432 {
                let inCinema = x >= 350 && x <= 450 && z >= 330 && z <= 380
                if !inCinema && ((x - 205) % 20 == 0
                                 || (z - 321) % 20 == 0) {
                    putRaw(x, 4, z, Mat.stone)
                }
                z += 1
            }
            x += 1
        }
        // Voiture de sport unique, espacée, nord-ouest de la cour.
        vxECar(270, 335, 0, 5, Mat.red, true, true)
        // Deux jardinières basses (haie + fleurs), rien d'autre.
        for p in [(225, 390), (405, 405)] {
            fill(p.0, p.0 + 19, 5, 7, p.1, p.1 + 14, Mat.stone)
            fill(p.0 + 2, p.0 + 17, 8, 10, p.1 + 2, p.1 + 12, Mat.hedge)
            fill(p.0 + 4, p.0 + 7, 11, 11, p.1 + 4, p.1 + 6, Mat.red)
            fill(p.0 + 12, p.0 + 15, 11, 11, p.1 + 8, p.1 + 10,
                 Mat.yellow)
        }
        vxELampPost(262, 380, 5)
        vxELampPost(432, 420, 5)
    }

    // MARK: - Piscines ouest

    private func vxEPools(accent: UInt8) {
        // Plage de piscine pavée.
        fill(70, 210, 4, 4, 380, 454, Mat.pavement)
        var x = 70
        while x <= 210 {
            fill(x, x, 4, 4, 380, 454, Mat.stone)
            x += 14
        }
        // Petit bassin plein : fond poolTile y2, eau y3-4, margelle y5.
        fill(85, 150, 2, 2, 395, 440, Mat.poolTile)
        fill(85, 150, 3, 4, 395, 440, Mat.water)
        fill(85, 150, 5, 5, 395, 396, Mat.marble)
        fill(85, 150, 5, 5, 439, 440, Mat.marble)
        fill(85, 86, 5, 5, 395, 440, Mat.marble)
        fill(149, 150, 5, 5, 395, 440, Mat.marble)
        // Échelle du petit bassin (montants + barreaux, côté est).
        fill(147, 147, 3, 8, 414, 414, Mat.metal)
        fill(147, 147, 3, 8, 419, 419, Mat.metal)
        for y in [4, 6, 8] {
            fill(147, 147, y, y, 414, 419, Mat.metal)
        }
        // Grande piscine VIDE : fond poolTile visible y2, lignes de
        // nage, parois y3-4, margelle y5, échelle, plongeoir nord.
        fill(160, 205, 2, 2, 390, 450, Mat.poolTile)
        for lx in [168, 178, 188, 198] {
            fill(lx, lx + 1, 2, 2, 394, 446, Mat.blue)
        }
        fill(160, 205, 3, 4, 390, 391, Mat.poolTile)
        fill(160, 205, 3, 4, 449, 450, Mat.poolTile)
        fill(160, 161, 3, 4, 390, 450, Mat.poolTile)
        fill(204, 205, 3, 4, 390, 450, Mat.poolTile)
        fill(160, 205, 5, 5, 390, 391, Mat.marble)
        fill(160, 205, 5, 5, 449, 450, Mat.marble)
        fill(160, 161, 5, 5, 390, 450, Mat.marble)
        fill(204, 205, 5, 5, 390, 450, Mat.marble)
        fill(162, 162, 3, 8, 416, 416, Mat.metal)
        fill(162, 162, 3, 8, 421, 421, Mat.metal)
        for y in [4, 6, 8] {
            fill(162, 162, y, y, 416, 421, Mat.metal)
        }
        // Plongeoir : deux colonnes, planche au-dessus du bassin vide.
        fill(178, 180, 5, 11, 388, 390, Mat.concrete)
        fill(185, 187, 5, 11, 388, 390, Mat.concrete)
        fill(177, 188, 12, 12, 386, 404, Mat.white)
        fill(177, 188, 13, 13, 400, 404, accent)
        // Transats et parasol sur la plage sud des bassins.
        for t in [(92, 444), (122, 444)] {
            fill(t.0, t.0 + 17, 5, 5, t.1, t.1 + 6, Mat.wood)
            fill(t.0, t.0 + 17, 6, 6, t.1 + 1, t.1 + 5, Mat.white)
            fill(t.0, t.0 + 4, 7, 9, t.1 + 1, t.1 + 5, Mat.white)
        }
        fill(115, 115, 5, 15, 447, 447, Mat.woodDark)
        fill(106, 124, 16, 16, 438, 456, Mat.white)
        fill(110, 120, 17, 17, 442, 452, accent)
        // Voiture de luxe garée dans la baie sud, près des piscines.
        vxECar(152, 471, 0, 5, Mat.black, false, true)
    }

    // MARK: - Garage-atelier de course x70-200 z320-375

    private func vxERaceWorkshop(accent: UInt8) {
        vxEShell(70, 200, 320, 375, wall: Mat.plaster, base: Mat.brick,
                 roofMat: Mat.roof, slab: Mat.concrete)
        vxEWindowZ(90, 110, 16, 27, 320, 321)
        vxEWindowZ(150, 170, 16, 27, 320, 321)
        vxEWindowX(335, 355, 16, 27, 70, 71)
        vxEWindowX(335, 355, 16, 27, 199, 200)
        // Porte piétonne sud + grande porte sud ouverte.
        vxEDoorZ(82, 374, 375)
        fill(115, 175, 6, 29, 374, 375, Mat.air)
        fill(114, 176, 30, 31, 374, 375, Mat.metal)
        // Lames de la porte sectionnelle relevée sous le plafond.
        fill(117, 173, 32, 32, 362, 373, Mat.concrete)
        fill(117, 173, 33, 33, 362, 366, Mat.black)
        vxEAlarmZ(104, 376)
        // Sol atelier : zone de travail peinte sous la voiture.
        fill(94, 152, 5, 5, 332, 362, Mat.asphalt)
        fill(94, 152, 5, 5, 332, 333, accent)
        fill(94, 152, 5, 5, 361, 362, accent)
        // Voiture de course SANS roues, sur 4 chandelles y6-9,
        // caisse dès y10, museau bas vers l'est, aileron arrière.
        for s in [(104, 340), (104, 351), (136, 340), (136, 351)] {
            fill(s.0, s.0 + 3, 6, 9, s.1, s.1 + 3, Mat.metal)
            fill(s.0 - 1, s.0 + 4, 6, 6, s.1 - 1, s.1 + 4, Mat.black)
        }
        vxECar(100, 338, 0, 10, accent, true, false)
        // Roues démontées empilées à côté, cric et caisse à outils.
        vxETyreStack(158, 338, 6)
        vxETyreStack(158, 348, 6)
        fill(150, 156, 6, 8, 356, 359, Mat.red)
        vxECrate(76, 360, 6, 9)
        // Établis nord, armoires à outils, étagères est, barils.
        fill(76, 118, 6, 12, 324, 329, Mat.woodDark)
        fill(76, 118, 13, 13, 324, 329, Mat.wood)
        fill(80, 88, 14, 16, 325, 328, Mat.red)
        fill(96, 104, 14, 15, 325, 328, Mat.metal)
        fill(160, 194, 6, 20, 324, 330, Mat.blue)
        fill(160, 194, 10, 10, 330, 330, Mat.black)
        fill(160, 194, 15, 15, 330, 330, Mat.black)
        for y in [8, 14, 20] {
            fill(192, 197, y, y, 336, 366, Mat.wood)
        }
        fill(193, 196, 9, 13, 340, 348, Mat.books)
        fill(193, 196, 15, 19, 352, 360, Mat.fabric)
        vxEBarrel(76, 332, 6, Mat.blue)
        vxEBarrel(76, 342, 6, Mat.red)
        // Bloc moteur sur support, tableau au mur nord, néons plafond.
        fill(168, 180, 6, 8, 352, 358, Mat.black)
        fill(170, 178, 9, 14, 353, 357, Mat.metal)
        fill(172, 176, 15, 16, 354, 356, Mat.black)
        vxEPaintingZ(122, 14, 322, accent)
        fill(90, 180, 35, 35, 338, 339, Mat.white)
        fill(90, 180, 35, 35, 356, 357, Mat.white)
    }

    // MARK: - Kiosque gazebo + tente de réception (cour)

    private func vxEGazeboAndTent(accent: UInt8, accent2: UInt8) {
        // Gazebo x215-255 z335-370 : plateforme octogonale, 8 poteaux,
        // toit conique par paliers, banc circulaire et table.
        for dz in 0...35 {
            for dx in 0...40 {
                let cut = (dx < 8 && dz < 8 && dx + dz < 8)
                    || (dx > 32 && dz < 8 && (40 - dx) + dz < 8)
                    || (dx < 8 && dz > 27 && dx + (35 - dz) < 8)
                    || (dx > 32 && dz > 27 && (40 - dx) + (35 - dz) < 8)
                if !cut {
                    putRaw(215 + dx, 5, 335 + dz, Mat.wood)
                }
            }
        }
        for p in [(219, 339), (235, 337), (249, 339), (251, 352),
                  (249, 365), (235, 367), (219, 365), (217, 352)] {
            fill(p.0, p.0 + 1, 6, 29, p.1, p.1 + 1, Mat.woodDark)
        }
        // Toit : anneaux carrés décroissants, pointe dorée.
        var ring = 0
        while ring < 6 {
            let inset = ring * 3
            fill(214 + inset, 256 - inset, 30 + ring, 30 + ring,
                 334 + inset, 371 - inset, Mat.terracotta)
            ring += 1
        }
        fill(232, 238, 36, 37, 349, 355, Mat.terracotta)
        fill(234, 236, 38, 40, 351, 353, Mat.gold)
        // Banc périphérique bas (ouvert au sud), table centrale.
        fill(221, 249, 6, 8, 341, 343, Mat.wood)
        fill(221, 223, 6, 8, 341, 363, Mat.wood)
        fill(247, 249, 6, 8, 341, 363, Mat.wood)
        vxERoundTable(235, 352, 6, 6, Mat.marble)
        fill(231, 239, 14, 14, 348, 356, accent2)

        // Tente x300-390 z385-430 : poteaux, toile blanche en pente
        // douce, tables rondes, chaises, chevalet + tableau, guirlande.
        for p in [(302, 387), (330, 387), (358, 387), (386, 387),
                  (302, 426), (330, 426), (358, 426), (386, 426),
                  (302, 406), (386, 406)] {
            fill(p.0, p.0 + 1, 5, 31, p.1, p.1 + 1, Mat.metal)
        }
        // Toile : deux versants par paliers vers le faîte z406-409.
        var step = 0
        while step < 6 {
            fill(298, 392, 27 + step, 27 + step, 383 + step * 4,
                 386 + step * 4, Mat.white)
            fill(298, 392, 27 + step, 27 + step, 429 - step * 4,
                 432 - step * 4, Mat.white)
            step += 1
        }
        fill(298, 392, 33, 34, 404, 411, Mat.white)
        fill(298, 392, 26, 26, 383, 384, accent)
        fill(298, 392, 26, 26, 431, 432, accent)
        // Tables rondes nappées et chaises, allée centrale libre.
        for t in [(318, 398), (318, 418), (348, 418), (372, 398),
                  (372, 418)] {
            vxERoundTable(t.0, t.1, 5, 7, Mat.white)
            fill(t.0 - 2, t.0 + 2, 13, 13, t.1 - 2, t.1 + 2, accent2)
            vxEChair(t.0 - 12, t.1 - 2, 5, Mat.wood)
            vxEChair(t.0 + 8, t.1 - 2, 5, Mat.wood)
            vxEChair(t.0 - 2, t.1 - 12, 5, Mat.wood)
            vxEChair(t.0 - 2, t.1 + 8, 5, Mat.wood)
        }
        // Chevalet + tableau face sud, près de l'entrée de la tente.
        fill(337, 338, 5, 22, 399, 400, Mat.woodDark)
        fill(352, 353, 5, 22, 399, 400, Mat.woodDark)
        fill(344, 345, 5, 18, 394, 395, Mat.woodDark)
        fill(336, 354, 11, 11, 398, 398, Mat.woodDark)
        vxEPaintingZ(338, 12, 398, accent)
        // Guirlande lumineuse sous le bord sud de la toile.
        var gx = 304
        while gx <= 386 {
            fill(gx, gx + 1, 24, 25, 385, 385, Mat.yellow)
            gx += 8
        }
    }

    // MARK: - Jardin d'hiver / véranda x460-540 z335-395

    private func vxEWinterGarden(accent: UInt8) {
        // Dalle marbre, muret bas, montants + verre, toit vitré à
        // poutres, porte sud vitrée 9 x 22.
        fill(460, 540, 5, 5, 335, 395, Mat.marble)
        vxEWalls(460, 540, 335, 395, 6, 9, Mat.wallWhite)
        vxEWalls(460, 540, 335, 395, 10, 33, Mat.glass)
        // Montants bois foncé tous les ~13 voxels sur le pourtour.
        var mx = 460
        while mx <= 538 {
            fill(mx, mx + 2, 6, 35, 335, 336, Mat.woodDark)
            fill(mx, mx + 2, 6, 35, 394, 395, Mat.woodDark)
            mx += 13
        }
        var mz = 335
        while mz <= 393 {
            fill(460, 461, 6, 35, mz, mz + 2, Mat.woodDark)
            fill(539, 540, 6, 35, mz, mz + 2, Mat.woodDark)
            mz += 13
        }
        vxEWalls(460, 540, 335, 395, 34, 35, Mat.woodDark)
        // Toit vitré y36, poutres y37, acrotère y38.
        fill(460, 540, 36, 36, 335, 395, Mat.glass)
        var bx = 460
        while bx <= 540 {
            fill(bx, bx + 1, 37, 37, 335, 395, Mat.woodDark)
            bx += 13
        }
        var bz = 335
        while bz <= 395 {
            fill(460, 540, 37, 37, bz, bz + 1, Mat.woodDark)
            bz += 15
        }
        vxEWalls(460, 540, 335, 395, 38, 38, Mat.woodDark)
        // Porte ouest sur la cour (la façade sud fait face au mur
        // du hangar à 0,4 m : inutilisable). Ouverture nette 9 x 22.
        vxEDoorX(360, 460, 461)
        vxEAlarmZ(514, 396)
        // Podium tournant suggéré : socle marbre, disque, voiture
        // exposée dessus (pieds y7), marches au sud du podium.
        fill(474, 526, 6, 6, 352, 377, Mat.marble)
        fill(478, 522, 6, 6, 354, 375, Mat.black)
        fill(490, 510, 5, 5, 378, 382, Mat.marble)
        vxECar(478, 356, 0, 7, accent, true, true)
        // Caisse en bois, plantes en pot aux angles, banc.
        vxECrate(516, 342, 6, 11)
        vxECrate(466, 380, 6, 9)
        for p in [(466, 342), (528, 382), (528, 342)] {
            fill(p.0, p.0 + 5, 6, 9, p.1, p.1 + 5, Mat.terracotta)
            sphere(p.0 + 2, 14, p.1 + 2, 5, Mat.leaves)
            fill(p.0 + 2, p.0 + 3, 10, 12, p.1 + 2, p.1 + 3, Mat.trunk)
        }
        fill(505, 523, 6, 8, 386, 390, Mat.wood)
        fill(505, 523, 9, 12, 389, 390, Mat.wood)
    }

    // MARK: - Hangar à bateaux, quai, bateau de fuite

    private func vxEHangarAndBoat(accent: UInt8) {
        vxEShell(440, 550, 400, 455, wall: Mat.concrete, base: Mat.brick,
                 roofMat: Mat.roof, slab: Mat.concrete)
        vxEWindowZ(460, 485, 22, 31, 400, 401)
        vxEWindowZ(505, 530, 22, 31, 400, 401)
        vxEWindowX(415, 440, 22, 31, 440, 441)
        vxEWindowX(415, 440, 22, 31, 549, 550)
        // Porte piétonne sud + grande porte sud ouverte face mer.
        vxEDoorZ(452, 454, 455)
        fill(475, 530, 6, 31, 454, 455, Mat.air)
        fill(474, 531, 32, 33, 454, 455, Mat.metal)
        fill(477, 528, 34, 34, 444, 453, Mat.concrete)
        vxEAlarmZ(535, 456)
        // Intérieur : annexe sur chandelles, caisses, barils, établi.
        fill(458, 461, 6, 9, 418, 425, Mat.woodDark)
        fill(482, 485, 6, 9, 418, 425, Mat.woodDark)
        fill(455, 488, 10, 14, 416, 427, Mat.white)
        fill(455, 488, 13, 14, 416, 417, Mat.blue)
        fill(455, 488, 13, 14, 426, 427, Mat.blue)
        fill(486, 492, 10, 13, 418, 425, Mat.white)
        vxECrate(516, 408, 6, 11)
        vxECrate(530, 408, 6, 11)
        vxECrate(523, 422, 6, 9)
        vxEBarrel(505, 440, 6, Mat.blue)
        vxEBarrel(505, 430, 6, Mat.yellow)
        fill(444, 470, 6, 12, 404, 409, Mat.woodDark)
        fill(444, 470, 13, 13, 404, 409, Mat.wood)
        for y in [8, 14, 20] {
            fill(543, 548, y, y, 410, 445, Mat.wood)
        }
        fill(544, 547, 9, 13, 415, 425, Mat.books)
        fill(544, 547, 15, 19, 430, 440, Mat.fabric)

        // Quai béton x420-570 z455-475, bordure et bollards.
        fill(420, 570, 4, 4, 455, 475, Mat.concrete)
        fill(420, 570, 4, 4, 474, 475, Mat.stone)
        var bx = 428
        while bx <= 562 {
            fill(bx, bx + 2, 5, 8, 471, 473, Mat.black)
            fill(bx, bx + 2, 9, 9, 471, 473, Mat.metal)
            bx += 24
        }
        vxECrate(428, 458, 5, 9)
        vxEBarrel(556, 458, 5, Mat.red)
        vxELampPost(424, 458, 5)
        vxELampPost(564, 466, 5)

        // Bateau de croisière/fuite amarré x470-545 z478-505 :
        // coque galbée (proue effilée à l'est), pont, cabine, mât.
        // Quille posée sur le fond du chenal (sable y2), eau y4.
        var hx = 470
        while hx <= 545 {
            // Demi-largeur de coque : pleine au centre, effilée proue.
            var half = 13
            if hx > 525 { half = 13 - (hx - 525) * 2 / 3 }
            if hx < 476 { half = 10 + (hx - 470) / 2 }
            let zc = 491
            fill(hx, hx, 3, 5, zc - half + 3, zc + half - 3, Mat.white)
            fill(hx, hx, 6, 9, zc - half, zc + half, Mat.white)
            fill(hx, hx, 7, 7, zc - half, zc - half, Mat.blue)
            fill(hx, hx, 7, 7, zc + half, zc + half, Mat.blue)
            fill(hx, hx, 10, 10, zc - half, zc + half, Mat.wood)
            hx += 1
        }
        // Cabine, vitres, toit, bouées de sauvetage.
        fill(485, 515, 11, 20, 485, 498, Mat.white)
        fill(487, 513, 15, 18, 485, 485, Mat.glass)
        fill(487, 513, 15, 18, 498, 498, Mat.glass)
        fill(515, 515, 15, 18, 487, 496, Mat.glass)
        fill(483, 517, 21, 21, 483, 500, Mat.woodDark)
        fill(490, 494, 13, 17, 484, 484, Mat.red)
        fill(491, 493, 14, 16, 484, 484, Mat.white)
        fill(502, 506, 13, 17, 499, 499, Mat.red)
        fill(503, 505, 14, 16, 499, 499, Mat.white)
        // Mât, bôme, voile ferlée, girouette.
        fill(521, 522, 11, 38, 490, 491, Mat.woodDark)
        fill(506, 521, 14, 14, 490, 491, Mat.woodDark)
        fill(507, 520, 15, 17, 490, 491, Mat.white)
        fill(520, 524, 39, 39, 490, 491, accent)
        // Garde-corps de pont (poteaux + lisse) nord et sud.
        var rx = 474
        while rx <= 528 {
            fill(rx, rx, 11, 13, 479, 479, Mat.metal)
            fill(rx, rx, 11, 13, 503, 503, Mat.metal)
            rx += 6
        }
        fill(474, 528, 13, 13, 479, 479, Mat.metal)
        fill(474, 528, 13, 13, 503, 503, Mat.metal)
        // Plateforme d'embarquement sur le quai + passerelle vers
        // le pont (escalier y5 -> y10, planche soutenue par pieux).
        fill(476, 490, 5, 5, 464, 475, Mat.wood)
        fill(478, 488, 6, 6, 467, 475, Mat.wood)
        fill(479, 487, 7, 7, 470, 475, Mat.wood)
        fill(480, 486, 8, 8, 472, 475, Mat.wood)
        fill(480, 486, 9, 9, 474, 478, Mat.wood)
        fill(480, 486, 10, 10, 473, 482, Mat.wood)
        fill(480, 481, 3, 9, 478, 479, Mat.woodDark)
        fill(485, 486, 3, 9, 478, 479, Mat.woodDark)
        fill(480, 480, 11, 13, 473, 482, Mat.woodDark)
        fill(486, 486, 11, 13, 473, 482, Mat.woodDark)
    }

    // MARK: - Maison d'amis x555-650 z320-395 + garage x555-610 z400-440

    private func vxEGuestHouse(accent: UInt8) {
        vxEShell(555, 650, 320, 395, wall: Mat.plaster, base: Mat.brick,
                 roofMat: Mat.terracotta, slab: Mat.wood)
        vxEWindowZ(565, 585, 16, 27, 394, 395)
        vxEWindowZ(615, 635, 16, 27, 394, 395)
        vxEWindowZ(610, 630, 16, 27, 320, 321)
        vxEWindowX(335, 355, 16, 27, 555, 556)
        vxEWindowX(335, 355, 16, 27, 649, 650)
        vxEWindowX(370, 388, 16, 27, 649, 650)
        // Porte ouest sur l'allée (la façade sud fait face au mur
        // du garage à 0,4 m : inutilisable). Alarme décalée.
        vxEDoorX(370, 555, 556)
        vxEAlarmZ(612, 396)
        // Cloisons : salon ouest, chambre nord-est, cuisine sud-est,
        // ouvertures intérieures libres (pas de battant).
        fill(601, 602, 6, 35, 322, 393, Mat.plaster)
        fill(601, 602, 6, 27, 340, 348, Mat.air)
        fill(603, 648, 6, 35, 366, 367, Mat.plaster)
        fill(620, 628, 6, 27, 366, 367, Mat.air)
        // Salon : tapis incrusté, canapé, télé au mur nord, table.
        fill(562, 595, 5, 5, 330, 360, Mat.carpet)
        fill(565, 588, 6, 9, 342, 350, Mat.fabric)
        fill(565, 588, 10, 14, 348, 350, Mat.fabric)
        fill(565, 568, 6, 12, 342, 350, Mat.fabric)
        fill(585, 588, 6, 12, 342, 350, Mat.fabric)
        fill(568, 585, 14, 24, 322, 322, Mat.black)
        fill(570, 583, 16, 22, 322, 322, Mat.blue)
        vxERoundTable(576, 334, 6, 6, Mat.wood)
        fill(560, 575, 6, 18, 378, 381, Mat.woodDark)
        fill(561, 574, 8, 16, 381, 381, Mat.books)
        // Chambre : lit double, chevets, armoire, tapis.
        fill(610, 645, 5, 5, 328, 358, Mat.carpet)
        fill(620, 642, 6, 8, 326, 352, Mat.woodDark)
        fill(621, 641, 9, 10, 327, 351, Mat.white)
        fill(621, 641, 11, 11, 338, 351, accent)
        fill(622, 630, 11, 12, 328, 334, Mat.white)
        fill(632, 640, 11, 12, 328, 334, Mat.white)
        fill(604, 616, 6, 20, 340, 352, Mat.wood)
        vxEChair(636, 356, 6, Mat.fabric)
        // Cuisine : plan de travail est/sud, frigo, table + chaises.
        fill(638, 647, 6, 13, 370, 392, Mat.marble)
        fill(638, 647, 14, 14, 370, 392, Mat.black)
        fill(610, 636, 6, 13, 386, 392, Mat.marble)
        fill(618, 626, 14, 14, 387, 391, Mat.metal)
        fill(604, 612, 6, 22, 386, 392, Mat.white)
        fill(604, 612, 15, 15, 392, 392, Mat.black)
        vxERoundTable(622, 376, 6, 6, Mat.wood)
        vxEChair(610, 374, 6, Mat.wood)
        vxEChair(630, 374, 6, Mat.wood)

        // Garage fermé attenant : porte sud en panneaux destructibles
        // (bandes + joints), voiture de luxe dedans.
        vxEShell(555, 610, 400, 440, wall: Mat.concrete, base: Mat.brick,
                 roofMat: Mat.roof, slab: Mat.concrete)
        vxEWindowX(412, 428, 22, 31, 555, 556)
        fill(565, 600, 6, 27, 439, 440, Mat.concrete)
        for y in [10, 15, 20, 25] {
            fill(565, 600, y, y, 439, 440, Mat.black)
        }
        fill(582, 583, 6, 27, 439, 440, Mat.black)
        fill(565, 600, 26, 27, 439, 440, Mat.metal)
        vxECar(560, 408, 0, 6, Mat.blue, false, true)
        vxETyreStack(560, 430, 6)
        fill(592, 606, 6, 18, 403, 407, Mat.woodDark)
        vxECrate(560, 403, 6, 8)
    }

    // MARK: - Petite boîte de nuit x215-300 z438-468

    private func vxENightclub(accent: UInt8, accent2: UInt8) {
        vxEShell(215, 300, 438, 468, wall: Mat.black, base: Mat.brick,
                 roofMat: Mat.black, slab: Mat.concrete)
        vxEWindowX(446, 460, 24, 30, 299, 300)
        vxEDoorZ(250, 467, 468)
        vxEAlarmZ(272, 469)
        // Enseigne néon sud : panneau noir, lettres CLUB en voxels
        // rouge/jaune (glyphes 5 x 7, bits de gauche à droite).
        fill(226, 289, 28, 36, 469, 469, Mat.black)
        let glyphs: [[Int]] = [
            [14, 17, 16, 16, 16, 17, 14],   // C
            [16, 16, 16, 16, 16, 16, 31],   // L
            [17, 17, 17, 17, 17, 17, 14],   // U
            [30, 17, 17, 30, 17, 17, 30]    // B
        ]
        var gi = 0
        while gi < 4 {
            let gx = 234 + gi * 13
            let m: UInt8 = (gi % 2 == 0) ? Mat.red : Mat.yellow
            var row = 0
            while row < 7 {
                var col = 0
                while col < 5 {
                    if (glyphs[gi][row] >> (4 - col)) & 1 == 1 {
                        putRaw(gx + col, 35 - row, 470, m)
                    }
                    col += 1
                }
                row += 1
            }
            gi += 1
        }
        fill(228, 287, 37, 37, 469, 469, accent)
        // Piste de danse en damier incrusté, scène nord, enceintes.
        var dx = 230
        while dx <= 268 {
            var dz = 446
            while dz <= 462 {
                let m: UInt8 = ((dx / 4 + dz / 4) % 2 == 0)
                    ? Mat.black : Mat.carpet
                putRaw(dx, 5, dz, m)
                dz += 1
            }
            dx += 1
        }
        fill(222, 293, 6, 8, 440, 444, Mat.woodDark)
        fill(224, 232, 9, 20, 441, 443, Mat.black)
        fill(283, 291, 9, 20, 441, 443, Mat.black)
        fill(226, 230, 12, 17, 444, 444, Mat.metal)
        fill(285, 289, 12, 17, 444, 444, Mat.metal)
        // Bar est, tabourets, tables ouest, tableau au mur ouest.
        fill(282, 296, 6, 13, 448, 464, Mat.woodDark)
        fill(281, 297, 14, 14, 448, 464, Mat.marble)
        fill(288, 296, 15, 22, 450, 462, Mat.books)
        for sz in [450, 456, 462] {
            fill(274, 277, 6, 10, sz, sz + 3, Mat.red)
        }
        vxERoundTable(228, 456, 6, 5, Mat.black)
        vxEChair(220, 454, 6, Mat.fabric)
        vxEPaintingX(448, 14, 217, accent2)
        // Boule à facettes suspendue au plafond par une chaîne.
        fill(249, 250, 31, 35, 453, 454, Mat.black)
        sphere(249, 28, 453, 3, Mat.metal)
        fill(247, 251, 28, 28, 453, 453, accent2)
    }

    // MARK: - Poste de garde x35-82 z455-485 + barrière

    private func vxEGuardPost() {
        // Dalle, muret bas, guérite vitrée (mur nord plein pour le
        // tableau), toit débordant, porte est vers la voie d'arrivée.
        fill(35, 82, 5, 5, 455, 485, Mat.concrete)
        vxEWalls(35, 82, 455, 485, 6, 13, Mat.plaster)
        vxEWalls(35, 82, 455, 485, 14, 33, Mat.glass)
        fill(35, 82, 14, 33, 455, 456, Mat.plaster)
        for p in [(35, 455), (56, 455), (80, 455), (35, 470),
                  (80, 470), (35, 483), (56, 483), (80, 483)] {
            fill(p.0, p.0 + 2, 6, 35, p.1, p.1 + 2, Mat.woodDark)
        }
        vxEWalls(35, 82, 455, 485, 34, 35, Mat.woodDark)
        fill(33, 84, 36, 36, 453, 487, Mat.roof)
        vxEWalls(33, 84, 453, 487, 37, 38, Mat.roof)
        vxEDoorX(464, 81, 82)
        vxEAlarmZ(60, 486)
        // Bureau, chaise, comptoir côté voie, tableau mur nord,
        // écrans de surveillance sur le mur nord.
        fill(45, 70, 6, 12, 465, 472, Mat.woodDark)
        fill(45, 70, 13, 13, 465, 472, Mat.wood)
        fill(52, 60, 14, 19, 466, 466, Mat.black)
        fill(53, 59, 15, 18, 466, 466, Mat.blue)
        vxEChair(55, 476, 6, Mat.fabric)
        fill(72, 79, 6, 13, 458, 462, Mat.marble)
        fill(72, 79, 6, 13, 473, 482, Mat.marble)
        vxEPaintingZ(50, 16, 457, Mat.red)
        fill(66, 78, 24, 30, 457, 457, Mat.black)
        fill(67, 72, 25, 29, 457, 457, Mat.emerald)
        fill(73, 77, 25, 29, 457, 457, Mat.blue)
        // Barrière levante en travers de la voie d'arrivée (x89-128,
        // z457-458), pivot à l'est du poste, support à l'autre bout.
        // Spawn suggéré au sud : voxel x105 z480, pieds y5.
        fill(85, 88, 5, 14, 455, 460, Mat.metal)
        fill(85, 88, 15, 15, 455, 460, Mat.red)
        var ax = 89
        while ax <= 128 {
            let m: UInt8 = ((ax / 6) % 2 == 0) ? Mat.red : Mat.white
            fill(ax, min(ax + 5, 128), 13, 14, 457, 458, m)
            ax += 6
        }
        fill(126, 128, 5, 12, 456, 459, Mat.metal)
        // Marquage au sol de l'aire d'arrivée et places visiteurs.
        fill(88, 142, 4, 4, 488, 488, Mat.white)
        fill(88, 88, 4, 4, 470, 488, Mat.white)
        fill(142, 142, 4, 4, 470, 488, Mat.white)
    }

    // MARK: - Utilitaires / chantier, bien espacés (6 engins)

    private func vxEConstructionVehicles(accent: UInt8) {
        // Poches de gravier sous les engins de l'infield nord.
        fill(100, 170, 4, 4, 88, 122, Mat.sand)
        fill(515, 590, 4, 4, 88, 122, Mat.sand)
        fill(88, 142, 4, 4, 122, 165, Mat.sand)
        fill(570, 635, 4, 4, 126, 165, Mat.sand)
        fill(250, 305, 4, 4, 110, 155, Mat.sand)
        fill(320, 380, 4, 4, 438, 468, Mat.asphalt)
        // Camion-benne infield nord-ouest, avant vers l'est.
        vxEDumpTruck(105, 92, 0, 5, Mat.yellow)
        // Toupie béton infield nord-est, avant vers l'ouest.
        vxEMixer(520, 92, 1, 5, accent)
        // Mini-pelle ouest, godet vers l'est (x92-139 z128-148).
        vxEExcavator(92, 128, 5, Mat.yellow)
        // Chargeur frontal est, godet vers l'est (x575-626 z132-152).
        vxELoader(575, 132, 5, Mat.terracotta)
        // Nacelle au nord du hall, panier en hauteur (x255-299).
        vxEBoomLift(255, 118, 5, Mat.blue)
        // Camionnette garée au sud de la tente, avant vers l'est.
        vxEVan(325, 442, 0, 5, Mat.white)
        // Cônes et barils de chantier près des engins, sans éparpiller.
        for c in [(98, 88), (168, 118), (512, 88), (588, 118)] {
            fill(c.0, c.0 + 3, 5, 6, c.1, c.1 + 3, Mat.terracotta)
            fill(c.0 + 1, c.0 + 2, 7, 9, c.1 + 1, c.1 + 2, Mat.white)
            fill(c.0 + 1, c.0 + 2, 10, 11, c.1 + 1, c.1 + 2,
                 Mat.terracotta)
        }
        vxEBarrel(296, 142, 5, Mat.blue)
        vxEBarrel(296, 132, 5, Mat.yellow)
    }

    // MARK: - Végétation en bordures et clôtures

    private func vxEPine(_ x: Int, _ z: Int) {
        fill(x, x + 2, 5, 18, z, z + 2, Mat.trunk)
        sphere(x + 1, 24, z + 1, 8, Mat.leaves)
        sphere(x + 1, 31, z + 1, 6, Mat.leaves)
        fill(x + 1, x + 1, 36, 38, z + 1, z + 1, Mat.leaves)
    }

    private func vxETree(_ x: Int, _ z: Int) {
        fill(x, x + 2, 5, 16, z, z + 2, Mat.trunk)
        sphere(x + 1, 22, z + 1, 9, Mat.leaves)
        sphere(x - 4, 19, z + 1, 6, Mat.leaves)
        sphere(x + 6, 19, z + 1, 6, Mat.leaves)
    }

    private func vxEPalm(_ x: Int, _ z: Int) {
        // Tronc incliné par paliers, palmes en croix au sommet.
        var i = 0
        while i < 5 {
            fill(x + i, x + i + 1, 5 + i * 4, 8 + i * 4, z, z + 1,
                 Mat.trunk)
            i += 1
        }
        let tx = x + 5
        let ty = 26
        fill(tx - 9, tx + 9, ty, ty, z, z + 1, Mat.leaves)
        fill(tx, tx + 1, ty, ty, z - 9, z + 10, Mat.leaves)
        fill(tx - 7, tx - 5, ty - 2, ty - 2, z - 1, z + 2, Mat.leaves)
        fill(tx + 6, tx + 8, ty - 2, ty - 2, z - 1, z + 2, Mat.leaves)
        fill(tx - 1, tx + 2, ty - 2, ty - 2, z - 8, z - 6, Mat.leaves)
        fill(tx - 1, tx + 2, ty - 2, ty - 2, z + 7, z + 9, Mat.leaves)
        fill(tx, tx + 1, ty - 3, ty - 2, z, z + 1, Mat.terracotta)
    }

    /// Clôture basse le long de x (z fixe), portails = intervalles
    /// [gap0, gap1] laissés ouverts.
    private func vxEFenceX(_ x0: Int, _ x1: Int, _ z: Int,
                           _ gaps: [(Int, Int)]) {
        var x = x0
        while x <= x1 {
            var inGap = false
            for g in gaps {
                if x >= g.0 && x <= g.1 { inGap = true }
            }
            if !inGap {
                if (x - x0) % 10 == 0 {
                    fill(x, x + 1, 5, 11, z, z + 1, Mat.woodDark)
                }
                fill(x, x, 7, 7, z, z, Mat.wood)
                fill(x, x, 10, 10, z, z, Mat.wood)
            }
            x += 1
        }
    }

    private func vxEFenceZ(_ z0: Int, _ z1: Int, _ x: Int,
                           _ gaps: [(Int, Int)]) {
        var z = z0
        while z <= z1 {
            var inGap = false
            for g in gaps {
                if z >= g.0 && z <= g.1 { inGap = true }
            }
            if !inGap {
                if (z - z0) % 10 == 0 {
                    fill(x, x + 1, 5, 11, z, z + 1, Mat.woodDark)
                }
                fill(x, x, 7, 7, z, z, Mat.wood)
                fill(x, x, 10, 10, z, z, Mat.wood)
            }
            z += 1
        }
    }

    private func vxEVegetationAndFences() {
        // Haies de périmètre du domaine (portail d'arrivée ouvert au
        // sud-ouest, mer libre au sud).
        fill(5, 698, 5, 12, 2, 4, Mat.hedge)
        fill(2, 4, 5, 12, 5, 465, Mat.hedge)
        fill(699, 701, 5, 12, 5, 465, Mat.hedge)
        fill(5, 34, 5, 12, 466, 468, Mat.hedge)
        // Masses de haies entre annexes, avec passages.
        fill(212, 214, 5, 11, 385, 414, Mat.hedge)
        fill(212, 214, 5, 11, 426, 450, Mat.hedge)
        fill(208, 210, 5, 11, 440, 452, Mat.hedge)
        fill(613, 650, 5, 11, 397, 399, Mat.hedge)
        fill(70, 200, 5, 9, 313, 315, Mat.hedge)
        // Pins de la bande nord et de l'infield, arbres espacés.
        for p in [(80, 14), (180, 12), (330, 14), (470, 12), (620, 14),
                  (185, 100), (360, 105), (465, 125)] {
            vxEPine(p.0, p.1)
        }
        for p in [(15, 250), (692, 250), (405, 442), (622, 462),
                  (150, 150)] {
            vxETree(p.0, p.1)
        }
        // Palmiers de plage, hors arrivée/quai/chenal.
        for p in [(18, 480), (224, 481), (348, 482), (398, 481),
                  (598, 481), (652, 480)] {
            vxEPalm(p.0, p.1)
        }
        // Clôtures basses le long des accès, portails ouverts aux
        // seuils et jonctions.
        vxEFenceX(100, 600, 78, [(195, 220), (395, 420)])
        vxEFenceX(305, 418, 470, [(348, 366)])
        vxEFenceX(556, 648, 456, [(588, 606)])
        vxEFenceZ(456, 488, 147, [(468, 488)])
        vxEFenceZ(380, 450, 68, [(410, 424)])
        // Buissons bas en bordure de cour et des annexes sud.
        for p in [(258, 326), (330, 326), (520, 326),
                  (258, 424), (430, 424), (640, 404)] {
            sphere(p.0, 8, p.1, 4, Mat.hedge)
        }
    }
}
