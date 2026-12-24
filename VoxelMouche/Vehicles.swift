import Foundation
import simd

// Véhicules conduisibles et destructibles voxel par voxel.
//
// Architecture : un véhicule n'est PAS écrit dans la grille du
// monde. C'est un modèle voxel dynamique (0,1 m, mêmes matériaux
// que les murs) porté par un état physique arcade (position, cap,
// vitesse avant/latérale). Le rendu fusionne le modèle en boîtes
// gloutonnes mises en cache ; la destruction retire de vrais
// voxels du modèle, qui partent en gravats persistants comme
// ceux des murs. Fonder dans un mur détruit donc les deux côtés :
// budget d'énergie cinétique contre dureté des matériaux du mur,
// profondeur d'écrasement de la carrosserie selon la vitesse.
//
// Repère local : x = droite (largeur), y = haut, z = avant
// (longueur, avant à z maximal). Cap yaw dans la convention du
// moteur : avant = (sin yaw, 0, -cos yaw).

enum VehicleKind: UInt8 {
    case sport = 0
    case estate = 1   // break 4,7 x 1,7 m
    case van = 2      // van 5,3 x 2,1 m
    case boat = 3     // bateau 7,2 x 2,4 m, flottant
}

struct VehicleInput {
    var throttle: Float = 0   // -1 marche arrière .. 1 gaz
    var steer: Float = 0      // -1 gauche .. 1 droite
    var handbrake = false
}

struct VehicleEvent {
    var vehicleIndex: Int
    var impactSpeed: Float
    var destroyedWorld: Int
    var destroyedVehicle: Int
    var pos: SIMD3<Float>
    var material: UInt8
    var exploded: Bool = false
    var chunks: [RubbleChunk] = []
}

struct VehicleState {
    var name: String
    var kind: VehicleKind
    var lengthVox: Int
    var widthVox: Int
    var heightVox: Int
    var model: [UInt8]
    var initialSolid: Int
    var pos: SIMD3<Float>          // centre au sol, mètres
    var yaw: Float
    var pitch: Float = 0
    var roll: Float = 0
    var speed: Float = 0           // m/s signée, avant positif
    var lateralSpeed: Float = 0
    var velY: Float = 0
    var steerAngle: Float = 0
    var health: Float = 100        // état général 0...100
    var engineDamage: Float = 0    // 0...1
    var wheelDamage: Float = 0     // 0...1, fraction roues perdues
    var burningTimer: Float = -1   // >= 0 : brûle, explosion à 0
    var exploded = false
    var drivable = true
    var mass: Float = 1
    var maxSpeed: Float = 24
    var accel: Float = 9
    var smokeTimer: Float = 0
    var cachedBoxes: [BoxInstance]? = nil
    var cachedFirstPersonBoxes: [BoxInstance]? = nil
    /// IA police fourgon : jamais persistée dans le delta.
    var policeID: Int? = nil
    var policeState: PoliceAIState = .patrol
    var policeTarget: SIMD3<Float>? = nil
    var policeSearchSlot: Int = 0
    var policeLostTimer: Float = 0
    var policeStateTimer: Float = 0
    var policeDeadTimer: Float = 0
    /// Œil conducteur (mètres locaux : droite, haut, avant).
    /// Première personne obligatoire : siège gauche, hauteur de
    /// tête, dans l'habitacle, capot visible devant.
    var isBoat: Bool { kind == .boat }
    var driverEyeLocal: SIMD3<Float> {
        kind == .van ? SIMD3(-0.45, 1.62, 1.45)
            : kind == .boat ? SIMD3(-0.35, 1.55, -0.60)
            : SIMD3(-0.38, 1.22, -0.20)
    }

    var lengthM: Float { Float(lengthVox) * World.voxelSize }
    var widthM: Float { Float(widthVox) * World.voxelSize }
    var heightM: Float { Float(heightVox) * World.voxelSize }
    var forward: SIMD3<Float> { SIMD3(sin(yaw), 0, -cos(yaw)) }
    var right: SIMD3<Float> { SIMD3(cos(yaw), 0, sin(yaw)) }
    var solidCount: Int { model.reduce(0) { $0 + ($1 == Mat.air ? 0 : 1) } }
    var integrity: Float {
        initialSolid > 0 ? Float(solidCount) / Float(initialSolid) : 0
    }
    var usable: Bool { drivable && !exploded && health > 0 }

    func localIndex(_ ix: Int, _ iy: Int, _ iz: Int) -> Int {
        (iy * lengthVox + iz) * widthVox + ix
    }
    func localVoxel(_ ix: Int, _ iy: Int, _ iz: Int) -> UInt8 {
        guard ix >= 0, ix < widthVox, iy >= 0, iy < heightVox,
              iz >= 0, iz < lengthVox else { return Mat.air }
        return model[localIndex(ix, iy, iz)]
    }
    /// Point monde d'un centre de voxel local.
    func worldPoint(ix: Int, iy: Int, iz: Int) -> SIMD3<Float> {
        let lx = (Float(ix) + 0.5 - Float(widthVox) / 2) * World.voxelSize
        let ly = (Float(iy) + 0.5) * World.voxelSize
        let lz = (Float(iz) + 0.5 - Float(lengthVox) / 2) * World.voxelSize
        return pos + right * lx + SIMD3(0, ly, 0) + forward * lz
    }
    /// Coordonnées locales continues (mètres) d'un point monde.
    func localPoint(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let d = p - pos
        return SIMD3(simd_dot(d, right), d.y, simd_dot(d, forward))
    }
    /// Extents solides courants (mètres locaux) : la carrosserie
    /// écrasée raccourcit réellement la boîte de collision.
    /// Balayage depuis les bords avec sortie anticipée : un
    /// véhicule intact répond en quelques centaines de lectures.
    func solidExtents() -> (minX: Float, maxX: Float,
                            minZ: Float, maxZ: Float, maxY: Float) {
        func anySolid(ix: Int? = nil, iy: Int? = nil,
                      iz: Int? = nil) -> Bool {
            for y in 0..<heightVox where iy == nil || iy == y {
                for z in 0..<lengthVox where iz == nil || iz == z {
                    for x in 0..<widthVox where ix == nil || ix == x {
                        if model[localIndex(x, y, z)] != Mat.air {
                            return true
                        }
                    }
                }
            }
            return false
        }
        var minIx = 0
        while minIx < widthVox && !anySolid(ix: minIx) { minIx += 1 }
        if minIx >= widthVox {
            return (-widthM / 2, widthM / 2, -lengthM / 2, lengthM / 2, 0.2)
        }
        var maxIx = widthVox - 1
        while maxIx > minIx && !anySolid(ix: maxIx) { maxIx -= 1 }
        var minIz = 0
        while minIz < lengthVox && !anySolid(iz: minIz) { minIz += 1 }
        var maxIz = lengthVox - 1
        while maxIz > minIz && !anySolid(iz: maxIz) { maxIz -= 1 }
        var maxIy = heightVox - 1
        while maxIy > 0 && !anySolid(iy: maxIy) { maxIy -= 1 }
        let vs = World.voxelSize
        return ((Float(minIx) - Float(widthVox) / 2) * vs,
                (Float(maxIx + 1) - Float(widthVox) / 2) * vs,
                (Float(minIz) - Float(lengthVox) / 2) * vs,
                (Float(maxIz + 1) - Float(lengthVox) / 2) * vs,
                Float(maxIy + 1) * vs)
    }
}

extension World {

    // MARK: - Construction des modèles

