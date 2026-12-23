import Foundation
import simd

// MARK: - Map énorme streamée (1920 x 1536 m)
//
// Le cœur historique 640x512 (villa, docks, ateliers, centre,
// expansion est/sud) est généré au chargement comme avant :
// spawn instantané, zone proche uploadée d'abord. Au-delà, la
// terre, les routes, les ponts et les silhouettes HLOD sont posés
// en sentinelles bon marché, mais les bâtiments, props, butins et
// véhicules des nouveaux quartiers n'existent qu'en recettes
// déterministes par macro-chunk 32 m : générés à l'entrée dans
// l'anneau 5x5 autour du joueur, évincés hors anneau, déchargés
// sous pression mémoire, régénérés à l'identique au retour.
// Les dégâts d'un chunk modifié partent en delta disque par
// chunk (Sauvegardes/chunk-openworld-X-Z.bin) et sont réappliqués
// après régénération pristine : la ville retient tout, partout,
// sans jamais tenir 1920x1536 m de bâtiments en RAM.

struct StreamDistrict {
    var id: String
    var title: String
    var minChunkX: Int
    var maxChunkX: Int
    var minChunkZ: Int
    var maxChunkZ: Int
    var kind: String
    func contains(_ chunk: World.ChunkCoord) -> Bool {
        chunk.x >= minChunkX && chunk.x <= maxChunkX
            && chunk.z >= minChunkZ && chunk.z <= maxChunkZ
    }
}

enum StreamWorld {
    /// Quartiers streamés, alignés sur la grille des chunks.
    static let districts: [StreamDistrict] = [
        StreamDistrict(id: "port-brumeux", title: "Port Brumeux",
                       minChunkX: 22, maxChunkX: 26,
                       minChunkZ: 4, maxChunkZ: 7, kind: "port"),
        StreamDistrict(id: "ville-haute", title: "Ville Haute",
                       minChunkX: 28, maxChunkX: 34,
                       minChunkZ: 2, maxChunkZ: 7, kind: "ville"),
        StreamDistrict(id: "foret-observatoire",
                       title: "Forêt de l'Observatoire",
                       minChunkX: 22, maxChunkX: 27,
                       minChunkZ: 10, maxChunkZ: 15, kind: "foret"),
        StreamDistrict(id: "lac-verger", title: "Lac Verger",
                       minChunkX: 29, maxChunkX: 36,
                       minChunkZ: 10, maxChunkZ: 16, kind: "lac"),
        StreamDistrict(id: "plaine-sud", title: "Plaine Sud",
                       minChunkX: 2, maxChunkX: 15,
                       minChunkZ: 18, maxChunkZ: 23, kind: "plaine"),
        StreamDistrict(id: "station-sud", title: "Station Sud",
                       minChunkX: 19, maxChunkX: 29,
                       minChunkZ: 19, maxChunkZ: 27, kind: "station"),
        StreamDistrict(id: "cap-phare", title: "Cap du Phare",
                       minChunkX: 31, maxChunkX: 37,
                       minChunkZ: 20, maxChunkZ: 28, kind: "cap"),
        // Expansion 1920x1536 : quartiers neufs, pas un étalement.
        StreamDistrict(id: "ville-neuve", title: "Ville Neuve",
                       minChunkX: 38, maxChunkX: 47,
                       minChunkZ: 2, maxChunkZ: 9, kind: "ville"),
        StreamDistrict(id: "quartier-cimes",
                       title: "Quartier des Cimes",
                       minChunkX: 48, maxChunkX: 57,
                       minChunkZ: 10, maxChunkZ: 19, kind: "ville"),
        StreamDistrict(id: "foret-haute", title: "Forêt Haute",
                       minChunkX: 38, maxChunkX: 45,
                       minChunkZ: 12, maxChunkZ: 19, kind: "foret"),
        StreamDistrict(id: "lac-miroir", title: "Lac Miroir",
                       minChunkX: 46, maxChunkX: 53,
                       minChunkZ: 21, maxChunkZ: 27, kind: "lac"),
        StreamDistrict(id: "bourg-ouest", title: "Bourg de l'Ouest",
                       minChunkX: 2, maxChunkX: 13,
                       minChunkZ: 28, maxChunkZ: 35, kind: "ville"),
        StreamDistrict(id: "plaine-profonde",
                       title: "Plaine Profonde",
                       minChunkX: 16, maxChunkX: 29,
                       minChunkZ: 32, maxChunkZ: 41, kind: "plaine"),
        StreamDistrict(id: "station-large",
                       title: "Station du Large",
                       minChunkX: 32, maxChunkX: 45,
                       minChunkZ: 30, maxChunkZ: 39, kind: "station"),
        StreamDistrict(id: "cap-lointain", title: "Cap Lointain",
                       minChunkX: 48, maxChunkX: 57,
                       minChunkZ: 30, maxChunkZ: 43, kind: "cap"),
        StreamDistrict(id: "port-nord-est",
                       title: "Port du Nord-Est",
                       minChunkX: 50, maxChunkX: 57,
                       minChunkZ: 2, maxChunkZ: 8, kind: "port"),
    ]
    static var streamChunkCount: Int {
        districts.reduce(0) {
            $0 + ($1.maxChunkX - $1.minChunkX + 1)
                * ($1.maxChunkZ - $1.minChunkZ + 1)
        }
    }
    static func district(of chunk: World.ChunkCoord)
        -> StreamDistrict? {
        districts.first { $0.contains(chunk) }
    }
    /// Hash déterministe chunk+graine : même chunk, même ville,
    /// à chaque régénération, sans état RNG partagé.
    static func hash(_ chunk: World.ChunkCoord,
                     _ seed: Int) -> UInt32 {
        var h = UInt32(truncatingIfNeeded: chunk.x * 374761393
            + chunk.z * 668265263 + seed * 2246822519)
        h = (h ^ (h >> 13)) &* 1274126177
        return h ^ (h >> 16)
    }
    static func pick(_ chunk: World.ChunkCoord, _ seed: Int,
                     _ count: Int) -> Int {
        count <= 0 ? 0 : Int(hash(chunk, seed) % UInt32(count))
    }

