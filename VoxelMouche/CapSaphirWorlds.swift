import Foundation
import simd

// MARK: - Builders Cap-Saphir (hub, contrats, open world)
//
// Emprise creuse 1920×1536 m (x2,25 vs 1280×1024), sol y=32.
// Les petites maps n'occupent qu'une partie de l'emprise : le reste
// est pelouse/mer sentinelle, zéro brique allouée. L'open world
// génère les quartiers historiques relocalisés sur le plan
// littéral au chargement et streame les quartiers lointains
// chunk par chunk (voir StreamWorld.swift) ; la fenêtre
// active 3×3 macro-chunks (32×32 m) borne simulation et
// destruction, l'anneau 5×5 reste résident, au-delà les landmarks
// HLOD prennent le relais en boîtes low-poly dans la brume.

struct ChunkWindow {
    static let chunkMeters: Float = 32
    /// Centre macro-chunk courant (indices 0...59 x, 0...47 z).
    var centerX: Int = 2
    var centerZ: Int = 2
    private(set) var slideCount: Int = 0

    /// Hystérésis 6 m : la grille ne glisse que quand le joueur
    /// dépasse le bord du chunk central de plus de 6 m, jamais
    /// d'oscillation sur une frontière.
    mutating func update(player: SIMD3<Float>) -> Bool {
        var moved = false
        // Boucle de rattrapage : après téléportation ou entrée
        // open world loin du centre initial, la fenêtre rejoint
        // le joueur dans le même appel au lieu d'un chunk par
        // frame (destruction refusée hors fenêtre entre-temps).
        // En déplacement normal, l'hystérésis 6 m borne le
        // glissement à un chunk comme avant.
        while true {
            let cx = Float(centerX) * Self.chunkMeters
            let cz = Float(centerZ) * Self.chunkMeters
            var stepped = false
            if player.x < cx - 6 && centerX > 0 {
                centerX -= 1; stepped = true
            } else if player.x > cx + Self.chunkMeters + 6
                        && centerX < World.width / 320 - 1 {
                centerX += 1; stepped = true
            }
            if player.z < cz - 6 && centerZ > 0 {
                centerZ -= 1; stepped = true
            } else if player.z > cz + Self.chunkMeters + 6
                        && centerZ < World.depth / 320 - 1 {
                centerZ += 1; stepped = true
            }
            if !stepped { break }
            moved = true
        }
        if moved { slideCount += 1 }
        return moved
    }

    /// Recentrage direct après téléport/respawn : la fenêtre ne
    /// glisse pas d'un chunk par appel depuis l'autre bout de la
    /// map, elle se place sur le joueur immédiatement.
    mutating func recenter(player: SIMD3<Float>) {
        centerX = min(World.width / 320 - 1,
                      max(0, Int(player.x / Self.chunkMeters)))
        centerZ = min(World.depth / 320 - 1,
                      max(0, Int(player.z / Self.chunkMeters)))
    }
    /// Rectangle actif 3×3 (96×96 m), borné à l'emprise.
    var activeRect: (minX: Float, maxX: Float, minZ: Float, maxZ: Float) {
        (max(0, Float(centerX - 1) * Self.chunkMeters),
         min(Float(World.width) / 10,
             Float(centerX + 2) * Self.chunkMeters),
         max(0, Float(centerZ - 1) * Self.chunkMeters),
         min(Float(World.depth) / 10,
             Float(centerZ + 2) * Self.chunkMeters))
    }
    /// Anneau résident 5×5 (160×160 m) dans 1920×1536.
    var ringRect: (minX: Float, maxX: Float, minZ: Float, maxZ: Float) {
        (max(0, Float(centerX - 2) * Self.chunkMeters),
         min(Float(World.width) / 10,
             Float(centerX + 3) * Self.chunkMeters),
         max(0, Float(centerZ - 2) * Self.chunkMeters),
         min(Float(World.depth) / 10,
             Float(centerZ + 3) * Self.chunkMeters))
    }
    func isActive(_ p: SIMD3<Float>) -> Bool {
        let r = activeRect
        return p.x >= r.minX && p.x <= r.maxX
            && p.z >= r.minZ && p.z <= r.maxZ
    }
    func isInRing(_ p: SIMD3<Float>) -> Bool {
        let r = ringRect
        return p.x >= r.minX && p.x <= r.maxX
            && p.z >= r.minZ && p.z <= r.maxZ
    }
    var label: String {
        "CHUNK \(centerX),\(centerZ) · ACTIF 3×3 · ANNEAU 5×5"
    }
}

extension World {
    private var g: Int { World.groundY }

    /// Base commune des maps campagne : tout est vidé, sol
    /// sentinelle, mer au sud, aucun objet hérité.
    func beginCampaignMap(surface: UInt8 = Mat.grass,
                          generation: String = "campagne") {
        loot = []; cameras = []; alarmPanels = []; doors = []
        propaneTanks = []; vehicles = []
        resetSparseWorld()
        prepareForPlay()
        resetRNG()
        installGroundSentinels(surface: surface)
        // Île des maps spéciales au nord-ouest de la grande
        // emprise : plage puis océan sentinelle partout au-delà,
        // zéro brique allouée pour l'horizon.
        setSurfaceRect(0, 1599, 1040, 1119, Mat.sand)
        setSurfaceRect(0, World.width - 1, 1120, World.depth - 1, Mat.water)
        setSurfaceRect(1600, World.width - 1, 0, 1119, Mat.water)
        beginGeneration(generation)
    }

    func marker(_ id: String, _ x: Float, _ y: Float, _ z: Float) {
        // Coordonnées monde dès l'enregistrement (offset du
        // quartier appliqué une seule fois, comme les voxels).
        campaignMarkers[id] = offsetPoint(SIMD3(x, y, z))
        if id == "pc" || id == "dealer" || id == "armurier"
            || id.hasPrefix("property-") || id.contains("spawn") {
            registerProtectedRect(MapRect(
                minX: x - 5, maxX: x + 5,
                minZ: z - 5, maxZ: z + 5), kind: id)
        }
    }

    func road(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
              _ m: UInt8 = Mat.asphalt) {
        registerRoadRect(MapRect(
            minX: Float(min(x0, x1)) / 10,
            maxX: Float(max(x0, x1) + 1) / 10,
            minZ: Float(min(z0, z1)) / 10,
            maxZ: Float(max(z0, z1) + 1) / 10))
        setSurfaceRect(x0, x1, z0, z1, m)
    }

    /// Bâtiment architecture d'abord : réservation, coque
    /// 2 voxels, dalles, porte/fenêtres, escalier si étage,
    /// validation, puis seulement l'appelant pose l'intérieur.
    func building(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                  height: Int, wall: UInt8, roof: UInt8,
                  doorX: Int? = nil, windows: Bool = true,
                  name: String? = nil) {
        let y0 = g + 1, y1 = g + height
        let dx = doorX ?? (x0 + x1) / 2
        let label = name ?? "Bâtiment \(x0 / 10),\(z0 / 10)"
        declareBuildingArchitecture(
            name: label,
            footprint: MapRect(minX: Float(x0) / 10,
                               maxX: Float(x1 + 1) / 10,
                               minZ: Float(z0) / 10,
                               maxZ: Float(z1 + 1) / 10),
            door: SIMD3(Float(dx) / 10, World.groundMeters,
                        Float(z1 + 8) / 10),
            floors: height >= 56 && x1 - x0 >= 100 && z1 - z0 >= 130 ? 2 : 1)
        setSurfaceRect(x0, x1, z0, z1, Mat.concrete)
        perimeterWalls(x0, x1, z0, z1, y0, y1, wall)
        perimeterWalls(x0 + 1, x1 - 1, z0 + 1, z1 - 1,
                       y0, y1, wall)
        // Porte sud 1,2×2,2 m à travers les deux épaisseurs.
        fill(dx - 6, dx + 5, y0, g + 22, z1 - 1, z1, Mat.air)
        if windows && height >= 34 {
            var wx = x0 + 18
            while wx < x1 - 18 {
                if abs(wx + 7 - dx) > 18 {
                    windowZ(wx, wx + 14, g + 14, g + 26,
                            z1 - 1, z1)
                    windowZ(wx, wx + 14, g + 14, g + 26,
                            z0, z0 + 1)
                }
                wx += 36
            }
            var wz = z0 + 18
            while wz < z1 - 18 {
                windowX(wz, wz + 14, g + 14, g + 26, x0, x0 + 1)
                windowX(wz, wz + 14, g + 14, g + 26, x1 - 1, x1)
                wz += 36
            }
        }
        // Étage réel quand la hauteur le permet : dalle, trémie
        // et escalier droit le long du mur ouest, palier libre.
        if height >= 56 && x1 - x0 >= 100 && z1 - z0 >= 130 {
            let slabY = g + 31
            fill(x0 + 2, x1 - 2, slabY, slabY,
                 z0 + 2, z1 - 2, Mat.wood)
            let sx0 = x0 + 8, sx1 = x0 + 25
            let sz0 = z0 + 18, sz1 = min(z1 - 24, z0 + 98)
            fill(sx0, sx1, slabY, slabY, sz0, sz1, Mat.air)
            // Phase 2 : volée et garde-corps différés après
            // les murs, trémie déjà percée en phase 1.
            queueStairWork { [weak self] in
                guard let self = self else { return }
                let steps = 16
                for i in 0..<steps {
                let za = sz0 + (sz1 - sz0) * i / steps
                let zb = sz0 + (sz1 - sz0) * (i + 1) / steps - 1
                let top = min(slabY, g + 2 + (slabY - g - 1) * (i + 1) / steps)
                fill(sx0, sx1, g + 1, top, za, zb, Mat.woodDark)
            }
            // Garde-corps côté vide de la trémie.
            fill(sx1 + 1, sx1 + 2, slabY + 1, slabY + 9,
                 sz0, sz1 - 12, Mat.metal)
            declareStairArchitecture(
                name: "\(label) escalier",
                start: SIMD3(Float(sx0 + 8) / 10,
                             World.groundMeters,
                             Float(sz0 - 8) / 10),
                end: SIMD3(Float(sx0 + 8) / 10,
                           Float(slabY + 1) / 10,
                           Float(sz1 + 8) / 10),
                widthMeters: 1.8)
            }
        }
        fill(x0 - 2, x1 + 2, y1 + 1, y1 + 2, z0 - 2, z1 + 2, roof)
        perimeterWalls(x0 - 2, x1 + 2, z0 - 2, z1 + 2,
                       y1 + 3, y1 + 6, Mat.concrete)
    }