    /// Enregistre un véhicule dynamique à la place de l'ancien prop
    /// voxel statique. `cx/cz/baseY` en voxels monde, comme car().
    func registerVehicle(cx: Int, cz: Int, baseY: Int, alongX: Bool,
                         frontNorth: Bool = false,
                         length: Int, width: Int, color: UInt8,
                         van: Bool, name: String,
                         drivable: Bool = true) {
        // Phase 4 : aucun véhicule matérialisé avant les
        // murs, escaliers et meubles validés.
        if queueVehicleWork({ [weak self] in
            self?.registerVehicle(
                cx: cx, cz: cz, baseY: baseY, alongX: alongX,
                frontNorth: frontNorth, length: length,
                width: width, color: color, van: van,
                name: name, drivable: drivable)
        }) { return }
        let height = van ? 23 : 16
        var model = [UInt8](repeating: Mat.air,
                            count: length * width * height)
        func idx(_ ix: Int, _ iy: Int, _ iz: Int) -> Int {
            (iy * length + iz) * width + ix
        }
        func fillLocal(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                       _ z0: Int, _ z1: Int, _ m: UInt8) {
            let xa = max(0, min(x0, x1)), xb = min(width - 1, max(x0, x1))
            let ya = max(0, min(y0, y1)), yb = min(height - 1, max(y0, y1))
            let za = max(0, min(z0, z1)), zb = min(length - 1, max(z0, z1))
            if xa > xb || ya > yb || za > zb { return }
            for iy in ya...yb {
                for iz in za...zb {
                    for ix in xa...xb { model[idx(ix, iy, iz)] = m }
                }
            }
        }
        // Carrosserie : même silhouette que l'ancien prop car().
        let bodyTop = van ? 20 : 8
        fillLocal(0, width - 1, 3, bodyTop, 0, length - 1, color)
        fillLocal(0, width - 1, 2, 2, 0, length - 1, Mat.black)
        if van {
            // Pare-brise avant + vitres latérales hautes.
            fillLocal(1, width - 2, 12, 18, length - 8, length - 1, Mat.glass)
            fillLocal(0, 0, 12, 17, 6, length - 12, Mat.glass)
            fillLocal(width - 1, width - 1, 12, 17, 6, length - 12, Mat.glass)
            fillLocal(1, width - 2, 12, 18, 0, 0, Mat.glass)
        } else {
            // Habitacle vitré + toit couleur.
            let cz0 = length / 2 - length / 4
            let cz1 = length / 2 + length / 6
            fillLocal(1, width - 2, bodyTop + 1, bodyTop + 5, cz0, cz1,
                      Mat.glass)
            fillLocal(1, width - 2, bodyTop + 6, bodyTop + 6, cz0, cz1,
                      color)
            // Montants avant/arrière de l'habitacle.
            fillLocal(1, 1, bodyTop + 1, bodyTop + 5, cz0, cz1, color)
            fillLocal(width - 2, width - 2, bodyTop + 1, bodyTop + 5,
                      cz0, cz1, color)
        }
        // Phares avant, feux arrière.
        fillLocal(1, 3, 5, 7, length - 1, length - 1, Mat.yellow)
        fillLocal(width - 4, width - 2, 5, 7, length - 1, length - 1,
                  Mat.yellow)
        fillLocal(1, 3, 5, 7, 0, 0, Mat.red)
        fillLocal(width - 4, width - 2, 5, 7, 0, 0, Mat.red)
        // Roues : blocs noirs aux quatre coins, dépassant en bas.
        for wx in [0, width - 3] {
            for wz in [5, length - 9] {
                fillLocal(wx, wx + 2, 0, 5, wz, wz + 2, Mat.black)
            }
        }
        let kind: VehicleKind = van ? .van
            : (length >= 47 ? .estate : .sport)
        let yaw: Float
        if alongX {
            yaw = Float.pi / 2          // avant vers l'est (+x)
        } else if frontNorth {
            yaw = 0                     // avant vers le nord (-z)
        } else {
            yaw = Float.pi              // avant vers le sud (+z)
        }
        var vehicle = VehicleState(
            name: name, kind: kind, lengthVox: length, widthVox: width,
            heightVox: height, model: model, initialSolid: 0,
            pos: SIMD3((Float(cx) + 0.5) * World.voxelSize,
                       Float(baseY) * World.voxelSize,
                       (Float(cz) + 0.5) * World.voxelSize),
            yaw: yaw)
        vehicle.initialSolid = vehicle.solidCount
        vehicle.drivable = drivable
        switch kind {
        case .sport:
            vehicle.mass = 0.9; vehicle.maxSpeed = 27; vehicle.accel = 10.5
        case .estate:
            vehicle.mass = 1.1; vehicle.maxSpeed = 23; vehicle.accel = 8.5
        case .van:
            vehicle.mass = 1.7; vehicle.maxSpeed = 19; vehicle.accel = 6.5
        case .boat:
            vehicle.mass = 1.4; vehicle.maxSpeed = 13; vehicle.accel = 3.4
        }
        vehicles.append(vehicle)
    }

    /// Bateau conduisible voxel : coque effilée, pont, cabine,
    /// console. Même modèle dynamique destructible que les
    /// voitures, sauvegarde trailer VMV1 incluse (kind 3).
    /// cx/cz en voxels monde, baseY = ligne de flottaison basse.
    func registerBoat(cx: Int, cz: Int, baseY: Int, yaw: Float,
                      color: UInt8, name: String) {
        if queueVehicleWork({ [weak self] in
            self?.registerBoat(
                cx: cx, cz: cz, baseY: baseY, yaw: yaw,
                color: color, name: name)
        }) { return }
        let length = 72, width = 24, height = 20
        var model = [UInt8](repeating: Mat.air,
                            count: length * width * height)
        func idx(_ ix: Int, _ iy: Int, _ iz: Int) -> Int {
            (iy * length + iz) * width + ix
        }
        func fillLocal(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                       _ z0: Int, _ z1: Int, _ m: UInt8) {
            let xa = max(0, min(x0, x1)), xb = min(width - 1, max(x0, x1))
            let ya = max(0, min(y0, y1)), yb = min(height - 1, max(y0, y1))
            let za = max(0, min(z0, z1)), zb = min(length - 1, max(z0, z1))
            if xa > xb || ya > yb || za > zb { return }
            for iy in ya...yb {
                for iz in za...zb {
                    for ix in xa...xb { model[idx(ix, iy, iz)] = m }
                }
            }
        }
        // Coque effilée vers l'avant (z maximal), fond plat.
        for iz in 0..<length {
            let taper = iz > length - 18
                ? (iz - (length - 18)) * 10 / 18 : 0
            let inset = taper
            fillLocal(inset, width - 1 - inset, 0, 2, iz, iz,
                      Mat.woodDark)
            fillLocal(inset, inset + 1, 3, 8, iz, iz, color)
            fillLocal(width - 2 - inset, width - 1 - inset,
                      3, 8, iz, iz, color)
            if iz < 8 {
                fillLocal(0, width - 1, 3, 8, iz, iz, color)
            }
        }
        fillLocal(2, width - 3, 6, 6, 6, length - 14, Mat.wood)
        // Cabine + pare-brise + toit, console conducteur.
        fillLocal(4, width - 5, 7, 13, 22, 26, Mat.glass)
        fillLocal(4, 5, 7, 14, 22, 40, color)
        fillLocal(width - 6, width - 5, 7, 14, 22, 40, color)
        fillLocal(3, width - 4, 15, 16, 20, 42, Mat.white)
        fillLocal(7, 12, 7, 11, 38, 42, Mat.black)
        // Banc arrière, moteur hors-bord, feux de navigation.
        fillLocal(4, width - 5, 7, 9, 10, 14, Mat.fabric)
        fillLocal(9, 14, 2, 10, 0, 3, Mat.black)
        fillLocal(0, 2, 9, 11, length - 10, length - 8, Mat.red)
        fillLocal(width - 3, width - 1, 9, 11,
                  length - 10, length - 8, Mat.emerald)
        var vehicle = VehicleState(
            name: name, kind: .boat, lengthVox: length,
            widthVox: width, heightVox: height, model: model,
            initialSolid: 0,
            pos: SIMD3((Float(cx) + 0.5) * World.voxelSize,
                       Float(baseY) * World.voxelSize,
                       (Float(cz) + 0.5) * World.voxelSize),
            yaw: yaw)
        vehicle.initialSolid = vehicle.solidCount
        vehicle.mass = 1.4; vehicle.maxSpeed = 13
        vehicle.accel = 3.4
        vehicles.append(vehicle)
    }

    /// Hauteur de vague analytique partagée physique/rendu :
    /// houle douce, jamais assez forte pour noyer un ponton.
    static func waveHeight(x: Float, z: Float, time: Float) -> Float {
        0.055 * sin(x * 0.55 + time * 0.9)
            + 0.045 * sin(z * 0.42 - time * 0.7)
            + 0.03 * sin((x + z) * 0.23 + time * 0.5)
    }
    /// Niveau d'eau de référence (mer/baies/lacs voxel).
    static var waterSurfaceY: Float { 3.15 }
    /// Courant de baie : dérive lente vers le large au sud et
    /// à l'est, nul dans les piscines et lacs fermés proches.
    static func waterCurrent(at p: SIMD3<Float>) -> SIMD3<Float> {
        var c = SIMD3<Float>(0, 0, 0)
        if p.z > 430 { c.z += 0.22 }
        if p.x > 600 { c.x += 0.18 }
        if p.z > 1400 { c.z += 0.15 }
        return c
    }

    // MARK: - Rendu (boîtes fusionnées mises en cache)

    /// Boîtes de rendu de tous les véhicules. Fusion gloutonne en
    /// cuboïdes de même matériau : une voiture intacte tient en
    /// quelques dizaines de boîtes, une carrosserie écrasée en
    /// quelques centaines, recalculées seulement après dégâts.
    /// Boîtes de rendu. Le véhicule conduit est rendu en
    /// première personne : habitacle ouvert autour de l'œil
    /// (vitres et carrosserie haute retirées du champ), capot,
    /// montants, toit, tableau de bord et volant visibles.
    /// Aucun mode troisième personne.
    func vehicleBoxes(drivingIndex: Int? = nil) -> [BoxInstance] {
        var boxes: [BoxInstance] = []
        for i in vehicles.indices {
            let driving = i == drivingIndex
            if driving {
                if vehicles[i].cachedFirstPersonBoxes == nil {
                    vehicles[i].cachedFirstPersonBoxes =
                        mergedVehicleBoxes(vehicles[i], firstPerson: true)
                }
            } else if vehicles[i].cachedBoxes == nil {
                vehicles[i].cachedBoxes = mergedVehicleBoxes(vehicles[i])
            }
            // Habitacle recalculé chaque frame : le volant tourne.
            let local = driving
                ? (vehicles[i].cachedFirstPersonBoxes ?? [])
                    + cockpitBoxes(vehicles[i])
                : (vehicles[i].cachedBoxes ?? [])
            let v = vehicles[i]
            // Assiette réelle : la carrosserie suit pente et roulis
            // échantillonnés aux roues, elle ne flotte plus à plat
            // au-dessus d'un sol incliné. pitch < 0 = avant haut,
            // roll > 0 = côté gauche haut.
            let pitchAngle = -v.pitch
            var rightAxis = v.right * cos(v.roll)
                - SIMD3(0, sin(v.roll), 0)
            var forwardAxis = v.forward * cos(pitchAngle)
                + SIMD3(0, sin(pitchAngle), 0)
            rightAxis = simd_normalize(rightAxis)
            forwardAxis = simd_normalize(
                forwardAxis
                    - rightAxis * simd_dot(forwardAxis, rightAxis))
            let upAxis = simd_normalize(
                simd_cross(rightAxis, forwardAxis))
            var basis = matrix_identity_float3x3
            basis.columns.0 = rightAxis
            basis.columns.1 = upAxis
            basis.columns.2 = forwardAxis * -1
            for box in local {
                // Centre local (droite, haut, avant) -> monde, dans
                // le même repère incliné que les boîtes : un seul
                // objet rigide attaché au véhicule.
                let center = v.pos + rightAxis * box.center.x
                    + upAxis * box.center.y + forwardAxis * box.center.z
                boxes.append(BoxInstance(
                    center: center, size: box.size, basis: basis,
                    color: box.color, emissive: box.emissive,
                    textureMaterial: box.textureMaterial,
                    textureSeed: box.textureSeed))
            }
        }
        return boxes
    }