    /// Lot urbain irrégulier d'un chunk (coordonnées voxel
    /// relatives 0...319) : largeurs, profondeurs, hauteurs et
    /// retraits variables, rues décalées, diagonale ou place
    /// selon le motif du chunk. Même layout pour le HLOD
    /// lointain et la génération réelle : pas de pop-in de forme.
    struct UrbanLot {
        var x0: Int
        var z0: Int
        var x1: Int
        var z1: Int
        var height: Int
        var wallIndex: Int
        var isPark: Bool
    }
    static func urbanLots(_ chunk: World.ChunkCoord) -> [UrbanLot] {
        let pattern = pick(chunk, 42, 5)
        var lots: [UrbanLot] = []
        var z = 12 + pick(chunk, 43, 14)
        var row = 0
        while z < 258 {
            let depth = 66 + pick(chunk, 100 + row * 7, 42)
            var x = 12 + pick(chunk, 200 + row * 11, 18)
            var col = 0
            while x < 258 {
                let width = 66 + pick(
                    chunk, 300 + row * 13 + col * 17, 42)
                let x1 = min(307, x + width)
                let z1 = min(307, z + depth)
                if x1 - x >= 58 && z1 - z >= 58 {
                    let cx = (x + x1) / 2
                    let cz = (z + z1) / 2
                    // Diagonale : les lots sur la rue sautent.
                    let onDiagonal = pattern == 3
                        && abs(cx - cz) < 34
                    // Place centrale : le lot du milieu devient parc.
                    let isPlaza = pattern == 4
                        && abs(cx - 160) < 62 && abs(cz - 160) < 62
                    if !onDiagonal {
                        lots.append(UrbanLot(
                            x0: x, z0: z, x1: x1, z1: z1,
                            height: 36 + pick(
                                chunk,
                                400 + row * 19 + col * 23, 8) * 8,
                            wallIndex: pick(
                                chunk,
                                500 + row * 29 + col * 31, 4),
                            isPark: isPlaza
                                || pick(chunk,
                                        600 + row * 37 + col * 41,
                                        7) == 0))
                    }
                }
                x = x1 + 20 + pick(chunk, 700 + row * 43 + col * 47, 16)
                col += 1
            }
            z += depth + 20 + pick(chunk, 800 + row * 53, 16)
            row += 1
        }
        return lots
    }
    static let shopKinds = ["epicerie", "quincaillerie",
                            "pharmacie", "cafe", "garage"]

