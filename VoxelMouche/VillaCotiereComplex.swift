import Foundation

// MARK: - Villa Côtière (complexe principal)
//
// Nouveau complexe villa ultra-moderne blanche, construit en
// coordonnées absolues à l'échelle 1 (le coordinateur met
// buildScale = 1 et les offsets à 0 avant l'appel, puis intègre
// buildWorld, les battants de portes, les butins et les missions).
// Grille 704 x 128 x 544 voxels de 0,1 m.
//
// Contrat géométrique : dalle bâtiments y5, pieds rez y6, murs rez
// y6-35, dalle étage y36, pieds y37, murs y37-66, dalle y67, pieds
// y68, murs y68-97, toit y98-101 (résidence 3 niveaux). Garage,
// hall et aile ado : 2 niveaux, toit y67-70. Cinéma : toit y36-38.
// Murs épaisseur 2, ouvertures de portes 9 de large x 22 de haut
// (sauf entrée du hall 12 x 24), laissées VIDES : le système de
// portes posera les battants. Arcs de battement (rayon 9) libres
// des deux côtés de chaque ouverture listée ci-dessous.
//
// Emprises : garage x70-200 z180-310, hall x210-340 z180-310,
// résidence x350-530 z160-320, aile ado x540-650 z180-300,
// cinéma secret x350-450 z330-380. Seule construction hors
// emprise : la passerelle garage-hall x202-208 z235-255 (dalle
// y36) et les débords de toit plats. Cour sud dégagée.
//
// OUVERTURES DE PORTES (nom, axis, span0-span1, wall0-wall1,
// baseY, style suggéré). axis .x = mur le long de x (ouverture
// étalée en x, épaisseur en z), .z = mur le long de z.
//
// Garage :
//  garage-pieton-sud          .x span 180-188 wall z309-310 baseY 6  darkWood
//  garage-secret              .z span 196-204 wall x160-161 baseY 6  wood (cachée, chariot devant)
//  garage-est-rez             .z span 240-248 wall x199-200 baseY 6  glass
//  garage-est-passerelle      .z span 240-248 wall x199-200 baseY 37 glass
// Hall :
//  hall-ouest-rez             .z span 240-248 wall x210-211 baseY 6  glass
//  hall-ouest-passerelle      .z span 240-248 wall x210-211 baseY 37 glass
//  hall-entree-sud            .x span 265-276 wall z309-310 baseY 6  darkWood (12 x 24, double)
//  hall-residence-rez         .z span 235-243 wall x339-340 baseY 6  glass (coulissante)
//  hall-residence-etage       .z span 235-243 wall x339-340 baseY 37 glass (coulissante)
// Résidence rez :
//  residence-ouest-rez        .z span 235-243 wall x350-351 baseY 6  glass
//  residence-sud              .x span 430-438 wall z319-320 baseY 6  darkWood
//  residence-service-sud      .x span 466-474 wall z319-320 baseY 6  wood
//  vestibule-salle-a-manger   .z span 240-248 wall x380-381 baseY 6  wood
//  salle-a-manger-cuisine     .x span 415-423 wall z229-230 baseY 6  wood
//  cuisine-couloir            .z span 195-203 wall x461-462 baseY 6  wood
//  salle-a-manger-couloir     .z span 270-278 wall x461-462 baseY 6  wood
//  couloir-garde-manger       .z span 175-183 wall x481-482 baseY 6  wood
//  couloir-sauna              .z span 215-223 wall x481-482 baseY 6  sauna
//  couloir-bain-rez           .z span 255-263 wall x481-482 baseY 6  white
//  couloir-debarras           .z span 295-303 wall x481-482 baseY 6  wood
// Résidence 1er :
//  residence-ouest-etage      .z span 235-243 wall x350-351 baseY 37 glass
//  palier-bureau              .z span 168-176 wall x380-381 baseY 37 wood
//  vestibule-salon-tv         .z span 240-248 wall x380-381 baseY 37 wood
//  bureau-salon-tv            .x span 415-423 wall z229-230 baseY 37 wood
//  bureau-couloir             .z span 195-203 wall x461-462 baseY 37 wood
//  salon-tv-couloir           .z span 270-278 wall x461-462 baseY 37 wood
//  couloir-ascenseur-1        .z span 175-183 wall x481-482 baseY 37 wood
//  couloir-bain-1             .z span 220-228 wall x481-482 baseY 37 white
//  couloir-chambre-ami        .z span 280-288 wall x481-482 baseY 37 wood
// Résidence 2e :
//  palier-chambre             .z span 240-248 wall x380-381 baseY 68 wood
//  annexe-dressing            .z span 168-176 wall x380-381 baseY 68 wood
//  chambre-dressing           .x span 415-423 wall z229-230 baseY 68 wood
//  dressing-couloir           .z span 195-203 wall x461-462 baseY 68 wood
//  chambre-couloir            .z span 270-278 wall x461-462 baseY 68 wood
//  couloir-ascenseur-2        .z span 175-183 wall x481-482 baseY 68 wood
//  couloir-bain-2             .z span 220-228 wall x481-482 baseY 68 white
//  couloir-spa                .z span 280-288 wall x481-482 baseY 68 wood
//  gaine-ascenseur-cachee     .z span 180-188 wall x500-501 baseY 68 wood (cachée, espace au-dessus de la cabine)
// Aile ado :
//  ado-sud                    .x span 590-598 wall z299-300 baseY 6  darkWood
//  ado-chambre-dressing       .z span 205-213 wall x606-607 baseY 6  wood
//  ado-chambre-bain           .z span 260-268 wall x606-607 baseY 6  white
//  ado-salon-chambre-2        .z span 235-243 wall x606-607 baseY 37 wood
// Cinéma :
//  cinema-secret-nord         .x span 390-398 wall z330-331 baseY 6  darkWood (cachée, bibliothèque devant)
//
// Pas des portes (aucun battant à poser) : les 2 baies de garage
// ouvertes x90-120 et x140-170, mur z309-310, y6-30, tablier
// relevé visible sous plafond ; la section coulissante ouverte de
// la baie nord du hall x270-288, z180-181, y6-27 (panneau glissé
// en x289-306, z183-184) ; les fausses portes d'ascenseur
// décoratives fermées sur la gaine x500-501 (face x499,
// z172-179, à chaque niveau) et les portes vitrées fermées de la
// cabine au rez (face x504, z176-184, y6-26).
//
// Tableaux de mission décoratifs (cadre + toile, butin à poser
// devant par le coordinateur) : sauna mur est x528, centre
// z220 y22 ; chambre principale mur sud z317, centre x421 y88 ;
// bureau mur nord z162, centre x421 y50 ; hall mur est x338,
// centre z213 y21. Bonbonnes de propane : débarras résidence,
// centres (x508,z306), (x517,z306), (x512,z314), base y6.
// Pièces secrètes : garage x162-198 z182-223 (entrée x160-161
// z196-204, chariot x149-152 z188-212, couloir libre x153-159) ;
// cinéma x352-448 z332-378 (entrée x390-398 z330-331,
// bibliothèque x380-408 z339-343, couloir libre z332-338) ;
// gaine ascenseur x502-518 z172-188 au-dessus de la cabine
// (plateforme y67 avec trappe x508-514 z178-184).

extension World {

    func buildVillaCotiereComplex(variant: Int) {
        vcGarage()
        vcHall()
        // Pont hall <-> résidence à l'étage : les portes coulissantes
        // se font face (x339-340 / x350-351, z235-243, baseY 37),
        // dalle et garde-corps vitrés comblent le vide x341-349.
        fill(341, 349, 36, 36, 232, 246, Mat.wood)
        fill(341, 349, 37, 44, 232, 233, Mat.glass)
        fill(341, 349, 37, 44, 245, 246, Mat.glass)
        fill(341, 349, 45, 45, 232, 233, Mat.woodDark)
        fill(341, 349, 45, 45, 245, 246, Mat.woodDark)
        vcResidence()
        vcTeenWing()
        vcCinema()
        if variant == 1 {
            vcVariantCrates()
        }
        // variant 2 : nuit gérée par la lumière, rien de spécial.
    }

    // MARK: - Helpers génériques vc

    /// Fondations périmétriques y0-4 + dalle y5 sur l'emprise.
    func vcFoundation(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int, _ slab: UInt8) {
        fill(x0, x1, 0, 4, z0, z0 + 1, Mat.concrete)
        fill(x0, x1, 0, 4, z1 - 1, z1, Mat.concrete)
        fill(x0, x0 + 1, 0, 4, z0, z1, Mat.concrete)
        fill(x1 - 1, x1, 0, 4, z0, z1, Mat.concrete)
        fill(x0, x1, 5, 5, z0, z1, slab)
    }

    /// Mur le long de x (épaisseur en z), ouvertures 9 x 22 vides.
    /// doors : (span0, span1, baseY).
    func vcWallZ(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                 _ y0: Int, _ y1: Int, _ m: UInt8,
                 _ doors: [(Int, Int, Int)] = []) {
        fill(x0, x1, y0, y1, z0, z1, m)
        for d in doors {
            fill(d.0, d.1, d.2, d.2 + 21, z0, z1, Mat.air)
        }
    }

    /// Mur le long de z (épaisseur en x), ouvertures 9 x 22 vides.
    /// doors : (span0, span1, baseY) étalés en z.
    func vcWallX(_ z0: Int, _ z1: Int, _ x0: Int, _ x1: Int,
                 _ y0: Int, _ y1: Int, _ m: UInt8,
                 _ doors: [(Int, Int, Int)] = []) {
        fill(x0, x1, y0, y1, z0, z1, m)
        for d in doors {
            fill(x0, x1, d.2, d.2 + 21, d.0, d.1, Mat.air)
        }
    }