    func fence(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
               gateX: (Int, Int)? = nil, gateZ: (Int, Int)? = nil) {
        perimeterWalls(x0, x1, z0, z1, g + 1, g + 9, Mat.hedge)
        // Portail d'un seul côté : sud pour gateX, est pour
        // gateZ. Plus de trou de sécurité opposé.
        if let gate = gateX {
            fill(gate.0, gate.1, g + 1, g + 9, z1, z1, Mat.air)
            registerProtectedRect(MapRect(
                minX: Float(gate.0) / 10 - 2,
                maxX: Float(gate.1) / 10 + 2,
                minZ: Float(z1) / 10 - 2,
                maxZ: Float(z1) / 10 + 7), kind: "portail")
        }
        if let gate = gateZ {
            fill(x1, x1, g + 1, g + 9, gate.0, gate.1, Mat.air)
            registerProtectedRect(MapRect(
                minX: Float(x1) / 10 - 2,
                maxX: Float(x1) / 10 + 7,
                minZ: Float(gate.0) / 10 - 2,
                maxZ: Float(gate.1) / 10 + 2), kind: "portail")
        }
    }

    func container(_ x: Int, _ z: Int, alongX: Bool, color: UInt8) {
        let l = 60, w = 24, h = 26
        if alongX {
            fill(x, x + l, g + 1, g + h, z, z + w, color)
            fill(x, x + l, g + h + 1, g + h + 1, z, z + w, Mat.metal)
            for i in stride(from: x + 6, to: x + l, by: 12) {
                fill(i, i + 1, g + 2, g + h - 1, z, z, Mat.metal)
                fill(i, i + 1, g + 2, g + h - 1, z + w, z + w, Mat.metal)
            }
        } else {
            fill(x, x + w, g + 1, g + h, z, z + l, color)
            fill(x, x + w, g + h + 1, g + h + 1, z, z + l, Mat.metal)
        }
    }

    func crane(_ x: Int, _ z: Int) {
        fill(x, x + 8, g + 1, g + 90, z, z + 8, Mat.yellow)
        fill(x - 60, x + 70, g + 88, g + 94, z + 2, z + 6, Mat.yellow)
        fill(x + 62, x + 64, g + 40, g + 88, z + 3, z + 5, Mat.metal)
        fill(x + 52, x + 74, g + 30, g + 39, z - 4, z + 12, Mat.red)
        fill(x - 64, x - 52, g + 78, g + 92, z, z + 8, Mat.concrete)
    }

    func tower(_ x: Int, _ z: Int, height: Int, material: UInt8) {
        for i in 0..<height {
            let inset = i * 6 / max(1, height)
            fill(x + inset, x + inset + 2, g + 1 + i, g + 1 + i,
                 z + inset, z + inset + 2, material)
            fill(x + 30 - inset, x + 32 - inset, g + 1 + i, g + 1 + i,
                 z + inset, z + inset + 2, material)
            fill(x + inset, x + inset + 2, g + 1 + i, g + 1 + i,
                 z + 30 - inset, z + 32 - inset, material)
            fill(x + 30 - inset, x + 32 - inset, g + 1 + i, g + 1 + i,
                 z + 30 - inset, z + 32 - inset, material)
            if i % 14 == 0 {
                perimeterWalls(x + inset, x + 32 - inset,
                               z + inset, z + 32 - inset,
                               g + 1 + i, g + 2 + i, material)
            }
        }
        fill(x + 13, x + 19, g + height, g + height + 18,
             z + 13, z + 19, Mat.metal)
        fill(x + 15, x + 17, g + height + 19, g + height + 24,
             z + 15, z + 17, Mat.red)
    }

    func landmark(_ x: Float, _ z: Float, _ w: Float, _ h: Float,
                  _ d: Float, _ color: SIMD4<Float>) {
        campaignLandmarks.append(
            (center: offsetPoint(
                SIMD3(x, World.groundMeters + h / 2, z)),
             size: SIMD3(w, h, d), color: color))
    }

    /// y = ancien centre ; le coffret secret est posé sur son
    /// support (sol 3,3 ou sous-sol 0,9), jamais flottant.
    func secretLoot(_ index: Int, _ x: Float, _ y: Float, _ z: Float) {
        let centerY = y < 2 ? 1.26 : y - 0.64
        queueLoot(LootItem(
            pos: SIMD3(x, centerY, z),
            name: "Secret Cap-Saphir \(index)",
            value: 300 + index * 25, kind: .secret, yaw: 0))
    }

    // MARK: - Hub Hangar Côtier

