import Foundation
import simd

// Villa Côtière — grand domaine côtier 160 x 128 m, stockage creux.
// Coordonnées voxel absolues (0,1 m), origine nord-ouest, x vers
// l'est, z vers le sud, mer au sud. Sol du domaine y=32, sous-sol
// sous la villa. Bornes validées (mètres) :
//   enceinte x[4..156] z[4..100], circuit x[12..100] z[8..38]
//   (décalé pour ne pas toucher la guérite x[6..10] z[34..38]),
//   hangar x[104..128] z[12..24], allée x[4..98] z[38..44],
//   garage x[30..50] z[44..58] portes véhicules au nord vers
//   l'allée, manoeuvre sud x[30..58] z[58..66], villa
//   x[62..98] z[44..62], terrasse z[62..70], piscine
//   x[64..84] z[72..80], CLUB x[88..104] z[72..80],
//   maison d'amis x[8..22] z[84..94], jardin d'hiver
//   x[24..36] z[84..92], plage z[100..112], ponton
//   x[92..96] z[100..116], mer analytique au-delà de z=112.
// Raccords : parking-allée x[12..20] z[44..46], circuit-hangar
// x[100..104] z[24..38], ouverture du muret côtier au ponton.

private func vx(_ meters: Double) -> Int { Int((meters * 10).rounded()) }

extension World {

    // MARK: Primitives de construction

    func box(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
             _ z0: Int, _ z1: Int, _ m: UInt8) {
        fill(x0, x1, y0, y1, z0, z1, m)
    }

    /// Mur le long de x à z..z+1, ouvertures (x0, x1, y0, y1) percées.
    func wallX(_ z: Int, _ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
               _ m: UInt8, openings: [(Int, Int, Int, Int)] = []) {
        fill(x0, x1, y0, y1, z, z + 1, m)
        for o in openings {
            fill(o.0, o.1, o.2, o.3, z, z + 1, Mat.air)
        }
    }
    /// Mur le long de z à x..x+1, ouvertures (z0, z1, y0, y1) percées.
    func wallZ(_ x: Int, _ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int,
               _ m: UInt8, openings: [(Int, Int, Int, Int)] = []) {
        fill(x, x + 1, y0, y1, z0, z1, m)
        for o in openings {
            fill(x, x + 1, o.2, o.3, o.0, o.1, Mat.air)
        }
    }
    /// Baie vitrée dans un mur le long de x / de z.
    func glazeX(_ z: Int, _ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int) {
        fill(x0, x1, y0, y1, z, z + 1, Mat.glass)
        var x = x0
        while x <= x1 {
            fill(x, x + 1, y0, y1, z, z + 1, Mat.woodDark)
            x += 20
        }
    }
    func glazeZ(_ x: Int, _ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int) {
        fill(x, x + 1, y0, y1, z0, z1, Mat.glass)
        var z = z0
        while z <= z1 {
            fill(x, x + 1, y0, y1, z, z + 1, Mat.woodDark)
            z += 20
        }
    }
    /// Toit plat avec parapet et corniche.
    func flatRoofEstate(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                        _ y: Int, _ m: UInt8) {
        fill(x0 - 2, x1 + 2, y, y + 1, z0 - 2, z1 + 2, m)
        perimeterWalls(x0 - 2, x1 + 2, z0 - 2, z1 + 2, y + 2, y + 5,
                       Mat.concrete)
    }
    /// Escalier droit le long de z : marches pleines, montée de
    /// `rise` voxels sur `run` voxels, largeur en x.
    func stairsZ(_ x0: Int, _ x1: Int, _ zStart: Int, _ run: Int,
                 _ baseY: Int, _ rise: Int, _ m: UInt8,
                 ascendingSouth: Bool = true) {
        // Phase 2 : la volée est posée après les murs.
        if generationActive && generationPhase < .stairs {
            queueStairWork { [weak self] in
                self?.stairsZ(x0, x1, zStart, run, baseY, rise,
                              m, ascendingSouth: ascendingSouth)
            }
            return
        }
        let steps = max(1, rise / 2)
        for i in 0..<steps {
            let z0 = zStart + run * i / steps
            let z1 = zStart + run * (i + 1) / steps - 1
            let top = baseY + rise * (i + 1) / steps
            if ascendingSouth {
                fill(x0, x1, baseY, top, z0, z1, m)
            } else {
                fill(x0, x1, baseY, baseY + rise - rise * i / steps,
                     z0, z1, m)
            }
        }
    }
    /// Voiture : modèle voxel dynamique conduisible et
    /// destructible (voir Vehicles.swift), sauf sans roues
    /// (voiture de course sur chandelles = prop statique).
    /// `alongX` : longueur en x. Cotes : break 47x17, van 53x21,
    /// sport 45x18 voxels.
    func car(_ cx: Int, _ cz: Int, _ baseY: Int, alongX: Bool,
             length: Int, width: Int, color: UInt8,
             wheels: Bool = true, van: Bool = false,
             frontNorth: Bool = false, name: String = "Voiture",
             drivable: Bool = true) {
        if wheels {
            registerVehicle(cx: cx, cz: cz, baseY: baseY,
                            alongX: alongX, frontNorth: frontNorth,
                            length: length, width: width, color: color,
                            van: van, name: name,
                            drivable: drivable)
            return
        }
        let hl = length / 2, hw = width / 2
        let x0 = alongX ? cx - hl : cx - hw
        let x1 = alongX ? cx + hl : cx + hw
        let z0 = alongX ? cz - hw : cz - hl
        let z1 = alongX ? cz + hw : cz + hl
        let bodyTop = baseY + 8
        fill(x0, x1, baseY + 3, bodyTop, z0, z1, color)
        fill(x0, x1, baseY + 2, baseY + 2, z0, z1, Mat.black)
        let cx0 = alongX ? cx - hl / 2 : x0 + 1
        let cx1 = alongX ? cx + hl / 3 : x1 - 1
        let cz0 = alongX ? z0 + 1 : cz - hl / 2
        let cz1 = alongX ? z1 - 1 : cz + hl / 3
        fill(cx0, cx1, bodyTop + 1, bodyTop + 5, cz0, cz1, Mat.glass)
        fill(cx0, cx1, bodyTop + 6, bodyTop + 6, cz0, cz1, color)
        if alongX {
            fill(x1, x1, baseY + 5, baseY + 7, z0 + 1, z0 + 3, Mat.yellow)
            fill(x1, x1, baseY + 5, baseY + 7, z1 - 3, z1 - 1, Mat.yellow)
            fill(x0, x0, baseY + 5, baseY + 7, z0 + 1, z0 + 3, Mat.red)
            fill(x0, x0, baseY + 5, baseY + 7, z1 - 3, z1 - 1, Mat.red)
        } else {
            fill(x0 + 1, x0 + 3, baseY + 5, baseY + 7, z1, z1, Mat.yellow)
            fill(x1 - 3, x1 - 1, baseY + 5, baseY + 7, z1, z1, Mat.yellow)
            fill(x0 + 1, x0 + 3, baseY + 5, baseY + 7, z0, z0, Mat.red)
            fill(x1 - 3, x1 - 1, baseY + 5, baseY + 7, z0, z0, Mat.red)
        }
        // Sur chandelles, sans roues.
        for a in [x0 + 4, x1 - 6] {
            for b in [z0 + 2, z1 - 4] {
                fill(a, a + 2, baseY, baseY + 2, b, b + 2, Mat.metal)
            }
        }
    }
    func tireStack(_ x: Int, _ z: Int, _ baseY: Int, _ count: Int) {
        for i in 0..<count {
            fill(x, x + 6, baseY + i * 3, baseY + i * 3 + 2,
                 z, z + 6, Mat.black)
            fill(x + 2, x + 4, baseY + i * 3 + 2, baseY + i * 3 + 2,
                 z + 2, z + 4, Mat.metal)
        }
    }
    func hedgeRow(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int) {
        fill(x0, x1, World.groundY + 1, World.groundY + 9, z0, z1,
             Mat.hedge)
    }

    // MARK: Construction complète

