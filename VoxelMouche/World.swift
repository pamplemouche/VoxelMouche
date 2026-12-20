import Foundation
import simd

/// Monde voxel de VoxelMouche : grille dense 240 x 90 x 180 (voxels de
/// 0,1 m), villa de luxe destructible, feu, effondrement structurel et
/// sauvegarde RLE. Aucune dépendance au renderer : le contrôleur lit
/// `grid`, `dirtyBox`, `loot` et `cameras`.
final class World {
    static let width = 240    // x, voxels de 0,1 m => 24 m
    static let height = 90    // y => 9 m
    static let depth = 180    // z => 18 m
    static let voxelSize: Float = 0.1

    /// Index = (y * depth + z) * width + x.
    private(set) var grid: [UInt8]
    var loot: [LootItem] = []
    var cameras: [CameraUnit] = []
    private(set) var spawn: SIMD3<Float> = SIMD3(12.0, 0.5, 16.8)
    private(set) var escapeCenter: SIMD3<Float> = SIMD3(19.7, 0.5, 16.5)

    /// Zone voxel modifiée depuis le dernier upload GPU, nil si propre.
    var dirtyBox: (min: (Int, Int, Int), max: (Int, Int, Int))?

    /// Minuteurs des voxels Mat.fire : index grille -> secondes restantes.
    private var fireTimers: [Int: Float] = [:]
    private var fireAccumulator: Float = 0
    private static let maxBurning = 4000

    /// Tampon de visite pour l'effondrement (tampon de génération, jamais
    /// réalloué ni remis à zéro en entier).
    private var visited: [Int32]
    private var visitGeneration: Int32 = 0

    /// Générateur déterministe pour la décoration de la villa (fleurs...),
    /// afin que les trois variantes aient le même jardin.
    private var rngState: UInt32 = 0x2545F491

    var burningCount: Int {
        return fireTimers.count
    }