    /// QG permanent. `encircled` = variante Contrat 05 (barrages,
    /// gyrophares, fourgons). Trophées affichés sur le mur nord.
    func buildHangarCotier(trophies: [String], encircled: Bool = false) {
        beginCampaignMap(generation: "hangar")
        road(0, 1599, 760, 820)                    // route côtière
        road(430, 510, 300, 820)                   // accès hangar
        setSurfaceRect(240, 760, 260, 760, Mat.pavement)
        fence(220, 780, 240, 760, gateX: (440, 500))
        // Hangar principal 36×26 m, grande porte sud ouverte.
        building(300, 660, 300, 560, height: 52,
                 wall: Mat.metal, roof: Mat.roof, doorX: 480)
        fill(420, 540, g + 1, g + 40, 560, 560, Mat.air)
        fill(420, 540, g + 41, g + 44, 558, 562, Mat.metal)
        // Établi, casiers, pneus, établi Milo.
        table(330, 430, 330, 360, g + 1, g + 10, Mat.wood)
        wardrobeZ(330, 470, g + 1, 312, 8, 24)
        tireStack(600, 330, g + 1, 4)
        tireStack(620, 330, g + 1, 3)
        crate(590, g + 1, 470, 12)
        crate(606, g + 1, 470, 12)
        crate(598, g + 13, 470, 12)
        // Bureau + vieux PC allumé en permanence (écran émissif
        // rendu en boîte par le contrôleur via marqueur pc).
        table(350, 410, 430, 460, g + 1, g + 9, Mat.woodDark)
        fill(372, 390, g + 10, g + 22, 438, 440, Mat.black)
        fill(374, 388, g + 12, g + 20, 441, 441, Mat.blue)
        chair(374, 466, g + 1, 0, Mat.fabric)
        marker("pc", 38.0, 4.2, 45.0)
        marker("etabli", 38.0, 4.2, 34.5)
        // Mur des trophées : une plaque dorée par contrat terminé.
        for (i, _) in trophies.prefix(8).enumerated() {
            let tx = 330 + i * 36
            fill(tx, tx + 22, g + 26, g + 40, 302, 303, Mat.gold)
            fill(tx + 4, tx + 18, g + 30, g + 36, 304, 304, Mat.woodDark)
        }
        if trophies.isEmpty {
            fill(330, 352, g + 26, g + 40, 302, 303, Mat.woodDark)
        }
        // Garage personnel est + van de Sacha.
        building(680, 780, 340, 540, height: 40,
                 wall: Mat.brick, roof: Mat.roof, doorX: 730)
        fill(700, 760, g + 1, g + 34, 540, 540, Mat.air)
        car(730, 460, g + 1, alongX: false, length: 53, width: 21,
            color: Mat.white, van: true, frontNorth: false,
            name: "Van de Sacha")
        car(520, 650, g + 1, alongX: true, length: 47, width: 17,
            color: Mat.blue, name: "Break du hangar")
        // Ponton mer + bateau prop.
        fill(460, 500, g - 2, g + 2, 900, 1160, Mat.wood)
        for pz in stride(from: 920, to: 1160, by: 40) {
            fill(456, 458, g - 8, g + 6, pz, pz + 2, Mat.woodDark)
            fill(502, 504, g - 8, g + 6, pz, pz + 2, Mat.woodDark)
        }
        fill(520, 590, g - 4, g + 6, 1040, 1120, Mat.white)
        fill(535, 575, g + 7, g + 20, 1060, 1090, Mat.glass)
        fill(535, 575, g + 21, g + 23, 1060, 1090, Mat.roof)
        marker("ponton", 48.0, 3.6, 112.0)
        marker("disque", 38.0, 4.4, 45.0)
        queueLoot(LootItem(pos: SIMD3(38, 4.4, 45),
                             name: "Disque dur chiffré", value: 0,
                             kind: .drive, yaw: 0))
        secretLoot(1, 64, 4.4, 32)
        for (tx, tz) in [(260, 300), (720, 280), (260, 700), (720, 700)] {
            tree(tx, tz)
        }
        lampPost(440, 700, g + 1)
        lampPost(520, 700, g + 1)
        if encircled {
            // Barrages béton sur la route, fourgons, gyrophares.
            for bx in [300, 560, 640] {
                fill(bx, bx + 70, g + 1, g + 14, 780, 792, Mat.concrete)
                fill(bx + 8, bx + 62, g + 15, g + 17, 782, 790, Mat.red)
            }
            fill(440, 500, g + 1, g + 14, 740, 752, Mat.concrete)
            car(380, 800, g + 1, alongX: true, length: 53, width: 21,
                color: Mat.blue, van: true, name: "Barrage Delorme")
            car(620, 800, g + 1, alongX: true, length: 53, width: 21,
                color: Mat.blue, van: true, name: "Barrage Delorme")
            for (gx, gz) in [(335, 786), (595, 786), (675, 786)] {
                fill(gx, gx + 4, g + 18, g + 24, gz, gz + 4, Mat.blue)
                fill(gx + 8, gx + 12, g + 18, g + 24, gz, gz + 4, Mat.red)
            }
            cameras = [
                CameraUnit(pos: SIMD3(48, 7.5, 57), baseYaw: Float.pi, phase: 0),
                CameraUnit(pos: SIMD3(30, 7.0, 76), baseYaw: 1.57, phase: 1.4),
                CameraUnit(pos: SIMD3(66, 7.0, 76), baseYaw: -1.57, phase: 2.8)
            ]
            marker("barrage", 47.0, 3.3, 74.6)
            setEscapeCenter(SIMD3(48, 3.6, 112))
        } else {
            setEscapeCenter(SIMD3(48, 3.6, 112))
        }
        setSpawn(SIMD3(42, World.groundMeters, 48))
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        finishGeneration()
        _ = compactAllocatedBricks()
        markAllDirty()
    }

    // MARK: - Contrats Partie 1

    func buildContract01() {
        beginCampaignMap(generation: "contrat-01")
        road(0, 1599, 700, 760)
        road(760, 820, 460, 760)
        setSurfaceRect(520, 860, 420, 700, Mat.sand)
        fence(500, 880, 400, 700, gateX: (770, 810))
        // Cabane condamnée en bois, toit fragile.
        building(600, 760, 480, 640, height: 34,
                 wall: Mat.wood, roof: Mat.woodDark, doorX: 680)
        fill(640, 720, g + 1, g + 20, 640, 640, Mat.woodDark)
        // Coffre rouillé métal/or au centre.
        fill(668, 692, g + 1, g + 12, 548, 568, Mat.metal)
        fill(668, 692, g + 13, g + 15, 548, 568, Mat.gold)
        marker("coffre", 68.0, 4.2, 55.8)
        marker("cabane", 68.0, 4.2, 64.0)
        queueLoot(LootItem(pos: SIMD3(68, 5.05, 55.8),
                             name: "Indice Zénith BTP", value: 500,
                             kind: .evidence, yaw: 0))
        crate(560, g + 1, 500, 12)
        crate(800, g + 1, 520, 12)
        propaneTanks = [SIMD3(62, 4.2, 62)]
        fill(614, 626, g + 1, g + 12, 614, 626, Mat.red)
        car(790, 660, g + 1, alongX: false, length: 53, width: 21,
            color: Mat.white, van: true, name: "Van de fuite")
        for (tx, tz) in [(540, 440), (840, 440), (540, 660), (300, 500)] {
            tree(tx, tz)
        }
        secretLoot(2, 52, 4.4, 42)
        setSpawn(SIMD3(79, World.groundMeters, 68))
        setEscapeCenter(SIMD3(79, 3.3, 73))
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        finishGeneration()
        _ = compactAllocatedBricks()
        markAllDirty()
    }

    func buildContract02() {
        beginCampaignMap(generation: "contrat-02")
        road(0, 1599, 760, 820)
        setSurfaceRect(380, 980, 280, 760, Mat.pavement)
        fence(360, 1000, 260, 760, gateX: (640, 720))
        building(480, 900, 340, 680, height: 56,
                 wall: Mat.brick, roof: Mat.metal, doorX: 690)
        fill(640, 740, g + 1, g + 40, 680, 680, Mat.air)
        // Rayonnages et caisses.
        for sx in [540, 620, 760, 840] {
            fill(sx, sx + 8, g + 1, g + 42, 400, 620, Mat.metal)
            for level in stride(from: g + 12, to: g + 42, by: 12) {
                fill(sx - 14, sx + 22, level, level + 2, 400, 620, Mat.wood)
            }
        }
        crate(580, g + 1, 460, 14)
        crate(800, g + 1, 560, 14)
        queueLoot(LootItem(pos: SIMD3(58.7, 5.1, 46.7),
                             name: "Caisse du dépôt 1", value: 900,
                             kind: .crate, yaw: 0.4))
        queueLoot(LootItem(pos: SIMD3(80.7, 5.1, 56.7),
                             name: "Caisse du dépôt 2", value: 900,
                             kind: .crate, yaw: -0.3))
        alarmPanelZ(686, g + 12, 679)
        alarmPanels = [AlarmPanel(pos: SIMD3(68.7, 5.0, 67.9), yaw: Float.pi)]
        marker("alarme", 68.7, 5.0, 67.9)
        cameras = [
            CameraUnit(pos: SIMD3(50, 7.5, 36), baseYaw: Float.pi, phase: 0),
            CameraUnit(pos: SIMD3(88, 7.5, 36), baseYaw: Float.pi, phase: 1.7),
            CameraUnit(pos: SIMD3(69, 7.5, 66), baseYaw: 0, phase: 3.1)
        ]
        container(420, 700, alongX: true, color: Mat.blue)
        container(820, 700, alongX: true, color: Mat.red)
        car(680, 730, g + 1, alongX: false, length: 53, width: 21,
            color: Mat.white, van: true, name: "Van de Milo")
        propaneTanks = [SIMD3(86, 4.2, 40)]
        fill(854, 866, g + 1, g + 12, 394, 406, Mat.red)
        secretLoot(3, 40, 4.4, 30)
        setSpawn(SIMD3(68, World.groundMeters, 74))
        setEscapeCenter(SIMD3(68, 3.3, 79))
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        finishGeneration()
        _ = compactAllocatedBricks()
        markAllDirty()
    }