    /// Baies qui découpent les côtes droites de l'emprise
    /// rectangulaire (mètres) : la forme de la map est
    /// irrégulière, posée entre les quartiers streamés et les
    /// routes, jamais sur eux. Mêmes rects pour les sentinelles
    /// du sol, la mer analytique du shader et la mini-map.
    static let coastWaterRects: [MapRect] = [
        // Côte est, entre les quartiers.
        MapRect(minX: 1780, maxX: 1920, minZ: 288, maxZ: 320),
        MapRect(minX: 1760, maxX: 1920, minZ: 640, maxZ: 736),
        MapRect(minX: 1740, maxX: 1920, minZ: 896, maxZ: 960),
        // Côte sud, entre les quartiers.
        MapRect(minX: 448, maxX: 512, minZ: 1344, maxZ: 1536),
        MapRect(minX: 960, maxX: 1024, minZ: 1408, maxZ: 1536),
        MapRect(minX: 1472, maxX: 1536, minZ: 1408, maxZ: 1536),
        // Côte nord, entre les quartiers.
        MapRect(minX: 832, maxX: 896, minZ: 0, maxZ: 32),
        MapRect(minX: 1120, maxX: 1216, minZ: 0, maxZ: 64),
        MapRect(minX: 1536, maxX: 1600, minZ: 0, maxZ: 64),
        // Côte ouest.
        MapRect(minX: 0, maxX: 64, minZ: 512, maxZ: 576),
        MapRect(minX: 0, maxX: 64, minZ: 1152, maxZ: 1280),
    ]
    /// Îles sentinelles au large, repères de la côte irrégulière.
    static let coastIslandRects: [MapRect] = [
        MapRect(minX: 1888, maxX: 1912, minZ: 384, maxZ: 448),
        MapRect(minX: 640, maxX: 736, minZ: 1496, maxZ: 1520),
        MapRect(minX: 1152, maxX: 1216, minZ: 1504, maxZ: 1528),
    ]
}

extension World {
    private var sg: Int { World.groundY }