    init() {
        let count = World.width * World.height * World.depth
        grid = [UInt8](repeating: Mat.air, count: count)
        visited = [Int32](repeating: 0, count: count)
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

    func setVoxel(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        if !inBounds(x, y, z) { return }
        let i = index(x, y, z)
        let old = grid[i]
        if old == Mat.fire && m != Mat.fire {
            fireTimers.removeValue(forKey: i)
        }
        grid[i] = m
        if m == Mat.fire && old != Mat.fire && fireTimers[i] == nil {
            fireTimers[i] = Float.random(in: 2.5...5.0)
        }
        markDirty(x, y, z)
    }

    /// Écriture brute sans dirty ni suivi du feu (construction, boucles
    /// internes qui marquent leur boîte englobante une seule fois).
    private func putRaw(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        if inBounds(x, y, z) {
            grid[index(x, y, z)] = m
        }
    }

    private func markDirty(_ x: Int, _ y: Int, _ z: Int) {
        if var d = dirtyBox {
            d.min = (min(d.min.0, x), min(d.min.1, y), min(d.min.2, z))
            d.max = (max(d.max.0, x), max(d.max.1, y), max(d.max.2, z))
            dirtyBox = d
        } else {
            dirtyBox = (min: (x, y, z), max: (x, y, z))
        }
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
        markDirty(loX, loY, loZ)
        markDirty(hiX, hiY, hiZ)
    }

    func clearDirty() {
        dirtyBox = nil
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
                            grid[i] = Mat.air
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
                    grid[i] = material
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
        grid[i] = Mat.fire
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
                grid[i] = (belowSolid && Float.random(in: 0...1) < 0.38)
                    ? Mat.ash : Mat.air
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

    // MARK: - Effondrement structurel

    @discardableResult
    func collapse() -> (removed: Int, particles: [Particle], chunks: [RubbleChunk]) {
        visitGeneration += 1
        if visitGeneration == Int32.max {
            visited = [Int32](repeating: 0, count: visited.count)
            visitGeneration = 1
        }
        let gen = visitGeneration
        let w = World.width
        let d = World.depth
        let layer = w * d

        var stack: [Int] = []
        stack.reserveCapacity(1 << 19)

        // Graines : tous les solides y <= 1 (le sol lui-même).
        for y in 0...1 {
            let base = y * layer
            for i in 0..<layer {
                let gi = base + i
                if Mat.isSolid(grid[gi]) && visited[gi] != gen {
                    visited[gi] = gen
                    stack.append(gi)
                }
            }
        }

        // Flood fill 6-voisins, pile itérative.
        while let i = stack.popLast() {
            let x = i % w
            let tmp = i / w
            let z = tmp % d
            let y = tmp / d
            if x > 0 {
                let n = i - 1
                if visited[n] != gen && Mat.isSolid(grid[n]) {
                    visited[n] = gen
                    stack.append(n)
                }
            }
            if x < w - 1 {
                let n = i + 1
                if visited[n] != gen && Mat.isSolid(grid[n]) {
                    visited[n] = gen
                    stack.append(n)
                }
            }
            if z > 0 {
                let n = i - w
                if visited[n] != gen && Mat.isSolid(grid[n]) {
                    visited[n] = gen
                    stack.append(n)
                }
            }
            if z < d - 1 {
                let n = i + w
                if visited[n] != gen && Mat.isSolid(grid[n]) {
                    visited[n] = gen
                    stack.append(n)
                }
            }
            if y > 0 {
                let n = i - layer
                if visited[n] != gen && Mat.isSolid(grid[n]) {
                    visited[n] = gen
                    stack.append(n)
                }
            }
            if y < World.height - 1 {
                let n = i + layer
                if visited[n] != gen && Mat.isSolid(grid[n]) {
                    visited[n] = gen
                    stack.append(n)
                }
            }
        }

        // Retrait des solides non connectés (y >= 2 : y <= 1 est graine).
        var removed = 0
        var sampleIdx: [Int] = []
        var sampleMat: [UInt8] = []
        sampleIdx.reserveCapacity(5000)
        sampleMat.reserveCapacity(5000)
        var loX = w - 1, loY = World.height - 1, loZ = d - 1
        var hiX = 0, hiY = 0, hiZ = 0

        for y in 2..<World.height {
            let base = y * layer
            for z in 0..<d {
                let rowBase = base + z * w
                for x in 0..<w {
                    let i = rowBase + x
                    let m = grid[i]
                    if !Mat.isSolid(m) || visited[i] == gen { continue }
                    grid[i] = Mat.air
                    removed += 1
                    if x < loX { loX = x }
                    if y < loY { loY = y }
                    if z < loZ { loZ = z }
                    if x > hiX { hiX = x }
                    if y > hiY { hiY = y }
                    if z > hiZ { hiZ = z }
                    // Échantillonnage réservoir : débris répartis sur
                    // tout le volume effondré, plafonnés à 5000.
                    if sampleIdx.count < 5000 {
                        sampleIdx.append(i)
                        sampleMat.append(m)
                    } else {
                        let j = Int.random(in: 0..<removed)
                        if j < 5000 {
                            sampleIdx[j] = i
                            sampleMat[j] = m
                        }
                    }
                }
            }
        }

        if removed == 0 { return (removed: 0, particles: [], chunks: []) }
        markDirtyBox(loX, loY, loZ, hiX, hiY, hiZ)

        // Les morceaux effondrés tombent puis restent en tas de gravats.
        // Plafonds : 260 morceaux dynamiques, ~9000 voxels déposés,
        // compaction 0,5 pour raser la villa sans noyer la grille.
        let wantedChunks = min(260, max(12, removed / 90), sampleIdx.count)
        let depositTotal = removed <= 600
            ? removed
            : min(9000, Int(Float(removed) * 0.5))
        let perChunk = max(1, depositTotal / max(1, wantedChunks))
        var chunks: [RubbleChunk] = []
        chunks.reserveCapacity(wantedChunks)
        let chunkStride = Float(sampleIdx.count) / Float(max(1, wantedChunks))
        var chunkCursor: Float = 0
        for _ in 0..<wantedChunks {
            var pick = Int(chunkCursor)
            if pick >= sampleIdx.count { pick = sampleIdx.count - 1 }
            let i = sampleIdx[pick]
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
                material: sampleMat[pick],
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
        let wantedDust = min(320, removed / 40 + 20, sampleIdx.count)
        var particles: [Particle] = []
        particles.reserveCapacity(wantedDust)
        let dustStride = Float(sampleIdx.count) / Float(max(1, wantedDust))
        var dustCursor: Float = 0
        for _ in 0..<wantedDust {
            var pick = Int(dustCursor)
            if pick >= sampleIdx.count { pick = sampleIdx.count - 1 }
            let i = sampleIdx[pick]
            let vx = i % w
            let tmp = i / w
            let vz = tmp % d
            let vy = tmp / d
            var dustColor = Mat.color(sampleMat[pick])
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

    /// Matériau déposé pour un morceau : surtout gravats génériques,
    /// parfois la matière d'origine pour garder la couleur du tas.
    private func depositedMaterial(for original: UInt8) -> UInt8 {
        switch original {
        case Mat.wood, Mat.woodDark, Mat.trunk:
            return Float.random(in: 0...1) < 0.45 ? Mat.woodDark : Mat.rubble
        case Mat.brick, Mat.terracotta, Mat.roof:
            return Float.random(in: 0...1) < 0.35 ? Mat.brick : Mat.rubble
        case Mat.ash, Mat.fire:
            return Mat.ash
        case Mat.grass, Mat.dirt, Mat.sand:
            return Float.random(in: 0...1) < 0.4 ? original : Mat.rubble
        default:
            return Mat.rubble
        }
    }

    /// Hauteur de pose dans une colonne : premier voxel libre au-dessus
    /// du solide le plus haut, en cherchant depuis `fromY` vers le bas
    /// (pour déposer sur un toit si le morceau y a atterri, pas dessous).
    private func depositSurfaceY(x: Int, z: Int, fromY: Int) -> Int? {
        if x < 0 || x >= World.width || z < 0 || z >= World.depth { return nil }
        var y = min(fromY, World.height - 2)
        while y >= 0 {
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
                for item in loot where !item.taken {
                    let lx = px + 0.05 - item.pos.x
                    let lz = pz + 0.05 - item.pos.z
                    if lx * lx + lz * lz < 0.64
                        && abs(py - item.pos.y) < 1.2 {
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
            grid[index(spot.x, spot.y, spot.z)] = depositedMaterial(for: material)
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
    /// à 65535 (les longs runs sont découpés).
    func encodeSave() -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(1 << 16)
        bytes.append(contentsOf: [0x56, 0x4D, 0x57, 0x31])  // "VMW1"
        appendUInt16LE(&bytes, UInt16(World.width))
        appendUInt16LE(&bytes, UInt16(World.height))
        appendUInt16LE(&bytes, UInt16(World.depth))

        var i = 0
        let n = grid.count
        while i < n {
            let value = grid[i]
            var run = 1
            while i + run < n && grid[i + run] == value && run < 65535 {
                run += 1
            }
            bytes.append(value)
            appendUInt16LE(&bytes, UInt16(run))
            i += run
        }
        return Data(bytes)
    }

    private func appendUInt16LE(_ bytes: inout [UInt8], _ v: UInt16) {
        bytes.append(UInt8(v & 0xFF))
        bytes.append(UInt8((v >> 8) & 0xFF))
    }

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
        if w != World.width || h != World.height || d != World.depth {
            return false
        }
        let total = w * h * d
        var newGrid = [UInt8](repeating: Mat.air, count: total)
        var pos = 10
        var filled = 0
        while pos < bytes.count {
            if pos + 2 >= bytes.count { return false }
            let value = bytes[pos]
            let run = Int(bytes[pos + 1]) | (Int(bytes[pos + 2]) << 8)
            pos += 3
            if run <= 0 || filled + run > total { return false }
            if value > Mat.ash { return false }
            let stored = value == Mat.fire ? Mat.air : value
            for k in 0..<run {
                newGrid[filled + k] = stored
            }
            filled += run
        }
        if filled != total { return false }

        grid = newGrid
        fireTimers.removeAll()
        fireAccumulator = 0
        dirtyBox = (min: (0, 0, 0),
                    max: (World.width - 1, World.height - 1, World.depth - 1))
        return true
    }

    // MARK: - Outils de construction (coordonnées voxel, bornes incluses)

    private func nextRandom() -> Float {
        // LCG déterministe, graine réinitialisée à chaque buildVilla.
        rngState = rngState &* 1664525 &+ 1013904223
        return Float(rngState >> 8) / Float(1 << 24)
    }

    /// Remplit un pavé inclusif, bornes dans n'importe quel ordre.
    private func fill(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                      _ z0: Int, _ z1: Int, _ m: UInt8) {
        let xa = max(0, min(x0, x1))
        let xb = min(World.width - 1, max(x0, x1))
        let ya = max(0, min(y0, y1))
        let yb = min(World.height - 1, max(y0, y1))
        let za = max(0, min(z0, z1))
        let zb = min(World.depth - 1, max(z0, z1))
        if xa > xb || ya > yb || za > zb { return }
        for y in ya...yb {
            for z in za...zb {
                var i = index(xa, y, z)
                for _ in xa...xb {
                    grid[i] = m
                    i += 1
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
            if voxel(fx, fy, fz) == Mat.leaves {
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

    // MARK: - Construction de la villa
    //
    // Repères (voxels de 0,1 m) :
    //   sol du jardin : herbe y4 (surface 0,5 m), rue au sud z >= 152
    //   villa x55-185, z40-120 ; façade sud z119-120, entrée x117-124
    //   rez-de-chaussée : dalle y5-6 (pieds 0,7 m), murs y7-36
    //   étage : dalle y37-38 (pieds 3,9 m), murs y39-66, toit jusqu'à y~85
    //   garage attenant à l'ouest x18-54, z82-120, ouverture sud
    //   piscine sud-ouest devant la cuisine x60-98, z128-140

    func buildVilla(variant: Int) {
        grid = [UInt8](repeating: Mat.air, count: grid.count)
        fireTimers.removeAll()
        fireAccumulator = 0
        rngState = 0x2545F491
        spawn = SIMD3(12.0, 0.5, 16.8)
        escapeCenter = SIMD3(19.7, 0.5, 16.5)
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
            if voxel(fx, 4, fz) != Mat.grass { continue }
            if fx >= 52 && fx <= 188 && fz >= 37 && fz <= 123 { continue }
            if fx >= 15 && fx <= 57 && fz >= 79 && fz <= 123 { continue }
            if voxel(fx, 5, fz) != Mat.air { continue }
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

        // ---------- Butin (positions mètres, ramassables à pied) ----------
        loot = [
            LootItem(pos: SIMD3(7.95, 1.3, 6.2), name: "Vase du salon", value: 800),
            LootItem(pos: SIMD3(17.0, 4.72, 11.05), name: "Tableau du bureau", value: 1500),
            LootItem(pos: SIMD3(8.7, 4.8, 4.4), name: "Bijoux de la chambre", value: 2000),
            LootItem(pos: SIMD3(17.2, 1.25, 5.95), name: "Lingot du coffre", value: 3000),
            LootItem(pos: SIMD3(8.2, 1.68, 10.2), name: "Bouteilles de la cuisine", value: 600),
            LootItem(pos: SIMD3(4.95, 1.55, 9.1), name: "Montre du garage", value: 1200),
        ]

        // ---------- Caméras (yaw 0 = -Z, forward = (sin, 0, -cos)) ----------
        cameras = [
            // Façade sud : regarde l'allée vers +Z.
            CameraUnit(pos: SIMD3(12.05, 3.4, 12.2), baseYaw: Float.pi, phase: 0.0),
            // Garage : coin nord-ouest, regarde vers le sud-est.
            CameraUnit(pos: SIMD3(2.2, 3.0, 8.6), baseYaw: 2.36, phase: 1.3),
            // Salon : coin nord-ouest, regarde vers le sud-est.
            CameraUnit(pos: SIMD3(5.95, 3.3, 4.55), baseYaw: 2.36, phase: 2.6),
            // Couloir de l'étage : regarde vers le sud (+Z).
            CameraUnit(pos: SIMD3(10.6, 6.3, 4.55), baseYaw: Float.pi, phase: 3.9),
            // Piscine : sur la façade, regarde vers le sud-ouest.
            CameraUnit(pos: SIMD3(10.2, 2.9, 12.2), baseYaw: -2.5, phase: 5.2),
        ]
        // Supports muraux des caméras (le boîtier est dessiné par le rendu).
        fill(119, 121, 33, 35, 121, 121, Mat.cameraDark)
        fill(20, 21, 29, 31, 84, 85, Mat.cameraDark)
        fill(57, 58, 32, 34, 42, 43, Mat.cameraDark)
        fill(104, 106, 62, 64, 42, 42, Mat.cameraDark)
        fill(101, 103, 28, 30, 121, 121, Mat.cameraDark)

        dirtyBox = (min: (0, 0, 0),
                    max: (World.width - 1, World.height - 1, World.depth - 1))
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
        fill(24, 48, 7, 28, 119, 120, Mat.air)
        fill(24, 48, 29, 30, 119, 120, Mat.woodDark)
        fill(24, 48, 5, 5, 121, 123, Mat.pavement)
        // Porte battante relevée, visible sous le plafond.
        fill(24, 48, 31, 31, 112, 118, Mat.metal)
        // Fenêtre ouest et porte vers la cuisine (mur est partagé).
        windowX(92, 104, 18, 28, 18, 19)
        fill(53, 56, 7, 26, 96, 103, Mat.air)
        fill(53, 56, 27, 27, 96, 103, Mat.woodDark)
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
        // Pneus empilés, vélo approximatif, tondeuse.
        fill(20, 25, 7, 9, 108, 113, Mat.black)
        fill(20, 25, 10, 12, 108, 113, Mat.black)
        fill(21, 24, 13, 13, 109, 112, Mat.metal)
        fill(20, 21, 7, 13, 98, 104, Mat.blue)
        fill(20, 21, 14, 14, 98, 104, Mat.black)
        fill(47, 52, 7, 11, 110, 116, Mat.red)
        fill(49, 50, 12, 18, 115, 116, Mat.black)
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

        // Portes intérieures (ouvertures 0,8 x 2,0 m).
        // Rez-de-chaussée.
        fill(100, 101, 7, 26, 60, 67, Mat.air)             // hall -> salon
        fill(100, 101, 7, 26, 96, 103, Mat.air)            // hall -> cuisine
        fill(140, 141, 7, 26, 52, 59, Mat.air)             // hall -> antichambre
        fill(140, 141, 7, 26, 96, 103, Mat.air)            // hall -> salle à manger
        fill(76, 83, 7, 26, 83, 84, Mat.air)               // salon <-> cuisine
        fill(143, 150, 7, 26, 83, 84, Mat.air)             // antichambre <-> salle à manger
        // Étage.
        fill(100, 101, 39, 58, 60, 67, Mat.air)            // couloir -> chambre 1
        fill(100, 101, 39, 58, 96, 103, Mat.air)           // couloir -> chambre 2
        fill(140, 141, 39, 58, 52, 59, Mat.air)            // couloir -> salle de bain
        fill(140, 141, 39, 58, 96, 103, Mat.air)           // couloir -> bureau
        fill(76, 83, 39, 58, 83, 84, Mat.air)              // chambre 1 <-> chambre 2
        fill(143, 150, 39, 58, 83, 84, Mat.air)            // salle de bain <-> bureau

        // Porte du coffre (mur ouest de la salle, x156-157, z52-59).
        fill(156, 157, 7, 26, 52, 59, Mat.air)
        fill(156, 157, 27, 27, 52, 59, Mat.metal)
        if vaultClosed {
            fill(156, 157, 7, 26, 52, 59, Mat.metal)
            fill(155, 155, 14, 19, 54, 57, Mat.black)      // volant du coffre
            putRaw(155, 16, 55, Mat.gold)
            putRaw(155, 17, 56, Mat.gold)
        } else {
            // Battant ouvert, plaqué contre le mur nord intérieur.
            fill(159, 166, 7, 26, 44, 45, Mat.metal)
            fill(165, 166, 14, 19, 46, 46, Mat.black)
        }

        // Porte d'entrée sud (0,8 x 2,0 m) + battant ouvert dans le hall.
        fill(117, 124, 7, 26, 119, 120, Mat.air)
        fill(116, 116, 7, 27, 119, 120, Mat.woodDark)
        fill(125, 125, 7, 27, 119, 120, Mat.woodDark)
        fill(116, 125, 27, 27, 119, 120, Mat.woodDark)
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
        fill(158, 165, 39, 58, 119, 120, Mat.air)
        fill(157, 157, 39, 59, 119, 120, Mat.woodDark)
        fill(166, 166, 39, 59, 119, 120, Mat.woodDark)
        fill(157, 166, 59, 59, 119, 120, Mat.woodDark)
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
        fill(64, 94, 7, 7, 48, 76, Mat.carpet)             // tapis salon
        fill(148, 176, 7, 7, 90, 110, Mat.carpet)          // tapis salle à manger
        fill(104, 115, 7, 7, 88, 117, Mat.carpet)          // couloir hall ouest
        fill(128, 138, 7, 7, 88, 117, Mat.carpet)          // couloir hall est
        fill(110, 133, 7, 7, 44, 60, Mat.carpet)           // hall nord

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
        // Meubles bas + plan marbre le long des murs ouest et sud.
        fill(57, 63, 7, 13, 85, 118, Mat.wood)
        fill(57, 64, 14, 14, 85, 118, Mat.marble)
        fill(64, 99, 7, 13, 112, 118, Mat.wood)
        fill(64, 99, 14, 14, 111, 118, Mat.marble)
        // Évier, plaque de cuisson, four.
        fill(58, 62, 14, 14, 92, 98, Mat.metal)
        fill(59, 59, 15, 19, 94, 94, Mat.metal)
        fill(72, 79, 14, 14, 113, 117, Mat.black)
        fill(72, 79, 8, 12, 112, 112, Mat.black)
        // Meubles hauts + hotte.
        fill(57, 61, 22, 32, 86, 110, Mat.wood)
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
        chair(90, 104, 7, 1, Mat.wood)
        // Pots d'herbes aromatiques sur le plan de travail ouest.
        fill(58, 60, 15, 17, 100, 102, Mat.emerald)
        fill(58, 60, 15, 16, 104, 106, Mat.leaves)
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
        fill(178, 183, 7, 15, 88, 112, Mat.wood)
        fill(178, 183, 16, 16, 88, 112, Mat.marble)
        fill(180, 182, 17, 21, 92, 96, Mat.gold)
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
        fill(104, 115, 39, 39, 44, 117, Mat.carpet)        // couloir ouest
        fill(128, 138, 39, 39, 44, 117, Mat.carpet)        // couloir est
        fill(104, 138, 39, 39, 44, 62, Mat.carpet)         // palier nord
        fill(62, 92, 39, 39, 48, 76, Mat.carpet)           // chambre 1
        fill(62, 92, 39, 39, 90, 112, Mat.carpet)          // chambre 2
        fill(148, 176, 39, 39, 90, 112, Mat.carpet)        // bureau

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
        bed(60, 88, 39, Mat.blue)
        bed(82, 88, 39, Mat.red)
        fill(76, 80, 39, 44, 88, 92, Mat.wood)
        fill(77, 78, 45, 48, 89, 90, Mat.yellow)
        wardrobeZ(58, 74, 39, 114, 4, 22)
        // Bureau d'enfant + chaise + bibliothèque.
        table(84, 96, 110, 116, 39, 45, Mat.wood)
        chair(79, 111, 39, 2, Mat.wood)
        fill(86, 89, 46, 46, 112, 114, Mat.books)
        bookshelfX(106, 118, 39, 97)
        paintingZ(62, 72, 52, 60, 118, Mat.yellow)
        plant(76, 104, 39)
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
        fill(146, 150, 40, 58, 50, 50, Mat.air)            // entrée douche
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
        fill(160, 170, 39, 39, 52, 68, Mat.fabric)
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