    /// Baie vitrée dans un mur le long de x : cadre bois foncé,
    /// verre, montants verticaux réguliers.
    func vcGlassZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                  _ z0: Int, _ z1: Int) {
        fill(x0, x1, y0, y1, z0, z1, Mat.woodDark)
        if x1 - x0 >= 2 && y1 - y0 >= 2 {
            fill(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z0, z1, Mat.glass)
        }
        var x = x0 + 14
        while x < x1 - 1 {
            fill(x, x, y0 + 1, y1 - 1, z0, z1, Mat.woodDark)
            x += 14
        }
        if y1 - y0 >= 18 {
            let ym = (y0 + y1) / 2
            fill(x0 + 1, x1 - 1, ym, ym, z0, z1, Mat.woodDark)
        }
    }

    /// Baie vitrée dans un mur le long de z.
    func vcGlassX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int,
                  _ x0: Int, _ x1: Int) {
        fill(x0, x1, y0, y1, z0, z1, Mat.woodDark)
        if z1 - z0 >= 2 && y1 - y0 >= 2 {
            fill(x0, x1, y0 + 1, y1 - 1, z0 + 1, z1 - 1, Mat.glass)
        }
        var z = z0 + 14
        while z < z1 - 1 {
            fill(x0, x1, y0 + 1, y1 - 1, z, z, Mat.woodDark)
            z += 14
        }
        if y1 - y0 >= 18 {
            let ym = (y0 + y1) / 2
            fill(x0, x1, ym, ym, z0 + 1, z1 - 1, Mat.woodDark)
        }
    }

    /// Dalle horizontale 1 voxel avec trémies (x0, x1, z0, z1).
    func vcSlab(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                _ y: Int, _ m: UInt8, _ holes: [(Int, Int, Int, Int)] = []) {
        fill(x0, x1, y, y, z0, z1, m)
        for h in holes {
            fill(h.0, h.1, y, y, h.2, h.3, Mat.air)
        }
    }

    /// Toit plat à débord : dalle y..y+slab-1 sur l'emprise élargie
    /// donnée, acrotère périmétrique au-dessus, liseré bois dessous.
    func vcRoof(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                _ y: Int, _ slab: Int) {
        fill(x0, x1, y, y + slab - 1, z0, z1, Mat.concrete)
        fill(x0, x1, y, y, z0, z0, Mat.woodDark)
        fill(x0, x1, y, y, z1, z1, Mat.woodDark)
        fill(x0, x0, y, y, z0, z1, Mat.woodDark)
        fill(x1, x1, y, y, z0, z1, Mat.woodDark)
        let py0 = y + slab
        let py1 = y + slab + 1
        fill(x0 + 2, x1 - 2, py0, py1, z0 + 2, z0 + 3, Mat.wallWhite)
        fill(x0 + 2, x1 - 2, py0, py1, z1 - 3, z1 - 2, Mat.wallWhite)
        fill(x0 + 2, x0 + 3, py0, py1, z0 + 2, z1 - 2, Mat.wallWhite)
        fill(x1 - 3, x1 - 2, py0, py1, z0 + 2, z1 - 2, Mat.wallWhite)
        fill(x0 + 4, x1 - 4, py0, py0, z0 + 4, z1 - 4, Mat.pavement)
    }

    /// Escalier droit le long de z : 10 marches pleines, giron 4,
    /// montée 3 par pas (franchissable pas à pas), dernière marche
    /// à baseY+29, palier dalle à baseY+30. dir -1 : monte vers le
    /// nord depuis zBottom (bord sud de la 1re marche) ; dir +1 :
    /// monte vers le sud depuis zBottom (bord nord de la 1re marche).
    func vcStairsZ(_ x0: Int, _ x1: Int, _ zBottom: Int,
                   _ baseY: Int, _ dir: Int, _ m: UInt8) {
        for k in 0..<10 {
            let top = baseY + 2 + 3 * k
            let za: Int
            let zb: Int
            if dir > 0 {
                za = zBottom + 4 * k
                zb = za + 3
            } else {
                zb = zBottom - 4 * k
                za = zb - 3
            }
            fill(x0, x1, baseY, top, za, zb, m)
            // Nez de marche bois foncé sur le bord d'attaque.
            let nose = dir > 0 ? za : zb
            fill(x0, x1, top, top, nose, nose, Mat.woodDark)
        }
    }

    /// Garde-corps le long de z à x fixe, pieds baseY.
    func vcRailZ(_ x: Int, _ z0: Int, _ z1: Int, _ baseY: Int) {
        fill(x, x, baseY + 8, baseY + 9, z0, z1, Mat.woodDark)
        fill(x, x, baseY + 4, baseY + 4, z0, z1, Mat.metal)
        var z = z0
        while z <= z1 {
            fill(x, x, baseY, baseY + 7, z, z, Mat.metal)
            z += 8
        }
        fill(x, x, baseY, baseY + 7, z1, z1, Mat.metal)
    }

    /// Garde-corps le long de x à z fixe, pieds baseY.
    func vcRailX(_ z: Int, _ x0: Int, _ x1: Int, _ baseY: Int) {
        fill(x0, x1, baseY + 8, baseY + 9, z, z, Mat.woodDark)
        fill(x0, x1, baseY + 4, baseY + 4, z, z, Mat.metal)
        var x = x0
        while x <= x1 {
            fill(x, x, baseY, baseY + 7, z, z, Mat.metal)
            x += 8
        }
        fill(x1, x1, baseY, baseY + 7, z, z, Mat.metal)
    }

    /// Tableau / poster sur mur le long de x, face intérieure à z
    /// (1 voxel d'épaisseur, plaqué au mur), centre (cx, cy).
    func vcPaintingZ(_ cx: Int, _ cy: Int, _ z: Int, _ w: Int, _ h: Int,
                     _ canvas: UInt8, _ accent: UInt8, _ frame: UInt8) {
        let x0 = cx - w / 2
        let x1 = x0 + w - 1
        let y0 = cy - h / 2
        let y1 = y0 + h - 1
        fill(x0, x1, y0, y1, z, z, frame)
        fill(x0 + 2, x1 - 2, y0 + 2, y1 - 2, z, z, canvas)
        // Motif abstrait : disque d'accent + bande claire.
        let r = max(2, min(w, h) / 5)
        for dy in -r...r {
            for dx in -r...r {
                if dx * dx + dy * dy <= r * r {
                    putRaw(cx - w / 6 + dx, cy + h / 8 + dy, z, accent)
                }
            }
        }
        fill(x0 + 3, x1 - 3, y0 + 3, y0 + 4, z, z, Mat.white)
        fill(cx + w / 6, cx + w / 6 + 2, y0 + 5, y1 - 4, z, z, accent)
    }

    /// Tableau / poster sur mur le long de z, face intérieure à x.
    func vcPaintingX(_ cz: Int, _ cy: Int, _ x: Int, _ w: Int, _ h: Int,
                     _ canvas: UInt8, _ accent: UInt8, _ frame: UInt8) {
        let z0 = cz - w / 2
        let z1 = z0 + w - 1
        let y0 = cy - h / 2
        let y1 = y0 + h - 1
        fill(x, x, y0, y1, z0, z1, frame)
        fill(x, x, y0 + 2, y1 - 2, z0 + 2, z1 - 2, canvas)
        let r = max(2, min(w, h) / 5)
        for dy in -r...r {
            for dz in -r...r {
                if dz * dz + dy * dy <= r * r {
                    putRaw(x, cy + h / 8 + dy, cz - w / 6 + dz, accent)
                }
            }
        }
        fill(x, x, y0 + 3, y0 + 4, z0 + 3, z1 - 3, Mat.white)
        fill(x, x, y0 + 5, y1 - 4, cz + w / 6, cz + w / 6 + 2, accent)
    }

    /// Panneau d'alarme décoratif plaqué sur mur le long de x.
    func vcAlarmZ(_ x: Int, _ y: Int, _ z: Int) {
        fill(x, x + 2, y, y + 4, z, z, Mat.alarm)
        putRaw(x + 1, y + 3, z, Mat.white)
        putRaw(x + 1, y + 1, z, Mat.black)
    }

    /// Panneau d'alarme décoratif plaqué sur mur le long de z.
    func vcAlarmX(_ z: Int, _ y: Int, _ x: Int) {
        fill(x, x, y, y + 4, z, z + 2, Mat.alarm)
        putRaw(x, y + 3, z + 1, Mat.white)
        putRaw(x, y + 1, z + 1, Mat.black)
    }

    /// Table : plateau y+7..8, 4 pieds. Centre (cx, cz), taille w x d.
    func vcTable(_ cx: Int, _ cz: Int, _ baseY: Int, _ w: Int, _ d: Int,
                 _ top: UInt8, _ leg: UInt8) {
        let x0 = cx - w / 2
        let x1 = x0 + w - 1
        let z0 = cz - d / 2
        let z1 = z0 + d - 1
        fill(x0, x1, baseY + 7, baseY + 8, z0, z1, top)
        fill(x0 + 1, x0 + 2, baseY, baseY + 6, z0 + 1, z0 + 2, leg)
        fill(x1 - 2, x1 - 1, baseY, baseY + 6, z0 + 1, z0 + 2, leg)
        fill(x0 + 1, x0 + 2, baseY, baseY + 6, z1 - 2, z1 - 1, leg)
        fill(x1 - 2, x1 - 1, baseY, baseY + 6, z1 - 2, z1 - 1, leg)
    }

    /// Chaise 6 x 6, dossier du côté backDir (0 nord, 1 sud,
    /// 2 ouest, 3 est). Coin nord-ouest (x, z).
    func vcChair(_ x: Int, _ z: Int, _ baseY: Int, _ backDir: Int, _ m: UInt8) {
        fill(x, x + 5, baseY + 4, baseY + 5, z, z + 5, m)
        fill(x, x + 1, baseY, baseY + 3, z, z + 1, Mat.woodDark)
        fill(x + 4, x + 5, baseY, baseY + 3, z, z + 1, Mat.woodDark)
        fill(x, x + 1, baseY, baseY + 3, z + 4, z + 5, Mat.woodDark)
        fill(x + 4, x + 5, baseY, baseY + 3, z + 4, z + 5, Mat.woodDark)
        switch backDir {
        case 0: fill(x, x + 5, baseY + 6, baseY + 11, z, z + 1, m)
        case 1: fill(x, x + 5, baseY + 6, baseY + 11, z + 4, z + 5, m)
        case 2: fill(x, x + 1, baseY + 6, baseY + 11, z, z + 5, m)
        default: fill(x + 4, x + 5, baseY + 6, baseY + 11, z, z + 5, m)
        }
    }

    /// Canapé sur l'emprise donnée, dossier le long du bord
    /// backDir (0 nord, 1 sud, 2 ouest, 3 est).
    func vcSofa(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                _ baseY: Int, _ backDir: Int, _ m: UInt8) {
        fill(x0, x1, baseY, baseY + 3, z0, z1, Mat.woodDark)
        fill(x0 + 1, x1 - 1, baseY + 4, baseY + 5, z0 + 1, z1 - 1, m)
        switch backDir {
        case 0: fill(x0, x1, baseY + 4, baseY + 11, z0, z0 + 2, m)
        case 1: fill(x0, x1, baseY + 4, baseY + 11, z1 - 2, z1, m)
        case 2: fill(x0, x0 + 2, baseY + 4, baseY + 11, z0, z1, m)
        default: fill(x1 - 2, x1, baseY + 4, baseY + 11, z0, z1, m)
        }
        if backDir == 0 || backDir == 1 {
            fill(x0, x0 + 2, baseY + 4, baseY + 8, z0, z1, m)
            fill(x1 - 2, x1, baseY + 4, baseY + 8, z0, z1, m)
        } else {
            fill(x0, x1, baseY + 4, baseY + 8, z0, z0 + 2, m)
            fill(x0, x1, baseY + 4, baseY + 8, z1 - 2, z1, m)
        }
        // Coussins d'accent.
        let cx = (x0 + x1) / 2
        let cz = (z0 + z1) / 2
        fill(cx - 3, cx + 3, baseY + 6, baseY + 8, cz - 3, cz + 3, Mat.carpet)
    }

    /// Bibliothèque le long de x sur l'emprise donnée, hauteur h.
    func vcShelfZ(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                  _ baseY: Int, _ h: Int) {
        fill(x0, x0 + 1, baseY, baseY + h - 1, z0, z1, Mat.woodDark)
        fill(x1 - 1, x1, baseY, baseY + h - 1, z0, z1, Mat.woodDark)
        fill(x0, x1, baseY + h - 2, baseY + h - 1, z0, z1, Mat.woodDark)
        fill(x0, x1, baseY, baseY + 1, z0, z1, Mat.woodDark)
        let palette: [UInt8] = [Mat.books, Mat.red, Mat.blue, Mat.yellow,
                                Mat.emerald, Mat.wood, Mat.fabric]
        var level = 0
        var y = baseY + 2
        while y + 5 <= baseY + h - 3 {
            fill(x0 + 2, x1 - 2, y, y, z0, z1, Mat.woodDark)
            var x = x0 + 3
            var i = level * 3
            while x <= x1 - 4 {
                let bw = 2 + (i * 7) % 3
                fill(x, min(x + bw - 1, x1 - 3), y + 1, y + 5,
                     z0 + 1, z1 - 1, palette[i % palette.count])
                x += bw + 1
                i += 1
            }
            y += 7
            level += 1
        }
    }

    /// Bibliothèque le long de z sur l'emprise donnée, hauteur h.
    func vcShelfX(_ z0: Int, _ z1: Int, _ x0: Int, _ x1: Int,
                  _ baseY: Int, _ h: Int) {
        fill(x0, x1, baseY, baseY + h - 1, z0, z0 + 1, Mat.woodDark)
        fill(x0, x1, baseY, baseY + h - 1, z1 - 1, z1, Mat.woodDark)
        fill(x0, x1, baseY + h - 2, baseY + h - 1, z0, z1, Mat.woodDark)
        fill(x0, x1, baseY, baseY + 1, z0, z1, Mat.woodDark)
        let palette: [UInt8] = [Mat.books, Mat.blue, Mat.red, Mat.wood,
                                Mat.yellow, Mat.fabric, Mat.emerald]
        var level = 0
        var y = baseY + 2
        while y + 5 <= baseY + h - 3 {
            fill(x0, x1, y, y, z0 + 2, z1 - 2, Mat.woodDark)
            var z = z0 + 3
            var i = level * 5
            while z <= z1 - 4 {
                let bw = 2 + (i * 5) % 3
                fill(x0 + 1, x1 - 1, y + 1, y + 5,
                     z, min(z + bw - 1, z1 - 3), palette[i % palette.count])
                z += bw + 1
                i += 1
            }
            y += 7
            level += 1
        }
    }

    /// Armoire / placard plein avec joints de portes et poignées
    /// sur les faces nord et sud.
    func vcWardrobe(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                    _ baseY: Int, _ h: Int, _ m: UInt8) {
        fill(x0, x1, baseY, baseY + h - 1, z0, z1, m)
        fill(x0, x1, baseY + h - 1, baseY + h - 1, z0, z1, Mat.woodDark)
        var x = x0 + 8
        while x < x1 {
            fill(x, x, baseY + 2, baseY + h - 3, z0, z0, Mat.woodDark)
            fill(x, x, baseY + 2, baseY + h - 3, z1, z1, Mat.woodDark)
            putRaw(x - 1, baseY + 10, z0, Mat.gold)
            putRaw(x - 1, baseY + 10, z1, Mat.gold)
            x += 9
        }
    }

    /// Comptoir / plan de travail : caissons + dessus marbre.
    func vcCounter(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                   _ baseY: Int, _ body: UInt8) {
        fill(x0, x1, baseY, baseY + 7, z0, z1, body)
        fill(x0, x1, baseY + 8, baseY + 9, z0, z1, Mat.marble)
        var x = x0 + 7
        while x < x1 {
            fill(x, x, baseY + 1, baseY + 6, z0, z0, Mat.woodDark)
            fill(x, x, baseY + 1, baseY + 6, z1, z1, Mat.woodDark)
            x += 8
        }
    }

    /// Lit sur l'emprise donnée, tête au nord si headNorth.
    func vcBed(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
               _ baseY: Int, _ blanket: UInt8, _ headNorth: Bool) {
        fill(x0, x1, baseY, baseY + 3, z0, z1, Mat.woodDark)
        fill(x0 + 1, x1 - 1, baseY + 4, baseY + 6, z0 + 1, z1 - 1, Mat.white)
        if headNorth {
            fill(x0, x1, baseY, baseY + 12, z0, z0 + 1, Mat.woodDark)
            fill(x0 + 2, x1 - 2, baseY + 7, baseY + 8, z0 + 2, z0 + 7, Mat.white)
            fill(x0 + 1, x1 - 1, baseY + 7, baseY + 7, z0 + 9, z1 - 1, blanket)
        } else {
            fill(x0, x1, baseY, baseY + 12, z1 - 1, z1, Mat.woodDark)
            fill(x0 + 2, x1 - 2, baseY + 7, baseY + 8, z1 - 7, z1 - 2, Mat.white)
            fill(x0 + 1, x1 - 1, baseY + 7, baseY + 7, z0 + 1, z1 - 9, blanket)
        }
    }

    /// Plante en pot : pot terre cuite, tronc, feuillage sphérique.
    func vcPlant(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x - 3, x + 3, baseY, baseY + 4, z - 3, z + 3, Mat.terracotta)
        fill(x - 1, x + 1, baseY + 5, baseY + 9, z - 1, z + 1, Mat.trunk)
        sphere(x, baseY + 14, z, 5, Mat.leaves)
        sphere(x + 3, baseY + 11, z - 2, 3, Mat.hedge)
    }

    /// Lampadaire : pied, tige, abat-jour jaune.
    func vcLamp(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x - 2, x + 2, baseY, baseY, z - 2, z + 2, Mat.metal)
        fill(x, x, baseY + 1, baseY + 13, z, z, Mat.metal)
        fill(x - 3, x + 3, baseY + 14, baseY + 17, z - 3, z + 3, Mat.yellow)
        fill(x - 2, x + 2, baseY + 18, baseY + 18, z - 2, z + 2, Mat.yellow)
    }

    /// Suspension : tige du plafond ceilY jusqu'à l'abat-jour.
    func vcPendant(_ x: Int, _ z: Int, _ ceilY: Int, _ dropTo: Int) {
        fill(x, x, dropTo + 4, ceilY, z, z, Mat.metal)
        fill(x - 4, x + 4, dropTo, dropTo + 3, z - 4, z + 4, Mat.yellow)
        fill(x - 2, x + 2, dropTo - 1, dropTo - 1, z - 2, z + 2, Mat.white)
    }

    /// Caisse / carton sobre posé au sol.
    func vcCrate(_ x: Int, _ z: Int, _ baseY: Int, _ s: Int, _ m: UInt8) {
        fill(x, x + s - 1, baseY, baseY + s - 1, z, z + s - 1, m)
        fill(x, x + s - 1, baseY + s - 1, baseY + s - 1, z, z, Mat.woodDark)
        fill(x, x + s - 1, baseY + s - 1, baseY + s - 1, z + s - 1, z + s - 1, Mat.woodDark)
    }

    /// Rangée de bouteilles sur un dessus à hauteur y (posées sur y).
    func vcBottles(_ x0: Int, _ x1: Int, _ y: Int, _ z: Int) {
        let palette: [UInt8] = [Mat.emerald, Mat.red, Mat.blue, Mat.yellow, Mat.books]
        var x = x0
        var i = 0
        while x + 1 <= x1 {
            fill(x, x + 1, y + 1, y + 4, z, z + 1, palette[i % palette.count])
            putRaw(x, y + 5, z, Mat.gold)
            x += 4
            i += 1
        }
    }

    /// Téléviseur sur mur le long de x, face à z, centre (cx, cy).
    func vcTVZ(_ cx: Int, _ cy: Int, _ z: Int, _ w: Int, _ h: Int) {
        let x0 = cx - w / 2
        let x1 = x0 + w - 1
        let y0 = cy - h / 2
        let y1 = y0 + h - 1
        fill(x0, x1, y0, y1, z, z, Mat.black)
        fill(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z, z, Mat.blue)
        fill(x0 + 3, cx - 2, y0 + 3, y1 - 4, z, z, Mat.white)
        fill(cx + 2, x1 - 4, y0 + 2, y0 + 4, z, z, Mat.yellow)
    }

    /// Sculpture abstraite sur socle : blocs pivotés empilés +
    /// sphère dorée. Socle marbre, corps métal/émeraude.
    func vcSculpture(_ x: Int, _ z: Int, _ baseY: Int, _ h: Int, _ m: UInt8) {
        fill(x - 5, x + 5, baseY, baseY + 5, z - 5, z + 5, Mat.marble)
        var y = baseY + 6
        var i = 0
        while y + 4 <= baseY + h - 6 {
            let off = (i % 3 - 1) * 2
            fill(x - 3 + off, x + 3 + off, y, y + 3, z - 3 - off, z + 3 - off, m)
            y += 4
            i += 1
        }
        sphere(x, baseY + h - 3, z, 4, Mat.gold)
    }

    /// Bonbonne de propane rouge bien identifiable : corps
    /// cylindrique approché, bande blanche, robinet métal.
    func vcPropane(_ cx: Int, _ cz: Int, _ baseY: Int) {
        for dy in 0...13 {
            for dz in -3...3 {
                for dx in -3...3 {
                    if dx * dx + dz * dz <= 11 {
                        putRaw(cx + dx, baseY + dy, cz + dz, Mat.red)
                    }
                }
            }
        }
        for dz in -3...3 {
            for dx in -3...3 {
                if dx * dx + dz * dz <= 11 {
                    putRaw(cx + dx, baseY + 6, cz + dz, Mat.white)
                    putRaw(cx + dx, baseY + 14, cz + dz, Mat.red)
                }
            }
        }
        fill(cx - 1, cx + 1, baseY + 15, baseY + 16, cz - 1, cz + 1, Mat.metal)
        putRaw(cx, baseY + 17, cz, Mat.yellow)
        fill(cx - 3, cx + 3, baseY, baseY, cz - 3, cz + 3, Mat.black)
    }

    /// Pile de pneus : anneaux noirs empilés, moyeu métal.
    func vcTires(_ cx: Int, _ cz: Int, _ baseY: Int, _ n: Int) {
        for i in 0..<n {
            let y = baseY + i * 4
            fill(cx - 4, cx + 4, y, y + 3, cz - 4, cz + 4, Mat.black)
            fill(cx - 2, cx + 2, y, y + 3, cz - 2, cz + 2, Mat.metal)
            fill(cx - 1, cx + 1, y, y + 3, cz - 1, cz + 1, Mat.black)
        }
    }

    /// Voiture de sport sculptée, nez au sud (zFront), 45 x 18
    /// voxels (4,5 x 1,8 m, rétros 2,0 m), hauteur 14 voxels
    /// (1,4 m) : même échelle que les voitures extérieures
    /// (45 x 18 x 13) et que le break de référence Teardown
    /// (47 x 17). Pieds baseY : roues, bas de caisse, capot
    /// incliné, habitacle vitré, toit, aileron, phares, feux,
    /// calandre, rétroviseurs, bande de course.
    func vcCar(_ cx: Int, _ zFront: Int, _ baseY: Int,
               _ body: UInt8, _ stripe: UInt8) {
        let x0 = cx - 8
        let x1 = cx + 9
        let zR = zFront - 44
        // Roues + moyeux (diamètre 6 voxels = 0,6 m).
        for wz in [zFront - 10, zR + 5] {
            fill(x0, x0 + 3, baseY, baseY + 5, wz, wz + 5, Mat.black)
            fill(x1 - 3, x1, baseY, baseY + 5, wz, wz + 5, Mat.black)
            fill(x0, x0, baseY + 2, baseY + 3, wz + 2, wz + 3, Mat.metal)
            fill(x1, x1, baseY + 2, baseY + 3, wz + 2, wz + 3, Mat.metal)
        }
        // Bas de caisse et flancs.
        fill(x0 + 1, x1 - 1, baseY + 2, baseY + 7, zR + 1, zFront - 1, body)
        fill(x0, x0, baseY + 4, baseY + 7, zR + 12, zFront - 17, body)
        fill(x1, x1, baseY + 4, baseY + 7, zR + 12, zFront - 17, body)
        // Nez et capot incliné vers le pare-brise.
        fill(x0 + 1, x1 - 1, baseY + 3, baseY + 5, zFront - 2, zFront, body)
        fill(x0 + 1, x1 - 1, baseY + 6, baseY + 6, zFront - 8, zFront - 1, body)
        fill(x0 + 1, x1 - 1, baseY + 7, baseY + 7, zFront - 16, zFront - 6, body)
        // Habitacle vitré, montants, toit (sommet baseY+13).
        fill(x0 + 2, x1 - 2, baseY + 8, baseY + 11, zR + 12, zFront - 17, Mat.glass)
        fill(x0 + 1, x0 + 2, baseY + 8, baseY + 11, zFront - 18, zFront - 16, body)
        fill(x1 - 2, x1 - 1, baseY + 8, baseY + 11, zFront - 18, zFront - 16, body)
        fill(x0 + 1, x0 + 2, baseY + 8, baseY + 11, zR + 11, zR + 13, body)
        fill(x1 - 2, x1 - 1, baseY + 8, baseY + 11, zR + 11, zR + 13, body)
        fill(x0 + 1, x1 - 1, baseY + 12, baseY + 13, zR + 11, zFront - 16, body)
        // Coffre arrière et aileron.
        fill(x0 + 1, x1 - 1, baseY + 8, baseY + 8, zR + 1, zR + 11, body)
        fill(x0 + 2, x0 + 3, baseY + 9, baseY + 10, zR + 1, zR + 3, Mat.black)
        fill(x1 - 3, x1 - 2, baseY + 9, baseY + 10, zR + 1, zR + 3, Mat.black)
        fill(x0, x1, baseY + 11, baseY + 12, zR, zR + 3, Mat.black)
        // Phares, calandre, feux arrière, échappement.
        fill(x0 + 1, x0 + 4, baseY + 4, baseY + 6, zFront, zFront, Mat.yellow)
        fill(x1 - 4, x1 - 1, baseY + 4, baseY + 6, zFront, zFront, Mat.yellow)
        fill(cx - 3, cx + 4, baseY + 3, baseY + 5, zFront, zFront, Mat.black)
        fill(x0 + 1, x0 + 5, baseY + 5, baseY + 7, zR, zR, Mat.red)
        fill(x1 - 5, x1 - 1, baseY + 5, baseY + 7, zR, zR, Mat.red)
        fill(cx - 4, cx - 2, baseY + 2, baseY + 3, zR, zR, Mat.metal)
        fill(cx + 3, cx + 5, baseY + 2, baseY + 3, zR, zR, Mat.metal)
        // Rétroviseurs et bande de course centrale.
        fill(x0 - 1, x0, baseY + 8, baseY + 10, zFront - 18, zFront - 16, body)
        fill(x1, x1 + 1, baseY + 8, baseY + 10, zFront - 18, zFront - 16, body)
        fill(cx - 1, cx + 1, baseY + 7, baseY + 7, zFront - 14, zFront - 2, stripe)
        fill(cx - 1, cx + 1, baseY + 13, baseY + 13, zR + 11, zFront - 16, stripe)
    }

    /// Longue sculpture dragon sur socle marbre (mezzanine du
    /// hall) : corps segmenté ondulant, ventre doré, crête, pattes,
    /// ailes déployées, tête cornue à l'est, queue effilée à l'ouest.
    func vcDragon(_ x0: Int, _ cz: Int, _ baseY: Int) {
        fill(x0, x0 + 106, baseY, baseY + 2, cz - 8, cz + 8, Mat.marble)
        fill(x0, x0 + 106, baseY + 3, baseY + 3, cz - 8, cz - 7, Mat.gold)
        fill(x0, x0 + 106, baseY + 3, baseY + 3, cz + 7, cz + 8, Mat.gold)
        let wave = [0, 2, 3, 2, 0, -2, -3, -2, 0, 2, 3, 2, 0]
        for i in 0..<13 {
            let cx = x0 + 14 + i * 7
            let cy = baseY + 11 + wave[i]
            sphere(cx, cy, cz, 5, Mat.emerald)
            sphere(cx, cy - 4, cz, 3, Mat.gold)
            fill(cx, cx + 1, cy + 5, cy + 7, cz, cz, Mat.gold)
        }
        // Pattes griffues posées sur le socle.
        for lx in [x0 + 24, x0 + 52, x0 + 80] {
            fill(lx, lx + 3, baseY + 3, baseY + 8, cz - 7, cz - 4, Mat.emerald)
            fill(lx, lx + 3, baseY + 3, baseY + 8, cz + 4, cz + 7, Mat.emerald)
            fill(lx - 1, lx + 4, baseY + 3, baseY + 4, cz - 8, cz - 4, Mat.gold)
            fill(lx - 1, lx + 4, baseY + 3, baseY + 4, cz + 4, cz + 8, Mat.gold)
        }
        // Ailes déployées en éventail, membranes fabric bordées métal.
        for s in 0..<6 {
            let wy = baseY + 15 + s * 2
            fill(x0 + 44 - s, x0 + 62 - s, wy, wy + 1, cz - 6 - s * 2, cz - 5 - s * 2, Mat.fabric)
            fill(x0 + 44 - s, x0 + 62 - s, wy, wy + 1, cz + 5 + s * 2, cz + 6 + s * 2, Mat.fabric)
            putRaw(x0 + 62 - s, wy + 2, cz - 5 - s * 2, Mat.metal)
            putRaw(x0 + 62 - s, wy + 2, cz + 5 + s * 2, Mat.metal)
        }
        // Tête à l'est : crâne, museau, cornes, yeux, langue.
        let hx = x0 + 98
        sphere(hx, baseY + 13, cz, 5, Mat.emerald)
        fill(hx + 3, hx + 10, baseY + 10, baseY + 13, cz - 3, cz + 3, Mat.emerald)
        fill(hx + 9, hx + 10, baseY + 9, baseY + 9, cz - 2, cz + 2, Mat.white)
        fill(hx + 11, hx + 13, baseY + 10, baseY + 10, cz, cz, Mat.red)
        fill(hx - 3, hx - 1, baseY + 17, baseY + 21, cz - 4, cz - 3, Mat.gold)
        fill(hx - 3, hx - 1, baseY + 17, baseY + 21, cz + 3, cz + 4, Mat.gold)
        putRaw(hx + 4, baseY + 15, cz - 4, Mat.red)
        putRaw(hx + 4, baseY + 15, cz + 4, Mat.red)
        // Queue effilée recourbée à l'ouest.
        sphere(x0 + 8, baseY + 10, cz, 4, Mat.emerald)
        sphere(x0 + 3, baseY + 12, cz + 2, 3, Mat.emerald)
        fill(x0, x0 + 1, baseY + 14, baseY + 17, cz + 3, cz + 4, Mat.gold)
    }

    /// Globe terrestre sur support : sphère bleue à continents
    /// verts, axe incliné suggéré par une tige diagonale métal,
    /// socle marbre et fourche.
    func vcGlobe(_ cx: Int, _ cz: Int, _ baseY: Int) {
        fill(cx - 7, cx + 7, baseY, baseY + 1, cz - 7, cz + 7, Mat.marble)
        fill(cx - 2, cx + 2, baseY + 2, baseY + 9, cz - 2, cz + 2, Mat.woodDark)
        let cy = baseY + 19
        sphere(cx, cy, cz, 9, Mat.blue)
        for dy in -9...9 {
            for dz in -9...9 {
                for dx in -9...9 {
                    let d2 = dx * dx + dy * dy + dz * dz
                    if d2 >= 64 && d2 <= 81 {
                        let n = (dx * 7 + dy * 13 + dz * 5 + 200) % 11
                        if n < 3 {
                            putRaw(cx + dx, cy + dy, cz + dz, Mat.emerald)
                        } else if dy > 7 {
                            putRaw(cx + dx, cy + dy, cz + dz, Mat.white)
                        }
                    }
                }
            }
        }
        // Axe incliné traversant, pointes dorées.
        for t in -12...12 {
            putRaw(cx + t / 3, cy + t, cz, Mat.metal)
        }
        sphere(cx - 4, cy - 12, cz, 2, Mat.gold)
        sphere(cx + 4, cy + 12, cz, 2, Mat.gold)
        fill(cx - 5, cx - 3, baseY + 2, cy - 12, cz - 1, cz + 1, Mat.metal)
    }

    // MARK: - Garage principal + pièce secrète + passerelle

    func vcGarage() {
        vcFoundation(70, 200, 180, 310, Mat.pavement)
        // Finitions de sol rez : voies de circulation asphalte,
        // pièce secrète parquet.
        fill(76, 194, 5, 5, 232, 308, Mat.asphalt)
        fill(162, 198, 5, 5, 182, 223, Mat.wood)
        // Murs rez y6-35.
        vcWallZ(70, 200, 180, 181, 6, 35, Mat.wallWhite)
        vcWallZ(70, 200, 309, 310, 6, 35, Mat.wallWhite, [(180, 188, 6)])
        vcWallX(180, 310, 70, 71, 6, 35, Mat.wallWhite)
        vcWallX(180, 310, 199, 200, 6, 35, Mat.wallWhite, [(240, 248, 6)])
        // Baies de garage ouvertes sud, tablier relevé sous plafond.
        for bay in [(90, 120), (140, 170)] {
            fill(bay.0, bay.1, 6, 30, 309, 310, Mat.air)
            fill(bay.0, bay.1, 29, 30, 296, 308, Mat.metal)
            var z = 297
            while z <= 307 {
                fill(bay.0, bay.1, 28, 28, z, z, Mat.black)
                z += 3
            }
            fill(bay.0 - 1, bay.0 - 1, 6, 30, 308, 308, Mat.metal)
            fill(bay.1 + 1, bay.1 + 1, 6, 30, 308, 308, Mat.metal)
        }
        // Vitrages rez.
        vcGlassZ(85, 115, 16, 30, 180, 181)
        vcGlassZ(175, 190, 22, 30, 180, 181)
        vcGlassZ(122, 138, 14, 30, 309, 310)
        vcGlassX(215, 260, 14, 30, 70, 71)
        vcGlassX(258, 295, 14, 30, 199, 200)
        vcGlassX(190, 225, 16, 30, 199, 200)
        // Cloisons pièce secrète (coin nord-est).
        vcWallX(182, 225, 160, 161, 6, 35, Mat.plaster, [(196, 204, 6)])
        vcWallZ(160, 198, 224, 225, 6, 35, Mat.plaster)
        // Dalle étage y36, trémie escalier ouest.
        vcSlab(70, 200, 180, 310, 36, Mat.wood, [(72, 82, 190, 229)])
        fill(84, 198, 36, 36, 232, 308, Mat.carpet)
        // Murs étage y37-66, grande baie vitrée sud.
        vcWallZ(70, 200, 180, 181, 37, 66, Mat.wallWhite)
        vcWallZ(70, 200, 309, 310, 37, 66, Mat.wallWhite)
        vcWallX(180, 310, 70, 71, 37, 66, Mat.wallWhite)
        vcWallX(180, 310, 199, 200, 37, 66, Mat.wallWhite, [(240, 248, 37)])
        vcGlassZ(85, 185, 40, 62, 309, 310)
        vcGlassZ(85, 185, 42, 62, 180, 181)
        vcGlassX(200, 280, 42, 62, 70, 71)
        vcGlassX(190, 230, 42, 62, 199, 200)
        vcGlassX(258, 295, 42, 62, 199, 200)
        // Accents bois verticaux en façade sud (dans l'épaisseur).
        for ax in [74, 78, 130, 134, 192, 196] {
            fill(ax, ax + 1, 6, 66, 310, 310, Mat.woodDark)
        }
        vcRoof(67, 203, 177, 313, 67, 2)
        // Escalier ouest rez -> étage, garde-corps de trémie.
        vcStairsZ(72, 82, 229, 6, -1, Mat.concrete)
        vcRailZ(83, 190, 229, 37)
        vcRailX(230, 72, 83, 37)
        // 4 voitures sculptées face aux baies.
        vcCar(88, 282, 6, Mat.red, Mat.white)
        vcCar(116, 282, 6, Mat.blue, Mat.yellow)
        vcCar(144, 282, 6, Mat.yellow, Mat.black)
        vcCar(172, 282, 6, Mat.emerald, Mat.white)
        // Établis nord, casiers est, pneus, posters de course.
        vcCounter(78, 145, 183, 189, 6, Mat.metal)
        fill(84, 96, 16, 19, 184, 188, Mat.red)
        fill(108, 118, 16, 18, 184, 188, Mat.black)
        vcBottles(124, 142, 15, 185)
        vcWardrobe(193, 198, 235, 285, 6, 24, Mat.metal)
        vcTires(80, 296, 6, 3)
        vcTires(194, 296, 6, 2)
        vcPaintingZ(132, 26, 182, 22, 12, Mat.red, Mat.yellow, Mat.black)
        vcPaintingZ(80, 24, 308, 16, 14, Mat.blue, Mat.white, Mat.black)
        vcPaintingX(275, 24, 72, 24, 14, Mat.yellow, Mat.red, Mat.black)
        vcAlarmZ(176, 12, 308)
        vcPlant(76, 304, 6)
        // Grand chariot à outils destructible masquant l'entrée
        // secrète, couloir latéral libre x153-159 (7 voxels).
        fill(149, 152, 6, 21, 188, 212, Mat.red)
        fill(149, 152, 22, 23, 188, 212, Mat.metal)
        var dz = 191
        while dz <= 209 {
            fill(149, 149, 8, 19, dz, dz, Mat.black)
            putRaw(149, 14, dz + 2, Mat.metal)
            dz += 6
        }
        fill(149, 150, 6, 7, 189, 192, Mat.black)
        fill(149, 150, 6, 7, 208, 211, Mat.black)
        fill(146, 148, 24, 24, 196, 204, Mat.wood)
        vcBottles(146, 148, 24, 198)
        vcSecretRoom()
        // Étage garage : sculpture centrale, salon baie sud,
        // bibliothèque nord, bureau.
        vcSculpture(135, 245, 37, 24, Mat.metal)
        vcSofa(100, 132, 292, 302, 37, 1, Mat.fabric)
        vcTable(116, 284, 37, 20, 10, Mat.marble, Mat.woodDark)
        vcShelfZ(90, 140, 182, 186, 37, 24)
        vcTable(165, 205, 37, 24, 12, Mat.wood, Mat.woodDark)
        vcChair(160, 214, 37, 0, Mat.fabric)
        vcPaintingZ(170, 54, 182, 26, 16, Mat.blue, Mat.gold, Mat.woodDark)
        vcPlant(78, 300, 37)
        vcPlant(192, 190, 37)
        vcLamp(140, 300, 37)
        vcPendant(135, 245, 66, 58)
        // Passerelle vers le hall : dalle y36, piles aux extrémités
        // (passage rez libre au centre), garde-corps vitrés.
        fill(202, 208, 36, 36, 235, 255, Mat.wood)
        fill(203, 207, 6, 35, 235, 237, Mat.concrete)
        fill(203, 207, 6, 35, 253, 255, Mat.concrete)
        fill(202, 208, 37, 44, 235, 235, Mat.glass)
        fill(202, 208, 37, 44, 255, 255, Mat.glass)
        fill(202, 208, 45, 46, 235, 235, Mat.woodDark)
        fill(202, 208, 45, 46, 255, 255, Mat.woodDark)
    }

    /// Pièce secrète du garage : radio, moteur exposé, mur de
    /// trophées, livres, service à thé, urne, petit train jouet.
    func vcSecretRoom() {
        // Radio sur étagère mur nord.
        fill(182, 196, 16, 17, 183, 186, Mat.woodDark)
        fill(184, 192, 18, 23, 183, 185, Mat.wood)
        fill(185, 188, 19, 22, 186, 186, Mat.black)
        putRaw(190, 20, 186, Mat.gold)
        putRaw(191, 20, 186, Mat.red)
        fill(191, 191, 24, 30, 184, 184, Mat.metal)
        // Urne sur piédestal coin nord-est.
        fill(192, 197, 6, 13, 184, 189, Mat.marble)
        sphere(194, 17, 186, 3, Mat.gold)
        fill(193, 195, 20, 21, 186, 188, Mat.gold)
        // Service à thé sur petite table.
        vcTable(177, 189, 6, 12, 8, Mat.woodDark, Mat.woodDark)
        sphere(175, 17, 189, 2, Mat.white)
        putRaw(177, 18, 189, Mat.gold)
        fill(179, 180, 15, 16, 187, 188, Mat.white)
        fill(179, 180, 15, 16, 190, 191, Mat.white)
        // Moteur exposé sur support, centre-est.
        fill(180, 190, 6, 11, 198, 204, Mat.metal)
        fill(178, 192, 12, 19, 196, 206, Mat.black)
        fill(180, 190, 20, 22, 198, 204, Mat.metal)
        for px in [181, 185, 189] {
            fill(px, px + 1, 23, 25, 200, 202, Mat.red)
        }
        sphere(176, 16, 201, 3, Mat.metal)
        // Mur de trophées : étagères + coupes dorées, mur est.
        for sy in [14, 22] {
            fill(194, 198, sy, sy + 1, 192, 210, Mat.woodDark)
            var tz = 194
            while tz <= 206 {
                fill(195, 197, sy + 2, sy + 3, tz, tz + 2, Mat.gold)
                fill(196, 196, sy + 4, sy + 5, tz + 1, tz + 1, Mat.gold)
                fill(195, 197, sy + 6, sy + 7, tz, tz + 2, Mat.gold)
                tz += 6
            }
        }
        // Livres mur ouest (hors arc de la porte secrète).
        vcShelfX(214, 222, 162, 166, 6, 24)
        // Petit train jouet sur table sud : rails, locomotive, wagons.
        vcTable(184, 217, 6, 26, 10, Mat.wood, Mat.woodDark)
        fill(172, 196, 15, 15, 215, 215, Mat.metal)
        fill(172, 196, 15, 15, 219, 219, Mat.metal)
        var tx = 172
        while tx <= 195 {
            fill(tx, tx + 1, 15, 15, 214, 220, Mat.woodDark)
            tx += 4
        }
        fill(188, 196, 16, 19, 215, 219, Mat.red)
        fill(188, 191, 20, 23, 215, 219, Mat.black)
        fill(194, 195, 20, 22, 216, 218, Mat.black)
        sphere(197, 18, 217, 2, Mat.gold)
        fill(179, 186, 16, 19, 215, 219, Mat.blue)
        fill(171, 177, 16, 18, 215, 219, Mat.yellow)
        for wx in [172, 176, 180, 184, 189, 193] {
            putRaw(wx, 15, 215, Mat.black)
            putRaw(wx, 15, 219, Mat.black)
        }
    }

    // MARK: - Hall double hauteur + mezzanine dragon

    func vcHall() {
        vcFoundation(210, 340, 180, 310, Mat.marble)
        fill(245, 305, 5, 5, 225, 300, Mat.carpet)
        // Murs double hauteur y6-66.
        vcWallZ(210, 340, 180, 181, 6, 66, Mat.wallWhite)
        vcWallZ(210, 340, 309, 310, 6, 66, Mat.wallWhite)
        vcWallX(180, 310, 210, 211, 6, 66, Mat.wallWhite,
                [(240, 248, 6), (240, 248, 37)])
        vcWallX(180, 310, 339, 340, 6, 66, Mat.wallWhite,
                [(235, 243, 6), (235, 243, 37)])
        // Grande porte d'entrée bois sud 12 x 24, ouverture vide.
        fill(265, 276, 6, 29, 309, 310, Mat.air)
        fill(263, 264, 6, 31, 309, 310, Mat.woodDark)
        fill(277, 278, 6, 31, 309, 310, Mat.woodDark)
        fill(263, 278, 30, 31, 309, 310, Mat.woodDark)
        // Baies coulissantes vitrées nord, une section ouverte avec
        // panneau glissé à l'intérieur.
        vcGlassZ(225, 269, 6, 35, 180, 181)
        vcGlassZ(289, 325, 6, 35, 180, 181)
        fill(270, 288, 6, 27, 180, 181, Mat.air)
        fill(270, 288, 28, 35, 180, 181, Mat.woodDark)
        fill(272, 286, 30, 34, 180, 181, Mat.glass)
        vcGlassZ(289, 306, 6, 27, 183, 184)
        vcGlassZ(225, 325, 40, 62, 180, 181)
        // Vitrages sud et latéraux.
        vcGlassZ(220, 255, 14, 35, 309, 310)
        vcGlassZ(285, 320, 14, 35, 309, 310)
        vcGlassZ(220, 320, 42, 62, 309, 310)
        vcGlassX(190, 225, 14, 35, 210, 211)
        vcGlassX(260, 300, 14, 35, 210, 211)
        vcGlassX(190, 225, 42, 62, 210, 211)
        vcGlassX(190, 225, 14, 35, 339, 340)
        vcGlassX(260, 300, 42, 62, 339, 340)
        for ax in [214, 218, 322, 326] {
            fill(ax, ax + 1, 6, 66, 310, 310, Mat.woodDark)
        }
        // Mezzanine dalle y36 : pont nord + ailes latérales nord,
        // trémies des 2 escaliers symétriques.
        vcSlab(212, 338, 182, 225, 36, Mat.wood)
        vcSlab(212, 245, 226, 260, 36, Mat.wood, [(212, 222, 255, 260)])
        vcSlab(305, 338, 226, 260, 36, Mat.wood, [(328, 338, 255, 260)])
        // Garde-corps mezzanine et trémies.
        vcRailX(225, 246, 304, 37)
        vcRailZ(245, 226, 254, 37)
        vcRailZ(305, 226, 254, 37)
        vcRailZ(223, 255, 260, 37)
        vcRailZ(327, 255, 260, 37)
        vcRoof(207, 343, 177, 313, 67, 2)
        // Escalier symétriques le long des murs latéraux.
        vcStairsZ(212, 222, 294, 6, -1, Mat.marble)
        vcStairsZ(328, 338, 294, 6, -1, Mat.marble)
        // Dragon sur le pont nord de la mezzanine.
        vcDragon(222, 198, 37)
        // Globe central, 2 sculptures, suspensions double hauteur.
        vcGlobe(275, 252, 6)
        vcSculpture(248, 232, 6, 26, Mat.metal)
        vcSculpture(302, 232, 6, 26, Mat.emerald)
        vcPendant(275, 252, 66, 54)
        vcPendant(240, 280, 66, 56)
        vcPendant(310, 280, 66, 56)
        // Armoires encadrant l'entrée, panneaux d'alarme.
        vcWardrobe(232, 250, 300, 308, 6, 26, Mat.wood)
        vcWardrobe(290, 308, 300, 308, 6, 26, Mat.wood)
        vcAlarmZ(260, 12, 308)
        vcAlarmZ(280, 12, 308)
        // Coin salon sous l'aile ouest : canapé, revues, bouteilles.
        vcSofa(224, 244, 262, 272, 6, 0, Mat.fabric)
        vcTable(234, 282, 6, 16, 10, Mat.marble, Mat.woodDark)
        fill(228, 233, 15, 15, 279, 283, Mat.books)
        fill(236, 240, 15, 15, 280, 284, Mat.red)
        vcBottles(228, 240, 14, 286)
        vcLamp(240, 292, 6)
        // Tableau de mission mur est, plantes, banc nord.
        vcPaintingX(213, 21, 338, 26, 18, Mat.emerald, Mat.gold, Mat.woodDark)
        vcPlant(218, 190, 6)
        vcPlant(332, 190, 6)
        vcTable(275, 205, 6, 30, 10, Mat.wood, Mat.woodDark)
        fill(264, 274, 15, 16, 202, 207, Mat.books)
        // Mezzanine : fauteuils lecture ailes, plantes, lampes.
        vcChair(230, 232, 37, 1, Mat.fabric)
        vcChair(238, 232, 37, 1, Mat.fabric)
        vcTable(234, 242, 37, 10, 8, Mat.marble, Mat.woodDark)
        vcChair(312, 232, 37, 1, Mat.carpet)
        vcTable(320, 242, 37, 10, 8, Mat.marble, Mat.woodDark)
        vcPlant(218, 216, 37)
        vcPlant(332, 216, 37)
        vcLamp(240, 218, 37)
        vcShelfX(190, 215, 212, 216, 37, 22)
        vcShelfX(190, 215, 334, 338, 37, 22)
    }

    // MARK: - Résidence 3 niveaux

    func vcResidence() {
        vcFoundation(350, 530, 160, 320, Mat.marble)
        // Finitions de sol rez par pièce (couche dalle y5).
        fill(382, 460, 5, 5, 162, 228, Mat.pavement)
        fill(382, 460, 5, 5, 231, 318, Mat.wood)
        fill(483, 528, 5, 5, 200, 240, Mat.woodDark)
        fill(483, 528, 5, 5, 242, 278, Mat.poolTile)
        fill(352, 379, 5, 5, 220, 318, Mat.carpet)
        // Murs extérieurs y6-97.
        vcWallZ(350, 530, 160, 161, 6, 97, Mat.wallWhite)
        vcWallZ(350, 530, 319, 320, 6, 97, Mat.wallWhite,
                [(430, 438, 6), (466, 474, 6)])
        vcWallX(160, 320, 350, 351, 6, 97, Mat.wallWhite,
                [(235, 243, 6), (235, 243, 37)])
        vcWallX(160, 320, 529, 530, 6, 97, Mat.wallWhite)
        // Vitrages par niveau : nord, sud, ouest, est.
        for base in [6, 37, 68] {
            vcGlassZ(390, 450, base + 8, base + 24, 160, 161)
            vcGlassZ(470, 495, base + 8, base + 24, 160, 161)
            vcGlassX(190, 220, base + 8, base + 24, 350, 351)
            vcGlassX(260, 300, base + 8, base + 24, 350, 351)
            vcGlassX(205, 232, base + 10, base + 22, 529, 530)
            vcGlassX(258, 300, base + 8, base + 24, 529, 530)
        }
        vcGlassZ(370, 420, 10, 30, 319, 320)
        vcGlassZ(450, 520, 10, 30, 319, 320)
        vcGlassZ(365, 385, 45, 61, 319, 320)
        vcGlassZ(455, 520, 45, 61, 319, 320)
        vcGlassZ(365, 395, 76, 92, 319, 320)
        vcGlassZ(450, 520, 76, 92, 319, 320)
        for ax in [354, 358, 522, 526] {
            fill(ax, ax + 1, 6, 97, 320, 320, Mat.woodDark)
        }
        // Dalles y36 et y67 : trémies escalier + gaine ascenseur.
        vcSlab(350, 530, 160, 320, 36, Mat.wood,
               [(354, 365, 180, 219), (502, 518, 172, 188)])
        vcSlab(350, 530, 160, 320, 67, Mat.wood,
               [(367, 378, 180, 219), (502, 518, 172, 188)])
        fill(382, 460, 36, 36, 231, 318, Mat.carpet)
        fill(382, 460, 67, 67, 231, 318, Mat.carpet)
        vcRoof(347, 533, 157, 323, 98, 2)
        // Cloisons par niveau (même trame : cage escalier ouest,
        // pièces centrales, couloir est, pièces est).
        vcResidencePartitions(6, [(240, 248, 6)], [(415, 423, 6)],
                              [(195, 203, 6), (270, 278, 6)],
                              [(175, 183, 6), (215, 223, 6),
                               (255, 263, 6), (295, 303, 6)],
                              [199, 241, 279])
        vcResidencePartitions(37, [(168, 176, 37), (240, 248, 37)],
                              [(415, 423, 37)],
                              [(195, 203, 37), (270, 278, 37)],
                              [(175, 183, 37), (220, 228, 37),
                               (280, 288, 37)],
                              [199, 251])
        vcResidencePartitions(68, [(168, 176, 68), (240, 248, 68)],
                              [(415, 423, 68)],
                              [(195, 203, 68), (270, 278, 68)],
                              [(175, 183, 68), (220, 228, 68),
                               (280, 288, 68)],
                              [199, 251])
        // Escalier intérieur en U : volée 1 ouest monte au nord,
        // palier nord 1er, volée 2 est monte au sud, palier sud 2e.
        // Mur d'échiffre plein entre les volées.
        fill(366, 366, 6, 66, 180, 219, Mat.plaster)
        fill(366, 366, 67, 67, 180, 219, Mat.woodDark)
        vcStairsZ(354, 365, 219, 6, -1, Mat.marble)
        vcStairsZ(367, 378, 180, 37, 1, Mat.marble)
        vcRailZ(353, 182, 218, 37)
        vcRailZ(379, 182, 218, 68)
        vcElevator()
        vcResidenceGround()
        vcResidenceFirst()
        vcResidenceSecond()
    }

    /// Cloisons d'un niveau de la résidence, pieds baseY.
    func vcResidencePartitions(_ baseY: Int,
                               _ westDoors: [(Int, Int, Int)],
                               _ midDoors: [(Int, Int, Int)],
                               _ corridorWestDoors: [(Int, Int, Int)],
                               _ corridorEastDoors: [(Int, Int, Int)],
                               _ eastDividers: [Int]) {
        let y1 = baseY + 29
        vcWallX(162, 318, 380, 381, baseY, y1, Mat.plaster, westDoors)
        vcWallZ(382, 460, 229, 230, baseY, y1, Mat.plaster, midDoors)
        vcWallX(162, 318, 461, 462, baseY, y1, Mat.plaster, corridorWestDoors)
        vcWallX(162, 318, 481, 482, baseY, y1, Mat.plaster, corridorEastDoors)
        for dz in eastDividers {
            vcWallZ(483, 528, dz, dz + 1, baseY, y1, Mat.plaster)
        }
    }

    /// Gaine d'ascenseur x500-520 z170-190 sur 3 niveaux, cabine
    /// décor rez portes vitrées fermées, espace caché au-dessus de
    /// la cabine (plateforme y67 à trappe, ouverture 2e étage).
    func vcElevator() {
        vcWallX(170, 190, 500, 501, 6, 97, Mat.concrete, [(180, 188, 68)])
        vcWallX(170, 190, 519, 520, 6, 97, Mat.concrete)
        vcWallZ(500, 520, 170, 171, 6, 97, Mat.concrete)
        vcWallZ(500, 520, 189, 190, 6, 97, Mat.concrete)
        // Habillage bois autour de l'ouverture cachée (2e étage).
        fill(499, 499, 68, 92, 189, 190, Mat.wood)
        fill(499, 499, 90, 92, 180, 188, Mat.wood)
        // Fausses portes d'ascenseur décoratives fermées, face x499.
        for base in [6, 37, 68] {
            fill(499, 499, base, base + 21, 172, 179, Mat.metal)
            fill(499, 499, base, base + 21, 175, 176, Mat.black)
            putRaw(499, base + 23, 175, Mat.yellow)
            vcAlarmX(193, base + 10, 499)
        }
        // Cabine rez : parois métal/verre, toit y30-31, portes
        // vitrées fermées face ouest x504 z176-184.
        fill(504, 516, 6, 6, 174, 186, Mat.metal)
        fill(504, 516, 30, 31, 174, 186, Mat.metal)
        fill(515, 516, 7, 29, 174, 186, Mat.metal)
        fill(504, 516, 7, 29, 174, 175, Mat.glass)
        fill(504, 516, 7, 29, 185, 186, Mat.glass)
        fill(504, 505, 7, 29, 174, 175, Mat.metal)
        fill(504, 505, 7, 29, 185, 186, Mat.metal)
        fill(504, 504, 6, 26, 176, 184, Mat.glass)
        fill(504, 504, 6, 26, 179, 181, Mat.metal)
        fill(504, 516, 27, 29, 174, 186, Mat.metal)
        fill(508, 514, 7, 11, 176, 184, Mat.carpet)
        // Câbles et contrepoids dans la gaine au-dessus de la cabine.
        fill(509, 510, 32, 97, 179, 180, Mat.black)
        fill(517, 518, 40, 58, 176, 184, Mat.metal)
        // Plateforme cachée y67 avec trappe de descente.
        vcSlab(502, 518, 172, 188, 67, Mat.wood, [(508, 514, 178, 184)])
        vcCrate(503, 173, 68, 5, Mat.wood)
        fill(515, 517, 68, 70, 184, 187, Mat.gold)
        vcLamp(516, 175, 68)
    }

    func vcResidenceGround() {
        // Vestibule ouest : banc, patère, plante, alarme entrée.
        vcWardrobe(354, 378, 310, 317, 6, 24, Mat.wood)
        vcTable(366, 270, 6, 18, 8, Mat.marble, Mat.woodDark)
        vcPlant(368, 300, 6) // hors approche escalier
        vcAlarmX(250, 12, 352)
        vcShelfZ(354, 378, 164, 168, 6, 20)
        // Cuisine : plan de travail nord et est, îlot, électroménager.
        vcCounter(386, 456, 163, 169, 6, Mat.white)
        vcCounter(453, 459, 214, 226, 6, Mat.white)
        fill(390, 402, 16, 16, 164, 168, Mat.black)
        fill(420, 434, 16, 16, 164, 168, Mat.metal)
        fill(446, 455, 6, 28, 163, 169, Mat.metal)
        vcCounter(405, 435, 190, 200, 6, Mat.woodDark)
        vcBottles(408, 432, 15, 193)
        vcChair(408, 204, 6, 0, Mat.wood)
        vcChair(420, 204, 6, 0, Mat.wood)
        vcChair(432, 204, 6, 0, Mat.wood)
        vcPendant(420, 195, 35, 26)
        vcShelfZ(386, 410, 224, 228, 6, 22)
        // Salle à manger : longue table, chaises, bar sud.
        vcTable(421, 273, 6, 26, 52, Mat.woodDark, Mat.woodDark)
        fill(418, 424, 15, 15, 252, 294, Mat.carpet)
        for cz in [254, 266, 278, 290] {
            vcChair(401, cz, 6, 3, Mat.fabric)
            vcChair(436, cz, 6, 2, Mat.fabric)
        }
        vcChair(418, 242, 6, 0, Mat.fabric)
        vcPendant(421, 260, 35, 26)
        vcPendant(421, 286, 35, 26)
        vcCounter(390, 425, 310, 317, 6, Mat.woodDark)
        vcBottles(392, 422, 15, 312)
        fill(392, 422, 22, 23, 316, 317, Mat.woodDark)
        vcBottles(394, 420, 23, 316)
        for sx in [394, 404, 414] {
            fill(sx, sx + 5, 6, 11, 302, 307, Mat.wood)
            fill(sx, sx + 5, 12, 12, 302, 307, Mat.carpet)
        }
        vcAlarmZ(442, 12, 317)
        // Couloir est : tapis, console, plantes.
        fill(466, 477, 5, 5, 170, 310, Mat.carpet)
        vcTable(466, 240, 6, 6, 20, Mat.marble, Mat.woodDark)
        vcPlant(471, 166, 6)
        vcPlant(471, 314, 6)
        // Garde-manger : étagères, frigo, caisses.
        vcShelfZ(485, 525, 193, 197, 6, 24)
                fill(522, 528, 6, 28, 175, 188, Mat.metal)
        vcCrate(494, 186, 6, 6, Mat.wood)
        vcCrate(494, 186, 12, 5, Mat.concrete)
        // Sauna : lattes bois, banquettes en gradins, poêle,
        // tableau de mission mur est.
        for lx in stride(from: 484, to: 528, by: 4) {
            fill(lx, lx + 1, 6, 35, 201, 201, Mat.wood)
            fill(lx, lx + 1, 6, 35, 239, 239, Mat.wood)
        }
        fill(510, 527, 6, 11, 205, 235, Mat.wood)
        fill(518, 527, 12, 17, 205, 235, Mat.wood)
        fill(488, 496, 6, 14, 204, 212, Mat.stone)
        fill(489, 495, 15, 16, 205, 211, Mat.black)
        sphere(492, 18, 208, 2, Mat.stone)
        fill(498, 502, 6, 9, 228, 232, Mat.wood)
        vcPaintingX(220, 22, 528, 24, 16, Mat.red, Mat.yellow, Mat.woodDark)
        // Salle de bain rez : baignoire, douche vitrée, vasque, WC.
        fill(508, 527, 6, 12, 258, 274, Mat.white)
        fill(510, 525, 10, 12, 260, 272, Mat.water)
        fill(510, 527, 6, 30, 243, 243, Mat.glass)
        fill(510, 510, 6, 30, 243, 256, Mat.glass)
        fill(518, 522, 24, 25, 246, 250, Mat.metal)
        vcCounter(485, 505, 244, 250, 6, Mat.white)
        fill(488, 494, 16, 16, 245, 249, Mat.poolTile)
        fill(485, 491, 6, 11, 268, 274, Mat.white)
        fill(486, 490, 12, 13, 269, 273, Mat.white)
        // Débarras : étagères, cartons, valises, 3 bonbonnes propane.
        vcShelfX(283, 293, 483, 487, 6, 26)
        vcShelfZ(488, 528, 282, 286, 6, 24)
        vcCrate(492, 292, 6, 7, Mat.wood)
        vcCrate(492, 292, 13, 6, Mat.concrete)
        vcCrate(501, 290, 6, 6, Mat.wood)
        fill(490, 499, 6, 13, 306, 312, Mat.fabric)
        fill(490, 499, 14, 14, 308, 310, Mat.woodDark)
        fill(490, 498, 15, 21, 307, 313, Mat.blue)
        vcPropane(508, 306, 6)
        vcPropane(517, 306, 6)
        vcPropane(512, 314, 6)
    }

    func vcResidenceFirst() {
        // Palier nord + coin lecture sud-ouest.
        vcPlant(358, 168, 37)
        vcSofa(354, 376, 286, 296, 37, 1, Mat.fabric)
        vcTable(365, 276, 37, 16, 10, Mat.marble, Mat.woodDark)
        vcShelfZ(354, 378, 310, 314, 37, 22)
        vcAlarmX(250, 43, 352)
        // Bureau : bureau central, bibliothèque, tableau de mission
        // mur nord, fauteuil, lampe.
        vcTable(421, 200, 37, 30, 14, Mat.woodDark, Mat.woodDark)
        vcChair(418, 212, 37, 0, Mat.fabric)
        fill(410, 420, 46, 46, 196, 203, Mat.white)
        fill(426, 432, 46, 49, 197, 202, Mat.black)
        vcShelfX(188, 220, 382, 386, 37, 26)
        vcShelfX(170, 192, 456, 460, 37, 26)
        vcPaintingZ(421, 50, 162, 30, 20, Mat.blue, Mat.gold, Mat.woodDark)
        vcLamp(392, 220, 37)
        vcPlant(450, 220, 37)
        vcPendant(421, 200, 66, 58)
        // Salon 3 téléviseurs mur sud, canapé face sud.
        vcTVZ(395, 52, 317, 24, 16)
        vcTVZ(421, 52, 317, 24, 16)
        vcTVZ(447, 52, 317, 24, 16)
        fill(382, 460, 37, 44, 312, 317, Mat.woodDark)
        vcBottles(390, 450, 44, 314)
        vcSofa(402, 440, 262, 274, 37, 0, Mat.fabric)
        vcTable(421, 286, 37, 24, 12, Mat.marble, Mat.woodDark)
        vcChair(390, 284, 37, 3, Mat.carpet)
        vcChair(446, 284, 37, 2, Mat.carpet)
        vcPlant(396, 240, 37)
        vcLamp(452, 240, 37)
        // Couloir + hall ascenseur 1er.
        fill(466, 477, 36, 36, 170, 310, Mat.carpet)
        vcTable(466, 240, 37, 6, 20, Mat.marble, Mat.woodDark)
        vcPlant(490, 168, 37)
        vcTable(490, 192, 37, 14, 8, Mat.wood, Mat.woodDark)
        // Salle de bain 1er : baignoire, douche, vasque double.
        fill(508, 527, 37, 43, 218, 234, Mat.white)
        fill(510, 525, 41, 43, 220, 232, Mat.water)
        fill(510, 527, 37, 61, 204, 204, Mat.glass)
        fill(510, 510, 37, 61, 204, 216, Mat.glass)
        vcCounter(485, 505, 204, 210, 37, Mat.white)
        fill(488, 494, 47, 47, 205, 209, Mat.poolTile)
        fill(496, 502, 47, 47, 205, 209, Mat.poolTile)
        fill(485, 491, 37, 42, 240, 246, Mat.white)
        // Chambre d'ami est sud.
        vcBed(496, 526, 262, 296, 37, Mat.blue, true)
        vcTable(488, 266, 37, 8, 8, Mat.wood, Mat.woodDark)
        vcWardrobe(485, 527, 308, 317, 37, 24, Mat.white)
        vcPaintingX(285, 52, 528, 22, 16, Mat.fabric, Mat.yellow, Mat.woodDark)
    }

    func vcResidenceSecond() {
        // Annexe nord-ouest (dressing secondaire) + palier sud.
        vcWardrobe(354, 368, 164, 170, 68, 24, Mat.white)
        vcTable(366, 270, 68, 18, 8, Mat.marble, Mat.woodDark)
        vcPlant(358, 306, 68)
        vcSofa(354, 376, 286, 296, 68, 1, Mat.carpet)
        // Dressing central nord : armoires multi, îlot, miroir.
        vcWardrobe(386, 456, 163, 169, 68, 26, Mat.white)
        vcWardrobe(386, 392, 175, 220, 68, 26, Mat.wood)
        vcWardrobe(450, 456, 175, 220, 68, 26, Mat.wood)
        vcCounter(408, 434, 192, 200, 68, Mat.woodDark)
        fill(458, 459, 72, 92, 214, 226, Mat.glass)
        fill(458, 459, 70, 71, 213, 227, Mat.woodDark)
        vcLamp(398, 220, 68)
        // Chambre principale : lit tête sud, tableau de mission
        // mur sud au-dessus du lit, chevets, banc, fauteuils.
        vcBed(405, 437, 282, 316, 68, Mat.carpet, false)
        vcPaintingZ(421, 88, 317, 30, 18, Mat.fabric, Mat.gold, Mat.woodDark)
        vcTable(396, 308, 68, 8, 8, Mat.woodDark, Mat.woodDark)
        vcTable(446, 308, 68, 8, 8, Mat.woodDark, Mat.woodDark)
        vcLamp(396, 308, 77)
        vcLamp(446, 308, 77)
        fill(408, 434, 68, 73, 272, 278, Mat.fabric)
        vcSofa(394, 422, 240, 250, 68, 0, Mat.fabric)
        vcTable(404, 258, 68, 16, 10, Mat.marble, Mat.woodDark)
        vcPlant(452, 240, 68)
        vcPendant(421, 285, 97, 89)
        // Couloir + hall ascenseur 2e (ouverture cachée gaine).
        fill(466, 477, 67, 67, 170, 310, Mat.carpet)
        vcTable(466, 240, 68, 6, 20, Mat.marble, Mat.woodDark)
        vcPlant(490, 168, 68)
        vcAlarmX(193, 74, 499)
        // Salle de bain 2e.
        fill(508, 527, 68, 74, 218, 234, Mat.white)
        fill(510, 525, 72, 74, 220, 232, Mat.water)
        fill(510, 527, 68, 92, 204, 204, Mat.glass)
        fill(510, 510, 68, 92, 204, 216, Mat.glass)
        vcCounter(485, 505, 204, 210, 68, Mat.white)
        fill(488, 494, 78, 78, 205, 209, Mat.poolTile)
        fill(485, 491, 68, 73, 240, 246, Mat.white)
        // Spa / dressing annexe est sud : table de massage,
        // armoires, plantes.
        vcTable(506, 282, 68, 16, 34, Mat.white, Mat.woodDark)
        fill(500, 512, 77, 78, 268, 296, Mat.fabric)
        vcWardrobe(485, 527, 308, 317, 68, 24, Mat.wood)
        vcPlant(490, 262, 68)
        vcPlant(522, 262, 68)
        vcPaintingX(282, 84, 528, 24, 16, Mat.emerald, Mat.white, Mat.woodDark)
    }

    // MARK: - Aile ado

    func vcTeenWing() {
        vcFoundation(540, 650, 180, 300, Mat.wood)
        fill(608, 648, 5, 5, 243, 298, Mat.poolTile)
        fill(556, 602, 5, 5, 230, 292, Mat.carpet)
        // Murs y6-66, cloisons rez et étage.
        vcWallZ(540, 650, 180, 181, 6, 66, Mat.wallWhite)
        vcWallZ(540, 650, 299, 300, 6, 66, Mat.wallWhite, [(590, 598, 6)])
        vcWallX(180, 300, 540, 541, 6, 66, Mat.wallWhite)
        vcWallX(180, 300, 649, 650, 6, 66, Mat.wallWhite)
        vcWallX(182, 298, 606, 607, 6, 35, Mat.plaster,
                [(205, 213, 6), (260, 268, 6)])
        vcWallZ(608, 648, 241, 242, 6, 35, Mat.plaster)
        vcWallX(182, 298, 606, 607, 37, 66, Mat.plaster, [(235, 243, 37)])
        // Vitrages.
        vcGlassZ(595, 630, 14, 32, 180, 181)
        vcGlassZ(595, 630, 45, 63, 180, 181)
        vcGlassZ(555, 580, 12, 32, 299, 300)
        vcGlassZ(610, 640, 12, 32, 299, 300)
        vcGlassZ(555, 640, 45, 63, 299, 300)
        vcGlassX(255, 290, 14, 32, 540, 541)
        vcGlassX(255, 290, 45, 63, 540, 541)
        vcGlassX(195, 285, 14, 32, 649, 650)
        vcGlassX(195, 285, 45, 63, 649, 650)
        for ax in [544, 548, 642, 646] {
            fill(ax, ax + 1, 6, 66, 300, 300, Mat.woodDark)
        }
        // Dalle y36 trémie escalier ouest, toit plat.
        vcSlab(540, 650, 180, 300, 36, Mat.wood, [(542, 552, 210, 249)])
        vcRoof(537, 653, 177, 303, 67, 2)
        vcStairsZ(542, 552, 249, 6, -1, Mat.wood)
        vcRailZ(553, 210, 249, 37)
        vcRailX(250, 542, 553, 37)
        // Chambre en désordre : lit défait, vêtements colorés au
        // sol, posters musique, guitare, bureau.
        vcBed(560, 592, 190, 224, 6, Mat.blue, true)
        fill(566, 598, 13, 14, 206, 230, Mat.red)
        fill(558, 570, 12, 13, 196, 204, Mat.white)
        let clothes: [(Int, Int, UInt8)] = [
            (556, 238, Mat.red), (570, 246, Mat.yellow),
            (586, 236, Mat.emerald), (596, 252, Mat.fabric),
            (562, 262, Mat.blue), (580, 268, Mat.carpet),
            (594, 278, Mat.white), (568, 282, Mat.terracotta),
        ]
        for c in clothes {
            fill(c.0, c.0 + 6, 6, 6, c.1, c.1 + 5, c.2)
            fill(c.0 + 2, c.0 + 4, 7, 7, c.1 + 1, c.1 + 3, c.2)
        }
        vcPaintingZ(575, 26, 182, 20, 14, Mat.black, Mat.red, Mat.white)
        vcPaintingX(190, 24, 605, 16, 16, Mat.fabric, Mat.yellow, Mat.black)
        vcPaintingX(275, 24, 605, 20, 14, Mat.blue, Mat.white, Mat.black)
        // Guitare suggérée appuyée au mur est de la chambre.
        sphere(601, 11, 228, 4, Mat.wood)
        sphere(601, 16, 228, 3, Mat.woodDark)
        fill(600, 602, 18, 27, 227, 229, Mat.woodDark)
        fill(599, 603, 28, 29, 227, 229, Mat.black)
        putRaw(601, 11, 232, Mat.black)
        // Bureau sous la fenêtre sud, chaise renversée de côté.
        vcTable(570, 290, 6, 24, 10, Mat.woodDark, Mat.woodDark)
        fill(564, 574, 15, 15, 287, 292, Mat.white)
        fill(578, 582, 15, 18, 288, 291, Mat.black)
        vcChair(566, 278, 6, 1, Mat.fabric)
        vcShelfZ(556, 584, 183, 187, 6, 22)
        vcLamp(598, 292, 6)
        vcAlarmZ(586, 12, 297)
        // Dressing multi-armoires.
        vcWardrobe(612, 646, 183, 189, 6, 26, Mat.white)
        vcWardrobe(642, 648, 195, 235, 6, 26, Mat.wood)
        vcWardrobe(612, 640, 232, 238, 6, 26, Mat.white)
        vcCounter(620, 636, 206, 214, 6, Mat.woodDark)
        fill(609, 610, 6, 28, 224, 238, Mat.glass)
        // Bain à remous : bassin rond, eau, jets, marches, serviettes.
        for dz in -12...12 {
            for dx in -12...12 {
                let d2 = dx * dx + dz * dz
                if d2 <= 144 && d2 >= 100 {
                    fill(628 + dx, 628 + dx, 6, 13, 270 + dz, 270 + dz, Mat.poolTile)
                } else if d2 < 100 {
                    fill(628 + dx, 628 + dx, 6, 9, 270 + dz, 270 + dz, Mat.poolTile)
                    fill(628 + dx, 628 + dx, 10, 11, 270 + dz, 270 + dz, Mat.water)
                }
            }
        }
        for jet in [(620, 262), (636, 262), (620, 278), (636, 278), (628, 260)] {
            fill(jet.0, jet.0 + 1, 12, 12, jet.1, jet.1 + 1, Mat.white)
        }
        fill(612, 619, 6, 8, 270, 280, Mat.pavement)
        fill(612, 616, 9, 11, 272, 278, Mat.pavement)
        vcWardrobe(612, 630, 290, 296, 6, 20, Mat.white)
        fill(620, 626, 26, 27, 292, 295, Mat.carpet)
        vcPlant(644, 250, 6)
        // Étage : salon jeux ouest, chambre 2 est.
        vcSofa(560, 596, 250, 262, 37, 1, Mat.fabric)
        vcTVZ(578, 54, 297, 30, 18)
        fill(560, 596, 37, 43, 290, 296, Mat.woodDark)
        vcTable(578, 272, 37, 22, 12, Mat.marble, Mat.woodDark)
        sphere(566, 41, 232, 5, Mat.red)
        sphere(582, 41, 228, 5, Mat.blue)
        vcTable(575, 200, 37, 26, 12, Mat.woodDark, Mat.woodDark)
        vcChair(572, 210, 37, 0, Mat.fabric)
        fill(566, 576, 46, 49, 197, 202, Mat.black)
        vcShelfX(190, 230, 600, 604, 37, 24)
        vcPaintingZ(578, 56, 182, 24, 16, Mat.red, Mat.white, Mat.black)
        vcBed(614, 646, 196, 230, 37, Mat.emerald, true)
        vcWardrobe(612, 646, 282, 290, 37, 24, Mat.white)
        vcTable(628, 256, 37, 18, 10, Mat.wood, Mat.woodDark)
        vcPlant(616, 240, 37)
        vcLamp(644, 240, 37)
    }

    // MARK: - Salle cinéma secrète

    func vcCinema() {
        vcFoundation(350, 450, 330, 380, Mat.carpet)
        // Murs rez y6-35, aucun vitrage (salle obscure).
        vcWallZ(350, 450, 330, 331, 6, 35, Mat.wallWhite, [(390, 398, 6)])
        vcWallZ(350, 450, 379, 380, 6, 35, Mat.wallWhite)
        vcWallX(330, 380, 350, 351, 6, 35, Mat.wallWhite)
        vcWallX(330, 380, 449, 450, 6, 35, Mat.wallWhite)
        for ax in [354, 358, 442, 446] {
            fill(ax, ax + 1, 6, 35, 380, 380, Mat.woodDark)
        }
        // Toit y36 à débord + acrotère y37-38.
        vcRoof(347, 453, 327, 383, 36, 1)
        // Panneaux acoustiques fabric sur murs latéraux.
        for pz in stride(from: 340, to: 376, by: 10) {
            fill(352, 352, 10, 30, pz, pz + 6, Mat.fabric)
            fill(448, 448, 10, 30, pz, pz + 6, Mat.fabric)
        }
        // Bibliothèque masquant l'entrée nord, couloir libre
        // z332-338 (7 voxels) entre mur et bibliothèque, passages
        // latéraux aux deux extrémités.
        fill(380, 408, 6, 30, 343, 343, Mat.woodDark)
        vcShelfZ(380, 408, 339, 342, 6, 25)
        vcAlarmZ(384, 12, 332)
        // Projecteur posé sur la bibliothèque, objectif vers l'écran.
        fill(392, 404, 31, 34, 339, 343, Mat.black)
        fill(396, 400, 32, 33, 344, 346, Mat.metal)
        putRaw(398, 32, 347, Mat.yellow)
        // Écran blanc géant mur sud + générique en voxels sombres.
        fill(363, 437, 8, 34, 377, 378, Mat.black)
        fill(365, 435, 10, 32, 377, 377, Mat.white)
        fill(382, 418, 29, 30, 377, 377, Mat.gold)
        let creditWidths = [34, 22, 40, 18, 30, 26, 38, 20, 32, 24]
        var row = 0
        for w in creditWidths {
            let y = 26 - row
            if y >= 12 {
                let cx0 = 400 - w / 2
                var x = cx0
                while x < cx0 + w - 2 {
                    let seg = 3 + (x * 7 + row * 3) % 5
                    fill(x, min(x + seg, cx0 + w - 1), y, y, 377, 377, Mat.black)
                    x += seg + 2
                }
            }
            row += 1
        }
        fill(388, 412, 11, 11, 377, 377, Mat.black)
        // Rangées de fauteuils rouges, allée centrale.
        for rz in [348, 358, 368] {
            for seatX in stride(from: 358, to: 442, by: 11) {
                if seatX >= 394 && seatX <= 404 {
                    continue
                }
                fill(seatX, seatX + 8, 6, 10, rz, rz + 5, Mat.carpet)
                fill(seatX, seatX + 8, 11, 16, rz, rz + 1, Mat.red)
                fill(seatX, seatX + 1, 11, 13, rz + 2, rz + 5, Mat.black)
                fill(seatX + 7, seatX + 8, 11, 13, rz + 2, rz + 5, Mat.black)
            }
        }
        // Posters latéraux, appliques jaunes.
        vcPaintingX(352, 24, 353, 18, 14, Mat.blue, Mat.yellow, Mat.black)
        vcPaintingX(352, 24, 447, 18, 14, Mat.red, Mat.white, Mat.black)
        fill(352, 352, 26, 28, 366, 368, Mat.yellow)
        fill(448, 448, 26, 28, 366, 368, Mat.yellow)
    }

    // MARK: - Variante 1 : caisses sobres

    func vcVariantCrates() {
        vcCrate(84, 196, 6, 7, Mat.wood)
        vcCrate(84, 196, 13, 6, Mat.concrete)
        vcCrate(318, 292, 6, 7, Mat.wood)
        vcCrate(520, 288, 6, 6, Mat.wood)
        vcCrate(556, 188, 37, 6, Mat.wood)
        vcCrate(616, 222, 6, 6, Mat.concrete)
    }
}
