import Foundation
import simd

/// Monde voxel de VoxelMouche : grille dense 704 x 128 x 544 (voxels de
/// 0,1 m, soit 70,4 x 12,8 x 54,4 m), domaine complet destructible
/// (villa principale, aile est, pool house, orangeraie, tennis, jardins,
/// rue et deux maisons voisines), feu, effondrement structurel localisé
/// et sauvegarde RLE. Aucune dépendance au renderer : le contrôleur lit
/// `grid`, `dirtyBox`, `loot` et `cameras`.
///
/// Mémoire persistante (49 020 928 voxels) : grille CPU 49,0 Mo,
/// texture GPU r8Uint 49,0 Mo, compteurs d'occupation ~0,2 Mo,
/// bitset de visite de l'effondrement 6,1 Mo. Total ~104 Mo, contre
/// ~23 Mo pour l'ancienne carte 240 x 90 x 180 (dont 15,6 Mo de
/// tampon de visite Int32, remplacé par le bitset).
final class World {
    static let width = 704    // x, voxels de 0,1 m => 70,4 m
    static let height = 128   // y => 12,8 m
    static let depth = 544    // z => 54,4 m
    static let voxelSize: Float = 0.1

    /// Dimensions de l'ancienne carte (sauvegardes VMW1 à migrer).
    static let legacyWidth = 240
    static let legacyHeight = 90
    static let legacyDepth = 180

    /// Hiérarchie d'occupation pour le DDA shader : briques de 8^3
    /// voxels (0,8 m) et super-briques de 32^3 (3,2 m). Le shader saute
    /// d'un coup toute brique/super-brique vide au lieu de marcher
    /// voxel par voxel dans le ciel et les jardins. Les dimensions de
    /// la carte sont des multiples de 32, donc aucun bord partiel.
    static let brickSize = 8
    static let superBrickSize = 32
    static let brickWidth = width / brickSize        // 88
    static let brickHeight = height / brickSize      // 16
    static let brickDepth = depth / brickSize        // 68
    static let superWidth = width / superBrickSize   // 22
    static let superHeight = height / superBrickSize // 4
    static let superDepth = depth / superBrickSize   // 17

    /// Index = (y * depth + z) * width + x.
    private(set) var grid: [UInt8]
    var loot: [LootItem] = []
    var cameras: [CameraUnit] = []
    private(set) var spawn: SIMD3<Float> = SIMD3(22.2, 0.5, 29.9)
    private(set) var escapeCenter: SIMD3<Float> = SIMD3(34.5, 0.5, 29.4)

    /// Union des zones modifiées depuis le dernier upload GPU, nil si
    /// propre. Conservée pour compatibilité ; le renderer upload en
    /// réalité `dirtyBoxes` (zones séparées), pour ne jamais ré-uploader
    /// toute la carte parce que deux dégâts éloignés partagent une
    /// grande boîte englobante presque vide.
    var dirtyBox: (min: (Int, Int, Int), max: (Int, Int, Int))?
    private(set) var dirtyBoxes: [(min: (Int, Int, Int), max: (Int, Int, Int))] = []
    private static let maxDirtyBoxes = 24

    /// Nombre de voxels non-air par brique / super-brique. Source
    /// unique de l'occupation : le renderer en dérive les textures
    /// d'occupation GPU (0/1) pour les zones sales uniquement.
    /// Index brique = (by * brickDepth + bz) * brickWidth + bx.
    private(set) var brickCounts: [UInt16]
    private(set) var superCounts: [UInt16]
    /// Pendant la construction et la migration, les écritures ne
    /// maintiennent pas les compteurs : `rebuildOccupancy()` les
    /// recalcule en un balayage à la fin (plus rapide que des millions
    /// de mises à jour incrémentales, et impossible à désynchroniser).
    private var occupancyDeferred = false

    /// Minuteurs des voxels Mat.fire : index grille -> secondes restantes.
    private var fireTimers: [Int: Float] = [:]
    private var fireAccumulator: Float = 0
    private static let maxBurning = 4000

    /// Effondrement localisé : voisins solides des voxels retirés
    /// depuis le dernier `collapse()`. On n'examine que les composantes
    /// connexes qui touchaient un voxel retiré, jamais la carte
    /// entière. Bitset de visite (1 bit/voxel, 6,1 Mo) alloué à la
    /// demande et nettoyé via la liste des indices visités.
    private var disturbanceSeeds: [Int] = []
    private static let maxDisturbanceSeeds = 160_000
    private var collapseVisited: [UInt8] = []
    /// Budget de visites par appel à `collapse()` : au-delà, les
    /// composantes restantes sont supposées soutenues (conservateur :
    /// jamais de faux effondrement, au pire un effondrement manqué
    /// jusqu'à la prochaine casse proche). ~700 k visites simples
    /// restent sous la frame sur A13 comme sur A15.
    private static let collapseVisitBudget = 700_000

    /// Transformation de construction : la villa historique (dessinée
    /// en coordonnées locales 240 x 180) est construite à l'échelle
    /// 1,6 avec un décalage, ce qui agrandit réellement la villa, le
    /// garage, la piscine et la terrasse sans réécrire chaque meuble.
    /// Le reste du domaine est construit à l'échelle 1. `fill` et
    /// `putRaw` appliquent la transformation ; les lectures de
    /// construction passent par `buildVoxel`.
    private var buildScale: Float = 1
    private var buildOffsetX = 0
    private var buildOffsetZ = 0
    static let estateScale: Float = 1.6
    static let estateOffsetX = 30
    static let estateOffsetZ = 30

    /// Générateur déterministe pour la décoration (fleurs...), afin que
    /// les trois variantes aient le même jardin.
    private var rngState: UInt32 = 0x2545F491

    var burningCount: Int {
        return fireTimers.count
    }

    init() {
        let count = World.width * World.height * World.depth
        grid = [UInt8](repeating: Mat.air, count: count)
        brickCounts = [UInt16](repeating: 0,
                                count: World.brickWidth * World.brickHeight
                                    * World.brickDepth)
        superCounts = [UInt16](repeating: 0,
                                count: World.superWidth * World.superHeight
                                    * World.superDepth)
        buildVilla(variant: 0)
    }

    // MARK: - Accès grille

    private func index(_ x: Int, _ y: Int, _ z: Int) -> Int {
        return (y * World.depth + z) * World.width + x
    }

    private func inBounds(_ x: Int, _ y: Int, _ z: Int) -> Bool {
        return x >= 0 && x < World.width
            && y >= 0 && y < World.height
            && z >= 0 && z < World.depth
    }

    func voxel(_ x: Int, _ y: Int, _ z: Int) -> UInt8 {
        if y < 0 { return Mat.stone }
        if !inBounds(x, y, z) { return Mat.air }
        return grid[index(x, y, z)]
    }

    /// Écriture de gameplay : maintient les compteurs d'occupation.
    /// Toutes les mutations hors construction passent par ici (ou par
    /// `writeVoxelAtIndex`), sinon le shader pourrait sauter une
    /// brique qu'il croit vide et rendre des voxels invisibles.
    private func writeVoxel(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        let i = index(x, y, z)
        let old = grid[i]
        if old == m { return }
        grid[i] = m
        if occupancyDeferred { return }
        if (old == Mat.air) != (m == Mat.air) {
            let delta = m == Mat.air ? -1 : 1
            let bi = ((y >> 3) * World.brickDepth + (z >> 3))
                * World.brickWidth + (x >> 3)
            brickCounts[bi] = UInt16(Int(brickCounts[bi]) + delta)
            let si = ((y >> 5) * World.superDepth + (z >> 5))
                * World.superWidth + (x >> 5)
            superCounts[si] = UInt16(Int(superCounts[si]) + delta)
        }
    }

    func setVoxel(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        if !inBounds(x, y, z) { return }
        let i = index(x, y, z)
        let old = grid[i]
        if old == Mat.fire && m != Mat.fire {
            fireTimers.removeValue(forKey: i)
        }
        writeVoxel(x, y, z, m)
        if Mat.isSolid(old) && !Mat.isSolid(m) {
            noteRemovedVoxel(x, y, z)
        }
        if m == Mat.fire && old != Mat.fire && fireTimers[i] == nil {
            fireTimers[i] = Float.random(in: 2.5...5.0)
        }
        markDirty(x, y, z)
    }

    /// Écriture de construction, dans les coordonnées locales du
    /// builder courant (échelle/décalage appliqués par `fill`).
    private func putRaw(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        fill(x, x, y, y, z, z, m)
    }

    /// Lecture de construction en coordonnées locales.
    private func buildVoxel(_ x: Int, _ y: Int, _ z: Int) -> UInt8 {
        return voxel(mapBuildX(x), y, mapBuildZ(z))
    }

    private func mapBuildX(_ v: Int) -> Int {
        return buildOffsetX + Int(Float(v) * buildScale)
    }

    private func mapBuildZ(_ v: Int) -> Int {
        return buildOffsetZ + Int(Float(v) * buildScale)
    }