    /// Base bon marché de la map énorme : terre, plages, champs,
    /// routes, ponts sur les chenaux historiques et silhouettes
    /// HLOD. Sentinelles uniquement, zéro bâtiment alloué :
    /// le spawn reste instantané.
    func buildStreamLandBase() {
        setArchitecturePhase(.site)
        // Terre jusqu'aux nouvelles côtes est/sud, plages, mer.
        setSurfaceRect(6400, 18599, 0, 14599, Mat.grass)
        setSurfaceRect(0, 6399, 5120, 14599, Mat.grass)
        setSurfaceRect(18600, 18799, 0, 14799, Mat.sand)
        setSurfaceRect(18800, World.width - 1, 0,
                       World.depth - 1, Mat.water)
        setSurfaceRect(0, 18599, 14600, 14799, Mat.sand)
        setSurfaceRect(0, 18799, 14800, World.depth - 1,
                       Mat.water)
        // Champs en damier sentinelle, plaines sud et profonde.
        let fieldMats: [UInt8] = [Mat.grass, Mat.sand,
                                  Mat.grass, Mat.wood]
        for fx in stride(from: 64, to: 960, by: 64) {
            for fz in stride(from: 576, to: 1344, by: 48) {
                let m = fieldMats[StreamWorld.pick(
                    ChunkCoord(x: fx / 32, z: fz / 32), 7, 4)]
                setSurfaceRect(fx * 10, (fx + 62) * 10,
                               fz * 10, (fz + 46) * 10, m)
            }
        }
        // Routes de liaison et ponts sur les chenaux historiques,
        // axes prolongés jusqu'aux nouveaux quartiers.
        road(6080, 18159, 3040, 3119)          // pont est z=304
        road(3040, 3119, 4480, 14159)          // pont sud x=304
        road(6400, 18159, 1760, 1839)          // axe Port/Ville Haute
        road(7840, 7919, 640, 14159)           // axe nord-sud ouest
        road(10400, 10479, 640, 14159)         // axe nord-sud est
        road(640, 18159, 7520, 7599)           // axe sud
        road(6400, 18159, 4480, 4559)          // axe forêt/lac
        road(14000, 14079, 640, 14159)         // axe Ville Neuve
        road(16400, 16479, 640, 14159)         // axe Cimes/Cap
        road(640, 18159, 11200, 11279)         // axe Station du Large
        road(640, 18159, 13200, 13279)         // axe sud profond
        // Diagonale en escalier Ville Neuve -> Cap Lointain :
        // segments sentinelles, rue irrégulière à l'échelle map.
        var diag = 0
        while diag < 24 {
            let dx = 11840 + diag * 260
            let dz = 1920 + diag * 460
            road(dx, dx + 339, dz, dz + 79)
            diag += 1
        }
        // Tabliers des ponts au-dessus de l'eau des chenaux.
        fill(6080, 6599, sg, sg, 3040, 3119, Mat.concrete)
        fill(3040, 3119, sg, sg, 4480, 5599, Mat.concrete)
        for px in stride(from: 6120, to: 6560, by: 80) {
            fill(px, px + 19, sg - 18, sg - 1, 3068, 3091,
                 Mat.concrete)
        }
        for pz in stride(from: 4520, to: 5560, by: 80) {
            fill(3068, 3091, sg - 18, sg - 1, pz, pz + 19,
                 Mat.concrete)
        }
        // Silhouettes HLOD par lot urbain : la skyline dense et
        // irrégulière existe de loin, zéro brique allouée, et la
        // génération réelle reprend exactement ces volumes.
        for district in StreamWorld.districts
        where district.kind == "ville" || district.kind == "station"
            || district.kind == "cap" {
            for cz in district.minChunkZ...district.maxChunkZ {
                for cx in district.minChunkX...district.maxChunkX {
                    let chunk = ChunkCoord(x: cx, z: cz)
                    for lot in StreamWorld.urbanLots(chunk)
                    where !lot.isPark {
                        let w = Float(lot.x1 - lot.x0 + 1) / 10
                        let d = Float(lot.z1 - lot.z0 + 1) / 10
                        let shade = 0.46
                            + Float(lot.wallIndex) * 0.05
                        landmark(
                            Float(cx * 32) + Float(lot.x0 + lot.x1 + 1) / 20,
                            Float(cz * 32) + Float(lot.z0 + lot.z1 + 1) / 20,
                            w, Float(lot.height) / 10, d,
                            SIMD4(shade, shade + 0.01,
                                  shade + 0.03, 1))
                    }
                }
            }
        }
        // Silhouettes des autres quartiers (port, forêt, lac,
        // plaine) : volumes repères dans la brume.
        for district in StreamWorld.districts
        where district.kind != "ville" && district.kind != "station"
            && district.kind != "cap" {
            let cx = Float(district.minChunkX
                + district.maxChunkX + 1) * 16
            let cz = Float(district.minChunkZ
                + district.maxChunkZ + 1) * 16
            let w = Float(district.maxChunkX
                - district.minChunkX + 1) * 32
            let d = Float(district.maxChunkZ
                - district.minChunkZ + 1) * 32
            landmark(cx - w / 4, cz, w / 2.4, 14, d / 2.4,
                     SIMD4(0.55, 0.56, 0.58, 1))
            landmark(cx + w / 4, cz - d / 5, w / 3, 20, d / 3,
                     SIMD4(0.48, 0.50, 0.54, 1))
        }
        // Côtes irrégulières : baies découpées dans l'emprise
        // rectangulaire (plage en liseré, eau au centre) et
        // îles au large. Sentinelles, zéro brique allouée, et
        // aucun quartier ni route dans ces rects.
        for bay in StreamWorld.coastWaterRects {
            setSurfaceRect(Int(bay.minX * 10) - 40,
                           Int(bay.maxX * 10) - 1,
                           Int(bay.minZ * 10) - 40,
                           Int(bay.maxZ * 10) - 1, Mat.sand)
            setSurfaceRect(Int(bay.minX * 10),
                           Int(bay.maxX * 10) - 1,
                           Int(bay.minZ * 10),
                           Int(bay.maxZ * 10) - 1, Mat.water)
        }
        for island in StreamWorld.coastIslandRects {
            setSurfaceRect(Int(island.minX * 10) - 20,
                           Int(island.maxX * 10) + 19,
                           Int(island.minZ * 10) - 20,
                           Int(island.maxZ * 10) + 19, Mat.sand)
            setSurfaceRect(Int(island.minX * 10),
                           Int(island.maxX * 10) - 1,
                           Int(island.minZ * 10),
                           Int(island.maxZ * 10) - 1, Mat.grass)
        }
        // Phares repères dès le cœur.
        landmark(1104, 816, 6, 15, 6, SIMD4(0.92, 0.90, 0.86, 1))
        landmark(1744, 1280, 6, 15, 6, SIMD4(0.92, 0.90, 0.86, 1))
        marker("property-villa-cap", 1092, 3.3, 824)
        marker("property-villa-cap-lointain", 1744, 3.3, 1296)
    }

    /// Chunks streamés dans un rectangle mètres (anneau joueur).
    func streamChunks(in rect: (minX: Float, maxX: Float,
                                minZ: Float, maxZ: Float))
        -> [ChunkCoord] {
        let cx0 = max(0, Int(rect.minX / 32))
        let cx1 = min(World.width / 320 - 1, Int(rect.maxX / 32))
        let cz0 = max(0, Int(rect.minZ / 32))
        let cz1 = min(World.depth / 320 - 1, Int(rect.maxZ / 32))
        guard cx1 >= cx0, cz1 >= cz0 else { return [] }
        var out: [ChunkCoord] = []
        for cz in cz0...cz1 {
            for cx in cx0...cx1 {
                let chunk = ChunkCoord(x: cx, z: cz)
                if StreamWorld.district(of: chunk) != nil {
                    out.append(chunk)
                }
            }
        }
        return out
    }

