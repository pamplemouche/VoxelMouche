import Foundation
import simd

/// Monde voxel creux de VoxelMouche : emprise logique
/// 19200 x 192 x 15360 voxels de 0,1 m (1920 x 19,2 x 1536 m,
/// x2,25 surface vs 1280x1024, x9 vs 640x512), mais aucun buffer
/// dense de voxels proportionnel à ce volume. Le sol du domaine
/// est à y=32 (3,2 m), le sous-sol occupe les briques inférieures.
///
/// Stockage : index de briques 16^3 (1200 x 12 x 960 =
/// 13 824 000 entrées, un seul code UInt16 par brique :
/// 27,6 Mo CPU + 27,6 Mo GPU, sentinelles
/// gratuites). Les quartiers lointains sont générés chunk par
/// chunk à l'entrée dans l'anneau 5x5 ; hors anneau, les briques
/// allouées sont évincées en snapshots RLE bornés et leur slot
/// atlas est libéré, les chunks modifiés partent en delta disque
/// par chunk.
/// Chaque entrée est vide, sentinelle (recette uniforme ou sol en
/// strates, zéro voxel stocké) ou allouée dans un atlas de briques.
/// Plafond dur : 6 000 briques allouées, soit 24,6 Mo CPU au plafond
/// et autant côté atlas GPU. Le vide, le ciel, la mer analytique et
/// le sous-sol uniforme ne coûtent que leur entrée d'index.
final class World {
    static let width = 19200  // x, voxels de 0,1 m => 1920 m
    static let height = 192   // y => 19,2 m, sous-sol inclus
    static let depth = 15360  // z => 1536 m
    static let voxelSize: Float = 0.1
    /// Première couche de surface du domaine (pieds à 3,3 m).
    static let groundY = 32
    static let groundMeters: Float = 3.3

    /// Dimensions des anciennes cartes (sauvegardes VMW1 à migrer).
    static let legacyWidth = 240
    static let legacyHeight = 90
    static let legacyDepth = 180
    static let previousWidth = 704
    static let previousHeight = 128
    static let previousDepth = 544

    static let brickSize = 16
    static let brickWidth = width / brickSize        // 1200
    static let brickHeight = height / brickSize      // 12
    static let brickDepth = depth / brickSize        // 960
    static let brickCount = brickWidth * brickHeight * brickDepth
    static let brickVoxelCount = brickSize * brickSize * brickSize
    static let maxAllocatedBricks = 6000
    /// Atlas GPU : tuiles 16^3, 32 en x et 16 en z par couche.
    static let atlasTilesX = 32
    static let atlasTilesZ = 16
    static let atlasMaxLayers = 12  // 6144 tuiles >= plafond 6000

    enum BrickState: UInt8 {
        case empty = 0
        case allocated = 1
        case sentinel = 2
        /// Hors anneau 5x5 : snapshot RLE conservé, slot atlas
        /// libéré, HLOD prend le relais visuel.
        case evicted = 3
    }

    /// Recette sentinelle. kind 0 : uniforme `fillMat` partout.
    /// kind 1 : strates horizontales, `fillMat` sous la surface,
    /// `surfaceMat` à `topLocal`, air au-dessus ; `overlayMat`
    /// remplace la surface dans le rectangle local x/z si non nul.
    /// C'est ce qui rend sol, routes, pelouse et plage gratuits en
    /// RAM jusqu'à la première destruction/écriture dans la brique.
    struct BrickRecipe: Equatable, Hashable {
        var kind: UInt8 = 0
        var fillMat: UInt8 = Mat.air
        var surfaceMat: UInt8 = Mat.air
        var overlayMat: UInt8 = Mat.air
        var topLocal: Int8 = 15
        var rectX0: UInt8 = 0
        var rectX1: UInt8 = 15
        var rectZ0: UInt8 = 0
        var rectZ1: UInt8 = 15
        /// kind 2 : couches horizontales généralisées, un matériau
        /// par couche locale y (compaction Phase 0).
        var layerMats: [UInt8] = [UInt8](repeating: Mat.air, count: 16)

        static func uniform(_ m: UInt8) -> BrickRecipe {
            BrickRecipe(kind: 0, fillMat: m, surfaceMat: m,
                        overlayMat: Mat.air, topLocal: 15)
        }
        static func layers(_ mats: [UInt8]) -> BrickRecipe {
            var r = BrickRecipe(kind: 2, fillMat: mats.first ?? Mat.air,
                                surfaceMat: mats.last ?? Mat.air,
                                overlayMat: Mat.air, topLocal: 15)
            r.layerMats = (0..<16).map {
                $0 < mats.count ? mats[$0] : Mat.air
            }
            return r
        }
        static func strata(fill: UInt8, surface: UInt8,
                           topLocal: Int) -> BrickRecipe {
            BrickRecipe(kind: 1, fillMat: fill, surfaceMat: surface,
                        overlayMat: Mat.air,
                        topLocal: Int8(max(-1, min(15, topLocal))))
        }
    }

    /// Code combiné par brique (2 octets, pas 5) : 0 vide,
    /// 1...6000 allouée (slot atlas + 1), 6001 évincée,
    /// 8192+index recette pour une sentinelle. C'est ce qui
    /// rend 1920x1536 m tenable sur iPad 9 : l'ancien trio
    /// état/slot/recette aurait coûté 69 Mo d'index CPU.
    private(set) var brickCodes = [UInt16](
        repeating: 0, count: World.brickCount)
    static let evictedBrickCode: UInt16 = 6001
    static let sentinelBrickCodeBase: UInt16 = 8192

    static func brickState(code: UInt16) -> BrickState {
        if code == 0 { return .empty }
        if code <= UInt16(World.maxAllocatedBricks) {
            return .allocated
        }
        if code == World.evictedBrickCode { return .evicted }
        return .sentinel
    }
    static func brickSlotCode(code: UInt16) -> UInt16 {
        brickState(code: code) == .allocated ? code : 0
    }
    static func brickRecipeCode(code: UInt16) -> UInt16 {
        brickState(code: code) == .sentinel
            ? code - World.sentinelBrickCodeBase + 1 : 0
    }
    func brickState(_ bi: Int) -> BrickState {
        let code = brickCodes[bi]
        if code == 0 { return .empty }
        if code <= UInt16(World.maxAllocatedBricks) {
            return .allocated
        }
        if code == World.evictedBrickCode { return .evicted }
        return .sentinel
    }
    /// Slot atlas + 1 si allouée, 0 sinon.
    func brickSlotCode(_ bi: Int) -> UInt16 {
        brickState(bi) == .allocated ? brickCodes[bi] : 0
    }
    /// Recette + 1 si sentinelle, 0 sinon.
    func brickRecipeCode(_ bi: Int) -> UInt16 {
        brickState(bi) == .sentinel
            ? brickCodes[bi] - World.sentinelBrickCodeBase + 1 : 0
    }
    private(set) var recipes: [BrickRecipe] = []
    private var recipeLookup: [BrickRecipe: Int] = [:]
    private var allocatedData: [[UInt8]?] = Array(
        repeating: nil, count: World.maxAllocatedBricks)
    private var allocatedNonAir = [UInt16](
        repeating: 0, count: World.maxAllocatedBricks)
    private var freeSlots: [Int] = Array(
        (0..<World.maxAllocatedBricks).reversed())
    private(set) var allocatedBrickCount = 0
    private(set) var sentinelBrickCount = 0
    /// Écritures refusées faute de brique libre : jamais de
    /// dépassement silencieux du plafond, le dev menu les compte.
    private(set) var brickCapRefusals = 0
    private var cachedBrick = -1
    private var cachedSlot = -1
    /// Cache de lecture d'une brique évincée décodée : voxel()
    /// lit à travers le snapshot RLE (matière réelle hors
    /// anneau) sans le redécoder à chaque voxel.
    private var evictedCacheBrick = -1
    private var evictedCacheData: [UInt8] = []
    /// Snapshots RLE des briques évincées hors anneau (paires
    /// valeur/compte UInt16), restaurés à l'entrée dans l'anneau.
    private(set) var evictedBricks: [Int: [UInt8]] = [:]
    /// Index des briques allouées : éviction, compaction et
    /// markAllDirty ne scannent jamais les 1,5 M entrées.
    private(set) var allocatedBrickSet: Set<Int> = []
    var evictedBrickCount: Int { evictedBricks.count }
    var evictedSnapshotBytes: Int {
        evictedBricks.values.reduce(0) { $0 + $1.count }
    }

    var loot: [LootItem] = []
    var cameras: [CameraUnit] = []
    var alarmPanels: [AlarmPanel] = []
    var doors: [Door] = []
    var propaneTanks: [SIMD3<Float>] = []
    /// Véhicules dynamiques conduisibles (voir Vehicles.swift).
    var vehicles: [VehicleState] = []
    /// Marqueurs campagne (objectifs, PC, secrets) par identifiant,
    /// positions en mètres. Remplis par les builders Cap-Saphir,
    /// vidés à chaque resetSparseWorld.
    var campaignMarkers: [String: SIMD3<Float>] = [:]
    /// Silhouettes HLOD low-poly (centre, taille, couleur) rendues
    /// en boîtes quand leur macro-chunk sort de l'anneau 5×5.
    var campaignLandmarks: [(center: SIMD3<Float>, size: SIMD3<Float>,
                             color: SIMD4<Float>)] = []
    /// Fenêtre de simulation open world (mètres, x/z) : hors de ce
    /// rectangle, destruction et feu sont en pause (anneau lecture
    /// seule). Nil = simulation partout (maps spéciales, sandbox).
    var simulationRect: (minX: Float, maxX: Float,
                         minZ: Float, maxZ: Float)? = nil
    /// Registres géométriques de génération : routes réelles,
    /// zones où police/barrages ne doivent jamais se poser, et
    /// architecture déclarée avant l'intérieur.
    private(set) var roadRects: [MapRect] = []
    private(set) var protectedRects: [ProtectedRect] = []
    private(set) var buildingSpecs: [BuildingArchitectureSpec] = []
    private(set) var stairSpecs: [StairArchitectureSpec] = []
    private(set) var roomSpecs: [RoomArchitectureSpec] = []
    private(set) var architectureViolations: [String] = []

    // MARK: Génération par phases strictes
    //
    // Ordre imposé par le moteur, jamais par convention :
    // 1 murs/coques/ouvertures -> 2 escaliers/trémies ->
    // 3 meubles hors circulation -> 4 véhicules/bateaux ->
    // 5 objets à voler. Les escaliers déclarés, les véhicules
    // et les butins enregistrés pendant une phase antérieure
    // sont mis en file et matérialisés seulement à leur phase,
    // après validation de la phase qui se termine. Les offsets
    // de quartier sont capturés à l'enregistrement : un butin
    // de la villa île ne peut pas réapparaître à l'origine.
    private(set) var generationPhase: GenerationPhase = .walls
    private(set) var generationPhaseLog: [String] = []
    private(set) var generationName = ""
    private var generationDepth = 0
    private var generationBaseBuildings = 0
    private var generationBaseVehicles = 0
    private var generationBaseLoot = 0
    private var generationBaseStairs = 0
    /// Pile des générations imbriquées : la villa (sous-
    /// génération murs->meubles) ne doit pas avancer la phase
    /// du parent open world, sinon les districts suivants
    /// construisent leurs murs en phase meubles et l'avance
    /// finale du parent devient un retour arrière. Les files
    /// restent communes ; nom, phase et bases sont restaurés.
    private var generationStack: [(name: String,
                                   phase: GenerationPhase,
                                   buildings: Int, vehicles: Int,
                                   loot: Int, stairs: Int)] = []
    private var pendingStairSpecs:
        [(spec: StairArchitectureSpec, ox: Int, oz: Int)] = []
    private var pendingStairWork:
        [(ox: Int, oz: Int, work: () -> Void)] = []
    private var pendingVehicleWork:
        [(ox: Int, oz: Int, work: () -> Void)] = []
    private var pendingLoot:
        [(item: LootItem, ox: Int, oz: Int)] = []
    var generationActive: Bool { generationDepth > 0 }
    var pendingGenerationCounts: (stairs: Int, vehicles: Int,
                                  loot: Int) {
        (pendingStairWork.count + pendingStairSpecs.count,
         pendingVehicleWork.count, pendingLoot.count)
    }

    /// Ouvre une génération (imbricable : la villa dans
    /// l'open world ne rouvre ni ne ferme la génération
    /// parente, les files sont communes et ordonnées).
    func beginGeneration(_ name: String) {
        if generationDepth == 0 {
            generationName = name
            generationPhase = .walls
            generationPhaseLog = ["\(name):1-murs"]
            pendingStairSpecs = []
            pendingStairWork = []
            pendingVehicleWork = []
            pendingLoot = []
            generationStack = []
            generationBaseBuildings = buildingSpecs.count
            generationBaseVehicles = vehicles.count
            generationBaseLoot = loot.count
            generationBaseStairs = stairSpecs.count
        } else {
            // Sous-génération : le parent est mis en pile et
            // reprendra exactement sa phase (murs pour
            // l'open world après la villa) à la fermeture.
            generationStack.append(
                (generationName, generationPhase,
                 generationBaseBuildings, generationBaseVehicles,
                 generationBaseLoot, generationBaseStairs))
            generationName = name
            generationPhase = .walls
            generationPhaseLog.append("\(name):1-murs")
            generationBaseBuildings = buildingSpecs.count
            generationBaseVehicles = vehicles.count
            generationBaseLoot = loot.count
            generationBaseStairs = stairSpecs.count
        }
        generationDepth += 1
    }

    /// Avance à la phase demandée en validant chaque phase
    /// franchie. Revenir en arrière est une violation nommée,
    /// jamais un retour silencieux.
    func advanceGenerationPhase(to target: GenerationPhase) {
        if generationDepth == 0 { beginGeneration("génération") }
        if target < generationPhase {
            recordArchitectureViolation(
                "phase \(target.label) après "
                + "\(generationPhase.label): ordre violé")
            return
        }
        while generationPhase < target {
            let next = GenerationPhase(
                rawValue: generationPhase.rawValue + 1)!
            validateGenerationPhase(generationPhase)
            generationPhase = next
            generationPhaseLog.append(
                "\(generationName):\(next.label)")
            materializeGenerationPhase(next)
        }
    }

    /// Ferme la génération extérieure : avance jusqu'aux
    /// butins, valide, journalise les compteurs réels.
    func finishGeneration() {
        guard generationDepth > 0 else { return }
        if generationDepth > 1 {
            generationDepth -= 1
            // Fermeture d'une sous-génération : ses véhicules
            // et butins restent en file pour les phases 4/5 du
            // parent ; le parent reprend nom, phase et bases.
            generationPhaseLog.append(
                "\(generationName):sous-génération terminée "
                + "phase=\(generationPhase.label)")
            if let parent = generationStack.popLast() {
                generationName = parent.name
                generationPhase = parent.phase
                generationBaseBuildings = parent.buildings
                generationBaseVehicles = parent.vehicles
                generationBaseLoot = parent.loot
                generationBaseStairs = parent.stairs
            }
            return
        }
        // Avancer AVANT de fermer : advanceGenerationPhase
        // rouvre une génération (et vide les files) si la
        // profondeur est déjà retombée à zéro — les véhicules
        // et butins en file disparaissaient sans matérialiser.
        advanceGenerationPhase(to: .loot)
        validateGenerationPhase(.loot)
        generationDepth = 0
        // Résidence finale bornée : garder une marge sous le
        // plafond pour que masse/explosif puissent matérialiser
        // le sol sentinelle dès la première frame. Le surplus
        // part en snapshot RLE, loin du spawn d'abord.
        if allocatedBrickCount > 5600 {
            let focus = brickIndex(
                bx: max(0, min(World.brickWidth - 1,
                               Int(spawn.x / 1.6))),
                by: 2,
                bz: max(0, min(World.brickDepth - 1,
                               Int(spawn.z / 1.6))))
            evictFarthestBricks(
                count: allocatedBrickCount - 5600, from: focus)
        }
        let pending = pendingGenerationCounts
        if pending.stairs > 0 || pending.vehicles > 0
            || pending.loot > 0 {
            recordArchitectureViolation(
                "génération \(generationName): files non "
                + "matérialisées escaliers=\(pending.stairs) "
                + "véhicules=\(pending.vehicles) "
                + "butins=\(pending.loot)")
        }
        generationPhaseLog.append(
            "\(generationName):terminé "
            + "bâtiments=\(buildingSpecs.count) "
            + "escaliers=\(stairSpecs.count) "
            + "pièces=\(roomSpecs.count) "
            + "véhicules=\(vehicles.count) "
            + "butins=\(loot.count) "
            + "briques=\(allocatedBrickCount)/"
            + "\(World.maxAllocatedBricks) "
            + "refus=\(brickCapRefusals) "
            + "violations=\(architectureViolations.count)")
    }

    private func materializeGenerationPhase(
        _ phase: GenerationPhase) {
        switch phase {
        case .walls, .furniture:
            break
        case .stairs:
            let work = pendingStairWork
            pendingStairWork = []
            for entry in work {
                withGenerationOffset(entry.ox, entry.oz) {
                    entry.work()
                }
            }
            let specs = pendingStairSpecs
            pendingStairSpecs = []
            for entry in specs {
                var spec = entry.spec
                spec.start += SIMD3(Float(entry.ox) / 10, 0,
                                    Float(entry.oz) / 10)
                spec.end += SIMD3(Float(entry.ox) / 10, 0,
                                  Float(entry.oz) / 10)
                registerStairSpec(spec)
            }
        case .vehicles:
            let work = pendingVehicleWork
            pendingVehicleWork = []
            for entry in work {
                let before = vehicles.count
                withGenerationOffset(entry.ox, entry.oz) {
                    entry.work()
                }
                // Le travail enregistre en coordonnées locales
                // du quartier : translation exacte ensuite.
                for i in before..<vehicles.count {
                    vehicles[i].pos += SIMD3(
                        Float(entry.ox) / 10, 0,
                        Float(entry.oz) / 10)
                }
            }
        case .loot:
            let items = pendingLoot
            pendingLoot = []
            for entry in items {
                var item = entry.item
                item.pos += SIMD3(Float(entry.ox) / 10, 0,
                                  Float(entry.oz) / 10)
                if takenLootNames.contains(item.name) {
                    item.taken = true
                }
                loot.append(item)
            }
        }
    }

    private func withGenerationOffset(_ ox: Int, _ oz: Int,
                                      _ work: () -> Void) {
        let prevX = buildOffsetX, prevZ = buildOffsetZ
        buildOffsetX = ox; buildOffsetZ = oz
        work()
        buildOffsetX = prevX; buildOffsetZ = prevZ
    }

    /// Validation de fin de phase : chaque phase prouve son
    /// invariant avant que la suivante pose quoi que ce soit.
    private func validateGenerationPhase(
        _ phase: GenerationPhase) {
        switch phase {
        case .walls:
            // Coques et ouvertures : aucune emprise sur route,
            // aucune porte déclarée bouchée par un mur.
            for spec in buildingSpecs.dropFirst(
                generationBaseBuildings) where spec.enterable {
                if isSolidAt(spec.door + SIMD3(0, 0.9, 0))
                    && isSolidAt(spec.door + SIMD3(0, 1.6, 0)) {
                    recordArchitectureViolation(
                        "1-murs \(spec.name): porte bouchée")
                }
            }
        case .stairs, .furniture:
            // Volées, paliers, hauteur libre et BFS pièces ;
            // après les meubles, la même preuve garantit que
            // l'intérieur n'a bouché ni porte ni palier.
            // Chunk streamé : contrôle borné aux escaliers du
            // chunk, pas de revalidation de la ville entière.
            if generationName.hasPrefix("chunk-") {
                for spec in stairSpecs.dropFirst(
                    generationBaseStairs) {
                    if isSolidAt(spec.start + SIMD3(0, 0.9, 0))
                        && isSolidAt(
                            spec.start + SIMD3(0, 1.6, 0)) {
                        recordArchitectureViolation(
                            "\(spec.name): palier bouché")
                    }
                }
            } else {
                _ = validateArchitecture()
            }
        case .vehicles:
            for vehicle in vehicles.dropFirst(
                generationBaseVehicles) {
                validateVehicleSpawn(vehicle)
            }
        case .loot:
            validateLootPlacements()
        }
    }

    private func validateVehicleSpawn(_ vehicle: VehicleState) {
        let halfL = Float(vehicle.lengthVox) / 20
        let halfW = Float(vehicle.widthVox) / 20
        let alongX = abs(sin(vehicle.yaw)) > 0.7
        let ex = alongX ? halfL : halfW
        let ez = alongX ? halfW : halfL
        var blocked = false
        var inWater = false
        for fx in [Float(-0.8), 0, 0.8] {
            for fz in [Float(-0.8), 0, 0.8] {
                let p = vehicle.pos + SIMD3(fx * ex, 0.55,
                                            fz * ez)
                if isSolidAt(p) { blocked = true }
                if materialAt(SIMD3(p.x, 3.05, p.z))
                    == Mat.water { inWater = true }
            }
        }
        if blocked {
            recordArchitectureViolation(
                "4-véhicules \(vehicle.name): spawn dans un mur")
        }
        if vehicle.kind == .boat && !inWater {
            recordArchitectureViolation(
                "4-véhicules \(vehicle.name): bateau hors eau")
        }
        if vehicle.kind != .boat && inWater {
            recordArchitectureViolation(
                "4-véhicules \(vehicle.name): véhicule dans l'eau")
        }
    }