    /// Recalcule les compteurs d'occupation depuis la grille.
    /// Balayage unique de 49 M d'octets en pointeur brut (~dizaines de
    /// ms), uniquement à la construction, au chargement et à la
    /// migration — jamais pendant le gameplay.
    private func rebuildOccupancy() {
        for i in brickCounts.indices { brickCounts[i] = 0 }
        for i in superCounts.indices { superCounts[i] = 0 }
        let w = World.width
        let d = World.depth
        grid.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for y in 0..<World.height {
                let by = y >> 3
                let sy = y >> 5
                for z in 0..<d {
                    let row = base + (y * d + z) * w
                    let brickRow = (by * World.brickDepth + (z >> 3))
                        * World.brickWidth
                    let superRow = (sy * World.superDepth + (z >> 5))
                        * World.superWidth
                    var x = 0
                    while x < w {
                        // Compte les non-air du tronçon de brique (8 en x).
                        var n = 0
                        for k in 0..<8 where row[x + k] != Mat.air {
                            n += 1
                        }
                        if n > 0 {
                            brickCounts[brickRow + (x >> 3)] += UInt16(n)
                            superCounts[superRow + (x >> 5)] += UInt16(n)
                        }
                        x += 8
                    }
                }
            }
        }
    }

    // MARK: - Zones sales (upload GPU partiel)

    private func markDirty(_ x: Int, _ y: Int, _ z: Int) {
        markDirtyBox(x, y, z, x, y, z)
    }

    private func markDirtyBox(_ x0: Int, _ y0: Int, _ z0: Int,
                              _ x1: Int, _ y1: Int, _ z1: Int) {
        let loX = max(0, min(x0, x1))
        let loY = max(0, min(y0, y1))
        let loZ = max(0, min(z0, z1))
        let hiX = min(World.width - 1, max(x0, x1))
        let hiY = min(World.height - 1, max(y0, y1))
        let hiZ = min(World.depth - 1, max(z0, z1))
        if loX > hiX || loY > hiY || loZ > hiZ { return }

        if let d = dirtyBox {
            dirtyBox = (min: (min(d.min.0, loX), min(d.min.1, loY),
                              min(d.min.2, loZ)),
                        max: (max(d.max.0, hiX), max(d.max.1, hiY),
                              max(d.max.2, hiZ)))
        } else {
            dirtyBox = (min: (loX, loY, loZ), max: (hiX, hiY, hiZ))
        }

        // Fusionne avec toute zone qui touche ou chevauche (à 1 voxel
        // près) ; sinon nouvelle zone. Plafond dur : au-delà, tout
        // retombe en une seule boîte union (upload plus gros mais
        // borné, et seulement quand les dégâts sont partout).
        var merged = (min: (loX, loY, loZ), max: (hiX, hiY, hiZ))
        var i = 0
        while i < dirtyBoxes.count {
            let b = dirtyBoxes[i]
            let touches = merged.min.0 <= b.max.0 + 1
                && b.min.0 <= merged.max.0 + 1
                && merged.min.1 <= b.max.1 + 1
                && b.min.1 <= merged.max.1 + 1
                && merged.min.2 <= b.max.2 + 1
                && b.min.2 <= merged.max.2 + 1
            if touches {
                merged = (min: (min(merged.min.0, b.min.0),
                                min(merged.min.1, b.min.1),
                                min(merged.min.2, b.min.2)),
                          max: (max(merged.max.0, b.max.0),
                                max(merged.max.1, b.max.1),
                                max(merged.max.2, b.max.2)))
                dirtyBoxes.remove(at: i)
            } else {
                i += 1
            }
        }
        dirtyBoxes.append(merged)
        if dirtyBoxes.count > World.maxDirtyBoxes, let union = dirtyBox {
            dirtyBoxes = [union]
        }
    }

    func clearDirty() {
        dirtyBox = nil
        dirtyBoxes.removeAll()
    }

    /// Coordonnée voxel (entière) contenant un point en mètres.
    private func voxelCoord(_ p: SIMD3<Float>) -> (Int, Int, Int) {
        let inv = 1.0 / World.voxelSize
        let fx = clampf(p.x * inv, -1000, 1000)
        let fy = clampf(p.y * inv, -1000, 1000)
        let fz = clampf(p.z * inv, -1000, 1000)
        return (Int(fx.rounded(.down)),
                Int(fy.rounded(.down)),
                Int(fz.rounded(.down)))
    }

    func materialAt(_ p: SIMD3<Float>) -> UInt8 {
        let c = voxelCoord(p)
        return voxel(c.0, c.1, c.2)
    }

    func isSolidAt(_ p: SIMD3<Float>) -> Bool {
        return Mat.isSolid(materialAt(p))
    }

    // MARK: - Raycast (DDA voxel)

    struct RayHit {
        var point: SIMD3<Float>
        var normal: SIMD3<Float>
        var voxel: (Int, Int, Int)
        var material: UInt8
        var distance: Float
    }

    func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>,
                 maxDistance: Float) -> RayHit? {
        let len = simd_length(direction)
        if !len.isFinite || len < 0.000001 { return nil }
        if !maxDistance.isFinite || maxDistance < 0 { return nil }
        if !origin.x.isFinite || !origin.y.isFinite || !origin.z.isFinite {
            return nil
        }
        let dir = direction / len

        // Travail en unités voxel : origine mise à l'échelle, direction
        // inchangée (normalisée), distances converties à la fin.
        let inv = 1.0 / World.voxelSize
        let o = origin * inv
        var vx = Int(clampf(o.x, -10000, 10000).rounded(.down))
        var vy = Int(clampf(o.y, -10000, 10000).rounded(.down))
        var vz = Int(clampf(o.z, -10000, 10000).rounded(.down))

        // Départ déjà dans un solide : impact immédiat.
        let startMat = voxel(vx, vy, vz)
        if Mat.isSolid(startMat) {
            var n = SIMD3<Float>(0, 1, 0)
            let ax = abs(dir.x)
            let ay = abs(dir.y)
            let az = abs(dir.z)
            if ax >= ay && ax >= az {
                n = SIMD3(dir.x > 0 ? -1 : 1, 0, 0)
            } else if az >= ay {
                n = SIMD3(0, 0, dir.z > 0 ? -1 : 1)
            } else {
                n = SIMD3(0, dir.y > 0 ? -1 : 1, 0)
            }
            return RayHit(point: origin, normal: n, voxel: (vx, vy, vz),
                          material: startMat, distance: 0)
        }

        let stepX = dir.x > 0 ? 1 : -1
        let stepY = dir.y > 0 ? 1 : -1
        let stepZ = dir.z > 0 ? 1 : -1

        let tDeltaX = dir.x != 0 ? abs(1.0 / dir.x) : Float.infinity
        let tDeltaY = dir.y != 0 ? abs(1.0 / dir.y) : Float.infinity
        let tDeltaZ = dir.z != 0 ? abs(1.0 / dir.z) : Float.infinity

        var tMaxX = Float.infinity
        var tMaxY = Float.infinity
        var tMaxZ = Float.infinity
        if dir.x > 0 {
            tMaxX = (Float(vx + 1) - o.x) * tDeltaX
        } else if dir.x < 0 {
            tMaxX = (o.x - Float(vx)) * tDeltaX
        }
        if dir.y > 0 {
            tMaxY = (Float(vy + 1) - o.y) * tDeltaY
        } else if dir.y < 0 {
            tMaxY = (o.y - Float(vy)) * tDeltaY
        }
        if dir.z > 0 {
            tMaxZ = (Float(vz + 1) - o.z) * tDeltaZ
        } else if dir.z < 0 {
            tMaxZ = (o.z - Float(vz)) * tDeltaZ
        }

        let maxT = min(maxDistance, 1000) * inv   // en unités voxel
        var t: Float = 0
        var normal = SIMD3<Float>(0, 1, 0)
        // Borne dure d'itérations : au pire ~3 faces par voxel traversé.
        var remaining = Int(maxT * 3.0) + 16
        if remaining > 20000 { remaining = 20000 }

        while remaining > 0 {
            remaining -= 1
            if tMaxX <= tMaxY && tMaxX <= tMaxZ {
                vx += stepX
                t = tMaxX
                tMaxX += tDeltaX
                normal = SIMD3(Float(-stepX), 0, 0)
            } else if tMaxY <= tMaxZ {
                vy += stepY
                t = tMaxY
                tMaxY += tDeltaY
                normal = SIMD3(0, Float(-stepY), 0)
            } else {
                vz += stepZ
                t = tMaxZ
                tMaxZ += tDeltaZ
                normal = SIMD3(0, 0, Float(-stepZ))
            }
            if t > maxT { return nil }
            let m = voxel(vx, vy, vz)
            if Mat.isSolid(m) {
                let dist = t * World.voxelSize
                return RayHit(point: origin + dir * dist, normal: normal,
                              voxel: (vx, vy, vz), material: m, distance: dist)
            }
        }
        return nil
    }

    // MARK: - Destruction / construction

    @discardableResult
    func destroySphere(centerVoxel: SIMD3<Float>, radius: Float,
                       maxHardness: Int, power: Float,
                       igniteRim: Bool)
        -> (destroyed: Int, particles: [Particle], chunks: [RubbleChunk]) {
        if !radius.isFinite || radius <= 0 {
            return (destroyed: 0, particles: [], chunks: [])
        }
        let radius = min(radius, 400)
        let centerVoxel = SIMD3(clampf(centerVoxel.x, -1000, 1000),
                                clampf(centerVoxel.y, -1000, 1000),
                                clampf(centerVoxel.z, -1000, 1000))
        let reach = radius + (igniteRim ? 2.0 : 0.0)
        let x0 = max(0, Int((centerVoxel.x - reach - 1).rounded(.down)))
        let x1 = min(World.width - 1, Int((centerVoxel.x + reach + 1).rounded(.up)))
        let y0 = max(2, Int((centerVoxel.y - reach - 1).rounded(.down)))
        let y1 = min(World.height - 1, Int((centerVoxel.y + reach + 1).rounded(.up)))
        let z0 = max(0, Int((centerVoxel.z - reach - 1).rounded(.down)))
        let z1 = min(World.depth - 1, Int((centerVoxel.z + reach + 1).rounded(.up)))
        if x0 > x1 || y0 > y1 || z0 > z1 {
            return (destroyed: 0, particles: [], chunks: [])
        }

        var destroyedIdx: [Int] = []
        var destroyedMat: [UInt8] = []
        var loX = x1, loY = y1, loZ = z1
        var hiX = x0, hiY = y0, hiZ = z0
        let r2 = radius * radius
        let rim2 = (radius + 1.6) * (radius + 1.6)

        for y in y0...y1 {
            for z in z0...z1 {
                for x in x0...x1 {
                    let dx = Float(x) + 0.5 - centerVoxel.x
                    let dy = Float(y) + 0.5 - centerVoxel.y
                    let dz = Float(z) + 0.5 - centerVoxel.z
                    let d2 = dx * dx + dy * dy + dz * dz
                    if d2 > rim2 { continue }
                    let i = index(x, y, z)
                    let m = grid[i]
                    if d2 <= r2 {
                        if Mat.isSolid(m) && Mat.hardness(m) <= maxHardness {
                            writeVoxel(x, y, z, Mat.air)
                            destroyedIdx.append(i)
                            destroyedMat.append(m)
                            if x < loX { loX = x }
                            if y < loY { loY = y }
                            if z < loZ { loZ = z }
                            if x > hiX { hiX = x }
                            if y > hiY { hiY = y }
                            if z > hiZ { hiZ = z }
                        }
                    } else if igniteRim && Mat.isFlammable(m) {
                        if Float.random(in: 0...1) < 0.75 {
                            igniteVoxel(x, y, z)
                        }
                    }
                }
            }
        }

        let destroyed = destroyedIdx.count
        if destroyed == 0 { return (destroyed: 0, particles: [], chunks: []) }
        markDirtyBox(loX, loY, loZ, hiX, hiY, hiZ)
        // Graines de l'effondrement localisé : voisins solides des
        // voxels retirés, examinés au prochain collapse().
        for i in destroyedIdx {
            let vx = i % World.width
            let tmp = i / World.width
            noteRemovedVoxel(vx, tmp / World.depth, tmp % World.depth)
        }

        // Morceaux dynamiques : ils retombent et deviennent des gravats
        // persistants. Plafonds : 150 morceaux, ~4200 voxels déposés,
        // compaction 0,55 (un tas est plus dense que le mur d'origine).
        let wantedChunks = min(150, max(6, destroyed / 14))
        let depositTotal = destroyed <= 400
            ? destroyed
            : min(4200, Int(Float(destroyed) * 0.55))
        let perChunk = max(1, depositTotal / wantedChunks)
        var chunks: [RubbleChunk] = []
        chunks.reserveCapacity(wantedChunks)
        // Poussière d'impact aux couleurs du matériau, sobre et courte.
        let wantedDust = min(180, destroyed / 3 + 12)
        var particles: [Particle] = []
        particles.reserveCapacity(wantedDust)
        let strideF = Float(destroyed) / Float(max(wantedChunks, wantedDust))
        var cursor = Float.random(in: 0...max(0.0, strideF - 1.0))
        var produced = 0
        while produced < max(wantedChunks, wantedDust) {
            var pick = Int(cursor)
            if pick >= destroyed { pick = destroyed - 1 }
            let i = destroyedIdx[pick]
            let m = destroyedMat[pick]
            let vx = i % World.width
            let tmp = i / World.width
            let vz = tmp % World.depth
            let vy = tmp / World.depth
            let center = SIMD3<Float>(Float(vx) + 0.5, Float(vy) + 0.5, Float(vz) + 0.5)
            var radial = center - centerVoxel
            let rl = simd_length(radial)
            if rl > 0.001 {
                radial = radial / rl
            } else {
                radial = SIMD3(0, 1, 0)
            }
            if produced < wantedChunks {
                var vel = radial * (power * Float.random(in: 0.35...0.95))
                vel.x += Float.random(in: -0.22...0.22) * power
                vel.y += Float.random(in: 0.05...0.40) * power
                vel.z += Float.random(in: -0.22...0.22) * power
                chunks.append(RubbleChunk(
                    pos: center * World.voxelSize,
                    vel: vel,
                    material: m,
                    size: clampf(0.10 * pow(Float(perChunk), 1.0 / 3.0) * 1.35,
                                 0.13, 0.38),
                    voxelCount: perChunk,
                    yaw: Float.random(in: 0...6.28),
                    pitch: Float.random(in: 0...6.28),
                    spinYaw: Float.random(in: -4...4),
                    spinPitch: Float.random(in: -4...4)))
            }
            if produced < wantedDust {
                var dustColor = Mat.color(m)
                dustColor.w = 0.55
                let life = Float.random(in: 0.35...0.9)
                particles.append(Particle(
                    pos: center * World.voxelSize,
                    vel: radial * (power * Float.random(in: 0.25...0.7))
                        + SIMD3(0, Float.random(in: 0.2...0.9), 0),
                    life: life,
                    maxLife: life,
                    size: Float.random(in: 0.04...0.10),
                    color: dustColor,
                    gravity: 5))
            }
            cursor += strideF
            produced += 1
        }
        return (destroyed: destroyed, particles: particles, chunks: chunks)
    }

    @discardableResult
    func placeBrush(centerVoxel: (Int, Int, Int), material: UInt8,
                    radius: Float, avoidingPlayer: SIMD3<Float>) -> Int {
        if material == Mat.air || !radius.isFinite || radius < 0 { return 0 }
        let r = Int(min(radius, 400).rounded(.up))
        let x0 = max(0, centerVoxel.0 - r)
        let x1 = min(World.width - 1, centerVoxel.0 + r)
        let y0 = max(0, centerVoxel.1 - r)
        let y1 = min(World.height - 1, centerVoxel.1 + r)
        let z0 = max(0, centerVoxel.2 - r)
        let z1 = min(World.depth - 1, centerVoxel.2 + r)
        if x0 > x1 || y0 > y1 || z0 > z1 { return 0 }
        let r2 = radius * radius

        // Boîte du joueur en mètres (pieds, demi-largeur 0,3, hauteur 1,8).
        let pMinX = avoidingPlayer.x - 0.3
        let pMaxX = avoidingPlayer.x + 0.3
        let pMinY = avoidingPlayer.y
        let pMaxY = avoidingPlayer.y + 1.8
        let pMinZ = avoidingPlayer.z - 0.3
        let pMaxZ = avoidingPlayer.z + 0.3

        var placed = 0
        var loX = x1, loY = y1, loZ = z1
        var hiX = x0, hiY = y0, hiZ = z0
        for y in y0...y1 {
            for z in z0...z1 {
                for x in x0...x1 {
                    let dx = Float(x - centerVoxel.0)
                    let dy = Float(y - centerVoxel.1)
                    let dz = Float(z - centerVoxel.2)
                    let dist2 = dx * dx + dy * dy + dz * dz
                    if dist2 > r2 && dist2 > 0 {
                        continue
                    }
                    let i = index(x, y, z)
                    let m = grid[i]
                    if m != Mat.air && m != Mat.water { continue }
                    // Intersection voxel / boîte joueur.
                    let vMinX = Float(x) * World.voxelSize
                    let vMinY = Float(y) * World.voxelSize
                    let vMinZ = Float(z) * World.voxelSize
                    if vMinX < pMaxX && vMinX + World.voxelSize > pMinX
                        && vMinY < pMaxY && vMinY + World.voxelSize > pMinY
                        && vMinZ < pMaxZ && vMinZ + World.voxelSize > pMinZ {
                        continue
                    }
                    writeVoxel(x, y, z, material)
                    if material == Mat.fire && fireTimers[i] == nil {
                        fireTimers[i] = Float.random(in: 2.5...5.0)
                    }
                    placed += 1
                    if x < loX { loX = x }
                    if y < loY { loY = y }
                    if z < loZ { loZ = z }
                    if x > hiX { hiX = x }
                    if y > hiY { hiY = y }
                    if z > hiZ { hiZ = z }
                }
            }
        }
        if placed > 0 {
            markDirtyBox(loX, loY, loZ, hiX, hiY, hiZ)
        }
        return placed
    }

    // MARK: - Feu

    /// Enflamme un voxel inflammable (ou ravive un voxel déjà en feu).
    private func igniteVoxel(_ x: Int, _ y: Int, _ z: Int) {
        if !inBounds(x, y, z) { return }
        let i = index(x, y, z)
        let m = grid[i]
        if m == Mat.fire {
            if fireTimers[i] == nil {
                fireTimers[i] = Float.random(in: 2.5...5.0)
            }
            return
        }
        if !Mat.isFlammable(m) { return }
        if fireTimers.count >= World.maxBurning { return }
        writeVoxel(x, y, z, Mat.fire)
        // Le feu ne soutient rien : ce qui reposait dessus peut tomber.
        noteRemovedVoxel(x, y, z)
        switch m {
        case Mat.leaves, Mat.hedge, Mat.fabric, Mat.carpet:
            fireTimers[i] = Float.random(in: 1.5...3.5)
        case Mat.books:
            fireTimers[i] = Float.random(in: 2.0...4.0)
        default:
            fireTimers[i] = Float.random(in: 3.5...7.0)
        }
        markDirty(x, y, z)
    }

    func igniteSphere(centerVoxel: SIMD3<Float>, radius: Float) {
        if !radius.isFinite || radius < 0 { return }
        let radius = min(radius, 400)
        let centerVoxel = SIMD3(clampf(centerVoxel.x, -1000, 1000),
                                clampf(centerVoxel.y, -1000, 1000),
                                clampf(centerVoxel.z, -1000, 1000))
        let x0 = max(0, Int((centerVoxel.x - radius - 1).rounded(.down)))
        let x1 = min(World.width - 1, Int((centerVoxel.x + radius + 1).rounded(.up)))
        let y0 = max(0, Int((centerVoxel.y - radius - 1).rounded(.down)))
        let y1 = min(World.height - 1, Int((centerVoxel.y + radius + 1).rounded(.up)))
        let z0 = max(0, Int((centerVoxel.z - radius - 1).rounded(.down)))
        let z1 = min(World.depth - 1, Int((centerVoxel.z + radius + 1).rounded(.up)))
        if x0 > x1 || y0 > y1 || z0 > z1 { return }
        let r2 = radius * radius
        for y in y0...y1 {
            for z in z0...z1 {
                for x in x0...x1 {
                    let dx = Float(x) + 0.5 - centerVoxel.x
                    let dy = Float(y) + 0.5 - centerVoxel.y
                    let dz = Float(z) + 0.5 - centerVoxel.z
                    if dx * dx + dy * dy + dz * dz <= r2 {
                        igniteVoxel(x, y, z)
                    }
                }
            }
        }
    }

    @discardableResult
    func updateFire(dt: Float) -> (burnedOut: Int, flamePositions: [SIMD3<Float>]) {
        var burnedOut = 0
        if dt > 0 && !fireTimers.isEmpty {
            fireAccumulator += dt
            var ticks = 0
            while fireAccumulator >= 0.35 && ticks < 4 {
                fireAccumulator -= 0.35
                ticks += 1
                burnedOut += fireTick(tickDt: 0.35)
                if fireTimers.isEmpty {
                    fireAccumulator = 0
                    break
                }
            }
            if fireAccumulator >= 0.35 {
                // Gros retard (hitch) : on jette le surplus plutôt que de
                // rattraper des dizaines de ticks d'un coup.
                fireAccumulator = 0
            }
        }

        var flames: [SIMD3<Float>] = []
        if !fireTimers.isEmpty {
            let keys = Array(fireTimers.keys)
            let wanted = min(40, keys.count)
            flames.reserveCapacity(wanted)
            let strideF = Float(keys.count) / Float(wanted)
            var cursor: Float = 0
            var produced = 0
            while produced < wanted {
                var pick = Int(cursor)
                if pick >= keys.count { pick = keys.count - 1 }
                let i = keys[pick]
                let vx = i % World.width
                let tmp = i / World.width
                let vz = tmp % World.depth
                let vy = tmp / World.depth
                flames.append(SIMD3(
                    (Float(vx) + Float.random(in: 0.25...0.75)) * World.voxelSize,
                    (Float(vy) + Float.random(in: 0.4...1.0)) * World.voxelSize,
                    (Float(vz) + Float.random(in: 0.25...0.75)) * World.voxelSize))
                cursor += strideF
                produced += 1
            }
        }
        return (burnedOut: burnedOut, flamePositions: flames)
    }

    /// Un tick de propagation/extinction. Retourne le nombre de voxels
    /// consumés pendant ce tick.
    private func fireTick(tickDt: Float) -> Int {
        var burnedOut = 0
        let burning = Array(fireTimers.keys)
        var toIgnite: [Int] = []

        for i in burning {
            if grid[i] != Mat.fire {
                // Remplacé/détruit de l'extérieur entre-temps.
                fireTimers.removeValue(forKey: i)
                continue
            }
            let vx = i % World.width
            let tmp = i / World.width
            let vz = tmp % World.depth
            let vy = tmp / World.depth

            // Propagation aux 6 voisins (le feu monte plus facilement).
            let nx = [vx - 1, vx + 1, vx, vx, vx, vx]
            let ny = [vy, vy, vy - 1, vy + 1, vy, vy]
            let nz = [vz, vz, vz, vz, vz - 1, vz + 1]
            for k in 0..<6 {
                let x = nx[k], y = ny[k], z = nz[k]
                if !inBounds(x, y, z) { continue }
                let m = grid[index(x, y, z)]
                if !Mat.isFlammable(m) { continue }
                var p: Float = 0.14
                switch m {
                case Mat.leaves, Mat.hedge:
                    p = 0.34
                case Mat.fabric, Mat.carpet, Mat.books:
                    p = 0.26
                case Mat.wood, Mat.woodDark, Mat.trunk:
                    p = 0.11
                default:
                    p = 0.14
                }
                if k == 3 { p *= 1.9 }        // vers le haut
                if k == 2 { p *= 0.45 }       // vers le bas
                if Float.random(in: 0...1) < p {
                    toIgnite.append(index(x, y, z))
                }
            }

            let left = (fireTimers[i] ?? 0) - tickDt
            if left <= 0 {
                // Cendre persistante si le voxel brûlé était soutenu,
                // sinon le feu consume tout (rien à déposer en l'air).
                let belowSolid = vy > 0 && Mat.isSolid(grid[i - World.width * World.depth])
                let remains = (belowSolid && Float.random(in: 0...1) < 0.38)
                    ? Mat.ash : Mat.air
                writeVoxel(vx, vy, vz, remains)
                if remains == Mat.air {
                    noteRemovedVoxel(vx, vy, vz)
                }
                fireTimers.removeValue(forKey: i)
                markDirty(vx, vy, vz)
                burnedOut += 1
            } else {
                fireTimers[i] = left
            }
        }

        for i in toIgnite {
            if fireTimers.count >= World.maxBurning { break }
            let vx = i % World.width
            let tmp = i / World.width
            let vz = tmp % World.depth
            let vy = tmp / World.depth
            igniteVoxel(vx, vy, vz)
        }
        return burnedOut
    }

    func fireLightPositions(limit: Int) -> [SIMD4<Float>] {
        if limit <= 0 || fireTimers.isEmpty { return [] }
        let keys = Array(fireTimers.keys)
        let wanted = min(limit, keys.count)
        var lights: [SIMD4<Float>] = []
        lights.reserveCapacity(wanted)
        let strideF = Float(keys.count) / Float(wanted)
        var cursor: Float = 0
        var produced = 0
        while produced < wanted {
            var pick = Int(cursor)
            if pick >= keys.count { pick = keys.count - 1 }
            let i = keys[pick]
            let vx = i % World.width
            let tmp = i / World.width
            let vz = tmp % World.depth
            let vy = tmp / World.depth
            lights.append(SIMD4(
                (Float(vx) + 0.5) * World.voxelSize,
                (Float(vy) + 0.5) * World.voxelSize,
                (Float(vz) + 0.5) * World.voxelSize,
                Float.random(in: 0.85...1.15)))
            cursor += strideF
            produced += 1
        }
        return lights
    }

    // MARK: - Effondrement structurel localisé
    //
    // Ancien algorithme : flood-fill depuis le sol sur toute la carte,
    // puis balayage complet pour retirer les non-connectés. Sur
    // 49 M de voxels, ce serait des dizaines de ms à chaque casse.
    //
    // Nouvel algorithme : chaque voxel solide retiré (casse, explosion,
    // feu) enregistre ses voisins solides comme graines. collapse()
    // n'examine que les composantes connexes touchant une graine :
    // DFS qui plonge d'abord vers le bas (le soutien se trouve presque
    // toujours sous la graine) et s'arrête dès qu'elle atteint le sol
    // (y <= 4, couche de surface : herbe, rue, dalles au sol). Une
    // composante encore debout coûte donc une descente de quelques
    // dizaines de voxels, pas un balayage du bâtiment. Seule une
    // composante réellement flottante est explorée en entier — c'est
    // elle qu'on retire, sa taille borne le travail. Budget global de
    // visites en garde-fou : au-delà, on suppose soutenu plutôt que de
    // geler une frame (jamais de faux effondrement).
    //
    // Conséquence assumée : une structure flottante construite en
    // sandbox loin de toute casse reste en l'air jusqu'à ce qu'on
    // casse quelque chose qui la touche. C'est plutôt un cadeau pour
    // les constructeurs, et le comportement en mission est inchangé :
    // couper un pilier fait toujours tomber ce qu'il portait.

    /// Enregistre les voisins solides d'un voxel qui vient de cesser
    /// d'être solide, comme graines du prochain effondrement.
    private func noteRemovedVoxel(_ x: Int, _ y: Int, _ z: Int) {
        addDisturbanceSeed(x - 1, y, z)
        addDisturbanceSeed(x + 1, y, z)
        addDisturbanceSeed(x, y - 1, z)
        addDisturbanceSeed(x, y + 1, z)
        addDisturbanceSeed(x, y, z - 1)
        addDisturbanceSeed(x, y, z + 1)
    }

    private func addDisturbanceSeed(_ x: Int, _ y: Int, _ z: Int) {
        if !inBounds(x, y, z) { return }
        let i = index(x, y, z)
        if !Mat.isSolid(grid[i]) { return }
        if disturbanceSeeds.count < World.maxDisturbanceSeeds {
            disturbanceSeeds.append(i)
        } else if i & 7 == 0 {
            // Réservoir déterministe : garde un échantillon réparti
            // même après une très grosse explosion.
            disturbanceSeeds[i % World.maxDisturbanceSeeds] = i
        }
    }

    @discardableResult
    func collapse() -> (removed: Int, particles: [Particle], chunks: [RubbleChunk]) {
        if disturbanceSeeds.isEmpty {
            return (removed: 0, particles: [], chunks: [])
        }
        let rawSeeds = disturbanceSeeds
        disturbanceSeeds.removeAll(keepingCapacity: true)

        let total = World.width * World.height * World.depth
        if collapseVisited.count != (total + 7) / 8 {
            collapseVisited = [UInt8](repeating: 0, count: (total + 7) / 8)
        }

        // Déduplication des graines via le bitset (une explosion en
        // produit des milliers, souvent les mêmes voxels).
        var seeds: [Int] = []
        seeds.reserveCapacity(min(rawSeeds.count, 65_536))
        for i in rawSeeds {
            if i < 0 || i >= total { continue }
            if !Mat.isSolid(grid[i]) { continue }
            let byte = i >> 3
            let mask = UInt8(1) << UInt8(i & 7)
            if collapseVisited[byte] & mask != 0 { continue }
            collapseVisited[byte] |= mask
            seeds.append(i)
        }
        for i in seeds {
            collapseVisited[i >> 3] &= ~(UInt8(1) << UInt8(i & 7))
        }

        let w = World.width
        let d = World.depth
        var visitedList: [Int] = []
        visitedList.reserveCapacity(65_536)
        var removedIdx: [Int] = []
        var removedMat: [UInt8] = []
        var loX = w - 1, loY = World.height - 1, loZ = d - 1
        var hiX = 0, hiY = 0, hiZ = 0
        var budget = World.collapseVisitBudget

        // Coordonnées packées dans un Int : x 10 bits, z 10 bits, y le
        // reste (704 et 544 < 1024). Évite divisions/modulos par voxel.
        for seed in seeds {
            if budget <= 0 { break }
            if collapseVisited[seed >> 3]
                & (UInt8(1) << UInt8(seed & 7)) != 0 { continue }
            if !Mat.isSolid(grid[seed]) { continue }

            let seedX = seed % w
            let seedTmp = seed / w
            let seedZ = seedTmp % d
            let seedY = seedTmp / d
            var stack: [Int] = [(seedY << 20) | (seedZ << 10) | seedX]
            collapseVisited[seed >> 3] |= UInt8(1) << UInt8(seed & 7)
            visitedList.append(seed)
            var component: [Int] = []
            var grounded = false

            while let packed = stack.popLast() {
                component.append(packed)
                budget -= 1
                if budget < 0 {
                    // Budget épuisé : supposé soutenu, on ne retire rien.
                    grounded = true
                    break
                }
                let x = packed & 1023
                let z = (packed >> 10) & 1023
                let y = packed >> 20
                if y <= 4 {
                    // Sol atteint : la composante tient.
                    grounded = true
                    break
                }
                // Voisins empilés dans l'ordre inverse de priorité :
                // le bas est dépilé en premier (plongée vers le sol),
                // puis les côtés, puis le haut.
                // +y
                if y < World.height - 1 {
                    let n = packed + (1 << 20)
                    let ni = ((y + 1) * d + z) * w + x
                    if collapseVisited[ni >> 3]
                        & (UInt8(1) << UInt8(ni & 7)) == 0
                        && Mat.isSolid(grid[ni]) {
                        collapseVisited[ni >> 3] |= UInt8(1) << UInt8(ni & 7)
                        visitedList.append(ni)
                        stack.append(n)
                    }
                }
                // +x
                if x < w - 1 {
                    let ni = (y * d + z) * w + x + 1
                    if collapseVisited[ni >> 3]
                        & (UInt8(1) << UInt8(ni & 7)) == 0
                        && Mat.isSolid(grid[ni]) {
                        collapseVisited[ni >> 3] |= UInt8(1) << UInt8(ni & 7)
                        visitedList.append(ni)
                        stack.append(packed + 1)
                    }
                }
                // -x
                if x > 0 {
                    let ni = (y * d + z) * w + x - 1
                    if collapseVisited[ni >> 3]
                        & (UInt8(1) << UInt8(ni & 7)) == 0
                        && Mat.isSolid(grid[ni]) {
                        collapseVisited[ni >> 3] |= UInt8(1) << UInt8(ni & 7)
                        visitedList.append(ni)
                        stack.append(packed - 1)
                    }
                }
                // +z
                if z < d - 1 {
                    let ni = (y * d + z + 1) * w + x
                    if collapseVisited[ni >> 3]
                        & (UInt8(1) << UInt8(ni & 7)) == 0
                        && Mat.isSolid(grid[ni]) {
                        collapseVisited[ni >> 3] |= UInt8(1) << UInt8(ni & 7)
                        visitedList.append(ni)
                        stack.append(packed + (1 << 10))
                    }
                }
                // -z
                if z > 0 {
                    let ni = (y * d + z - 1) * w + x
                    if collapseVisited[ni >> 3]
                        & (UInt8(1) << UInt8(ni & 7)) == 0
                        && Mat.isSolid(grid[ni]) {
                        collapseVisited[ni >> 3] |= UInt8(1) << UInt8(ni & 7)
                        visitedList.append(ni)
                        stack.append(packed - (1 << 10))
                    }
                }
                // -y (dépilé en premier)
                if y > 0 {
                    let ni = ((y - 1) * d + z) * w + x
                    if collapseVisited[ni >> 3]
                        & (UInt8(1) << UInt8(ni & 7)) == 0
                        && Mat.isSolid(grid[ni]) {
                        collapseVisited[ni >> 3] |= UInt8(1) << UInt8(ni & 7)
                        visitedList.append(ni)
                        stack.append(packed - (1 << 20))
                    }
                }
            }

            if grounded { continue }
            // Composante flottante explorée en entier : elle tombe.
            for packed in component {
                let x = packed & 1023
                let z = (packed >> 10) & 1023
                let y = packed >> 20
                let i = (y * d + z) * w + x
                removedIdx.append(i)
                removedMat.append(grid[i])
                writeVoxel(x, y, z, Mat.air)
                if x < loX { loX = x }
                if y < loY { loY = y }
                if z < loZ { loZ = z }
                if x > hiX { hiX = x }
                if y > hiY { hiY = y }
                if z > hiZ { hiZ = z }
            }
        }

        // Nettoyage du bitset : uniquement les bits posés.
        for i in visitedList {
            collapseVisited[i >> 3] &= ~(UInt8(1) << UInt8(i & 7))
        }

        let removed = removedIdx.count
        if removed == 0 { return (removed: 0, particles: [], chunks: []) }
        markDirtyBox(loX, loY, loZ, hiX, hiY, hiZ)

        // Les morceaux effondrés tombent puis restent en tas de gravats.
        // Plafonds inchangés : 260 morceaux dynamiques, ~9000 voxels
        // déposés, compaction 0,5. Échantillonnage régulier sur la
        // composante retirée (plus de réservoir sur toute la carte).
        let wantedChunks = min(260, max(12, removed / 90))
        let depositTotal = removed <= 600
            ? removed
            : min(9000, Int(Float(removed) * 0.5))
        let perChunk = max(1, depositTotal / max(1, wantedChunks))
        var chunks: [RubbleChunk] = []
        chunks.reserveCapacity(wantedChunks)
        let chunkStride = Float(removed) / Float(max(1, wantedChunks))
        var chunkCursor: Float = 0
        for _ in 0..<wantedChunks {
            var pick = Int(chunkCursor)
            if pick >= removed { pick = removed - 1 }
            let i = removedIdx[pick]
            let vx = i % w
            let tmp = i / w
            let vz = tmp % d
            let vy = tmp / d
            chunks.append(RubbleChunk(
                pos: SIMD3((Float(vx) + 0.5) * World.voxelSize,
                           (Float(vy) + 0.5) * World.voxelSize,
                           (Float(vz) + 0.5) * World.voxelSize),
                vel: SIMD3(Float.random(in: -0.45...0.45),
                           Float.random(in: -0.6...0.1),
                           Float.random(in: -0.45...0.45)),
                material: removedMat[pick],
                size: clampf(0.10 * pow(Float(perChunk), 1.0 / 3.0) * 1.35,
                             0.14, 0.42),
                voxelCount: perChunk,
                yaw: Float.random(in: 0...6.28),
                pitch: Float.random(in: 0...6.28),
                spinYaw: Float.random(in: -2.5...2.5),
                spinPitch: Float.random(in: -2.5...2.5)))
            chunkCursor += chunkStride
        }

        // Poussière d'effondrement, plafonnée et courte.
        let wantedDust = min(320, removed / 40 + 20)
        var particles: [Particle] = []
        particles.reserveCapacity(wantedDust)
        let dustStride = Float(removed) / Float(max(1, wantedDust))
        var dustCursor: Float = 0
        for _ in 0..<wantedDust {
            var pick = Int(dustCursor)
            if pick >= removed { pick = removed - 1 }
            let i = removedIdx[pick]
            let vx = i % w
            let tmp = i / w
            let vz = tmp % d
            let vy = tmp / d
            var dustColor = Mat.color(removedMat[pick])
            dustColor.w = 0.5
            let life = Float.random(in: 0.8...1.8)
            particles.append(Particle(
                pos: SIMD3((Float(vx) + 0.5) * World.voxelSize,
                           (Float(vy) + 0.5) * World.voxelSize,
                           (Float(vz) + 0.5) * World.voxelSize),
                vel: SIMD3(Float.random(in: -0.5...0.5),
                           Float.random(in: -0.2...0.6),
                           Float.random(in: -0.5...0.5)),
                life: life,
                maxLife: life,
                size: Float.random(in: 0.08...0.20),
                color: dustColor,
                gravity: 3.5))
            dustCursor += dustStride
        }
        return (removed: removed, particles: particles, chunks: chunks)
    }

    // MARK: - Gravats persistants

    /// Matériau déposé pour un morceau tombé. Non brûlé : variante
    /// gravats à texture d'origine, pour TOUS les matériaux (brique,
    /// béton, bois, marbre, verre...), pas seulement quelques-uns.
    /// Brûlé (feu/cendre) : cendre. La variante garde le motif shader
    /// de l'original mais dureté 1 et jamais inflammable.
    private func depositedMaterial(for original: UInt8) -> UInt8 {
        return Mat.rubbleVariant(for: original)
    }

    /// Hauteur de pose dans une colonne : premier voxel libre au-dessus
    /// du solide le plus haut, en cherchant depuis `fromY` vers le bas
    /// (pour déposer sur un toit si le morceau y a atterri, pas dessous).
    private func depositSurfaceY(x: Int, z: Int, fromY: Int) -> Int? {
        if x < 0 || x >= World.width || z < 0 || z >= World.depth { return nil }
        var y = min(fromY, World.height - 2)
        while y >= 0 {
            // Saut de brique vide : une colonne d'air au-dessus d'un
            // toit ou d'un jardin se traverse en quelques lectures
            // au lieu de descendre voxel par voxel.
            let bi = ((y >> 3) * World.brickDepth + (z >> 3))
                * World.brickWidth + (x >> 3)
            if brickCounts[bi] == 0 {
                y = (y & ~7) - 1
                continue
            }
            if Mat.isSolid(grid[index(x, y, z)]) {
                return y + 1
            }
            y -= 1
        }
        return 0
    }

    /// Dépose un tas de gravats autour du point d'atterrissage. Le score
    /// favorise le centre mais pénalise la hauteur : le tas monte en
    /// cône, s'étale quand il devient haut, sans tapis plat ni colonne.
    /// Évite le corps du joueur, la zone de fuite et le butin non pris.
    @discardableResult
    func depositRubble(center: SIMD3<Float>, material: UInt8,
                       voxelCount: Int, avoidingPlayer: SIMD3<Float>) -> Int {
        if voxelCount <= 0 { return 0 }
        if !center.x.isFinite || !center.y.isFinite || !center.z.isFinite {
            return 0
        }
        let c = voxelCoord(center)
        let landingY = clampf(Float(c.1), 0, Float(World.height - 2))
        let fromY = Int(landingY) + 3
        var placed = 0
        var loX = World.width - 1, loY = World.height - 1, loZ = World.depth - 1
        var hiX = 0, hiY = 0, hiZ = 0
        // Positions du butin non pris, sorties de la boucle chaude
        // (28 candidats x voxelCount itérations).
        var lootSpots: [SIMD3<Float>] = []
        for item in loot where !item.taken {
            lootSpots.append(item.pos)
        }

        for _ in 0..<voxelCount {
            var best: (x: Int, y: Int, z: Int)? = nil
            var bestScore = Float.greatestFiniteMagnitude
            // 28 candidats : centre + anneaux aléatoires pondérés.
            for candidate in 0..<28 {
                let dx: Int
                let dz: Int
                if candidate == 0 {
                    dx = 0; dz = 0
                } else {
                    let r = Float.random(in: 0...1)
                    let radius = r < 0.5 ? 1 : (r < 0.85 ? 2 : 4)
                    dx = Int.random(in: -radius...radius)
                    dz = Int.random(in: -radius...radius)
                }
                let x = c.0 + dx
                let z = c.2 + dz
                guard let y = depositSurfaceY(x: x, z: z, fromY: fromY) else {
                    continue
                }
                if y < 2 || y >= World.height - 1 { continue }
                if Float(y) > landingY + 18 { continue }
                let existing = grid[index(x, y, z)]
                if existing != Mat.air && existing != Mat.water
                    && existing != Mat.fire {
                    continue
                }
                // Pas dans le joueur (pieds + hauteur 1,8 m).
                let px = Float(x) * World.voxelSize
                let py = Float(y) * World.voxelSize
                let pz = Float(z) * World.voxelSize
                if px < avoidingPlayer.x + 0.34
                    && px + World.voxelSize > avoidingPlayer.x - 0.34
                    && py < avoidingPlayer.y + 1.85
                    && py + World.voxelSize > avoidingPlayer.y - 0.05
                    && pz < avoidingPlayer.z + 0.34
                    && pz + World.voxelSize > avoidingPlayer.z - 0.34 {
                    continue
                }
                // Pas sur la zone de fuite ni sur un butin au sol.
                let escDx = px + 0.05 - escapeCenter.x
                let escDz = pz + 0.05 - escapeCenter.z
                if escDx * escDx + escDz * escDz < 4.0 && y < 14 { continue }
                var onLoot = false
                for spotPos in lootSpots {
                    let lx = px + 0.05 - spotPos.x
                    let lz = pz + 0.05 - spotPos.z
                    if lx * lx + lz * lz < 0.64
                        && abs(py - spotPos.y) < 1.2 {
                        onLoot = true
                        break
                    }
                }
                if onLoot { continue }
                // Coefficients calibrés par simulation : tas en cône
                // (masse ~0,3 m, explosion ~0,5 m, gros effondrement
                // ~1,5 m) sans colonne ni tapis plat.
                let dist = sqrt(Float(dx * dx + dz * dz))
                let score = Float(y) * 0.7 + dist * 1.2
                    + Float.random(in: 0...1.0)
                if score < bestScore {
                    bestScore = score
                    best = (x, y, z)
                }
            }
            guard let spot = best else { continue }
            writeVoxel(spot.x, spot.y, spot.z,
                       depositedMaterial(for: material))
            placed += 1
            if spot.x < loX { loX = spot.x }
            if spot.y < loY { loY = spot.y }
            if spot.z < loZ { loZ = spot.z }
            if spot.x > hiX { hiX = spot.x }
            if spot.y > hiY { hiY = spot.y }
            if spot.z > hiZ { hiZ = spot.z }
        }
        if placed > 0 {
            markDirtyBox(loX, loY, loZ, hiX, hiY, hiZ)
        }
        return placed
    }

    // MARK: - Ligne de vue

    func lineOfSight(from: SIMD3<Float>, to: SIMD3<Float>) -> Bool {
        let delta = to - from
        let dist = simd_length(delta)
        if !dist.isFinite { return false }
        if dist < 0.001 { return true }
        let steps = Int((dist / 0.07).rounded(.up))
        if steps <= 1 { return true }
        for s in 1..<steps {
            let t = Float(s) / Float(steps)
            let p = from + delta * t
            let m = materialAt(p)
            if Mat.isSolid(m) && m != Mat.glass {
                return false
            }
        }
        return true
    }

    // MARK: - Sauvegarde (RLE)

    /// Format : "VMW1" + largeur/hauteur/profondeur (UInt16 LE), puis
    /// paires (valeur UInt8, longueur UInt16 LE), longueurs plafonnées
    /// à 65535 (les longs runs sont découpés). Même format qu'avant :
    /// seules les dimensions de l'en-tête changent (704 x 128 x 544).
    /// Balayage en pointeur brut : 49 M d'octets restent sous la
    /// centaine de ms, contre plusieurs centaines en accès indexé.
    func encodeSave() -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(1 << 20)
        bytes.append(contentsOf: [0x56, 0x4D, 0x57, 0x31])  // "VMW1"
        appendUInt16LE(&bytes, UInt16(World.width))
        appendUInt16LE(&bytes, UInt16(World.height))
        appendUInt16LE(&bytes, UInt16(World.depth))

        grid.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            let n = buf.count
            var i = 0
            while i < n {
                let value = base[i]
                var run = 1
                let maxRun = min(65535, n - i)
                while run < maxRun && base[i + run] == value {
                    run += 1
                }
                bytes.append(value)
                bytes.append(UInt8(run & 0xFF))
                bytes.append(UInt8((run >> 8) & 0xFF))
                i += run
            }
        }
        return Data(bytes)
    }

    private func appendUInt16LE(_ bytes: inout [UInt8], _ v: UInt16) {
        bytes.append(UInt8(v & 0xFF))
        bytes.append(UInt8((v >> 8) & 0xFF))
    }

    /// Décode une sauvegarde. Deux tailles acceptées :
    /// - 704 x 128 x 544 : la carte actuelle, chargée telle quelle ;
    /// - 240 x 90 x 180 : ancienne carte, migrée explicitement. Le
    ///   domaine neuf est reconstruit, puis l'ancienne grille est
    ///   recollée à l'échelle 1,6 à l'emplacement de la villa (la
    ///   destruction du joueur est conservée, agrandie comme la
    ///   villa ; l'aile est, les jardins et les voisins sont neufs).
    ///   Butin et caméras courants sont préservés pendant la migration
    ///   pour ne pas réveiller les caméras en sandbox.
    @discardableResult
    func decodeSave(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        if bytes.count < 10 { return false }
        if bytes[0] != 0x56 || bytes[1] != 0x4D || bytes[2] != 0x57 || bytes[3] != 0x31 {
            return false
        }
        let w = Int(bytes[4]) | (Int(bytes[5]) << 8)
        let h = Int(bytes[6]) | (Int(bytes[7]) << 8)
        let d = Int(bytes[8]) | (Int(bytes[9]) << 8)
        let isCurrent = w == World.width && h == World.height
            && d == World.depth
        let isLegacy = w == World.legacyWidth && h == World.legacyHeight
            && d == World.legacyDepth
        if !isCurrent && !isLegacy { return false }

        let total = w * h * d
        var decoded = [UInt8](repeating: Mat.air, count: total)
        var pos = 10
        var filled = 0
        let valid = decoded.withUnsafeMutableBufferPointer { buf -> Bool in
            guard let base = buf.baseAddress else { return false }
            while pos < bytes.count {
                if pos + 2 >= bytes.count { return false }
                let value = bytes[pos]
                let run = Int(bytes[pos + 1]) | (Int(bytes[pos + 2]) << 8)
                pos += 3
                if run <= 0 || filled + run > total { return false }
                // Anciennes sauvegardes (<= 37) et variantes gravats
                // texturées (38...72) acceptées.
                if value > Mat.maxMaterial { return false }
                let stored = value == Mat.fire ? Mat.air : value
                // Remplissage du run en pointeur brut (vectorisé).
                var k = 0
                while k < run {
                    base[filled + k] = stored
                    k += 1
                }
                filled += run
            }
            return filled == total
        }
        if !valid { return false }

        fireTimers.removeAll()
        fireAccumulator = 0
        disturbanceSeeds.removeAll()
        if isCurrent {
            grid = decoded
            rebuildOccupancy()
            clearDirty()
            markDirtyBox(0, 0, 0, World.width - 1, World.height - 1,
                         World.depth - 1)
        } else {
            let savedLoot = loot
            let savedCameras = cameras
            buildWorld(variant: 0, legacyGrid: decoded)
            loot = savedLoot
            cameras = savedCameras
        }
        return true
    }

    // MARK: - Outils de construction (coordonnées voxel, bornes incluses)

    private func nextRandom() -> Float {
        // LCG déterministe, graine réinitialisée à chaque buildVilla.
        rngState = rngState &* 1664525 &+ 1013904223
        return Float(rngState >> 8) / Float(1 << 24)
    }

    /// Remplit un pavé inclusif, bornes dans n'importe quel ordre, en
    /// coordonnées locales du builder courant. La transformation
    /// échelle/décalage est appliquée ici, une seule fois pour tous
    /// les builders : un intervalle local [a, b] devient
    /// [map(a), map(b + 1) - 1], donc deux pavés adjacents en local
    /// restent exactement adjacents après mise à l'échelle (ni trou,
    /// ni recouvrement), les murs de 2 voxels deviennent 3, les
    /// portes de 8 deviennent 13, etc. Hauteurs inchangées.
    /// Écriture directe dans la grille : l'occupation est différée
    /// pendant toute la construction (rebuildOccupancy à la fin).
    private func fill(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                      _ z0: Int, _ z1: Int, _ m: UInt8) {
        let xa = max(0, mapBuildX(min(x0, x1)))
        let xb = min(World.width - 1, mapBuildX(max(x0, x1) + 1) - 1)
        let ya = max(0, min(y0, y1))
        let yb = min(World.height - 1, max(y0, y1))
        let za = max(0, mapBuildZ(min(z0, z1)))
        let zb = min(World.depth - 1, mapBuildZ(max(z0, z1) + 1) - 1)
        if xa > xb || ya > yb || za > zb { return }
        let rowLength = xb - xa + 1
        grid.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for y in ya...yb {
                for z in za...zb {
                    var i = (y * World.depth + z) * World.width + xa
                    let end = i + rowLength
                    while i < end {
                        base[i] = m
                        i += 1
                    }
                }
            }
        }
    }

    /// Quatre murs verticaux formant le périmètre d'un rectangle.
    private func perimeterWalls(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                                _ y0: Int, _ y1: Int, _ m: UInt8) {
        fill(x0, x1, y0, y1, z0, z0, m)
        fill(x0, x1, y0, y1, z1, z1, m)
        fill(x0, x0, y0, y1, z0, z1, m)
        fill(x1, x1, y0, y1, z0, z1, m)
    }

    private func sphere(_ cx: Int, _ cy: Int, _ cz: Int, _ r: Int, _ m: UInt8) {
        let r2 = r * r
        for y in (cy - r)...(cy + r) {
            for z in (cz - r)...(cz + r) {
                for x in (cx - r)...(cx + r) {
                    let dx = x - cx
                    let dy = y - cy
                    let dz = z - cz
                    if dx * dx + dy * dy + dz * dz <= r2 {
                        putRaw(x, y, z, m)
                    }
                }
            }
        }
    }

    /// Fenêtre dans un mur nord/sud (épaisseur en z) : cadre woodDark
    /// sur le pourtour, verre à l'intérieur, à travers toute l'épaisseur.
    private func windowZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                         _ z0: Int, _ z1: Int) {
        fill(x0, x1, y0, y1, z0, z1, Mat.woodDark)
        if x1 - x0 >= 2 && y1 - y0 >= 2 {
            fill(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z0, z1, Mat.glass)
        }
        // Croisillon vertical central pour les grandes baies.
        if x1 - x0 >= 12 {
            let mid = (x0 + x1) / 2
            fill(mid, mid, y0 + 1, y1 - 1, z0, z1, Mat.woodDark)
        }
    }

    /// Fenêtre dans un mur est/ouest (épaisseur en x).
    private func windowX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int,
                         _ x0: Int, _ x1: Int) {
        fill(x0, x1, y0, y1, z0, z1, Mat.woodDark)
        if z1 - z0 >= 2 && y1 - y0 >= 2 {
            fill(x0, x1, y0 + 1, y1 - 1, z0 + 1, z1 - 1, Mat.glass)
        }
        if z1 - z0 >= 12 {
            let mid = (z0 + z1) / 2
            fill(x0, x1, y0 + 1, y1 - 1, mid, mid, Mat.woodDark)
        }
    }

    /// Volets décoratifs plaqués contre la façade sud (z = 121).
    private func shuttersSouth(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int) {
        fill(x0 - 4, x0 - 1, y0, y1, 121, 121, Mat.blue)
        fill(x1 + 1, x1 + 4, y0, y1, 121, 121, Mat.blue)
    }

    /// Panneau d'alarme 3 x 4 x 1 plaqué sur un mur nord/sud.
    private func alarmPanelZ(_ x: Int, _ y: Int, _ z: Int) {
        fill(x, x + 2, y, y + 3, z, z, Mat.alarm)
        putRaw(x + 1, y + 2, z, Mat.black)
    }

    /// Panneau d'alarme 1 x 4 x 3 plaqué sur un mur est/ouest.
    private func alarmPanelX(_ x: Int, _ y: Int, _ z: Int) {
        fill(x, x, y, y + 3, z, z + 2, Mat.alarm)
        putRaw(x, y + 2, z + 1, Mat.black)
    }

    /// Tableau plat contre un mur nord/sud, cadre woodDark.
    private func paintingZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                           _ z: Int, _ canvas: UInt8) {
        fill(x0, x1, y0, y1, z, z, Mat.woodDark)
        if x1 - x0 >= 2 && y1 - y0 >= 2 {
            fill(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z, z, canvas)
        }
    }

    /// Tableau plat contre un mur est/ouest.
    private func paintingX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int,
                           _ x: Int, _ canvas: UInt8) {
        fill(x, x, y0, y1, z0, z1, Mat.woodDark)
        if z1 - z0 >= 2 && y1 - y0 >= 2 {
            fill(x, x, y0 + 1, y1 - 1, z0 + 1, z1 - 1, canvas)
        }
    }

    /// Plante en pot : pot terracotta + feuillage.
    private func plant(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x, x + 3, baseY, baseY + 3, z, z + 3, Mat.terracotta)
        fill(x, x + 3, baseY + 4, baseY + 4, z, z + 3, Mat.dirt)
        sphere(x + 1, baseY + 9, z + 1, 4, Mat.leaves)
        fill(x + 1, x + 2, baseY + 5, baseY + 7, z + 1, z + 2, Mat.trunk)
    }

    /// Table rectangulaire : plateau + 4 pieds.
    private func table(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                       _ baseY: Int, _ topY: Int, _ m: UInt8) {
        fill(x0, x1, topY - 1, topY, z0, z1, m)
        fill(x0 + 1, x0 + 2, baseY, topY - 2, z0 + 1, z0 + 2, Mat.woodDark)
        fill(x1 - 2, x1 - 1, baseY, topY - 2, z0 + 1, z0 + 2, Mat.woodDark)
        fill(x0 + 1, x0 + 2, baseY, topY - 2, z1 - 2, z1 - 1, Mat.woodDark)
        fill(x1 - 2, x1 - 1, baseY, topY - 2, z1 - 2, z1 - 1, Mat.woodDark)
    }

    /// Chaise 5 x 5, dossier du côté `back` (0 nord, 1 sud, 2 ouest, 3 est).
    private func chair(_ x: Int, _ z: Int, _ baseY: Int, _ back: Int, _ m: UInt8) {
        fill(x, x + 4, baseY + 4, baseY + 5, z, z + 4, m)
        fill(x, x, baseY, baseY + 3, z, z, Mat.woodDark)
        fill(x + 4, x + 4, baseY, baseY + 3, z, z, Mat.woodDark)
        fill(x, x, baseY, baseY + 3, z + 4, z + 4, Mat.woodDark)
        fill(x + 4, x + 4, baseY, baseY + 3, z + 4, z + 4, Mat.woodDark)
        if back == 0 {
            fill(x, x + 4, baseY + 6, baseY + 11, z, z, m)
        } else if back == 1 {
            fill(x, x + 4, baseY + 6, baseY + 11, z + 4, z + 4, m)
        } else if back == 2 {
            fill(x, x, baseY + 6, baseY + 11, z, z + 4, m)
        } else {
            fill(x + 4, x + 4, baseY + 6, baseY + 11, z, z + 4, m)
        }
    }

    /// Canapé droit le long de x, dossier au nord (z0) ou au sud (z1).
    private func sofaX(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                       _ baseY: Int, _ backNorth: Bool, _ m: UInt8) {
        fill(x0, x1, baseY, baseY + 4, z0, z1, m)                    // assise
        fill(x0, x0 + 2, baseY + 5, baseY + 8, z0, z1, m)            // accoudoirs
        fill(x1 - 2, x1, baseY + 5, baseY + 8, z0, z1, m)
        if backNorth {
            fill(x0, x1, baseY + 5, baseY + 10, z0, z0 + 2, m)
        } else {
            fill(x0, x1, baseY + 5, baseY + 10, z1 - 2, z1, m)
        }
        // Coussins clairs sur l'assise.
        let mid = (x0 + x1) / 2
        fill(mid - 4, mid + 4, baseY + 5, baseY + 5, z0 + 3, z1 - 3, Mat.white)
    }

    /// Bibliothèque contre un mur nord/sud (profondeur 3 en z).
    private func bookshelfZ(_ x0: Int, _ x1: Int, _ baseY: Int, _ z: Int) {
        fill(x0, x1, baseY, baseY + 21, z, z + 2, Mat.woodDark)
        var shelfY = baseY + 2
        while shelfY < baseY + 20 {
            fill(x0 + 1, x1 - 1, shelfY, shelfY + 3, z, z + 2, Mat.books)
            shelfY += 6
        }
    }

    /// Bibliothèque contre un mur est/ouest (profondeur 3 en x).
    private func bookshelfX(_ z0: Int, _ z1: Int, _ baseY: Int, _ x: Int) {
        fill(x, x + 2, baseY, baseY + 21, z0, z1, Mat.woodDark)
        var shelfY = baseY + 2
        while shelfY < baseY + 20 {
            fill(x, x + 2, shelfY, shelfY + 3, z0 + 1, z1 - 1, Mat.books)
            shelfY += 6
        }
    }

    /// Armoire / commode simple avec portes marquées.
    private func wardrobeZ(_ x0: Int, _ x1: Int, _ baseY: Int, _ z: Int,
                           _ depth: Int, _ height: Int) {
        fill(x0, x1, baseY, baseY + height, z, z + depth - 1, Mat.wood)
        let mid = (x0 + x1) / 2
        fill(mid, mid, baseY + 1, baseY + height - 1, z + depth - 1, z + depth - 1,
             Mat.woodDark)
        fill(x0, x1, baseY + height, baseY + height, z, z + depth - 1, Mat.woodDark)
    }

    /// Lit double 14 x 22, tête au nord (z0), couverture colorée.
    private func bed(_ x: Int, _ z: Int, _ baseY: Int, _ blanket: UInt8) {
        fill(x, x + 13, baseY, baseY + 3, z, z + 21, Mat.woodDark)   // sommier
        fill(x, x + 13, baseY + 4, baseY + 5, z, z + 21, Mat.white)  // matelas
        fill(x, x + 13, baseY + 6, baseY + 6, z + 7, z + 21, blanket)
        fill(x + 1, x + 5, baseY + 6, baseY + 7, z + 1, z + 5, Mat.white)
        fill(x + 8, x + 12, baseY + 6, baseY + 7, z + 1, z + 5, Mat.white)
        fill(x, x + 13, baseY, baseY + 11, z, z + 1, Mat.woodDark)   // tête
    }

    /// Lustre : tige depuis le plafond + couronne dorée.
    private func chandelier(_ x: Int, _ z: Int, _ ceilingY: Int) {
        fill(x, x, ceilingY - 6, ceilingY, z, z, Mat.black)
        fill(x - 4, x + 4, ceilingY - 8, ceilingY - 7, z - 1, z + 1, Mat.gold)
        fill(x - 1, x + 1, ceilingY - 8, ceilingY - 7, z - 4, z + 4, Mat.gold)
        putRaw(x - 4, ceilingY - 6, z, Mat.yellow)
        putRaw(x + 4, ceilingY - 6, z, Mat.yellow)
        putRaw(x, ceilingY - 6, z - 4, Mat.yellow)
        putRaw(x, ceilingY - 6, z + 4, Mat.yellow)
    }

    /// Arbre : tronc + deux sphères de feuillage.
    private func tree(_ x: Int, _ z: Int) {
        fill(x - 1, x + 1, 5, 26, z - 1, z + 1, Mat.trunk)
        fill(x - 2, x + 2, 5, 8, z - 2, z + 2, Mat.trunk)
        sphere(x, 36, z, 13, Mat.leaves)
        sphere(x + 7, 30, z + 5, 9, Mat.leaves)
        sphere(x - 7, 31, z - 5, 8, Mat.leaves)
        // Quelques fruits rouges dans le feuillage bas.
        for _ in 0..<14 {
            let fx = x + Int(nextRandom() * 21) - 10
            let fy = 28 + Int(nextRandom() * 12)
            let fz = z + Int(nextRandom() * 21) - 10
            if buildVoxel(fx, fy, fz) == Mat.leaves {
                putRaw(fx, fy, fz, Mat.red)
            }
        }
    }

    /// Lampadaire de rue / jardin.
    private func lampPost(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x, x + 1, baseY, baseY + 24, z, z + 1, Mat.black)
        fill(x - 1, x + 2, baseY + 25, baseY + 27, z - 1, z + 2, Mat.yellow)
        fill(x - 1, x + 2, baseY + 28, baseY + 28, z - 1, z + 2, Mat.black)
    }

    /// Caisse en bois avec renforts (variante 2 et garage).
    private func crate(_ x: Int, _ y: Int, _ z: Int, _ size: Int) {
        fill(x, x + size - 1, y, y + size - 1, z, z + size - 1, Mat.wood)
        fill(x, x + size - 1, y + size - 1, y + size - 1, z, z, Mat.woodDark)
        fill(x, x + size - 1, y + size - 1, y + size - 1,
             z + size - 1, z + size - 1, Mat.woodDark)
        fill(x, x, y, y + size - 1, z, z, Mat.woodDark)
        fill(x + size - 1, x + size - 1, y, y + size - 1, z, z, Mat.woodDark)
    }

    // MARK: - Construction du domaine
    //
    // Carte 704 x 128 x 544 voxels (70,4 x 12,8 x 54,4 m). Plan :
    //   nord z0-29 : haie, arbres, fond de parcelle
    //   domaine principal x30-413, z30-317 : la villa historique
    //     construite à l'échelle 1,6 (villa 20,8 x 12,8 m au sol,
    //     garage, piscine, terrasse, avenue privée z273-317 avec le
    //     camion de fuite, spawn sur l'avenue face au portail)
    //   aile est x332-404, z96-178, reliée à la villa par une galerie
    //   jardins sud x30-408, z318-483 : tennis, pool house,
    //     orangeraie, étang, verger, carport
    //   rue latérale x416-445, maisons voisines x452-703 (deux
    //     maisons destructibles et meublées, parc au sud-est)
    //   rue principale sud z484-543 : trottoir, voitures, arrêt de bus
    // Le sol du jardin est en y4 (surface 0,5 m) partout ; les dalles
    // des bâtiments sont en y5-6 (pieds 0,7 m), rez-de-chaussée
    // y7-36, étage y39-66, comme avant.

    /// Point d'entrée historique, signature inchangée pour le
    /// contrôleur. Construit tout le domaine, pas seulement la villa.
    func buildVilla(variant: Int) {
        buildWorld(variant: variant, legacyGrid: nil)
    }

    private func buildWorld(variant: Int, legacyGrid: [UInt8]?) {
        grid = [UInt8](repeating: Mat.air, count: grid.count)
        fireTimers.removeAll()
        fireAccumulator = 0
        disturbanceSeeds.removeAll()
        rngState = 0x2545F491
        occupancyDeferred = true

        // Base du quartier (échelle 1), hors emprise du domaine.
        buildScale = 1
        buildOffsetX = 0
        buildOffsetZ = 0
        buildDistrictBase()

        // Domaine principal historique, agrandi x1,6.
        buildScale = World.estateScale
        buildOffsetX = World.estateOffsetX
        buildOffsetZ = World.estateOffsetZ
        buildMainEstate(variant: variant)
        if let legacy = legacyGrid {
            pasteLegacyEstate(legacy)
        }

        // Aile est, jardins sud, voisins, rues latérale et sud.
        buildScale = 1
        buildOffsetX = 0
        buildOffsetZ = 0
        buildEstateAdditions(variant: variant)

        spawn = SIMD3(22.2, 0.5, 29.9)
        escapeCenter = SIMD3(34.5, 0.5, 29.4)

        // Butin : les 6 objets historiques (positions transformées
        // x' = 3 + 1,6x, z' = 3 + 1,6z) puis 4 nouveaux répartis
        // dans l'aile est, le pool house et les deux maisons voisines.
        // Les missions demandent 3/4/5 objets : les 6 historiques
        // suffisent toujours, les nouveaux sont des choix plus
        // lointains et mieux payés.
        loot = [
            LootItem(pos: SIMD3(15.72, 1.3, 12.92), name: "Vase du salon", value: 800),
            LootItem(pos: SIMD3(30.2, 4.72, 20.68), name: "Tableau du bureau", value: 1500),
            LootItem(pos: SIMD3(16.92, 4.8, 10.04), name: "Bijoux de la chambre", value: 2000),
            LootItem(pos: SIMD3(30.52, 1.25, 12.52), name: "Lingot du coffre", value: 3000),
            LootItem(pos: SIMD3(16.12, 1.68, 19.32), name: "Bouteilles de la cuisine", value: 600),
            LootItem(pos: SIMD3(10.75, 1.55, 18.0), name: "Montre du garage", value: 1200),
            LootItem(pos: SIMD3(37.1, 1.35, 10.9), name: "Statue de l'aile est", value: 1800),
            LootItem(pos: SIMD3(24.6, 1.5, 37.1), name: "Caisse du pool house", value: 1000),
            LootItem(pos: SIMD3(54.0, 1.35, 12.9), name: "Argenterie du voisin", value: 1600),
            LootItem(pos: SIMD3(61.2, 1.35, 30.4), name: "Console du voisin moderne", value: 1400),
        ]

        // Caméras : les 5 historiques d'abord (mêmes indices qu'avant,
        // donc les cameraCount actuels du contrôleur gardent leur
        // sens), puis 5 nouvelles sur l'aile est, le pool house, les
        // deux voisins et l'avenue. yaw 0 = -Z.
        cameras = [
            CameraUnit(pos: SIMD3(22.28, 3.4, 22.52), baseYaw: Float.pi, phase: 0.0),
            CameraUnit(pos: SIMD3(6.52, 3.0, 16.76), baseYaw: 2.36, phase: 1.3),
            CameraUnit(pos: SIMD3(12.52, 3.3, 10.28), baseYaw: 2.36, phase: 2.6),
            CameraUnit(pos: SIMD3(19.96, 6.3, 10.28), baseYaw: Float.pi, phase: 3.9),
            CameraUnit(pos: SIMD3(19.32, 2.9, 22.52), baseYaw: -2.5, phase: 5.2),
            CameraUnit(pos: SIMD3(33.7, 3.3, 9.9), baseYaw: 2.36, phase: 0.7),
            CameraUnit(pos: SIMD3(20.2, 3.0, 34.3), baseYaw: Float.pi, phase: 2.0),
            CameraUnit(pos: SIMD3(45.9, 3.1, 9.9), baseYaw: 1.57, phase: 3.3),
            CameraUnit(pos: SIMD3(49.3, 3.2, 23.9), baseYaw: Float.pi, phase: 4.6),
            CameraUnit(pos: SIMD3(41.0, 3.4, 27.7), baseYaw: -1.57, phase: 5.9),
        ]

        occupancyDeferred = false
        rebuildOccupancy()
        clearDirty()
        markDirtyBox(0, 0, 0, World.width - 1, World.height - 1,
                     World.depth - 1)
    }

    /// Recolle une ancienne grille 240 x 90 x 180 à l'échelle du
    /// domaine (migration de sauvegarde). Chaque ancien voxel devient
    /// le pavé que `fill` lui donnerait ; l'aile est et les jardins,
    /// construits après, restent neufs.
    private func pasteLegacyEstate(_ legacy: [UInt8]) {
        let lw = World.legacyWidth
        let ld = World.legacyDepth
        for y in 0..<World.legacyHeight {
            for z in 0..<ld {
                for x in 0..<lw {
                    let m = legacy[(y * ld + z) * lw + x]
                    fill(x, x, y, y, z, z, m)
                }
            }
        }
    }

    /// Base du quartier hors emprise du domaine : sol, fond de
    /// parcelle nord, bande ouest, rue principale sud.
    private func buildDistrictBase() {
        fill(0, 703, 0, 3, 0, 543, Mat.dirt)
        fill(0, 703, 4, 4, 0, 543, Mat.grass)

        // Fond de parcelle nord : haie continue, arbres, lampadaires.
        fill(0, 703, 5, 11, 26, 27, Mat.hedge)
        fill(0, 703, 5, 11, 0, 1, Mat.hedge)
        tree(70, 14)
        tree(200, 14)
        tree(330, 14)
        tree(470, 14)
        tree(590, 14)
        tree(670, 14)
        sphere(130, 9, 16, 5, Mat.hedge)
        sphere(400, 9, 16, 6, Mat.hedge)
        sphere(530, 9, 16, 5, Mat.hedge)
        lampPost(150, 22, 5)
        lampPost(450, 22, 5)

        // Bande ouest : haie de limite, arbres, buissons.
        fill(0, 1, 5, 11, 28, 483, Mat.hedge)
        tree(15, 80)
        tree(15, 190)
        tree(15, 380)
        sphere(16, 9, 130, 5, Mat.hedge)
        sphere(16, 9, 300, 5, Mat.hedge)
        sphere(16, 9, 440, 6, Mat.hedge)

        // Rue principale sud : trottoir, bordure, asphalte, marquages.
        fill(0, 703, 4, 4, 484, 491, Mat.pavement)
        fill(0, 703, 4, 4, 492, 543, Mat.asphalt)
        fill(0, 210, 5, 5, 491, 491, Mat.pavement)
        fill(242, 410, 5, 5, 491, 491, Mat.pavement)
        fill(452, 703, 5, 5, 491, 491, Mat.pavement)
        var dashX = 6
        while dashX < 690 {
            fill(dashX, dashX + 12, 4, 4, 516, 517, Mat.white)
            dashX += 30
        }
        var zebraZ = 494
        while zebraZ <= 532 {
            fill(218, 233, 4, 4, zebraZ, zebraZ + 3, Mat.white)
            zebraZ += 8
        }
        fill(120, 125, 4, 4, 500, 505, Mat.metal)
        fill(600, 605, 4, 4, 526, 531, Mat.metal)
        fill(252, 254, 5, 9, 487, 489, Mat.red)
        putRaw(253, 10, 488, Mat.red)
        lampPost(80, 487, 5)
        lampPost(330, 487, 5)
        lampPost(540, 487, 5)
        lampPost(680, 487, 5)
        // Arbres d'alignement sur le trottoir sud.
        tree(180, 487)
        tree(460, 487)
    }

    // MARK: - Domaine principal historique (coordonnées locales 240 x 180,
    // construit à l'échelle 1,6 : villa x118-327, z94-223 en absolu)

    private func buildMainEstate(variant: Int) {
        let vaultClosed = variant >= 1
        let extraProps = variant >= 2

        // ---------- Sol, rue, trottoir ----------
        fill(0, 239, 0, 3, 0, 179, Mat.dirt)
        fill(0, 239, 4, 4, 0, 179, Mat.grass)

        fill(0, 239, 4, 4, 152, 179, Mat.asphalt)          // rue
        fill(0, 239, 4, 4, 146, 151, Mat.pavement)         // trottoir
        // Bordure de trottoir (coupée aux entrées voiture et piéton).
        fill(0, 18, 5, 5, 151, 151, Mat.pavement)
        fill(50, 111, 5, 5, 151, 151, Mat.pavement)
        fill(130, 239, 5, 5, 151, 151, Mat.pavement)
        // Marquage central en pointillés.
        var dashX = 4
        while dashX < 232 {
            fill(dashX, dashX + 9, 4, 4, 165, 166, Mat.white)
            dashX += 24
        }
        // Passage piéton face à l'allée.
        var zebraX = 112
        while zebraX <= 124 {
            fill(zebraX, zebraX + 2, 4, 4, 152, 162, Mat.white)
            zebraX += 5
        }
        // Plaques d'égout et bouche d'incendie.
        fill(80, 84, 4, 4, 158, 162, Mat.metal)
        fill(205, 207, 4, 4, 172, 175, Mat.metal)
        fill(138, 140, 5, 9, 148, 150, Mat.red)
        putRaw(139, 10, 149, Mat.red)

        // ---------- Allées ----------
        fill(116, 124, 4, 4, 121, 151, Mat.pavement)       // allée piétonne
        fill(114, 115, 4, 4, 121, 145, Mat.stone)
        fill(125, 126, 4, 4, 121, 145, Mat.stone)
        fill(20, 48, 4, 4, 121, 151, Mat.pavement)         // descente garage
        fill(24, 44, 4, 4, 121, 145, Mat.asphalt)
        // Allée latérale vers la terrasse et la piscine.
        fill(104, 115, 4, 4, 136, 140, Mat.pavement)
        fill(125, 143, 4, 4, 136, 140, Mat.pavement)

        // ---------- Clôture végétale du jardin ----------
        fill(6, 18, 5, 11, 143, 144, Mat.hedge)
        fill(50, 113, 5, 11, 143, 144, Mat.hedge)
        fill(127, 233, 5, 11, 143, 144, Mat.hedge)
        fill(6, 7, 5, 11, 20, 144, Mat.hedge)
        fill(232, 233, 5, 11, 20, 144, Mat.hedge)
        fill(6, 233, 5, 11, 18, 19, Mat.hedge)
        // Piliers de portail en brique + lanternes.
        fill(112, 114, 5, 17, 142, 144, Mat.brick)
        fill(126, 128, 5, 17, 142, 144, Mat.brick)
        fill(112, 114, 18, 19, 142, 144, Mat.yellow)
        fill(126, 128, 18, 19, 142, 144, Mat.yellow)
        fill(17, 19, 5, 15, 142, 144, Mat.brick)
        fill(49, 51, 5, 15, 142, 144, Mat.brick)
        fill(17, 19, 16, 17, 142, 144, Mat.yellow)
        fill(49, 51, 16, 17, 142, 144, Mat.yellow)
        // Boîte aux lettres près du portail piéton.
        fill(130, 130, 5, 11, 140, 140, Mat.black)
        fill(129, 132, 12, 15, 139, 141, Mat.blue)

        // ---------- Arbres, buissons, fleurs ----------
        tree(28, 52)
        tree(208, 52)
        tree(214, 104)
        tree(204, 130)
        sphere(12, 9, 96, 5, Mat.hedge)
        sphere(12, 9, 116, 5, Mat.hedge)
        sphere(196, 9, 78, 6, Mat.hedge)
        sphere(196, 9, 122, 5, Mat.hedge)
        sphere(48, 8, 34, 5, Mat.hedge)
        sphere(196, 8, 34, 5, Mat.hedge)
        // Massifs fleuris le long de la façade sud (hors piscine/terrasse).
        fill(102, 113, 4, 4, 122, 124, Mat.dirt)
        fill(128, 143, 4, 4, 122, 124, Mat.dirt)
        fill(186, 196, 4, 4, 122, 130, Mat.dirt)
        // Fleurs éparses sur la pelouse (déterministes).
        for _ in 0..<260 {
            let fx = 9 + Int(nextRandom() * 222)
            let fz = 21 + Int(nextRandom() * 120)
            if buildVoxel(fx, 4, fz) != Mat.grass { continue }
            if fx >= 52 && fx <= 188 && fz >= 37 && fz <= 123 { continue }
            if fx >= 15 && fx <= 57 && fz >= 79 && fz <= 123 { continue }
            if buildVoxel(fx, 5, fz) != Mat.air { continue }
            let pick = nextRandom()
            if pick < 0.45 {
                putRaw(fx, 5, fz, Mat.red)
            } else if pick < 0.85 {
                putRaw(fx, 5, fz, Mat.yellow)
            } else {
                putRaw(fx, 5, fz, Mat.white)
            }
        }
        lampPost(100, 148, 5)
        lampPost(168, 148, 5)
        lampPost(110, 128, 5)

        // ---------- Piscine sud-ouest ----------
        fill(54, 106, 4, 4, 123, 142, Mat.pavement)        // plage
        fill(54, 106, 4, 4, 123, 125, Mat.wood)            // caillebotis nord
        // Bassin : fond et parois poolTile, eau en surface y5.
        fill(60, 98, 2, 3, 128, 140, Mat.poolTile)
        perimeterWalls(60, 98, 128, 140, 4, 5, Mat.poolTile)
        fill(61, 97, 5, 5, 129, 139, Mat.water)
        fill(61, 97, 4, 4, 129, 139, Mat.poolTile)
        // Margelle claire.
        perimeterWalls(59, 99, 127, 141, 5, 6, Mat.white)
        perimeterWalls(58, 100, 126, 142, 5, 5, Mat.pavement)
        // Marches immergées au coin nord-ouest.
        fill(61, 66, 4, 5, 129, 131, Mat.poolTile)
        fill(61, 63, 5, 5, 129, 134, Mat.poolTile)
        // Échelle inox côté est.
        fill(99, 99, 5, 12, 132, 132, Mat.metal)
        fill(99, 99, 5, 12, 136, 136, Mat.metal)
        fill(99, 99, 12, 12, 132, 136, Mat.metal)
        // Transats sur la plage est du bassin.
        fill(101, 105, 5, 6, 130, 136, Mat.wood)
        fill(101, 105, 7, 10, 130, 131, Mat.fabric)
        fill(101, 105, 5, 6, 138, 142, Mat.wood)
        // Parasol au coin nord-est de la plage (disque en couches).
        fill(103, 103, 5, 24, 124, 124, Mat.woodDark)
        fill(98, 108, 25, 25, 121, 129, Mat.red)
        fill(100, 106, 26, 26, 122, 128, Mat.white)
        fill(101, 105, 27, 27, 122, 126, Mat.red)

        // ---------- Terrasse bois sud-est + pergola ----------
        fill(144, 184, 5, 5, 122, 140, Mat.wood)
        var plankX = 144
        while plankX <= 184 {
            fill(plankX, plankX, 5, 5, 122, 140, Mat.woodDark)
            plankX += 6
        }
        fill(144, 184, 5, 5, 140, 140, Mat.woodDark)
        // Pergola : 4 poteaux + poutres ajourées.
        fill(146, 147, 6, 30, 124, 125, Mat.woodDark)
        fill(180, 181, 6, 30, 124, 125, Mat.woodDark)
        fill(146, 147, 6, 30, 136, 137, Mat.woodDark)
        fill(180, 181, 6, 30, 136, 137, Mat.woodDark)
        var beamX = 145
        while beamX <= 182 {
            fill(beamX, beamX + 1, 31, 32, 123, 138, Mat.woodDark)
            beamX += 6
        }
        fill(145, 182, 31, 32, 123, 124, Mat.woodDark)
        fill(145, 182, 31, 32, 137, 138, Mat.woodDark)
        // Table de jardin, chaises, barbecue.
        table(158, 172, 128, 134, 6, 13, Mat.wood)
        chair(160, 122, 6, 0, Mat.fabric)
        chair(166, 122, 6, 0, Mat.fabric)
        chair(160, 136, 6, 1, Mat.fabric)
        chair(166, 136, 6, 1, Mat.fabric)
        fill(148, 154, 6, 13, 130, 134, Mat.black)
        fill(148, 154, 14, 15, 130, 134, Mat.metal)
        plant(176, 126, 6)
        plant(150, 134, 6)

        buildGarage()
        buildVillaStructure(vaultClosed: vaultClosed)
        buildGroundFloor(vaultClosed: vaultClosed)
        buildFirstFloor()
        buildRoof()
        buildEscapeTruck()

        if extraProps {
            // Mission 3 : caisses et meubles supplémentaires.
            crate(104, 7, 70, 7)
            crate(104, 14, 70, 6)
            crate(176, 7, 112, 6)
            crate(22, 7, 86, 7)
            crate(22, 14, 87, 6)
            crate(64, 7, 70, 6)
            crate(50, 5, 132, 6)
            chair(146, 108, 39, 2, Mat.fabric)
        }

        // Supports muraux des 5 caméras historiques (le boîtier est
        // dessiné par le rendu), en coordonnées locales.
        fill(119, 121, 33, 35, 121, 121, Mat.cameraDark)
        fill(20, 21, 29, 31, 84, 85, Mat.cameraDark)
        fill(57, 58, 32, 34, 42, 43, Mat.cameraDark)
        fill(104, 106, 62, 64, 42, 42, Mat.cameraDark)
        fill(101, 103, 28, 30, 121, 121, Mat.cameraDark)
    }

    // MARK: - Ajouts au domaine (échelle 1, coordonnées absolues)
    //
    // Aile est, jardins sud, rue latérale, maisons voisines, parc et
    // mobilier de rue. Tout est destructible et meublé ; chaque
    // bâtiment est enterrable à pied depuis le spawn (portes, galerie,
    // portails), ce que la simulation de reachability vérifie.

    private func buildEstateAdditions(variant: Int) {
        // Arbres du jardin est historique qui tomberaient dans l'aile
        // est ou son chemin : retirés avant de construire l'aile.
        fill(335, 402, 5, 62, 88, 140, Mat.air)
        fill(330, 360, 5, 20, 140, 170, Mat.air)
        fill(348, 402, 5, 62, 172, 224, Mat.air)
        buildSideStreet()
        buildEastWing()
        buildSouthGardens()
        buildNeighbourA()
        buildNeighbourB()
        buildSouthEastPark()
        buildStreetFurniture()
        if variant >= 2 {
            crate(340, 7, 156, 7)
            crate(206, 7, 386, 6)
            crate(640, 7, 140, 6)
            crate(630, 7, 256, 6)
        }
    }

    // MARK: Helpers d'ajouts

    private func hedgeRun(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int) {
        fill(x0, x1, 5, 11, z0, z1, Mat.hedge)
    }

    private func bench(_ x: Int, _ z: Int) {
        fill(x, x + 16, 8, 9, z, z + 5, Mat.wood)
        fill(x + 1, x + 2, 5, 7, z + 1, z + 4, Mat.woodDark)
        fill(x + 14, x + 15, 5, 7, z + 1, z + 4, Mat.woodDark)
        fill(x, x + 16, 10, 15, z, z + 1, Mat.wood)
    }

    /// Voiture garée le long de x (44 x 18 voxels), nez à l'est.
    private func carX(_ x: Int, _ z: Int, _ m: UInt8) {
        fill(x + 4, x + 9, 5, 10, z, z + 3, Mat.black)
        fill(x + 4, x + 9, 5, 10, z + 14, z + 17, Mat.black)
        fill(x + 34, x + 39, 5, 10, z, z + 3, Mat.black)
        fill(x + 34, x + 39, 5, 10, z + 14, z + 17, Mat.black)
        fill(x, x + 43, 9, 15, z + 1, z + 16, m)
        fill(x, x + 43, 16, 16, z + 1, z + 16, m)
        fill(x + 12, x + 31, 17, 22, z + 3, z + 14, Mat.glass)
        fill(x + 12, x + 13, 17, 22, z + 3, z + 14, m)
        fill(x + 30, x + 31, 17, 22, z + 3, z + 14, m)
        fill(x + 11, x + 32, 23, 23, z + 2, z + 15, m)
        fill(x + 43, x + 43, 12, 14, z + 2, z + 5, Mat.yellow)
        fill(x + 43, x + 43, 12, 14, z + 12, z + 15, Mat.yellow)
        fill(x, x, 12, 14, z + 2, z + 5, Mat.red)
        fill(x, x, 12, 14, z + 12, z + 15, Mat.red)
    }

    /// Voiture garée le long de z (18 x 44 voxels), nez au sud.
    private func carZ(_ x: Int, _ z: Int, _ m: UInt8) {
        fill(x, x + 3, 5, 10, z + 4, z + 9, Mat.black)
        fill(x + 14, x + 17, 5, 10, z + 4, z + 9, Mat.black)
        fill(x, x + 3, 5, 10, z + 34, z + 39, Mat.black)
        fill(x + 14, x + 17, 5, 10, z + 34, z + 39, Mat.black)
        fill(x + 1, x + 16, 9, 15, z, z + 43, m)
        fill(x + 1, x + 16, 16, 16, z, z + 43, m)
        fill(x + 3, x + 14, 17, 22, z + 12, z + 31, Mat.glass)
        fill(x + 3, x + 14, 17, 22, z + 12, z + 13, m)
        fill(x + 3, x + 14, 17, 22, z + 30, z + 31, m)
        fill(x + 2, x + 15, 23, 23, z + 11, z + 32, m)
        fill(x + 2, x + 5, 12, 14, z + 43, z + 43, Mat.yellow)
        fill(x + 12, x + 15, 12, 14, z + 43, z + 43, Mat.yellow)
        fill(x + 2, x + 5, 12, 14, z, z, Mat.red)
        fill(x + 12, x + 15, 12, 14, z, z, Mat.red)
    }

    /// Toit plat : dalle + acrotère.
    private func flatRoof(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                          _ y: Int, _ m: UInt8, _ parapet: UInt8) {
        fill(x0, x1, y, y + 1, z0, z1, m)
        perimeterWalls(x0, x1, z0, z1, y + 2, y + 4, parapet)
    }

    /// Toit en pente, faîtage le long de x au centre de z0-z1.
    private func pitchedRoofX(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                              _ baseY: Int, _ peakY: Int, _ m: UInt8) {
        let mid = (z0 + z1) / 2
        let half = (z1 - z0) / 2
        var z = z0
        while z <= z1 {
            var run = z - z0
            if z > mid {
                run = z1 - z
            }
            let y = baseY + (run * (peakY - baseY)) / half
            fill(x0, x1, y, y + 1, z, z, m)
            z += 1
        }
        fill(x0, x1, peakY + 1, peakY + 1, mid - 1, mid + 1, Mat.roof)
    }

    /// Pignon triangulaire sous un toit en pente, épaisseur 2 en x.
    private func gableX(_ x: Int, _ z0: Int, _ z1: Int,
                        _ baseY: Int, _ peakY: Int, _ m: UInt8) {
        let mid = (z0 + z1) / 2
        let half = (z1 - z0) / 2
        var z = z0
        while z <= z1 {
            var run = z - z0
            if z > mid {
                run = z1 - z
            }
            let roofY = baseY + (run * (peakY - baseY)) / half
            if roofY > baseY {
                fill(x, x + 1, baseY, roofY - 1, z, z, m)
            }
            z += 1
        }
    }

    /// Escalier droit montant vers l'est : 16 marches de 2 voxels,
    /// giron de 3, largeur 10 en z, main courante côté sud.
    /// Pieds au départ baseY, arrivée baseY + 32.
    private func stairsX(_ x: Int, _ z: Int, _ baseY: Int) {
        var step = 0
        while step < 16 {
            let topY = baseY + 1 + step * 2
            let sx = x + step * 3
            fill(sx, sx + 2, baseY, topY - 1, z, z + 9, Mat.plaster)
            fill(sx, sx + 2, topY, topY, z, z + 9, Mat.wood)
            fill(sx, sx + 2, topY + 7, topY + 9, z + 9, z + 9, Mat.woodDark)
            if step % 3 == 0 {
                fill(sx, sx, topY + 1, topY + 8, z + 9, z + 9, Mat.woodDark)
            }
            step += 1
        }
    }

    // MARK: Rue latérale et limites est du domaine

    private func buildSideStreet() {
        fill(416, 445, 4, 4, 28, 491, Mat.asphalt)
        fill(410, 415, 4, 4, 28, 483, Mat.pavement)
        fill(446, 451, 4, 4, 28, 483, Mat.pavement)
        // Carrefour avec l'avenue privée du domaine.
        fill(408, 445, 4, 4, 273, 317, Mat.asphalt)
        var dashZ = 40
        while dashZ < 480 {
            if dashZ < 260 || dashZ > 330 {
                fill(429, 430, 4, 4, dashZ, dashZ + 12, Mat.white)
            }
            dashZ += 30
        }
        // Bordures (coupées au carrefour et aux entrées des voisins).
        fill(415, 415, 5, 5, 28, 268, Mat.pavement)
        fill(415, 415, 5, 5, 322, 483, Mat.pavement)
        fill(446, 446, 5, 5, 28, 146, Mat.pavement)
        fill(446, 446, 5, 5, 178, 296, Mat.pavement)
        fill(446, 446, 5, 5, 328, 483, Mat.pavement)
        // Haie est du domaine, portails avenue et jardins sud.
        hedgeRun(406, 408, 28, 483)
        fill(406, 408, 5, 11, 280, 310, Mat.air)
        fill(406, 408, 5, 11, 438, 456, Mat.air)
        fill(405, 409, 5, 17, 276, 279, Mat.brick)
        fill(405, 409, 5, 17, 311, 314, Mat.brick)
        fill(405, 409, 18, 19, 276, 279, Mat.yellow)
        fill(405, 409, 18, 19, 311, 314, Mat.yellow)
        fill(405, 409, 5, 15, 434, 437, Mat.brick)
        fill(405, 409, 5, 15, 457, 460, Mat.brick)
        lampPost(412, 120, 5)
        lampPost(448, 210, 5)
        lampPost(412, 370, 5)
        tree(448, 90)
        tree(448, 390)
        // Limite est de la carte et haie ouest des voisins (portails
        // percés dans les builders des voisins et du parc).
        hedgeRun(700, 703, 28, 483)
        hedgeRun(452, 454, 28, 483)
    }

    // MARK: Aile est de la villa (x332-398, z96-178)

    private func buildEastWing() {
        // Dalles et murs, mêmes niveaux que la villa.
        fill(332, 398, 5, 6, 96, 178, Mat.concrete)
        fill(334, 363, 6, 6, 98, 176, Mat.marble)
        fill(366, 396, 6, 6, 98, 176, Mat.wood)
        fill(332, 398, 7, 36, 96, 97, Mat.wallWhite)
        fill(332, 398, 7, 36, 177, 178, Mat.wallWhite)
        fill(332, 333, 7, 36, 96, 178, Mat.wallWhite)
        fill(397, 398, 7, 36, 96, 178, Mat.wallWhite)
        fill(332, 398, 7, 10, 96, 97, Mat.brick)
        fill(332, 398, 7, 10, 177, 178, Mat.brick)
        fill(332, 333, 7, 10, 96, 178, Mat.brick)
        fill(397, 398, 7, 10, 96, 178, Mat.brick)
        fill(332, 398, 37, 38, 96, 178, Mat.concrete)
        fill(334, 396, 38, 38, 98, 176, Mat.wood)
        fill(338, 386, 37, 38, 98, 111, Mat.air)
        fill(332, 398, 39, 66, 96, 97, Mat.wallWhite)
        fill(332, 398, 39, 66, 177, 178, Mat.wallWhite)
        fill(332, 333, 39, 66, 96, 178, Mat.wallWhite)
        fill(397, 398, 39, 66, 96, 178, Mat.wallWhite)
        fill(334, 396, 67, 67, 98, 176, Mat.plaster)
        flatRoof(330, 400, 94, 180, 68, Mat.concrete, Mat.brick)
        fill(345, 375, 70, 70, 110, 140, Mat.blue)
        fill(380, 392, 70, 70, 150, 165, Mat.glass)
        perimeterWalls(379, 393, 149, 166, 70, 71, Mat.woodDark)
        // Cloison gym / bibliothèque aux deux niveaux.
        fill(364, 365, 7, 36, 98, 176, Mat.plaster)
        fill(364, 365, 7, 28, 132, 140, Mat.air)
        fill(364, 365, 39, 66, 98, 176, Mat.plaster)
        fill(364, 365, 39, 60, 132, 140, Mat.air)
        // L'escalier nord traverse la cloison : cage ouverte dans la
        // cloison aux deux niveaux, sinon le mur tombe en pleine
        // volée et l'étage est inaccessible à pied.
        fill(364, 365, 7, 36, 98, 111, Mat.air)
        fill(364, 365, 39, 60, 98, 111, Mat.air)
        // Fenêtres et porte sud vers le jardin.
        windowZ(340, 355, 15, 29, 177, 178)
        windowZ(372, 390, 15, 29, 177, 178)
        windowZ(340, 355, 47, 61, 177, 178)
        windowZ(340, 355, 15, 29, 96, 97)
        windowZ(372, 390, 47, 61, 96, 97)
        windowX(120, 140, 15, 29, 397, 398)
        windowX(120, 140, 47, 61, 397, 398)
        fill(378, 386, 7, 28, 177, 178, Mat.air)
        fill(377, 377, 7, 29, 177, 178, Mat.woodDark)
        fill(387, 387, 7, 29, 177, 178, Mat.woodDark)
        fill(377, 387, 29, 29, 177, 178, Mat.woodDark)
        fill(376, 388, 5, 6, 179, 182, Mat.pavement)
        fill(356, 390, 4, 4, 183, 272, Mat.pavement)
        fill(356, 390, 5, 11, 258, 261, Mat.air)
        fill(352, 355, 5, 15, 257, 262, Mat.brick)
        fill(391, 394, 5, 15, 257, 262, Mat.brick)
        fill(352, 355, 16, 17, 257, 262, Mat.yellow)
        fill(391, 394, 16, 17, 257, 262, Mat.yellow)
        // Galerie vers la salle à manger de la villa (mur est percé).
        fill(320, 333, 5, 6, 164, 176, Mat.concrete)
        fill(320, 333, 6, 6, 164, 176, Mat.wood)
        fill(320, 333, 7, 28, 164, 165, Mat.plaster)
        fill(320, 333, 7, 28, 175, 176, Mat.plaster)
        fill(319, 334, 29, 30, 163, 177, Mat.roof)
        windowZ(324, 329, 14, 24, 164, 165)
        windowZ(324, 329, 14, 24, 175, 176)
        fill(310, 324, 7, 30, 164, 178, Mat.air)
        fill(320, 334, 7, 28, 166, 174, Mat.air)
        fill(324, 326, 7, 28, 166, 174, Mat.air)   // mur est de la villa
        // Escalier intérieur le long du mur nord, garde-corps trémie.
        stairsX(340, 100, 7)
        fill(338, 386, 39, 47, 112, 113, Mat.woodDark)
        var railX = 340
        while railX < 384 {
            fill(railX, railX + 1, 40, 45, 112, 113, Mat.air)
            railX += 4
        }
        // Gym (ouest) : tapis, tapis de course, banc de musculation.
        fill(336, 360, 6, 6, 118, 140, Mat.fabric)
        fill(334, 340, 7, 9, 146, 160, Mat.black)
        fill(334, 340, 10, 16, 146, 147, Mat.black)
        fill(354, 362, 7, 10, 148, 152, Mat.metal)
        fill(352, 363, 14, 14, 149, 151, Mat.black)
        fill(353, 354, 7, 13, 149, 151, Mat.metal)
        fill(361, 362, 7, 13, 149, 151, Mat.metal)
        fill(336, 342, 7, 12, 124, 130, Mat.blue)
        fill(336, 342, 13, 18, 124, 125, Mat.black)
        paintingZ(338, 356, 14, 26, 98, Mat.glass)
        plant(358, 166, 7)
        // Bibliothèque (est) : statue du butin sur piédestal.
        fill(368, 374, 7, 11, 106, 112, Mat.marble)
        fill(370, 372, 12, 16, 108, 110, Mat.emerald)
        putRaw(371, 17, 109, Mat.gold)
        bookshelfX(124, 152, 7, 394)
        fill(372, 390, 6, 6, 124, 156, Mat.carpet)
        sofaX(374, 390, 160, 168, 7, false, Mat.fabric)
        table(378, 386, 146, 152, 8, 13, Mat.wood)
        chair(380, 140, 8, 0, Mat.wood)
        paintingZ(372, 386, 16, 27, 98, Mat.red)
        plant(390, 116, 7)
        chandelier(382, 140, 36)
        alarmPanelZ(372, 16, 176)
        fill(334, 336, 32, 34, 98, 99, Mat.cameraDark)
        // Étage : sauna et bain à l'ouest, chambre à l'est.
        fill(336, 355, 39, 60, 120, 121, Mat.wood)
        fill(336, 355, 39, 60, 145, 146, Mat.wood)
        fill(336, 337, 39, 60, 120, 146, Mat.wood)
        // Mur est à x354-355 : couloir de 8 voxels entre le sauna et
        // la cloison (à 357-358 il n'en restait que 5, infranchissable,
        // et toute la zone bain au sud était coupée).
        fill(354, 355, 39, 60, 120, 146, Mat.wood)
        fill(354, 355, 39, 58, 130, 138, Mat.glass)
        fill(354, 355, 39, 60, 131, 137, Mat.air)   // porte du sauna
        fill(339, 351, 39, 44, 123, 128, Mat.woodDark)
        fill(339, 351, 45, 49, 123, 128, Mat.wood)
        fill(336, 352, 39, 45, 154, 172, Mat.white)
        fill(338, 350, 44, 45, 156, 170, Mat.water)
        plant(334, 148, 39)   // hors du passage le long du bain
        bed(372, 120, 39, Mat.blue)
        wardrobeZ(368, 384, 39, 170, 4, 22)
        table(386, 394, 148, 154, 39, 45, Mat.wood)
        chair(388, 158, 39, 1, Mat.wood)
        paintingZ(372, 386, 50, 61, 98, Mat.yellow)
    }

    // MARK: Jardins sud (x30-408, z318-483)

    private func buildSouthGardens() {
        // Limites et allées.
        hedgeRun(30, 408, 478, 480)
        fill(214, 237, 5, 11, 478, 480, Mat.air)
        fill(210, 213, 5, 17, 477, 481, Mat.brick)
        fill(238, 241, 5, 17, 477, 481, Mat.brick)
        fill(210, 213, 18, 19, 477, 481, Mat.yellow)
        fill(238, 241, 18, 19, 477, 481, Mat.yellow)
        hedgeRun(30, 32, 318, 480)
        hedgeRun(30, 408, 318, 320)
        fill(214, 237, 5, 11, 318, 320, Mat.air)
        fill(216, 235, 4, 4, 318, 483, Mat.pavement)
        fill(40, 400, 4, 4, 396, 405, Mat.pavement)
        fill(356, 408, 4, 4, 440, 454, Mat.pavement)
        lampPost(210, 350, 5)
        lampPost(240, 430, 5)
        bench(196, 408)
        bench(252, 326)
        // Massifs fleuris le long de l'allée principale.
        fill(206, 213, 4, 4, 330, 390, Mat.dirt)
        fill(238, 245, 4, 4, 330, 390, Mat.dirt)
        var flowerZ = 332
        while flowerZ < 390 {
            putRaw(209, 5, flowerZ, Mat.red)
            putRaw(211, 5, flowerZ + 2, Mat.yellow)
            putRaw(240, 5, flowerZ, Mat.white)
            putRaw(243, 5, flowerZ + 2, Mat.red)
            flowerZ += 6
        }

        // Tennis : court bleu, lignes blanches, filet, haie basse.
        fill(48, 176, 4, 4, 334, 432, Mat.pavement)
        fill(56, 168, 4, 4, 342, 424, Mat.blue)
        fill(64, 160, 4, 4, 350, 416, Mat.poolTile)
        fill(64, 160, 4, 4, 350, 351, Mat.white)
        fill(64, 160, 4, 4, 415, 416, Mat.white)
        fill(64, 65, 4, 4, 350, 416, Mat.white)
        fill(159, 160, 4, 4, 350, 416, Mat.white)
        fill(110, 112, 4, 4, 350, 416, Mat.white)
        fill(54, 55, 5, 16, 380, 386, Mat.black)
        fill(169, 170, 5, 16, 380, 386, Mat.black)
        fill(56, 168, 5, 12, 382, 384, Mat.black)
        fill(56, 168, 13, 13, 382, 384, Mat.white)
        fill(48, 176, 5, 9, 334, 335, Mat.hedge)
        fill(48, 176, 5, 9, 431, 432, Mat.hedge)
        fill(48, 49, 5, 9, 334, 432, Mat.hedge)
        fill(175, 176, 5, 9, 334, 395, Mat.hedge)
        fill(175, 176, 5, 9, 406, 432, Mat.hedge)
        bench(96, 326)
        lampPost(52, 338, 5)
        lampPost(172, 424, 5)

        buildPoolHouse()
        buildOrangery()

        // Étang et pont de bois.
        fill(196, 292, 4, 5, 426, 428, Mat.stone)
        fill(196, 292, 4, 5, 466, 468, Mat.stone)
        fill(196, 198, 4, 5, 426, 468, Mat.stone)
        fill(290, 292, 4, 5, 426, 468, Mat.stone)
        fill(200, 288, 2, 3, 430, 464, Mat.poolTile)
        fill(200, 288, 4, 4, 430, 464, Mat.water)
        fill(239, 249, 6, 6, 424, 470, Mat.wood)
        fill(239, 240, 4, 5, 430, 431, Mat.woodDark)
        fill(248, 249, 4, 5, 430, 431, Mat.woodDark)
        fill(239, 240, 4, 5, 462, 463, Mat.woodDark)
        fill(248, 249, 4, 5, 462, 463, Mat.woodDark)
        fill(239, 239, 7, 10, 426, 468, Mat.woodDark)
        fill(249, 249, 7, 10, 426, 468, Mat.woodDark)
        sphere(206, 8, 436, 4, Mat.leaves)
        sphere(282, 8, 458, 4, Mat.leaves)
        sphere(282, 8, 436, 4, Mat.leaves)

        // Verger sud-ouest.
        tree(65, 455)
        tree(110, 455)
        tree(155, 455)
        sphere(88, 9, 440, 5, Mat.hedge)
        sphere(132, 9, 440, 5, Mat.hedge)

        // Carport sud-est : toit sur poteaux, voiture, établi, caisses.
        fill(324, 400, 4, 4, 428, 472, Mat.pavement)
        fill(328, 330, 5, 29, 432, 434, Mat.woodDark)
        fill(392, 394, 5, 29, 432, 434, Mat.woodDark)
        fill(328, 330, 5, 29, 464, 466, Mat.woodDark)
        fill(392, 394, 5, 29, 464, 466, Mat.woodDark)
        fill(320, 404, 30, 32, 424, 476, Mat.roof)
        carX(338, 438, Mat.blue)
        fill(386, 398, 5, 12, 430, 446, Mat.wood)
        fill(386, 398, 13, 13, 430, 446, Mat.woodDark)
        crate(330, 5, 458, 7)
        crate(342, 5, 460, 6)
        fill(382, 384, 5, 12, 458, 466, Mat.blue)
        fill(382, 384, 13, 13, 458, 466, Mat.black)
    }

    private func buildPoolHouse() {
        fill(196, 296, 5, 6, 340, 404, Mat.concrete)
        fill(198, 294, 6, 6, 342, 402, Mat.wood)
        fill(196, 296, 7, 32, 340, 341, Mat.plaster)
        fill(196, 296, 7, 32, 403, 404, Mat.plaster)
        fill(196, 197, 7, 32, 340, 404, Mat.plaster)
        fill(295, 296, 7, 32, 340, 404, Mat.plaster)
        flatRoof(192, 300, 336, 408, 33, Mat.woodDark, Mat.woodDark)
        windowZ(210, 240, 10, 28, 403, 404)
        windowZ(255, 285, 10, 28, 403, 404)
        windowZ(210, 235, 14, 28, 340, 341)
        windowX(360, 385, 14, 28, 295, 296)
        windowX(360, 385, 14, 28, 196, 197)
        fill(244, 252, 7, 28, 340, 341, Mat.air)
        fill(244, 252, 7, 28, 403, 404, Mat.air)
        fill(242, 254, 5, 6, 336, 339, Mat.pavement)
        fill(242, 254, 5, 6, 405, 408, Mat.pavement)
        // Bar (caisse du butin sur le comptoir), tabourets, canapé.
        fill(230, 262, 7, 13, 368, 374, Mat.wood)
        fill(229, 263, 14, 14, 367, 375, Mat.marble)
        fill(234, 236, 15, 19, 369, 370, Mat.emerald)
        fill(256, 258, 15, 18, 369, 370, Mat.red)
        chair(234, 378, 7, 1, Mat.wood)
        chair(242, 378, 7, 1, Mat.wood)
        chair(250, 378, 7, 1, Mat.wood)
        // Salon ouest décalé vers le mur : couloir libre entre le
        // canapé/la table et le bar, sinon la moitié sud du pool
        // house (et sa porte sud) est coupée du nord par le mobilier.
        sofaX(202, 228, 348, 356, 7, true, Mat.fabric)
        table(206, 218, 360, 366, 7, 12, Mat.wood)
        plant(202, 390, 7)
        crate(202, 7, 376, 6)
        // Sauna en bois à l'est.
        fill(268, 292, 7, 28, 348, 349, Mat.wood)
        fill(268, 292, 7, 28, 371, 372, Mat.wood)
        fill(268, 269, 7, 28, 348, 372, Mat.wood)
        fill(291, 292, 7, 28, 348, 372, Mat.wood)
        fill(268, 269, 7, 26, 358, 366, Mat.glass)
        fill(268, 269, 7, 28, 359, 365, Mat.air)   // porte du sauna
        fill(272, 289, 7, 12, 352, 357, Mat.woodDark)
        fill(272, 289, 13, 17, 352, 357, Mat.wood)
        alarmPanelZ(256, 16, 342)
        fill(200, 202, 29, 31, 342, 343, Mat.cameraDark)
        // Terrasse sud et pergola face à l'étang.
        fill(196, 296, 5, 5, 406, 422, Mat.wood)
        fill(202, 203, 6, 28, 410, 411, Mat.woodDark)
        fill(288, 289, 6, 28, 410, 411, Mat.woodDark)
        fill(202, 203, 6, 28, 418, 419, Mat.woodDark)
        fill(288, 289, 6, 28, 418, 419, Mat.woodDark)
        var beamX = 200
        while beamX <= 290 {
            fill(beamX, beamX + 1, 29, 30, 408, 421, Mat.woodDark)
            beamX += 8
        }
        fill(200, 292, 29, 30, 410, 411, Mat.woodDark)
        fill(200, 292, 29, 30, 418, 419, Mat.woodDark)
        table(238, 254, 410, 416, 6, 12, Mat.wood)
        chair(242, 406, 6, 0, Mat.fabric)
        chair(242, 418, 6, 1, Mat.fabric)
    }

    private func buildOrangery() {
        fill(316, 400, 5, 6, 336, 408, Mat.concrete)
        fill(318, 398, 6, 6, 338, 406, Mat.pavement)
        perimeterWalls(316, 400, 336, 408, 7, 28, Mat.glass)
        // Montants bois sur le verre.
        fill(316, 318, 7, 30, 336, 338, Mat.woodDark)
        fill(398, 400, 7, 30, 336, 338, Mat.woodDark)
        fill(316, 318, 7, 30, 406, 408, Mat.woodDark)
        fill(398, 400, 7, 30, 406, 408, Mat.woodDark)
        fill(356, 358, 7, 30, 336, 337, Mat.woodDark)
        fill(356, 358, 7, 30, 407, 408, Mat.woodDark)
        fill(316, 317, 7, 30, 370, 372, Mat.woodDark)
        fill(399, 400, 7, 30, 370, 372, Mat.woodDark)
        fill(316, 316, 7, 28, 362, 370, Mat.air)
        fill(310, 315, 5, 6, 360, 372, Mat.pavement)   // seuil
        // Toit vitré sur poutres.
        perimeterWalls(316, 400, 336, 408, 29, 30, Mat.woodDark)
        var beamX = 324
        while beamX <= 392 {
            fill(beamX, beamX + 1, 29, 30, 336, 408, Mat.woodDark)
            beamX += 16
        }
        fill(317, 399, 31, 31, 337, 407, Mat.glass)
        // Rangées de plantes, fontaine centrale, table.
        plant(326, 348, 7)
        plant(326, 366, 7)
        plant(326, 384, 7)
        plant(386, 348, 7)
        plant(386, 366, 7)
        plant(386, 384, 7)
        fill(350, 366, 7, 10, 364, 380, Mat.stone)
        fill(352, 364, 10, 10, 366, 378, Mat.water)
        fill(357, 359, 7, 12, 371, 373, Mat.metal)
        table(340, 352, 388, 394, 7, 12, Mat.wood)
        chair(344, 398, 7, 1, Mat.wood)
        crate(376, 7, 392, 6)
        sphere(342, 20, 352, 7, Mat.leaves)
        fill(341, 342, 7, 16, 351, 352, Mat.trunk)
        sphere(374, 20, 352, 7, Mat.leaves)
        fill(373, 374, 7, 16, 351, 352, Mat.trunk)
    }

    // MARK: Maison voisine A, brique (x500-660, z56-166) + garage

    private func buildNeighbourA() {
        // Portails dans la haie ouest, allée et descente de garage.
        fill(452, 454, 5, 11, 100, 110, Mat.air)
        fill(452, 454, 5, 11, 148, 178, Mat.air)
        fill(451, 455, 5, 15, 96, 99, Mat.brick)
        fill(451, 455, 5, 15, 111, 114, Mat.brick)
        fill(451, 455, 16, 17, 96, 99, Mat.yellow)
        fill(451, 455, 16, 17, 111, 114, Mat.yellow)
        fill(455, 500, 4, 4, 102, 110, Mat.pavement)
        fill(455, 502, 4, 4, 150, 176, Mat.pavement)
        lampPost(470, 130, 5)
        tree(680, 80)
        tree(680, 150)
        sphere(480, 9, 70, 6, Mat.hedge)
        sphere(480, 9, 200, 6, Mat.hedge)
        // Poteau caméra du portail.
        fill(456, 457, 5, 29, 98, 99, Mat.black)
        fill(456, 458, 30, 32, 98, 100, Mat.cameraDark)

        // Maison : brique, deux niveaux, toit en pente.
        fill(500, 660, 5, 6, 56, 166, Mat.concrete)
        fill(502, 658, 6, 6, 58, 164, Mat.wood)
        fill(500, 660, 7, 36, 56, 57, Mat.brick)
        fill(500, 660, 7, 36, 165, 166, Mat.brick)
        fill(500, 501, 7, 36, 56, 166, Mat.brick)
        fill(659, 660, 7, 36, 56, 166, Mat.brick)
        fill(500, 660, 37, 38, 56, 166, Mat.concrete)
        fill(502, 658, 38, 38, 58, 164, Mat.wood)
        fill(588, 636, 37, 38, 148, 161, Mat.air)
        fill(500, 660, 39, 64, 56, 57, Mat.brick)
        fill(500, 660, 39, 64, 165, 166, Mat.brick)
        fill(500, 501, 39, 64, 56, 166, Mat.brick)
        fill(659, 660, 39, 64, 56, 166, Mat.brick)
        fill(502, 658, 65, 65, 58, 164, Mat.plaster)
        gableX(500, 56, 166, 65, 84, Mat.brick)
        gableX(659, 56, 166, 65, 84, Mat.brick)
        pitchedRoofX(494, 666, 50, 172, 66, 84, Mat.terracotta)
        fill(610, 616, 78, 92, 104, 110, Mat.brick)
        fill(609, 617, 93, 93, 103, 111, Mat.concrete)
        fill(612, 614, 93, 93, 106, 108, Mat.black)
        // Cloisons et escalier.
        fill(580, 581, 7, 36, 58, 164, Mat.plaster)
        fill(580, 581, 7, 28, 104, 112, Mat.air)
        fill(502, 578, 7, 36, 110, 111, Mat.plaster)
        fill(536, 544, 7, 28, 110, 111, Mat.air)
        fill(580, 581, 39, 64, 58, 164, Mat.plaster)
        fill(580, 581, 39, 60, 104, 112, Mat.air)
        stairsX(590, 150, 7)
        fill(588, 640, 39, 47, 162, 163, Mat.woodDark)
        // Porte ouest et porche. La porte est décalée au nord de la
        // cloison intérieure (z110-111) : centrée dessus, il ne
        // restait qu'un slot de 0,6 m pile, infranchissable.
        fill(500, 501, 7, 28, 100, 108, Mat.air)
        fill(500, 501, 7, 29, 99, 99, Mat.woodDark)
        fill(500, 501, 7, 29, 109, 109, Mat.woodDark)
        fill(500, 501, 29, 29, 99, 109, Mat.woodDark)
        fill(492, 499, 5, 6, 100, 116, Mat.pavement)
        fill(492, 493, 7, 28, 96, 97, Mat.woodDark)
        fill(492, 493, 7, 28, 114, 115, Mat.woodDark)
        fill(490, 502, 29, 30, 98, 118, Mat.roof)
        alarmPanelX(502, 16, 94)
        // Fenêtres.
        windowX(70, 86, 15, 29, 500, 501)
        windowX(126, 142, 15, 29, 500, 501)
        windowX(70, 86, 47, 61, 500, 501)
        windowX(126, 142, 47, 61, 500, 501)
        windowZ(520, 545, 15, 29, 165, 166)
        windowZ(585, 615, 15, 29, 165, 166)
        windowZ(520, 545, 47, 61, 165, 166)
        windowZ(520, 545, 15, 29, 56, 57)
        windowZ(585, 615, 47, 61, 56, 57)
        windowX(90, 110, 15, 29, 659, 660)
        windowX(90, 110, 47, 61, 659, 660)
        // Rez-de-chaussée : salon, salle à manger (argenterie), cuisine.
        sofaX(512, 540, 66, 74, 7, true, Mat.fabric)
        table(518, 532, 82, 88, 7, 11, Mat.wood)
        fill(502, 503, 14, 27, 68, 86, Mat.black)
        table(528, 552, 124, 134, 7, 13, Mat.wood)
        chair(534, 118, 7, 0, Mat.wood)
        chair(547, 118, 7, 0, Mat.wood)
        chair(534, 138, 7, 1, Mat.wood)
        chair(547, 138, 7, 1, Mat.wood)
        bookshelfZ(512, 536, 7, 158)
        plant(566, 152, 7)
        fill(600, 656, 7, 13, 58, 64, Mat.wood)
        fill(599, 657, 14, 14, 57, 65, Mat.marble)
        fill(646, 654, 7, 27, 66, 74, Mat.metal)
        table(606, 626, 84, 92, 7, 12, Mat.wood)
        chair(612, 96, 7, 1, Mat.wood)
        paintingZ(520, 540, 16, 27, 58, Mat.blue)
        chandelier(540, 128, 36)
        // Étage : deux chambres, salle de bain, bureau.
        bed(512, 64, 39, Mat.red)
        wardrobeZ(540, 556, 39, 58, 4, 22)
        bed(600, 64, 39, Mat.blue)
        table(632, 646, 92, 98, 39, 45, Mat.wood)
        chair(636, 102, 39, 1, Mat.wood)
        fill(512, 528, 39, 45, 140, 158, Mat.white)
        fill(514, 526, 44, 45, 142, 156, Mat.water)
        bookshelfZ(600, 624, 39, 158)
        plant(566, 152, 39)

        // Garage détaché au sud, voiture dedans.
        fill(500, 584, 5, 6, 182, 232, Mat.concrete)
        fill(500, 584, 7, 32, 182, 183, Mat.wallWhite)
        fill(500, 584, 7, 32, 231, 232, Mat.wallWhite)
        fill(500, 501, 7, 32, 182, 232, Mat.wallWhite)
        fill(583, 584, 7, 32, 182, 232, Mat.wallWhite)
        flatRoof(496, 588, 178, 236, 33, Mat.concrete, Mat.brick)
        fill(500, 501, 7, 28, 196, 220, Mat.air)
        fill(494, 499, 5, 6, 194, 222, Mat.pavement)   // seuil
        fill(500, 501, 29, 30, 196, 220, Mat.woodDark)
        windowZ(520, 545, 18, 28, 231, 232)
        // Voiture le long de x : en long (z), elle coupait le garage
        // en deux moitiés sans passage aux extrémités.
        carX(518, 198, Mat.red)
        fill(556, 580, 7, 20, 184, 186, Mat.woodDark)
        crate(566, 7, 214, 7)
        fill(504, 509, 7, 9, 222, 227, Mat.black)
        fill(504, 509, 10, 12, 222, 227, Mat.black)
    }

    // MARK: Maison voisine B, moderne (x496-656, z236-346) + piscine

    private func buildNeighbourB() {
        fill(452, 454, 5, 11, 240, 250, Mat.air)
        fill(452, 454, 5, 11, 298, 328, Mat.air)
        fill(451, 455, 5, 15, 236, 239, Mat.concrete)
        fill(451, 455, 5, 15, 251, 254, Mat.concrete)
        fill(455, 496, 4, 4, 242, 250, Mat.pavement)
        fill(455, 498, 4, 4, 300, 326, Mat.pavement)
        tree(475, 270)
        tree(680, 260)
        sphere(480, 9, 350, 6, Mat.hedge)
        lampPost(470, 285, 5)

        // Maison moderne : béton, grandes baies, toit plat.
        fill(496, 656, 5, 6, 236, 346, Mat.concrete)
        fill(498, 654, 6, 6, 238, 344, Mat.marble)
        fill(496, 656, 7, 36, 236, 237, Mat.concrete)
        fill(496, 656, 7, 36, 345, 346, Mat.concrete)
        fill(496, 497, 7, 36, 236, 346, Mat.concrete)
        fill(655, 656, 7, 36, 236, 346, Mat.concrete)
        fill(496, 656, 37, 38, 236, 346, Mat.concrete)
        fill(498, 654, 38, 38, 238, 344, Mat.wood)
        fill(588, 636, 37, 38, 318, 331, Mat.air)
        fill(496, 656, 39, 64, 236, 237, Mat.wallWhite)
        fill(496, 656, 39, 64, 345, 346, Mat.wallWhite)
        fill(496, 497, 39, 64, 236, 346, Mat.wallWhite)
        fill(655, 656, 39, 64, 236, 346, Mat.wallWhite)
        fill(498, 654, 65, 65, 238, 344, Mat.plaster)
        flatRoof(490, 662, 230, 352, 66, Mat.concrete, Mat.concrete)
        fill(520, 580, 68, 68, 260, 300, Mat.blue)
        fill(576, 577, 7, 36, 238, 344, Mat.plaster)
        fill(576, 577, 7, 28, 284, 292, Mat.air)
        fill(576, 577, 39, 64, 238, 344, Mat.plaster)
        fill(576, 577, 39, 60, 284, 292, Mat.air)
        stairsX(590, 320, 7)
        // Baies vitrées et portes.
        windowZ(510, 560, 9, 32, 345, 346)
        windowZ(580, 640, 9, 32, 345, 346)
        windowX(255, 290, 9, 32, 496, 497)
        windowZ(510, 545, 44, 61, 345, 346)
        windowZ(585, 630, 44, 61, 345, 346)
        windowZ(520, 560, 44, 61, 236, 237)
        windowX(260, 295, 44, 61, 496, 497)
        fill(496, 497, 7, 28, 242, 250, Mat.air)
        fill(496, 497, 7, 28, 300, 308, Mat.air)
        fill(490, 495, 5, 6, 240, 252, Mat.pavement)   // seuils
        fill(490, 495, 5, 6, 298, 310, Mat.pavement)
        alarmPanelX(498, 16, 254)
        fill(494, 496, 32, 34, 238, 239, Mat.cameraDark)
        // Séjour, cuisine, bureau (console du butin sur le bureau).
        sofaX(512, 548, 262, 272, 7, true, Mat.fabric)
        table(520, 544, 284, 292, 7, 12, Mat.wood)
        fill(498, 499, 14, 27, 262, 282, Mat.black)
        fill(510, 570, 7, 13, 238, 244, Mat.wood)
        fill(509, 571, 14, 14, 237, 245, Mat.marble)
        fill(560, 568, 7, 27, 246, 254, Mat.metal)
        table(600, 624, 300, 308, 7, 12, Mat.woodDark)
        fill(608, 616, 13, 15, 302, 306, Mat.black)
        chair(608, 312, 7, 1, Mat.black)
        bookshelfX(250, 280, 7, 652)
        plant(586, 246, 7)
        paintingZ(590, 614, 16, 27, 238, Mat.emerald)
        chandelier(532, 276, 36)
        // Étage.
        bed(512, 246, 39, Mat.fabric)
        wardrobeZ(540, 556, 39, 238, 4, 22)
        fill(512, 528, 39, 45, 316, 334, Mat.white)
        fill(514, 526, 44, 45, 318, 332, Mat.water)
        sofaX(596, 628, 256, 264, 39, true, Mat.fabric)
        table(604, 620, 274, 280, 39, 44, Mat.wood)
        bookshelfZ(600, 624, 39, 338)
        plant(586, 330, 39)

        // Carport est et piscine sud.
        fill(662, 700, 4, 4, 290, 340, Mat.pavement)
        fill(666, 668, 5, 29, 294, 296, Mat.woodDark)
        fill(694, 696, 5, 29, 294, 296, Mat.woodDark)
        fill(666, 668, 5, 29, 332, 334, Mat.woodDark)
        fill(694, 696, 5, 29, 332, 334, Mat.woodDark)
        fill(662, 700, 30, 32, 290, 340, Mat.roof)
        carZ(674, 296, Mat.white)
        fill(504, 602, 4, 4, 356, 400, Mat.pavement)
        fill(510, 596, 2, 3, 362, 394, Mat.poolTile)
        perimeterWalls(510, 596, 362, 394, 4, 5, Mat.poolTile)
        fill(511, 595, 5, 5, 363, 393, Mat.water)
        fill(511, 595, 4, 4, 363, 393, Mat.poolTile)
        perimeterWalls(509, 597, 361, 395, 5, 6, Mat.white)
        fill(511, 516, 4, 5, 363, 365, Mat.poolTile)
        fill(598, 601, 5, 6, 366, 374, Mat.wood)
        fill(598, 601, 7, 10, 366, 367, Mat.fabric)
        fill(598, 601, 5, 6, 380, 388, Mat.wood)
        fill(603, 603, 5, 24, 360, 360, Mat.woodDark)
        fill(598, 608, 25, 25, 356, 364, Mat.red)
        fill(600, 606, 26, 26, 358, 362, Mat.white)
    }

    // MARK: Parc sud-est (x452-703, z404-483)

    private func buildSouthEastPark() {
        fill(452, 454, 5, 11, 430, 442, Mat.air)
        fill(455, 700, 4, 4, 438, 446, Mat.pavement)
        fill(560, 568, 4, 4, 404, 483, Mat.pavement)
        tree(500, 425)
        tree(620, 425)
        tree(500, 465)
        tree(660, 465)
        sphere(540, 9, 420, 5, Mat.hedge)
        sphere(600, 9, 460, 6, Mat.hedge)
        bench(520, 432)
        bench(600, 452)
        lampPost(470, 440, 5)
        lampPost(690, 440, 5)
        // Pergola pique-nique.
        fill(474, 476, 5, 28, 412, 414, Mat.woodDark)
        fill(524, 526, 5, 28, 412, 414, Mat.woodDark)
        fill(474, 476, 5, 28, 432, 434, Mat.woodDark)
        fill(524, 526, 5, 28, 432, 434, Mat.woodDark)
        var beamX = 472
        while beamX <= 528 {
            fill(beamX, beamX + 1, 29, 30, 410, 436, Mat.woodDark)
            beamX += 8
        }
        fill(472, 528, 29, 30, 412, 414, Mat.woodDark)
        fill(472, 528, 29, 30, 432, 434, Mat.woodDark)
        table(492, 512, 418, 424, 5, 11, Mat.wood)
        bench(492, 426)
        // Aire de jeux : toboggan, balançoires, bac à sable.
        fill(590, 606, 5, 20, 410, 426, Mat.wood)
        fill(578, 589, 5, 8, 414, 422, Mat.wood)
        fill(584, 589, 9, 14, 414, 422, Mat.wood)
        fill(607, 618, 14, 16, 414, 422, Mat.blue)
        fill(619, 630, 8, 10, 414, 422, Mat.blue)
        fill(631, 642, 5, 6, 414, 422, Mat.blue)
        fill(580, 582, 5, 26, 452, 454, Mat.metal)
        fill(580, 582, 5, 26, 478, 480, Mat.metal)
        fill(580, 582, 27, 28, 452, 480, Mat.metal)
        fill(581, 581, 14, 26, 460, 460, Mat.black)
        fill(581, 581, 14, 26, 466, 466, Mat.black)
        fill(578, 584, 12, 13, 458, 468, Mat.wood)
        fill(581, 581, 14, 26, 472, 472, Mat.black)
        fill(578, 584, 12, 13, 470, 474, Mat.wood)
        fill(500, 540, 4, 5, 455, 475, Mat.sand)
        perimeterWalls(499, 541, 454, 476, 5, 6, Mat.wood)
        // Remise en bois au fond du parc.
        fill(636, 696, 5, 6, 448, 478, Mat.concrete)
        fill(636, 696, 7, 26, 448, 449, Mat.wood)
        fill(636, 696, 7, 26, 477, 478, Mat.wood)
        fill(636, 637, 7, 26, 448, 478, Mat.wood)
        fill(695, 696, 7, 26, 448, 478, Mat.wood)
        flatRoof(632, 700, 444, 482, 27, Mat.roof, Mat.roof)
        fill(636, 637, 7, 28, 460, 468, Mat.air)
        fill(630, 635, 5, 6, 458, 470, Mat.concrete)   // seuil
        windowZ(656, 676, 14, 22, 477, 478)
        crate(646, 7, 456, 7)
        crate(660, 7, 456, 6)
        fill(680, 692, 7, 14, 452, 460, Mat.woodDark)
    }

    // MARK: Mobilier de rue

    private func buildStreetFurniture() {
        carX(96, 500, Mat.blue)
        carX(560, 524, Mat.red)
        carZ(420, 190, Mat.white)
        // Arrêt de bus sur le trottoir sud.
        fill(302, 303, 5, 28, 490, 491, Mat.black)
        fill(332, 333, 5, 28, 490, 491, Mat.black)
        fill(298, 340, 29, 31, 483, 493, Mat.black)
        bench(308, 486)
        fill(344, 344, 5, 24, 488, 488, Mat.black)
        fill(342, 346, 25, 30, 488, 488, Mat.white)
        // Poubelles et poteau caméra de l'avenue.
        fill(150, 153, 5, 12, 486, 489, Mat.metal)
        fill(650, 653, 5, 12, 486, 489, Mat.metal)
        fill(410, 411, 5, 32, 276, 277, Mat.black)
        fill(409, 411, 33, 35, 276, 278, Mat.cameraDark)
    }

    // MARK: - Garage attenant (x18-54, z82-120)

    private func buildGarage() {
        // Dalle et murs (épaisseur 2), soubassement brique.
        fill(18, 54, 5, 6, 82, 120, Mat.concrete)
        fill(18, 54, 6, 6, 82, 120, Mat.pavement)
        perimeterWalls(18, 19, 82, 120, 7, 34, Mat.wallWhite)
        fill(53, 54, 7, 34, 82, 120, Mat.wallWhite)
        fill(18, 54, 7, 34, 82, 83, Mat.wallWhite)
        fill(18, 54, 7, 34, 119, 120, Mat.wallWhite)
        perimeterWalls(18, 19, 82, 120, 7, 10, Mat.brick)
        fill(53, 54, 7, 10, 82, 120, Mat.brick)
        fill(18, 54, 7, 10, 82, 83, Mat.brick)
        fill(18, 54, 7, 10, 119, 120, Mat.brick)
        // Toit plat avec acrotère.
        fill(16, 56, 35, 36, 80, 122, Mat.concrete)
        perimeterWalls(16, 56, 80, 122, 37, 38, Mat.brick)
        fill(20, 30, 37, 37, 86, 96, Mat.blue)             // panneau solaire
        // Ouverture côté rue (sud) + linteau + seuil en pente douce.
        fill(24, 48, 7, 30, 119, 120, Mat.air)
        fill(24, 48, 31, 31, 119, 120, Mat.woodDark)
        fill(24, 48, 5, 6, 121, 123, Mat.pavement)
        // Porte battante relevée, visible sous le plafond.
        fill(24, 48, 31, 31, 112, 118, Mat.metal)
        // Fenêtre ouest et porte vers la cuisine (mur est partagé).
        windowX(92, 104, 18, 28, 18, 19)
        fill(53, 56, 7, 28, 96, 103, Mat.air)
        fill(53, 56, 29, 29, 96, 103, Mat.woodDark)
        alarmPanelX(52, 16, 92)

        // ---- Voiture rouge (nez vers la rue, au sud) ----
        // Roues.
        fill(25, 28, 7, 12, 90, 95, Mat.black)
        fill(43, 46, 7, 12, 90, 95, Mat.black)
        fill(25, 28, 7, 12, 106, 111, Mat.black)
        fill(43, 46, 7, 12, 106, 111, Mat.black)
        fill(24, 24, 9, 10, 92, 93, Mat.metal)
        fill(47, 47, 9, 10, 92, 93, Mat.metal)
        fill(24, 24, 9, 10, 108, 109, Mat.metal)
        fill(47, 47, 9, 10, 108, 109, Mat.metal)
        // Carrosserie basse, capot et coffre.
        fill(26, 45, 11, 16, 86, 114, Mat.red)
        fill(26, 45, 17, 17, 86, 114, Mat.red)             // capot, coffre, tablier
        fill(27, 44, 12, 12, 114, 114, Mat.black)          // calandre
        fill(27, 31, 14, 15, 114, 114, Mat.yellow)         // phares
        fill(40, 44, 14, 15, 114, 114, Mat.yellow)
        fill(27, 31, 14, 15, 86, 86, Mat.red)
        fill(32, 39, 13, 14, 86, 86, Mat.white)            // plaque
        fill(26, 45, 10, 10, 86, 114, Mat.black)           // bas de caisse
        // Habitacle vitré + toit.
        fill(28, 43, 18, 23, 93, 105, Mat.glass)
        fill(28, 43, 18, 23, 93, 94, Mat.red)
        fill(28, 43, 18, 23, 104, 105, Mat.red)
        fill(27, 44, 24, 24, 92, 106, Mat.red)
        fill(34, 37, 18, 22, 97, 101, Mat.black)           // sièges (vus au travers)
        // Rétroviseurs.
        fill(24, 27, 19, 20, 103, 104, Mat.red)
        fill(44, 47, 19, 20, 103, 104, Mat.red)

        // ---- Aménagement du garage ----
        // Établi contre le mur est (la montre est posée dessus).
        fill(48, 52, 7, 12, 86, 96, Mat.wood)
        fill(48, 52, 13, 13, 86, 96, Mat.woodDark)
        fill(49, 51, 14, 16, 88, 90, Mat.red)              // caisse à outils
        fill(49, 50, 14, 15, 93, 94, Mat.metal)
        // Étagères nord avec cartons et bidons.
        fill(22, 44, 7, 24, 84, 86, Mat.woodDark)
        fill(23, 29, 9, 13, 84, 86, Mat.wood)
        fill(31, 36, 9, 13, 84, 86, Mat.blue)
        fill(38, 43, 9, 13, 84, 86, Mat.yellow)
        fill(23, 28, 16, 20, 84, 86, Mat.books)
        fill(30, 35, 16, 20, 84, 86, Mat.wood)
        fill(37, 42, 16, 20, 84, 86, Mat.metal)
        // Pneus, vélo, tondeuse rangés côté ouest : le couloir est
        // (x48-52) reste libre de l'ouverture rue à la porte cuisine
        // et à l'établi. Avant, la tondeuse fermait ce couloir au sud
        // et l'établi au nord : l'intérieur du garage était isolé.
        fill(20, 25, 7, 9, 100, 105, Mat.black)
        fill(20, 25, 10, 12, 100, 105, Mat.black)
        fill(21, 24, 13, 13, 101, 104, Mat.metal)
        fill(20, 21, 7, 13, 90, 95, Mat.blue)
        fill(20, 21, 14, 14, 90, 95, Mat.black)
        fill(19, 24, 7, 11, 112, 117, Mat.red)
        fill(21, 22, 12, 18, 116, 117, Mat.black)
        // Congélateur et chauffe-eau.
        fill(48, 52, 7, 18, 84, 85, Mat.white)
        fill(20, 24, 7, 26, 84, 88, Mat.metal)
        // Néons au plafond.
        fill(28, 44, 34, 34, 94, 95, Mat.white)
        fill(28, 44, 34, 34, 106, 107, Mat.white)
    }

    // MARK: - Structure de la villa

    private func buildVillaStructure(vaultClosed: Bool) {
        // Dalles rez-de-chaussée et étage.
        fill(55, 185, 5, 6, 40, 120, Mat.concrete)
        fill(55, 185, 6, 6, 40, 120, Mat.wood)
        fill(55, 185, 37, 38, 40, 120, Mat.concrete)
        fill(55, 185, 38, 38, 40, 120, Mat.wood)
        // Trémie d'escalier (l'escalier monte du sud vers le nord).
        fill(117, 126, 37, 38, 64, 114, Mat.air)
        // Balcon sud de l'étage + colonnes.
        fill(144, 182, 37, 37, 121, 132, Mat.concrete)
        fill(144, 182, 38, 38, 121, 132, Mat.wood)
        fill(145, 147, 6, 36, 129, 131, Mat.plaster)
        fill(179, 181, 6, 36, 129, 131, Mat.plaster)
        // Garde-corps du balcon (verre + main courante).
        fill(144, 182, 39, 46, 132, 132, Mat.glass)
        fill(144, 144, 39, 46, 121, 132, Mat.glass)
        fill(182, 182, 39, 46, 121, 132, Mat.glass)
        fill(144, 182, 47, 47, 132, 132, Mat.woodDark)
        fill(144, 144, 47, 47, 121, 132, Mat.woodDark)
        fill(182, 182, 47, 47, 121, 132, Mat.woodDark)

        // Murs périmètre épaisseur 2, deux niveaux.
        // Rez-de-chaussée y7-36, soubassement brique y7-10.
        fill(55, 185, 7, 36, 40, 41, Mat.wallWhite)
        fill(55, 185, 7, 36, 119, 120, Mat.wallWhite)
        fill(55, 56, 7, 36, 40, 120, Mat.wallWhite)
        fill(184, 185, 7, 36, 40, 120, Mat.wallWhite)
        fill(55, 185, 7, 10, 40, 41, Mat.brick)
        fill(55, 185, 7, 10, 119, 120, Mat.brick)
        fill(55, 56, 7, 10, 40, 120, Mat.brick)
        fill(184, 185, 7, 10, 40, 120, Mat.brick)
        // Étage y39-66, bandeau plaster entre niveaux.
        fill(55, 185, 39, 66, 40, 41, Mat.wallWhite)
        fill(55, 185, 39, 66, 119, 120, Mat.wallWhite)
        fill(55, 56, 39, 66, 40, 120, Mat.wallWhite)
        fill(184, 185, 39, 66, 40, 120, Mat.wallWhite)
        fill(54, 186, 37, 38, 39, 39, Mat.plaster)
        fill(54, 186, 37, 38, 121, 121, Mat.plaster)
        fill(54, 54, 37, 38, 40, 120, Mat.plaster)
        fill(186, 186, 37, 38, 40, 120, Mat.plaster)
        // Angles en pierre de taille simulée.
        fill(54, 57, 7, 66, 39, 42, Mat.plaster)
        fill(183, 186, 7, 66, 39, 42, Mat.plaster)
        fill(54, 57, 7, 66, 118, 121, Mat.plaster)
        fill(183, 186, 7, 66, 118, 121, Mat.plaster)

        fill(57, 183, 67, 67, 42, 118, Mat.plaster)        // plafond étage
        // Cloisons intérieures (épaisseur 2, plaster) aux deux niveaux.
        // Verticales x100-101 (ouest) et x140-141 (est), hall au centre.
        fill(100, 101, 7, 36, 42, 118, Mat.plaster)
        fill(140, 141, 7, 36, 42, 118, Mat.plaster)
        fill(100, 101, 39, 66, 42, 118, Mat.plaster)
        fill(140, 141, 39, 66, 42, 118, Mat.plaster)
        // Horizontales z83-84 côté ouest et côté est.
        fill(57, 99, 7, 36, 83, 84, Mat.plaster)
        fill(142, 183, 7, 36, 83, 84, Mat.plaster)
        fill(57, 99, 39, 66, 83, 84, Mat.plaster)
        fill(142, 183, 39, 66, 83, 84, Mat.plaster)
        // Salle du coffre nord-est : doublage béton renforcé.
        fill(156, 157, 7, 36, 42, 71, Mat.concrete)
        fill(156, 183, 7, 36, 70, 71, Mat.concrete)
        fill(182, 183, 7, 36, 42, 71, Mat.concrete)
        fill(152, 183, 7, 36, 42, 43, Mat.concrete)

        // Portes intérieures (ouvertures 0,8 x 2,2 m : le step-assist
        // soulève le joueur de 0,55 m, un linteau à 2,0 m le bloquerait
        // dès qu'un seuil ou un tapis borde la porte).
        // Rez-de-chaussée.
        fill(100, 101, 7, 28, 60, 67, Mat.air)             // hall -> salon
        fill(100, 101, 7, 28, 96, 103, Mat.air)            // hall -> cuisine
        fill(140, 141, 7, 28, 52, 59, Mat.air)             // hall -> antichambre
        fill(140, 141, 7, 28, 96, 103, Mat.air)            // hall -> salle à manger
        fill(76, 83, 7, 28, 83, 84, Mat.air)               // salon <-> cuisine
        fill(143, 150, 7, 28, 83, 84, Mat.air)             // antichambre <-> salle à manger
        // Étage.
        fill(100, 101, 39, 60, 60, 67, Mat.air)            // couloir -> chambre 1
        fill(100, 101, 39, 60, 96, 103, Mat.air)           // couloir -> chambre 2
        fill(140, 141, 39, 60, 52, 59, Mat.air)            // couloir -> salle de bain
        fill(140, 141, 39, 60, 96, 103, Mat.air)           // couloir -> bureau
        fill(76, 83, 39, 60, 83, 84, Mat.air)              // chambre 1 <-> chambre 2
        fill(143, 150, 39, 60, 83, 84, Mat.air)            // salle de bain <-> bureau

        // Porte du coffre (mur ouest de la salle, x156-157, z52-59).
        fill(156, 157, 7, 28, 52, 59, Mat.air)
        fill(156, 157, 29, 29, 52, 59, Mat.metal)
        if vaultClosed {
            fill(156, 157, 7, 28, 52, 59, Mat.metal)
            fill(155, 155, 14, 19, 54, 57, Mat.black)      // volant du coffre
            putRaw(155, 16, 55, Mat.gold)
            putRaw(155, 17, 56, Mat.gold)
        } else {
            // Battant ouvert, plaqué contre le mur nord intérieur.
            fill(159, 166, 7, 26, 44, 45, Mat.metal)
            fill(165, 166, 14, 19, 46, 46, Mat.black)
        }

        // Porte d'entrée sud (0,8 x 2,2 m) + battant ouvert dans le hall.
        fill(117, 124, 7, 28, 119, 120, Mat.air)
        fill(116, 116, 7, 29, 119, 120, Mat.woodDark)
        fill(125, 125, 7, 29, 119, 120, Mat.woodDark)
        fill(116, 125, 29, 29, 119, 120, Mat.woodDark)
        fill(108, 115, 7, 26, 118, 118, Mat.woodDark)
        fill(109, 114, 16, 23, 118, 118, Mat.glass)
        putRaw(114, 15, 117, Mat.gold)
        // Perron : deux marches devant l'entrée.
        fill(114, 127, 5, 5, 121, 124, Mat.pavement)
        fill(116, 125, 6, 6, 121, 122, Mat.pavement)
        // Auvent d'entrée.
        fill(112, 129, 30, 31, 121, 126, Mat.roof)
        fill(113, 114, 7, 29, 124, 125, Mat.plaster)
        fill(127, 128, 7, 29, 124, 125, Mat.plaster)

        // Porte-fenêtre du bureau vers le balcon.
        fill(158, 165, 39, 60, 119, 120, Mat.air)
        fill(157, 157, 39, 61, 119, 120, Mat.woodDark)
        fill(166, 166, 39, 61, 119, 120, Mat.woodDark)
        fill(157, 166, 61, 61, 119, 120, Mat.woodDark)
        fill(167, 174, 39, 58, 118, 118, Mat.glass)
        fill(167, 174, 39, 58, 118, 118, Mat.woodDark)
        fill(168, 173, 41, 56, 118, 118, Mat.glass)

        // Fenêtres rez-de-chaussée.
        windowZ(66, 86, 15, 29, 119, 120)                  // cuisine sud
        windowZ(106, 111, 15, 29, 119, 120)                // hall sud ouest
        windowZ(130, 135, 15, 29, 119, 120)                // hall sud est
        windowZ(152, 174, 15, 29, 119, 120)                // salle à manger sud
        windowZ(66, 88, 15, 29, 40, 41)                    // salon nord
        windowZ(112, 128, 15, 29, 40, 41)                  // hall nord
        windowZ(164, 172, 25, 30, 40, 41)                  // coffre (petite, haute)
        windowX(50, 66, 15, 29, 55, 56)                    // salon ouest
        windowX(94, 110, 15, 29, 184, 185)                 // salle à manger est
        windowX(74, 80, 20, 29, 184, 185)                  // WC est
        shuttersSouth(66, 86, 15, 29)
        shuttersSouth(152, 174, 15, 29)

        // Fenêtres étage.
        windowZ(66, 86, 47, 61, 119, 120)                  // chambre 2 sud
        windowZ(106, 111, 47, 61, 119, 120)                // couloir sud ouest
        windowZ(130, 135, 47, 61, 119, 120)                // couloir sud est
        windowZ(146, 154, 47, 61, 119, 120)                // bureau sud ouest
        windowZ(168, 178, 47, 61, 119, 120)                // bureau sud est
        windowZ(66, 88, 47, 61, 40, 41)                    // chambre 1 nord
        windowZ(112, 128, 47, 61, 40, 41)                  // couloir nord
        windowZ(158, 174, 50, 61, 40, 41)                  // salle de bain nord
        windowX(50, 66, 47, 61, 55, 56)                    // chambre 1 ouest
        windowX(94, 110, 47, 61, 55, 56)                   // chambre 2 ouest
        windowX(52, 68, 50, 61, 184, 185)                  // salle de bain est
        windowX(94, 110, 47, 61, 184, 185)                 // bureau est
        shuttersSouth(66, 86, 47, 61)

        // Rideaux intérieurs (fabric) sur quelques baies.
        fill(66, 69, 15, 30, 118, 118, Mat.fabric)
        fill(83, 86, 15, 30, 118, 118, Mat.fabric)
        fill(152, 155, 15, 30, 118, 118, Mat.fabric)
        fill(171, 174, 15, 30, 118, 118, Mat.fabric)
        fill(66, 69, 47, 62, 118, 118, Mat.fabric)
        fill(83, 86, 47, 62, 118, 118, Mat.fabric)

        // Panneaux d'alarme près des portes.
        alarmPanelZ(126, 16, 118)                          // entrée, dans le hall
        alarmPanelZ(126, 16, 121)                          // entrée, extérieur
        alarmPanelX(155, 16, 47)                           // porte du coffre
        alarmPanelZ(155, 48, 118)                          // porte du balcon

        buildStaircase()
    }

    /// Escalier droit dans le hall : 16 marches de 2 voxels de haut,
    /// giron de 3 voxels, du sud (z110) vers le nord (z65).
    private func buildStaircase() {
        var step = 0
        while step < 16 {
            let topY = 8 + step * 2                        // dessus de la marche
            let zHi = 112 - step * 3
            let zLo = zHi - 2
            fill(118, 125, 7, topY - 1, zLo, zHi, Mat.plaster)
            fill(118, 125, topY, topY, zLo, zHi, Mat.wood)
            // Nez de marche sombre.
            fill(118, 125, topY, topY, zHi, zHi, Mat.woodDark)
            // Garde-corps latéraux : poteaux + main courante inclinée.
            if step % 3 == 0 {
                fill(117, 117, 7, topY + 10, zLo, zLo, Mat.woodDark)
                fill(126, 126, 7, topY + 10, zLo, zLo, Mat.woodDark)
            }
            // Main courante épaisse de 3 : les segments successifs
            // (décalés de 2 en hauteur) restent connectés entre eux.
            fill(117, 117, topY + 8, topY + 10, zLo, zHi, Mat.woodDark)
            fill(126, 126, topY + 8, topY + 10, zLo, zHi, Mat.woodDark)
            step += 1
        }
        // Nez du palier nord, dans l'alignement de la dernière marche.
        fill(118, 125, 37, 38, 64, 64, Mat.wood)
        // Placard sous l'escalier (fausse porte côté ouest).
        fill(117, 117, 7, 22, 104, 109, Mat.wood)
        putRaw(116, 15, 108, Mat.gold)
        // Garde-corps de la trémie à l'étage (ouvert au nord, arrivée).
        fill(116, 116, 39, 47, 64, 114, Mat.woodDark)
        fill(127, 127, 39, 47, 64, 114, Mat.woodDark)
        fill(116, 127, 39, 47, 114, 114, Mat.woodDark)
        // Barreaux ajourés : on rouvre entre les poteaux.
        var railZ = 66
        while railZ < 114 {
            fill(116, 116, 40, 45, railZ, railZ + 1, Mat.air)
            fill(127, 127, 40, 45, railZ, railZ + 1, Mat.air)
            railZ += 4
        }
    }

    // MARK: - Rez-de-chaussée (pieds y7, sol 0,7 m)

    private func buildGroundFloor(vaultClosed: Bool) {
        // Sols par pièce (couche y6) et tapis (y7).
        fill(57, 99, 6, 6, 85, 118, Mat.marble)            // cuisine
        fill(142, 155, 6, 6, 42, 82, Mat.marble)          // antichambre + WC
        fill(158, 181, 6, 6, 44, 69, Mat.concrete)         // salle du coffre
        fill(102, 139, 6, 6, 42, 118, Mat.marble)          // hall
        fill(64, 94, 6, 6, 48, 76, Mat.carpet)             // tapis salon
        fill(148, 176, 6, 6, 90, 110, Mat.carpet)          // tapis salle à manger
        fill(104, 115, 6, 6, 88, 117, Mat.carpet)          // couloir hall ouest
        fill(128, 138, 6, 6, 88, 117, Mat.carpet)          // couloir hall est
        fill(110, 133, 6, 6, 44, 60, Mat.carpet)           // hall nord

        buildSalon()
        buildKitchen()
        buildDiningRoom()
        buildHall()
        buildVaultRoom(vaultClosed: vaultClosed)
    }

    private func buildSalon() {
        // Salon nord-ouest x57-99, z42-82. TV au mur ouest, cheminée nord.
        // Meuble TV + écran noir plaqué au mur ouest.
        fill(57, 61, 7, 11, 52, 72, Mat.woodDark)
        fill(57, 58, 14, 27, 54, 70, Mat.black)
        fill(58, 58, 15, 26, 55, 69, Mat.blue)
        fill(59, 60, 12, 13, 60, 64, Mat.black)            // barre de son
        // Canapé face à la TV (dossier à l'est) + fauteuils.
        fill(84, 91, 7, 11, 52, 72, Mat.fabric)
        fill(89, 91, 12, 17, 52, 72, Mat.fabric)
        fill(84, 91, 12, 15, 52, 54, Mat.fabric)
        fill(84, 91, 12, 15, 70, 72, Mat.fabric)
        fill(85, 88, 12, 12, 57, 62, Mat.white)
        fill(85, 88, 12, 12, 64, 69, Mat.yellow)
        chair(74, 46, 7, 0, Mat.fabric)
        chair(74, 74, 7, 1, Mat.fabric)
        // Table basse + piédestal du vase (butin) à côté.
        table(66, 76, 58, 66, 7, 11, Mat.wood)
        fill(68, 72, 12, 12, 60, 63, Mat.books)
        fill(78, 81, 7, 11, 60, 63, Mat.marble)
        fill(79, 80, 12, 12, 61, 62, Mat.emerald)          // vase décoratif
        // Cheminée en brique au mur nord, foyer noir, bûches.
        fill(84, 96, 7, 36, 42, 46, Mat.brick)
        fill(87, 93, 7, 16, 44, 46, Mat.black)
        fill(88, 92, 7, 9, 45, 46, Mat.trunk)
        fill(83, 97, 17, 18, 42, 47, Mat.woodDark)         // manteau
        fill(85, 86, 19, 23, 44, 45, Mat.gold)             // chandeliers
        fill(94, 95, 19, 23, 44, 45, Mat.gold)
        paintingZ(86, 94, 24, 32, 47, Mat.blue)
        // Bibliothèque au mur sud de la pièce, tableaux, plantes.
        bookshelfZ(58, 72, 7, 80)
        paintingX(72, 80, 18, 27, 57, Mat.red)
        paintingZ(60, 70, 18, 27, 42, Mat.yellow)
        plant(58, 44, 7)
        plant(58, 76, 7)
        // Piano droit contre la cloison est (hors passage de porte).
        fill(95, 99, 7, 19, 70, 82, Mat.black)
        fill(94, 94, 12, 13, 72, 80, Mat.white)
        chandelier(78, 62, 36)
    }

    private func buildKitchen() {
        // Cuisine sud-ouest x57-99, z85-118. Plans de travail marbre.
        // Meubles bas + plan marbre le long des murs ouest et sud,
        // coupés devant la porte du garage (z96-103) : le plan
        // continu bouchait complètement cette porte.
        fill(57, 63, 7, 13, 85, 95, Mat.wood)
        fill(57, 63, 7, 13, 104, 118, Mat.wood)
        fill(57, 64, 14, 14, 85, 95, Mat.marble)
        fill(57, 64, 14, 14, 104, 118, Mat.marble)
        fill(64, 99, 7, 13, 112, 118, Mat.wood)
        fill(64, 99, 14, 14, 111, 118, Mat.marble)
        // Évier, plaque de cuisson, four.
        fill(58, 62, 14, 14, 92, 98, Mat.metal)
        fill(59, 59, 15, 19, 94, 94, Mat.metal)
        fill(72, 79, 14, 14, 113, 117, Mat.black)
        fill(72, 79, 8, 12, 112, 112, Mat.black)
        // Meubles hauts + hotte.
        fill(57, 61, 22, 32, 86, 95, Mat.wood)
        fill(57, 61, 22, 32, 104, 110, Mat.wood)
        fill(70, 82, 24, 32, 114, 118, Mat.metal)
        // Frigo américain inox près de la porte du garage.
        fill(90, 98, 7, 27, 85, 92, Mat.metal)
        fill(94, 94, 8, 26, 92, 92, Mat.black)
        putRaw(93, 18, 93, Mat.black)
        putRaw(95, 18, 93, Mat.black)
        // Îlot central marbre (les bouteilles du butin sont au bord sud).
        fill(72, 92, 7, 13, 94, 101, Mat.wood)
        fill(71, 93, 14, 14, 93, 102, Mat.marble)
        fill(74, 76, 15, 19, 95, 96, Mat.emerald)          // bouteilles décor
        fill(78, 79, 15, 18, 95, 96, Mat.red)
        fill(86, 89, 15, 15, 97, 100, Mat.white)           // corbeille de fruits
        putRaw(87, 16, 98, Mat.red)
        putRaw(88, 16, 99, Mat.yellow)
        // Tabourets de l'îlot, côté sud.
        chair(74, 104, 7, 1, Mat.wood)
        chair(82, 104, 7, 1, Mat.wood)
        // Pots d'herbes aromatiques sur le plan de travail ouest.
        fill(58, 60, 15, 17, 90, 92, Mat.emerald)
        fill(58, 60, 15, 16, 106, 108, Mat.leaves)
        paintingZ(88, 96, 18, 26, 118, Mat.emerald)
        // Suspensions au-dessus de l'îlot.
        fill(76, 76, 28, 36, 97, 97, Mat.black)
        fill(88, 88, 28, 36, 97, 97, Mat.black)
        fill(74, 78, 25, 27, 95, 99, Mat.yellow)
        fill(86, 90, 25, 27, 95, 99, Mat.yellow)
    }

    private func buildDiningRoom() {
        // Salle à manger sud-est x142-183, z85-118.
        table(152, 174, 94, 104, 8, 14, Mat.wood)
        fill(160, 166, 15, 15, 97, 101, Mat.white)         // nappe / centre
        fill(162, 164, 16, 19, 98, 100, Mat.emerald)       // vase
        chair(154, 88, 8, 0, Mat.wood)
        chair(161, 88, 8, 0, Mat.wood)
        chair(168, 88, 8, 0, Mat.wood)
        chair(154, 106, 8, 1, Mat.wood)
        chair(161, 106, 8, 1, Mat.wood)
        chair(168, 106, 8, 1, Mat.wood)
        chair(146, 97, 8, 2, Mat.wood)
        chair(177, 97, 8, 3, Mat.wood)
        // Buffet + vaisselier au mur est, grand tableau au nord.
        fill(178, 183, 7, 15, 92, 112, Mat.wood)
        fill(178, 183, 16, 16, 92, 112, Mat.marble)
        fill(180, 182, 17, 21, 96, 100, Mat.gold)
        fill(180, 182, 17, 20, 104, 108, Mat.white)
        paintingZ(152, 172, 18, 30, 85, Mat.blue)
        paintingX(88, 96, 20, 29, 183, Mat.red)
        plant(144, 112, 7)
        plant(144, 86, 7)
        chandelier(163, 99, 36)
        // Bar / desserte près de la porte du hall.
        fill(144, 150, 7, 13, 106, 110, Mat.woodDark)
        fill(145, 146, 14, 18, 107, 108, Mat.emerald)
        fill(148, 149, 14, 17, 107, 108, Mat.gold)
    }

    private func buildHall() {
        // Hall central x102-139 : console, miroir, vestiaire, plantes.
        fill(102, 108, 7, 13, 86, 92, Mat.woodDark)
        fill(102, 108, 14, 14, 86, 92, Mat.marble)
        paintingX(86, 92, 18, 28, 102, Mat.glass)
        fill(134, 138, 7, 24, 86, 90, Mat.wood)            // vestiaire
        fill(135, 137, 10, 20, 90, 90, Mat.fabric)         // manteaux
        plant(103, 112, 7)
        plant(103, 44, 7)
        plant(133, 44, 7)
        // Banc + chaussures près de l'entrée.
        fill(128, 137, 7, 10, 114, 117, Mat.wood)
        fill(129, 131, 7, 8, 110, 112, Mat.red)
        fill(133, 135, 7, 8, 110, 112, Mat.blue)
        // Grand tableau au mur nord, lustre.
        paintingZ(112, 128, 20, 30, 42, Mat.red)
        chandelier(110, 52, 36)
        chandelier(110, 104, 36)
    }

    private func buildVaultRoom(vaultClosed: Bool) {
        // Antichambre x142-155 + WC, salle du coffre x158-181, z44-69.
        // WC et lavabo contre le mur ouest, passage libre à l'est.
        fill(142, 146, 7, 11, 74, 79, Mat.white)
        fill(142, 146, 12, 17, 74, 75, Mat.white)
        fill(142, 147, 7, 13, 66, 71, Mat.marble)          // lavabo
        paintingX(66, 71, 18, 26, 142, Mat.glass)
        plant(143, 44, 7)
        fill(142, 144, 7, 18, 60, 64, Mat.wood)            // armoire technique
        putRaw(144, 14, 62, Mat.alarm)

        // Coffre-fort principal contre le mur nord-est.
        fill(166, 180, 7, 21, 44, 54, Mat.metal)
        fill(168, 178, 9, 19, 54, 54, Mat.black)
        fill(170, 176, 11, 17, 55, 55, Mat.metal)
        fill(172, 174, 13, 15, 56, 56, Mat.gold)           // volant doré
        // Étagères métalliques ouvertes avec lingots et émeraudes.
        fill(180, 181, 7, 24, 58, 68, Mat.metal)           // fond
        fill(176, 181, 9, 9, 58, 68, Mat.metal)            // tablettes
        fill(176, 181, 15, 15, 58, 68, Mat.metal)
        fill(176, 181, 21, 21, 58, 68, Mat.metal)
        fill(176, 176, 7, 24, 58, 58, Mat.metal)           // montants
        fill(176, 176, 7, 24, 68, 68, Mat.metal)
        fill(177, 179, 10, 12, 59, 62, Mat.gold)
        fill(177, 179, 16, 18, 59, 62, Mat.gold)
        fill(177, 179, 10, 12, 64, 67, Mat.emerald)
        fill(177, 179, 16, 18, 64, 67, Mat.gold)
        // Piles d'or au sol + piédestal du lingot (butin) devant le coffre.
        fill(159, 165, 7, 10, 47, 52, Mat.gold)
        fill(160, 164, 11, 12, 48, 51, Mat.gold)
        fill(168, 175, 7, 10, 57, 60, Mat.metal)
        fill(170, 173, 11, 11, 58, 59, Mat.gold)
        // Caisses de billets / bijoux.
        crate(159, 7, 62, 6)
        fill(164, 169, 7, 11, 64, 68, Mat.woodDark)
        fill(165, 168, 12, 12, 65, 67, Mat.emerald)
        // Néon de sécurité au plafond.
        fill(158, 176, 35, 35, 54, 55, Mat.white)
        _ = vaultClosed
    }

    // MARK: - Étage (pieds y39, sol 3,9 m)

    private func buildFirstFloor() {
        // Sols par pièce et tapis de couloir.
        fill(142, 183, 38, 38, 42, 82, Mat.marble)         // salle de bain
        fill(104, 115, 38, 38, 44, 117, Mat.carpet)        // couloir ouest
        fill(128, 138, 38, 38, 44, 117, Mat.carpet)        // couloir est
        fill(104, 138, 38, 38, 44, 62, Mat.carpet)         // palier nord
        fill(62, 92, 38, 38, 48, 76, Mat.carpet)           // chambre 1
        fill(62, 92, 38, 38, 90, 112, Mat.carpet)          // chambre 2
        fill(148, 176, 38, 38, 90, 112, Mat.carpet)        // bureau

        buildBedroom1()
        buildBedroom2()
        buildBathroom()
        buildOffice()
        // Couloir : plantes, console, tableaux.
        plant(103, 112, 39)
        plant(133, 112, 39)
        fill(102, 107, 39, 45, 70, 76, Mat.woodDark)
        paintingX(70, 76, 50, 59, 102, Mat.blue)
        paintingZ(112, 128, 52, 62, 42, Mat.yellow)
        chandelier(110, 52, 66)
        chandelier(132, 104, 66)
    }

    private func buildBedroom1() {
        // Chambre principale nord-ouest x57-99, z42-82.
        bed(62, 44, 39, Mat.fabric)
        // Tables de chevet + lampes.
        fill(58, 60, 39, 44, 44, 48, Mat.wood)
        fill(77, 80, 39, 44, 44, 48, Mat.wood)
        fill(58, 59, 45, 48, 45, 46, Mat.yellow)
        fill(78, 79, 45, 48, 45, 46, Mat.yellow)
        // Commode au mur nord (les bijoux du butin sont dessus).
        fill(84, 96, 39, 45, 42, 46, Mat.wood)
        fill(84, 96, 46, 46, 42, 46, Mat.marble)
        fill(86, 88, 47, 48, 43, 44, Mat.gold)             // coffret à bijoux
        fill(92, 94, 47, 50, 43, 45, Mat.red)
        // Armoire murale côté est, hors porte.
        wardrobeZ(84, 98, 39, 78, 4, 22)
        // Coin lecture + coiffeuse.
        chair(60, 72, 39, 1, Mat.fabric)
        table(68, 74, 72, 77, 39, 45, Mat.wood)
        fill(58, 66, 39, 45, 56, 60, Mat.wood)
        paintingZ(62, 74, 52, 61, 42, Mat.red)
        plant(92, 68, 39)
        chandelier(78, 62, 66)
    }

    private func buildBedroom2() {
        // Chambre sud-ouest x57-99, z85-118 : deux lits simples.
        // Lits resserrés à l'ouest : couloir entre les lits et bande
        // libre à l'est devant la porte, sinon la pièce se réduisait
        // à une bande coincée entre le lit est et la cloison.
        bed(58, 84, 39, Mat.blue)
        bed(74, 84, 39, Mat.red)
        fill(88, 92, 39, 44, 84, 88, Mat.wood)
        fill(89, 90, 45, 48, 85, 86, Mat.yellow)
        wardrobeZ(58, 74, 39, 114, 4, 22)
        // Bureau d'enfant + chaise + bibliothèque.
        table(84, 96, 110, 116, 39, 45, Mat.wood)
        chair(86, 111, 39, 2, Mat.wood)
        fill(86, 89, 46, 46, 112, 114, Mat.books)
        bookshelfX(106, 118, 39, 97)
        paintingZ(62, 72, 52, 60, 118, Mat.yellow)
        // Coffre à jouets.
        fill(60, 68, 39, 44, 112, 117, Mat.red)
        fill(60, 68, 45, 45, 112, 117, Mat.yellow)
    }

    private func buildBathroom() {
        // Salle de bain nord-est x142-183, z42-82.
        // Baignoire blanche le long du mur est.
        fill(172, 182, 39, 45, 46, 72, Mat.white)
        fill(174, 180, 44, 45, 48, 70, Mat.water)
        fill(172, 182, 46, 46, 46, 47, Mat.metal)          // robinetterie
        putRaw(177, 47, 46, Mat.metal)
        // Douche vitrée au coin nord-ouest.
        fill(142, 154, 39, 39, 42, 50, Mat.poolTile)
        fill(154, 154, 40, 60, 42, 50, Mat.glass)
        fill(142, 154, 40, 60, 50, 50, Mat.glass)
        fill(146, 150, 40, 60, 50, 50, Mat.air)            // entrée douche
        fill(153, 154, 40, 60, 49, 50, Mat.metal)
        fill(144, 144, 40, 60, 42, 42, Mat.metal)          // colonne de douche
        fill(143, 145, 58, 60, 43, 45, Mat.metal)          // pommeau
        // Double vasque marbre au mur nord + miroirs.
        fill(156, 170, 39, 45, 42, 47, Mat.wood)
        fill(156, 170, 46, 46, 42, 47, Mat.marble)
        fill(158, 161, 46, 46, 43, 46, Mat.white)
        fill(164, 167, 46, 46, 43, 46, Mat.white)
        paintingZ(157, 162, 50, 60, 42, Mat.glass)
        paintingZ(164, 169, 50, 60, 42, Mat.glass)
        // WC + bidet au mur sud, serviettes, plante.
        fill(176, 181, 39, 43, 76, 81, Mat.white)
        fill(176, 181, 44, 49, 80, 81, Mat.white)
        fill(166, 171, 39, 43, 76, 81, Mat.white)
        fill(152, 160, 48, 56, 82, 82, Mat.fabric)
        fill(162, 166, 48, 54, 82, 82, Mat.white)
        plant(144, 76, 39)
        // Tapis de bain.
        fill(160, 170, 38, 38, 52, 68, Mat.fabric)
    }

    private func buildOffice() {
        // Bureau sud-est x142-183, z85-118. Bureau face à la fenêtre sud.
        fill(168, 182, 39, 44, 108, 114, Mat.woodDark)
        fill(168, 182, 45, 45, 108, 114, Mat.wood)
        fill(170, 174, 46, 50, 112, 113, Mat.black)        // écran
        fill(176, 179, 46, 46, 109, 111, Mat.books)
        chair(173, 102, 39, 1, Mat.black)
        // Tableau du butin posé contre le mur, au bout du bureau.
        fill(180, 182, 46, 54, 114, 115, Mat.woodDark)
        fill(181, 181, 47, 53, 114, 115, Mat.gold)
        // Bibliothèques au mur nord, canapé, fauteuil.
        bookshelfZ(152, 166, 39, 85)
        bookshelfZ(168, 182, 39, 85)
        sofaX(146, 164, 92, 99, 39, true, Mat.fabric)
        chair(170, 92, 39, 0, Mat.fabric)
        table(150, 160, 102, 107, 39, 44, Mat.wood)
        paintingX(92, 104, 50, 61, 183, Mat.emerald)
        plant(142, 114, 39)
        chandelier(163, 101, 66)
    }

    // MARK: - Toit en pente

    private func buildRoof() {
        // Faîtage est-ouest à z80, y~84 ; débords z36-124, x51-189.
        // Pente : 17 voxels de montée pour 44 de course.
        var z = 36
        while z <= 124 {
            let run: Int
            if z <= 80 {
                run = z - 36
            } else {
                run = 124 - z
            }
            let y = 67 + (run * 17) / 44
            fill(51, 189, y, y + 1, z, z, Mat.terracotta)
            // Rangées de tuiles plus sombres tous les 6 voxels de pente.
            if run % 6 == 0 {
                fill(51, 189, y + 1, y + 1, z, z, Mat.roof)
            }
            z += 1
        }
        // Faîtière.
        fill(51, 189, 85, 85, 79, 81, Mat.roof)
        // Pignons est et ouest (triangle plaster sous le toit).
        var gz = 42
        while gz <= 118 {
            let run: Int
            if gz <= 80 {
                run = gz - 36
            } else {
                run = 124 - gz
            }
            let roofY = 67 + (run * 17) / 44
            if roofY > 67 {
                fill(55, 56, 67, roofY - 1, gz, gz, Mat.plaster)
                fill(184, 185, 67, roofY - 1, gz, gz, Mat.plaster)
            }
            gz += 1
        }
        // Fenêtres des pignons.
        windowX(76, 84, 70, 77, 55, 56)
        windowX(76, 84, 70, 77, 184, 185)
        // Gouttières.
        fill(51, 189, 66, 66, 36, 36, Mat.metal)
        fill(51, 189, 66, 66, 124, 124, Mat.metal)

        // Cheminée brique près du faîtage, chapeau noir.
        fill(160, 165, 78, 87, 76, 81, Mat.brick)
        fill(159, 166, 88, 88, 75, 82, Mat.concrete)
        fill(161, 164, 88, 88, 77, 80, Mat.black)

        // Lucarne sur le versant sud, au-dessus de la chambre 2.
        fill(84, 98, 66, 78, 104, 112, Mat.plaster)
        windowZ(87, 95, 68, 76, 111, 112)
        fill(82, 100, 79, 80, 102, 114, Mat.roof)
        fill(82, 100, 81, 81, 102, 108, Mat.roof)
        // Panneaux solaires sur le versant sud, côté bureau.
        var pz = 96
        while pz <= 112 {
            let run = 124 - pz
            let y = 67 + (run * 17) / 44
            fill(150, 176, y + 2, y + 2, pz, pz, Mat.blue)
            pz += 1
        }
        // Antenne + girouette.
        fill(70, 70, 84, 89, 80, 80, Mat.metal)
        fill(67, 73, 88, 88, 80, 80, Mat.metal)
        putRaw(73, 89, 80, Mat.gold)
    }

    // MARK: - Camion de fuite (rue, près de la zone d'échappée)

    private func buildEscapeTruck() {
        // Camion garé sur la rue, cabine à l'est (x182-192), caisse
        // blanche à l'ouest (x152-180), zone d'échappée juste devant.
        // Roues.
        fill(156, 161, 5, 11, 154, 157, Mat.black)
        fill(156, 161, 5, 11, 168, 171, Mat.black)
        fill(184, 189, 5, 11, 154, 157, Mat.black)
        fill(184, 189, 5, 11, 168, 171, Mat.black)
        fill(155, 192, 10, 11, 158, 167, Mat.black)        // châssis
        // Caisse blanche, bande bleue, portes arrière à l'ouest.
        fill(152, 180, 12, 30, 155, 170, Mat.white)
        fill(152, 180, 18, 20, 155, 155, Mat.blue)
        fill(152, 180, 18, 20, 170, 170, Mat.blue)
        fill(152, 152, 12, 30, 162, 163, Mat.metal)
        fill(152, 152, 14, 16, 156, 158, Mat.red)
        fill(152, 152, 14, 16, 167, 169, Mat.red)
        // Cabine bleue, pare-brise incliné en marches.
        fill(182, 192, 12, 20, 156, 169, Mat.blue)
        fill(182, 190, 21, 27, 156, 169, Mat.blue)
        fill(191, 192, 21, 23, 157, 168, Mat.glass)
        fill(190, 190, 24, 26, 157, 168, Mat.glass)
        fill(189, 189, 27, 27, 157, 168, Mat.glass)
        fill(182, 191, 28, 28, 155, 170, Mat.blue)         // toit cabine
        fill(182, 190, 21, 26, 156, 156, Mat.glass)        // vitres latérales
        fill(182, 190, 21, 26, 169, 169, Mat.glass)
        fill(192, 192, 13, 15, 157, 159, Mat.yellow)       // phares
        fill(192, 192, 13, 15, 166, 168, Mat.yellow)
        fill(192, 192, 12, 12, 156, 169, Mat.metal)        // pare-chocs
        fill(186, 189, 16, 17, 155, 155, Mat.black)        // rétroviseurs
        fill(186, 189, 16, 17, 170, 170, Mat.black)
        // Gyrophare orange sur la cabine.
        fill(185, 187, 29, 30, 161, 164, Mat.yellow)
    }
}