    /// Génère un chunk streamé, architecture d'abord puis
    /// intérieur/props. Déterministe : régénérer après
    /// déchargement redonne exactement le même chunk pristine.
    /// Les entités ne sont créées qu'à la première génération.
    @discardableResult
    func generateStreamChunk(_ chunk: ChunkCoord) -> Bool {
        guard let district = StreamWorld.district(of: chunk),
              !generatedStreamChunks.contains(chunk) else {
            return false
        }
        let firstEntities = !streamEntityChunks.contains(chunk)
        withPristineTrackingSuspended {
            switch district.kind {
            case "port": generatePortChunk(chunk, district)
            case "foret": generateForestChunk(chunk, district)
            case "lac": generateLakeChunk(chunk, district)
            case "plaine": generatePlainChunk(chunk, district)
            case "cap": generateCapChunk(chunk, district)
            default: generateUrbanChunk(chunk, district)
            }
            if firstEntities {
                addStreamEntities(chunk, district)
            }
        }
        generatedStreamChunks.insert(chunk)
        if firstEntities { streamEntityChunks.insert(chunk) }
        return true
    }

    /// Réparation d'un chunk streamé : décharge puis régénère
    /// pristine. Butins pris et véhicules préservés (entités
    /// jamais recréées).
    @discardableResult
    func regenerateStreamChunk(_ chunk: ChunkCoord) -> Bool {
        guard StreamWorld.district(of: chunk) != nil else {
            return false
        }
        dropStreamChunk(chunk)
        return generateStreamChunk(chunk)
    }

    // MARK: Générateurs par type de quartier

    private func lotFree(x0: Int, x1: Int, z0: Int, z1: Int)
        -> Bool {
        let rect = MapRect(minX: Float(x0) / 10,
                           maxX: Float(x1 + 1) / 10,
                           minZ: Float(z0) / 10,
                           maxZ: Float(z1 + 1) / 10)
        return !roadRects.contains {
            rect.intersects($0, margin: 0.4)
        }
    }