    private func validateLootPlacements() {
        var names = Set(
            loot.prefix(generationBaseLoot).map(\.name))
        for item in loot.dropFirst(generationBaseLoot) {
            if !names.insert(item.name).inserted {
                recordArchitectureViolation(
                    "5-butins \(item.name): nom dupliqué")
            }
            if isSolidAt(item.pos) {
                recordArchitectureViolation(
                    "5-butins \(item.name): encastré")
            }
            // Support réel sous le modèle (sol, meuble, caisse)
            // à moins de 1,3 m, jamais un modèle flottant.
            // Départ à -0,05 : le voxel juste sous les pieds,
            // dont le dessus est exactement à pos.y — partir
            // de -0,15 sautait la dalle de support elle-même.
            var supported = false
            var y = item.pos.y - 0.05
            while y > item.pos.y - 1.35 {
                if isSolidAt(SIMD3(item.pos.x, y, item.pos.z)) {
                    supported = true
                    break
                }
                y -= 0.1
            }
            if !supported {
                recordArchitectureViolation(
                    "5-butins \(item.name): sans support")
            }
            // Atteignable au prompt (2,4 m) : au moins une
            // position libre à hauteur de corps autour.
            var reachable = false
            for (dx, dz) in [(Float(1.2), Float(0)),
                             (Float(-1.2), Float(0)),
                             (Float(0), Float(1.2)),
                             (Float(0), Float(-1.2))] {
                let p = item.pos + SIMD3(dx, 0, dz)
                if !isSolidAt(p + SIMD3(0, 0.4, 0))
                    && !isSolidAt(p + SIMD3(0, 1.2, 0)) {
                    reachable = true
                }
            }
            if !reachable {
                recordArchitectureViolation(
                    "5-butins \(item.name): hors prompt")
            }
        }
    }

    /// Enregistre un butin pour la phase 5 (ou immédiatement
    /// hors génération, ex. créateur de map joueur).
    func queueLoot(_ item: LootItem) {
        if generationActive && generationPhase < .loot {
            pendingLoot.append(
                (item, buildOffsetX, buildOffsetZ))
        } else {
            var placed = item
            placed.pos += SIMD3(Float(buildOffsetX) / 10, 0,
                                Float(buildOffsetZ) / 10)
            if takenLootNames.contains(placed.name) {
                placed.taken = true
            }
            loot.append(placed)
        }
    }
    func queueLoot(contentsOf items: [LootItem]) {
        for item in items { queueLoot(item) }
    }

    /// Travail d'escalier différé à la phase 2.
    func queueStairWork(_ work: @escaping () -> Void) {
        if generationActive && generationPhase < .stairs {
            pendingStairWork.append(
                (buildOffsetX, buildOffsetZ, work))
        } else {
            work()
        }
    }

    /// Enregistrement véhicule/bateau différé à la phase 4.
    /// Retourne vrai si le travail a été mis en file.
    func queueVehicleWork(_ work: @escaping () -> Void)
        -> Bool {
        guard generationActive,
              generationPhase < .vehicles else {
            return false
        }
        pendingVehicleWork.append(
            (buildOffsetX, buildOffsetZ, work))
        return true
    }

    /// Registres en coordonnées monde dès l'enregistrement :
    /// l'offset du quartier est appliqué ici, une seule fois,
    /// comme pour fill/setSurfaceRect. Aucune re-translation
    /// à la sortie de withBuildOffset (double offset des
    /// specs escaliers, validation au mauvais endroit).
    func offsetRect(_ rect: MapRect) -> MapRect {
        let dx = Float(buildOffsetX) / 10
        let dz = Float(buildOffsetZ) / 10
        return MapRect(minX: rect.minX + dx, maxX: rect.maxX + dx,
                       minZ: rect.minZ + dz, maxZ: rect.maxZ + dz)
    }
    func offsetPoint(_ p: SIMD3<Float>) -> SIMD3<Float> {
        p + SIMD3(Float(buildOffsetX) / 10, 0,
                  Float(buildOffsetZ) / 10)
    }
    /// Caméra/propane déclarés en coordonnées locales du
    /// quartier : AJOUTÉS (jamais assignés), withBuildOffset
    /// translate les ajouts du bloc par différence de compte.
    /// L'assignation cameras = [...] de la villa gardait le
    /// même compte que la villa de World.init : aucune
    /// translation, entités restées à l'origine.
    func registerCamera(_ camera: CameraUnit) {
        cameras.append(camera)
    }
    func registerPropane(_ p: SIMD3<Float>) {
        propaneTanks.append(p)
    }
    func registerRoadRect(_ rect: MapRect) {
        let placed = offsetRect(rect)
        if !roadRects.contains(placed) { roadRects.append(placed) }
    }
    func registerProtectedRect(_ rect: MapRect, kind: String) {
        let placed = offsetRect(rect)
        if !protectedRects.contains(where: {
            $0.rect == placed && $0.kind == kind
        }) {
            protectedRects.append(
                ProtectedRect(rect: placed, kind: kind))
        }
    }
    func isRoad(x: Float, z: Float) -> Bool {
        roadRects.contains { $0.contains(x: x, z: z) }
            || materialAt(SIMD3(x, World.groundMeters - 0.05, z))
                == Mat.asphalt
    }
    func protectedKind(x: Float, z: Float,
                       margin: Float = 0) -> String? {
        protectedRects.first {
            $0.rect.contains(x: x, z: z, margin: margin)
        }?.kind
    }
    func recordArchitectureViolation(_ label: String) {
        if !architectureViolations.contains(label) {
            architectureViolations.append(label)
        }
    }
    /// Déclare un bâtiment avant de poser son intérieur. Une
    /// emprise qui mord une route déjà réservée est une
    /// violation nommée, jamais un mur silencieux sur la route.
    func declareBuildingArchitecture(
        name: String, footprint: MapRect, door: SIMD3<Float>,
        enterable: Bool = true, floors: Int = 1) {
        // Phase 1 uniquement : déclarer un bâtiment après les
        // meubles est une violation nommée.
        if generationActive && generationPhase > .stairs {
            recordArchitectureViolation(
                "\(name): bâtiment déclaré en phase "
                + "\(generationPhase.label)")
        }
        let placedFootprint = offsetRect(footprint)
        let spec = BuildingArchitectureSpec(
            name: name, footprint: placedFootprint,
            door: offsetPoint(door),
            enterable: enterable, floors: floors)
        if !buildingSpecs.contains(where: {
            $0.name == name && $0.footprint == placedFootprint
        }) {
            buildingSpecs.append(spec)
        }
        for road in roadRects
        where placedFootprint.intersects(road, margin: -0.2) {
            let label = "\(name): emprise sur route"
            if !architectureViolations.contains(label) {
                architectureViolations.append(label)
            }
        }
        registerProtectedRect(
            MapRect(minX: door.x - 3.2, maxX: door.x + 3.2,
                    minZ: door.z - 3.2, maxZ: door.z + 6.5),
            kind: "porte \(name)")
    }
    func declareStairArchitecture(
        name: String, start: SIMD3<Float>, end: SIMD3<Float>,
        widthMeters: Float, headroomMeters: Float = 2.1) {
        let spec = StairArchitectureSpec(
            name: name, start: start, end: end,
            widthMeters: widthMeters,
            headroomMeters: headroomMeters)
        // Phase 2 : la spécification est enregistrée à la
        // phase escaliers, translatée à sa place exacte.
        if generationActive && generationPhase < .stairs {
            pendingStairSpecs.append(
                (spec, buildOffsetX, buildOffsetZ))
        } else {
            var placed = spec
            placed.start += SIMD3(Float(buildOffsetX) / 10, 0,
                                  Float(buildOffsetZ) / 10)
            placed.end += SIMD3(Float(buildOffsetX) / 10, 0,
                                Float(buildOffsetZ) / 10)
            registerStairSpec(placed)
        }
        let run = simd_length(SIMD3(end.x - start.x, 0,
                                    end.z - start.z))
        let rise = abs(end.y - start.y)
        if widthMeters < 0.9 || headroomMeters < 2.0
            || (rise > 0.05 && run < rise * 1.35) {
            let label = "\(name): escalier non conforme"
            if !architectureViolations.contains(label) {
                architectureViolations.append(label)
            }
        }
    }
    private func registerStairSpec(
        _ spec: StairArchitectureSpec) {
        if !stairSpecs.contains(where: { $0.name == spec.name }) {
            stairSpecs.append(spec)
        }
    }
    func registerRoom(name: String, level: String,
                      center: SIMD3<Float>,
                      connections: [String]) {
        if !roomSpecs.contains(where: { $0.name == name }) {
            roomSpecs.append(RoomArchitectureSpec(
                name: name, level: level,
                center: offsetPoint(center),
                connections: connections))
        }
    }
    /// Matière réelle au-dessus du sol dans l'emprise déclarée,
    /// brique par brique. Les briques évincées sont lues via
    /// leur snapshot RLE (`allocatedBrickData` décode les
    /// évincées) : hors anneau ne veut pas dire absent, et la
    /// validation ne doit ni les lire comme de l'air ni les
    /// restaurer en masse (plafond 6000). Les sentinelles
    /// passent par `voxel()`, recette comprise.
    private func architecturePresent(
        _ spec: BuildingArchitectureSpec) -> Bool {
        let f = spec.footprint
        let x0 = max(0, Int(floor(f.minX * 10)))
        let x1 = min(World.width - 1,
                     Int(ceil(f.maxX * 10)) - 1)
        let z0 = max(0, Int(floor(f.minZ * 10)))
        let z1 = min(World.depth - 1,
                     Int(ceil(f.maxZ * 10)) - 1)
        guard x0 <= x1, z0 <= z1 else { return false }
        // Au-dessus de la surface du sol (y=groundY) jusqu'à
        // 12,8 m : murs, dalles et toits des bâtiments déclarés.
        let y0 = World.groundY + 1
        let y1 = min(World.height - 1, World.groundY + 128)
        for by in (y0 >> 4)...(y1 >> 4) {
            for bz in (z0 >> 4)...(z1 >> 4) {
                for bx in (x0 >> 4)...(x1 >> 4) {
                    let bi = brickIndex(bx: bx, by: by, bz: bz)
                    let lx0 = max(x0, bx * 16) - bx * 16
                    let lx1 = min(x1, bx * 16 + 15) - bx * 16
                    let ly0 = max(y0, by * 16) - by * 16
                    let ly1 = min(y1, by * 16 + 15) - by * 16
                    let lz0 = max(z0, bz * 16) - bz * 16
                    let lz1 = min(z1, bz * 16 + 15) - bz * 16
                    if let data = allocatedBrickData(bi) {
                        // Allouée ou évincée (snapshot décodé).
                        for ly in ly0...ly1 {
                            for lz in lz0...lz1 {
                                for lx in lx0...lx1
                                where Mat.isSolid(data[
                                    (ly * 16 + lz) * 16 + lx]) {
                                    return true
                                }
                            }
                        }
                    } else if brickState(bi) == .sentinel {
                        for ly in ly0...ly1 {
                            for lz in lz0...lz1 {
                                for lx in lx0...lx1
                                where Mat.isSolid(voxel(
                                    bx * 16 + lx, by * 16 + ly,
                                    bz * 16 + lz)) {
                                    return true
                                }
                            }
                        }
                    }
                }
            }
        }
        return false
    }

    /// Validation géométrique légère mais réelle : portes et
    /// paliers d'escalier doivent avoir de l'air à hauteur corps,
    /// aucun bâtiment entrable sans porte déclarée.
    @discardableResult
    func validateArchitecture() -> [String] {
        var issues = architectureViolations
        func blocked(_ p: SIMD3<Float>) -> Bool {
            isSolidAt(p + SIMD3(0, 0.9, 0))
                && isSolidAt(p + SIMD3(0, 1.6, 0))
        }
        for spec in buildingSpecs where spec.enterable {
            if blocked(spec.door) {
                issues.append("\(spec.name): porte bouchée")
            }
        }
        // Preuve positive de présence : « porte non bouchée »
        // est vacuously vrai dans l'air quand le bâtiment a
        // été construit au mauvais endroit (villa à l'origine
        // au lieu de l'île). Scan par briques de toute
        // l'emprise, snapshots évincés inclus : 9 points
        // intérieurs manquaient les coques creuses dont les
        // murs sont au périmètre, et une brique évincée hors
        // anneau reste de la matière réelle, pas de l'air.
        for spec in buildingSpecs
        where !architecturePresent(spec) {
            issues.append(
                "\(spec.name): architecture absente "
                + "à l'emprise déclarée")
        }
        for spec in stairSpecs {
            if blocked(spec.start) || blocked(spec.end) {
                issues.append("\(spec.name): palier bouché")
            }
            // Échantillonnage réel de la volée tous les ~0,2 m :
            // support monotone sous les pieds et hauteur libre
            // capsule 1,8 m, y compris au droit d'une cloison
            // traversée. C'est ce contrôle qui manquait quand
            // quatre volées villa étaient coupées par z=52 m.
            let dx = spec.end.x - spec.start.x
            let dz = spec.end.z - spec.start.z
            let run = max(0.1, (dx * dx + dz * dz).squareRoot())
            let steps = max(4, Int(run / 0.2))
            var lastFeet: Float? = nil
            var badSupport = false
            var badHeadroom = false
            var badStep = false
            for i in 1..<steps {
                let t = Float(i) / Float(steps)
                let px = spec.start.x + dx * t
                let pz = spec.start.z + dz * t
                let expected = spec.start.y
                    + (spec.end.y - spec.start.y) * t
                // Plus haut support dans la fenêtre attendue.
                var support: Float? = nil
                var y = expected + 0.35
                while y > expected - 0.65 {
                    if isSolidAt(SIMD3(px, y, pz)) {
                        support = (floor(y * 10) + 1) / 10
                        break
                    }
                    y -= 0.05
                }
                guard let feet = support else {
                    badSupport = true
                    continue
                }
                if let last = lastFeet,
                   abs(feet - last) > 0.55 {
                    badStep = true
                }
                lastFeet = feet
                // Hauteur libre au centre et à ±1/4 de largeur.
                let perpX = -dz / run
                let perpZ = dx / run
                for side in [Float(0), spec.widthMeters / 4,
                             -spec.widthMeters / 4] {
                    let cx = px + perpX * side
                    let cz = pz + perpZ * side
                    var hy = feet + 0.15
                    while hy < feet + 1.75 {
                        if isSolidAt(SIMD3(cx, hy, cz)) {
                            badHeadroom = true
                            break
                        }
                        hy += 0.15
                    }
                }
            }
            if badSupport {
                issues.append("\(spec.name): volée sans support")
            }
            if badStep {
                issues.append("\(spec.name): contremarche > 0,55 m")
            }
            if badHeadroom {
                issues.append(
                    "\(spec.name): hauteur libre < 1,8 m sur la volée")
            }
        }
        // BFS pièces : depuis l'extérieur, chaque pièce déclarée
        // doit être atteinte par des connexions existantes, et
        // son centre doit être libre à hauteur de corps.
        if !roomSpecs.isEmpty {
            let byName = Dictionary(
                uniqueKeysWithValues: roomSpecs.map { ($0.name, $0) })
            var reached: Set<String> = []
            var queue = ["Extérieur"]
            while let name = queue.popLast() {
                guard reached.insert(name).inserted,
                      let room = byName[name] else { continue }
                for next in room.connections {
                    if byName[next] == nil {
                        issues.append(
                            "\(name): connexion inconnue \(next)")
                    } else if !reached.contains(next) {
                        queue.append(next)
                    }
                }
            }
            for room in roomSpecs {
                if !reached.contains(room.name) {
                    issues.append(
                        "Pièce inaccessible: \(room.name)")
                }
                if room.name != "Extérieur" && blocked(room.center) {
                    issues.append(
                        "Centre de pièce bouché: \(room.name)")
                }
                // Support réel sous le centre : une pièce
                // déclarée dans l'air (bâtiment construit
                // ailleurs) ne doit pas passer la validation.
                // Départ à -0,05 : la dalle dont le dessus est
                // exactement à center.y (balcons villa y=7,2,
                // dalle y=71) était sautée par un départ à
                // -0,15, d'où « pièce sans support » sur des
                // balcons bien dallés. isSolidAt lit les
                // briques évincées via leur snapshot.
                if room.name != "Extérieur" {
                    var supported = false
                    var sy = room.center.y - 0.05
                    while sy > room.center.y - 1.75 {
                        if isSolidAt(SIMD3(room.center.x, sy,
                                           room.center.z)) {
                            supported = true
                            break
                        }
                        sy -= 0.1
                    }
                    if !supported {
                        issues.append(
                            "Pièce sans support: \(room.name)")
                    }
                }
            }
        }
        architectureViolations = Array(Set(issues)).sorted()
        return architectureViolations
    }

    func inSimulationWindow(_ p: SIMD3<Float>) -> Bool {
        guard let r = simulationRect else { return true }
        return p.x >= r.minX && p.x <= r.maxX
            && p.z >= r.minZ && p.z <= r.maxZ
    }
    private(set) var spawn: SIMD3<Float> = SIMD3(8, World.groundMeters, 41)
    private(set) var escapeCenter: SIMD3<Float> = SIMD3(94, 4.0, 112)
    /// Offset de construction en voxels, actif seulement dans
    /// `withBuildOffset` : relocalise un bloc builder cohérent
    /// (domaine villa, docks, ateliers, centre) sur la map
    /// littérale sans réécrire ses coordonnées locales. Toujours
    /// multiple de 320 voxels (32 m) en open world, 0 ailleurs
    /// (contrats et maps spéciales inchangés).
    private(set) var buildOffsetX = 0
    private(set) var buildOffsetZ = 0
    /// Offset du domaine villa dans la map courante (mètres) :
    /// (864, 704) en open world littéral, (0, 0) en contrat,
    /// sandbox et maps spéciales. Sert à reconstruire les
    /// battants depuis la grille après delta.
    var estateOffsetMeters: (x: Float, z: Float) = (0, 0)

    /// Construit un bloc à l'offset donné : `fill` et
    /// `setSurfaceRect` écrivent translatés ; les registres
    /// (routes, zones protégées, specs bâtiments/escaliers/
    /// pièces, marqueurs, landmarks, portes) appliquent
    /// l'offset à l'enregistrement, une seule fois. Seules
    /// les entités directes ajoutées pendant le bloc (butins
    /// et véhicules matérialisés immédiatement, caméras,
    /// alarmes, propane) et spawn/fuite sont translatés ici.
    /// Les violations d'architecture ne sont plus filtrées :
    /// une phase ou une emprise fausse doit rester nommée.
    func withBuildOffset(dxMeters: Float, dzMeters: Float,
                         _ work: () -> Void) {
        let dx = Int((dxMeters * 10).rounded())
        let dz = Int((dzMeters * 10).rounded())
        let counts = (loot.count, cameras.count, alarmPanels.count,
                      propaneTanks.count, vehicles.count)
        let oldSpawn = spawn, oldEscape = escapeCenter
        let prevX = buildOffsetX, prevZ = buildOffsetZ
        buildOffsetX = prevX + dx
        buildOffsetZ = prevZ + dz
        work()
        buildOffsetX = prevX
        buildOffsetZ = prevZ
        let d = SIMD3<Float>(dxMeters, 0, dzMeters)
        for i in min(counts.0, loot.count)..<loot.count { loot[i].pos += d }
        for i in min(counts.1, cameras.count)..<cameras.count { cameras[i].pos += d }
        for i in min(counts.2, alarmPanels.count)..<alarmPanels.count { alarmPanels[i].pos += d }
        for i in min(counts.3, propaneTanks.count)..<propaneTanks.count { propaneTanks[i] += d }
        for i in min(counts.4, vehicles.count)..<vehicles.count { vehicles[i].pos += d }
        if spawn != oldSpawn { spawn += d }
        if escapeCenter != oldEscape { escapeCenter += d }
    }
    /// Vrai après le chargement d'une sauvegarde dense ancienne :
    /// le contrôleur relève alors les positions d'objets de
    /// `legacyYOffsetMeters` (ancien sol y=4 -> nouveau y=32).
    private(set) var loadedLegacySave = false
    private(set) var legacyOffsetVoxels = (0, 0, 0)
    static let legacyYOffsetMeters: Float = 2.8