    func buildVillaCotiereEstate(variant: Int) {
        alarmPanels = []
        propaneTanks = []
        vehicles = []
        resetSparseWorld()
        fireTimersClear()
        rngStateReset()
        installGroundSentinels(surface: Mat.grass)
        // Génération par phases : 1 murs (sol, enceinte,
        // coques, ouvertures), 2 escaliers, 3 meubles,
        // 4 véhicules, 5 butins. Véhicules et butins
        // enregistrés pendant les murs/meubles attendent
        // leur phase en file.
        beginGeneration("villa")
        buildEstateGround()
        buildEstatePerimeter()
        buildCircuitAndHangar()
        buildEntranceAndGarage()
        buildVillaMain()
        buildPoolAndClub()
        buildAnnexes()
        buildBeachAndBoat()
        buildEstateVegetation()
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        buildDoors(placeLeaves: true)
        setSpawn(SIMD3(8.0, World.groundMeters, 41.0))
        setEscapeCenter(SIMD3(94.0, 4.3, 114.0))
        for tank in [SIMD3<Float>(94.6, 4.7, 49.4),
                     SIMD3<Float>(95.6, 4.7, 49.4),
                     SIMD3<Float>(95.1, 4.7, 50.4)] {
            registerPropane(tank)
        }
        queueLoot(contentsOf: [
            LootItem(pos: SIMD3(8.0, 4.4, 36.0), name: "Tableau du poste de garde", value: 1200, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(116.0, 4.4, 14.0), name: "Tableau de l'atelier de course", value: 1500, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(50.0, 4.3, 88.0), name: "Tableau de la tente de réception", value: 1300, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(96.0, 4.4, 74.0), name: "Tableau du CLUB", value: 1600, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(95.0, 4.8, 46.0), name: "Tableau du sauna", value: 1800, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(91.0, 8.0, 60.0), name: "Tableau de la suite principale", value: 2500, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(80.0, 4.8, 48.0), name: "Sculpture dragon du hall", value: 900, kind: .sculpture, yaw: Float.pi),
            LootItem(pos: SIMD3(66.0, 4.8, 46.0), name: "Tableau du bureau", value: 1100, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(31.0, 4.4, 52.0), name: "Trophée de la pièce secrète", value: 700, kind: .trophy, yaw: 0),
            LootItem(pos: SIMD3(70.0, 1.4, 58.0), name: "Bobine du cinéma secret", value: 800, kind: .console, yaw: 0),
            LootItem(pos: SIMD3(92.0, 7.6, 58.0), name: "Cachette de la galerie", value: 1000, kind: .crate, yaw: 0),
            LootItem(pos: SIMD3(40.0, 4.4, 56.0), name: "Montre du garage", value: 600, kind: .jewelry, yaw: 0),
            LootItem(pos: SIMD3(88.0, 4.8, 48.0), name: "Bouteilles de la cuisine", value: 500, kind: .bottles, yaw: 0),
            LootItem(pos: SIMD3(68.0, 8.0, 47.0), name: "Console de l'aile ado", value: 650, kind: .console, yaw: Float.pi),
            LootItem(pos: SIMD3(15.0, 4.4, 90.0), name: "Bijoux de la maison d'amis", value: 750, kind: .jewelry, yaw: 0),
            LootItem(pos: SIMD3(30.0, 4.3, 88.0), name: "Caisse du jardin d'hiver", value: 550, kind: .crate, yaw: 0),
            LootItem(pos: SIMD3(110.0, 4.4, 94.0), name: "Argenterie du hangar à bateaux", value: 850, kind: .jewelry, yaw: 0),
            LootItem(pos: SIMD3(60.0, 4.3, 90.0), name: "Coupe du kiosque", value: 400, kind: .trophy, yaw: 0),
            LootItem(pos: SIMD3(74.0, 3.6, 76.0), name: "Perles de la piscine", value: 450, kind: .jewelry, yaw: 0),
            LootItem(pos: SIMD3(56.0, 4.3, 11.0), name: "Casque du circuit", value: 500, kind: .console, yaw: 0),
            LootItem(pos: SIMD3(88.9, 1.2, 59.4), name: "Lingot de la chambre forte", value: 2000, kind: .ingot, yaw: -Float.pi / 2),
            LootItem(pos: SIMD3(66.0, 8.0, 58.0), name: "Tableau de la galerie", value: 1400, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(103.0, 4.8, 47.0), name: "Tableau de la bibliothèque de l'aile est", value: 1600, kind: .painting, yaw: 0),
            LootItem(pos: SIMD3(103.0, 1.4, 47.0), name: "Bouteilles de la cave de l'aile est", value: 900, kind: .bottles, yaw: 0),
            LootItem(pos: SIMD3(113.0, 8.0, 58.0), name: "Bijoux de la suite de l'aile est", value: 1900, kind: .jewelry, yaw: 0),
        ])
        for camera in [
            CameraUnit(pos: SIMD3(80.0, 6.8, 45.0), baseYaw: Float.pi, phase: 0.0),
            CameraUnit(pos: SIMD3(40.0, 6.6, 45.0), baseYaw: Float.pi, phase: 1.3),
            CameraUnit(pos: SIMD3(74.0, 6.4, 71.0), baseYaw: Float.pi, phase: 2.6),
            CameraUnit(pos: SIMD3(96.0, 6.6, 73.0), baseYaw: -1.57, phase: 3.9),
            CameraUnit(pos: SIMD3(116.0, 6.6, 13.0), baseYaw: Float.pi, phase: 5.2),
            CameraUnit(pos: SIMD3(8.0, 6.2, 39.0), baseYaw: 1.57, phase: 0.7),
            CameraUnit(pos: SIMD3(91.0, 10.0, 53.0), baseYaw: Float.pi, phase: 2.0),
            CameraUnit(pos: SIMD3(15.0, 6.4, 85.0), baseYaw: Float.pi, phase: 3.3),
            CameraUnit(pos: SIMD3(110.0, 6.4, 89.0), baseYaw: Float.pi, phase: 4.6),
            CameraUnit(pos: SIMD3(56.0, 6.2, 9.0), baseYaw: Float.pi, phase: 5.9),
        ] { registerCamera(camera) }
        _ = variant
        finishGeneration()
        // Compaction Phase 0 : couches uniformes -> recettes,
        // marge de destruction libérée avant la première frame.
        _ = compactAllocatedBricks()
        markAllDirty()
    }

    private func fireTimersClear() { prepareForPlay() }
    private func rngStateReset() { resetRNG() }

    // MARK: Sol, routes, chemins (sentinelles de surface)

    private func buildEstateGround() {
        // Plage et mer voxel de bord ; au-delà, mer analytique shader.
        // En open world littéral (offset actif), le painter de
        // géographie possède la baie : sol local seulement, pas
        // de peinture d'eau sur toute l'emprise translatée.
        setSurfaceRect(0, 1599, 1000, 1119, Mat.sand)
        if buildOffsetX == 0 && buildOffsetZ == 0 {
            setSurfaceRect(0, World.width - 1, 1120, World.depth - 1, Mat.water)
            setSurfaceRect(1600, World.width - 1, 0, 1119, Mat.water)
        } else {
            setSurfaceRect(1180, 1599, 0, 999, Mat.grass)
        }
        // Allée principale + raccords parking / bretelle / hangar.
        registerRoadRect(MapRect(minX: 4, maxX: 98.1,
                                 minZ: 38, maxZ: 44))
        registerRoadRect(MapRect(minX: 54, maxX: 60.1,
                                 minZ: 34, maxZ: 44))
        registerRoadRect(MapRect(minX: 100, maxX: 110.1,
                                 minZ: 24, maxZ: 38))
        setSurfaceRect(40, 980, 380, 439, Mat.asphalt)
        setSurfaceRect(120, 200, 440, 459, Mat.pavement)
        setSurfaceRect(80, 260, 460, 559, Mat.pavement)
        setSurfaceRect(540, 600, 340, 439, Mat.asphalt)
        setSurfaceRect(1000, 1100, 240, 379, Mat.asphalt)
        // Aire de manoeuvre sud du garage + liaison ouest.
        setSurfaceRect(300, 580, 580, 659, Mat.pavement)
        setSurfaceRect(260, 299, 440, 659, Mat.pavement)
        // Terrasse, abords piscine/CLUB, chemins piétons.
        setSurfaceRect(620, 1179, 620, 699, Mat.pavement)
        setSurfaceRect(620, 1080, 700, 839, Mat.pavement)
        setSurfaceRect(620, 639, 700, 839, Mat.wood)
        setSurfaceRect(840, 879, 700, 839, Mat.wood)
        setSurfaceRect(620, 1080, 800, 839, Mat.wood)
        setSurfaceRect(1040, 1079, 700, 839, Mat.wood)
        setSurfaceRect(80, 620, 820, 839, Mat.pavement)
        setSurfaceRect(80, 360, 940, 999, Mat.pavement)
        setSurfaceRect(880, 1160, 840, 999, Mat.pavement)
        // Marquages allée.
        var x = 80
        while x < 960 {
            setSurfaceRect(x, x + 24, 408, 411, Mat.white)
            x += 60
        }
    }

    private func buildEstatePerimeter() {
        let g = World.groundY
        // Murs/haies côté terre, portail ouvert sur l'allée.
        fill(40, 41, g + 1, g + 22, 40, 379, Mat.hedge)
        fill(40, 41, g + 1, g + 22, 440, 1000, Mat.hedge)
        fill(1558, 1559, g + 1, g + 22, 40, 1000, Mat.hedge)
        fill(40, 1559, g + 1, g + 22, 40, 41, Mat.hedge)
        fill(40, 1559, g + 23, g + 24, 40, 41, Mat.stone)
        // Piliers du portail + barrière levée.
        fill(38, 43, g + 1, g + 34, 372, 379, Mat.stone)
        fill(38, 43, g + 1, g + 34, 440, 447, Mat.stone)
        fill(38, 43, g + 35, g + 36, 372, 379, Mat.gold)
        fill(38, 43, g + 35, g + 36, 440, 447, Mat.gold)
        fill(44, 46, g + 1, g + 12, 438, 440, Mat.metal)
        fill(46, 110, g + 11, g + 12, 438, 440, Mat.red)
        // Muret côtier z=100 m, ouverture + escalier au ponton.
        // Portails véhicules maison d'amis / hangar à bateaux
        // alignés sur leurs sorties sud, ouverture ponton.
        fill(40, 93, g + 1, g + 8, 1000, 1001, Mat.stone)
        fill(126, 919, g + 1, g + 8, 1000, 1001, Mat.stone)
        fill(961, 1069, g + 1, g + 8, 1000, 1001, Mat.stone)
        fill(1131, 1559, g + 1, g + 8, 1000, 1001, Mat.stone)
        // Rampe montante vers le ponton (top y35), dans le bon sens.
        fill(920, 959, g + 1, g + 1, 988, 991, Mat.pavement)
        fill(920, 959, g + 1, g + 2, 992, 995, Mat.pavement)
        fill(920, 959, g + 1, g + 3, 996, 999, Mat.pavement)
        declareStairArchitecture(
            name: "Ponton côtier",
            start: SIMD3(94, World.groundMeters, 98.4),
            end: SIMD3(94, 3.6, 100.4), widthMeters: 4.0)
    }

    // MARK: Circuit et hangar