    private func generateUrbanChunk(_ chunk: ChunkCoord,
                                    _ district: StreamDistrict) {
        let ox = chunk.x * 320, oz = chunk.z * 320
        let walls: [UInt8] = [Mat.wallWhite, Mat.brick,
                              Mat.plaster, Mat.concrete]
        let lots = StreamWorld.urbanLots(chunk)
        // Rues du chunk : diagonale en escalier ou place pavée,
        // trottoirs sentinelles entre les lots irréguliers.
        let pattern = StreamWorld.pick(chunk, 42, 5)
        if pattern == 3 {
            var step = 0
            while step < 8 {
                road(ox + step * 40, ox + step * 40 + 79,
                     oz + step * 40, oz + step * 40 + 79)
                step += 1
            }
        } else if pattern == 4 {
            setSurfaceRect(ox + 96, ox + 223, oz + 96, oz + 223,
                           Mat.pavement)
        }
        setSurfaceRect(ox, ox + 319, oz + 156, oz + 163,
                       Mat.pavement)
        // Un commerce fonctionnel par chunk urbain : rez-de-
        // chaussée vitrine + auvent + enseigne + marqueur prompt.
        let shopLot = lots.indices.first {
            !lots[$0].isPark
                && StreamWorld.pick(chunk, 900, max(1, lots.count))
                    == $0
        } ?? lots.indices.first { !lots[$0].isPark }
        for (index, lot) in lots.enumerated() {
            let lx = ox + lot.x0, lz = oz + lot.z0
            let lx1 = ox + lot.x1, lz1 = oz + lot.z1
            guard lotFree(x0: lx, x1: lx1, z0: lz, z1: lz1)
            else { continue }
            if lot.isPark {
                // Parc/place : pelouse, arbres, bancs, lampadaires.
                setSurfaceRect(lx, lx1, lz, lz1, Mat.grass)
                tree(lx + 24, lz + 24)
                tree(lx1 - 24, lz1 - 24)
                table(lx + 40, lx + 70, lz + 40, lz + 50,
                      sg + 1, sg + 6, Mat.wood)
                lampPost((lx + lx1) / 2, (lz + lz1) / 2, sg + 1)
                plant(lx + 16, lz1 - 20, sg + 1)
                continue
            }
            building(lx, lx1, lz, lz1, height: lot.height,
                     wall: walls[lot.wallIndex], roof: Mat.roof,
                     name: "\(district.title) \(chunk.x)-\(chunk.z)-\(index)")
            // Intérieur après architecture, hors escalier ouest
            // et hors porte sud.
            table(lx + 34, min(lx + 74, lx1 - 18), lz + 18,
                  lz + 38, sg + 1, sg + 11, Mat.wood)
            if lx1 - lx >= 110 {
                bed(lx1 - 30, lz + 16, sg + 1, Mat.fabric)
                bookshelfZ(lx + 34, min(lx + 94, lx1 - 18),
                           sg + 1, lz + 14)
            }
            plant(lx1 - 16, lz1 - 20, sg + 1)
            if index == shopLot {
                let kind = StreamWorld.shopKinds[
                    StreamWorld.pick(chunk, 901,
                                     StreamWorld.shopKinds.count)]
                // Vitrine sud, auvent rouge, comptoir, étagères.
                let doorX = (lx + lx1) / 2
                fill(lx + 12, lx1 - 12, sg + 2, sg + 20,
                     lz1 - 1, lz1, Mat.glass)
                fill(doorX - 6, doorX + 5, sg + 1, sg + 22,
                     lz1 - 1, lz1, Mat.air)
                fill(lx + 8, lx1 - 8, sg + 23, sg + 24,
                     lz1 + 1, lz1 + 12, Mat.red)
                table(lx + 24, lx1 - 24, lz1 - 34, lz1 - 24,
                      sg + 1, sg + 10, Mat.woodDark)
                bookshelfZ(lx + 20, min(lx + 90, lx1 - 20),
                           sg + 1, lz + 30)
                crate(lx + 18, sg + 1, lz1 - 52, 10)
                marker("shop-\(kind)-\(chunk.x)-\(chunk.z)",
                       Float(doorX) / 10, World.groundMeters,
                       Float(lz1 + 16) / 10)
            }
        }
        // Props de rue bornés : lampadaires, arbres, caisses.
        lampPost(ox + 24, oz + 160, sg + 1)
        lampPost(ox + 296, oz + 160, sg + 1)
        lampPost(ox + 160, oz + 24, sg + 1)
        lampPost(ox + 160, oz + 296, sg + 1)
        tree(ox + 24, oz + 24)
        tree(ox + 296, oz + 296)
        crate(ox + 282, sg + 1, oz + 36, 10)
        plant(ox + 36, oz + 282, sg + 1)
    }

    private func generatePortChunk(_ chunk: ChunkCoord,
                                   _ district: StreamDistrict) {
        let ox = chunk.x * 320, oz = chunk.z * 320
        setSurfaceRect(ox, ox + 319, oz, oz + 319, Mat.concrete)
        if lotFree(x0: ox + 24, x1: ox + 183,
                   z0: oz + 24, z1: oz + 143) {
            building(ox + 24, ox + 183, oz + 24, oz + 143,
                     height: 42, wall: Mat.metal, roof: Mat.roof,
                     name: "Entrepôt \(district.title) \(chunk.x)-\(chunk.z)")
            for i in 0..<4 {
                crate(ox + 44 + i * 32, sg + 1, oz + 44, 12)
            }
        }
        // Conteneurs empilés, couleurs franches Plan de casse.
        let colors: [UInt8] = [Mat.red, Mat.blue, Mat.yellow,
                               Mat.emerald]
        for i in 0..<3 {
            let cx = ox + 208 + (i % 2) * 56
            let cz = oz + 32 + i * 84
            guard lotFree(x0: cx, x1: cx + 47,
                          z0: cz, z1: cz + 47) else { continue }
            let c = colors[StreamWorld.pick(chunk, 300 + i, 4)]
            fill(cx, cx + 47, sg + 1, sg + 24, cz, cz + 47, c)
            if StreamWorld.pick(chunk, 310 + i, 2) == 0 {
                fill(cx, cx + 47, sg + 25, sg + 48, cz, cz + 47,
                     colors[StreamWorld.pick(chunk, 320 + i, 4)])
            }
        }
        lampPost(ox + 196, oz + 160, sg + 1)
    }

