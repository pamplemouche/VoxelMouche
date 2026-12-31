import Foundation
import simd

// Harness runtime headless (CI macOS, avant xcodebuild) :
// exécute la vraie génération open world et vérifie la chaîne
// génération -> voxels finaux -> entités -> raycast ->
// destruction. C'est le contrôle qui manquait quand la villa
// était construite à l'origine au lieu de l'île pendant que
// tous les scripts Python restaient verts : ils vérifiaient
// des déclarations, jamais des coordonnées finales.
//
// Compilation (voir .github/workflows/build.yml) :
// swiftc -O -o /tmp/vm-harness scripts/verify_runtime_harness.swift \
//   VoxelMouche/Types.swift VoxelMouche/World.swift \
//   VoxelMouche/VillaCotiereEstate.swift \
//   VoxelMouche/CapSaphirWorlds.swift VoxelMouche/StreamWorld.swift \
//   VoxelMouche/Vehicles.swift VoxelMouche/Doors.swift \
//   VoxelMouche/LootModels.swift

var failures: [String] = []
func check(_ ok: Bool, _ label: String) {
    if ok {
        print("OK   \(label)")
    } else {
        print("FAIL \(label)")
        failures.append(label)
    }
}
func warn(_ label: String) { print("WARN \(label)") }

let world = World()
world.buildCapSaphirOpenWorld(trophies: [], hqID: "villa")

// --- Génération : ordre des phases, files, plafond ---
let log = world.generationPhaseLog
for line in log { print("LOG  \(line)") }
check(!log.contains { $0.contains("ordre violé") },
      "aucun retour arrière de phase dans le journal")
let villaSub = log.firstIndex {
    $0.contains("sous-génération terminée")
}
let parentStairs = log.firstIndex {
    $0.hasPrefix("cap-saphir:") && $0.contains("escalier")
}
check(villaSub != nil && parentStairs != nil
      && villaSub! < parentStairs!,
      "villa imbriquée fermée avant les escaliers du parent")
let pending = world.pendingGenerationCounts
check(pending.stairs == 0 && pending.vehicles == 0
      && pending.loot == 0,
      "files escaliers/véhicules/butins toutes matérialisées")
check(world.allocatedBrickCount <= World.maxAllocatedBricks,
      "briques allouées \(world.allocatedBrickCount)"
      + "/\(World.maxAllocatedBricks)")
check(world.brickCapRefusals == 0,
      "aucun refus plafond briques pendant génération "
      + "(\(world.brickCapRefusals))")
check(world.allocatedBrickCount <= 5800,
      "marge de destruction après génération : "
      + "\(world.allocatedBrickCount)/5800 résidentes, "
      + "\(world.evictedBrickCount) évincées en snapshot")
for v in world.architectureViolations { warn("violation: \(v)") }
for needle in ["architecture absente", "Pièce sans support",
               "ordre violé", "files non matérialisées",
               "bâtiment déclaré en phase"] {
    check(!world.architectureViolations.contains {
        $0.contains(needle)
    }, "aucune violation « \(needle) »")
}

// --- Présence positive de matière aux coordonnées finales ---
func solidSamples(minX: Float, maxX: Float,
                  minZ: Float, maxZ: Float) -> Int {
    var n = 0
    var x = minX
    while x <= maxX {
        var z = minZ
        while z <= maxZ {
            for dy in [Float(0.5), 1.5, 2.5, 4.5] {
                if world.isSolidAt(SIMD3(
                    x, World.groundMeters + dy, z)) {
                    n += 1
                    break
                }
            }
            z += 2
        }
        x += 2
    }
    return n
}
let islandSolid = solidSamples(minX: 864, maxX: 1024,
                               minZ: 704, maxZ: 832)
let originSolid = solidSamples(minX: 0, maxX: 160,
                               minZ: 0, maxZ: 128)
print("INFO matière île villa=\(islandSolid) "
      + "origine=\(originSolid)")
check(islandSolid > 400,
      "villa présente sur l'île (matière échantillonnée)")
check(islandSolid > originSolid,
      "plus de matière sur l'île qu'à l'origine (pas de villa "
      + "construite au nord-ouest)")
for (name, rect) in [
    ("docks", (Float(128), Float(288), Float(1168), Float(1296))),
    ("ateliers", (Float(704), Float(864), Float(1216), Float(1344))),
    ("centre", (Float(1472), Float(1632), Float(512), Float(640))),
] {
    let n = solidSamples(minX: rect.0, maxX: rect.1,
                         minZ: rect.2, maxZ: rect.3)
    print("INFO matière \(name)=\(n)")
    check(n > 40, "quartier \(name) présent à sa place")
}