    private func buildCircuitAndHangar() {
        let g = World.groundY
        // Boucle x[12..100] z[8..38], piste 6 m.
        registerRoadRect(MapRect(minX: 12, maxX: 100.1,
                                 minZ: 8, maxZ: 38))
        setSurfaceRect(120, 1000, 80, 139, Mat.asphalt)
        setSurfaceRect(120, 1000, 320, 379, Mat.asphalt)
        setSurfaceRect(120, 179, 140, 319, Mat.asphalt)
        setSurfaceRect(940, 1000, 140, 319, Mat.asphalt)
        // Vibeurs rouge/blanc et ligne de départ.
        var x = 120
        while x < 1000 {
            let m: UInt8 = (x / 40) % 2 == 0 ? Mat.red : Mat.white
            setSurfaceRect(x, min(x + 39, 1000), 136, 139, m)
            setSurfaceRect(x, min(x + 39, 1000), 320, 323, m)
            x += 40
        }
        for i in 0..<6 {
            for j in 0..<6 where (i + j) % 2 == 0 {
                setSurfaceRect(540 + i * 10, 549 + i * 10,
                               320 + j * 10, 329 + j * 10, Mat.white)
            }
        }
        // Chicane intérieure, pneus, voiture sur le circuit.
        fill(520, 580, g + 1, g + 6, 300, 319, Mat.concrete)
        tireStack(200, 150, g + 1, 3)
        tireStack(880, 280, g + 1, 3)
        tireStack(150, 300, g + 1, 2)
        car(700, 350, g + 1, alongX: true, length: 45, width: 18,
            color: Mat.red, name: "Sportive du circuit")
        lampPost(180, 160, g + 1)
        lampPost(920, 160, g + 1)

        // Hangar/atelier stand x[104..128] z[12..24].
        let x0 = 1040, x1 = 1279, z0 = 120, z1 = 239
        fill(x0, x1, g + 1, g + 1, z0, z1, Mat.concrete)
        wallX(z0, x0, x1, g + 2, g + 52, Mat.metal)
        wallX(z1 - 1, x0, x1, g + 2, g + 52, Mat.metal,
              openings: [(1120, 1151, g + 2, g + 33),
                         (1200, 1208, g + 2, g + 23)])
        wallZ(x0, z0, z1, g + 2, g + 52, Mat.metal,
              openings: [(160, 191, g + 2, g + 33)])
        wallZ(x1 - 1, z0, z1, g + 2, g + 52, Mat.metal)
        glazeX(z0, 1080, 1240, g + 36, g + 48)
        flatRoofEstate(x0, x1, z0, z1, g + 53, Mat.roof)
        // Voiture de course sans roues, établis, pneus, posters.
        car(1160, 180, g + 2, alongX: true, length: 47, width: 18,
            color: Mat.blue, wheels: false)
        table(1060, 1120, 130, 145, g + 2, g + 12, Mat.wood)
        table(1200, 1260, 130, 145, g + 2, g + 12, Mat.wood)
        tireStack(1240, 200, g + 2, 4)
        tireStack(1060, 205, g + 2, 3)
        crate(1080, g + 2, 210, 10)
        crate(1092, g + 2, 210, 8)
        paintingZ(1100, 1140, g + 24, g + 40, z0 + 2, Mat.red)
        paintingZ(1180, 1220, g + 24, g + 40, z0 + 2, Mat.yellow)
        alarmPanelZ(1212, g + 14, z1 - 3)
    }

    // MARK: Entrée, guérite, garage

    private func buildEntranceAndGarage() {
        let g = World.groundY
        // Guérite vitrée x[6..10] z[34..38], hors circuit.
        declareBuildingArchitecture(
            name: "Poste de garde",
            footprint: MapRect(minX: 6, maxX: 10, minZ: 34, maxZ: 38),
            door: SIMD3(10.4, World.groundMeters, 35.9))
        fill(60, 99, g + 1, g + 1, 340, 379, Mat.concrete)
        wallX(340, 60, 99, g + 2, g + 30, Mat.wallWhite)
        wallX(378, 60, 99, g + 2, g + 30, Mat.wallWhite)
        wallZ(60, 340, 379, g + 2, g + 30, Mat.wallWhite)
        wallZ(98, 340, 379, g + 2, g + 30, Mat.wallWhite,
              openings: [(355, 363, g + 2, g + 23)])
        glazeX(340, 66, 94, g + 12, g + 26)
        glazeZ(98, 344, 354, g + 12, g + 26)
        glazeZ(98, 364, 374, g + 12, g + 26)
        flatRoofEstate(60, 99, 340, 379, g + 31, Mat.concrete)
        table(68, 90, 350, 360, g + 2, g + 11, Mat.woodDark)
        paintingX(348, 368, g + 14, g + 26, 62, Mat.blue)
        alarmPanelX(96, g + 12, 366)
        // Parking visiteur.
        car(140, 500, g + 1, alongX: true, length: 47, width: 17,
            color: Mat.white, name: "Break du parking")
        car(210, 500, g + 1, alongX: true, length: 45, width: 18,
            color: Mat.black, name: "Sportive du parking")

        // Garage 2 étages x[30..50] z[44..58]. Portes véhicules
        // au nord (z=44) vers l'allée : 4 ouvertures de 3,2 m,
        // avant-cour intérieure z[44..46], allée 6 m : un van
        // 5,3 x 2,1 m entre perpendiculairement, un break
        // 4,7 x 1,7 m largement. Manoeuvre sud pavée reliée à
        // l'ouest, accès couvert piéton fermant l'est.
        let x0 = 300, x1 = 499, z0 = 440, z1 = 579
        declareBuildingArchitecture(
            name: "Garage",
            footprint: MapRect(minX: 30, maxX: 50, minZ: 44, maxZ: 58),
            door: SIMD3(33.4, World.groundMeters, 58.4), floors: 2)
        fill(x0, x1, g + 1, g + 1, z0, z1, Mat.concrete)
        var vehicleOpenings: [(Int, Int, Int, Int)] = []
        for i in 0..<4 {
            let ox = 318 + i * 46
            vehicleOpenings.append((ox, ox + 31, g + 2, g + 29))
        }
        wallX(z0, x0, x1, g + 2, g + 62, Mat.brick,
              openings: vehicleOpenings)
        // Rideaux relevés au-dessus des ouvertures.
        for o in vehicleOpenings {
            fill(o.0, o.1, g + 30, g + 34, z0, z0 + 1, Mat.metal)
        }
        wallX(z1 - 1, x0, x1, g + 2, g + 62, Mat.brick,
              openings: [(330, 338, g + 2, g + 23)])
        wallZ(x0, z0, z1, g + 2, g + 62, Mat.brick)
        wallZ(x1 - 1, z0, z1, g + 2, g + 62, Mat.brick,
              openings: [(520, 528, g + 2, g + 23),
                         (520, 528, g + 33, g + 54)])
        glazeX(z1 - 1, 320, 420, g + 40, g + 56)
        // Plancher d'étage, toit, escalier intérieur est.
        fill(x0, x1, g + 32, g + 32, z0, z1, Mat.wood)
        // Escalier le long du mur sud, montée vers l'est : il ne
        // traverse plus l'emplacement de la sportive jaune.
        fill(400, 462, g + 32, g + 32, 558, 578, Mat.air)
        for i in 0..<15 {
            let sx0 = 400 + i * 4
            fill(sx0, sx0 + 3, g + 2, g + 3 + i * 2, 560, 577,
                 Mat.woodDark)
        }
        // Garde-corps nord de la trémie d'escalier à l'étage.
        fill(400, 464, g + 33, g + 41, 555, 557, Mat.metal)
        flatRoofEstate(x0, x1, z0, z1, g + 63, Mat.roof)
        declareStairArchitecture(
            name: "Garage étage",
            start: SIMD3(39.2, World.groundMeters, 56.8),
            end: SIMD3(46.6, 6.5, 56.8), widthMeters: 1.8)
        // 4 voitures, établis, casiers, pneus, posters, sculpture.
        car(334, 520, g + 2, alongX: false, length: 53, width: 21,
            color: Mat.white, van: true, frontNorth: true, name: "Van du garage")
        car(380, 520, g + 2, alongX: false, length: 47, width: 17,
            color: Mat.blue, frontNorth: true, name: "Break du garage")
        car(426, 520, g + 2, alongX: false, length: 45, width: 18,
            color: Mat.red, frontNorth: true, name: "Sportive du garage")
        car(468, 485, g + 2, alongX: false, length: 45, width: 18,
            color: Mat.yellow, frontNorth: true, name: "Sportive jaune")
        wardrobeZ(360, 385, g + 2, 562, 6, 22)
        tireStack(305, 486, g + 2, 3)
        paintingZ(360, 400, g + 38, g + 54, z1 - 3, Mat.red)
        paintingZ(420, 460, g + 38, g + 54, z1 - 3, Mat.blue)
        // Pièce secrète ouest, derrière le chariot à outils.
        // Cloison à x=318, à l'ouest de l'emplacement du van
        // (x 324..344) : aucun véhicule ne spawn dans le mur,
        // la sortie nord du van est libre. Chariot à côté de
        // la porte, pas devant : passage 0,9 m dégagé.
        wallZ(318, 460, 540, g + 2, g + 31, Mat.brick,
              openings: [(512, 520, g + 2, g + 23)])
        fill(309, 316, g + 2, g + 14, 494, 511, Mat.metal)
        fill(309, 316, g + 15, g + 16, 494, 511, Mat.red)
        table(302, 315, 470, 485, g + 2, g + 11, Mat.woodDark)
        table(302, 315, 545, 560, g + 2, g + 11, Mat.wood)
        bookshelfZ(304, 316, g + 2, 462)
        crate(306, g + 2, 522, 8)
        // Accès couvert garage -> villa + passerelle d'étage.
        fill(500, 619, g + 1, g + 1, 500, 539, Mat.pavement)
        fill(500, 579, g + 32, g + 32, 500, 539, Mat.wood)
        // Rampe passerelle : dalle garage y64 -> étage villa y71.
        for i in 0..<8 {
            let rx = 580 + i * 5
            fill(rx, rx + 4, g + 32, g + 32 + i, 500, 539, Mat.wood)
        }
        declareStairArchitecture(
            name: "Passerelle garage villa",
            start: SIMD3(57.6, 6.5, 52),
            end: SIMD3(62.4, 7.2, 52.4), widthMeters: 4.0)
        // Marches de l'accès couvert vers le seuil villa (4,1 m) :
        // plus de ressaut de 0,7 m devant la porte.
        fill(592, 600, g + 2, g + 4, 516, 532, Mat.pavement)
        fill(601, 609, g + 2, g + 6, 516, 532, Mat.pavement)
        fill(610, 619, g + 2, g + 8, 516, 532, Mat.pavement)
        glazeX(500, 500, 619, g + 34, g + 58)
        glazeX(538, 500, 619, g + 34, g + 58)
        fill(500, 619, g + 62, g + 63, 498, 541, Mat.roof)
        for px in stride(from: 510, to: 620, by: 36) {
            fill(px, px + 2, g + 2, g + 31, 502, 504, Mat.metal)
            fill(px, px + 2, g + 2, g + 31, 534, 536, Mat.metal)
        }
    }

