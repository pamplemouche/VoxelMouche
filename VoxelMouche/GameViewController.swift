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
        case .torch: return "Chalu."
        case .charge: return "Explo."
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
    private var playerPos = SIMD3<Float>(12, 0.5, 16.8)   // pieds, mètres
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
        MissionDef(title: "Mission 1 — Première villa",
                   subtitle: "Vole 3 objets. 2 caméras. L'alarme te laisse 75 s.",
                   requiredLoot: 3, timeLimit: 75, cameraCount: 2, variant: 0,
                   daylight: 1.0, rewardText: "Débloque : explosifs à poser"),
        MissionDef(title: "Mission 2 — Le coffre",
                   subtitle: "Vole 4 objets, dont le lingot. Coffre scellé au métal : explose-le. 60 s.",
                   requiredLoot: 4, timeLimit: 60, cameraCount: 4, variant: 1,
                   daylight: 0.55, rewardText: "Débloque : lance-roquettes"),
        MissionDef(title: "Mission 3 — Nuit de gala",
                   subtitle: "Vole 5 objets de nuit. 5 caméras. 55 s chrono.",
                   requiredLoot: 5, timeLimit: 55, cameraCount: 5, variant: 2,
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
    private var toolNameLabel: UILabel!
    private var crosshairTicks: [UIView] = []
    private var crosshairDot: UIView!
    private var hitmarkerLabel: UILabel!

    /// iPad (ex. iPad 9 / A13) : interface agrandie, rendu plus prudent.
    private var isPad: Bool { traitCollection.userInterfaceIdiom == .pad }
    private var uiScale: CGFloat { isPad ? 1.35 : 1 }
    private var healthBarWidth: CGFloat { 130 * uiScale }
    private var detectionBarWidth: CGFloat { 180 * uiScale }
    private var joystickSize: CGFloat { 110 * uiScale }

    private let accent = UIColor(red: 1.0, green: 0.55, blue: 0.15, alpha: 1)
    private let panelColor = UIColor(red: 0.07, green: 0.09, blue: 0.14, alpha: 0.88)

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    // MARK: Cycle de vie

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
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
        renderScale = isPad ? 0.8 : 1.15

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
        CGPoint(x: view.safeAreaInsets.left + 30 + joystickSize / 2,
                y: view.bounds.height - view.safeAreaInsets.bottom - 50 - joystickSize / 2)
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
        let minScale: CGFloat = isPad ? 0.55 : 0.75
        let maxScale: CGFloat = isPad ? 1.1 : 1.6
        if frameTimeEMA > 1.0 / 28.0 && renderScale > minScale {
            renderScale = max(minScale, renderScale - 0.15)
            view.setNeedsLayout()
        } else if frameTimeEMA < 1.0 / 55.0 && renderScale < maxScale {
            renderScale = min(maxScale, renderScale + 0.1)
            view.setNeedsLayout()
        }
    }

    // MARK: - Construction UI

    private func makeLabel(_ text: String, size: CGFloat, weight: UIFont.Weight = .semibold,
                           color: UIColor = .white, align: NSTextAlignment = .center) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize: size * uiScale, weight: weight)
        l.textColor = color
        l.textAlignment = align
        l.numberOfLines = 0
        l.isUserInteractionEnabled = false
        return l
    }

    private func makeButton(_ title: String, size: CGFloat = 19,
                            bg: UIColor? = nil) -> UIButton {
        let b = UIButton(type: .custom)
        b.setTitle(title, for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.setTitleColor(UIColor(white: 1, alpha: 0.35), for: .disabled)
        b.titleLabel?.font = .systemFont(ofSize: size * uiScale, weight: .bold)
        b.titleLabel?.numberOfLines = 0
        b.titleLabel?.textAlignment = .center
        b.backgroundColor = bg ?? UIColor(red: 0.13, green: 0.17, blue: 0.26, alpha: 0.95)
        b.layer.cornerRadius = 14
        b.layer.borderWidth = 1.5
        b.layer.borderColor = UIColor(white: 1, alpha: 0.18).cgColor
        b.contentEdgeInsets = UIEdgeInsets(top: 10, left: 18, bottom: 10, right: 18)
        return b
    }

    private func makeOverlay() -> UIView {
        let v = UIView()
        v.backgroundColor = UIColor.black.withAlphaComponent(0.38)
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            v.topAnchor.constraint(equalTo: view.topAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        return v
    }

    private func centeredPanel(in overlay: UIView, width: CGFloat) -> UIStackView {
        let panel = UIView()
        panel.backgroundColor = panelColor
        panel.layer.cornerRadius = 22
        panel.layer.borderWidth = 1.5
        panel.layer.borderColor = accent.withAlphaComponent(0.55).cgColor
        panel.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(panel)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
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
            stack.topAnchor.constraint(equalTo: panel.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -18)
        ])
        return stack
    }

    private func buildMenu() {
        menuView = makeOverlay()
        let stack = centeredPanel(in: menuView, width: 460)
        let title = makeLabel("VoxelMouche", size: 46, weight: .black, color: accent)
        let sub = makeLabel("Casse la villa, vole tout, fuis avant la police.\nChaque voxel peut brûler, s'effondrer… ou te servir.",
                            size: 15, weight: .medium, color: UIColor(white: 1, alpha: 0.85))
        let story = makeButton("🕵️  Histoire", size: 22, bg: accent)
        story.addTarget(self, action: #selector(menuStory), for: .touchUpInside)
        let sandbox = makeButton("🧱  Sandbox libre", size: 22)
        sandbox.addTarget(self, action: #selector(menuSandbox), for: .touchUpInside)
        let help = makeButton("❓  Comment jouer", size: 18)
        help.addTarget(self, action: #selector(menuHelp), for: .touchUpInside)
        let foot = makeLabel("V1 0.1.0 — villa de luxe, 3 missions, destruction totale",
                             size: 12, weight: .regular, color: UIColor(white: 1, alpha: 0.55))
        [title, sub, story, sandbox, help, foot].forEach { stack.addArrangedSubview($0) }
    }

    private func buildMissionSelect() {
        missionView = makeOverlay()
        let stack = centeredPanel(in: missionView, width: 560)
        stack.addArrangedSubview(makeLabel("Choisis ton casse", size: 30, weight: .black, color: accent))
        missionButtons = []
        for i in 0..<missions.count {
            let b = makeButton("", size: 16)
            b.tag = i + 1
            b.addTarget(self, action: #selector(missionTapped(_:)), for: .touchUpInside)
            missionButtons.append(b)
            stack.addArrangedSubview(b)
        }
        let back = makeButton("← Retour", size: 16)
        back.addTarget(self, action: #selector(backToMenu), for: .touchUpInside)
        stack.addArrangedSubview(back)
    }

    private func refreshMissionButtons() {
        for (i, b) in missionButtons.enumerated() {
            let m = missions[i]
            let unlocked = (i + 1) <= unlockedMission
            let best = UserDefaults.standard.integer(forKey: "vm.bestMoney\(i + 1)")
            var text = "\(m.title)\n\(m.subtitle)\n\(m.rewardText)"
            if best > 0 { text += "   •   Record : \(best) €" }
            if !unlocked { text = "🔒 \(m.title)\nTermine la mission précédente pour débloquer." }
            b.setTitle(text, for: .normal)
            b.isEnabled = unlocked
            b.alpha = unlocked ? 1 : 0.55
        }
    }

    private func buildHelp() {
        helpView = makeOverlay()
        let stack = centeredPanel(in: helpView, width: 620)
        stack.addArrangedSubview(makeLabel("Comment jouer", size: 28, weight: .black, color: accent))
        let body = makeLabel("""
        🕹️ Joystick à gauche pour marcher (pousse à fond pour courir), glisse à droite pour regarder. Le crosshair au centre vise.
        🔨 Bouton d'action : casser, couper, poser, tirer… En sandbox, si un matériau est sélectionné, il sert à CONSTRUIRE.
        ⬆️ Bouton saut à côté. Barre du bas : tes outils et matériaux (cadenas = à débloquer en histoire). Le crosshair devient orange sur une cible cassable, rouge si c'est trop dur, vert si tu peux construire.
        🕵️ Histoire : prépare ton casse sans limite, mais dès que tu voles un objet, qu'une caméra te repère ou que ça explose, l'alarme démarre le chrono. Vole le nombre d'objets demandé puis rejoins le camion vert.
        📷 Les cônes jaunes sont les caméras : traverse-les vite ou détruis-les. Rouge = tu es en train d'être repéré !
        🔥 Le bois brûle, le feu se propage, et ce qui n'est plus soutenu s'effondre. Les débris retombent et restent en tas de gravats au sol : dégage-les à la masse si un passage est bouché. Le métal et l'or résistent à presque tout.
        🧱 Sandbox : tout est débloqué, construis et détruis librement, sauvegarde dans 3 emplacements (menu pause).
        """, size: 14.5, weight: .medium, align: .left)
        stack.addArrangedSubview(body)
        let back = makeButton("← Retour", size: 16)
        back.addTarget(self, action: #selector(backToMenu), for: .touchUpInside)
        stack.addArrangedSubview(back)
    }

    private func buildPause() {
        pauseView = makeOverlay()
        let stack = centeredPanel(in: pauseView, width: 480)
        stack.addArrangedSubview(makeLabel("Pause", size: 30, weight: .black, color: accent))
        let resume = makeButton("▶️  Reprendre", size: 20, bg: accent)
        resume.addTarget(self, action: #selector(resumeTapped), for: .touchUpInside)
        let restart = makeButton("🔄  Recommencer", size: 18)
        restart.addTarget(self, action: #selector(restartTapped), for: .touchUpInside)
        stack.addArrangedSubview(resume)
        stack.addArrangedSubview(restart)

        pauseSandboxStack = UIStackView()
        pauseSandboxStack.axis = .vertical
        pauseSandboxStack.spacing = 8
        pauseSandboxStack.addArrangedSubview(makeLabel("Sauvegardes sandbox", size: 15, weight: .bold,
                                                       color: UIColor(white: 1, alpha: 0.8)))
        for slot in 1...3 {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 8
            row.distribution = .fillEqually
            let save = makeButton("💾 Sauver \(slot)", size: 15)
            save.tag = slot
            save.addTarget(self, action: #selector(saveSlotTapped(_:)), for: .touchUpInside)
            let load = makeButton("📂 Charger \(slot)", size: 15)
            load.tag = slot
            load.addTarget(self, action: #selector(loadSlotTapped(_:)), for: .touchUpInside)
            row.addArrangedSubview(save)
            row.addArrangedSubview(load)
            pauseSandboxStack.addArrangedSubview(row)
        }
        let reset = makeButton("🏠  Réinitialiser la villa", size: 15)
        reset.addTarget(self, action: #selector(resetVillaTapped), for: .touchUpInside)
        pauseSandboxStack.addArrangedSubview(reset)
        stack.addArrangedSubview(pauseSandboxStack)

        let menu = makeButton("🏠  Menu principal", size: 18)
        menu.addTarget(self, action: #selector(backToMenu), for: .touchUpInside)
        stack.addArrangedSubview(menu)
    }

    private func buildEnd() {
        endView = makeOverlay()
        let stack = centeredPanel(in: endView, width: 500)
        endTitleLabel = makeLabel("", size: 34, weight: .black, color: accent)
        endBodyLabel = makeLabel("", size: 17, weight: .medium)
        stack.addArrangedSubview(endTitleLabel)
        stack.addArrangedSubview(endBodyLabel)
        nextMissionButton = makeButton("Mission suivante →", size: 20, bg: accent)
        nextMissionButton.addTarget(self, action: #selector(nextMissionTapped), for: .touchUpInside)
        let retry = makeButton("🔄  Rejouer", size: 18)
        retry.addTarget(self, action: #selector(restartTapped), for: .touchUpInside)
        let menu = makeButton("🏠  Menu principal", size: 18)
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

        alarmBorder = UIView()
        alarmBorder.backgroundColor = .clear
        alarmBorder.layer.borderWidth = 6
        alarmBorder.layer.borderColor = UIColor.red.withAlphaComponent(0.0).cgColor
        alarmBorder.isUserInteractionEnabled = false
        hud(alarmBorder)
        NSLayoutConstraint.activate([
            alarmBorder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            alarmBorder.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            alarmBorder.topAnchor.constraint(equalTo: view.topAnchor),
            alarmBorder.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        // Crosshair : 4 branches avec jour central + point, ombre portée
        // pour rester lisible sur ciel clair comme sur mur sombre.
        crosshairTicks = []
        let tickOffsets: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (-13, 0, 9, 2.5), (13, 0, 9, 2.5),
            (0, -13, 2.5, 9), (0, 13, 2.5, 9)
        ]
        for (ox, oy, w, h) in tickOffsets {
            let tick = UIView()
            tick.backgroundColor = UIColor(white: 1, alpha: 0.95)
            tick.layer.cornerRadius = 1.25
            tick.layer.shadowColor = UIColor.black.cgColor
            tick.layer.shadowOpacity = 0.65
            tick.layer.shadowRadius = 1.5
            tick.layer.shadowOffset = .zero
            tick.isUserInteractionEnabled = false
            hud(tick)
            NSLayoutConstraint.activate([
                tick.centerXAnchor.constraint(equalTo: view.centerXAnchor,
                                              constant: ox * uiScale),
                tick.centerYAnchor.constraint(equalTo: view.centerYAnchor,
                                              constant: oy * uiScale),
                tick.widthAnchor.constraint(equalToConstant: w * uiScale),
                tick.heightAnchor.constraint(equalToConstant: h * uiScale)
            ])
            crosshairTicks.append(tick)
        }
        crosshairDot = UIView()
        crosshairDot.backgroundColor = UIColor(white: 1, alpha: 0.95)
        crosshairDot.layer.cornerRadius = 1.6 * uiScale
        crosshairDot.layer.shadowColor = UIColor.black.cgColor
        crosshairDot.layer.shadowOpacity = 0.65
        crosshairDot.layer.shadowRadius = 1.5
        crosshairDot.layer.shadowOffset = .zero
        crosshairDot.isUserInteractionEnabled = false
        hud(crosshairDot)
        NSLayoutConstraint.activate([
            crosshairDot.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            crosshairDot.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            crosshairDot.widthAnchor.constraint(equalToConstant: 3.2 * uiScale),
            crosshairDot.heightAnchor.constraint(equalToConstant: 3.2 * uiScale)
        ])
        hitmarkerLabel = makeLabel("✕", size: 20, weight: .black, color: accent)
        hitmarkerLabel.alpha = 0
        hud(hitmarkerLabel)
        NSLayoutConstraint.activate([
            hitmarkerLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hitmarkerLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        objectiveLabel = makeLabel("", size: 16, weight: .bold)
        objectiveLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        objectiveLabel.layer.cornerRadius = 10
        objectiveLabel.layer.masksToBounds = true
        hud(objectiveLabel)
        timerLabel = makeLabel("", size: 30, weight: .black, color: accent)
        hud(timerLabel)
        moneyLabel = makeLabel("", size: 18, weight: .black, color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))
        hud(moneyLabel)
        toastLabel = makeLabel("", size: 18, weight: .bold, color: accent)
        toastLabel.alpha = 0
        hud(toastLabel)
        toolNameLabel = makeLabel("", size: 14, weight: .bold, color: UIColor(white: 1, alpha: 0.9))
        hud(toolNameLabel)
        NSLayoutConstraint.activate([
            objectiveLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            objectiveLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            objectiveLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 560 * uiScale),
            timerLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            timerLabel.topAnchor.constraint(equalTo: objectiveLabel.bottomAnchor, constant: 2),
            moneyLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            moneyLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 110 * uiScale),
            toolNameLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toolNameLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -88 * uiScale)
        ])

        // Santé
        let healthBg = UIView()
        healthBg.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        healthBg.layer.cornerRadius = 6
        healthBg.isUserInteractionEnabled = false
        hud(healthBg)
        healthFill = UIView()
        healthFill.backgroundColor = UIColor(red: 0.3, green: 0.9, blue: 0.4, alpha: 1)
        healthFill.layer.cornerRadius = 6
        healthFill.isUserInteractionEnabled = false
        hud(healthFill)
        healthFillWidth = healthFill.widthAnchor.constraint(equalToConstant: healthBarWidth)
        NSLayoutConstraint.activate([
            healthBg.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 64),
            healthBg.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            healthBg.widthAnchor.constraint(equalToConstant: healthBarWidth),
            healthBg.heightAnchor.constraint(equalToConstant: 12 * uiScale),
            healthFill.leadingAnchor.constraint(equalTo: healthBg.leadingAnchor),
            healthFill.topAnchor.constraint(equalTo: healthBg.topAnchor),
            healthFill.heightAnchor.constraint(equalTo: healthBg.heightAnchor),
            healthFillWidth
        ])

        // Détection caméra
        detectionBar = UIView()
        detectionBar.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        detectionBar.layer.cornerRadius = 6
        detectionBar.isUserInteractionEnabled = false
        hud(detectionBar)
        detectionFill = UIView()
        detectionFill.backgroundColor = .yellow
        detectionFill.layer.cornerRadius = 6
        detectionFill.isUserInteractionEnabled = false
        hud(detectionFill)
        detectionFillWidth = detectionFill.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            detectionBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            detectionBar.topAnchor.constraint(equalTo: timerLabel.bottomAnchor, constant: 4),
            detectionBar.widthAnchor.constraint(equalToConstant: detectionBarWidth),
            detectionBar.heightAnchor.constraint(equalToConstant: 10 * uiScale),
            detectionFill.leadingAnchor.constraint(equalTo: detectionBar.leadingAnchor),
            detectionFill.topAnchor.constraint(equalTo: detectionBar.topAnchor),
            detectionFill.heightAnchor.constraint(equalTo: detectionBar.heightAnchor),
            detectionFillWidth
        ])

        pauseButton = makeButton("⏸", size: 18)
        pauseButton.layer.cornerRadius = 22 * uiScale
        pauseButton.contentEdgeInsets = .zero
        pauseButton.addTarget(self, action: #selector(pauseTapped), for: .touchUpInside)
        hud(pauseButton)
        NSLayoutConstraint.activate([
            pauseButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            pauseButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            pauseButton.widthAnchor.constraint(equalToConstant: 44 * uiScale),
            pauseButton.heightAnchor.constraint(equalToConstant: 44 * uiScale)
        ])

        // Joystick (positionné dynamiquement, frame-based)
        joystickBase = UIView()
        joystickBase.backgroundColor = UIColor(white: 1, alpha: 0.10)
        joystickBase.layer.cornerRadius = joystickSize / 2
        joystickBase.layer.borderWidth = 2
        joystickBase.layer.borderColor = UIColor(white: 1, alpha: 0.35).cgColor
        joystickBase.isUserInteractionEnabled = false
        joystickBase.frame = CGRect(x: 30, y: 220, width: joystickSize, height: joystickSize)
        view.addSubview(joystickBase)
        hudElements.append(joystickBase)
        joystickKnob = UIView()
        joystickKnob.backgroundColor = UIColor(white: 1, alpha: 0.45)
        joystickKnob.layer.cornerRadius = 26 * uiScale
        joystickKnob.isUserInteractionEnabled = false
        joystickKnob.frame = CGRect(x: 59, y: 249, width: 52 * uiScale, height: 52 * uiScale)
        view.addSubview(joystickKnob)
        hudElements.append(joystickKnob)

        // Boutons d'action / saut
        actionButton = makeButton("Casser", size: 16, bg: accent.withAlphaComponent(0.92))
        actionButton.layer.cornerRadius = 39 * uiScale
        actionButton.layer.borderWidth = 2.5
        actionButton.layer.borderColor = UIColor(white: 1, alpha: 0.85).cgColor
        actionButton.layer.shadowColor = UIColor.black.cgColor
        actionButton.layer.shadowOpacity = 0.45
        actionButton.layer.shadowRadius = 6
        actionButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        actionButton.contentEdgeInsets = .zero
        actionButton.addTarget(self, action: #selector(actionDown), for: .touchDown)
        actionButton.addTarget(self, action: #selector(actionUp),
                               for: [.touchUpInside, .touchUpOutside, .touchCancel])
        hud(actionButton)
        jumpButton = makeButton("⬆️\nSaut", size: 14)
        jumpButton.layer.cornerRadius = 32 * uiScale
        jumpButton.layer.borderWidth = 2
        jumpButton.layer.borderColor = UIColor(white: 1, alpha: 0.55).cgColor
        jumpButton.layer.shadowColor = UIColor.black.cgColor
        jumpButton.layer.shadowOpacity = 0.4
        jumpButton.layer.shadowRadius = 5
        jumpButton.layer.shadowOffset = CGSize(width: 0, height: 2)
        jumpButton.contentEdgeInsets = .zero
        jumpButton.addTarget(self, action: #selector(jumpDown), for: .touchDown)
        jumpButton.addTarget(self, action: #selector(jumpUp),
                             for: [.touchUpInside, .touchUpOutside, .touchCancel])
        hud(jumpButton)
        NSLayoutConstraint.activate([
            actionButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -26),
            actionButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -84 * uiScale),
            actionButton.widthAnchor.constraint(equalToConstant: 78 * uiScale),
            actionButton.heightAnchor.constraint(equalToConstant: 78 * uiScale),
            jumpButton.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -16),
            jumpButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -30),
            jumpButton.widthAnchor.constraint(equalToConstant: 64 * uiScale),
            jumpButton.heightAnchor.constraint(equalToConstant: 64 * uiScale)
        ])

        hotbarStack = UIStackView()
        hotbarStack.axis = .horizontal
        hotbarStack.spacing = 7 * uiScale
        hotbarStack.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        hotbarStack.layer.cornerRadius = 16 * uiScale
        hotbarStack.layer.borderWidth = 1
        hotbarStack.layer.borderColor = UIColor(white: 1, alpha: 0.16).cgColor
        hotbarStack.isLayoutMarginsRelativeArrangement = true
        hotbarStack.layoutMargins = UIEdgeInsets(top: 6 * uiScale, left: 7 * uiScale,
                                                 bottom: 6 * uiScale, right: 7 * uiScale)
        hud(hotbarStack)
        NSLayoutConstraint.activate([
            hotbarStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hotbarStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            hotbarStack.heightAnchor.constraint(equalToConstant: 68 * uiScale)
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
        for (i, kind) in slots.enumerated() {
            let b = UIButton(type: .custom)
            b.tag = i
            b.layer.cornerRadius = 13 * uiScale
            b.widthAnchor.constraint(equalToConstant: 56 * uiScale).isActive = true
            b.addTarget(self, action: #selector(slotTapped(_:)), for: .touchUpInside)
            b.addTarget(self, action: #selector(slotPressed(_:)), for: .touchDown)
            b.addTarget(self, action: #selector(slotReleased(_:)),
                        for: [.touchUpInside, .touchUpOutside, .touchCancel])

            let iconView = UIImageView(image: makeToolIcon(kind))
            iconView.contentMode = .scaleAspectFit
            iconView.isUserInteractionEnabled = false
            iconView.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(iconView)
            let nameLabel = makeLabel(kind.shortName, size: 9.5, weight: .bold,
                                      color: UIColor(white: 1, alpha: 0.92))
            nameLabel.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(nameLabel)
            let badge = makeLabel("", size: 10, weight: .black, color: .white)
            badge.backgroundColor = UIColor(red: 0.85, green: 0.2, blue: 0.15, alpha: 0.95)
            badge.layer.cornerRadius = 8 * uiScale
            badge.layer.masksToBounds = true
            badge.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(badge)
            let lock = makeLabel("🔒", size: 15, weight: .bold)
            lock.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(lock)
            NSLayoutConstraint.activate([
                iconView.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                iconView.topAnchor.constraint(equalTo: b.topAnchor, constant: 5 * uiScale),
                iconView.widthAnchor.constraint(equalToConstant: 30 * uiScale),
                iconView.heightAnchor.constraint(equalToConstant: 30 * uiScale),
                nameLabel.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                nameLabel.bottomAnchor.constraint(equalTo: b.bottomAnchor, constant: -4 * uiScale),
                badge.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -3 * uiScale),
                badge.topAnchor.constraint(equalTo: b.topAnchor, constant: 3 * uiScale),
                badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18 * uiScale),
                badge.heightAnchor.constraint(equalToConstant: 16 * uiScale),
                lock.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                lock.centerYAnchor.constraint(equalTo: b.centerYAnchor, constant: -6 * uiScale)
            ])
            hotbarStack.addArrangedSubview(b)
            hotbarButtons.append(b)
            hotbarBadges.append(badge)
            hotbarLocks.append(lock)
        }
        refreshHotbarSelection()
    }

    @objc private func slotPressed(_ sender: UIButton) {
        sender.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
    }

    @objc private func slotReleased(_ sender: UIButton) {
        let selected = sender.tag == selectedSlot
        sender.transform = selected
            ? CGAffineTransform(scaleX: 1.08, y: 1.08) : .identity
    }

    private func refreshHotbarSelection() {
        for (i, b) in hotbarButtons.enumerated() {
            guard i < slots.count else { continue }
            let kind = slots[i]
            let selected = i == selectedSlot
            let locked = isLocked(kind)
            b.backgroundColor = selected
                ? accent.withAlphaComponent(0.95)
                : UIColor(red: 0.13, green: 0.17, blue: 0.26, alpha: 0.88)
            b.layer.borderColor = selected ? UIColor.white.cgColor
                                           : UIColor(white: 1, alpha: 0.18).cgColor
            b.layer.borderWidth = selected ? 2.5 : 1.5
            b.layer.shadowColor = UIColor.black.cgColor
            b.layer.shadowOpacity = selected ? 0.45 : 0.2
            b.layer.shadowRadius = selected ? 6 : 3
            b.layer.shadowOffset = CGSize(width: 0, height: 2)
            b.transform = selected
                ? CGAffineTransform(scaleX: 1.08, y: 1.08) : .identity
            b.alpha = locked ? 0.55 : 1
            if i < hotbarLocks.count {
                hotbarLocks[i].isHidden = !locked
            }
            if i < hotbarBadges.count {
                let badge = hotbarBadges[i]
                if isStory && kind == .charge {
                    badge.text = "\(max(0, chargeAmmo))"
                    badge.isHidden = locked
                } else if isStory && kind == .rocket {
                    badge.text = "\(max(0, rocketAmmo))"
                    badge.isHidden = locked
                } else {
                    badge.isHidden = true
                }
            }
        }
        if selectedSlot < slots.count {
            let kind = slots[selectedSlot]
            actionButton.setTitle(kind.actionLabel, for: .normal)
            var label = kind.name
            if kind == .charge && chargeAmmo >= 0 && isStory { label += "  ×\(chargeAmmo)" }
            if kind == .rocket && isStory { label += "  ×\(rocketAmmo)" }
            toolNameLabel.text = label
            toolNameLabel.backgroundColor = UIColor.black.withAlphaComponent(0.42)
            toolNameLabel.layer.cornerRadius = 8 * uiScale
            toolNameLabel.layer.masksToBounds = true
        }
    }

    /// Icônes d'outils dessinées en code (aucun asset externe) : formes
    /// simples et lisibles à 30 pt, couleurs proches des viewmodels.
    private func makeToolIcon(_ kind: ToolKind) -> UIImage {
        let side: CGFloat = 60
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.image { _ in
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                      _ color: UIColor, radius: CGFloat = 2) {
                color.setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                             cornerRadius: radius).fill()
            }
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: UIColor) {
                color.setFill()
                UIBezierPath(ovalIn: CGRect(x: x - r, y: y - r,
                                            width: r * 2, height: r * 2)).fill()
            }
            let steel = UIColor(red: 0.62, green: 0.66, blue: 0.72, alpha: 1)
            let darkSteel = UIColor(red: 0.30, green: 0.33, blue: 0.38, alpha: 1)
            let wood = UIColor(red: 0.62, green: 0.42, blue: 0.22, alpha: 1)
            switch kind {
            case .sledge:
                // Manche diagonal + tête de masse.
                let handle = UIBezierPath()
                handle.move(to: CGPoint(x: 16, y: 50))
                handle.addLine(to: CGPoint(x: 40, y: 24))
                handle.lineWidth = 7
                handle.lineCapStyle = .round
                wood.setStroke()
                handle.stroke()
                rect(30, 8, 24, 15, steel, radius: 3)
                rect(30, 8, 6, 15, darkSteel, radius: 2)
                rect(48, 8, 6, 15, darkSteel, radius: 2)
            case .torch:
                // Bouteille + lance + flamme.
                rect(10, 18, 15, 34, UIColor(red: 0.20, green: 0.45, blue: 0.75, alpha: 1), radius: 6)
                rect(14, 10, 7, 10, darkSteel, radius: 2)
                let lance = UIBezierPath()
                lance.move(to: CGPoint(x: 24, y: 16))
                lance.addLine(to: CGPoint(x: 42, y: 26))
                lance.lineWidth = 5
                lance.lineCapStyle = .round
                darkSteel.setStroke()
                lance.stroke()
                circle(49, 29, 8, UIColor(red: 1, green: 0.5, blue: 0.1, alpha: 1))
                circle(49, 29, 4.5, UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))
            case .charge:
                // Bâtons de dynamite + mèche + minuteur.
                rect(14, 16, 10, 36, UIColor(red: 0.85, green: 0.18, blue: 0.14, alpha: 1), radius: 4)
                rect(26, 12, 10, 40, UIColor(red: 0.92, green: 0.24, blue: 0.18, alpha: 1), radius: 4)
                rect(38, 16, 10, 36, UIColor(red: 0.85, green: 0.18, blue: 0.14, alpha: 1), radius: 4)
                rect(13, 30, 36, 7, darkSteel, radius: 2)
                circle(31, 10, 4, UIColor(red: 1, green: 0.8, blue: 0.25, alpha: 1))
            case .rocket:
                // Tube diagonal + ogive + ailettes.
                let tube = UIBezierPath()
                tube.move(to: CGPoint(x: 12, y: 48))
                tube.addLine(to: CGPoint(x: 42, y: 18))
                tube.lineWidth = 13
                tube.lineCapStyle = .round
                UIColor(red: 0.32, green: 0.44, blue: 0.28, alpha: 1).setStroke()
                tube.stroke()
                circle(47, 13, 7, UIColor(red: 0.85, green: 0.25, blue: 0.18, alpha: 1))
                circle(12, 48, 5, darkSteel)
                rect(24, 34, 8, 8, darkSteel, radius: 2)
            case .matConcrete, .matWood, .matBrick, .matGlass:
                // Cube matériau avec faces ombrées et motif.
                let base: UIColor
                let top: UIColor
                switch kind {
                case .matConcrete:
                    base = UIColor(red: 0.58, green: 0.58, blue: 0.60, alpha: 1)
                    top = UIColor(red: 0.78, green: 0.78, blue: 0.80, alpha: 1)
                case .matWood:
                    base = UIColor(red: 0.66, green: 0.47, blue: 0.28, alpha: 1)
                    top = UIColor(red: 0.82, green: 0.62, blue: 0.40, alpha: 1)
                case .matBrick:
                    base = UIColor(red: 0.60, green: 0.29, blue: 0.21, alpha: 1)
                    top = UIColor(red: 0.76, green: 0.42, blue: 0.32, alpha: 1)
                default:
                    base = UIColor(red: 0.55, green: 0.80, blue: 0.92, alpha: 0.85)
                    top = UIColor(red: 0.80, green: 0.94, blue: 1, alpha: 0.9)
                }
                rect(13, 20, 34, 30, base, radius: 3)
                rect(13, 13, 34, 10, top, radius: 3)
                if kind == .matBrick {
                    rect(13, 30, 34, 3, UIColor(white: 1, alpha: 0.55), radius: 1)
                    rect(13, 40, 34, 3, UIColor(white: 1, alpha: 0.55), radius: 1)
                    rect(29, 23, 3, 7, UIColor(white: 1, alpha: 0.55), radius: 1)
                    rect(20, 33, 3, 7, UIColor(white: 1, alpha: 0.55), radius: 1)
                    rect(38, 33, 3, 7, UIColor(white: 1, alpha: 0.55), radius: 1)
                } else if kind == .matWood {
                    rect(13, 30, 34, 3, UIColor(red: 0.45, green: 0.30, blue: 0.17, alpha: 0.8), radius: 1)
                    rect(13, 41, 34, 3, UIColor(red: 0.45, green: 0.30, blue: 0.17, alpha: 0.8), radius: 1)
                } else if kind == .matGlass {
                    let shine = UIBezierPath()
                    shine.move(to: CGPoint(x: 20, y: 46))
                    shine.addLine(to: CGPoint(x: 34, y: 24))
                    shine.lineWidth = 4
                    shine.lineCapStyle = .round
                    UIColor(white: 1, alpha: 0.75).setStroke()
                    shine.stroke()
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
        if s == .missions { refreshMissionButtons() }
        if s == .paused {
            pauseSandboxStack.isHidden = isStory
        }
    }

    private func toast(_ text: String) {
        toastLabel.text = text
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
                  ? "🔒 Termine la mission 1 pour débloquer les explosifs"
                  : "🔒 Termine la mission 2 pour débloquer le lance-roquettes")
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
        actionButton.transform = CGAffineTransform(scaleX: 0.93, y: 0.93)
        actionButton.backgroundColor = accent
        actionHeld = true
        impactHaptic.prepare()
        tryAction()
    }

    @objc private func actionUp() {
        actionButton.transform = .identity
        actionButton.backgroundColor = accent.withAlphaComponent(0.92)
        actionHeld = false
    }

    @objc private func jumpDown() {
        jumpButton.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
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
        jumpButton.transform = .identity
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
        moneyLabel.text = isStory ? "💰 0 €" : "🧱 Sandbox"
        timerLabel.text = ""
        showScreen(.playing)

        if let def = mission {
            toast("Vole \(def.requiredLoot) objets, puis fuis au camion vert !")
        } else {
            toast("Sandbox : tout est débloqué, amuse-toi !")
        }
    }

    private func updateObjectiveLabel() {
        if let def = mission {
            if alarmTriggered {
                objectiveLabel.text = "  🚨 Alarme ! Butin \(lootTaken)/\(def.requiredLoot) — fuis au camion vert  "
            } else {
                objectiveLabel.text = "  🕵️ Prépare ton casse — butin \(lootTaken)/\(def.requiredLoot)  "
            }
        } else {
            objectiveLabel.text = "  🧱 Sandbox libre — détruis, construis, sauvegarde (pause)  "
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
                let maxR: CGFloat = 52 * uiScale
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
        let knobSize = 52 * uiScale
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
            ? UIColor(red: 0.3, green: 0.9, blue: 0.4, alpha: 1) : .red
        let showDetection = isStory && !alarmTriggered && detection > 0.02
        detectionBar.isHidden = !showDetection
        detectionFill.isHidden = !showDetection
        if showDetection {
            detectionFillWidth.constant = detectionBarWidth * CGFloat(clampf(detection, 0, 1))
            detectionFill.backgroundColor = detection > 0.65 ? .red : .yellow
        }
        if alarmTriggered && isStory {
            let t = max(0, Int(ceil(timeLeft)))
            timerLabel.text = "⏱️ \(t)"
            timerLabel.textColor = timeLeft < 10 ? .red : accent
            let pulse = 0.25 + 0.35 * abs(sin(elapsed * 5))
            alarmBorder.layer.borderColor = UIColor.red.withAlphaComponent(CGFloat(pulse)).cgColor
        } else {
            timerLabel.text = ""
            alarmBorder.layer.borderColor = UIColor.red.withAlphaComponent(0).cgColor
        }
    }

    /// Crosshair vivant : blanc au repos, orange sur cible cassable,
    /// rouge si trop dur / sans munitions, vert si pose possible.
    private func refreshCrosshair(dt: Float) {
        hitmarkerLabel.alpha = hitmarkerTimer > 0
            ? CGFloat(clampf(hitmarkerTimer / 0.16, 0, 1)) : 0
        let hitScale: CGFloat = hitmarkerTimer > 0 ? 1.25 : 1
        hitmarkerLabel.transform = CGAffineTransform(scaleX: hitScale, y: hitScale)
        crosshairTimer -= dt
        guard crosshairTimer <= 0 else { return }
        crosshairTimer = 0.08
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        var color = UIColor(white: 1, alpha: 0.95)
        switch currentKind {
        case .sledge, .torch, .charge:
            let range: Float = currentKind == .torch ? 4.2 : 3.6
            if currentKind == .charge && chargeAmmo == 0 {
                color = .red
            } else if let hit = world.raycast(origin: eyePos, direction: dir,
                                              maxDistance: range) {
                let limit = currentKind == .sledge ? 4 : 2
                color = (currentKind == .charge
                         || Mat.hardness(hit.material) <= limit)
                    ? accent : .red
            }
        case .rocket:
            color = rocketAmmo == 0 ? .red : accent
        case .matConcrete, .matWood, .matBrick, .matGlass:
            if world.raycast(origin: eyePos, direction: dir,
                             maxDistance: 5.5) != nil {
                color = UIColor(red: 0.35, green: 0.95, blue: 0.45, alpha: 0.95)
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

        playerPos.x = clampf(playerPos.x, 0.4, 23.6)
        playerPos.z = clampf(playerPos.z, 0.4, 17.6)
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
                color: Bool.random() ? SIMD4(0.15, 0.15, 0.18, 1) : SIMD4(0.9, 0.2, 0.15, 1),
                gravity: 12))
        }
        if isStory { toast("📷 Caméra détruite !") }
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
                        toast("💥 Ça s'effondre !")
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
        toast("🚨 ALARME ! \(reason)")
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
                toast("💎 \(world.loot[i].name) : +\(world.loot[i].value) €")
                if isStory {
                    moneyLabel.text = "💰 \(money) €"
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
                    toast("🚐 Il te faut encore \(def.requiredLoot - lootTaken) objet(s) avant de fuir !")
                } else {
                    toast("🚐 Vole un objet pour déclencher… ou prépare encore ton casse.")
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
            unlockLine = "\n🔓 \(def.rewardText)\n🔓 \(missions[m].title) débloquée !"
        }
        let bestKey = "vm.bestMoney\(m)"
        if total > UserDefaults.standard.integer(forKey: bestKey) {
            UserDefaults.standard.set(total, forKey: bestKey)
        }
        sound.play("success", volume: 1)
        endTitleLabel.text = "🏆 Casse réussi !"
        endTitleLabel.textColor = accent
        endBodyLabel.text = """
        Butin : \(lootTaken) objets — \(money) €
        Bonus temps : +\(timeBonus) €
        Total : \(total) €\(unlockLine)
        """
        nextMissionButton.isHidden = m >= missions.count
        actionHeld = false
        showScreen(.ended)
    }

    private func defeat(reason: String) {
        guard isStory else { return }
        sound.play("fail", volume: 1)
        endTitleLabel.text = "🚨 Échec du casse"
        endTitleLabel.textColor = .red
        let required = mission?.requiredLoot ?? 0
        endBodyLabel.text = """
        \(reason)
        Butin récupéré : \(lootTaken)/\(required) objets — \(money) €
        Astuce : prépare tes trous et tes explosifs AVANT de voler le premier objet.
        """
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
            let center = SIMD3<Float>(12, 2.4, 8)
            let radius: Float = 16.5
            cameraPos = SIMD3(center.x + sin(menuOrbit) * radius,
                              6.8,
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
                color: SIMD4(1, 0.80, 0.25, 1),
                emissive: 0.55))
        }

        // Caméras + cônes
        for (i, cam) in world.cameras.enumerated() where cam.alive {
            let cy = cameraYaw(cam)
            let dir = forwardVector(yaw: cy, pitch: -0.38)
            boxes.append(BoxInstance(center: cam.pos, size: SIMD3(0.34, 0.22, 0.50),
                                     yaw: cy, pitch: 0.38,
                                     color: SIMD4(0.13, 0.13, 0.16, 1), emissive: 0))
            let blink: Float = sin(elapsed * 4 + cam.phase) > 0 ? 1.2 : 0.15
            boxes.append(BoxInstance(center: cam.pos + dir * 0.30,
                                     size: SIMD3(0.13, 0.13, 0.13),
                                     yaw: cy, pitch: 0,
                                     color: SIMD4(0.95, 0.15, 0.12, 1), emissive: blink))
            if isStory && screen != .menu {
                let hot = (i == detectingCameraIndex)
                cones.append(ConeMesh(
                    apex: cam.pos + dir * 0.3,
                    direction: dir,
                    length: 12,
                    radius: 5.4,
                    color: hot ? SIMD4(1, 0.2, 0.15, 0.16)
                               : SIMD4(1, 0.85, 0.25, 0.09)))
            }
        }

        // Charges posées
        for charge in charges {
            let blink: Float = sin(elapsed * (charge.timer < 1 ? 22 : 9)) > 0 ? 1.4 : 0.2
            boxes.append(BoxInstance(center: charge.pos, size: SIMD3(0.30, 0.22, 0.30),
                                     yaw: 0.4, pitch: 0,
                                     color: SIMD4(0.85, 0.18, 0.14, 1), emissive: blink))
        }

        // Roquettes en vol
        for rocket in rockets {
            let len = max(0.1, simd_length(rocket.vel))
            boxes.append(BoxInstance(
                center: rocket.pos, size: SIMD3(0.16, 0.16, 0.72),
                yaw: atan2(rocket.vel.x, -rocket.vel.z),
                pitch: asin(clampf(rocket.vel.y / len, -1, 1)),
                color: SIMD4(0.35, 0.45, 0.30, 1), emissive: 0.25))
        }

        // Zone de fuite
        if isStory && screen != .menu {
            let ready = alarmTriggered && lootTaken >= (mission?.requiredLoot ?? 99)
            boxes.append(BoxInstance(
                center: world.escapeCenter + SIMD3(0, 0.07, 0),
                size: SIMD3(4.4, 0.14, 4.4), yaw: 0, pitch: 0,
                color: SIMD4(0.2, 0.95, 0.4, ready ? 0.45 : 0.22),
                emissive: ready ? 0.8 : 0.3))
            for sx in [-2.1, 2.1] as [Float] {
                for sz in [-2.1, 2.1] as [Float] {
                    boxes.append(BoxInstance(
                        center: world.escapeCenter + SIMD3(sx, 0.8, sz),
                        size: SIMD3(0.12, 1.6, 0.12), yaw: 0, pitch: 0,
                        color: SIMD4(0.2, 0.95, 0.4, 0.65), emissive: 0.5))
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
                var ghost = Mat.color(material)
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
    /// acier/bois/accent, même ancrage écran (NDC) iPhone et iPad,
    /// échelle compensée par le FOV pour une taille écran cohérente.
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
        // compensation plafonnée pour ne pas gonfler l'outil.
        let scale = clampf(tanY / tan(Float(1.25) * 0.5), 0.92, 1.18)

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
            + right * (0.34 * distance * tanX + bobX - lookSway.x)
            + up * (-0.60 * distance * tanY + bobY + lookSway.y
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

        // Palette commune à tous les outils.
        let steel = SIMD4<Float>(0.46, 0.49, 0.54, 1)
        let darkSteel = SIMD4<Float>(0.24, 0.26, 0.30, 1)
        let wood = SIMD4<Float>(0.58, 0.40, 0.21, 1)
        let grip = SIMD4<Float>(0.32, 0.22, 0.13, 1)
        let accent = SIMD4<Float>(1, 0.45, 0.12, 1)
        let red = SIMD4<Float>(0.85, 0.18, 0.14, 1)

        switch currentKind {
        case .sledge:
            // Manche en escalier voxel du grip vers la tête, tête
            // massive à deux faces et bande accent centrale.
            return [
                part(0, -0.14, -0.08, 0.07, 0.18, 0.07, grip),
                part(0, -0.08, 0.04, 0.055, 0.055, 0.22, wood),
                part(0, -0.02, 0.20, 0.055, 0.055, 0.22, wood),
                part(0, 0.04, 0.36, 0.055, 0.055, 0.18, wood),
                part(0, 0.08, 0.44, 0.26, 0.15, 0.15, steel),
                part(-0.135, 0.08, 0.44, 0.05, 0.17, 0.17, darkSteel),
                part(0.135, 0.08, 0.44, 0.05, 0.17, 0.17, darkSteel),
                part(0, 0.08, 0.44, 0.07, 0.16, 0.16, accent)
            ]
        case .torch:
            // Bouteille bleue, col, lance droite, buse ; flamme en
            // couches quand on coupe, veilleuse sinon.
            var parts = [
                part(0.04, -0.14, -0.06, 0.07, 0.18, 0.07, grip),
                part(-0.06, -0.06, 0.02, 0.12, 0.30, 0.12,
                     SIMD4(0.18, 0.42, 0.72, 1)),
                part(-0.06, -0.06, 0.02, 0.13, 0.05, 0.13, accent),
                part(-0.06, 0.12, 0.02, 0.06, 0.07, 0.06, darkSteel),
                part(-0.02, 0.10, 0.16, 0.05, 0.05, 0.24, darkSteel),
                part(0, 0.10, 0.34, 0.045, 0.045, 0.20, steel),
                part(0, 0.10, 0.46, 0.07, 0.07, 0.08, darkSteel)
            ]
            if actionHeld {
                let flicker = 0.9 + 0.25 * sin(elapsed * 47)
                parts.append(part(0, 0.10, 0.60, 0.10, 0.10, 0.26 * flicker,
                                  SIMD4(1, 0.52, 0.10, 0.80), emissive: 1.8))
                parts.append(part(0, 0.10, 0.55, 0.06, 0.06, 0.18 * flicker,
                                  SIMD4(1, 0.85, 0.35, 0.90), emissive: 2.2))
            } else {
                parts.append(part(0, 0.10, 0.52, 0.035, 0.035, 0.06,
                                  SIMD4(0.35, 0.65, 1, 0.9), emissive: 1.4))
            }
            return parts
        case .charge:
            // Pain d'explosif sanglé, écran minuteur clignotant, antenne.
            let blink: Float = sin(elapsed * 6) > 0 ? 1.6 : 0.3
            return [
                part(0, -0.16, 0.02, 0.16, 0.06, 0.16, grip),
                part(0, 0.02, 0.14, 0.26, 0.20, 0.26, red),
                part(0, 0.02, 0.14, 0.28, 0.05, 0.28, darkSteel),
                part(0, 0.02, 0.14, 0.05, 0.22, 0.28, darkSteel),
                part(0.03, 0.06, 0.285, 0.12, 0.07, 0.03,
                     SIMD4(0.15, 0.95, 0.45, 1), emissive: blink),
                part(-0.08, 0.20, 0.04, 0.02, 0.16, 0.02, darkSteel),
                part(-0.08, 0.29, 0.04, 0.045, 0.045, 0.045,
                     SIMD4(1, 0.2, 0.15, 1), emissive: blink)
            ]
        case .rocket:
            // Tube épaule dans la même enveloppe que les autres outils :
            // bouche, anneaux, ogive, viseur, deux poignées.
            return [
                part(0, 0.04, 0.16, 0.17, 0.17, 0.68,
                     SIMD4(0.32, 0.44, 0.28, 1)),
                part(0, 0.04, 0.46, 0.21, 0.21, 0.09, darkSteel),
                part(0, 0.04, -0.14, 0.20, 0.20, 0.10,
                     SIMD4(0.26, 0.36, 0.23, 1)),
                part(0, 0.04, 0.10, 0.19, 0.19, 0.06, accent),
                part(0, 0.04, 0.55, 0.11, 0.11, 0.12, red, emissive: 0.25),
                part(-0.06, 0.16, 0.28, 0.04, 0.09, 0.16, darkSteel),
                part(-0.06, 0.21, 0.35, 0.03, 0.04, 0.03,
                     SIMD4(1, 0.3, 0.2, 1), emissive: 0.9),
                part(0, -0.12, 0.02, 0.06, 0.16, 0.06, grip),
                part(0, -0.11, 0.36, 0.055, 0.14, 0.055, grip)
            ]
        case .matConcrete, .matWood, .matBrick, .matGlass:
            // Cube matériau tenu en main, arêtes soulignées par des
            // liserés solidaires du même groupe.
            let material = currentKind.material ?? Mat.concrete
            let c = Mat.color(material)
            var light = c
            light.x = min(1, light.x * 1.25 + 0.08)
            light.y = min(1, light.y * 1.25 + 0.08)
            light.z = min(1, light.z * 1.25 + 0.08)
            var parts = [
                part(0, -0.16, 0.06, 0.14, 0.06, 0.14, grip),
                part(0, 0.02, 0.16, 0.27, 0.27, 0.27, c, emissive: 0.05),
                part(0, 0.165, 0.16, 0.28, 0.03, 0.28, light, emissive: 0.08),
                part(0, 0.02, 0.30, 0.28, 0.28, 0.02, light, emissive: 0.05)
            ]
            if currentKind == .matBrick {
                parts.append(part(0, 0.02, 0.16, 0.28, 0.035, 0.28,
                                  SIMD4(0.92, 0.88, 0.82, 1)))
            }
            return parts
        }
    }
}