    func buildContract04() {
        beginCampaignMap(generation: "contrat-04")
        road(0, 1599, 700, 770)
        road(700, 780, 240, 770)
        setSurfaceRect(520, 980, 220, 700, Mat.pavement)
        fence(500, 1000, 200, 700, gateX: (710, 770))
        // Relais Zénith : tour métal + antenne + local technique.
        tower(700, 280, height: 110, material: Mat.metal)
        marker("relais", 71.6, 5.0, 29.6)
        building(820, 960, 300, 460, height: 40,
                 wall: Mat.concrete, roof: Mat.roof, doorX: 890)
        // Cargaison truquée : camion, caisses, bonbonnes.
        car(740, 560, g + 1, alongX: false, length: 53, width: 21,
            color: Mat.yellow, van: true, name: "Camion Zénith")
        crate(820, g + 1, 540, 14)
        crate(840, g + 1, 540, 14)
        crate(830, g + 15, 540, 14)
        // Devant les caisses, pas encastrée dans la pile.
        queueLoot(LootItem(pos: SIMD3(83.7, 3.65, 56.4),
                             name: "Preuve de cargaison", value: 800,
                             kind: .evidence, yaw: 0))
        marker("cargaison", 83.7, 3.65, 56.4)
        propaneTanks = [SIMD3(82, 4.2, 58), SIMD3(85, 4.2, 58),
                        SIMD3(83.5, 4.2, 60)]
        for (px, pz) in [(814, 574), (844, 574), (829, 594)] {
            fill(px, px + 12, g + 1, g + 12, pz, pz + 12, Mat.red)
        }
        cameras = [
            CameraUnit(pos: SIMD3(74, 8.0, 70), baseYaw: 0, phase: 0),
            CameraUnit(pos: SIMD3(95, 7.0, 32), baseYaw: Float.pi, phase: 2.0),
            CameraUnit(pos: SIMD3(53, 7.0, 24), baseYaw: 1.57, phase: 4.0)
        ]
        alarmPanelZ(886, g + 12, 459)
        alarmPanels = [AlarmPanel(pos: SIMD3(88.7, 5.0, 45.9), yaw: Float.pi)]
        car(740, 660, g + 1, alongX: false, length: 47, width: 17,
            color: Mat.blue, name: "Break de fuite")
        secretLoot(4, 52, 4.4, 22)
        setSpawn(SIMD3(74, World.groundMeters, 68))
        setEscapeCenter(SIMD3(74, 3.3, 73.5))
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        finishGeneration()
        _ = compactAllocatedBricks()
        markAllDirty()
    }

    /// Contrat 03 : la Villa Côtière existante + disque dur dans la
    /// chambre forte (sous-sol, près du lingot) + marqueurs campagne.
    func buildContract03Villa() {
        buildVilla(variant: 2)
        // Devant la face ouest du bloc métallique de la chambre
        // forte (x 90–94,1), visible et ramassable, pas dedans.
        queueLoot(LootItem(pos: SIMD3(88.8, 1.2, 58),
                             name: "Disque dur chiffré", value: 0,
                             kind: .drive, yaw: -Float.pi / 2))
        marker("disque", 88.8, 1.2, 58)
        marker("bibliotheque", 74, 4.1, 49.4)
        secretLoot(5, 70, 1.4, 58)
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        finishGeneration()
        _ = compactAllocatedBricks()
        markAllDirty()
    }

    // MARK: - Open world Cap-Saphir