    // MARK: Villa principale

    private func buildVillaMain() {
        let g = World.groundY
        let x0 = 620, x1 = 979, z0 = 440, z1 = 619
        let floorY = g + 8          // dalle RDC, pieds y=41
        let upperY = floorY + 31    // dalle étage, pieds y=72
        declareBuildingArchitecture(
            name: "Villa Côtière",
            footprint: MapRect(minX: 62, maxX: 118, minZ: 44, maxZ: 62),
            door: SIMD3(80, 4.1, 43.2), floors: 3)
        // Sous-sol excavé : dalle y4-5, intérieur y6..39.
        fill(x0, x1, 4, 5, z0, z1, Mat.concrete)
        fill(x0, x1, 6, floorY - 1, z0, z1, Mat.air)
        wallX(z0, x0, x1, 6, floorY - 1, Mat.stone)
        wallX(z1 - 1, x0, x1, 6, floorY - 1, Mat.stone)
        wallZ(x0, z0, z1, 6, floorY - 1, Mat.stone)
        wallZ(x1 - 1, z0, z1, 6, floorY - 1, Mat.stone,
              openings: [(555, 563, 6, 27)])
        wallZ(760, z0, z1, 6, floorY - 1, Mat.brick,
              openings: [(470, 478, 6, 27),
                         (555, 563, 6, 27)])
        wallZ(840, z0, z1, 6, floorY - 1, Mat.brick,
              openings: [(500, 508, 6, 27)])
        // Trois portes réelles : cinéma, circulation, chambre
        // forte. Avant, seule la circulation avait une ouverture
        // et les deux autres salles étaient inaccessibles.
        // Fentes de hauteur libre à l'emprise exacte des deux
        // volées qui traversent z=52 m : sans elles la cloison
        // coupait l'escalier en deux (hauteur libre zéro).
        wallX(520, x0, x1, 6, floorY - 1, Mat.brick,
              openings: [(690, 698, 6, 27),
                         (730, 748, 31, floorY - 1),
                         (762, 780, 17, 34),
                         (790, 798, 6, 27),
                         (885, 893, 6, 27)])
        // Cave, local technique, cinéma secret, chambre forte.
        for i in 0..<5 { crate(640 + i * 16, 6, 460, 10) }
        wardrobeZ(640, 720, 6, 500, 6, 24)
        fill(880, 960, 6, 22, 460, 480, Mat.metal)
        fill(880, 960, 23, 24, 460, 480, Mat.red)
        fill(640, 700, 6, 16, 580, 610, Mat.fabric)
        fill(730, 750, 10, 30, 600, 604, Mat.white)
        fill(726, 754, 8, 32, 604, 606, Mat.black)
        for i in 0..<4 {
            fill(650 + i * 22, 664 + i * 22, 6, 12, 540, 552, Mat.fabric)
        }
        fill(900, 940, 6, 20, 560, 600, Mat.metal)
        fill(914, 926, 10, 16, 578, 582, Mat.gold)
        // Escalier sous-sol depuis le hall + passage secret bureau.
        fill(762, 780, floorY, floorY, 460, 540, Mat.air)
        stairsZ(762, 780, 460, 80, 6, floorY - 6, Mat.stone,
                ascendingSouth: false)
        fill(730, 748, floorY, floorY, 500, 560, Mat.air)
        stairsZ(730, 748, 500, 60, 6, floorY - 6, Mat.woodDark,
                ascendingSouth: false)
        declareStairArchitecture(
            name: "Villa sous-sol hall",
            start: SIMD3(77.1, 4.1, 45.2),
            end: SIMD3(77.1, 0.6, 54.8), widthMeters: 1.9)
        declareStairArchitecture(
            name: "Passage bibliothèque",
            start: SIMD3(73.9, 4.1, 49.2),
            end: SIMD3(73.9, 0.6, 56.8), widthMeters: 1.9)
        // Garde-corps de la trémie côté salon : pas de chute.
        fill(726, 728, floorY + 1, floorY + 9, 502, 562, Mat.metal)
        // Garde-corps côté hall : sortir du bureau ne tombe
        // plus dans la trémie, passage par les extrémités.
        fill(781, 783, floorY + 1, floorY + 9, 470, 530, Mat.metal)
        fill(726, 750, floorY + 1, floorY + 9, 560, 562, Mat.metal)
        // Garde-corps sud de la trémie du hall (chute RDC).
        fill(762, 780, floorY + 1, floorY + 9, 541, 543, Mat.metal)

        // Dalle RDC surélevée + marches d'entrée nord.
        fill(x0, x1, floorY, floorY, z0, z1, Mat.marble)
        fill(762, 780, floorY, floorY, 460, 540, Mat.air)
        fill(730, 748, floorY, floorY, 500, 560, Mat.air)
        // Dernière marche reposée affleurante après perçage.
        fill(762, 780, floorY, floorY, 460, 464, Mat.stone)
        fill(730, 748, floorY, floorY, 500, 503, Mat.woodDark)
        // Marches d'entrée dans le bon sens : basse côté allée
        // au nord, haute affleurante à la dalle villa au sud.
        fill(780, 820, g + 1, g + 2, 424, 427, Mat.pavement)
        fill(780, 820, g + 1, g + 4, 428, 431, Mat.pavement)
        fill(780, 820, g + 1, g + 6, 432, 435, Mat.pavement)
        fill(780, 820, g + 1, g + 8, 436, 439, Mat.pavement)
        declareStairArchitecture(
            name: "Entrée villa nord",
            start: SIMD3(80, World.groundMeters, 42),
            end: SIMD3(80, 4.1, 44.4), widthMeters: 4.0)
        // Marches terrasse aux portes sud : dalle 4,1 -> 3,3 m
        // sans saut obligatoire pour rentrer.
        for dx in [688, 898, 1018, 1118] {
            fill(dx, dx + 15, g + 1, g + 3, 620, 623, Mat.pavement)
            fill(dx, dx + 15, g + 1, g + 5, 616, 619, Mat.pavement)
            declareStairArchitecture(
                name: "Marches terrasse \(dx / 10)",
                start: SIMD3(Float(dx + 8) / 10, 4.1, 61.4),
                end: SIMD3(Float(dx + 8) / 10,
                           World.groundMeters, 62.8),
                widthMeters: 1.6)
        }
        // Murs RDC : hall nord, baies sud vers terrasse/piscine/mer.
        wallX(z0, x0, x1, floorY + 1, upperY - 1, Mat.wallWhite,
              openings: [(795, 806, floorY + 1, floorY + 24)])
        glazeX(z0, 640, 740, floorY + 8, floorY + 24)
        glazeX(z0, 860, 960, floorY + 8, floorY + 24)
        wallX(z1 - 1, x0, x1, floorY + 1, upperY - 1, Mat.wallWhite,
              openings: [(690, 701, floorY + 1, floorY + 22),
                         (900, 911, floorY + 1, floorY + 22)])
        glazeX(z1 - 1, 630, 680, floorY + 4, floorY + 26)
        glazeX(z1 - 1, 720, 880, floorY + 4, floorY + 26)
        glazeX(z1 - 1, 920, 970, floorY + 4, floorY + 26)
        wallZ(x0, z0, z1, floorY + 1, upperY - 1, Mat.wallWhite,
              openings: [(520, 528, floorY + 1, floorY + 22)])
        wallZ(x1 - 1, z0, z1, floorY + 1, upperY - 1, Mat.wallWhite,
              openings: [(485, 493, floorY + 1, floorY + 22)])
        // Cloisons RDC.
        wallZ(760, z0, z1, floorY + 1, upperY - 1, Mat.plaster,
              openings: [(485, 493, floorY + 1, floorY + 22),
                         (545, 553, floorY + 1, floorY + 22)])
        wallZ(840, z0, z1, floorY + 1, upperY - 1, Mat.plaster,
              openings: [(545, 553, floorY + 1, floorY + 22)])
        // Ouverture bureau/salon + hauteur libre de la volée
        // secrète bibliothèque qui traverse z=52 en descendant.
        wallX(520, x0, 759, floorY + 1, upperY - 1, Mat.plaster,
              openings: [(690, 710, floorY + 1, upperY - 1),
                         (730, 748, floorY + 1, upperY - 1)])
        wallX(520, 842, x1, floorY + 1, upperY - 1, Mat.plaster,
              openings: [(885, 893, floorY + 1, floorY + 22)])
        // Sauna + débarras propane (nord-est).
        wallZ(920, z0, 519, floorY + 1, upperY - 1, Mat.wood,
              openings: [(460, 468, floorY + 1, floorY + 22),
                         (490, 498, floorY + 1, floorY + 22)])
        wallX(480, 922, x1, floorY + 1, upperY - 1, Mat.wood)
        fill(940, 970, floorY + 1, floorY + 6, 450, 470, Mat.wood)
        fill(940, 970, floorY + 12, floorY + 17, 450, 470, Mat.wood)
        for px in [946, 956, 951] {
            let pz = px == 951 ? 504 : 494
            fill(px - 3, px + 3, floorY + 1, floorY + 12,
                 pz - 3, pz + 3, Mat.red)
            fill(px - 1, px + 1, floorY + 13, floorY + 15,
                 pz - 1, pz + 1, Mat.metal)
        }
        // Hall : sculpture dragon (butin nommé), globe terrestre
        // sur pied, escalier principal. Aucun prop sans fonction.
        fill(792, 808, floorY + 1, floorY + 8, 470, 486, Mat.marble)
        sphere(800, floorY + 18, 478, 7, Mat.emerald)
        fill(796, 804, floorY + 9, floorY + 13, 474, 482, Mat.gold)
        sphere(790, floorY + 14, 500, 6, Mat.blue)
        fill(788, 792, floorY + 1, floorY + 9, 498, 502, Mat.woodDark)
        stairsZ(820, 838, 460, 80, floorY + 1, 30, Mat.woodDark)
        declareStairArchitecture(
            name: "Villa hall étage",
            start: SIMD3(82.9, 4.1, 45.2),
            end: SIMD3(82.9, 7.2, 54.8), widthMeters: 1.9)
        // Mezzanine retirée : plateforme à 0,6 m sous la dalle
        // étage, escalier qui montait dans le plafond.
        chandelier(800, 480, upperY - 1)
        paintingX(445, 475, floorY + 10, floorY + 24, 762, Mat.red)
        alarmPanelX(762, floorY + 10, 530)
        // Bureau/exposition + bibliothèque du passage secret.
        table(660, 720, 470, 495, floorY + 1, floorY + 11, Mat.woodDark)
        bookshelfX(500, 560, floorY + 1, 749)
        paintingZ(640, 690, floorY + 10, floorY + 24, z0 + 2, Mat.gold)
        paintingZ(700, 740, floorY + 10, floorY + 24, z0 + 2, Mat.blue)
        plant(640, 500, floorY + 1)
        // Grand salon sud-ouest.
        sofaX(650, 730, 560, 585, floorY + 1, true, Mat.fabric)
        table(670, 710, 590, 605, floorY + 1, floorY + 8, Mat.wood)
        fill(640, 750, floorY + 1, floorY + 1, 545, 615, Mat.carpet)
        bookshelfZ(640, 685, floorY + 1, 522)
        chandelier(700, 580, upperY - 1)
        // Cuisine + salle à manger communicantes, sortie terrasse.
        table(845, 900, 460, 480, floorY + 1, floorY + 11, Mat.marble)
        wardrobeZ(850, 915, floorY + 1, 442, 6, 24)
        table(860, 950, 555, 585, floorY + 1, floorY + 11, Mat.woodDark)
        for i in 0..<4 {
            chair(868 + i * 22, 540, floorY + 1, 1, Mat.wood)
            chair(868 + i * 22, 592, floorY + 1, 0, Mat.wood)
        }
        // Buffet de la salle à manger.
        fill(850, 880, floorY + 1, floorY + 10, 600, 615, Mat.woodDark)
        paintingX(540, 580, floorY + 10, floorY + 24, 976, Mat.yellow)
        // Garde-manger de la cuisine : étagères ouvertes, aucun
        // ascenseur décoratif ni cachette inaccessible au-dessus.
        for shelfY in [floorY + 6, floorY + 13, floorY + 20] {
            fill(846, 876, shelfY, shelfY + 1, 446, 452, Mat.wood)
            fill(846, 876, shelfY, shelfY + 1, 466, 472, Mat.wood)
        }
        crate(852, floorY + 1, 458, 8)
        crate(864, floorY + 1, 458, 8)

        // Étage : palier central, chambres, bains, galerie, suite.
        fill(x0, x1, upperY, upperY, z0, z1, Mat.wood)
        fill(820, 838, upperY, upperY, 460, 540, Mat.air)
        fill(820, 838, upperY, upperY, 535, 540, Mat.woodDark)
        // Garde-corps des deux côtés de la trémie, sortie sud libre.
        fill(817, 819, upperY + 1, upperY + 9, 460, 539, Mat.metal)
        fill(839, 841, upperY + 1, upperY + 9, 460, 539, Mat.metal)
        wallX(z0, x0, x1, upperY + 1, upperY + 30, Mat.wallWhite)
        glazeX(z0, 640, 740, upperY + 8, upperY + 24)
        glazeX(z0, 860, 960, upperY + 8, upperY + 24)
        wallX(z1 - 1, x0, x1, upperY + 1, upperY + 30, Mat.wallWhite,
              openings: [(900, 911, upperY + 1, upperY + 22)])
        glazeX(z1 - 1, 630, 880, upperY + 4, upperY + 26)
        glazeX(z1 - 1, 920, 970, upperY + 4, upperY + 26)
        wallZ(x0, z0, z1, upperY + 1, upperY + 30, Mat.wallWhite,
              openings: [(520, 528, upperY + 1, upperY + 22)])
        wallZ(x1 - 1, z0, z1, upperY + 1, upperY + 30, Mat.wallWhite,
              openings: [(485, 493, upperY + 1, upperY + 22)])
        wallZ(760, z0, z1, upperY + 1, upperY + 30, Mat.plaster,
              openings: [(470, 478, upperY + 1, upperY + 22),
                         (550, 558, upperY + 1, upperY + 22)])
        wallZ(840, z0, z1, upperY + 1, upperY + 30, Mat.plaster,
              openings: [(470, 478, upperY + 1, upperY + 22),
                         (550, 558, upperY + 1, upperY + 22)])
        wallX(520, x0, 759, upperY + 1, upperY + 30, Mat.plaster,
              openings: [(690, 698, upperY + 1, upperY + 22)])
        wallX(520, 842, x1, upperY + 1, upperY + 30, Mat.plaster,
              openings: [(900, 908, upperY + 1, upperY + 22)])
        // Aile ado en désordre (nord-ouest), galerie/coffre sud-ouest.
        bed(640, 450, upperY + 1, Mat.blue)
        table(700, 740, 460, 485, upperY + 1, upperY + 11, Mat.wood)
        crate(730, upperY + 1, 495, 9)
        crate(645, upperY + 1, 500, 8)
        fill(650, 720, upperY + 1, upperY + 1, 490, 515, Mat.carpet)
        paintingZ(640, 690, upperY + 10, upperY + 24, 526, Mat.red)
        paintingZ(700, 750, upperY + 10, upperY + 24, 526, Mat.yellow)
        // Coffre de la suite, décalé : butins hors du bloc.
        fill(922, 942, upperY + 1, upperY + 16, 582, 602, Mat.metal)
        // Chambres nord-est + bains collés, suite sud-est + balcon.
        bed(892, 450, upperY + 1, Mat.fabric)
        wardrobeZ(930, 970, upperY + 1, 442, 6, 24)
        fill(850, 880, upperY + 1, upperY + 8, 490, 515, Mat.white)
        fill(885, 915, upperY + 1, upperY + 8, 490, 515, Mat.poolTile)
        bed(880, 560, upperY + 1, Mat.red)
        sofaX(855, 925, 528, 545, upperY + 1, true, Mat.fabric)
        wardrobeZ(850, 930, upperY + 1, 522, 6, 24)
        paintingZ(880, 930, upperY + 10, upperY + 24, z1 - 3, Mat.gold)
        fill(850, 970, upperY, upperY, 620, 645, Mat.wood)
        perimeterWalls(850, 970, 620, 645, upperY + 1, upperY + 9,
                       Mat.metal)
        flatRoofEstate(x0, x1, z0, z1, upperY + 31, Mat.roof)
        buildVillaEastWing(floorY: floorY, upperY: upperY)
        registerVillaRooms()
    }

