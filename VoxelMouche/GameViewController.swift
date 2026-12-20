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

    var icon: String {
        switch self {
        case .sledge: return "🔨"
        case .torch: return "🔥"
        case .charge: return "🧨"
        case .rocket: return "🚀"
        case .matConcrete: return "⬜"
        case .matWood: return "🟫"
        case .matBrick: return "🧱"
        case .matGlass: return "🪟"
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
    private var toolNameLabel: UILabel!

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
        ⬆️ Bouton saut à côté. Barre du bas : tes outils et matériaux.
        🕵️ Histoire : prépare ton casse sans limite, mais dès que tu voles un objet, qu'une caméra te repère ou que ça explose, l'alarme démarre le chrono. Vole le nombre d'objets demandé puis rejoins le camion vert.
        📷 Les cônes jaunes sont les caméras : traverse-les vite ou détruis-les. Rouge = tu es en train d'être repéré !
        🔥 Le bois brûle, le feu se propage, et ce qui n'est plus soutenu s'effondre. Le métal et l'or résistent à presque tout.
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

        // Crosshair
        let chH = UIView(); chH.backgroundColor = UIColor(white: 1, alpha: 0.9); chH.isUserInteractionEnabled = false
        let chV = UIView(); chV.backgroundColor = UIColor(white: 1, alpha: 0.9); chV.isUserInteractionEnabled = false
        hud(chH); hud(chV)
        NSLayoutConstraint.activate([
            chH.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            chH.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            chH.widthAnchor.constraint(equalToConstant: 22),
            chH.heightAnchor.constraint(equalToConstant: 2.5),
            chV.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            chV.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            chV.widthAnchor.constraint(equalToConstant: 2.5),
            chV.heightAnchor.constraint(equalToConstant: 22)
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
            toolNameLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -74 * uiScale)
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
        actionButton.contentEdgeInsets = .zero
        actionButton.addTarget(self, action: #selector(actionDown), for: .touchDown)
        actionButton.addTarget(self, action: #selector(actionUp),
                               for: [.touchUpInside, .touchUpOutside, .touchCancel])
        hud(actionButton)
        jumpButton = makeButton("⬆️\nSaut", size: 14)
        jumpButton.layer.cornerRadius = 32 * uiScale
        jumpButton.contentEdgeInsets = .zero
        jumpButton.addTarget(self, action: #selector(jumpDown), for: .touchDown)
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
        hotbarStack.spacing = 6
        hud(hotbarStack)
        NSLayoutConstraint.activate([
            hotbarStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hotbarStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),
            hotbarStack.heightAnchor.constraint(equalToConstant: 56 * uiScale)
        ])
    }

    private func rebuildHotbar() {
        hotbarButtons.forEach { $0.removeFromSuperview() }
        hotbarButtons = []
        for (i, kind) in slots.enumerated() {
            let b = makeButton(kind.icon, size: 24)
            b.tag = i
            b.layer.cornerRadius = 12
            b.contentEdgeInsets = .zero
            b.widthAnchor.constraint(equalToConstant: 56 * uiScale).isActive = true
            b.addTarget(self, action: #selector(slotTapped(_:)), for: .touchUpInside)
            hotbarStack.addArrangedSubview(b)
            hotbarButtons.append(b)
        }
        refreshHotbarSelection()
    }

    private func refreshHotbarSelection() {
        for (i, b) in hotbarButtons.enumerated() {
            let selected = i == selectedSlot
            b.backgroundColor = selected ? accent : UIColor(red: 0.13, green: 0.17, blue: 0.26, alpha: 0.85)
            b.layer.borderColor = selected ? UIColor.white.cgColor
                                           : UIColor(white: 1, alpha: 0.18).cgColor
            b.layer.borderWidth = selected ? 2.5 : 1.5
        }
        if selectedSlot < slots.count {
            let kind = slots[selectedSlot]
            actionButton.setTitle(kind.actionLabel, for: .normal)
            var label = kind.name
            if kind == .charge && chargeAmmo >= 0 && isStory { label += "  ×\(chargeAmmo)" }
            if kind == .rocket && isStory { label += "  ×\(rocketAmmo)" }
            toolNameLabel.text = label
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
        particles.removeAll(); charges.removeAll(); rockets.removeAll()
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
        charges.removeAll(); rockets.removeAll(); particles.removeAll()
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
            charges.removeAll(); rockets.removeAll(); particles.removeAll()
            sound.play("success", volume: 0.6)
            toast("Emplacement \(sender.tag) chargé")
            showScreen(.playing)
        } else {
            toast("Sauvegarde illisible")
        }
    }

    @objc private func slotTapped(_ sender: UIButton) {
        selectedSlot = sender.tag
        sound.play("click", volume: 0.5)
        refreshHotbarSelection()
    }

    @objc private func actionDown() {
        actionHeld = true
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
        }
    }

    // MARK: - Démarrage de partie

    private func startGame(mode newMode: GameMode) {
        mode = newMode
        sound.start()
        sound.startMusic()
        charges.removeAll(); rockets.removeAll(); particles.removeAll()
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
            slots = [.sledge, .torch]
            if unlockedMission >= 2 { slots.append(.charge) }
            if unlockedMission >= 3 { slots.append(.rocket) }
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
                let dx = Float(p.x - lookLast.x)
                let dy = Float(p.y - lookLast.y)
                lookLast = p
                // Sur iPad, un point est physiquement plus grand :
                // sensibilité par point réduite pour le même geste.
                let lookSensitivity: Float = isPad ? 0.0032 : 0.0042
                yaw += dx * lookSensitivity
                pitch = clampf(pitch - dy * lookSensitivity, -1.45, 1.45)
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
        case .paused, .ended:
            break
        case .playing:
            elapsed += dt
            actionCooldown = max(0, actionCooldown - dt)
            swingTimer = max(0, swingTimer - dt)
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
            refreshHUD()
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
        let inputX = Float(joystickVector.x)
        let inputY = Float(-joystickVector.y)
        var wish = right2 * inputX + fwd2 * inputY
        let wishLen = simd_length(wish)
        if wishLen > 1 { wish = wish / wishLen }
        let magnitude = min(1, Float(sqrt(joystickVector.x * joystickVector.x +
                                          joystickVector.y * joystickVector.y)))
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

    private func scheduleCollapse() {
        if collapseTimer < 0 { collapseTimer = 0.32 }
    }

    private func tryAction() {
        guard screen == .playing, actionCooldown <= 0 else { return }
        let dir = forwardVector(yaw: yaw, pitch: pitch)
        switch currentKind {
        case .sledge:
            actionCooldown = 0.32
            swingTimer = 0.25
            // Caméra à portée de masse ?
            if let camIndex = cameraNearRay(origin: eyePos, dir: dir, maxDist: 3.6) {
                destroyCamera(at: camIndex)
                sound.play("break", volume: 0.9)
                return
            }
            if let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 3.6) {
                let center = SIMD3<Float>(Float(hit.voxel.0) + 0.5,
                                          Float(hit.voxel.1) + 0.5,
                                          Float(hit.voxel.2) + 0.5)
                let result = world.destroySphere(centerVoxel: center, radius: 3.1,
                                                 maxHardness: 4, power: 2.4, igniteRim: false)
                particles.append(contentsOf: result.particles)
                if result.destroyed > 0 {
                    sound.play("break", volume: min(1, 0.4 + Float(result.destroyed) / 220))
                    shake = min(0.35, shake + 0.10)
                    scheduleCollapse()
                } else {
                    sound.play("place", volume: 0.5)   // clang sur métal/or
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
                actionCooldown = 0.7
                swingTimer = 0.25
                let pos = hit.point + hit.normal * 0.20
                charges.append(ChargeState(pos: pos, timer: 2.6, beepTimer: 0))
                if chargeAmmo > 0 { chargeAmmo -= 1; refreshHotbarSelection() }
                sound.play("place", volume: 0.8)
                sound.play("beep", volume: 0.6)
                toast("Explosif posé — cours !")
            }

        case .rocket:
            guard rocketAmmo != 0 else { toast("Plus de roquettes !"); actionCooldown = 0.4; return }
            actionCooldown = 1.0
            swingTimer = 0.25
            rockets.append(RocketState(pos: eyePos + dir * 0.7, vel: dir * 30, life: 4))
            if rocketAmmo > 0 { rocketAmmo -= 1; refreshHotbarSelection() }
            sound.play("rocket", volume: 0.9)
            shake = min(0.5, shake + 0.16)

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
        guard let hit = world.raycast(origin: eyePos, direction: dir, maxDistance: 4.2) else { return }
        let center = SIMD3<Float>(Float(hit.voxel.0) + 0.5,
                                  Float(hit.voxel.1) + 0.5,
                                  Float(hit.voxel.2) + 0.5)
        let result = world.destroySphere(centerVoxel: center, radius: 1.7,
                                         maxHardness: 2, power: 0.7, igniteRim: true)
        particles.append(contentsOf: result.particles)
        world.igniteSphere(centerVoxel: center, radius: 3.2)
        if result.destroyed > 0 { scheduleCollapse() }
        // Flamme au point de contact
        for _ in 0..<3 {
            particles.append(Particle(
                pos: hit.point + SIMD3(Float.random(in: -0.08...0.08),
                                       Float.random(in: -0.08...0.08),
                                       Float.random(in: -0.08...0.08)),
                vel: SIMD3(Float.random(in: -0.4...0.4), Float.random(in: 0.8...1.8),
                           Float.random(in: -0.4...0.4)),
                life: 0.35, maxLife: 0.35, size: 0.13,
                color: SIMD4(1, 0.55, 0.12, 0.9), gravity: -3))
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
            particles.append(Particle(
                pos: rockets[i].pos,
                vel: SIMD3(Float.random(in: -0.5...0.5), Float.random(in: 0.2...1),
                           Float.random(in: -0.5...0.5)),
                life: 0.55, maxLife: 0.55, size: 0.20,
                color: SIMD4(0.8, 0.8, 0.82, 0.5), gravity: -1))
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
        if particles.count > 7000 {
            particles.removeFirst(particles.count - 7000)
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

        // Outil en main
        var viewmodel: [BoxInstance] = []
        if screen == .playing || screen == .paused {
            viewmodel = makeViewmodel(eye: cameraPos)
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

    private func makeViewmodel(eye: SIMD3<Float>) -> [BoxInstance] {
        let fwd = forwardVector(yaw: yaw, pitch: pitch)
        var right = simd_cross(fwd, SIMD3<Float>(0, 1, 0))
        if simd_length(right) < 0.01 { right = SIMD3(1, 0, 0) }
        right = simd_normalize(right)
        let up = simd_cross(right, fwd)
        let swingPhase: Float = swingTimer > 0 ? sin((0.25 - swingTimer) / 0.25 * Float.pi) : 0
        let base = eye + fwd * (0.58 + swingPhase * 0.16) + right * 0.30
            + up * (-0.27 - swingPhase * 0.13)
        let toolPitch = pitch - 0.35 - swingPhase * 0.7

        switch currentKind {
        case .sledge:
            return [
                BoxInstance(center: base, size: SIMD3(0.055, 0.055, 0.52),
                            yaw: yaw, pitch: toolPitch,
                            color: SIMD4(0.55, 0.38, 0.20, 1), emissive: 0),
                BoxInstance(center: base + fwd * 0.26 + up * 0.05,
                            size: SIMD3(0.24, 0.13, 0.13),
                            yaw: yaw, pitch: toolPitch,
                            color: SIMD4(0.42, 0.45, 0.50, 1), emissive: 0)
            ]
        case .torch:
            var parts = [
                BoxInstance(center: base, size: SIMD3(0.09, 0.09, 0.34),
                            yaw: yaw, pitch: pitch,
                            color: SIMD4(0.30, 0.32, 0.36, 1), emissive: 0)
            ]
            if actionHeld {
                parts.append(BoxInstance(center: base + fwd * 0.30,
                                         size: SIMD3(0.13, 0.13, 0.30),
                                         yaw: yaw, pitch: pitch,
                                         color: SIMD4(1, 0.55, 0.12, 0.85), emissive: 1.6))
            }
            return parts
        case .charge:
            return [BoxInstance(center: base, size: SIMD3(0.20, 0.15, 0.20),
                                yaw: yaw + 0.4, pitch: toolPitch,
                                color: SIMD4(0.85, 0.18, 0.14, 1), emissive: 0.35)]
        case .rocket:
            let tubeBase = eye + fwd * 0.62 + right * 0.34 + up * (-0.20)
            return [BoxInstance(center: tubeBase, size: SIMD3(0.15, 0.15, 0.85),
                                yaw: yaw, pitch: pitch,
                                color: SIMD4(0.32, 0.42, 0.28, 1), emissive: 0)]
        case .matConcrete, .matWood, .matBrick, .matGlass:
            let material = currentKind.material ?? Mat.concrete
            return [BoxInstance(center: base, size: SIMD3(0.23, 0.23, 0.23),
                                yaw: yaw + 0.6, pitch: toolPitch,
                                color: Mat.color(material), emissive: 0.05)]
        }
    }
}
