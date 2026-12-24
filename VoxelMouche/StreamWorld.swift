import Foundation
import simd

// MARK: - Map énorme streamée (1920 x 1536 m)
//
// Les quartiers historiques relocalisés sur le plan littéral
// (villa île centre, hangar nord-ouest, cap nord, docks
// sud-ouest, ateliers sud, circuit sud-est, centre est) sont
// générés au chargement : spawn instantané, zone proche
// uploadée d'abord. Au-delà, la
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
        // Plan littéral : aucun district dans la baie, sur
        // l'île villa, les ateliers sud ni le circuit sud-est.
        StreamDistrict(id: "port-brumeux", title: "Port Brumeux",
                       minChunkX: 2, maxChunkX: 13,
                       minChunkZ: 36, maxChunkZ: 41, kind: "port"),
        StreamDistrict(id: "ville-haute", title: "Ville Haute",
                       minChunkX: 44, maxChunkX: 49,
                       minChunkZ: 10, maxChunkZ: 15, kind: "ville"),
        StreamDistrict(id: "foret-observatoire",
                       title: "Forêt de l'Observatoire",
                       minChunkX: 32, maxChunkX: 37,
                       minChunkZ: 2, maxChunkZ: 7, kind: "foret"),
        StreamDistrict(id: "lac-verger", title: "Lac Verger",
                       minChunkX: 8, maxChunkX: 15,
                       minChunkZ: 20, maxChunkZ: 26, kind: "lac"),
        StreamDistrict(id: "plaine-sud", title: "Plaine Sud",
                       minChunkX: 2, maxChunkX: 13,
                       minChunkZ: 42, maxChunkZ: 47, kind: "plaine"),
        StreamDistrict(id: "station-sud", title: "Station Sud",
                       minChunkX: 44, maxChunkX: 49,
                       minChunkZ: 26, maxChunkZ: 29, kind: "station"),
        StreamDistrict(id: "cap-phare", title: "Cap du Phare",
                       minChunkX: 38, maxChunkX: 43,
                       minChunkZ: 1, maxChunkZ: 6, kind: "cap"),
        StreamDistrict(id: "ville-neuve", title: "Ville Neuve",
                       minChunkX: 46, maxChunkX: 53,
                       minChunkZ: 16, maxChunkZ: 23, kind: "ville"),
        StreamDistrict(id: "quartier-cimes",
                       title: "Quartier des Cimes",
                       minChunkX: 54, maxChunkX: 58,
                       minChunkZ: 16, maxChunkZ: 23, kind: "ville"),
        StreamDistrict(id: "foret-haute", title: "Forêt Haute",
                       minChunkX: 46, maxChunkX: 51,
                       minChunkZ: 2, maxChunkZ: 7, kind: "foret"),
        StreamDistrict(id: "lac-miroir", title: "Lac Miroir",
                       minChunkX: 54, maxChunkX: 58,
                       minChunkZ: 24, maxChunkZ: 29, kind: "lac"),
        StreamDistrict(id: "bourg-ouest", title: "Bourg de l'Ouest",
                       minChunkX: 2, maxChunkX: 7,
                       minChunkZ: 14, maxChunkZ: 21, kind: "ville"),
        StreamDistrict(id: "plaine-profonde",
                       title: "Plaine Profonde",
                       minChunkX: 14, maxChunkX: 21,
                       minChunkZ: 42, maxChunkZ: 47, kind: "plaine"),
        StreamDistrict(id: "station-large",
                       title: "Station du Large",
                       minChunkX: 50, maxChunkX: 57,
                       minChunkZ: 30, maxChunkZ: 34, kind: "station"),
        StreamDistrict(id: "cap-lointain", title: "Cap Lointain",
                       minChunkX: 54, maxChunkX: 58,
                       minChunkZ: 2, maxChunkZ: 9, kind: "cap"),
        StreamDistrict(id: "port-nord-est",
                       title: "Port du Nord-Est",
                       minChunkX: 54, maxChunkX: 58,
                       minChunkZ: 10, maxChunkZ: 15, kind: "port"),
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
        // Baie centrale autour de l'île villa (4 rects).
        MapRect(minX: 608, maxX: 1312, minZ: 416, maxZ: 672),
        MapRect(minX: 608, maxX: 832, minZ: 672, maxZ: 864),
        MapRect(minX: 1088, maxX: 1312, minZ: 672, maxZ: 864),
        MapRect(minX: 608, maxX: 1312, minZ: 864, maxZ: 1120),
        // Mers de bord du plan.
        MapRect(minX: 0, maxX: 1920, minZ: 0, maxZ: 32),
        MapRect(minX: 0, maxX: 32, minZ: 0, maxZ: 1536),
        MapRect(minX: 1888, maxX: 1920, minZ: 0, maxZ: 1536),
        MapRect(minX: 0, maxX: 1920, minZ: 1504, maxZ: 1536),
        // Chenal du Hangar nord-ouest et eau des caps.
        MapRect(minX: 0, maxX: 192, minZ: 192, maxZ: 384),
        // Exutoire ouest de la baie vers la mer (bateaux),
        // pont routier x384-416 par-dessus.
        MapRect(minX: 0, maxX: 608, minZ: 640, maxZ: 672),
        MapRect(minX: 1216, maxX: 1376, minZ: 32, maxZ: 128),
        MapRect(minX: 1696, maxX: 1856, minZ: 32, maxZ: 160),
    ]
    /// Îles sentinelles au large, repères de la côte irrégulière.
    static let coastIslandRects: [MapRect] = [
        MapRect(minX: 832, maxX: 1088, minZ: 672, maxZ: 864),
        MapRect(minX: 640, maxX: 704, minZ: 448, maxZ: 512),
        MapRect(minX: 1184, maxX: 1248, minZ: 960, maxZ: 1024),
    ]
}