    /// Voxels masqués depuis le siège conducteur : vitres
    /// (pare-brise propre, aucun clipping), carrosserie haute
    /// entre l'œil et l'avant. Restent visibles : capot et bas
    /// de caisse, montants, bord de toit, arrière bas.
    private func hiddenInFirstPerson(_ v: VehicleState,
                                     ix: Int, iy: Int, iz: Int,
                                     material: UInt8) -> Bool {
        if material == Mat.glass { return true }
        let dashTop = v.kind == .van ? 11 : (v.isBoat ? 10 : 8)
        if iy <= dashTop { return false }
        let pillar = ix <= 1 || ix >= v.widthVox - 2
        let roof = iy >= v.heightVox - 2
        return !(pillar || roof)
    }

    /// Habitacle première personne : tableau de bord, volant qui
    /// tourne avec la direction, rétroviseurs, siège. Boîtes en
    /// coordonnées locales, transformées comme la carrosserie.
    private func cockpitBoxes(_ v: VehicleState) -> [BoxInstance] {
        let eye = v.driverEyeLocal
        if v.isBoat {
            // Console bateau première personne : barre, écran,
            // pare-brise bas, aucun habitacle de voiture.
            let darkB = SIMD4<Float>(0.10, 0.10, 0.12, 1)
            let accentB = SIMD4<Float>(1, 0.353, 0, 1)
            var bb: [BoxInstance] = []
            func bbox(_ x: Float, _ y: Float, _ z: Float,
                      _ sx: Float, _ sy: Float, _ sz: Float,
                      _ c: SIMD4<Float>, e: Float = 0) {
                bb.append(BoxInstance(center: SIMD3(x, y, z),
                                      size: SIMD3(sx, sy, sz),
                                      color: c, emissive: e))
            }
            bbox(eye.x, 1.05, eye.z + 0.55, 0.85, 0.55, 0.30, darkB)
            bbox(eye.x, 1.28, eye.z + 0.48, 0.42, 0.10, 0.04,
                 accentB, e: 0.7)
            let wa = v.steerAngle * 2.2
            for k in 0..<8 {
                let a = Float(k) * Float.pi / 4 + wa
                bbox(eye.x + cos(a) * 0.20, 1.18 + sin(a) * 0.20,
                     eye.z + 0.38, 0.13, 0.05, 0.045, darkB)
            }
            bbox(eye.x, 0.72, eye.z - 0.35, 0.60, 0.75, 0.14,
                 SIMD4(0.22, 0.22, 0.25, 1))
            return bb
        }
        let dark = SIMD4<Float>(0.10, 0.10, 0.12, 1)
        let trim = SIMD4<Float>(0.22, 0.22, 0.25, 1)
        let accent = SIMD4<Float>(1, 0.353, 0, 1)
        let mirror = SIMD4<Float>(0.65, 0.80, 0.90, 1)
        var boxes: [BoxInstance] = []
        func box(_ x: Float, _ y: Float, _ z: Float,
                 _ sx: Float, _ sy: Float, _ sz: Float,
                 _ color: SIMD4<Float>, emissive: Float = 0) {
            boxes.append(BoxInstance(
                center: SIMD3(x, y, z), size: SIMD3(sx, sy, sz),
                color: color, emissive: emissive))
        }
        let dashY: Float = v.kind == .van ? 1.16 : 0.96
        // Tableau de bord + casquette + console centrale.
        box(0, dashY, eye.z + 0.58, v.widthM - 0.16, 0.16, 0.38, dark)
        box(eye.x, dashY + 0.10, eye.z + 0.50, 0.52, 0.07, 0.30, trim)
        box(eye.x, dashY + 0.03, eye.z + 0.40, 0.34, 0.10, 0.03,
            accent, emissive: 0.7)
        box(0, 0.62, eye.z + 0.18, 0.34, 0.42, 0.85, dark)
        // Volant : jante en 8 segments, moyeu, branches. Tourne
        // avec l'angle de direction (amplifié, lisible).
        let wheelC = SIMD3<Float>(eye.x, dashY - 0.02, eye.z + 0.40)
        let wheelAngle = v.steerAngle * 2.4
        for k in 0..<8 {
            let a = Float(k) * Float.pi / 4 + wheelAngle
            box(wheelC.x + cos(a) * 0.19, wheelC.y + sin(a) * 0.19,
                wheelC.z, 0.13, 0.05, 0.045, dark)
        }
        box(wheelC.x, wheelC.y, wheelC.z, 0.16, 0.12, 0.06, trim)
        box(wheelC.x, wheelC.y - 0.10, wheelC.z - 0.02,
            0.05, 0.16, 0.04, dark)
        // Rétroviseur intérieur + rétroviseurs latéraux.
        box(0, eye.y + 0.30, eye.z + 0.52, 0.36, 0.11, 0.03, dark)
        box(0, eye.y + 0.30, eye.z + 0.50, 0.32, 0.08, 0.015, mirror)
        for side in [-1.0, 1.0] as [Float] {
            box(side * (v.widthM / 2 + 0.07), eye.y + 0.04,
                eye.z + 0.46, 0.05, 0.16, 0.22, dark)
            box(side * (v.widthM / 2 + 0.04), eye.y + 0.04,
                eye.z + 0.46, 0.015, 0.13, 0.18, mirror)
        }
        // Siège conducteur (visible en regardant en arrière).
        box(eye.x, 0.78, eye.z - 0.42, 0.56, 0.88, 0.13, trim)
        box(eye.x, 1.32, eye.z - 0.42, 0.30, 0.20, 0.11, dark)
        return boxes
    }

    private func mergedVehicleBoxes(_ v: VehicleState,
                                    firstPerson: Bool = false)
        -> [BoxInstance] {
        var taken = [Bool](repeating: false, count: v.model.count)
        var boxes: [BoxInstance] = []
        let vs = World.voxelSize
        for iy in 0..<v.heightVox {
            for iz in 0..<v.lengthVox {
                for ix in 0..<v.widthVox {
                    let start = v.localIndex(ix, iy, iz)
                    let m = v.model[start]
                    if m == Mat.air || taken[start] { continue }
                    if firstPerson
                        && hiddenInFirstPerson(v, ix: ix, iy: iy,
                                               iz: iz, material: m) {
                        continue
                    }
                    // Expansion gloutonne x, puis z, puis y.
                    var ex = ix
                    while ex + 1 < v.widthVox
                        && v.model[v.localIndex(ex + 1, iy, iz)] == m
                        && !taken[v.localIndex(ex + 1, iy, iz)]
                        && !(firstPerson && hiddenInFirstPerson(
                            v, ix: ex + 1, iy: iy, iz: iz, material: m)) {
                        ex += 1
                    }
                    var ez = iz
                    expandZ: while ez + 1 < v.lengthVox {
                        for x in ix...ex {
                            let j = v.localIndex(x, iy, ez + 1)
                            if v.model[j] != m || taken[j]
                                || (firstPerson && hiddenInFirstPerson(
                                    v, ix: x, iy: iy, iz: ez + 1,
                                    material: m)) { break expandZ }
                        }
                        ez += 1
                    }
                    var ey = iy
                    expandY: while ey + 1 < v.heightVox {
                        for z in iz...ez {
                            for x in ix...ex {
                                let j = v.localIndex(x, ey + 1, z)
                                if v.model[j] != m || taken[j]
                                    || (firstPerson
                                        && hiddenInFirstPerson(
                                            v, ix: x, iy: ey + 1, iz: z,
                                            material: m)) {
                                    break expandY
                                }
                            }
                        }
                        ey += 1
                    }
                    for y in iy...ey {
                        for z in iz...ez {
                            for x in ix...ex {
                                taken[v.localIndex(x, y, z)] = true
                            }
                        }
                    }
                    var color = Mat.color(m)
                    if m == Mat.glass { color.w = 0.55 }
                    if v.exploded { color = SIMD4(0.16, 0.15, 0.14, 1) }
                    boxes.append(BoxInstance(
                        center: SIMD3(
                            (Float(ix + ex + 1) / 2 - Float(v.widthVox) / 2) * vs,
                            (Float(iy + ey + 1) / 2) * vs,
                            (Float(iz + ez + 1) / 2 - Float(v.lengthVox) / 2) * vs),
                        size: SIMD3(Float(ex - ix + 1) * vs,
                                    Float(ey - iy + 1) * vs,
                                    Float(ez - iz + 1) * vs),
                        color: color,
                        emissive: (m == Mat.yellow || m == Mat.red) ? 0.35 : 0,
                        textureMaterial: Float(m),
                        textureSeed: Float((ix * 7 + iy * 13 + iz * 3) % 64)))
                    if boxes.count >= 450 { return boxes }
                }
            }
        }
        return boxes
    }

    // MARK: - Sol et collisions