    /// Aile est x[98..118] z[44..62] : villa 36x18 m -> 56x18 m.
    /// Architecture d'abord (coque, cloisons, escaliers, portes),
    /// intérieur ensuite, aucune pièce sans porte réelle.
    /// RDC bibliothèque/véranda/hall/salon de thé, étage deux
    /// chambres + palier + suite, sous-sol cave/atelier/hall/
    /// réserve. Escalier aile empilé : sous-sol et étage depuis
    /// le hall de l'aile, paliers et garde-corps déclarés.
    private func buildVillaEastWing(floorY: Int, upperY: Int) {
        let x0 = 980, x1 = 1179, z0 = 440, z1 = 619
        // Sous-sol excavé aligné sur la villa.
        fill(x0, x1, 4, 5, z0, z1, Mat.concrete)
        fill(x0, x1, 6, floorY - 1, z0, z1, Mat.air)
        wallX(z0, x0, x1, 6, floorY - 1, Mat.stone)
        wallX(z1 - 1, x0, x1, 6, floorY - 1, Mat.stone)
        wallZ(x1 - 1, z0, z1, 6, floorY - 1, Mat.stone)
        wallZ(1080, z0, z1, 6, floorY - 1, Mat.brick,
              openings: [(470, 478, 6, 27),
                         (555, 563, 6, 27)])
        wallX(520, x0, x1, 6, floorY - 1, Mat.brick,
              openings: [(1020, 1028, 6, 27),
                         (1120, 1138, 17, 34)])
        // Escalier hall aile -> sous-sol, trémie RDC.
        fill(1120, 1138, floorY, floorY, 460, 540, Mat.air)
        stairsZ(1120, 1138, 460, 80, 6, floorY - 6, Mat.stone,
                ascendingSouth: false)
        declareStairArchitecture(
            name: "Aile est sous-sol",
            start: SIMD3(112.9, 4.1, 45.2),
            end: SIMD3(112.9, 0.6, 54.8), widthMeters: 1.9)
        fill(1116, 1118, floorY + 1, floorY + 9, 460, 542,
             Mat.metal)
        // Dalle RDC + coque, baies sud véranda/salon de thé.
        fill(x0, x1, floorY, floorY, z0, z1, Mat.marble)
        fill(1120, 1138, floorY, floorY, 460, 540, Mat.air)
        fill(1120, 1138, floorY, floorY, 460, 464, Mat.stone)
        fill(1120, 1138, floorY + 1, floorY + 9, 541, 543,
             Mat.metal)
        wallX(z0, x0, x1, floorY + 1, upperY - 1, Mat.wallWhite)
        glazeX(z0, 1000, 1070, floorY + 8, floorY + 24)
        glazeX(z0, 1090, 1160, floorY + 8, floorY + 24)
        wallX(z1 - 1, x0, x1, floorY + 1, upperY - 1, Mat.wallWhite,
              openings: [(1020, 1031, floorY + 1, floorY + 22),
                         (1120, 1131, floorY + 1, floorY + 22)])
        glazeX(z1 - 1, 990, 1010, floorY + 4, floorY + 26)
        glazeX(z1 - 1, 1040, 1110, floorY + 4, floorY + 26)
        glazeX(z1 - 1, 1140, 1170, floorY + 4, floorY + 26)
        wallZ(x1 - 1, z0, z1, floorY + 1, upperY - 1, Mat.wallWhite)
        glazeZ(x1 - 1, 460, 600, floorY + 8, floorY + 24)
        wallZ(1080, z0, z1, floorY + 1, upperY - 1, Mat.plaster,
              openings: [(470, 478, floorY + 1, floorY + 22),
                         (555, 563, floorY + 1, floorY + 22)])
        wallX(520, x0, x1, floorY + 1, upperY - 1, Mat.plaster,
              openings: [(1020, 1028, floorY + 1, floorY + 22),
                         (1120, 1128, floorY + 1, floorY + 22),
                         (1144, 1162, 66, upperY - 1)])
        // Escalier hall aile -> étage, trémie étage + garde-corps.
        stairsZ(1144, 1162, 460, 80, floorY + 1, 30, Mat.woodDark)
        declareStairArchitecture(
            name: "Aile est étage",
            start: SIMD3(115.3, 4.1, 45.2),
            end: SIMD3(115.3, 7.2, 54.8), widthMeters: 1.9)
        fill(x0, x1, upperY, upperY, z0, z1, Mat.wood)
        fill(1144, 1162, upperY, upperY, 460, 540, Mat.air)
        fill(1144, 1162, upperY, upperY, 535, 540, Mat.woodDark)
        fill(1140, 1142, upperY + 1, upperY + 9, 460, 542,
             Mat.metal)
        wallX(z0, x0, x1, upperY + 1, upperY + 30, Mat.wallWhite)
        glazeX(z0, 1000, 1070, upperY + 8, upperY + 24)
        glazeX(z0, 1090, 1160, upperY + 8, upperY + 24)
        wallX(z1 - 1, x0, x1, upperY + 1, upperY + 30, Mat.wallWhite,
              openings: [(1120, 1131, upperY + 1, upperY + 22)])
        glazeX(z1 - 1, 990, 1110, upperY + 4, upperY + 26)
        glazeX(z1 - 1, 1140, 1170, upperY + 4, upperY + 26)
        wallZ(x1 - 1, z0, z1, upperY + 1, upperY + 30, Mat.wallWhite)
        glazeZ(x1 - 1, 460, 600, upperY + 8, upperY + 24)
        wallZ(1080, z0, z1, upperY + 1, upperY + 30, Mat.plaster,
              openings: [(470, 478, upperY + 1, upperY + 22),
                         (555, 563, upperY + 1, upperY + 22)])
        wallX(520, x0, x1, upperY + 1, upperY + 30, Mat.plaster,
              openings: [(1020, 1028, upperY + 1, upperY + 22),
                         (1120, 1128, upperY + 1, upperY + 22)])
        fill(1090, 1170, upperY, upperY, 620, 645, Mat.wood)
        perimeterWalls(1090, 1170, 620, 645, upperY + 1,
                       upperY + 9, Mat.metal)
        flatRoofEstate(x0, x1, z0, z1, upperY + 31, Mat.roof)
        // Intérieur après architecture, loin des portes/escaliers.
        bookshelfX(452, 512, floorY + 1, 986)
        bookshelfZ(990, 1060, floorY + 1, 446)
        table(1000, 1050, 470, 495, floorY + 1, floorY + 11,
              Mat.woodDark)
        sofaX(990, 1060, 560, 585, floorY + 1, true, Mat.fabric)
        table(1100, 1160, 560, 585, floorY + 1, floorY + 8,
              Mat.wood)
        bed(992, 452, upperY + 1, Mat.blue)
        wardrobeZ(1020, 1070, upperY + 1, 446, 6, 24)
        bed(992, 556, upperY + 1, Mat.fabric)
        bed(1092, 556, upperY + 1, Mat.red)
        sofaX(1092, 1150, 528, 545, upperY + 1, true, Mat.fabric)
        for i in 0..<4 {
            crate(992 + i * 18, 6, 452, 10)
            fill(992 + i * 18, 1002 + i * 18, 6, 18, 556, 576,
                 Mat.woodDark)
        }
        table(1092, 1140, 556, 580, 6, 16, Mat.wood)
    }