    /// Briques allouées à ré-uploader et index à ré-uploader.
    private(set) var dirtyBrickIndices: Set<Int> = []
    private(set) var dirtyIndexBricks: Set<Int> = []
    private(set) var dirtyIndex = true
    private var compactionCandidates: Set<Int> = []
    /// Focus d'upload : les briques proches du spawn/joueur partent
    /// d'abord, le lointain suit en arrière-plan budgété.
    var uploadFocus: SIMD3<Float> = SIMD3(80, 4, 64)
    /// Temps d'eau partagé houle/flottabilité (secondes).
    var waterTime: Float = 0
    var uploadBudgetBricks = 1024
    /// Suivi des briques modifiées depuis le pristine : delta et
    /// réparation par chunk sans rescanner 1,5 M de briques.
    private(set) var modifiedBrickIndices: Set<Int> = []
    private(set) var lastAppliedDeltaBrickIndices: Set<Int> = []
    private var pristineTrackingEnabled = false
    /// Streaming map énorme : chunks lointains déjà générés
    /// (briques présentes ou évincées) et chunks dont les
    /// entités (butin, véhicules, caméras) existent déjà.
    /// Un chunk déchargé sous pression mémoire repasse non
    /// généré et sera régénéré déterministiquement, entités
    /// jamais dupliquées.
    var generatedStreamChunks: Set<ChunkCoord> = []
    var streamEntityChunks: Set<ChunkCoord> = []
    /// Noms de butins pris lus dans le delta avant génération
    /// des chunks streamés : un butin lointain pris lors d'une
    /// session précédente ne réapparaît pas à la régénération.
    var takenLootNames: Set<String> = []
    /// Plafond snapshots évincés en RAM : au-delà, les chunks
    /// streamés régénérables sont déchargés (delta disque si
    /// modifiés), jamais de croissance sans borne en traversée.
    static let maxEvictedSnapshotBytes = 12 * 1024 * 1024
    private(set) var dirtyRecipes = true
    /// Compatibilité de lecture : union des zones sales, nil si propre.
    var dirtyBox: (min: (Int, Int, Int), max: (Int, Int, Int))? {
        dirtyBrickIndices.isEmpty && !dirtyIndex ? nil
            : (min: (0, 0, 0),
               max: (World.width - 1, World.height - 1, World.depth - 1))
    }

    private var fireTimers: [Int: Float] = [:]
    private var fireAccumulator: Float = 0
    private static let maxBurning = 4000
    private var disturbanceSeeds: [Int] = []
    private static let maxDisturbanceSeeds = 160_000
    private static let collapseVisitBudget = 700_000
    private var rngState: UInt32 = 0x2545F491

    var burningCount: Int { fireTimers.count }
    var maxAllocatedSlot: Int {
        // Slots creux après compaction/éviction : la capacité
        // atlas doit couvrir le slot maximal, pas seulement le
        // nombre de briques résidentes. Scan borné aux allouées.
        var m = -1
        for bi in allocatedBrickSet {
            m = max(m, Int(brickSlotCode(bi)) - 1)
        }
        return m
    }
    var hasPendingGPUUpload: Bool {
        dirtyIndex || dirtyRecipes || !dirtyBrickIndices.isEmpty
            || !dirtyIndexBricks.isEmpty
    }
    var pendingUploadBrickCount: Int { dirtyBrickIndices.count }
    func brickCenterMeters(_ bi: Int) -> SIMD3<Float> {
        let c = brickCoords(bi)
        return SIMD3(Float(c.0) * 1.6 + 0.8,
                     Float(c.1) * 1.6 + 0.8,
                     Float(c.2) * 1.6 + 0.8)
    }
    /// Vrai s'il reste une brique allouée sale dans le rayon :
    /// le spawn attend seulement cette zone proche, pas la ville.
    func hasPendingNearUpload(radius: Float = 56) -> Bool {
        if dirtyRecipes { return true }
        let r2 = radius * radius
        for bi in dirtyBrickIndices
        where brickState(bi) == .allocated {
            let c = brickCenterMeters(bi)
            let dx = c.x - uploadFocus.x
            let dz = c.z - uploadFocus.z
            if dx * dx + dz * dz <= r2 { return true }
        }
        return false
    }
    func beginPristineTracking(seed: Set<Int> = []) {
        modifiedBrickIndices = seed
        pristineTrackingEnabled = true
    }
    func endPristineTracking() {
        pristineTrackingEnabled = false
        modifiedBrickIndices = []
        lastAppliedDeltaBrickIndices = []
    }
    /// Macro-chunk 32 m = 20 briques en x/z, toute la hauteur.
    struct ChunkCoord: Hashable {
        var x: Int
        var z: Int
    }
    static let chunkBrickSpan = 20
    func chunkCoord(ofBrick bi: Int) -> ChunkCoord {
        let c = brickCoords(bi)
        return ChunkCoord(x: c.0 / World.chunkBrickSpan,
                          z: c.2 / World.chunkBrickSpan)
    }
    func modifiedChunks() -> [ChunkCoord: Int] {
        var out: [ChunkCoord: Int] = [:]
        for bi in modifiedBrickIndices {
            out[chunkCoord(ofBrick: bi), default: 0] += 1
        }
        return out
    }
    /// Inventaire vérifié par hash : les candidats trackés
    /// redevenus pristine (éviction, compaction) sont élagués,
    /// seuls les vrais dégâts comptent pour le prix.
    func verifiedModifiedChunks(
        pristineHashes: [UInt16]) -> [ChunkCoord: Int] {
        guard pristineHashes.count == World.brickCount else {
            return modifiedChunks()
        }
        modifiedBrickIndices = modifiedBrickIndices.filter {
            brickHash16($0) != pristineHashes[$0]
        }
        return modifiedChunks()
    }
    /// Toutes les briques d'un macro-chunk 32 m, hauteur entière.
    func chunkBrickIndices(_ chunk: ChunkCoord) -> [Int] {
        var out: [Int] = []
        out.reserveCapacity(World.chunkBrickSpan
            * World.chunkBrickSpan * World.brickHeight)
        for by in 0..<World.brickHeight {
            for bz in (chunk.z * World.chunkBrickSpan)..<min(
                World.brickDepth,
                (chunk.z + 1) * World.chunkBrickSpan) {
                for bx in (chunk.x * World.chunkBrickSpan)..<min(
                    World.brickWidth,
                    (chunk.x + 1) * World.chunkBrickSpan) {
                    out.append(brickIndex(bx: bx, by: by, bz: bz))
                }
            }
        }
        return out
    }
    /// Génération pristine d'un chunk streamé : les écritures
    /// du builder ne sont pas des dégâts joueur.
    func withPristineTrackingSuspended(_ work: () -> Void) {
        let was = pristineTrackingEnabled
        pristineTrackingEnabled = false
        work()
        pristineTrackingEnabled = was
    }
    func clearModifiedBricks(in chunk: ChunkCoord) {
        for bi in chunkBrickIndices(chunk) {
            modifiedBrickIndices.remove(bi)
        }
    }
    func markModifiedBricks(in chunk: ChunkCoord) {
        for bi in chunkBrickIndices(chunk)
        where brickState(bi) != .empty {
            modifiedBrickIndices.insert(bi)
        }
    }
    /// Décharge un chunk streamé régénérable : snapshots
    /// évincés et briques allouées libérés, sol sentinelle
    /// conservé (routes/côte posées au chargement). Le delta
    /// disque du chunk, s'il existe, sera réappliqué à la
    /// régénération. Retourne les octets libérés.
    @discardableResult
    func dropStreamChunk(_ chunk: ChunkCoord) -> Int {
        var freed = 0
        for bi in chunkBrickIndices(chunk) {
            if let snap = evictedBricks[bi] {
                freed += snap.count
                evictedBricks.removeValue(forKey: bi)
                if evictedCacheBrick == bi { evictedCacheBrick = -1 }
                brickCodes[bi] = 0
                markBrickDirty(bi)
            } else if brickState(bi) == .allocated {
                // Brique de bâtiment au-dessus du sol seulement :
                // la couche sol (by=2) reste en place.
                let c = brickCoords(bi)
                if c.1 > 2 {
                    freeAllocatedBrick(bi)
                    brickCodes[bi] = 0
                    freed += World.brickVoxelCount
                    markBrickDirty(bi)
                }
            }
        }
        generatedStreamChunks.remove(chunk)
        cachedBrick = -1
        return freed
    }
    /// Delta CSD2 limité à un chunk : persistance par chunk
    /// dans le stockage utilisateur, réappliqué après
    /// régénération pristine du chunk.
    func encodeChunkDelta(chunk: ChunkCoord,
                          pristineHashes: [UInt16]) -> Data? {
        guard pristineHashes.count == World.brickCount else {
            return nil
        }
        var changed: [Int] = []
        for bi in chunkBrickIndices(chunk)
        where brickHash16(bi) != pristineHashes[bi] {
            changed.append(bi)
        }
        guard !changed.isEmpty else { return nil }
        var bytes: [UInt8] = [0x43, 0x53, 0x44, 0x32]
        appendUInt16LE(&bytes, UInt16(World.width))
        appendUInt16LE(&bytes, UInt16(World.height))
        appendUInt16LE(&bytes, UInt16(World.depth))
        appendUInt32LE(&bytes, UInt32(changed.count))
        for bi in changed {
            appendUInt32LE(&bytes, UInt32(bi))
            if brickState(bi) == .empty {
                bytes.append(0)
            } else if brickState(bi) == .sentinel {
                bytes.append(1)
                let rid = Int(brickRecipeCode(bi)) - 1
                let r = rid >= 0 && rid < recipes.count
                    ? recipes[rid] : BrickRecipe.uniform(Mat.air)
                bytes.append(contentsOf: [r.kind, r.fillMat,
                    r.surfaceMat, r.overlayMat,
                    UInt8(bitPattern: r.topLocal),
                    r.rectX0, r.rectX1, r.rectZ0, r.rectZ1])
                if r.kind == 2 {
                    for ly in 0..<16 {
                        bytes.append(ly < r.layerMats.count
                                     ? r.layerMats[ly] : Mat.air)
                    }
                }
            } else {
                bytes.append(2)
                let data = allocatedBrickData(bi)
                    ?? [UInt8](repeating: Mat.air,
                               count: World.brickVoxelCount)
                var i = 0
                while i < data.count {
                    let value = data[i] == Mat.fire
                        ? Mat.air : data[i]
                    var run = 1
                    while i + run < data.count
                        && (data[i + run] == Mat.fire
                            ? Mat.air : data[i + run]) == value {
                        run += 1
                    }
                    bytes.append(value)
                    appendUInt16LE(&bytes, UInt16(run))
                    i += run
                }
            }
        }
        // Aucun butin/véhicule dans le delta chunk : le delta
        // global reste la source pour les entités.
        appendUInt16LE(&bytes, 0)
        return Data(bytes)
    }
    func chunksIntersecting(rect: MapRect) -> Set<ChunkCoord> {
        var out: Set<ChunkCoord> = []
        let cx0 = max(0, Int(rect.minX / 32))
        let cx1 = min(World.brickWidth / World.chunkBrickSpan - 1,
                      Int(max(rect.minX, rect.maxX - 0.01) / 32))
        let cz0 = max(0, Int(rect.minZ / 32))
        let cz1 = min(World.brickDepth / World.chunkBrickSpan - 1,
                      Int(max(rect.minZ, rect.maxZ - 0.01) / 32))
        guard cx1 >= cx0, cz1 >= cz0 else { return out }
        for cz in cz0...cz1 {
            for cx in cx0...cx1 {
                out.insert(ChunkCoord(x: cx, z: cz))
            }
        }
        return out
    }
    var emptyBrickCount: Int {
        World.brickCount - allocatedBrickCount - sentinelBrickCount
    }
    /// Mémoire monde estimée : briques CPU allouées + index/recettes
    /// + atlas GPU à la capacité courante du renderer.
    func worldMemoryBytes(atlasCapacityBricks: Int) -> Int {
        allocatedBrickCount * World.brickVoxelCount
            + atlasCapacityBricks * World.brickVoxelCount
            + World.brickCount * 2 + recipes.count * 16
            + evictedSnapshotBytes
    }

    /// Table de layout littérale (image 1280×1024 ×1,5 =
    /// 1920×1536 m, origine nord-ouest, z sud). Offsets des
    /// blocs builders historiques, tous multiples de 32 m :
    /// villa île centre baie, docks sud-ouest, ateliers/casse
    /// sud, centre-ville est. Hangar nord-ouest et Cap du
    /// Phare nord sont paramétrés par origine dans leurs
    /// builders. Source unique pour objectifs, zones, portes
    /// propriétés, mini-map et migration des dégâts.
    enum LiteralLayout {
        static let villaOffset: (x: Float, z: Float) = (864, 704)
        static let docksOffset: (x: Float, z: Float) = (128, 1168)
        static let ateliersOffset: (x: Float, z: Float) = (704, 1216)
        static let centreOffset: (x: Float, z: Float) = (1472, 512)
        static let hangarOrigin: (x: Float, z: Float) = (96, 96)
        static let capPhareOrigin: (x: Float, z: Float) = (1248, 128)
        static let capLointainOrigin: (x: Float, z: Float) = (1728, 160)
        static let circuitRect = MapRect(minX: 1408, maxX: 1856,
                                         minZ: 1120, maxZ: 1472)
        static let bayRect = MapRect(minX: 608, maxX: 1312,
                                     minZ: 416, maxZ: 1120)
        static let islandRect = MapRect(minX: 832, maxX: 1088,
                                        minZ: 672, maxZ: 864)
    }

    init() {
        buildVilla(variant: 0)
    }

    // MARK: - Index de briques

    func brickIndex(bx: Int, by: Int, bz: Int) -> Int {
        (by * World.brickDepth + bz) * World.brickWidth + bx
    }
    func brickCoords(_ bi: Int) -> (Int, Int, Int) {
        let bx = bi % World.brickWidth
        let tmp = bi / World.brickWidth
        return (bx, tmp / World.brickDepth, tmp % World.brickDepth)
    }
    private func index(_ x: Int, _ y: Int, _ z: Int) -> Int {
        (y * World.depth + z) * World.width + x
    }
    private func coords(ofIndex i: Int) -> (Int, Int, Int) {
        let x = i % World.width
        let tmp = i / World.width
        return (x, tmp / World.depth, tmp % World.depth)
    }
    private func inBounds(_ x: Int, _ y: Int, _ z: Int) -> Bool {
        x >= 0 && x < World.width && y >= 0 && y < World.height
            && z >= 0 && z < World.depth
    }

    private func recipeID(_ recipe: BrickRecipe) -> Int {
        if let id = recipeLookup[recipe] { return id }
        let id = recipes.count
        recipes.append(recipe)
        recipeLookup[recipe] = id
        dirtyRecipes = true
        return id
    }

    func recipeMaterial(_ recipe: BrickRecipe,
                        lx: Int, ly: Int, lz: Int) -> UInt8 {
        if recipe.kind == 0 { return recipe.fillMat }
        if recipe.kind == 2 {
            return ly >= 0 && ly < 16 && ly < recipe.layerMats.count
                ? recipe.layerMats[ly] : Mat.air
        }
        let top = Int(recipe.topLocal)
        if ly > top { return Mat.air }
        if ly < top { return recipe.fillMat }
        if recipe.overlayMat != Mat.air
            && lx >= Int(recipe.rectX0) && lx <= Int(recipe.rectX1)
            && lz >= Int(recipe.rectZ0) && lz <= Int(recipe.rectZ1) {
            return recipe.overlayMat == 255 ? Mat.air : recipe.overlayMat
        }
        return recipe.surfaceMat
    }

    func voxel(_ x: Int, _ y: Int, _ z: Int) -> UInt8 {
        if y < 0 { return Mat.stone }
        if !inBounds(x, y, z) { return Mat.air }
        let bi = brickIndex(bx: x >> 4, by: y >> 4, bz: z >> 4)
        switch brickState(bi) {
        case .empty:
            return Mat.air
        case .evicted:
            // Hors anneau ne veut pas dire absent : la matière
            // évincée reste lisible (raycast, validations,
            // physique) via son snapshot, restaurée en brique
            // allouée seulement à la première écriture.
            if evictedCacheBrick != bi {
                guard let snap = evictedBricks[bi] else {
                    return Mat.air
                }
                evictedCacheData = World.decodeBrickRLE(snap)
                evictedCacheBrick = bi
            }
            return evictedCacheData[
                ((y & 15) * 16 + (z & 15)) * 16 + (x & 15)]
        case .sentinel:
            let rid = Int(brickRecipeCode(bi)) - 1
            guard rid >= 0 && rid < recipes.count else { return Mat.air }
            return recipeMaterial(recipes[rid], lx: x & 15,
                                  ly: y & 15, lz: z & 15)
        case .allocated:
            let slot = Int(brickSlotCode(bi)) - 1
            guard slot >= 0, let data = allocatedData[slot] else {
                return Mat.air
            }
            return data[((y & 15) * 16 + (z & 15)) * 16 + (x & 15)]
        }
    }

    func voxelAtIndex(_ i: Int) -> UInt8 {
        let c = coords(ofIndex: i)
        return voxel(c.0, c.1, c.2)
    }

    /// Coordonnées voxel d'un point en mètres (plancher, cohérent
    /// avec les coordonnées négatives hors domaine).
    func voxelCoord(_ p: SIMD3<Float>) -> (Int, Int, Int) {
        (Int(floor(p.x / World.voxelSize)),
         Int(floor(p.y / World.voxelSize)),
         Int(floor(p.z / World.voxelSize)))
    }

    /// Matériau au point en mètres, via le stockage creux
    /// (brique vide = air, sentinelle = recette, allouée = atlas).
    func materialAt(_ p: SIMD3<Float>) -> UInt8 {
        let c = voxelCoord(p)
        return voxel(c.0, c.1, c.2)
    }

    /// Vrai si le point en mètres est dans un voxel solide.
    func isSolidAt(_ p: SIMD3<Float>) -> Bool {
        Mat.isSolid(materialAt(p))
    }

    /// Accès voxel par coordonnées, lecture creuse et écriture
    /// via setVoxel (matérialisation sentinelle incluse).
    subscript(x: Int, y: Int, z: Int) -> UInt8 {
        get { voxel(x, y, z) }
        set { setVoxel(x, y, z, newValue) }
    }

    /// Contenu complet d'une brique allouée (upload atlas).
    func allocatedBrickData(_ bi: Int) -> [UInt8]? {
        if brickState(bi) == .evicted {
            return evictedBricks[bi].map { World.decodeBrickRLE($0) }
        }
        guard brickState(bi) == .allocated else {
            return nil
        }
        let slot = Int(brickSlotCode(bi)) - 1
        return slot >= 0 ? allocatedData[slot] : nil
    }

    static func encodeBrickRLE(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var i = 0
        while i < data.count {
            let value = data[i]
            var run = 1
            while i + run < data.count && data[i + run] == value
                    && run < 65535 { run += 1 }
            out.append(value)
            out.append(UInt8(run & 0xFF))
            out.append(UInt8((run >> 8) & 0xFF))
            i += run
        }
        return out
    }