    /// Hauteur du dessus solide d'une colonne, en cherchant depuis
    /// `fromY` vers le bas. Nil si rien (mer ouverte / vide).
    /// Seul un vrai dessus compte : voxel solide avec de l'air
    /// au-dessus. Un échantillon de roue entré dans un mur ne doit
    /// jamais lire l'intérieur du mur comme un sol de plus en plus
    /// haut — c'est ce qui faisait grimper puis voler le véhicule
    /// capot collé au mur en marche arrière.
    func groundHeightAt(x: Float, z: Float, fromY: Float) -> Float? {
        let vx = Int(floor(x / World.voxelSize))
        let vz = Int(floor(z / World.voxelSize))
        var vy = min(World.height - 1, Int(floor(fromY / World.voxelSize)))
        while vy >= 0 {
            let m = voxel(vx, vy, vz)
            if Mat.isSolid(m) {
                let above = vy + 1 < World.height
                    ? voxel(vx, vy + 1, vz) : Mat.air
                if !Mat.isSolid(above) {
                    return Float(vy + 1) * World.voxelSize
                }
                // Intérieur d'un mur/colonne pleine : pas un sol.
                // On continue vers le bas ; si toute la colonne est
                // pleine, nil et l'appelant garde la hauteur courante.
            }
            vy -= 1
        }
        return nil
    }

    /// Points de collision du pourtour solide courant, en monde.
    private func vehicleCollisionPoints(_ v: VehicleState,
                                        pos: SIMD3<Float>,
                                        yaw: Float) -> [SIMD3<Float>] {
        let ext = v.solidExtents()
        let fwd = SIMD3<Float>(sin(yaw), 0, -cos(yaw))
        let right = SIMD3<Float>(cos(yaw), 0, sin(yaw))
        var points: [SIMD3<Float>] = []
        // Jusqu'au toit réel (van ~2,1 m) : un linteau entre
        // 1,8 et 2,1 m ne traverse plus le toit sans obstacle.
        var heights: [Float] = [0.35, 0.75, 1.15, 1.55, 1.95]
            .filter { $0 < ext.maxY - 0.03 }
        heights.append(ext.maxY - 0.08)
        // Faces avant/arrière, échantillonnées sur la largeur.
        let nx = max(2, Int((ext.maxX - ext.minX) / 0.22))
        for i in 0...nx {
            let lx = ext.minX + (ext.maxX - ext.minX) * Float(i) / Float(nx)
            for h in heights where h < ext.maxY {
                points.append(pos + right * lx + SIMD3(0, h, 0)
                              + fwd * ext.maxZ)
                points.append(pos + right * lx + SIMD3(0, h, 0)
                              + fwd * ext.minZ)
            }
        }
        // Flancs, échantillonnés sur la longueur.
        let nz = max(2, Int((ext.maxZ - ext.minZ) / 0.30))
        for i in 0...nz {
            let lz = ext.minZ + (ext.maxZ - ext.minZ) * Float(i) / Float(nz)
            for h in heights where h < ext.maxY {
                points.append(pos + right * ext.minX + SIMD3(0, h, 0)
                              + fwd * lz)
                points.append(pos + right * ext.maxX + SIMD3(0, h, 0)
                              + fwd * lz)
            }
        }
        return points
    }

    /// Premier obstacle monde dans le pourtour proposé. Le sol sous
    /// `stepHeight` (gravats, bordures, marches basses) est franchi.
    private func vehicleObstacle(_ v: VehicleState, pos: SIMD3<Float>,
                                 yaw: Float)
        -> (material: UInt8, point: SIMD3<Float>)? {
        for p in vehicleCollisionPoints(v, pos: pos, yaw: yaw) {
            if p.y < pos.y + 0.28 { continue }
            let m = materialAt(p)
            if Mat.isSolid(m) { return (m, p) }
        }
        return nil
    }