    /// Registre des pièces villa + aile est : centres libres et
    /// connexions par portes/escaliers réels. BFS script + runtime.
    private func registerVillaRooms() {
        registerRoom(name: "Extérieur", level: "extérieur",
                     center: SIMD3(80, 3.3, 40),
                     connections: ["Hall", "Garage", "Terrasse",
                                   "Véranda aile est",
                                   "Salon de thé aile est"])
        registerRoom(name: "Garage", level: "RDC",
                     center: SIMD3(40, 3.3, 52),
                     connections: ["Extérieur", "Pièce secrète garage",
                                   "Étage garage", "Salon"])
        registerRoom(name: "Pièce secrète garage", level: "RDC",
                     center: SIMD3(31, 3.3, 52),
                     connections: ["Garage"])
        registerRoom(name: "Étage garage", level: "étage",
                     center: SIMD3(40, 6.5, 50),
                     connections: ["Garage", "Palier"])
        registerRoom(name: "Hall", level: "RDC",
                     center: SIMD3(80, 4.1, 47),
                     connections: ["Extérieur", "Bureau", "Salon",
                                   "Salle à manger", "Palier",
                                   "Circulation sous-sol nord"])
        registerRoom(name: "Bureau", level: "RDC",
                     center: SIMD3(69, 4.1, 48),
                     connections: ["Hall", "Salon",
                                   "Circulation sous-sol sud"])
        registerRoom(name: "Salon", level: "RDC",
                     center: SIMD3(69, 4.1, 58),
                     connections: ["Hall", "Bureau", "Terrasse",
                                   "Garage"])
        registerRoom(name: "Cuisine", level: "RDC",
                     center: SIMD3(88, 4.1, 48),
                     connections: ["Salle à manger", "Sauna",
                                   "Débarras propane"])
        registerRoom(name: "Salle à manger", level: "RDC",
                     center: SIMD3(91, 4.1, 58),
                     connections: ["Hall", "Cuisine", "Terrasse"])
        registerRoom(name: "Sauna", level: "RDC",
                     center: SIMD3(95, 4.1, 46),
                     connections: ["Cuisine"])
        registerRoom(name: "Débarras propane", level: "RDC",
                     center: SIMD3(95, 4.1, 50),
                     connections: ["Cuisine",
                                   "Bibliothèque aile est"])
        registerRoom(name: "Terrasse", level: "RDC",
                     center: SIMD3(80, 3.3, 66),
                     connections: ["Extérieur", "Salon",
                                   "Salle à manger",
                                   "Véranda aile est",
                                   "Salon de thé aile est"])
        registerRoom(name: "Palier", level: "étage",
                     center: SIMD3(80, 7.2, 48),
                     connections: ["Hall", "Aile ado", "Galerie",
                                   "Chambre nord-est", "Suite",
                                   "Étage garage"])
        registerRoom(name: "Aile ado", level: "étage",
                     center: SIMD3(69, 7.2, 48),
                     connections: ["Palier", "Galerie"])
        registerRoom(name: "Galerie", level: "étage",
                     center: SIMD3(69, 7.2, 58),
                     connections: ["Palier", "Aile ado"])
        registerRoom(name: "Chambre nord-est", level: "étage",
                     center: SIMD3(91, 7.2, 48),
                     connections: ["Palier", "Suite",
                                   "Palier aile est"])
        registerRoom(name: "Suite", level: "étage",
                     center: SIMD3(91, 7.2, 58),
                     connections: ["Palier", "Chambre nord-est",
                                   "Balcon suite"])
        registerRoom(name: "Balcon suite", level: "étage",
                     center: SIMD3(91, 7.2, 63),
                     connections: ["Suite"])
        registerRoom(name: "Circulation sous-sol nord",
                     level: "sous-sol",
                     center: SIMD3(80, 0.6, 48),
                     connections: ["Hall", "Cave nord",
                                   "Local technique",
                                   "Circulation sous-sol sud"])
        registerRoom(name: "Circulation sous-sol sud",
                     level: "sous-sol",
                     center: SIMD3(80, 0.6, 58),
                     connections: ["Bureau",
                                   "Circulation sous-sol nord",
                                   "Cave sud"])
        registerRoom(name: "Cave nord", level: "sous-sol",
                     center: SIMD3(69, 0.6, 48),
                     connections: ["Circulation sous-sol nord",
                                   "Cinéma secret"])
        registerRoom(name: "Cinéma secret", level: "sous-sol",
                     center: SIMD3(69, 0.6, 58),
                     connections: ["Cave nord"])
        registerRoom(name: "Cave sud", level: "sous-sol",
                     center: SIMD3(80, 0.6, 58),
                     connections: ["Circulation sous-sol sud"])
        registerRoom(name: "Local technique", level: "sous-sol",
                     center: SIMD3(91, 0.6, 48),
                     connections: ["Circulation sous-sol nord",
                                   "Chambre forte"])
        registerRoom(name: "Chambre forte", level: "sous-sol",
                     center: SIMD3(91, 0.6, 58),
                     connections: ["Local technique",
                                   "Atelier sous-sol aile est"])
        registerRoom(name: "Bibliothèque aile est", level: "RDC",
                     center: SIMD3(104, 4.1, 50),
                     connections: ["Débarras propane",
                                   "Hall aile est",
                                   "Véranda aile est"])
        registerRoom(name: "Véranda aile est", level: "RDC",
                     center: SIMD3(103, 4.1, 58),
                     connections: ["Bibliothèque aile est",
                                   "Salon de thé aile est",
                                   "Terrasse", "Extérieur"])
        registerRoom(name: "Hall aile est", level: "RDC",
                     center: SIMD3(110, 4.1, 48),
                     connections: ["Bibliothèque aile est",
                                   "Salon de thé aile est",
                                   "Palier aile est",
                                   "Hall sous-sol aile est"])
        registerRoom(name: "Salon de thé aile est", level: "RDC",
                     center: SIMD3(113, 4.1, 58),
                     connections: ["Hall aile est",
                                   "Véranda aile est",
                                   "Terrasse", "Extérieur"])
        registerRoom(name: "Palier aile est", level: "étage",
                     center: SIMD3(113, 7.2, 48),
                     connections: ["Hall aile est",
                                   "Chambre nord-est",
                                   "Chambre invités aile est",
                                   "Suite aile est"])
        registerRoom(name: "Chambre invités aile est",
                     level: "étage",
                     center: SIMD3(103, 7.2, 48),
                     connections: ["Palier aile est",
                                   "Chambre sud aile est"])
        registerRoom(name: "Chambre sud aile est", level: "étage",
                     center: SIMD3(103, 7.2, 58),
                     connections: ["Chambre invités aile est",
                                   "Suite aile est"])
        registerRoom(name: "Suite aile est", level: "étage",
                     center: SIMD3(113, 7.2, 58),
                     connections: ["Palier aile est",
                                   "Chambre sud aile est",
                                   "Balcon aile est"])
        registerRoom(name: "Balcon aile est", level: "étage",
                     center: SIMD3(113, 7.2, 63),
                     connections: ["Suite aile est"])
        registerRoom(name: "Cave aile est", level: "sous-sol",
                     center: SIMD3(103, 0.6, 48),
                     connections: ["Hall sous-sol aile est",
                                   "Atelier sous-sol aile est"])
        registerRoom(name: "Atelier sous-sol aile est",
                     level: "sous-sol",
                     center: SIMD3(103, 0.6, 58),
                     connections: ["Cave aile est",
                                   "Chambre forte",
                                   "Réserve aile est"])
        registerRoom(name: "Hall sous-sol aile est",
                     level: "sous-sol",
                     center: SIMD3(110, 0.6, 48),
                     connections: ["Hall aile est", "Cave aile est",
                                   "Réserve aile est"])
        registerRoom(name: "Réserve aile est", level: "sous-sol",
                     center: SIMD3(113, 0.6, 58),
                     connections: ["Hall sous-sol aile est",
                                   "Atelier sous-sol aile est"])
    }