    private func generateForestChunk(_ chunk: ChunkCoord,
                                     _ district: StreamDistrict) {
        let ox = chunk.x * 320, oz = chunk.z * 320
        for i in 0..<14 {
            let tx = ox + 24
                + StreamWorld.pick(chunk, 400 + i, 272)
            let tz = oz + 24
                + StreamWorld.pick(chunk, 500 + i, 272)
            if lotFree(x0: tx - 10, x1: tx + 10,
                       z0: tz - 10, z1: tz + 10) {
                tree(tx, tz)
            }
        }
        // Observatoire : tour repère au centre du quartier.
        if chunk.x == 24 && chunk.z == 12 {
            building(ox + 110, ox + 209, oz + 110, oz + 209,
                     height: 96, wall: Mat.stone, roof: Mat.metal,
                     name: "Observatoire de Cap-Saphir")
            fill(ox + 128, ox + 191, sg + 97, sg + 108,
                 oz + 128, oz + 191, Mat.glass)
            table(ox + 130, ox + 190, oz + 130, oz + 150,
                  sg + 1, sg + 11, Mat.woodDark)
        } else if StreamWorld.pick(chunk, 600, 3) == 0,
                  lotFree(x0: ox + 96, x1: ox + 215,
                          z0: oz + 96, z1: oz + 215) {
            building(ox + 96, ox + 215, oz + 96, oz + 215,
                     height: 38, wall: Mat.wood, roof: Mat.roof,
                     name: "Cabane \(district.title) \(chunk.x)-\(chunk.z)")
            bed(ox + 112, oz + 112, sg + 1, Mat.red)
            table(ox + 160, ox + 200, oz + 112, oz + 132,
                  sg + 1, sg + 11, Mat.wood)
        }
    }

    private func generateLakeChunk(_ chunk: ChunkCoord,
                                   _ district: StreamDistrict) {
        let ox = chunk.x * 320, oz = chunk.z * 320
        // Bassin du lac au centre, ponton bois, cabanes au bord.
        fill(ox + 80, ox + 239, sg - 6, sg, oz + 80, oz + 239,
             Mat.air)
        setSurfaceRect(ox + 80, ox + 239, oz + 80, oz + 239,
                       Mat.water)
        fill(ox + 150, ox + 169, sg + 1, sg + 2, oz + 56,
             oz + 159, Mat.wood)
        if lotFree(x0: ox + 16, x1: ox + 135,
                   z0: oz + 248, z1: oz + 307) {
            building(ox + 16, ox + 135, oz + 248, oz + 307,
                     height: 36, wall: Mat.wood, roof: Mat.roof,
                     name: "Cabane \(district.title) \(chunk.x)-\(chunk.z)")
            bed(ox + 32, oz + 258, sg + 1, Mat.blue)
        }
        tree(ox + 36, oz + 36)
        tree(ox + 284, oz + 36)
        tree(ox + 284, oz + 284)
    }

    private func generatePlainChunk(_ chunk: ChunkCoord,
                                    _ district: StreamDistrict) {
        let ox = chunk.x * 320, oz = chunk.z * 320
        // Grange + silo + bottes : un chunk sur deux bâti.
        if StreamWorld.pick(chunk, 700, 2) == 0,
           lotFree(x0: ox + 40, x1: ox + 199,
                   z0: oz + 60, z1: oz + 179) {
            building(ox + 40, ox + 199, oz + 60, oz + 179,
                     height: 48, wall: Mat.red, roof: Mat.roof,
                     name: "Grange \(district.title) \(chunk.x)-\(chunk.z)")
            for i in 0..<3 {
                crate(ox + 60 + i * 40, sg + 1, oz + 80, 14)
            }
            fill(ox + 228, ox + 267, sg + 1, sg + 72,
                 oz + 60, oz + 99, Mat.metal)
            fill(ox + 228, ox + 267, sg + 73, sg + 80,
                 oz + 60, oz + 99, Mat.roof)
        }
        for i in 0..<4 {
            let hx = ox + 32
                + StreamWorld.pick(chunk, 800 + i, 256)
            let hz = oz + 216
                + StreamWorld.pick(chunk, 900 + i, 72)
            if lotFree(x0: hx, x1: hx + 19, z0: hz, z1: hz + 19) {
                fill(hx, hx + 19, sg + 1, sg + 14, hz, hz + 19,
                     Mat.yellow)
            }
        }
        tree(ox + 296, oz + 296)
    }

