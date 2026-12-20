import UIKit
import MetalKit
import simd

// MARK: - Définitions

enum Screen {
    case menu, missions, help, playing, paused, ended
}

enum GameMode {
    case story(mission: Int)   // 1...3
    case sandbox
}

enum ToolKind: Int {
    case sledge, torch, charge, rocket
    case matConcrete, matWood, matBrick, matGlass

    var name: String {
        switch self {
        case .sledge: return "Masse"
        case .torch: return "Chalumeau"
        case .charge: return "Explosif"
        case .rocket: return "Lance-roquettes"
        case .matConcrete: return "Béton"
        case .matWood: return "Bois"
        case .matBrick: return "Brique"
        case .matGlass: return "Verre"
        }
    }


    /// Libellé court sous l'icône de la barre d'outils.
    var shortName: String {
        switch self {
        case .sledge: return "Masse"
        case .torch: return "Chalumeau"
        case .charge: return "Explosif"
        case .rocket: return "Roquette"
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
        case .charge: return "Poser"
        case .rocket: return "Tirer"
        case .matConcrete, .matWood, .matBrick, .matGlass: return "Construire"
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

    // Joueur
    private var playerPos = SIMD3<Float>(22.2, 0.5, 29.9)   // pieds, mètres
    private var playerVel = SIMD3<Float>(0, 0, 0)
    private var yaw: Float = 0
    private var pitch: Float = 0
    private var onGround = false
    private var health: Float = 100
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

    // Outils
    private var slots: [ToolKind] = [.sledge, .torch]
    private var selectedSlot = 0
    private var chargeAmmo = 0
    private var rocketAmmo = 0
    private var actionHeld = false
    private var actionCooldown: Float = 0
    private var swingTimer: Float = 0
    private var torchSoundTimer: Float = 0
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

    // Progression persistante
    private var unlockedMission: Int {
        get { max(1, UserDefaults.standard.integer(forKey: "vm.unlockedMission")) }
        set { UserDefaults.standard.set(newValue, forKey: "vm.unlockedMission") }
    }

    private let missions: [MissionDef] = [
        MissionDef(title: "Mission 1 — Le domaine",
                   subtitle: "Vole 3 objets dans le domaine. 3 caméras. L'alarme te laisse 90 s.",
                   requiredLoot: 3, timeLimit: 90, cameraCount: 3, variant: 0,
                   daylight: 1.0, rewardText: "Débloque : explosifs à poser"),
        MissionDef(title: "Mission 2 — Le coffre",
                   subtitle: "Vole 4 objets, dont le lingot. Coffre scellé, aile est ouverte. 6 caméras. 80 s.",
                   requiredLoot: 4, timeLimit: 80, cameraCount: 6, variant: 1,
                   daylight: 0.55, rewardText: "Débloque : lance-roquettes"),
        MissionDef(title: "Mission 3 — Nuit de gala",
                   subtitle: "Vole 5 objets de nuit, domaine et voisins. 10 caméras. 75 s chrono.",
                   requiredLoot: 5, timeLimit: 75, cameraCount: 10, variant: 2,
                   daylight: 0.15, rewardText: "La villa n'aura plus de secret pour toi")
    ]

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
        renderScale = isPad ? 0.7 : 1.15

        world.buildVilla(variant: 0)
        renderer = Renderer(mtkView: mtkView, world: world)

        buildHUD()
        buildMenu()
        buildMissionSelect()
        buildHelp()
        buildPause()
        buildEnd()
        showScreen(.menu)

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
        CGPoint(x: view.safeAreaInsets.left + 18 + joystickSize / 2,
                y: view.bounds.height - view.safeAreaInsets.bottom - 18 - joystickSize / 2)
    }

    @objc private func frameTick(_ link: CADisplayLink) {
        if lastFrameTime == 0 { lastFrameTime = link.timestamp }
        var dt = Float(link.timestamp - lastFrameTime)
        lastFrameTime = link.timestamp
        dt = min(max(dt, 0.001), 0.05)
        frameTimeEMA = frameTimeEMA * 0.95 + dt * 0.05
        adaptResolution()
        update(dt: dt)
        mtkView.setNeedsDisplay()
    }

    private func adaptResolution() {
        framesSinceScaleCheck += 1
        guard framesSinceScaleCheck >= 90 else { return }
        framesSinceScaleCheck = 0
        let minScale: CGFloat = isPad ? 0.5 : 0.75
        let maxScale: CGFloat = isPad ? 1.1 : 1.6
        if frameTimeEMA > 1.0 / 28.0 && renderScale > minScale {
            renderScale = max(minScale, renderScale - 0.15)
            view.setNeedsLayout()
        } else if frameTimeEMA < 1.0 / 55.0 && renderScale < maxScale {
            renderScale = min(maxScale, renderScale + 0.1)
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
                            scale: CGFloat? = nil) -> PlanButton {
        let b = PlanButton(type: .custom)
        b.isPrimary = primary
        b.setTitle(planText(title), for: .normal)
        b.titleLabel?.font = .monospacedSystemFont(ofSize: size * (scale ?? uiScale), weight: .bold)
        b.titleLabel?.numberOfLines = 0
        b.titleLabel?.textAlignment = align
        b.contentHorizontalAlignment = align == .left ? .left : .center
        b.contentEdgeInsets = UIEdgeInsets(top: 8, left: marker ? 30 : 12,
                                           bottom: 8, right: 14)
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44 * (scale ?? uiScale)).isActive = true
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
        stack.addArrangedSubview(makeLabel("Dossier 01 — Villa de luxe", size: 12,
                                           weight: .bold, color: PlanPalette.orange))
        stack.addArrangedSubview(makeLabel("VoxelMouche", size: 40, weight: .black,
                                           color: PlanPalette.paper))
        stack.addArrangedSubview(makeRule(color: PlanPalette.orange, height: 3))
        stack.addArrangedSubview(makeLabel(
            "Casse la villa, vole tout, fuis avant la police.\nChaque voxel peut brûler, s'effondrer… ou te servir.",
            size: 13, weight: .medium,
            color: PlanPalette.paper.withAlphaComponent(0.88)))
        let story = makeButton("01 / Histoire", size: 19, primary: true, align: .left)
        story.addTarget(self, action: #selector(menuStory), for: .touchUpInside)
        stack.addArrangedSubview(story)
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 9
        row.distribution = .fillEqually
        let sandbox = makeButton("02 / Sandbox", size: 16, align: .left)
        sandbox.addTarget(self, action: #selector(menuSandbox), for: .touchUpInside)
        let help = makeButton("03 / Aide", size: 16, align: .left)
        help.addTarget(self, action: #selector(menuHelp), for: .touchUpInside)
        row.addArrangedSubview(sandbox)
        row.addArrangedSubview(help)
        stack.addArrangedSubview(row)
        stack.addArrangedSubview(makeRule())
        stack.addArrangedSubview(makeLabel(
            "Réf. VM-0.1.0  |  3 missions  |  Destruction totale",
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
            "Bouton orange : casser, couper, poser, tirer. En sandbox, un matériau sélectionné = construire. Saut à côté."))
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
        right.addArrangedSubview(makeHelpItem("08", "Sandbox",
            "Tout est débloqué : construire, détruire, 3 sauvegardes via le menu pause."))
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
        commands.addArrangedSubview(resume)
        commands.addArrangedSubview(restart)
        commands.addArrangedSubview(menu)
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
        let reset = makeButton("Réinitialiser la villa", size: 13, align: .left)
        reset.addTarget(self, action: #selector(resetVillaTapped), for: .touchUpInside)
        pauseSandboxStack.addArrangedSubview(reset)
        columns.addArrangedSubview(pauseSandboxStack)
        stack.addArrangedSubview(columns)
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
        let retry = makeButton("Rejouer", size: 16, align: .left)
        retry.addTarget(self, action: #selector(restartTapped), for: .touchUpInside)
        let menu = makeButton("Menu principal", size: 16, align: .left)
        menu.addTarget(self, action: #selector(backToMenu), for: .touchUpInside)
        stack.addArrangedSubview(nextMissionButton)
        stack.addArrangedSubview(retry)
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
            toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 84 * hudScale),
            toastLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 520 * hudScale),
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
            hotbarStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hotbarStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
            hotbarStack.heightAnchor.constraint(equalToConstant: 54 * hudScale)
        ])
    }

    /// Outil verrouillé en histoire tant que la mission qui le débloque
    /// n'est pas terminée. En sandbox, tout est ouvert.
    private func isLocked(_ kind: ToolKind) -> Bool {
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
            b.widthAnchor.constraint(equalToConstant: 50 * hudScale).isActive = true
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
            let nameLabel = makeLabel(kind.shortName, size: 8, weight: .bold,
                                      color: PlanPalette.paper, scale: hudScale)
            nameLabel.numberOfLines = 1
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
                iconView.topAnchor.constraint(equalTo: b.topAnchor, constant: 3 * hudScale),
                iconView.widthAnchor.constraint(equalToConstant: 24 * hudScale),
                iconView.heightAnchor.constraint(equalToConstant: 24 * hudScale),
                nameLabel.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                nameLabel.bottomAnchor.constraint(equalTo: b.bottomAnchor, constant: -3 * hudScale),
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
                let ammo: Int? = (isStory && kind == .charge) ? chargeAmmo
                               : (isStory && kind == .rocket) ? rocketAmmo : nil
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
        if selectedSlot < slots.count {
            let kind = slots[selectedSlot]
            actionButton.setTitle(planText(kind.actionLabel), for: .normal)
            actionButton.accessibilityLabel = kind.actionLabel
        }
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

            switch kind {
            case .sledge:
                // Manche diagonal + tête rectangulaire à bande orange.
                line([(14, 52), (38, 27)], fg, width: 5)
                strokeRect(27, 8, 27, 16, fg)
                fillRect(37.5, 8, 6, 16, accent)
                line([(27, 8), (27, 24)], steel)
                line([(54, 8), (54, 24)], steel)
            case .torch:
                // Bouteille, col, lance, flamme triangulaire orange.
                strokeRect(10, 20, 16, 32, fg)
                fillRect(15, 12, 6, 8, steel)
                line([(10, 32), (26, 32)], steel, width: 2.4)
                line([(24, 16), (42, 28)], fg, width: 4)
                fillPoly([(42, 21), (57, 31), (42, 39)], accent)
                fillPoly([(45, 26), (52, 31), (45, 35)], fg)
            case .charge:
                // Trois pains sanglés + minuteur orange.
                strokeRect(13, 19, 10, 33, fg)
                strokeRect(25, 15, 10, 37, fg)
                strokeRect(37, 19, 10, 33, fg)
                line([(11, 35), (49, 35)], accent, width: 4.5)
                fillRect(24, 4, 12, 8, accent)
            case .rocket:
                // Tube diagonal en contour, ogive orange, ailettes.
                line([(10, 43), (38, 15), (48, 25), (20, 53), (10, 43)], fg, width: 3.6)
                fillPoly([(38, 15), (53, 7), (48, 25)], accent)
                line([(17, 36), (27, 46)], steel, width: 2.6)
                line([(26, 27), (36, 37)], steel, width: 2.6)
                line([(12, 52), (5, 55)], fg, width: 3)
                line([(19, 45), (12, 57)], fg, width: 3)
            case .matConcrete, .matWood, .matBrick, .matGlass:
                // Cube en fil de fer de plan : face avant hachurée,
                // face arrière décalée, arêtes de liaison.
                strokeRect(22, 7, 30, 30, steel, width: 2.2)
                line([(12, 17), (22, 7)], steel, width: 2.2)
                line([(42, 17), (52, 7)], steel, width: 2.2)
                line([(42, 47), (52, 37)], steel, width: 2.2)
                fillRect(12, 17, 30, 30,
                         selected ? PlanPalette.paper.withAlphaComponent(0.18)
                                  : PlanPalette.ink.withAlphaComponent(0.45))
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

    private func showScreen(_ s: Screen) {
        screen = s
        menuView.isHidden = s != .menu
        missionView.isHidden = s != .missions
        helpView.isHidden = s != .help
        pauseView.isHidden = s != .paused
        endView.isHidden = s != .ended
        let hudVisible = (s == .playing || s == .paused)
        hudElements.forEach { $0.isHidden = !hudVisible }
        if hudVisible {
            // Étiquettes conditionnelles : ne pas les rallumer à vide
            // (chrono hors alarme, détection hors repérage).
            timerLabel.isHidden = !(alarmTriggered && isStory)
            objectiveLabel.isHidden = !isStory
            moneyLabel.isHidden = !(isStory && money > 0)
            healthViews.forEach { $0.isHidden = health >= 100 }
            let showDetection = isStory && !alarmTriggered && detection > 0.02
            detectionBar.isHidden = !showDetection
            detectionFill.isHidden = !showDetection
        }
        if s == .missions { refreshMissionButtons() }
        if s == .paused {
            pauseSandboxStack.isHidden = isStory
        }
    }

    private func toast(_ text: String) {
        toastLabel.layer.removeAllAnimations()
        toastLabel.text = planText("  ▸ \(text)  ")
        toastLabel.alpha = 1
        UIView.animate(withDuration: 0.5, delay: 1.6, options: [.curveEaseOut]) {
            self.toastLabel.alpha = 0
        }
    }

    // MARK: - Actions menus

    @objc private func menuStory() {
        sound.start(); sound.play("click", volume: 0.7)
        showScreen(.missions)
    }

    @objc private func menuSandbox() {
        sound.start(); sound.play("click", volume: 0.7)
        startGame(mode: .sandbox)
    }

    @objc private func menuHelp() {
        sound.start(); sound.play("click", volume: 0.7)
        showScreen(.help)
    }

    @objc private func backToMenu() {
        sound.play("click", volume: 0.7)
        sound.stopMusic()
        world.buildVilla(variant: 0)
        daylight = 1
        particles.removeAll(); charges.removeAll(); rockets.removeAll(); rubbleChunks.removeAll(); pendingDeposits.removeAll()
        showScreen(.menu)
    }

    @objc private func missionTapped(_ sender: UIButton) {
        sound.start(); sound.play("click", volume: 0.7)
        startGame(mode: .story(mission: sender.tag))
    }

    @objc private func pauseTapped() {
        guard screen == .playing else { return }
        actionHeld = false
        sound.play("click", volume: 0.6)
        showScreen(.paused)
    }

    @objc private func resumeTapped() {
        sound.play("click", volume: 0.6)
        showScreen(.playing)
    }

    @objc private func restartTapped() {
        sound.play("click", volume: 0.6)
        startGame(mode: mode)
    }

    @objc private func nextMissionTapped() {
        if case .story(let m) = mode, m < missions.count {
            startGame(mode: .story(mission: m + 1))
        } else {
            showScreen(.missions)
        }
    }

    @objc private func resetVillaTapped() {
        world.buildVilla(variant: 0)
        charges.removeAll(); rockets.removeAll(); particles.removeAll(); rubbleChunks.removeAll(); pendingDeposits.removeAll()
        playerPos = world.spawn
        playerVel = SIMD3(0, 0, 0)
        yaw = 0; pitch = 0
        sound.play("click", volume: 0.7)
        toast("Villa réinitialisée")
        showScreen(.playing)
    }

    private func slotFileURL(_ slot: Int) -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("voxelmouche-sandbox-\(slot).bin")
    }

    @objc private func saveSlotTapped(_ sender: UIButton) {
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
        guard let data = try? Data(contentsOf: slotFileURL(sender.tag)) else {
            toast("Emplacement \(sender.tag) vide")
            return
        }
        if world.decodeSave(data) {
            charges.removeAll(); rockets.removeAll(); particles.removeAll(); rubbleChunks.removeAll(); pendingDeposits.removeAll()
            sound.play("success", volume: 0.6)
            toast("Emplacement \(sender.tag) chargé")
            showScreen(.playing)
        } else {
            toast("Sauvegarde illisible")
        }
    }

    @objc private func slotTapped(_ sender: UIButton) {
        guard sender.tag < slots.count else { return }
        let kind = slots[sender.tag]
        if isLocked(kind) {
            sound.play("click", volume: 0.35)
            lightHaptic.impactOccurred(intensity: 0.5)
            toast(kind == .charge
                  ? "Verrouillé — finir la mission 1"
                  : "Verrouillé — finir la mission 2")
            refreshHotbarSelection()
            return
        }
        if sender.tag != selectedSlot {
            selectedSlot = sender.tag
            equipTimer = 0.22
            selectionHaptic.selectionChanged()
            sound.play("click", volume: 0.5)
        }
        refreshHotbarSelection()
    }

    @objc private func actionDown() {
        actionHeld = true
        impactHaptic.prepare()
        tryAction()
    }

    @objc private func actionUp() {
        actionHeld = false
    }

    @objc private func jumpDown() {
        guard screen == .playing else { return }
        if inWater {
            playerVel.y = 3.6
        } else if onGround {
            playerVel.y = 7.6
            onGround = false
            lightHaptic.impactOccurred(intensity: 0.45)
        }
    }

    @objc private func jumpUp() {
        // État pressé porté par l'inversion PlanButton, rien à restaurer.
    }

    // MARK: - Démarrage de partie

    private func startGame(mode newMode: GameMode) {
        mode = newMode
        sound.start()
        sound.startMusic()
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
        actionCooldown = 0
        equipTimer = 0.22
        recoilTimer = 0
        hitmarkerTimer = 0
        torchAccumulator = 0

        switch newMode {
        case .story(let m):
            let def = missions[m - 1]
            mission = def
            daylight = def.daylight
            world.buildVilla(variant: def.variant)
            // Ne garder que les caméras de la mission
            for i in world.cameras.indices where i >= def.cameraCount {
                world.cameras[i].alive = false
            }
            timeLeft = def.timeLimit
            // Tous les outils visibles ; charge/roquette portent un
            // cadenas tant que leur mission de déblocage n'est pas faite.
            slots = [.sledge, .torch, .charge, .rocket]
            chargeAmmo = 8
            rocketAmmo = 6
        case .sandbox:
            mission = nil
            daylight = 1
            world.buildVilla(variant: 0)
            for i in world.cameras.indices { world.cameras[i].alive = false }
            timeLeft = 0
            slots = [.sledge, .torch, .charge, .rocket,
                     .matConcrete, .matWood, .matBrick, .matGlass]
            chargeAmmo = -1   // illimité
            rocketAmmo = -1
        }

        playerPos = world.spawn
        playerVel = SIMD3(0, 0, 0)
        yaw = 0
        pitch = 0
        selectedSlot = 0
        rebuildHotbar()
        updateObjectiveLabel()
        moneyLabel.text = ""
        moneyLabel.isHidden = true
        timerLabel.text = ""
        timerLabel.isHidden = true
        showScreen(.playing)

        if let def = mission {
            toast("Voler \(def.requiredLoot) objets, puis fuir")
        }
    }

    private func updateObjectiveLabel() {
        // Une ligne courte, jamais tronquée ni recouverte : en
        // sandbox rien en haut d'écran, en mission le compte de
        // butin et l'état (préparation / alarme) en quelques mots.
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
        guard screen == .playing else { return }
        for touch in touches {
            let p = touch.location(in: view)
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
        guard screen == .playing else { return }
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
                yaw += dx * lookSensitivity
                pitch = clampf(pitch - dy * lookSensitivity, -1.45, 1.45)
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
    private var currentKind: ToolKind {
        slots[min(selectedSlot, slots.count - 1)]
    }

    private func update(dt: Float) {
        switch screen {
        case .menu, .missions, .help:
            menuOrbit += dt * 0.07
            elapsed += dt
            updateParticles(dt: dt)
            updateRubble(dt: dt)
        case .paused, .ended:
            break
        case .playing:
            elapsed += dt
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
            updatePlayer(dt: dt)
            if actionHeld {
                if currentKind == .torch {
                    torchTick(dt: dt)
                } else if actionCooldown <= 0 {
                    tryAction()
                }
            }
            updateCharges(dt: dt)
            updateRockets(dt: dt)
            updateFireAndCollapse(dt: dt)
            updateCameras(dt: dt)
            updateLootAndEscape(dt: dt)
            updateParticles(dt: dt)
            updateRubble(dt: dt)
            refreshHUD()
            refreshCrosshair(dt: dt)
        }
    }

    private func refreshHUD() {
        healthFillWidth.constant = healthBarWidth * CGFloat(clampf(health, 0, 100)) / 100
        healthFill.backgroundColor = health > 35
            ? PlanPalette.paper : PlanPalette.alert
        healthViews.forEach { $0.isHidden = health >= 100 }
        let showDetection = isStory && !alarmTriggered && detection > 0.02
        detectionBar.isHidden = !showDetection
        detectionFill.isHidden = !showDetection
        if showDetection {
            detectionFillWidth.constant = detectionBarWidth * CGFloat(clampf(detection, 0, 1))
            let critical = detection > 0.65
            detectionFill.backgroundColor = critical ? PlanPalette.alert : PlanPalette.orange
            detectionBar.layer.borderColor = (critical ? PlanPalette.alert
                                                       : PlanPalette.faint).cgColor
        }
        if alarmTriggered && isStory {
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
    }

    /// Viseur de plan : blanc au repos, orange si l'action est
    /// possible (casser, couper, poser, construire), rouge fonctionnel
    /// si trop dur ou sans munitions.
    private func refreshCrosshair(dt: Float) {
        hitmarkerLabel.alpha = hitmarkerTimer > 0
            ? CGFloat(clampf(hitmarkerTimer / 0.16, 0, 1)) : 0
        crosshairTimer -= dt
        guard crosshairTimer <= 0 else { return }
        crosshairTimer = 0.08
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        var color = PlanPalette.paper.withAlphaComponent(0.80)
        switch currentKind {
        case .sledge, .torch, .charge:
            let range: Float = currentKind == .torch ? 4.2 : 3.6
            if currentKind == .charge && chargeAmmo == 0 {
                color = PlanPalette.alert
            } else if let hit = world.raycast(origin: eyePos, direction: dir,
                                              maxDistance: range) {
                let limit = currentKind == .sledge ? 4 : 2
                color = (currentKind == .charge
                         || Mat.hardness(hit.material) <= limit)
                    ? accent : PlanPalette.alert
            }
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
            playerVel.y -= 7 * dt
            playerVel.y *= max(0, 1 - 2.2 * dt)
            playerVel.y = max(playerVel.y, -2.2)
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

        playerPos.x = clampf(playerPos.x, 0.4, Float(World.width) * World.voxelSize - 0.4)
        playerPos.z = clampf(playerPos.z, 0.4, Float(World.depth) * World.voxelSize - 0.4)
        if playerPos.y < 0.5 { playerPos.y = 0.5; playerVel.y = 0; onGround = true }

        let hSpeed = sqrt(playerVel.x * playerVel.x + playerVel.z * playerVel.z)
        if onGround && hSpeed > 0.5 {
            bobPhase += dt * hSpeed * 1.7
        }

        if world.materialAt(playerPos + SIMD3(0, 0.4, 0)) == Mat.fire ||
           world.materialAt(eyePos) == Mat.fire {
            damage(14 * dt, reason: "Tu as brûlé")
        } else if health > 0 && health < 100 {
            health = min(100, health + 1.6 * dt)
        }
    }

    private func damage(_ amount: Float, reason: String) {
        guard screen == .playing, health > 0 else { return }
        health -= amount
        if health <= 0 {
            health = 0
            if isStory {
                defeat(reason: reason + ". La villa a gagné cette fois.")
            } else {
                toast("Aïe ! Tu réapparais dans la rue.")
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

    private func tryAction() {
        guard screen == .playing, actionCooldown <= 0 else { return }
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        switch currentKind {
        case .sledge:
            actionCooldown = 0.34
            swingTimer = 0.25
            // Caméra à portée de masse ?
            if let camIndex = cameraNearRay(origin: eyePos, dir: dir, maxDist: 3.6) {
                destroyCamera(at: camIndex)
                sound.play("break", volume: 0.9)
                showHitmarker()
                impactHaptic.impactOccurred(intensity: 0.9)
                return
            }
            if let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 3.6) {
                let center = SIMD3<Float>(Float(hit.voxel.0) + 0.5,
                                          Float(hit.voxel.1) + 0.5,
                                          Float(hit.voxel.2) + 0.5)
                let result = world.destroySphere(centerVoxel: center, radius: 3.1,
                                                 maxHardness: 4, power: 2.4, igniteRim: false)
                particles.append(contentsOf: result.particles)
                addRubbleChunks(result.chunks)
                if result.destroyed > 0 {
                    sound.play("break", volume: min(1, 0.4 + Float(result.destroyed) / 220))
                    shake = min(0.35, shake + 0.10)
                    showHitmarker()
                    impactHaptic.impactOccurred(intensity: 0.85)
                    scheduleCollapse()
                } else {
                    sound.play("place", volume: 0.5)   // clang sur métal/or
                    lightHaptic.impactOccurred(intensity: 0.6)
                    toast("Trop dur pour la masse !")
                }
            } else {
                sound.play("step", volume: 0.35)
            }

        case .torch:
            break   // géré en continu dans torchTick

        case .charge:
            guard chargeAmmo != 0 else { toast("Plus d'explosifs !"); actionCooldown = 0.4; return }
            if let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 3.6) {
                actionCooldown = 0.65
                swingTimer = 0.25
                let pos = hit.point + hit.normal * 0.20
                charges.append(ChargeState(pos: pos, timer: 2.6, beepTimer: 0))
                if chargeAmmo > 0 { chargeAmmo -= 1; refreshHotbarSelection() }
                sound.play("place", volume: 0.8)
                sound.play("beep", volume: 0.6)
                lightHaptic.impactOccurred(intensity: 0.55)
                toast("Explosif posé — cours !")
            } else {
                actionCooldown = 0.25
                toast("Vise un mur ou le sol pour poser l'explosif")
            }

        case .rocket:
            guard rocketAmmo != 0 else { toast("Plus de roquettes !"); actionCooldown = 0.4; return }
            actionCooldown = 0.95
            swingTimer = 0.25
            recoilTimer = 0.28
            let muzzle = eyePos + dir * 0.85
            rockets.append(RocketState(pos: muzzle, vel: dir * 30, life: 4))
            if rocketAmmo > 0 { rocketAmmo -= 1; refreshHotbarSelection() }
            // Flash de bouche + fumée de départ, sobres.
            for _ in 0..<10 {
                particles.append(Particle(
                    pos: muzzle,
                    vel: dir * Float.random(in: 1.5...3.5)
                        + SIMD3(Float.random(in: -0.5...0.5),
                                Float.random(in: -0.2...0.6),
                                Float.random(in: -0.5...0.5)),
                    life: Float.random(in: 0.18...0.4), maxLife: 0.4,
                    size: Float.random(in: 0.10...0.20),
                    color: SIMD4(1, 0.62, 0.15, 0.9), gravity: -1))
            }
            sound.play("rocket", volume: 0.9)
            shake = min(0.5, shake + 0.16)
            impactHaptic.impactOccurred(intensity: 0.95)

        case .matConcrete, .matWood, .matBrick, .matGlass:
            guard let material = currentKind.material else { return }
            if let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 5.5) {
                actionCooldown = 0.14
                swingTimer = 0.18
                let adjacent = (hit.voxel.0 + Int(hit.normal.x),
                                hit.voxel.1 + Int(hit.normal.y),
                                hit.voxel.2 + Int(hit.normal.z))
                let placed = world.placeBrush(centerVoxel: adjacent, material: material,
                                              radius: 1.35, avoidingPlayer: playerPos)
                if placed > 0 {
                    sound.play("place", volume: 0.55)
                    showHitmarker()
                    lightHaptic.impactOccurred(intensity: 0.4)
                    // Petit nuage de pose aux couleurs du matériau.
                    var poofColor = Mat.color(material)
                    poofColor.w = 0.45
                    for _ in 0..<6 {
                        particles.append(Particle(
                            pos: hit.point + hit.normal * 0.18,
                            vel: hit.normal * Float.random(in: 0.3...0.8)
                                + SIMD3(Float.random(in: -0.4...0.4),
                                        Float.random(in: 0.2...0.7),
                                        Float.random(in: -0.4...0.4)),
                            life: 0.4, maxLife: 0.4, size: 0.09,
                            color: poofColor, gravity: 2))
                    }
                    scheduleCollapse()
                }
            }
        }
        trimParticles()
    }

    private func torchTick(dt: Float) {
        swingTimer = 0.12
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        torchSoundTimer -= dt
        if torchSoundTimer <= 0 {
            torchSoundTimer = 0.24
            sound.play("torch", volume: 0.55)
        }
        guard let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 4.2) else {
            torchAccumulator = 0
            return
        }
        // Flamme + étincelles au point de contact, chaque frame mais
        // petites et plafonnées par trimParticles.
        for _ in 0..<2 {
            particles.append(Particle(
                pos: hit.point + SIMD3(Float.random(in: -0.06...0.06),
                                       Float.random(in: -0.06...0.06),
                                       Float.random(in: -0.06...0.06)),
                vel: hit.normal * Float.random(in: 0.4...1.0)
                    + SIMD3(Float.random(in: -0.5...0.5),
                            Float.random(in: 0.6...1.6),
                            Float.random(in: -0.5...0.5)),
                life: Float.random(in: 0.2...0.45), maxLife: 0.45, size: 0.055,
                color: SIMD4(1, 0.72, 0.2, 0.95), gravity: 6))
        }
        particles.append(Particle(
            pos: hit.point,
            vel: hit.normal * 0.35 + SIMD3(0, 0.7, 0),
            life: 0.3, maxLife: 0.3, size: 0.16,
            color: SIMD4(1, 0.5, 0.1, 0.85), gravity: -3))
        // Destruction à cadence fixe (20 Hz) plutôt qu'à chaque frame :
        // même sensation, coût CPU borné sur A13/A15.
        torchAccumulator += dt
        guard torchAccumulator >= 0.05 else {
            trimParticles()
            return
        }
        torchAccumulator = 0
        let center = SIMD3<Float>(Float(hit.voxel.0) + 0.5,
                                  Float(hit.voxel.1) + 0.5,
                                  Float(hit.voxel.2) + 0.5)
        let result = world.destroySphere(centerVoxel: center, radius: 1.7,
                                         maxHardness: 2, power: 0.7, igniteRim: true)
        particles.append(contentsOf: result.particles)
        addRubbleChunks(result.chunks)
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
        if isStory { toast("Caméra détruite") }
    }

    private func explode(at pos: SIMD3<Float>, radiusVoxels: Float, power: Float) {
        let result = world.destroySphere(centerVoxel: pos * 10, radius: radiusVoxels,
                                         maxHardness: 5, power: power, igniteRim: true)
        particles.append(contentsOf: result.particles)
        addRubbleChunks(result.chunks)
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
                color: SIMD4(0.25, 0.25, 0.27, 0.55), gravity: -1.2))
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
        for i in world.cameras.indices where world.cameras[i].alive {
            if simd_length(world.cameras[i].pos - pos) < blastMeters + 0.6 {
                destroyCamera(at: i)
            }
        }
        scheduleCollapse()
        trimParticles()
        if isStory && !alarmTriggered {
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
                if Mat.isSolid(world.materialAt(rockets[i].pos)) {
                    exploded = true
                    break
                }
            }
            // Traînée : flamme courte + fumée qui s'élargit.
            let backDir = simd_normalize(rockets[i].vel) * -1
            particles.append(Particle(
                pos: rockets[i].pos + backDir * 0.42,
                vel: backDir * Float.random(in: 1...2.2)
                    + SIMD3(Float.random(in: -0.4...0.4),
                            Float.random(in: -0.1...0.5),
                            Float.random(in: -0.4...0.4)),
                life: 0.22, maxLife: 0.22, size: 0.17,
                color: SIMD4(1, 0.6, 0.15, 0.9), gravity: -1))
            particles.append(Particle(
                pos: rockets[i].pos + backDir * 0.55,
                vel: SIMD3(Float.random(in: -0.5...0.5), Float.random(in: 0.2...1),
                           Float.random(in: -0.5...0.5)),
                life: 0.7, maxLife: 0.7, size: 0.26,
                color: SIMD4(0.8, 0.8, 0.82, 0.42), gravity: -1))
            if exploded || rockets[i].life <= 0 {
                let pos = rockets[i].pos
                rockets.remove(at: i)
                explode(at: pos, radiusVoxels: 15, power: 6)
            } else {
                i += 1
            }
        }
        trimParticles()
    }

    private func updateFireAndCollapse(dt: Float) {
        let fire = world.updateFire(dt: dt)
        for pos in fire.flamePositions where Float.random(in: 0...1) < 0.55 {
            particles.append(Particle(
                pos: pos + SIMD3(Float.random(in: -0.05...0.05), 0.06,
                                 Float.random(in: -0.05...0.05)),
                vel: SIMD3(Float.random(in: -0.25...0.25), Float.random(in: 0.9...1.9),
                           Float.random(in: -0.25...0.25)),
                life: Float.random(in: 0.4...0.8), maxLife: 0.8, size: 0.15,
                color: Bool.random() ? SIMD4(1, 0.5, 0.1, 0.9) : SIMD4(1, 0.75, 0.25, 0.9),
                gravity: -3.5))
        }
        if fire.burnedOut > 0 { scheduleCollapse() }
        if world.burningCount > 30 && Float.random(in: 0...1) < dt * 2 {
            sound.play("torch", volume: 0.30)
        }

        if collapseTimer >= 0 {
            collapseTimer -= dt
            if collapseTimer < 0 {
                let result = world.collapse()
                if result.removed > 0 {
                    particles.append(contentsOf: result.particles)
                    addRubbleChunks(result.chunks)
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

    private func trimParticles() {
        if particles.count > 4500 {
            particles.removeFirst(particles.count - 4500)
        }
    }

    private func updateParticles(dt: Float) {
        var i = 0
        while i < particles.count {
            particles[i].life -= dt
            if particles[i].life <= 0 {
                particles.remove(at: i)
                continue
            }
            particles[i].vel.y -= particles[i].gravity * dt
            particles[i].pos += particles[i].vel * dt
            if particles[i].vel.y < 0 && Mat.isSolid(world.materialAt(particles[i].pos)) {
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
            let outOfWorld = chunk.pos.y < 0.45
                || chunk.pos.x < 0.2 || chunk.pos.x > 23.8
                || chunk.pos.z < 0.2 || chunk.pos.z > 17.8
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
        guard isStory, !alarmTriggered else {
            detection = max(0, detection - dt * 0.6)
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
            triggerAlarm(reason: "Une caméra t'a repéré !")
        }
    }

    private func triggerAlarm(reason: String) {
        guard isStory, !alarmTriggered else { return }
        alarmTriggered = true
        detection = 0
        sound.play("alarm", volume: 1)
        toast("Alarme — \(reason)")
        updateObjectiveLabel()
    }

    private func updateLootAndEscape(dt: Float) {
        let center = playerPos + SIMD3(0, 0.8, 0)
        for i in world.loot.indices where !world.loot[i].taken {
            if simd_length(world.loot[i].pos - center) < 1.3 {
                world.loot[i].taken = true
                lootTaken += 1
                money += world.loot[i].value
                sound.play("pickup", volume: 0.9)
                toast("\(world.loot[i].name) : +\(world.loot[i].value) €")
                if isStory {
                    moneyLabel.text = planText("  \(money) €  ")
                    moneyLabel.isHidden = false
                    if !alarmTriggered {
                        triggerAlarm(reason: "Le vol a été détecté !")
                    }
                    updateObjectiveLabel()
                }
            }
        }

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
        let dx = playerPos.x - world.escapeCenter.x
        let dz = playerPos.z - world.escapeCenter.z
        if dx * dx + dz * dz < 2.3 * 2.3 {
            if alarmTriggered && lootTaken >= def.requiredLoot {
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
        guard case .story(let m) = mode, let def = mission else { return }
        let timeBonus = Int(max(0, timeLeft)) * 10
        let total = money + timeBonus
        var unlockLine = ""
        if m == unlockedMission && m < missions.count {
            unlockedMission = m + 1
            unlockLine = "\n[Débloqué] \(def.rewardText)\n[Débloqué] \(missions[m].title)"
        }
        let bestKey = "vm.bestMoney\(m)"
        if total > UserDefaults.standard.integer(forKey: bestKey) {
            UserDefaults.standard.set(total, forKey: bestKey)
        }
        sound.play("success", volume: 1)
        endTitleLabel.text = planText("Casse réussi")
        endTitleLabel.textColor = PlanPalette.orange
        endBodyLabel.text = planText("""
        Butin .......... \(lootTaken) objets — \(money) €
        Bonus temps .... +\(timeBonus) €
        Total .......... \(total) €\(unlockLine)
        """)
        nextMissionButton.isHidden = m >= missions.count
        actionHeld = false
        showScreen(.ended)
    }

    private func defeat(reason: String) {
        guard isStory else { return }
        sound.play("fail", volume: 1)
        endTitleLabel.text = planText("Échec du casse")
        endTitleLabel.textColor = PlanPalette.alert
        let required = mission?.requiredLoot ?? 0
        endBodyLabel.text = planText("""
        \(reason)
        Butin récupéré . \(lootTaken)/\(required) objets — \(money) €
        Note : préparer trous et explosifs avant le premier vol.
        """)
        nextMissionButton.isHidden = true
        actionHeld = false
        showScreen(.ended)
    }

    // MARK: - Rendu (MTKViewDelegate)

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let renderer = renderer else { return }

        let cameraPos: SIMD3<Float>
        let camYaw: Float
        let camPitch: Float
        switch screen {
        case .menu, .missions, .help:
            let center = SIMD3<Float>(24, 2.4, 17)
            let radius: Float = 34
            cameraPos = SIMD3(center.x + sin(menuOrbit) * radius,
                              14,
                              center.z + cos(menuOrbit) * radius)
            let fwd = simd_normalize(center - cameraPos)
            camYaw = atan2(fwd.x, -fwd.z)
            camPitch = asin(clampf(fwd.y, -1, 1))
        case .playing, .paused, .ended:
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

        let sunDir = simd_normalize(SIMD3<Float>(-0.45, 0.75, -0.35))
        // Aspect ~4:3 sur iPad contre ~19,5:9 sur iPhone : FOV vertical
        // élargi sur écran moins panoramique pour garder un champ
        // horizontal jouable.
        let aspect = view.bounds.height > 0
            ? Float(view.bounds.width / view.bounds.height) : 2
        let fovY: Float = aspect < 1.6 ? 1.45 : 1.25
        let params = RenderParams(cameraPos: cameraPos, yaw: camYaw, pitch: camPitch,
                                  time: elapsed, daylight: daylight,
                                  sunDirection: sunDir, fovY: fovY,
                                  alarmActive: alarmTriggered)

        var boxes: [BoxInstance] = []
        var cones: [ConeMesh] = []

        // Butin scintillant
        for (i, item) in world.loot.enumerated() where !item.taken {
            let bobY = sin(elapsed * 2.2 + Float(i) * 1.3) * 0.07
            boxes.append(BoxInstance(
                center: item.pos + SIMD3(0, bobY, 0),
                size: SIMD3(0.44, 0.30, 0.44),
                yaw: elapsed * 1.3 + Float(i),
                pitch: 0,
                color: SIMD4(1, 0.353, 0, 1),
                emissive: 0.55))
        }

        // Caméras + cônes
        for (i, cam) in world.cameras.enumerated() where cam.alive {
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
            if isStory && screen != .menu {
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

        // Charges posées
        for charge in charges {
            let blink: Float = sin(elapsed * (charge.timer < 1 ? 22 : 9)) > 0 ? 1.4 : 0.2
            boxes.append(BoxInstance(center: charge.pos, size: SIMD3(0.30, 0.22, 0.30),
                                     yaw: 0.4, pitch: 0,
                                     color: SIMD4(1, 0.353, 0, 1), emissive: blink))
        }

        // Roquettes en vol
        for rocket in rockets {
            let len = max(0.1, simd_length(rocket.vel))
            boxes.append(BoxInstance(
                center: rocket.pos, size: SIMD3(0.16, 0.16, 0.72),
                yaw: atan2(rocket.vel.x, -rocket.vel.z),
                pitch: asin(clampf(rocket.vel.y / len, -1, 1)),
                color: SIMD4(0.541, 0.573, 0.600, 1), emissive: 0.25))
        }

        // Zone de fuite
        if isStory && screen != .menu {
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
        if screen == .playing || screen == .paused {
            viewmodel = makeViewmodel(eye: cameraPos, aspect: aspect, fovY: fovY)
        }

        var fireLights = world.fireLightPositions(limit: 7)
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
    /// Uniformité : tous les outils vivent dans la même enveloppe
    /// locale (x ±0,17, y ±0,22, z -0,18…0,50), même palette
    /// acier/encre/blanc/orange, même ancrage écran (NDC) iPhone et iPad,
    /// échelle compensée par le FOV pour une taille écran cohérente.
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

        let swingPhase: Float = swingTimer > 0
            ? sin((0.25 - swingTimer) / 0.25 * Float.pi) : 0
        let equipPhase: Float = equipTimer > 0 ? equipTimer / 0.22 : 0
        let recoilPhase: Float = recoilTimer > 0
            ? sin(recoilTimer / 0.28 * Float.pi) : 0
        let bobX = sin(bobPhase) * 0.012
        let bobY = abs(cos(bobPhase)) * 0.014

        // Ancrage écran constant : même position NDC sur iPhone
        // panoramique et iPad 4:3, au lieu d'offsets monde fixes qui
        // déplaçaient l'outil selon l'écran. Distance 0,70 m : la pièce
        // la plus arrière (z -0,18, échelle comprise, recul maximal)
        // reste à plus de 0,35 m de l'œil, loin du near plane 0,05 m ;
        // le viewmodel est dessiné en profondeur toujours-visible,
        // donc aucun clipping cassé contre un mur proche.
        let distance: Float = 0.70
        let tanY = tan(clampf(fovY, 0.1, 2.8) * 0.5)
        let tanX = tanY * max(aspect, 0.5)
        // Taille écran cohérente malgré le FOV iPad plus large,
        // compensation plafonnée pour ne pas gonfler l'outil, puis
        // réduction commune 0,70 : l'outil reste lisible sans envahir
        // le bas-droite de l'écran.
        let scale = clampf(tanY / tan(Float(1.25) * 0.5), 0.92, 1.18) * 0.70

        // Animation de GROUPE uniquement : orientation de repos commune
        // (pointe légèrement vers le centre et vers le bas), puis
        // swing/recul/équipement/sway appliqués à tout l'outil d'un bloc.
        var groupPitch: Float = -0.10 - equipPhase * 0.55
        var groupYaw: Float = 0.16 + lookSway.x * 1.4
        var groupRoll: Float = bobX * 1.6 + lookSway.x * 0.8
        var lift: Float = 0
        var push: Float = 0
        switch currentKind {
        case .sledge:
            groupPitch += swingPhase * 0.50
            groupRoll += swingPhase * 0.14
            push += swingPhase * 0.07
        case .torch:
            groupPitch += swingPhase * 0.10
            push += swingPhase * 0.03
        case .charge:
            groupPitch += swingPhase * 0.35
            lift += swingPhase * 0.10
        case .rocket:
            groupPitch += recoilPhase * 0.20
            groupRoll += recoilPhase * 0.05
        case .matConcrete, .matWood, .matBrick, .matGlass:
            groupYaw += 0.22
            lift += swingPhase * 0.06
            push += swingPhase * 0.04
        }
        let groupBasis = cameraBasis
            * rotationY(groupYaw)
            * rotationX(groupPitch)
            * rotationZ(groupRoll)

        let base = eye
            + fwd * (distance - recoilPhase * 0.10 + push)
            + right * (0.55 * distance * tanX + bobX - lookSway.x)
            + up * (-0.24 * distance * tanY + bobY + lookSway.y
                    - equipPhase * 0.30 + lift)

        // Pièce locale -> monde, par la transform de groupe unique.
        func part(_ x: Float, _ y: Float, _ z: Float,
                   _ sx: Float, _ sy: Float, _ sz: Float,
                   _ color: SIMD4<Float>, emissive: Float = 0,
                   extraPitch: Float = 0, extraYaw: Float = 0) -> BoxInstance {
            let localCenter = SIMD3<Float>(x, y, -z) * scale
            let center = base + groupBasis * localCenter
            let basis = groupBasis * rotationY(extraYaw) * rotationX(extraPitch)
            return BoxInstance(center: center,
                               size: SIMD3(sx, sy, sz) * scale,
                               basis: basis,
                               color: color, emissive: emissive)
        }

        // Palette « Plan de casse » commune à tous les outils :
        // acier, encre, blanc papier, orange sécurité. Aucune autre
        // teinte (le cube matériau est désaturé vers l'acier, plus bas).
        let steel = SIMD4<Float>(0.541, 0.573, 0.600, 1)
        let darkSteel = SIMD4<Float>(0.165, 0.184, 0.200, 1)
        let ink = SIMD4<Float>(0.043, 0.051, 0.055, 1)
        let paper = SIMD4<Float>(0.957, 0.957, 0.941, 1)
        let grip = ink
        let accent = SIMD4<Float>(1, 0.353, 0, 1)

        switch currentKind {
        case .sledge:
            // Manche en escalier voxel du grip vers la tête, tête
            // massive à deux faces et bande accent centrale.
            return [
                part(0, -0.14, -0.08, 0.07, 0.18, 0.07, grip),
                part(0, -0.08, 0.04, 0.055, 0.055, 0.22, darkSteel),
                part(0, -0.02, 0.20, 0.055, 0.055, 0.22, darkSteel),
                part(0, 0.04, 0.36, 0.055, 0.055, 0.18, darkSteel),
                part(0, 0.08, 0.44, 0.26, 0.15, 0.15, paper),
                part(-0.135, 0.08, 0.44, 0.05, 0.17, 0.17, darkSteel),
                part(0.135, 0.08, 0.44, 0.05, 0.17, 0.17, darkSteel),
                part(0, 0.08, 0.44, 0.07, 0.16, 0.16, accent)
            ]
        case .torch:
            // Bouteille acier à bande orange, col, lance droite, buse ;
            // flamme orange/blanc quand on coupe, veilleuse sinon.
            var parts = [
                part(0.04, -0.14, -0.06, 0.07, 0.18, 0.07, grip),
                part(-0.06, -0.06, 0.02, 0.12, 0.30, 0.12, steel),
                part(-0.06, -0.06, 0.02, 0.13, 0.05, 0.13, accent),
                part(-0.06, 0.12, 0.02, 0.06, 0.07, 0.06, darkSteel),
                part(-0.02, 0.10, 0.16, 0.05, 0.05, 0.24, darkSteel),
                part(0, 0.10, 0.34, 0.045, 0.045, 0.20, steel),
                part(0, 0.10, 0.46, 0.07, 0.07, 0.08, darkSteel)
            ]
            if actionHeld {
                let flicker = 0.9 + 0.25 * sin(elapsed * 47)
                parts.append(part(0, 0.10, 0.60, 0.10, 0.10, 0.26 * flicker,
                                  SIMD4(1, 0.353, 0, 0.80), emissive: 1.8))
                parts.append(part(0, 0.10, 0.55, 0.06, 0.06, 0.18 * flicker,
                                  SIMD4(0.957, 0.957, 0.941, 0.90), emissive: 2.2))
            } else {
                parts.append(part(0, 0.10, 0.52, 0.035, 0.035, 0.06,
                                  SIMD4(1, 0.353, 0, 0.9), emissive: 1.4))
            }
            return parts
        case .charge:
            // Pain d'explosif sanglé, écran minuteur clignotant, antenne.
            let blink: Float = sin(elapsed * 6) > 0 ? 1.6 : 0.3
            return [
                part(0, -0.16, 0.02, 0.16, 0.06, 0.16, grip),
                part(0, 0.02, 0.14, 0.26, 0.20, 0.26, ink),
                part(0, 0.02, 0.14, 0.28, 0.05, 0.28, accent),
                part(0, 0.02, 0.14, 0.05, 0.22, 0.28, darkSteel),
                part(0.03, 0.06, 0.285, 0.12, 0.07, 0.03,
                     accent, emissive: blink),
                part(-0.08, 0.20, 0.04, 0.02, 0.16, 0.02, darkSteel),
                part(-0.08, 0.29, 0.04, 0.045, 0.045, 0.045,
                     accent, emissive: blink)
            ]
        case .rocket:
            // Tube épaule dans la même enveloppe que les autres outils :
            // bouche, anneaux, ogive, viseur, deux poignées.
            return [
                part(0, 0.04, 0.16, 0.17, 0.17, 0.68, steel),
                part(0, 0.04, 0.46, 0.21, 0.21, 0.09, darkSteel),
                part(0, 0.04, -0.14, 0.20, 0.20, 0.10, darkSteel),
                part(0, 0.04, 0.10, 0.19, 0.19, 0.06, accent),
                part(0, 0.04, 0.55, 0.11, 0.11, 0.12, accent, emissive: 0.25),
                part(-0.06, 0.16, 0.28, 0.04, 0.09, 0.16, darkSteel),
                part(-0.06, 0.21, 0.35, 0.03, 0.04, 0.03,
                     accent, emissive: 0.9),
                part(0, -0.12, 0.02, 0.06, 0.16, 0.06, grip),
                part(0, -0.11, 0.36, 0.055, 0.14, 0.055, grip)
            ]
        case .matConcrete, .matWood, .matBrick, .matGlass:
            // Cube matériau tenu en main, arêtes soulignées par des
            // liserés solidaires du même groupe.
            let material = currentKind.material ?? Mat.concrete
            // Couleur matière désaturée à 65 % vers l'acier du plan :
            // la teinte reste reconnaissable, la DA tient. Faces
            // papier et liseré orange solidaires du même groupe rigide.
            let raw = Mat.color(material)
            var c = raw
            c.x = raw.x * 0.35 + steel.x * 0.65
            c.y = raw.y * 0.35 + steel.y * 0.65
            c.z = raw.z * 0.35 + steel.z * 0.65
            var parts = [
                part(0, -0.16, 0.06, 0.14, 0.06, 0.14, grip),
                part(0, 0.02, 0.16, 0.27, 0.27, 0.27, c, emissive: 0.05),
                part(0, 0.165, 0.16, 0.28, 0.03, 0.28, paper, emissive: 0.08),
                part(0, 0.02, 0.30, 0.28, 0.28, 0.02, paper, emissive: 0.05),
                part(0, -0.125, 0.16, 0.28, 0.03, 0.28, accent, emissive: 0.05)
            ]
            if currentKind == .matBrick {
                parts.append(part(0, 0.02, 0.16, 0.28, 0.035, 0.28, paper))
            }
            return parts
        }
    }
}