    // MARK: Piscine, CLUB

    private func buildPoolAndClub() {
        let g = World.groundY
        // Piscine x[64..84] z[72..80], petit bassin terrasse,
        // piscine vide à l'est. Circulations ouest/centre/sud/est
        // pavées dans buildEstateGround.
        func basin(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                   water: Bool) {
            fill(x0, x1, 24, 31, z0, z1, Mat.air)
            fill(x0, x1, 23, 23, z0, z1, Mat.poolTile)
            perimeterWalls(x0, x1, z0, z1, 24, 32, Mat.poolTile)
            // Retirer le couvercle de surface sentinelle intérieur :
            // eau visible, chute et sortie réelles dans le bassin.
            setSurfaceRect(x0 + 1, x1 - 1, z0 + 1, z1 - 1, Mat.air)
            if water {
                fill(x0 + 2, x1 - 2, 29, 31, z0 + 2, z1 - 2, Mat.water)
            }
            // Marches dans le bon sens : haute contre le bord
            // nord avec encoche, descente vers le centre.
            fill(x0 + 2, x0 + 22, 29, 32, z0, z0 + 1, Mat.air)
            for i in 0..<4 {
                fill(x0 + 2, x0 + 22, 24, 31 - i * 2,
                     z0 + 2 + i * 5, z0 + 6 + i * 5, Mat.poolTile)
            }
            declareStairArchitecture(
                name: "Bassin \(x0 / 10),\(z0 / 10)",
                start: SIMD3(Float(x0 + 12) / 10,
                             World.groundMeters,
                             Float(z0 - 6) / 10),
                end: SIMD3(Float(x0 + 12) / 10, 2.6,
                           Float(z0 + 24) / 10),
                widthMeters: 2.1)
        }
        basin(640, 839, 720, 799, water: true)
        basin(1080, 1199, 720, 799, water: false)
        basin(860, 919, 640, 679, water: true)
        // Transats, parasols, douche extérieure.
        for i in 0..<4 {
            fill(650 + i * 45, 668 + i * 45, g + 1, g + 4, 700, 715,
                 Mat.white)
            fill(658 + i * 45, 660 + i * 45, g + 1, g + 24, 706, 708,
                 Mat.woodDark)
            fill(646 + i * 45, 672 + i * 45, g + 25, g + 26, 696, 718,
                 i % 2 == 0 ? Mat.red : Mat.white)
        }
        // CLUB / pool house x[88..104] z[72..80].
        let x0 = 880, x1 = 1039, z0 = 720, z1 = 799
        fill(x0, x1, g + 1, g + 1, z0, z1, Mat.woodDark)
        wallX(z0, x0, x1, g + 2, g + 40, Mat.wallWhite,
              openings: [(950, 961, g + 2, g + 23)])
        glazeX(z0, 890, 940, g + 8, g + 32)
        glazeX(z0, 970, 1030, g + 8, g + 32)
        wallX(z1 - 1, x0, x1, g + 2, g + 40, Mat.wallWhite)
        glazeX(z1 - 1, 890, 1030, g + 6, g + 34)
        wallZ(x0, z0, z1, g + 2, g + 40, Mat.wallWhite,
              openings: [(755, 763, g + 2, g + 23)])
        wallZ(x1 - 1, z0, z1, g + 2, g + 40, Mat.wallWhite)
        flatRoofEstate(x0, x1, z0, z1, g + 41, Mat.roof)
        // Bar, piste, banquettes, scène.
        table(920, 1015, 748, 763, g + 2, g + 14, Mat.woodDark)
        fill(920, 1000, g + 2, g + 2, 766, 792, Mat.carpet)
        sofaX(890, 950, 782, 796, g + 2, false, Mat.fabric)
        fill(1000, 1030, g + 2, g + 8, 750, 795, Mat.wood)
        paintingZ(975, 1025, g + 16, g + 32, z0 + 2, Mat.red)
        alarmPanelZ(1010, g + 12, z1 - 3)
    }

    // MARK: Annexes