    private func generateCapChunk(_ chunk: ChunkCoord,
                                  _ district: StreamDistrict) {
        let ox = chunk.x * 320, oz = chunk.z * 320
        // Phares rayés, repères des Caps, chunks des marqueurs
        // propriétés (34,25 et 54,40).
        if (chunk.x == 34 && chunk.z == 25)
            || (chunk.x == 54 && chunk.z == 40) {
            // Hauteur monde 19,2 m : phare 13 m, 3 bandes.
            for level in 0..<3 {
                let m: UInt8 = level % 2 == 0
                    ? Mat.white : Mat.red
                fill(ox + 128, ox + 191, sg + 1 + level * 40,
                     sg + 40 + level * 40, oz + 128, oz + 191, m)
            }
            fill(ox + 140, ox + 179, sg + 121, sg + 132,
                 oz + 140, oz + 179, Mat.glass)
            fill(ox + 132, ox + 187, sg + 133, sg + 138,
                 oz + 132, oz + 187, Mat.black)
            // Porte du phare au sud, intérieur creux bas.
            fill(ox + 152, ox + 167, sg + 1, sg + 22,
                 oz + 188, oz + 191, Mat.air)
            fill(ox + 136, ox + 183, sg + 1, sg + 40,
                 oz + 136, oz + 183, Mat.air)
        } else {
            generateUrbanChunk(chunk, district)
        }
        // Rochers de côte, fonction claire : relief destructible.
        for i in 0..<3 {
            let rx = ox + 24
                + StreamWorld.pick(chunk, 1000 + i, 272)
            let rz = oz + 24
                + StreamWorld.pick(chunk, 1100 + i, 272)
            // Jamais sur le cottage du QG (ouest du chunk phare).
            let onCottage = (chunk.x == 34 && chunk.z == 25
                || chunk.x == 54 && chunk.z == 40)
                && rx < ox + 130 && rz < oz + 260
            if !onCottage,
               lotFree(x0: rx, x1: rx + 23, z0: rz, z1: rz + 23) {
                sphere(rx + 12, sg + 4, rz + 12, 10, Mat.stone)
            }
        }
    }

    // MARK: Entités de première génération

    private func addStreamEntities(_ chunk: ChunkCoord,
                                   _ district: StreamDistrict) {
        let cx = Float(chunk.x * 32 + 16)
        let cz = Float(chunk.z * 32 + 16)
        // Butin nommé par chunk : pris une fois, jamais refarmé,
        // persistance par nom dans le delta global.
        if StreamWorld.pick(chunk, 1200, 3) != 0 {
            let name = "Butin \(district.title) \(chunk.x)-\(chunk.z)"
            loot.append(LootItem(
                pos: SIMD3(cx, World.groundMeters + 1.1, cz + 13),
                name: name,
                value: 300 + StreamWorld.pick(chunk, 1201, 900),
                taken: takenLootNames.contains(name)))
        }
        if StreamWorld.pick(chunk, 1300, 3) == 0 {
            cameras.append(CameraUnit(
                pos: SIMD3(cx + 14, 6.4, cz - 14),
                baseYaw: Float.pi,
                phase: Float(StreamWorld.pick(chunk, 1301, 60))
                    / 10))
        }
        if StreamWorld.pick(chunk, 1400, 4) == 0 {
            propaneTanks.append(SIMD3(
                cx - 13, World.groundMeters + 1.4, cz + 13))
            fill(chunk.x * 320 + 20, chunk.x * 320 + 26,
                 sg + 1, sg + 12, chunk.z * 320 + 286,
                 chunk.z * 320 + 292, Mat.red)
        }
        if StreamWorld.pick(chunk, 1250, 4) == 0 {
            let name = "Cache \(district.title) \(chunk.x)-\(chunk.z)"
            loot.append(LootItem(
                pos: SIMD3(cx - 11, World.groundMeters + 1.1,
                           cz - 12),
                name: name,
                value: 500 + StreamWorld.pick(chunk, 1251, 1400),
                taken: takenLootNames.contains(name)))
        }
        // Véhicule garé sur l'aire du chunk, hors bâtiments :
        // coin sud-est dégagé par les générateurs.
        if StreamWorld.pick(chunk, 1500, 2) == 0 {
            let name = "Voiture \(district.title) \(chunk.x)-\(chunk.z)"
            // Véhicule déjà restauré par le trailer du delta :
            // ne pas créer un doublon à sa place d'origine.
            if !vehicles.contains(where: { $0.name == name }) {
                let colors: [UInt8] = [Mat.blue, Mat.red, Mat.white,
                                       Mat.yellow]
                car(chunk.x * 320 + 272, chunk.z * 320 + 296,
                    sg + 1, alongX: true, length: 45, width: 18,
                    color: colors[StreamWorld.pick(chunk, 1501, 4)],
                    name: name)
            }
        }
    }
}