extension World {
    private var sg: Int { World.groundY }

    /// Base bon marché de la map énorme : terre, plages, champs,
    /// routes, ponts sur les chenaux historiques et silhouettes
    /// HLOD. Sentinelles uniquement, zéro bâtiment alloué :
    /// le spawn reste instantané.
    func buildStreamLandBase() {
        // Terre du plan littéral, plages et mers de bord.
        // La baie et l'île sont peintes par le painter de
        // référence après cette base.
        setSurfaceRect(0, World.width - 1, 0, World.depth - 1,
                       Mat.grass)
        setSurfaceRect(0, World.width - 1, 0, 319, Mat.sand)
        setSurfaceRect(0, 319, 0, World.depth - 1, Mat.sand)
        setSurfaceRect(18600, World.width - 1, 0,
                       World.depth - 1, Mat.sand)
        setSurfaceRect(0, World.width - 1, 14700,
                       World.depth - 1, Mat.sand)
        // Champs seulement dans les plaines du plan.
        let fieldMats: [UInt8] = [Mat.grass, Mat.dirt,
                                  Mat.grass, Mat.terracotta]
        for fx in stride(from: 64, to: 704, by: 64) {
            for fz in stride(from: 1344, to: 1504, by: 48) {
                let m = fieldMats[StreamWorld.pick(
                    ChunkCoord(x: fx / 32, z: fz / 32), 7, 4)]
                setSurfaceRect(fx * 10, (fx + 62) * 10,
                               fz * 10, (fz + 46) * 10, m)
            }
        }
        // Anneau autour de la baie + axes du plan + ponts.
        road(3840, 3999, 3840, 11199)          // ouest baie
        road(3840, 14079, 3840, 3999)          // nord baie
        road(13920, 14079, 3840, 11199)        // est baie
        road(3840, 14079, 11040, 11199)        // sud baie
        road(3840, 14079, 7360, 7519)          // ponts villa E/O
        road(9440, 9599, 8320, 12159)          // pont sud villa
        road(640, 3999, 7360, 7519)            // ouest -> baie
        road(14080, 18559, 7360, 7519)         // baie -> centre
        road(640, 18559, 12800, 12959)         // axe sud docks/ateliers/circuit
        road(1600, 1759, 640, 14719)           // côte ouest
        road(16000, 16159, 640, 11199)         // centre nord-sud
        road(640, 18559, 1600, 1759)           // axe nord hangar/caps
        road(12480, 12639, 1600, 3999)         // cap -> baie nord
        // Tabliers des ponts sur la baie.
        fill(6080, 8319, sg, sg, 7360, 7519, Mat.concrete)
        fill(10880, 13119, sg, sg, 7360, 7519, Mat.concrete)
        fill(9440, 9599, sg, sg, 8640, 11199, Mat.concrete)
        for px in stride(from: 6400, to: 12800, by: 640) {
            fill(px, px + 39, sg - 18, sg - 1, 7420, 7459,
                 Mat.concrete)
        }
        for pz in stride(from: 8960, to: 10880, by: 640) {
            fill(9500, 9539, sg - 18, sg - 1, pz, pz + 39,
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
                    where !lot.isPark && lotFree(
                        x0: cx * 320 + lot.x0, x1: cx * 320 + lot.x1,
                        z0: cz * 320 + lot.z0, z1: cz * 320 + lot.z1) {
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
            landmark(cx - w / 4, cz, min(28, w / 4), 10,
                     min(28, d / 4), SIMD4(0.55, 0.56, 0.58, 1))
            landmark(cx + w / 4, cz - d / 5, min(24, w / 5), 14,
                     min(24, d / 5), SIMD4(0.48, 0.50, 0.54, 1))
        }
        // Côtes irrégulières : baies découpées dans l'emprise
        // rectangulaire (plage en liseré, eau au centre) et
        // îles au large. Sentinelles, zéro brique allouée, et
        // aucun quartier ni route dans ces rects.
        for bay in StreamWorld.coastWaterRects {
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
        landmark(1296, 80, 6, 15, 6, SIMD4(0.92, 0.90, 0.86, 1))
        landmark(1776, 112, 6, 15, 6, SIMD4(0.92, 0.90, 0.86, 1))
        marker("property-villa-cap", 1250.6, 3.3, 154.2)
        marker("property-villa-cap-lointain", 1730.6, 3.3, 186.2)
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
        // Même ordre strict par chunk : murs, escaliers,
        // meubles, véhicules, butins (entités en dernier).
        beginGeneration("chunk-\(chunk.x)-\(chunk.z)")
        withPristineTrackingSuspended {
            switch district.kind {
            case "port": generatePortChunk(chunk, district)
            case "foret": generateForestChunk(chunk, district)
            case "lac": generateLakeChunk(chunk, district)
            case "plaine": generatePlainChunk(chunk, district)
            case "cap": generateCapChunk(chunk, district)
            default: generateUrbanChunk(chunk, district)
            }
            advanceGenerationPhase(to: .stairs)
            advanceGenerationPhase(to: .furniture)
            if firstEntities {
                addStreamEntities(chunk, district)
            }
            finishGeneration()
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
        } && !protectedRects.contains {
            rect.intersects($0.rect, margin: 0.4)
        } && !StreamWorld.coastWaterRects.contains {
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
        let shopLot = StreamWorld.pick(chunk, 902, 4) != 0
            ? nil : lots.indices.first {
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
        if lotFree(x0: ox, x1: ox + 319, z0: oz, z1: oz + 319) {
            setSurfaceRect(ox, ox + 319, oz, oz + 319, Mat.concrete)
        }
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
        if chunk.x == 34 && chunk.z == 4 {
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
        if lotFree(x0: ox + 80, x1: ox + 239,
                   z0: oz + 80, z1: oz + 239) {
            fill(ox + 80, ox + 239, sg - 6, sg, oz + 80, oz + 239,
                 Mat.air)
            setSurfaceRect(ox + 80, ox + 239, oz + 80, oz + 239,
                           Mat.water)
        }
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
        // Phares rayés, repères des Caps, chunks des phares nord (40,2 et 55,3).
        if (chunk.x == 40 && chunk.z == 2)
            || (chunk.x == 55 && chunk.z == 3) {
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
            let onCottage = (chunk.x == 39 && chunk.z == 4
                || chunk.x == 54 && chunk.z == 5)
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
        // Emplacement libre vérifié dans la géométrie générée :
        // jamais encastré dans un bâtiment, une route ou l'eau.
        func freeLootPos(_ preferred: SIMD3<Float>) -> SIMD3<Float>? {
            let offsets: [(Float, Float)] = [
                (0, 0), (6, 0), (-6, 0), (0, 6), (0, -6),
                (10, 10), (-10, -10), (10, -10), (-10, 10)]
            for (ox, oz) in offsets {
                let pos = preferred + SIMD3(ox, 0, oz)
                let vx = Int(pos.x * 10)
                let vz = Int(pos.z * 10)
                if lotFree(x0: vx - 5, x1: vx + 5,
                           z0: vz - 5, z1: vz + 5),
                   !isSolidAt(pos),
                   !isSolidAt(pos + SIMD3(0, 0.8, 0)) {
                    return pos
                }
            }
            return nil
        }
        // Butin nommé par chunk : pris une fois, jamais refarmé,
        // persistance par nom dans le delta global.
        if StreamWorld.pick(chunk, 1200, 3) != 0,
           let pos = freeLootPos(SIMD3(
               cx, World.groundMeters + 0.45, cz + 13)) {
            let name = "Butin \(district.title) \(chunk.x)-\(chunk.z)"
            queueLoot(LootItem(
                pos: pos,
                name: name,
                value: 300 + StreamWorld.pick(chunk, 1201, 900),
                taken: takenLootNames.contains(name),
                kind: .crate, yaw: 0))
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
        if StreamWorld.pick(chunk, 1250, 4) == 0,
           let pos = freeLootPos(SIMD3(
               cx - 11, World.groundMeters + 0.45, cz - 12)) {
            let name = "Cache \(district.title) \(chunk.x)-\(chunk.z)"
            queueLoot(LootItem(
                pos: pos,
                name: name,
                value: 500 + StreamWorld.pick(chunk, 1251, 1400),
                taken: takenLootNames.contains(name),
                kind: .crate, yaw: 0))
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