    private func buildAnnexes() {
        let g = World.groundY
        // Maison d'amis x[8..22] z[84..94] + garage sud.
        fill(80, 219, g + 1, g + 1, 840, 939, Mat.wood)
        wallX(840, 80, 219, g + 2, g + 38, Mat.plaster,
              openings: [(140, 148, g + 2, g + 23)])
        glazeX(840, 90, 130, g + 10, g + 28)
        glazeX(840, 160, 210, g + 10, g + 28)
        wallX(938, 80, 219, g + 2, g + 38, Mat.plaster)
        wallZ(80, 840, 939, g + 2, g + 38, Mat.plaster)
        wallZ(218, 840, 939, g + 2, g + 38, Mat.plaster)
        flatRoofEstate(80, 219, 840, 939, g + 39, Mat.roof)
        bed(95, 860, g + 2, Mat.fabric)
        table(160, 205, 870, 895, g + 2, g + 12, Mat.wood)
        sofaX(90, 150, 910, 930, g + 2, false, Mat.fabric)
        fill(80, 139, g + 1, g + 1, 940, 999, Mat.concrete)
        wallX(998, 80, 139, g + 2, g + 34, Mat.brick,
              openings: [(94, 125, g + 2, g + 27)])
        wallZ(80, 940, 999, g + 2, g + 34, Mat.brick)
        wallZ(138, 940, 999, g + 2, g + 34, Mat.brick)
        flatRoofEstate(80, 139, 940, 999, g + 35, Mat.roof)
        car(110, 970, g + 2, alongX: false, length: 47, width: 17,
            color: Mat.emerald, name: "Break maison d'amis")
        // Jardin d'hiver x[24..36] z[84..92], voiture exposée.
        fill(240, 359, g + 1, g + 1, 840, 919, Mat.pavement)
        wallX(840, 240, 359, g + 2, g + 42, Mat.glass,
              openings: [(290, 298, g + 2, g + 23)])
        wallX(918, 240, 359, g + 2, g + 42, Mat.glass)
        wallZ(240, 840, 919, g + 2, g + 42, Mat.glass)
        wallZ(358, 840, 919, g + 2, g + 42, Mat.glass)
        fill(238, 361, g + 43, g + 44, 838, 921, Mat.glass)
        car(300, 880, g + 2, alongX: true, length: 45, width: 18,
            color: Mat.emerald, wheels: false,
            name: "Sportive exposée du jardin d'hiver")
        plant(250, 850, g + 2)
        plant(340, 900, g + 2)
        // Tente de réception, kiosque.
        for px in [440, 555] {
            for pz in [840, 915] {
                fill(px, px + 2, g + 1, g + 34, pz, pz + 2, Mat.white)
            }
        }
        fill(435, 562, g + 35, g + 37, 835, 922, Mat.white)
        table(470, 530, 865, 890, g + 1, g + 11, Mat.white)
        paintingZ(480, 520, g + 14, g + 28, 838, Mat.yellow)
        fill(580, 619, g + 1, g + 1, 880, 919, Mat.wood)
        for px in [582, 614] {
            for pz in [882, 914] {
                fill(px, px + 2, g + 2, g + 30, pz, pz + 2, Mat.woodDark)
            }
        }
        fill(576, 623, g + 31, g + 34, 876, 923, Mat.roof)
        // Hangar à bateaux x[104..116] z[88..100].
        fill(1040, 1159, g + 1, g + 1, 880, 999, Mat.concrete)
        wallX(880, 1040, 1159, g + 2, g + 46, Mat.wood,
              openings: [(1090, 1098, g + 2, g + 23)])
        wallX(998, 1040, 1159, g + 2, g + 46, Mat.wood,
              openings: [(1070, 1130, g + 2, g + 34)])
        wallZ(1040, 880, 999, g + 2, g + 46, Mat.wood)
        wallZ(1158, 880, 999, g + 2, g + 46, Mat.wood)
        flatRoofEstate(1040, 1159, 880, 999, g + 47, Mat.roof)
        car(1100, 940, g + 2, alongX: false, length: 53, width: 21,
            color: Mat.white, van: true, name: "Van du hangar à bateaux")
        crate(1060, g + 2, 900, 10)
        tireStack(1130, 900, g + 2, 3)
    }

    // MARK: Plage, ponton, bateau de fuite

    private func buildBeachAndBoat() {
        let g = World.groundY
        // Ponton bois x[92..96] z[100..116], pieux dans l'eau.
        fill(920, 959, g + 2, g + 3, 1000, 1159, Mat.wood)
        for pz in stride(from: 1010, to: 1160, by: 36) {
            fill(922, 925, 20, g + 1, pz, pz + 3, Mat.woodDark)
            fill(954, 957, 20, g + 1, pz, pz + 3, Mat.woodDark)
        }
        fill(920, 922, g + 4, g + 12, 1000, 1159, Mat.woodDark)
        fill(957, 959, g + 4, g + 12, 1000, 1159, Mat.woodDark)
        // Bateau de fuite conduisible, amarré à l'est du
        // ponton, proue vers le sud (mer ouverte).
        registerBoat(cx: 990, cz: 1160, baseY: 27,
                     yaw: Float.pi, color: Mat.white,
                     name: "Bateau de la Villa")
        // Rochers de bord de côte, parasols de plage.
        sphere(180, g + 2, 1040, 12, Mat.stone)
        sphere(1320, g + 2, 1060, 14, Mat.stone)
        sphere(1400, g + 2, 1020, 9, Mat.stone)
        for px in [300, 520, 1240] {
            fill(px, px + 2, g + 1, g + 22, 1040, 1042, Mat.woodDark)
            fill(px - 14, px + 16, g + 23, g + 24, 1028, 1054, Mat.white)
        }
    }

    private func buildEstateVegetation() {
        let g = World.groundY
        for (tx, tz) in [(200, 700), (420, 760), (1180, 620),
                         (1320, 760), (240, 300), (1240, 340),
                         (420, 120), (760, 120), (1380, 180),
                         (180, 620), (1240, 520), (1420, 620)] {
            tree(tx, tz)
        }
        hedgeRow(620, 980, 700, 703)
        hedgeRow(80, 260, 570, 573)
        hedgeRow(1040, 1280, 260, 263)
        for (lx, lz) in [(120, 370), (420, 370), (720, 370),
                         (120, 450), (620, 690), (1060, 690),
                         (300, 830), (900, 830)] {
            lampPost(lx, lz, g + 1)
        }
        plant(630, 630, g + 1)
        plant(950, 630, g + 1)
        plant(890, 730, g + 2)
    }
}

// MARK: Définitions des portes (ouvertures percées ci-dessus)

func villaCotiereDoorDefinitions() -> [Door] {
    func d(_ name: String, _ axis: DoorAxis, _ span0: Int,
           _ wall0: Int, _ baseY: Int, _ style: DoorStyle,
           height: Int = 22, width: Int = 9) -> Door {
        Door(name: name, axis: axis, span0: span0,
             span1: span0 + width - 1, wall0: wall0, wall1: wall0 + 1,
             baseY: baseY, height: height, hingeAtStart: true,
             swingSign: 1, style: style)
    }
    let g = World.groundY
    return [
        d("Poste de garde", .z, 355, 98, g + 2, .glass),
        d("Garage pieton sud", .x, 330, 578, g + 2, .darkWood),
        d("Garage secret", .z, 512, 318, g + 2, .wood),
        d("Garage passerelle", .z, 520, 498, g + 33, .glass),
        d("Garage acces couvert", .z, 520, 498, g + 2, .wood),
        d("Villa acces couvert", .z, 520, 620, g + 9, .wood),
        d("Hall entree nord", .x, 795, 440, g + 9, .darkWood,
          height: 24, width: 12),
        d("Hall bureau", .z, 485, 760, g + 9, .wood),
        d("Hall salon", .z, 545, 760, g + 9, .glass),
        d("Hall salle a manger", .z, 545, 840, g + 9, .glass),
        d("Cuisine salle a manger", .x, 885, 520, g + 9, .wood),
        d("Residence service est", .z, 485, 978, g + 9, .wood),
        d("Salon terrasse", .x, 690, 618, g + 9, .glass, width: 12),
        d("Salle a manger terrasse", .x, 900, 618, g + 9, .glass,
          width: 12),
        d("Sauna", .z, 460, 920, g + 9, .sauna),
        d("Debarras propane", .z, 490, 920, g + 9, .wood),
        d("Palier aile ado", .z, 470, 760, g + 40, .wood),
        d("Palier galerie", .z, 550, 760, g + 40, .wood),
        d("Palier chambre", .z, 470, 840, g + 40, .wood),
        d("Palier suite", .z, 550, 840, g + 40, .darkWood),
        d("Suite balcon", .x, 900, 618, g + 40, .glass, width: 12),
        d("Sous-sol cave", .z, 555, 760, 6, .wood),
        d("Sous-sol local technique", .z, 500, 840, 6, .darkWood),
        d("Sous-sol cave nord", .z, 470, 760, 6, .wood),
        d("Sous-sol chambre forte", .x, 885, 520, 6, .darkWood),
        d("Palier ado galerie", .x, 690, 520, g + 40, .wood),
        d("Chambre suite", .x, 900, 520, g + 40, .wood),
        d("Passerelle villa", .z, 520, 620, g + 40, .glass),
        d("Sous-sol cinema", .x, 690, 520, 6, .darkWood),
        d("CLUB nord", .x, 950, 720, g + 2, .glass, width: 12),
        d("CLUB ouest", .z, 755, 880, g + 2, .glass),
        d("Maison amis", .x, 140, 840, g + 2, .wood),
        d("Jardin hiver", .x, 290, 840, g + 2, .glass),
        d("Hangar atelier", .x, 1200, 238, g + 2, .wood),
        d("Hangar bateaux", .x, 1090, 880, g + 2, .wood),
        d("Aile est bibliotheque hall", .z, 470, 1080, g + 9, .wood),
        d("Aile est veranda salon the", .z, 555, 1080, g + 9, .glass),
        d("Aile est bibliotheque veranda", .x, 1020, 520, g + 9, .wood),
        d("Aile est hall salon the", .x, 1120, 520, g + 9, .wood),
        d("Aile est veranda terrasse", .x, 1020, 618, g + 9, .glass,
          width: 12),
        d("Aile est salon the terrasse", .x, 1120, 618, g + 9, .glass,
          width: 12),
        d("Palier aile est", .z, 485, 978, g + 40, .wood),
        d("Aile est palier chambre", .z, 470, 1080, g + 40, .wood),
        d("Aile est palier suite", .z, 555, 1080, g + 40, .darkWood),
        d("Aile est chambre sud", .x, 1020, 520, g + 40, .wood),
        d("Aile est palier suite sud", .x, 1120, 520, g + 40, .wood),
        d("Aile est suite balcon", .x, 1120, 618, g + 40, .glass,
          width: 12),
        d("Sous-sol aile est chambre forte", .z, 555, 978, 6, .darkWood),
        d("Sous-sol aile est cave", .z, 470, 1080, 6, .wood),
        d("Sous-sol aile est reserve", .z, 555, 1080, 6, .wood),
        d("Sous-sol aile est atelier", .x, 1020, 520, 6, .wood),
    ]
}