    /// Ville complète 1920×1536 : plan littéral de l'image
    /// de référence ×1,5, quartiers historiques relocalisés
    /// générés au chargement (spawn instantané), quartiers
    /// lointains streamés chunk par chunk à l'approche.
    /// Monde unifié : le QG (hub) est un lieu de cette même
    /// map, pas une île séparée. `hqID` place spawn, PC et
    /// trophées à la propriété active ; sans lui, spawn
    /// historique de l'open world.
    func buildCapSaphirOpenWorld(trophies: [String],
                                 hqID: String? = nil) {
        beginGeneration("cap-saphir")
        // Map littérale (image ×1,5) : chaque quartier historique
        // est construit en coordonnées locales puis translaté à
        // sa place du plan — villa île centre baie, docks
        // sud-ouest, ateliers/casse sud, centre-ville est.
        withBuildOffset(dxMeters: World.LiteralLayout.villaOffset.x,
                        dzMeters: World.LiteralLayout.villaOffset.z) {
            buildVilla(variant: 0)
            estateOffsetMeters = World.LiteralLayout.villaOffset
        }
        withBuildOffset(dxMeters: World.LiteralLayout.docksOffset.x,
                        dzMeters: World.LiteralLayout.docksOffset.z) {
            // --- Docks de l'Anse (sud-ouest, par-dessus plage ouest) ---
            road(0, 620, 860, 920)
            setSurfaceRect(40, 620, 820, 1030, Mat.pavement)
            container(80, 880, alongX: true, color: Mat.blue)
            container(80, 920, alongX: true, color: Mat.red)
            container(200, 880, alongX: false, color: Mat.yellow)
            container(300, 900, alongX: true, color: Mat.metal)
            container(440, 880, alongX: true, color: Mat.blue)
            crane(240, 960)
            crane(500, 960)
            building(80, 300, 940, 1020, height: 44,
                     wall: Mat.brick, roof: Mat.metal, doorX: 190)
            // Péniche-planque de Nora.
            fill(120, 300, g - 4, g + 4, 1060, 1110, Mat.woodDark)
            fill(160, 260, g + 5, g + 22, 1070, 1100, Mat.wood)
            fill(170, 250, g + 23, g + 25, 1072, 1098, Mat.roof)
            marker("peniche", 28, 3.3, 104)
            registerBoat(cx: 360, cz: 1080, baseY: 27,
                         yaw: -Float.pi / 2, color: Mat.red,
                         name: "Bateau des Docks")
            marker("milo", 18, 3.3, 92)
            fill(164, 196, g + 1, g + 18, 904, 924, Mat.metal)
            // À l'ouest du bloc métallique (x 16,4–19,6, z 90,4–92,4),
            // pas encastrée dedans.
            queueLoot(LootItem(pos: SIMD3(15.6, 3.65, 91.4),
                                 name: "Clé des docks", value: 400,
                                 kind: .key, yaw: -Float.pi / 2))
            // Dépôt carburant.
            for (fx, fz) in [(420, 960), (470, 960), (445, 1000)] {
                fill(fx, fx + 34, g + 1, g + 30, fz, fz + 34, Mat.white)
                fill(fx, fx + 34, g + 31, g + 33, fz, fz + 34, Mat.red)
            }
            registerPropane(SIMD3(44, 4.2, 98))
            _ = compactAllocatedBricks()
        }
        withBuildOffset(dxMeters: World.LiteralLayout.ateliersOffset.x,
                        dzMeters: World.LiteralLayout.ateliersOffset.z) {
            // --- Zone des Ateliers et casse auto (sud, plan littéral) ---
            road(1020, 1080, 0, 1279)
            road(1020, 1599, 560, 620)
            setSurfaceRect(1080, 1590, 60, 560, Mat.pavement)
            building(1120, 1360, 100, 300, height: 48,
                     wall: Mat.concrete, roof: Mat.metal, doorX: 1240)
            building(1400, 1560, 120, 320, height: 40,
                     wall: Mat.brick, roof: Mat.roof, doorX: 1480)
            // Casse auto : carcasses empilées.
            for (cx, cz, color) in [(1160, 380, Mat.red), (1220, 380, Mat.blue),
                                    (1280, 380, Mat.yellow), (1190, 430, Mat.metal)] {
                car(cx, cz, g + 1, alongX: true, length: 45, width: 18,
                    color: color, wheels: false, name: "Carcasse")
            }
            // Usine béton + silos.
            for sx in [1420, 1480, 1540] {
                fill(sx, sx + 36, g + 1, g + 80, 380, 416, Mat.concrete)
                fill(sx, sx + 36, g + 81, g + 84, 380, 416, Mat.metal)
            }
            // Chantier suspendu : échafaudage + grue.
            for ex in stride(from: 1280, to: 1400, by: 30) {
                fill(ex, ex + 3, g + 1, g + 70, 300, 303, Mat.metal)
                fill(ex, ex + 3, g + 1, g + 70, 360, 363, Mat.metal)
            }
            for level in stride(from: g + 18, to: g + 70, by: 18) {
                fill(1280, 1400, level, level + 2, 300, 363, Mat.wood)
            }
            crane(1440, 460)
            marker("echafaudage", 132, 3.3, 34)
            marker("convoi", 124, 3.3, 62)
            car(1240, 620, g + 1, alongX: true, length: 53, width: 21,
                color: Mat.black, van: true, name: "Convoi blindé")
            car(1330, 620, g + 1, alongX: true, length: 53, width: 21,
                color: Mat.black, van: true, name: "Convoi blindé")
            // Piste drift nocturne.
            road(1100, 1560, 640, 700, Mat.asphalt)
            road(1100, 1160, 640, 820, Mat.asphalt)
            road(1100, 1560, 760, 820, Mat.asphalt)
            road(1500, 1560, 640, 820, Mat.asphalt)
            // Serveur comptable Varenne.
            building(1340, 1480, 840, 960, height: 44,
                     wall: Mat.metal, roof: Mat.roof, doorX: 1410)
            queueLoot(LootItem(pos: SIMD3(140, 3.95, 92),
                                 name: "Serveur comptable", value: 2500,
                                 kind: .server, yaw: Float.pi))
            marker("serveur", 140, 3.3, 92)
            _ = compactAllocatedBricks()
        }
        withBuildOffset(dxMeters: World.LiteralLayout.centreOffset.x,
                        dzMeters: World.LiteralLayout.centreOffset.z) {
            // --- Centre-ville & front de mer (est, plan littéral) ---
            road(1020, 1599, 980, 1040)
            setSurfaceRect(1080, 1590, 840, 1030, Mat.pavement)
            // Banque centrale + fondations/égouts ouverts au nord.
            building(1220, 1400, 1000, 1120, height: 64,
                     wall: Mat.marble, roof: Mat.roof, doorX: 1310)
            fill(1260, 1360, g - 20, g - 1, 960, 1000, Mat.air)
            fill(1260, 1360, g - 22, g - 21, 960, 1000, Mat.concrete)
            queueLoot(LootItem(pos: SIMD3(132, 3.75, 108),
                                 name: "Réserve de preuves", value: 4000,
                                 kind: .reserve, yaw: Float.pi))
            marker("banque", 128, 3.3, 104)
            marker("preuves", 132, 3.3, 108)
            // Fosse reliée à la banque : passage nord + escalier
            // de sortie, plus de piège à chute sans retour.
            fill(1290, 1330, g + 1, g + 22, 998, 1001, Mat.air)
            for i in 0..<11 {
                let za = 962 + i * 3
                fill(1294, 1326, 10, 12 + i * 2, za, za + 2,
                     Mat.concrete)
            }
            // Garde-corps de la fosse, volée et passage nord libres.
            fill(1260, 1360, g + 1, g + 9, 958, 960, Mat.metal)
            fill(1258, 1260, g + 1, g + 9, 960, 1000, Mat.metal)
            fill(1360, 1362, g + 1, g + 9, 960, 1000, Mat.metal)
            declareStairArchitecture(
                name: "Banque fosse",
                start: SIMD3(131, 1.3, 96.5),
                end: SIMD3(131, World.groundMeters, 100.5),
                widthMeters: 3.2)
            // Galerie marchande vitrée.
            building(1040, 1200, 1000, 1100, height: 44,
                     wall: Mat.glass, roof: Mat.metal, doorX: 1120)
            marker("galerie", 112, 3.3, 104)
            // Commissariat Delorme.
            building(1420, 1560, 840, 960, height: 52,
                     wall: Mat.wallWhite, roof: Mat.blue, doorX: 1490)
            fill(1420, 1560, g + 40, g + 46, 958, 962, Mat.blue)
            // Tour radio.
            tower(1460, 1000, height: 130, material: Mat.metal)
            marker("radio", 148, 3.3, 104)
            // Hôtel de ville à piliers porteurs destructibles.
            building(1320, 1500, 1140, 1240, height: 56,
                     wall: Mat.marble, roof: Mat.roof, doorX: 1410)
            for px in stride(from: 1340, to: 1490, by: 36) {
                fill(px, px + 10, g + 1, g + 44, 1244, 1254, Mat.marble)
            }
            marker("hotel", 140, 3.3, 116)
            // Immeubles HLOD du centre (silhouettes + volumes réels bas).
            for (bx, bz, h, wall) in [(1100, 860, 90, Mat.brick),
                                      (1180, 860, 120, Mat.concrete),
                                      (1500, 640, 100, Mat.wallWhite),
                                      (1100, 120, 80, Mat.brick)] {
                building(bx, bx + 60, bz, bz + 60, height: h,
                         wall: wall, roof: Mat.roof, doorX: bx + 30)
                landmark(Float(bx + 30) / 10, Float(bz + 30) / 10,
                         6.4, Float(h) / 10, 6.4,
                         SIMD4(0.55, 0.57, 0.60, 1))
            }
            landmark(131, 106, 18, 6.4, 12, SIMD4(0.85, 0.84, 0.80, 1))
            landmark(141, 119, 18, 5.6, 10, SIMD4(0.85, 0.84, 0.80, 1))
            landmark(147.6, 101.6, 3.4, 15, 3.4, SIMD4(0.35, 0.37, 0.40, 1))
            landmark(24, 97.6, 7, 9.4, 1, SIMD4(0.95, 0.75, 0.10, 1))
            // Secrets restants (total campagne : 22 avec hub/contrats).
            let secretSpots: [(Float, Float, Float)] = [
                (12, 4.4, 88), (44, 4.4, 102), (116, 4.4, 20),
                (152, 4.4, 28), (124, 4.4, 44), (148, 4.4, 72),
                (112, 4.4, 108), (149, 4.4, 90), (136, 4.4, 86),
                (60, 4.4, 96), (96, 4.4, 74), (80, 4.8, 48),
                (31, 4.4, 52), (70, 4.4, 58), (15, 4.4, 90),
                (110, 4.4, 94), (56, 4.3, 11)
            ]
            for (i, spot) in secretSpots.enumerated() {
                secretLoot(6 + i, spot.0, spot.1, spot.2)
            }
            // Caméras de ville (alerte étoiles).
            for camera in [
                CameraUnit(pos: SIMD3(124, 8, 62), baseYaw: Float.pi, phase: 0.5),
                CameraUnit(pos: SIMD3(131, 9, 100), baseYaw: Float.pi, phase: 1.9),
                CameraUnit(pos: SIMD3(149, 8, 96), baseYaw: Float.pi, phase: 3.3),
                CameraUnit(pos: SIMD3(28, 7, 88), baseYaw: Float.pi, phase: 4.7)
            ] { registerCamera(camera) }
            car(960, 850, g + 1, alongX: true, length: 53, width: 21,
                color: Mat.black, van: true, name: "Van blindé du CLUB")
        }
        buildCapSaphirExpansion()
        buildStreamLandBase()
        buildReferenceGeography()
        _ = compactAllocatedBricks()
        buildHangarInOpenWorld(trophies: trophies)
        _ = compactAllocatedBricks()
        buildCapCottages()
        // Portes propriétés visitables avant achat, battants
        // posés une fois tous les bâtiments construits.
        buildPropertyDoors()
        marker("villa-hall", 944, 4.1, 751)
        if let hqID {
            installHQInOpenWorld(id: hqID, trophies: trophies)
        } else {
            marker("pc", 944, 4.2, 751)
            setSpawn(SIMD3(872, World.groundMeters, 745))
        }
        setEscapeCenter(SIMD3(958, 4.3, 818))
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        finishGeneration()
        _ = compactAllocatedBricks()
        markAllDirty()
    }

    /// Transition Partie 1 → 2 : corniche au lever du soleil,
    /// skyline low-poly HLOD de Cap-Saphir dans la brume au sud-est.
    func buildCornicheTransition() {
        beginCampaignMap(generation: "corniche")
        road(0, 1599, 560, 640)
        setSurfaceRect(0, 1599, 640, 700, Mat.pavement)
        // Falaise nord, garde-corps sud.
        fill(0, 1599, g + 1, g + 60, 0, 480, Mat.stone)
        fill(0, 1599, g + 61, g + 64, 0, 480, Mat.grass)
        perimeterWalls(0, 1599, 690, 692, g + 1, g + 10, Mat.metal)
        for lx in stride(from: 100, to: 1600, by: 200) {
            lampPost(lx, 660, g + 1)
        }
        car(400, 600, g + 1, alongX: true, length: 53, width: 21,
            color: Mat.white, van: true, name: "Van de Sacha")
        // Skyline HLOD : silhouettes triangulées simulées en boîtes
        // low-poly émissives douces, fenêtres allumées.
        var sx: Float = 95
        var i = 0
        while sx < 158 {
            let h: Float = 8 + Float((i * 37) % 14)
            landmark(sx, 118, 5, h, 5, SIMD4(0.16, 0.20, 0.28, 1))
            landmark(sx, 112, 3.5, h * 0.7, 3.5,
                     SIMD4(0.20, 0.24, 0.32, 1))
            sx += 6.5
            i += 1
        }
        landmark(148, 116, 2, 22, 2, SIMD4(0.30, 0.34, 0.42, 1))
        marker("skyline", 130, 6, 116)
        setSpawn(SIMD3(36, World.groundMeters, 62))
        setEscapeCenter(SIMD3(140, 3.3, 60))
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        finishGeneration()
        _ = compactAllocatedBricks()
        markAllDirty()
    }
}