// --- Entités et specs dans leur rect final ---
func inIsland(_ p: SIMD3<Float>, margin: Float = 32) -> Bool {
    p.x >= 864 - margin && p.x <= 1024 + margin
        && p.z >= 704 - margin && p.z <= 832 + margin
}
check(world.loot.contains { inIsland($0.pos) },
      "butins villa matérialisés sur l'île")
check(world.vehicles.contains { inIsland($0.pos) },
      "véhicules villa matérialisés sur l'île")
check(world.cameras.contains { inIsland($0.pos) },
      "caméras villa sur l'île")
check(world.buildingSpecs.contains {
    $0.footprint.minX >= 832 && $0.footprint.maxX <= 1088
        && $0.footprint.minZ >= 672 && $0.footprint.maxZ <= 864
}, "spec bâtiment villa dans l'île")
check(world.roomSpecs.allSatisfy { inIsland($0.center) },
      "centres de pièces villa sur l'île")
check(world.stairSpecs.allSatisfy {
    $0.start.x >= 0 && $0.start.x <= 1920
        && $0.start.z >= 0 && $0.start.z <= 1536
        && $0.end.x >= 0 && $0.end.x <= 1920
        && $0.end.z >= 0 && $0.end.z <= 1536
}, "specs escaliers dans la map (pas de double offset)")
check(world.stairSpecs.contains { inIsland($0.start) },
      "escaliers villa déclarés sur l'île")
let doorOnIsland = world.doors.contains { door in
    let a = Float(door.span0 + door.span1) / 20
    let b = Float(door.wall0 + door.wall1) / 20
    return inIsland(SIMD3(a, 0, b)) || inIsland(SIMD3(b, 0, a))
}
check(doorOnIsland, "portes villa reconstruites sur l'île")

// --- Raycast aux coordonnées réelles, y compris x/z > 1000 m ---
for (name, p) in [
    ("spawn île", SIMD3<Float>(872, World.groundMeters + 2, 745)),
    ("hall villa", SIMD3<Float>(944, World.groundMeters + 2, 751)),
    ("centre-ville", SIMD3<Float>(1600, World.groundMeters + 2, 620)),
    ("circuit sud-est", SIMD3<Float>(1632, World.groundMeters + 2, 1296)),
    ("cap lointain", SIMD3<Float>(1700, World.groundMeters + 2, 200)),
] {
    let hit = world.raycast(origin: p,
                            direction: SIMD3(0, -1, 0),
                            maxDistance: 3.6)
    check(hit != nil, "raycast sol \(name) : impact")
}
// Hall villa : la dalle du palier est au-dessus, impact
// attendu. Extérieur (spawn île) : ciel libre, aucun impact.
check(world.raycast(origin: SIMD3(944, World.groundMeters + 2, 751),
                    direction: SIMD3(0, 1, 0),
                    maxDistance: 3.6) != nil,
      "raycast plafond hall villa : dalle présente")
check(world.raycast(origin: SIMD3(850, World.groundMeters + 2, 690),
                    direction: SIMD3(0, 1, 0),
                    maxDistance: 3.6) == nil,
      "raycast ciel extérieur villa : pas d'impact")

// --- Fenêtre de simulation : spawn île et téléportation ---
var window = ChunkWindow(centerX: 0, centerZ: 1)
_ = window.update(player: SIMD3(872, World.groundMeters, 745))
check(window.isActive(SIMD3(872, World.groundMeters, 745)),
      "fenêtre active rattrape le spawn île en un appel")
world.simulationRect = window.activeRect

// --- Masse et explosif simulés sur impact raycast ---
func toolSimulation(name: String, eye: SIMD3<Float>) {
    guard let hit = world.raycast(origin: eye,
                                  direction: SIMD3(0, -1, 0),
                                  maxDistance: 3.6) else {
        check(false, "\(name) : impact raycast avant outil")
        return
    }
    let center = hit.point * 10
    let hammer = world.destroySphere(
        centerVoxel: center, radius: 3.1, maxHardness: 4,
        power: 1, igniteRim: false)
    check(hammer.destroyed > 0,
          "\(name) : la masse détruit (\(hammer.destroyed) voxels)")
    let charge = world.destroySphere(
        centerVoxel: center, radius: 20, maxHardness: 5,
        power: 1, igniteRim: false)
    check(charge.destroyed > 0,
          "\(name) : l'explosif détruit (\(charge.destroyed) voxels)")
}
toolSimulation(name: "île villa",
               eye: SIMD3(872, World.groundMeters + 2, 745))
window.recenter(player: SIMD3(1600, World.groundMeters, 620))
world.simulationRect = window.activeRect
toolSimulation(name: "centre-ville est",
               eye: SIMD3(1600, World.groundMeters + 2, 620))

if failures.isEmpty {
    print("HARNESS OK")
} else {
    print("HARNESS ÉCHEC : \(failures.count) contrôle(s)")
    exit(1)
}