    private func vehicleOverlapsOther(_ index: Int, pos: SIMD3<Float>,
                                      yaw: Float) -> Int? {
        let v = vehicles[index]
        for (j, other) in vehicles.enumerated() where j != index {
            let d = other.pos - pos
            let dist = sqrt(d.x * d.x + d.z * d.z)
            let reach = (v.lengthM + other.lengthM) / 2
            if dist > reach { continue }
            // Test des coins de l'autre dans le repère de celui-ci.
            let ext = other.solidExtents()
            for lx in [ext.minX, ext.maxX] {
                for lz in [ext.minZ, ext.maxZ] {
                    let corner = other.pos + other.right * lx
                        + other.forward * lz
                    let local = SIMD3(
                        simd_dot(corner - pos,
                                 SIMD3(cos(yaw), 0, sin(yaw))),
                        0,
                        simd_dot(corner - pos,
                                 SIMD3(sin(yaw), 0, -cos(yaw))))
                    let mine = v.solidExtents()
                    if local.x > mine.minX && local.x < mine.maxX
                        && local.z > mine.minZ && local.z < mine.maxZ {
                        return j
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Destruction des deux côtés

    /// Détruit les voxels du monde intersectant la boîte du
    /// véhicule proposé, dans la limite du budget d'énergie et de
    /// la dureté franchissable. Retourne le compte et un échantillon
    /// de matériaux pour les gravats/particules.
    private func destroyWorldInVehicleBox(_ v: VehicleState,
                                          pos: SIMD3<Float>, yaw: Float,
                                          budget: Int, maxHardness: Int,
                                          impactDir: SIMD3<Float>,
                                          impactPoint: SIMD3<Float>,
                                          obstacleMaterial: UInt8)
        -> (destroyed: Int, materials: [UInt8]) {
        if budget <= 0 { return (0, []) }
        let ext = v.solidExtents()
        let fwd = SIMD3<Float>(sin(yaw), 0, -cos(yaw))
        let right = SIMD3<Float>(cos(yaw), 0, sin(yaw))
        // Boîte englobante monde de l'OBB.
        let corners = [(ext.minX, ext.minZ), (ext.minX, ext.maxZ),
                       (ext.maxX, ext.minZ), (ext.maxX, ext.maxZ)]
            .map { pos + right * $0.0 + fwd * $0.1 }
        let minX = corners.map { $0.x }.min() ?? pos.x
        let maxX = corners.map { $0.x }.max() ?? pos.x
        let minZ = corners.map { $0.z }.min() ?? pos.z
        let maxZ = corners.map { $0.z }.max() ?? pos.z
        let x0 = max(0, Int(floor(minX / World.voxelSize)))
        let x1 = min(World.width - 1, Int(floor(maxX / World.voxelSize)))
        let z0 = max(0, Int(floor(minZ / World.voxelSize)))
        let z1 = min(World.depth - 1, Int(floor(maxZ / World.voxelSize)))
        let y0 = max(2, Int(floor((pos.y + 0.25) / World.voxelSize)))
        let y1 = min(World.height - 1,
                     Int(floor((pos.y + ext.maxY) / World.voxelSize)))
        if x0 > x1 || z0 > z1 || y0 > y1 { return (0, []) }
        // Candidats : tout voxel dont la boîte touche l'OBB du
        // véhicule (centre élargi d'un demi-voxel), pas seulement
        // les centres déjà dedans — à faible pénétration, le verre
        // touché doit compter. Tri par couche depuis la face
        // d'impact puis distance au point d'impact : le budget
        // ouvre une brèche là où le véhicule fonce, au lieu d'être
        // mangé par la rangée du bas sur toute la largeur.
        // Coût pondéré par matériau : le verre casse pour presque
        // rien, la brique coûte 1 (seuils validés inchangés), le
        // béton coûte plus cher.
        struct Candidate {
            var x: Int, y: Int, z: Int
            var material: UInt8
            var layer: Float
            var radial: Float
            var cost: Float
        }
        var candidates: [Candidate] = []
        let expand: Float = 0.08
        for y in y0...y1 {
            for z in z0...z1 {
                for x in x0...x1 {
                    let m = voxel(x, y, z)
                    if !Mat.isSolid(m) { continue }
                    // Impact sur vitrage : le cadre de la baie
                    // éclate avec le verre, sinon un van large
                    // resterait bloqué par un montant à 2 m/s.
                    let shatterFrame = obstacleMaterial == Mat.glass
                        && m == Mat.woodDark
                    if Mat.hardness(m) > maxHardness
                        && !shatterFrame { continue }
                    let center = SIMD3<Float>(
                        (Float(x) + 0.5) * World.voxelSize,
                        (Float(y) + 0.5) * World.voxelSize,
                        (Float(z) + 0.5) * World.voxelSize)
                    let d = center - pos
                    let lx = simd_dot(d, right)
                    let lz = simd_dot(d, fwd)
                    if lx >= ext.minX - expand && lx <= ext.maxX + expand
                        && lz >= ext.minZ - expand
                        && lz <= ext.maxZ + expand {
                        let toImpact = center - impactPoint
                        candidates.append(Candidate(
                            x: x, y: y, z: z, material: m,
                            layer: simd_dot(toImpact, impactDir),
                            radial: simd_length(toImpact),
                            cost: shatterFrame ? 0.15
                                : World.vehicleImpactCost(m)))
                    }
                }
            }
        }
        candidates.sort {
            if abs($0.layer - $1.layer) > 0.051 {
                return $0.layer < $1.layer
            }
            return $0.radial < $1.radial
        }
        var destroyed = 0
        var spent: Float = 0
        var materials: [UInt8] = []
        for c in candidates {
            if spent + c.cost > Float(budget) && destroyed > 0 { break }
            setVoxel(c.x, c.y, c.z, Mat.air)
            // Compteur honnête au plafond de briques : un voxel
            // dont l'écriture a été refusée n'est pas compté
            // détruit (ni gravats, ni perte de vitesse fantôme).
            guard voxel(c.x, c.y, c.z) == Mat.air else { continue }
            destroyed += 1
            spent += c.cost
            if materials.count < 24 && destroyed % 17 == 0 {
                materials.append(c.material)
            }
        }
        return (destroyed, materials)
    }

    /// Écrase une face du modèle : retire les voxels sur `depth`
    /// couches depuis la face d'impact (avant/arrière/flanc).
    /// Retourne le compte retiré et un échantillon de matériaux.
    @discardableResult
    func crushVehicleFace(index: Int, face: Int, depth: Int)
        -> (removed: Int, materials: [UInt8]) {
        guard vehicles.indices.contains(index), depth > 0 else {
            return (0, [])
        }
        var v = vehicles[index]
        var removed = 0
        var materials: [UInt8] = []
        // face : 0 avant, 1 arrière, 2 gauche, 3 droite.
        for layer in 0..<depth {
            for iy in 0..<v.heightVox {
                let aRange: ClosedRange<Int>
                let bRange: ClosedRange<Int>
                switch face {
                case 0:
                    aRange = 0...(v.widthVox - 1)
                    bRange = (v.lengthVox - 1 - layer)...(v.lengthVox - 1 - layer)
                case 1:
                    aRange = 0...(v.widthVox - 1)
                    bRange = layer...layer
                case 2:
                    aRange = layer...layer
                    bRange = 0...(v.lengthVox - 1)
                default:
                    aRange = (v.widthVox - 1 - layer)...(v.widthVox - 1 - layer)
                    bRange = 0...(v.lengthVox - 1)
                }
                for ix in aRange {
                    for iz in bRange {
                        guard ix >= 0, ix < v.widthVox,
                              iz >= 0, iz < v.lengthVox else { continue }
                        let j = v.localIndex(ix, iy, iz)
                        let m = v.model[j]
                        if m == Mat.air { continue }
                        // Le châssis bas résiste un peu plus : la
                        // déformation monte en coin.
                        if iy < 2 && layer > depth / 2 { continue }
                        v.model[j] = Mat.air
                        removed += 1
                        if materials.count < 24 && removed % 23 == 0 {
                            materials.append(m)
                        }
                    }
                }
            }
        }
        if removed > 0 {
            v.cachedBoxes = nil
            v.cachedFirstPersonBoxes = nil
            vehicles[index] = v
            refreshVehicleDamage(index: index)
        }
        return (removed, materials)
    }

    /// Recalcule santé / moteur / roues depuis le modèle restant.
    func refreshVehicleDamage(index: Int) {
        guard vehicles.indices.contains(index) else { return }
        var v = vehicles[index]
        // Moteur : zone avant centrale basse.
        var engineTotal = 0, engineAlive = 0
        var wheelTotal = 0, wheelAlive = 0
        for iy in 0..<v.heightVox {
            for iz in 0..<v.lengthVox {
                for ix in 0..<v.widthVox {
                    let inEngine = iz >= v.lengthVox - 10
                        && ix >= v.widthVox / 4 && ix < v.widthVox * 3 / 4
                        && iy >= 2 && iy <= 9
                    let inWheel = iy <= 5
                        && (ix <= 2 || ix >= v.widthVox - 3)
                        && ((iz >= 5 && iz <= 7)
                            || (iz >= v.lengthVox - 9
                                && iz <= v.lengthVox - 7))
                    if inEngine {
                        engineTotal += 1
                        if v.model[v.localIndex(ix, iy, iz)] != Mat.air {
                            engineAlive += 1
                        }
                    }
                    if inWheel {
                        wheelTotal += 1
                        if v.model[v.localIndex(ix, iy, iz)] != Mat.air {
                            wheelAlive += 1
                        }
                    }
                }
            }
        }
        // Les zones de référence sont pleines à la construction :
        // la fraction vivante mesure directement les dégâts.
        if engineTotal > 0 {
            v.engineDamage = clampf(
                1 - Float(engineAlive) / Float(engineTotal), 0, 1)
        }
        if wheelTotal > 0 {
            v.wheelDamage = clampf(
                1 - Float(wheelAlive) / Float(wheelTotal), 0, 1)
        }
        v.health = clampf(v.integrity * 70
                          + (1 - v.engineDamage) * 30, 0, 100)
        if v.exploded { v.health = 0 }
        vehicles[index] = v
    }

    /// Dégâts sphériques au modèle (masse, chalumeau, explosion).
    @discardableResult
    func damageVehicleSphere(index: Int, center: SIMD3<Float>,
                             radius: Float, ignite: Bool)
        -> (removed: Int, materials: [UInt8]) {
        guard vehicles.indices.contains(index) else { return (0, []) }
        var v = vehicles[index]
        let local = v.localPoint(center)
        let rVox = radius / World.voxelSize
        var removed = 0
        var materials: [UInt8] = []
        for iy in 0..<v.heightVox {
            for iz in 0..<v.lengthVox {
                for ix in 0..<v.widthVox {
                    let j = v.localIndex(ix, iy, iz)
                    let m = v.model[j]
                    if m == Mat.air { continue }
                    let lx = (Float(ix) + 0.5 - Float(v.widthVox) / 2)
                        * World.voxelSize
                    let ly = (Float(iy) + 0.5) * World.voxelSize
                    let lz = (Float(iz) + 0.5 - Float(v.lengthVox) / 2)
                        * World.voxelSize
                    let dx = (lx - local.x) / World.voxelSize
                    let dy = (ly - local.y) / World.voxelSize
                    let dz = (lz - local.z) / World.voxelSize
                    if dx * dx + dy * dy + dz * dz <= rVox * rVox {
                        v.model[j] = Mat.air
                        removed += 1
                        if materials.count < 24 && removed % 19 == 0 {
                            materials.append(m)
                        }
                    }
                }
            }
        }
        if removed > 0 {
            v.cachedBoxes = nil
            v.cachedFirstPersonBoxes = nil
            vehicles[index] = v
            refreshVehicleDamage(index: index)
            if ignite && vehicles[index].health < 45
                && vehicles[index].burningTimer < 0
                && !vehicles[index].exploded {
                vehicles[index].burningTimer = 4
            }
        }
        return (removed, materials)
    }

    /// Rayon contre les modèles : boîte englobante puis marche
    /// voxel dans le modèle, pour que la masse touche la vraie
    /// carrosserie restante, pas une boîte fantôme.
    func raycastVehicles(origin: SIMD3<Float>, direction: SIMD3<Float>,
                         maxDistance: Float)
        -> (index: Int, distance: Float, point: SIMD3<Float>,
            material: UInt8)? {
        var best: (Int, Float, SIMD3<Float>, UInt8)? = nil
        for (i, v) in vehicles.enumerated() {
            let localOrigin = v.localPoint(origin)
            let localDir = SIMD3(simd_dot(direction, v.right),
                                 direction.y,
                                 simd_dot(direction, v.forward))
            let ext = v.solidExtents()
            let mins = SIMD3(ext.minX, 0, ext.minZ)
            let maxs = SIMD3(ext.maxX, ext.maxY, ext.maxZ)
            var tMin: Float = 0
            var tMax = maxDistance
            var hit = true
            for axis in 0..<3 {
                let o = axis == 0 ? localOrigin.x
                    : (axis == 1 ? localOrigin.y : localOrigin.z)
                let d = axis == 0 ? localDir.x
                    : (axis == 1 ? localDir.y : localDir.z)
                let lo = axis == 0 ? mins.x : (axis == 1 ? mins.y : mins.z)
                let hi = axis == 0 ? maxs.x : (axis == 1 ? maxs.y : maxs.z)
                if abs(d) < 0.0001 {
                    if o < lo || o > hi { hit = false; break }
                } else {
                    var t1 = (lo - o) / d
                    var t2 = (hi - o) / d
                    if t1 > t2 { swap(&t1, &t2) }
                    tMin = max(tMin, t1)
                    tMax = min(tMax, t2)
                    if tMin > tMax { hit = false; break }
                }
            }
            if !hit { continue }
            // Marche fine dans le modèle depuis l'entrée de boîte.
            var t = max(0, tMin)
            while t <= tMax {
                let p = origin + direction * t
                let lp = v.localPoint(p)
                let ix = Int(floor(lp.x / World.voxelSize
                                   + Float(v.widthVox) / 2))
                let iy = Int(floor(lp.y / World.voxelSize))
                let iz = Int(floor(lp.z / World.voxelSize
                                   + Float(v.lengthVox) / 2))
                let m = v.localVoxel(ix, iy, iz)
                if m != Mat.air {
                    if best == nil || t < best!.1 {
                        best = (i, t, p, m)
                    }
                    break
                }
                t += 0.05
            }
        }
        return best
    }

    /// Le point (joueur à pied) est-il dans un véhicule ?
    func pointInsideVehicle(_ p: SIMD3<Float>, ignoring: Int?) -> Bool {
        for (i, v) in vehicles.enumerated() where i != ignoring {
            let lp = v.localPoint(p)
            let ext = v.solidExtents()
            if lp.x > ext.minX - 0.28 && lp.x < ext.maxX + 0.28
                && lp.z > ext.minZ - 0.28 && lp.z < ext.maxZ + 0.28
                && lp.y > -0.1 && lp.y < ext.maxY {
                return true
            }
        }
        return false
    }

    // MARK: - Physique arcade + impacts

    /// Seuils de destruction, exposés pour la simulation de contrôle.
    /// Budget voxels monde = masse * vitesse² * 6 (voiture à
    /// 12 m/s : ~860 voxels, une brèche de mur de brique 0,2 m
    /// en demande ~500). Dureté franchissable selon la vitesse.
    static func vehicleImpactBudget(mass: Float, speed: Float) -> Int {
        Int(mass * speed * speed * 6)
    }
    /// Coût d'un voxel dans le budget d'impact. Le verre et les
    /// matériaux fragiles cassent dès faible vitesse ; la brique
    /// reste à 1 pour garder les seuils validés (2 m/s ne perce
    /// pas, 7 entame, 12 brèche) ; le béton coûte plus cher.
    static func vehicleImpactCost(_ m: UInt8) -> Float {
        if Mat.originalMaterial(for: m) == Mat.glass { return 0.03 }
        switch m {
        case Mat.glass:
            return 0.03
        case Mat.leaves, Mat.hedge, Mat.carpet, Mat.fabric, Mat.books:
            return 0.15
        case Mat.grass, Mat.dirt, Mat.sand, Mat.rubble, Mat.ash:
            return 0.25
        default:
            switch Mat.hardness(m) {
            case 0: return 0.05
            case 1: return 0.35
            case 2: return 0.6
            case 3: return 1.0
            case 4: return 1.7
            case 5: return 3.2
            default: return 3.2
            }
        }
    }
    /// Dureté franchissable en fonçant. Le métal/or/émeraude
    /// (5) cède à haute vitesse, et en impacts répétés en
    /// dessous : aucun mur visible n'est indestructible.
    static func vehicleMaxHardness(speed: Float) -> Int {
        if speed < 3.5 { return 1 }
        if speed < 6.5 { return 2 }
        if speed < 10 { return 3 }
        if speed < 15 { return 4 }
        return 5
    }
    static func vehicleCrushDepth(speed: Float, hardness: Int) -> Int {
        let base = (speed - 2.0) * 0.75
        let factor: Float = hardness <= 1 ? 0.25
            : (hardness == 2 ? 0.55
               : (hardness == 3 ? 0.85
                  : (hardness == 4 ? 1.15 : 1.35)))
        return max(0, min(11, Int(base * factor)))
    }

    private func makeImpactChunks(pos: SIMD3<Float>,
                                  materials: [UInt8],
                                  totalDestroyed: Int,
                                  impactSpeed: Float) -> [RubbleChunk] {
        if totalDestroyed <= 0 { return [] }
        let wanted = min(48, max(4, totalDestroyed / 24))
        let deposit = min(2600, Int(Float(totalDestroyed) * 0.55))
        var chunks: [RubbleChunk] = []
        for i in 0..<wanted {
            // Reste de division réparti, pas perdu.
            let perChunk = max(1, deposit / wanted
                               + (i < deposit % wanted ? 1 : 0))
            let m = materials.isEmpty ? Mat.rubble
                : materials[i % materials.count]
            chunks.append(RubbleChunk(
                pos: pos + SIMD3(Float.random(in: -0.7...0.7),
                                 Float.random(in: 0.1...1.1),
                                 Float.random(in: -0.7...0.7)),
                vel: SIMD3(Float.random(in: -1.6...1.6),
                           Float.random(in: 0.6...2.6),
                           Float.random(in: -1.6...1.6))
                    * clampf(impactSpeed / 9, 0.35, 1.4),
                material: m,
                size: clampf(0.10 * pow(Float(perChunk), 1.0 / 3.0) * 1.35,
                             0.13, 0.38),
                voxelCount: perChunk,
                yaw: Float.random(in: 0...6.28),
                pitch: Float.random(in: 0...6.28),
                spinYaw: Float.random(in: -4...4),
                spinPitch: Float.random(in: -4...4)))
        }
        return chunks
    }

    /// Avance le véhicule conduit. Sous-pas bornés (0,05 m max par
    /// sous-pas, 12 max) : pas de traversée de mur à haute vitesse.
    func updateDrivenVehicle(index: Int, dt: Float,
                             input: VehicleInput) -> [VehicleEvent] {
        guard vehicles.indices.contains(index) else { return [] }
        var events: [VehicleEvent] = []
        var v = vehicles[index]
        if !v.usable {
            v.speed = 0
            vehicles[index] = v
            return events
        }
        let engineFactor = clampf(1 - v.engineDamage * 0.85, 0.08, 1)
        let wheelFactor = clampf(1 - v.wheelDamage * 0.55, 0.35, 1)
        let maxSpeed = v.maxSpeed * engineFactor * wheelFactor
        let inWater = materialAt(v.pos + SIMD3(0, 0.3, 0)) == Mat.water
            || (v.isBoat && materialAt(
                v.pos + SIMD3(0, 0.55, 0)) == Mat.water)

        // Direction : angle cible borné par la vitesse.
        let speedAbs = abs(v.speed)
        // Braquage qui se referme avec la vitesse : à 27 m/s la
        // sportive tourne ~1,1 rad/s, pas 2,1 (tête-à-queue en
        // première personne). Retour au centre plus rapide.
        let maxSteer = clampf(0.58 / (1 + speedAbs * 0.16),
                              0.10, 0.58) * wheelFactor
        let steerTarget = clampf(input.steer, -1, 1) * maxSteer
        let steerRate: Float =
            abs(steerTarget) > abs(v.steerAngle) ? 7 : 11
        v.steerAngle += (steerTarget - v.steerAngle)
            * min(1, dt * steerRate)

        // Moteur / frein / marche arrière.
        if input.throttle > 0 {
            if v.speed < -0.4 {
                v.speed += 13 * dt            // freinage
            } else {
                v.speed += v.accel * engineFactor * input.throttle * dt
            }
        } else if input.throttle < 0 {
            if v.speed > 0.4 {
                v.speed -= 13 * dt            // freinage
            } else {
                v.speed += v.accel * 0.55 * engineFactor
                    * input.throttle * dt     // marche arrière
            }
        }
        // Traînée + frein à main + eau. Bateau : glisse longue
        // sur l'eau, quasi immobile échoué sur le sable.
        let drag: Float = v.isBoat ? (inWater ? 0.32 : 2.6)
            : (inWater ? 1.6 : 0.16)
        v.speed -= v.speed * drag * dt
        if input.handbrake {
            v.speed -= v.speed * min(1, 2.4 * dt)
        }
        if abs(input.throttle) < 0.05 && speedAbs < 0.25 {
            v.speed = 0
        }
        v.speed = clampf(v.speed, v.isBoat ? -4.5 : -7.5, maxSpeed)
        if inWater && !v.isBoat {
            // Voiture immergée : flotte mal, moteur noyé.
            v.speed = clampf(v.speed, -2.5, 3.5)
            v.engineDamage = clampf(v.engineDamage + dt * 0.01, 0, 1)
        }
        if v.isBoat && !inWater {
            v.speed = clampf(v.speed, -0.6, 0.8)
        }
        // Adhérence latérale : dérapage seulement au frein à main.
        let grip: Float = v.isBoat ? 1.1
            : (input.handbrake ? 2.0 : 8.5)
        v.lateralSpeed -= v.lateralSpeed * min(1, grip * dt)
        // Tirage si roues abîmées d'un côté : léger, lisible.
        if v.wheelDamage > 0.25 && speedAbs > 3 {
            v.yaw += dt * 0.05 * v.wheelDamage
                * (v.speed > 0 ? 1 : -1)
        }

        let velocity = v.forward * v.speed + v.right * v.lateralSpeed
        let travel = simd_length(velocity) * dt
        let substeps = max(1, min(24, Int(ceil(travel / 0.05))))
        let subDt = dt / Float(substeps)
        var impactReported = false

        for _ in 0..<substeps {
            // Bicyclette arcade : le cap tourne avec la vitesse.
            let wheelbase = max(1.6, v.lengthM * 0.62)
            var yawRate = v.isBoat
                ? v.steerAngle * clampf(v.speed / 6, -1, 1) * 0.85
                : v.speed / wheelbase * tan(v.steerAngle)
            if input.handbrake { yawRate *= 1.55 }
            let newYaw = v.yaw + yawRate * subDt
            // Le dérapage naît du changement de cap à vitesse.
            v.lateralSpeed += -yawRate * v.speed * subDt
                * (input.handbrake ? 0.55 : 0.12)
            var vel = SIMD3(sin(newYaw), 0, -cos(newYaw)) * v.speed
                + SIMD3(cos(newYaw), 0, sin(newYaw)) * v.lateralSpeed
            if v.isBoat && inWater {
                vel += World.waterCurrent(at: v.pos)
            }
            var newPos = v.pos + vel * subDt
            newPos.x = clampf(newPos.x, 1.2,
                              Float(World.width) * World.voxelSize - 1.2)
            newPos.z = clampf(newPos.z, 1.2,
                              Float(World.depth) * World.voxelSize - 1.2)

            let obstacle = vehicleObstacle(v, pos: newPos, yaw: newYaw)
            let otherIndex = vehicleOverlapsOther(index, pos: newPos,
                                                  yaw: newYaw)
            if obstacle == nil && otherIndex == nil {
                v.pos = newPos
                v.yaw = newYaw
                continue
            }
            // Contact : la face touchée vient du point d'obstacle
            // réel dans le repère du véhicule, jamais du signe de
            // la vitesse. Capot collé au mur + marche arrière :
            // l'obstacle est devant, la vitesse s'en éloigne, ce
            // n'est pas un impact et on dégage simplement. L'ancien
            // code déduisait face arrière du signe négatif, repoussait
            // le véhicule DANS le mur à chaque frame, puis
            // l'échantillon de sol dans le mur le faisait grimper.
            let fwdNew = SIMD3<Float>(sin(newYaw), 0, -cos(newYaw))
            let rightNew = SIMD3<Float>(cos(newYaw), 0, sin(newYaw))
            let extNow = v.solidExtents()
            let contactPoint: SIMD3<Float>
            if let obstacle = obstacle {
                contactPoint = obstacle.point
            } else if let otherIndex = otherIndex {
                contactPoint = vehicles[otherIndex].pos
                    + SIMD3(0, 0.8, 0)
            } else {
                contactPoint = newPos + SIMD3(0, 0.8, 0)
            }
            let localContact = SIMD3(
                simd_dot(contactPoint - newPos, rightNew), 0,
                simd_dot(contactPoint - newPos, fwdNew))
            let ratioX = localContact.x >= 0
                ? localContact.x / max(0.2, extNow.maxX)
                : localContact.x / max(0.2, -extNow.minX)
            let ratioZ = localContact.z >= 0
                ? localContact.z / max(0.2, extNow.maxZ)
                : localContact.z / max(0.2, -extNow.minZ)
            let face: Int
            let normal: SIMD3<Float>  // s'éloigne de l'obstacle
            if abs(ratioZ) >= abs(ratioX) {
                face = ratioZ >= 0 ? 0 : 1
                normal = ratioZ >= 0 ? fwdNew * -1 : fwdNew
            } else {
                face = ratioX >= 0 ? 3 : 2
                normal = ratioX >= 0 ? rightNew * -1 : rightNew
            }
            // Vitesse réellement dirigée vers l'obstacle.
            let impactSpeed = max(0, -simd_dot(vel, normal))
            if impactSpeed < 0.35 {
                // On s'éloigne ou on glisse le long du contact :
                // translation acceptée si elle dégage, sinon on
                // garde la position sans annuler la marche arrière
                // ni pousser dans le mur. Le cap qui balaye un coin
                // dans le mur est simplement refusé ce sous-pas.
                let clearPos = vehicleObstacle(v, pos: newPos,
                                               yaw: v.yaw) == nil
                    && vehicleOverlapsOther(index, pos: newPos,
                                            yaw: v.yaw) == nil
                // Même encore en pénétration résiduelle, un pas qui
                // s'éloigne de l'obstacle est toujours accepté :
                // le dégagement se fait en quelques sous-pas, sans
                // rester coincé ni être repoussé dans le mur.
                let movingAway = simd_dot(newPos - v.pos, normal) > 0
                if clearPos || movingAway {
                    v.pos = newPos
                    if clearPos { v.yaw = newYaw }
                    continue
                }
                break
            }
            var destroyedWorld = 0
            var materials: [UInt8] = []
            var hardness = 3
            if let obstacle = obstacle {
                hardness = Mat.hardness(obstacle.material)
                let budget = World.vehicleImpactBudget(
                    mass: v.mass, speed: impactSpeed)
                let maxHard = World.vehicleMaxHardness(speed: impactSpeed)
                vehicles[index] = v
                let result = destroyWorldInVehicleBox(
                    v, pos: newPos, yaw: newYaw,
                    budget: budget, maxHardness: maxHard,
                    impactDir: normal * -1,
                    impactPoint: contactPoint,
                    obstacleMaterial: obstacle.material)
                destroyedWorld = result.destroyed
                materials.append(contentsOf: result.materials)
                v = vehicles[index]
            }
            // Écrasement carrosserie, même à petit choc vitres/coins.
            let depth = World.vehicleCrushDepth(speed: impactSpeed,
                                                hardness: hardness)
            vehicles[index] = v
            let crushed = crushVehicleFace(index: index, face: face,
                                           depth: depth)
            v = vehicles[index]
            materials.append(contentsOf: crushed.materials)
            // L'autre véhicule encaisse aussi.
            if let otherIndex = otherIndex, impactSpeed > 2.5 {
                let otherFace = face == 0 ? 1 : (face == 1 ? 0
                    : (face == 2 ? 3 : 2))
                let otherCrush = crushVehicleFace(
                    index: otherIndex, face: otherFace,
                    depth: max(1, depth - 1))
                materials.append(contentsOf: otherCrush.materials)
                // Transfert simple : l'autre glisse dans le choc.
                var other = vehicles[otherIndex]
                let push = v.forward * (v.speed * 0.35)
                other.pos += push * 0.12
                other.yaw += Float.random(in: -0.05...0.05)
                    * clampf(impactSpeed / 10, 0, 1)
                vehicles[otherIndex] = other
            }
            if !impactReported {
                impactReported = true
                let total = destroyedWorld + crushed.removed
                events.append(VehicleEvent(
                    vehicleIndex: index, impactSpeed: impactSpeed,
                    destroyedWorld: destroyedWorld,
                    destroyedVehicle: crushed.removed,
                    pos: obstacle?.point ?? (v.pos + SIMD3(0, 0.8, 0)),
                    material: obstacle?.material ?? Mat.metal,
                    chunks: makeImpactChunks(
                        pos: obstacle?.point ?? v.pos,
                        materials: materials, totalDestroyed: total,
                        impactSpeed: impactSpeed)))
            }
            // Énergie consommée : traversée si la brèche est ouverte,
            // arrêt net sinon. Jamais de rebond élastique de jouet.
            let stillBlocked = vehicleObstacle(v, pos: newPos, yaw: newYaw)
                != nil || vehicleOverlapsOther(index, pos: newPos,
                                               yaw: newYaw) != nil
            if stillBlocked {
                // Dépenetration horizontale le long de la normale
                // d'éloignement, bornée, sans aucune composante
                // verticale. Puis on annule uniquement la vitesse
                // dirigée vers l'obstacle : la marche arrière qui
                // dégage un capot collé reste intacte.
                var probe = v.pos
                for _ in 0..<5 {
                    if vehicleObstacle(v, pos: probe, yaw: v.yaw) == nil
                        && vehicleOverlapsOther(index, pos: probe,
                                                yaw: v.yaw) == nil {
                        break
                    }
                    probe += normal * 0.03
                }
                v.pos = probe
                let velNow = v.forward * v.speed
                    + v.right * v.lateralSpeed
                let intoWall = simd_dot(velNow, normal)
                var corrected = velNow
                if intoWall < 0 {
                    corrected -= normal * intoWall
                    if impactSpeed > 9 {
                        corrected += normal * impactSpeed * 0.08
                    }
                }
                v.speed = simd_dot(corrected, v.forward)
                v.lateralSpeed = simd_dot(corrected, v.right)
                v.velY = min(v.velY, 0)
                break
            } else {
                // Perte de vitesse selon la dureté traversée : le
                // verre éclate sans presque ralentir, la brique
                // consomme l'énergie du budget.
                let cost: Float = hardness <= 1 ? 0.12
                    : clampf(
                        Float(destroyedWorld)
                            / Float(max(1, World.vehicleImpactBudget(
                                mass: v.mass, speed: impactSpeed))),
                        0.15, 0.85)
                v.speed *= (1 - cost)
                v.pos = newPos
                v.yaw = newYaw
            }
            // Feu si dégâts extrêmes.
            if v.health < 22 && impactSpeed > 7 && v.burningTimer < 0
                && !v.exploded {
                v.burningTimer = 4
            }
        }

        // Flottabilité : bateau sur la houle, voiture immergée
        // qui flotte bas avant de couler moteur noyé.
        if v.isBoat && inWater {
            let wave = World.waveHeight(
                x: v.pos.x, z: v.pos.z, time: waterTime)
            let targetY = World.waterSurfaceY - 0.42 + wave
                + clampf(abs(v.speed) / 13, 0, 1) * 0.10
            v.pos.y += (targetY - v.pos.y) * min(1, dt * 3.2)
            v.velY = 0
            let bow = World.waveHeight(
                x: v.pos.x + v.forward.x * 2.6,
                z: v.pos.z + v.forward.z * 2.6, time: waterTime)
            let stern = World.waveHeight(
                x: v.pos.x - v.forward.x * 2.6,
                z: v.pos.z - v.forward.z * 2.6, time: waterTime)
            let port = World.waveHeight(
                x: v.pos.x - v.right.x * 1.1,
                z: v.pos.z - v.right.z * 1.1, time: waterTime)
            let star = World.waveHeight(
                x: v.pos.x + v.right.x * 1.1,
                z: v.pos.z + v.right.z * 1.1, time: waterTime)
            v.pitch = clampf(atan2(stern - bow, 5.2)
                             - clampf(v.speed / 13, 0, 1) * 0.045,
                             -0.22, 0.22)
            v.roll = clampf(atan2(port - star, 2.2)
                            - v.steerAngle * clampf(
                                abs(v.speed) / 13, 0, 1) * 0.35,
                            -0.28, 0.28)
            vehicles[index] = v
            return events
        }
        if inWater && !v.isBoat {
            // Caisse qui flotte à moitié : suit la surface en
            // s'enfonçant lentement, jamais de conduite normale.
            let targetY = World.waterSurfaceY - 0.55
                - v.engineDamage * 0.35
            if v.pos.y < targetY {
                v.pos.y += (targetY - v.pos.y) * min(1, dt * 1.6)
                v.velY = 0
            }
        }
        // Sol / pentes / chute : quatre roues échantillonnées.
        let ext = v.solidExtents()
        let wheelLocal: [(Float, Float)] = [
            (ext.minX + 0.25, ext.maxZ - 0.7),
            (ext.maxX - 0.25, ext.maxZ - 0.7),
            (ext.minX + 0.25, ext.minZ + 0.7),
            (ext.maxX - 0.25, ext.minZ + 0.7),
        ]
        var grounds: [Float] = []
        for w in wheelLocal {
            let p = v.pos + v.right * w.0 + v.forward * w.1
            grounds.append(groundHeightAt(x: p.x, z: p.z,
                                          fromY: v.pos.y + 1.4)
                           ?? v.pos.y)
        }
        let targetY = grounds.reduce(0, +) / 4
        if targetY > v.pos.y + 0.50 {
            // Dessus trop haut pour être une pente/marche franchie
            // par les roues : contact vertical parasite (mur,
            // colonne). On ne grimpe jamais dessus, hauteur et
            // vitesse verticale restent au sol.
            v.velY = min(v.velY, 0)
        } else if targetY >= v.pos.y - 0.45 {
            // Posé ou montée de pente/marche : suit le sol, lissé,
            // montée bornée par frame.
            let rise = (targetY - v.pos.y) * min(1, dt * 14)
            v.pos.y += min(rise, 0.12)
            v.velY = 0
        } else {
            // Chute (bord de toit, trou) : gravité, atterrissage dur
            // endommage roues et carrosserie basse.
            v.velY = max(v.velY - 22 * dt, -28)
            v.pos.y += v.velY * dt
            if v.pos.y <= targetY {
                let fall = -v.velY
                v.pos.y = targetY
                v.velY = 0
                if fall > 7 {
                    vehicles[index] = v
                    _ = crushVehicleFace(index: index, face: 0, depth: 1)
                    v = vehicles[index]
                    v.wheelDamage = clampf(v.wheelDamage + 0.2, 0, 1)
                    events.append(VehicleEvent(
                        vehicleIndex: index, impactSpeed: fall,
                        destroyedWorld: 0, destroyedVehicle: 1,
                        pos: v.pos + SIMD3(0, 0.4, 0),
                        material: Mat.metal))
                }
            }
        }
        if v.pos.y < 0.55 { v.pos.y = 0.55; v.velY = 0 }
        // Assiette visuelle depuis les hauteurs de roues, bornées
        // autour de la hauteur courante : un échantillon parasite
        // ne cabre jamais le véhicule.
        let attitudeGrounds = grounds.map {
            clampf($0, v.pos.y - 0.6, v.pos.y + 0.6)
        }
        let frontY = (attitudeGrounds[0] + attitudeGrounds[1]) / 2
        let backY = (attitudeGrounds[2] + attitudeGrounds[3]) / 2
        let leftY = (attitudeGrounds[0] + attitudeGrounds[2]) / 2
        let rightY = (attitudeGrounds[1] + attitudeGrounds[3]) / 2
        v.pitch = clampf(atan2(backY - frontY, max(1, v.lengthM * 0.6)),
                         -0.35, 0.35)
        v.roll = clampf(atan2(leftY - rightY, max(0.8, v.widthM)),
                        -0.30, 0.30)
        vehicles[index] = v
        return events
    }

    /// Véhicules en feu : compte à rebours vers l'explosion.
    /// Retourne les indices qui explosent cette frame.
    func updateBurningVehicles(dt: Float) -> [Int] {
        var exploding: [Int] = []
        for i in vehicles.indices where vehicles[i].burningTimer >= 0
            && !vehicles[i].exploded {
            vehicles[i].burningTimer -= dt
            if vehicles[i].burningTimer < 0 {
                vehicles[i].exploded = true
                vehicles[i].health = 0
                vehicles[i].speed = 0
                vehicles[i].cachedBoxes = nil
                vehicles[i].cachedFirstPersonBoxes = nil
                exploding.append(i)
            }
        }
        return exploding
    }

    // MARK: - Sauvegarde des véhicules (trailer VMV1)

    func appendVehicleTrailer(_ bytes: inout [UInt8]) {
        bytes.append(contentsOf: [0x56, 0x4D, 0x56, 0x31]) // VMV1
        // Renforts police exclus : une poursuite ne doit jamais
        // réapparaître depuis le delta après rechargement.
        let persisted = vehicles.filter {
            $0.policeID == nil
                && !$0.name.hasPrefix("Police")
                && !$0.name.hasPrefix("Fourgon Delorme")
        }
        appendVehicleU16(&bytes, UInt16(min(persisted.count, 64)))
        for v in persisted.prefix(64) {
            bytes.append(v.kind.rawValue)
            bytes.append(v.drivable ? 1 : 0)
            appendVehicleU16(&bytes, UInt16(v.lengthVox))
            appendVehicleU16(&bytes, UInt16(v.widthVox))
            appendVehicleU16(&bytes, UInt16(v.heightVox))
            appendVehicleU16(&bytes, UInt16(min(v.initialSolid, 65535)))
            let nameBytes = Array(v.name.utf8.prefix(48))
            bytes.append(UInt8(nameBytes.count))
            bytes.append(contentsOf: nameBytes)
            appendVehicleF32(&bytes, v.pos.x)
            appendVehicleF32(&bytes, v.pos.y)
            appendVehicleF32(&bytes, v.pos.z)
            appendVehicleF32(&bytes, v.yaw)
            appendVehicleF32(&bytes, v.health)
            appendVehicleF32(&bytes, v.engineDamage)
            bytes.append(v.burningTimer >= 0 ? 1 : 0)
            bytes.append(v.exploded ? 1 : 0)
            var i = 0
            while i < v.model.count {
                let value = v.model[i]
                var run = 1
                while i + run < v.model.count && v.model[i + run] == value
                    && run < 65535 {
                    run += 1
                }
                bytes.append(value)
                appendVehicleU16(&bytes, UInt16(run))
                i += run
            }
        }
    }

    private func appendVehicleU16(_ bytes: inout [UInt8], _ v: UInt16) {
        bytes.append(UInt8(v & 0xFF))
        bytes.append(UInt8((v >> 8) & 0xFF))
    }
    private func appendVehicleF32(_ bytes: inout [UInt8], _ v: Float) {
        let bits = v.bitPattern
        for shift in [0, 8, 16, 24] {
            bytes.append(UInt8((bits >> UInt32(shift)) & 0xFF))
        }
    }

    /// Parse le trailer VMV1 optionnel après les briques VMW2.
    /// Nil si absent ou invalide ; le monde n'est pas muté ici.
    func parseVehicleTrailer(_ bytes: [UInt8], from start: Int)
        -> [VehicleState]? {
        guard start + 6 <= bytes.count,
              bytes[start] == 0x56, bytes[start + 1] == 0x4D,
              bytes[start + 2] == 0x56, bytes[start + 3] == 0x31
        else { return nil }
        func u16(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
        }
        func f32(_ at: Int) -> Float {
            let bits = UInt32(bytes[at])
                | (UInt32(bytes[at + 1]) << 8)
                | (UInt32(bytes[at + 2]) << 16)
                | (UInt32(bytes[at + 3]) << 24)
            return Float(bitPattern: bits)
        }
        var pos = start + 4
        let count = u16(pos); pos += 2
        guard count <= 64 else { return nil }
        var result: [VehicleState] = []
        for _ in 0..<count {
            guard pos + 10 <= bytes.count else { return nil }
            guard let kind = VehicleKind(rawValue: bytes[pos])
            else { return nil }
            let drivable = bytes[pos + 1] != 0
            let length = u16(pos + 2)
            let width = u16(pos + 4)
            let height = u16(pos + 6)
            let initialSolid = u16(pos + 8)
            pos += 10
            guard length >= 20, length <= 80, width >= 10, width <= 40,
                  height >= 8, height <= 40 else { return nil }
            guard pos < bytes.count else { return nil }
            let nameLen = Int(bytes[pos]); pos += 1
            guard nameLen <= 48, pos + nameLen + 26 <= bytes.count
            else { return nil }
            let name = String(bytes: bytes[pos..<(pos + nameLen)],
                              encoding: .utf8) ?? "Véhicule"
            pos += nameLen
            let px = f32(pos), py = f32(pos + 4), pz = f32(pos + 8)
            let yaw = f32(pos + 12)
            let health = f32(pos + 16)
            let engine = f32(pos + 20)
            let burning = bytes[pos + 24] != 0
            let exploded = bytes[pos + 25] != 0
            pos += 26
            guard px.isFinite, py.isFinite, pz.isFinite, yaw.isFinite,
                  health.isFinite, engine.isFinite else { return nil }
            let total = length * width * height
            var model = [UInt8](repeating: Mat.air, count: total)
            var filled = 0
            while filled < total {
                guard pos + 3 <= bytes.count else { return nil }
                let value = bytes[pos]
                let run = u16(pos + 1)
                pos += 3
                guard run > 0, filled + run <= total,
                      value <= Mat.maxMaterial else { return nil }
                for k in 0..<run { model[filled + k] = value }
                filled += run
            }
            var vehicle = VehicleState(
                name: name, kind: kind, lengthVox: length,
                widthVox: width, heightVox: height, model: model,
                initialSolid: 0, pos: SIMD3(px, py, pz), yaw: yaw)
            // Référence d'intégrité : modèle intact régénéré par les
            // mêmes cotes, approximé par le plein de la silhouette.
            vehicle.initialSolid = max(initialSolid, vehicle.solidCount, 1)
            vehicle.health = clampf(health, 0, 100)
            vehicle.engineDamage = clampf(engine, 0, 1)
            vehicle.drivable = drivable
            vehicle.exploded = exploded
            vehicle.burningTimer = burning && !exploded ? 4 : -1
            switch kind {
            case .sport:
                vehicle.mass = 0.9; vehicle.maxSpeed = 27; vehicle.accel = 10.5
            case .estate:
                vehicle.mass = 1.1; vehicle.maxSpeed = 23; vehicle.accel = 8.5
            case .van:
                vehicle.mass = 1.7; vehicle.maxSpeed = 19; vehicle.accel = 6.5
            case .boat:
                vehicle.mass = 1.4; vehicle.maxSpeed = 13; vehicle.accel = 3.4
            }
            result.append(vehicle)
        }
        guard pos == bytes.count else { return nil }
        return result
    }
}