extension World {
    /// Ancres d'expansion relocalisées sur le plan littéral :
    /// ferme ouest, port des docks, villa sud, concessionnaire
    /// bord sud du centre, armurier aux ateliers, ville est et
    /// port profond au centre-ville, lac ouest, village et
    /// station. Aucune peinture globale : la géographie
    /// (baie, côtes, routes, ponts) appartient au painter
    /// littéral, les bâtiments restent des ancres réelles.
    func buildCapSaphirExpansion() {
        // Ferme de la plaine, ouest
        withBuildOffset(dxMeters: -32, dzMeters: 448) {
            // Ferme de la plaine réelle ; village/port/hameau en HLOD
            // pour tenir le plafond 6000 briques (voir landmarks).
            building(2220, 2400, 1460, 1620, height: 44,
                     wall: Mat.wood, roof: Mat.roof, doorX: 2310)
            fill(2220, 2400, g + 1, g + 30, 1640, 1720, Mat.woodDark)
            marker("ferme", 231, 3.3, 150)
        }
        // Port industriel intégré aux Docks
        withBuildOffset(dxMeters: -64, dzMeters: 1120) {
            // Port industriel de l'est.
            setSurfaceRect(2550, 3150, 1500, 1900, Mat.pavement)
            container(2620, 1580, alongX: true, color: Mat.blue)
            container(2620, 1640, alongX: true, color: Mat.red)
            container(2780, 1580, alongX: false, color: Mat.yellow)
            crane(2920, 1720)
        }
        // Villa du Sud, côte sud
        withBuildOffset(dxMeters: 1024, dzMeters: 1120) {
            // Villa du Sud face à la plage + ponton.
            building(2520, 2760, 2020, 2160, height: 48,
                     wall: Mat.marble, roof: Mat.roof, doorX: 2640)
            setSurfaceRect(2520, 2760, 2160, 2200, Mat.pavement)
            fill(2620, 2660, g - 2, g + 2, 2200, 2420, Mat.wood)
            marker("villa-sud", 264, 3.3, 214)
            registerBoat(cx: 2720, cz: 2320, baseY: 27,
                         yaw: Float.pi, color: Mat.white,
                         name: "Bateau Villa du Sud")
        }
        // Concessionnaire, bord sud du Centre-Ville
        withBuildOffset(dxMeters: 1280, dzMeters: 896) {
            setSurfaceRect(1960, 2240, 1120, 1360, Mat.pavement)
            building(1980, 2200, 1150, 1310, height: 46,
                     wall: Mat.glass, roof: Mat.metal, doorX: 2090,
                     name: "Concessionnaire")
            fill(1980, 2200, g + 38, g + 46, 1308, 1312, Mat.yellow)
            marker("dealer", 209, 3.3, 133)
            marker("dealer-spawn", 209, 3.3, 140)
            car(2020, 1240, g + 1, alongX: true, length: 47, width: 17,
                color: Mat.blue, name: "Concessionnaire — Break",
                drivable: false)
            car(2090, 1240, g + 1, alongX: true, length: 45, width: 18,
                color: Mat.red, name: "Concessionnaire — Sportive",
                drivable: false)
            car(2160, 1240, g + 1, alongX: true, length: 53, width: 21,
                color: Mat.white, van: true,
                name: "Concessionnaire — Van",
                drivable: false)
            // Véhicules d'exposition non conduisibles : flag
            // posé à l'enregistrement, phase 4 comprise.
        }
        // Armurier adjacent aux Ateliers sud
        withBuildOffset(dxMeters: 768, dzMeters: 1344) {
            setSurfaceRect(1600, 1840, 100, 300, Mat.pavement)
            building(1620, 1800, 120, 280, height: 42,
                     wall: Mat.brick, roof: Mat.roof, doorX: 1710,
                     name: "Armurier")
            fill(1620, 1800, g + 34, g + 42, 278, 282, Mat.red)
            table(1650, 1760, 170, 195, g + 1, g + 9, Mat.woodDark)
            crate(1660, g + 1, 230, 12)
            crate(1740, g + 1, 230, 12)
            marker("armurier", 171, 3.3, 30)
        }
        // Ville Est fusionnée au Centre-Ville
        withBuildOffset(dxMeters: 1216, dzMeters: 480) {
            setSurfaceRect(3700, 4380, 600, 1280, Mat.pavement)
            building(3780, 3980, 680, 860, height: 62,
                     wall: Mat.brick, roof: Mat.roof, doorX: 3880)
            building(4080, 4280, 680, 860, height: 84,
                     wall: Mat.concrete, roof: Mat.roof, doorX: 4180)
            building(3780, 3980, 980, 1160, height: 48,
                     wall: Mat.wallWhite, roof: Mat.metal, doorX: 3880)
            building(4080, 4280, 980, 1160, height: 56,
                     wall: Mat.marble, roof: Mat.roof, doorX: 4180)
            marker("ville-est", 403, 3.3, 92)
            car(4030, 920, g + 1, alongX: true, length: 47, width: 17,
                color: Mat.yellow, name: "Break Ville Est")
            queueLoot(LootItem(pos: SIMD3(416, 3.75, 107),
                                 name: "Cache Ville Est", value: 1200,
                                 kind: .crate, yaw: 0))
        }
        // Port profond, front de mer du Centre-Ville
        withBuildOffset(dxMeters: 1216, dzMeters: 640) {
            setSurfaceRect(4820, 6040, 1500, 2150, Mat.pavement)
            container(4920, 1600, alongX: true, color: Mat.blue)
            container(4920, 1680, alongX: true, color: Mat.red)
            container(5200, 1600, alongX: false, color: Mat.yellow)
            container(5600, 1700, alongX: true, color: Mat.metal)
            crane(5400, 1900)
            building(4880, 5120, 1900, 2060, height: 46,
                     wall: Mat.metal, roof: Mat.roof, doorX: 5000)
            marker("port-est", 524, 3.3, 196)
            queueLoot(LootItem(pos: SIMD3(500, 3.75, 198),
                                 name: "Cache du port Est", value: 1800,
                                 kind: .crate, yaw: 0))
        }
        // Lac et forêt, ouest
        withBuildOffset(dxMeters: 32, dzMeters: 416) {
            setSurfaceRect(2520, 3080, 3220, 3720, Mat.water)
            setSurfaceRect(2480, 3120, 3180, 3220, Mat.sand)
            fill(2760, 2800, g - 2, g + 2, 3400, 3560, Mat.wood)
            marker("lac", 278, 3.3, 348)
            for (tx, tz) in [(3400, 2600), (3800, 2750), (4200, 2600),
                             (1200, 2600), (1700, 2800), (900, 3400)] {
                tree(tx, tz)
            }
        }
        // Village Sud, intérieur sud-ouest
        withBuildOffset(dxMeters: 96, dzMeters: 1024) {
            setSurfaceRect(3720, 4380, 3200, 3780, Mat.pavement)
            building(3800, 3980, 3280, 3440, height: 40,
                     wall: Mat.wood, roof: Mat.roof, doorX: 3890)
            building(4080, 4260, 3280, 3440, height: 44,
                     wall: Mat.brick, roof: Mat.roof, doorX: 4170)
            building(3940, 4140, 3560, 3720, height: 38,
                     wall: Mat.wallWhite, roof: Mat.woodDark, doorX: 4040)
            marker("village-sud", 404, 3.3, 350)
            car(4040, 3500, g + 1, alongX: true, length: 45, width: 18,
                color: Mat.red, name: "Sportive Village Sud")
            queueLoot(LootItem(pos: SIMD3(404, 3.75, 364),
                                 name: "Cache Village Sud", value: 1000,
                                 kind: .crate, yaw: 0))
        }
        // Station balnéaire, front de mer est sud
        withBuildOffset(dxMeters: 1216, dzMeters: 608) {
            // --- Station balnéaire Sud-Est (x 500-588, z 390-440) ---
            setSurfaceRect(5020, 5860, 3920, 4380, Mat.pavement)
            building(5100, 5340, 4000, 4180, height: 66,
                     wall: Mat.wallWhite, roof: Mat.roof, doorX: 5220)
            building(5460, 5700, 4000, 4180, height: 52,
                     wall: Mat.glass, roof: Mat.metal, doorX: 5580)
            marker("station-sud", 540, 3.3, 424)
            car(5400, 4260, g + 1, alongX: true, length: 53, width: 21,
                color: Mat.black, van: true, name: "Van Station Sud")
            queueLoot(LootItem(pos: SIMD3(522, 3.75, 409),
                                 name: "Cache Station Sud", value: 2200,
                                 kind: .crate, yaw: 0))
        }
        cameras.append(contentsOf: [
            CameraUnit(pos: SIMD3(1489, 8, 1029), baseYaw: Float.pi,
                       phase: 1.1),
            CameraUnit(pos: SIMD3(939, 8, 1374), baseYaw: Float.pi,
                       phase: 2.2),
            CameraUnit(pos: SIMD3(1619, 9, 572), baseYaw: Float.pi,
                       phase: 3.0),
            CameraUnit(pos: SIMD3(1756, 9, 1032), baseYaw: Float.pi,
                       phase: 4.0)
        ])
        _ = compactAllocatedBricks()
        // Panneaux propriétés : acheter déplace QG + PC.
        marker("property-villa", 941.6, 3.3, 746.3)
        marker("property-maison-amis", 876.6, 3.3, 786.2)
        marker("property-loft-docks", 144.8, 3.3, 1272.2)
        marker("property-atelier-est", 825.8, 3.3, 1248.2)
        marker("property-penthouse-centre", 1600.8, 3.3, 626.2)
        marker("property-ferme-campagne", 196.6, 3.3, 611.0)
        marker("property-villa-sud", 1285.8, 3.3, 1338.2)
        _ = compactAllocatedBricks()
    }