    static func decodeBrickRLE(_ bytes: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: Mat.air,
                           count: World.brickVoxelCount)
        var pos = 0
        var filled = 0
        while pos + 2 < bytes.count
                && filled < World.brickVoxelCount {
            let value = bytes[pos]
            let run = Int(bytes[pos + 1])
                | (Int(bytes[pos + 2]) << 8)
            pos += 3
            for _ in 0..<min(run, World.brickVoxelCount - filled) {
                out[filled] = value
                filled += 1
            }
        }
        return out
    }

    /// Résidence chunks : restaure les briques évincées entrées
    /// dans l'anneau 5x5, évince les allouées sorties de l'anneau
    /// (snapshot RLE, slot atlas libéré). Budgets par appel pour
    /// ne jamais bloquer une frame ; rappelé à chaque glissement
    /// et périodiquement jusqu'à convergence.
    @discardableResult
    func updateChunkResidency(
        ring: (minX: Float, maxX: Float, minZ: Float, maxZ: Float),
        restoreBudget: Int = 384, evictBudget: Int = 768)
        -> (restored: Int, evicted: Int) {
        func inRing(_ bi: Int) -> Bool {
            let c = brickCoords(bi)
            let x = Float(c.0 * World.brickSize) * World.voxelSize
            let z = Float(c.2 * World.brickSize) * World.voxelSize
            return x + 1.6 > ring.minX && x < ring.maxX
                && z + 1.6 > ring.minZ && z < ring.maxZ
        }
        // Restauration prioritaire près du centre de l'anneau :
        // les bâtiments regardés reviennent avant les bords.
        let centerX = (ring.minX + ring.maxX) / 2
        let centerZ = (ring.minZ + ring.maxZ) / 2
        func brickDistance2(_ bi: Int) -> Float {
            let c = brickCoords(bi)
            let dx = Float(c.0) * 1.6 + 0.8 - centerX
            let dz = Float(c.2) * 1.6 + 0.8 - centerZ
            return dx * dx + dz * dz
        }
        var restored = 0
        for bi in evictedBricks.keys.filter({ inRing($0) })
            .sorted(by: { brickDistance2($0) < brickDistance2($1) }) {
            if restored >= restoreBudget { break }
            if materializeBrick(bi) != nil { restored += 1 }
        }
        var evicted = 0
        if evictBudget > 0 {
            for bi in allocatedBrickSet
                .sorted(by: { brickDistance2($0) > brickDistance2($1) }) {
                if evicted >= evictBudget { break }
                guard brickState(bi) == .allocated,
                      !inRing(bi),
                      let data = allocatedBrickData(bi) else {
                    continue
                }
                evictedBricks[bi] = World.encodeBrickRLE(data)
                if evictedCacheBrick == bi { evictedCacheBrick = -1 }
                freeAllocatedBrick(bi)
                brickCodes[bi] = World.evictedBrickCode
                cachedBrick = -1
                markBrickDirty(bi)
                evicted += 1
            }
        }
        return (restored, evicted)
    }

    /// Évince par lot les briques allouées les plus loin d'une
    /// brique focale (snapshot RLE, slot libéré). Utilisé par
    /// la génération au plafond : le quartier en construction
    /// reste résident, les quartiers finis partent en snapshot
    /// au lieu d'être tronqués par les refus.
    @discardableResult
    func evictFarthestBricks(count: Int, from focus: Int) -> Int {
        let fc = brickCoords(focus)
        func distance2(_ bi: Int) -> Int {
            let c = brickCoords(bi)
            let dx = c.0 - fc.0
            let dz = c.2 - fc.2
            return dx * dx + dz * dz
        }
        var evicted = 0
        for bi in allocatedBrickSet
            .sorted(by: { distance2($0) > distance2($1) }) {
            if evicted >= count { break }
            guard bi != focus,
                  brickState(bi) == .allocated,
                  let data = allocatedBrickData(bi) else {
                continue
            }
            evictedBricks[bi] = World.encodeBrickRLE(data)
            if evictedCacheBrick == bi { evictedCacheBrick = -1 }
            freeAllocatedBrick(bi)
            brickCodes[bi] = World.evictedBrickCode
            cachedBrick = -1
            markBrickDirty(bi)
            evicted += 1
        }
        return evicted
    }
    func allocatedSlot(_ bi: Int) -> Int? {
        guard brickState(bi) == .allocated else {
            return nil
        }
        let slot = Int(brickSlotCode(bi)) - 1
        return slot >= 0 ? slot : nil
    }
    /// Code d'index GPU : 0 vide, 1...6000 slot+1,
    /// 8192+recette pour une sentinelle.
    func gpuIndexCode(_ bi: Int) -> UInt16 {
        switch brickState(bi) {
        case .empty, .evicted: return 0
        case .allocated: return brickCodes[bi]
        case .sentinel:
            return brickCodes[bi]
        }
    }

    private func markBrickDirty(_ bi: Int) {
        if pristineTrackingEnabled {
            modifiedBrickIndices.insert(bi)
        }
        // File atlas = allouées seulement : une sentinelle n'a
        // que son code d'index à publier. Sans ça, les 384 000
        // sentinelles du sol bloquaient le spawn ~375 frames.
        if brickState(bi) == .allocated {
            dirtyBrickIndices.insert(bi)
        }
        dirtyIndexBricks.insert(bi)
        if brickState(bi) == .allocated {
            compactionCandidates.insert(bi)
        }
    }
    func clearDirty() {
        dirtyBrickIndices.removeAll()
        dirtyIndexBricks.removeAll()
        dirtyIndex = false
        dirtyRecipes = false
    }
    /// Upload budgété : retire seulement les briques/index déjà
    /// envoyés, le reste part aux frames suivantes.
    func clearDirty(bricks: Set<Int>, indexBricks: Set<Int>,
                    fullIndex: Bool, recipesDone: Bool) {
        dirtyBrickIndices.subtract(bricks)
        dirtyIndexBricks.subtract(indexBricks)
        if fullIndex { dirtyIndex = false }
        if recipesDone { dirtyRecipes = false }
    }
    func markRecipesDirty() { dirtyRecipes = true }
    /// Croissance atlas avec copie GPU : seuls les slots au-delà
    /// de l'ancienne capacité doivent être ré-uploadés.
    func markDirtySlots(fromSlot: Int) {
        for bi in allocatedBrickSet {
            if let slot = allocatedSlot(bi), slot >= fromSlot {
                dirtyBrickIndices.insert(bi)
                dirtyIndexBricks.insert(bi)
            }
        }
        dirtyIndex = true
    }
    func markAllDirty() {
        dirtyIndex = true
        dirtyRecipes = true
        dirtyBrickIndices.formUnion(allocatedBrickSet)
        // Aussi en file index : les briques lointaines masquées
        // à la publication complète doivent être republiées
        // quand leur atlas partira en arrière-plan.
        dirtyIndexBricks.formUnion(allocatedBrickSet)
    }

    private func freeAllocatedBrick(_ bi: Int) {
        let slot = Int(brickSlotCode(bi)) - 1
        if slot >= 0 {
            allocatedData[slot] = nil
            allocatedNonAir[slot] = 0
            freeSlots.append(slot)
            allocatedBrickCount -= 1
        }
        allocatedBrickSet.remove(bi)
    }

    func clearBrick(_ bi: Int) {
        switch brickState(bi) {
        case .allocated: freeAllocatedBrick(bi)
        case .sentinel: sentinelBrickCount -= 1
        case .empty, .evicted: break
        }
        evictedBricks.removeValue(forKey: bi)
                if evictedCacheBrick == bi { evictedCacheBrick = -1 }
        brickCodes[bi] = 0
        cachedBrick = -1
        markBrickDirty(bi)
    }

    func setSentinelBrick(_ bi: Int, recipe: BrickRecipe) {
        if recipe.kind == 0 && recipe.fillMat == Mat.air {
            clearBrick(bi)
            return
        }
        switch brickState(bi) {
        case .allocated: freeAllocatedBrick(bi)
        case .sentinel: sentinelBrickCount -= 1
        case .empty, .evicted: break
        }
        evictedBricks.removeValue(forKey: bi)
                if evictedCacheBrick == bi { evictedCacheBrick = -1 }
        brickCodes[bi] = World.sentinelBrickCodeBase
            + UInt16(recipeID(recipe))
        sentinelBrickCount += 1
        cachedBrick = -1
        markBrickDirty(bi)
    }

    /// Matérialise une brique (vide ou sentinelle) en brique allouée
    /// dont le contenu est régénéré depuis la recette. Nil si le
    /// plafond dur est atteint : l'appelant refuse proprement.
    @discardableResult
    func materializeBrick(_ bi: Int, lowPriority: Bool = false) -> Int? {
        if brickState(bi) == .allocated {
            return Int(brickSlotCode(bi)) - 1
        }
        // Priorité destruction : dépôts/pose bloqués dès 5800,
        // la casse garde les 200 derniers slots. Compaction
        // opportuniste avant tout refus.
        if allocatedBrickCount >= 5800
            && compactionCandidates.count >= 64 {
            // Borné : jamais un scan complet dans une frame de
            // destruction au plafond.
            _ = compactAllocatedBricks(maxScan: 128)
        }
        if lowPriority && allocatedBrickCount >= 5800 {
            brickCapRefusals += 1
            return nil
        }
        if freeSlots.isEmpty && generationActive {
            // Génération au plafond : la ville entière ne tient
            // pas résidente (villa + quartiers > 6000 briques),
            // mais elle ne doit jamais être tronquée. Les
            // briques les plus loin du chantier courant partent
            // en snapshot RLE par lots ; voxel() les lit à
            // travers, l'anneau les restaure à l'approche.
            _ = compactAllocatedBricks(maxScan: 512)
            if freeSlots.isEmpty {
                evictFarthestBricks(count: 256, from: bi)
            }
        }
        guard let slot = freeSlots.popLast() else {
            brickCapRefusals += 1
            return nil
        }
        var data = [UInt8](repeating: Mat.air,
                           count: World.brickVoxelCount)
        var nonAir = 0
        if brickState(bi) == .evicted,
           let snapshot = evictedBricks.removeValue(forKey: bi) {
            if evictedCacheBrick == bi { evictedCacheBrick = -1 }
            data = World.decodeBrickRLE(snapshot)
            nonAir = data.reduce(0) { $0 + ($1 == Mat.air ? 0 : 1) }
        } else if brickState(bi) == .sentinel {
            let rid = Int(brickRecipeCode(bi)) - 1
            if rid >= 0 && rid < recipes.count {
                let recipe = recipes[rid]
                for ly in 0..<16 {
                    for lz in 0..<16 {
                        for lx in 0..<16 {
                            let m = recipeMaterial(recipe, lx: lx,
                                                   ly: ly, lz: lz)
                            data[(ly * 16 + lz) * 16 + lx] = m
                            if m != Mat.air { nonAir += 1 }
                        }
                    }
                }
            }
            sentinelBrickCount -= 1
        }
        allocatedData[slot] = data
        allocatedNonAir[slot] = UInt16(nonAir)
        brickCodes[bi] = UInt16(slot + 1)
        allocatedBrickCount += 1
        allocatedBrickSet.insert(bi)
        cachedBrick = bi
        cachedSlot = slot
        markBrickDirty(bi)
        return slot
    }

    /// Écriture voxel unique. Retourne false si le plafond de
    /// briques empêche la matérialisation nécessaire.
    @discardableResult
    private func writeVoxel(_ x: Int, _ y: Int, _ z: Int,
                            _ m: UInt8, lowPriority: Bool = false) -> Bool {
        let bi = brickIndex(bx: x >> 4, by: y >> 4, bz: z >> 4)
        if brickState(bi) == .evicted {
            // Écrire dans une brique évincée la restaure d'abord :
            // voxel() y lit de l'air, l'ancien contenu compte.
            guard materializeBrick(bi, lowPriority: lowPriority)
                != nil else { return false }
        }
        let old = voxel(x, y, z)
        if old == m { return true }
        guard let slot = materializeBrick(bi, lowPriority: lowPriority),
              allocatedData[slot] != nil else { return false }
        let li = ((y & 15) * 16 + (z & 15)) * 16 + (x & 15)
        // Mutation en place : pas de copie CoW de 4 Kio par voxel.
        allocatedData[slot]?[li] = m
        if old == Mat.air && m != Mat.air {
            allocatedNonAir[slot] += 1
        } else if old != Mat.air && m == Mat.air {
            allocatedNonAir[slot] -= 1
        }
        if allocatedNonAir[slot] == 0 {
            clearBrick(bi)
        } else {
            markBrickDirty(bi)
        }
        return true
    }

    func setVoxel(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        if !inBounds(x, y, z) { return }
        let i = index(x, y, z)
        let old = voxel(x, y, z)
        if old == Mat.fire && m != Mat.fire {
            fireTimers.removeValue(forKey: i)
        }
        guard writeVoxel(x, y, z, m) else { return }
        if Mat.isSolid(old) && !Mat.isSolid(m) {
            noteRemovedVoxel(x, y, z)
        }
        if m == Mat.fire && old != Mat.fire && fireTimers[i] == nil {
            fireTimers[i] = Float.random(in: 2.5...5.0)
        }
    }

    func setVoxelForDoor(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        if !inBounds(x, y, z) { return }
        let i = index(x, y, z)
        if voxel(x, y, z) == Mat.fire && m != Mat.fire {
            fireTimers.removeValue(forKey: i)
        }
        _ = writeVoxel(x, y, z, m)
    }

    func putRaw(_ x: Int, _ y: Int, _ z: Int, _ m: UInt8) {
        fill(x, x, y, y, z, z, m)
    }
    func buildVoxel(_ x: Int, _ y: Int, _ z: Int) -> UInt8 {
        voxel(x, y, z)
    }

    /// Compaction Phase 0 : toute brique allouée dont chaque
    /// couche horizontale est uniforme redevient une recette
    /// sentinelle en couches (kind 2), ou uniforme/strates si le
    /// motif est plus simple. Libère le slot sans changer un
    /// voxel. Retourne le nombre de briques libérées.
    @discardableResult
    func compactAllocatedBricks(maxScan: Int = Int.max) -> Int {
        var freed = 0
        var scanned = 0
        // Set vide = aucun candidat, sauf appel explicite complet
        // (build/chargement) : jamais de rescan du monde entier
        // à chaque voxel refusé au plafond.
        if compactionCandidates.isEmpty && maxScan != Int.max {
            return 0
        }
        let candidates = compactionCandidates.isEmpty
            ? Array(allocatedBrickSet) : Array(compactionCandidates)
        for bi in candidates {
            if scanned >= maxScan { break }
            guard brickState(bi) == .allocated,
                  let slot = allocatedSlot(bi),
                  let data = allocatedData[slot] else {
                compactionCandidates.remove(bi)
                continue
            }
            scanned += 1
            var layers: [UInt8] = []
            layers.reserveCapacity(16)
            var uniformLayers = true
            for ly in 0..<16 {
                let first = data[ly * 256]
                var same = true
                for i in 1..<256 where data[ly * 256 + i] != first {
                    same = false
                    break
                }
                if !same { uniformLayers = false; break }
                layers.append(first)
            }
            compactionCandidates.remove(bi)
            guard uniformLayers else { continue }
            if layers.allSatisfy({ $0 == Mat.air }) {
                clearBrick(bi)
            } else if layers.allSatisfy({ $0 == layers[0] }) {
                setSentinelBrick(bi, recipe: .uniform(layers[0]))
            } else {
                setSentinelBrick(bi, recipe: .layers(layers))
            }
            freed += 1
        }
        return freed
    }

    /// Réinitialise tout le stockage creux (nouvelle map).
    func resetSparseWorld() {
        brickCodes = [UInt16](repeating: 0,
                              count: World.brickCount)
        recipes = []
        recipeLookup = [:]
        allocatedData = Array(repeating: nil,
                              count: World.maxAllocatedBricks)
        allocatedNonAir = [UInt16](repeating: 0,
                                   count: World.maxAllocatedBricks)
        freeSlots = Array((0..<World.maxAllocatedBricks).reversed())
        allocatedBrickCount = 0
        sentinelBrickCount = 0
        brickCapRefusals = 0
        evictedBricks = [:]
        evictedCacheBrick = -1
        allocatedBrickSet = []
        cachedBrick = -1
        cachedSlot = -1
        dirtyBrickIndices = []
        dirtyIndexBricks = []
        compactionCandidates = []
        dirtyIndex = true
        dirtyRecipes = true
        modifiedBrickIndices = []
        lastAppliedDeltaBrickIndices = []
        pristineTrackingEnabled = false
        loadedLegacySave = false
        campaignMarkers = [:]
        campaignLandmarks = []
        simulationRect = nil
        roadRects = []
        protectedRects = []
        buildingSpecs = []
        stairSpecs = []
        roomSpecs = []
        architectureViolations = []
        // Une génération parente (open world) survit au reset
        // du builder villa imbriqué : files et journal intacts.
        if generationDepth == 0 {
            generationPhase = .walls
            generationPhaseLog = []
            generationName = ""
            pendingStairSpecs = []
            pendingStairWork = []
            pendingVehicleWork = []
            pendingLoot = []
        } else {
            generationBaseBuildings = 0
            generationBaseVehicles = 0
            generationBaseLoot = 0
            generationBaseStairs = 0
            generationStack = generationStack.map {
                ($0.name, $0.phase, 0, 0, 0, 0)
            }
        }
        generatedStreamChunks = []
        streamEntityChunks = []
        takenLootNames = []
        if generationDepth > 0 {
            // Builder imbriqué dans une génération parente
            // (villa dans l'open world, offset île 864/704) :
            // le reset ne doit JAMAIS effacer l'offset actif,
            // sinon tous les voxels du domaine sont écrits à
            // l'origine pendant que spawn/marqueurs/portes
            // restent sur l'île — villa invisible, masse et
            // explosif sans cible au raycast.
            estateOffsetMeters = (Float(buildOffsetX) / 10,
                                  Float(buildOffsetZ) / 10)
        } else {
            buildOffsetX = 0
            buildOffsetZ = 0
            estateOffsetMeters = (0, 0)
        }
    }

    /// Déchargement complet avant chargement d'une autre map
    /// campagne : briques, objets, feu et graines libérés, le
    /// renderer rétrécit son atlas à la frame suivante. Le hub et
    /// la mission ne coexistent jamais en RAM.
    func unloadAll() {
        loot = []; cameras = []; alarmPanels = []; doors = []
        propaneTanks = []; vehicles = []
        fireTimers.removeAll(); fireAccumulator = 0
        disturbanceSeeds.removeAll()
        // Pas de sol sentinelle intermédiaire : le builder
        // suivant réinitialise et installe le sien. Évite un
        // upload complet jeté à chaque téléportation.
        resetSparseWorld()
    }

    /// Pause feu/effondrement hors fenêtre active open world :
    /// les timers hors rectangle sont gelés (retirés sans brûler),
    /// les graines d'effondrement hors fenêtre sont abandonnées.
    /// À l'intérieur, rien ne change.
    func suspendSimulationOutsideWindow() {
        guard let r = simulationRect else { return }
        fireTimers = fireTimers.filter { entry in
            let c = coords(ofIndex: entry.key)
            let mx = Float(c.0) * World.voxelSize
            let mz = Float(c.2) * World.voxelSize
            return mx >= r.minX && mx <= r.maxX
                && mz >= r.minZ && mz <= r.maxZ
        }
        disturbanceSeeds = disturbanceSeeds.filter { i in
            let c = coords(ofIndex: i)
            let mx = Float(c.0) * World.voxelSize
            let mz = Float(c.2) * World.voxelSize
            return mx >= r.minX && mx <= r.maxX
                && mz >= r.minZ && mz <= r.maxZ
        }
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
        // Bornes fondées sur les dimensions réelles de la map
        // littérale (19200 x 192 x 15360 voxels) : l'ancien
        // clamp à 10000 ramenait l'origine du rayon à x=1000 m
        // dans tout l'est de la map — masse et explosif sans
        // impact au centre-ville, au cap lointain et au circuit.
        var vx = Int(clampf(o.x, -64,
                            Float(World.width + 64)).rounded(.down))
        var vy = Int(clampf(o.y, -64,
                            Float(World.height + 64)).rounded(.down))
        var vz = Int(clampf(o.z, -64,
                            Float(World.depth + 64)).rounded(.down))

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
        -> (destroyed: Int, particles: [Particle],
            chunks: [RubbleChunk], bodies: [VoxelBody]) {
        if !radius.isFinite || radius <= 0 {
            return (destroyed: 0, particles: [], chunks: [],
                    bodies: [])
        }
        // Open world : hors fenêtre active 3×3, l'explosion est
        // visuelle seulement, aucune brique de l'anneau ne bouge.
        if simulationRect != nil
            && !inSimulationWindow(centerVoxel * World.voxelSize) {
            return (destroyed: 0, particles: [], chunks: [],
                    bodies: [])
        }
        let radius = min(radius, 400)
        let centerVoxel = SIMD3(clampf(centerVoxel.x, -100, Float(World.width + 100)),
                                clampf(centerVoxel.y, -100, Float(World.height + 100)),
                                clampf(centerVoxel.z, -100, Float(World.depth + 100)))
        let reach = radius + (igniteRim ? 2.0 : 0.0)
        let x0 = max(0, Int((centerVoxel.x - reach - 1).rounded(.down)))
        let x1 = min(World.width - 1, Int((centerVoxel.x + reach + 1).rounded(.up)))
        let y0 = max(2, Int((centerVoxel.y - reach - 1).rounded(.down)))
        let y1 = min(World.height - 1, Int((centerVoxel.y + reach + 1).rounded(.up)))
        let z0 = max(0, Int((centerVoxel.z - reach - 1).rounded(.down)))
        let z1 = min(World.depth - 1, Int((centerVoxel.z + reach + 1).rounded(.up)))
        if x0 > x1 || y0 > y1 || z0 > z1 {
            return (destroyed: 0, particles: [], chunks: [],
                    bodies: [])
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
                    let m = voxel(x, y, z)
                    if d2 <= r2 {
                        if Mat.isSolid(m) && Mat.hardness(m) <= maxHardness
                            && writeVoxel(x, y, z, Mat.air) {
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
        if destroyed == 0 {
            return (destroyed: 0, particles: [], chunks: [],
                    bodies: [])
        }
        // Graines de l'effondrement localisé : voisins solides des
        // voxels retirés, examinés au prochain collapse().
        for i in destroyedIdx {
            let vx = i % World.width
            let tmp = i / World.width
            noteRemovedVoxel(vx, tmp / World.depth, tmp % World.depth)
        }

        // Bouchon de mur : destruction fine et large (disque
        // découpé dans un mur) = un corps rigide entier projeté,
        // pas un nuage de voxels. Il tombe, roule sur la tranche,
        // se pose ou se fracture selon la hauteur.
        var bodies: [VoxelBody] = []
        let dims = (hiX - loX + 1, hiY - loY + 1, hiZ - loZ + 1)
        let thin = min(dims.0, min(dims.1, dims.2))
        let wide = max(dims.0, max(dims.1, dims.2))
        if destroyed >= 80 && destroyed <= 6000
            && thin <= 8 && wide >= 14 {
            let cx = (loX + hiX) / 2
            let cy = (loY + hiY) / 2
            let cz = (loZ + hiZ) / 2
            var radiusBody: Float = 0.2
            var bodyVoxels: [BodyVoxel] = []
            bodyVoxels.reserveCapacity(destroyed)
            for (k, i) in destroyedIdx.enumerated() {
                let vx = i % World.width
                let tmp = i / World.width
                let vz = tmp % World.depth
                let vy = tmp / World.depth
                let dx = vx - cx, dy = vy - cy, dz = vz - cz
                radiusBody = max(radiusBody, sqrt(Float(
                    dx * dx + dy * dy + dz * dz)) * World.voxelSize)
                bodyVoxels.append(BodyVoxel(
                    dx: Int16(clamping: dx), dy: Int16(clamping: dy),
                    dz: Int16(clamping: dz),
                    material: destroyedMat[k]))
            }
            var impulse = SIMD3<Float>(0, 1.2, 0)
            if dims.0 == thin {
                impulse.x = (Float(cx) >= centerVoxel.x ? 1 : -1)
                    * power * 0.35
            } else if dims.2 == thin {
                impulse.z = (Float(cz) >= centerVoxel.z ? 1 : -1)
                    * power * 0.35
            } else {
                impulse.y = power * 0.30
            }
            bodies.append(VoxelBody(
                voxels: bodyVoxels,
                pos: SIMD3((Float(cx) + 0.5) * World.voxelSize,
                           (Float(cy) + 0.5) * World.voxelSize,
                           (Float(cz) + 0.5) * World.voxelSize),
                vel: impulse,
                angularVel: SIMD3(Float.random(in: -0.8...0.8), 0,
                                  Float.random(in: -0.8...0.8)),
                radius: radiusBody))
        }

        // Morceaux dynamiques : ils retombent et deviennent des gravats
        // persistants. Plafonds : 150 morceaux, ~4200 voxels déposés,
        // compaction 0,55 (un tas est plus dense que le mur d'origine).
        let wantedChunks = bodies.isEmpty
            ? min(150, max(6, destroyed / 14)) : 24
        let depositTotal = destroyed <= 400
            ? destroyed
            : min(4200, Int(Float(destroyed) * 0.55))
        let perChunk = max(1, depositTotal / wantedChunks)
        var chunks: [RubbleChunk] = []
        chunks.reserveCapacity(wantedChunks)
        // Matière d'impact en deux couches : éclats aux couleurs du
        // matériau (balistiques, rebondissent) et nuages de
        // poussière désaturés vers le papier du plan (freinés,
        // gonflent, dérivent) — la casse laisse un nuage qui
        // retombe lentement au lieu d'un simple flash de points.
        let wantedDust = min(150, destroyed / 3 + 10)
        let wantedPuffs = min(56, destroyed / 10 + 5)
        var particles: [Particle] = []
        particles.reserveCapacity(wantedDust + wantedPuffs)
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
                dustColor.w = 0.85
                let life = Float.random(in: 0.3...0.8)
                particles.append(Particle(
                    pos: center * World.voxelSize,
                    vel: radial * (power * Float.random(in: 0.3...0.85))
                        + SIMD3(0, Float.random(in: 0.3...1.1), 0),
                    life: life,
                    maxLife: life,
                    size: Float.random(in: 0.035...0.085),
                    color: dustColor,
                    gravity: 7))
            }
            if produced < wantedPuffs {
                // Nuage : couleur du matériau tirée vers le papier,
                // alpha bas, vie longue, gonflement.
                let mat = Mat.color(m)
                let paper = SIMD4<Float>(0.78, 0.77, 0.74, 0.30)
                let puffColor = mat * 0.45 + paper * 0.55
                let life = Float.random(in: 1.1...2.2)
                particles.append(Particle(
                    pos: center * World.voxelSize,
                    vel: radial * (power * Float.random(in: 0.12...0.35))
                        + SIMD3(0, Float.random(in: 0.15...0.55), 0),
                    life: life,
                    maxLife: life,
                    size: Float.random(in: 0.16...0.34),
                    color: SIMD4(puffColor.x, puffColor.y, puffColor.z, 0.30),
                    gravity: -0.35,
                    drag: 1.6,
                    growth: 0.38))
            }
            cursor += strideF
            produced += 1
        }
        return (destroyed: destroyed, particles: particles,
                chunks: chunks, bodies: bodies)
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
                    let m = voxel(x, y, z)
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
                    guard writeVoxel(x, y, z, material) else { continue }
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
        }
        return placed
    }

    // MARK: - Créateur de map

    func setSpawn(_ p: SIMD3<Float>) { spawn = p }
    func setEscapeCenter(_ p: SIMD3<Float>) { escapeCenter = p }

    /// Avant un test de map joueur : les graines d'effondrement de
    /// l'édition ne doivent pas faire tomber les constructions du
    /// joueur dès la première casse. Le feu éventuel est éteint.
    func prepareForPlay() {
        finalizeDoorAnimations()
        disturbanceSeeds.removeAll()
        fireTimers.removeAll()
        fireAccumulator = 0
    }

    /// Terrain vide du créateur : parcelle au centre de l'emprise
    /// creuse, sol en sentinelles, quadrillage de plan en recettes
    /// de surface, haie périmétrale. Hors parcelle : vide/terre.
    func buildEmptyPlot(bounds: MapBounds) {
        alarmPanels = []
        doors = []
        loot = []
        cameras = []
        propaneTanks = []
        vehicles = []
        resetSparseWorld()
        fireTimers.removeAll()
        fireAccumulator = 0
        disturbanceSeeds.removeAll()
        rngState = 0x2545F491
        installGroundSentinels(surface: Mat.grass)
        // Parcelle : dallage clair, axes centraux rouges, en
        // recettes de surface quand la brique est encore sentinelle.
        setSurfaceRect(bounds.minX, bounds.maxX, bounds.minZ,
                       bounds.maxZ, Mat.pavement)
        var gx = bounds.minX
        while gx <= bounds.maxX {
            setSurfaceRect(gx, gx, bounds.minZ, bounds.maxZ, Mat.grass)
            gx += 20
        }
        var gz = bounds.minZ
        while gz <= bounds.maxZ {
            setSurfaceRect(bounds.minX, bounds.maxX, gz, gz, Mat.grass)
            gz += 20
        }
        let cx = (bounds.minX + bounds.maxX) / 2
        let cz = (bounds.minZ + bounds.maxZ) / 2
        setSurfaceRect(cx, cx, bounds.minZ, bounds.maxZ, Mat.red)
        setSurfaceRect(bounds.minX, bounds.maxX, cz, cz, Mat.red)
        let g = World.groundY
        perimeterWalls(bounds.minX, bounds.maxX, bounds.minZ,
                       bounds.maxZ, g + 1, g + 7, Mat.hedge)
        perimeterWalls(bounds.minX + 1, bounds.maxX - 1,
                       bounds.minZ + 1, bounds.maxZ - 1,
                       g + 1, g + 4, Mat.hedge)
        for (px, pz) in [(bounds.minX, bounds.minZ),
                         (bounds.maxX, bounds.minZ),
                         (bounds.minX, bounds.maxZ),
                         (bounds.maxX, bounds.maxZ)] {
            fill(px, px, g + 1, g + 20, pz, pz, Mat.metal)
            fill(px, px, g + 21, g + 21, pz, pz, Mat.red)
        }
        _ = compactAllocatedBricks()
        spawn = SIMD3(Float(cx) * World.voxelSize + 0.05,
                      World.groundMeters,
                      Float(bounds.maxZ - 24) * World.voxelSize)
        escapeCenter = SIMD3(Float(cx) * World.voxelSize + 0.05,
                             World.groundMeters,
                             Float(bounds.minZ + 24) * World.voxelSize)
        markAllDirty()
    }

    /// Sol/sous-sol sentinelles sur toute l'emprise : roche y0,
    /// terre y1, surface y2 en strates (top local 0). Aucune brique
    /// allouée, quelle que soit la surface.
    func installGroundSentinels(surface: UInt8) {
        // Pose en masse sans dirty par brique : 384 000
        // sentinelles sol ne doivent ni remplir les sets dirty
        // ni coûter un upload par brique. L'index complet est
        // republié une fois (dirtyIndex), les recettes aussi.
        let stoneID = UInt16(recipeID(.uniform(Mat.stone)) + 1)
        let dirtID = UInt16(recipeID(.uniform(Mat.dirt)) + 1)
        let surfaceID = UInt16(recipeID(
            .strata(fill: Mat.dirt, surface: surface,
                    topLocal: 0)) + 1)
        for bz in 0..<World.brickDepth {
            for bx in 0..<World.brickWidth {
                for (by, rid) in [(0, stoneID), (1, dirtID),
                                  (2, surfaceID)] {
                    let bi = brickIndex(bx: bx, by: by, bz: bz)
                    if brickState(bi) == .empty {
                        sentinelBrickCount += 1
                    }
                    brickCodes[bi] =
                        World.sentinelBrickCodeBase + rid - 1
                }
            }
        }
        dirtyIndex = true
        dirtyRecipes = true
    }

    /// Peint la couche de surface y=groundY sur un rectangle :
    /// recette sentinelle modifiée si la brique l'est encore
    /// (rectangle local ou surface entière), écriture voxel sinon.
    /// Eau profonde réelle sans brique allouée : sous chaque
    /// surface d'eau sentinelle, recettes couches eau/sable
    /// (rive 0,9 m, large 2,1 m). Sans cela la mer n'avait
    /// qu'un voxel d'épaisseur et nage/plongée/respiration
    /// ne se déclenchaient jamais. Idempotent.
    func finalizeWaterBodies() {
        func isWaterSurface(bx: Int, bz: Int) -> Bool {
            guard bx >= 0, bz >= 0, bx < World.brickWidth,
                  bz < World.brickDepth else { return false }
            let bi = brickIndex(bx: bx, by: 2, bz: bz)
            guard brickState(bi) == .sentinel else { return false }
            let rid = Int(brickRecipeCode(bi)) - 1
            guard rid >= 0, rid < recipes.count else { return false }
            let r = recipes[rid]
            return r.surfaceMat == Mat.water
                || r.fillMat == Mat.water
        }
        let deepLow = BrickRecipe.layers(
            [UInt8](repeating: Mat.sand, count: 12)
                + [UInt8](repeating: Mat.water, count: 4))
        let deepMid = BrickRecipe.uniform(Mat.water)
        let shallowLow = BrickRecipe.layers(
            [UInt8](repeating: Mat.sand, count: 16))
        let shallowMid = BrickRecipe.layers(
            [UInt8](repeating: Mat.sand, count: 8)
                + [UInt8](repeating: Mat.water, count: 8))
        let deepLowID = UInt16(recipeID(deepLow))
        let deepMidID = UInt16(recipeID(deepMid))
        let shallowLowID = UInt16(recipeID(shallowLow))
        let shallowMidID = UInt16(recipeID(shallowMid))
        for bz in 0..<World.brickDepth {
            for bx in 0..<World.brickWidth
            where isWaterSurface(bx: bx, bz: bz) {
                let shore = !isWaterSurface(bx: bx - 1, bz: bz)
                    || !isWaterSurface(bx: bx + 1, bz: bz)
                    || !isWaterSurface(bx: bx, bz: bz - 1)
                    || !isWaterSurface(bx: bx, bz: bz + 1)
                for (by, rid) in [(0, shore ? shallowLowID : deepLowID),
                                  (1, shore ? shallowMidID : deepMidID)] {
                    let bi = brickIndex(bx: bx, by: by, bz: bz)
                    if brickState(bi) == .sentinel {
                        brickCodes[bi] = World.sentinelBrickCodeBase
                            + rid
                    }
                }
            }
        }
        dirtyIndex = true
        dirtyRecipes = true
    }

    func setSurfaceRect(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                        _ m: UInt8) {
        let x0 = x0 + buildOffsetX, x1 = x1 + buildOffsetX
        let z0 = z0 + buildOffsetZ, z1 = z1 + buildOffsetZ
        let xa = max(0, min(x0, x1)), xb = min(World.width - 1, max(x0, x1))
        let za = max(0, min(z0, z1)), zb = min(World.depth - 1, max(z0, z1))
        if xa > xb || za > zb { return }
        for bz in (za >> 4)...(zb >> 4) {
            for bx in (xa >> 4)...(xb >> 4) {
                let bi = brickIndex(bx: bx, by: 2, bz: bz)
                let lx0 = max(xa, bx * 16) - bx * 16
                let lx1 = min(xb, bx * 16 + 15) - bx * 16
                let lz0 = max(za, bz * 16) - bz * 16
                let lz1 = min(zb, bz * 16 + 15) - bz * 16
                if brickState(bi) == .sentinel {
                    let rid = Int(brickRecipeCode(bi)) - 1
                    if rid >= 0 && rid < recipes.count {
                        var recipe = recipes[rid]
                        if recipe.kind == 1 && recipe.topLocal == 0 {
                            if lx0 == 0 && lx1 == 15 && lz0 == 0 && lz1 == 15 {
                                recipe.surfaceMat = m
                                recipe.overlayMat = Mat.air
                            } else if recipe.overlayMat == Mat.air
                                || recipe.overlayMat == m
                                || (m == Mat.air
                                    && recipe.overlayMat == 255) {
                                // Fusionne les rectangles de même
                                // matériau (routes alignées).
                                if recipe.overlayMat == m
                                    || (m == Mat.air
                                        && recipe.overlayMat == 255) {
                                    recipe.rectX0 = UInt8(min(Int(recipe.rectX0), lx0))
                                    recipe.rectX1 = UInt8(max(Int(recipe.rectX1), lx1))
                                    recipe.rectZ0 = UInt8(min(Int(recipe.rectZ0), lz0))
                                    recipe.rectZ1 = UInt8(max(Int(recipe.rectZ1), lz1))
                                } else {
                                    recipe.overlayMat = m == Mat.air ? 255 : m
                                    recipe.rectX0 = UInt8(lx0)
                                    recipe.rectX1 = UInt8(lx1)
                                    recipe.rectZ0 = UInt8(lz0)
                                    recipe.rectZ1 = UInt8(lz1)
                                }
                            } else {
                                // Deux overlays différents dans la
                                // même brique : matérialiser.
                                for z in (bz * 16 + lz0)...(bz * 16 + lz1) {
                                    for x in (bx * 16 + lx0)...(bx * 16 + lx1) {
                                        _ = writeVoxel(x, World.groundY, z, m)
                                    }
                                }
                                continue
                            }
                            setSentinelBrick(bi, recipe: recipe)
                            continue
                        }
                    }
                }
                for z in (bz * 16 + lz0)...(bz * 16 + lz1) {
                    for x in (bx * 16 + lx0)...(bx * 16 + lx1) {
                        _ = writeVoxel(x, World.groundY, z, m)
                    }
                }
            }
        }
    }

    /// Coup de pinceau de l'éditeur : sphère de rayon `radius` voxels
    /// autour de `center`, bornée à l'emprise de la map. Retourne les
    /// voxels réellement modifiés (annulation). Aucun effondrement,
    /// aucun débris : en édition, ce qui flotte reste en l'air.
    /// Construire remplit l'air/l'eau, peindre recolore les solides
    /// (sol y=4 compris), détruire retire tout sauf le sol de base.
    func editorBrush(center: (Int, Int, Int), radius: Int,
                     material: UInt8, mode: EditorBrushMode,
                     bounds: MapBounds) -> [EditorVoxelChange] {
        let r = max(0, min(radius, 12))
        let yMin = mode == .paint ? World.groundY : World.groundY + 1
        let x0 = max(bounds.minX, center.0 - r)
        let x1 = min(bounds.maxX, center.0 + r)
        let y0 = max(yMin, center.1 - r)
        let y1 = min(World.height - 6, center.1 + r)
        let z0 = max(bounds.minZ, center.2 - r)
        let z1 = min(bounds.maxZ, center.2 + r)
        if x0 > x1 || y0 > y1 || z0 > z1 { return [] }
        let r2 = r * r
        var changes: [EditorVoxelChange] = []
        var loX = x1, loY = y1, loZ = z1
        var hiX = x0, hiY = y0, hiZ = z0
        for y in y0...y1 {
            for z in z0...z1 {
                for x in x0...x1 {
                    let dx = x - center.0
                    let dy = y - center.1
                    let dz = z - center.2
                    if dx * dx + dy * dy + dz * dz > r2 { continue }
                    let i = index(x, y, z)
                    let old = voxel(x, y, z)
                    let new: UInt8
                    switch mode {
                    case .build:
                        if old != Mat.air && old != Mat.water { continue }
                        new = material
                    case .paint:
                        if !Mat.isSolid(old) { continue }
                        new = material
                    case .erase:
                        if old == Mat.air { continue }
                        new = Mat.air
                    }
                    if new == old { continue }
                    if old == Mat.fire {
                        fireTimers.removeValue(forKey: i)
                    }
                    guard writeVoxel(x, y, z, new) else { continue }
                    changes.append(EditorVoxelChange(index: i, old: old,
                                                     new: new))
                    if x < loX { loX = x }
                    if y < loY { loY = y }
                    if z < loZ { loZ = z }
                    if x > hiX { hiX = x }
                    if y > hiY { hiY = y }
                    if z > hiZ { hiZ = z }
                }
            }
        }
        if !changes.isEmpty {
        }
        return changes
    }

    /// Réapplique un coup de pinceau (annuler : anciennes valeurs,
    /// rétablir : nouvelles), occupation et zones sales maintenues.
    func applyEditorChanges(_ changes: [EditorVoxelChange],
                            useNewValues: Bool) {
        var loX = World.width, loY = World.height, loZ = World.depth
        var hiX = -1, hiY = -1, hiZ = -1
        for change in changes {
            let i = change.index
            guard i >= 0 && i < World.width * World.height * World.depth else { continue }
            let x = i % World.width
            let tmp = i / World.width
            let z = tmp % World.depth
            let y = tmp / World.depth
            let value = useNewValues ? change.new : change.old
            if voxelAtIndex(i) == Mat.fire && value != Mat.fire {
                fireTimers.removeValue(forKey: i)
            }
            _ = writeVoxel(x, y, z, value)
            if x < loX { loX = x }
            if y < loY { loY = y }
            if z < loZ { loZ = z }
            if x > hiX { hiX = x }
            if y > hiY { hiY = y }
            if z > hiZ { hiZ = z }
        }
        if hiX >= 0 {
        }
    }

    // MARK: - Feu

    /// Enflamme un voxel inflammable (ou ravive un voxel déjà en feu).
    private func igniteVoxel(_ x: Int, _ y: Int, _ z: Int) {
        if !inBounds(x, y, z) { return }
        let i = index(x, y, z)
        let m = voxel(x, y, z)
        if m == Mat.fire {
            if fireTimers[i] == nil {
                fireTimers[i] = Float.random(in: 2.5...5.0)
            }
            return
        }
        if !Mat.isFlammable(m) { return }
        if fireTimers.count >= World.maxBurning { return }
        guard writeVoxel(x, y, z, Mat.fire) else { return }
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
    }

    func igniteSphere(centerVoxel: SIMD3<Float>, radius: Float) {
        if !radius.isFinite || radius < 0 { return }
        let radius = min(radius, 400)
        let centerVoxel = SIMD3(clampf(centerVoxel.x, -100, Float(World.width + 100)),
                                clampf(centerVoxel.y, -100, Float(World.height + 100)),
                                clampf(centerVoxel.z, -100, Float(World.depth + 100)))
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
            if voxelAtIndex(i) != Mat.fire {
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
                let m = voxel(x, y, z)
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
                let belowSolid = vy > 0 && Mat.isSolid(voxel(vx, vy - 1, vz))
                let remains = (belowSolid && Float.random(in: 0...1) < 0.38)
                    ? Mat.ash : Mat.air
                _ = writeVoxel(vx, vy, vz, remains)
                if remains == Mat.air {
                    noteRemovedVoxel(vx, vy, vz)
                }
                fireTimers.removeValue(forKey: i)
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

    func fireLightPositions(limit: Int,
                            near: SIMD3<Float> = .zero) -> [SIMD4<Float>] {
        if limit <= 0 || fireTimers.isEmpty { return [] }
        // Plus proches d'abord, rayon borné : aucune lumière hors
        // champ évaluée sur toute la map. Échantillon borné si le
        // foyer est immense pour ne pas trier 4000 entrées/frame.
        var candidates: [(Float, SIMD4<Float>)] = []
        candidates.reserveCapacity(min(fireTimers.count, 512))
        var seen = 0
        for i in fireTimers.keys {
            seen += 1
            if fireTimers.count > 512 && seen % 8 != 0 { continue }
            let vx = i % World.width
            let tmp = i / World.width
            let vz = tmp % World.depth
            let vy = tmp / World.depth
            let pos = SIMD3((Float(vx) + 0.5) * World.voxelSize,
                            (Float(vy) + 0.5) * World.voxelSize,
                            (Float(vz) + 0.5) * World.voxelSize)
            let d2 = simd_length_squared(pos - near)
            if d2 > 12 * 12 { continue }
            candidates.append((d2, SIMD4(pos.x, pos.y, pos.z, 1.0)))
        }
        candidates.sort { $0.0 < $1.0 }
        return candidates.prefix(limit).map { $0.1 }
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
        if !Mat.isSolid(voxel(x, y, z)) { return }
        if disturbanceSeeds.count < World.maxDisturbanceSeeds {
            disturbanceSeeds.append(i)
        } else if i & 7 == 0 {
            // Réservoir déterministe : garde un échantillon réparti
            // même après une très grosse explosion.
            disturbanceSeeds[i % World.maxDisturbanceSeeds] = i
        }
    }

    @discardableResult
    func collapse() -> (removed: Int, particles: [Particle], chunks: [RubbleChunk], bodies: [VoxelBody]) {
        if disturbanceSeeds.isEmpty {
            return (removed: 0, particles: [], chunks: [], bodies: [])
        }
        let rawSeeds = disturbanceSeeds
        disturbanceSeeds.removeAll(keepingCapacity: true)
        // Bitset creux : un bloc de 512 octets par brique visitée,
        // alloué seulement pour les briques touchées par les graines
        // ou la composante. Aucun bitset dense sur 393 M de cellules.
        var visited: [Int: [UInt8]] = [:]
        func isVisited(_ x: Int, _ y: Int, _ z: Int) -> Bool {
            let bi = brickIndex(bx: x >> 4, by: y >> 4, bz: z >> 4)
            guard let bits = visited[bi] else { return false }
            let li = ((y & 15) * 16 + (z & 15)) * 16 + (x & 15)
            return bits[li >> 3] & (UInt8(1) << UInt8(li & 7)) != 0
        }
        func markVisited(_ x: Int, _ y: Int, _ z: Int) {
            let bi = brickIndex(bx: x >> 4, by: y >> 4, bz: z >> 4)
            var bits = visited[bi]
                ?? [UInt8](repeating: 0, count: World.brickVoxelCount / 8)
            let li = ((y & 15) * 16 + (z & 15)) * 16 + (x & 15)
            bits[li >> 3] |= UInt8(1) << UInt8(li & 7)
            visited[bi] = bits
        }
        var seeds: [(Int, Int, Int)] = []
        for i in rawSeeds {
            let c = coords(ofIndex: i)
            if !inBounds(c.0, c.1, c.2) { continue }
            if isVisited(c.0, c.1, c.2) { continue }
            if !Mat.isSolid(voxel(c.0, c.1, c.2)) { continue }
            markVisited(c.0, c.1, c.2)
            seeds.append(c)
        }
        // Les graines dédupliquées repartent non visitées pour le DFS.
        visited.removeAll()
        var removedIdx: [Int] = []
        var removedMat: [UInt8] = []
        var removedComponents: [[(Int, Int, Int, UInt8)]] = []
        var budget = World.collapseVisitBudget
        // Coordonnées packées : x 15 bits (19200), z 14 bits (15360).
        func pack(_ x: Int, _ y: Int, _ z: Int) -> Int {
            (y << 29) | (z << 15) | x
        }
        for seed in seeds {
            if budget <= 0 { break }
            if isVisited(seed.0, seed.1, seed.2) { continue }
            if !Mat.isSolid(voxel(seed.0, seed.1, seed.2)) { continue }
            var stack: [Int] = [pack(seed.0, seed.1, seed.2)]
            markVisited(seed.0, seed.1, seed.2)
            var component: [Int] = []
            var grounded = false
            var budgetExhausted = false
            while let packed = stack.popLast() {
                component.append(packed)
                budget -= 1
                if budget < 0 {
                    grounded = true
                    budgetExhausted = true
                    break
                }
                let x = packed & 32767
                let z = (packed >> 15) & 16383
                let y = packed >> 29
                // Soutien : surface du domaine, dalle de sous-sol,
                // ou voxel sentinelle (sol/terre uniforme).
                // Ancre : sol/dalle seulement. Une recette
                // sentinelle en hauteur (toit compacté, fill) ne
                // rend plus une structure flottante immortelle.
                if y <= World.groundY || y <= 6
                    || ((y >> 4) <= 2
                        && brickState(brickIndex(
                            bx: x >> 4, by: y >> 4, bz: z >> 4))
                            == .sentinel) {
                    grounded = true
                    break
                }
                let neighbors = [(x, y + 1, z), (x + 1, y, z),
                                 (x - 1, y, z), (x, y, z + 1),
                                 (x, y, z - 1), (x, y - 1, z)]
                for n in neighbors {
                    if !inBounds(n.0, n.1, n.2) { continue }
                    if isVisited(n.0, n.1, n.2) { continue }
                    if !Mat.isSolid(voxel(n.0, n.1, n.2)) { continue }
                    markVisited(n.0, n.1, n.2)
                    stack.append(pack(n.0, n.1, n.2))
                }
            }
            if budgetExhausted {
                // Graine non consommée : réexaminée au prochain
                // collapse au lieu de figer un flottant permanent.
                disturbanceSeeds.append(index(seed.0, seed.1, seed.2))
                break
            }
            if grounded { continue }
            var removedComponent: [(Int, Int, Int, UInt8)] = []
            removedComponent.reserveCapacity(component.count)
            for packed in component {
                let x = packed & 32767
                let z = (packed >> 15) & 16383
                let y = packed >> 29
                let m = voxel(x, y, z)
                if writeVoxel(x, y, z, Mat.air) {
                    removedIdx.append(index(x, y, z))
                    removedMat.append(m)
                    removedComponent.append((x, y, z, m))
                }
            }
            if !removedComponent.isEmpty {
                removedComponents.append(removedComponent)
            }
        }
        let removed = removedIdx.count
        if removed == 0 { return (removed: 0, particles: [], chunks: [], bodies: []) }
        let w = World.width
        let d = World.depth
        // Morceaux structurels rigides : chaque composante non
        // soutenue tombe d'une pièce (disque découpé, toit après
        // piliers, pan de mur). Les très grosses composantes sont
        // partitionnées en clusters spatiaux de 3,2 m : des
        // morceaux, jamais un nuage de voxels individuels.
        var bodies: [VoxelBody] = []
        var chunks: [RubbleChunk] = []
        let maxBodies = 24
        let maxBodyVoxels = 12000
        for component in removedComponents {
            if component.count < 8 {
                for v in component {
                    chunks.append(RubbleChunk(
                        pos: SIMD3((Float(v.0) + 0.5) * World.voxelSize,
                                   (Float(v.1) + 0.5) * World.voxelSize,
                                   (Float(v.2) + 0.5) * World.voxelSize),
                        vel: SIMD3(Float.random(in: -0.4...0.4), -0.2,
                                   Float.random(in: -0.4...0.4)),
                        material: v.3, size: 0.14, voxelCount: 1,
                        yaw: Float.random(in: 0...6.28),
                        pitch: Float.random(in: 0...6.28),
                        spinYaw: Float.random(in: -2...2),
                        spinPitch: Float.random(in: -2...2)))
                }
                continue
            }
            var clusters: [String: [(Int, Int, Int, UInt8)]] = [:]
            if component.count <= maxBodyVoxels {
                clusters["all"] = component
            } else {
                for v in component {
                    let key = "\(v.0 / 32),\(v.1 / 32),\(v.2 / 32)"
                    clusters[key, default: []].append(v)
                }
            }
            for cluster in clusters.values {
                if bodies.count >= maxBodies
                    || cluster.count > maxBodyVoxels {
                    // Excédent au plafond : gravats échantillonnés,
                    // masse déposée bornée, jamais de gel.
                    let sample = stride(
                        from: 0, to: cluster.count,
                        by: max(1, cluster.count / 24)).map {
                            cluster[$0]
                        }
                    for v in sample {
                        chunks.append(RubbleChunk(
                            pos: SIMD3(
                                (Float(v.0) + 0.5) * World.voxelSize,
                                (Float(v.1) + 0.5) * World.voxelSize,
                                (Float(v.2) + 0.5) * World.voxelSize),
                            vel: SIMD3(0, -0.3, 0), material: v.3,
                            size: 0.34,
                            voxelCount: max(
                                1, min(9000, cluster.count / 2)
                                    / max(1, sample.count)),
                            yaw: Float.random(in: 0...6.28),
                            pitch: Float.random(in: 0...6.28),
                            spinYaw: Float.random(in: -1.5...1.5),
                            spinPitch: Float.random(in: -1.5...1.5)))
                    }
                    continue
                }
                var cx: Float = 0, cy: Float = 0, cz: Float = 0
                for v in cluster {
                    cx += Float(v.0); cy += Float(v.1); cz += Float(v.2)
                }
                let n = Float(cluster.count)
                cx /= n; cy /= n; cz /= n
                let centerVoxel = (Int(cx.rounded()),
                                   Int(cy.rounded()),
                                   Int(cz.rounded()))
                var radius: Float = 0.2
                let bodyVoxels = cluster.map { v -> BodyVoxel in
                    let dx = v.0 - centerVoxel.0
                    let dy = v.1 - centerVoxel.1
                    let dz = v.2 - centerVoxel.2
                    radius = max(radius, sqrt(
                        Float(dx * dx + dy * dy + dz * dz))
                        * World.voxelSize)
                    return BodyVoxel(dx: Int16(clamping: dx),
                                     dy: Int16(clamping: dy),
                                     dz: Int16(clamping: dz),
                                     material: v.3)
                }
                bodies.append(VoxelBody(
                    voxels: bodyVoxels,
                    pos: SIMD3((Float(centerVoxel.0) + 0.5)
                                   * World.voxelSize,
                               (Float(centerVoxel.1) + 0.5)
                                   * World.voxelSize,
                               (Float(centerVoxel.2) + 0.5)
                                   * World.voxelSize),
                    vel: SIMD3(0, -0.15, 0),
                    angularVel: SIMD3(
                        Float.random(in: -0.22...0.22), 0,
                        Float.random(in: -0.22...0.22)),
                    radius: radius,
                    burning: cluster.contains {
                        Mat.isFlammable($0.3)
                    } && cluster.contains { $0.3 == Mat.fire }))
            }
        }

        // Poussière d'effondrement, plafonnée : éclats courts plus
        // nuages lents qui restent suspendus sur les gravats.
        let wantedDust = min(280, removed / 40 + 20)
        let wantedPuffs = min(90, removed / 60 + 12)
        var particles: [Particle] = []
        particles.reserveCapacity(wantedDust + wantedPuffs)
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
        var puffCursor: Float = 0
        let puffStride = Float(removed) / Float(max(1, wantedPuffs))
        for _ in 0..<wantedPuffs {
            var pick = Int(puffCursor)
            if pick >= removed { pick = removed - 1 }
            let i = removedIdx[pick]
            let vx = i % w
            let tmp = i / w
            let vz = tmp % d
            let vy = tmp / d
            let mat = Mat.color(removedMat[pick])
            let paper = SIMD4<Float>(0.78, 0.77, 0.74, 0.26)
            let puffColor = mat * 0.45 + paper * 0.55
            let life = Float.random(in: 1.6...3.0)
            particles.append(Particle(
                pos: SIMD3((Float(vx) + 0.5) * World.voxelSize,
                           (Float(vy) + 0.5) * World.voxelSize,
                           (Float(vz) + 0.5) * World.voxelSize),
                vel: SIMD3(Float.random(in: -0.35...0.35),
                           Float.random(in: 0.05...0.45),
                           Float.random(in: -0.35...0.35)),
                life: life,
                maxLife: life,
                size: Float.random(in: 0.30...0.60),
                color: SIMD4(puffColor.x, puffColor.y, puffColor.z, 0.26),
                gravity: -0.25,
                drag: 1.2,
                growth: 0.30))
            puffCursor += puffStride
        }
        return (removed: removed, particles: particles, chunks: chunks, bodies: bodies)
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
        if x < 0 || x >= World.width || z < 0 || z >= World.depth {
            return nil
        }
        var y = min(fromY, World.height - 2)
        while y >= 0 {
            let bi = brickIndex(bx: x >> 4, by: y >> 4, bz: z >> 4)
            if brickState(bi) == .empty {
                y = (y & ~15) - 1
                continue
            }
            if Mat.isSolid(voxel(x, y, z)) { return y + 1 }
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
                let existing = voxel(x, y, z)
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
                if escDx * escDx + escDz * escDz < 4.0 && y < World.groundY + 10 { continue }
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
            guard writeVoxel(spot.x, spot.y, spot.z,
                             depositedMaterial(for: material),
                             lowPriority: true)
            else { continue }
            placed += 1
            if spot.x < loX { loX = spot.x }
            if spot.y < loY { loY = spot.y }
            if spot.z < loZ { loZ = spot.z }
            if spot.x > hiX { hiX = spot.x }
            if spot.y > hiY { hiY = spot.y }
            if spot.z > hiZ { hiZ = spot.z }
        }
        if placed > 0 {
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

    // MARK: - Sauvegarde creuse VMW2 + migration VMW1

    // MARK: - Delta campagne CSD1 (hub / open world)
    //
    // Le builder produit un monde pristine ; on en garde un hash
    // par brique (1 536 000 × 8 octets = 12,3 Mo à 640×512). Le delta ne
    // contient que les briques modifiées ou détruites depuis, plus
    // butins pris et trailer véhicules VMV1. Au retour : rebuild
    // pristine + application du delta. Aucune copie dense.

    func brickHash(_ bi: Int) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        func mix(_ v: UInt64) {
            h ^= v &+ 0x9e3779b97f4a7c15
            h = h &* 1099511628211
        }
        mix(UInt64(brickState(bi) == .evicted
            ? BrickState.allocated.rawValue
            : brickState(bi).rawValue))
        if brickState(bi) == .sentinel {
            let rid = Int(brickRecipeCode(bi)) - 1
            if rid >= 0 && rid < recipes.count {
                let r = recipes[rid]
                mix(UInt64(r.kind)); mix(UInt64(r.fillMat))
                mix(UInt64(r.surfaceMat)); mix(UInt64(r.overlayMat))
                mix(UInt64(UInt8(bitPattern: r.topLocal)))
                mix(UInt64(r.rectX0)); mix(UInt64(r.rectX1))
                mix(UInt64(r.rectZ0)); mix(UInt64(r.rectZ1))
                if r.kind == 2 {
                    for m in r.layerMats { mix(UInt64(m)) }
                }
            }
        } else if (brickState(bi) == .allocated
                   || brickState(bi) == .evicted),
                  let data = allocatedBrickData(bi) {
            for v in data { mix(UInt64(v == Mat.fire ? Mat.air : v)) }
        }
        return h
    }

    /// Hashes pristine tronqués 16 bits : 27,6 Mo pour
    /// 13 824 000 briques. Le suivi des briques modifiées est
    /// la source primaire du delta ; le hash ne sert qu'à
    /// élaguer les candidats redevenus pristine (collision
    /// 1/65536 par brique, sans effet sur la sauvegarde des
    /// autres). Seules les briques non vides sont calculées.
    func brickHashes() -> [UInt16] {
        let emptyHash = World.hash16(brickHashOfEmpty())
        var hashes = [UInt16](repeating: emptyHash,
                              count: World.brickCount)
        for bi in 0..<World.brickCount
        where brickState(bi) != .empty {
            hashes[bi] = World.hash16(brickHash(bi))
        }
        return hashes
    }
    static func hash16(_ h: UInt64) -> UInt16 {
        UInt16(truncatingIfNeeded: h ^ (h >> 16) ^ (h >> 32))
    }
    func brickHash16(_ bi: Int) -> UInt16 {
        World.hash16(brickHash(bi))
    }
    private func brickHashOfEmpty() -> UInt64 {
        var h: UInt64 = 1469598103934665603
        h ^= 0 &+ 0x9e3779b97f4a7c15
        h = h &* 1099511628211
        return h
    }

    // MARK: Snapshot pristine + cache disque + réparation chunks

    /// Copie CoW de l'état pristine : les tableaux partagent leurs
    /// buffers jusqu'à mutation, l'encodage cache peut donc
    /// tourner en arrière-plan après le spawn sans course.
    struct PristineSnapshot {
        var codes: [UInt16]
        var recipes: [BrickRecipe]
        var allocatedData: [[UInt8]?]
        var evicted: [Int: [UInt8]]
    }
    func capturePristineSnapshot() -> PristineSnapshot {
        PristineSnapshot(codes: brickCodes,
                         recipes: recipes,
                         allocatedData: allocatedData,
                         evicted: evictedBricks)
    }
    /// VMPC1 : recettes + briques non vides RLE/sentinelle.
    /// Sert la réparation par chunk sans régénérer la ville.
    static func encodePristineCache(
        _ snap: PristineSnapshot) -> Data {
        var bytes: [UInt8] = [0x56, 0x4D, 0x50, 0x43, 0x31]
        func u16(_ v: Int) {
            bytes.append(UInt8(v & 0xFF))
            bytes.append(UInt8((v >> 8) & 0xFF))
        }
        func u32(_ v: Int) {
            for shift in [0, 8, 16, 24] {
                bytes.append(UInt8((v >> shift) & 0xFF))
            }
        }
        u16(World.width); u16(World.height); u16(World.depth)
        u16(snap.recipes.count)
        for r in snap.recipes {
            bytes.append(contentsOf: [r.kind, r.fillMat,
                r.surfaceMat, r.overlayMat,
                UInt8(bitPattern: r.topLocal),
                r.rectX0, r.rectX1, r.rectZ0, r.rectZ1])
            if r.kind == 2 {
                for ly in 0..<16 {
                    bytes.append(ly < r.layerMats.count
                                 ? r.layerMats[ly] : Mat.air)
                }
            }
        }
        var entries: [Int] = []
        for bi in 0..<World.brickCount
        where World.brickState(code: snap.codes[bi]) != .empty {
            entries.append(bi)
        }
        u32(entries.count)
        for bi in entries {
            u32(bi)
            if World.brickState(code: snap.codes[bi]) == .sentinel {
                bytes.append(1)
                u16(max(0, Int(World.brickRecipeCode(code: snap.codes[bi])) - 1))
            } else {
                bytes.append(2)
                let data: [UInt8]
                if World.brickState(code: snap.codes[bi]) == .evicted {
                    data = snap.evicted[bi].map {
                        World.decodeBrickRLE($0)
                    } ?? [UInt8](repeating: Mat.air,
                                 count: World.brickVoxelCount)
                } else {
                    let slot = Int(World.brickSlotCode(code: snap.codes[bi])) - 1
                    data = slot >= 0
                        ? (snap.allocatedData[slot]
                           ?? [UInt8](repeating: Mat.air,
                                      count: World.brickVoxelCount))
                        : [UInt8](repeating: Mat.air,
                                  count: World.brickVoxelCount)
                }
                let rle = World.encodeBrickRLE(data)
                u32(rle.count)
                bytes.append(contentsOf: rle)
            }
        }
        return Data(bytes)
    }
    /// Répare uniquement les chunks demandés depuis le cache
    /// pristine. Validation complète avant mutation. Retourne
    /// le nombre de briques restaurées, -1 si cache invalide.
    @discardableResult
    func repairChunks(fromPristineCache data: Data,
                      chunks: Set<ChunkCoord>,
                      pristineHashes: [UInt16] = [])
        -> (repaired: Int, failed: Int) {
        let bytes = [UInt8](data)
        guard bytes.count >= 15,
              Array(bytes.prefix(5))
                == [0x56, 0x4D, 0x50, 0x43, 0x31]
        else { return (-1, 0) }
        func u16(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
        }
        func u32(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
                | (Int(bytes[at + 2]) << 16)
                | (Int(bytes[at + 3]) << 24)
        }
        guard u16(5) == World.width, u16(7) == World.height,
              u16(9) == World.depth else { return (-1, 0) }
        var pos = 11
        let recipeCount = u16(pos); pos += 2
        var cacheRecipes: [BrickRecipe] = []
        for _ in 0..<recipeCount {
            guard pos + 9 <= bytes.count else { return (-1, 0) }
            var r = BrickRecipe(
                kind: bytes[pos], fillMat: bytes[pos + 1],
                surfaceMat: bytes[pos + 2],
                overlayMat: bytes[pos + 3],
                topLocal: Int8(bitPattern: bytes[pos + 4]),
                rectX0: bytes[pos + 5], rectX1: bytes[pos + 6],
                rectZ0: bytes[pos + 7], rectZ1: bytes[pos + 8])
            pos += 9
            if r.kind == 2 {
                guard pos + 16 <= bytes.count else { return (-1, 0) }
                r.layerMats = Array(bytes[pos..<(pos + 16)])
                pos += 16
            }
            cacheRecipes.append(r)
        }
        guard pos + 4 <= bytes.count else { return (-1, 0) }
        let count = u32(pos); pos += 4
        guard count <= World.brickCount else { return (-1, 0) }
        var pristine: [Int: (BrickRecipe?, [UInt8]?)] = [:]
        for _ in 0..<count {
            guard pos + 5 <= bytes.count else { return (-1, 0) }
            let bi = u32(pos); let kind = bytes[pos + 4]; pos += 5
            guard bi < World.brickCount else { return (-1, 0) }
            if kind == 1 {
                guard pos + 2 <= bytes.count else { return (-1, 0) }
                let rid = u16(pos); pos += 2
                guard rid < cacheRecipes.count else { return (-1, 0) }
                if chunks.contains(chunkCoord(ofBrick: bi)) {
                    pristine[bi] = (cacheRecipes[rid], nil)
                }
            } else if kind == 2 {
                guard pos + 4 <= bytes.count else { return (-1, 0) }
                let len = u32(pos); pos += 4
                guard len <= World.brickVoxelCount * 3,
                      pos + len <= bytes.count else { return (-1, 0) }
                if chunks.contains(chunkCoord(ofBrick: bi)) {
                    pristine[bi] = (nil, World.decodeBrickRLE(
                        Array(bytes[pos..<(pos + len)])))
                }
                pos += len
            } else { return (-1, 0) }
        }
        guard pos == bytes.count else { return (-1, 0) }
        for chunk in chunks {
            guard chunk.x >= 0, chunk.z >= 0,
                  chunk.x < World.brickWidth / World.chunkBrickSpan,
                  chunk.z < World.brickDepth / World.chunkBrickSpan
            else { return (-1, 0) }
        }
        // Mutation : chaque brique des chunks redevient pristine,
        // y compris celles détruites (absentes du cache = vides).
        var repaired = 0
        var failed = 0
        let wasTracking = pristineTrackingEnabled
        pristineTrackingEnabled = false
        for chunk in chunks {
            for by in 0..<World.brickHeight {
                for bz in (chunk.z * World.chunkBrickSpan)..<min(World.brickDepth, (chunk.z + 1) * World.chunkBrickSpan) {
                    for bx in (chunk.x * World.chunkBrickSpan)..<min(World.brickWidth, (chunk.x + 1) * World.chunkBrickSpan) {
                        let bi = brickIndex(bx: bx, by: by, bz: bz)
                        let wasModified =
                            modifiedBrickIndices.contains(bi)
                        // Brique déjà pristine : ni copie ni upload.
                        if pristineHashes.count == World.brickCount,
                           brickHash16(bi) == pristineHashes[bi] {
                            modifiedBrickIndices.remove(bi)
                            continue
                        }
                        var restored = true
                        if let entry = pristine[bi] {
                            if let recipe = entry.0 {
                                setSentinelBrick(bi, recipe: recipe)
                            } else if let brick = entry.1 {
                                let center = brickCenterMeters(bi)
                                let outsideRing =
                                    simulationRect.map {
                                        center.x < $0.minX - 32
                                            || center.x > $0.maxX + 32
                                            || center.z < $0.minZ - 32
                                            || center.z > $0.maxZ + 32
                                    } ?? false
                                if brickState(bi) == .evicted
                                    || outsideRing {
                                    // Hors anneau : snapshot RLE,
                                    // pas de brique résidente.
                                    if brickState(bi) == .allocated {
                                        freeAllocatedBrick(bi)
                                    } else if brickState(bi)
                                                == .sentinel {
                                        sentinelBrickCount -= 1
                                    }
                                    brickCodes[bi] =
                                        World.evictedBrickCode
                                    evictedBricks[bi] =
                                        World.encodeBrickRLE(brick)
                                    if evictedCacheBrick == bi {
                                        evictedCacheBrick = -1
                                    }
                                    markBrickDirty(bi)
                                } else if let slot =
                                    materializeBrick(bi) {
                                    allocatedData[slot] = brick
                                    allocatedNonAir[slot] = UInt16(
                                        brick.reduce(0) {
                                            $0 + ($1 == Mat.air
                                                  ? 0 : 1)
                                        })
                                    if allocatedNonAir[slot] == 0 {
                                        clearBrick(bi)
                                    } else {
                                        markBrickDirty(bi)
                                    }
                                } else {
                                    restored = false
                                }
                            }
                        } else if brickState(bi) != .empty {
                            clearBrick(bi)
                        }
                        if restored {
                            modifiedBrickIndices.remove(bi)
                            if wasModified { repaired += 1 }
                        } else {
                            failed += 1
                        }
                    }
                }
            }
        }
        pristineTrackingEnabled = wasTracking
        return (repaired, failed)
    }

    /// Réparation ciblée : recopie les briques d'une zone depuis
    /// un monde pristine, sans toucher au reste de la ville.
    @discardableResult
    func copyRegion(from other: World, rect: MapRect) -> Int {
        let bx0 = max(0, Int(rect.minX / 1.6))
        let bx1 = min(World.brickWidth - 1,
                      Int(rect.maxX / 1.6))
        let bz0 = max(0, Int(rect.minZ / 1.6))
        let bz1 = min(World.brickDepth - 1,
                      Int(rect.maxZ / 1.6))
        var copied = 0
        for by in 0..<World.brickHeight {
            for bz in bz0...bz1 {
                for bx in bx0...bx1 {
                    let bi = brickIndex(bx: bx, by: by, bz: bz)
                    let sourceState = other.brickState(bi)
                    switch sourceState {
                    case .empty:
                        if brickState(bi) != .empty {
                            clearBrick(bi); copied += 1
                        }
                    case .sentinel:
                        let rid = Int(other.brickRecipeCode(bi)) - 1
                        if rid >= 0 && rid < other.recipes.count {
                            setSentinelBrick(
                                bi, recipe: other.recipes[rid])
                            copied += 1
                        }
                    case .allocated, .evicted:
                        guard let data = other.allocatedBrickData(bi)
                        else { continue }
                        if brickState(bi) == .evicted {
                            evictedBricks[bi] = World.encodeBrickRLE(data)
                if evictedCacheBrick == bi { evictedCacheBrick = -1 }
                            markBrickDirty(bi)
                            copied += 1
                        } else if let slot = materializeBrick(bi),
                                  allocatedData.indices.contains(slot) {
                            allocatedData[slot] = data
                            allocatedNonAir[slot] = UInt16(
                                data.filter { $0 != Mat.air }.count)
                            markBrickDirty(bi)
                            copied += 1
                        }
                    }
                }
            }
        }
        // Upload ciblé : seules les briques copiées sont sales.
        return copied
    }

    /// Delta des briques différentes du pristine. Encodage pensé
    /// pour tourner en arrière-plan sur un snapshot de hashes :
    /// aucun accès concurrent au monde mutable pendant l'écriture
    /// disque (voir le pipeline chargement du contrôleur).
    func encodeDelta(pristineHashes: [UInt16]) -> Data {
        finalizeDoorAnimations()
        var bytes: [UInt8] = [0x43, 0x53, 0x44, 0x32] // CSD2 + dimensions
        appendUInt16LE(&bytes, UInt16(World.width))
        appendUInt16LE(&bytes, UInt16(World.height))
        appendUInt16LE(&bytes, UInt16(World.depth))
        var changed: [Int] = []
        if pristineHashes.count == World.brickCount {
            if pristineTrackingEnabled {
                // Candidats suivis depuis le pristine : hash
                // seulement ceux-là, jamais les 1,5 M de briques.
                for bi in modifiedBrickIndices.sorted()
                where brickHash16(bi) != pristineHashes[bi] {
                    changed.append(bi)
                }
            } else {
                let now = brickHashes()
                for bi in 0..<World.brickCount
                where now[bi] != pristineHashes[bi] {
                    changed.append(bi)
                }
            }
        }
        appendUInt32LE(&bytes, UInt32(changed.count))
        for bi in changed {
            appendUInt32LE(&bytes, UInt32(bi))
            if brickState(bi) == .empty {
                bytes.append(0)
            } else if brickState(bi) == .sentinel {
                bytes.append(1)
                let rid = Int(brickRecipeCode(bi)) - 1
                let r = rid >= 0 && rid < recipes.count
                    ? recipes[rid] : BrickRecipe.uniform(Mat.air)
                bytes.append(contentsOf: [r.kind, r.fillMat, r.surfaceMat,
                                          r.overlayMat,
                                          UInt8(bitPattern: r.topLocal),
                                          r.rectX0, r.rectX1,
                                          r.rectZ0, r.rectZ1])
                if r.kind == 2 {
                    for ly in 0..<16 {
                        bytes.append(ly < r.layerMats.count
                                     ? r.layerMats[ly] : Mat.air)
                    }
                }
            } else {
                bytes.append(2)
                let data = allocatedBrickData(bi)
                    ?? [UInt8](repeating: Mat.air,
                               count: World.brickVoxelCount)
                var i = 0
                while i < data.count {
                    let value = data[i] == Mat.fire ? Mat.air : data[i]
                    var run = 1
                    while i + run < data.count
                        && (data[i + run] == Mat.fire
                            ? Mat.air : data[i + run]) == value {
                        run += 1
                    }
                    bytes.append(value)
                    appendUInt16LE(&bytes, UInt16(run))
                    i += run
                }
            }
        }
        // Butins déjà pris (par nom) + véhicules (trailer VMV1).
        // Union avec les noms persistés dont le chunk streamé
        // n'a pas encore été régénéré dans cette session.
        let taken = Array(takenLootNames.union(
            loot.filter { $0.taken }.map { $0.name })).sorted()
        appendUInt16LE(&bytes, UInt16(min(taken.count, 512)))
        for name in taken.prefix(512) {
            let utf8 = Array(name.utf8.prefix(64))
            bytes.append(UInt8(utf8.count))
            bytes.append(contentsOf: utf8)
        }
        appendVehicleTrailer(&bytes)
        return Data(bytes)
    }

    /// Applique un delta CSD2 (ou CSD1 ancien 160x128 migré
    /// nord-ouest, mêmes coordonnées) sur le monde pristine
    /// construit. Validation complète avant mutation des briques.
    /// `brickOffset` translate un delta d'ancien hub séparé vers
    /// le site réel de la propriété dans le monde unifié (ravage
    /// conservé, offsets multiples de 1,6 m = une brique) ;
    /// `mergeVehicles` fusionne le trailer par nom au lieu de
    /// remplacer les véhicules du monde ouvert.
    @discardableResult
    /// Zones de remap des dégâts pré-plan-littéral : rect
    /// ancien (mètres) -> offset briques du quartier relocalisé.
    /// Hors zone (streamé/champs/routes anciennes) : brique non
    /// réappliquée, delta archivé en .pre-literal par l'appelant.
    static func literalRemapBrickOffset(oldX: Float, oldZ: Float)
        -> (x: Int, z: Int)? {
        // Quadrants du cœur d'abord : ils sont inclus dans
        // l'emprise historique 160x128 de la villa.
        let zones: [(Float, Float, Float, Float, Int, Int)] = [
            (102, 160, 82, 128, 920, 320),       // centre
            (102, 160, 0, 82, 440, 760),         // ateliers
            (0, 64, 82, 128, 80, 730),           // docks
            (0, 160, 0, 128, 540, 440),          // villa
            (64, 144, 384, 512, -20, -200),      // hangar
            (218, 246, 140, 172, -20, 280),      // ferme
            (248, 280, 198, 222, 640, 700),      // villa sud
            (196, 224, 112, 136, 800, 560),      // concessionnaire
            (160, 184, 10, 30, 480, 840),        // armurier
            (360, 448, 60, 128, 760, 300),       // ville est
            (480, 605, 150, 215, 760, 400),      // port est
            (248, 312, 318, 372, 20, 260),       // lac
            (340, 448, 320, 388, 60, 640),       // village
            (500, 588, 390, 440, 760, 380),      // station
            (1088, 1120, 784, 848, 100, -420),   // cap phare
            (1712, 1776, 1248, 1312, 0, -700),   // cap lointain
        ]
        for z in zones where oldX >= z.0 && oldX < z.1
            && oldZ >= z.2 && oldZ < z.3 {
            return (z.4, z.5)
        }
        return nil
    }

    func applyDelta(_ data: Data,
                    brickOffset: (x: Int, z: Int) = (0, 0),
                    mergeVehicles: Bool = false,
                    accumulateAppliedIndices: Bool = false,
                    literalRemap: Bool = false) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, bytes[0] == 0x43, bytes[1] == 0x53,
              bytes[2] == 0x44,
              bytes[3] == 0x31 || bytes[3] == 0x32 else { return false }
        func u16(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
        }
        func u32(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
                | (Int(bytes[at + 2]) << 16) | (Int(bytes[at + 3]) << 24)
        }
        var pos = 4
        var oldBrickWidth = World.brickWidth
        var oldBrickDepth = World.brickDepth
        if bytes[3] == 0x32 {
            guard bytes.count >= 14 else { return false }
            oldBrickWidth = u16(4) / World.brickSize
            oldBrickDepth = u16(8) / World.brickSize
            guard oldBrickWidth > 0, oldBrickDepth > 0,
                  oldBrickWidth <= World.brickWidth,
                  oldBrickDepth <= World.brickDepth else { return false }
            pos = 10
        } else {
            // CSD1 : ancienne emprise 1600x1280.
            oldBrickWidth = 100
            oldBrickDepth = 80
        }
        let oldBrickCount = oldBrickWidth * World.brickHeight
            * oldBrickDepth
        let count = u32(pos); pos += 4
        guard count <= oldBrickCount else { return false }
        var entries: [(Int, BrickRecipe?, [UInt8]?)] = []
        for _ in 0..<count {
            guard pos + 5 <= bytes.count else { return false }
            let oldBI = u32(pos); let kind = bytes[pos + 4]; pos += 5
            guard oldBI < oldBrickCount else { return false }
            let rawBx = oldBI % oldBrickWidth
            let otmp = oldBI / oldBrickWidth
            let rawBz = otmp % oldBrickDepth
            var zoneOffset = brickOffset
            var dropEntry = false
            if literalRemap {
                if let zo = World.literalRemapBrickOffset(
                    oldX: Float(rawBx) * 1.6 + 0.8,
                    oldZ: Float(rawBz) * 1.6 + 0.8) {
                    zoneOffset = zo
                } else {
                    dropEntry = true
                }
            }
            let obx = rawBx + zoneOffset.x
            let obz = rawBz + zoneOffset.z
            guard !dropEntry, obx >= 0, obx < World.brickWidth,
                  obz >= 0, obz < World.brickDepth else {
                // Brique d'ancien hub hors emprise après
                // translation : ignorée, le reste du delta
                // reste valide (validation du flux ci-dessous
                // doit quand même consommer l'entrée).
                if kind == 1 {
                    guard pos + 9 <= bytes.count else { return false }
                    let recipeKind = bytes[pos]
                    pos += 9
                    if recipeKind == 2 {
                        guard pos + 16 <= bytes.count else {
                            return false
                        }
                        pos += 16
                    }
                } else if kind == 2 {
                    var filled = 0
                    while filled < World.brickVoxelCount {
                        guard pos + 3 <= bytes.count else {
                            return false
                        }
                        let run = u16(pos + 1); pos += 3
                        guard run > 0,
                              filled + run <= World.brickVoxelCount
                        else { return false }
                        filled += run
                    }
                } else if kind != 0 { return false }
                continue
            }
            let bi = brickIndex(bx: obx, by: otmp / oldBrickDepth,
                                bz: obz)
            if kind == 0 {
                entries.append((bi, nil, nil))
            } else if kind == 1 {
                guard pos + 9 <= bytes.count else { return false }
                var r = BrickRecipe(
                    kind: bytes[pos], fillMat: bytes[pos + 1],
                    surfaceMat: bytes[pos + 2],
                    overlayMat: bytes[pos + 3],
                    topLocal: Int8(bitPattern: bytes[pos + 4]),
                    rectX0: bytes[pos + 5], rectX1: bytes[pos + 6],
                    rectZ0: bytes[pos + 7], rectZ1: bytes[pos + 8])
                pos += 9
                if r.kind == 2 {
                    guard pos + 16 <= bytes.count else { return false }
                    r.layerMats = Array(bytes[pos..<(pos + 16)])
                    pos += 16
                }
                entries.append((bi, r, nil))
            } else if kind == 2 {
                var brick = [UInt8](repeating: Mat.air,
                                    count: World.brickVoxelCount)
                var filled = 0
                while filled < World.brickVoxelCount {
                    guard pos + 3 <= bytes.count else { return false }
                    let value = bytes[pos]
                    let run = u16(pos + 1); pos += 3
                    guard run > 0,
                          filled + run <= World.brickVoxelCount
                    else { return false }
                    for k in 0..<run { brick[filled + k] = value }
                    filled += run
                }
                entries.append((bi, nil, brick))
            } else { return false }
        }
        guard pos + 2 <= bytes.count else { return false }
        let takenCount = u16(pos); pos += 2
        var takenNames: [String] = []
        for _ in 0..<takenCount {
            guard pos < bytes.count else { return false }
            let len = Int(bytes[pos]); pos += 1
            guard pos + len <= bytes.count else { return false }
            takenNames.append(String(
                bytes: bytes[pos..<(pos + len)], encoding: .utf8) ?? "")
            pos += len
        }
        var parsedVehicles: [VehicleState]? = nil
        if pos < bytes.count {
            parsedVehicles = parseVehicleTrailer(bytes, from: pos)
            guard parsedVehicles != nil else { return false }
        }
        for entry in entries {
            if let recipe = entry.1 {
                setSentinelBrick(entry.0, recipe: recipe)
            } else if let brick = entry.2 {
                if brick.allSatisfy({ $0 == Mat.air }) {
                    clearBrick(entry.0)
                } else if let slot = materializeBrick(entry.0) {
                    allocatedData[slot] = brick
                    allocatedNonAir[slot] = UInt16(
                        brick.reduce(0) { $0 + ($1 == Mat.air ? 0 : 1) })
                    if allocatedNonAir[slot] == 0 {
                        clearBrick(entry.0)
                    } else {
                        markBrickDirty(entry.0)
                    }
                }
            } else {
                clearBrick(entry.0)
            }
        }
        takenLootNames.formUnion(takenNames)
        for i in loot.indices where takenNames.contains(loot[i].name) {
            loot[i].taken = true
        }
        if let parsedVehicles = parsedVehicles {
            if mergeVehicles {
                // Ancien hub : véhicules translatés vers le site
                // réel, fusionnés par nom, ceux du monde ouvert
                // sans homonyme sont conservés.
                let offsetMeters = SIMD3(
                    Float(brickOffset.x) * 1.6, 0,
                    Float(brickOffset.z) * 1.6)
                for var vehicle in parsedVehicles {
                    vehicle.pos += offsetMeters
                    if let index = vehicles.firstIndex(where: {
                        $0.name == vehicle.name
                    }) {
                        vehicles[index] = vehicle
                    } else {
                        vehicles.append(vehicle)
                    }
                }
            } else if literalRemap {
                vehicles = parsedVehicles.map { vehicle in
                    var v = vehicle
                    if let zo = World.literalRemapBrickOffset(
                        oldX: v.pos.x, oldZ: v.pos.z) {
                        v.pos += SIMD3(Float(zo.x) * 1.6, 0,
                                       Float(zo.z) * 1.6)
                    } else {
                        // Hors zone : garé au concessionnaire,
                        // jamais perdu ni dans la baie.
                        v.pos = SIMD3(1489, World.groundMeters, 1036)
                    }
                    return v
                }
            } else {
                vehicles = parsedVehicles
            }
        }
        _ = compactAllocatedBricks()
        // Upload ciblé : les briques du delta sont déjà sales,
        // pas besoin de ré-uploader toute la ville.
        if accumulateAppliedIndices {
            lastAppliedDeltaBrickIndices.formUnion(
                entries.map { $0.0 })
        } else {
            lastAppliedDeltaBrickIndices = Set(entries.map { $0.0 })
        }
        return true
    }

    /// VMW2 : en-tête dimensions, table des recettes, puis entrées
    /// de briques non vides triées. Sentinelle = recette seule.
    /// Allouée = RLE interne 4096 voxels. Aucun scan du volume.
    func encodeSave() -> Data {
        finalizeDoorAnimations()
        var bytes: [UInt8] = []
        bytes.reserveCapacity(1 << 20)
        bytes.append(contentsOf: [0x56, 0x4D, 0x57, 0x32]) // VMW2
        appendUInt16LE(&bytes, UInt16(World.width))
        appendUInt16LE(&bytes, UInt16(World.height))
        appendUInt16LE(&bytes, UInt16(World.depth))
        appendUInt16LE(&bytes, UInt16(recipes.count))
        for r in recipes {
            bytes.append(contentsOf: [r.kind, r.fillMat, r.surfaceMat,
                                      r.overlayMat,
                                      UInt8(bitPattern: r.topLocal),
                                      r.rectX0, r.rectX1,
                                      r.rectZ0, r.rectZ1])
            if r.kind == 2 {
                for ly in 0..<16 {
                    bytes.append(ly < r.layerMats.count
                                 ? r.layerMats[ly] : Mat.air)
                }
            }
        }
        var entries: [Int] = []
        for bi in 0..<World.brickCount
        where brickState(bi) != .empty {
            entries.append(bi)
        }
        appendUInt32LE(&bytes, UInt32(entries.count))
        for bi in entries {
            appendUInt32LE(&bytes, UInt32(bi))
            if brickState(bi) == .sentinel {
                bytes.append(1)
                appendUInt16LE(&bytes,
                               UInt16(max(0, Int(brickRecipeCode(bi)) - 1)))
            } else {
                bytes.append(2)
                let data = allocatedBrickData(bi)
                    ?? [UInt8](repeating: Mat.air,
                               count: World.brickVoxelCount)
                var i = 0
                while i < data.count {
                    let value = data[i] == Mat.fire ? Mat.air : data[i]
                    var run = 1
                    while i + run < data.count
                        && (data[i + run] == Mat.fire
                            ? Mat.air : data[i + run]) == value {
                        run += 1
                    }
                    bytes.append(value)
                    appendUInt16LE(&bytes, UInt16(run))
                    i += run
                }
            }
        }
        // Trailer véhicules VMV1 (position, dégâts, modèle voxel).
        appendVehicleTrailer(&bytes)
        return Data(bytes)
    }

    private func appendUInt16LE(_ bytes: inout [UInt8], _ v: UInt16) {
        bytes.append(UInt8(v & 0xFF))
        bytes.append(UInt8((v >> 8) & 0xFF))
    }
    private func appendUInt32LE(_ bytes: inout [UInt8], _ v: UInt32) {
        for shift in [0, 8, 16, 24] {
            bytes.append(UInt8((v >> UInt32(shift)) & 0xFF))
        }
    }

    /// Décode VMW2 creux, ou migre VMW1 dense 704x128x544 /
    /// 240x90x180 : les voxels anciens sont recollés en flux dans
    /// le stockage creux, sol relevé de y=4 à y=32. Le monde n'est
    /// muté qu'après validation complète du fichier.
    @discardableResult
    func decodeSave(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 10,
              bytes[0] == 0x56, bytes[1] == 0x4D, bytes[2] == 0x57
        else { return false }
        func u16(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
        }
        func u32(_ at: Int) -> Int {
            Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
                | (Int(bytes[at + 2]) << 16) | (Int(bytes[at + 3]) << 24)
        }
        let w = u16(4), h = u16(6), d = u16(8)
        if bytes[3] == 0x32 { // VMW2
            guard h == World.height, bytes.count >= 12,
                  (w == World.width && d == World.depth)
                    || (w == 12800 && d == 10240)
                    || (w == 6400 && d == 5120)
                    || (w == 3200 && d == 2560)
                    || (w == 1600 && d == 1280) else { return false }
            let oldBrickWidth = w / World.brickSize
            let oldBrickDepth = d / World.brickSize
            let oldBrickCount = oldBrickWidth * World.brickHeight
                * oldBrickDepth
            let recipeCount = u16(10)
            var pos = 12
            guard pos + recipeCount * 9 + 4 <= bytes.count else {
                return false
            }
            var newRecipes: [BrickRecipe] = []
            for _ in 0..<recipeCount {
                guard pos + 9 <= bytes.count else { return false }
                var r = BrickRecipe(
                    kind: bytes[pos], fillMat: bytes[pos + 1],
                    surfaceMat: bytes[pos + 2],
                    overlayMat: bytes[pos + 3],
                    topLocal: Int8(bitPattern: bytes[pos + 4]),
                    rectX0: bytes[pos + 5], rectX1: bytes[pos + 6],
                    rectZ0: bytes[pos + 7], rectZ1: bytes[pos + 8])
                guard r.kind <= 2, r.fillMat <= Mat.maxMaterial,
                      r.surfaceMat <= Mat.maxMaterial,
                      r.overlayMat <= Mat.maxMaterial
                        || r.overlayMat == 255 else { return false }
                pos += 9
                if r.kind == 2 {
                    guard pos + 16 <= bytes.count else { return false }
                    r.layerMats = Array(bytes[pos..<(pos + 16)])
                    guard r.layerMats.allSatisfy({
                        $0 <= Mat.maxMaterial
                    }) else { return false }
                    pos += 16
                }
                newRecipes.append(r)
            }
            guard pos + 4 <= bytes.count else { return false }
            let entryCount = u32(pos); pos += 4
            guard entryCount <= oldBrickCount else { return false }
            var parsed: [(Int, BrickRecipe?, [UInt8]?)] = []
            var seen = Set<Int>()
            var allocated = 0
            for _ in 0..<entryCount {
                guard pos + 5 <= bytes.count else { return false }
                let oldBI = u32(pos); let kind = bytes[pos + 4]; pos += 5
                guard oldBI < oldBrickCount, !seen.contains(oldBI)
                else { return false }
                seen.insert(oldBI)
                let obx = oldBI % oldBrickWidth
                let otmp = oldBI / oldBrickWidth
                let bi = brickIndex(bx: obx,
                                    by: otmp / oldBrickDepth,
                                    bz: otmp % oldBrickDepth)
                if kind == 1 {
                    guard pos + 2 <= bytes.count else { return false }
                    let rid = u16(pos); pos += 2
                    guard rid < newRecipes.count else { return false }
                    parsed.append((bi, newRecipes[rid], nil))
                } else if kind == 2 {
                    allocated += 1
                    guard allocated <= World.maxAllocatedBricks
                    else { return false }
                    var brick = [UInt8](repeating: Mat.air,
                                        count: World.brickVoxelCount)
                    var filled = 0
                    while filled < World.brickVoxelCount {
                        guard pos + 3 <= bytes.count else { return false }
                        let value = bytes[pos]
                        let run = u16(pos + 1); pos += 3
                        guard run > 0,
                              filled + run <= World.brickVoxelCount,
                              value <= Mat.maxMaterial else { return false }
                        let stored = value == Mat.fire ? Mat.air : value
                        for k in 0..<run { brick[filled + k] = stored }
                        filled += run
                    }
                    parsed.append((bi, nil, brick))
                } else { return false }
            }
            // Trailer véhicules optionnel : les sauvegardes VMW2
            // d'avant les véhicules conduisibles n'en ont pas, leurs
            // voitures restent des props voxel statiques de la grille.
            var parsedVehicles: [VehicleState] = []
            if pos < bytes.count {
                guard let trailer = parseVehicleTrailer(bytes, from: pos)
                else { return false }
                parsedVehicles = trailer
            }
            fireTimers.removeAll(); fireAccumulator = 0
            disturbanceSeeds.removeAll()
            resetSparseWorld()
            vehicles = parsedVehicles
            for entry in parsed {
                if let recipe = entry.1 {
                    setSentinelBrick(entry.0, recipe: recipe)
                } else if let brick = entry.2,
                          let slot = materializeBrick(entry.0) {
                    allocatedData[slot] = brick
                    allocatedNonAir[slot] = UInt16(
                        brick.reduce(0) { $0 + ($1 == Mat.air ? 0 : 1) })
                    if allocatedNonAir[slot] == 0 {
                        clearBrick(entry.0)
                    }
                }
            }
            _ = compactAllocatedBricks()
            markAllDirty()
            reconstructDoorsFromGrid(includeEstate: true, custom: [])
            return true
        }
        guard bytes[3] == 0x31 else { return false } // VMW1
        let isPrevious = w == World.previousWidth
            && h == World.previousHeight && d == World.previousDepth
        let isLegacy = w == World.legacyWidth
            && h == World.legacyHeight && d == World.legacyDepth
        guard isPrevious || isLegacy else { return false }
        // Validation complète des runs avant mutation.
        let total = w * h * d
        var pos = 10, filled = 0
        while pos < bytes.count {
            guard pos + 3 <= bytes.count else { return false }
            let value = bytes[pos]
            let run = u16(pos + 1); pos += 3
            guard run > 0, filled + run <= total,
                  value <= Mat.maxMaterial else { return false }
            filled += run
        }
        guard filled == total else { return false }
        fireTimers.removeAll(); fireAccumulator = 0
        disturbanceSeeds.removeAll()
        resetSparseWorld()
        vehicles = []
        installGroundSentinels(surface: Mat.grass)
        loadedLegacySave = true
        // Référence 320x256 : le recentrage historique ne bouge
        // pas avec l'extension 640x512.
        legacyOffsetVoxels = ((3200 - w) / 2, World.groundY - 4,
                              (2560 - d) / 2)
        // Recollage en flux, ancien sol y=4 aligné sur y=32, ancien
        // domaine centré. Les runs d'air ne matérialisent rien.
        let offsetX = (3200 - w) / 2
        let offsetZ = (2560 - d) / 2
        let offsetY = World.groundY - 4
        pos = 10; filled = 0
        while pos < bytes.count {
            let value = bytes[pos]
            let run = u16(pos + 1); pos += 3
            let stored = value == Mat.fire ? Mat.air : value
            if stored != Mat.air {
                var remaining = run
                var cursor = filled
                while remaining > 0 {
                    let x = cursor % w
                    let tmp = cursor / w
                    let z = tmp % d
                    let y = tmp / d
                    let segment = min(remaining, w - x)
                    fill(offsetX + x, offsetX + x + segment - 1,
                         offsetY + y, offsetY + y,
                         offsetZ + z, offsetZ + z, stored)
                    cursor += segment
                    remaining -= segment
                }
            }
            filled += run
        }
        markAllDirty()
        reconstructDoorsFromGrid(includeEstate: true, custom: [])
        return true
    }

    // MARK: - Outils de construction (coordonnées voxel, bornes incluses)

    func resetRNG() { rngState = 0x2545F491 }
    func nextRandom() -> Float {
        // LCG déterministe, graine réinitialisée à chaque buildVilla.
        rngState = rngState &* 1664525 &+ 1013904223
        return Float(rngState >> 8) / Float(1 << 24)
    }

    /// Remplit un pavé inclusif en coordonnées absolues. Les
    /// briques entièrement couvertes deviennent sentinelles
    /// uniformes (ou vides pour l'air) sans allocation ; les
    /// briques partielles sont matérialisées puis écrites. C'est
    /// le chemin de tous les builders : sol et gros volumes ne
    /// coûtent rien, seuls les détails allouent.
    func fill(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
              _ z0: Int, _ z1: Int, _ m: UInt8) {
        let x0 = x0 + buildOffsetX, x1 = x1 + buildOffsetX
        let z0 = z0 + buildOffsetZ, z1 = z1 + buildOffsetZ
        let xa = max(0, min(x0, x1)), xb = min(World.width - 1, max(x0, x1))
        let ya = max(0, min(y0, y1)), yb = min(World.height - 1, max(y0, y1))
        let za = max(0, min(z0, z1)), zb = min(World.depth - 1, max(z0, z1))
        if xa > xb || ya > yb || za > zb { return }
        for by in (ya >> 4)...(yb >> 4) {
            for bz in (za >> 4)...(zb >> 4) {
                for bx in (xa >> 4)...(xb >> 4) {
                    let bi = brickIndex(bx: bx, by: by, bz: bz)
                    let lx0 = max(xa, bx * 16) - bx * 16
                    let lx1 = min(xb, bx * 16 + 15) - bx * 16
                    let ly0 = max(ya, by * 16) - by * 16
                    let ly1 = min(yb, by * 16 + 15) - by * 16
                    let lz0 = max(za, bz * 16) - bz * 16
                    let lz1 = min(zb, bz * 16 + 15) - bz * 16
                    if lx0 == 0 && lx1 == 15 && ly0 == 0 && ly1 == 15
                        && lz0 == 0 && lz1 == 15 {
                        if m == Mat.air {
                            clearBrick(bi)
                        } else {
                            setSentinelBrick(bi, recipe: .uniform(m))
                        }
                        continue
                    }
                    // Brique sentinelle/vide déjà conforme sur la
                    // zone : aucune matérialisation.
                    var conforming = true
                    outer: for ly in ly0...ly1 {
                        for lz in lz0...lz1 {
                            for lx in lx0...lx1 {
                                if voxel(bx * 16 + lx, by * 16 + ly,
                                         bz * 16 + lz) != m {
                                    conforming = false
                                    break outer
                                }
                            }
                        }
                    }
                    if conforming { continue }
                    guard let slot = materializeBrick(bi),
                          var data = allocatedData[slot] else { continue }
                    var nonAir = Int(allocatedNonAir[slot])
                    for ly in ly0...ly1 {
                        for lz in lz0...lz1 {
                            for lx in lx0...lx1 {
                                let li = (ly * 16 + lz) * 16 + lx
                                let old = data[li]
                                if old == m { continue }
                                data[li] = m
                                if old == Mat.air { nonAir += 1 }
                                if m == Mat.air { nonAir -= 1 }
                            }
                        }
                    }
                    allocatedData[slot] = data
                    allocatedNonAir[slot] = UInt16(nonAir)
                    if nonAir == 0 {
                        clearBrick(bi)
                    } else if nonAir == World.brickVoxelCount {
                        // Pleine et uniforme : redevient sentinelle.
                        var uniform = true
                        for v in data where v != m { uniform = false; break }
                        if uniform {
                            setSentinelBrick(bi, recipe: .uniform(m))
                        } else {
                            markBrickDirty(bi)
                        }
                    } else {
                        markBrickDirty(bi)
                    }
                }
            }
        }
    }

    /// Quatre murs verticaux formant le périmètre d'un rectangle.
    func perimeterWalls(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                                _ y0: Int, _ y1: Int, _ m: UInt8) {
        fill(x0, x1, y0, y1, z0, z0, m)
        fill(x0, x1, y0, y1, z1, z1, m)
        fill(x0, x0, y0, y1, z0, z1, m)
        fill(x1, x1, y0, y1, z0, z1, m)
    }

    func sphere(_ cx: Int, _ cy: Int, _ cz: Int, _ r: Int, _ m: UInt8) {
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
    func windowZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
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
    func windowX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int,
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
    func shuttersSouth(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int) {
        fill(x0 - 4, x0 - 1, y0, y1, 121, 121, Mat.blue)
        fill(x1 + 1, x1 + 4, y0, y1, 121, 121, Mat.blue)
    }

    /// Panneau d'alarme 3 x 4 x 1 plaqué sur un mur nord/sud.
    func alarmPanelZ(_ x: Int, _ y: Int, _ z: Int) {
        fill(x, x + 2, y, y + 3, z, z, Mat.alarm)
        putRaw(x + 1, y + 2, z, Mat.black)
    }

    /// Panneau d'alarme 1 x 4 x 3 plaqué sur un mur est/ouest.
    func alarmPanelX(_ x: Int, _ y: Int, _ z: Int) {
        fill(x, x, y, y + 3, z, z + 2, Mat.alarm)
        putRaw(x, y + 2, z + 1, Mat.black)
    }

    /// Tableau plat contre un mur nord/sud, cadre woodDark.
    func paintingZ(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int,
                           _ z: Int, _ canvas: UInt8) {
        fill(x0, x1, y0, y1, z, z, Mat.woodDark)
        if x1 - x0 >= 2 && y1 - y0 >= 2 {
            fill(x0 + 1, x1 - 1, y0 + 1, y1 - 1, z, z, canvas)
        }
    }

    /// Tableau plat contre un mur est/ouest.
    func paintingX(_ z0: Int, _ z1: Int, _ y0: Int, _ y1: Int,
                           _ x: Int, _ canvas: UInt8) {
        fill(x, x, y0, y1, z0, z1, Mat.woodDark)
        if z1 - z0 >= 2 && y1 - y0 >= 2 {
            fill(x, x, y0 + 1, y1 - 1, z0 + 1, z1 - 1, canvas)
        }
    }

    /// Plante en pot : pot terracotta + feuillage.
    func plant(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x, x + 3, baseY, baseY + 3, z, z + 3, Mat.terracotta)
        fill(x, x + 3, baseY + 4, baseY + 4, z, z + 3, Mat.dirt)
        sphere(x + 1, baseY + 9, z + 1, 4, Mat.leaves)
        fill(x + 1, x + 2, baseY + 5, baseY + 7, z + 1, z + 2, Mat.trunk)
    }

    /// Table rectangulaire : plateau + 4 pieds.
    func table(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                       _ baseY: Int, _ topY: Int, _ m: UInt8) {
        fill(x0, x1, topY - 1, topY, z0, z1, m)
        fill(x0 + 1, x0 + 2, baseY, topY - 2, z0 + 1, z0 + 2, Mat.woodDark)
        fill(x1 - 2, x1 - 1, baseY, topY - 2, z0 + 1, z0 + 2, Mat.woodDark)
        fill(x0 + 1, x0 + 2, baseY, topY - 2, z1 - 2, z1 - 1, Mat.woodDark)
        fill(x1 - 2, x1 - 1, baseY, topY - 2, z1 - 2, z1 - 1, Mat.woodDark)
    }

    /// Chaise 5 x 5, dossier du côté `back` (0 nord, 1 sud, 2 ouest, 3 est).
    func chair(_ x: Int, _ z: Int, _ baseY: Int, _ back: Int, _ m: UInt8) {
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
    func sofaX(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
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
    func bookshelfZ(_ x0: Int, _ x1: Int, _ baseY: Int, _ z: Int) {
        fill(x0, x1, baseY, baseY + 21, z, z + 2, Mat.woodDark)
        var shelfY = baseY + 2
        while shelfY < baseY + 20 {
            fill(x0 + 1, x1 - 1, shelfY, shelfY + 3, z, z + 2, Mat.books)
            shelfY += 6
        }
    }

    /// Bibliothèque contre un mur est/ouest (profondeur 3 en x).
    func bookshelfX(_ z0: Int, _ z1: Int, _ baseY: Int, _ x: Int) {
        fill(x, x + 2, baseY, baseY + 21, z0, z1, Mat.woodDark)
        var shelfY = baseY + 2
        while shelfY < baseY + 20 {
            fill(x, x + 2, shelfY, shelfY + 3, z0 + 1, z1 - 1, Mat.books)
            shelfY += 6
        }
    }

    /// Armoire / commode simple avec portes marquées.
    func wardrobeZ(_ x0: Int, _ x1: Int, _ baseY: Int, _ z: Int,
                           _ depth: Int, _ height: Int) {
        fill(x0, x1, baseY, baseY + height, z, z + depth - 1, Mat.wood)
        let mid = (x0 + x1) / 2
        fill(mid, mid, baseY + 1, baseY + height - 1, z + depth - 1, z + depth - 1,
             Mat.woodDark)
        fill(x0, x1, baseY + height, baseY + height, z, z + depth - 1, Mat.woodDark)
    }

    /// Lit double 14 x 22, tête au nord (z0), couverture colorée.
    func bed(_ x: Int, _ z: Int, _ baseY: Int, _ blanket: UInt8) {
        fill(x, x + 13, baseY, baseY + 3, z, z + 21, Mat.woodDark)   // sommier
        fill(x, x + 13, baseY + 4, baseY + 5, z, z + 21, Mat.white)  // matelas
        fill(x, x + 13, baseY + 6, baseY + 6, z + 7, z + 21, blanket)
        fill(x + 1, x + 5, baseY + 6, baseY + 7, z + 1, z + 5, Mat.white)
        fill(x + 8, x + 12, baseY + 6, baseY + 7, z + 1, z + 5, Mat.white)
        fill(x, x + 13, baseY, baseY + 11, z, z + 1, Mat.woodDark)   // tête
    }

    /// Lustre : tige depuis le plafond + couronne dorée.
    func chandelier(_ x: Int, _ z: Int, _ ceilingY: Int) {
        fill(x, x, ceilingY - 6, ceilingY, z, z, Mat.black)
        fill(x - 4, x + 4, ceilingY - 8, ceilingY - 7, z - 1, z + 1, Mat.gold)
        fill(x - 1, x + 1, ceilingY - 8, ceilingY - 7, z - 4, z + 4, Mat.gold)
        putRaw(x - 4, ceilingY - 6, z, Mat.yellow)
        putRaw(x + 4, ceilingY - 6, z, Mat.yellow)
        putRaw(x, ceilingY - 6, z - 4, Mat.yellow)
        putRaw(x, ceilingY - 6, z + 4, Mat.yellow)
    }

    /// Arbre : tronc + deux sphères de feuillage.
    func tree(_ x: Int, _ z: Int, baseY: Int = World.groundY + 1) {
        fill(x - 1, x + 1, baseY, baseY + 21, z - 1, z + 1, Mat.trunk)
        fill(x - 2, x + 2, baseY, baseY + 3, z - 2, z + 2, Mat.trunk)
        sphere(x, baseY + 31, z, 13, Mat.leaves)
        sphere(x + 7, baseY + 25, z + 5, 9, Mat.leaves)
        sphere(x - 7, baseY + 26, z - 5, 8, Mat.leaves)
        // Quelques fruits rouges dans le feuillage bas.
        for _ in 0..<14 {
            let fx = x + Int(nextRandom() * 21) - 10
            let fy = baseY + 23 + Int(nextRandom() * 12)
            let fz = z + Int(nextRandom() * 21) - 10
            if buildVoxel(fx, fy, fz) == Mat.leaves {
                putRaw(fx, fy, fz, Mat.red)
            }
        }
    }

    /// Lampadaire de rue / jardin.
    func lampPost(_ x: Int, _ z: Int, _ baseY: Int) {
        fill(x, x + 1, baseY, baseY + 24, z, z + 1, Mat.black)
        fill(x - 1, x + 2, baseY + 25, baseY + 27, z - 1, z + 2, Mat.yellow)
        fill(x - 1, x + 2, baseY + 28, baseY + 28, z - 1, z + 2, Mat.black)
    }

    /// Caisse en bois avec renforts (variante 2 et garage).
    func crate(_ x: Int, _ y: Int, _ z: Int, _ size: Int) {
        fill(x, x + size - 1, y, y + size - 1, z, z + size - 1, Mat.wood)
        fill(x, x + size - 1, y + size - 1, y + size - 1, z, z, Mat.woodDark)
        fill(x, x + size - 1, y + size - 1, y + size - 1,
             z + size - 1, z + size - 1, Mat.woodDark)
        fill(x, x, y, y + size - 1, z, z, Mat.woodDark)
        fill(x + size - 1, x + size - 1, y, y + size - 1, z, z, Mat.woodDark)
    }

    // MARK: - Construction du domaine

    /// Point d'entrée historique : construit la Villa Côtière
    /// 160 x 128 m (voir VillaCotiereEstate.swift).
    func buildVilla(variant: Int) {
        buildVillaCotiereEstate(variant: variant)
    }
}
