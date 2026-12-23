import UIKit
import MetalKit
import UniformTypeIdentifiers
import simd

// MARK: - Définitions

enum Screen {
    case menu, missions, help, playing, paused, ended
    case mapList, editor
    case pc, loading, shop
}

enum GameMode: Equatable {
    case story(mission: Int)   // 1...3 (ancienne Villa)
    case sandbox
    case customMission         // test mission d'une map joueur
    case customSandbox         // test sandbox d'une map joueur
    case hub                   // Hangar Côtier (campagne Cap-Saphir)
    case contract(id: String)  // contrat Partie 1
    case openWorld             // Cap-Saphir, actes I à III
    case transition            // corniche, skyline HLOD
}

enum ToolKind: Int {
    case sledge, torch, knife, pistol, revolver, autoPistol, charge, rocket
    case matConcrete, matWood, matBrick, matGlass

    var name: String {
        switch self {
        case .sledge: return "Masse"
        case .torch: return "Chalumeau"
        case .knife: return "Couteau"
        case .pistol: return "Pistolet 9 mm"
        case .revolver: return "Revolver lourd"
        case .autoPistol: return "Pistolet mitrailleur"
        case .charge: return "Explosif"
        case .rocket: return "Lance-roquettes"
        case .matConcrete: return "Béton"
        case .matWood: return "Bois"
        case .matBrick: return "Brique"
        case .matGlass: return "Verre"
        }
    }


    /// Libellé sous l'icône de la barre d'outils : nom entier,
    /// jamais tronqué. « Lance-roquettes » passe sur deux lignes
    /// plutôt que d'être raccourci ou de déborder de sa case 50 pt.
    var shortName: String {
        switch self {
        case .sledge: return "Masse"
        case .torch: return "Chalumeau"
        case .knife: return "Couteau"
        case .pistol: return "Pistolet"
        case .revolver: return "Revolver"
        case .autoPistol: return "Pistolet\nmitrailleur"
        case .charge: return "Explosif"
        case .rocket: return "Lance-\nroquettes"
        case .matConcrete: return "Béton"
        case .matWood: return "Bois"
        case .matBrick: return "Brique"
        case .matGlass: return "Verre"
        }
    }

    var actionLabel: String {
        switch self {
        case .sledge: return "Casser"
        case .torch: return "Couper"
        case .knife: return "Trancher"
        case .pistol, .revolver, .autoPistol: return "Tirer"
        case .charge: return "Poser"
        case .rocket: return "Tirer"
        case .matConcrete, .matWood, .matBrick, .matGlass: return "Construire"
        }
    }

    var isPistol: Bool {
        self == .pistol || self == .revolver || self == .autoPistol
    }
    var magazineSize: Int {
        switch self {
        case .pistol: return 12
        case .revolver: return 6
        case .autoPistol: return 24
        default: return 0
        }
    }
    var shotCooldown: Float {
        switch self {
        case .pistol: return 0.28
        case .revolver: return 0.75
        case .autoPistol: return 0.09
        default: return 0.3
        }
    }
    var shotDamage: Float {
        switch self {
        case .pistol: return 34
        case .revolver: return 85
        case .autoPistol: return 22
        default: return 0
        }
    }
    var reloadTime: Float {
        switch self {
        case .revolver: return 1.6
        case .autoPistol: return 1.2
        default: return 0.9
        }
    }

    var material: UInt8? {
        switch self {
        case .matConcrete: return Mat.concrete
        case .matWood: return Mat.wood
        case .matBrick: return Mat.brick
        case .matGlass: return Mat.glass
        default: return nil
        }
    }
}

struct MissionDef {
    var title: String
    var subtitle: String
    var requiredLoot: Int
    var timeLimit: Float
    var cameraCount: Int
    var variant: Int
    var daylight: Float
    var rewardText: String
}

struct ChargeState {
    var pos: SIMD3<Float>
    var timer: Float
    var beepTimer: Float
    /// Normale de la surface de pose : oriente le modèle détaillé
    /// (écran vers l'extérieur) sur mur, sol ou plafond.
    var normal: SIMD3<Float> = SIMD3(0, 1, 0)
}

struct RocketState {
    var pos: SIMD3<Float>
    var vel: SIMD3<Float>
    var life: Float
}


// MARK: - Direction artistique « Plan de casse »

/// Palette unique de l'interface : encre plate, blanc papier, orange
/// sécurité, neutres acier. Le rouge `alert` est le seul écart, réservé
/// au danger fonctionnel (alarme, détection critique, munitions vides).
enum PlanPalette {
    static let ink = UIColor(red: 0.043, green: 0.051, blue: 0.055, alpha: 1)       // #0B0D0E
    static let inkPanel = UIColor(red: 0.043, green: 0.051, blue: 0.055, alpha: 0.94)
    static let inkSoft = UIColor(red: 0.082, green: 0.094, blue: 0.102, alpha: 0.94) // #15181A
    static let paper = UIColor(red: 0.957, green: 0.957, blue: 0.941, alpha: 1)     // #F4F4F0
    static let line = UIColor(red: 0.957, green: 0.957, blue: 0.941, alpha: 0.72)
    static let faint = UIColor(red: 0.957, green: 0.957, blue: 0.941, alpha: 0.28)
    static let steel = UIColor(red: 0.541, green: 0.573, blue: 0.600, alpha: 1)     // #8A9299
    static let darkSteel = UIColor(red: 0.165, green: 0.184, blue: 0.200, alpha: 1) // #2A2F33
    static let orange = UIColor(red: 1.0, green: 0.353, blue: 0.0, alpha: 1)        // #FF5A00
    static let alert = UIColor(red: 0.902, green: 0.180, blue: 0.141, alpha: 1)     // #E62E24
}

/// Fond de feuille de plan : grille fine, lignes maîtresses, croix de
/// repérage et lignes de cote aux bords. Purement décoratif.
final class PlanGridView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override func draw(_ rect: CGRect) {
        let step: CGFloat = 44
        let minor = UIBezierPath()
        let major = UIBezierPath()
        var x = step
        var index = 1
        while x < rect.width {
            let path = index % 4 == 0 ? major : minor
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: rect.height))
            x += step
            index += 1
        }
        var y = step
        index = 1
        while y < rect.height {
            let path = index % 4 == 0 ? major : minor
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: rect.width, y: y))
            y += step
            index += 1
        }
        minor.lineWidth = 0.5
        PlanPalette.paper.withAlphaComponent(0.055).setStroke()
        minor.stroke()
        major.lineWidth = 0.75
        PlanPalette.paper.withAlphaComponent(0.11).setStroke()
        major.stroke()

        // Lignes de cote haut et gauche, avec traits d'extrémité.
        let cote = UIBezierPath()
        let inset: CGFloat = 26
        cote.move(to: CGPoint(x: inset, y: inset))
        cote.addLine(to: CGPoint(x: rect.width - inset, y: inset))
        cote.move(to: CGPoint(x: inset, y: inset))
        cote.addLine(to: CGPoint(x: inset, y: rect.height - inset))
        var tickX = inset
        while tickX <= rect.width - inset {
            cote.move(to: CGPoint(x: tickX, y: inset - 5))
            cote.addLine(to: CGPoint(x: tickX, y: inset + 5))
            tickX += step * 2
        }
        var tickY = inset
        while tickY <= rect.height - inset {
            cote.move(to: CGPoint(x: inset - 5, y: tickY))
            cote.addLine(to: CGPoint(x: inset + 5, y: tickY))
            tickY += step * 2
        }
        cote.lineWidth = 1
        PlanPalette.paper.withAlphaComponent(0.30).setStroke()
        cote.stroke()

        // Croix de repérage aux intersections maîtresses.
        let crosses = UIBezierPath()
        var cx = step * 4
        while cx < rect.width {
            var cy = step * 4
            while cy < rect.height {
                crosses.move(to: CGPoint(x: cx - 6, y: cy))
                crosses.addLine(to: CGPoint(x: cx + 6, y: cy))
                crosses.move(to: CGPoint(x: cx, y: cy - 6))
                crosses.addLine(to: CGPoint(x: cx, y: cy + 6))
                cy += step * 4
            }
            cx += step * 4
        }
        crosses.lineWidth = 1
        PlanPalette.orange.withAlphaComponent(0.35).setStroke()
        crosses.stroke()
    }
}

/// Bouton-annotation de plan : angle droit, filet fin, états francs.
/// Primaire = aplat orange / texte encre ; pressé = inversion ;
/// désactivé (verrouillé) = encre douce / texte acier, sans fondu.
final class PlanButton: UIButton {
    var isPrimary = false { didSet { applyPlanStyle() } }

    override var isHighlighted: Bool { didSet { applyPlanStyle() } }
    override var isEnabled: Bool { didSet { applyPlanStyle() } }

    func applyPlanStyle() {
        layer.cornerRadius = 0
        layer.shadowOpacity = 0
        if !isEnabled {
            backgroundColor = PlanPalette.inkSoft
            layer.borderWidth = 1
            layer.borderColor = PlanPalette.faint.cgColor
            setTitleColor(PlanPalette.steel, for: .normal)
            setTitleColor(PlanPalette.steel, for: .disabled)
        } else if isHighlighted {
            backgroundColor = isPrimary ? PlanPalette.paper : PlanPalette.orange
            layer.borderWidth = 2
            layer.borderColor = PlanPalette.paper.cgColor
            setTitleColor(PlanPalette.ink, for: .normal)
            setTitleColor(PlanPalette.ink, for: .highlighted)
        } else if isPrimary {
            backgroundColor = PlanPalette.orange
            layer.borderWidth = 2
            layer.borderColor = PlanPalette.paper.cgColor
            setTitleColor(PlanPalette.ink, for: .normal)
        } else {
            backgroundColor = PlanPalette.inkSoft
            layer.borderWidth = 1
            layer.borderColor = PlanPalette.line.cgColor
            setTitleColor(PlanPalette.paper, for: .normal)
        }
    }
}

// MARK: - Contrôleur principal

final class GameViewController: UIViewController, MTKViewDelegate {

    // Monde / rendu / son
    private let world = World()
    private var renderer: Renderer?
    private let sound = SoundEngine()
    private var mtkView: MTKView!

    // État général
    private var screen: Screen = .menu
    private var mode: GameMode = .sandbox
    private var lastFrameTime: CFTimeInterval = 0
    private var elapsed: Float = 0
    private var renderScale: CGFloat = 1.15
    private var frameTimeEMA: Float = 1.0 / 60.0
    private var framesSinceScaleCheck = 0
    // Menu dev (pause + bouton menu) : fermé par défaut, réglages
    // persistés, aucun effet sur progression/sauvegardes.
    private var devFPSEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "vm.devFPS") }
        set { UserDefaults.standard.set(newValue, forKey: "vm.devFPS") }
    }
    private var devUnlockTools: Bool {
        get { UserDefaults.standard.bool(forKey: "vm.devUnlockTools") }
        set { UserDefaults.standard.set(newValue, forKey: "vm.devUnlockTools") }
    }
    /// Mini-map du coin : activée par défaut (demandée), toggle
    /// dev persistant, clé absente = oui.
    private var devMiniMapEnabled: Bool {
        get {
            UserDefaults.standard.object(forKey: "vm.devMiniMap")
                as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue,
                                      forKey: "vm.devMiniMap")
        }
    }
    private var devForcedTier: Int {
        get { UserDefaults.standard.object(forKey: "vm.devTier") as? Int ?? -1 }
        set { UserDefaults.standard.set(newValue, forKey: "vm.devTier") }
    }
    private var devLabel: UILabel!
    private var devMenuButton: UIButton?
    private var devWorstFrame: Float = 0
    private var lastBrickCapRefusals = 0
    private var devFrameWindow: [Float] = []
    private var devLabelTimer = 0
    private var devButtons: [UIButton] = []
    private var devLayoutView: DevLayoutEditorView!
    private var devLayoutDocument = DevLayoutStore.loadDraft()
    private var devLayoutImportPending = false
    private var devLayoutMenuButton: UIButton?
    private var devLayoutPauseButton: UIButton?
    /// Map dev vide active sur cet appareil seulement :
    /// sélection dev confirmée = map officielle effacée après
    /// sauvegarde automatique, jusqu'à restauration explicite.
    private var devBlankMapActive: Bool {
        UserStorage.devBlankMapActive
    }
    private var miniMapView: MiniMapView!
    private var miniMapTimer: Float = 1
    private var miniMapRadius: Float = 140

    // Joueur
    private var playerPos = SIMD3<Float>(8.0, World.groundMeters, 41.0)   // pieds, mètres
    private var playerVel = SIMD3<Float>(0, 0, 0)
    private var yaw: Float = 0
    private var pitch: Float = 0
    private var onGround = false
    private var health: Float = 100
    /// Respiration sous l'eau : 18 s, dégâts ensuite.
    private var breath: Float = 18
    private var wasInWater = false
    private var splashTimer: Float = 0
    private var bobPhase: Float = 0
    private var shake: Float = 0
    private var menuOrbit: Float = 0

    // Mission en cours
    private var mission: MissionDef?
    private var alarmTriggered = false
    private var timeLeft: Float = 0
    private var detection: Float = 0
    private var detectingCamera = false
    private var lootTaken = 0
    private var money = 0
    private var alarmBeepTimer: Float = 0
    private var hintTimer: Float = 0
    private var daylight: Float = 1
    // Ambiance : intérieur/extérieur lissé (audio feutré sous un
    // toit), niveau de feu de proximité, motes en suspension, pas.
    private var interiorFactor: Float = 0
    private var interiorTarget: Float = 0
    private var interiorTimer: Float = 0
    private var fireLevel: Float = 0
    private var moteTimer: Float = 0
    private var stepDistance: Float = 0

    // Outils
    private var slots: [ToolKind] = [.sledge, .torch]
    private var selectedSlot = 0
    private var chargeAmmo = 0
    private var rocketAmmo = 0
    private var bulletAmmo = 0
    private var magazine: [ToolKind: Int] = [:]
    private var reloadTimer: Float = 0
    private var people: [PersonState] = []
    private var peopleSpawnTimer: Float = 0
    private var civilianSpawnTimer: Float = 0
    private var actionHeld = false
    /// Porte visée à portée d'interaction (rafraîchie avec le
    /// viseur) : le bouton d'action devient OUVRIR/FERMER.
    private var aimedDoorIndex: Int? = nil
    /// L'appui courant a actionné une porte : l'outil ne doit pas
    /// partir en plus tant que le doigt reste posé.
    private var doorActionConsumedHold = false
    private var actionCooldown: Float = 0
    private var swingTimer: Float = 0
    /// Durée totale du geste en cours : la phase d'animation se
    /// calcule en proportion, chaque outil a son propre tempo
    /// (masse ample, pose de cube vive) sans désynchroniser le groupe.
    private var swingDuration: Float = 0.25
    private var torchSoundTimer: Float = 0
    private var torchHapticTimer: Float = 0
    private var charges: [ChargeState] = []
    private var rockets: [RocketState] = []
    private var particles: [Particle] = []
    private var rubbleChunks: [RubbleChunk] = []
    private var pendingDeposits: [(center: SIMD3<Float>, material: UInt8, count: Int)] = []
    private var equipTimer: Float = 0
    private var recoilTimer: Float = 0
    private var hitmarkerTimer: Float = 0
    private var crosshairTimer: Float = 0
    private var torchAccumulator: Float = 0
    private var lookSway = SIMD2<Float>(0, 0)
    private let impactHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let selectionHaptic = UISelectionFeedbackGenerator()
    private var collapseTimer: Float = -1
    private var explosionFlash: (pos: SIMD3<Float>, timer: Float)?

    // Tactile
    private var joystickTouch: UITouch?
    private var joystickOrigin = CGPoint.zero
    private var joystickVector = CGPoint.zero
    private var lookTouch: UITouch?
    private var lookLast = CGPoint.zero

    // Véhicules conduisibles
    private var drivingIndex: Int? = nil
    private var gasHeld = false
    private var brakeHeld = false
    private var handbrakeHeld = false
    private var camYawOffset: Float = 0
    private var camPitchOffset: Float = 0
    // Caméra conduite : première personne obligatoire, œil du
    // conducteur dans l'habitacle. Aucun mode troisième
    // personne, aucun toggle. Regard libre tactile borné
    // (angles morts gérables), retour progressif devant.
    private var driveCamFovBoost: Float = 0
    private var engineSoundTimer: Float = 0
    private var vehiclePromptButton: UIButton!
    private var handbrakeButton: UIButton!
    private var vehicleHUDLabel: UILabel!

    // Progression persistante
    private var unlockedMission: Int {
        get { max(1, UserDefaults.standard.integer(forKey: "vm.unlockedMission")) }
        set { UserDefaults.standard.set(newValue, forKey: "vm.unlockedMission") }
    }

    private let missions: [MissionDef] = [
        MissionDef(title: "Mission 1 — Lever du soleil",
                   subtitle: "Vole 3 tableaux de la Villa Côtière. Alarmes filaires, 3 caméras. Fuite par la mer, 120 s.",
                   requiredLoot: 3, timeLimit: 120, cameraCount: 3, variant: 0,
                   daylight: 0.78, rewardText: "Débloque : explosifs à poser"),
        MissionDef(title: "Mission 2 — Collectionneur",
                   subtitle: "Vole 4 tableaux, du poste de garde au sauna. 6 caméras. Fuite par la mer, 110 s.",
                   requiredLoot: 4, timeLimit: 110, cameraCount: 6, variant: 1,
                   daylight: 0.55, rewardText: "Débloque : lance-roquettes"),
        MissionDef(title: "Mission 3 — Nuit de gala",
                   subtitle: "Vole 5 tableaux de nuit dans toute la Villa Côtière. 10 caméras. 100 s chrono.",
                   requiredLoot: 5, timeLimit: 100, cameraCount: 10, variant: 2,
                   daylight: 0.15, rewardText: "La villa n'aura plus de secret pour toi")
    ]

    // Campagne Cap-Saphir
    private let campaign = CampaignStore()
    private var pcView: CampaignPCView!
    private var physicalShopView: PhysicalShopView!
    private var voxelBodies: [VoxelBody] = []
    private var bloodTrail: [BloodTrailMark] = []
    private var deliveryTimer: Float = 0
    private var residencyTimer: Float = 0
    /// Chunks streamés dont le delta disque est à jour.
    private var persistedStreamChunks: Set<World.ChunkCoord> = []
    private var suppressNextDeltaSave = false
    struct TemporaryBarrage {
        var cells: [(x: Int, y: Int, z: Int,
                     previous: UInt8, placed: UInt8)]
        var timer: Float
    }
    private var temporaryBarrages: [TemporaryBarrage] = []
    private var barrageCooldown: Float = 0
    private var loadingView: CampaignLoadingView!
    private var interactPromptButton: UIButton!
    private var alertLabel: UILabel!
    private var currentContract: ContractDef?
    private var contractObjectives: [CampaignObjective] = []
    private var objectiveIndex = 0
    private var objectiveBaseLoot = 0
    private var attemptID = ""
    private var attemptStartTime: Float = 0
    private var alertLevel = 0
    private var alertHeat: Float = 0
    private var alertDecayTimer: Float = 0
    private var policeSpawnTimer: Float = 0
    private var policeLastKnownPos: SIMD3<Float>? = nil
    private var policeLastKnownVel: SIMD3<Float> = .zero
    private var policeLastContactAge: Float = 999
    private var policeSearchTimer: Float = 0
    private var policePerceptionTimer: Float = 0
    private var policePerceptionCursor: Int = 0
    private var policeNextID: Int = 1
    private var policeCrimeCooldown: Float = 0
    private var preserveAlertOnLoad = false
    private var chunkWindow = ChunkWindow()
    private var pristineHashes: [UInt16] = []
    private var pristineKind = ""
    private var loadingSteps: [(label: String, work: () -> Void)] = []
    private var loadingStepIndex = 0
    private var loadingProfile: [(label: String, seconds: Double)] = []
    private var loadingStartedAt: Double = 0
    private var loadingUploadWaitStartedAt: Double = 0
    private var pristineSnapshotForCache:
        World.PristineSnapshot? = nil
    private var pristineCacheKind = ""
    private var loadingTitle = ""
    private var loadingObjective = ""
    private var pendingSpawnYaw: Float = 0
    private var objectiveOverride: String?
    private var dronePos = SIMD3<Float>(0, 12, 0)
    private var raceStartTime: Float = -1

    // UI
    private var menuView: UIView!
    private var missionView: UIView!
    private var helpView: UIView!
    private var pauseView: UIView!
    private var endView: UIView!
    private var missionButtons: [UIButton] = []
    private var endTitleLabel: UILabel!
    private var endBodyLabel: UILabel!
    private var nextMissionButton: UIButton!
    private var pauseSandboxStack: UIStackView!
    private var pauseCampaignStack: UIStackView!
    private var pauseBarrageButton: UIButton!
    private var pauseEditorButton: UIButton!
    private var pauseHQButton: UIButton!
    private var endStayButton: UIButton!
    private var endEditorButton: UIButton!

    // Créateur de map
    private var mapListView: UIView!
    private var mapListStack: UIStackView!
    private var mapCountLabel: UILabel!
    private var editorElements: [UIView] = []
    private var editorTopBar: UIView!
    private var editorBottomBar: UIView!
    private var editorObjectsBar: UIView!
    private var editorMenuView: UIView!
    private var editorStatusLabel: UILabel!
    private var editorToolButtons: [UIButton] = []
    private var editorMaterialButtons: [UIButton] = []
    private var editorBrushButtons: [UIButton] = []
    private var editorObjectTypeButtons: [UIButton] = []
    private var editorSelectedLabel: UILabel!
    private var editorValidationLabel: UILabel!
    private var editorSettingsLabel: UILabel!
    private var editorTestMissionButton: UIButton!
    private var editorTestSandboxButton: UIButton!
    private var editorUndoButton: UIButton!
    private var editorRedoButton: UIButton!
    private var editorActionButton: UIButton!
    private var currentMapMeta: CustomMapMeta?
    private var editorTool: EditorTool = .build
    private var editorMaterial: UInt8 = Mat.brick
    private var editorBrushIndex = 2
    private var editorObjectType: EditorObjectType = .loot
    private var editorSelection: EditorSelection?
    private var editorCamPos = SIMD3<Float>(35.2, 6, 43)
    private var editorSavedCamPos = SIMD3<Float>(35.2, 6, 43)
    private var editorSavedYaw: Float = 0
    private var editorSavedPitch: Float = 0
    private var editorDirty = false
    private var editorAutosaveTimer: Float = 0
    private var editorStatusTimer: Float = 0
    private var editorActionHeld = false
    private var editorBrushCooldown: Float = 0
    private var editorStroke: [Int: EditorVoxelChange] = [:]
    private var editorUndoStack: [EditorUndoEntry] = []
    private var editorRedoStack: [EditorUndoEntry] = []
    private var editorVerticalInput: Float = 0
    private var editorMenuOpen = false
    /// Instantané VMM1 de la map avant test : le test détruit une
    /// copie, le retour édition recharge cet instantané intact.
    private var editorSnapshotData: Data?

    private var hudElements: [UIView] = []
    private var objectiveLabel: UILabel!
    private var timerLabel: UILabel!
    private var moneyLabel: UILabel!
    private var toastLabel: UILabel!
    private var healthFill: UIView!
    private var healthFillWidth: NSLayoutConstraint!
    private var detectionBar: UIView!
    private var detectionFill: UIView!
    private var detectionFillWidth: NSLayoutConstraint!
    private var alarmBorder: UIView!
    private var joystickBase: UIView!
    private var joystickKnob: UIView!
    private var actionButton: UIButton!
    private var jumpButton: UIButton!
    private var pauseButton: UIButton!
    private var hotbarStack: UIStackView!
    private var hotbarButtons: [UIButton] = []
    private var hotbarBadges: [UILabel] = []
    private var hotbarLocks: [UILabel] = []
    private var hotbarNameLabels: [UILabel] = []
    private var hotbarIconViews: [UIImageView] = []
    /// Jauge d'état (fond + remplissage + graduations), affichée
    /// seulement quand la santé n'est pas pleine.
    private var healthViews: [UIView] = []
    private var crosshairTicks: [UIView] = []
    private var crosshairDot: UIView!
    private var hitmarkerLabel: UILabel!

    /// iPad (ex. iPad 9 / A13) : interface agrandie, rendu plus prudent.
    private var isPad: Bool { traitCollection.userInterfaceIdiom == .pad }
    private var uiScale: CGFloat { isPad ? 1.35 : 1 }
    /// Échelle du HUD en jeu, plus sobre que celle des menus : sur
    /// iPad le HUD ne doit pas grossir comme un panneau de menu.
    private var hudScale: CGFloat { isPad ? 1.15 : 1 }
    private var healthBarWidth: CGFloat { 76 * hudScale }
    private var detectionBarWidth: CGFloat { 140 * hudScale }
    private var joystickSize: CGFloat { 88 * hudScale }
    private var joystickKnobSize: CGFloat { 40 * hudScale }

    private let accent = PlanPalette.orange
    private let panelColor = PlanPalette.inkPanel

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    // MARK: Cycle de vie

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PlanPalette.ink
        view.isMultipleTouchEnabled = true

        mtkView = MTKView(frame: view.bounds)
        mtkView.isMultipleTouchEnabled = true
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.depthStencilPixelFormat = .depth32Float
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.autoResizeDrawable = false
        mtkView.delegate = self
        mtkView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mtkView)
        NSLayoutConstraint.activate([
            mtkView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mtkView.topAnchor.constraint(equalTo: view.topAnchor),
            mtkView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        // A13 (iPad 9) plus faible que l'A15 de l'iPhone 13 et écran plus
        // grand : on démarre plus bas, l'adaptation fera le reste.
        renderScale = isPad ? 1.0 : 1.6

        // World.init a déjà construit la Villa : pas de double
        // build au boot (Phase 0).
        renderer = Renderer(mtkView: mtkView, world: world)
        renderer?.setForcedTier(devForcedTier)

        buildHUD()
        buildMenu()
        buildMissionSelect()
        buildHelp()
        buildPause()
        buildEnd()
        buildMapList()
        buildEditor()
        buildCampaignUI()
        buildDevLayoutEditor()
        UserStorage.ensureDirectories()
        if devBlankMapActive {
            // Map vide persistante : même le fond du menu ne
            // fait pas réapparaître la map officielle.
            world.buildDevBlankMap()
            playerPos = world.spawn
            daylight = 0.78
        }
        refreshDevLayoutButtons()
        showScreen(.menu)
        // Game Center gracieux : échec silencieux sans
        // capability/compte, jamais de blocage du menu.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            [weak self] in
            guard let self = self else { return }
            GameCenterService.shared.authenticate(
                presenting: self) { ok in
                if ok {
                    GameCenterService.shared.syncProgress(
                        state: self.campaign.state)
                }
            }
        }

        let link = CADisplayLink(target: self, selector: #selector(frameTick(_:)))
        link.add(to: .main, forMode: .common)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        if size.width > 0 && size.height > 0 {
            mtkView.drawableSize = CGSize(width: size.width * renderScale,
                                          height: size.height * renderScale)
        }
        // Position « home » du joystick recalculée pour la taille réelle
        // de l'écran (la frame initiale était fausse sur grand écran iPad).
        if joystickTouch == nil, joystickBase != nil {
            let home = joystickHome
            moveJoystickUI(to: home, knob: home)
        }
    }

    private var joystickHome: CGPoint {
        // En édition, le joystick remonte au-dessus de la palette.
        let bottomLift: CGFloat = screen == .editor ? 118 * hudScale : 18
        return CGPoint(x: view.safeAreaInsets.left + 18 + joystickSize / 2,
                y: view.bounds.height - view.safeAreaInsets.bottom
                    - bottomLift - joystickSize / 2)
    }

    @objc private func frameTick(_ link: CADisplayLink) {
        if lastFrameTime == 0 { lastFrameTime = link.timestamp }
        var dt = Float(link.timestamp - lastFrameTime)
        lastFrameTime = link.timestamp
        dt = min(max(dt, 0.001), 0.05)
        frameTimeEMA = frameTimeEMA * 0.95 + dt * 0.05
        devFrameWindow.append(dt)
        if devFrameWindow.count > 120 { devFrameWindow.removeFirst() }
        devWorstFrame = devFrameWindow.max() ?? dt
        devLabelTimer += 1
        if devLabelTimer >= 15 {
            devLabelTimer = 0
            updateDevLabel(dt: dt)
        }
        adaptResolution()
        update(dt: dt)
        mtkView.setNeedsDisplay()
    }

    private func adaptResolution() {
        // Scaler recouplé au temps GPU mesuré, pas au dt mural
        // VSync : descente rapide si EMA > 17 ms, remontée lente
        // seulement si EMA < 12,5 ms durablement. Objectif
        // X1.60 fixe, filet thermique ensuite, anti bonds 30/60.
        framesSinceScaleCheck += 1
        let gpuMs = renderer?.devStats.gpuMs ?? 0
        let minScale: CGFloat = isPad ? 0.5 : 0.75
        let maxScale: CGFloat = isPad ? 1.1 : 1.6
        if gpuMs > 17 && framesSinceScaleCheck >= 30
            && renderScale > minScale {
            framesSinceScaleCheck = 0
            renderScale = max(minScale, renderScale - 0.1)
            view.setNeedsLayout()
        } else if gpuMs > 0 && gpuMs < 12.5
            && framesSinceScaleCheck >= 240
            && renderScale < maxScale {
            framesSinceScaleCheck = 0
            renderScale = min(maxScale, renderScale + 0.05)
            view.setNeedsLayout()
        }
    }

    // MARK: - Construction UI (« Plan de casse »)
    //
    // Direction artistique : fond encre plate, lignes blanches fines
    // comme un plan d'architecte, un seul accent orange sécurité,
    // typographie monospace en capitales, angles droits partout.
    // Zéro dégradé, zéro ombre molle, zéro effet verre, zéro emoji.
    // Boutons = annotations de plan numérotées, barre d'outils =
    // cartouche technique, objectif = cote. Seule exception couleur :
    // le rouge fonctionnel, réservé au danger immédiat (alarme,
    // détection critique, santé basse, action impossible).

    /// Texte d'interface : toujours en capitales (DA plan).
    private func planText(_ s: String) -> String {
        s.uppercased(with: Locale(identifier: "fr_FR"))
    }

    private func makeLabel(_ text: String, size: CGFloat, weight: UIFont.Weight = .semibold,
                           color: UIColor = PlanPalette.paper,
                           align: NSTextAlignment = .center,
                           scale: CGFloat? = nil) -> UILabel {
        let l = UILabel()
        l.font = .monospacedSystemFont(ofSize: size * (scale ?? uiScale), weight: weight)
        l.textColor = color
        l.textAlignment = align
        l.numberOfLines = 0
        l.isUserInteractionEnabled = false
        // Léger crénage d'annotation technique sur les titres.
        let kern: CGFloat = size >= 24 ? 1.4 : (size >= 15 ? 0.6 : 0.3)
        l.attributedText = NSAttributedString(
            string: planText(text),
            attributes: [.font: l.font!, .foregroundColor: color, .kern: kern])
        return l
    }

    /// Bouton-annotation : rectangle franc, filet fin, pastille carrée
    /// à gauche. Primaire = aplat orange sécurité, texte encre.
    private func makeButton(_ title: String, size: CGFloat = 19,
                            primary: Bool = false,
                            align: NSTextAlignment = .center,
                            marker: Bool = true,
                            scale: CGFloat? = nil,
                            minHeight: CGFloat = 44) -> PlanButton {
        let b = PlanButton(type: .custom)
        b.isPrimary = primary
        b.setTitle(planText(title), for: .normal)
        b.titleLabel?.font = .monospacedSystemFont(ofSize: size * (scale ?? uiScale), weight: .bold)
        b.titleLabel?.numberOfLines = 0
        b.titleLabel?.textAlignment = align
        b.contentHorizontalAlignment = align == .left ? .left : .center
        b.contentEdgeInsets = UIEdgeInsets(top: 8, left: marker ? 30 : 12,
                                           bottom: 8, right: 14)
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight * (scale ?? uiScale)).isActive = true
        if marker {
            let square = UIView()
            square.backgroundColor = primary ? PlanPalette.ink : PlanPalette.orange
            square.isUserInteractionEnabled = false
            square.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(square)
            NSLayoutConstraint.activate([
                square.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 11),
                square.centerYAnchor.constraint(equalTo: b.centerYAnchor),
                square.widthAnchor.constraint(equalToConstant: 8 * (scale ?? uiScale)),
                square.heightAnchor.constraint(equalToConstant: 8 * (scale ?? uiScale))
            ])
        }
        b.applyPlanStyle()
        return b
    }

    /// Filet de plan horizontal.
    private func makeRule(color: UIColor = PlanPalette.line,
                          height: CGFloat = 1) -> UIView {
        let v = UIView()
        v.backgroundColor = color
        v.isUserInteractionEnabled = false
        v.heightAnchor.constraint(equalToConstant: height).isActive = true
        return v
    }

    /// Étiquette d'annotation HUD : aplat encre, filet fin, angle droit.
    private func styleTag(_ label: UILabel,
                          border: UIColor = PlanPalette.line) {
        label.backgroundColor = PlanPalette.ink.withAlphaComponent(0.72)
        label.layer.cornerRadius = 0
        label.layer.borderWidth = 1
        label.layer.borderColor = border.cgColor
        label.layer.masksToBounds = true
    }

    private func makeOverlay() -> UIView {
        let v = UIView()
        v.backgroundColor = PlanPalette.ink.withAlphaComponent(0.82)
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        let grid = PlanGridView()
        grid.isUserInteractionEnabled = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(grid)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            v.topAnchor.constraint(equalTo: view.topAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            grid.topAnchor.constraint(equalTo: v.topAnchor),
            grid.bottomAnchor.constraint(equalTo: v.bottomAnchor)
        ])
        // Mentions de cartouche dans les coins de la feuille.
        let mentions: [(String, Bool, Bool)] = [
            ("Plan de casse — ne pas écheller", true, true),
            ("N ↑", false, true),
            ("VM — Villa 01", true, false),
            ("Éch. libre", false, false)
        ]
        for (text, left, top) in mentions {
            let l = makeLabel(text, size: 10, weight: .medium,
                              color: PlanPalette.paper.withAlphaComponent(0.65),
                              align: left ? .left : .right)
            l.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(l)
            NSLayoutConstraint.activate([
                left ? l.leadingAnchor.constraint(
                    equalTo: v.safeAreaLayoutGuide.leadingAnchor, constant: 14)
                     : l.trailingAnchor.constraint(
                    equalTo: v.safeAreaLayoutGuide.trailingAnchor, constant: -14),
                top ? l.topAnchor.constraint(
                    equalTo: v.safeAreaLayoutGuide.topAnchor, constant: 10)
                    : l.bottomAnchor.constraint(
                    equalTo: v.safeAreaLayoutGuide.bottomAnchor, constant: -10)
            ])
        }
        return v
    }

    /// Panneau-cartouche centré : aplat encre, filet blanc, repères
    /// d'angle orange, en-tête technique « VM / PLAN DE CASSE — réf ».
    private func centeredPanel(in overlay: UIView, width: CGFloat,
                               ref: String) -> UIStackView {
        let panel = UIView()
        panel.backgroundColor = PlanPalette.inkPanel
        panel.layer.cornerRadius = 0
        panel.layer.borderWidth = 1.5
        panel.layer.borderColor = PlanPalette.paper.cgColor
        panel.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(panel)
        // Repères d'angle (petits carrés orange centrés sur les coins).
        for (xAttr, yAttr) in [(NSLayoutConstraint.Attribute.leading, NSLayoutConstraint.Attribute.top),
                               (.trailing, .top), (.leading, .bottom), (.trailing, .bottom)] {
            let corner = UIView()
            corner.backgroundColor = PlanPalette.orange
            corner.isUserInteractionEnabled = false
            corner.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(corner)
            NSLayoutConstraint.activate([
                NSLayoutConstraint(item: corner, attribute: .centerX,
                                   relatedBy: .equal, toItem: panel, attribute: xAttr,
                                   multiplier: 1, constant: 0),
                NSLayoutConstraint(item: corner, attribute: .centerY,
                                   relatedBy: .equal, toItem: panel, attribute: yAttr,
                                   multiplier: 1, constant: 0),
                corner.widthAnchor.constraint(equalToConstant: 7),
                corner.heightAnchor.constraint(equalToConstant: 7)
            ])
        }
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 11
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(stack)
        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            panel.widthAnchor.constraint(equalToConstant: min(width * uiScale, max(320, view.bounds.width - 24))),
            panel.topAnchor.constraint(greaterThanOrEqualTo: overlay.topAnchor, constant: 12),
            panel.bottomAnchor.constraint(lessThanOrEqualTo: overlay.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: panel.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -16)
        ])
        // En-tête de cartouche.
        let header = UIStackView()
        header.axis = .horizontal
        header.alignment = .center
        header.addArrangedSubview(makeLabel("VM / Plan de casse", size: 11,
                                            weight: .bold, color: PlanPalette.orange,
                                            align: .left))
        header.addArrangedSubview(makeLabel(ref, size: 11, weight: .medium,
                                            color: PlanPalette.steel, align: .right))
        stack.addArrangedSubview(header)
        stack.addArrangedSubview(makeRule())
        return stack
    }

    private func buildMenu() {
        menuView = makeOverlay()
        let stack = centeredPanel(in: menuView, width: 520, ref: "Réf. 00 — Menu")
        stack.spacing = 9
        stack.addArrangedSubview(makeLabel("Les Ruines de Cap-Saphir", size: 12,
                                           weight: .bold, color: PlanPalette.orange))
        stack.addArrangedSubview(makeLabel("VoxelMouche", size: 40, weight: .black,
                                           color: PlanPalette.paper))
        stack.addArrangedSubview(makeRule(color: PlanPalette.orange, height: 3))
        stack.addArrangedSubview(makeLabel(
            "Sacha Morel, démolisseur. Un syndicat, une ville,\nchaque cratère compte. Casse — ou construis.",
            size: 13, weight: .medium,
            color: PlanPalette.paper.withAlphaComponent(0.88)))
        let story = makeButton("01 / Histoire — Hangar Côtier", size: 18, primary: true, align: .left)
        story.addTarget(self, action: #selector(menuStory), for: .touchUpInside)
        stack.addArrangedSubview(story)
        let creator = makeButton("02 / Créateur de map", size: 17, align: .left)
        creator.addTarget(self, action: #selector(menuCreator), for: .touchUpInside)
        stack.addArrangedSubview(creator)
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 9
        row.distribution = .fillEqually
        let sandbox = makeButton("03 / Sandbox", size: 16, align: .left)
        sandbox.addTarget(self, action: #selector(menuSandbox), for: .touchUpInside)
        let help = makeButton("04 / Aide", size: 16, align: .left)
        help.addTarget(self, action: #selector(menuHelp), for: .touchUpInside)
        row.addArrangedSubview(sandbox)
        row.addArrangedSubview(help)
        stack.addArrangedSubview(row)
        let dev = makeButton(
            "05 / Dev — compteur FPS : \(devFPSEnabled ? "oui" : "non")",
            size: 13, align: .left)
        dev.addTarget(self, action: #selector(devToggleFPS), for: .touchUpInside)
        devMenuButton = dev
        stack.addArrangedSubview(dev)
        let devLayout = makeButton(
            "06 / Dev — effacer map + grille fixe",
            size: 13, align: .left)
        devLayout.addTarget(self, action: #selector(openDevLayoutEditor),
                            for: .touchUpInside)
        devLayoutMenuButton = devLayout
        stack.addArrangedSubview(devLayout)
        stack.addArrangedSubview(makeRule())
        stack.addArrangedSubview(makeLabel(
            "Réf. VM-0.1.0  |  5 contrats  |  Open world  |  Créateur",
            size: 10.5, weight: .medium, color: PlanPalette.steel))
    }

    private func buildMissionSelect() {
        missionView = makeOverlay()
        let stack = centeredPanel(in: missionView, width: 600, ref: "Réf. 01 — Missions")
        stack.spacing = 8
        stack.addArrangedSubview(makeLabel("Choisis ton casse", size: 24,
                                           weight: .black, color: PlanPalette.paper,
                                           align: .left))
        missionButtons = []
        for i in 0..<missions.count {
            let b = makeButton("", size: 13, align: .left)
            b.tag = i + 1
            b.addTarget(self, action: #selector(missionTapped(_:)), for: .touchUpInside)
            missionButtons.append(b)
            stack.addArrangedSubview(b)
        }
        let back = makeButton("← Retour", size: 15, align: .left)
        back.addTarget(self, action: #selector(backToMenu), for: .touchUpInside)
        stack.addArrangedSubview(back)
    }

    private func refreshMissionButtons() {
        for (i, b) in missionButtons.enumerated() {
            let m = missions[i]
            let unlocked = (i + 1) <= unlockedMission
            let best = UserDefaults.standard.integer(forKey: "vm.bestMoney\(i + 1)")
            var text = "0\(i + 1) — \(m.title)\n\(m.subtitle)\n\(m.rewardText)"
            if best > 0 { text += "   |   Record : \(best) €" }
            if !unlocked {
                text = "0\(i + 1) — [Verrouillé] \(m.title)\nTerminer la mission précédente pour débloquer."
            }
            b.setTitle(planText(text), for: .normal)
            b.isEnabled = unlocked
            b.alpha = 1   // l'état verrouillé est porté par le style, pas un fondu
        }
    }

    private func makeHelpItem(_ number: String, _ title: String,
                              _ body: String) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 9
        row.alignment = .top
        let num = makeLabel(number, size: 13, weight: .black,
                            color: PlanPalette.orange, align: .left)
        num.widthAnchor.constraint(equalToConstant: 30 * uiScale).isActive = true
        row.addArrangedSubview(num)
        row.addArrangedSubview(makeLabel("\(title)\n\(body)", size: 11,
                                         weight: .medium,
                                         color: PlanPalette.paper.withAlphaComponent(0.92),
                                         align: .left))
        return row
    }

    private func buildHelp() {
        helpView = makeOverlay()
        let stack = centeredPanel(in: helpView, width: 760, ref: "Réf. 02 — Notice")
        stack.spacing = 8
        stack.addArrangedSubview(makeLabel("Comment jouer", size: 22,
                                           weight: .black, color: PlanPalette.paper,
                                           align: .left))
        // Notice en deux colonnes d'annotations numérotées.
        let columns = UIStackView()
        columns.axis = .horizontal
        columns.spacing = 20
        columns.alignment = .top
        columns.distribution = .fillEqually
        let left = UIStackView()
        left.axis = .vertical
        left.spacing = 8
        let right = UIStackView()
        right.axis = .vertical
        right.spacing = 8
        left.addArrangedSubview(makeHelpItem("01", "Déplacement",
            "Joystick à gauche, poussé à fond = course. Glisser à droite pour viser, viseur au centre."))
        left.addArrangedSubview(makeHelpItem("02", "Action",
            "Bouton orange : casser, couper, poser, tirer. En sandbox, un matériau sélectionné = construire. Saut à côté. Viser une porte de près : le bouton devient OUVRIR/FERMER."))
        left.addArrangedSubview(makeHelpItem("03", "Viseur",
            "Blanc : rien. Orange : action possible. Rouge : trop dur, ou munitions vides."))
        left.addArrangedSubview(makeHelpItem("04", "Histoire",
            "Préparer sans limite. Vol, caméra ou explosion déclenche l'alarme et le chrono. Butin requis, puis zone de fuite."))
        right.addArrangedSubview(makeHelpItem("05", "Caméras",
            "Cônes au sol : traverser vite ou détruire la caméra. La barre de détection monte quand on te voit."))
        right.addArrangedSubview(makeHelpItem("06", "Destruction",
            "Le bois brûle, le feu se propage, sans soutien ça s'effondre. Les gravats restent au sol : les dégager à la masse."))
        right.addArrangedSubview(makeHelpItem("07", "Matériaux",
            "Métal et or résistent à presque tout. Explosifs et roquettes se débloquent en finissant les missions."))
        right.addArrangedSubview(makeHelpItem("08", "Sandbox et créateur",
            "Sandbox : tout débloqué, 3 sauvegardes via la pause. Créateur de map : terrain vide ou copie de la Villa Côtière, voler pour construire, placer butins/caméras/alarmes/fuite, puis tester en mission ou sandbox."))
        columns.addArrangedSubview(left)
        columns.addArrangedSubview(right)
        stack.addArrangedSubview(columns)
        let back = makeButton("← Retour", size: 15, align: .left)
        back.addTarget(self, action: #selector(backToMenu), for: .touchUpInside)
        stack.addArrangedSubview(back)
    }

    private func buildPause() {
        pauseView = makeOverlay()
        let stack = centeredPanel(in: pauseView, width: 580, ref: "Réf. 03 — Pause")
        stack.spacing = 9
        stack.addArrangedSubview(makeLabel("Pause", size: 26, weight: .black,
                                           color: PlanPalette.paper, align: .left))
        // Deux colonnes : commandes à gauche, sauvegardes à droite.
        // En histoire, la colonne sauvegardes est masquée et la
        // colonne commandes reprend toute la largeur du cartouche.
        let columns = UIStackView()
        columns.axis = .horizontal
        columns.spacing = 14
        columns.alignment = .top
        columns.distribution = .fillEqually
        let commands = UIStackView()
        commands.axis = .vertical
        commands.spacing = 9
        let resume = makeButton("01 / Reprendre", size: 17, primary: true, align: .left)
        resume.addTarget(self, action: #selector(resumeTapped), for: .touchUpInside)
        let restart = makeButton("02 / Recommencer", size: 15, align: .left)
        restart.addTarget(self, action: #selector(restartTapped), for: .touchUpInside)
        let menu = makeButton("03 / Menu principal", size: 15, align: .left)
        menu.addTarget(self, action: #selector(backToMenu), for: .touchUpInside)
        pauseHQButton = makeButton("04 / Retour au QG", size: 15, align: .left)
        pauseHQButton.addTarget(self, action: #selector(returnToHQ), for: .touchUpInside)
        pauseHQButton.isHidden = true
        pauseEditorButton = makeButton("05 / Retour à l'édition", size: 15,
                                       align: .left)
        pauseEditorButton.addTarget(self, action: #selector(returnToEditorTapped),
                                    for: .touchUpInside)
        pauseEditorButton.isHidden = true
        commands.addArrangedSubview(resume)
        commands.addArrangedSubview(restart)
        commands.addArrangedSubview(menu)
        commands.addArrangedSubview(pauseHQButton)
        commands.addArrangedSubview(pauseEditorButton)
        columns.addArrangedSubview(commands)

        pauseSandboxStack = UIStackView()
        pauseSandboxStack.axis = .vertical
        pauseSandboxStack.spacing = 8
        pauseSandboxStack.addArrangedSubview(makeLabel(
            "Sauvegardes sandbox", size: 12, weight: .bold,
            color: PlanPalette.orange, align: .left))
        for slot in 1...3 {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 7
            row.alignment = .fill
            let slotLabel = makeLabel("Empl. 0\(slot)", size: 11.5, weight: .bold,
                                      color: PlanPalette.steel, align: .left)
            slotLabel.widthAnchor.constraint(equalToConstant: 62 * uiScale).isActive = true
            row.addArrangedSubview(slotLabel)
            let save = makeButton("Sauver", size: 13, marker: false)
            save.tag = slot
            save.addTarget(self, action: #selector(saveSlotTapped(_:)), for: .touchUpInside)
            let load = makeButton("Charger", size: 13, marker: false)
            load.tag = slot
            load.addTarget(self, action: #selector(loadSlotTapped(_:)), for: .touchUpInside)
            row.addArrangedSubview(save)
            row.addArrangedSubview(load)
            pauseSandboxStack.addArrangedSubview(row)
        }
        let reset = makeButton("Réinitialiser la Villa Côtière", size: 13, align: .left)
        reset.addTarget(self, action: #selector(resetVillaTapped), for: .touchUpInside)
        pauseSandboxStack.addArrangedSubview(reset)
        columns.addArrangedSubview(pauseSandboxStack)
        stack.addArrangedSubview(columns)
        // Campagne : dégager un accès, réparer, réinitialiser.
        pauseCampaignStack = UIStackView()
        pauseCampaignStack.axis = .horizontal
        pauseCampaignStack.spacing = 7
        pauseCampaignStack.distribution = .fillEqually
        pauseBarrageButton = makeButton("Dégager les barrages",
                                        size: 12, marker: false)
        pauseBarrageButton.addTarget(
            self, action: #selector(clearBarragesTapped),
            for: .touchUpInside)
        let repair = makeButton("Réparer la propriété",
                                size: 12, marker: false)
        repair.addTarget(self,
                         action: #selector(repairPropertyTapped),
                         for: .touchUpInside)
        let resetMap = makeButton("Réinitialiser la map",
                                  size: 12, marker: false)
        resetMap.addTarget(self,
                           action: #selector(resetMapTapped),
                           for: .touchUpInside)
        pauseCampaignStack.addArrangedSubview(pauseBarrageButton)
        pauseCampaignStack.addArrangedSubview(repair)
        pauseCampaignStack.addArrangedSubview(resetMap)
        pauseCampaignStack.isHidden = true
        stack.addArrangedSubview(pauseCampaignStack)
        // Stockage utilisateur + Game Center + réparation chunks.
        let storageRow = UIStackView()
        storageRow.axis = .horizontal
        storageRow.spacing = 7
        storageRow.distribution = .fillEqually
        for (title, sel) in [
            ("Chunks abîmés", #selector(repairChunksTapped)),
            ("Exporter", #selector(exportSaveTapped)),
            ("Importer", #selector(importSaveTapped)),
            ("Game Center", #selector(gameCenterTapped))] {
            let b = makeButton(title, size: 11, marker: false,
                               minHeight: 38)
            b.addTarget(self, action: sel, for: .touchUpInside)
            storageRow.addArrangedSubview(b)
        }
        stack.addArrangedSubview(storageRow)
        // Menu dev : FPS, palier qualité forcé, outils débloqués,
        // heure de lumière, recharger la map. Réversible, persisté.
        stack.addArrangedSubview(makeRule())
        stack.addArrangedSubview(makeLabel(
            "Dev — performances", size: 12, weight: .bold,
            color: PlanPalette.orange, align: .left))
        let devRow = UIStackView()
        devRow.axis = .horizontal
        devRow.spacing = 7
        devRow.distribution = .fillEqually
        for (title, sel) in [("FPS", #selector(devToggleFPS)),
                             ("Palier", #selector(devCycleTier)),
                             ("Outils", #selector(devToggleTools)),
                             ("Heure", #selector(devCycleDaylight)),
                             ("Carte", #selector(devToggleMiniMap)),
                             ("Recharger", #selector(restartTapped))] {
            let b = makeButton(title, size: 11, marker: false, minHeight: 36)
            b.addTarget(self, action: sel, for: .touchUpInside)
            devButtons.append(b)
            devRow.addArrangedSubview(b)
        }
        stack.addArrangedSubview(devRow)
        let devLayoutRow = UIStackView()
        devLayoutRow.axis = .horizontal
        devLayoutRow.spacing = 7
        devLayoutRow.distribution = .fillEqually
        let devLayoutButton = makeButton(
            "Dev — effacer map + grille", size: 12, marker: false,
            minHeight: 38)
        devLayoutPauseButton = devLayoutButton
        devLayoutButton.addTarget(
            self, action: #selector(openDevLayoutEditor),
            for: .touchUpInside)
        let devExtractButton = makeButton(
            "Extraire la map", size: 12, primary: true,
            marker: false, minHeight: 38)
        devExtractButton.addTarget(
            self, action: #selector(extractDevLayoutTapped),
            for: .touchUpInside)
        devLayoutRow.addArrangedSubview(devLayoutButton)
        devLayoutRow.addArrangedSubview(devExtractButton)
        stack.addArrangedSubview(devLayoutRow)
        refreshDevButtons()
    }

    private func buildEnd() {
        endView = makeOverlay()
        let stack = centeredPanel(in: endView, width: 520, ref: "Réf. 04 — Rapport")
        stack.spacing = 9
        stack.addArrangedSubview(makeLabel("Rapport d'intervention", size: 12,
                                           weight: .bold, color: PlanPalette.orange,
                                           align: .left))
        endTitleLabel = makeLabel("", size: 28, weight: .black,
                                  color: PlanPalette.paper, align: .left)
        endBodyLabel = makeLabel("", size: 14, weight: .medium, align: .left)
        stack.addArrangedSubview(endTitleLabel)
        stack.addArrangedSubview(makeRule(color: PlanPalette.orange, height: 3))
        stack.addArrangedSubview(endBodyLabel)
        nextMissionButton = makeButton("Mission suivante →", size: 18,
                                       primary: true, align: .left)
        nextMissionButton.addTarget(self, action: #selector(nextMissionTapped), for: .touchUpInside)
        endStayButton = makeButton("Rester sur place — libre", size: 16,
                                   primary: true, align: .left)
        endStayButton.addTarget(self, action: #selector(stayHereTapped),
                                for: .touchUpInside)
        endStayButton.isHidden = true
        let retry = makeButton("Rejouer", size: 16, align: .left)
        retry.addTarget(self, action: #selector(restartTapped), for: .touchUpInside)
        let menu = makeButton("Menu principal", size: 16, align: .left)
        menu.addTarget(self, action: #selector(backToMenu), for: .touchUpInside)
        endEditorButton = makeButton("Retour à l'édition", size: 16,
                                     primary: true, align: .left)
        endEditorButton.addTarget(self, action: #selector(returnToEditorTapped),
                                  for: .touchUpInside)
        endEditorButton.isHidden = true
        stack.addArrangedSubview(endStayButton)
        stack.addArrangedSubview(nextMissionButton)
        stack.addArrangedSubview(retry)
        stack.addArrangedSubview(endEditorButton)
        stack.addArrangedSubview(menu)
    }

    private func buildHUD() {
        func hud(_ v: UIView) {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
            hudElements.append(v)
        }

        // Cadre d'alarme : filet rouge fonctionnel, pulsé en refreshHUD.
        alarmBorder = UIView()
        alarmBorder.backgroundColor = .clear
        alarmBorder.layer.borderWidth = 5
        alarmBorder.layer.borderColor = PlanPalette.alert.withAlphaComponent(0).cgColor
        alarmBorder.isUserInteractionEnabled = false
        hud(alarmBorder)
        NSLayoutConstraint.activate([
            alarmBorder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            alarmBorder.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            alarmBorder.topAnchor.constraint(equalTo: view.topAnchor),
            alarmBorder.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        // Viseur de plan : 4 traits francs à jour central + point carré.
        // Lisibilité sans ombre : chaque trait porte un liseré encre,
        // visible sur ciel clair comme sur mur sombre.
        crosshairTicks = []
        let tickOffsets: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (-14, 0, 10, 3), (14, 0, 10, 3),
            (0, -14, 3, 10), (0, 14, 3, 10)
        ]
        for (ox, oy, w, h) in tickOffsets {
            let tick = UIView()
            tick.backgroundColor = PlanPalette.paper
            tick.layer.cornerRadius = 0
            tick.layer.borderWidth = 1
            tick.layer.borderColor = PlanPalette.ink.cgColor
            tick.isUserInteractionEnabled = false
            hud(tick)
            NSLayoutConstraint.activate([
                tick.centerXAnchor.constraint(equalTo: view.centerXAnchor,
                                              constant: ox * hudScale),
                tick.centerYAnchor.constraint(equalTo: view.centerYAnchor,
                                              constant: oy * hudScale),
                tick.widthAnchor.constraint(equalToConstant: w * hudScale),
                tick.heightAnchor.constraint(equalToConstant: h * hudScale)
            ])
            crosshairTicks.append(tick)
        }
        crosshairDot = UIView()
        crosshairDot.backgroundColor = PlanPalette.paper
        crosshairDot.layer.cornerRadius = 0
        crosshairDot.layer.borderWidth = 1
        crosshairDot.layer.borderColor = PlanPalette.ink.cgColor
        crosshairDot.isUserInteractionEnabled = false
        hud(crosshairDot)
        NSLayoutConstraint.activate([
            crosshairDot.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            crosshairDot.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            crosshairDot.widthAnchor.constraint(equalToConstant: 4 * hudScale),
            crosshairDot.heightAnchor.constraint(equalToConstant: 4 * hudScale)
        ])
        hitmarkerLabel = makeLabel("✕", size: 22, weight: .black,
                                   color: PlanPalette.orange, scale: hudScale)
        hitmarkerLabel.alpha = 0
        hud(hitmarkerLabel)
        NSLayoutConstraint.activate([
            hitmarkerLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hitmarkerLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        // Haut d'écran aéré, zones disjointes par construction :
        // pause à gauche, jauge d'état à côté d'elle (seulement si
        // santé < 100 %), objectif court centré (histoire seulement,
        // rien en sandbox), butin en euros à droite (seulement quand
        // il est > 0). Chrono (alarme) et détection (avant alarme)
        // partagent le même emplacement sous l'objectif : ils ne
        // coexistent jamais. Aucune étiquette d'outil : la barre du
        // bas nomme déjà chaque outil en toutes lettres.
        objectiveLabel = makeLabel("", size: 13, weight: .bold, scale: hudScale)
        objectiveLabel.numberOfLines = 1
        styleTag(objectiveLabel)
        objectiveLabel.isHidden = true
        hud(objectiveLabel)
        timerLabel = makeLabel("", size: 20, weight: .black, color: PlanPalette.orange,
                               scale: hudScale)
        timerLabel.numberOfLines = 1
        styleTag(timerLabel, border: PlanPalette.orange)
        timerLabel.isHidden = true
        hud(timerLabel)
        moneyLabel = makeLabel("", size: 13, weight: .black, color: PlanPalette.paper,
                               scale: hudScale)
        moneyLabel.numberOfLines = 1
        styleTag(moneyLabel)
        moneyLabel.isHidden = true
        hud(moneyLabel)
        toastLabel = makeLabel("", size: 13, weight: .bold, color: PlanPalette.paper,
                               scale: hudScale)
        toastLabel.numberOfLines = 1
        styleTag(toastLabel, border: PlanPalette.orange)
        toastLabel.alpha = 0
        hud(toastLabel)
        NSLayoutConstraint.activate([
            objectiveLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            objectiveLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            objectiveLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 340 * hudScale),
            objectiveLabel.heightAnchor.constraint(equalToConstant: 28 * hudScale),
            timerLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            timerLabel.topAnchor.constraint(equalTo: objectiveLabel.bottomAnchor, constant: 6),
            timerLabel.heightAnchor.constraint(equalToConstant: 30 * hudScale),
            moneyLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            moneyLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            moneyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 120 * hudScale),
            moneyLabel.heightAnchor.constraint(equalToConstant: 28 * hudScale),
            toastLabel.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            toastLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 84 * hudScale),
            toastLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 360 * hudScale),
            toastLabel.heightAnchor.constraint(equalToConstant: 28 * hudScale)
        ])

        // État (santé) : mini-jauge graduée à droite de la pause,
        // sans libellé, visible seulement si la santé n'est pas
        // pleine. Elle ne peut pas recouvrir l'objectif centré :
        // pause 44 + jauge 76 finissent bien avant son bord gauche.
        let healthBg = UIView()
        healthBg.backgroundColor = PlanPalette.ink.withAlphaComponent(0.55)
        healthBg.layer.cornerRadius = 0
        healthBg.layer.borderWidth = 1
        healthBg.layer.borderColor = PlanPalette.faint.cgColor
        healthBg.isUserInteractionEnabled = false
        healthBg.isHidden = true
        hud(healthBg)
        healthViews.append(healthBg)
        healthFill = UIView()
        healthFill.backgroundColor = PlanPalette.paper
        healthFill.layer.cornerRadius = 0
        healthFill.isUserInteractionEnabled = false
        healthFill.isHidden = true
        hud(healthFill)
        healthViews.append(healthFill)
        healthFillWidth = healthFill.widthAnchor.constraint(equalToConstant: healthBarWidth)
        NSLayoutConstraint.activate([
            healthBg.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor,
                                              constant: 62 * hudScale),
            healthBg.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor,
                                              constant: 30 * hudScale),
            healthBg.widthAnchor.constraint(equalToConstant: healthBarWidth),
            healthBg.heightAnchor.constraint(equalToConstant: 7 * hudScale),
            healthFill.leadingAnchor.constraint(equalTo: healthBg.leadingAnchor),
            healthFill.topAnchor.constraint(equalTo: healthBg.topAnchor),
            healthFill.heightAnchor.constraint(equalTo: healthBg.heightAnchor),
            healthFillWidth
        ])
        // Graduations de la jauge, par-dessus le remplissage.
        for fraction in [0.25, 0.5, 0.75] as [CGFloat] {
            let tick = UIView()
            tick.backgroundColor = PlanPalette.ink
            tick.isUserInteractionEnabled = false
            tick.isHidden = true
            hud(tick)
            healthViews.append(tick)
            NSLayoutConstraint.activate([
                tick.leadingAnchor.constraint(equalTo: healthBg.leadingAnchor,
                                              constant: healthBarWidth * fraction),
                tick.topAnchor.constraint(equalTo: healthBg.topAnchor),
                tick.widthAnchor.constraint(equalToConstant: 1.5),
                tick.heightAnchor.constraint(equalTo: healthBg.heightAnchor)
            ])
        }

        // Détection caméra : fine jauge orange sous l'objectif,
        // sans libellé, rouge au seuil critique. Même emplacement
        // que le chrono d'alarme, avec lequel elle ne coexiste pas.
        detectionBar = UIView()
        detectionBar.backgroundColor = PlanPalette.ink.withAlphaComponent(0.55)
        detectionBar.layer.cornerRadius = 0
        detectionBar.layer.borderWidth = 1
        detectionBar.layer.borderColor = PlanPalette.faint.cgColor
        detectionBar.isUserInteractionEnabled = false
        detectionBar.isHidden = true
        hud(detectionBar)
        detectionFill = UIView()
        detectionFill.backgroundColor = PlanPalette.orange
        detectionFill.layer.cornerRadius = 0
        detectionFill.isUserInteractionEnabled = false
        detectionFill.isHidden = true
        hud(detectionFill)
        detectionFillWidth = detectionFill.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            detectionBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            detectionBar.topAnchor.constraint(equalTo: objectiveLabel.bottomAnchor, constant: 8),
            detectionBar.widthAnchor.constraint(equalToConstant: detectionBarWidth),
            detectionBar.heightAnchor.constraint(equalToConstant: 6 * hudScale),
            detectionFill.leadingAnchor.constraint(equalTo: detectionBar.leadingAnchor),
            detectionFill.topAnchor.constraint(equalTo: detectionBar.topAnchor),
            detectionFill.heightAnchor.constraint(equalTo: detectionBar.heightAnchor),
            detectionFillWidth
        ])

        pauseButton = makeButton("II", size: 14, marker: false, scale: hudScale)
        pauseButton.contentEdgeInsets = .zero
        pauseButton.accessibilityLabel = "Pause"
        pauseButton.addTarget(self, action: #selector(pauseTapped), for: .touchUpInside)
        hud(pauseButton)
        NSLayoutConstraint.activate([
            pauseButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            pauseButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            pauseButton.widthAnchor.constraint(equalToConstant: 44 * hudScale),
            pauseButton.heightAnchor.constraint(equalToConstant: 44 * hudScale)
        ])
        // Overlay dev discret sous le bouton pause, masqué par défaut.
        devLabel = makeLabel("", size: 10, weight: .bold,
                             color: PlanPalette.orange, align: .left,
                             scale: hudScale)
        devLabel.numberOfLines = 0
        devLabel.backgroundColor = PlanPalette.ink.withAlphaComponent(0.72)
        devLabel.isHidden = !devFPSEnabled
        hud(devLabel)
        NSLayoutConstraint.activate([
            devLabel.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            devLabel.topAnchor.constraint(
                equalTo: pauseButton.bottomAnchor, constant: 6),
            devLabel.widthAnchor.constraint(equalToConstant: 230 * hudScale)
        ])

        // Mini-map coin haut droit, sous argent/alerte, au-dessus
        // de la colonne saut/action : aucune zone tactile masquée.
        miniMapView = MiniMapView()
        miniMapView.isHidden = !devMiniMapEnabled
        hud(miniMapView)
        NSLayoutConstraint.activate([
            miniMapView.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -12),
            miniMapView.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor,
                constant: 76 * hudScale),
            miniMapView.widthAnchor.constraint(
                equalToConstant: 124 * hudScale),
            miniMapView.heightAnchor.constraint(
                equalToConstant: 124 * hudScale)
        ])

        // Joystick de plan : cadre carré à croix de repérage, curseur
        // carré blanc à centre orange (positionné en frame, dynamique).
        joystickBase = UIView()
        joystickBase.backgroundColor = PlanPalette.ink.withAlphaComponent(0.20)
        joystickBase.layer.cornerRadius = 0
        joystickBase.layer.borderWidth = 1
        joystickBase.layer.borderColor = PlanPalette.paper.withAlphaComponent(0.50).cgColor
        joystickBase.isUserInteractionEnabled = false
        joystickBase.frame = CGRect(x: 30, y: 220, width: joystickSize, height: joystickSize)
        view.addSubview(joystickBase)
        hudElements.append(joystickBase)
        for vertical in [true, false] {
            let cross = UIView()
            cross.backgroundColor = PlanPalette.paper.withAlphaComponent(0.22)
            cross.isUserInteractionEnabled = false
            cross.translatesAutoresizingMaskIntoConstraints = false
            joystickBase.addSubview(cross)
            if vertical {
                NSLayoutConstraint.activate([
                    cross.centerXAnchor.constraint(equalTo: joystickBase.centerXAnchor),
                    cross.topAnchor.constraint(equalTo: joystickBase.topAnchor),
                    cross.bottomAnchor.constraint(equalTo: joystickBase.bottomAnchor),
                    cross.widthAnchor.constraint(equalToConstant: 1)
                ])
            } else {
                NSLayoutConstraint.activate([
                    cross.centerYAnchor.constraint(equalTo: joystickBase.centerYAnchor),
                    cross.leadingAnchor.constraint(equalTo: joystickBase.leadingAnchor),
                    cross.trailingAnchor.constraint(equalTo: joystickBase.trailingAnchor),
                    cross.heightAnchor.constraint(equalToConstant: 1)
                ])
            }
        }
        joystickKnob = UIView()
        joystickKnob.backgroundColor = PlanPalette.paper.withAlphaComponent(0.82)
        joystickKnob.layer.cornerRadius = 0
        joystickKnob.layer.borderWidth = 1.5
        joystickKnob.layer.borderColor = PlanPalette.ink.cgColor
        joystickKnob.isUserInteractionEnabled = false
        joystickKnob.frame = CGRect(x: 59, y: 249, width: joystickKnobSize, height: joystickKnobSize)
        view.addSubview(joystickKnob)
        hudElements.append(joystickKnob)
        let knobCenter = UIView()
        knobCenter.backgroundColor = PlanPalette.orange
        knobCenter.isUserInteractionEnabled = false
        knobCenter.translatesAutoresizingMaskIntoConstraints = false
        joystickKnob.addSubview(knobCenter)
        NSLayoutConstraint.activate([
            knobCenter.centerXAnchor.constraint(equalTo: joystickKnob.centerXAnchor),
            knobCenter.centerYAnchor.constraint(equalTo: joystickKnob.centerYAnchor),
            knobCenter.widthAnchor.constraint(equalToConstant: 9 * hudScale),
            knobCenter.heightAnchor.constraint(equalToConstant: 9 * hudScale)
        ])

        // Action / saut : colonne compacte au bord droit, saut
        // au-dessus de l'action. Le saut n'est plus jamais derrière
        // la barre d'outils, et l'outil en main (bas-droite, à
        // gauche de cette colonne) reste entièrement visible.
        // Zones tactiles >= 44 pt malgré la compacité visuelle.
        // État pressé = inversion franche (PlanButton), aucun rebond.
        actionButton = makeButton("Casser", size: 12, primary: true, marker: false,
                                  scale: hudScale)
        actionButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        actionButton.addTarget(self, action: #selector(actionDown), for: .touchDown)
        actionButton.addTarget(self, action: #selector(actionUp),
                               for: [.touchUpInside, .touchUpOutside, .touchCancel])
        hud(actionButton)
        jumpButton = makeButton("↑ Saut", size: 12, marker: false, scale: hudScale)
        jumpButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        jumpButton.accessibilityLabel = "Saut"
        jumpButton.addTarget(self, action: #selector(jumpDown), for: .touchDown)
        jumpButton.addTarget(self, action: #selector(jumpUp),
                             for: [.touchUpInside, .touchUpOutside, .touchCancel])
        hud(jumpButton)
        NSLayoutConstraint.activate([
            actionButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            actionButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            actionButton.widthAnchor.constraint(equalToConstant: 80 * hudScale),
            actionButton.heightAnchor.constraint(equalToConstant: 56 * hudScale),
            jumpButton.trailingAnchor.constraint(equalTo: actionButton.trailingAnchor),
            jumpButton.bottomAnchor.constraint(equalTo: actionButton.topAnchor, constant: -8),
            jumpButton.widthAnchor.constraint(equalToConstant: 56 * hudScale),
            jumpButton.heightAnchor.constraint(equalToConstant: 48 * hudScale)
        ])

        // Véhicule : prompt Conduire/Sortir centré bas, frein à main
        // à gauche de la colonne gaz/frein, compteur vitesse/état.
        vehiclePromptButton = makeButton("Conduire", size: 13,
                                         primary: true, marker: false,
                                         scale: hudScale)
        vehiclePromptButton.addTarget(self,
            action: #selector(vehiclePromptTapped), for: .touchUpInside)
        vehiclePromptButton.isHidden = true
        hud(vehiclePromptButton)
        handbrakeButton = makeButton("Frein à main", size: 11,
                                     marker: false, scale: hudScale)
        handbrakeButton.addTarget(self,
            action: #selector(handbrakeDown), for: .touchDown)
        handbrakeButton.addTarget(self, action: #selector(handbrakeUp),
            for: [.touchUpInside, .touchUpOutside, .touchCancel])
        handbrakeButton.isHidden = true
        hud(handbrakeButton)
        vehicleHUDLabel = makeLabel("", size: 14, weight: .black,
                                    color: PlanPalette.paper,
                                    scale: hudScale)
        vehicleHUDLabel.numberOfLines = 1
        styleTag(vehicleHUDLabel, border: PlanPalette.orange)
        vehicleHUDLabel.isHidden = true
        hud(vehicleHUDLabel)
        NSLayoutConstraint.activate([
            vehiclePromptButton.centerXAnchor.constraint(
                equalTo: view.centerXAnchor),
            vehiclePromptButton.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: -76 * hudScale),
            vehiclePromptButton.widthAnchor.constraint(
                equalToConstant: 190 * hudScale),
            vehiclePromptButton.heightAnchor.constraint(
                equalToConstant: 48 * hudScale),
            handbrakeButton.trailingAnchor.constraint(
                equalTo: actionButton.leadingAnchor, constant: -8),
            handbrakeButton.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: -12),
            handbrakeButton.widthAnchor.constraint(
                equalToConstant: 92 * hudScale),
            handbrakeButton.heightAnchor.constraint(
                equalToConstant: 48 * hudScale),
            vehicleHUDLabel.centerXAnchor.constraint(
                equalTo: view.centerXAnchor),
            vehicleHUDLabel.bottomAnchor.constraint(
                equalTo: vehiclePromptButton.topAnchor, constant: -8),
            vehicleHUDLabel.heightAnchor.constraint(
                equalToConstant: 30 * hudScale)
        ])

        // Barre d'outils = cartouche technique : aplat encre, filet
        // blanc, cases carrées séparées par des filets.
        hotbarStack = UIStackView()
        hotbarStack.axis = .horizontal
        hotbarStack.spacing = 4 * hudScale
        hotbarStack.backgroundColor = PlanPalette.ink.withAlphaComponent(0.62)
        hotbarStack.layer.cornerRadius = 0
        hotbarStack.layer.borderWidth = 1
        hotbarStack.layer.borderColor = PlanPalette.line.cgColor
        hotbarStack.isLayoutMarginsRelativeArrangement = true
        hotbarStack.layoutMargins = UIEdgeInsets(top: 3 * hudScale, left: 3 * hudScale,
                                                 bottom: 3 * hudScale, right: 3 * hudScale)
        hud(hotbarStack)
        NSLayoutConstraint.activate([
            hotbarStack.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            hotbarStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
            hotbarStack.heightAnchor.constraint(equalToConstant: 54 * hudScale)
        ])
    }

    /// Outil verrouillé en histoire tant que la mission qui le débloque
    /// n'est pas terminée. En sandbox, tout est ouvert.
    private func isLocked(_ kind: ToolKind) -> Bool {
        if devUnlockTools { return false }
        if isCampaign {
            switch kind {
            case .charge:
                return !campaign.state.hasFlag("tool-charge")
                    && currentContract?.id != "c01"
            case .rocket:
                return !campaign.state.hasFlag("tool-rocket")
            case .knife:
                return !campaign.state.hasUpgrade("knife")
            case .pistol:
                return !campaign.state.hasUpgrade("pistol")
            case .revolver:
                return !campaign.state.hasUpgrade("revolver")
            case .autoPistol:
                return !campaign.state.hasUpgrade("auto-pistol")
            case .matConcrete, .matWood, .matBrick, .matGlass:
                return true   // pas de build en mode histoire
            default: return false
            }
        }
        guard isStory else { return false }
        switch kind {
        case .charge: return unlockedMission < 2
        case .rocket: return unlockedMission < 3
        default: return false
        }
    }

    private func rebuildHotbar() {
        hotbarButtons.forEach { $0.removeFromSuperview() }
        hotbarButtons = []
        hotbarBadges = []
        hotbarLocks = []
        hotbarNameLabels = []
        hotbarIconViews = []
        for (i, kind) in slots.enumerated() {
            let b = UIButton(type: .custom)
            b.tag = i
            b.layer.cornerRadius = 0
            b.widthAnchor.constraint(equalToConstant: (slots.count > 8 ? 42 : 50) * hudScale).isActive = true
            b.accessibilityLabel = kind.name
            b.addTarget(self, action: #selector(slotTapped(_:)), for: .touchUpInside)
            b.addTarget(self, action: #selector(slotPressed(_:)), for: .touchDown)
            b.addTarget(self, action: #selector(slotReleased(_:)),
                        for: [.touchUpInside, .touchUpOutside, .touchCancel])

            let iconView = UIImageView(image: makeToolIcon(kind))
            iconView.contentMode = .scaleAspectFit
            iconView.isUserInteractionEnabled = false
            iconView.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(iconView)
            let nameLabel = makeLabel(kind.shortName, size: 7.5, weight: .bold,
                                      color: PlanPalette.paper, scale: hudScale)
            // Nom entier sur une ou deux lignes (« Lance- /
            // roquettes »), jamais tronqué ni réduit en silence :
            // 9 caractères monospace 7,5 pt ≈ 43 pt < case de 50 pt.
            nameLabel.numberOfLines = 2
            nameLabel.lineBreakMode = .byWordWrapping
            nameLabel.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(nameLabel)
            // Compteur de munitions : pastille carrée, jamais un rond.
            let badge = makeLabel("", size: 9, weight: .black, color: PlanPalette.ink, scale: hudScale)
            badge.backgroundColor = PlanPalette.orange
            badge.layer.cornerRadius = 0
            badge.layer.borderWidth = 1
            badge.layer.borderColor = PlanPalette.ink.cgColor
            badge.layer.masksToBounds = true
            badge.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(badge)
            // Verrou : étiquette texte, pas d'emoji cadenas.
            let lock = makeLabel("Verrou.", size: 8, weight: .black,
                                 color: PlanPalette.ink, scale: hudScale)
            lock.backgroundColor = PlanPalette.orange
            lock.layer.cornerRadius = 0
            lock.layer.borderWidth = 1
            lock.layer.borderColor = PlanPalette.ink.cgColor
            lock.layer.masksToBounds = true
            lock.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(lock)
            NSLayoutConstraint.activate([
                iconView.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                iconView.topAnchor.constraint(equalTo: b.topAnchor, constant: 2 * hudScale),
                iconView.widthAnchor.constraint(equalToConstant: 23 * hudScale),
                iconView.heightAnchor.constraint(equalToConstant: 23 * hudScale),
                nameLabel.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                nameLabel.bottomAnchor.constraint(equalTo: b.bottomAnchor, constant: -2 * hudScale),
                nameLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 48 * hudScale),
                badge.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -2 * hudScale),
                badge.topAnchor.constraint(equalTo: b.topAnchor, constant: 2 * hudScale),
                badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 16 * hudScale),
                badge.heightAnchor.constraint(equalToConstant: 14 * hudScale),
                lock.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                lock.centerYAnchor.constraint(equalTo: b.centerYAnchor, constant: -6 * hudScale),
                lock.heightAnchor.constraint(equalToConstant: 14 * hudScale)
            ])
            hotbarStack.addArrangedSubview(b)
            hotbarButtons.append(b)
            hotbarBadges.append(badge)
            hotbarLocks.append(lock)
            hotbarNameLabels.append(nameLabel)
            hotbarIconViews.append(iconView)
        }
        refreshHotbarSelection()
    }

    @objc private func slotPressed(_ sender: UIButton) {
        // Pressé = inversion encre/blanc franche, sans mise à l'échelle.
        sender.backgroundColor = PlanPalette.paper
    }

    @objc private func slotReleased(_ sender: UIButton) {
        refreshHotbarSelection()
    }

    private func refreshHotbarSelection() {
        for (i, b) in hotbarButtons.enumerated() {
            guard i < slots.count else { continue }
            let kind = slots[i]
            let selected = i == selectedSlot
            let locked = isLocked(kind)
            // Sélectionné : aplat orange, icône et nom en encre.
            // Verrouillé : aplat encre, pictogramme estompé, étiquette
            // VERROU. opaque par-dessus.
            b.backgroundColor = selected ? PlanPalette.orange
                                         : (locked ? PlanPalette.ink.withAlphaComponent(0.78)
                                                   : PlanPalette.ink.withAlphaComponent(0.50))
            b.layer.borderColor = selected ? PlanPalette.paper.cgColor
                                           : PlanPalette.faint.cgColor
            b.layer.borderWidth = selected ? 2 : 1
            b.alpha = 1
            if i < hotbarIconViews.count {
                hotbarIconViews[i].image = makeToolIcon(kind, selected: selected)
                hotbarIconViews[i].alpha = locked ? 0.30 : 1
            }
            if i < hotbarNameLabels.count {
                hotbarNameLabels[i].textColor = selected ? PlanPalette.ink
                                                         : PlanPalette.paper
                hotbarNameLabels[i].alpha = locked ? 0.45 : 1
            }
            if i < hotbarLocks.count {
                hotbarLocks[i].isHidden = !locked
            }
            if i < hotbarBadges.count {
                let badge = hotbarBadges[i]
                let showAmmo = isMission || isCampaign
                let ammo: Int? = (showAmmo && kind == .charge) ? chargeAmmo
                               : (showAmmo && kind == .rocket) ? rocketAmmo
                               : (showAmmo && kind.isPistol)
                                   ? (magazine[kind] ?? kind.magazineSize)
                                   : nil
                if let ammo = ammo {
                    badge.text = "\(max(0, ammo))"
                    badge.isHidden = locked
                    // Munitions vides : rouge fonctionnel, impossible à rater.
                    badge.backgroundColor = ammo == 0 ? PlanPalette.alert
                        : (selected ? PlanPalette.ink : PlanPalette.orange)
                    badge.textColor = ammo == 0 ? PlanPalette.paper
                        : (selected ? PlanPalette.paper : PlanPalette.ink)
                } else {
                    badge.isHidden = true
                }
            }
        }
        refreshActionButtonLabel()
    }

    /// Icônes d'outils en trait géométrique fin, comme des symboles de
    /// plan : contours blancs (encre si sélectionné), un accent orange,
    /// aucun remplissage pastel, aucun arrondi. Les matériaux se
    /// distinguent par leur hachure, pas par leur couleur.
    private func makeToolIcon(_ kind: ToolKind, selected: Bool = false) -> UIImage {
        let side: CGFloat = 60
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.image { _ in
            let fg = selected ? PlanPalette.ink : PlanPalette.paper
            let accent = selected ? PlanPalette.paper : PlanPalette.orange
            let steel = selected ? PlanPalette.darkSteel : PlanPalette.steel
            let ink = PlanPalette.ink
            let darkSteel = selected ? PlanPalette.steel : PlanPalette.darkSteel

            func line(_ points: [(CGFloat, CGFloat)], _ color: UIColor,
                      width: CGFloat = 3.2) {
                let path = UIBezierPath()
                for (index, point) in points.enumerated() {
                    if index == 0 { path.move(to: CGPoint(x: point.0, y: point.1)) }
                    else { path.addLine(to: CGPoint(x: point.0, y: point.1)) }
                }
                path.lineWidth = width
                path.lineCapStyle = .square
                path.lineJoinStyle = .miter
                color.setStroke()
                path.stroke()
            }
            func strokeRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                            _ color: UIColor, width: CGFloat = 3.2) {
                let path = UIBezierPath(rect: CGRect(x: x, y: y, width: w, height: h))
                path.lineWidth = width
                path.lineJoinStyle = .miter
                color.setStroke()
                path.stroke()
            }
            func fillRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                          _ color: UIColor) {
                color.setFill()
                UIBezierPath(rect: CGRect(x: x, y: y, width: w, height: h)).fill()
            }
            func fillPoly(_ points: [(CGFloat, CGFloat)], _ color: UIColor) {
                let path = UIBezierPath()
                for (index, point) in points.enumerated() {
                    if index == 0 { path.move(to: CGPoint(x: point.0, y: point.1)) }
                    else { path.addLine(to: CGPoint(x: point.0, y: point.1)) }
                }
                path.close()
                path.lineJoinStyle = .miter
                color.setFill()
                path.fill()
            }

            // Silhouettes pleines, mêmes pièces que les modèles en
            // main : on reconnaît l'outil à sa forme, pas à un symbole.
            switch kind {
            case .sledge:
                // Manche diagonal à anneaux, tête massive, faces
                // d'impact claires, bande orange centrale.
                line([(13, 54), (36, 28)], fg, width: 6)
                line([(18, 48), (23, 43)], accent, width: 3)
                line([(24, 41), (29, 36)], accent, width: 3)
                fillRect(24, 6, 32, 19, steel)
                fillRect(24, 6, 6, 19, fg)
                fillRect(50, 6, 6, 19, fg)
                fillRect(37, 6, 6, 19, accent)
                strokeRect(24, 6, 32, 19, fg)
                fillRect(9, 50, 9, 6, accent)
            case .torch:
                // Bouteille à bandes et manomètre, robinet en croix,
                // poignée, lance, flamme en deux couches.
                fillRect(8, 22, 17, 33, steel)
                strokeRect(8, 22, 17, 33, fg)
                fillRect(8, 38, 17, 5, accent)
                fillRect(12, 27, 9, 8, fg)
                fillRect(15, 29, 2, 4, accent)
                fillRect(13, 14, 7, 8, steel)
                line([(7, 12), (26, 12)], accent, width: 4)
                line([(16.5, 5), (16.5, 17)], accent, width: 4)
                line([(27, 20), (40, 30)], fg, width: 6)
                line([(25, 34), (34, 24)], steel, width: 3)
                fillPoly([(40, 23), (58, 31), (40, 40)], accent)
                fillPoly([(44, 27), (53, 31.5), (44, 36)], fg)
            case .charge:
                // Pain sanglé, poignée, écran minuteur, LED.
                fillRect(11, 18, 38, 36, steel)
                strokeRect(11, 18, 38, 36, fg)
                line([(23, 18), (23, 54)], fg, width: 2.4)
                line([(37, 18), (37, 54)], fg, width: 2.4)
                fillRect(11, 40, 38, 6, accent)
                fillRect(19, 23, 22, 12, fg)
                fillRect(22, 26, 4, 6, accent)
                fillRect(28, 26, 4, 6, accent)
                fillRect(34, 26, 4, 6, accent)
                line([(18, 18), (18, 10), (42, 10), (42, 18)], fg, width: 4)
                fillRect(47, 12, 5, 5, accent)
            case .rocket:
                // Tube diagonal plein : bouche, anneaux, ogive
                // orange, viseur, deux poignées, évent arrière.
                fillPoly([(12, 40), (38, 14), (49, 25), (23, 51)], steel)
                line([(12, 40), (38, 14), (49, 25), (23, 51), (12, 40)], fg, width: 3.2)
                fillPoly([(38, 14), (55, 6), (49, 25)], accent)
                line([(20, 33), (30, 43)], accent, width: 4)
                line([(28, 25), (38, 35)], fg, width: 3)
                line([(14, 48), (6, 54)], fg, width: 5)
                line([(24, 42), (18, 55)], fg, width: 5)
                fillRect(24, 12, 13, 6, fg)
                fillRect(34, 9, 4, 4, accent)
            case .knife:
                fillPoly([(18, 46), (44, 12), (52, 8), (50, 20), (28, 48)], steel)
                line([(18, 46), (44, 12), (52, 8)], fg, width: 3)
                line([(14, 52), (24, 42)], accent, width: 7)
                fillRect(8, 50, 10, 6, ink)
            case .pistol, .revolver, .autoPistol:
                let barrel: CGFloat = kind == .revolver ? 34 : 28
                fillRect(10, 18, barrel, 11, steel)
                strokeRect(10, 18, barrel, 11, fg)
                fillRect(10 + barrel - 5, 15, 5, 5, accent)
                if kind == .revolver {
                    fillRect(24, 24, 13, 13, darkSteel)
                    strokeRect(24, 24, 13, 13, fg)
                }
                if kind == .autoPistol {
                    fillRect(16, 12, 22, 6, darkSteel)
                    line([(20, 12), (20, 18)], accent, width: 3)
                    line([(28, 12), (28, 18)], accent, width: 3)
                }
                fillPoly([(16, 29), (28, 29), (24, 52), (12, 52)], ink)
                line([(28, 29), (36, 36), (28, 40)], accent, width: 3)
            case .matConcrete, .matWood, .matBrick, .matGlass:
                // Cube en fil de fer de plan : face avant hachurée,
                // face arrière décalée, arêtes de liaison.
                strokeRect(22, 7, 30, 30, steel, width: 2.2)
                line([(12, 17), (22, 7)], steel, width: 2.2)
                line([(42, 17), (52, 7)], steel, width: 2.2)
                line([(42, 47), (52, 37)], steel, width: 2.2)
                fillRect(12, 17, 30, 30, steel)
                fillRect(12, 47, 30, 5, accent)
                strokeRect(12, 17, 30, 30, fg)
                switch kind {
                case .matConcrete:
                    // Croix de repérage + points d'agrégat.
                    line([(20, 25), (26, 31)], accent, width: 2.4)
                    line([(26, 25), (20, 31)], accent, width: 2.4)
                    fillRect(33, 35, 3.5, 3.5, fg)
                    fillRect(19, 39, 3.5, 3.5, fg)
                case .matWood:
                    line([(12, 27), (42, 27)], accent, width: 2.6)
                    line([(12, 37), (42, 37)], fg, width: 2.6)
                case .matBrick:
                    line([(12, 27), (42, 27)], accent, width: 2.6)
                    line([(12, 37), (42, 37)], accent, width: 2.6)
                    line([(27, 17), (27, 27)], fg, width: 2.4)
                    line([(19, 27), (19, 37)], fg, width: 2.4)
                    line([(35, 27), (35, 37)], fg, width: 2.4)
                    line([(27, 37), (27, 47)], fg, width: 2.4)
                default: // verre : diagonale de reflet + cadre intérieur
                    line([(17, 44), (36, 20)], accent, width: 3)
                    strokeRect(17, 22, 20, 20, steel, width: 2)
                }
            }
        }
    }

    private var isStory: Bool {
        if case .story = mode { return true }
        return false
    }

    /// Mission avec alarme/chrono/fuite : histoire ou test d'une map
    /// joueur. Tout le gameplay mission passe par ce prédicat.
    private var isMission: Bool {
        if devBlankMapActive && !isCustom { return false }
        switch mode {
        case .story, .customMission, .contract: return true
        case .sandbox, .customSandbox, .hub, .openWorld,
             .transition: return false
        }
    }

    private var isCustom: Bool {
        switch mode {
        case .customMission, .customSandbox: return true
        case .story, .sandbox, .hub, .contract, .openWorld,
             .transition: return false
        }
    }

    private var isCampaign: Bool {
        switch mode {
        case .hub, .contract, .openWorld, .transition: return true
        case .story, .sandbox, .customMission, .customSandbox:
            return false
        }
    }
    private var isHub: Bool { mode == .hub }

    /// Monde unifié : le QG (hub) est un lieu de la map
    /// 1920×1536, pas une île séparée. Streaming, commerces,
    /// propriétés, police et delta sont les mêmes en hub et
    /// en open world ; seul l'objectif diffère (PC au QG,
    /// actes en open world).
    private var isUnifiedWorld: Bool {
        !devBlankMapActive
            && (mode == .hub || mode == .openWorld)
    }

    private func showScreen(_ s: Screen) {
        screen = s
        menuView.isHidden = s != .menu
        missionView.isHidden = s != .missions
        helpView.isHidden = s != .help
        pauseView.isHidden = s != .paused
        endView.isHidden = s != .ended
        mapListView.isHidden = s != .mapList
        pcView?.isHidden = s != .pc
        physicalShopView?.isHidden = s != .shop
        loadingView?.isHidden = s != .loading
        if s == .pc { pcView?.refresh() }
        editorMenuView.isHidden = !(s == .editor && editorMenuOpen)
        editorElements.forEach { $0.isHidden = s != .editor }
        if s == .editor { refreshEditorBars() }
        let hudVisible = (s == .playing || s == .paused
            || s == .editor || s == .pc || s == .shop)
        hudElements.forEach { $0.isHidden = !hudVisible }
        // Le rallumage global ci-dessus ne doit jamais rallumer le
        // compteur FPS désactivé (bug device : impossible à masquer
        // après reprise, car showScreen(.playing) le réaffichait).
        refreshDevLabelVisibility(hudVisible: hudVisible)
        refreshMiniMapVisibility()
        toastLabel.isHidden = false   // alpha 0 au repos, visible partout
        if hudVisible {
            // Étiquettes conditionnelles : ne pas les rallumer à vide
            // (chrono hors alarme, détection hors repérage).
            timerLabel.isHidden = !(alarmTriggered && isMission)
            objectiveLabel.isHidden = !(isMission || objectiveOverride != nil)
            moneyLabel.isHidden = !((isMission && money > 0) || isCampaign)
            healthViews.forEach { $0.isHidden = health >= 100 }
            let showDetection = isMission && !alarmTriggered && detection > 0.02
            detectionBar.isHidden = !showDetection
            detectionFill.isHidden = !showDetection
        }
        if s == .editor {
            miniMapView?.isHidden = true
            // Édition : joystick + viseur + toast seulement ; les
            // barres de l'éditeur remplacent hotbar/action/saut.
            hotbarStack.isHidden = true
            actionButton.isHidden = true
            jumpButton.isHidden = true
            pauseButton.isHidden = true
            objectiveLabel.isHidden = true
            timerLabel.isHidden = true
            moneyLabel.isHidden = true
            healthViews.forEach { $0.isHidden = true }
            detectionBar.isHidden = true
            detectionFill.isHidden = true
            alarmBorder.isHidden = true
        } else {
            alarmBorder.isHidden = false
        }
        refreshVehicleHUDVisibility()
        if s == .playing { refreshVehiclePrompt() }
        interactPromptButton?.isHidden = s != .playing
        alertLabel?.isHidden = !(s == .playing && isCampaign && alertLevel > 0)
        if s == .missions { refreshMissionButtons() }
        if s == .mapList { refreshMapList() }
        if s == .paused {
            pauseSandboxStack.isHidden = isStory || isCustom || isCampaign
            pauseCampaignStack.isHidden = !isCampaign
            pauseBarrageButton.isEnabled = !temporaryBarrages.isEmpty
            pauseEditorButton.isHidden = !isCustom
            pauseHQButton.isHidden = !isCampaign || isHub
        }
        if s == .ended {
            endEditorButton.isHidden = !isCustom
        }
        // Joystick replacé pour l'écran courant (l'éditeur a une
        // barre du bas, le jeu non).
        if joystickTouch == nil, joystickBase != nil {
            let home = joystickHome
            moveJoystickUI(to: home, knob: home)
        }
    }

    private func toast(_ text: String) {
        toastLabel.isHidden = false
        view.bringSubviewToFront(toastLabel)
        if let devLabel = devLabel, devFPSEnabled,
           !devLabel.isHidden {
            view.bringSubviewToFront(devLabel)
        }
        toastLabel.layer.removeAllAnimations()
        toastLabel.text = planText("  ▸ \(text)  ")
        toastLabel.alpha = 1
        UIView.animate(withDuration: 0.5, delay: 1.6, options: [.curveEaseOut]) {
            self.toastLabel.alpha = 0
        }
    }

    // MARK: - Actions menus

    @objc private func menuStory() {
        sound.start(); sound.startAmbience(); sound.play("click", volume: 0.7)
        startCampaign(mode: .hub, title: activeProperty().title,
                      objective: "Le PC du QG t'attend")
    }

    @objc private func menuCreator() {
        sound.start(); sound.play("click", volume: 0.7)
        showScreen(.mapList)
    }

    @objc private func menuSandbox() {
        sound.start(); sound.play("click", volume: 0.7)
        startGame(mode: .sandbox)
    }

    @objc private func menuHelp() {
        sound.start(); sound.startAmbience(); sound.play("click", volume: 0.7)
        showScreen(.help)
    }

    @objc private func backToMenu() {
        sound.play("click", volume: 0.7)
        // Menu principal = vrai menu, toujours. Le retour QG est
        // le bouton séparé de la pause. Abandon contrat réglé ici.
        if isCampaign && currentContract != nil {
            settleContract(success: false, reason: "abandon")
        }
        sound.stopMusic()
        // Depuis l'édition : sauver avant de quitter. Depuis un test
        // de map joueur : ne JAMAIS sauver le monde détruit du test
        // par-dessus la map (l'instantané pré-test fait foi).
        if screen == .editor { saveCurrentMap(showToast: false) }
        if isCampaign { syncAmmoToInventory(); saveCampaignDelta() }
        currentContract = nil
        contractObjectives = []
        objectiveOverride = nil
        alertLevel = 0; alertHeat = 0
        editorSnapshotData = nil
        currentMapMeta = nil
        editorMenuOpen = false
        editorUndoStack.removeAll()
        editorRedoStack.removeAll()
        mode = .sandbox
        mission = nil
        sound.startAmbience()
        if devBlankMapActive {
            world.buildDevBlankMap()
            playerPos = world.spawn
            objectiveOverride =
                "Map dev vide · grille fixe 2 m · restauration dans l'éditeur dev"
        } else {
            world.buildVilla(variant: 0)
        }
        daylight = 0.78 // lever du soleil, heure par défaut de la Villa Côtière
        interiorFactor = 0; interiorTarget = 0; fireLevel = 0
        particles.removeAll(); charges.removeAll(); rockets.removeAll(); rubbleChunks.removeAll(); pendingDeposits.removeAll(); people.removeAll()
        exitVehicleState()
        showScreen(.menu)
    }

    @objc private func returnToHQ() {
        sound.play("click", volume: 0.7)
        if currentContract != nil {
            settleContract(success: false, reason: "abandon")
        }
        let hq = activeProperty()
        startCampaign(mode: .hub, title: hq.title,
                      objective: "Retour au QG — le PC t'attend")
    }

    /// Après la fuite : on reste sur place en libre, aucun
    /// téléport forcé au hangar. Le contrat est déjà réglé.
    @objc private func stayHereTapped() {
        sound.play("click", volume: 0.7)
        alarmTriggered = false
        objectiveOverride = "Libre sur place · Pause = QG ou menu"
        showScreen(.playing)
        toast("Tu restes sur place")
    }

    @objc private func missionTapped(_ sender: UIButton) {
        sound.start(); sound.play("click", volume: 0.7)
        startGame(mode: .story(mission: sender.tag))
    }

    @objc private func pauseTapped() {
        if screen == .editor {
            openEditorMenu()
            return
        }
        guard screen == .playing else { return }
        actionHeld = false
        gasHeld = false; brakeHeld = false; handbrakeHeld = false
        sound.play("click", volume: 0.6)
        showScreen(.paused)
    }

    // MARK: - Menu dev

    /// Source unique de visibilité du compteur : activé ET écran
    /// HUD. Appelée par showScreen, le toggle et la mise à jour.
    private func refreshDevLabelVisibility(hudVisible: Bool? = nil) {
        let visible = hudVisible ?? (screen == .playing
            || screen == .paused || screen == .editor
            || screen == .pc || screen == .shop)
        devLabel?.isHidden = !(visible && devFPSEnabled)
    }

    private func refreshDevButtons() {
        devMenuButton?.setTitle(planText(
            "05 / Dev — compteur FPS : \(devFPSEnabled ? "oui" : "non")"),
            for: .normal)
        guard devButtons.count == 6 else { return }
        let tierName = devForcedTier < 0 ? "auto" : "\(devForcedTier)"
        let titles = ["FPS \(devFPSEnabled ? "oui" : "non")",
                      "Palier \(tierName)",
                      "Outils \(devUnlockTools ? "libres" : "normaux")",
                      "Heure \(String(format: "%.2f", daylight))",
                      "Carte \(devMiniMapEnabled ? "oui" : "non")",
                      "Recharger"]
        for (b, t) in zip(devButtons, titles) {
            b.setTitle(planText(t), for: .normal)
        }
    }

    @objc private func devToggleFPS() {
        // Assignation explicite (pas toggle() sur propriété
        // calculée UserDefaults) : état immédiat + persistance.
        devFPSEnabled = !devFPSEnabled
        refreshDevLabelVisibility()
        refreshDevButtons()
        toast(devFPSEnabled ? "Compteur FPS activé" : "Compteur FPS masqué")
    }

    @objc private func devToggleMiniMap() {
        devMiniMapEnabled = !devMiniMapEnabled
        refreshMiniMapVisibility()
        refreshDevButtons()
        toast(devMiniMapEnabled ? "Mini-map affichée"
                                : "Mini-map masquée")
    }

    private func buildDevLayoutEditor() {
        devLayoutView = DevLayoutEditorView(document: devLayoutDocument)
        devLayoutView.isHidden = true
        devLayoutView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(devLayoutView)
        NSLayoutConstraint.activate([
            devLayoutView.leadingAnchor.constraint(
                equalTo: view.leadingAnchor),
            devLayoutView.trailingAnchor.constraint(
                equalTo: view.trailingAnchor),
            devLayoutView.topAnchor.constraint(equalTo: view.topAnchor),
            devLayoutView.bottomAnchor.constraint(
                equalTo: view.bottomAnchor),
        ])
        devLayoutView.onClose = { [weak self] saved in
            self?.toast(saved
                ? "Retour au jeu — brouillon grille sauvegardé"
                : "Retour au jeu — brouillon NON sauvegardé")
        }
        devLayoutView.onDocumentChanged = { [weak self] doc in
            self?.devLayoutDocument = doc
        }
        devLayoutView.onExtract = { [weak self] doc in
            self?.shareDevLayoutExtraction(doc)
        }
        devLayoutView.onImportRequest = { [weak self] in
            self?.importDevLayoutTapped()
        }
        devLayoutView.onRestoreRequest = { [weak self] in
            self?.confirmRestoreDevBlankMap()
        }
        refreshDevLayoutButtons()
    }

    /// Libellés dev selon l'état local : avant effacement,
    /// l'option annonce l'effacement ; après, la grille vide
    /// et la restauration disponible dans l'éditeur.
    private func refreshDevLayoutButtons() {
        let menuTitle = devBlankMapActive
            ? "06 / Dev — grille fixe · map vide"
            : "06 / Dev — effacer map + grille fixe"
        devLayoutMenuButton?.setTitle(
            planText(menuTitle), for: .normal)
        let pauseTitle = devBlankMapActive
            ? "Éditeur dev — grille fixe"
            : "Dev — effacer map + grille"
        devLayoutPauseButton?.setTitle(
            planText(pauseTitle), for: .normal)
        devLayoutView?.setRestoreAvailable(devBlankMapActive)
    }

    /// Sélection de l'option dev : si la map vide est déjà
    /// active, ouvrir directement la grille. Sinon confirmation
    /// explicite, sauvegarde automatique, puis effacement
    /// complet de la map officielle sur cet appareil seulement.
    @objc private func openDevLayoutEditor() {
        sound.play("click", volume: 0.7)
        if devBlankMapActive {
            presentDevLayoutEditor()
            toast("Map dev vide — grille fixe 2 m")
            return
        }
        var message = "Sur cet appareil seulement, la map "
            + "officielle complète et les 3 emplacements "
            + "sandbox seront effacés pour partir d'une map "
            + "vide à agencer sur grille fixe 2 m. Avant "
            + "l'effacement, une sauvegarde complète vérifiée "
            + "(.vmsave) et l'extraction de l'agencement "
            + "actuel sont écrites automatiquement dans "
            + "Exports ; si la sauvegarde n'est pas complète, "
            + "rien n'est effacé. Progression, cash, "
            + "propriétés et maps du créateur sont conservés. "
            + "Aucun effet sur le repo ni sur d'autres "
            + "appareils. Restauration ensuite par le bouton "
            + "« Restaurer map » de l'éditeur."
        if currentContract != nil {
            message += " Le contrat en cours sera abandonné "
                + "avant la sauvegarde."
        }
        let alert = UIAlertController(
            title: "Effacer la map du jeu ?",
            message: message,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(
            title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(
            title: "Sauvegarder et effacer",
            style: .destructive) { [weak self] _ in
            self?.performDevMapErase()
        })
        present(alert, animated: true)
    }

    private func presentDevLayoutEditor() {
        if screen == .paused || screen == .menu {
            showScreen(.playing)
        }
        devLayoutDocument = devLayoutView.document
        refreshDevLayoutButtons()
        view.bringSubviewToFront(devLayoutView)
        devLayoutView.open(centeredAt: playerPos)
    }

    /// Effacement dev : sauvegarde d'abord, effacement
    /// seulement si les deux fichiers sont écrits. Annulation
    /// ou échec de sauvegarde = rien n'est effacé.
    private func performDevMapErase() {
        // État campagne à jour dans la sauvegarde : contrat en
        // cours abandonné proprement, delta et munitions sauvés.
        if isCampaign && currentContract != nil {
            settleContract(success: false, reason: "abandon")
            currentContract = nil
        }
        if isCampaign {
            syncAmmoToInventory()
            saveCampaignDelta()
        }
        campaign.save()
        DevLayoutStore.saveDraft(devLayoutView.document)
        guard let backup = UserStorage.writeVerifiedExportFile(
                prefix: "sauvegarde-avant-effacement-dev"),
              let layoutBackup = DevLayoutStore.writeExtraction(
                devLayoutView.document,
                prefix: "sauvegarde-agencement-avant-effacement-dev"),
              let layoutData = try? Data(contentsOf: layoutBackup),
              DevLayoutDocument.decoded(layoutData) != nil
        else {
            toast("Sauvegarde automatique impossible — "
                  + "effacement annulé, map intacte")
            sound.play("empty", volume: 0.7)
            return
        }
        // Sauvegardes écrites : effacement local seulement.
        UserStorage.setDevBlankMap(
            backup: backup, layoutBackup: layoutBackup)
        UserStorage.removeOfficialMapPersistence()
        let empty = DevLayoutDocument.empty()
        devLayoutDocument = empty
        devLayoutView.resetDocument(empty)
        enterDevBlankWorld()
        refreshDevLayoutButtons()
        presentDevLayoutEditor()
        sound.play("success", volume: 0.8)
        toast("Map effacée sur cet appareil — sauvegarde : "
              + backup.lastPathComponent)
    }

    /// Monde vide jouable : aucun système officiel ne doit
    /// régénérer l'ancienne map tant que l'état dev est actif.
    private func enterDevBlankWorld() {
        exitVehicleState()
        charges.removeAll(); rockets.removeAll()
        particles.removeAll(); rubbleChunks.removeAll()
        pendingDeposits.removeAll(); voxelBodies.removeAll()
        bloodTrail.removeAll(); people.removeAll()
        temporaryBarrages.removeAll()
        currentContract = nil
        contractObjectives = []
        objectiveIndex = 0
        mission = nil
        alarmTriggered = false
        detection = 0
        alertLevel = 0; alertHeat = 0
        policeLastKnownPos = nil
        policeLastContactAge = 999
        policeSearchTimer = 0
        pristineKind = ""
        pristineHashes = []
        pristineCacheKind = ""
        pristineSnapshotForCache = nil
        persistedStreamChunks = []
        mode = .hub
        daylight = 0.78
        objectiveOverride =
            "Map dev vide · grille fixe 2 m · Pause = éditeur dev"
        world.buildDevBlankMap()
        renderer?.unloadWorldGPU()
        playerPos = world.spawn
        playerVel = SIMD3(0, 0, 0)
        yaw = 0; pitch = 0
        // Hotbar campagne sans matériaux : l'agencement se
        // fait dans l'éditeur dev, pas en construction libre.
        // Munitions = inventaire, jamais illimitées ici, pour
        // ne pas écraser la progression à la resynchronisation.
        slots = [.sledge, .torch, .knife, .pistol, .revolver,
                 .autoPistol, .charge, .rocket]
        chargeAmmo = campaign.state.inventory["charge"] ?? 0
        rocketAmmo = campaign.state.inventory["rocket"] ?? 0
        bulletAmmo = campaign.state.inventory["bullet"] ?? 24
        rebuildHotbar()
        updateObjectiveLabel()
        refreshCampaignHUD()
        showScreen(.playing)
    }

    /// Restauration claire : confirmation, extraction
    /// automatique de l'agencement courant, restauration
    /// sélective de la map sauvegardée. La progression
    /// actuelle n'est jamais écrasée par l'ancienne.
    private func confirmRestoreDevBlankMap() {
        guard devBlankMapActive else { return }
        guard let backup = UserStorage.devBlankBackupURL,
              FileManager.default.fileExists(
                atPath: backup.path) else {
            // Sauvegarde supprimée/illisible : jamais coincé.
            // Sortie explicite possible vers la map officielle
            // pristine, progression conservée, ancienne map
            // perdue seulement si la sauvegarde l'est vraiment.
            let alert = UIAlertController(
                title: "Sauvegarde introuvable",
                message: "La sauvegarde d'avant effacement est "
                    + "absente de cet appareil : la map vide "
                    + "est conservée. Tu peux aussi sortir de "
                    + "la map vide sans restaurer : la map "
                    + "officielle repartira pristine, "
                    + "progression, cash et propriétés "
                    + "conservés, dégâts et slots sandbox "
                    + "d'avant effacement perdus.",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(
                title: "Garder la map vide", style: .cancel))
            alert.addAction(UIAlertAction(
                title: "Sortir sans restaurer",
                style: .destructive) { [weak self] _ in
                guard let self = self else { return }
                _ = DevLayoutStore.writeExtraction(
                    self.devLayoutView.document,
                    prefix: "agencement-avant-sortie-dev")
                UserStorage.clearDevBlankMap()
                self.devLayoutView.isHidden = true
                self.refreshDevLayoutButtons()
                self.startCampaign(
                    mode: .hub,
                    title: self.loadingTitleFor(.hub),
                    objective: "Map officielle pristine — "
                        + "progression conservée")
            })
            present(alert, animated: true)
            return
        }
        let layoutMissing = UserStorage.devBlankLayoutBackupURL
            .map { !FileManager.default.fileExists(atPath: $0.path) }
            ?? true
        var message = "L'agencement actuel est d'abord extrait "
            + "automatiquement dans Exports, puis la map "
            + "sauvegardée avant effacement ("
            + backup.lastPathComponent
            + ") est restaurée sur cet appareil. "
            + "Progression, cash, propriétés actuels et maps "
            + "du créateur sont conservés."
        message += layoutMissing
            ? " L'ancien brouillon d'agencement est introuvable : "
                + "il ne sera pas restauré."
            : " L'ancien brouillon d'agencement est aussi restauré."
        let alert = UIAlertController(
            title: "Restaurer la map sauvegardée ?",
            message: message,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(
            title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(
            title: "Extraire et restaurer",
            style: .default) { [weak self] _ in
            self?.performDevMapRestore(backup: backup)
        })
        present(alert, animated: true)
    }

    private func performDevMapRestore(backup: URL) {
        guard let currentExtraction =
                DevLayoutStore.writeExtraction(
                    devLayoutView.document,
                    prefix: "agencement-avant-restauration-dev")
        else {
            toast("Extraction de l'agencement impossible — "
                  + "restauration annulée")
            return
        }
        guard let data = try? Data(contentsOf: backup) else {
            toast("Sauvegarde illisible — map vide conservée")
            return
        }
        do {
            _ = try UserStorage.restoreMapBackupData(data)
        } catch {
            toast("Sauvegarde invalide — map vide conservée, "
                  + "rien n'a été restauré")
            return
        }
        // Ancien brouillon d'agencement, s'il est lisible.
        if let layoutURL = UserStorage.devBlankLayoutBackupURL,
           let layoutData = try? Data(contentsOf: layoutURL),
           let doc = DevLayoutDocument.decoded(layoutData) {
            devLayoutDocument = doc
            devLayoutView.resetDocument(doc)
        }
        UserStorage.clearDevBlankMap()
        devLayoutView.isHidden = true
        refreshDevLayoutButtons()
        sound.play("success", volume: 0.8)
        toast("Map restaurée — agencement extrait : "
              + currentExtraction.lastPathComponent)
        startCampaign(mode: .hub, title: loadingTitleFor(.hub),
                      objective: "Map restaurée — progression "
                          + "actuelle conservée")
    }

    @objc private func extractDevLayoutTapped() {
        shareDevLayoutExtraction(devLayoutView.document)
    }

    private func shareDevLayoutExtraction(_ doc: DevLayoutDocument) {
        devLayoutDocument = doc
        DevLayoutStore.saveDraft(doc)
        guard let url = DevLayoutStore.writeExtraction(doc) else {
            toast("Extraction impossible")
            return
        }
        let share = UIActivityViewController(
            activityItems: [url], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = view
        present(share, animated: true)
        toast("Map extraite grille 2 m : \(doc.pieces.count) "
              + "pièce(s), \(url.lastPathComponent)")
    }

    private func importDevLayoutTapped() {
        devLayoutImportPending = true
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.json, .data], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    /// Source unique de visibilité mini-map : activée ET en jeu
    /// (pas menu/éditeur/PC/boutique). showScreen ne la rallume
    /// jamais si le toggle est coupé.
    private func refreshMiniMapVisibility() {
        miniMapView?.isHidden = !(devMiniMapEnabled
            && (screen == .playing || screen == .paused))
    }

    /// Instantané mini-map à 10 Hz : routes/bâtiments filtrés au
    /// rayon affiché, objectif, QG, commerces, propriétés,
    /// police, personnes et véhicules proches. Rayon intérieur
    /// resserré, extérieur moyen, véhicule large, lissé.
    private func updateMiniMap() {
        guard devMiniMapEnabled, screen == .playing,
              let miniMapView else { return }
        miniMapTimer += frameTimeEMA
        guard miniMapTimer >= 0.1 else { return }
        miniMapTimer = 0
        let targetRadius: Float = drivingIndex != nil ? 260
            : (interiorFactor > 0.5 ? 70 : 140)
        miniMapRadius += (targetRadius - miniMapRadius) * 0.25
        let radius = miniMapRadius
        let viewRect = MapRect(
            minX: playerPos.x - radius * 1.6,
            maxX: playerPos.x + radius * 1.6,
            minZ: playerPos.z - radius * 1.6,
            maxZ: playerPos.z + radius * 1.6)
        var points: [MiniMapPoint] = []
        if let objective = currentObjective() {
            points.append(MiniMapPoint(
                pos: objective.target, kind: .objective,
                label: objective.title, active: true))
        } else if isMission {
            points.append(MiniMapPoint(
                pos: world.escapeCenter, kind: .objective,
                label: "Fuite", active: true))
        }
        if isCampaign {
            for (id, pos) in world.campaignMarkers {
                if id == "pc" {
                    // Monde unifié : le marqueur PC est au site
                    // réel du QG actif, toujours le bon QG.
                    points.append(MiniMapPoint(
                        pos: pos, kind: .headquarters,
                        label: activeProperty().title,
                        active: true))
                } else if id == "dealer" || id == "armurier"
                            || (id.hasPrefix("shop-")
                                && simd_length(pos - playerPos)
                                    < radius * 1.6) {
                    points.append(MiniMapPoint(
                        pos: pos, kind: .shop, label: id))
                } else if id.hasPrefix("property-") {
                    let propertyID = String(id.dropFirst(9))
                    // QG actif déjà marqué par le PC : pas de
                    // doublon, les autres propriétés restent
                    // épinglées au bord comme directions.
                    guard campaign.state.activeHQ != propertyID
                        && !campaign.state.ownsProperty(propertyID)
                    else { continue }
                    points.append(MiniMapPoint(
                        pos: pos, kind: .property,
                        label: propertyID, active: false))
                }
            }
        }
        for person in people where person.deadTimer < 0 {
            let dx = person.pos.x - playerPos.x
            let dz = person.pos.z - playerPos.z
            guard dx * dx + dz * dz
                    <= radius * radius * 2.1 else { continue }
            let isPolice = person.role == .police
                || person.role == .delorme
            points.append(MiniMapPoint(
                pos: person.pos,
                kind: isPolice ? .police : .person,
                label: person.name))
        }
        for vehicle in world.vehicles {
            let dx = vehicle.pos.x - playerPos.x
            let dz = vehicle.pos.z - playerPos.z
            guard dx * dx + dz * dz
                    <= radius * radius * 2.1 else { continue }
            points.append(MiniMapPoint(
                pos: vehicle.pos,
                kind: vehicle.policeID != nil ? .police : .vehicle,
                label: vehicle.name))
        }
        if devBlankMapActive {
            miniMapView.snapshot = MiniMapSnapshot(
                playerPos: playerPos, yaw: yaw,
                radiusMeters: radius,
                roads: [], buildings: [], waterRects: [],
                districts: [MiniMapDistrict(
                    title: "Map dev vide — grille 2 m",
                    rect: MapRect(minX: 0, maxX: 1920,
                                  minZ: 0, maxZ: 1536))],
                points: [], alertLevel: 0)
            return
        }
        var districts = StreamWorld.districts.map {
            MiniMapDistrict(
                title: $0.title,
                rect: MapRect(
                    minX: Float($0.minChunkX * 32),
                    maxX: Float(($0.maxChunkX + 1) * 32),
                    minZ: Float($0.minChunkZ * 32),
                    maxZ: Float(($0.maxChunkZ + 1) * 32)))
        }
        // Quartiers du cœur historique et de l'expansion, en
        // plus des 16 quartiers streamés : la mini-map montre
        // la ville entière, pas seulement le domaine.
        districts.append(contentsOf: [
            MiniMapDistrict(
                title: "Villa Côtière",
                rect: MapRect(minX: 832, maxX: 1088,
                              minZ: 672, maxZ: 864)),
            MiniMapDistrict(
                title: "Hangar Côtier",
                rect: MapRect(minX: 32, maxX: 192,
                              minZ: 32, maxZ: 192)),
            MiniMapDistrict(
                title: "Docks de l'Anse",
                rect: MapRect(minX: 64, maxX: 512,
                              minZ: 1152, maxZ: 1472)),
            MiniMapDistrict(
                title: "Zone des Ateliers",
                rect: MapRect(minX: 640, maxX: 1216,
                              minZ: 1184, maxZ: 1472)),
            MiniMapDistrict(
                title: "Centre-Ville",
                rect: MapRect(minX: 1408, maxX: 1856,
                              minZ: 384, maxZ: 1024)),
            MiniMapDistrict(
                title: "Baie de la Villa",
                rect: World.LiteralLayout.bayRect),
            MiniMapDistrict(
                title: "Circuit Sud-Est",
                rect: World.LiteralLayout.circuitRect),
        ])
        let waterRects = (StreamWorld.coastWaterRects + [
            MapRect(minX: 0, maxX: 1920, minZ: 1480, maxZ: 1536),
            MapRect(minX: 1880, maxX: 1920, minZ: 0, maxZ: 1536),
            MapRect(minX: 0, maxX: 640, minZ: 450, maxZ: 512),
            MapRect(minX: 615, maxX: 640, minZ: 0, maxZ: 450),
            MapRect(minX: 0, maxX: 102, minZ: 119, maxZ: 131),
            MapRect(minX: 161, maxX: 176, minZ: 32, maxZ: 128),
            MapRect(minX: 0, maxX: 64, minZ: 452, maxZ: 512),
        ]).filter { $0.intersects(viewRect) }
        miniMapView.snapshot = MiniMapSnapshot(
            playerPos: playerPos, yaw: yaw,
            radiusMeters: radius,
            roads: world.roadRects.filter {
                $0.intersects(viewRect)
            },
            buildings: world.buildingSpecs
                .map(\.footprint)
                .filter { $0.intersects(viewRect) },
            waterRects: waterRects,
            districts: districts,
            points: points,
            alertLevel: isCampaign ? alertLevel : 0)
    }

    @objc private func devCycleTier() {
        devForcedTier = devForcedTier >= 2 ? -1 : devForcedTier + 1
        renderer?.setForcedTier(devForcedTier)
        refreshDevButtons()
        toast(devForcedTier < 0 ? "Palier qualité : automatique"
                                : "Palier qualité forcé : \(devForcedTier)")
    }

    @objc private func devToggleTools() {
        devUnlockTools = !devUnlockTools
        rebuildHotbar()
        refreshDevButtons()
        toast(devUnlockTools ? "Outils débloqués (dev)"
                             : "Outils : progression normale")
    }

    @objc private func devCycleDaylight() {
        // Lever du soleil, jour, fin d'après-midi, nuit.
        let steps: [Float] = [0.78, 1.0, 0.55, 0.15]
        let next = steps.first(where: { $0 < daylight - 0.01 }) ?? steps[0]
        daylight = next
        refreshDevButtons()
        toast("Heure de lumière : \(String(format: "%.2f", daylight))")
    }

    private func updateDevLabel(dt: Float) {
        if world.brickCapRefusals > lastBrickCapRefusals {
            lastBrickCapRefusals = world.brickCapRefusals
            toast("Limite de briques : destruction prioritaire")
        }
        guard devFPSEnabled, let devLabel = devLabel else {
            devLabel?.isHidden = true
            return
        }
        refreshDevLabelVisibility()
        let fps = dt > 0 ? 1 / dt : 0
        let fpsAvg = frameTimeEMA > 0 ? 1 / frameTimeEMA : 0
        let stats = renderer?.devStats
        let tier = stats?.tier ?? -1
        let forced = (stats?.forcedTier ?? -1) >= 0 ? " forcé" : " auto"
        let viewDist = stats?.viewDistance ?? 0
        let gpuMs = stats?.gpuMs ?? 0
        let drawable = mtkView.drawableSize
        devLabel.text = planText(String(format:
            " FPS %.0f  moy %.0f  frame %.1f ms\n"
            + " pire %.1f ms  GPU %.1f ms\n"
            + " palier %d%@  vue %.0f m  rendu x%.2f\n"
            + " drawable %.0fx%.0f  particules %d/%d\n"
            + " gravats %d  charges %d  roquettes %d\n"
            + " pos %.1f, %.1f, %.1f  lumière %.2f\n"
            + " briques %d/%d sentinelles %d refus %d\n"
            + " évincées %d morceaux %d humains %d colis %d\n"
            + " architecture %d bâtiment(s) %d escalier(s) "
            + "%d violation(s)\n"
            + " mémoire monde %.1f Mo (creux)",
            fps, fpsAvg, dt * 1000, devWorstFrame * 1000, gpuMs,
            tier, forced, viewDist, renderScale,
            drawable.width, drawable.height,
            particles.count, particleCap,
            rubbleChunks.count, charges.count, rockets.count,
            playerPos.x, playerPos.y, playerPos.z, daylight,
            world.allocatedBrickCount, World.maxAllocatedBricks,
            world.sentinelBrickCount, world.brickCapRefusals,
            world.evictedBrickCount, voxelBodies.count,
            people.count, campaign.deliveredOrders.count,
            world.buildingSpecs.count, world.stairSpecs.count,
            world.architectureViolations.count,
            Float(world.worldMemoryBytes(
                atlasCapacityBricks: renderer?.atlasCapacityBricks ?? 0))
                / 1_048_576)
            + loadingDevLine()
            + vehicleDevLine())
    }

    @objc private func resumeTapped() {
        sound.play("click", volume: 0.6)
        showScreen(.playing)
    }

    @objc private func restartTapped() {
        sound.play("click", volume: 0.6)
        if isCampaign {
            if currentContract != nil {
                settleContract(success: false, reason: "abandon")
            }
            startCampaign(mode: mode, title: loadingTitleFor(mode),
                          objective: "Rechargement propre")
        } else {
            startGame(mode: mode)
        }
    }

    @objc private func nextMissionTapped() {
        if isCampaign {
            if currentContract?.id == "c05"
                && campaign.state.hasFlag("done-c05") {
                startCampaign(mode: .transition,
                              title: "Corniche de Cap-Saphir",
                              objective: "Lever du soleil, radio de Nora")
            } else if mode == .transition {
                startCampaign(mode: .openWorld, title: "Cap-Saphir",
                              objective: "Acte I — Permis de casser")
            } else {
                startCampaign(mode: .hub, title: activeProperty().title,
                              objective: "Retour au QG")
            }
        } else if case .story(let m) = mode, m < missions.count {
            startGame(mode: .story(mission: m + 1))
        } else {
            showScreen(.missions)
        }
    }

    @objc private func resetVillaTapped() {
        if devBlankMapActive {
            world.buildDevBlankMap()
            charges.removeAll(); rockets.removeAll()
            particles.removeAll(); rubbleChunks.removeAll()
            pendingDeposits.removeAll(); voxelBodies.removeAll()
            bloodTrail.removeAll(); people.removeAll()
            playerPos = world.spawn
            playerVel = SIMD3(0, 0, 0)
            yaw = 0; pitch = 0
            toast("Map dev vide déjà effacée")
            showScreen(.playing)
            return
        }
        world.buildVilla(variant: 0)
        charges.removeAll(); rockets.removeAll(); particles.removeAll(); rubbleChunks.removeAll(); pendingDeposits.removeAll()
        voxelBodies.removeAll(); bloodTrail.removeAll()
        playerPos = world.spawn
        playerVel = SIMD3(0, 0, 0)
        yaw = 0; pitch = 0
        sound.play("click", volume: 0.7)
        toast("Villa réinitialisée")
        showScreen(.playing)
    }

    private func slotFileURL(_ slot: Int) -> URL {
        UserStorage.sandboxURL(slot: slot)
    }

    @objc private func saveSlotTapped(_ sender: UIButton) {
        guard !devBlankMapActive else {
            toast("Map dev vide : slots sandbox effacés, "
                  + "restaure la map sauvegardée d'abord")
            return
        }
        let data = world.encodeSave()
        do {
            try data.write(to: slotFileURL(sender.tag), options: .atomic)
            sound.play("success", volume: 0.6)
            toast("Sauvegardé dans l'emplacement \(sender.tag)")
        } catch {
            toast("Échec de la sauvegarde")
        }
        showScreen(.playing)
    }

    @objc private func loadSlotTapped(_ sender: UIButton) {
        guard !devBlankMapActive else {
            toast("Map dev vide : slots sandbox effacés, "
                  + "restaure la map sauvegardée d'abord")
            return
        }
        guard let data = try? Data(contentsOf: slotFileURL(sender.tag)) else {
            toast("Emplacement \(sender.tag) vide")
            return
        }
        if world.decodeSave(data) {
            if world.loadedLegacySave {
                let o = world.legacyOffsetVoxels
                world.loot = []; world.cameras = []
                world.propaneTanks = []
                world.setSpawn(SIMD3(Float(o.0 + 80) * World.voxelSize,
                                     World.groundMeters,
                                     Float(o.2 + 80) * World.voxelSize))
                world.setEscapeCenter(world.spawn)
                playerPos = world.spawn
            }
            charges.removeAll(); rockets.removeAll(); particles.removeAll(); rubbleChunks.removeAll(); pendingDeposits.removeAll()
            exitVehicleState()
            playerPos = world.spawn
            sound.play("success", volume: 0.6)
            toast("Emplacement \(sender.tag) chargé")
            showScreen(.playing)
        } else {
            toast("Sauvegarde illisible")
        }
    }

    @objc private func slotTapped(_ sender: UIButton) {
        guard sender.tag < slots.count, drivingIndex == nil else { return }
        let kind = slots[sender.tag]
        if isLocked(kind) {
            sound.play("click", volume: 0.35)
            lightHaptic.impactOccurred(intensity: 0.5)
            toast(isCampaign
                  ? "Verrouillé — à acheter au PC du QG"
                  : kind == .charge
                      ? "Verrouillé — finir la mission 1"
                      : "Verrouillé — finir la mission 2")
            refreshHotbarSelection()
            return
        }
        if sender.tag != selectedSlot {
            selectedSlot = sender.tag
            equipTimer = 0.22
            selectionHaptic.selectionChanged()
            // Chaque outil « sonne » à la prise en main : masse
            // sourde, chalumeau qui s'amorce, charge qui bippe.
            switch kind {
            case .sledge: sound.play("equip", volume: 0.8)
            case .torch: sound.play("torch", volume: 0.35)
            case .charge: sound.play("arm", volume: 0.5)
            case .rocket: sound.play("equip", volume: 0.65)
            case .knife: sound.play("swing", volume: 0.4)
            case .pistol, .revolver, .autoPistol:
                sound.play("equip", volume: 0.7)
            case .matConcrete, .matWood, .matBrick, .matGlass:
                sound.play("place", volume: 0.5)
            }
        }
        refreshHotbarSelection()
    }

    @objc private func actionDown() {
        if drivingIndex != nil { gasHeld = true; return }
        actionHeld = true
        doorActionConsumedHold = false
        impactHaptic.prepare()
        tryAction(fromPress: true)
    }

    @objc private func actionUp() {
        gasHeld = false
        actionHeld = false
        doorActionConsumedHold = false
    }

    @objc private func jumpDown() {
        guard screen == .playing else { return }
        if drivingIndex != nil { brakeHeld = true; return }
        if inWater {
            playerVel.y = 3.6
        } else if onGround {
            playerVel.y = 7.6
            onGround = false
            lightHaptic.impactOccurred(intensity: 0.45)
        }
    }

    @objc private func jumpUp() {
        brakeHeld = false
    }

    @objc private func handbrakeDown() { handbrakeHeld = true }
    @objc private func handbrakeUp() { handbrakeHeld = false }

    // MARK: - Démarrage de partie

    private func startGame(mode newMode: GameMode) {
        mode = newMode
        sound.start()
        sound.startMusic()
        sound.startAmbience()
        interiorFactor = 0; interiorTarget = 0; fireLevel = 0
        charges.removeAll(); rockets.removeAll(); particles.removeAll(); rubbleChunks.removeAll(); pendingDeposits.removeAll()
        alarmTriggered = false
        detection = 0
        lootTaken = 0
        money = 0
        health = 100
        shake = 0
        collapseTimer = -1
        explosionFlash = nil
        actionHeld = false
        exitVehicleState()
        doorActionConsumedHold = false
        aimedDoorIndex = nil
        actionCooldown = 0
        equipTimer = 0.22
        recoilTimer = 0
        hitmarkerTimer = 0
        torchAccumulator = 0

        switch newMode {
        case .story(let m):
            let def = missions[m - 1]
            if devBlankMapActive {
                mission = nil
                daylight = 0.78
                world.buildDevBlankMap()
                timeLeft = 0
                objectiveOverride =
                    "Map dev vide · grille fixe 2 m"
            } else {
                mission = def
                objectiveOverride = nil
                daylight = def.daylight
                world.buildVilla(variant: def.variant)
                // Ne garder que les caméras de la mission
                for i in world.cameras.indices
                where i >= def.cameraCount {
                    world.cameras[i].alive = false
                }
                timeLeft = def.timeLimit
            }
            // Tous les outils visibles ; charge/roquette portent un
            // cadenas tant que leur mission de déblocage n'est pas faite.
            slots = [.sledge, .torch, .knife, .pistol, .charge, .rocket]
            chargeAmmo = 8
            rocketAmmo = 6
            bulletAmmo = 48
        case .sandbox:
            mission = nil
            daylight = 0.78 // lever du soleil
            if devBlankMapActive {
                world.buildDevBlankMap()
                objectiveOverride =
                    "Map dev vide · grille fixe 2 m"
            } else {
                objectiveOverride = nil
                world.buildVilla(variant: 0)
                for i in world.cameras.indices {
                    world.cameras[i].alive = false
                }
            }
            timeLeft = 0
            slots = [.sledge, .torch, .knife, .pistol, .revolver,
                     .autoPistol, .charge, .rocket,
                     .matConcrete, .matWood, .matBrick, .matGlass]
            chargeAmmo = -1   // illimité
            rocketAmmo = -1
            bulletAmmo = -1
        case .customMission, .customSandbox:
            objectiveOverride = nil
            // Recharger l'instantané pré-test : chaque test (et chaque
            // recommencer) repart de la map intacte, objets compris.
            if let snapshot = editorSnapshotData {
                _ = decodeMapData(snapshot)
            }
            world.prepareForPlay()
            let meta = currentMapMeta
            daylight = meta?.daylight ?? 1
            if newMode == .customMission {
                let def = MissionDef(
                    title: meta?.name ?? "Ma map",
                    subtitle: "",
                    requiredLoot: max(1, meta?.requiredLoot ?? 1),
                    timeLimit: meta?.timeLimit ?? 90,
                    cameraCount: world.cameras.count,
                    variant: 0,
                    daylight: daylight,
                    rewardText: "")
                mission = def
                timeLeft = def.timeLimit
                slots = [.sledge, .torch, .knife, .pistol, .charge, .rocket]
                chargeAmmo = 8
                rocketAmmo = 6
                bulletAmmo = 48
            } else {
                mission = nil
                timeLeft = 0
                slots = [.sledge, .torch, .knife, .pistol, .revolver,
                         .autoPistol, .charge, .rocket,
                         .matConcrete, .matWood, .matBrick, .matGlass]
                chargeAmmo = -1
                rocketAmmo = -1
                bulletAmmo = -1
            }
        case .hub, .contract, .openWorld, .transition:
            prepareCampaignWorld(newMode)
        }

        playerPos = world.spawn
        playerVel = SIMD3(0, 0, 0)
        yaw = isCustom ? (currentMapMeta?.spawnYaw ?? 0) : pendingSpawnYaw
        pitch = 0
        selectedSlot = 0
        spawnPeopleForMode()
        rebuildHotbar()
        updateObjectiveLabel()
        moneyLabel.text = isCampaign ? planText("  \(campaign.state.cash) €  ") : ""
        moneyLabel.isHidden = !isCampaign
        timerLabel.text = ""
        timerLabel.isHidden = true
        showScreen(.playing)

        if isCampaign {
            toast(campaignBriefingToast())
        } else if let def = mission {
            toast("Voler \(def.requiredLoot) objets, puis fuir")
        }
    }

    private func updateObjectiveLabel() {
        // Une ligne courte, jamais tronquée ni recouverte : en
        // sandbox rien en haut d'écran, en mission le compte de
        // butin et l'état (préparation / alarme) en quelques mots.
        if let objectiveOverride = objectiveOverride {
            objectiveLabel.text = planText("  \(objectiveOverride)  ")
            objectiveLabel.isHidden = false
            objectiveLabel.layer.borderColor = alertLevel > 0
                ? PlanPalette.alert.cgColor : PlanPalette.line.cgColor
            return
        }
        guard let def = mission else {
            objectiveLabel.text = ""
            objectiveLabel.isHidden = true
            return
        }
        objectiveLabel.isHidden = false
        if alarmTriggered {
            objectiveLabel.text = planText(
                "  Alarme · Butin \(lootTaken)/\(def.requiredLoot) · Fuir  ")
            objectiveLabel.layer.borderColor = PlanPalette.alert.cgColor
        } else {
            objectiveLabel.text = planText(
                "  Préparation · Butin \(lootTaken)/\(def.requiredLoot)  ")
            objectiveLabel.layer.borderColor = PlanPalette.line.cgColor
        }
    }

    // MARK: - Tactile (joystick + visée)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard screen == .playing || screen == .editor else { return }
        if screen == .editor && editorMenuOpen { return }
        for touch in touches {
            let p = touch.location(in: view)
            // En édition, un doigt sur une barre/palette ne doit ni
            // déplacer le joystick ni faire tourner la caméra.
            if screen == .editor && editorPointInBars(p) { continue }
            if p.x < view.bounds.width * 0.42 && joystickTouch == nil {
                joystickTouch = touch
                joystickOrigin = p
                joystickVector = .zero
                moveJoystickUI(to: p, knob: p)
            } else if lookTouch == nil {
                lookTouch = touch
                lookLast = p
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard screen == .playing || screen == .editor else { return }
        for touch in touches {
            let p = touch.location(in: view)
            if touch === joystickTouch {
                var dx = p.x - joystickOrigin.x
                var dy = p.y - joystickOrigin.y
                let len = sqrt(dx * dx + dy * dy)
                let maxR: CGFloat = 40 * hudScale
                if len > maxR {
                    dx = dx / len * maxR
                    dy = dy / len * maxR
                }
                joystickVector = CGPoint(x: dx / maxR, y: dy / maxR)
                moveJoystickUI(to: joystickOrigin,
                               knob: CGPoint(x: joystickOrigin.x + dx,
                                             y: joystickOrigin.y + dy))
            } else if touch === lookTouch {
                // Delta borné : un saut tactile ne fait plus tourner
                // la caméra d'un coup sec.
                let dx = clampf(Float(p.x - lookLast.x), -42, 42)
                let dy = clampf(Float(p.y - lookLast.y), -42, 42)
                lookLast = p
                // Sur iPad, un point est physiquement plus grand :
                // sensibilité par point réduite pour le même geste.
                let lookSensitivity: Float = isPad ? 0.0032 : 0.0042
                if drivingIndex != nil {
                    camYawOffset = clampf(
                        camYawOffset + dx * lookSensitivity, -2.75, 2.75)
                    camPitchOffset = clampf(
                        camPitchOffset - dy * lookSensitivity, -0.65, 0.55)
                } else {
                    yaw += dx * lookSensitivity
                    pitch = clampf(pitch - dy * lookSensitivity, -1.45, 1.45)
                }
                lookSway.x = clampf(lookSway.x + dx * 0.0016, -0.05, 0.05)
                lookSway.y = clampf(lookSway.y + dy * 0.0012, -0.04, 0.04)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouches(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouches(touches)
    }

    private func endTouches(_ touches: Set<UITouch>) {
        for touch in touches {
            if touch === joystickTouch {
                joystickTouch = nil
                joystickVector = .zero
                let home = joystickHome
                moveJoystickUI(to: home, knob: home)
            }
            if touch === lookTouch {
                lookTouch = nil
            }
        }
    }

    private func moveJoystickUI(to center: CGPoint, knob: CGPoint) {
        let knobSize = joystickKnobSize
        joystickBase.frame = CGRect(x: center.x - joystickSize / 2,
                                    y: center.y - joystickSize / 2,
                                    width: joystickSize, height: joystickSize)
        joystickKnob.frame = CGRect(x: knob.x - knobSize / 2,
                                    y: knob.y - knobSize / 2,
                                    width: knobSize, height: knobSize)
    }

    // MARK: - Boucle de jeu

    private var eyePos: SIMD3<Float> { playerPos + SIMD3(0, 1.62, 0) }
    private var inWater: Bool {
        world.materialAt(playerPos + SIMD3(0, 0.35, 0)) == Mat.water
    }
    private var headUnderwater: Bool {
        world.materialAt(eyePos) == Mat.water
    }
    private var currentKind: ToolKind {
        slots[min(selectedSlot, slots.count - 1)]
    }

    private func update(dt: Float) {
        switch screen {
        case .menu, .missions, .help, .mapList:
            menuOrbit += dt * 0.07
            elapsed += dt
            updateMotes(dt: dt, center: playerPos)
            updateParticles(dt: dt)
            updateRubble(dt: dt)
            sound.updateAmbience(dt: dt, daylight: daylight, interior: 0,
                                 alarmLevel: 0, urgency: 0,
                                 fireLevel: 0, master: 0.8)
        case .paused, .ended, .pc, .shop:
            sound.updateAmbience(dt: dt, daylight: daylight,
                                 interior: interiorFactor,
                                 alarmLevel: alarmTriggered ? 0.4 : 0,
                                 urgency: 0, fireLevel: fireLevel * 0.4,
                                 master: 0.22)
        case .loading:
            elapsed += dt
            advanceLoadingPipeline()
        case .editor:
            elapsed += dt
            updateEditor(dt: dt)
            updateParticles(dt: dt)
            sound.updateAmbience(dt: dt, daylight: daylight, interior: 0,
                                 alarmLevel: 0, urgency: 0,
                                 fireLevel: 0, master: 0.5)
        case .playing:
            elapsed += dt
            world.waterTime = elapsed
            actionCooldown = max(0, actionCooldown - dt)
            swingTimer = max(0, swingTimer - dt)
            equipTimer = max(0, equipTimer - dt)
            recoilTimer = max(0, recoilTimer - dt)
            hitmarkerTimer = max(0, hitmarkerTimer - dt)
            lookSway = lookSway * max(0, 1 - dt * 7)
            shake = max(0, shake - dt * 2.2)
            if var flash = explosionFlash {
                flash.timer -= dt
                explosionFlash = flash.timer > 0 ? flash : nil
            }
            if drivingIndex != nil {
                updateDriving(dt: dt)
            } else {
                updatePlayer(dt: dt)
            }
            updateBurningVehicles(dt: dt)
            // Pivotement des portes + intégrité des battants.
            for event in world.updateDoors(dt: dt,
                                          avoidingPlayer: playerPos) {
                let dist = simd_length(event.center - playerPos)
                if dist < 14 {
                    lightHaptic.impactOccurred(
                        intensity: CGFloat(clampf(0.7 - dist / 24,
                                                  0.15, 0.7)))
                }
            }
            if drivingIndex == nil && actionHeld && !doorActionConsumedHold {
                if currentKind == .torch {
                    torchTick(dt: dt)
                } else if actionCooldown <= 0 {
                    tryAction(fromPress: false)
                }
            }
            updateCharges(dt: dt)
            updateRockets(dt: dt)
            updateFireAndCollapse(dt: dt)
            updateCameras(dt: dt)
            updatePeople(dt: dt)
            updateLootAndEscape(dt: dt)
            if isCampaign { updateCampaign(dt: dt) }
            updateInterior(dt: dt)
            updateMotes(dt: dt, center: playerPos)
            sound.updateAmbience(
                dt: dt, daylight: daylight, interior: interiorFactor,
                alarmLevel: alarmTriggered ? 1 : detection * 0.4,
                urgency: alarmTriggered && (isStory || currentContract != nil)
                    ? clampf(1 - timeLeft / 30, 0, 1) : 0,
                fireLevel: fireLevel, master: 1)
            updateParticles(dt: dt)
            updateRubble(dt: dt)
            updateVoxelBodies(dt: dt)
            updateDeliveries(dt: dt)
            refreshHUD()
            refreshCrosshair(dt: dt)
        }
    }

    private func refreshHUD() {
        healthFillWidth.constant = healthBarWidth * CGFloat(clampf(health, 0, 100)) / 100
        healthFill.backgroundColor = health > 35
            ? PlanPalette.paper : PlanPalette.alert
        healthViews.forEach { $0.isHidden = health >= 100 }
        let showDetection = isMission && !alarmTriggered && detection > 0.02
        detectionBar.isHidden = !showDetection
        detectionFill.isHidden = !showDetection
        if showDetection {
            detectionFillWidth.constant = detectionBarWidth * CGFloat(clampf(detection, 0, 1))
            let critical = detection > 0.65
            detectionFill.backgroundColor = critical ? PlanPalette.alert : PlanPalette.orange
            detectionBar.layer.borderColor = (critical ? PlanPalette.alert
                                                       : PlanPalette.faint).cgColor
        }
        if alarmTriggered && isMission {
            let t = max(0, Int(ceil(timeLeft)))
            timerLabel.isHidden = false
            timerLabel.text = planText("  T-\(t) s  ")
            let urgent = timeLeft < 10
            timerLabel.textColor = urgent ? PlanPalette.alert : PlanPalette.orange
            timerLabel.layer.borderColor = (urgent ? PlanPalette.alert
                                                   : PlanPalette.orange).cgColor
            let pulse = 0.30 + 0.40 * abs(sin(elapsed * 5))
            alarmBorder.layer.borderColor = PlanPalette.alert.withAlphaComponent(CGFloat(pulse)).cgColor
        } else {
            timerLabel.text = ""
            timerLabel.isHidden = true
            alarmBorder.layer.borderColor = PlanPalette.alert.withAlphaComponent(0).cgColor
        }
        refreshVehiclePrompt()
        refreshCampaignHUD()
        updateMiniMap()
    }

    /// Porte visée à portée d'interaction (~3 m), battant touché
    /// par le rayon central, des deux faces. Nil sinon.
    private func aimedDoor() -> Int? {
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        guard let hit = world.raycast(origin: eyePos, direction: dir,
                                      maxDistance: 3.0)
        else { return nil }
        return world.doorIndex(atVoxel: hit.voxel)
    }

    /// Libellé du bouton d'action : OUVRIR/FERMER quand une porte
    /// est visée de près, sinon l'action de l'outil. Même bouton,
    /// même taille, aucun élément permanent en plus dans le HUD.
    private func refreshActionButtonLabel() {
        guard actionButton != nil else { return }
        if drivingIndex != nil {
            actionButton.setTitle(planText("Gaz"), for: .normal)
            actionButton.accessibilityLabel = "Gaz"
            jumpButton.setTitle(planText("Frein"), for: .normal)
            jumpButton.accessibilityLabel = "Frein / marche arrière"
            return
        }
        jumpButton.setTitle(planText("↑ Saut"), for: .normal)
        jumpButton.accessibilityLabel = "Saut"
        if screen == .playing, let index = aimedDoorIndex,
           world.doors.indices.contains(index) {
            let label = world.doors[index].state == .open
                ? "Fermer" : "Ouvrir"
            actionButton.setTitle(planText(label), for: .normal)
            actionButton.accessibilityLabel = label
        } else if selectedSlot < slots.count {
            let kind = slots[selectedSlot]
            actionButton.setTitle(planText(kind.actionLabel),
                                  for: .normal)
            actionButton.accessibilityLabel = kind.actionLabel
        }
    }

    /// Viseur de plan : blanc au repos, orange si l'action est
    /// possible (casser, couper, poser, construire, ouvrir/fermer
    /// une porte), rouge fonctionnel si trop dur ou sans munitions.
    private func refreshCrosshair(dt: Float) {
        hitmarkerLabel.alpha = hitmarkerTimer > 0
            ? CGFloat(clampf(hitmarkerTimer / 0.16, 0, 1)) : 0
        if drivingIndex != nil {
            crosshairTicks.forEach { $0.isHidden = true }
            crosshairDot.isHidden = true
            return
        }
        crosshairTicks.forEach { $0.isHidden = screen != .playing && screen != .editor }
        crosshairDot.isHidden = screen != .playing && screen != .editor
        crosshairTimer -= dt
        guard crosshairTimer <= 0 else { return }
        crosshairTimer = 0.08
        if screen == .editor {
            let hit = editorAimHit() != nil
                || editorObjectNearAim() != nil
            let color = hit ? PlanPalette.orange
                            : PlanPalette.paper.withAlphaComponent(0.80)
            crosshairTicks.forEach { $0.backgroundColor = color }
            crosshairDot.backgroundColor = color
            return
        }
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        // Porte à portée : viseur orange et bouton OUVRIR/FERMER,
        // quel que soit l'outil en main.
        aimedDoorIndex = aimedDoor()
        refreshActionButtonLabel()
        if aimedDoorIndex != nil {
            crosshairTicks.forEach {
                $0.backgroundColor = PlanPalette.orange
            }
            crosshairDot.backgroundColor = PlanPalette.orange
            return
        }
        var color = PlanPalette.paper.withAlphaComponent(0.80)
        switch currentKind {
        case .sledge, .torch, .charge:
            let range: Float = currentKind == .torch ? 4.2 : 3.6
            if currentKind == .charge && chargeAmmo == 0 {
                color = PlanPalette.alert
            } else if let hit = world.raycast(origin: eyePos, direction: dir,
                                              maxDistance: range) {
                let limit = currentKind == .sledge ? 4 : 5
                color = (currentKind == .charge
                         || Mat.hardness(hit.material) <= limit)
                    ? accent : PlanPalette.alert
            }
        case .knife:
            if personNearRay(origin: eyePos, dir: dir, maxDist: 2.4) != nil
                || world.raycast(origin: eyePos, direction: dir,
                                 maxDistance: 2.4) != nil {
                color = accent
            }
        case .pistol, .revolver, .autoPistol:
            color = (magazine[currentKind] ?? currentKind.magazineSize) == 0
                && bulletAmmo == 0 ? PlanPalette.alert : accent
        case .rocket:
            color = rocketAmmo == 0 ? PlanPalette.alert : accent
        case .matConcrete, .matWood, .matBrick, .matGlass:
            if world.raycast(origin: eyePos, direction: dir,
                             maxDistance: 5.5) != nil {
                color = PlanPalette.orange
            }
        }
        crosshairTicks.forEach { $0.backgroundColor = color }
        crosshairDot.backgroundColor = color
    }

    private func showHitmarker() {
        hitmarkerTimer = 0.16
    }

    // MARK: Joueur

    private func collides(at pos: SIMD3<Float>) -> Bool {
        if drivingIndex == nil
            && world.pointInsideVehicle(pos + SIMD3(0, 0.9, 0),
                                        ignoring: nil) {
            return true
        }
        let half: Float = 0.3
        let height: Float = 1.8
        let minX = Int(floor((pos.x - half) * 10))
        let maxX = Int(floor((pos.x + half - 0.001) * 10))
        let minY = Int(floor(pos.y * 10))
        let maxY = Int(floor((pos.y + height - 0.001) * 10))
        let minZ = Int(floor((pos.z - half) * 10))
        let maxZ = Int(floor((pos.z + half - 0.001) * 10))
        for y in minY...maxY {
            for z in minZ...maxZ {
                for x in minX...maxX {
                    if Mat.isSolid(world.voxel(x, y, z)) { return true }
                }
            }
        }
        return false
    }

    private func moveHorizontal(dx: Float, dz: Float) {
        if dx == 0 && dz == 0 { return }
        let target = playerPos + SIMD3(dx, 0, dz)
        if !collides(at: target) {
            playerPos = target
            return
        }
        // Step-assist : monter une marche / un escalier sans sauter
        if onGround {
            let lifted = target + SIMD3(0, 0.55, 0)
            if !collides(at: lifted) {
                playerPos = lifted
                var lowered: Float = 0
                while lowered < 0.55 && !collides(at: playerPos - SIMD3(0, 0.05, 0)) {
                    playerPos.y -= 0.05
                    lowered += 0.05
                }
            }
        }
    }

    private func updatePlayer(dt: Float) {
        let fwd2 = SIMD3<Float>(sin(yaw), 0, -cos(yaw))
        let right2 = SIMD3<Float>(cos(yaw), 0, sin(yaw))
        // Deadzone 0,12 puis ré-échelle : le pouce au repos ne fait
        // plus dériver le joueur, la course reste à fond de course.
        let rawMagnitude = min(1, Float(sqrt(joystickVector.x * joystickVector.x +
                                             joystickVector.y * joystickVector.y)))
        let magnitude = rawMagnitude < 0.12
            ? 0
            : min(1, (rawMagnitude - 0.12) / 0.88)
        let scale = rawMagnitude > 0.001 ? magnitude / rawMagnitude : 0
        let inputX = Float(joystickVector.x) * scale
        let inputY = Float(-joystickVector.y) * scale
        var wish = right2 * inputX + fwd2 * inputY
        let wishLen = simd_length(wish)
        if wishLen > 1 { wish = wish / wishLen }
        var speed: Float = magnitude > 0.92 ? 7.4 : 4.7
        if inWater { speed = 2.7 }
        let accel: Float = onGround ? 11 : 2.2
        let blend = min(1, dt * accel)
        playerVel.x += (wish.x * speed - playerVel.x) * blend
        playerVel.z += (wish.z * speed - playerVel.z) * blend

        if inWater {
            // Nage : flottabilité vers la surface, plongée en
            // regardant vers le bas + joystick, remontée au
            // bouton saut, courant de baie appliqué.
            let surfaceY = World.waterSurfaceY - 1.35
                + World.waveHeight(x: playerPos.x, z: playerPos.z,
                                   time: elapsed)
            let dive = pitch < -0.35 && magnitude > 0.2
            if dive {
                playerVel.y += (-2.6 - playerVel.y) * min(1, dt * 2.4)
            } else if playerPos.y < surfaceY {
                playerVel.y += (1.7 - playerVel.y) * min(1, dt * 2.0)
            } else {
                playerVel.y -= 5.5 * dt
                playerVel.y *= max(0, 1 - 2.6 * dt)
            }
            playerVel.y = clampf(playerVel.y, -3.0, 3.8)
            let current = World.waterCurrent(at: playerPos)
            playerVel.x += current.x * dt
            playerVel.z += current.z * dt
        } else {
            playerVel.y = max(playerVel.y - 22 * dt, -32)
        }

        moveHorizontal(dx: playerVel.x * dt, dz: 0)
        moveHorizontal(dx: 0, dz: playerVel.z * dt)

        let prevVelY = playerVel.y
        let targetY = playerPos + SIMD3(0, playerVel.y * dt, 0)
        if !collides(at: targetY) {
            playerPos = targetY
            onGround = collides(at: playerPos - SIMD3(0, 0.07, 0)) && playerVel.y <= 0
            if onGround { playerVel.y = 0 }
        } else {
            if playerVel.y < 0 {
                if prevVelY < -15 {
                    damage((-prevVelY - 15) * 4, reason: "Chute trop violente")
                }
                onGround = true
            }
            playerVel.y = 0
        }

        if isCustom, let bounds = currentMapMeta?.bounds {
            // Map joueur : on reste dans l'emprise (terrain vide
            // délimité ou domaine entier), jamais dans le vide.
            playerPos.x = clampf(playerPos.x,
                                 Float(bounds.minX) * World.voxelSize + 0.4,
                                 Float(bounds.maxX + 1) * World.voxelSize - 0.4)
            playerPos.z = clampf(playerPos.z,
                                 Float(bounds.minZ) * World.voxelSize + 0.4,
                                 Float(bounds.maxZ + 1) * World.voxelSize - 0.4)
        } else {
            playerPos.x = clampf(playerPos.x, 0.4, Float(World.width) * World.voxelSize - 0.4)
            playerPos.z = clampf(playerPos.z, 0.4, Float(World.depth) * World.voxelSize - 0.4)
        }
        if playerPos.y < 0.6 { playerPos.y = 0.6; playerVel.y = 0; onGround = true }

        let hSpeed = sqrt(playerVel.x * playerVel.x + playerVel.z * playerVel.z)
        if onGround && hSpeed > 0.5 {
            bobPhase += dt * hSpeed * 1.7
        }
        // Pas feutrés, cadence à la distance parcourue.
        if onGround && hSpeed > 1.2 {
            stepDistance += hSpeed * dt
            if stepDistance > 2.3 {
                stepDistance = 0
                sound.play("step",
                           volume: inWater ? 0.22
                               : 0.16 + min(0.14, hSpeed * 0.018))
            }
        } else {
            stepDistance = min(stepDistance, 1.8)
        }

        if world.materialAt(playerPos + SIMD3(0, 0.4, 0)) == Mat.fire ||
           world.materialAt(eyePos) == Mat.fire {
            damage(14 * dt, reason: "Tu as brûlé")
        } else if health > 0 && health < 100 {
            health = min(100, health + 1.6 * dt)
        }
        // Respiration : tête sous l'eau = compte à rebours,
        // surface = récupération rapide. HUD via toast rare.
        if headUnderwater {
            breath -= dt
            if breath < 5 && breath + dt >= 5 {
                toast("Respiration : remonte !")
            }
            if breath <= 0 {
                breath = 0
                damage(6 * dt, reason: "Noyade")
            }
        } else {
            breath = min(18, breath + dt * 9)
        }
        // Éclaboussures entrée/sortie + nage, sons d'eau.
        splashTimer -= dt
        if inWater != wasInWater {
            wasInWater = inWater
            sound.play("splash", volume: 0.65)
            spawnSplash(at: playerPos + SIMD3(0, 0.25, 0),
                        count: 22, speed: 1.6)
        } else if inWater && hSpeed > 1.4 && splashTimer <= 0 {
            splashTimer = 0.34
            sound.play("splash", volume: 0.28)
            spawnSplash(at: playerPos + SIMD3(0, 0.2, 0),
                        count: 7, speed: 0.9)
        }
    }

    /// Gerbe d'eau voxel (nage, sillage bateau, chute).
    func spawnSplash(at pos: SIMD3<Float>, count: Int,
                     speed: Float) {
        for _ in 0..<count {
            particles.append(Particle(
                pos: pos + SIMD3(Float.random(in: -0.35...0.35), 0,
                                 Float.random(in: -0.35...0.35)),
                vel: SIMD3(Float.random(in: -0.8...0.8) * speed,
                           Float.random(in: 1.2...2.6) * speed,
                           Float.random(in: -0.8...0.8) * speed),
                life: Float.random(in: 0.35...0.7), maxLife: 0.7,
                size: Float.random(in: 0.07...0.15),
                color: SIMD4(0.55, 0.82, 0.95, 0.85),
                gravity: 9))
        }
        trimParticles()
    }

    private func damage(_ amount: Float, reason: String) {
        guard screen == .playing, health > 0 else { return }
        health -= amount
        if health <= 0 {
            health = 0
            if isMission {
                defeat(reason: reason + ". La villa a gagné cette fois.")
            } else {
                toast(isCustom ? "Aïe ! Tu réapparais au spawn."
                               : "Aïe ! Tu réapparais dans la rue.")
                health = 100
                playerPos = world.spawn
                playerVel = SIMD3(0, 0, 0)
            }
        }
    }

    // MARK: Outils

    /// Plafond de morceaux dynamiques : au-delà, les plus anciens sont
    /// déposés immédiatement en gravats plutôt que supprimés.
    private func addRubbleChunks(_ newChunks: [RubbleChunk]) {
        rubbleChunks.append(contentsOf: newChunks)
        let cap = isPad ? 520 : 700
        while rubbleChunks.count > cap {
            let oldest = rubbleChunks.removeFirst()
            pendingDeposits.append((center: oldest.pos,
                                    material: oldest.material,
                                    count: oldest.voxelCount))
        }
    }

    private func scheduleCollapse() {
        if collapseTimer < 0 { collapseTimer = 0.32 }
    }

    /// Éclats + poussière au point d'impact, aux couleurs du
    /// matériau touché : éclats vifs qui retombent, poussière lente
    /// qui flotte. S'ajoute aux particules du monde (destroySphere),
    /// ne remplace ni les gravats persistants ni leur texture.
    private func spawnImpactBurst(at point: SIMD3<Float>,
                                  normal: SIMD3<Float>,
                                  material: UInt8, count: Int,
                                  speed: Float) {
        var dust = Mat.color(material)
        dust.w = 0.42
        var chip = Mat.color(material)
        chip.w = 1
        for i in 0..<count {
            let scatter = SIMD3<Float>(Float.random(in: -1...1),
                                       Float.random(in: -0.4...1),
                                       Float.random(in: -1...1))
            if i % 3 == 2 {
                particles.append(Particle(
                    pos: point + normal * 0.06,
                    vel: normal * Float.random(in: 0.2...0.7) * speed
                        + scatter * 0.35,
                    life: Float.random(in: 0.5...0.9), maxLife: 0.9,
                    size: Float.random(in: 0.10...0.18),
                    color: dust, gravity: 1.2))
            } else {
                particles.append(Particle(
                    pos: point + normal * 0.04,
                    vel: normal * Float.random(in: 0.8...2.2) * speed
                        + scatter * 1.1,
                    life: Float.random(in: 0.3...0.7), maxLife: 0.7,
                    size: Float.random(in: 0.035...0.075),
                    color: chip, gravity: 11))
            }
        }
    }

    /// Appui sur une porte visée de près : elle pivote au lieu de
    /// l'outil, quel qu'il soit. Uniquement à l'appui initial
    /// (`fromPress`), jamais en maintien : garder le doigt posé ne
    /// rouvre/referme pas en boucle, et l'outil ne part pas en plus
    /// pendant cet appui. Retourne vrai si l'appui est consommé.
    private func tryToggleAimedDoor() -> Bool {
        guard let index = aimedDoor() else { return false }
        aimedDoorIndex = index
        doorActionConsumedHold = true
        actionCooldown = 0.55
        // Le joueur dans la trajectoire/position finale : on refuse
        // plutôt que d'encastrer le battant dans le joueur.
        if let bounds = world.doorDestinationBounds(index: index) {
            let pMin = playerPos + SIMD3<Float>(-0.3, 0, -0.3)
            let pMax = playerPos + SIMD3<Float>(0.3, 1.8, 0.3)
            if pMin.x < bounds.max.x && pMax.x > bounds.min.x
                && pMin.y < bounds.max.y && pMax.y > bounds.min.y
                && pMin.z < bounds.max.z && pMax.z > bounds.min.z {
                toast("Recule pour laisser passer la porte")
                lightHaptic.impactOccurred(intensity: 0.5)
                return true
            }
        }
        switch world.toggleDoor(index: index) {
        case .started:
            let center = world.doors[index].centerMeters
            let dist = simd_length(center - playerPos)
            sound.play("door",
                       volume: clampf(1.05 - dist / 18, 0.35, 1))
            lightHaptic.impactOccurred(intensity: 0.65)
            // Petit geste de la main vers la poignée.
            swingDuration = 0.22
            swingTimer = swingDuration
            aimedDoorIndex = nil
            refreshActionButtonLabel()
        case .blocked:
            toast("Porte bloquée — dégage le battant")
            sound.play("empty", volume: 0.6)
            lightHaptic.impactOccurred(intensity: 0.5)
        case .destroyed:
            toast("Cette porte est détruite")
            aimedDoorIndex = nil
            refreshActionButtonLabel()
        case .animating, .invalid:
            break
        }
        return true
    }

    private func tryAction(fromPress: Bool) {
        guard screen == .playing, actionCooldown <= 0,
              drivingIndex == nil else { return }
        if fromPress && tryToggleAimedDoor() { return }
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        switch currentKind {
        case .sledge:
            actionCooldown = 0.34
            swingDuration = 0.32
            swingTimer = swingDuration
            sound.play("swing", volume: 0.55)
            if let hit = personNearRay(origin: eyePos, dir: dir,
                                       maxDist: 3.2) {
                damagePerson(at: hit.index, amount: 45,
                             point: hit.point, dir: dir, silent: false)
                showHitmarker()
                impactHaptic.impactOccurred(intensity: 0.9)
                return
            }
            // Panneau d'alarme à portée de masse ?
            if let panelIndex = panelNearRay(origin: eyePos, dir: dir,
                                             maxDist: 3.6) {
                destroyPanel(at: panelIndex)
                sound.play("break", volume: 0.9)
                showHitmarker()
                impactHaptic.impactOccurred(intensity: 0.9)
                return
            }
            // Caméra à portée de masse ?
            if let camIndex = cameraNearRay(origin: eyePos, dir: dir, maxDist: 3.6) {
                destroyCamera(at: camIndex)
                sound.play("break", volume: 0.9)
                showHitmarker()
                impactHaptic.impactOccurred(intensity: 0.9)
                return
            }
            if let vhit = world.raycastVehicles(origin: eyePos,
                                                direction: dir,
                                                maxDistance: 3.6) {
                let result = world.damageVehicleSphere(
                    index: vhit.index, center: vhit.point,
                    radius: 0.34, ignite: false)
                if result.removed > 0 {
                    addRubbleChunks([RubbleChunk(
                        pos: vhit.point,
                        vel: dir * 1.5 + SIMD3(0, 1, 0),
                        material: vhit.material, size: 0.22,
                        voxelCount: max(1, result.removed / 2),
                        yaw: 0, pitch: 0, spinYaw: 2, spinPitch: 1)])
                    sound.play("crash", volume: 0.75)
                    spawnImpactBurst(at: vhit.point, normal: dir * -1,
                                     material: vhit.material, count: 14,
                                     speed: 1)
                    shake = min(0.35, shake + 0.08)
                    showHitmarker()
                    impactHaptic.impactOccurred(intensity: 0.8)
                    if isMission { triggerAlarm(reason: "Véhicule saccagé !") }
                }
                return
            }
            if let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 3.6) {
                let center = SIMD3<Float>(Float(hit.voxel.0) + 0.5,
                                          Float(hit.voxel.1) + 0.5,
                                          Float(hit.voxel.2) + 0.5)
                let sledgeRadius: Float = isCampaign
                    && campaign.state.hasUpgrade("sledge-plus") ? 4.0 : 3.1
                let result = world.destroySphere(centerVoxel: center, radius: sledgeRadius,
                                                 maxHardness: 4, power: 2.4, igniteRim: false)
                particles.append(contentsOf: result.particles)
                addRubbleChunks(result.chunks)
        addVoxelBodies(result.bodies)
                if result.destroyed > 0 {
                    sound.play("break", volume: min(1, 0.4 + Float(result.destroyed) / 220))
                    spawnImpactBurst(at: hit.point, normal: hit.normal,
                                     material: hit.material, count: 16,
                                     speed: 1.15)
                    shake = min(0.35, shake + 0.10)
                    showHitmarker()
                    impactHaptic.impactOccurred(
                        intensity: CGFloat(clampf(0.55 + Float(result.destroyed) / 300,
                                                  0.55, 1)))
                    scheduleCollapse()
                } else {
                    sound.play("clang", volume: 0.8)   // métal/or : trop dur pour la masse
                    spawnImpactBurst(at: hit.point, normal: hit.normal,
                                     material: hit.material, count: 6,
                                     speed: 0.7)
                    lightHaptic.impactOccurred(intensity: 0.6)
                    toast("Trop dur pour la masse — chalumeau ou explosif !")
                }
            }
            // Dans le vide : seul le souffle du geste (swing), pas
            // de bruit de pas parasite.

        case .knife:
            actionCooldown = 0.38
            swingDuration = 0.26
            swingTimer = swingDuration
            sound.play("knife", volume: 0.7)
            if let hit = personNearRay(origin: eyePos, dir: dir,
                                       maxDist: 2.4) {
                damagePerson(at: hit.index, amount: 55,
                             point: hit.point, dir: dir, silent: true)
                showHitmarker()
                impactHaptic.impactOccurred(intensity: 0.8)
            } else if let hit = world.raycast(
                origin: eyePos, direction: dir, maxDistance: 2.4) {
                spawnImpactBurst(at: hit.point, normal: hit.normal,
                                 material: hit.material, count: 5,
                                 speed: 0.6)
                sound.play("clang", volume: 0.45)
            }

        case .pistol, .revolver, .autoPistol:
            firePistol(kind: currentKind, dir: dir)

        case .torch:
            break   // géré en continu dans torchTick

        case .charge:
            guard chargeAmmo != 0 else {
                toast("Plus d'explosifs !")
                sound.play("empty", volume: 0.7)
                lightHaptic.impactOccurred(intensity: 0.5)
                actionCooldown = 0.4
                return
            }
            if let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 3.6) {
                actionCooldown = 0.65
                swingDuration = 0.30
                swingTimer = swingDuration
                let pos = hit.point + hit.normal * 0.20
                charges.append(ChargeState(pos: pos, timer: 2.6, beepTimer: 0,
                                           normal: hit.normal))
                if chargeAmmo > 0 { chargeAmmo -= 1; refreshHotbarSelection() }
                sound.play("place", volume: 0.8)
                sound.play("arm", volume: 0.75)
                // Anneau de poussière à la pose : on voit où elle
                // s'est collée, même sur un mur de même teinte.
                spawnImpactBurst(at: hit.point, normal: hit.normal,
                                 material: hit.material, count: 9,
                                 speed: 0.55)
                impactHaptic.impactOccurred(intensity: 0.6)
                toast("Explosif posé — cours !")
            } else {
                actionCooldown = 0.25
                toast("Vise un mur ou le sol pour poser l'explosif")
            }

        case .rocket:
            guard rocketAmmo != 0 else {
                toast("Plus de roquettes !")
                sound.play("empty", volume: 0.7)
                lightHaptic.impactOccurred(intensity: 0.5)
                actionCooldown = 0.4
                return
            }
            actionCooldown = 0.95
            // Recul seul : pas de swing en plus, le tube part en
            // arrière et se relève d'un bloc (groupe rigide).
            swingTimer = 0
            recoilTimer = 0.28
            let muzzle = eyePos + dir * 0.85
            rockets.append(RocketState(pos: muzzle, vel: dir * 30, life: 4))
            if rocketAmmo > 0 { rocketAmmo -= 1; refreshHotbarSelection() }
            // Flash de bouche vers l'avant, souffle arrière qui
            // contourne le joueur, étincelles : le départ se lit.
            for _ in 0..<12 {
                particles.append(Particle(
                    pos: muzzle,
                    vel: dir * Float.random(in: 2...4.5)
                        + SIMD3(Float.random(in: -0.6...0.6),
                                Float.random(in: -0.2...0.7),
                                Float.random(in: -0.6...0.6)),
                    life: Float.random(in: 0.15...0.35), maxLife: 0.35,
                    size: Float.random(in: 0.10...0.22),
                    color: SIMD4(1, 0.62, 0.15, 0.9), gravity: -1))
            }
            let side = simd_normalize(simd_cross(dir, SIMD3<Float>(0, 1, 0)))
            for i in 0..<10 {
                let lateral = side * (i % 2 == 0 ? 1 : -1)
                    * Float.random(in: 0.8...1.8)
                particles.append(Particle(
                    pos: eyePos + dir * 0.35 + lateral * 0.18,
                    vel: dir * Float.random(in: -2.4 ... -1.2) + lateral
                        + SIMD3(0, Float.random(in: 0.2...0.9), 0),
                    life: Float.random(in: 0.5...1.0), maxLife: 1.0,
                    size: Float.random(in: 0.16...0.30),
                    color: SIMD4(0.82, 0.82, 0.84, 0.40), gravity: -0.8))
            }
            explosionFlash = (pos: muzzle, timer: 0.12)
            sound.play("rocket", volume: 0.9)
            shake = min(0.5, shake + 0.16)
            impactHaptic.impactOccurred(intensity: 0.95)

        case .matConcrete, .matWood, .matBrick, .matGlass:
            guard let material = currentKind.material else { return }
            if let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 5.5) {
                actionCooldown = 0.14
                swingDuration = 0.16
                swingTimer = swingDuration
                let adjacent = (hit.voxel.0 + Int(hit.normal.x),
                                hit.voxel.1 + Int(hit.normal.y),
                                hit.voxel.2 + Int(hit.normal.z))
                let placed = world.placeBrush(centerVoxel: adjacent, material: material,
                                              radius: 1.35, avoidingPlayer: playerPos)
                if placed > 0 {
                    sound.play("place", volume: 0.55)
                    showHitmarker()
                    lightHaptic.impactOccurred(intensity: 0.4)
                    // Nuage de pose aux couleurs du matériau posé.
                    spawnImpactBurst(at: hit.point, normal: hit.normal,
                                     material: material, count: 8,
                                     speed: 0.45)
                    scheduleCollapse()
                }
            }
        }
        trimParticles()
    }

    private func torchTick(dt: Float) {
        if doorActionConsumedHold { return }
        // Pas de swingTimer : la pose tenue (avancée + micro-
        // vibration) est portée par l'animation de groupe quand
        // le bouton est maintenu, voir makeViewmodel.
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        torchSoundTimer -= dt
        if torchSoundTimer <= 0 {
            torchSoundTimer = 0.24
            sound.play("torch", volume: 0.55)
        }
        torchHapticTimer -= dt
        if torchHapticTimer <= 0 {
            torchHapticTimer = 0.32
            lightHaptic.impactOccurred(intensity: 0.22)
        }
        if let vhit = world.raycastVehicles(origin: eyePos,
                                            direction: dir,
                                            maxDistance: 4.2) {
            torchAccumulator += dt * (isCampaign && campaign.state.hasUpgrade("torch-plus") ? 2 : 1)
            if torchAccumulator >= 0.05 {
                torchAccumulator = 0
                _ = world.damageVehicleSphere(index: vhit.index,
                                              center: vhit.point,
                                              radius: 0.20, ignite: true)
                showHitmarker()
            }
            for _ in 0..<3 {
                particles.append(Particle(
                    pos: vhit.point,
                    vel: SIMD3(Float.random(in: -0.8...0.8),
                               Float.random(in: 0.4...1.6),
                               Float.random(in: -0.8...0.8)),
                    life: 0.4, maxLife: 0.4, size: 0.045,
                    color: SIMD4(1, 0.72, 0.2, 0.95), gravity: 9))
            }
            trimParticles()
            return
        }
        guard let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 4.2) else {
            torchAccumulator = 0
            return
        }
        // Étincelles qui jaillissent et retombent, cœur de flamme
        // au contact, fumée sombre qui monte : chaque frame mais
        // petites et plafonnées par trimParticles.
        for _ in 0..<3 {
            particles.append(Particle(
                pos: hit.point + SIMD3(Float.random(in: -0.06...0.06),
                                       Float.random(in: -0.06...0.06),
                                       Float.random(in: -0.06...0.06)),
                vel: hit.normal * Float.random(in: 0.6...1.6)
                    + SIMD3(Float.random(in: -0.9...0.9),
                            Float.random(in: 0.4...1.8),
                            Float.random(in: -0.9...0.9)),
                life: Float.random(in: 0.25...0.6), maxLife: 0.6, size: 0.045,
                color: SIMD4(1, 0.72, 0.2, 0.95), gravity: 9))
        }
        particles.append(Particle(
            pos: hit.point,
            vel: hit.normal * 0.35 + SIMD3(0, 0.7, 0),
            life: 0.3, maxLife: 0.3, size: 0.17,
            color: SIMD4(1, 0.5, 0.1, 0.85), gravity: -3))
        // Filet de fumée qui s'échappe du point de découpe.
        if Float.random(in: 0...1) < 0.30 * particleEmissionScale + 0.08 {
            let life = Float.random(in: 1.2...2.0)
            let grey = 0.14 + 0.20 * clampf(daylight, 0, 1)
            particles.append(Particle(
                pos: hit.point + hit.normal * 0.08,
                vel: hit.normal * 0.25 + SIMD3(0, 0.55, 0),
                life: life, maxLife: life, size: 0.09,
                color: SIMD4(grey, grey, grey * 1.05, 0.22),
                gravity: -0.5, drag: 0.7, growth: 0.22, isSmoke: true))
        }
        // Destruction à cadence fixe (20 Hz) plutôt qu'à chaque frame :
        // même sensation, coût CPU borné sur A13/A15.
        torchAccumulator += dt * (isCampaign && campaign.state.hasUpgrade("torch-plus") ? 2 : 1)
        guard torchAccumulator >= 0.05 else {
            trimParticles()
            return
        }
        torchAccumulator = 0
        let center = SIMD3<Float>(Float(hit.voxel.0) + 0.5,
                                  Float(hit.voxel.1) + 0.5,
                                  Float(hit.voxel.2) + 0.5)
        // Chalumeau : coupe aussi métal/or/émeraude (dureté 5),
        // lentement, petit rayon. Aucun mur visible indestructible.
        let result = world.destroySphere(centerVoxel: center, radius: 1.7,
                                         maxHardness: 5, power: 0.7, igniteRim: true)
        particles.append(contentsOf: result.particles)
        addRubbleChunks(result.chunks)
        addVoxelBodies(result.bodies)
        world.igniteSphere(centerVoxel: center, radius: 3.2)
        if result.destroyed > 0 {
            showHitmarker()
            scheduleCollapse()
        }
        trimParticles()
    }

    private func cameraNearRay(origin: SIMD3<Float>, dir: SIMD3<Float>, maxDist: Float) -> Int? {
        var best: Int? = nil
        var bestDist = maxDist
        for (i, cam) in world.cameras.enumerated() where cam.alive {
            let toCam = cam.pos - origin
            let along = simd_dot(toCam, dir)
            guard along > 0, along < bestDist else { continue }
            let closest = origin + dir * along
            if simd_length(cam.pos - closest) < 0.5 {
                best = i
                bestDist = along
            }
        }
        return best
    }

    private func destroyCamera(at index: Int) {
        guard world.cameras.indices.contains(index), world.cameras[index].alive else { return }
        world.cameras[index].alive = false
        let pos = world.cameras[index].pos
        for _ in 0..<26 {
            particles.append(Particle(
                pos: pos,
                vel: SIMD3(Float.random(in: -2...2), Float.random(in: -0.5...2.5),
                           Float.random(in: -2...2)),
                life: Float.random(in: 0.5...1.1), maxLife: 1.1, size: 0.08,
                color: Bool.random() ? SIMD4(0.15, 0.15, 0.18, 1) : SIMD4(1, 0.353, 0, 1),
                gravity: 12))
        }
        if isMission { toast("Caméra détruite") }
    }

    private func explode(at pos: SIMD3<Float>, radiusVoxels: Float, power: Float) {
        let result = world.destroySphere(centerVoxel: pos * 10, radius: radiusVoxels,
                                         maxHardness: 5, power: power, igniteRim: true)
        particles.append(contentsOf: result.particles)
        addRubbleChunks(result.chunks)
        addVoxelBodies(result.bodies)
        // Boule de feu + fumée
        for _ in 0..<55 {
            let v = SIMD3<Float>(Float.random(in: -1...1), Float.random(in: -1...1),
                                 Float.random(in: -1...1))
            let len = max(0.2, simd_length(v))
            particles.append(Particle(
                pos: pos + v * 0.3, vel: v / len * Float.random(in: 2...7),
                life: Float.random(in: 0.35...0.8), maxLife: 0.8,
                size: Float.random(in: 0.18...0.38),
                color: Bool.random() ? SIMD4(1, 0.6, 0.12, 0.95) : SIMD4(1, 0.85, 0.3, 0.95),
                gravity: -2.5))
        }
        for _ in 0..<28 {
            particles.append(Particle(
                pos: pos + SIMD3(Float.random(in: -0.5...0.5), Float.random(in: 0...0.6),
                                 Float.random(in: -0.5...0.5)),
                vel: SIMD3(Float.random(in: -1...1), Float.random(in: 1...2.6),
                           Float.random(in: -1...1)),
                life: Float.random(in: 1.4...2.6), maxLife: 2.6,
                size: Float.random(in: 0.3...0.55),
                color: SIMD4(0.25, 0.25, 0.27, 0.55), gravity: -1.2, isSmoke: true))
        }
        // Colonne de fumée qui monte et gonfle, braises projetées,
        // anneau de poussière qui court au sol : l'explosion laisse
        // une matière qui retombe, pas seulement un flash.
        let scale = particleEmissionScale
        let smokeGrey = 0.12 + 0.20 * clampf(daylight, 0, 1)
        for _ in 0..<(Int(16 * scale) + 6) {
            let life = Float.random(in: 2.6...4.4)
            particles.append(Particle(
                pos: pos + SIMD3(Float.random(in: -0.5...0.5),
                                 Float.random(in: 0.2...0.9),
                                 Float.random(in: -0.5...0.5)),
                vel: SIMD3(Float.random(in: -0.5...0.5),
                           Float.random(in: 1.6...3.0),
                           Float.random(in: -0.5...0.5)),
                life: life, maxLife: life,
                size: Float.random(in: 0.4...0.7),
                color: SIMD4(smokeGrey, smokeGrey, smokeGrey * 1.05, 0.24),
                gravity: -0.5, drag: 0.8, growth: 0.45, isSmoke: true))
        }
        for _ in 0..<(Int(24 * scale) + 8) {
            let v = SIMD3<Float>(Float.random(in: -1...1),
                                 Float.random(in: 0.2...1.2),
                                 Float.random(in: -1...1))
            let len = max(0.2, simd_length(v))
            let life = Float.random(in: 0.6...1.3)
            particles.append(Particle(
                pos: pos, vel: v / len * Float.random(in: 3...8),
                life: life, maxLife: life,
                size: Float.random(in: 0.03...0.05),
                color: SIMD4(1, 0.58, 0.14, 0.95),
                gravity: 5, drag: 0.6))
        }
        for _ in 0..<(Int(20 * scale) + 6) {
            let angle = Float.random(in: 0...6.283)
            let dir = SIMD3<Float>(cos(angle), 0, sin(angle))
            let life = Float.random(in: 1.2...2.0)
            particles.append(Particle(
                pos: pos + dir * 0.6 + SIMD3(0, 0.15, 0),
                vel: dir * Float.random(in: 2.5...5)
                    + SIMD3(0, Float.random(in: 0.2...0.7), 0),
                life: life, maxLife: life,
                size: Float.random(in: 0.3...0.55),
                color: SIMD4(0.72, 0.70, 0.66, 0.26),
                gravity: -0.2, drag: 1.8, growth: 0.6))
        }
        let dist = simd_length(pos - playerPos)
        sound.play("explosion", volume: clampf(1.15 - dist / 26, 0.25, 1))
        shake = min(0.9, shake + clampf(0.85 - dist / 22, 0, 0.85))
        if dist < 16 {
            impactHaptic.impactOccurred(intensity: CGFloat(clampf(1 - dist / 18, 0.25, 1)))
        }
        explosionFlash = (pos: pos, timer: 0.28)
        let blastMeters = radiusVoxels * 0.1
        if dist < blastMeters + 1.6 {
            let dmg = (1 - dist / (blastMeters + 2.2)) * 58
            if dmg > 2 { damage(dmg, reason: "Souffle d'explosion") }
        }
        for i in people.indices where people[i].alive {
            let pd = simd_length(people[i].pos + SIMD3(0, 0.9, 0) - pos)
            if pd < blastMeters + 2.0 {
                damagePerson(at: i,
                             amount: max(10, 90 * (1 - pd / (blastMeters + 2.4))),
                             point: people[i].pos + SIMD3(0, 1.0, 0),
                             dir: simd_normalize(
                                people[i].pos + SIMD3(0.01, 0.5, 0) - pos),
                             silent: false)
            }
        }
        for i in world.cameras.indices where world.cameras[i].alive {
            if simd_length(world.cameras[i].pos - pos) < blastMeters + 0.6 {
                destroyCamera(at: i)
            }
        }
        for i in world.alarmPanels.indices where world.alarmPanels[i].alive {
            if simd_length(world.alarmPanels[i].pos - pos) < blastMeters + 0.6 {
                destroyPanel(at: i)
            }
        }
        for i in world.vehicles.indices {
            let vdist = simd_length(world.vehicles[i].pos
                                    + SIMD3(0, 0.7, 0) - pos)
            if vdist < blastMeters + 2.4 && !world.vehicles[i].exploded {
                _ = world.damageVehicleSphere(
                    index: i, center: pos,
                    radius: max(0.4, blastMeters + 1.2 - vdist * 0.4),
                    ignite: true)
            }
        }
        // Souffle sur les morceaux rigides en vol/posés.
        for i in voxelBodies.indices {
            let bd = simd_length(voxelBodies[i].pos - pos)
            if bd < blastMeters + 3 {
                let dir = bd > 0.05
                    ? (voxelBodies[i].pos - pos) / bd
                    : SIMD3(0, 1, 0)
                voxelBodies[i].vel += dir * power * 0.55
                    + SIMD3(0, 1.4, 0)
                voxelBodies[i].angularVel += SIMD3(
                    Float.random(in: -1.4...1.4), 0,
                    Float.random(in: -1.4...1.4))
                if voxelBodies[i].voxels.contains(where: {
                    Mat.isFlammable($0.material)
                }) {
                    voxelBodies[i].burning = true
                }
            }
        }
        scheduleCollapse()
        trimParticles()
        if isMission && !alarmTriggered {
            triggerAlarm(reason: "Explosion entendue !")
        }
    }

    private func updateCharges(dt: Float) {
        var i = 0
        while i < charges.count {
            charges[i].timer -= dt
            charges[i].beepTimer -= dt
            if charges[i].beepTimer <= 0 {
                charges[i].beepTimer = charges[i].timer < 1 ? 0.16 : 0.5
                let dist = simd_length(charges[i].pos - playerPos)
                if dist < 14 { sound.play("beep", volume: clampf(1 - dist / 16, 0.15, 0.8)) }
            }
            if charges[i].timer <= 0 {
                let pos = charges[i].pos
                charges.remove(at: i)
                explode(at: pos, radiusVoxels: 20, power: 7)
            } else {
                i += 1
            }
        }
    }

    private func updateRockets(dt: Float) {
        var i = 0
        while i < rockets.count {
            rockets[i].life -= dt
            rockets[i].vel.y -= 2.2 * dt
            let step = rockets[i].vel * dt
            let steps = max(1, Int(simd_length(step) / 0.08))
            var exploded = false
            for _ in 0..<steps {
                rockets[i].pos += step / Float(steps)
                if world.raycastVehicles(origin: rockets[i].pos,
                                         direction: simd_normalize(rockets[i].vel),
                                         maxDistance: 0.12) != nil
                    || Mat.isSolid(world.materialAt(rockets[i].pos)) {
                    exploded = true
                    break
                }
            }
            // Traînée : flamme courte, fumée claire qui s'élargit
            // et reste en arrière, étincelles occasionnelles.
            let backDir = simd_normalize(rockets[i].vel) * -1
            particles.append(Particle(
                pos: rockets[i].pos + backDir * 0.42,
                vel: backDir * Float.random(in: 1...2.2)
                    + SIMD3(Float.random(in: -0.4...0.4),
                            Float.random(in: -0.1...0.5),
                            Float.random(in: -0.4...0.4)),
                life: 0.22, maxLife: 0.22, size: 0.18,
                color: SIMD4(1, 0.6, 0.15, 0.9), gravity: -1))
            let trailLife = Float.random(in: 0.9...1.5)
            particles.append(Particle(
                pos: rockets[i].pos + backDir * 0.58,
                vel: backDir * 0.4
                    + SIMD3(Float.random(in: -0.5...0.5),
                            Float.random(in: 0.2...1),
                            Float.random(in: -0.5...0.5)),
                life: Float.random(in: 0.8...1.4), maxLife: 1.4, size: 0.30,
                color: SIMD4(0.84, 0.84, 0.86, 0.38), gravity: -0.4,
                    drag: 1.0, growth: 0.42))
            if Float.random(in: 0...1) < 0.5 {
                particles.append(Particle(
                    pos: rockets[i].pos + backDir * 0.45,
                    vel: backDir * Float.random(in: 2...4)
                        + SIMD3(Float.random(in: -0.8...0.8),
                                Float.random(in: -0.4...0.6),
                                Float.random(in: -0.8...0.8)),
                    life: 0.4, maxLife: 0.4, size: 0.04,
                    color: SIMD4(1, 0.75, 0.25, 0.95), gravity: 7))
            }
            if exploded || rockets[i].life <= 0 {
                let pos = rockets[i].pos
                rockets.remove(at: i)
                explode(at: pos, radiusVoxels: 15, power: 6)
                if isCampaign {
                    raiseAlert(minimum: 2, reason: "Explosion")
                }
            } else {
                i += 1
            }
        }
        trimParticles()
    }

    /// Bonbonnes de propane du débarras : si le voxel central rouge
    /// a été détruit/brûlé, ou si un voxel de feu touche la bonbonne,
    /// elle explose (chaîne possible entre les trois).
    private func updatePropaneTanks() {
        var i = 0
        while i < world.propaneTanks.count {
            let pos = world.propaneTanks[i]
            let c = pos * 10
            var triggered = world.materialAt(pos) != Mat.red
            if !triggered {
                outer: for dy in -6...6 {
                    for dz in -6...6 {
                        for dx in -6...6 {
                            if world.voxel(Int(c.x) + dx, Int(c.y) + dy,
                                           Int(c.z) + dz) == Mat.fire {
                                triggered = true
                                break outer
                            }
                        }
                    }
                }
            }
            if triggered {
                world.propaneTanks.remove(at: i)
                explode(at: pos, radiusVoxels: 17, power: 7)
            } else {
                i += 1
            }
        }
    }

    private func updateFireAndCollapse(dt: Float) {
        updatePropaneTanks()
        let fire = world.updateFire(dt: dt)
        let scale = particleEmissionScale
        var nearestFire: Float = .greatestFiniteMagnitude
        // Teinte de fumée selon l'heure : acier clair le jour,
        // presque encre la nuit (elle se détache sur le ciel).
        let smokeGrey = 0.12 + 0.22 * clampf(daylight, 0, 1)
        for pos in fire.flamePositions {
            nearestFire = min(nearestFire, simd_length(pos - playerPos))
            if Float.random(in: 0...1) < 0.42 {
                particles.append(Particle(
                    pos: pos + SIMD3(Float.random(in: -0.05...0.05), 0.06,
                                     Float.random(in: -0.05...0.05)),
                    vel: SIMD3(Float.random(in: -0.25...0.25),
                               Float.random(in: 0.9...1.9),
                               Float.random(in: -0.25...0.25)),
                    life: Float.random(in: 0.35...0.7), maxLife: 0.7,
                    size: 0.14,
                    color: Bool.random() ? SIMD4(1, 0.5, 0.1, 0.9)
                                         : SIMD4(1, 0.75, 0.25, 0.9),
                    gravity: -3.5, drag: 1.2))
            }
            guard particles.count < particleCap else { continue }
            // Fumée : monte, gonfle, dérive au vent, vie longue.
            // Émission dimensionnée par le palier qualité.
            if smokeAliveCount < 1200
                && Float.random(in: 0...1) < 0.012 + 0.05 * scale {
                let life = Float.random(in: 2.4...4.2)
                particles.append(Particle(
                    pos: pos + SIMD3(Float.random(in: -0.12...0.12), 0.18,
                                     Float.random(in: -0.12...0.12)),
                    vel: SIMD3(Float.random(in: -0.18...0.18),
                               Float.random(in: 0.75...1.25),
                               Float.random(in: -0.18...0.18)),
                    life: life, maxLife: life,
                    size: Float.random(in: 0.22...0.38),
                    color: SIMD4(smokeGrey, smokeGrey * 1.02,
                                 smokeGrey * 1.08, 0.20),
                    gravity: -0.55, drag: 0.55, growth: 0.30, isSmoke: true))
            }
            // Braises : points orange qui montent puis retombent.
            if Float.random(in: 0...1) < 0.07 * scale {
                let life = Float.random(in: 0.7...1.5)
                particles.append(Particle(
                    pos: pos,
                    vel: SIMD3(Float.random(in: -0.5...0.5),
                               Float.random(in: 1.2...2.4),
                               Float.random(in: -0.5...0.5)),
                    life: life, maxLife: life,
                    size: Float.random(in: 0.025...0.045),
                    color: SIMD4(1, 0.55, 0.12, 0.95),
                    gravity: 1.6, drag: 0.7))
            }
        }
        // Niveau de crépitement : proximité du foyer échantillonné
        // le plus proche, pondérée par la taille de l'incendie.
        let fireTarget: Float = nearestFire.isFinite
            ? clampf(1 - nearestFire / 15, 0, 1)
                * clampf(Float(world.burningCount) / 50, 0.3, 1)
            : 0
        fireLevel += (fireTarget - fireLevel) * min(1, dt * 2.5)
        if fire.burnedOut > 0 { scheduleCollapse() }

        if collapseTimer >= 0 {
            collapseTimer -= dt
            if collapseTimer < 0 {
                let result = world.collapse()
                if result.removed > 0 {
                    particles.append(contentsOf: result.particles)
                    addRubbleChunks(result.chunks)
                    addVoxelBodies(result.bodies)
                    if result.removed > 150 {
                        sound.play("break", volume: 0.85)
                        shake = min(0.6, shake + 0.22)
                        toast("Effondrement en cours")
                    }
                    trimParticles()
                }
            }
        }
    }

    /// Plafond CPU = plafond du palier qualité mesuré par le
    /// renderer (4096/6144/8192) : la matière suit la même
    /// adaptation que la distance de vue.
    private var particleCap: Int { renderer?.particleCap ?? 6144 }
    /// Budget fumée séparé : 1 200 vivantes maximum, toutes
    /// sources confondues (feu, explosions, chalumeau).
    private var smokeAliveCount: Int {
        particles.reduce(0) { $0 + ($1.isSmoke ? 1 : 0) }
    }
    private var particleEmissionScale: Float {
        Float(particleCap) / 8192
    }

    /// Vent lent du domaine : direction qui tourne en minutes,
    /// rafales douces. La fumée, la poussière et les motes dérivent
    /// avec lui.
    private var windVector: SIMD3<Float> {
        let angle = elapsed * 0.05
        let strength = max(0, 0.45 + 0.30 * sin(elapsed * 0.13)
                           + 0.15 * sin(elapsed * 0.041))
        return SIMD3(cos(angle) * strength, 0, sin(angle) * strength)
    }

    /// Intérieur/extérieur : colonne de ciel au-dessus des yeux,
    /// sondée 4 fois par seconde, résultat lissé. Sous les feuilles
    /// d'un arbre, feutrage partiel seulement.
    private func updateInterior(dt: Float) {
        interiorTimer -= dt
        if interiorTimer <= 0 {
            interiorTimer = 0.25
            let ex = min(World.width - 1, max(0, Int(eyePos.x * 10)))
            let ez = min(World.depth - 1, max(0, Int(eyePos.z * 10)))
            let startY = min(World.height - 1, Int(eyePos.y * 10) + 3)
            interiorTarget = 0
            if startY < World.height {
                for y in startY..<World.height {
                    let m = world.voxel(ex, y, ez)
                    if Mat.isSolid(m) {
                        let original = Mat.originalMaterial(for: m)
                        interiorTarget = (original == Mat.leaves
                                          || original == Mat.hedge)
                            ? 0.45 : 1
                        break
                    }
                }
            }
        }
        interiorFactor += (interiorTarget - interiorFactor)
            * min(1, dt * 2.2)
    }

    /// Motes : poussière en suspension dans l'air du domaine,
    /// papier le jour, à peine visibles la nuit. Une soixantaine
    /// en vie, coût négligeable, l'air a une matière.
    private func updateMotes(dt: Float, center: SIMD3<Float>) {
        moteTimer -= dt
        guard moteTimer <= 0 else { return }
        moteTimer = 0.14
        guard particles.count < particleCap - 160 else { return }
        let count = particleEmissionScale > 0.9 ? 2 : 1
        let alpha = 0.10 + 0.20 * clampf(daylight, 0, 1)
        for _ in 0..<count {
            let angle = Float.random(in: 0...6.283)
            let radius = Float.random(in: 1.5...7)
            let life = Float.random(in: 5...8)
            particles.append(Particle(
                pos: center + SIMD3(cos(angle) * radius,
                                    Float.random(in: 0.3...3.2),
                                    sin(angle) * radius),
                vel: windVector * 0.25
                    + SIMD3(Float.random(in: -0.06...0.06),
                            Float.random(in: -0.03...0.05),
                            Float.random(in: -0.06...0.06)),
                life: life, maxLife: life,
                size: Float.random(in: 0.018...0.034),
                color: SIMD4(0.96, 0.95, 0.90, alpha),
                gravity: 0, drag: 0.25))
        }
    }

    private func trimParticles() {
        if particles.count > particleCap {
            particles.removeFirst(particles.count - particleCap)
        }
        var smoke = smokeAliveCount
        let smokeCap = particleCap <= 4096 ? 600 : 1200
        if smoke > smokeCap {
            particles.removeAll { particle in
                if particle.isSmoke && smoke > smokeCap {
                    smoke -= 1
                    return true
                }
                return false
            }
        }
    }

    private func updateParticles(dt: Float) {
        let wind = windVector
        var i = 0
        while i < particles.count {
            particles[i].life -= dt
            if particles[i].life <= 0 {
                // Swap-remove : l'ordre n'a pas de sens visuel et
                // remove(at:) coûtait O(n) par mort à 8192 particules.
                particles[i] = particles[particles.count - 1]
                particles.removeLast()
                continue
            }
            if particles[i].drag > 0 {
                // Freinage + dérive au vent : la fumée monte à sa
                // vitesse terminale (gravité négative / drag) puis
                // part avec le vent du domaine.
                let d = min(1, particles[i].drag * dt)
                particles[i].vel = particles[i].vel * (1 - d)
                    + SIMD3(wind.x, 0, wind.z) * (d * 0.75)
            }
            particles[i].vel.y -= particles[i].gravity * dt
            particles[i].pos += particles[i].vel * dt
            if particles[i].growth != 0 {
                particles[i].size += particles[i].growth * dt
            }
            // Rebond seulement pour les éclats balistiques : la
            // poussière et la fumée se posent en fondu, sans rebond.
            if particles[i].gravity > 2 && particles[i].vel.y < 0
                && Mat.isSolid(world.materialAt(particles[i].pos)) {
                let top = (floor(particles[i].pos.y * 10) + 1) * 0.1
                particles[i].pos.y = top + particles[i].size * 0.5
                particles[i].vel.y *= -0.32
                particles[i].vel.x *= 0.7
                particles[i].vel.z *= 0.7
            }
            i += 1
        }
    }

    /// Morceaux de débris : gravité, rotation, rebonds amortis, puis
    /// conversion en gravats voxel persistants à l'atterrissage.
    /// Un morceau ne disparaît jamais : au pire (âge > 7 s, hors carte)
    /// il est déposé dans la colonne sous lui.
    private func updateRubble(dt: Float) {
        // Dépôts budgétés : max ~1000 voxels posés par frame, le reste
        // attend la frame suivante au lieu de créer un hitch.
        var depositBudget = 1000
        while depositBudget > 0 && !pendingDeposits.isEmpty {
            var job = pendingDeposits[0]
            let slice = min(job.count, depositBudget)
            world.depositRubble(center: job.center, material: job.material,
                                voxelCount: slice, avoidingPlayer: playerPos)
            depositBudget -= slice
            job.count -= slice
            if job.count <= 0 {
                pendingDeposits.removeFirst()
            } else {
                pendingDeposits[0] = job
            }
        }
        var i = 0
        while i < rubbleChunks.count {
            rubbleChunks[i].age += dt
            let inWaterNow = world.materialAt(rubbleChunks[i].pos) == Mat.water
            rubbleChunks[i].vel.y -= (inWaterNow ? 4.5 : 17) * dt
            if inWaterNow {
                rubbleChunks[i].vel *= max(0, 1 - 2.4 * dt)
            }
            rubbleChunks[i].pos += rubbleChunks[i].vel * dt
            rubbleChunks[i].yaw += rubbleChunks[i].spinYaw * dt
            rubbleChunks[i].pitch += rubbleChunks[i].spinPitch * dt

            let chunk = rubbleChunks[i]
            let feet = chunk.pos - SIMD3(0, chunk.size * 0.5, 0)
            let hittingGround = chunk.vel.y <= 0
                && Mat.isSolid(world.materialAt(feet))
            let timedOut = chunk.age > 7
            let outOfWorld = chunk.pos.y < 0.55
                || chunk.pos.x < 0.2
                || chunk.pos.x > Float(World.width) * World.voxelSize - 0.2
                || chunk.pos.z < 0.2
                || chunk.pos.z > Float(World.depth) * World.voxelSize - 0.2
            if hittingGround && !timedOut && !outOfWorld {
                let impactSpeed = -chunk.vel.y
                if impactSpeed > 3.6 && chunk.bounces < 2 && !inWaterNow {
                    // Rebond crédible : restitution faible, friction,
                    // rotation amortie, poussière d'impact.
                    rubbleChunks[i].pos.y = (floor(feet.y * 10) + 1) * 0.1
                        + chunk.size * 0.5
                    rubbleChunks[i].vel.y = impactSpeed * 0.30
                    rubbleChunks[i].vel.x *= 0.62
                    rubbleChunks[i].vel.z *= 0.62
                    rubbleChunks[i].spinYaw *= 0.55
                    rubbleChunks[i].spinPitch *= 0.55
                    rubbleChunks[i].bounces += 1
                    var dustColor = Mat.color(chunk.material)
                    dustColor.w = 0.5
                    for _ in 0..<3 {
                        particles.append(Particle(
                            pos: feet + SIMD3(Float.random(in: -0.1...0.1), 0.04,
                                              Float.random(in: -0.1...0.1)),
                            vel: SIMD3(Float.random(in: -0.8...0.8),
                                       Float.random(in: 0.3...1.0),
                                       Float.random(in: -0.8...0.8)),
                            life: 0.5, maxLife: 0.5, size: 0.10,
                            color: dustColor, gravity: 3))
                    }
                    i += 1
                    continue
                }
            }
            if hittingGround || timedOut || outOfWorld {
                pendingDeposits.append((center: chunk.pos,
                                        material: chunk.material,
                                        count: chunk.voxelCount))
                rubbleChunks.remove(at: i)
                continue
            }
            i += 1
        }
        trimParticles()
    }

    // MARK: Caméras, butin, alarme, fin de mission

    private var detectingCameraIndex = -1

    private func cameraYaw(_ cam: CameraUnit) -> Float {
        cam.baseYaw + sin(elapsed * 0.55 + cam.phase) * 0.75
    }

    private func updateCameras(dt: Float) {
        detectingCamera = false
        detectingCameraIndex = -1
        guard isMission || isCampaign,
              !(alarmTriggered && !isCampaign) else {
            detection = max(0, detection - dt * 0.6)
            return
        }
        // Chez soi, les caméras reconnaissent le propriétaire.
        if ownerSecurityExempt(at: playerPos) {
            detection = max(0, detection - dt * 0.8)
            return
        }
        let target = playerPos + SIMD3(0, 1.25, 0)
        for (i, cam) in world.cameras.enumerated() where cam.alive {
            let dir = forwardVector(yaw: cameraYaw(cam), pitch: -0.38)
            let toPlayer = target - cam.pos
            let dist = simd_length(toPlayer)
            guard dist < 15, dist > 0.1 else { continue }
            let facing = simd_dot(dir, toPlayer / dist)
            if facing > 0.896 && world.lineOfSight(from: cam.pos, to: target) {
                detectingCamera = true
                detectingCameraIndex = i
                detection += dt * (1.5 - dist / 15)
            }
        }
        if !detectingCamera {
            detection = max(0, detection - dt * 0.45)
        }
        detection = clampf(detection, 0, 1)
        if detection >= 1 {
            if alarmTriggered && isCampaign {
                raiseAlert(minimum: 1, reason: "Caméra",
                           at: playerPos, witnessed: true)
                detection = 0.35
            } else {
                triggerAlarm(reason: "Une caméra t'a repéré !")
            }
        }
    }

    private func triggerAlarm(reason: String) {
        guard isMission || isCampaign, !alarmTriggered else { return }
        // Pas d'alarme chez soi (propriété possédée / QG, hors
        // contrat) : le système de sécurité reconnaît le proprio.
        if ownerSecurityExempt(at: playerPos) { return }
        alarmTriggered = true
        if isCampaign { raiseAlert(minimum: 1, reason: reason) }
        detection = 0
        sound.play("alarm", volume: 1)
        toast("Alarme — \(reason)")
        updateObjectiveLabel()
    }

    /// Butin le plus proche ramassable au prompt (2,4 m du
    /// centre du modèle, à pied). Aucun ramassage automatique :
    /// Noam voit le vrai modèle et choisit de le prendre.
    private func nearbyLootIndex() -> Int? {
        guard screen == .playing, drivingIndex == nil else { return nil }
        let center = playerPos + SIMD3(0, 0.9, 0)
        var best: (Int, Float)? = nil
        for i in world.loot.indices where !world.loot[i].taken {
            let dist = simd_length(world.loot[i].pos - center)
            if dist < 2.4, dist < (best?.1 ?? .infinity) {
                best = (i, dist)
            }
        }
        return best?.0
    }

    @discardableResult
    private func collectLoot(at i: Int) -> Bool {
        guard world.loot.indices.contains(i),
              !world.loot[i].taken else { return false }
        world.loot[i].taken = true
        lootTaken += 1
        money += world.loot[i].value
        if isCampaign && currentContract == nil
            && !world.loot[i].name.hasPrefix("Secret Cap-Saphir") {
            let value = world.loot[i].value
            campaign.update { state in
                state.cash += value
                state.totalEarned += value
            }
            money -= value
        }
        if isCampaign
            && world.loot[i].name.hasPrefix("Secret Cap-Saphir") {
            let secretName = world.loot[i].name
            let secretValue = world.loot[i].value
            campaign.update { state in
                if !state.secrets.contains(secretName) {
                    state.secrets.append(secretName)
                    state.cash += secretValue
                    state.totalEarned += secretValue
                }
            }
        }
        if isCampaign {
            GameCenterService.shared.syncProgress(
                state: campaign.state)
            saveCampaignDelta()
        }
        sound.play("pickup", volume: 0.9)
        toast("\(world.loot[i].name) : +\(world.loot[i].value) €")
        if isMission {
            moneyLabel.text = planText("  \(money) €  ")
            moneyLabel.isHidden = false
            if !alarmTriggered {
                triggerAlarm(reason: "Le vol a été détecté !")
            }
            updateObjectiveLabel()
        }
        refreshCampaignHUD()
        return true
    }

    private func updateLootAndEscape(dt: Float) {
        guard let def = mission else { return }

        if alarmTriggered {
            let before = Int(ceil(timeLeft))
            timeLeft -= dt
            let after = Int(ceil(timeLeft))
            if after != before && after > 0 && after <= 10 {
                sound.play("beep", volume: 0.8)
            }
            alarmBeepTimer -= dt
            if alarmBeepTimer <= 0 {
                alarmBeepTimer = 1.4
                sound.play("alarm", volume: 0.45)
            }
            if timeLeft <= 0 {
                timeLeft = 0
                defeat(reason: "Le chrono est écoulé, la police est arrivée.")
                return
            }
        }

        hintTimer = max(0, hintTimer - dt)
        // Fuite en véhicule par le portail d'entrée (histoire).
        if isStory && drivingIndex != nil && alarmTriggered
            && lootTaken >= def.requiredLoot
            && playerPos.x < 7 && playerPos.z > 37 && playerPos.z < 45 {
            victory()
            return
        }
        let dx = playerPos.x - world.escapeCenter.x
        let dz = playerPos.z - world.escapeCenter.z
        if dx * dx + dz * dz < 2.3 * 2.3
            && abs(playerPos.y - world.escapeCenter.y) < 2.5 {
            if alarmTriggered && lootTaken >= def.requiredLoot
                && (currentContract == nil
                    || objectiveIndex >= contractObjectives.count - 1) {
                victory()
            } else if hintTimer <= 0 {
                hintTimer = 4
                if lootTaken < def.requiredLoot {
                    toast("Fuite refusée — encore \(def.requiredLoot - lootTaken) objet(s)")
                } else {
                    toast("Zone de fuite — voler d'abord")
                }
            }
        }
    }

    private func victory() {
        guard isMission, let def = mission else { return }
        let timeBonus = Int(max(0, timeLeft)) * 10
        let total = money + timeBonus
        var unlockLine = ""
        if case .story(let m) = mode {
            if m == unlockedMission && m < missions.count {
                unlockedMission = m + 1
                unlockLine = "\n[Débloqué] \(def.rewardText)\n[Débloqué] \(missions[m].title)"
            }
            let bestKey = "vm.bestMoney\(m)"
            if total > UserDefaults.standard.integer(forKey: bestKey) {
                UserDefaults.standard.set(total, forKey: bestKey)
            }
        }
        sound.play("success", volume: 1)
        if currentContract != nil {
            let credited = settleContract(success: true, reason: "victoire")
            endTitleLabel.text = planText("Contrat terminé")
            endTitleLabel.textColor = PlanPalette.orange
            endBodyLabel.text = planText("""
            Butin .......... \(lootTaken) objets — \(money) €
            Bonus temps .... +\(timeBonus) €
            Crédité ........ \(credited) €
            Cash ........... \(campaign.state.cash) €
            """)
            nextMissionButton.setTitle(
                planText(currentContract?.id == "c05"
                         ? "Fuir vers Cap-Saphir →"
                         : "Retour au QG — \(activeProperty().title) →"),
                for: .normal)
            nextMissionButton.isHidden = false
            endStayButton.isHidden = false
            actionHeld = false
            gasHeld = false; brakeHeld = false; handbrakeHeld = false
            showScreen(.ended)
            return
        }
        endTitleLabel.text = planText("Casse réussi")
        endTitleLabel.textColor = PlanPalette.orange
        endBodyLabel.text = planText("""
        Butin .......... \(lootTaken) objets — \(money) €
        Bonus temps .... +\(timeBonus) €
        Total .......... \(total) €\(unlockLine)
        """)
        endStayButton.isHidden = true
        if case .story(let m) = mode {
            nextMissionButton.isHidden = m >= missions.count
        } else {
            nextMissionButton.isHidden = true
        }
        actionHeld = false
        gasHeld = false; brakeHeld = false; handbrakeHeld = false
        showScreen(.ended)
    }

    private func defeat(reason: String) {
        guard isMission else { return }
        sound.play("fail", volume: 1)
        if currentContract != nil {
            settleContract(success: false, reason: reason)
            endTitleLabel.text = planText("Contrat échoué")
            endTitleLabel.textColor = PlanPalette.alert
            endBodyLabel.text = planText("""
            \(reason)
            Butin perdu .... \(lootTaken) objets — \(money) €
            Le contrat redevient disponible au PC du QG.
            """)
            nextMissionButton.setTitle(
                planText("Retour au QG — \(activeProperty().title) →"),
                for: .normal)
            nextMissionButton.isHidden = false
            endStayButton.isHidden = false
            actionHeld = false
            showScreen(.ended)
            return
        }
        endTitleLabel.text = planText("Échec du casse")
        endTitleLabel.textColor = PlanPalette.alert
        let required = mission?.requiredLoot ?? 0
        endBodyLabel.text = planText("""
        \(reason)
        Butin récupéré . \(lootTaken)/\(required) objets — \(money) €
        Note : préparer trous et explosifs avant le premier vol.
        """)
        endStayButton.isHidden = true
        nextMissionButton.isHidden = true
        actionHeld = false
        showScreen(.ended)
    }

    /// Direction de la lumière directe selon l'heure du plan :
    /// soleil haut le jour (menu, mission 1, sandbox), soleil bas
    /// à l'ouest en fin d'après-midi (mission 2, ombres longues),
    /// lune haute opposée la nuit (mission 3). Le shader dérive
    /// couleurs et intensités du même `daylight`.
    private func sunDirection(daylight: Float) -> SIMD3<Float> {
        let day = SIMD3<Float>(-0.45, 0.85, -0.35)
        // Soleil bas à l'est : lever du soleil sur la mer (heure par
        // défaut 0,78) et fin d'après-midi partagent la hauteur basse.
        let dusk = SIMD3<Float>(0.88, 0.24, -0.20)
        let night = SIMD3<Float>(0.52, 0.82, 0.34)
        let dir: SIMD3<Float>
        if daylight >= 0.55 {
            let t = clampf((daylight - 0.55) / 0.45, 0, 1)
            dir = dusk * (1 - t) + day * t
        } else {
            let t = clampf((0.55 - daylight) / 0.40, 0, 1)
            dir = dusk * (1 - t) + night * t
        }
        return simd_normalize(dir)
    }

    // MARK: - Rendu (MTKViewDelegate)

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let renderer = renderer else { return }

        let cameraPos: SIMD3<Float>
        let camYaw: Float
        let camPitch: Float
        switch screen {
        case .menu, .missions, .help, .mapList:
            // Orbite menu : domaine, ou emprise de la map joueur si
            // on revient de l'édition vers la liste.
            let bounds = currentMapMeta?.bounds
            let center = bounds?.centerMeters ?? SIMD3<Float>(80, 5.4, 64)
            let radius: Float = bounds == nil ? 34
                : max(bounds!.widthMeters, bounds!.depthMeters) * 0.75
            cameraPos = SIMD3(center.x + sin(menuOrbit) * radius,
                              max(10, radius * 0.45),
                              center.z + cos(menuOrbit) * radius)
            let fwd = simd_normalize(center - cameraPos)
            camYaw = atan2(fwd.x, -fwd.z)
            camPitch = asin(clampf(fwd.y, -1, 1))
        case .editor:
            cameraPos = editorCamPos
            camYaw = yaw
            camPitch = pitch
        case .playing, .paused, .ended, .pc, .loading, .shop:
            if let index = drivingIndex,
               world.vehicles.indices.contains(index) {
                let v = world.vehicles[index]
                // Première personne obligatoire : œil conducteur
                // rigidement attaché à l'habitacle (assiette du
                // véhicule incluse), capot et tableau de bord
                // devant, regard libre par offsets bornés.
                let eye = v.driverEyeLocal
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
                var pos = v.pos + rightAxis * eye.x
                    + upAxis * eye.y + forwardAxis * eye.z
                if shake > 0.01 {
                    pos += SIMD3(Float.random(in: -1...1),
                                 Float.random(in: -1...1),
                                 Float.random(in: -1...1)) * shake * 0.018
                }
                cameraPos = pos
                camYaw = v.yaw + camYawOffset
                camPitch = clampf(-0.03 + camPitchOffset
                                  + v.pitch * 0.7, -0.85, 0.75)
            } else {
                let bob = sin(bobPhase) * 0.035
                var pos = eyePos + SIMD3(0, bob, 0)
                if shake > 0.01 {
                    pos += SIMD3(Float.random(in: -1...1), Float.random(in: -1...1),
                                 Float.random(in: -1...1)) * shake * 0.05
                }
                cameraPos = pos
                camYaw = yaw
                camPitch = pitch
            }
        }

        let sunDir = sunDirection(daylight: daylight)
        // Aspect ~4:3 sur iPad contre ~19,5:9 sur iPhone : FOV vertical
        // élargi sur écran moins panoramique pour garder un champ
        // horizontal jouable.
        let aspect = view.bounds.height > 0
            ? Float(view.bounds.width / view.bounds.height) : 2
        let fovY: Float = (aspect < 1.6 ? 1.45 : 1.25)
            + (drivingIndex != nil ? driveCamFovBoost : 0)
        let params = RenderParams(cameraPos: cameraPos, yaw: camYaw, pitch: camPitch,
                                  time: elapsed, daylight: daylight,
                                  sunDirection: sunDir, fovY: fovY,
                                  alarmActive: alarmTriggered)

        var boxes: [BoxInstance] = []
        var cones: [ConeMesh] = []

        // Vrais modèles 3D voxel des objets à voler, posés à
        // leur emplacement logique (tableau, lingot, disque,
        // caisse, trophée, preuve, clé, serveur, réserve…).
        // Objectifs cyan + faisceau, butin ordinaire liseré orange.
        let objectiveLoot: Set<String> = [
            "Disque dur chiffré", "Preuve de cargaison",
            "Indice Zénith BTP", "Clé des docks",
            "Serveur comptable", "Réserve de preuves",
        ]
        for item in world.loot where !item.taken {
            let isObjective = objectiveLoot.contains(item.name)
            let dx = item.pos.x - cameraPos.x
            let dz = item.pos.z - cameraPos.z
            guard dx * dx + dz * dz <= 130 * 130 else {
                continue
            }
            boxes.append(contentsOf: LootModels.boxes(
                item: item, time: elapsed,
                isObjective: isObjective))
        }
        // Agencement dev : pièces posées par Noam, visibles en
        // aperçu 3D et, en map vide, directement dans le jeu
        // après fermeture de l'éditeur (retour au jeu).
        if (devBlankMapActive && !isCustom
                && screen != .editor && screen != .mapList)
            || (devLayoutView != nil && !devLayoutView.isHidden) {
            boxes.append(contentsOf: DevLayoutCatalog.boxes(
                document: devLayoutDocument, cameraPos: cameraPos))
        }
        // Grille fixe 2 m en 3D, bornée autour du joueur :
        // lignes exactes sur les frontières de cases, majeures
        // orange tous les 10 m, aucune brique allouée.
        if devBlankMapActive && screen != .menu {
            let cell = DevLayoutGrid.cellMeters
            let radius: Float = 64
            let minCellX = max(0, Int(floor(
                (playerPos.x - radius) / cell)))
            let maxCellX = min(960, Int(ceil(
                (playerPos.x + radius) / cell)))
            let minCellZ = max(0, Int(floor(
                (playerPos.z - radius) / cell)))
            let maxCellZ = min(768, Int(ceil(
                (playerPos.z + radius) / cell)))
            let ground = World.groundMeters + 0.03
            for gx in minCellX...maxCellX {
                let x = Float(gx) * cell
                let major = gx.isMultiple(of: 5)
                boxes.append(BoxInstance(
                    center: SIMD3(x, ground, playerPos.z),
                    size: SIMD3(major ? 0.14 : 0.06, 0.05,
                                radius * 2),
                    yaw: 0, pitch: 0,
                    color: major
                        ? SIMD4(1, 0.353, 0, 0.85)
                        : SIMD4(0.957, 0.957, 0.941, 0.45),
                    emissive: major ? 0.35 : 0.08))
            }
            for gz in minCellZ...maxCellZ {
                let z = Float(gz) * cell
                let major = gz.isMultiple(of: 5)
                boxes.append(BoxInstance(
                    center: SIMD3(playerPos.x, ground, z),
                    size: SIMD3(radius * 2, 0.05,
                                major ? 0.14 : 0.06),
                    yaw: 0, pitch: 0,
                    color: major
                        ? SIMD4(1, 0.353, 0, 0.85)
                        : SIMD4(0.957, 0.957, 0.941, 0.45),
                    emissive: major ? 0.35 : 0.08))
            }
        }

        // Caméras + cônes
        for (i, cam) in world.cameras.enumerated() where cam.alive {
            let dx = cam.pos.x - cameraPos.x
            let dz = cam.pos.z - cameraPos.z
            guard dx * dx + dz * dz <= 130 * 130 else { continue }
            let cy = cameraYaw(cam)
            let dir = forwardVector(yaw: cy, pitch: -0.38)
            boxes.append(BoxInstance(center: cam.pos, size: SIMD3(0.34, 0.22, 0.50),
                                     yaw: cy, pitch: 0.38,
                                     color: SIMD4(0.043, 0.051, 0.055, 1), emissive: 0))
            let blink: Float = sin(elapsed * 4 + cam.phase) > 0 ? 1.2 : 0.15
            boxes.append(BoxInstance(center: cam.pos + dir * 0.30,
                                     size: SIMD3(0.13, 0.13, 0.13),
                                     yaw: cy, pitch: 0,
                                     color: SIMD4(1, 0.353, 0, 1), emissive: blink))
            if (isMission || mode == .customSandbox || screen == .editor)
                && screen != .menu {
                let hot = (i == detectingCameraIndex)
                cones.append(ConeMesh(
                    apex: cam.pos + dir * 0.3,
                    direction: dir,
                    length: 12,
                    radius: 5.4,
                    color: hot ? SIMD4(1, 0.353, 0, 0.20)
                               : SIMD4(0.957, 0.957, 0.941, 0.08)))
            }
        }

        // Panneaux d'alarme (objets des maps joueur)
        for panel in world.alarmPanels where panel.alive {
            let dx = panel.pos.x - cameraPos.x
            let dz = panel.pos.z - cameraPos.z
            guard dx * dx + dz * dz <= 130 * 130 else { continue }
            let blink: Float = alarmTriggered
                ? (sin(elapsed * 9) > 0 ? 1.3 : 0.25) : 0.55
            boxes.append(BoxInstance(
                center: panel.pos, size: SIMD3(0.44, 0.58, 0.14),
                yaw: panel.yaw, pitch: 0,
                color: SIMD4(0.902, 0.180, 0.141, 1), emissive: blink))
            boxes.append(BoxInstance(
                center: panel.pos + SIMD3(0, 0.10, 0),
                size: SIMD3(0.20, 0.16, 0.16),
                yaw: panel.yaw, pitch: 0,
                color: SIMD4(0.043, 0.051, 0.055, 1), emissive: 0))
        }

        // Véhicules dynamiques (modèles voxel fusionnés).
        boxes.append(contentsOf: world.vehicleBoxes(drivingIndex: drivingIndex))
        boxes.append(contentsOf: peopleBoxes())

        // Battants de porte en plein pivotement (voxels retirés
        // pendant l'animation, reposés à l'arrivée).
        boxes.append(contentsOf: world.doorAnimationBoxes())

        // Repères d'édition : spawn, sélection, pinceau fantôme,
        // quadrillage du terrain vide.
        if screen == .editor {
            boxes.append(contentsOf: editorMarkerBoxes())
        }

        // Charges posées
        // Pièce orientée par une base explicite (même convention
        // que le viewmodel : x droite, y haut, z avant, centre
        // local (x, y, -z)). Sert aux charges posées et aux
        // roquettes en vol, détaillées comme l'outil en main.
        func orientedBasis(forward f: SIMD3<Float>) -> simd_float3x3 {
            let fwd = simd_normalize(f)
            var right = simd_cross(fwd, SIMD3<Float>(0, 1, 0))
            if simd_length(right) < 0.01 {
                right = SIMD3(1, 0, 0)
            }
            right = simd_normalize(right)
            let up = simd_cross(right, fwd)
            var basis = matrix_identity_float3x3
            basis.columns.0 = right
            basis.columns.1 = up
            basis.columns.2 = -fwd
            return basis
        }
        func orientedPart(base: SIMD3<Float>, basis: simd_float3x3,
                          _ x: Float, _ y: Float, _ z: Float,
                          _ sx: Float, _ sy: Float, _ sz: Float,
                          _ color: SIMD4<Float>,
                          emissive: Float = 0) -> BoxInstance {
            BoxInstance(center: base + basis * SIMD3<Float>(x, y, -z),
                        size: SIMD3(sx, sy, sz), basis: basis,
                        color: color, emissive: emissive)
        }
        let inkC = SIMD4<Float>(0.043, 0.051, 0.055, 1)
        let steelC = SIMD4<Float>(0.541, 0.573, 0.600, 1)
        let darkSteelC = SIMD4<Float>(0.165, 0.184, 0.200, 1)
        let paperC = SIMD4<Float>(0.957, 0.957, 0.941, 1)
        let accentC = SIMD4<Float>(1, 0.353, 0, 1)

        // Charges posées : même modèle que l'outil en main, écran
        // minuteur tourné vers l'extérieur, clignotement qui
        // s'accélère dans la dernière seconde.
        for charge in charges {
            let blink: Float = sin(elapsed * (charge.timer < 1 ? 22 : 9)) > 0 ? 1.6 : 0.25
            let basis = orientedBasis(forward: charge.normal)
            // Dos du boîtier à z -0,20 : plaqué contre la surface
            // (pos = point d'impact + normale × 0,20).
            boxes.append(orientedPart(base: charge.pos, basis: basis,
                                      0, 0, -0.12, 0.34, 0.26, 0.16, inkC))
            boxes.append(orientedPart(base: charge.pos, basis: basis,
                                      0, -0.07, -0.12, 0.36, 0.05, 0.18, accentC))
            boxes.append(orientedPart(base: charge.pos, basis: basis,
                                      -0.085, 0.02, -0.03, 0.012, 0.22, 0.01, darkSteelC))
            boxes.append(orientedPart(base: charge.pos, basis: basis,
                                      0.085, 0.02, -0.03, 0.012, 0.22, 0.01, darkSteelC))
            boxes.append(orientedPart(base: charge.pos, basis: basis,
                                      0, 0.055, -0.035, 0.18, 0.10, 0.02, paperC))
            for dx in [-0.05, 0, 0.05] as [Float] {
                boxes.append(orientedPart(base: charge.pos, basis: basis,
                                          dx, 0.055, -0.022, 0.028, 0.055, 0.008,
                                          accentC, emissive: blink))
            }
            boxes.append(orientedPart(base: charge.pos, basis: basis,
                                      -0.12, -0.02, -0.03, 0.035, 0.035, 0.02,
                                      accentC, emissive: blink))
            boxes.append(orientedPart(base: charge.pos, basis: basis,
                                      0.12, 0.16, -0.12, 0.02, 0.09, 0.02, darkSteelC))
            boxes.append(orientedPart(base: charge.pos, basis: basis,
                                      0.12, 0.215, -0.12, 0.04, 0.04, 0.04,
                                      accentC, emissive: blink))
        }

        // Roquettes en vol : corps acier, ogive orange en escalier,
        // anneau, quatre ailettes, flamme émissive à l'arrière.
        for rocket in rockets {
            let basis = orientedBasis(forward: rocket.vel)
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, 0, 0, 0.15, 0.15, 0.52, steelC))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, 0, 0.30, 0.12, 0.12, 0.10, accentC,
                                      emissive: 0.2))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, 0, 0.39, 0.07, 0.07, 0.09, accentC,
                                      emissive: 0.35))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, 0, 0.10, 0.17, 0.17, 0.05, darkSteelC))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, 0, -0.20, 0.17, 0.17, 0.05, accentC))
            // Ailettes en croix à l'arrière.
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, 0.13, -0.24, 0.025, 0.13, 0.16, darkSteelC))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, -0.13, -0.24, 0.025, 0.13, 0.16, darkSteelC))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0.13, 0, -0.24, 0.13, 0.025, 0.16, darkSteelC))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      -0.13, 0, -0.24, 0.13, 0.025, 0.16, darkSteelC))
            // Flamme du moteur, en deux couches.
            let flicker = 0.85 + 0.3 * abs(sin(elapsed * 39))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, 0, -0.36, 0.11, 0.11, 0.20 * flicker,
                                      SIMD4(1, 0.353, 0, 0.85), emissive: 1.8))
            boxes.append(orientedPart(base: rocket.pos, basis: basis,
                                      0, 0, -0.32, 0.06, 0.06, 0.14 * flicker,
                                      paperC, emissive: 2.0))
        }

        // Zone de fuite
        if (isMission || screen == .editor) && screen != .menu {
            let ready = alarmTriggered && lootTaken >= (mission?.requiredLoot ?? 99)
            boxes.append(BoxInstance(
                center: world.escapeCenter + SIMD3(0, 0.07, 0),
                size: SIMD3(4.4, 0.14, 4.4), yaw: 0, pitch: 0,
                color: SIMD4(1, 0.353, 0, ready ? 0.45 : 0.22),
                emissive: ready ? 0.8 : 0.3))
            for sx in [-2.1, 2.1] as [Float] {
                for sz in [-2.1, 2.1] as [Float] {
                    boxes.append(BoxInstance(
                        center: world.escapeCenter + SIMD3(sx, 0.8, sz),
                        size: SIMD3(0.12, 1.6, 0.12), yaw: 0, pitch: 0,
                        color: SIMD4(1, 0.353, 0, 0.65), emissive: 0.5))
                }
            }
        }

        // Campagne : marqueur objectif, drone d'alerte, HLOD.
        if isCampaign && screen != .menu {
            boxes.append(contentsOf: campaignBoxes())
        }

        // Corps rigides voxel + traces de sang, avant les gravats
        // (plafond boîtes : les morceaux structurels priment).
        boxes.append(contentsOf: voxelBodyBoxes())
        for mark in bloodTrail {
            boxes.append(BoxInstance(
                center: mark.pos, size: SIMD3(mark.size, 0.04,
                                              mark.size * 0.7),
                yaw: mark.yaw, pitch: 0,
                color: SIMD4(0.50, 0.03, 0.03, 0.85), emissive: 0))
        }

        // Morceaux de débris en vol : texture procédurale du matériau
        // d'origine, sans assombrissement, exactement comme le voxel
        // intact puis comme le tas une fois posé. Brûlé = cendre.
        for chunk in rubbleChunks {
            let original = Mat.originalMaterial(for: chunk.material)
            var c = Mat.color(original)
            c.w = original == Mat.glass ? 0.55 : 1
            boxes.append(BoxInstance(
                center: chunk.pos,
                size: SIMD3(chunk.size, chunk.size * 0.82, chunk.size),
                yaw: chunk.yaw, pitch: chunk.pitch,
                color: c, emissive: 0,
                textureMaterial: Float(original),
                textureSeed: chunk.textureSeed))
        }

        // Aperçu de pose en sandbox : cube fantôme à l'endroit visé.
        if screen == .playing, let material = currentKind.material {
            let dir = forwardVector(yaw: yaw, pitch: pitch)
            if let hit = world.raycast(origin: eyePos, direction: dir,
                                       maxDistance: 5.5) {
                let adjacent = SIMD3<Float>(
                    Float(hit.voxel.0 + Int(hit.normal.x)) + 0.5,
                    Float(hit.voxel.1 + Int(hit.normal.y)) + 0.5,
                    Float(hit.voxel.2 + Int(hit.normal.z)) + 0.5) * 0.1
                var ghost = SIMD4<Float>(1, 0.353, 0, 1)
                ghost.w = 0.38
                boxes.append(BoxInstance(
                    center: adjacent, size: SIMD3(0.30, 0.30, 0.30),
                    yaw: 0, pitch: 0, color: ghost, emissive: 0.35))
            }
        }

        // Outil en main
        var viewmodel: [BoxInstance] = []
        if (screen == .playing || screen == .paused)
            && drivingIndex == nil {
            viewmodel = makeViewmodel(eye: cameraPos, aspect: aspect, fovY: fovY)
        }

        // 6 feux du monde + lueur chalumeau + flash d'explosion
        // = 8 maximum, le plafond du renderer.
        var fireLights = world.fireLightPositions(limit: 6, near: cameraPos)
        // Lueur du chalumeau : la flamme éclaire ce qu'elle coupe.
        if screen == .playing && drivingIndex == nil
            && actionHeld && currentKind == .torch {
            let dir = forwardVector(yaw: yaw, pitch: pitch)
            let glowPos = cameraPos + dir * 1.5
            let flicker = 1.5 + 0.35 * sin(elapsed * 43)
            fireLights.append(SIMD4(glowPos.x, glowPos.y, glowPos.z, flicker))
        }
        if let flash = explosionFlash {
            fireLights.append(SIMD4(flash.pos.x, flash.pos.y, flash.pos.z,
                                    3.2 * flash.timer / 0.28))
        }

        renderer.render(in: view, params: params, particles: particles,
                        boxes: boxes, cones: cones, viewmodel: viewmodel,
                        fireLights: fireLights)
    }

    /// Outil en main : UN groupe rigide en espace caméra.
    ///
    /// Cause du bug corrigé ici : les centres des pièces suivaient la
    /// base caméra (right/up/forward), mais l'orientation de chaque
    /// boîte passait par BoxInstance yaw/pitch, converti en
    /// Ry(+yaw) * Rx(pitch) par le renderer. Or avec la convention du
    /// moteur (forwardVector : yaw 0 = -Z, x = sin(yaw)), la rotation
    /// qui aligne une boîte sur la caméra est Ry(-yaw) * Rx(pitch) :
    /// chaque pièce tournait donc en sens inverse du yaw caméra pendant
    /// que son centre tournait dans le bon sens, d'où l'outil « cassé »
    /// dès qu'on tournait la tête.
    ///
    /// Nouveau modèle : une seule transform de groupe par frame.
    ///   monde = base caméra (right, up, -forward)
    ///         × animation de groupe (swing/recul/équipement/bob/sway)
    ///         × pièce locale (centre + rotation propre éventuelle)
    /// Les centres ET les orientations passent par cette même matrice,
    /// donc les morceaux ne peuvent ni se désynchroniser ni prendre de
    /// retard les uns sur les autres, à n'importe quelle vitesse de
    /// rotation. Coordonnées pièce : x droite, y haut, z avant ; la
    /// géométrie boîte utilise z arrière, d'où le centre local
    /// (x, y, -z) avant application du groupe.
    ///
    /// Uniformité : tous les outils occupent exactement la même
    /// enveloppe locale en largeur et hauteur (x ±0,15, y ±0,22,
    /// soit 0,30 × 0,44 pour chacun, cube matériau compris), la
    /// profondeur reste dans z -0,10…0,50 selon la nature de
    /// l'outil (tube long, charge compacte). Même palette
    /// acier/encre/blanc/orange, même ancrage écran (NDC) iPhone
    /// et iPad, échelle compensée par le FOV : changer d'outil ne
    /// change ni la taille à l'écran ni la place dans le HUD.
    /// Les détails lisibles sont sur les faces tournées vers la
    /// caméra (arrière -z, gauche -x, dessus) : écran de la
    /// charge, manomètre du chalumeau, bande de la masse.
    /// Ancrage bas-droite relevé (NDC x 0,55, y -0,24) et échelle
    /// réduite à 0,70 : au repos, l'outil entier tient au-dessus de
    /// la barre d'outils et à gauche de la colonne action/saut, sur
    /// iPhone panoramique comme sur iPad 4:3 — rien n'est coupé par
    /// le bas de l'écran ni masqué par le HUD (l'animation
    /// d'équipement le fait toujours entrer par le bas).
    private func makeViewmodel(eye: SIMD3<Float>, aspect: Float,
                               fovY: Float) -> [BoxInstance] {
        // Base caméra complète yaw + pitch (pas de roll dans ce moteur).
        let fwd = forwardVector(yaw: yaw, pitch: pitch)
        var right = simd_cross(fwd, SIMD3<Float>(0, 1, 0))
        if simd_length(right) < 0.01 {
            // Pitch extrême : right déduit du yaw seul, comme le renderer.
            right = SIMD3(cos(yaw), 0, sin(yaw))
        }
        right = simd_normalize(right)
        let up = simd_cross(right, fwd)
        var cameraBasis = matrix_identity_float3x3
        cameraBasis.columns.0 = right
        cameraBasis.columns.1 = up
        cameraBasis.columns.2 = -fwd

        // Rotations locales élémentaires, convention géométrie boîte
        // (x droite, y haut, z arrière) : Ry positif tourne la pointe
        // de l'outil vers la gauche (vers le centre de l'écran pour un
        // outil tenu à droite), Rx positif lève la pointe.
        func rotationX(_ a: Float) -> simd_float3x3 {
            var m = matrix_identity_float3x3
            m.columns.0 = SIMD3(1, 0, 0)
            m.columns.1 = SIMD3(0, cos(a), sin(a))
            m.columns.2 = SIMD3(0, -sin(a), cos(a))
            return m
        }
        func rotationY(_ a: Float) -> simd_float3x3 {
            var m = matrix_identity_float3x3
            m.columns.0 = SIMD3(cos(a), 0, -sin(a))
            m.columns.1 = SIMD3(0, 1, 0)
            m.columns.2 = SIMD3(sin(a), 0, cos(a))
            return m
        }
        func rotationZ(_ a: Float) -> simd_float3x3 {
            var m = matrix_identity_float3x3
            m.columns.0 = SIMD3(cos(a), sin(a), 0)
            m.columns.1 = SIMD3(-sin(a), cos(a), 0)
            m.columns.2 = SIMD3(0, 0, 1)
            return m
        }

        // Phase du geste en cours, en proportion de sa durée propre
        // à l'outil (0 = début, 1 = fin). Chaque outil lit cette
        // phase avec sa courbe : armé puis frappe pour la masse,
        // plongée de pose pour la charge, etc.
        let swingT: Float = (swingTimer > 0 && swingDuration > 0)
            ? clampf(1 - swingTimer / swingDuration, 0, 1) : 0
        let swinging = swingTimer > 0
        let equipPhase: Float = equipTimer > 0 ? equipTimer / 0.22 : 0
        let recoilPhase: Float = recoilTimer > 0
            ? sin(recoilTimer / 0.28 * Float.pi) : 0
        let bobX = sin(bobPhase) * 0.012
        let bobY = abs(cos(bobPhase)) * 0.014

        // Ancrage écran constant : même position NDC sur iPhone
        // panoramique et iPad 4:3, au lieu d'offsets monde fixes qui
        // déplaçaient l'outil selon l'écran. Distance 0,70 m : la pièce
        // la plus arrière (z -0,10, échelle comprise, recul maximal)
        // reste à plus de 0,55 m de l'œil, loin du near plane 0,05 m ;
        // le viewmodel est dessiné en profondeur toujours-visible,
        // donc aucun clipping cassé contre un mur proche.
        let distance: Float = 0.70
        let tanY = tan(clampf(fovY, 0.1, 2.8) * 0.5)
        let tanX = tanY * max(aspect, 0.5)
        // Taille écran cohérente malgré le FOV iPad plus large,
        // compensation plafonnée pour ne pas gonfler l'outil, puis
        // réduction commune 0,70 : l'outil reste lisible sans envahir
        // le bas-droite de l'écran.
        var scale = clampf(tanY / tan(Float(1.25) * 0.5), 0.92, 1.18) * 0.70

        // Animation de GROUPE uniquement : orientation de repos commune
        // (pointe légèrement vers le centre et vers le bas), repos
        // vivant discret (respiration lente), puis geste/recul/
        // équipement/sway appliqués à tout l'outil d'un bloc.
        // L'équipement entre par le bas avec un léger roulis qui se
        // résorbe : on voit l'outil arriver, il ne poppe pas.
        let equipEase = equipPhase * equipPhase
        var groupPitch: Float = -0.10 - equipEase * 0.55
            + sin(elapsed * 1.7) * 0.008
        var groupYaw: Float = 0.16 + lookSway.x * 1.4
            + sin(elapsed * 0.9) * 0.008
        var groupRoll: Float = bobX * 1.6 + lookSway.x * 0.8
            + equipEase * 0.20 + sin(elapsed * 1.3) * 0.010
        var lift: Float = sin(elapsed * 1.7) * 0.006 - equipEase * 0.30
        var push: Float = 0
        switch currentKind {
        case .sledge:
            if swinging {
                // Armé (la tête monte et recule), frappe franche
                // vers le bas-avant, retour en place. La frappe
                // passe sous le repos : on sent le poids.
                if swingT < 0.35 {
                    let k = sin(swingT / 0.35 * Float.pi * 0.5)
                    groupPitch += k * 0.30
                    lift += k * 0.025
                    groupRoll += k * 0.10
                    push -= k * 0.03
                } else if swingT < 0.62 {
                    let k = (swingT - 0.35) / 0.27
                    let eased = k * k
                    groupPitch += 0.30 - eased * 0.85
                    lift += 0.025 * (1 - eased)
                    groupRoll += 0.10 - eased * 0.22
                    push += -0.03 + eased * 0.13
                } else {
                    let k = (swingT - 0.62) / 0.38
                    let eased = 1 - (1 - k) * (1 - k)
                    groupPitch += -0.55 * (1 - eased)
                    groupRoll += -0.12 * (1 - eased)
                    push += 0.10 * (1 - eased)
                }
            }
        case .torch:
            if actionHeld {
                // Pose tenue : avancée vers le point de coupe et
                // micro-vibration du jet, sans tremblement de caméra.
                push += 0.035
                groupPitch += 0.05 + sin(elapsed * 23) * 0.006
                groupRoll += sin(elapsed * 31) * 0.008
            }
        case .charge:
            if swinging {
                // Plongée de pose : l'outil part vers la surface,
                // s'y plaque, puis revient à vide.
                let k = sin(swingT * Float.pi)
                groupPitch -= k * 0.30
                lift -= k * 0.03
                push += k * 0.09
            }
        case .knife:
            if swinging {
                let k = sin(swingT * Float.pi)
                groupRoll -= k * 0.85
                groupYaw -= k * 0.45
                push += k * 0.10
                lift -= k * 0.04
            }
        case .pistol, .revolver, .autoPistol:
            groupPitch += recoilPhase
                * (currentKind == .revolver ? 0.20 : 0.10)
            lift += recoilPhase * 0.015
            if reloadTimer > 0 {
                groupPitch -= 0.45
                lift -= 0.05
            }
        case .rocket:
            groupPitch += recoilPhase * 0.11
            groupRoll += recoilPhase * 0.04
            lift += recoilPhase * 0.02
        case .matConcrete, .matWood, .matBrick, .matGlass:
            groupYaw += 0.22
            if swinging {
                // Pose vive : le cube avance, tourne légèrement
                // pour montrer sa face, petit pulse d'échelle.
                let k = sin(swingT * Float.pi)
                lift += k * 0.05
                push += k * 0.06
                groupYaw += k * 0.16
                scale *= 1 + k * 0.04
            }
        }
        let groupBasis = cameraBasis
            * rotationY(groupYaw)
            * rotationX(groupPitch)
            * rotationZ(groupRoll)

        let base = eye
            + fwd * (distance - recoilPhase * 0.035 + push)
            + right * (0.55 * distance * tanX + bobX - lookSway.x)
            + up * (-0.24 * distance * tanY + bobY + lookSway.y + lift)

        // Pièce locale -> monde, par la transform de groupe unique.
        func part(_ x: Float, _ y: Float, _ z: Float,
                   _ sx: Float, _ sy: Float, _ sz: Float,
                   _ color: SIMD4<Float>, emissive: Float = 0,
                   extraPitch: Float = 0, extraYaw: Float = 0,
                   extraRoll: Float = 0) -> BoxInstance {
            let localCenter = SIMD3<Float>(x, y, -z) * scale
            let center = base + groupBasis * localCenter
            let basis = groupBasis * rotationY(extraYaw)
                * rotationX(extraPitch) * rotationZ(extraRoll)
            return BoxInstance(center: center,
                               size: SIMD3(sx, sy, sz) * scale,
                               basis: basis,
                               color: color, emissive: emissive)
        }

        // Palette « Plan de casse » commune à tous les outils :
        // acier, encre, blanc papier, orange sécurité. Aucune autre
        // teinte (le cube matériau est désaturé vers l'acier, plus bas).
        let steel = SIMD4<Float>(0.541, 0.573, 0.600, 1)
        let steelLight = SIMD4<Float>(0.725, 0.761, 0.788, 1)
        let darkSteel = SIMD4<Float>(0.165, 0.184, 0.200, 1)
        let ink = SIMD4<Float>(0.043, 0.051, 0.055, 1)
        let paper = SIMD4<Float>(0.957, 0.957, 0.941, 1)
        let paperDim = SIMD4<Float>(0.780, 0.780, 0.753, 1)
        let grip = ink
        let accent = SIMD4<Float>(1, 0.353, 0, 1)

        switch currentKind {
        case .sledge:
            // Manche en escalier voxel du pommeau vers la tête :
            // grip encre à anneaux orange, fût acier sombre, coin
            // de serrage. Tête massive : corps acier, faces
            // d'impact claires en retrait, plaque de dessus, bande
            // orange et boulons sur la face caméra.
            // Manche droit : longues pièces alignées sur un seul
            // axe pommeau -> tête (pitch commun), anneaux de grip
            // perpendiculaires, silhouette droite sans crénelage.
            let handlePitch: Float = 0.633
            return [
                part(0, -0.20, -0.04, 0.10, 0.04, 0.10, accent,
                     extraPitch: handlePitch),
                part(0, -0.105, 0.085, 0.065, 0.07, 0.30, grip,
                     extraPitch: handlePitch),
                part(0, -0.142, 0.04, 0.075, 0.08, 0.025, accent,
                     extraPitch: handlePitch),
                part(0, -0.024, 0.20, 0.075, 0.08, 0.025, accent,
                     extraPitch: handlePitch),
                part(0, 0.049, 0.30, 0.055, 0.07, 0.24, darkSteel,
                     extraPitch: handlePitch),
                part(0, 0.097, 0.365, 0.085, 0.06, 0.06, accent,
                     extraPitch: handlePitch),
                part(0, 0.13, 0.41, 0.26, 0.18, 0.18, steel),
                part(-0.125, 0.13, 0.41, 0.03, 0.16, 0.16, darkSteel),
                part(0.125, 0.13, 0.41, 0.03, 0.16, 0.16, darkSteel),
                part(-0.14, 0.13, 0.41, 0.02, 0.14, 0.14, paperDim),
                part(0.14, 0.13, 0.41, 0.02, 0.14, 0.14, paperDim),
                part(0, 0.205, 0.41, 0.18, 0.03, 0.12, darkSteel),
                part(0, 0.13, 0.315, 0.07, 0.18, 0.01, accent),
                part(0, 0.175, 0.318, 0.24, 0.015, 0.006, ink),
                part(0, 0.085, 0.318, 0.24, 0.015, 0.006, ink),
                part(-0.09, 0.185, 0.312, 0.025, 0.025, 0.012, paper),
                part(0.09, 0.185, 0.312, 0.025, 0.025, 0.012, paper),
                part(-0.09, 0.075, 0.312, 0.025, 0.025, 0.012, paper),
                part(0.09, 0.075, 0.312, 0.025, 0.025, 0.012, paper)
            ]
        case .torch:
            // Bouteille acier à bandes, manomètre et étiquette sur
            // la face caméra, épaule en escalier, robinet en croix
            // orange, tuyau en cubes du robinet à la poignée,
            // gâchette, lance et buse en escalier. Flamme en trois
            // couches quand on coupe, veilleuse sinon.
            var parts = [
                part(-0.08, -0.07, 0.02, 0.13, 0.30, 0.13, steel),
                part(-0.08, -0.16, 0.02, 0.14, 0.035, 0.14, darkSteel),
                part(-0.08, -0.02, 0.02, 0.14, 0.04, 0.14, accent),
                part(-0.08, 0.045, 0.02, 0.14, 0.03, 0.14, darkSteel),
                part(-0.08, 0.105, 0.02, 0.10, 0.05, 0.10, steelLight),
                part(-0.08, 0.145, 0.02, 0.06, 0.04, 0.06, darkSteel),
                part(-0.08, 0.185, 0.02, 0.13, 0.025, 0.035, accent),
                part(-0.08, 0.185, 0.02, 0.035, 0.025, 0.13, accent),
                part(-0.08, 0.21, 0.02, 0.04, 0.02, 0.04, ink),
                part(-0.08, 0.02, -0.052, 0.07, 0.07, 0.012, paper),
                part(-0.08, 0.02, -0.06, 0.012, 0.05, 0.006, accent,
                     extraRoll: 0.6),
                part(-0.08, -0.10, -0.05, 0.09, 0.06, 0.01, paper),
                part(-0.08, -0.085, -0.057, 0.09, 0.015, 0.005, accent),
                part(-0.08, -0.115, -0.057, 0.06, 0.012, 0.005, ink),
                part(-0.02, 0.16, 0.04, 0.035, 0.035, 0.035, ink),
                part(0.02, 0.13, 0.04, 0.035, 0.035, 0.035, ink),
                part(0.05, 0.08, 0.08, 0.035, 0.035, 0.035, ink),
                part(0.075, -0.16, 0.02, 0.06, 0.10, 0.09, grip),
                part(0.07, -0.08, 0.09, 0.06, 0.10, 0.09, grip),
                part(0.065, 0.0, 0.15, 0.06, 0.10, 0.09, grip),
                part(0.075, -0.205, 0.0, 0.09, 0.03, 0.09, darkSteel),
                part(0.125, -0.02, 0.10, 0.05, 0.04, 0.04, darkSteel),
                part(0.04, -0.03, 0.11, 0.02, 0.07, 0.03, accent),
                part(0.05, 0.05, 0.16, 0.045, 0.045, 0.14, darkSteel),
                part(0.035, 0.075, 0.27, 0.04, 0.04, 0.12, steel),
                part(0.02, 0.09, 0.345, 0.065, 0.065, 0.05, darkSteel),
                part(0.015, 0.09, 0.385, 0.045, 0.045, 0.04, ink),
                part(0.015, 0.09, 0.41, 0.025, 0.025, 0.02, accent,
                     emissive: 1.2)
            ]
            if actionHeld {
                let flicker = 0.9 + 0.18 * sin(elapsed * 47)
                let tongue = sin(elapsed * 37) * 0.10
                parts.append(part(0.015, 0.09, 0.455, 0.09, 0.09,
                                  0.10 * flicker,
                                  SIMD4(1, 0.353, 0, 0.75), emissive: 1.8))
                parts.append(part(0.015, 0.09, 0.44, 0.055, 0.055,
                                  0.09 * flicker,
                                  SIMD4(0.957, 0.957, 0.941, 0.90),
                                  emissive: 2.2))
                parts.append(part(-0.02, 0.115, 0.44, 0.035, 0.035,
                                  0.08 * flicker,
                                  SIMD4(1, 0.353, 0, 0.60), emissive: 1.6,
                                  extraRoll: tongue))
                parts.append(part(0.05, 0.065, 0.44, 0.035, 0.035,
                                  0.08 * flicker,
                                  SIMD4(1, 0.353, 0, 0.60), emissive: 1.6,
                                  extraRoll: -tongue))
            } else {
                parts.append(part(0.015, 0.09, 0.435, 0.03, 0.03, 0.05,
                                  SIMD4(1, 0.353, 0, 0.9), emissive: 1.4))
            }
            return parts
        case .charge:
            // Trois pains sanglés, plaques latérales, écran
            // minuteur sur la face caméra (chiffres orange qui
            // clignotent), LED, bouton, poignée de transport,
            // antenne courte, fils vers les capuchons.
            let blink: Float = sin(elapsed * 6) > 0 ? 1.6 : 0.3
            return [
                part(0, -0.195, 0.10, 0.20, 0.05, 0.18, grip),
                part(0, -0.02, 0.14, 0.26, 0.30, 0.24, ink),
                part(-0.14, -0.02, 0.14, 0.02, 0.24, 0.20, steel),
                part(0.14, -0.02, 0.14, 0.02, 0.24, 0.20, steel),
                part(-0.045, -0.02, 0.015, 0.012, 0.28, 0.01, paperDim),
                part(0.045, -0.02, 0.015, 0.012, 0.28, 0.01, paperDim),
                part(0, -0.10, 0.14, 0.28, 0.045, 0.26, accent),
                part(0, -0.02, 0.14, 0.05, 0.32, 0.26, darkSteel),
                part(-0.085, 0.145, 0.14, 0.075, 0.03, 0.20, darkSteel),
                part(0, 0.145, 0.14, 0.075, 0.03, 0.20, darkSteel),
                part(0.085, 0.145, 0.14, 0.075, 0.03, 0.20, darkSteel),
                part(0, 0.06, 0.008, 0.17, 0.10, 0.016, ink),
                part(0, 0.06, 0.0, 0.15, 0.085, 0.01, paper),
                part(-0.045, 0.06, -0.008, 0.025, 0.05, 0.006,
                     accent, emissive: blink),
                part(0, 0.06, -0.008, 0.025, 0.05, 0.006,
                     accent, emissive: blink),
                part(0.045, 0.06, -0.008, 0.025, 0.05, 0.006,
                     accent, emissive: blink),
                part(-0.09, -0.02, 0.005, 0.03, 0.03, 0.02,
                     accent, emissive: blink),
                part(0.09, -0.02, 0.005, 0.035, 0.035, 0.02, paper),
                part(-0.09, 0.175, 0.14, 0.03, 0.04, 0.04, darkSteel),
                part(0.09, 0.175, 0.14, 0.03, 0.04, 0.04, darkSteel),
                part(0, 0.205, 0.14, 0.21, 0.03, 0.045, grip),
                part(0.11, 0.185, 0.05, 0.015, 0.05, 0.015, darkSteel),
                part(0.11, 0.20, 0.05, 0.035, 0.035, 0.035,
                     accent, emissive: blink),
                part(-0.06, 0.125, 0.06, 0.02, 0.02, 0.02, accent),
                part(0.06, 0.125, 0.06, 0.02, 0.02, 0.02, accent),
                part(0, -0.02, 0.275, 0.20, 0.22, 0.03, darkSteel)
            ]
        case .rocket:
            // Tube octogonal voxel (âme + dalles haut/bas/côtés) :
            // bouche renforcée, ogive orange en escalier visible
            // dans la bouche, anneaux, évent arrière, viseur à
            // lentille orange, rail latéral à chevrons côté
            // caméra, boîtier batterie, deux poignées, gâchette.
            return [
                part(0, 0.05, 0.20, 0.18, 0.18, 0.56, steel),
                part(0, 0.145, 0.20, 0.12, 0.03, 0.52, steelLight),
                part(0, -0.045, 0.20, 0.12, 0.03, 0.52, darkSteel),
                part(-0.095, 0.05, 0.20, 0.03, 0.12, 0.52, steel),
                part(0.095, 0.05, 0.20, 0.03, 0.12, 0.52, steel),
                part(0, 0.05, 0.44, 0.24, 0.24, 0.08, darkSteel),
                part(0, 0.05, 0.485, 0.16, 0.16, 0.03, ink),
                part(0, 0.05, 0.44, 0.13, 0.13, 0.06, accent,
                     emissive: 0.2),
                part(0, 0.05, 0.48, 0.07, 0.07, 0.04, accent,
                     emissive: 0.35),
                part(0, 0.05, -0.07, 0.20, 0.20, 0.06, darkSteel),
                part(0, 0.05, -0.09, 0.13, 0.13, 0.02, ink),
                part(0, 0.05, 0.12, 0.21, 0.21, 0.05, accent),
                part(0, 0.05, 0.28, 0.205, 0.205, 0.03, paper),
                part(0, 0.05, 0.02, 0.21, 0.21, 0.04, darkSteel),
                part(-0.07, 0.185, 0.24, 0.035, 0.05, 0.035, darkSteel),
                part(-0.07, 0.205, 0.28, 0.05, 0.03, 0.14, ink),
                part(-0.07, 0.205, 0.205, 0.03, 0.02, 0.01, accent,
                     emissive: 0.9),
                part(-0.14, 0.02, 0.20, 0.02, 0.06, 0.34, darkSteel),
                part(-0.147, 0.02, 0.12, 0.006, 0.035, 0.05, paper),
                part(-0.147, 0.02, 0.20, 0.006, 0.035, 0.05, accent),
                part(-0.147, 0.02, 0.28, 0.006, 0.035, 0.05, paper),
                part(0.14, 0.02, 0.12, 0.02, 0.10, 0.18, darkSteel),
                part(0.147, 0.02, 0.12, 0.006, 0.03, 0.03, accent,
                     emissive: 0.6),
                part(0, -0.13, 0.30, 0.06, 0.14, 0.07, grip),
                part(0, -0.21, 0.30, 0.09, 0.02, 0.09, ink),
                part(0, -0.12, 0.04, 0.06, 0.13, 0.06, grip),
                part(0, -0.06, 0.09, 0.02, 0.05, 0.02, accent),
                part(0, -0.085, 0.07, 0.015, 0.015, 0.07, darkSteel)
            ]
        case .knife:
            return [
                part(0, -0.16, 0.02, 0.07, 0.16, 0.09, grip,
                     extraPitch: 0.35),
                part(0, -0.055, 0.075, 0.11, 0.025, 0.11, accent),
                part(0, 0.02, 0.16, 0.018, 0.09, 0.24, steelLight,
                     extraPitch: 0.18),
                part(0, 0.075, 0.30, 0.016, 0.055, 0.14, paper,
                     extraPitch: 0.32),
                part(0, 0.115, 0.39, 0.014, 0.025, 0.08, paper,
                     extraPitch: 0.55),
                part(0, -0.22, -0.015, 0.09, 0.035, 0.09, darkSteel)
            ]
        case .pistol, .revolver, .autoPistol:
            let longBarrel: Float = currentKind == .revolver ? 0.34 : 0.27
            var parts = [
                part(0, 0.02, 0.16, 0.075, 0.10, longBarrel, steel),
                part(0, 0.085, 0.16, 0.045, 0.035, longBarrel, darkSteel),
                part(0, 0.02, 0.16 + longBarrel / 2, 0.085, 0.11, 0.035,
                     ink),
                part(0, 0.115, 0.16 + longBarrel / 2 - 0.02,
                     0.02, 0.035, 0.02, accent),
                part(0, -0.10, 0.03, 0.07, 0.20, 0.10, grip,
                     extraPitch: 0.22),
                part(0, -0.205, 0.005, 0.09, 0.035, 0.12, darkSteel),
                part(0, -0.045, 0.10, 0.018, 0.07, 0.018, accent),
                part(0, -0.02, 0.015, 0.08, 0.06, 0.08, darkSteel)
            ]
            if currentKind == .revolver {
                parts.append(part(0, -0.01, 0.13, 0.11, 0.11, 0.11,
                                  darkSteel))
                parts.append(part(0, -0.01, 0.13, 0.12, 0.05, 0.12,
                                  accent))
            }
            if currentKind == .autoPistol {
                parts.append(part(0, 0.10, 0.14, 0.05, 0.05, 0.24,
                                  darkSteel))
                parts.append(part(0, -0.16, 0.10, 0.06, 0.14, 0.07,
                                  grip, extraPitch: 0.15))
            }
            if recoilPhase > 0.25 {
                parts.append(part(0, 0.03, 0.16 + longBarrel / 2 + 0.07,
                                  0.10, 0.10, 0.10,
                                  SIMD4(1, 0.62, 0.15, 0.9),
                                  emissive: 1.8))
            }
            return parts
        case .matConcrete, .matWood, .matBrick, .matGlass:
            // Cube matériau tenu en main : âme teintée, cadre
            // d'arêtes encre comme un cube de plan, motif propre
            // au matériau sur la face caméra, paume et manchette
            // orange dessous. Même enveloppe que les outils.
            let material = currentKind.material ?? Mat.concrete
            // Couleur matière désaturée vers l'acier du plan :
            // la teinte reste reconnaissable, la DA tient.
            let raw = Mat.color(material)
            var c = raw
            c.x = raw.x * 0.55 + steel.x * 0.45
            c.y = raw.y * 0.55 + steel.y * 0.45
            c.z = raw.z * 0.55 + steel.z * 0.45
            if currentKind == .matGlass { c.w = 0.55 }
            var light = c
            light.x = min(1, c.x * 1.18 + 0.06)
            light.y = min(1, c.y * 1.18 + 0.06)
            light.z = min(1, c.z * 1.18 + 0.06)
            var parts = [
                part(0, 0.07, 0.18, 0.29, 0.29, 0.29, c, emissive: 0.05),
                part(0, 0.212, 0.18, 0.24, 0.016, 0.24, light,
                     emissive: 0.08),
                part(-0.1375, 0.07, 0.045, 0.025, 0.30, 0.025, ink),
                part(0.1375, 0.07, 0.045, 0.025, 0.30, 0.025, ink),
                part(-0.1375, 0.07, 0.315, 0.025, 0.30, 0.025, ink),
                part(0.1375, 0.07, 0.315, 0.025, 0.30, 0.025, ink),
                part(0, 0.205, 0.045, 0.30, 0.025, 0.025, ink),
                part(0, -0.065, 0.045, 0.30, 0.025, 0.025, ink),
                part(-0.1375, 0.205, 0.18, 0.025, 0.025, 0.29, ink),
                part(0.1375, 0.205, 0.18, 0.025, 0.025, 0.29, ink),
                part(0, -0.13, 0.14, 0.20, 0.05, 0.20, grip),
                part(-0.07, -0.115, 0.26, 0.045, 0.04, 0.06, grip),
                part(0, -0.115, 0.26, 0.045, 0.04, 0.06, grip),
                part(0.07, -0.115, 0.26, 0.045, 0.04, 0.06, grip),
                part(0, -0.19, 0.02, 0.13, 0.06, 0.16, ink),
                part(0, -0.185, -0.04, 0.15, 0.07, 0.04, accent)
            ]
            // Motif de la face caméra (z arrière du cube : 0,035).
            switch currentKind {
            case .matConcrete:
                parts.append(part(-0.07, 0.14, 0.03, 0.03, 0.03, 0.01, paper))
                parts.append(part(0.06, 0.10, 0.03, 0.025, 0.025, 0.01, ink))
                parts.append(part(-0.04, 0.0, 0.03, 0.025, 0.025, 0.01, ink))
                parts.append(part(0.08, -0.01, 0.03, 0.03, 0.03, 0.01, paper))
                parts.append(part(0, 0.07, 0.028, 0.05, 0.012, 0.012, accent))
                parts.append(part(0, 0.07, 0.028, 0.012, 0.05, 0.012, accent))
            case .matWood:
                parts.append(part(0, 0.155, 0.03, 0.26, 0.02, 0.01, darkSteel))
                parts.append(part(0, 0.07, 0.03, 0.26, 0.02, 0.01, accent))
                parts.append(part(0, -0.015, 0.03, 0.26, 0.02, 0.01, darkSteel))
                parts.append(part(0.05, 0.11, 0.028, 0.04, 0.04, 0.012, ink))
            case .matBrick:
                parts.append(part(0, 0.12, 0.03, 0.26, 0.018, 0.01, paper))
                parts.append(part(0, 0.02, 0.03, 0.26, 0.018, 0.01, paper))
                parts.append(part(0, 0.17, 0.03, 0.018, 0.09, 0.01, paper))
                parts.append(part(-0.07, 0.07, 0.03, 0.018, 0.09, 0.01, paper))
                parts.append(part(0.07, 0.07, 0.03, 0.018, 0.09, 0.01, paper))
                parts.append(part(0, -0.03, 0.03, 0.018, 0.09, 0.01, paper))
            default: // verre : reflets diagonaux + cadre intérieur
                parts.append(part(-0.03, 0.07, 0.03, 0.035, 0.24, 0.01,
                                  paper, emissive: 0.25, extraRoll: 0.5))
                parts.append(part(0.07, 0.07, 0.03, 0.02, 0.18, 0.01,
                                  paper, emissive: 0.2, extraRoll: 0.5))
                parts.append(part(0, 0.07, 0.032, 0.20, 0.012, 0.008, accent))
            }
            return parts
        }
    }

    // MARK: - Véhicules conduisibles

    private func exitVehicleState() {
        drivingIndex = nil
        gasHeld = false; brakeHeld = false; handbrakeHeld = false
        camYawOffset = 0; camPitchOffset = 0
        driveCamFovBoost = 0
        refreshVehicleHUDVisibility()
        refreshActionButtonLabel()
    }

    private func refreshVehicleHUDVisibility() {
        guard vehiclePromptButton != nil else { return }
        let playing = screen == .playing
        handbrakeButton.isHidden = !(playing && drivingIndex != nil)
        vehicleHUDLabel.isHidden = !(playing && drivingIndex != nil)
        if !playing { vehiclePromptButton.isHidden = true }
        hotbarStack.isHidden = screen == .editor || drivingIndex != nil
            || !(screen == .playing || screen == .paused)
        refreshActionButtonLabel()
    }

    private func nearestVehicle() -> Int? {
        var best: Int? = nil
        var bestDist: Float = 3.6
        for (i, v) in world.vehicles.enumerated() where v.drivable {
            let d = simd_length(v.pos + SIMD3(0, 0.8, 0)
                                - (playerPos + SIMD3(0, 0.8, 0)))
                - v.lengthM / 2
            if d < bestDist {
                bestDist = d
                best = i
            }
        }
        return best
    }

    private func refreshVehiclePrompt() {
        guard vehiclePromptButton != nil, screen == .playing else {
            return
        }
        if let index = drivingIndex,
           world.vehicles.indices.contains(index) {
            let v = world.vehicles[index]
            vehiclePromptButton.isHidden = false
            vehiclePromptButton.setTitle(
                planText(v.isBoat ? "Débarquer" : "Sortir du véhicule"),
                for: .normal)
            let kmh = Int(abs(v.speed) * 3.6)
            let state = v.exploded ? "Détruit"
                : (v.burningTimer >= 0 ? "En feu !"
                   : "État \(Int(v.health)) %")
            vehicleHUDLabel.text = planText(
                "  \(v.name) · \(kmh) km/h · \(state)  ")
            vehicleHUDLabel.isHidden = false
            handbrakeButton.isHidden = false
        } else if let index = nearestVehicle() {
            let v = world.vehicles[index]
            vehiclePromptButton.isHidden = false
            vehiclePromptButton.setTitle(
                planText(v.usable
                    ? (v.isBoat ? "Naviguer — \(v.name)"
                                : "Conduire — \(v.name)")
                    : "\(v.name) inutilisable"),
                for: .normal)
            vehicleHUDLabel.isHidden = true
            handbrakeButton.isHidden = true
        } else {
            vehiclePromptButton.isHidden = true
            vehicleHUDLabel.isHidden = true
            handbrakeButton.isHidden = true
        }
    }

    @objc private func vehiclePromptTapped() {
        guard screen == .playing else { return }
        if drivingIndex != nil {
            exitVehicle()
        } else if let index = nearestVehicle() {
            enterVehicle(index: index)
        }
    }

    private func enterVehicle(index: Int) {
        guard world.vehicles.indices.contains(index) else { return }
        let v = world.vehicles[index]
        guard v.usable else {
            toast("\(v.name) est inutilisable")
            sound.play("empty", volume: 0.7)
            return
        }
        drivingIndex = index
        if isCampaign && campaign.state.hasUpgrade("engine")
            && !v.name.hasPrefix("Police")
            && !v.name.hasPrefix("Fourgon") {
            world.vehicles[index].accel = max(v.accel, v.accel * 1.25)
            world.vehicles[index].maxSpeed = max(v.maxSpeed, v.maxSpeed * 1.12)
        }
        // Changer de véhicule brouille la piste seulement si
        // personne ne t'a vu depuis 4 s.
        if isCampaign && alertLevel > 0
            && policeLastContactAge > 4 {
            alertHeat = max(0, alertHeat - 0.8)
            policeLastKnownPos = nil
        }
        gasHeld = false; brakeHeld = false; handbrakeHeld = false
        actionHeld = false
        camYawOffset = 0; camPitchOffset = 0
        driveCamFovBoost = 0
        yaw = v.yaw
        playerPos = v.pos + SIMD3(0, 0.55, 0)
        playerVel = SIMD3(0, 0, 0)
        sound.play("door", volume: 0.8)
        sound.play("engine", volume: 0.55)
        toast(v.isBoat
            ? "Première personne · barre au joystick · Gaz / marche arrière"
            : "Première personne · joystick direction · Gaz / Frein")
        refreshVehicleHUDVisibility()
        refreshVehiclePrompt()
    }

    private func exitVehicle() {
        guard let index = drivingIndex,
              world.vehicles.indices.contains(index) else {
            exitVehicleState()
            return
        }
        let v = world.vehicles[index]
        if abs(v.speed) > 4 {
            toast("Ralentis avant de sortir")
            return
        }
        // Sortie côté gauche puis droit, premier emplacement libre.
        let ext = v.solidExtents()
        var placed = false
        for side in [-1.0, 1.0] as [Float] {
            for back in [0.0, -1.2, 1.2] as [Float] {
                let candidate = v.pos
                    + v.right * (side * (ext.maxX + 0.75))
                    + v.forward * back
                let feet = SIMD3(candidate.x,
                                 max(v.pos.y, candidate.y),
                                 candidate.z)
                if !collides(at: feet) {
                    playerPos = feet
                    placed = true
                    break
                }
            }
            if placed { break }
        }
        if !placed {
            playerPos = v.pos - v.forward * (ext.maxZ + 1.0)
                + SIMD3(0, 0.2, 0)
        }
        yaw = v.yaw
        pitch = 0
        playerVel = SIMD3(0, 0, 0)
        sound.play("door", volume: 0.75)
        exitVehicleState()
        refreshVehiclePrompt()
    }

    /// Différence d'angle ramenée dans [-π, π].
    private func angleDelta(_ from: Float, _ to: Float) -> Float {
        var d = to - from
        while d > Float.pi { d -= 2 * Float.pi }
        while d < -Float.pi { d += 2 * Float.pi }
        return d
    }

    /// Caméra conduite première personne : l'œil est calculé
    /// au rendu depuis l'habitacle. Ici, retour progressif du
    /// regard libre vers l'avant (doigt levé seulement) et FOV
    /// de vitesse plafonné. Aucune distance, aucun orbite.
    private func updateDriveCamera(dt: Float) {
        guard let index = drivingIndex,
              world.vehicles.indices.contains(index) else { return }
        let v = world.vehicles[index]
        if lookTouch == nil {
            let decay = max(0, 1 - dt * 1.4)
            camYawOffset *= decay
            camPitchOffset *= decay
            if abs(camYawOffset) < 0.002 { camYawOffset = 0 }
            if abs(camPitchOffset) < 0.002 { camPitchOffset = 0 }
        }
        let desiredBoost = clampf(abs(v.speed) / 27, 0, 1) * 0.05
        driveCamFovBoost += (desiredBoost - driveCamFovBoost)
            * min(1, dt * 3)
    }
    private func updateDriving(dt: Float) {
        guard let index = drivingIndex,
              world.vehicles.indices.contains(index) else {
            exitVehicleState()
            return
        }
        // Joystick horizontal = direction ; vertical aussi accepté
        // en appoint gaz/frein si les boutons ne sont pas tenus.
        var throttle: Float = 0
        if gasHeld { throttle = 1 }
        if brakeHeld { throttle = -1 }
        if throttle == 0 {
            let jy = Float(-joystickVector.y)
            if abs(jy) > 0.35 { throttle = clampf(jy, -1, 1) }
        }
        let steer = clampf(Float(joystickVector.x) * 1.25, -1, 1)
        let events = world.updateDrivenVehicle(
            index: index, dt: dt,
            input: VehicleInput(throttle: throttle, steer: steer,
                                handbrake: handbrakeHeld))
        let v = world.vehicles[index]
        playerPos = v.pos + SIMD3(0, 0.55, 0)
        playerVel = v.forward * v.speed
        yaw = v.yaw
        updateDriveCamera(dt: dt)
        // Moteur procédural rejoué, volume selon régime.
        engineSoundTimer -= dt
        if engineSoundTimer <= 0 {
            engineSoundTimer = 0.26
            let load = clampf(abs(throttle) * 0.6
                              + abs(v.speed) / max(1, v.maxSpeed) * 0.5,
                              0, 1)
            sound.play("engine", volume: 0.18 + load * 0.5)
        }
        // Sillage + écume de proue du bateau, bornés.
        if v.isBoat && abs(v.speed) > 2.2 {
            splashTimer -= dt
            if splashTimer <= 0 {
                splashTimer = 0.09
                let stern = v.pos - v.forward * (v.lengthM / 2)
                    + SIMD3(0, 0.45, 0)
                spawnSplash(at: stern,
                            count: min(10, 3 + Int(abs(v.speed))),
                            speed: clampf(abs(v.speed) / 7, 0.5, 1.7))
                if abs(v.speed) > 7 {
                    sound.play("splash", volume: 0.22)
                }
            }
        }
        for event in events {
            handleVehicleEvent(event)
        }
        if v.burningTimer >= 0 {
            shake = min(0.5, shake + dt * 0.4)
        }
        if !v.usable && v.exploded {
            toast("Véhicule détruit — sors vite !")
        }
    }

    private func handleVehicleEvent(_ event: VehicleEvent) {
        addRubbleChunks(event.chunks)
        if event.impactSpeed > 2.2 {
            sound.play("crash",
                       volume: clampf(event.impactSpeed / 13, 0.25, 1))
            impactHaptic.impactOccurred(
                intensity: CGFloat(clampf(event.impactSpeed / 14,
                                          0.3, 1)))
            shake = min(0.85, shake
                        + clampf(event.impactSpeed / 26, 0.05, 0.5))
            spawnImpactBurst(at: event.pos,
                             normal: SIMD3(0, 1, 0),
                             material: event.material,
                             count: min(34, 8 + event.destroyedWorld / 18),
                             speed: clampf(event.impactSpeed / 7, 0.5, 2))
            if event.impactSpeed > 9 {
                damage((event.impactSpeed - 9) * 2.2,
                       reason: "Crash trop violent")
            }
            if isMission && (event.destroyedWorld > 15
                             || event.impactSpeed > 7) {
                triggerAlarm(reason: "Crash entendu !")
            }
            if event.destroyedWorld > 30 {
                scheduleCollapse()
            }
        }
    }

    /// Feu des véhicules : flammes/fumée aux particules existantes,
    /// explosion au bout du compte à rebours.
    private func updateBurningVehicles(dt: Float) {
        for i in world.vehicles.indices
        where world.vehicles[i].burningTimer >= 0
            && !world.vehicles[i].exploded {
            let v = world.vehicles[i]
            world.vehicles[i].smokeTimer -= dt
            if world.vehicles[i].smokeTimer <= 0 {
                world.vehicles[i].smokeTimer = 0.06
                let base = v.pos + v.forward * (v.lengthM * 0.28)
                    + SIMD3(0, v.heightM * 0.75, 0)
                particles.append(Particle(
                    pos: base + SIMD3(Float.random(in: -0.3...0.3), 0,
                                      Float.random(in: -0.3...0.3)),
                    vel: SIMD3(0, Float.random(in: 1.2...2.2), 0),
                    life: 0.55, maxLife: 0.55, size: 0.30,
                    color: SIMD4(1, 0.5, 0.1, 0.9), gravity: -3))
                if smokeAliveCount < 1200 {
                    particles.append(Particle(
                        pos: base + SIMD3(0, 0.35, 0),
                        vel: SIMD3(0, 1.5, 0),
                        life: 2.4, maxLife: 2.4, size: 0.34,
                        color: SIMD4(0.16, 0.16, 0.17, 0.32),
                        gravity: -0.55, drag: 0.55, growth: 0.3,
                        isSmoke: true))
                }
            }
        }
        for index in world.updateBurningVehicles(dt: dt) {
            let v = world.vehicles[index]
            explode(at: v.pos + SIMD3(0, 0.8, 0),
                    radiusVoxels: 17, power: 7)
            if drivingIndex == index {
                damage(34, reason: "Le véhicule a explosé")
            }
        }
        trimParticles()
    }

    private func vehicleDevLine() -> String {
        if let index = drivingIndex,
           world.vehicles.indices.contains(index) {
            let v = world.vehicles[index]
            return String(format: "\n véhicule %@ %.1f m/s état %.0f %%"
                          + " moteur %.0f %% roues %.0f %%",
                          v.name, v.speed, v.health,
                          v.engineDamage * 100, v.wheelDamage * 100)
        }
        return "\n véhicules \(world.vehicles.count) "
            + "conduisibles \(world.vehicles.filter { $0.usable }.count)"
    }

    // MARK: - Créateur de map : liste des maps

    private var mapListEntries: [MapListEntry] = []

    private func buildMapList() {
        mapListView = makeOverlay()
        let stack = centeredPanel(in: mapListView, width: 820,
                                  ref: "Réf. 05 — Créateur")
        stack.spacing = 7
        stack.addArrangedSubview(makeLabel("Créateur de map", size: 24,
                                           weight: .black,
                                           color: PlanPalette.paper,
                                           align: .left))
        mapCountLabel = makeLabel("", size: 11, weight: .bold,
                                  color: PlanPalette.orange, align: .left)
        stack.addArrangedSubview(mapCountLabel)
        let createRow = UIStackView()
        createRow.axis = .horizontal
        createRow.spacing = 8
        createRow.distribution = .fillEqually
        let empty = makeButton("+ Terrain vide 36 x 32 m", size: 14,
                               primary: true, align: .left)
        empty.addTarget(self, action: #selector(createEmptyMapTapped),
                        for: .touchUpInside)
        let domain = makeButton("+ Copie Villa Côtière", size: 14, align: .left, minHeight: 38)
        domain.addTarget(self, action: #selector(createDomainMapTapped),
                         for: .touchUpInside)
        createRow.addArrangedSubview(empty)
        createRow.addArrangedSubview(domain)
        stack.addArrangedSubview(createRow)

        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.heightAnchor.constraint(
            equalToConstant: 148 * uiScale).isActive = true
        mapListStack = UIStackView()
        mapListStack.axis = .vertical
        mapListStack.spacing = 7
        mapListStack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(mapListStack)
        NSLayoutConstraint.activate([
            mapListStack.leadingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.leadingAnchor),
            mapListStack.trailingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.trailingAnchor),
            mapListStack.topAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.topAnchor),
            mapListStack.bottomAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.bottomAnchor),
            mapListStack.widthAnchor.constraint(
                equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
        stack.addArrangedSubview(scroll)
        let back = makeButton("← Retour", size: 15, align: .left)
        back.addTarget(self, action: #selector(backToMenu),
                       for: .touchUpInside)
        stack.addArrangedSubview(back)
    }

    private func refreshMapList() {
        mapListEntries = MapStore.list()
        mapCountLabel.text = planText(
            "\(mapListEntries.count) / \(MapStore.maxMaps) maps"
            + "  |  terrain vide ou copie Villa Côtière, puis tester")
        for sub in mapListStack.arrangedSubviews {
            mapListStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        if mapListEntries.isEmpty {
            mapListStack.addArrangedSubview(makeLabel(
                "Aucune map pour l'instant.\n"
                + "Crée un terrain vide pour construire de zéro, "
                + "ou copie la Villa Côtière pour la remanier.",
                size: 12, weight: .medium,
                color: PlanPalette.paper.withAlphaComponent(0.85),
                align: .left))
            return
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        for (i, entry) in mapListEntries.enumerated() {
            let meta = entry.meta
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 6
            row.alignment = .fill
            let source = meta.source == "vide"
                ? "Terrain \(Int(meta.bounds.widthMeters)) x "
                    + "\(Int(meta.bounds.depthMeters)) m"
                : "Copie Villa Côtière"
            let date = formatter.string(
                from: Date(timeIntervalSince1970: meta.modifiedAt))
            let kb = max(1, entry.fileSize / 1024)
            let info = makeLabel(
                "\(meta.name)\n\(source)  |  \(meta.loot.count) butin(s), "
                + "\(meta.cameras.count) caméra(s), \(meta.panels.count) "
                + "panneau(x)  |  \(date)  |  \(kb) Ko",
                size: 11, weight: .semibold, align: .left)
            row.addArrangedSubview(info)
            let actions: [(String, Selector, Bool)] = [
                ("Ouvrir", #selector(openMapTapped(_:)), true),
                ("Renommer", #selector(renameMapTapped(_:)), false),
                ("Dupliquer", #selector(duplicateMapTapped(_:)), false),
                ("Supprimer", #selector(deleteMapTapped(_:)), false),
            ]
            for (title, selector, primary) in actions {
                let b = makeButton(title, size: 11, primary: primary,
                                   marker: false)
                b.tag = i
                b.widthAnchor.constraint(
                    equalToConstant: 92 * uiScale).isActive = true
                b.addTarget(self, action: selector, for: .touchUpInside)
                row.addArrangedSubview(b)
            }
            mapListStack.addArrangedSubview(row)
        }
    }

    private func uniqueMapName(base: String) -> String {
        let names = Set(MapStore.list().map { $0.meta.name })
        if !names.contains(base) { return base }
        var n = 2
        while names.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    @objc private func createEmptyMapTapped() {
        createMap(source: "vide")
    }

    @objc private func createDomainMapTapped() {
        createMap(source: "domaine")
    }

    private func createMap(source: String) {
        if devBlankMapActive && source != "vide" {
            toast("Map dev vide : copie du domaine bloquée, "
                  + "restaure la map sauvegardée d'abord")
            return
        }
        guard MapStore.list().count < MapStore.maxMaps else {
            toast("Maximum \(MapStore.maxMaps) maps — supprimes-en une")
            return
        }
        sound.play("click", volume: 0.7)
        let now = Date().timeIntervalSince1970
        var meta = CustomMapMeta(
            id: UUID().uuidString,
            name: uniqueMapName(base: "Ma map"),
            createdAt: now, modifiedAt: now, source: source,
            bounds: source == "vide" ? .emptyPlot : .full,
            spawn: Vec3Data(SIMD3(0, World.groundMeters, 0)), spawnYaw: 0,
            escape: Vec3Data(SIMD3(0, World.groundMeters, 0)),
            requiredLoot: source == "vide" ? 1 : 3,
            timeLimit: 90, daylight: 1,
            loot: [], cameras: [], panels: [])
        if source == "vide" {
            world.buildEmptyPlot(bounds: meta.bounds)
            // Un butin de départ au centre : la map est testable tout
            // de suite, le joueur construit autour.
            let center = meta.bounds.centerMeters
            world.loot = [LootItem(pos: center + SIMD3(0, 0.45, 0),
                                   name: "Butin 1", value: 1000)]
        } else {
            world.buildVilla(variant: 0)
        }
        meta.spawn = Vec3Data(world.spawn)
        meta.escape = Vec3Data(world.escapeCenter)
        currentMapMeta = meta
        syncMetaFromWorld(touchModified: false)
        editorDirty = true
        saveCurrentMap(showToast: false)
        enterEditor()
        toast(source == "vide"
              ? "Terrain vide — construis, puis MENU pour tester"
              : "Copie Villa Côtière — remanie, puis MENU pour tester")
    }

    @objc private func openMapTapped(_ sender: UIButton) {
        guard mapListEntries.indices.contains(sender.tag) else { return }
        let entry = mapListEntries[sender.tag]
        guard let data = try? Data(contentsOf: entry.url),
              decodeMapData(data) else {
            toast("Map illisible")
            return
        }
        sound.play("click", volume: 0.7)
        enterEditor()
    }

    @objc private func renameMapTapped(_ sender: UIButton) {
        guard mapListEntries.indices.contains(sender.tag) else { return }
        let entry = mapListEntries[sender.tag]
        let alert = UIAlertController(title: "Renommer la map",
                                      message: nil,
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.text = entry.meta.name
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Renommer", style: .default) {
            [weak self] _ in
            guard let self = self,
                  let name = alert.textFields?.first?.text?
                    .trimmingCharacters(in: .whitespaces),
                  !name.isEmpty,
                  let loaded = MapStore.load(url: entry.url) else { return }
            var meta = loaded.meta
            meta.name = String(name.prefix(40))
            meta.modifiedAt = Date().timeIntervalSince1970
            if MapStore.save(meta: meta, gridData: loaded.gridData) {
                self.refreshMapList()
            } else {
                self.toast("Échec du renommage")
            }
        })
        present(alert, animated: true)
    }

    @objc private func duplicateMapTapped(_ sender: UIButton) {
        guard mapListEntries.indices.contains(sender.tag) else { return }
        guard MapStore.list().count < MapStore.maxMaps else {
            toast("Maximum \(MapStore.maxMaps) maps — supprimes-en une")
            return
        }
        let entry = mapListEntries[sender.tag]
        guard let loaded = MapStore.load(url: entry.url) else {
            toast("Map illisible")
            return
        }
        var meta = loaded.meta
        meta.id = UUID().uuidString
        meta.name = uniqueMapName(base: "\(meta.name) copie")
        let now = Date().timeIntervalSince1970
        meta.createdAt = now
        meta.modifiedAt = now
        if MapStore.save(meta: meta, gridData: loaded.gridData) {
            sound.play("success", volume: 0.6)
            refreshMapList()
        } else {
            toast("Échec de la duplication")
        }
    }

    @objc private func deleteMapTapped(_ sender: UIButton) {
        guard mapListEntries.indices.contains(sender.tag) else { return }
        let entry = mapListEntries[sender.tag]
        let alert = UIAlertController(
            title: "Supprimer « \(entry.meta.name) » ?",
            message: "La map et ses objets seront perdus définitivement.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Supprimer",
                                      style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            if MapStore.delete(url: entry.url) {
                if self.currentMapMeta?.id == entry.meta.id {
                    self.currentMapMeta = nil
                }
                self.refreshMapList()
            } else {
                self.toast("Échec de la suppression")
            }
        })
        present(alert, animated: true)
    }

    // MARK: - Créateur de map : données

    /// Recopie l'état vivant du monde (objets, spawn, fuite) dans les
    /// métadonnées courantes, avant validation/sauvegarde.
    private func syncMetaFromWorld(touchModified: Bool) {
        guard var meta = currentMapMeta else { return }
        meta.spawn = Vec3Data(world.spawn)
        meta.escape = Vec3Data(world.escapeCenter)
        meta.loot = world.loot.map {
            LootData(pos: Vec3Data($0.pos), name: $0.name,
                     value: $0.value, kind: $0.modelKind.rawValue,
                     yaw: $0.yaw)
        }
        meta.cameras = world.cameras.map {
            CameraData(pos: Vec3Data($0.pos), baseYaw: $0.baseYaw,
                       phase: $0.phase)
        }
        meta.panels = world.alarmPanels.map {
            PanelData(pos: Vec3Data($0.pos), yaw: $0.yaw)
        }
        // Portes placées uniquement : celles du domaine copié sont
        // reconstruites depuis la grille, pas persistées.
        meta.doors = world.doors.filter { $0.isCustom }
            .map { DoorData(door: $0) }
        if touchModified {
            meta.modifiedAt = Date().timeIntervalSince1970
        }
        currentMapMeta = meta
    }

    private func applyMetaToWorld(_ meta: CustomMapMeta) {
        world.loot = meta.loot.map {
            LootItem(pos: $0.pos.simd, name: $0.name, value: $0.value,
                     kind: $0.kind.flatMap(LootModelKind.init(rawValue:)),
                     yaw: $0.yaw ?? 0)
        }
        world.cameras = meta.cameras.map {
            CameraUnit(pos: $0.pos.simd, baseYaw: $0.baseYaw,
                       phase: $0.phase)
        }
        world.alarmPanels = meta.panels.map {
            AlarmPanel(pos: $0.pos.simd, yaw: $0.yaw)
        }
        // Portes : domaine copié = portes du domaine reconstruites
        // depuis la grille + portes placées ; terrain vide = portes
        // placées seulement (aucune porte fantôme du domaine).
        let customDoors = (meta.doors ?? []).compactMap { $0.door }
        world.reconstructDoorsFromGrid(
            includeEstate: meta.source != "vide", custom: customDoors)
        world.setSpawn(meta.spawn.simd)
        world.setEscapeCenter(meta.escape.simd)
    }

    @discardableResult
    private func decodeMapData(_ data: Data) -> Bool {
        guard let decoded = MapStore.decode(data) else { return false }
        guard world.decodeSave(decoded.gridData) else { return false }
        var meta = decoded.meta
        if world.loadedLegacySave {
            let o = world.legacyOffsetVoxels
            let om = SIMD3<Float>(Float(o.0), Float(o.1), Float(o.2))
                * World.voxelSize
            meta.bounds = MapBounds(minX: meta.bounds.minX + o.0,
                                    minZ: meta.bounds.minZ + o.2,
                                    maxX: meta.bounds.maxX + o.0,
                                    maxZ: meta.bounds.maxZ + o.2)
            meta.spawn = Vec3Data(meta.spawn.simd + om)
            meta.escape = Vec3Data(meta.escape.simd + om)
            meta.loot = meta.loot.map {
                LootData(pos: Vec3Data($0.pos.simd + om),
                         name: $0.name, value: $0.value,
                         kind: $0.kind, yaw: $0.yaw)
            }
            meta.cameras = meta.cameras.map {
                CameraData(pos: Vec3Data($0.pos.simd + om),
                           baseYaw: $0.baseYaw, phase: $0.phase)
            }
            meta.panels = meta.panels.map {
                PanelData(pos: Vec3Data($0.pos.simd + om), yaw: $0.yaw)
            }
            meta.doors = (meta.doors ?? []).map { door in
                var door = door
                if door.axis == DoorAxis.x.rawValue {
                    door.span0 += o.0; door.span1 += o.0
                    door.wall0 += o.2; door.wall1 += o.2
                } else {
                    door.span0 += o.2; door.span1 += o.2
                    door.wall0 += o.0; door.wall1 += o.0
                }
                door.baseY += o.1
                return door
            }
            meta.source = "vide"
        }
        currentMapMeta = meta
        applyMetaToWorld(meta)
        daylight = meta.daylight
        editorDirty = false
        return true
    }

    private func encodeCurrentMapData() -> Data? {
        syncMetaFromWorld(touchModified: false)
        guard let meta = currentMapMeta else { return nil }
        return MapStore.encode(meta: meta, gridData: world.encodeSave())
    }

    @discardableResult
    private func saveCurrentMap(showToast: Bool) -> Bool {
        syncMetaFromWorld(touchModified: true)
        guard let meta = currentMapMeta else { return false }
        let ok = MapStore.save(meta: meta, gridData: world.encodeSave())
        if ok {
            editorDirty = false
            editorAutosaveTimer = 0
            if showToast {
                sound.play("success", volume: 0.6)
                toast("Map « \(meta.name) » sauvegardée")
            }
        } else if showToast {
            toast("Échec de la sauvegarde")
        }
        refreshEditorStatus()
        return ok
    }

    private func currentValidation() -> MapValidation? {
        syncMetaFromWorld(touchModified: false)
        guard let meta = currentMapMeta else { return nil }
        return MapValidator.validate(meta: meta, world: world)
    }

    // MARK: - Créateur de map : interface d'édition

    private func editorBar() -> UIView {
        let bar = UIView()
        bar.backgroundColor = PlanPalette.ink.withAlphaComponent(0.90)
        bar.layer.cornerRadius = 0
        bar.layer.borderWidth = 1
        bar.layer.borderColor = PlanPalette.line.cgColor
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        editorElements.append(bar)
        return bar
    }

    private func editorButton(_ title: String, size: CGFloat = 12,
                              primary: Bool = false) -> PlanButton {
        let b = makeButton(title, size: size, primary: primary,
                           marker: false, scale: hudScale, minHeight: 34)
        b.contentEdgeInsets = UIEdgeInsets(top: 2, left: 6, bottom: 2,
                                           right: 6)
        return b
    }

    private func buildEditor() {
        // Barre du haut : statut à gauche, outils au centre,
        // annuler/rétablir/menu à droite.
        editorTopBar = editorBar()
        editorStatusLabel = makeLabel("", size: 10, weight: .bold,
                                      color: PlanPalette.paper,
                                      align: .left, scale: hudScale)
        editorStatusLabel.numberOfLines = 2
        editorStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        editorTopBar.addSubview(editorStatusLabel)
        let toolStack = UIStackView()
        toolStack.axis = .horizontal
        toolStack.spacing = 5
        toolStack.distribution = .fillEqually
        toolStack.translatesAutoresizingMaskIntoConstraints = false
        editorTopBar.addSubview(toolStack)
        let toolNames = ["Construire", "Détruire", "Peindre", "Objets"]
        editorToolButtons = []
        for (i, name) in toolNames.enumerated() {
            let b = editorButton(name, size: 11)
            b.tag = i
            b.addTarget(self, action: #selector(editorToolTapped(_:)),
                        for: .touchUpInside)
            toolStack.addArrangedSubview(b)
            editorToolButtons.append(b)
        }
        let rightStack = UIStackView()
        rightStack.axis = .horizontal
        rightStack.spacing = 5
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        editorTopBar.addSubview(rightStack)
        editorUndoButton = editorButton("↩", size: 13)
        editorUndoButton.accessibilityLabel = "Annuler"
        editorUndoButton.addTarget(self,
                                   action: #selector(editorUndoTapped),
                                   for: .touchUpInside)
        editorRedoButton = editorButton("↪", size: 11)
        editorRedoButton.accessibilityLabel = "Rétablir"
        editorRedoButton.addTarget(self,
                                   action: #selector(editorRedoTapped),
                                   for: .touchUpInside)
        let menuButton = editorButton("Menu", size: 12, primary: true)
        menuButton.addTarget(self, action: #selector(editorMenuTapped),
                             for: .touchUpInside)
        rightStack.addArrangedSubview(editorUndoButton)
        rightStack.addArrangedSubview(editorRedoButton)
        rightStack.addArrangedSubview(menuButton)
        NSLayoutConstraint.activate([
            editorTopBar.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            editorTopBar.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            editorTopBar.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            editorTopBar.heightAnchor.constraint(
                equalToConstant: 50 * hudScale),
            editorStatusLabel.leadingAnchor.constraint(
                equalTo: editorTopBar.leadingAnchor, constant: 10),
            editorStatusLabel.centerYAnchor.constraint(
                equalTo: editorTopBar.centerYAnchor),
            editorStatusLabel.widthAnchor.constraint(
                equalToConstant: 168 * hudScale),
            toolStack.leadingAnchor.constraint(
                equalTo: editorStatusLabel.trailingAnchor, constant: 8),
            toolStack.centerYAnchor.constraint(
                equalTo: editorTopBar.centerYAnchor),
            toolStack.heightAnchor.constraint(
                equalToConstant: 40 * hudScale),
            rightStack.leadingAnchor.constraint(
                equalTo: toolStack.trailingAnchor, constant: 8),
            rightStack.trailingAnchor.constraint(
                equalTo: editorTopBar.trailingAnchor, constant: -8),
            rightStack.centerYAnchor.constraint(
                equalTo: editorTopBar.centerYAnchor),
            rightStack.heightAnchor.constraint(
                equalToConstant: 40 * hudScale)
        ])

        // Barre du bas construction : palette défilante + pinceaux.
        editorBottomBar = editorBar()
        let paletteScroll = UIScrollView()
        paletteScroll.alwaysBounceHorizontal = true
        paletteScroll.showsHorizontalScrollIndicator = false
        paletteScroll.translatesAutoresizingMaskIntoConstraints = false
        editorBottomBar.addSubview(paletteScroll)
        let paletteStack = UIStackView()
        paletteStack.axis = .horizontal
        paletteStack.spacing = 5
        paletteStack.translatesAutoresizingMaskIntoConstraints = false
        paletteScroll.addSubview(paletteStack)
        NSLayoutConstraint.activate([
            paletteStack.leadingAnchor.constraint(
                equalTo: paletteScroll.contentLayoutGuide.leadingAnchor),
            paletteStack.trailingAnchor.constraint(
                equalTo: paletteScroll.contentLayoutGuide.trailingAnchor),
            paletteStack.topAnchor.constraint(
                equalTo: paletteScroll.contentLayoutGuide.topAnchor),
            paletteStack.bottomAnchor.constraint(
                equalTo: paletteScroll.contentLayoutGuide.bottomAnchor),
            paletteStack.heightAnchor.constraint(
                equalTo: paletteScroll.frameLayoutGuide.heightAnchor)
        ])
        editorMaterialButtons = []
        for (i, material) in EditorPalette.all.enumerated() {
            let b = UIButton(type: .custom)
            b.tag = i
            b.layer.cornerRadius = 0
            b.layer.borderWidth = 1
            b.accessibilityLabel = material.name
            b.widthAnchor.constraint(
                equalToConstant: 62 * hudScale).isActive = true
            b.addTarget(self, action: #selector(editorMaterialTapped(_:)),
                        for: .touchUpInside)
            let c = Mat.color(material.mat)
            let swatch = UIView()
            swatch.backgroundColor = UIColor(
                red: CGFloat(c.x), green: CGFloat(c.y),
                blue: CGFloat(c.z), alpha: 1)
            swatch.layer.cornerRadius = 0
            swatch.layer.borderWidth = 1
            swatch.layer.borderColor = PlanPalette.ink.cgColor
            swatch.isUserInteractionEnabled = false
            swatch.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(swatch)
            let name = makeLabel(material.name, size: 8, weight: .bold,
                                 scale: hudScale)
            name.numberOfLines = 1
            name.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(name)
            NSLayoutConstraint.activate([
                swatch.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                swatch.topAnchor.constraint(equalTo: b.topAnchor, constant: 4),
                swatch.widthAnchor.constraint(
                    equalToConstant: 30 * hudScale),
                swatch.heightAnchor.constraint(
                    equalToConstant: 20 * hudScale),
                name.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                name.bottomAnchor.constraint(equalTo: b.bottomAnchor,
                                             constant: -3),
                name.leadingAnchor.constraint(equalTo: b.leadingAnchor,
                                              constant: 2),
                name.trailingAnchor.constraint(equalTo: b.trailingAnchor,
                                               constant: -2)
            ])
            paletteStack.addArrangedSubview(b)
            editorMaterialButtons.append(b)
        }
        let brushStack = UIStackView()
        brushStack.axis = .horizontal
        brushStack.spacing = 5
        brushStack.alignment = .center
        brushStack.translatesAutoresizingMaskIntoConstraints = false
        editorBottomBar.addSubview(brushStack)
        brushStack.addArrangedSubview(makeLabel(
            "Pinceau", size: 10, weight: .bold, color: PlanPalette.orange,
            align: .left, scale: hudScale))
        editorBrushButtons = []
        for (i, label) in EditorBrush.labels.enumerated() {
            let b = editorButton(label, size: 11)
            b.tag = i
            b.widthAnchor.constraint(
                equalToConstant: 64 * hudScale).isActive = true
            b.addTarget(self, action: #selector(editorBrushTapped(_:)),
                        for: .touchUpInside)
            brushStack.addArrangedSubview(b)
            editorBrushButtons.append(b)
        }
        NSLayoutConstraint.activate([
            editorBottomBar.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            editorBottomBar.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            editorBottomBar.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            editorBottomBar.heightAnchor.constraint(
                equalToConstant: 96 * hudScale),
            paletteScroll.leadingAnchor.constraint(
                equalTo: editorBottomBar.leadingAnchor, constant: 8),
            paletteScroll.trailingAnchor.constraint(
                equalTo: editorBottomBar.trailingAnchor, constant: -8),
            paletteScroll.topAnchor.constraint(
                equalTo: editorBottomBar.topAnchor, constant: 6),
            paletteScroll.heightAnchor.constraint(
                equalToConstant: 48 * hudScale),
            brushStack.leadingAnchor.constraint(
                equalTo: editorBottomBar.leadingAnchor, constant: 10),
            brushStack.bottomAnchor.constraint(
                equalTo: editorBottomBar.bottomAnchor, constant: -6),
            brushStack.heightAnchor.constraint(
                equalToConstant: 34 * hudScale)
        ])

        // Barre du bas objets : type à placer + sélection courante.
        editorObjectsBar = editorBar()
        let typeStack = UIStackView()
        typeStack.axis = .horizontal
        typeStack.spacing = 5
        typeStack.translatesAutoresizingMaskIntoConstraints = false
        editorObjectsBar.addSubview(typeStack)
        let typeNames = ["Spawn", "Fuite", "Butin", "Caméra",
                         "Panneau", "Porte"]
        editorObjectTypeButtons = []
        for (i, name) in typeNames.enumerated() {
            let b = editorButton(name, size: 12)
            b.tag = i
            b.widthAnchor.constraint(
                equalToConstant: 76 * hudScale).isActive = true
            b.addTarget(self, action: #selector(editorObjectTypeTapped(_:)),
                        for: .touchUpInside)
            typeStack.addArrangedSubview(b)
            editorObjectTypeButtons.append(b)
        }
        editorSelectedLabel = makeLabel("", size: 10, weight: .bold,
                                        color: PlanPalette.orange,
                                        align: .left, scale: hudScale)
        editorSelectedLabel.numberOfLines = 2
        editorSelectedLabel.translatesAutoresizingMaskIntoConstraints = false
        editorObjectsBar.addSubview(editorSelectedLabel)
        let objectActions = UIStackView()
        objectActions.axis = .horizontal
        objectActions.spacing = 5
        objectActions.distribution = .fillEqually
        objectActions.translatesAutoresizingMaskIntoConstraints = false
        editorObjectsBar.addSubview(objectActions)
        let objectActionDefs: [(String, Selector)] = [
            ("◀ Objet", #selector(editorCycleSelectionBack)),
            ("Objet ▶", #selector(editorCycleSelectionForward)),
            ("Sélectionner", #selector(editorSelectAimed)),
            ("Déplacer ici", #selector(editorMoveSelected)),
            ("Rotation ◀", #selector(editorRotateBack)),
            ("Rotation ▶", #selector(editorRotateForward)),
            ("Valeur −", #selector(editorValueDown)),
            ("Valeur +", #selector(editorValueUp)),
            ("Supprimer", #selector(editorDeleteSelected)),
        ]
        for (title, selector) in objectActionDefs {
            let b = editorButton(title, size: 10)
            b.addTarget(self, action: selector, for: .touchUpInside)
            objectActions.addArrangedSubview(b)
        }
        NSLayoutConstraint.activate([
            editorObjectsBar.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            editorObjectsBar.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            editorObjectsBar.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            editorObjectsBar.heightAnchor.constraint(
                equalToConstant: 96 * hudScale),
            typeStack.leadingAnchor.constraint(
                equalTo: editorObjectsBar.leadingAnchor, constant: 8),
            typeStack.topAnchor.constraint(
                equalTo: editorObjectsBar.topAnchor, constant: 6),
            typeStack.heightAnchor.constraint(
                equalToConstant: 38 * hudScale),
            editorSelectedLabel.leadingAnchor.constraint(
                equalTo: typeStack.trailingAnchor, constant: 10),
            editorSelectedLabel.trailingAnchor.constraint(
                equalTo: editorObjectsBar.trailingAnchor, constant: -10),
            editorSelectedLabel.centerYAnchor.constraint(
                equalTo: typeStack.centerYAnchor),
            objectActions.leadingAnchor.constraint(
                equalTo: editorObjectsBar.leadingAnchor, constant: 8),
            objectActions.trailingAnchor.constraint(
                equalTo: editorObjectsBar.trailingAnchor, constant: -8),
            objectActions.bottomAnchor.constraint(
                equalTo: editorObjectsBar.bottomAnchor, constant: -6),
            objectActions.heightAnchor.constraint(
                equalToConstant: 38 * hudScale)
        ])

        // Colonne droite : monter / descendre / action.
        let upButton = editorButton("▲ Monter", size: 11)
        upButton.addTarget(self, action: #selector(editorUpDown),
                           for: .touchDown)
        upButton.addTarget(self, action: #selector(editorVerticalUp),
                           for: [.touchUpInside, .touchUpOutside,
                                 .touchCancel])
        let downButton = editorButton("▼ Descendre", size: 11)
        downButton.addTarget(self, action: #selector(editorDownDown),
                             for: .touchDown)
        downButton.addTarget(self, action: #selector(editorVerticalUp),
                             for: [.touchUpInside, .touchUpOutside,
                                   .touchCancel])
        editorActionButton = editorButton("Construire", size: 13,
                                          primary: true)
        editorActionButton.addTarget(self,
                                     action: #selector(editorActionDown),
                                     for: .touchDown)
        editorActionButton.addTarget(
            self, action: #selector(editorActionUp),
            for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let rightButtons: [UIView] = [upButton, downButton, editorActionButton]
        for b in rightButtons {
            b.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(b)
            editorElements.append(b)
        }
        NSLayoutConstraint.activate([
            editorActionButton.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            editorActionButton.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: -112 * hudScale),
            editorActionButton.widthAnchor.constraint(
                equalToConstant: 104 * hudScale),
            editorActionButton.heightAnchor.constraint(
                equalToConstant: 56 * hudScale),
            downButton.trailingAnchor.constraint(
                equalTo: editorActionButton.trailingAnchor),
            downButton.bottomAnchor.constraint(
                equalTo: editorActionButton.topAnchor, constant: -8),
            downButton.widthAnchor.constraint(
                equalToConstant: 104 * hudScale),
            downButton.heightAnchor.constraint(
                equalToConstant: 44 * hudScale),
            upButton.trailingAnchor.constraint(
                equalTo: editorActionButton.trailingAnchor),
            upButton.bottomAnchor.constraint(
                equalTo: downButton.topAnchor, constant: -8),
            upButton.widthAnchor.constraint(
                equalToConstant: 104 * hudScale),
            upButton.heightAnchor.constraint(
                equalToConstant: 44 * hudScale)
        ])

        buildEditorMenu()
    }

    private func buildEditorMenu() {
        editorMenuView = makeOverlay()
        let stack = centeredPanel(in: editorMenuView, width: 820,
                                  ref: "Réf. 06 — Map")
        stack.spacing = 7
        stack.addArrangedSubview(makeLabel("Map du joueur", size: 22,
                                           weight: .black,
                                           color: PlanPalette.paper,
                                           align: .left))
        let columns = UIStackView()
        columns.axis = .horizontal
        columns.spacing = 14
        columns.alignment = .top
        columns.distribution = .fillEqually
        let actions = UIStackView()
        actions.axis = .vertical
        actions.spacing = 7
        editorTestMissionButton = makeButton("01 / Tester en mission",
                                             size: 14, primary: true,
                                             align: .left, minHeight: 38)
        editorTestMissionButton.addTarget(
            self, action: #selector(editorTestMissionTapped),
            for: .touchUpInside)
        editorTestSandboxButton = makeButton("02 / Tester en sandbox",
                                             size: 14, align: .left, minHeight: 38)
        editorTestSandboxButton.addTarget(
            self, action: #selector(editorTestSandboxTapped),
            for: .touchUpInside)
        let save = makeButton("03 / Sauvegarder", size: 14, align: .left, minHeight: 38)
        save.addTarget(self, action: #selector(editorSaveTapped),
                       for: .touchUpInside)
        let resume = makeButton("04 / Reprendre l'édition", size: 14,
                                align: .left, minHeight: 38)
        resume.addTarget(self, action: #selector(editorResumeTapped),
                         for: .touchUpInside)
        let list = makeButton("05 / Retour à la liste", size: 14,
                              align: .left, minHeight: 38)
        list.addTarget(self, action: #selector(editorExitToListTapped),
                       for: .touchUpInside)
        let menu = makeButton("06 / Menu principal", size: 14, align: .left, minHeight: 38)
        menu.addTarget(self, action: #selector(backToMenu),
                       for: .touchUpInside)
        let menuButtons: [UIView] = [editorTestMissionButton,
                                     editorTestSandboxButton,
                                     save, resume, list, menu]
        for b in menuButtons {
            actions.addArrangedSubview(b)
        }
        columns.addArrangedSubview(actions)

        let settings = UIStackView()
        settings.axis = .vertical
        settings.spacing = 7
        settings.addArrangedSubview(makeLabel(
            "Réglages mission", size: 12, weight: .bold,
            color: PlanPalette.orange, align: .left))
        editorSettingsLabel = makeLabel("", size: 11, weight: .semibold,
                                        align: .left)
        settings.addArrangedSubview(editorSettingsLabel)
        let requiredRow = UIStackView()
        requiredRow.axis = .horizontal
        requiredRow.spacing = 6
        requiredRow.distribution = .fillEqually
        let reqDown = makeButton("Butin requis −", size: 11, marker: false, minHeight: 36)
        reqDown.addTarget(self, action: #selector(editorRequiredDown),
                          for: .touchUpInside)
        let reqUp = makeButton("Butin requis +", size: 11, marker: false, minHeight: 36)
        reqUp.addTarget(self, action: #selector(editorRequiredUp),
                        for: .touchUpInside)
        requiredRow.addArrangedSubview(reqDown)
        requiredRow.addArrangedSubview(reqUp)
        settings.addArrangedSubview(requiredRow)
        let timeRow = UIStackView()
        timeRow.axis = .horizontal
        timeRow.spacing = 6
        timeRow.distribution = .fillEqually
        let timeButton = makeButton("Chrono alarme", size: 11, marker: false, minHeight: 36)
        timeButton.addTarget(self, action: #selector(editorTimeCycle),
                             for: .touchUpInside)
        let lightButton = makeButton("Lumière", size: 11, marker: false, minHeight: 36)
        lightButton.addTarget(self, action: #selector(editorLightCycle),
                              for: .touchUpInside)
        timeRow.addArrangedSubview(timeButton)
        timeRow.addArrangedSubview(lightButton)
        settings.addArrangedSubview(timeRow)
        settings.addArrangedSubview(makeLabel(
            "Validation", size: 12, weight: .bold,
            color: PlanPalette.orange, align: .left))
        editorValidationLabel = makeLabel("", size: 10.5, weight: .medium,
                                          align: .left)
        settings.addArrangedSubview(editorValidationLabel)
        columns.addArrangedSubview(settings)
        stack.addArrangedSubview(columns)
    }

    // MARK: - Créateur de map : session d'édition

    private func enterEditor() {
        guard let meta = currentMapMeta else { return }
        mode = .customSandbox
        mission = nil
        alarmTriggered = false
        detection = 0
        health = 100
        daylight = meta.daylight
        particles.removeAll(); charges.removeAll(); rockets.removeAll()
        rubbleChunks.removeAll(); pendingDeposits.removeAll()
        editorUndoStack.removeAll()
        editorRedoStack.removeAll()
        editorStroke.removeAll()
        editorSelection = nil
        editorTool = .build
        editorMenuOpen = false
        editorActionHeld = false
        editorVerticalInput = 0
        // Caméra libre au sud, regard vers le nord (-Z) : au-dessus
        // du spawn pour une copie du domaine, face à la parcelle
        // pour un terrain vide.
        if meta.source == "domaine" {
            editorCamPos = world.spawn + SIMD3(0, 6, 10)
        } else {
            let center = meta.bounds.centerMeters
            editorCamPos = SIMD3(center.x, 7,
                                 Float(meta.bounds.maxZ) * World.voxelSize - 4)
        }
        yaw = 0
        pitch = -0.38
        showScreen(.editor)
        refreshEditorBars()
        refreshEditorStatus()
    }

    private func editorPointInBars(_ p: CGPoint) -> Bool {
        let bars: [UIView] = [editorTopBar, editorBottomBar, editorObjectsBar]
        for bar in bars
        where !bar.isHidden {
            if bar.frame.contains(p) { return true }
        }
        return p.x > view.bounds.width - 130 * hudScale
            && p.y > view.bounds.height - 290 * hudScale
    }

    private func refreshEditorBars() {
        guard editorTopBar != nil else { return }
        let tools: [EditorTool] = [.build, .erase, .paint, .objects]
        for (i, b) in editorToolButtons.enumerated() {
            if let plan = b as? PlanButton {
                plan.isPrimary = tools[i] == editorTool
            }
        }
        for (i, b) in editorMaterialButtons.enumerated() {
            let selected = EditorPalette.all[i].mat == editorMaterial
            b.backgroundColor = selected
                ? PlanPalette.orange : PlanPalette.inkSoft
            b.layer.borderColor = selected
                ? PlanPalette.paper.cgColor : PlanPalette.faint.cgColor
            b.layer.borderWidth = selected ? 2 : 1
        }
        for (i, b) in editorBrushButtons.enumerated() {
            if let plan = b as? PlanButton {
                plan.isPrimary = i == editorBrushIndex
            }
        }
        let types: [EditorObjectType] = [.spawn, .escape, .loot,
                                         .camera, .panel, .door]
        for (i, b) in editorObjectTypeButtons.enumerated() {
            if let plan = b as? PlanButton {
                plan.isPrimary = types[i] == editorObjectType
            }
        }
        editorBottomBar.isHidden = screen != .editor
            || editorTool == .objects
        editorObjectsBar.isHidden = screen != .editor
            || editorTool != .objects
        editorUndoButton.isEnabled = !editorUndoStack.isEmpty
        editorRedoButton.isEnabled = !editorRedoStack.isEmpty
        let actionTitle: String
        switch editorTool {
        case .build: actionTitle = "Construire"
        case .erase: actionTitle = "Détruire"
        case .paint: actionTitle = "Peindre"
        case .objects:
            actionTitle = (editorObjectType == .spawn
                           || editorObjectType == .escape)
                ? "Déplacer" : "Placer"
        }
        editorActionButton.setTitle(planText(actionTitle), for: .normal)
        editorActionButton.accessibilityLabel = actionTitle
        editorSelectedLabel.text = planText(editorSelectionDescription())
    }

    private func refreshEditorStatus() {
        guard editorStatusLabel != nil, let meta = currentMapMeta else {
            return
        }
        let validation = currentValidation()
        let state: String
        if let validation = validation, !validation.errors.isEmpty {
            state = "\(validation.errors.count) erreur(s) — voir MENU"
        } else if editorDirty {
            state = "Modifié (sauvegarde auto)"
        } else {
            state = "Sauvegardé — prêt à tester"
        }
        let toolName: String
        switch editorTool {
        case .build:
            toolName = "Construire "
                + (EditorPalette.all.first { $0.mat == editorMaterial }?
                    .name ?? "")
        case .erase: toolName = "Détruire"
        case .paint:
            toolName = "Peindre "
                + (EditorPalette.all.first { $0.mat == editorMaterial }?
                    .name ?? "")
        case .objects: toolName = "Objets — \(editorObjectType.name)"
        }
        editorStatusLabel.text = planText(
            "\(meta.name)\n\(toolName)  |  \(state)")
    }

    private func markEditorDirty() {
        editorDirty = true
        editorAutosaveTimer = 0
        refreshEditorStatus()
    }

    // MARK: Actions barres d'édition

    @objc private func editorToolTapped(_ sender: UIButton) {
        let tools: [EditorTool] = [.build, .erase, .paint, .objects]
        guard tools.indices.contains(sender.tag) else { return }
        editorTool = tools[sender.tag]
        selectionHaptic.selectionChanged()
        sound.play("click", volume: 0.45)
        refreshEditorBars()
        refreshEditorStatus()
    }

    @objc private func editorMaterialTapped(_ sender: UIButton) {
        guard EditorPalette.all.indices.contains(sender.tag) else { return }
        editorMaterial = EditorPalette.all[sender.tag].mat
        if editorTool == .erase { editorTool = .build }
        selectionHaptic.selectionChanged()
        sound.play("click", volume: 0.45)
        refreshEditorBars()
        refreshEditorStatus()
    }

    @objc private func editorBrushTapped(_ sender: UIButton) {
        guard EditorBrush.radii.indices.contains(sender.tag) else { return }
        editorBrushIndex = sender.tag
        selectionHaptic.selectionChanged()
        refreshEditorBars()
    }

    @objc private func editorObjectTypeTapped(_ sender: UIButton) {
        let types: [EditorObjectType] = [.spawn, .escape, .loot,
                                         .camera, .panel, .door]
        guard types.indices.contains(sender.tag) else { return }
        editorObjectType = types[sender.tag]
        selectionHaptic.selectionChanged()
        sound.play("click", volume: 0.45)
        refreshEditorBars()
        refreshEditorStatus()
    }

    @objc private func editorUpDown() { editorVerticalInput = 1 }
    @objc private func editorDownDown() { editorVerticalInput = -1 }
    @objc private func editorVerticalUp() { editorVerticalInput = 0 }

    @objc private func editorActionDown() {
        guard screen == .editor, !editorMenuOpen else { return }
        editorActionHeld = true
        editorBrushCooldown = 0
        if editorTool == .objects {
            placeEditorObject()
            editorActionHeld = false
        } else {
            editorStroke.removeAll()
            applyEditorBrush()
        }
    }

    @objc private func editorActionUp() {
        editorActionHeld = false
        finishEditorStroke()
    }

    // MARK: Vol libre + pinceau

    private func updateEditor(dt: Float) {
        // Vol libre : joystick dans la direction du regard (pitch
        // compris), boutons monter/descendre, vitesse selon poussée.
        if !editorMenuOpen {
            let rawMagnitude = min(1, Float(sqrt(
                joystickVector.x * joystickVector.x
                + joystickVector.y * joystickVector.y)))
            let magnitude = rawMagnitude < 0.12
                ? 0 : min(1, (rawMagnitude - 0.12) / 0.88)
            if magnitude > 0 {
                let scale = magnitude / max(rawMagnitude, 0.001)
                let inputX = Float(joystickVector.x) * scale
                let inputY = Float(-joystickVector.y) * scale
                let fwd = forwardVector(yaw: yaw, pitch: pitch)
                let right = SIMD3<Float>(cos(yaw), 0, sin(yaw))
                var wish = right * inputX + fwd * inputY
                let len = simd_length(wish)
                if len > 1 { wish = wish / len }
                let speed = 3 + magnitude * 9
                editorCamPos += wish * speed * dt
            }
            if editorVerticalInput != 0 {
                editorCamPos.y += editorVerticalInput * 6 * dt
            }
            if let bounds = currentMapMeta?.bounds {
                editorCamPos.x = clampf(
                    editorCamPos.x,
                    Float(bounds.minX) * World.voxelSize - 6,
                    Float(bounds.maxX + 1) * World.voxelSize + 6)
                editorCamPos.z = clampf(
                    editorCamPos.z,
                    Float(bounds.minZ) * World.voxelSize - 6,
                    Float(bounds.maxZ + 1) * World.voxelSize + 6)
            }
            editorCamPos.y = clampf(editorCamPos.y, 0.6, 18.6)
            if editorActionHeld && editorTool != .objects {
                editorBrushCooldown -= dt
                if editorBrushCooldown <= 0 {
                    editorBrushCooldown = 0.09
                    applyEditorBrush()
                }
            }
        }
        // Sauvegarde automatique différée (jamais pendant un coup de
        // pinceau : l'encodage RLE de 49 M de voxels reste ponctuel).
        if editorDirty && !editorActionHeld {
            editorAutosaveTimer += dt
            if editorAutosaveTimer > 20 {
                saveCurrentMap(showToast: false)
            }
        }
        editorStatusTimer -= dt
        if editorStatusTimer <= 0 {
            editorStatusTimer = 0.5
            refreshEditorStatus()
        }
        refreshCrosshair(dt: dt)
    }

    private func editorAimHit() -> World.RayHit? {
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        return world.raycast(origin: editorCamPos, direction: dir,
                             maxDistance: 45)
    }

    /// Voxel central du pinceau : adjacent à la surface visée en
    /// construction, voxel visé en destruction/peinture, point en
    /// l'air à 12 m si rien n'est visé (construire en flottant).
    private func editorBrushCenter() -> (Int, Int, Int)? {
        if let hit = editorAimHit() {
            if editorTool == .build {
                return (hit.voxel.0 + Int(hit.normal.x),
                        hit.voxel.1 + Int(hit.normal.y),
                        hit.voxel.2 + Int(hit.normal.z))
            }
            return hit.voxel
        }
        if editorTool == .build {
            let dir = forwardVector(yaw: yaw, pitch: pitch)
            let p = editorCamPos + dir * 12
            return (Int((p.x * 10).rounded(.down)),
                    Int((p.y * 10).rounded(.down)),
                    Int((p.z * 10).rounded(.down)))
        }
        return nil
    }

    private func applyEditorBrush() {
        guard let meta = currentMapMeta,
              let center = editorBrushCenter() else { return }
        let mode: EditorBrushMode
        switch editorTool {
        case .build: mode = .build
        case .erase: mode = .erase
        case .paint: mode = .paint
        case .objects: return
        }
        let changes = world.editorBrush(
            center: center, radius: EditorBrush.radii[editorBrushIndex],
            material: editorMaterial, mode: mode, bounds: meta.bounds)
        for change in changes {
            if var existing = editorStroke[change.index] {
                existing.new = change.new
                editorStroke[change.index] = existing
            } else {
                editorStroke[change.index] = change
            }
        }
        if !changes.isEmpty {
            editorDirty = true
            lightHaptic.impactOccurred(intensity: 0.35)
        }
        // Coup de pinceau très long : on clôture et on repart sur un
        // nouveau coup, pour borner la mémoire d'annulation.
        if editorStroke.count > 240_000 {
            finishEditorStroke()
        }
    }

    private func finishEditorStroke() {
        guard !editorStroke.isEmpty else { return }
        let changes = editorStroke.values.filter { $0.old != $0.new }
        editorStroke.removeAll()
        guard !changes.isEmpty else { return }
        pushEditorUndo(.voxels(changes))
        sound.play("place", volume: 0.4)
        markEditorDirty()
    }

    // MARK: Annuler / rétablir

    private func pushEditorUndo(_ entry: EditorUndoEntry) {
        editorUndoStack.append(entry)
        editorRedoStack.removeAll()
        // Plafonds mémoire : 12 coups, 250 000 voxels au total.
        while editorUndoStack.count > 12 {
            editorUndoStack.removeFirst()
        }
        func voxelTotal(_ stack: [EditorUndoEntry]) -> Int {
            stack.reduce(0) { sum, e in
                if case .voxels(let changes) = e {
                    return sum + changes.count
                }
                if case .door(_, let changes) = e {
                    return sum + changes.count
                }
                return sum
            }
        }
        while voxelTotal(editorUndoStack) > 250_000
                && editorUndoStack.count > 1 {
            editorUndoStack.removeFirst()
        }
        refreshEditorBars()
    }

    private func currentObjectSnapshot() -> EditorObjectSnapshot {
        EditorObjectSnapshot(
            loot: world.loot, cameras: world.cameras,
            panels: world.alarmPanels, doors: world.doors,
            spawn: world.spawn,
            spawnYaw: currentMapMeta?.spawnYaw ?? 0,
            escape: world.escapeCenter,
            requiredLoot: currentMapMeta?.requiredLoot ?? 1,
            timeLimit: currentMapMeta?.timeLimit ?? 90,
            daylight: currentMapMeta?.daylight ?? 1)
    }

    private func applyObjectSnapshot(_ snapshot: EditorObjectSnapshot) {
        world.loot = snapshot.loot
        world.cameras = snapshot.cameras
        world.alarmPanels = snapshot.panels
        world.doors = snapshot.doors
        world.setSpawn(snapshot.spawn)
        world.setEscapeCenter(snapshot.escape)
        if var meta = currentMapMeta {
            meta.spawnYaw = snapshot.spawnYaw
            meta.requiredLoot = snapshot.requiredLoot
            meta.timeLimit = snapshot.timeLimit
            meta.daylight = snapshot.daylight
            currentMapMeta = meta
        }
        daylight = snapshot.daylight
        editorSelection = nil
    }

    @objc private func editorUndoTapped() {
        guard let entry = editorUndoStack.popLast() else { return }
        switch entry {
        case .voxels(let changes):
            world.applyEditorChanges(changes, useNewValues: false)
            editorRedoStack.append(entry)
        case .objects(let snapshot):
            editorRedoStack.append(.objects(currentObjectSnapshot()))
            applyObjectSnapshot(snapshot)
        case .door(let snapshot, let changes):
            editorRedoStack.append(.door(
                objects: currentObjectSnapshot(), voxels: changes))
            world.applyEditorChanges(changes, useNewValues: false)
            applyObjectSnapshot(snapshot)
        }
        sound.play("click", volume: 0.5)
        markEditorDirty()
        refreshEditorBars()
    }

    @objc private func editorRedoTapped() {
        guard let entry = editorRedoStack.popLast() else { return }
        switch entry {
        case .voxels(let changes):
            world.applyEditorChanges(changes, useNewValues: true)
            editorUndoStack.append(entry)
        case .objects(let snapshot):
            editorUndoStack.append(.objects(currentObjectSnapshot()))
            applyObjectSnapshot(snapshot)
        case .door(let snapshot, let changes):
            editorUndoStack.append(.door(
                objects: currentObjectSnapshot(), voxels: changes))
            world.applyEditorChanges(changes, useNewValues: true)
            applyObjectSnapshot(snapshot)
        }
        sound.play("click", volume: 0.5)
        markEditorDirty()
        refreshEditorBars()
    }

    // MARK: - Créateur de map : objets de gameplay

    private func editorSelectionDescription() -> String {
        switch editorSelection {
        case .none:
            return "Aucun objet sélectionné — ◀ ▶ pour parcourir, "
                + "ou viser + sélectionner"
        case .spawn:
            return "Sélection : spawn (déplaçable, non supprimable)"
        case .escape:
            return "Sélection : point de fuite (non supprimable)"
        case .loot(let i):
            guard world.loot.indices.contains(i) else {
                return "Sélection invalide"
            }
            return "Sélection : \(world.loot[i].name) — "
                + "\(world.loot[i].value) €"
        case .camera(let i):
            guard world.cameras.indices.contains(i) else {
                return "Sélection invalide"
            }
            return "Sélection : caméra \(i + 1) — rotation ◀ ▶"
        case .panel(let i):
            guard world.alarmPanels.indices.contains(i) else {
                return "Sélection invalide"
            }
            return "Sélection : panneau d'alarme \(i + 1)"
        case .door(let i):
            guard world.doors.indices.contains(i) else {
                return "Sélection invalide"
            }
            return "Sélection : \(world.doors[i].name) — "
                + "rotation = charnière/sens"
        }
    }

    private func editorSelectionPosition(
        _ selection: EditorSelection) -> SIMD3<Float>? {
        switch selection {
        case .spawn: return world.spawn + SIMD3(0, 0.9, 0)
        case .escape: return world.escapeCenter + SIMD3(0, 0.5, 0)
        case .loot(let i):
            return world.loot.indices.contains(i) ? world.loot[i].pos : nil
        case .camera(let i):
            return world.cameras.indices.contains(i)
                ? world.cameras[i].pos : nil
        case .panel(let i):
            return world.alarmPanels.indices.contains(i)
                ? world.alarmPanels[i].pos : nil
        case .door(let i):
            return world.doors.indices.contains(i)
                ? world.doors[i].centerMeters : nil
        }
    }

    private func allEditorSelections() -> [EditorSelection] {
        var list: [EditorSelection] = [.spawn, .escape]
        list += world.loot.indices.map { EditorSelection.loot($0) }
        list += world.cameras.indices.map { EditorSelection.camera($0) }
        list += world.alarmPanels.indices.map { EditorSelection.panel($0) }
        list += world.doors.indices.filter { world.doors[$0].isCustom }
            .map { EditorSelection.door($0) }
        return list
    }

    private func editorObjectNearAim() -> EditorSelection? {
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        var best: EditorSelection?
        var bestDist: Float = 45
        for selection in allEditorSelections() {
            guard let pos = editorSelectionPosition(selection) else {
                continue
            }
            let toObject = pos - editorCamPos
            let along = simd_dot(toObject, dir)
            guard along > 0, along < bestDist else { continue }
            let closest = editorCamPos + dir * along
            if simd_length(pos - closest) < 0.8 {
                best = selection
                bestDist = along
            }
        }
        return best
    }

    /// Point de pose visé : surface touchée + normale, ou point en
    /// l'air à 8 m si rien n'est visé.
    private func editorPlacementPoint()
        -> (point: SIMD3<Float>, normal: SIMD3<Float>) {
        if let hit = editorAimHit() {
            return (hit.point, hit.normal)
        }
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        return (editorCamPos + dir * 8, SIMD3(0, 1, 0))
    }

    /// Hauteur du sol sous un point (dessus du voxel solide le plus
    /// haut en descendant), nil si rien jusqu'en bas.
    private func groundYAt(x: Float, z: Float, fromY: Float) -> Float? {
        var vy = min(World.height - 1, Int(fromY * 10))
        let vx = Int((x * 10).rounded(.down))
        let vz = Int((z * 10).rounded(.down))
        while vy >= 0 {
            if Mat.isSolid(world.voxel(vx, vy, vz)) {
                return Float(vy + 1) * World.voxelSize
            }
            vy -= 1
        }
        return nil
    }

    /// Position finale d'un objet posé/déplacé au point visé.
    private func editorObjectPosition(
        type: EditorObjectType) -> SIMD3<Float> {
        let (point, normal) = editorPlacementPoint()
        switch type {
        case .spawn, .escape:
            let candidate = point + normal * 0.4
            let ground = groundYAt(x: candidate.x, z: candidate.z,
                                   fromY: candidate.y + 0.6)
            return SIMD3(candidate.x, ground ?? candidate.y, candidate.z)
        case .loot:
            return point + normal * 0.45
        case .camera:
            return point + normal * 0.35
        case .panel:
            return point + normal * 0.10
        case .door:
            return point
        }
    }

    /// Pose une porte dans le mur visé : ouverture 0,9 × 2,2 m
    /// percée dans l'épaisseur du mur, battant fermé, fonctionnelle
    /// au test. Viser un mur (pas le sol) : l'orientation vient de
    /// la normale, le seuil du sol de chaque côté du mur.
    private func placeEditorDoor() {
        guard let meta = currentMapMeta else { return }
        let customCount = world.doors.filter { $0.isCustom }.count
        guard customCount < MapStore.maxDoors else {
            toast("Maximum \(MapStore.maxDoors) portes placées")
            return
        }
        guard let hit = editorAimHit(),
              abs(hit.normal.y) < 0.5 else {
            toast("Vise un mur pour poser une porte")
            return
        }
        let axis: DoorAxis = abs(hit.normal.z) > 0.5 ? .x : .z
        let centerSpan = axis == .x ? hit.voxel.0 : hit.voxel.2
        let hitWall = axis == .x ? hit.voxel.2 : hit.voxel.0
        let normalSign = axis == .x
            ? (hit.normal.z > 0 ? 1 : -1)
            : (hit.normal.x > 0 ? 1 : -1)
        // Épaisseur du mur depuis la face visée (3 voxels max).
        var thickness = 1
        while thickness < 3 {
            let w = hitWall - normalSign * thickness
            let c = axis == .x ? (hit.voxel.0, hit.voxel.1, w)
                               : (w, hit.voxel.1, hit.voxel.2)
            if !Mat.isSolid(world.voxel(c.0, c.1, c.2)) { break }
            thickness += 1
        }
        let farWall = hitWall - normalSign * (thickness - 1)
        // Seuil : sol le plus haut des deux côtés du mur, sinon
        // 1,0 m sous le point visé.
        var baseY: Int? = nil
        for side in [1, -1] as [Float] {
            let probe = hit.point + hit.normal * (0.25 * side)
            if let ground = groundYAt(x: probe.x, z: probe.z,
                                      fromY: hit.point.y + 0.6) {
                let candidate = Int((ground * 10).rounded())
                baseY = max(baseY ?? candidate, candidate)
            }
        }
        let resolvedBaseY = baseY ?? max(World.groundY + 1, hit.voxel.1 - 10)
        let snapshot = currentObjectSnapshot()
        let name = "Porte placée \(customCount + 1)"
        guard let result = world.addEditorDoor(
            name: name, axis: axis, centerSpan: centerSpan,
            wall0: min(hitWall, farWall),
            wall1: max(hitWall, farWall),
            baseY: resolvedBaseY, preferredSwing: normalSign,
            bounds: meta.bounds) else {
            toast("Porte impossible ici — mur, place ou hauteur")
            return
        }
        pushEditorUndo(.door(objects: snapshot,
                             voxels: result.changes))
        editorSelection = .door(result.index)
        if result.openAirFraction >= 0.90 {
            toast("Porte placée — testable en mission/sandbox")
        } else {
            toast("Porte placée — dégage la position ouverte")
        }
    }

    private func placeEditorObject() {
        guard let meta = currentMapMeta else { return }
        if editorObjectType == .door {
            placeEditorDoor()
            sound.play("place", volume: 0.7)
            lightHaptic.impactOccurred(intensity: 0.5)
            markEditorDirty()
            refreshEditorBars()
            return
        }
        let pos = editorObjectPosition(type: editorObjectType)
        guard meta.bounds.contains(point: pos) else {
            toast("Hors du terrain")
            return
        }
        switch editorObjectType {
        case .spawn:
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.setSpawn(pos)
            if var m = currentMapMeta {
                m.spawnYaw = yaw
                currentMapMeta = m
            }
            editorSelection = .spawn
            toast("Spawn déplacé")
        case .escape:
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.setEscapeCenter(pos)
            editorSelection = .escape
            toast("Point de fuite déplacé")
        case .loot:
            guard world.loot.count < MapStore.maxLoot else {
                toast("Maximum \(MapStore.maxLoot) butins")
                return
            }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            let n = world.loot.count + 1
            world.loot.append(LootItem(pos: pos, name: "Butin \(n)",
                                       value: 1000, kind: .crate,
                                       yaw: yaw))
            editorSelection = .loot(world.loot.count - 1)
            toast("Butin \(n) placé — 1000 € (Valeur − / +)")
        case .camera:
            guard world.cameras.count < MapStore.maxCameras else {
                toast("Maximum \(MapStore.maxCameras) caméras")
                return
            }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.cameras.append(CameraUnit(
                pos: pos, baseYaw: yaw,
                phase: Float(world.cameras.count) * 1.3))
            editorSelection = .camera(world.cameras.count - 1)
            toast("Caméra placée — elle regarde comme toi")
        case .panel:
            guard world.alarmPanels.count < MapStore.maxPanels else {
                toast("Maximum \(MapStore.maxPanels) panneaux")
                return
            }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.alarmPanels.append(AlarmPanel(pos: pos, yaw: yaw))
            editorSelection = .panel(world.alarmPanels.count - 1)
            toast("Panneau d'alarme placé")
        case .door:
            break   // géré par placeEditorDoor() plus haut
        }
        sound.play("place", volume: 0.7)
        lightHaptic.impactOccurred(intensity: 0.5)
        markEditorDirty()
        refreshEditorBars()
    }

    @objc private func editorCycleSelectionForward() {
        cycleEditorSelection(step: 1)
    }

    @objc private func editorCycleSelectionBack() {
        cycleEditorSelection(step: -1)
    }

    private func cycleEditorSelection(step: Int) {
        let list = allEditorSelections()
        guard !list.isEmpty else { return }
        if let current = editorSelection,
           let index = list.firstIndex(of: current) {
            let next = (index + step + list.count) % list.count
            editorSelection = list[next]
        } else {
            editorSelection = step > 0 ? list.first : list.last
        }
        selectionHaptic.selectionChanged()
        refreshEditorBars()
    }

    @objc private func editorSelectAimed() {
        if let selection = editorObjectNearAim() {
            editorSelection = selection
            sound.play("click", volume: 0.5)
        } else {
            toast("Aucun objet dans le viseur")
        }
        refreshEditorBars()
    }

    @objc private func editorMoveSelected() {
        guard let selection = editorSelection,
              let meta = currentMapMeta else {
            toast("Sélectionne d'abord un objet")
            return
        }
        if case .door = selection {
            toast("Porte non déplaçable — supprime puis replace")
            return
        }
        let type: EditorObjectType
        switch selection {
        case .spawn: type = .spawn
        case .escape: type = .escape
        case .loot: type = .loot
        case .camera: type = .camera
        case .panel: type = .panel
        case .door: type = .door
        }
        let pos = editorObjectPosition(type: type)
        guard meta.bounds.contains(point: pos) else {
            toast("Hors du terrain")
            return
        }
        pushEditorUndo(.objects(currentObjectSnapshot()))
        switch selection {
        case .spawn:
            world.setSpawn(pos)
            if var m = currentMapMeta {
                m.spawnYaw = yaw
                currentMapMeta = m
            }
        case .escape:
            world.setEscapeCenter(pos)
        case .loot(let i):
            if world.loot.indices.contains(i) { world.loot[i].pos = pos }
        case .camera(let i):
            if world.cameras.indices.contains(i) {
                world.cameras[i].pos = pos
            }
        case .panel(let i):
            if world.alarmPanels.indices.contains(i) {
                world.alarmPanels[i].pos = pos
            }
        case .door:
            break   // refusé plus haut
        }
        sound.play("place", volume: 0.6)
        toast("Objet déplacé")
        markEditorDirty()
        refreshEditorBars()
    }

    @objc private func editorDeleteSelected() {
        guard let selection = editorSelection else {
            toast("Sélectionne d'abord un objet")
            return
        }
        switch selection {
        case .spawn, .escape:
            toast("Spawn et fuite sont obligatoires : déplace-les")
            return
        case .loot(let i):
            guard world.loot.indices.contains(i) else { return }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.loot.remove(at: i)
        case .camera(let i):
            guard world.cameras.indices.contains(i) else { return }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.cameras.remove(at: i)
        case .panel(let i):
            guard world.alarmPanels.indices.contains(i) else { return }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.alarmPanels.remove(at: i)
        case .door(let i):
            guard world.doors.indices.contains(i),
                  world.doors[i].isCustom else { return }
            let snapshot = currentObjectSnapshot()
            guard let changes = world.removeEditorDoor(index: i)
            else { return }
            pushEditorUndo(.door(objects: snapshot, voxels: changes))
        }
        editorSelection = nil
        sound.play("break", volume: 0.5)
        toast("Objet supprimé (↩ pour annuler)")
        markEditorDirty()
        refreshEditorBars()
    }

    @objc private func editorRotateForward() { rotateEditorSelection(1) }
    @objc private func editorRotateBack() { rotateEditorSelection(-1) }

    private func rotateEditorSelection(_ step: Float) {
        guard let selection = editorSelection else {
            toast("Sélectionne une caméra, un panneau ou le spawn")
            return
        }
        let delta = step * Float.pi / 12   // 15 degrés
        switch selection {
        case .camera(let i):
            guard world.cameras.indices.contains(i) else { return }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.cameras[i].baseYaw += delta
        case .panel(let i):
            guard world.alarmPanels.indices.contains(i) else { return }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            world.alarmPanels[i].yaw += delta
        case .spawn:
            pushEditorUndo(.objects(currentObjectSnapshot()))
            if var m = currentMapMeta {
                m.spawnYaw += delta
                currentMapMeta = m
            }
        case .door(let i):
            guard world.doors.indices.contains(i),
                  world.doors[i].isCustom else { return }
            pushEditorUndo(.objects(currentObjectSnapshot()))
            if let message = world.cycleEditorDoorSwing(index: i) {
                toast(message)
            }
        case .escape, .loot:
            toast("Cet objet n'a pas d'orientation")
            return
        }
        selectionHaptic.selectionChanged()
        markEditorDirty()
        refreshEditorBars()
    }

    @objc private func editorValueUp() { adjustEditorLootValue(100) }
    @objc private func editorValueDown() { adjustEditorLootValue(-100) }

    private func adjustEditorLootValue(_ delta: Int) {
        guard case .loot(let i) = editorSelection,
              world.loot.indices.contains(i) else {
            toast("Sélectionne un butin pour changer sa valeur")
            return
        }
        pushEditorUndo(.objects(currentObjectSnapshot()))
        world.loot[i].value = min(10000, max(100, world.loot[i].value + delta))
        selectionHaptic.selectionChanged()
        markEditorDirty()
        refreshEditorBars()
    }

    // MARK: Panneaux d'alarme en jeu

    private func panelNearRay(origin: SIMD3<Float>, dir: SIMD3<Float>,
                              maxDist: Float) -> Int? {
        var best: Int? = nil
        var bestDist = maxDist
        for (i, panel) in world.alarmPanels.enumerated() where panel.alive {
            let toPanel = panel.pos - origin
            let along = simd_dot(toPanel, dir)
            guard along > 0, along < bestDist else { continue }
            let closest = origin + dir * along
            if simd_length(panel.pos - closest) < 0.5 {
                best = i
                bestDist = along
            }
        }
        return best
    }

    private func destroyPanel(at index: Int) {
        guard world.alarmPanels.indices.contains(index),
              world.alarmPanels[index].alive else { return }
        world.alarmPanels[index].alive = false
        let pos = world.alarmPanels[index].pos
        for _ in 0..<22 {
            particles.append(Particle(
                pos: pos,
                vel: SIMD3(Float.random(in: -2...2),
                           Float.random(in: -0.5...2.5),
                           Float.random(in: -2...2)),
                life: Float.random(in: 0.5...1.0), maxLife: 1.0, size: 0.08,
                color: Bool.random() ? SIMD4(0.902, 0.180, 0.141, 1)
                                     : SIMD4(1, 0.353, 0, 1),
                gravity: 12))
        }
        if isMission {
            if alarmTriggered {
                timeLeft += 20
                toast("Panneau détruit : +20 s au chrono")
            } else {
                detection = 0
                toast("Panneau d'alarme désactivé")
            }
        } else if isCustom {
            toast("Panneau détruit")
        }
    }

    // MARK: Repères d'édition dans le rendu

    private func editorMarkerBoxes() -> [BoxInstance] {
        var boxes: [BoxInstance] = []
        let orange = SIMD4<Float>(1, 0.353, 0, 1)
        let paper = SIMD4<Float>(0.957, 0.957, 0.941, 1)
        // Spawn : pilier papier + flèche orange dans sa direction.
        boxes.append(BoxInstance(
            center: world.spawn + SIMD3(0, 0.9, 0),
            size: SIMD3(0.18, 1.8, 0.18), yaw: 0, pitch: 0,
            color: paper, emissive: 0.35))
        let spawnYaw = currentMapMeta?.spawnYaw ?? 0
        let spawnDir = forwardVector(yaw: spawnYaw, pitch: 0)
        boxes.append(BoxInstance(
            center: world.spawn + SIMD3(0, 1.55, 0) + spawnDir * 0.55,
            size: SIMD3(0.22, 0.22, 0.9), yaw: spawnYaw, pitch: 0,
            color: orange, emissive: 0.7))
        // Sélection courante : cube fantôme orange.
        if let selection = editorSelection,
           let pos = editorSelectionPosition(selection) {
            var ghost = orange
            ghost.w = 0.28
            boxes.append(BoxInstance(
                center: pos, size: SIMD3(0.95, 0.95, 0.95),
                yaw: 0, pitch: 0, color: ghost, emissive: 0.45))
        }
        // Portes placées : encadrement orange (montants + linteau),
        // pour les repérer même battant confondu avec le mur.
        for door in world.doors where door.isCustom {
            let yC = (Float(door.baseY) + Float(door.height) * 0.5)
                * World.voxelSize
            let h = Float(door.height) * World.voxelSize
            for spanEdge in [Float(door.span0), Float(door.span1 + 1)] {
                let wallC = Float(door.wall0 + door.wall1 + 1) * 0.5
                    * World.voxelSize
                let center = door.axis == .x
                    ? SIMD3<Float>(spanEdge * World.voxelSize, yC, wallC)
                    : SIMD3<Float>(wallC, yC, spanEdge * World.voxelSize)
                boxes.append(BoxInstance(
                    center: center, size: SIMD3(0.07, h, 0.07),
                    yaw: 0, pitch: 0, color: orange, emissive: 0.55))
            }
            let spanC = Float(door.span0 + door.span1 + 1) * 0.5
                * World.voxelSize
            let wallC = Float(door.wall0 + door.wall1 + 1) * 0.5
                * World.voxelSize
            let lintelY = Float(door.baseY + door.height)
                * World.voxelSize
            let lintelCenter = door.axis == .x
                ? SIMD3<Float>(spanC, lintelY, wallC)
                : SIMD3<Float>(wallC, lintelY, spanC)
            let lintelSize = door.axis == .x
                ? SIMD3<Float>(Float(door.width) * World.voxelSize,
                               0.07, 0.07)
                : SIMD3<Float>(0.07, 0.07,
                               Float(door.width) * World.voxelSize)
            boxes.append(BoxInstance(
                center: lintelCenter, size: lintelSize,
                yaw: 0, pitch: 0, color: orange, emissive: 0.55))
        }
        // Pinceau fantôme à la taille choisie.
        if editorTool != .objects, let center = editorBrushCenter() {
            let diameter = Float(EditorBrush.radii[editorBrushIndex] * 2 + 1)
                * World.voxelSize
            var ghost = orange
            ghost.w = 0.30
            boxes.append(BoxInstance(
                center: SIMD3(Float(center.0) + 0.5, Float(center.1) + 0.5,
                              Float(center.2) + 0.5) * World.voxelSize,
                size: SIMD3(diameter, diameter, diameter),
                yaw: 0, pitch: 0, color: ghost, emissive: 0.35))
        }
        // Quadrillage du terrain vide : filets de plan tous les 2 m.
        if let meta = currentMapMeta, meta.source == "vide" {
            var lineColor = paper
            lineColor.w = 0.16
            let b = meta.bounds
            var gx = b.minX
            while gx <= b.maxX {
                boxes.append(BoxInstance(
                    center: SIMD3(Float(gx) * World.voxelSize, World.groundMeters + 0.03,
                                  b.centerMeters.z),
                    size: SIMD3(0.05, 0.06, b.depthMeters),
                    yaw: 0, pitch: 0, color: lineColor, emissive: 0.1))
                gx += 20
            }
            var gz = b.minZ
            while gz <= b.maxZ {
                boxes.append(BoxInstance(
                    center: SIMD3(b.centerMeters.x, World.groundMeters + 0.03,
                                  Float(gz) * World.voxelSize),
                    size: SIMD3(b.widthMeters, 0.06, 0.05),
                    yaw: 0, pitch: 0, color: lineColor, emissive: 0.1))
                gz += 20
            }
        }
        return boxes
    }

    // MARK: - Créateur de map : menu, réglages, test, retour

    @objc private func editorMenuTapped() {
        openEditorMenu()
    }

    private func openEditorMenu() {
        guard screen == .editor else { return }
        finishEditorStroke()
        editorActionHeld = false
        editorMenuOpen = true
        sound.play("click", volume: 0.6)
        refreshEditorMenu()
        editorMenuView.isHidden = false
    }

    private func closeEditorMenu() {
        editorMenuOpen = false
        editorMenuView.isHidden = true
    }

    private func refreshEditorMenu() {
        guard let meta = currentMapMeta,
              let validation = currentValidation() else { return }
        let lightName = meta.daylight > 0.8 ? "Jour"
            : (meta.daylight > 0.35 ? "Crépuscule" : "Nuit")
        editorSettingsLabel.text = planText(
            "Butin requis : \(meta.requiredLoot) / \(world.loot.count)\n"
            + "Chrono alarme : \(Int(meta.timeLimit)) s\n"
            + "Lumière : \(lightName)  |  \(world.cameras.count) caméra(s), "
            + "\(world.alarmPanels.count) panneau(x), "
            + "\(world.doors.filter { $0.isCustom }.count) porte(s)")
        var lines: [String] = []
        if validation.errors.isEmpty {
            lines.append("✓ Prête à tester en mission.")
        } else {
            lines += validation.errors.map { "✕ \($0)" }
        }
        lines += validation.warnings.map { "! \($0)" }
        editorValidationLabel.text = planText(lines.joined(separator: "\n"))
        editorValidationLabel.textColor = validation.errors.isEmpty
            ? PlanPalette.paper : PlanPalette.alert
        editorTestMissionButton.isEnabled = validation.canPlayMission
        editorTestSandboxButton.isEnabled = validation.canPlaySandbox
    }

    @objc private func editorResumeTapped() {
        sound.play("click", volume: 0.6)
        closeEditorMenu()
    }

    @objc private func editorSaveTapped() {
        saveCurrentMap(showToast: true)
        refreshEditorMenu()
    }

    @objc private func editorExitToListTapped() {
        saveCurrentMap(showToast: false)
        editorSnapshotData = nil
        editorMenuOpen = false
        editorUndoStack.removeAll()
        editorRedoStack.removeAll()
        sound.play("click", volume: 0.6)
        showScreen(.mapList)
    }

    @objc private func editorRequiredUp() { adjustEditorRequired(1) }
    @objc private func editorRequiredDown() { adjustEditorRequired(-1) }

    private func adjustEditorRequired(_ delta: Int) {
        guard var meta = currentMapMeta else { return }
        pushEditorUndo(.objects(currentObjectSnapshot()))
        meta.requiredLoot = min(max(1, meta.requiredLoot + delta),
                                max(1, world.loot.count))
        currentMapMeta = meta
        markEditorDirty()
        refreshEditorMenu()
    }

    @objc private func editorTimeCycle() {
        guard var meta = currentMapMeta else { return }
        pushEditorUndo(.objects(currentObjectSnapshot()))
        let choices: [Float] = [60, 90, 120, 180]
        let index = choices.firstIndex(of: meta.timeLimit) ?? 1
        meta.timeLimit = choices[(index + 1) % choices.count]
        currentMapMeta = meta
        markEditorDirty()
        refreshEditorMenu()
    }

    @objc private func editorLightCycle() {
        guard var meta = currentMapMeta else { return }
        pushEditorUndo(.objects(currentObjectSnapshot()))
        if meta.daylight > 0.8 {
            meta.daylight = 0.55
        } else if meta.daylight > 0.35 {
            meta.daylight = 0.15
        } else {
            meta.daylight = 1
        }
        currentMapMeta = meta
        daylight = meta.daylight
        markEditorDirty()
        refreshEditorMenu()
    }

    @objc private func editorTestMissionTapped() {
        startCustomTest(mission: true)
    }

    @objc private func editorTestSandboxTapped() {
        startCustomTest(mission: false)
    }

    /// Test immédiat : sauvegarde, instantané intact en mémoire, puis
    /// partie normale (alarmes/caméras/chrono/fuite en mission, tout
    /// débloqué en sandbox). Le retour édition recharge l'instantané.
    private func startCustomTest(mission: Bool) {
        guard let validation = currentValidation() else { return }
        if mission && !validation.canPlayMission {
            toast("Corrige les erreurs de validation d'abord")
            refreshEditorMenu()
            return
        }
        if !mission && !validation.canPlaySandbox {
            toast("Spawn/fuite à corriger avant de tester")
            refreshEditorMenu()
            return
        }
        saveCurrentMap(showToast: false)
        guard let snapshot = encodeCurrentMapData() else {
            toast("Échec de préparation du test")
            return
        }
        editorSnapshotData = snapshot
        editorSavedCamPos = editorCamPos
        editorSavedYaw = yaw
        editorSavedPitch = pitch
        closeEditorMenu()
        startGame(mode: mission ? .customMission : .customSandbox)
        toast(mission
              ? "Test mission — pause pour revenir à l'édition"
              : "Test sandbox — pause pour revenir à l'édition")
    }

    @objc private func returnToEditorTapped() {
        guard isCustom, let snapshot = editorSnapshotData else { return }
        guard decodeMapData(snapshot) else {
            toast("Retour édition impossible")
            return
        }
        sound.play("click", volume: 0.6)
        sound.stopMusic()
        particles.removeAll(); charges.removeAll(); rockets.removeAll()
        rubbleChunks.removeAll(); pendingDeposits.removeAll()
        alarmTriggered = false
        detection = 0
        health = 100
        actionHeld = false
        mode = .customSandbox
        mission = nil
        editorCamPos = editorSavedCamPos
        yaw = editorSavedYaw
        pitch = editorSavedPitch
        editorMenuOpen = false
        showScreen(.editor)
        refreshEditorBars()
        refreshEditorStatus()
        toast("Retour édition — map intacte, test non conservé")
    }

}

// MARK: - Campagne Cap-Saphir (intégration)

extension GameViewController {

    func buildCampaignUI() {
        pcView = CampaignPCView(store: campaign)
        pcView.translatesAutoresizingMaskIntoConstraints = false
        pcView.isHidden = true
        view.addSubview(pcView)
        loadingView = CampaignLoadingView()
        loadingView.translatesAutoresizingMaskIntoConstraints = false
        loadingView.isHidden = true
        view.addSubview(loadingView)
        NSLayoutConstraint.activate([
            pcView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pcView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pcView.topAnchor.constraint(equalTo: view.topAnchor),
            pcView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            loadingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            loadingView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            loadingView.topAnchor.constraint(equalTo: view.topAnchor),
            loadingView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        pcView.onClose = { [weak self] in
            self?.sound.play("click", volume: 0.6)
            self?.showScreen(.playing)
        }
        pcView.onMarkMailRead = { [weak self] id in
            self?.campaign.update { state in
                if !state.readMails.contains(id) {
                    state.readMails.append(id)
                }
            }
        }
        pcView.onAcceptContract = { [weak self] contract in
            guard let self = self else { return }
            self.sound.play("success", volume: 0.7)
            self.startCampaign(
                mode: .contract(id: contract.id),
                title: "Contrat \(contract.number) — \(contract.title)",
                objective: contract.objectiveLines.first ?? contract.place)
        }
        pcView.onBuy = { [weak self] item in
            self?.orderCampaignItemOnline(item)
        }
        physicalShopView = PhysicalShopView(store: campaign)
        physicalShopView.translatesAutoresizingMaskIntoConstraints = false
        physicalShopView.isHidden = true
        view.addSubview(physicalShopView)
        NSLayoutConstraint.activate([
            physicalShopView.leadingAnchor.constraint(
                equalTo: view.leadingAnchor),
            physicalShopView.trailingAnchor.constraint(
                equalTo: view.trailingAnchor),
            physicalShopView.topAnchor.constraint(
                equalTo: view.topAnchor),
            physicalShopView.bottomAnchor.constraint(
                equalTo: view.bottomAnchor)
        ])
        physicalShopView.onClose = { [weak self] in
            self?.sound.play("click", volume: 0.6)
            self?.showScreen(.playing)
        }
        physicalShopView.onBuyItem = { [weak self] item in
            self?.buyCampaignItem(item)
        }
        physicalShopView.onBuyVehicle = { [weak self] vehicle in
            self?.buyDealerVehicle(vehicle)
        }
        pcView.onBuyProperty = { [weak self] property in
            self?.buyProperty(property)
        }
        pcView.onMapAction = { [weak self] action in
            guard let self = self else { return }
            switch action {
            case "barrages": self.clearBarragesTapped()
            case "repair": self.repairPropertyTapped()
            case "chunks": self.repairChunksTapped()
            case "export": self.exportSaveTapped()
            case "import": self.importSaveTapped()
            case "gamecenter": self.gameCenterTapped()
            case "cloud-save": self.cloudSaveTapped()
            case "cloud-load": self.cloudLoadTapped()
            case "clear-cache": self.clearCacheTapped()
            default: self.resetMapTapped()
            }
        }
        pcView.onOpenSpecialMaps = { [weak self] in
            guard let self = self else { return }
            self.saveCampaignDelta()
            self.currentContract = nil
            self.objectiveOverride = nil
            self.mode = .sandbox
            self.mission = nil
            if self.devBlankMapActive {
                self.world.buildDevBlankMap()
                self.playerPos = self.world.spawn
            } else {
                self.world.buildVilla(variant: 0)
            }
            self.daylight = 0.78
            self.showScreen(.mapList)
        }
        pcView.onOpenOpenWorld = { [weak self] in
            self?.startCampaign(mode: .openWorld, title: "Cap-Saphir",
                                objective: "Ville persistante")
        }

        interactPromptButton = makeButton("Utiliser PC", size: 13,
                                          primary: true, marker: false,
                                          scale: hudScale)
        interactPromptButton.addTarget(
            self, action: #selector(interactPromptTapped),
            for: .touchUpInside)
        interactPromptButton.isHidden = true
        interactPromptButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(interactPromptButton)
        hudElements.append(interactPromptButton)
        alertLabel = makeLabel("", size: 15, weight: .black,
                               color: PlanPalette.alert, scale: hudScale)
        alertLabel.numberOfLines = 1
        styleTag(alertLabel, border: PlanPalette.alert)
        alertLabel.isHidden = true
        alertLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(alertLabel)
        hudElements.append(alertLabel)
        NSLayoutConstraint.activate([
            interactPromptButton.centerXAnchor.constraint(
                equalTo: view.centerXAnchor),
            interactPromptButton.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: -132 * hudScale),
            interactPromptButton.widthAnchor.constraint(
                equalToConstant: 240 * hudScale),
            interactPromptButton.heightAnchor.constraint(
                equalToConstant: 48 * hudScale),
            alertLabel.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -12),
            alertLabel.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor,
                constant: 42 * hudScale),
            alertLabel.heightAnchor.constraint(
                equalToConstant: 28 * hudScale)
        ])
    }

    func loadingTitleFor(_ mode: GameMode) -> String {
        switch mode {
        case .hub: return activeProperty().title
        case .contract(let id):
            return CampaignCatalog.contract(id)?.title ?? "Contrat"
        case .openWorld: return "Cap-Saphir"
        case .transition: return "Corniche de Cap-Saphir"
        default: return "VoxelMouche"
        }
    }

    func campaignBriefingToast() -> String {
        if devBlankMapActive {
            return "Map dev vide — grille fixe 2 m, "
                + "restauration dans l'éditeur dev"
        }
        switch mode {
        case .hub:
            let unread = CampaignCatalog.visibleMails(
                state: campaign.state)
                .filter { !campaign.state.readMails.contains($0.id) }.count
            return unread > 0
                ? "\(activeProperty().title) — \(unread) mail(s) sur le PC"
                : "\(activeProperty().title) — approche le PC"
        case .contract:
            return currentContract?.briefing ?? "Contrat accepté"
        case .openWorld:
            return "Cap-Saphir — la ville retient tout"
        case .transition:
            return "Nora : « Regarde, Sacha. Cap-Saphir. »"
        default: return ""
        }
    }

    // MARK: Pipeline de chargement

    /// Téléportation campagne : jamais de coupure brutale. Étapes
    /// réelles avancées une par frame sous l'écran Plan de casse :
    /// sauvegarde delta → déchargement complet CPU/GPU → génération
    /// → véhicules/objectifs → préchauffage → spawn en fondu.
    func startCampaign(mode newMode: GameMode, title: String,
                       objective: String) {
        sound.start(); sound.startMusic(); sound.startAmbience()
        actionHeld = false
        gasHeld = false; brakeHeld = false; handbrakeHeld = false
        loadingTitle = title
        loadingObjective = objective
        loadingStepIndex = 0
        loadingProfile = []
        loadingStartedAt = CFAbsoluteTimeGetCurrent()
        loadingUploadWaitStartedAt = 0
        world.uploadBudgetBricks = 1024
        let previousCampaign = isCampaign
        loadingSteps = [
            ("Sauvegarde du delta QG / ville", { [weak self] in
                guard let self = self else { return }
                if previousCampaign { self.saveCampaignDelta() }
                self.syncAmmoToInventory()
                self.campaign.save()
            }),
            ("Déchargement complet des briques et du GPU", { [weak self] in
                guard let self = self else { return }
                self.exitVehicleState()
                self.particles.removeAll(); self.charges.removeAll()
                self.rockets.removeAll(); self.rubbleChunks.removeAll()
                self.pendingDeposits.removeAll()
                self.voxelBodies.removeAll(); self.bloodTrail.removeAll()
                self.world.unloadAll()
                self.renderer?.unloadWorldGPU()
            }),
            ("Génération de la map et des véhicules", { [weak self] in
                guard let self = self else { return }
                self.startGame(mode: newMode)
                // startGame affiche le jeu : on recouvre jusqu'au
                // spawn pour garder le pipeline visible et monotone.
                self.showScreen(.loading)
                self.view.bringSubviewToFront(self.loadingView)
            }),
            ("Objectifs, caméras et alerte", { [weak self] in
                guard let self = self else { return }
                self.updateObjectiveLabel()
                self.refreshCampaignHUD()
            }),
            ("Zone proche du spawn", { [weak self] in
                guard let self = self else { return }
                // Pas de markAllDirty : le builder a déjà marqué
                // ses briques, l'upload est trié par distance.
                self.world.uploadFocus = self.world.spawn
                self.world.uploadBudgetBricks = 1024
            }),
            ("Placement au spawn", { [weak self] in
                guard let self = self else { return }
                self.playerPos = self.world.spawn
                // Le lointain finit en arrière-plan, budget
                // réduit pour protéger le frame.
                self.world.uploadBudgetBricks = 256
                self.schedulePristineCacheWrite()
                self.showScreen(.playing)
                self.toast(self.campaignBriefingToast())
            })
        ]
        loadingView.show(title: title, objective: objective,
                         step: loadingSteps[0].label, progress: 0)
        showScreen(.loading)
        view.bringSubviewToFront(loadingView)
    }

    func advanceLoadingPipeline() {
        guard loadingStepIndex < loadingSteps.count else {
            showScreen(.playing)
            return
        }
        let step = loadingSteps[loadingStepIndex]
        // Spawn dès que la zone proche (104 m, distance de vue) est uploadée :
        // aucun bâtiment invisible près du spawn, mais la ville
        // lointaine finit en arrière-plan au lieu de bloquer.
        if step.label == "Placement au spawn"
            && world.hasPendingNearUpload(radius: 104) {
            if loadingUploadWaitStartedAt == 0 {
                loadingUploadWaitStartedAt =
                    CFAbsoluteTimeGetCurrent()
            }
            let waited = CFAbsoluteTimeGetCurrent()
                - loadingStartedAt
            loadingView.show(
                title: loadingTitle, objective: loadingObjective,
                step: "Upload zone proche — "
                    + "\(world.pendingUploadBrickCount) briques "
                    + "restantes · \(String(format: "%.1f", waited)) s",
                progress: 0.92)
            return
        }
        if step.label == "Placement au spawn",
           loadingUploadWaitStartedAt > 0 {
            loadingProfile.append((
                "Upload zone proche",
                CFAbsoluteTimeGetCurrent()
                    - loadingUploadWaitStartedAt))
            loadingUploadWaitStartedAt = 0
        }
        loadingView.show(
            title: loadingTitle, objective: loadingObjective,
            step: step.label,
            progress: Float(loadingStepIndex)
                / Float(max(1, loadingSteps.count)))
        let stepStart = CFAbsoluteTimeGetCurrent()
        step.work()
        loadingProfile.append((
            step.label, CFAbsoluteTimeGetCurrent() - stepStart))
        loadingStepIndex += 1
        if loadingStepIndex >= loadingSteps.count {
            loadingSteps = []
            if screen == .loading { showScreen(.playing) }
        }
    }

    func loadingDevLine() -> String {
        let total = loadingProfile.reduce(0) { $0 + $1.seconds }
        let steps = loadingProfile.map {
            "\($0.label) \(String(format: "%.2f", $0.seconds))s"
        }.joined(separator: " · ")
        return "\n chargement \(String(format: "%.2f", total)) s"
            + (steps.isEmpty ? "" : " : " + steps)
            + "\n upload restant \(world.pendingUploadBrickCount)"
            + " briques · chunks modifiés "
            + "\(world.modifiedChunks().count)"
            + "\n chunks streamés générés "
            + "\(world.generatedStreamChunks.count)/"
            + "\(StreamWorld.streamChunkCount)"
            + " · évincées \(world.evictedBrickCount)"
            + "\n stockage \(UserStorage.formattedSize)"
            + " · \(GameCenterService.shared.statusText)"
    }

    /// Cache pristine + hashes écrits après le spawn, en
    /// arrière-plan sur snapshot CoW : le premier chargement
    /// paie la génération, les suivants lisent les hashes et
    /// la réparation par chunk lit le cache.
    func schedulePristineCacheWrite() {
        guard !devBlankMapActive,
              let snapshot = pristineSnapshotForCache,
              !pristineCacheKind.isEmpty else { return }
        pristineSnapshotForCache = nil
        let kind = pristineCacheKind
        let trophies = campaign.state.trophies
        let hashes = pristineHashes
        DispatchQueue.global(qos: .utility).async {
            guard !UserStorage.devBlankMapActive else { return }
            let cacheURL = UserStorage.pristineCacheURL(
                kind: kind, trophies: trophies)
            if !FileManager.default.fileExists(
                atPath: cacheURL.path) {
                let data = World.encodePristineCache(snapshot)
                try? data.write(to: cacheURL, options: .atomic)
            }
            let hashesURL = UserStorage.pristineHashesURL(
                kind: kind, trophies: trophies)
            if !hashes.isEmpty,
               !FileManager.default.fileExists(
                atPath: hashesURL.path) {
                var data = Data()
                data.reserveCapacity(hashes.count * 2)
                for hash in hashes {
                    var value = hash.littleEndian
                    withUnsafeBytes(of: &value) {
                        data.append(contentsOf: $0)
                    }
                }
                try? data.write(to: hashesURL, options: .atomic)
            }
        }
    }

    func loadPristineHashes(kind: String) -> [UInt16]? {
        let url = UserStorage.pristineHashesURL(
            kind: kind, trophies: campaign.state.trophies)
        guard let data = try? Data(contentsOf: url),
              data.count == World.brickCount * 2 else {
            return nil
        }
        return data.withUnsafeBytes { raw in
            (0..<World.brickCount).map {
                UInt16(littleEndian: raw.loadUnaligned(
                    fromByteOffset: $0 * 2, as: UInt16.self))
            }
        }
    }

    /// Capture pristine : hashes depuis le cache disque si
    /// présent, sinon calcul optimisé ; snapshot CoW pour le
    /// cache réparation ; delta appliqué puis suivi activé.
    func capturePristineAndApplyDelta(kind: String,
                                      cacheKind: String? = nil) {
        pristineKind = kind
        pristineCacheKind = cacheKind ?? kind
        world.finalizeWaterBodies()
        pristineSnapshotForCache = world.capturePristineSnapshot()
        pristineHashes = loadPristineHashes(kind: pristineCacheKind)
            ?? world.brickHashes()
        if let delta = loadDelta(kind: kind) {
            if kind == "openworld"
                && !campaign.state.flags.contains("literal-map-v32") {
                // Migration plan littéral, une fois : dégâts
                // remappés par quartier, ancien delta archivé
                // .pre-literal, deltas chunk streamés archivés
                // (bâtiments régénérés, noms loot conservés).
                // Progression/cash/propriétés intacts.
                if world.applyDelta(delta, literalRemap: true) {
                    let url = deltaURL(kind: kind)
                    let archive = url
                        .appendingPathExtension("pre-literal")
                    try? FileManager.default.removeItem(at: archive)
                    try? delta.write(to: archive, options: .atomic)
                    if let names = try? FileManager.default
                        .contentsOfDirectory(
                            atPath: UserStorage.saves.path) {
                        for name in names
                        where name.hasPrefix("chunk-openworld-")
                            && name.hasSuffix(".bin") {
                            let chunkURL = UserStorage.saves
                                .appendingPathComponent(name)
                            let chunkArchive = chunkURL
                                .appendingPathExtension("pre-literal")
                            try? FileManager.default
                                .removeItem(at: chunkArchive)
                            try? FileManager.default.moveItem(
                                at: chunkURL, to: chunkArchive)
                        }
                    }
                    campaign.update { state in
                        if !state.flags.contains("literal-map-v32") {
                            state.flags.append("literal-map-v32")
                        }
                    }
                }
            } else {
                _ = world.applyDelta(delta)
            }
        } else if kind == "openworld"
            && !campaign.state.flags.contains("literal-map-v32") {
            campaign.update { state in
                state.flags.append("literal-map-v32")
            }
        }
        if kind == "openworld" {
            migrateLegacyHubDeltas()
            // État réel des battants (ouvert/fermé/détruit)
            // reconstruit depuis la grille après delta.
            world.reconstructDoorsFromGrid(
                includeEstate: true, includeProperties: true,
                custom: [])
        }
        world.beginPristineTracking(
            seed: world.lastAppliedDeltaBrickIndices)
    }

    /// Migration monde unifié : les deltas des anciens hubs
    /// séparés (delta-hub.bin, delta-hub-<propriété>.bin) sont
    /// appliqués une fois sur la map 1920×1536, translatés
    /// vers le site réel de chaque propriété, véhicules
    /// fusionnés par nom, puis écrits dans le delta open
    /// world et archivés en .migrated (jamais supprimés sans
    /// copie, jamais réappliqués). Le ravage de la villa et
    /// la progression sont conservés.
    func migrateLegacyHubDeltas() {
        var migrated: [URL] = []
        for property in CampaignCatalog.properties {
            let legacyKind = property.id == "hangar"
                ? "hub" : "hub-\(property.id)"
            // Déjà migré et archivé : l'ancien fichier racine ne
            // doit plus jamais être recopié ni réappliqué (il
            // faisait survivre le ravage d'avant la mise à jour
            // à chaque reset). L'archive canonique fait foi.
            let archive = UserStorage
                .deltaCanonicalURL(kind: legacyKind)
                .appendingPathExtension("migrated")
            if FileManager.default.fileExists(
                atPath: archive.path) {
                try? FileManager.default.removeItem(
                    at: UserStorage.deltaLegacyURL(
                        kind: legacyKind))
                continue
            }
            let url = deltaURL(kind: legacyKind)
            guard let data = try? Data(contentsOf: url) else {
                continue
            }
            let offset = World.hqSite(id: property.id)
                .legacyBrickOffset
            if world.applyDelta(
                data, brickOffset: offset, mergeVehicles: true,
                accumulateAppliedIndices: true) {
                migrated.append(url)
            }
        }
        guard !migrated.isEmpty else { return }
        // Écriture immédiate du delta unifié avant archivage :
        // si l'app est tuée ici, le ravage est déjà dans
        // delta-openworld.bin.
        world.beginPristineTracking(
            seed: world.lastAppliedDeltaBrickIndices)
        let data = world.encodeDelta(
            pristineHashes: pristineHashes)
        try? data.write(to: deltaURL(kind: "openworld"),
                        options: .atomic)
        for url in migrated {
            let archive = url.appendingPathExtension("migrated")
            try? FileManager.default.removeItem(at: archive)
            try? FileManager.default.moveItem(at: url, to: archive)
        }
        // Archive canonique en place : l'ancien fichier racine
        // peut partir, sinon `migrate` le recopierait et la
        // migration se réappliquerait à chaque chargement.
        for property in CampaignCatalog.properties {
            let legacyKind = property.id == "hangar"
                ? "hub" : "hub-\(property.id)"
            let archive = UserStorage
                .deltaCanonicalURL(kind: legacyKind)
                .appendingPathExtension("migrated")
            if FileManager.default.fileExists(
                atPath: archive.path) {
                try? FileManager.default.removeItem(
                    at: UserStorage.deltaLegacyURL(
                        kind: legacyKind))
            }
        }
    }

    // MARK: Préparation des modes campagne

    func prepareCampaignWorld(_ newMode: GameMode) {
        // Histoire : aucun matériau de construction dans la hotbar.
        slots = [.sledge, .torch, .knife, .pistol, .revolver,
                 .autoPistol, .charge, .rocket]
        chargeAmmo = campaign.state.inventory["charge"] ?? 0
        rocketAmmo = campaign.state.inventory["rocket"] ?? 0
        bulletAmmo = campaign.state.inventory["bullet"] ?? 24
        if campaign.state.hasUpgrade("armor") { health = 150 }
        if preserveAlertOnLoad {
            preserveAlertOnLoad = false
            policeLastContactAge = max(policeLastContactAge, 3)
            policeSearchTimer = policeSearchDuration(
                level: alertLevel)
        } else {
            alertLevel = 0; alertHeat = 0
            policeLastKnownPos = nil
            policeLastContactAge = 999
            policeSearchTimer = 0
        }
        policeSpawnTimer = 0
        temporaryBarrages.removeAll()
        barrageCooldown = 0
        pendingSpawnYaw = 0
        if devBlankMapActive {
            // Aucun mode officiel ne régénère l'ancienne map :
            // hub, contrat, open world et transition tombent
            // tous sur la map vide locale. Aucune tentative de
            // contrat n'est comptée, progression intacte.
            currentContract = nil
            mission = nil
            contractObjectives = []
            objectiveIndex = 0
            alertLevel = 0; alertHeat = 0
            alarmTriggered = false
            daylight = 0.78
            // Slots/munitions campagne déjà posés ci-dessus :
            // aucun matériau, aucun illimité en mode campagne.
            pristineKind = ""
            pristineHashes = []
            pristineCacheKind = ""
            pristineSnapshotForCache = nil
            persistedStreamChunks = []
            world.buildDevBlankMap()
            world.simulationRect = nil
            chunkWindow.recenter(player: world.spawn)
            objectiveOverride =
                "Map dev vide · grille fixe 2 m · Pause = éditeur dev"
            return
        }
        switch newMode {
        case .hub:
            currentContract = nil
            mission = nil
            contractObjectives = []
            daylight = 0.78
            let hq = activeProperty()
            // Monde unifié : le QG est dans la map 1920×1536,
            // spawn au site réel de la propriété, quartiers et
            // commerces accessibles à pied ou en voiture, sans
            // téléportation. Même delta que l'open world.
            world.buildCapSaphirOpenWorld(
                trophies: campaign.state.trophies, hqID: hq.id)
            capturePristineAndApplyDelta(
                kind: "openworld",
                cacheKind: "openworld-\(hq.id)")
            chunkWindow.recenter(player: world.spawn)
            persistedStreamChunks = []
            world.simulationRect = chunkWindow.activeRect
            _ = world.updateChunkResidency(
                ring: chunkWindow.ringRect,
                restoreBudget: 0, evictBudget: 768)
            residencyTimer = 0.05
            respawnDealerVehiclesIfMissing()
            objectiveOverride = "\(hq.title) · QG · Utiliser le PC"
            pendingSpawnYaw = -1.57
        case .contract(let id):
            guard let contract = CampaignCatalog.contract(id) else {
                mission = nil
                return
            }
            currentContract = contract
            daylight = contract.daylight
            mission = MissionDef(
                title: contract.title, subtitle: contract.summary,
                requiredLoot: contract.requiredLoot,
                timeLimit: contract.timeLimit,
                cameraCount: 99, variant: 0,
                daylight: contract.daylight,
                rewardText: contract.trophy)
            timeLeft = contract.timeLimit
            switch id {
            case "c01":
                world.buildContract01()
                if chargeAmmo < 2 { chargeAmmo = 2 }
            case "c02": world.buildContract02()
            case "c03": world.buildContract03Villa()
            case "c04": world.buildContract04()
            case "c05":
                world.buildHangarCotier(
                    trophies: campaign.state.trophies, encircled: true)
            default: world.buildContract01()
            }
            pristineKind = ""
            pristineHashes = []
            pristineCacheKind = ""
            pristineSnapshotForCache = nil
            world.endPristineTracking()
            contractObjectives = objectives(for: contract)
            objectiveIndex = 0
            objectiveBaseLoot = 0
            attemptStartTime = elapsed
            attemptID = "\(id)-\(UUID().uuidString)"
            campaign.update { state in
                state.attempts[id, default: 0] += 1
                if state.state(of: contract) != .completed {
                    state.contractStates[id] =
                        ContractState.accepted.rawValue
                }
            }
            objectiveOverride = contractObjectives.first?.title
            if id == "c05" {
                alarmTriggered = true
                alertLevel = 3
                alertHeat = 3
            }
        case .openWorld:
            currentContract = nil
            mission = nil
            let act = min(max(0, campaign.state.actIndex),
                          CampaignCatalog.acts.count)
            daylight = act == 1
                && campaign.state.actObjectiveIndex == 3 ? 0.15 : 0.78
            world.buildCapSaphirOpenWorld(
                trophies: campaign.state.trophies,
                hqID: campaign.state.activeHQ)
            // Entrée open world au portail ouest de l'île villa ;
            // le PC, lui, est au QG actif dans la même map.
            world.setSpawn(SIMD3(872, World.groundMeters, 745))
            capturePristineAndApplyDelta(
                kind: "openworld",
                cacheKind: "openworld-\(campaign.state.activeHQ)")
            contractObjectives = act < CampaignCatalog.acts.count
                ? CampaignCatalog.acts[act].objectives
                : CampaignCatalog.epilogueObjectives
            objectiveIndex = min(
                max(0, campaign.state.actObjectiveIndex),
                max(0, contractObjectives.count - 1))
            objectiveBaseLoot = 0
            chunkWindow = ChunkWindow(centerX: 0, centerZ: 1)
            persistedStreamChunks = []
            world.simulationRect = chunkWindow.activeRect
            // Éviction différée hors anneau 5×5 : premier pas
            // borné ici, convergence en arrière-plan par le
            // timer de résidence. Le spawn n'attend pas la
            // ville entière.
            _ = world.updateChunkResidency(
                ring: chunkWindow.ringRect,
                restoreBudget: 0, evictBudget: 768)
            residencyTimer = 0.05
            respawnDealerVehiclesIfMissing()
            objectiveOverride = currentObjectiveTitle()
        case .transition:
            currentContract = nil
            mission = nil
            daylight = 0.82
            world.buildCornicheTransition()
            pristineKind = ""
            pristineHashes = []
            pristineCacheKind = ""
            pristineSnapshotForCache = nil
            world.endPristineTracking()
            contractObjectives = [
                CampaignObjective(
                    id: "transition-skyline",
                    title: "Rejoindre le belvédère face à Cap-Saphir",
                    kind: .reach, target: SIMD3(140, 3.3, 60), radius: 6)
            ]
            objectiveIndex = 0
            objectiveOverride = contractObjectives.first?.title
            pendingSpawnYaw = 1.57
        default:
            break
        }
    }

    func objectives(for contract: ContractDef) -> [CampaignObjective] {
        switch contract.id {
        case "c01":
            return [
                CampaignObjective(id: "c01-coffre",
                    title: "Ouvrir le coffre rouillé",
                    kind: .interact, target: SIMD3(68, 4.2, 55.8),
                    radius: 3.4),
                CampaignObjective(id: "c01-cabane",
                    title: "Déblayer la cabane condamnée",
                    kind: .destroy, target: SIMD3(68, 4.2, 64),
                    radius: 5, voxel: (680, 42, 640)),
                CampaignObjective(id: "c01-indice",
                    title: "Récupérer l'indice Zénith BTP",
                    kind: .collect, target: SIMD3(68, 4.6, 58),
                    radius: 3, lootName: "Indice Zénith BTP"),
                CampaignObjective(id: "c01-fuite",
                    title: "Fuir en van par la route côtière",
                    kind: .escape, target: SIMD3(79, 3.3, 73), radius: 4)
            ]
        case "c02":
            return [
                CampaignObjective(id: "c02-alarme",
                    title: "Couper le panneau d'alarme",
                    kind: .destroy, target: SIMD3(68.7, 5, 67.9),
                    radius: 4, voxel: (687, 46, 679)),
                CampaignObjective(id: "c02-caisses",
                    title: "Récupérer les deux caisses",
                    kind: .collect, target: SIMD3(69, 4.6, 51),
                    radius: 8, count: 2),
                CampaignObjective(id: "c02-fuite",
                    title: "Fuir avant la fin du chrono",
                    kind: .escape, target: SIMD3(68, 3.3, 79), radius: 4)
            ]
        case "c03":
            return [
                CampaignObjective(id: "c03-tableaux",
                    title: "Voler 3 tableaux de Krol",
                    kind: .collect, target: SIMD3(80, 4.8, 48),
                    radius: 10, count: 3),
                CampaignObjective(id: "c03-bibliotheque",
                    title: "Trouver le passage de la bibliothèque",
                    kind: .interact, target: SIMD3(74, 4.1, 49.4),
                    radius: 2.5),
                CampaignObjective(id: "c03-disque",
                    title: "Prendre le disque dur chiffré",
                    kind: .collect, target: SIMD3(88.8, 1.2, 58),
                    radius: 3, lootName: "Disque dur chiffré"),
                CampaignObjective(id: "c03-fuite",
                    title: "Fuir par le bateau ou le portail",
                    kind: .escape, target: SIMD3(94, 4.3, 114), radius: 4)
            ]
        case "c04":
            return [
                CampaignObjective(id: "c04-relais",
                    title: "Détruire le relais Zénith",
                    kind: .destroy, target: SIMD3(71.6, 5, 29.6),
                    radius: 6, voxel: (701, 40, 281)),
                CampaignObjective(id: "c04-cargaison",
                    title: "Neutraliser la cargaison truquée",
                    kind: .destroy, target: SIMD3(83.7, 4.6, 54.7),
                    radius: 6, voxel: (837, 40, 547)),
                CampaignObjective(id: "c04-preuve",
                    title: "Récupérer la preuve de cargaison",
                    kind: .collect, target: SIMD3(83.7, 4.4, 56.4),
                    radius: 3, lootName: "Preuve de cargaison"),
                CampaignObjective(id: "c04-fuite",
                    title: "Fuir par la corniche",
                    kind: .escape, target: SIMD3(74, 3.3, 73.5), radius: 4)
            ]
        case "c05":
            return [
                CampaignObjective(id: "c05-disque",
                    title: "Récupérer le disque dur",
                    kind: .collect, target: SIMD3(38, 4.4, 45),
                    radius: 3, lootName: "Disque dur chiffré"),
                CampaignObjective(id: "c05-fuite",
                    title: "Forcer le barrage ou fuir par le ponton",
                    kind: .escape, target: SIMD3(48, 3.6, 112), radius: 5)
            ]
        default:
            return []
        }
    }

    func currentObjective() -> CampaignObjective? {
        guard contractObjectives.indices.contains(objectiveIndex)
        else { return nil }
        return contractObjectives[objectiveIndex]
    }

    func currentObjectiveTitle() -> String {
        if mode == .openWorld {
            let act = campaign.state.actIndex
            let actTitle = act < CampaignCatalog.acts.count
                ? CampaignCatalog.acts[act].title
                : "Épilogue — ville ouverte"
            return "\(actTitle) · \(currentObjective()?.title ?? "Sandbox libre")"
        }
        return currentObjective()?.title ?? objectiveOverride ?? ""
    }

    // MARK: Delta hub / open world

    func deltaURL(kind: String) -> URL {
        UserStorage.deltaURL(kind: kind)
    }

    func loadDelta(kind: String) -> Data? {
        try? Data(contentsOf: deltaURL(kind: kind))
    }

    func saveCampaignDelta() {
        // Map dev vide : aucun delta officiel recréé.
        guard !devBlankMapActive else { return }
        if suppressNextDeltaSave {
            suppressNextDeltaSave = false
            return
        }
        removeTemporaryBarrages()
        // Morceaux en vol posés dans la grille avant encodage :
        // aucune masse perdue dans le delta.
        settleAllVoxelBodies()
        guard pristineKind == "openworld",
              !pristineHashes.isEmpty else { return }
        let kind = pristineKind
        if kind == "openworld" { persistModifiedStreamChunks() }
        let data = world.encodeDelta(pristineHashes: pristineHashes)
        let url = deltaURL(kind: kind)
        // Écriture synchrone atomique : aucune course avec la
        // suppression réparation ni perte si l'app est tuée.
        try? data.write(to: url, options: .atomic)
    }

    // MARK: Streaming map énorme

    /// Un tick de streaming (0,12 s) : génère le chunk streamé
    /// non généré le plus proche dans l'anneau, persiste un
    /// chunk modifié sorti de l'anneau, décharge sous pression
    /// mémoire. Budget frame : un chunk par tick, jamais la
    /// ville entière, le HLOD couvre l'attente.
    func updateStreamChunks() {
        guard !devBlankMapActive, isUnifiedWorld,
              pristineHashes.count == World.brickCount else { return }
        let ring = chunkWindow.ringRect
        let wanted = world.streamChunks(in: ring)
            .filter { !world.generatedStreamChunks.contains($0) }
            .sorted {
                let ax = Float($0.x * 32 + 16) - playerPos.x
                let az = Float($0.z * 32 + 16) - playerPos.z
                let bx = Float($1.x * 32 + 16) - playerPos.x
                let bz = Float($1.z * 32 + 16) - playerPos.z
                return ax * ax + az * az < bx * bx + bz * bz
            }
        // Chunk revisité : son delta sera réécrit à la sortie.
        for chunk in world.streamChunks(in: ring) {
            persistedStreamChunks.remove(chunk)
        }
        if let chunk = wanted.first {
            generateStreamChunkWithDelta(chunk)
            return
        }
        // Persistance par chunk : un chunk modifié hors anneau
        // par tick, écriture atomique dans Sauvegardes/.
        for chunk in world.generatedStreamChunks
        where !persistedStreamChunks.contains(chunk)
            && !chunkWindow.isInRing(SIMD3(
                Float(chunk.x * 32 + 16), 0,
                Float(chunk.z * 32 + 16))) {
            persistStreamChunk(chunk)
            break
        }
        // Pression mémoire : snapshots évincés bornés, les
        // chunks streamés lointains régénérables partent en
        // premier (delta disque écrit avant déchargement).
        if world.evictedSnapshotBytes
            > World.maxEvictedSnapshotBytes {
            let far = world.generatedStreamChunks
                .filter {
                    !chunkWindow.isInRing(SIMD3(
                        Float($0.x * 32 + 16), 0,
                        Float($0.z * 32 + 16)))
                }
                .sorted {
                    let ax = Float($0.x * 32 + 16) - playerPos.x
                    let az = Float($0.z * 32 + 16) - playerPos.z
                    let bx = Float($1.x * 32 + 16) - playerPos.x
                    let bz = Float($1.z * 32 + 16) - playerPos.z
                    return ax * ax + az * az > bx * bx + bz * bz
                }
            for chunk in far
            where world.evictedSnapshotBytes
                > World.maxEvictedSnapshotBytes {
                persistStreamChunk(chunk)
                world.dropStreamChunk(chunk)
                persistedStreamChunks.remove(chunk)
            }
        }
    }

    /// Génération pristine + hashes à jour + delta disque
    /// réappliqué : les dégâts du chunk reviennent exactement,
    /// le reste est neuf, aucun candidat delta fantôme.
    func generateStreamChunkWithDelta(_ chunk: World.ChunkCoord) {
        let url = UserStorage.chunkDeltaURL(
            kind: "openworld", chunkX: chunk.x, chunkZ: chunk.z)
        // Migration : dégâts anciens venus du delta global sans
        // fichier chunk, capturés avant que le builder écrase.
        if !FileManager.default.fileExists(atPath: url.path),
           let legacy = world.encodeChunkDelta(
               chunk: chunk, pristineHashes: pristineHashes) {
            try? legacy.write(to: url, options: .atomic)
        }
        guard world.generateStreamChunk(chunk) else { return }
        for bi in world.chunkBrickIndices(chunk) {
            pristineHashes[bi] = world.brickHash16(bi)
        }
        world.clearModifiedBricks(in: chunk)
        if let data = try? Data(contentsOf: url),
           world.applyDelta(data) {
            world.markModifiedBricks(in: chunk)
            persistedStreamChunks.insert(chunk)
        }
        _ = world.updateChunkResidency(ring: chunkWindow.ringRect,
                                       restoreBudget: 0,
                                       evictBudget: 0)
    }

    func persistStreamChunk(_ chunk: World.ChunkCoord) {
        let url = UserStorage.chunkDeltaURL(
            kind: "openworld", chunkX: chunk.x, chunkZ: chunk.z)
        if let data = world.encodeChunkDelta(
            chunk: chunk, pristineHashes: pristineHashes) {
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        persistedStreamChunks.insert(chunk)
    }

    func persistModifiedStreamChunks() {
        let modified = world.modifiedChunks()
        for chunk in world.generatedStreamChunks
        where modified[chunk] != nil {
            persistStreamChunk(chunk)
        }
    }

    func syncAmmoToInventory() {
        guard isCampaign else { return }
        campaign.update { state in
            state.inventory["charge"] = max(0, chargeAmmo)
            state.inventory["rocket"] = max(0, rocketAmmo)
            state.inventory["bullet"] = max(0, bulletAmmo)
        }
    }

    // MARK: Boutique / règlement

    func buyCampaignItem(_ item: ShopItem) {
        if item.id == "soin" || item.id == "snack" {
            guard campaign.state.cash >= item.price else {
                toast("Cash insuffisant")
                return
            }
            campaign.update { state in
                state.cash -= item.price
                state.totalSpent += item.price
            }
            let cap: Float = campaign.state.hasUpgrade("armor")
                ? 150 : 100
            health = min(cap, health
                         + (item.id == "soin" ? 50 : 25))
            sound.play("success", volume: 0.7)
            toast("\(item.title) — santé \(Int(health))")
            return
        }
        if item.id == "repair-world" {
            repairPropertyTapped()
            return
        }
        if item.id == "repair-vehicle" {
            guard campaign.state.cash >= item.price else {
                toast("Cash insuffisant")
                return
            }
            campaign.update { state in
                state.cash -= item.price
                state.totalSpent += item.price
            }
            if true {
                for i in world.vehicles.indices {
                    world.vehicles[i].health = 100
                    world.vehicles[i].engineDamage = 0
                    world.vehicles[i].wheelDamage = 0
                    world.vehicles[i].exploded = false
                    world.vehicles[i].burningTimer = -1
                    world.vehicles[i].cachedBoxes = nil
                }
                saveCampaignDelta()
                toast("Milo : véhicule remis à neuf")
            } else {
                let kind = pristineKind.isEmpty ? "hub" : pristineKind
                // Le pipeline ne doit pas re-sauver les dégâts
                // qu'on vient d'effacer.
                suppressNextDeltaSave = true
                UserStorage.removeDelta(kind: kind)
                toast("Équipe Milo : dégâts rebouchés")
                startCampaign(mode: mode == .openWorld ? .openWorld : .hub,
                              title: loadingTitleFor(mode),
                              objective: "Réparations terminées")
            }
            sound.play("success", volume: 0.7)
            return
        }
        if campaign.buy(item) {
            chargeAmmo = campaign.state.inventory["charge"] ?? chargeAmmo
            rocketAmmo = campaign.state.inventory["rocket"] ?? rocketAmmo
            bulletAmmo = campaign.state.inventory["bullet"] ?? bulletAmmo
            rebuildHotbar()
            sound.play("success", volume: 0.7)
            toast("\(item.title) — installé")
        } else {
            toast("Cash insuffisant ou déjà installé")
        }
    }

    @discardableResult
    func settleContract(success: Bool, reason: String) -> Int {
        guard let contract = currentContract else { return 0 }
        syncAmmoToInventory()
        let timeBonus = success ? Int(max(0, timeLeft)) * 10 : 0
        let credited = campaign.settle(
            attemptID: attemptID, contract: contract,
            lootMoney: success ? money : 0,
            timeBonus: timeBonus, success: success)
        if success {
            GameCenterService.shared.reportAchievement(
                "contract-\(contract.id)")
            campaign.update { state in
                if contract.id == "c01" { state.setFlag("tool-charge") }
                if contract.id == "c04" { state.setFlag("tool-rocket") }
                let duration = max(1, elapsed - attemptStartTime)
                if state.bestTimes[contract.id] == nil
                    || duration < (state.bestTimes[contract.id] ?? .infinity) {
                    state.bestTimes[contract.id] = duration
                }
            }
        }
        return credited
    }

    // MARK: Interaction PC / objectifs

    @objc func interactPromptTapped() {
        if isCampaign && !campaign.deliveredOrders.isEmpty,
           let pc = world.campaignMarkers["pc"],
           simd_length(playerPos - pc) < 4.2 {
            collectDeliveryPackages()
            return
        }
        if isUnifiedWorld,
           let pc = world.campaignMarkers["pc"],
           simd_length(playerPos - pc) < 4.2 {
            actionHeld = false
            gasHeld = false; brakeHeld = false; handbrakeHeld = false
            sound.play("click", volume: 0.7)
            showScreen(.pc)
            view.bringSubviewToFront(pcView)
            return
        }
        if isUnifiedWorld,
           let dealer = world.campaignMarkers["dealer"],
           simd_length(playerPos - dealer) < 5 {
            openPhysicalShop(kind: "dealer")
            return
        }
        if isUnifiedWorld,
           let armurier = world.campaignMarkers["armurier"],
           simd_length(playerPos - armurier) < 5 {
            openPhysicalShop(kind: "armurier")
            return
        }
        if let shop = nearbyStreamShop() {
            openPhysicalShop(kind: shop.kind)
            return
        }
        if isUnifiedWorld,
           let property = nearbyPropertySign() {
            confirmBuyProperty(property)
            return
        }
        if let objective = currentObjective(),
           objective.kind == .interact,
           simd_length(playerPos - objective.target) < objective.radius + 1 {
            completeCurrentObjective()
            return
        }
        if let lootIndex = nearbyLootIndex() {
            collectLoot(at: lootIndex)
        }
    }

    /// Commerce physique streamé le plus proche (marqueur
    /// shop-<type>-<chunk>), rayon d'interaction 5 m.
    func nearbyStreamShop() -> (kind: String, title: String)? {
        guard isUnifiedWorld else { return nil }
        var best: (String, Float)? = nil
        for (id, pos) in world.campaignMarkers
        where id.hasPrefix("shop-") {
            let dist = simd_length(playerPos - pos)
            if dist < 5, dist < (best?.1 ?? .infinity) {
                best = (id, dist)
            }
        }
        guard let id = best?.0 else { return nil }
        let kind = id.dropFirst(5).split(separator: "-")
            .first.map(String.init) ?? ""
        let titles = ["epicerie": "Épicerie de quartier",
                      "quincaillerie": "Quincaillerie",
                      "pharmacie": "Pharmacie",
                      "cafe": "Café du coin",
                      "garage": "Garage de quartier"]
        return (kind, titles[kind] ?? "Commerce")
    }

    func nearbyPropertySign() -> PropertyDef? {
        for property in CampaignCatalog.properties
        where property.id != "hangar"
            && !campaign.state.ownsProperty(property.id) {
            if let marker = world.campaignMarkers[
                "property-\(property.id)"],
               simd_length(playerPos - marker) < 4.5 {
                return property
            }
        }
        return nil
    }

    func refreshCampaignHUD() {
        guard interactPromptButton != nil, alertLabel != nil else { return }
        moneyLabel.text = isCampaign
            ? planText("  \(campaign.state.cash + money) €  ") : moneyLabel.text
        moneyLabel.isHidden = !isCampaign && !(isMission && money > 0)
        if isCampaign && alertLevel > 0 {
            alertLabel.text = planText(
                "  " + String(repeating: "★", count: alertLevel)
                + String(repeating: "☆", count: 5 - alertLevel)
                + (policeIsSearching
                   ? " RECHERCHE \(Int(ceil(policeSearchTimer))) s"
                   : " POURSUITE") + "  ")
            alertLabel.isHidden = screen != .playing
        } else {
            alertLabel.isHidden = true
        }
        var prompt: String? = nil
        if screen == .playing && drivingIndex == nil && !isCampaign,
           let lootIndex = nearbyLootIndex() {
            let item = world.loot[lootIndex]
            prompt = "Prendre — \(item.name) (\(item.value) €)"
        }
        if screen == .playing && drivingIndex == nil && isCampaign {
            if isUnifiedWorld,
               let pc = world.campaignMarkers["pc"],
               simd_length(playerPos - pc) < 4.2 {
                prompt = campaign.deliveredOrders.isEmpty
                    ? "Utiliser PC"
                    : "Récupérer le colis livré au QG"
            } else if isUnifiedWorld,
                      let dealer = world.campaignMarkers["dealer"],
                      simd_length(playerPos - dealer) < 5 {
                prompt = "Concessionnaire — véhicules sur place"
            } else if isUnifiedWorld,
                      let armurier = world.campaignMarkers["armurier"],
                      simd_length(playerPos - armurier) < 5 {
                prompt = "Armurier — armes et cartouches sur place"
            } else if !campaign.deliveredOrders.isEmpty,
                      let pc = world.campaignMarkers["pc"],
                      simd_length(playerPos - pc) < 4.2 {
                prompt = "Récupérer le colis livré au QG"
            } else if let shop = nearbyStreamShop() {
                prompt = "\(shop.title) — achat sur place"
            } else if isUnifiedWorld,
                      let property = nearbyPropertySign() {
                prompt = campaign.state.cash >= property.price
                    ? "Visiter librement · Acheter \(property.title) — \(property.price) € (QG + PC ici)"
                    : "\(property.title) — \(property.price) € · visite libre, cash insuffisant"
            } else if let objective = currentObjective(),
                      objective.kind == .interact,
                      simd_length(playerPos - objective.target)
                        < objective.radius + 1 {
                prompt = objective.title
            } else if let lootIndex = nearbyLootIndex() {
                let item = world.loot[lootIndex]
                prompt = "Prendre — \(item.name) (\(item.value) €)"
            }
        }
        if let prompt = prompt, vehiclePromptButton.isHidden {
            interactPromptButton.setTitle(planText(prompt), for: .normal)
            interactPromptButton.isHidden = false
        } else {
            interactPromptButton.isHidden = true
        }
    }

    func completeCurrentObjective() {
        guard let objective = currentObjective() else { return }
        sound.play("success", volume: 0.8)
        toast("Objectif : \(objective.title) ✓")
        objectiveIndex += 1
        objectiveBaseLoot = lootTaken
        if mode == .transition {
            campaign.update { state in
                state.setFlag("open-world")
                state.actIndex = 0
                state.actObjectiveIndex = 0
            }
            startCampaign(mode: .openWorld, title: "Cap-Saphir",
                          objective: "Acte I — Permis de casser")
            return
        }
        if mode == .openWorld {
            campaign.update { state in
                if objectiveIndex >= contractObjectives.count {
                    state.actIndex += 1
                    state.actObjectiveIndex = 0
                    if state.actIndex >= CampaignCatalog.acts.count {
                        state.setFlag("epilogue")
                    }
                } else {
                    state.actObjectiveIndex = objectiveIndex
                }
                state.cash += 250
                state.totalEarned += 250
            }
            if objectiveIndex >= contractObjectives.count {
                saveCampaignDelta()
                startCampaign(mode: .openWorld, title: "Cap-Saphir",
                              objective: currentObjectiveTitle())
                return
            }
            objectiveOverride = currentObjectiveTitle()
            updateObjectiveLabel()
            return
        }
        if objectiveIndex >= contractObjectives.count {
            victory()
            return
        }
        objectiveOverride = currentObjective()?.title
        updateObjectiveLabel()
    }

    func updateCampaign(dt: Float) {
        if devBlankMapActive {
            alertLevel = 0; alertHeat = 0
            return
        }
        updateAlert(dt: dt)
        if isUnifiedWorld {
            if chunkWindow.update(player: playerPos) {
                world.simulationRect = chunkWindow.activeRect
                world.suspendSimulationOutsideWindow()
                _ = world.updateChunkResidency(
                    ring: chunkWindow.ringRect)
                toast(chunkWindow.label)
            }
            world.uploadFocus = playerPos
            residencyTimer -= dt
            if residencyTimer <= 0 {
                residencyTimer = 0.12
                _ = world.updateChunkResidency(
                    ring: chunkWindow.ringRect)
                updateStreamChunks()
            }
            // Sauvegarde delta périodique bornée : à chaque
            // changement de chunk, pas à chaque frame.
        }
        guard let objective = currentObjective() else { return }
        let dist = simd_length(playerPos - objective.target)
        switch objective.kind {
        case .reach, .checkpoint:
            if dist < objective.radius {
                if objective.id.hasPrefix("epi-race") {
                    if raceStartTime < 0 { raceStartTime = elapsed }
                    if objective.id == "epi-race-3" {
                        let duration = elapsed - raceStartTime
                        raceStartTime = -1
                        campaign.update { state in
                            if state.raceBest == 0
                                || duration < state.raceBest {
                                state.raceBest = duration
                            }
                            state.cash += 500
                        }
                        toast("Course : \(Int(duration)) s")
                    }
                }
                completeCurrentObjective()
            }
        case .driveReach:
            if drivingIndex != nil && dist < objective.radius {
                completeCurrentObjective()
            }
        case .interact:
            break // prompt contextuel
        case .collect:
            if let name = objective.lootName {
                if world.loot.contains(where: {
                    $0.name == name && $0.taken
                }) {
                    completeCurrentObjective()
                }
            } else if lootTaken - objectiveBaseLoot >= objective.count {
                completeCurrentObjective()
            }
        case .destroy:
            var done = false
            if let voxel = objective.voxel {
                done = world.voxel(voxel.0, voxel.1, voxel.2) == Mat.air
            }
            if objective.id == "c02-alarme" {
                done = done || world.alarmPanels.allSatisfy { !$0.alive }
            }
            if objective.id == "a1-sauna" {
                done = world.propaneTanks.count < 3
            }
            if objective.id == "a2-convoi" {
                done = world.vehicles.contains {
                    $0.name == "Convoi blindé"
                        && ($0.exploded || $0.health < 65)
                }
            }
            if done { completeCurrentObjective() }
        case .escape:
            let gateEscape = currentContract?.id == "c03"
                && drivingIndex != nil && alarmTriggered
                && playerPos.x < 7 && playerPos.z > 37
                && playerPos.z < 45
            if dist < objective.radius || gateEscape {
                completeCurrentObjective()
            }
        }
    }

    // MARK: Alerte 1 à 5 étoiles — IA police

    /// Durée de recherche après perte de contact, par étoile.
    func policeSearchDuration(level: Int) -> Float {
        [0, 12, 25, 40, 55, 75][min(5, max(0, level))]
    }
    func policeVehicleCap(level: Int) -> Int {
        [0, 0, 1, 2, 3, 4][min(5, max(0, level))]
    }
    func policeFootCap(level: Int) -> Int {
        [0, 0, 2, 3, 4, 5][min(5, max(0, level))]
    }
    func policeBarrageCap(level: Int) -> Int {
        level >= 5 ? 2 : level >= 4 ? 1 : 0
    }
    var policeIsSearching: Bool {
        alertLevel > 0 && policeLastContactAge > 2.5
    }

    func notePoliceContact(at pos: SIMD3<Float>,
                           velocity: SIMD3<Float> = .zero) {
        policeLastKnownPos = pos
        policeLastKnownVel = velocity
        policeLastContactAge = 0
        policeSearchTimer = policeSearchDuration(level: alertLevel)
    }

    func raiseAlert(minimum: Int, reason: String,
                    at pos: SIMD3<Float>? = nil,
                    witnessed: Bool = true) {
        guard isCampaign, !devBlankMapActive else { return }
        // Chez soi hors contrat : pas d'alerte pour la sécurité
        // de sa propre propriété. Un crime contre la police
        // reste signalé par l'unité témoin elle-même.
        if ownerSecurityExempt(at: playerPos)
            && !reason.contains("Police")
            && !reason.contains("Homme") { return }
        let before = alertLevel
        var heat = max(alertHeat, Float(minimum))
        if policeCrimeCooldown <= 0 && before > 0 {
            // Crimes répétés : escalade bornée, pas de spam.
            heat = min(5, heat + (minimum >= 4 ? 0.7
                                  : minimum >= 3 ? 0.45 : 0.25))
            policeCrimeCooldown = 6
        }
        alertHeat = min(5, heat)
        alertLevel = min(5, max(1, Int(ceil(alertHeat))))
        alertDecayTimer = 0
        if witnessed {
            notePoliceContact(at: pos ?? playerPos,
                              velocity: playerVel)
        } else if policeLastKnownPos == nil {
            // Bruit entendu : zone approximative, pas de GPS.
            policeLastKnownPos = (pos ?? playerPos)
                + SIMD3(Float.random(in: -9...9), 0,
                        Float.random(in: -9...9))
            policeLastContactAge = 3
            policeSearchTimer = policeSearchDuration(
                level: alertLevel)
        }
        if alertLevel > campaign.state.alertPeak {
            campaign.update { state in
                state.alertPeak = max(state.alertPeak, alertLevel)
            }
        }
        if alertLevel >= 4 && before < 4 {
            toast("Alerte \(alertLevel)★ — fourgons et barrages")
        }
        refreshCampaignHUD()
    }

    func updateAlert(dt: Float) {
        guard isCampaign else { return }
        policeCrimeCooldown = max(0, policeCrimeCooldown - dt)
        barrageCooldown = max(0, barrageCooldown - dt)
        policeLastContactAge += dt
        // Drone : il cherche la dernière position connue, il ne
        // suit plus le joueur à travers les murs.
        let droneFocus = policeLastContactAge < 2
            ? playerPos : (policeLastKnownPos ?? playerPos)
        let droneTarget = droneFocus + SIMD3(
            sin(elapsed * 0.7) * 9, 11, cos(elapsed * 0.7) * 9)
        if alertLevel >= 1 {
            dronePos += (droneTarget - dronePos) * min(1, dt * 1.6)
        }
        if detectingCamera && !ownerSecurityExempt(at: playerPos) {
            alertHeat = min(5, alertHeat + dt * 0.30)
            notePoliceContact(at: playerPos, velocity: playerVel)
        }
        updatePolicePerception(dt: dt)
        if alertLevel > 0 && policeLastContactAge > 2.5 {
            policeSearchTimer -= dt
            let hiddenBonus: Float = ownerSecurityExempt(at: playerPos)
                || playerPos.y < 2.6 ? 2 : 1
            if policeSearchTimer <= 0 {
                // Abandon par palier : jamais 5★ -> 0 d'un coup.
                alertHeat = max(0, ceil(alertHeat) - 1)
                alertLevel = alertHeat <= 0.05 ? 0
                    : min(5, max(1, Int(ceil(alertHeat))))
                policeSearchTimer = policeSearchDuration(
                    level: alertLevel)
                if alertLevel == 0 {
                    policeLastKnownPos = nil
                    if isUnifiedWorld { alarmTriggered = false }
                    toast("Police : piste perdue")
                } else {
                    toast("Police : recherche \(alertLevel)★")
                }
                refreshCampaignHUD()
            } else if hiddenBonus > 1 {
                policeSearchTimer -= dt
            }
        }
        // Barrages temporaires : expiration individuelle.
        for i in temporaryBarrages.indices {
            temporaryBarrages[i].timer -= dt
        }
        let expired = temporaryBarrages.filter { $0.timer <= 0 }
        if !expired.isEmpty {
            for barrage in expired { restoreBarrage(barrage) }
            temporaryBarrages.removeAll { $0.timer <= 0 }
        }
        if alertLevel < 4 && !temporaryBarrages.isEmpty
            && policeLastContactAge > 8 {
            removeTemporaryBarrages()
        }
        // Renforts bornés par étoile, spawn sur routes.
        policeSpawnTimer -= dt
        if alertLevel >= 2 && policeSpawnTimer <= 0
            && !ownerSecurityExempt(at: playerPos) {
            let spawned = spawnPoliceUnit()
            policeSpawnTimer = spawned
                ? (alertLevel >= 4 ? 14 : 18) : 3
        }
        if alertLevel >= 4 && barrageCooldown <= 0 {
            placePoliceBarrageIfNeeded()
        }
        updatePoliceUnits(dt: dt)
    }

    /// Perception échelonnée : max 3 lignes de vue par tick.
    func updatePolicePerception(dt: Float) {
        guard alertLevel > 0 else { return }
        policePerceptionTimer -= dt
        guard policePerceptionTimer <= 0 else { return }
        policePerceptionTimer = 0.15
        var observers: [(pos: SIMD3<Float>, yaw: Float,
                         range: Float)] = []
        for v in world.vehicles where isPoliceUnit(v)
            && !v.exploded && v.health > 0 {
            observers.append((v.pos + SIMD3(0, 1.7, 0), v.yaw, 38))
        }
        for person in people where person.alive
            && (person.role == .police || person.role == .delorme) {
            observers.append((person.pos + SIMD3(0, 1.55, 0),
                              person.yaw, 30))
        }
        guard !observers.isEmpty else { return }
        for _ in 0..<min(3, observers.count) {
            let observer = observers[
                policePerceptionCursor % observers.count]
            policePerceptionCursor += 1
            let toPlayer = playerPos + SIMD3(0, 1.25, 0)
                - observer.pos
            let dist = simd_length(toPlayer)
            guard dist <= observer.range && dist > 0.1 else {
                continue
            }
            let forward = forwardVector(yaw: observer.yaw, pitch: 0)
            let facing = simd_dot(forward, toPlayer / dist)
            if (dist < 8 || facing > 0.5)
                && world.lineOfSight(from: observer.pos,
                                     to: playerPos
                                        + SIMD3(0, 1.25, 0)) {
                notePoliceContact(at: playerPos,
                                  velocity: playerVel)
                return
            }
        }
    }

    func restoreBarrage(_ barrage: TemporaryBarrage) {
        for cell in barrage.cells {
            // Restaure seulement nos cellules encore intactes :
            // le béton préexistant voisin ne disparaît jamais.
            if world.voxel(cell.x, cell.y, cell.z) == cell.placed {
                world.setVoxel(cell.x, cell.y, cell.z, cell.previous)
            }
        }
    }

    func removeTemporaryBarrages() {
        for barrage in temporaryBarrages {
            restoreBarrage(barrage)
        }
        temporaryBarrages.removeAll()
    }

    @objc func clearBarragesTapped() {
        guard !temporaryBarrages.isEmpty else {
            toast("Aucun barrage temporaire")
            return
        }
        removeTemporaryBarrages()
        barrageCooldown = max(barrageCooldown, 50)
        sound.play("success", volume: 0.7)
        toast("Barrages retirés — accès dégagé")
        showScreen(.playing)
    }

    /// Candidat renfort sur route, hors vue, hors zones protégées.
    func policeRoadSpawn(minDist: Float, maxDist: Float,
                         vehicle: Bool) -> SIMD3<Float>? {
        let focus = policeLastKnownPos ?? playerPos
        for _ in 0..<48 {
            let angle = Float.random(in: 0...(2 * Float.pi))
            let dist = Float.random(in: minDist...maxDist)
            let px = focus.x + cos(angle) * dist
            let pz = focus.z + sin(angle) * dist
            guard px > 4, px < 636, pz > 4, pz < 508,
                  world.isRoad(x: px, z: pz),
                  world.protectedKind(x: px, z: pz, margin: 3) == nil,
                  !ownerSecurityExempt(at: SIMD3(px, 3.3, pz))
            else { continue }
            let playerDist = simd_length(SIMD3(
                px - playerPos.x, 0, pz - playerPos.z))
            if playerDist < 55
                && world.lineOfSight(
                    from: SIMD3(px, 5, pz),
                    to: playerPos + SIMD3(0, 1.25, 0)) {
                continue
            }
            if vehicle {
                let alongX = abs(cos(angle)) > 0.7
                guard policeFootprintFree(x: px, z: pz,
                                          alongX: alongX)
                else { continue }
                if world.vehicles.contains(where: {
                    simd_length($0.pos - SIMD3(px, 3.3, pz)) < 8
                }) { continue }
            } else {
                guard let ground = world.groundHeightAt(
                        x: px, z: pz,
                        fromY: World.groundMeters + 6),
                      abs(ground - World.groundMeters) < 2.5,
                      !world.isSolidAt(SIMD3(px, ground + 0.9, pz)),
                      world.materialAt(SIMD3(px, ground + 0.4, pz))
                        != Mat.water else { continue }
            }
            return SIMD3(px, World.groundMeters, pz)
        }
        return nil
    }

    @discardableResult
    func spawnPoliceUnit() -> Bool {
        let policeCount = world.vehicles.filter {
            isPoliceUnit($0) && $0.policeID != nil
        }.count
        guard policeCount < policeVehicleCap(level: alertLevel)
        else { return false }
        guard let pos = policeRoadSpawn(minDist: 45, maxDist: 70,
                                        vehicle: true)
        else { return false }
        let before = world.vehicles.count
        world.registerVehicle(
            cx: Int(pos.x * 10), cz: Int(pos.z * 10),
            baseY: World.groundY + 1,
            alongX: abs(pos.x - playerPos.x)
                > abs(pos.z - playerPos.z),
            length: 53, width: 21,
            color: alertLevel >= 4 ? Mat.black : Mat.blue,
            van: true,
            name: alertLevel >= 4 ? "Fourgon Delorme"
                                  : "Police Cap-Saphir")
        guard world.vehicles.count > before else { return false }
        world.vehicles[before].drivable = false
        world.vehicles[before].policeID = policeNextID
        world.vehicles[before].policeSearchSlot = policeCount
        world.vehicles[before].policeState = .pursuit
        policeNextID += 1
        return true
    }

    /// Barrage seulement sur route validée, jamais devant une
    /// porte, un QG, une propriété, un garage ou un spawn.
    func placePoliceBarrageIfNeeded() {
        guard temporaryBarrages.count
                < policeBarrageCap(level: alertLevel),
              !ownerSecurityExempt(at: playerPos) else { return }
        let velocity: SIMD3<Float>
        if let index = drivingIndex,
           world.vehicles.indices.contains(index) {
            let v = world.vehicles[index]
            guard abs(v.speed) > 5 else { return }
            velocity = v.forward * v.speed
        } else {
            guard simd_length(playerVel) > 5 else { return }
            velocity = playerVel
        }
        let dirFlat = SIMD3(velocity.x, 0, velocity.z)
        let speed = simd_length(dirFlat)
        guard speed > 0.1 else { return }
        let dir = dirFlat / speed
        for ahead in [Float(42), 52, 34, 60] {
            for lateral in [Float(0), -8, 8, -16, 16] {
                let center = playerPos + dir * ahead
                    + SIMD3(dir.z, 0, -dir.x) * lateral
                if tryPlaceBarrage(center: center, dir: dir) {
                    barrageCooldown = alertLevel >= 5 ? 50 : 65
                    toast("Barrage sur la route — casse ou contourne")
                    return
                }
            }
        }
        barrageCooldown = 8
    }

    func tryPlaceBarrage(center: SIMD3<Float>,
                         dir: SIMD3<Float>) -> Bool {
        let alongX = abs(dir.x) > abs(dir.z)
        // Barrage perpendiculaire à la trajectoire/route.
        let halfLength: Float = 3.05
        let halfDepth: Float = 0.55
        let rect = alongX
            ? MapRect(minX: center.x - halfDepth,
                      maxX: center.x + halfDepth,
                      minZ: center.z - halfLength,
                      maxZ: center.z + halfLength)
            : MapRect(minX: center.x - halfLength,
                      maxX: center.x + halfLength,
                      minZ: center.z - halfDepth,
                      maxZ: center.z + halfDepth)
        guard world.roadRects.contains(where: {
            $0.contains(x: rect.minX, z: rect.minZ)
                && $0.contains(x: rect.maxX, z: rect.maxZ)
        }) else { return false }
        for protected in world.protectedRects
        where rect.intersects(protected.rect, margin: 3) {
            return false
        }
        for door in world.doors {
            let c = door.centerMeters
            if rect.contains(x: c.x, z: c.z, margin: 4) {
                return false
            }
        }
        if simd_length(center - playerPos) < 15 { return false }
        if world.vehicles.contains(where: {
            rect.contains(x: $0.pos.x, z: $0.pos.z, margin: 4)
        }) { return false }
        if people.contains(where: {
            $0.alive && rect.contains(x: $0.pos.x, z: $0.pos.z,
                                      margin: 3)
        }) { return false }
        if world.loot.contains(where: {
            !$0.taken && rect.contains(x: $0.pos.x, z: $0.pos.z,
                                       margin: 2)
        }) { return false }
        if !world.inSimulationWindow(center) { return false }
        let x0 = Int(rect.minX * 10), x1 = Int(rect.maxX * 10)
        let z0 = Int(rect.minZ * 10), z1 = Int(rect.maxZ * 10)
        var cells: [(x: Int, y: Int, z: Int,
                     previous: UInt8, placed: UInt8)] = []
        for x in x0...x1 {
            for z in z0...z1 {
                let mx = Float(x) / 10, mz = Float(z) / 10
                guard world.materialAt(SIMD3(
                        mx, World.groundMeters - 0.05, mz))
                        == Mat.asphalt else { return false }
                for y in (World.groundY + 1)...(World.groundY + 14) {
                    guard world.voxel(x, y, z) == Mat.air else {
                        return false
                    }
                }
            }
        }
        for x in x0...x1 {
            for z in z0...z1 {
                for y in (World.groundY + 1)...(World.groundY + 14) {
                    let placed: UInt8 = y == World.groundY + 14
                        ? Mat.red : Mat.concrete
                    cells.append((x, y, z, Mat.air, placed))
                    world.setVoxel(x, y, z, placed)
                }
            }
        }
        temporaryBarrages.append(
            TemporaryBarrage(cells: cells, timer: 60))
        return true
    }

    /// Empreinte fourgon 5,3 × 2,1 m libre de solide et d'eau.
    func policeFootprintFree(x: Float, z: Float, alongX: Bool) -> Bool {
        let halfL: Float = 2.65
        let halfW: Float = 1.05
        for a in stride(from: -halfL, through: halfL, by: 0.65) {
            for b in stride(from: -halfW, through: halfW, by: 0.65) {
                let px = alongX ? x + a : x + b
                let pz = alongX ? z + b : z + a
                for dy: Float in [0.5, 1.5] {
                    let m = world.materialAt(SIMD3(
                        px, World.groundMeters + dy, pz))
                    if m == Mat.water || Mat.isSolid(m) { return false }
                }
                if world.materialAt(SIMD3(
                    px, World.groundMeters - 0.05, pz)) == Mat.water {
                    return false
                }
            }
        }
        return true
    }

    func isPoliceUnit(_ v: VehicleState) -> Bool {
        v.policeID != nil
            || v.name.hasPrefix("Police")
            || v.name.hasPrefix("Fourgon Delorme")
    }

    func policeSearchTarget(slot: Int,
                            from pos: SIMD3<Float>) -> SIMD3<Float> {
        let center = policeLastKnownPos ?? playerPos
        let elapsedSearch = policeSearchDuration(level: alertLevel)
            - policeSearchTimer
        let radius: Float = elapsedSearch < 10 ? 8
            : elapsedSearch < 25 ? 16
            : elapsedSearch < 45 ? 28 : 42
        let angle = Float(slot) * 1.256
            + elapsedSearch * 0.08
        var target = center + SIMD3(cos(angle) * radius, 0,
                                    sin(angle) * radius)
        target.x = clampf(target.x, 4, 636)
        target.z = clampf(target.z, 4, 508)
        if world.protectedKind(x: target.x, z: target.z,
                               margin: 2) != nil
            || ownerSecurityExempt(at: target) {
            target = pos
        }
        return target
    }

    func updatePoliceUnits(dt: Float) {
        let cap = policeVehicleCap(level: alertLevel)
        var remove = Set<Int>()
        var rank = 0
        for i in world.vehicles.indices
        where isPoliceUnit(world.vehicles[i]) && drivingIndex != i {
            var v = world.vehicles[i]
            if v.policeID == nil {
                // Ancien delta : adopter comme renfort en abandon.
                v.policeID = policeNextID
                policeNextID += 1
                v.policeState = .abandon
            }
            v.policeStateTimer += dt
            if v.exploded || v.health <= 0 {
                v.policeDeadTimer += dt
                let dist = simd_length(v.pos - playerPos)
                if v.policeDeadTimer > 20
                    && (dist > 55 || !world.lineOfSight(
                        from: v.pos + SIMD3(0, 1.5, 0),
                        to: playerPos + SIMD3(0, 1.25, 0))) {
                    remove.insert(i)
                }
                world.vehicles[i] = v
                continue
            }
            rank += 1
            if alertLevel == 0 || rank > cap {
                if v.policeState != .abandon {
                    v.policeState = .abandon
                    v.policeStateTimer = 0
                }
            } else if policeLastContactAge <= 2.5 {
                v.policeState = .pursuit
            } else if policeSearchTimer > 0 {
                v.policeState = .search
            } else {
                v.policeState = .abandon
            }
            let target: SIMD3<Float>
            switch v.policeState {
            case .pursuit:
                let base = policeLastContactAge < 0.5
                    ? playerPos : (policeLastKnownPos ?? playerPos)
                // Rôles : poursuite, interception, latéraux.
                let side: Float = v.policeSearchSlot == 2 ? 7
                    : v.policeSearchSlot == 3 ? -7 : 0
                let ahead: Float = v.policeSearchSlot == 1 ? 10 : 0
                let vel = policeLastKnownVel
                let vlen = simd_length(SIMD3(vel.x, 0, vel.z))
                let dir = vlen > 0.5
                    ? SIMD3(vel.x, 0, vel.z) / vlen
                    : SIMD3(0, 0, -1)
                target = base + dir * ahead
                    + SIMD3(dir.z, 0, -dir.x) * side
            case .search:
                target = policeSearchTarget(
                    slot: v.policeSearchSlot, from: v.pos)
            case .patrol, .abandon:
                target = world.roadRects.min(by: {
                    simd_length($0.center - v.pos)
                        < simd_length($1.center - v.pos)
                })?.center ?? v.pos
            }
            v.policeTarget = target
            let toTarget = target - v.pos
            let flat = SIMD3(toTarget.x, 0, toTarget.z)
            let dist = simd_length(flat)
            let dir = dist > 0.05 ? flat / dist : SIMD3(0, 0, -1)
            let playerFlat = SIMD3(playerPos.x - v.pos.x, 0,
                                   playerPos.z - v.pos.z)
            let playerDist = simd_length(playerFlat)
            let stopDist: Float = v.policeState == .pursuit
                ? (drivingIndex != nil ? 10.5 : 8.5) : 3.5
            let hardMin: Float = drivingIndex != nil ? 7.5 : 4.4
            var moveDir = dir
            var speed: Float = 0
            if v.policeState == .pursuit
                && playerDist < stopDist - 1.6
                && policeLastContactAge < 2.5 {
                moveDir = playerDist > 0.05
                    ? playerFlat / playerDist * -1 : dir
                speed = 4.5
            } else if dist > stopDist {
                let cruise: Float = v.policeState == .abandon ? 9
                    : alertLevel >= 4 ? 15.5 : 16
                speed = cruise * clampf((dist - stopDist) / 18,
                                        0.18, 1)
            }
            var moved: Float = 0
            if speed > 0 {
                var remaining = speed * dt
                while remaining > 0.001 {
                    let step = min(0.25, remaining)
                    var advanced = false
                    for turn in [Float(0), 0.35, -0.35, 0.7, -0.7,
                                 1.1, -1.1] {
                        let c = cos(turn), sn = sin(turn)
                        let cand = SIMD3(
                            moveDir.x * c - moveDir.z * sn, 0,
                            moveDir.x * sn + moveDir.z * c)
                        let next = v.pos + cand * step
                        if ownerSecurityExempt(at: next)
                            && currentContract == nil {
                            continue
                        }
                        let front = next + cand * 2.9
                        let side = SIMD3(cand.z, 0, -cand.x)
                        var blocked = false
                        for lat: Float in [-0.8, 0, 0.8] {
                            for dy: Float in [0.6, 1.6] {
                                let probe = front + side * lat
                                    + SIMD3(0, dy, 0)
                                let m = world.materialAt(probe)
                                if m == Mat.water || Mat.isSolid(m) {
                                    blocked = true
                                }
                            }
                        }
                        let nextDist = simd_length(SIMD3(
                            playerPos.x - next.x, 0,
                            playerPos.z - next.z))
                        if nextDist < hardMin { blocked = true }
                        if world.vehicles.indices.contains(where: {
                            $0 != i && isPoliceUnit(world.vehicles[$0])
                                && simd_length(
                                    world.vehicles[$0].pos - next) < 6
                        }) { blocked = true }
                        if !blocked {
                            v.pos = next
                            moved += step
                            advanced = true
                            break
                        }
                    }
                    if !advanced { break }
                    remaining -= step
                }
            }
            let afterDist = simd_length(playerFlat)
            if afterDist < hardMin && afterDist > 0.01
                && v.policeState == .pursuit {
                let push = playerFlat / afterDist
                let candidate = playerPos - push * hardMin
                if policeFootprintFree(
                    x: candidate.x, z: candidate.z,
                    alongX: abs(push.x) > 0.7)
                    && !ownerSecurityExempt(at: candidate) {
                    v.pos.x = candidate.x
                    v.pos.z = candidate.z
                }
            }
            v.pos.y = World.groundMeters
            let targetYaw = atan2(dir.x, -dir.z)
            var diff = targetYaw - v.yaw
            while diff > Float.pi { diff -= 2 * Float.pi }
            while diff < -Float.pi { diff += 2 * Float.pi }
            v.yaw += diff * min(1, dt * 3.2)
            v.speed = dt > 0 ? moved / dt : 0
            v.cachedBoxes = nil
            if v.policeState == .abandon {
                let distNow = simd_length(v.pos - playerPos)
                let unseen = !world.lineOfSight(
                    from: v.pos + SIMD3(0, 1.5, 0),
                    to: playerPos + SIMD3(0, 1.25, 0))
                if distNow > 55
                    || (unseen && v.policeStateTimer > 3) {
                    remove.insert(i)
                }
            }
            world.vehicles[i] = v
        }
        if !remove.isEmpty {
            if let d = drivingIndex {
                drivingIndex = d - remove.filter { $0 < d }.count
            }
            world.vehicles = world.vehicles.enumerated()
                .filter { !remove.contains($0.offset) }
                .map { $0.element }
        }
    }

    // MARK: Boîtes campagne (objectif, drone, HLOD, PC)

    func campaignBoxes() -> [BoxInstance] {
        var boxes: [BoxInstance] = []
        if let objective = currentObjective() {
            let pulse = 0.75 + 0.25 * sin(elapsed * 5)
            boxes.append(BoxInstance(
                center: objective.target + SIMD3(0, 2.2, 0),
                size: SIMD3(0.35, 4.4, 0.35),
                yaw: elapsed, pitch: 0,
                color: SIMD4(1, 0.353, 0, 0.75),
                emissive: pulse))
            boxes.append(BoxInstance(
                center: objective.target + SIMD3(0, 0.12, 0),
                size: SIMD3(objective.radius * 2, 0.12,
                            objective.radius * 2),
                yaw: 0, pitch: 0,
                color: SIMD4(1, 0.353, 0, 0.20),
                emissive: 0.35))
        }
        if let pc = world.campaignMarkers["pc"], isHub || mode == .openWorld {
            let blink: Float = sin(elapsed * 3) > 0 ? 1.1 : 0.5
            boxes.append(BoxInstance(
                center: pc + SIMD3(0, 0.35, 0),
                size: SIMD3(0.7, 0.5, 0.06),
                yaw: 0, pitch: 0,
                color: SIMD4(0.25, 0.55, 1, 1), emissive: blink))
        }
        // Enseignes des commerces streamés proches.
        for (id, m) in world.campaignMarkers
        where id.hasPrefix("shop-") {
            let dx = m.x - playerPos.x
            let dz = m.z - playerPos.z
            guard dx * dx + dz * dz < 120 * 120 else { continue }
            boxes.append(BoxInstance(
                center: m + SIMD3(0, 3.4, 0),
                size: SIMD3(4.6, 1.1, 0.14), yaw: 0, pitch: 0,
                color: SIMD4(1, 0.353, 0, 1), emissive: 0.75))
            boxes.append(BoxInstance(
                center: m + SIMD3(0, 1.4, 0),
                size: SIMD3(0.16, 2.8, 0.16), yaw: 0, pitch: 0,
                color: SIMD4(0.16, 0.16, 0.18, 1), emissive: 0))
        }
        // Enseignes concessionnaire / armurier + colis QG.
        for (markerID, color) in [
            ("dealer", SIMD4<Float>(1, 0.353, 0, 1)),
            ("armurier", SIMD4<Float>(0.85, 0.12, 0.12, 1))] {
            if let m = world.campaignMarkers[markerID] {
                boxes.append(BoxInstance(
                    center: m + SIMD3(0, 3.4, 0),
                    size: SIMD3(4.6, 1.1, 0.14), yaw: 0, pitch: 0,
                    color: color, emissive: 0.75))
                boxes.append(BoxInstance(
                    center: m + SIMD3(0, 1.4, 0),
                    size: SIMD3(0.16, 2.8, 0.16), yaw: 0, pitch: 0,
                    color: SIMD4(0.16, 0.16, 0.18, 1), emissive: 0))
            }
        }
        if !campaign.deliveredOrders.isEmpty,
           let pc = world.campaignMarkers["pc"] {
            boxes.append(BoxInstance(
                center: pc + SIMD3(0.9, 0.35, 0.6),
                size: SIMD3(0.62, 0.5, 0.62),
                yaw: elapsed * 0.8, pitch: 0,
                color: SIMD4(0.72, 0.52, 0.32, 1), emissive: 0.45))
        }
        // Panneaux propriétés à vendre / QG déplaçable.
        // Panneau à vendre seulement : il disparaît dès
        // l'achat (et donc au QG), jamais devant une porte.
        for property in CampaignCatalog.properties
        where property.id != "hangar"
            && !campaign.state.ownsProperty(property.id) {
            guard let marker = world.campaignMarkers[
                "property-\(property.id)"] else { continue }
            boxes.append(BoxInstance(
                center: marker + SIMD3(0, 0.8, 0),
                size: SIMD3(1.5, 1.0, 0.10), yaw: 0, pitch: 0,
                color: SIMD4(1, 0.353, 0, 1),
                emissive: 0.55))
            boxes.append(BoxInstance(
                center: marker + SIMD3(0, 0.15, 0),
                size: SIMD3(0.12, 0.7, 0.12), yaw: 0, pitch: 0,
                color: SIMD4(0.16, 0.16, 0.18, 1), emissive: 0))
        }
        if alertLevel >= 1 {
            boxes.append(BoxInstance(
                center: dronePos, size: SIMD3(0.7, 0.22, 0.7),
                yaw: elapsed * 2, pitch: 0,
                color: SIMD4(0.043, 0.051, 0.055, 1), emissive: 0))
            boxes.append(BoxInstance(
                center: dronePos + SIMD3(0, -0.18, 0),
                size: SIMD3(0.18, 0.18, 0.18),
                yaw: 0, pitch: 0,
                color: SIMD4(0.902, 0.180, 0.141, 1),
                emissive: sin(elapsed * 7) > 0 ? 1.4 : 0.2))
        }
        // HLOD : silhouettes seulement hors anneau 5×5 ou loin,
        // fondues par la brume du shader, zéro pop-in brutal car
        // les volumes réels prennent le relais en approchant.
        for landmark in world.campaignLandmarks {
            let ldx = landmark.center.x - playerPos.x
            let ldz = landmark.center.z - playerPos.z
            if ldx * ldx + ldz * ldz > 460 * 460 { continue }
            let dist = simd_length(landmark.center - playerPos)
            // Emprise entière, pas seulement le centre : un
            // bâtiment à cheval sur l'anneau garde sa silhouette
            // tant que toutes ses briques ne sont pas résidentes.
            let half = landmark.size / 2
            let corners = [
                SIMD3(landmark.center.x - half.x, 0,
                      landmark.center.z - half.z),
                SIMD3(landmark.center.x + half.x, 0,
                      landmark.center.z - half.z),
                SIMD3(landmark.center.x - half.x, 0,
                      landmark.center.z + half.z),
                SIMD3(landmark.center.x + half.x, 0,
                      landmark.center.z + half.z)]
            let outsideRing = !isUnifiedWorld
                || corners.contains { !chunkWindow.isInRing($0) }
            if outsideRing || dist > 58 {
                boxes.append(BoxInstance(
                    center: landmark.center, size: landmark.size,
                    yaw: 0, pitch: 0, color: landmark.color,
                    emissive: mode == .transition ? 0.22 : 0.05))
            }
        }
        return boxes
    }
}


// MARK: - Humains voxel, sang voxel, couteau et pistolets

extension GameViewController {
    func activeProperty() -> PropertyDef {
        CampaignCatalog.properties.first {
            $0.id == campaign.state.activeHQ
        } ?? CampaignCatalog.properties[0]
    }

    /// Achat depuis le panneau : confirmation explicite,
    /// visite libre d'abord toujours possible (portes
    /// ouvertes sans verrou de propriété).
    func confirmBuyProperty(_ property: PropertyDef) {
        guard campaign.state.cash >= property.price else {
            toast("Cash insuffisant pour \(property.title) — visite libre quand même")
            sound.play("empty", volume: 0.7)
            return
        }
        let alert = UIAlertController(
            title: "Acheter \(property.title) ?",
            message: "\(property.price) € — le QG et le PC "
                + "déménagent ici, sécurité désactivée chez "
                + "toi, panneau retiré. Tu peux d'abord "
                + "visiter librement, portes ouvertes.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(
            title: "Visiter d'abord", style: .cancel))
        alert.addAction(UIAlertAction(
            title: "Acheter", style: .default) { [weak self] _ in
            self?.buyProperty(property)
        })
        present(alert, animated: true)
    }

    func buyProperty(_ property: PropertyDef) {
        guard !devBlankMapActive else {
            toast("Map dev vide : achat bloqué, restaure d'abord")
            return
        }
        let owned = campaign.state.ownsProperty(property.id)
        guard campaign.state.activeHQ != property.id else { return }
        guard owned || campaign.state.cash >= property.price else {
            toast("Cash insuffisant pour \(property.title)")
            sound.play("empty", volume: 0.7)
            return
        }
        campaign.update { state in
            if !owned {
                state.cash -= property.price
                state.totalSpent += property.price
                state.setFlag("property-\(property.id)")
            }
            state.flags.removeAll { $0.hasPrefix("hq-") }
            state.setFlag("hq-\(property.id)")
        }
        // Sécurité du nouveau chez-soi désactivée, police retirée.
        clearSecurityAtHome()
        sound.play("success", volume: 0.9)
        toast("\(property.title) : nouveau QG, PC déplacé, "
              + "sécurité désactivée chez toi")
        // Le QG et le PC déménagent : rechargement propre du hub
        // dans la propriété active, delta de l'ancien QG sauvé.
        startCampaign(mode: .hub, title: property.title,
                      objective: "Nouveau QG — le PC est ici")
    }

    // MARK: Propriétaire, boutiques physiques, livraison

    /// Sécurité désactivée chez soi : propriété possédée ou QG
    /// actif, hors contrat. Le Contrat 03 villa avant achat et le
    /// Contrat 05 hangar encerclé gardent leur sécurité.
    func ownerSecurityExempt(at pos: SIMD3<Float>) -> Bool {
        guard isCampaign, currentContract == nil else { return false }
        // Monde unifié : plus de bulle hub entière, seules les
        // zones des propriétés possédées sont chez soi.
        guard isUnifiedWorld else { return false }
        let s = campaign.state
        func inZone(_ x0: Float, _ x1: Float,
                    _ z0: Float, _ z1: Float) -> Bool {
            pos.x >= x0 && pos.x <= x1 && pos.z >= z0 && pos.z <= z1
        }
        if s.ownsProperty("hangar")
            && inZone(47.6, 103.6, 72, 130) {
            return true
        }
        if s.ownsProperty("villa")
            && inZone(864, 1024, 704, 832) {
            return true
        }
        if s.ownsProperty("maison-amis") && inZone(868, 892, 784, 804) {
            return true
        }
        if s.ownsProperty("loft-docks") && inZone(136, 164, 1256, 1280) {
            return true
        }
        if s.ownsProperty("atelier-est") && inZone(812, 844, 1224, 1252) {
            return true
        }
        if s.ownsProperty("penthouse-centre")
            && inZone(1594, 1614, 604, 626) {
            return true
        }
        if s.ownsProperty("ferme-campagne")
            && inZone(186, 214, 588, 620) {
            return true
        }
        if s.ownsProperty("villa-sud") && inZone(1272, 1304, 1318, 1342) {
            return true
        }
        if s.ownsProperty("villa-cap")
            && inZone(1216, 1280, 96, 176) {
            return true
        }
        if s.ownsProperty("villa-cap-lointain")
            && inZone(1696, 1760, 128, 208) {
            return true
        }
        // Pas de bulle PC générique : seule une propriété
        // réellement possédée désactive sa sécurité.
        return false
    }

    /// Achat/déplacement QG : sécurité maison coupée. Une
    /// poursuite en cours devient recherche dehors, elle ne
    /// s'efface pas instantanément par un achat.
    func clearSecurityAtHome() {
        alarmTriggered = false
        detection = 0
        detectingCamera = false
        if alertLevel > 0 {
            preserveAlertOnLoad = true
            policeLastContactAge = max(policeLastContactAge, 3)
            policeSearchTimer = policeSearchDuration(
                level: alertLevel)
            for i in world.vehicles.indices
            where isPoliceUnit(world.vehicles[i]) {
                world.vehicles[i].policeState = .search
            }
            for i in people.indices
            where people[i].role == .police
                && !people[i].policeScripted {
                people[i].policeState = .search
            }
        }
        refreshCampaignHUD()
    }

    // MARK: Réparer / réinitialiser la map

    func propertyZoneRect(_ id: String) -> MapRect? {
        switch id {
        case "hangar": return MapRect(minX: 47.6, maxX: 103.6,
                                      minZ: 72, maxZ: 130)
        case "villa": return MapRect(minX: 864, maxX: 1024,
                                     minZ: 704, maxZ: 832)
        case "maison-amis": return MapRect(minX: 868, maxX: 892,
                                           minZ: 784, maxZ: 804)
        case "loft-docks": return MapRect(minX: 136, maxX: 164,
                                          minZ: 1256, maxZ: 1280)
        case "atelier-est": return MapRect(minX: 812, maxX: 844,
                                           minZ: 1224, maxZ: 1252)
        case "penthouse-centre":
            return MapRect(minX: 1594, maxX: 1614, minZ: 604, maxZ: 626)
        case "ferme-campagne":
            return MapRect(minX: 186, maxX: 214, minZ: 588, maxZ: 620)
        case "villa-sud":
            return MapRect(minX: 1272, maxX: 1304, minZ: 1318, maxZ: 1342)
        case "villa-cap":
            return MapRect(minX: 1216, maxX: 1280,
                           minZ: 96, maxZ: 176)
        case "villa-cap-lointain":
            return MapRect(minX: 1696, maxX: 1760,
                           minZ: 128, maxZ: 208)
        default: return nil
        }
    }

    func safeRespawnPosition(preferred: SIMD3<Float>) -> SIMD3<Float> {
        func free(_ pos: SIMD3<Float>) -> Bool {
            guard pos.x > 2, pos.x < 1918, pos.z > 2, pos.z < 1534,
                  let ground = world.groundHeightAt(
                    x: pos.x, z: pos.z,
                    fromY: World.groundMeters + 8),
                  abs(ground - World.groundMeters) < 3,
                  !world.isSolidAt(SIMD3(pos.x, ground + 0.9, pos.z)),
                  !world.isSolidAt(SIMD3(pos.x, ground + 1.6, pos.z)),
                  world.materialAt(SIMD3(pos.x, ground + 0.4, pos.z))
                    != Mat.water else { return false }
            return !world.vehicles.contains {
                simd_length(SIMD3($0.pos.x - pos.x, 0,
                                  $0.pos.z - pos.z)) < 3.2
            }
        }
        if free(preferred) {
            let ground = world.groundHeightAt(
                x: preferred.x, z: preferred.z,
                fromY: World.groundMeters + 8) ?? preferred.y
            return SIMD3(preferred.x, ground, preferred.z)
        }
        for radius in [Float(2), 4, 6, 9, 12] {
            for k in 0..<16 {
                let angle = Float(k) / 16 * 2 * Float.pi
                let candidate = preferred + SIMD3(
                    cos(angle) * radius, 0, sin(angle) * radius)
                if free(candidate) {
                    let ground = world.groundHeightAt(
                        x: candidate.x, z: candidate.z,
                        fromY: World.groundMeters + 8)
                        ?? World.groundMeters
                    return SIMD3(candidate.x, ground, candidate.z)
                }
            }
        }
        return world.spawn
    }

    func respawnDealerVehiclesIfMissing() {
        let spawn = world.campaignMarkers["dealer-spawn"]
            ?? SIMD3(209, World.groundMeters, 140)
        var offset: Float = 0
        for vehicle in CampaignCatalog.dealerVehicles
        where campaign.state.hasFlag("vehicle-\(vehicle.id)")
            && !world.vehicles.contains(where: {
                $0.name == vehicle.title
            }) {
            let before = world.vehicles.count
            world.registerVehicle(
                cx: Int((spawn.x + offset) * 10),
                cz: Int(spawn.z * 10),
                baseY: World.groundY + 1, alongX: true,
                length: vehicle.length, width: vehicle.width,
                color: vehicle.color, van: vehicle.van,
                name: vehicle.title)
            if world.vehicles.count > before {
                world.vehicles[before].drivable = true
            }
            offset += 7
        }
    }

    @objc func repairPropertyTapped() {
        guard !devBlankMapActive else {
            toast("Map dev vide : aucune propriété à réparer, "
                  + "cash conservé")
            return
        }
        guard isCampaign, currentContract == nil else {
            toast("Réparation impossible pendant un contrat")
            return
        }
        let price = 800
        guard campaign.state.cash >= price else {
            toast("Cash insuffisant : réparation \(price) €")
            return
        }
        let scope = "la propriété où tu te trouves (ou ton QG)"
        let alert = UIAlertController(
            title: "Réparer \(scope) ?",
            message: "Milo rebouche les dégâts de \(scope) pour "
                + "\(price) €. Cash, propriétés, contrats, "
                + "inventaire et le reste de la ville sont conservés.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(
            title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(
            title: "Réparer — \(price) €", style: .default) {
                [weak self] _ in
                self?.performPropertyRepair(price: price)
            })
        present(alert, animated: true)
    }

    func performPropertyRepair(price: Int) {
        guard !devBlankMapActive,
              campaign.state.cash >= price else { return }
        removeTemporaryBarrages()
        // Monde unifié : propriété possédée contenant le
        // joueur, sinon QG actif, toujours dans la même map.
        var targetID = campaign.state.activeHQ
        for property in CampaignCatalog.properties
        where campaign.state.ownsProperty(property.id) {
            if let rect = propertyZoneRect(property.id),
               rect.contains(x: playerPos.x, z: playerPos.z) {
                targetID = property.id
            }
        }
        guard let rect = propertyZoneRect(targetID) else {
            toast("Propriété introuvable dans la map")
            return
        }
        campaign.update { state in
            state.cash -= price
            state.totalSpent += price
        }
        let pristine = World()
        pristine.buildCapSaphirOpenWorld(
            trophies: campaign.state.trophies,
            hqID: campaign.state.activeHQ)
        // Chunks streamés détaillés du périmètre (caps) et
        // leurs deltas disque effacés : sinon la copie
        // effacerait le quartier puis les dégâts streamés
        // se réappliqueraient à la régénération.
        let repairChunks = world.chunksIntersecting(rect: rect)
        for chunk in repairChunks {
            _ = pristine.generateStreamChunk(chunk)
            try? FileManager.default.removeItem(
                at: UserStorage.chunkDeltaURL(
                    kind: "openworld",
                    chunkX: chunk.x, chunkZ: chunk.z))
            persistedStreamChunks.insert(chunk)
        }
        let copied = world.copyRegion(from: pristine, rect: rect)
        // Butins de la zone réparée : de nouveau présents.
        for i in world.loot.indices
        where rect.contains(x: world.loot[i].pos.x,
                            z: world.loot[i].pos.z) {
            world.loot[i].taken = false
            world.takenLootNames.remove(world.loot[i].name)
        }
        playerPos = safeRespawnPosition(preferred: playerPos)
        playerVel = .zero
        saveCampaignDelta()
        sound.play("success", volume: 0.8)
        toast("Propriété réparée (\(copied) briques) — "
              + "accès dégagé")
        showScreen(.playing)
        refreshCampaignHUD()
    }

    @objc func resetMapTapped() {
        guard isCampaign else { return }
        guard !devBlankMapActive else {
            toast("Map dev vide déjà effacée — restauration "
                  + "dans l'éditeur dev")
            return
        }
        let alert = UIAlertController(
            title: "Réinitialiser la map ?",
            message: "Conservés : cash, propriétés, QG, contrats, "
                + "trophées, inventaire, améliorations et munitions. "
                + "Perdus dans le périmètre choisi : dégâts, "
                + "véhicules déplacés/détruits et butins pris. "
                + "Les véhicules du concessionnaire achetés "
                + "réapparaissent au concessionnaire.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(
            title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(
            title: "Réinitialiser la ville",
            style: .destructive) { [weak self] _ in
                self?.performMapReset(city: true, hubs: false)
            })
        alert.addAction(UIAlertAction(
            title: "Réinitialiser le QG actuel",
            style: .destructive) { [weak self] _ in
                self?.performMapReset(city: false, hubs: true)
            })
        alert.addAction(UIAlertAction(
            title: "Ville + tous les QG",
            style: .destructive) { [weak self] _ in
                self?.performMapReset(city: true, hubs: true)
            })
        present(alert, animated: true)
    }

    func performMapReset(city: Bool, hubs: Bool) {
        guard !devBlankMapActive else { return }
        if currentContract != nil {
            _ = settleContract(success: false,
                               reason: "Réinitialisation")
            currentContract = nil
        }
        syncAmmoToInventory()
        removeTemporaryBarrages()
        alertLevel = 0; alertHeat = 0
        policeLastKnownPos = nil
        policeLastContactAge = 999
        policeSearchTimer = 0
        alarmTriggered = false
        detection = 0
        suppressNextDeltaSave = true
        if city {
            // Suppression complète, legacy racine compris :
            // sans lui, `migrate` recopierait le delta
            // d'avant la mise à jour et seul le ravage récent
            // resettait. Butins pris et trailer véhicules
            // vivent dans ce delta : ils partent avec.
            UserStorage.removeDelta(kind: "openworld")
            UserStorage.removeChunkDeltas(kind: "openworld")
            persistedStreamChunks = []
        }
        if city || hubs {
            // Anciens deltas hub séparés, archives migrées et
            // fichiers racine : jamais de résurrection du
            // ravage pré-monde-unifié après reset, quel que
            // soit le périmètre.
            UserStorage.removeDelta(kind: "hub")
            for property in CampaignCatalog.properties {
                UserStorage.removeDelta(
                    kind: "hub-\(property.id)")
            }
        }
        if hubs && !city {
            // QG seul : zone du QG actif rebouchée dans la map
            // unifiée, reste de la ville intact, delta sauvé
            // avant rechargement au QG. Le pristine inclut les
            // chunks streamés détaillés du périmètre (caps :
            // phare et cottage), pas seulement la base
            // sentinelle, sinon la copie effacerait le quartier.
            if let rect = propertyZoneRect(
                campaign.state.activeHQ) {
                // Débris posés et portes finalisées avant copie :
                // rien ne se redépose sur la zone réinitialisée.
                settleAllVoxelBodies()
                world.finalizeDoorAnimations()
                let chunks = world.chunksIntersecting(rect: rect)
                let pristine = World()
                pristine.buildCapSaphirOpenWorld(
                    trophies: campaign.state.trophies,
                    hqID: campaign.state.activeHQ)
                for chunk in chunks {
                    _ = pristine.generateStreamChunk(chunk)
                }
                _ = world.copyRegion(from: pristine, rect: rect)
                // Deltas par chunk du périmètre : effacés, sinon
                // les dégâts streamés se réappliqueraient à la
                // régénération du chunk.
                for chunk in chunks {
                    try? FileManager.default.removeItem(
                        at: UserStorage.chunkDeltaURL(
                            kind: "openworld",
                            chunkX: chunk.x, chunkZ: chunk.z))
                    persistedStreamChunks.insert(chunk)
                }
                // Butins du périmètre de nouveau présents, y
                // compris ceux pas encore générés (noms par
                // chunk dans le trailer du delta global).
                for i in world.loot.indices
                where rect.contains(x: world.loot[i].pos.x,
                                    z: world.loot[i].pos.z) {
                    world.loot[i].taken = false
                    world.takenLootNames.remove(world.loot[i].name)
                }
                world.takenLootNames = world.takenLootNames
                    .filter { name in
                        !chunks.contains {
                            name.hasSuffix(
                                " \($0.x)-\($0.z)")
                        }
                    }
                // Véhicules du périmètre remis à leur place et
                // état pristine ; ceux du concessionnaire
                // achetés réapparaissent au concessionnaire au
                // rechargement (flag conservé).
                // Index conducteur invalidé par le retrait :
                // sortie propre, rechargement au spawn QG.
                if drivingIndex != nil { exitVehicleState() }
                world.vehicles.removeAll {
                    rect.contains(x: $0.pos.x, z: $0.pos.z)
                }
                for vehicle in pristine.vehicles
                where rect.contains(x: vehicle.pos.x,
                                    z: vehicle.pos.z)
                    && !world.vehicles.contains(where: {
                        $0.name == vehicle.name
                    }) {
                    world.vehicles.append(vehicle)
                }
                suppressNextDeltaSave = false
                saveCampaignDelta()
                suppressNextDeltaSave = true
            }
        }
        campaign.save()
        sound.play("success", volume: 0.8)
        if hubs {
            startCampaign(mode: .hub, title: loadingTitleFor(.hub),
                          objective: "Map réinitialisée — "
                              + "cash et propriétés conservés")
        } else {
            startCampaign(mode: .openWorld, title: "Cap-Saphir",
                          objective: "Ville réinitialisée — "
                              + "cash et propriétés conservés")
        }
    }


    // MARK: Réparation par chunk + stockage + Game Center

    /// Inventaire des chunks abîmés et réparation ciblée :
    /// 25 € par chunk modifié, plafond 800 €. Seuls les chunks
    /// choisis redeviennent pristine ; butins de ces chunks
    /// restaurés, véhicules préservés sur place.
    @objc func repairChunksTapped() {
        guard !devBlankMapActive else {
            toast("Map dev vide : aucun chunk officiel à réparer")
            return
        }
        guard isCampaign, currentContract == nil,
              !pristineKind.isEmpty else {
            toast("Réparation par chunk : campagne libre seulement")
            return
        }
        let modified = world.verifiedModifiedChunks(
            pristineHashes: pristineHashes)
        guard !modified.isEmpty else {
            toast("Aucun chunk abîmé : ville intacte")
            return
        }
        let playerChunk = World.ChunkCoord(
            x: min(59, max(0, Int(playerPos.x / 32))),
            z: min(47, max(0, Int(playerPos.z / 32))))
        var propertyChunks: Set<World.ChunkCoord> = []
        if isUnifiedWorld {
            var targetID = campaign.state.activeHQ
            for property in CampaignCatalog.properties
            where campaign.state.ownsProperty(property.id) {
                if let rect = propertyZoneRect(property.id),
                   rect.contains(x: playerPos.x, z: playerPos.z) {
                    targetID = property.id
                }
            }
            if let rect = propertyZoneRect(targetID) {
                propertyChunks = world.chunksIntersecting(rect: rect)
                    .intersection(Set(modified.keys))
            }
        }
        func price(_ chunks: Set<World.ChunkCoord>) -> Int {
            min(800, chunks.count * 25)
        }
        let allChunks = Set(modified.keys)
        let brickCount = modified.values.reduce(0, +)
        let alert = UIAlertController(
            title: "Chunks abîmés : \(modified.count)",
            message: "\(brickCount) briques modifiées. "
                + "25 € par chunk, plafond 800 €. Seuls les "
                + "chunks choisis sont réparés ; butin déjà pris "
                + "non restauré, véhicules préservés, reste "
                + "de la ville intact.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(
            title: "Annuler", style: .cancel))
        if modified[playerChunk] != nil {
            alert.addAction(UIAlertAction(
                title: "Chunk actuel — \(price([playerChunk])) €",
                style: .default) { [weak self] _ in
                self?.performChunkRepair(
                    chunks: [playerChunk],
                    price: price([playerChunk]))
            })
        }
        if !propertyChunks.isEmpty
            && propertyChunks != allChunks {
            alert.addAction(UIAlertAction(
                title: "Propriété/QG (\(propertyChunks.count) "
                    + "chunks) — \(price(propertyChunks)) €",
                style: .default) { [weak self] _ in
                self?.performChunkRepair(
                    chunks: propertyChunks,
                    price: price(propertyChunks))
            })
        }
        alert.addAction(UIAlertAction(
            title: "Tout réparer (\(allChunks.count) chunks) — "
                + "\(price(allChunks)) €",
            style: .default) { [weak self] _ in
            self?.performChunkRepair(
                chunks: allChunks, price: price(allChunks))
        })
        present(alert, animated: true)
    }

    func pristineCacheData() -> Data? {
        let url = UserStorage.pristineCacheURL(
            kind: pristineCacheKind.isEmpty
                ? pristineKind : pristineCacheKind,
            trophies: campaign.state.trophies)
        if let data = try? Data(contentsOf: url) { return data }
        // Premier usage sans cache : génération pristine unique,
        // puis cache disque pour toutes les réparations futures.
        let pristine = World()
        if pristineKind == "openworld" {
            pristine.buildCapSaphirOpenWorld(
                trophies: campaign.state.trophies,
                hqID: campaign.state.activeHQ)
        } else if pristineKind == "hub" {
            pristine.buildHangarCotier(
                trophies: campaign.state.trophies)
        } else if pristineKind.hasPrefix("hub-") {
            pristine.buildPropertyHQ(
                id: String(pristineKind.dropFirst(4)),
                trophies: campaign.state.trophies)
        } else {
            return nil
        }
        let data = World.encodePristineCache(
            pristine.capturePristineSnapshot())
        try? data.write(to: url, options: .atomic)
        return data
    }

    func performChunkRepair(chunks: Set<World.ChunkCoord>,
                            price: Int) {
        guard !devBlankMapActive,
              campaign.state.cash >= price else {
            toast("Cash insuffisant : \(price) €")
            return
        }
        guard let cache = pristineCacheData() else {
            toast("Cache pristine indisponible")
            return
        }
        removeTemporaryBarrages()
        // Débris posés et portes finalisées avant copie : rien
        // ne se redépose sur la zone réparée.
        settleAllVoxelBodies()
        world.finalizeDoorAnimations()
        // Chunks streamés : régénération déterministe pristine
        // + delta disque effacé. Autres chunks : cache pristine.
        let streamChunks = chunks.filter {
            StreamWorld.district(of: $0) != nil
        }
        let coreChunks = chunks.subtracting(streamChunks)
        var streamRepaired = 0
        for chunk in streamChunks {
            if world.regenerateStreamChunk(chunk) {
                streamRepaired += 1
                for bi in world.chunkBrickIndices(chunk) {
                    pristineHashes[bi] = world.brickHash16(bi)
                }
                world.clearModifiedBricks(in: chunk)
                try? FileManager.default.removeItem(
                    at: UserStorage.chunkDeltaURL(
                        kind: "openworld", chunkX: chunk.x,
                        chunkZ: chunk.z))
                persistedStreamChunks.insert(chunk)
            }
        }
        let coreResult = coreChunks.isEmpty
            ? (repaired: 0, failed: 0)
            : world.repairChunks(
                fromPristineCache: cache, chunks: coreChunks,
                pristineHashes: pristineHashes)
        let result = (repaired: coreResult.repaired
                          + streamRepaired,
                      failed: coreResult.failed)
        guard coreResult.repaired >= 0 else {
            toast("Cache pristine invalide : réparation annulée")
            return
        }
        // Débit après succès seulement, au prorata si plafond.
        let charged = result.failed == 0 ? price
            : price * result.repaired
                / max(1, result.repaired + result.failed)
        campaign.update { state in
            state.cash -= charged
            state.totalSpent += charged
        }
        // Butin déjà pris non restauré (pas de ferme à cash) ;
        // véhicules et joueur préservés, respawn sûr si coincé.
        playerPos = safeRespawnPosition(preferred: playerPos)
        playerVel = .zero
        saveCampaignDelta()
        sound.play("success", volume: 0.8)
        toast("\(chunks.count) chunk(s) réparé(s), "
              + "\(result.repaired) briques — \(charged) €"
              + (result.failed > 0
                 ? " (\(result.failed) briques au plafond)"
                 : ""))
        refreshCampaignHUD()
        showScreen(.playing)
    }

    @objc func exportSaveTapped() {
        if isCampaign {
            syncAmmoToInventory()
            saveCampaignDelta()
            campaign.save()
        }
        guard let url = UserStorage.writeExportFile() else {
            toast("Export impossible")
            return
        }
        let share = UIActivityViewController(
            activityItems: [url], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = view
        present(share, animated: true)
        toast("Sauvegarde exportée (\(UserStorage.formattedSize))")
    }

    @objc func importSaveTapped() {
        let types = [UTType(filenameExtension: "vmsave")
                     ?? .data, .data]
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    @objc func gameCenterTapped() {
        GameCenterService.shared.authenticate(
            presenting: self) { [weak self] ok in
            guard let self = self else { return }
            if ok {
                GameCenterService.shared.syncProgress(
                    state: self.campaign.state)
                self.toast(GameCenterService.shared.statusText)
            } else {
                self.toast("Game Center indisponible : "
                           + "capability ou compte absent, "
                           + "le jeu continue sans")
            }
        }
    }

    @objc func cloudSaveTapped() {
        if isCampaign {
            syncAmmoToInventory()
            saveCampaignDelta()
            campaign.save()
        }
        GameCenterService.shared.saveToCloud { [weak self] ok in
            self?.toast(ok
                ? "Sauvegarde cloud Game Center envoyée"
                : "Cloud Game Center indisponible")
        }
    }

    @objc func cloudLoadTapped() {
        GameCenterService.shared.loadFromCloud {
            [weak self] ok in
            guard let self = self else { return }
            if ok {
                UserStorage.clearDevBlankMap()
                self.refreshDevLayoutButtons()
                self.campaign.reload()
                self.toast("Sauvegarde cloud restaurée")
                self.startCampaign(
                    mode: .hub, title: self.loadingTitleFor(.hub),
                    objective: "Sauvegarde cloud Game Center")
            } else {
                self.toast("Aucune sauvegarde cloud lisible")
            }
        }
    }

    @objc func clearCacheTapped() {
        UserStorage.clearCache()
        toast("Cache effacé — sauvegardes intactes")
    }

    func orderCampaignItemOnline(_ item: ShopItem) {
        guard !devBlankMapActive else {
            toast("Map dev vide : commandes bloquées, "
                  + "restaure d'abord")
            return
        }
        // Réparations : service Milo immédiat, pas un colis.
        if item.id == "repair-vehicle" || item.id == "repair-world" {
            buyCampaignItem(item)
            return
        }
        let now = Date().timeIntervalSince1970
        if let ready = campaign.orderOnline(item, now: now) {
            sound.play("success", volume: 0.7)
            toast("\(item.title) commandé — livraison au QG dans "
                  + "\(Int(ready - now)) s")
        } else {
            toast("Cash insuffisant, déjà installé ou déjà commandé")
            sound.play("empty", volume: 0.7)
        }
    }

    /// Vérifie les livraisons arrivées : toast + mail implicite
    /// via le badge commandes du PC, colis récupérable au QG.
    func updateDeliveries(dt: Float) {
        guard isCampaign, !devBlankMapActive else { return }
        deliveryTimer -= dt
        guard deliveryTimer <= 0 else { return }
        deliveryTimer = 1
        let arrived = campaign.refreshDeliveries(
            now: Date().timeIntervalSince1970)
        if !arrived.isEmpty {
            let titles = arrived.map { order in
                CampaignCatalog.shop.first {
                    $0.id == order.itemID
                }?.title ?? order.itemID
            }.joined(separator: ", ")
            sound.play("success", volume: 0.8)
            toast("Colis livré au QG : \(titles) — récupère-le près du PC")
        }
    }

    func collectDeliveryPackages() {
        let items = campaign.collectDeliveries()
        guard !items.isEmpty else { return }
        chargeAmmo = campaign.state.inventory["charge"] ?? chargeAmmo
        rocketAmmo = campaign.state.inventory["rocket"] ?? rocketAmmo
        bulletAmmo = campaign.state.inventory["bullet"] ?? bulletAmmo
        let soins = campaign.state.inventory["soin"] ?? 0
        let snacks = campaign.state.inventory["snack"] ?? 0
        if soins + snacks > 0 {
            let cap: Float = campaign.state.hasUpgrade("armor")
                ? 150 : 100
            health = min(cap, health + Float(soins * 50
                                             + snacks * 25))
            campaign.update { state in
                state.inventory["soin"] = 0
                state.inventory["snack"] = 0
            }
        }
        if campaign.state.hasUpgrade("armor") {
            health = max(health, 150)
        }
        rebuildHotbar()
        sound.play("pickup", volume: 0.9)
        toast("Colis récupéré : "
              + items.map { $0.title }.joined(separator: ", "))
    }

    func buyDealerVehicle(_ vehicle: VehicleDef) {
        guard !devBlankMapActive else {
            toast("Map dev vide : achat bloqué, restaure d'abord")
            return
        }
        guard campaign.state.cash >= vehicle.price else {
            toast("Cash insuffisant pour \(vehicle.title)")
            sound.play("empty", volume: 0.7)
            return
        }
        campaign.update { state in
            state.cash -= vehicle.price
            state.totalSpent += vehicle.price
            state.setFlag("vehicle-\(vehicle.id)")
        }
        let spawn = world.campaignMarkers["dealer-spawn"]
            ?? SIMD3(209, World.groundMeters, 140)
        let before = world.vehicles.count
        world.registerVehicle(
            cx: Int(spawn.x * 10), cz: Int(spawn.z * 10),
            baseY: World.groundY + 1, alongX: true,
            length: vehicle.length, width: vehicle.width,
            color: vehicle.color, van: vehicle.van,
            name: vehicle.title)
        if world.vehicles.count > before {
            world.vehicles[before].drivable = true
        }
        saveCampaignDelta()
        sound.play("success", volume: 0.9)
        toast("\(vehicle.title) — clés en main, sur le parvis")
        refreshCampaignHUD()
    }

    func openPhysicalShop(kind: String) {
        actionHeld = false
        gasHeld = false; brakeHeld = false; handbrakeHeld = false
        if kind == "dealer" {
            physicalShopView.show(
                title: "Concessionnaire — plaine centrale",
                subtitle: "Véhicules neufs et d'occasion, clés en main. "
                    + "Le véhicule acheté attend sur le parvis, "
                    + "prêt à conduire.",
                items: [], vehicles: CampaignCatalog.dealerVehicles)
        } else if kind != "armurier" {
            let catalogs: [String: (String, String, Set<String>)] = [
                "epicerie": ("Épicerie de quartier",
                             "Snacks, kits de soin et cartouches, sans délai.",
                             ["snack", "soin", "bullet-pack"]),
                "quincaillerie": ("Quincaillerie",
                                  "Outils de démolition et explosifs sur place.",
                                  ["knife", "sledge-plus",
                                   "torch-plus", "charge-pack"]),
                "pharmacie": ("Pharmacie",
                              "Kits de soin et veste renforcée, tout de suite.",
                              ["soin", "snack", "armor"]),
                "cafe": ("Café du coin",
                         "Sandwich, café serré, on repart d'aplomb.",
                         ["snack", "soin"]),
                "garage": ("Garage de quartier",
                           "Réparations et moteur, clés en main.",
                           ["repair-vehicle", "engine",
                            "charge-pack"])]
            let entry = catalogs[kind]
                ?? ("Commerce", "Achat sur place.", ["snack"])
            physicalShopView.show(
                title: entry.0, subtitle: entry.1,
                items: CampaignCatalog.shop.filter {
                    entry.2.contains($0.id)
                },
                vehicles: [])
        } else {
            let armurierIDs: Set<String> = [
                "knife", "pistol", "revolver", "auto-pistol",
                "bullet-pack", "charge-pack", "rocket-pack",
                "sledge-plus", "torch-plus", "armor"]
            physicalShopView.show(
                title: "Armurier — zone des ateliers",
                subtitle: "Armes, cartouches et explosifs sur place, "
                    + "sans délai de livraison.",
                items: CampaignCatalog.shop.filter {
                    armurierIDs.contains($0.id)
                },
                vehicles: [])
        }
        sound.play("click", volume: 0.7)
        showScreen(.shop)
        view.bringSubviewToFront(physicalShopView)
    }

    // MARK: Corps rigides voxel (morceaux structurels)

    func addVoxelBodies(_ newBodies: [VoxelBody]) {
        voxelBodies.append(contentsOf: newBodies)
        let cap = isPad ? 20 : 32
        while voxelBodies.count > cap {
            settleVoxelBody(voxelBodies.removeFirst())
        }
    }

    /// Pose un corps dans la grille (rasterisation de ses voxels
    /// transformés, variante gravats) : persistant, sauvegardé
    /// par les briques. Repli dépôt échantillonné si encastré.
    func settleVoxelBody(_ body: VoxelBody) {
        var placed = 0
        var byMaterial: [UInt8: Int] = [:]
        for v in body.voxels {
            let local = SIMD3(Float(v.dx), Float(v.dy), Float(v.dz))
                * World.voxelSize
            let worldPos = body.pos + body.orientation.act(local)
            let c = world.voxelCoord(worldPos)
            let existing = world.voxel(c.0, c.1, c.2)
            if existing == Mat.air || existing == Mat.water {
                world.setVoxel(c.0, c.1, c.2,
                               Mat.rubbleVariant(for: v.material))
                placed += 1
            } else {
                byMaterial[v.material, default: 0] += 1
            }
        }
        if placed < body.voxelCount / 2 {
            for (material, count) in byMaterial {
                pendingDeposits.append((
                    center: body.pos, material: material,
                    count: min(3000, count / 2)))
            }
        }
        scheduleCollapse()
    }

    func settleAllVoxelBodies() {
        let bodies = voxelBodies
        voxelBodies.removeAll()
        for body in bodies { settleVoxelBody(body) }
        // Dépôts en attente soldés avant sauvegarde/delta.
        for job in pendingDeposits {
            world.depositRubble(center: job.center,
                                material: job.material,
                                voxelCount: job.count,
                                avoidingPlayer: playerPos)
        }
        pendingDeposits.removeAll()
        for chunk in rubbleChunks {
            world.depositRubble(center: chunk.pos,
                                material: chunk.material,
                                voxelCount: chunk.voxelCount,
                                avoidingPlayer: playerPos)
        }
        rubbleChunks.removeAll()
    }

    /// Fracture d'impact : bande de fissure par le centre, BFS
    /// des composantes restantes, sous-corps héritant du
    /// mouvement. Fragment trop petit = gravats.
    func fractureVoxelBody(_ body: VoxelBody,
                           impactSpeed: Float) -> [VoxelBody] {
        var remaining: [String: BodyVoxel] = [:]
        for v in body.voxels {
            // Bande de fissure diagonale par le centre.
            if abs(Int(v.dx) + Int(v.dz)) <= 1 { continue }
            remaining["\(v.dx),\(v.dy),\(v.dz)"] = v
        }
        var parts: [VoxelBody] = []
        while !remaining.isEmpty && parts.count < 4 {
            let seed = remaining.values.first!
            var component: [BodyVoxel] = []
            var stack = [seed]
            remaining.removeValue(
                forKey: "\(seed.dx),\(seed.dy),\(seed.dz)")
            while let v = stack.popLast() {
                component.append(v)
                for (dx, dy, dz) in [(1, 0, 0), (-1, 0, 0),
                                     (0, 1, 0), (0, -1, 0),
                                     (0, 0, 1), (0, 0, -1)] {
                    let key = "\(Int(v.dx) + dx),\(Int(v.dy) + dy),"
                        + "\(Int(v.dz) + dz)"
                    if let next = remaining.removeValue(forKey: key) {
                        stack.append(next)
                    }
                }
            }
            if component.count < 40 {
                addRubbleChunks([RubbleChunk(
                    pos: body.pos,
                    vel: body.vel + SIMD3(
                        Float.random(in: -1...1), 1,
                        Float.random(in: -1...1)),
                    material: component.first?.material ?? Mat.rubble,
                    size: 0.30, voxelCount: component.count / 2,
                    yaw: Float.random(in: 0...6.28), pitch: 0,
                    spinYaw: 2, spinPitch: 2)])
                continue
            }
            var cx: Float = 0, cy: Float = 0, cz: Float = 0
            for v in component {
                cx += Float(v.dx); cy += Float(v.dy); cz += Float(v.dz)
            }
            let n = Float(component.count)
            let center = (Int((cx / n).rounded()),
                          Int((cy / n).rounded()),
                          Int((cz / n).rounded()))
            var radius: Float = 0.2
            let voxels = component.map { v -> BodyVoxel in
                let dx = Int(v.dx) - center.0
                let dy = Int(v.dy) - center.1
                let dz = Int(v.dz) - center.2
                radius = max(radius, sqrt(Float(
                    dx * dx + dy * dy + dz * dz)) * World.voxelSize)
                return BodyVoxel(dx: Int16(clamping: dx),
                                 dy: Int16(clamping: dy),
                                 dz: Int16(clamping: dz),
                                 material: v.material)
            }
            let offset = body.orientation.act(
                SIMD3(Float(center.0), Float(center.1),
                      Float(center.2)) * World.voxelSize)
            parts.append(VoxelBody(
                voxels: voxels, pos: body.pos + offset,
                vel: body.vel * 0.35 + SIMD3(
                    Float.random(in: -0.8...0.8), 0.6,
                    Float.random(in: -0.8...0.8)),
                orientation: body.orientation,
                angularVel: body.angularVel + SIMD3(
                    Float.random(in: -1.2...1.2), 0,
                    Float.random(in: -1.2...1.2)),
                radius: radius, burning: body.burning))
        }
        if parts.isEmpty {
            addRubbleChunks([RubbleChunk(
                pos: body.pos, vel: body.vel,
                material: body.voxels.first?.material ?? Mat.rubble,
                size: 0.36, voxelCount: min(3000, body.voxelCount / 2),
                yaw: 0, pitch: 0, spinYaw: 1, spinPitch: 1)])
        }
        _ = impactSpeed
        return parts
    }

    func updateVoxelBodies(dt: Float) {
        guard !voxelBodies.isEmpty else { return }
        var fractures = 0
        var i = 0
        while i < voxelBodies.count {
            voxelBodies[i].age += dt
            let inWater = world.materialAt(voxelBodies[i].pos)
                == Mat.water
            voxelBodies[i].vel.y -= (inWater ? 4.5 : 17) * dt
            if inWater {
                voxelBodies[i].vel *= max(0, 1 - 2.4 * dt)
                voxelBodies[i].angularVel *= max(0, 1 - 2 * dt)
            }
            let impactSpeed = -voxelBodies[i].vel.y
            voxelBodies[i].pos += voxelBodies[i].vel * dt
            let ang = voxelBodies[i].angularVel
            let angLen = simd_length(ang)
            if angLen > 0.001 {
                let dq = simd_quatf(angle: angLen * dt,
                                    axis: ang / angLen)
                voxelBodies[i].orientation = simd_normalize(
                    dq * voxelBodies[i].orientation)
            }
            // Contact : échantillon de voxels du corps, le plus
            // bas dans un solide donne le sol du morceau.
            let body = voxelBodies[i]
            let strideN = max(1, body.voxelCount / 160)
            var contactY: Float? = nil
            var idx = 0
            while idx < body.voxelCount {
                let v = body.voxels[idx]
                let p = body.pos + body.orientation.act(
                    SIMD3(Float(v.dx), Float(v.dy), Float(v.dz))
                        * World.voxelSize)
                if Mat.isSolid(world.materialAt(p)) {
                    contactY = max(contactY ?? p.y, p.y)
                }
                idx += strideN
            }
            let timedOut = body.age > 14
                || body.pos.y < 0.4
            if let contactY = contactY, body.vel.y <= 0 {
                // Seuil de fracture par matériau dominant.
                let dominant = body.voxels.first?.material ?? Mat.brick
                // Chute ~2,4 m pour fracturer la brique :
                // un disque de mur tombe entier, un toit de
                // très haut se casse au sol.
                let threshold: Float = Mat.hardness(dominant) <= 2
                    ? 7 : Mat.hardness(dominant) == 3 ? 9
                    : Mat.hardness(dominant) == 4 ? 11 : 13
                if impactSpeed > threshold && fractures < 2
                    && body.voxelCount >= 80 {
                    fractures += 1
                    let parts = fractureVoxelBody(
                        body, impactSpeed: impactSpeed)
                    voxelBodies.remove(at: i)
                    voxelBodies.append(contentsOf: parts)
                    sound.play("break", volume: 0.8)
                    spawnImpactBurst(
                        at: SIMD3(body.pos.x, contactY, body.pos.z),
                        normal: SIMD3(0, 1, 0), material: dominant,
                        count: 16, speed: 1.2)
                    continue
                }
                // Posé entier : rasterisation dans la grille.
                voxelBodies.remove(at: i)
                settleVoxelBody(body)
                if impactSpeed > 2.5 {
                    sound.play("break",
                               volume: clampf(impactSpeed / 12,
                                              0.3, 0.9))
                    spawnImpactBurst(
                        at: SIMD3(body.pos.x, contactY, body.pos.z),
                        normal: SIMD3(0, 1, 0), material: dominant,
                        count: 10, speed: 0.8)
                    // Dégâts d'impact au joueur sous le morceau.
                    let flat = simd_length(SIMD3(
                        playerPos.x - body.pos.x, 0,
                        playerPos.z - body.pos.z))
                    if flat < body.radius && playerPos.y < body.pos.y {
                        damage(min(45, impactSpeed * 3),
                               reason: "Écrasé par un morceau")
                    }
                }
                continue
            }
            if timedOut {
                voxelBodies.remove(at: i)
                settleVoxelBody(body)
                continue
            }
            i += 1
        }
    }

    /// Runs fusionnés par matériau le long de x local, plafond
    /// 256 boîtes par corps, orientation quaternion complète.
    func voxelBodyBoxes() -> [BoxInstance] {
        var boxes: [BoxInstance] = []
        for body in voxelBodies {
            if simd_length(body.pos - playerPos) > 90 { continue }
            let basis = simd_float3x3(body.orientation)
            var rows: [String: [BodyVoxel]] = [:]
            for v in body.voxels {
                rows["\(v.dy),\(v.dz),\(v.material)", default: []]
                    .append(v)
            }
            var bodyBoxes = 0
            for row in rows.values {
                let sorted = row.sorted { $0.dx < $1.dx }
                var start = 0
                while start < sorted.count {
                    var end = start
                    while end + 1 < sorted.count
                        && sorted[end + 1].dx == sorted[end].dx + 1 {
                        end += 1
                    }
                    let a = sorted[start]
                    let b = sorted[end]
                    let local = SIMD3(
                        (Float(a.dx) + Float(b.dx)) / 2,
                        Float(a.dy), Float(a.dz)) * World.voxelSize
                    var color = Mat.color(a.material)
                    color.w = a.material == Mat.glass ? 0.55 : 1
                    boxes.append(BoxInstance(
                        center: body.pos + body.orientation.act(local),
                        size: SIMD3(Float(end - start + 1)
                                        * World.voxelSize,
                                    World.voxelSize, World.voxelSize),
                        basis: basis, color: color, emissive: 0,
                        textureMaterial: Float(
                            Mat.originalMaterial(for: a.material)),
                        textureSeed: 7))
                    bodyBoxes += 1
                    if bodyBoxes >= 256 { break }
                    start = end + 1
                }
                if bodyBoxes >= 256 { break }
            }
        }
        return boxes
    }

    // MARK: Personnes

    func personNearRay(origin: SIMD3<Float>, dir: SIMD3<Float>,
                       maxDist: Float)
        -> (index: Int, distance: Float, point: SIMD3<Float>,
            head: Bool)? {
        var best: (Int, Float, SIMD3<Float>, Bool)? = nil
        for (i, person) in people.enumerated() where person.alive {
            for (offset, radius, head) in
                [(Float(1.58), Float(0.24), true),
                 (Float(1.05), Float(0.38), false),
                 (Float(0.45), Float(0.34), false)] {
                let center = person.pos + SIMD3(0, offset, 0)
                let to = center - origin
                let along = simd_dot(to, dir)
                guard along > 0, along < maxDist else { continue }
                let closest = origin + dir * along
                if simd_length(center - closest) < radius,
                   best == nil || along < best!.1 {
                    best = (i, along, closest, head)
                }
            }
        }
        // Jamais à travers un mur : le voxel le plus proche gagne.
        if let b = best,
           let wall = world.raycast(origin: origin, direction: dir,
                                    maxDistance: maxDist),
           wall.distance < b.1 - 0.05 {
            return nil
        }
        return best
    }

    func spawnBloodBurst(at point: SIMD3<Float>, dir: SIMD3<Float>,
                         count: Int) {
        let reds: [SIMD4<Float>] = [
            SIMD4(0.62, 0.04, 0.04, 1), SIMD4(0.82, 0.08, 0.06, 1),
            SIMD4(0.45, 0.02, 0.03, 1)]
        for _ in 0..<count {
            let life = Float.random(in: 0.45...1.0)
            particles.append(Particle(
                pos: point,
                vel: dir * Float.random(in: 0.6...2.4)
                    + SIMD3(Float.random(in: -1.2...1.2),
                            Float.random(in: 0.4...2.2),
                            Float.random(in: -1.2...1.2)),
                life: life, maxLife: life,
                size: Float.random(in: 0.035...0.075),
                color: reds.randomElement() ?? reds[0],
                gravity: 11, drag: 0.4))
        }
        trimParticles()
    }

    func damagePerson(at index: Int, amount: Float,
                      point: SIMD3<Float>, dir: SIMD3<Float>,
                      silent: Bool) {
        guard people.indices.contains(index), people[index].alive
        else { return }
        people[index].health -= amount
        people[index].panicTimer = 6
        // Blessure ouverte : saignement continu proportionnel.
        people[index].bleedRate = min(
            2.4, people[index].bleedRate + amount / 42)
        people[index].bleedTimer = 18
        spawnBloodBurst(at: point, dir: dir,
                        count: amount > 60 ? 26 : 16)
        sound.play("hurt", volume: 0.75)
        if isCampaign {
            if people[index].role == .police
                || people[index].role == .delorme {
                raiseAlert(minimum: 3, reason: "Police attaquée")
            } else if !silent {
                raiseAlert(minimum: 2, reason: "Coups de feu")
            } else if people.contains(where: {
                $0.alive && $0.role == .police
                    && simd_length($0.pos - playerPos) < 18
            }) {
                raiseAlert(minimum: 2, reason: "Témoin policier")
            }
        } else if isMission && !silent {
            triggerAlarm(reason: "Coups de feu !")
        }
        if people[index].health <= 0 {
            people[index].health = 0
            people[index].deadTimer = 0
            // Mort : le corps explose en morceaux voxel.
            explodePersonBody(at: index, dir: dir)
            toast("\(people[index].name) explose en morceaux voxel")
            if isCampaign {
                raiseAlert(minimum: people[index].role == .police ? 4 : 3,
                           reason: "Homme à terre")
            }
        }
    }

    func firePistol(kind: ToolKind, dir: SIMD3<Float>) {
        if reloadTimer > 0 { return }
        var mag = magazine[kind] ?? kind.magazineSize
        if mag <= 0 {
            if bulletAmmo == 0 {
                toast("Plus de cartouches — boutique du PC")
                sound.play("empty", volume: 0.7)
                actionCooldown = 0.4
                return
            }
            reloadTimer = kind.reloadTime
            sound.play("reload", volume: 0.8)
            toast("Rechargement…")
            actionCooldown = kind.reloadTime
            return
        }
        mag -= 1
        magazine[kind] = mag
        actionCooldown = kind.shotCooldown
        swingTimer = 0
        recoilTimer = 0.28
        sound.play(kind == .revolver ? "gunshot-heavy" : "gunshot",
                   volume: 0.95)
        shake = min(0.5, shake + (kind == .revolver ? 0.16 : 0.07))
        impactHaptic.impactOccurred(intensity: 0.7)
        // Dispersion propre à chaque pistolet.
        let spread: Float = kind == .autoPistol ? 0.035
            : kind == .revolver ? 0.006 : 0.014
        var shotDir = dir + SIMD3(
            Float.random(in: -spread...spread),
            Float.random(in: -spread...spread),
            Float.random(in: -spread...spread))
        shotDir = simd_normalize(shotDir)
        let range: Float = 90
        let wall = world.raycast(origin: eyePos, direction: shotDir,
                                 maxDistance: range)
        let vehicle = world.raycastVehicles(
            origin: eyePos, direction: shotDir, maxDistance: range)
        let person = personNearRay(origin: eyePos, dir: shotDir,
                                   maxDist: range)
        // Flash de bouche + traceur voxel.
        let muzzle = eyePos + shotDir * 0.7
        for _ in 0..<7 {
            particles.append(Particle(
                pos: muzzle,
                vel: shotDir * Float.random(in: 2...5),
                life: 0.12, maxLife: 0.12,
                size: Float.random(in: 0.08...0.16),
                color: SIMD4(1, 0.62, 0.15, 0.95), gravity: -1))
        }
        explosionFlash = (pos: muzzle, timer: 0.07)
        let hitDist = min(person?.distance ?? range,
                          min(wall?.distance ?? range,
                              vehicle?.distance ?? range))
        var tracer = muzzle
        let steps = max(1, Int(hitDist / 1.6))
        for _ in 0..<steps {
            tracer += shotDir * 1.6
            particles.append(Particle(
                pos: tracer, vel: shotDir * 6,
                life: 0.10, maxLife: 0.10, size: 0.035,
                color: SIMD4(1, 0.80, 0.30, 0.9), gravity: 0))
        }
        if let person = person,
           person.distance <= (wall?.distance ?? range),
           person.distance <= (vehicle?.distance ?? range) {
            let falloff = clampf(1 - person.distance / 140, 0.45, 1)
            damagePerson(
                at: person.index,
                amount: kind.shotDamage * falloff
                    * (person.head ? 2.2 : 1),
                point: person.point, dir: shotDir, silent: false)
            showHitmarker()
        } else if let vehicle = vehicle,
                  vehicle.distance <= (wall?.distance ?? range) {
            _ = world.damageVehicleSphere(
                index: vehicle.index, center: vehicle.point,
                radius: kind == .revolver ? 0.30 : 0.18,
                ignite: false)
            spawnImpactBurst(at: vehicle.point, normal: shotDir * -1,
                             material: vehicle.material, count: 10,
                             speed: 1)
            showHitmarker()
        } else if let wall = wall {
            // Impact voxel : petit éclat, verre et bois cèdent.
            if Mat.hardness(wall.material) <= 2 {
                let center = SIMD3<Float>(
                    Float(wall.voxel.0) + 0.5,
                    Float(wall.voxel.1) + 0.5,
                    Float(wall.voxel.2) + 0.5)
                let result = world.destroySphere(
                    centerVoxel: center, radius: 1.1,
                    maxHardness: 2, power: 1.2, igniteRim: false)
                particles.append(contentsOf: result.particles)
                addRubbleChunks(result.chunks)
        addVoxelBodies(result.bodies)
                scheduleCollapse()
            }
            spawnImpactBurst(at: wall.point, normal: wall.normal,
                             material: wall.material, count: 9,
                             speed: 0.9)
        }
        if isCampaign {
            raiseAlert(minimum: 2, reason: "Coups de feu")
        } else if isMission {
            triggerAlarm(reason: "Coups de feu !")
        }
        if mag == 0 && bulletAmmo != 0 {
            reloadTimer = kind.reloadTime
            sound.play("reload", volume: 0.7)
        }
        refreshHotbarSelection()
        trimParticles()
    }

    func updateReload(dt: Float) {
        guard reloadTimer > 0 else { return }
        reloadTimer -= dt
        if reloadTimer <= 0 {
            let kind = currentKind
            if kind.isPistol {
                let need = kind.magazineSize - (magazine[kind] ?? 0)
                let take = bulletAmmo < 0 ? need
                    : min(need, bulletAmmo)
                magazine[kind] = (magazine[kind] ?? 0) + take
                if bulletAmmo > 0 { bulletAmmo -= take }
                refreshHotbarSelection()
            }
        }
    }

    // MARK: Population

    func makePerson(name: String, role: PersonRole,
                    x: Float, z: Float,
                    shirt: SIMD4<Float>, pants: SIMD4<Float>,
                    health: Float = 100) -> PersonState {
        let ground = world.groundHeightAt(
            x: x, z: z, fromY: World.groundMeters + 6)
            ?? World.groundMeters
        return PersonState(
            name: name, role: role,
            pos: SIMD3(x, ground, z),
            yaw: Float.random(in: 0...6.28),
            health: health,
            speed: role == .police ? 2.2 : 1.35,
            phase: Float.random(in: 0...6.28),
            wanderTarget: SIMD3(x, ground, z),
            shirt: shirt, pants: pants)
    }

    func spawnPeopleForMode() {
        people.removeAll()
        if devBlankMapActive && !isCustom { return }
        let civilianShirts: [SIMD4<Float>] = [
            SIMD4(0.75, 0.30, 0.22, 1), SIMD4(0.25, 0.45, 0.75, 1),
            SIMD4(0.30, 0.62, 0.35, 1), SIMD4(0.85, 0.70, 0.25, 1),
            SIMD4(0.55, 0.35, 0.65, 1), SIMD4(0.90, 0.88, 0.85, 1)]
        let pants = SIMD4<Float>(0.18, 0.20, 0.28, 1)
        func civilians(_ spots: [(Float, Float)]) {
            for (i, spot) in spots.enumerated() {
                people.append(makePerson(
                    name: "Civil \(i + 1)", role: .civilian,
                    x: spot.0, z: spot.1,
                    shirt: civilianShirts[i % civilianShirts.count],
                    pants: pants))
            }
        }
        switch mode {
        case .contract(let id):
            switch id {
            case "c03":
                people.append(makePerson(
                    name: "Viktor Krol", role: .krol, x: 82, z: 52,
                    shirt: SIMD4(0.10, 0.10, 0.14, 1),
                    pants: SIMD4(0.08, 0.08, 0.10, 1), health: 160))
                civilians([(70, 66), (92, 66), (80, 40)])
            case "c05":
                for i in 0..<4 {
                    people.append(makePerson(
                        name: "Policier \(i + 1)", role: .police,
                        x: 34 + Float(i * 9), z: 78,
                        shirt: SIMD4(0.12, 0.25, 0.65, 1),
                        pants: SIMD4(0.08, 0.10, 0.25, 1),
                        health: 130))
                }
                people.append(makePerson(
                    name: "Milo « Le Carrossier »", role: .milo,
                    x: 44, z: 44, shirt: SIMD4(0.95, 0.45, 0.10, 1),
                    pants: pants))
            case "c02", "c04":
                civilians([(58, 72), (82, 72)])
                people.append(makePerson(
                    name: "Garde du dépôt", role: .police,
                    x: 69, z: 70, shirt: SIMD4(0.12, 0.25, 0.65, 1),
                    pants: SIMD4(0.08, 0.10, 0.25, 1), health: 120))
            default:
                civilians([(66, 70), (84, 66)])
            }
        case .hub, .openWorld:
            // Monde unifié : même population, Milo au QG actif.
            let pc = world.campaignMarkers["pc"]
                ?? SIMD3(944, World.groundMeters, 751)
            people.append(makePerson(
                name: "Milo « Le Carrossier »", role: .milo,
                x: pc.x + 2, z: pc.z + 3,
                shirt: SIMD4(0.95, 0.45, 0.10, 1), pants: pants))
            people.append(makePerson(
                name: "Nora Haddad", role: .nora, x: 152, z: 1268,
                shirt: SIMD4(0.10, 0.55, 0.55, 1), pants: pants))
            people.append(makePerson(
                name: "Viktor Krol", role: .krol, x: 950, z: 758,
                shirt: SIMD4(0.10, 0.10, 0.14, 1),
                pants: SIMD4(0.08, 0.08, 0.10, 1), health: 160))
            people.append(makePerson(
                name: "Élise Varenne", role: .varenne, x: 842, z: 1304,
                shirt: SIMD4(0.65, 0.08, 0.18, 1),
                pants: SIMD4(0.10, 0.10, 0.12, 1), health: 160))
            people.append(makePerson(
                name: "Commissaire Marc Delorme", role: .delorme,
                x: 1621, z: 604, shirt: SIMD4(0.08, 0.16, 0.45, 1),
                pants: SIMD4(0.06, 0.08, 0.20, 1), health: 200))
            people.append(makePerson(
                name: "Vendeur du concessionnaire", role: .civilian,
                x: 1489, z: 1026, shirt: SIMD4(0.95, 0.45, 0.10, 1),
                pants: pants))
            people.append(makePerson(
                name: "Armurier", role: .civilian,
                x: 939, z: 1371, shirt: SIMD4(0.16, 0.16, 0.18, 1),
                pants: pants))
            civilians([(934, 770), (960, 788), (158, 1258), (180, 1264),
                       (822, 1274), (840, 1286), (1584, 620), (1600, 608),
                       (1489, 1026), (199, 614), (1288, 1340), (67, 110),
                       (1619, 572), (500, 1374), (1756, 1032),
                       (1740, 836)])
        case .story, .sandbox, .customMission, .customSandbox:
            civilians([(70, 66), (92, 66), (80, 40), (30, 52)])
        case .transition:
            civilians([(60, 66), (100, 66)])
        }
        markScriptedPolice()
    }

    func markScriptedPolice() {
        for i in people.indices
        where people[i].role == .police
            || people[i].role == .delorme {
            people[i].policeScripted = true
            people[i].policeID = policeNextID
            people[i].policeHome = people[i].pos
            people[i].policeState = .patrol
            policeNextID += 1
        }
    }

    func explodePersonBody(at index: Int, dir: SIMD3<Float>) {
        guard people.indices.contains(index) else { return }
        people[index].explodedBody = true
        people[index].deadTimer = 0
        let base = people[index].pos
        spawnBloodBurst(at: base + SIMD3(0, 1.0, 0), dir: dir,
                        count: 52)
        // Membres et morceaux voxel aux couleurs du corps :
        // tête, torse, bras, jambes partent en débris séparés.
        let partMats: [UInt8] = [Mat.red, Mat.fabric, Mat.wood,
                                 Mat.red, Mat.black, Mat.white,
                                 Mat.red, Mat.fabric]
        for k in 0..<18 {
            let angle = Float(k) / 18 * 6.283
            addRubbleChunks([RubbleChunk(
                pos: base + SIMD3(cos(angle) * 0.25,
                                  0.35 + Float(k % 5) * 0.32,
                                  sin(angle) * 0.25),
                vel: dir * Float.random(in: 0.6...2.2)
                    + SIMD3(cos(angle) * Float.random(in: 1.2...3.2),
                            Float.random(in: 2.2...4.6),
                            sin(angle) * Float.random(in: 1.2...3.2)),
                material: partMats[k % partMats.count],
                size: Float.random(in: 0.16...0.34), voxelCount: 2,
                yaw: angle, pitch: Float.random(in: 0...3),
                spinYaw: Float.random(in: -5...5),
                spinPitch: Float.random(in: -5...5))])
        }
        for _ in 0..<5 {
            bloodTrail.append(BloodTrailMark(
                pos: base + SIMD3(Float.random(in: -0.7...0.7), 0.04,
                                  Float.random(in: -0.7...0.7)),
                yaw: Float.random(in: 0...6.28),
                size: Float.random(in: 0.45...0.85), life: 60))
        }
    }

    func updatePeople(dt: Float) {
        updateReload(dt: dt)
        // Traces de sang : fondu lent, plafond borné.
        for i in bloodTrail.indices { bloodTrail[i].life -= dt }
        bloodTrail.removeAll { $0.life <= 0 }
        if bloodTrail.count > 220 {
            bloodTrail.removeFirst(bloodTrail.count - 220)
        }
        // Passants dynamiques monde unifié : près des commerces
        // et des routes autour du joueur, plafond total 28,
        // retrait loin (>130 m). Nommés/vendeurs jamais retirés.
        if isUnifiedWorld {
            people.removeAll {
                $0.name == "Passant"
                    && simd_length(SIMD3($0.pos.x - playerPos.x, 0,
                                         $0.pos.z - playerPos.z))
                        > 130
            }
            civilianSpawnTimer -= dt
            if civilianSpawnTimer <= 0 && people.count < 28 {
                civilianSpawnTimer = 2.5
                let anchors = world.campaignMarkers
                    .filter {
                        $0.key.hasPrefix("shop-")
                            || $0.key == "dealer"
                            || $0.key == "armurier"
                    }
                    .map(\.value)
                    .filter {
                        let d = simd_length($0 - playerPos)
                        return d > 18 && d < 85
                    }
                var spot: SIMD3<Float>? = nil
                if let anchor = anchors.randomElement() {
                    spot = anchor + SIMD3(
                        Float.random(in: -7...7), 0,
                        Float.random(in: -7...7))
                } else if let road = world.roadRects
                    .filter({ $0.intersects(MapRect(
                        minX: playerPos.x - 85,
                        maxX: playerPos.x + 85,
                        minZ: playerPos.z - 85,
                        maxZ: playerPos.z + 85)) })
                    .randomElement() {
                    spot = SIMD3(
                        Float.random(in: road.minX...road.maxX),
                        World.groundMeters,
                        Float.random(in: road.minZ...road.maxZ))
                }
                if let spot {
                    let feet = SIMD3(spot.x, World.groundMeters,
                                     spot.z)
                    let dist = simd_length(SIMD3(
                        feet.x - playerPos.x, 0,
                        feet.z - playerPos.z))
                    let groundMat = world.materialAt(
                        feet - SIMD3(0, 0.05, 0))
                    if dist > 16 && dist < 95
                        && groundMat != Mat.water
                        && !world.isSolidAt(feet + SIMD3(0, 0.4, 0))
                        && !world.isSolidAt(feet + SIMD3(0, 1.5, 0))
                        && world.protectedKind(x: feet.x,
                                               z: feet.z) == nil {
                        let shirts: [SIMD4<Float>] = [
                            SIMD4(0.75, 0.30, 0.22, 1),
                            SIMD4(0.25, 0.45, 0.75, 1),
                            SIMD4(0.30, 0.62, 0.35, 1),
                            SIMD4(0.85, 0.70, 0.25, 1),
                            SIMD4(0.90, 0.88, 0.85, 1)]
                        people.append(makePerson(
                            name: "Passant", role: .civilian,
                            x: feet.x, z: feet.z,
                            shirt: shirts.randomElement()
                                ?? shirts[0],
                            pants: SIMD4(0.18, 0.20, 0.28, 1)))
                    }
                }
            }
        }
        // Police à pied : renforts bornés par étoile, sur routes.
        peopleSpawnTimer -= dt
        if isCampaign && !devBlankMapActive
            && alertLevel >= 2 && peopleSpawnTimer <= 0
            && !ownerSecurityExempt(at: playerPos) {
            peopleSpawnTimer = 7
            let footPolice = people.filter {
                $0.alive && $0.role == .police && !$0.policeScripted
            }.count
            if footPolice < policeFootCap(level: alertLevel)
                && people.count < 24,
               let pos = policeRoadSpawn(minDist: 30, maxDist: 45,
                                         vehicle: false) {
                var officer = makePerson(
                    name: "Policier", role: .police,
                    x: pos.x, z: pos.z,
                    shirt: SIMD4(0.12, 0.25, 0.65, 1),
                    pants: SIMD4(0.08, 0.10, 0.25, 1),
                    health: 130)
                officer.policeID = policeNextID
                officer.policeSearchSlot = footPolice
                officer.policeState = .pursuit
                policeNextID += 1
                people.append(officer)
            }
        }
        for i in people.indices {
            if !people[i].alive {
                if people[i].deadTimer >= 0 {
                    people[i].deadTimer += dt
                }
                continue
            }
            people[i].panicTimer = max(0, people[i].panicTimer - dt)
            people[i].shootTimer -= dt
            people[i].avoidTimer = max(0, people[i].avoidTimer - dt)
            // Saignement continu : santé, gouttes, traces au sol.
            if people[i].bleedRate > 0 {
                people[i].bleedTimer -= dt
                people[i].health -= people[i].bleedRate * dt
                people[i].bloodTrailTimer -= dt
                if people[i].bloodTrailTimer <= 0 {
                    people[i].bloodTrailTimer = 0.42
                    bloodTrail.append(BloodTrailMark(
                        pos: people[i].pos + SIMD3(
                            Float.random(in: -0.18...0.18), 0.04,
                            Float.random(in: -0.18...0.18)),
                        yaw: people[i].yaw,
                        size: Float.random(in: 0.26...0.48),
                        life: 45))
                    spawnBloodBurst(
                        at: people[i].pos + SIMD3(0, 0.95, 0),
                        dir: SIMD3(0, -1, 0), count: 3)
                }
                if people[i].bleedTimer <= 0 {
                    people[i].bleedRate = max(
                        0, people[i].bleedRate - dt * 0.25)
                }
                if people[i].health <= 0 {
                    people[i].health = 0
                    explodePersonBody(at: i, dir: SIMD3(0, 0, -1))
                    toast("\(people[i].name) s'effondre, "
                          + "vidé de son sang")
                    continue
                }
            }
            let toPlayer = playerPos - people[i].pos
            let distPlayer = simd_length(
                SIMD3(toPlayer.x, 0, toPlayer.z))
            var target = people[i].wanderTarget
            var speed = people[i].speed
            // Boiterie et affaiblissement selon blessures.
            if people[i].health < 55 {
                speed *= 0.55 + people[i].health / 120
            }
            if people[i].bleedRate > 0 { speed *= 0.85 }
            if people[i].role == .police
                || people[i].role == .delorme {
                people[i].policeStateTimer += dt
                if isCampaign && alertLevel >= 2 {
                    if policeLastContactAge <= 2.5 {
                        people[i].policeState = .pursuit
                    } else if policeSearchTimer > 0 {
                        people[i].policeState = .search
                    } else {
                        people[i].policeState = .abandon
                    }
                    if people[i].health < 35 {
                        // Couverture : recul latéral hors ligne.
                        let away = simd_normalize(
                            SIMD3(-toPlayer.x, 0, -toPlayer.z)
                                + SIMD3(0.001, 0, 0))
                        target = people[i].pos + away * 9
                            + SIMD3(away.z, 0, -away.x) * 5
                        speed = 2.6
                    } else if people[i].policeState == .search {
                        target = policeSearchTarget(
                            slot: people[i].policeSearchSlot + 2,
                            from: people[i].pos)
                        speed = 3.1
                    } else if people[i].policeState == .abandon {
                        target = people[i].policeHome
                            ?? people[i].pos
                        speed = 2.4
                    } else {
                        target = policeLastContactAge < 0.5
                            ? playerPos
                            : (policeLastKnownPos ?? playerPos)
                        speed = 3.4
                    }
                    if policeLastContactAge < 1.5
                        && distPlayer < 26 && distPlayer > 4
                        && people[i].shootTimer <= 0
                        && world.lineOfSight(
                            from: people[i].pos + SIMD3(0, 1.5, 0),
                            to: eyePos) {
                        people[i].shootTimer =
                            Float.random(in: 1.1...1.9)
                        sound.play("gunshot",
                                   volume: clampf(1 - distPlayer / 34,
                                                  0.15, 0.9))
                        if Float.random(in: 0...1)
                            < clampf(0.62 - distPlayer * 0.014,
                                     0.12, 0.55) {
                            damage(9, reason: "Tir de police")
                            spawnBloodBurst(at: eyePos,
                                            dir: toPlayer * -1,
                                            count: 6)
                        }
                    }
                    if people[i].policeState == .pursuit
                        && distPlayer < 3.2
                        && people[i].health >= 35 {
                        target = people[i].pos
                        speed = 0
                    }
                }
            } else if people[i].panicTimer > 0
                        || (alarmTriggered && distPlayer < 16) {
                let away = simd_normalize(
                    SIMD3(-toPlayer.x, 0, -toPlayer.z)
                        + SIMD3(0.001, 0, 0))
                target = people[i].pos + away * 16
                    + SIMD3(away.z, 0, -away.x)
                        * (people[i].phase > 3 ? 6 : -6)
                speed = 3.8
            } else {
                people[i].wanderTimer -= dt
                if people[i].wanderTimer <= 0
                    || simd_length(target - people[i].pos) < 1.2 {
                    people[i].wanderTimer = Float.random(in: 3...8)
                    people[i].wanderTarget = SIMD3(
                        clampf(people[i].pos.x
                               + Float.random(in: -16...16),
                               2, Float(World.width) * 0.1 - 2),
                        people[i].pos.y,
                        clampf(people[i].pos.z
                               + Float.random(in: -16...16),
                               2, Float(World.depth) * 0.1 - 2))
                    target = people[i].wanderTarget
                }
            }
            if people[i].avoidTimer > 0,
               let avoid = people[i].avoidTarget {
                target = avoid
            }
            if (people[i].role == .police
                || people[i].role == .delorme)
                && !people[i].policeScripted
                && (!isCampaign || alertLevel < 2) {
                people[i].policeState = .abandon
                target = people[i].policeHome ?? people[i].pos
                speed = 2.4
            }
            let delta = SIMD3(target.x - people[i].pos.x, 0,
                              target.z - people[i].pos.z)
            let dist = simd_length(delta)
            guard dist > 0.35 && speed > 0 else {
                people[i].vel *= max(0, 1 - dt * 6)
                continue
            }
            let desired = delta / dist
            // Steering d'évitement : sondes pivotées devant,
            // meilleur compromis alignement / passage libre.
            var bestDir = desired
            var bestScore: Float = -10
            for turn in [Float(0), 0.45, -0.45, 0.9, -0.9,
                         1.35, -1.35] {
                let c = cos(turn), sn = sin(turn)
                let cand = SIMD3(desired.x * c - desired.z * sn, 0,
                                 desired.x * sn + desired.z * c)
                let probe = people[i].pos + cand * 1.25
                let ground = world.groundHeightAt(
                    x: probe.x, z: probe.z,
                    fromY: people[i].pos.y + 2.2)
                var blocked = ground == nil
                    || abs((ground ?? people[i].pos.y)
                           - people[i].pos.y) > 1.1
                    || world.isSolidAt(probe + SIMD3(0, 0.9, 0))
                    || world.isSolidAt(probe + SIMD3(0, 1.6, 0))
                    || world.materialAt(probe + SIMD3(0, 0.4, 0))
                        == Mat.water
                // Séparation : autres humains et joueur.
                for j in people.indices
                where j != i && people[j].alive {
                    if simd_length(SIMD3(
                        probe.x - people[j].pos.x, 0,
                        probe.z - people[j].pos.z)) < 0.85 {
                        blocked = true
                    }
                }
                if simd_length(SIMD3(probe.x - playerPos.x, 0,
                                     probe.z - playerPos.z)) < 1.0 {
                    blocked = true
                }
                let score = simd_dot(cand, desired)
                    - (blocked ? 3 : 0) - abs(turn) * 0.12
                if score > bestScore {
                    bestScore = score
                    bestDir = cand
                }
            }
            let targetVel = bestDir * speed
            people[i].vel += (targetVel - people[i].vel)
                * min(1, dt * 5)
            let velFlat = SIMD3(people[i].vel.x, 0, people[i].vel.z)
            let velLen = simd_length(velFlat)
            if velLen > 0.08 {
                let targetYaw = atan2(velFlat.x, -velFlat.z)
                var diff = targetYaw - people[i].yaw
                while diff > Float.pi { diff -= 2 * Float.pi }
                while diff < -Float.pi { diff += 2 * Float.pi }
                people[i].yaw += diff * min(1, dt * 7)
            }
            // Avance avec glissement axial : jamais dans un mur.
            func tryMove(_ next: SIMD3<Float>) -> Bool {
                guard let ground = self.world.groundHeightAt(
                    x: next.x, z: next.z,
                    fromY: self.people[i].pos.y + 2.2),
                      abs(ground - self.people[i].pos.y) < 1.1,
                      !self.world.isSolidAt(next + SIMD3(0, 0.9, 0)),
                      !self.world.isSolidAt(next + SIMD3(0, 1.6, 0)),
                      self.world.materialAt(next + SIMD3(0, 0.4, 0))
                        != Mat.water else { return false }
                self.people[i].pos = SIMD3(next.x, ground, next.z)
                return true
            }
            let step = velFlat * dt
            let before = people[i].pos
            if !tryMove(before + step)
                && !tryMove(before + SIMD3(step.x, 0, 0))
                && !tryMove(before + SIMD3(0, 0, step.z)) {
                people[i].vel *= 0.35
            }
            let movedDist = simd_length(SIMD3(
                people[i].pos.x - before.x, 0,
                people[i].pos.z - before.z))
            people[i].phase += dt * velLen * 3.4
                * (people[i].health < 55 ? 0.75 : 1)
            // Blocage : point de contournement latéral.
            people[i].stuckTimer += dt
            if people[i].stuckTimer > 1.2 {
                let progress = simd_length(SIMD3(
                    people[i].pos.x - people[i].lastPos.x, 0,
                    people[i].pos.z - people[i].lastPos.z))
                if progress < 0.25 && dist > 2
                    && people[i].avoidTimer <= 0 {
                    let side: Float = Bool.random() ? 1 : -1
                    people[i].avoidTarget = people[i].pos
                        + SIMD3(desired.z, 0, -desired.x) * (5 * side)
                        + desired * 2
                    people[i].avoidTimer = 2.6
                }
                people[i].lastPos = people[i].pos
                people[i].stuckTimer = 0
            }
            _ = movedDist
        }
        people.removeAll { person in
            if !person.alive { return person.deadTimer > 14 }
            guard person.role == .police,
                  !person.policeScripted,
                  person.policeState == .abandon else {
                return false
            }
            let dist = simd_length(person.pos - playerPos)
            return dist > 55
                || (person.policeStateTimer > 3
                    && !world.lineOfSight(
                        from: person.pos + SIMD3(0, 1.5, 0),
                        to: playerPos + SIMD3(0, 1.25, 0)))
        }
    }

    func peopleBoxes() -> [BoxInstance] {
        var boxes: [BoxInstance] = []
        boxes.reserveCapacity(people.count * 16)
        for person in people {
            if person.explodedBody { continue }
            let dist = simd_length(person.pos - playerPos)
            if dist > 85 { continue }
            let dead = !person.alive
            let fall = dead ? min(1, max(0, person.deadTimer) * 2.4) : 0
            let swing = dead ? 0 : sin(person.phase) * 0.55
            let limp: Float = person.health < 55 ? 0.55 : 1
            let bob = dead ? 0
                : abs(cos(person.phase)) * 0.05 * limp
                    + (person.health < 55
                       ? sin(person.phase) * 0.025 : 0)
            let yaw = person.yaw
            let fwd = SIMD3<Float>(sin(yaw), 0, -cos(yaw))
            let right = SIMD3<Float>(cos(yaw), 0, sin(yaw))
            func part(_ local: SIMD3<Float>, _ size: SIMD3<Float>,
                      _ color: SIMD4<Float>,
                      pitch: Float = 0) -> BoxInstance {
                // Chute : le corps pivote vers l'arrière au sol.
                let laid = SIMD3(local.x,
                                 local.y * (1 - fall) + 0.16 * fall,
                                 local.z - fall * local.y * 0.85)
                let center = person.pos
                    + right * laid.x + SIMD3(0, laid.y + bob, 0)
                    + fwd * laid.z
                return BoxInstance(
                    center: center, size: size,
                    yaw: yaw, pitch: pitch - fall * 1.35,
                    color: color, emissive: 0)
            }
            let skin = person.skin
            // Jambes + mollets animés opposés, torse, bras, tête.
            boxes.append(part(SIMD3(-0.13, 0.62, swing * 0.16),
                              SIMD3(0.17, 0.62, 0.20), person.pants,
                              pitch: swing * 0.5))
            boxes.append(part(SIMD3(0.13, 0.62, -swing * 0.16),
                              SIMD3(0.17, 0.62, 0.20), person.pants,
                              pitch: -swing * 0.5))
            boxes.append(part(SIMD3(-0.13, 0.20, swing * 0.30),
                              SIMD3(0.15, 0.42, 0.17), person.pants,
                              pitch: -swing * 0.35))
            boxes.append(part(SIMD3(0.13, 0.20, -swing * 0.30),
                              SIMD3(0.15, 0.42, 0.17), person.pants,
                              pitch: swing * 0.35))
            boxes.append(part(SIMD3(-0.13, 0.035, swing * 0.38 + 0.05),
                              SIMD3(0.16, 0.07, 0.30),
                              SIMD4(0.08, 0.08, 0.09, 1)))
            boxes.append(part(SIMD3(0.13, 0.035, -swing * 0.38 + 0.05),
                              SIMD3(0.16, 0.07, 0.30),
                              SIMD4(0.08, 0.08, 0.09, 1)))
            boxes.append(part(SIMD3(0, 1.12, 0),
                              SIMD3(0.52, 0.66, 0.28), person.shirt))
            boxes.append(part(SIMD3(0, 0.82, 0),
                              SIMD3(0.46, 0.10, 0.26),
                              SIMD4(0.10, 0.10, 0.11, 1)))
            let armSwing = person.role == .police && alertLevel >= 2
                ? 0 : swing
            boxes.append(part(SIMD3(-0.36, 1.12, -armSwing * 0.14),
                              SIMD3(0.15, 0.60, 0.17), person.shirt,
                              pitch: -armSwing * 0.45))
            boxes.append(part(SIMD3(0.36, 1.12, armSwing * 0.14),
                              SIMD3(0.15, 0.60, 0.17), person.shirt,
                              pitch: armSwing * 0.45))
            boxes.append(part(SIMD3(-0.36, 0.78, -armSwing * 0.26),
                              SIMD3(0.13, 0.16, 0.14), skin))
            boxes.append(part(SIMD3(0.36, 0.78, armSwing * 0.26),
                              SIMD3(0.13, 0.16, 0.14), skin))
            boxes.append(part(SIMD3(0, 1.62, 0),
                              SIMD3(0.34, 0.36, 0.32), skin))
            boxes.append(part(SIMD3(0, 1.82, -0.02),
                              SIMD3(0.37, 0.10, 0.35), person.hair))
            boxes.append(part(SIMD3(-0.09, 1.64, 0.165),
                              SIMD3(0.05, 0.05, 0.02),
                              SIMD4(0.05, 0.05, 0.06, 1)))
            boxes.append(part(SIMD3(0.09, 1.64, 0.165),
                              SIMD3(0.05, 0.05, 0.02),
                              SIMD4(0.05, 0.05, 0.06, 1)))
            if person.role == .police || person.role == .delorme {
                boxes.append(part(SIMD3(0, 1.90, 0.04),
                                  SIMD3(0.40, 0.09, 0.40),
                                  SIMD4(0.08, 0.16, 0.45, 1)))
                boxes.append(part(SIMD3(0, 1.20, 0.155),
                                  SIMD3(0.30, 0.34, 0.03),
                                  SIMD4(0.95, 0.80, 0.20, 1)))
                if alertLevel >= 2 && !dead {
                    // Pistolet policier pointé devant.
                    boxes.append(part(SIMD3(0.36, 1.32, 0.34),
                                      SIMD3(0.07, 0.10, 0.34),
                                      SIMD4(0.08, 0.08, 0.09, 1)))
                }
            }
            if dead {
                // Flaque de sang voxel plate sous le corps.
                boxes.append(BoxInstance(
                    center: person.pos + SIMD3(0, 0.035, 0),
                    size: SIMD3(1.15, 0.05, 1.55),
                    yaw: yaw, pitch: 0,
                    color: SIMD4(0.55, 0.04, 0.04, 0.92),
                    emissive: 0))
            }
        }
        return boxes
    }
}


extension GameViewController: UIDocumentPickerDelegate {
    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first,
              let data = try? Data(contentsOf: url) else {
            devLayoutImportPending = false
            toast("Fichier illisible")
            return
        }
        if devLayoutImportPending {
            devLayoutImportPending = false
            guard let doc = DevLayoutDocument.decoded(data) else {
                toast("Import agencement refusé : format invalide")
                return
            }
            devLayoutDocument = doc
            devLayoutView.setDocument(doc)
            view.bringSubviewToFront(devLayoutView)
            devLayoutView.open(centeredAt: playerPos)
            sound.play("success", volume: 0.8)
            toast("Agencement réimporté : \(doc.pieces.count) pièce(s)")
            return
        }
        do {
            let count = try UserStorage.importExportData(data)
            UserStorage.clearDevBlankMap()
            refreshDevLayoutButtons()
            campaign.reload()
            sound.play("success", volume: 0.8)
            toast("Sauvegarde importée : \(count) fichiers")
            startCampaign(mode: .hub,
                          title: loadingTitleFor(.hub),
                          objective: "Sauvegarde importée")
        } catch {
            toast("Import refusé : fichier invalide, "
                  + "rien n'a été touché")
        }
    }
}