    // MARK: - QG dans le monde unifié

    /// Site réel de chaque propriété dans la map 1920×1536 :
    /// spawn, PC, et translation (en briques de 1,6 m) du delta
    /// de l'ancien hub séparé vers ce site, pour migrer le
    /// ravage sans le perdre. Villa et maison d'amis partagent
    /// déjà les coordonnées du domaine : offset nul.
    static func hqSite(id: String)
        -> (spawn: SIMD3<Float>, pc: SIMD3<Float>,
            legacyBrickOffset: (x: Int, z: Int)) {
        let ground = World.groundMeters
        // Sites du plan littéral ; legacyBrickOffset = ancien
        // offset hub + translation du quartier en briques 1,6 m.
        switch id {
        case "villa":
            return (SIMD3(944, ground, 745), SIMD3(944, 4.2, 751),
                    (540, 440))
        case "maison-amis":
            return (SIMD3(879, ground, 800), SIMD3(879, 4.2, 793),
                    (540, 440))
        case "loft-docks":
            return (SIMD3(148, ground, 1272),
                    SIMD3(146.8, 4.2, 1266.4), (66, 764))
        case "atelier-est":
            return (SIMD3(828, ground, 1250),
                    SIMD3(828.4, 4.2, 1236), (492, 745))
        case "penthouse-centre":
            return (SIMD3(1603, ground, 610),
                    SIMD3(1602.8, 4.2, 618.4), (976, 359))
        case "ferme-campagne":
            return (SIMD3(199, ground, 614),
                    SIMD3(199.6, 4.2, 602.4), (99, 349))
        case "villa-sud":
            return (SIMD3(1288, ground, 1340),
                    SIMD3(1287.6, 4.2, 1328.8), (779, 803))
        case "villa-cap":
            return (SIMD3(1254, ground, 160),
                    SIMD3(1254, 4.2, 140), (758, 60))
        case "villa-cap-lointain":
            return (SIMD3(1734, ground, 192),
                    SIMD3(1734, 4.2, 176), (1058, 80))
        default: // hangar nord-ouest
            return (SIMD3(67.6, ground, 110),
                    SIMD3(63.6, 4.2, 93), (16, 30))
        }
    }

    /// Pose spawn + marqueur PC à la propriété active, bureau
    /// PC et trophées dans le bâtiment existant du site.
    func installHQInOpenWorld(id: String, trophies: [String]) {
        let site = World.hqSite(id: id)
        marker("pc", site.pc.x, site.pc.y, site.pc.z)
        setSpawn(site.spawn)
        // Villa, maison d'amis, hangar et cottages des caps ont
        // déjà leur bureau ; les autres sites reçoivent le PC
        // dans leur bâtiment réel (docks, atelier, banque…).
        guard !["villa", "maison-amis", "hangar", "villa-cap",
                "villa-cap-lointain"].contains(id) else { return }
        let px = Int(site.pc.x * 10), pz = Int(site.pc.z * 10)
        table(px - 30, px + 30, pz - 14, pz + 14,
              g + 1, g + 9, Mat.woodDark)
        fill(px - 9, px + 9, g + 10, g + 22, pz - 8, pz - 6,
             Mat.black)
        fill(px - 7, px + 7, g + 12, g + 20, pz - 5, pz - 5,
             Mat.blue)
        chair(px - 2, pz + 20, g + 1, 0, Mat.fabric)
        for (i, _) in trophies.prefix(8).enumerated() {
            let tx = px - 56 + i * 15
            fill(tx, tx + 11, g + 26, g + 38, pz - 15, pz - 14,
                 Mat.gold)
        }
    }

    /// Géographie littérale de l'image carte du monde,
    /// échelle ×1,5 sur 1920x1536 : villa en île au centre
    /// de sa baie, hangar nord-ouest, cap du phare au nord,
    /// docks sud-ouest, ateliers/casse au sud, circuit
    /// sud-est, centre-ville à l'est, caps avec pontons,
    /// forêts et plages en sentinelles bon marché.
    func buildReferenceGeography() {
        // Baie centrale : eau autour de l'île, plages en liseré,
        // île villa au centre comme le plan. Les rects d'eau
        // sont la source unique StreamWorld.coastWaterRects,
        // partagée shader analytique et mini-map.
        for bay in StreamWorld.coastWaterRects {
            setSurfaceRect(Int(bay.minX * 10), Int(bay.maxX * 10) - 1,
                           Int(bay.minZ * 10), Int(bay.maxZ * 10) - 1,
                           Mat.water)
        }
        for island in StreamWorld.coastIslandRects {
            setSurfaceRect(Int(island.minX * 10),
                           Int(island.maxX * 10) - 1,
                           Int(island.minZ * 10),
                           Int(island.maxZ * 10) - 1, Mat.sand)
        }
        // Intérieur de l'île hors domaine : pelouse et chemins,
        // sans repeindre les surfaces du domaine translaté.
        setSurfaceRect(8320, 10879, 6720, 7039, Mat.grass)
        setSurfaceRect(8320, 8639, 7040, 8319, Mat.grass)
        setSurfaceRect(10240, 10879, 7040, 8319, Mat.grass)
        setSurfaceRect(8320, 10879, 8320, 8639, Mat.grass)
        // Pont est de la villa, pont ouest, Pont sud de la villa :
        // tabliers + piles, routes
        // enregistrées pour police et barrages.
        road(3840, 8639, 7360, 7519)
        road(10240, 14079, 7360, 7519)
        road(9440, 9599, 8320, 12159)
        // Pont exutoire baie : route anneau par-dessus le
        // chenal ouest, bateaux passent dessous (eau profonde).
        road(3840, 4159, 6400, 6719)
        fill(3840, 4159, g, g, 6400, 6719, Mat.concrete)
        fill(6080, 8319, g, g, 7360, 7519, Mat.concrete)
        fill(10880, 13119, g, g, 7360, 7519, Mat.concrete)
        fill(9440, 9599, g, g, 8640, 11199, Mat.concrete)
        for px in stride(from: 6400, to: 12800, by: 640) {
            fill(px, px + 39, g - 18, g - 1, 7420, 7459,
                 Mat.concrete)
        }
        for pz in stride(from: 8960, to: 10880, by: 640) {
            fill(9500, 9539, g - 18, g - 1, pz, pz + 39,
                 Mat.concrete)
        }
        // Circuit de course sud-est du plan : anneau routier,
        // intérieur sable, stands, sportive conduisible.
        road(14400, 18239, 11520, 11679)
        road(14400, 18239, 14240, 14399)
        road(14400, 14559, 11520, 14399)
        road(18080, 18239, 11520, 14399)
        road(15680, 16959, 12800, 12959)
        setSurfaceRect(14720, 17919, 11840, 12639, Mat.sand)
        setSurfaceRect(14720, 17919, 13120, 14079, Mat.sand)
        building(15840, 16080, 13600, 13760, height: 40,
                 wall: Mat.wallWhite, roof: Mat.red, doorX: 15960,
                 name: "Stands du Circuit Sud-Est")
        marker("circuit-sud-est", 1632, 3.3, 1296)
        car(16320, 12000, g + 1, alongX: true, length: 45,
            width: 18, color: Mat.red,
            name: "Sportive du Circuit")
        // pontons caps nord + bateaux, eau devant cottages.
        for (ox, oz, label) in [(12480, 1280, "Bateau du Cap du Phare"),
                                (17280, 1600, "Bateau du Cap Lointain")] {
            fill(ox + 40, ox + 79, g - 2, g + 2,
                 oz - 240, oz - 20, Mat.wood)
            registerBoat(cx: ox + 130, cz: oz - 160, baseY: 27,
                         yaw: 0, color: Mat.white,
                         name: label)
        }
        // Forêts de bord de baie et de plaine, espacées.
        for (tx, tz) in [(2400, 1500), (2650, 1750), (2900, 1500),
                         (2150, 2050), (3200, 2300), (900, 2100),
                         (1300, 2400), (5200, 900), (5600, 1200),
                         (6600, 2600), (7200, 3200), (9800, 2400),
                         (12400, 3600), (14800, 2800), (4200, 5200),
                         (6800, 6400), (9200, 7200), (11800, 8600)] {
            tree(tx, tz)
        }
        marker("baie-villa", 960, 3.3, 560)
        _ = compactAllocatedBricks()
    }

    /// Hangar Côtier nord-ouest du plan littéral, ponton sur
    /// le chenal, bateau conduisible.
    func buildHangarInOpenWorld(trophies: [String]) {
        // Hangar Côtier nord-ouest du plan : bloc historique
        // translaté de (-32, -320) m, ponton sur le chenal.
        withBuildOffset(dxMeters: -32, dzMeters: -320) {
        road(796, 1356, 4440, 4500)
        road(1006, 1086, 3880, 4500)
        setSurfaceRect(816, 1336, 3940, 4440, Mat.pavement)
        fence(796, 1356, 3920, 4440, gateX: (1016, 1076))
        building(876, 1236, 3980, 4240, height: 52,
                 wall: Mat.metal, roof: Mat.roof, doorX: 1056,
                 name: "Hangar Côtier")
        fill(996, 1116, g + 1, g + 40, 4240, 4240, Mat.air)
        fill(996, 1116, g + 41, g + 44, 4238, 4242, Mat.metal)
        table(906, 1006, 4010, 4040, g + 1, g + 10, Mat.wood)
        wardrobeZ(906, 1046, g + 1, 3992, 8, 24)
        tireStack(1176, 4010, g + 1, 4)
        tireStack(1196, 4010, g + 1, 3)
        crate(1166, g + 1, 4150, 12)
        crate(1182, g + 1, 4150, 12)
        crate(1174, g + 13, 4150, 12)
        table(926, 986, 4110, 4140, g + 1, g + 9, Mat.woodDark)
        fill(948, 966, g + 10, g + 22, 4118, 4120, Mat.black)
        fill(950, 964, g + 12, g + 20, 4121, 4121, Mat.blue)
        chair(950, 4146, g + 1, 0, Mat.fabric)
        for (i, _) in trophies.prefix(8).enumerated() {
            let tx = 906 + i * 36
            fill(tx, tx + 22, g + 26, g + 40, 3982, 3983, Mat.gold)
            fill(tx + 4, tx + 18, g + 30, g + 36, 3984, 3984,
                 Mat.woodDark)
        }
        if trophies.isEmpty {
            fill(906, 928, g + 26, g + 40, 3982, 3983,
                 Mat.woodDark)
        }
        building(1256, 1356, 4020, 4220, height: 40,
                 wall: Mat.brick, roof: Mat.roof, doorX: 1306,
                 name: "Garage du Hangar Côtier")
        fill(1276, 1336, g + 1, g + 34, 4220, 4220, Mat.air)
        car(1306, 4140, g + 1, alongX: false, length: 53,
            width: 21, color: Mat.white, van: true,
            frontNorth: false, name: "Van de Sacha")
        car(1096, 4330, g + 1, alongX: true, length: 47,
            width: 17, color: Mat.blue, name: "Break du hangar")
        fill(1036, 1076, g - 2, g + 2, 4580, 4840, Mat.wood)
        for pz in stride(from: 4600, to: 4840, by: 40) {
            fill(1032, 1034, g - 8, g + 6, pz, pz + 2,
                 Mat.woodDark)
            fill(1078, 1080, g - 8, g + 6, pz, pz + 2,
                 Mat.woodDark)
        }
        registerBoat(cx: 1130, cz: 4760, baseY: 27,
                     yaw: Float.pi, color: Mat.blue,
                     name: "Bateau du Hangar")
        marker("ponton-hangar", 105.6, 3.6, 480)
        marker("property-hangar", 99.6, 3.3, 430)
        for (tx, tz) in [(836, 3980), (1296, 3960),
                         (836, 4380), (1296, 4380)] {
            tree(tx, tz)
        }
        lampPost(1016, 4380, g + 1)
        lampPost(1096, 4380, g + 1)
        }
    }

    /// Cottages des deux caps, dans le chunk du phare (jamais
    /// écrasés par la génération urbaine streamée) : maison,
    /// bureau PC, véhicule, face à la mer.
    func buildCapCottages() {
        for (ox, oz, label) in [(12480, 1280, "Villa du Cap du Phare"),
                                (17280, 1600,
                                 "Villa du Cap Lointain")] {
            building(ox, ox + 110, oz, oz + 240, height: 44,
                     wall: Mat.marble, roof: Mat.roof,
                     doorX: ox + 55, name: label)
            table(ox + 25, ox + 85, oz + 106, oz + 134,
                  g + 1, g + 9, Mat.woodDark)
            fill(ox + 46, ox + 64, g + 10, g + 22,
                 oz + 112, oz + 114, Mat.black)
            fill(ox + 48, ox + 62, g + 12, g + 20,
                 oz + 115, oz + 115, Mat.blue)
            chair(ox + 52, oz + 140, g + 1, 0, Mat.fabric)
            bed(ox + 70, oz + 20, g + 1, Mat.fabric)
            table(ox + 20, ox + 70, oz + 180, oz + 205,
                  g + 1, g + 10, Mat.wood)
            setSurfaceRect(ox - 40, ox + 150, oz + 240, oz + 300,
                           Mat.pavement)
            car(ox + 55, oz + 285, g + 1, alongX: true,
                length: 45, width: 18, color: Mat.yellow,
                name: "Sportive \(label)")
        }
    }

    /// Ancien QG séparé (contrat 05 et réparation legacy
    /// uniquement) : le hub campagne vit désormais dans le
    /// monde unifié, voir installHQInOpenWorld.
    func buildPropertyHQ(id: String, trophies: [String]) {
        if id == "villa" || id == "maison-amis" {
            buildVilla(variant: 0)
            marker("pc", id == "villa" ? 80 : 15,
                   4.2, id == "villa" ? 47 : 89)
            setSpawn(SIMD3(id == "villa" ? 80 : 15,
                           World.groundMeters,
                           id == "villa" ? 41 : 96))
            _ = compactAllocatedBricks()
            markAllDirty()
            return
        }
        beginCampaignMap(generation: "propriete-\(id)")
        road(0, 1599, 760, 820)
        road(430, 510, 300, 820)
        setSurfaceRect(240, 900, 240, 760, Mat.pavement)
        fence(220, 920, 220, 760, gateX: (440, 500))
        let wall: UInt8 = id == "loft-docks" ? Mat.brick
            : id == "atelier-est" ? Mat.metal
            : id == "ferme-campagne" ? Mat.wood : Mat.marble
        building(340, 700, 300, 560, height: 52,
                 wall: wall, roof: Mat.roof, doorX: 520)
        // Bureau PC allumé + trophées au mur nord.
        table(380, 450, 420, 455, g + 1, g + 9, Mat.woodDark)
        fill(402, 422, g + 10, g + 22, 428, 430, Mat.black)
        fill(404, 420, g + 12, g + 20, 431, 431, Mat.blue)
        chair(404, 462, g + 1, 0, Mat.fabric)
        marker("pc", 41.2, 4.2, 44.0)
        for (i, _) in trophies.prefix(8).enumerated() {
            let tx = 360 + i * 38
            fill(tx, tx + 22, g + 26, g + 40, 302, 303, Mat.gold)
        }
        table(560, 660, 340, 375, g + 1, g + 10, Mat.wood)
        wardrobeZ(560, 680, g + 1, 312, 8, 24)
        // Garage + véhicule du QG.
        building(720, 860, 340, 560, height: 42,
                 wall: Mat.brick, roof: Mat.roof, doorX: 790)
        fill(750, 830, g + 1, g + 34, 560, 560, Mat.air)
        car(790, 460, g + 1, alongX: false, length: 53, width: 21,
            color: Mat.white, van: true, frontNorth: false,
            name: "Van du QG")
        car(560, 660, g + 1, alongX: true, length: 47, width: 17,
            color: Mat.blue, name: "Break du QG")
        if id == "ferme-campagne" {
            setSurfaceRect(240, 900, 820, 1000, Mat.dirt)
            fill(300, 520, g + 1, g + 34, 840, 940, Mat.woodDark)
        }
        // Ponton sud commun.
        fill(460, 500, g - 2, g + 2, 900, 1160, Mat.wood)
        marker("ponton", 48, 3.6, 112)
        secretLoot(1, 84, 4.4, 30)
        setSpawn(SIMD3(52, World.groundMeters, 62))
        setEscapeCenter(SIMD3(48, 3.6, 112))
        advanceGenerationPhase(to: .stairs)
        advanceGenerationPhase(to: .furniture)
        finishGeneration()
        _ = compactAllocatedBricks()
        markAllDirty()
    }
}
