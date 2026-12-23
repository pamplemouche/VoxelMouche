import AVFoundation
import Foundation

/// Moteur audio 100 % procédural : aucun asset sonore, tous les tampons
/// sont générés en code au démarrage (bruit filtré, sinusoïdes, arpèges).
///
/// - Catégorie `.ambient` : respecte le commutateur silencieux et se mixe
///   avec l'audio des autres apps.
/// - Un pool de 8 nœuds pour les effets, un nœud dédié pour la musique
///   (boucle d'environ 16 s, progression Am – F – C – G, volume bas).
/// - Ambiance en couches bouclées, toujours 100 % procédurale :
///   jour (vent, feuilles, oiseaux du domaine), nuit (vent feutré,
///   grillons, chouette lointaine), intérieur (tonalité de pièce
///   sourde), tension d'alarme (bourdon mineur + cœur qui accélère)
///   et crépitement de feu de proximité. Le contrôleur pousse l'état
///   (heure, intérieur/extérieur, alarme, feu) et les volumes
///   glissent en fondu ; la musique s'efface sous l'alarme pour ne
///   jamais couvrir les effets d'outils.
/// - Ne crash jamais : tout passe par `try?` / `guard`, aucun force unwrap.
final class SoundEngine {

    // MARK: - Constantes

    private let sampleRate: Double = 44_100
    private let effectNodeCount = 8

    // MARK: - État

    private let engine = AVAudioEngine()
    private var format: AVAudioFormat?
    private var effectNodes: [AVAudioPlayerNode] = []
    private let musicNode = AVAudioPlayerNode()
    // Couches d'ambiance : un nœud bouclé par couche, volumes pilotés
    // en fondu par updateAmbience. La tension passe par un
    // TimePitch pour accélérer le cœur sans changer sa hauteur.
    private let dayNode = AVAudioPlayerNode()
    private let nightNode = AVAudioPlayerNode()
    private let interiorNode = AVAudioPlayerNode()
    private let tensionNode = AVAudioPlayerNode()
    private let fireNode = AVAudioPlayerNode()
    private let tensionPitch = AVAudioUnitTimePitch()
    private var nextNodeIndex = 0
    private var started = false
    private var nodesAttached = false
    private var musicPlaying = false
    private var ambiencePlaying = false
    private var ambiencePending = false
    /// Volumes courants des couches (lissés vers leurs cibles).
    private var ambienceVolumes: [String: Float] = [:]
    private var musicVolume: Float = 0.15

    /// Tampons d'effets pré-générés, indexés par nom.
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var musicBuffer: AVAudioPCMBuffer?
    private var ambienceBuffers: [String: AVAudioPCMBuffer] = [:]

    // MARK: - Cycle de vie

    init() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return
        }
        self.format = format
        buffers = Self.makeEffectBuffers(format: format, sampleRate: sampleRate)
        musicBuffer = Self.makeMusicBuffer(format: format, sampleRate: sampleRate)
        // Les boucles d'ambiance (~36 s de synthèse) sont générées en
        // arrière-plan pour ne pas retarder l'arrivée au menu, même
        // sur l'A13 de l'iPad 9. Si le jeu démarre avant, la demande
        // est mémorisée et honorée dès que les tampons sont prêts.
        let rate = sampleRate
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let made = Self.makeAmbienceBuffers(format: format, sampleRate: rate)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.ambienceBuffers = made
                if self.ambiencePending {
                    self.ambiencePending = false
                    self.startAmbience()
                }
            }
        }
    }

    /// Configure la session audio, attache/connecte les nœuds puis démarre
    /// le moteur. Idempotent : les appels suivants ne font rien.
    func start() {
        guard !started, let format else { return }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        // Attacher et connecter tous les nœuds AVANT engine.start(),
        // une seule fois : si engine.start() échoue et qu'on réessaie,
        // ré-attacher les mêmes nœuds planterait.
        if !nodesAttached {
            let mixer = engine.mainMixerNode
            effectNodes = (0..<effectNodeCount).map { _ in AVAudioPlayerNode() }
            for node in effectNodes {
                engine.attach(node)
                engine.connect(node, to: mixer, format: format)
            }
            musicNode.volume = 0.15
            engine.attach(musicNode)
            engine.connect(musicNode, to: mixer, format: format)
            for node in [dayNode, nightNode, interiorNode, fireNode] {
                node.volume = 0
                engine.attach(node)
                engine.connect(node, to: mixer, format: format)
            }
            tensionNode.volume = 0
            engine.attach(tensionNode)
            engine.attach(tensionPitch)
            engine.connect(tensionNode, to: tensionPitch, format: format)
            engine.connect(tensionPitch, to: mixer, format: format)
            nodesAttached = true
        }

        engine.prepare()
        do {
            try engine.start()
            started = true
        } catch {
            // Pas de son plutôt qu'un crash : le jeu reste jouable.
            started = false
        }
    }

    // MARK: - Effets

    /// Joue un effet par nom ("break", "explosion", "alarm", ...).
    /// Un nom inconnu est simplement ignoré.
    func play(_ name: String, volume: Float = 1) {
        if !started { start() }
        guard started, engine.isRunning, let buffer = buffers[name],
              !effectNodes.isEmpty else { return }

        let node = effectNodes[nextNodeIndex % effectNodes.count]
        nextNodeIndex += 1
        node.volume = max(0, min(1, volume))
        // .interrupts : si le nœud joue encore, le nouveau son remplace l'ancien.
        node.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        if !node.isPlaying {
            node.play()
        }
    }

    // MARK: - Musique

    /// Démarre la boucle musicale (idempotent).
    func startMusic() {
        if !started { start() }
        guard started, engine.isRunning, !musicPlaying, let musicBuffer else { return }
        musicVolume = 0.15
        musicNode.volume = musicVolume
        musicNode.scheduleBuffer(musicBuffer, at: nil, options: .loops, completionHandler: nil)
        musicNode.play()
        musicPlaying = true
    }

    /// Arrête la musique. Un nouvel appel à `startMusic()` reprogramme la boucle.
    func stopMusic() {
        guard musicPlaying else { return }
        musicNode.stop()
        musicPlaying = false
    }

    // MARK: - Ambiance

    /// Démarre les couches d'ambiance bouclées (idempotent). Si les
    /// tampons sont encore en génération, la demande est honorée dès
    /// qu'ils sont prêts.
    func startAmbience() {
        if !started { start() }
        guard started, engine.isRunning, !ambiencePlaying else { return }
        guard !ambienceBuffers.isEmpty else {
            ambiencePending = true
            return
        }
        let layers: [(String, AVAudioPlayerNode)] = [
            ("day", dayNode), ("night", nightNode),
            ("interior", interiorNode), ("tension", tensionNode),
            ("fire", fireNode),
        ]
        for (name, node) in layers {
            guard let buffer = ambienceBuffers[name] else { continue }
            node.volume = 0
            ambienceVolumes[name] = 0
            node.scheduleBuffer(buffer, at: nil, options: .loops,
                                completionHandler: nil)
            node.play()
        }
        ambiencePlaying = true
    }

    /// Pousse l'état du monde dans le mixage d'ambiance. Appelé à
    /// chaque frame par le contrôleur (coût négligeable : quelques
    /// lissages de volume). Tous les paramètres sont dans 0...1 :
    /// - daylight : heure du plan (1 jour, ~0,55 crépuscule, ~0,15 nuit)
    /// - interior : 1 = sous un toit (extérieur feutré, pièce sourde)
    /// - alarmLevel : 1 = alarme/chrono, fraction = détection en cours
    /// - urgency : 1 = chrono presque écoulé (cœur plus rapide/fort)
    /// - fireLevel : proximité et taille du foyer le plus proche
    /// - master : 1 en jeu/menu, ~0,25 en pause
    /// Les effets d'outils ne sont jamais atténués : ce sont les
    /// couches et la musique qui s'effacent sous eux.
    func updateAmbience(dt: Float, daylight: Float, interior: Float,
                        alarmLevel: Float, urgency: Float,
                        fireLevel: Float, master: Float) {
        guard ambiencePlaying else { return }
        func clamp01(_ v: Float) -> Float { max(0, min(1, v)) }
        func smooth(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
            let t = clamp01((v - lo) / max(hi - lo, 0.001))
            return t * t * (3 - 2 * t)
        }
        let dayAmt = smooth(daylight, 0.30, 0.80)
        let nightAmt = 1 - smooth(daylight, 0.05, 0.45)
        let inside = clamp01(interior)
        let alarm = clamp01(alarmLevel)
        let urgent = clamp01(urgency)
        let master = clamp01(master)

        let targets: [(String, AVAudioPlayerNode, Float, Float)] = [
            // (nom, nœud, volume cible, vitesse de fondu /s)
            ("day", dayNode,
             0.55 * dayAmt * (1 - inside * 0.88) * master, 1.4),
            ("night", nightNode,
             0.50 * nightAmt * (1 - inside * 0.82) * master, 1.4),
            ("interior", interiorNode,
             0.42 * inside * master, 1.8),
            ("tension", tensionNode,
             (alarm > 0.02 ? 0.16 + 0.42 * alarm * (0.45 + 0.55 * urgent)
                           : 0) * master, 2.6),
            ("fire", fireNode,
             0.55 * clamp01(fireLevel) * master, 2.2),
        ]
        for (name, node, target, rate) in targets {
            let current = ambienceVolumes[name] ?? 0
            let next = current + (target - current) * min(1, dt * rate)
            ambienceVolumes[name] = next
            node.volume = next
        }
        // Le cœur de la tension accélère avec l'urgence du chrono.
        tensionPitch.rate = alarm > 0.02 ? 0.92 + 0.40 * urgent : 1.0
        // La musique s'efface sous l'alarme et la nuit.
        if musicPlaying {
            let musicTarget: Float = (alarm > 0.5 ? 0.045
                : (daylight < 0.3 ? 0.085 : 0.15))
                * (1 - inside * 0.35) * master
            musicVolume += (musicTarget - musicVolume) * min(1, dt * 1.6)
            musicNode.volume = musicVolume
        }
    }

    // MARK: - Génération des tampons

    /// Bruit déterministe (LCG) : mêmes sons à chaque lancement, pas de hasard système.
    private struct NoiseGenerator {
        private var state: UInt32

        init(seed: UInt32) {
            state = seed == 0 ? 0x1234_5678 : seed
        }

        /// Valeur pseudo-aléatoire dans [-1, 1].
        mutating func next() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            let value = Float(state >> 9) / Float(1 << 23) // [0, 1)
            return value * 2 - 1
        }
    }

    /// Crée un tampon mono et le remplit via `generator(temps, index)`.
    private static func makeBuffer(format: AVAudioFormat,
                                   sampleRate: Double,
                                   duration: Double,
                                   generator: (Double, Int) -> Float) -> AVAudioPCMBuffer? {
        let frameCount = AVAudioFrameCount(max(1, Int(duration * sampleRate)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = frameCount
        for frame in 0..<Int(frameCount) {
            let sample = generator(Double(frame) / sampleRate, frame)
            channel[frame] = max(-1, min(1, sample))
        }
        return buffer
    }

    /// Enveloppe d'attaque très courte + décroissance exponentielle.
    private static func envelope(time: Double, duration: Double, decay: Double) -> Float {
        let attack = min(1.0, time / 0.004)
        let release = exp(-decay * time / max(duration, 0.001))
        return Float(attack * release)
    }

    private static func sine(frequency: Double, time: Double) -> Float {
        Float(sin(2 * Double.pi * frequency * time))
    }

    /// Bruit passé au filtre passe-bas à un pôle (moyenne glissante exponentielle).
    /// `alpha` proche de 0 = très sourd, proche de 1 = bruit blanc.
    private static func filteredNoise(duration: Double,
                                      alpha: @escaping (Double) -> Float,
                                      seed: UInt32) -> (Double, Int) -> Float {
        var noise = NoiseGenerator(seed: seed)
        var smoothed: Float = 0
        return { time, _ in
            let a = max(0.001, min(1, alpha(time)))
            smoothed += a * (noise.next() - smoothed)
            // Compensation approximative de la perte de niveau du filtre.
            let gain = min(4.0, 1.0 / sqrtf(a))
            return smoothed * gain * envelope(time: time, duration: duration, decay: 3.2)
        }
    }

    /// Suite de notes sinusoïdales (avec harmonique douce), chacune décalée.
    private static func noteSequence(_ notes: [(frequency: Double, start: Double, length: Double)])
        -> (Double, Int) -> Float {
        return { time, _ in
            var sample: Float = 0
            for note in notes {
                let local = time - note.start
                guard local >= 0, local < note.length + 0.15 else { continue }
                let env = envelope(time: local, duration: note.length, decay: 2.6)
                sample += (sine(frequency: note.frequency, time: local)
                           + 0.25 * sine(frequency: note.frequency * 2, time: local)) * env
            }
            return sample * 0.55
        }
    }

    private static func makeEffectBuffers(format: AVAudioFormat,
                                          sampleRate: Double) -> [String: AVAudioPCMBuffer] {
        var result: [String: AVAudioPCMBuffer] = [:]

        func add(_ name: String, duration: Double, generator: (Double, Int) -> Float) {
            if let buffer = makeBuffer(format: format, sampleRate: sampleRate,
                                       duration: duration, generator: generator) {
                result[name] = buffer
            }
        }

        // Casse d'un voxel : bruit filtré court, de plus en plus sourd.
        add("break", duration: 0.25,
            generator: filteredNoise(duration: 0.25,
                                     alpha: { time in Float(0.55 * exp(-9 * time) + 0.05) },
                                     seed: 0xB0B0_0001))

        // Explosion : bruit grave long + chute de sinusoïde grave.
        var explosionNoise = NoiseGenerator(seed: 0xB0B0_0002)
        var explosionSmoothed: Float = 0
        add("explosion", duration: 1.2) { time, _ in
            explosionSmoothed += 0.045 * (explosionNoise.next() - explosionSmoothed)
            let env = envelope(time: time, duration: 1.2, decay: 2.4)
            let rumbleFrequency = 85.0 * exp(-1.6 * time) + 28.0
            let rumble = sine(frequency: rumbleFrequency, time: time) * 0.7
            return (explosionSmoothed * 3.2 + rumble) * env
        }

        // Tir de roquette : souffle dont le filtre s'ouvre puis se referme.
        var rocketNoise = NoiseGenerator(seed: 0xB0B0_0003)
        var rocketSmoothed: Float = 0
        add("rocket", duration: 0.7) { time, _ in
            let opening = sin(Double.pi * min(1, time / 0.7)) // 0 → 1 → 0
            let alpha = Float(0.06 + 0.5 * opening)
            rocketSmoothed += alpha * (rocketNoise.next() - rocketSmoothed)
            let env = Float(sin(Double.pi * min(1, time / 0.7)))
            return rocketSmoothed * 1.6 * env
        }

        // Torche / allumage : hiss court, bruit quasi blanc (passe-haut par différence).
        var torchNoise = NoiseGenerator(seed: 0xB0B0_0004)
        var torchPrevious: Float = 0
        add("torch", duration: 0.4) { time, _ in
            let white = torchNoise.next()
            let hiss = white - torchPrevious
            torchPrevious = white
            return hiss * 0.4 * envelope(time: time, duration: 0.4, decay: 2.2)
        }

        // Pose d'un voxel : petit clic sec.
        add("place", duration: 0.07) { time, _ in
            let env = envelope(time: time, duration: 0.07, decay: 5)
            return (sine(frequency: 740, time: time)
                    + 0.4 * sine(frequency: 1_480, time: time)) * 0.5 * env
        }

        // Ramassage : deux notes montantes.
        add("pickup", duration: 0.32,
            generator: noteSequence([(659.25, 0, 0.14), (987.77, 0.11, 0.2)]))

        // Alarme : bip deux tons, environ 0,35 s.
        add("alarm", duration: 0.35) { time, _ in
            let frequency = time < 0.175 ? 880.0 : 659.25
            let local = time < 0.175 ? time : time - 0.175
            let env = envelope(time: local, duration: 0.175, decay: 0.7)
            return (sine(frequency: frequency, time: local)
                    + 0.2 * sine(frequency: frequency * 2, time: local)) * 0.45 * env
        }

        // Clic d'interface.
        add("click", duration: 0.05) { time, _ in
            sine(frequency: 1_250, time: time) * 0.4
                * envelope(time: time, duration: 0.05, decay: 5)
        }

        // Réussite : arpège montant Do – Mi – Sol – Do.
        add("success", duration: 0.75,
            generator: noteSequence([(523.25, 0, 0.22), (659.25, 0.13, 0.22),
                                     (783.99, 0.26, 0.22), (1_046.5, 0.39, 0.34)]))

        // Échec : notes descendantes.
        add("fail", duration: 0.7,
            generator: noteSequence([(392.0, 0, 0.24), (329.63, 0.18, 0.24),
                                     (261.63, 0.36, 0.32)]))

        // Pas : bruit très court et sourd.
        add("step", duration: 0.09,
            generator: filteredNoise(duration: 0.09,
                                     alpha: { _ in 0.07 },
                                     seed: 0xB0B0_0005))

        // Bip aigu court (validation, compte à rebours...).
        add("beep", duration: 0.12) { time, _ in
            sine(frequency: 1_567.98, time: time) * 0.4
                * envelope(time: time, duration: 0.12, decay: 1.6)
        }

        // Souffle de la masse dans l'air : bruit dont le filtre
        // s'ouvre au passage de la tête puis se referme.
        var swingNoise = NoiseGenerator(seed: 0xB0B0_0006)
        var swingSmoothed: Float = 0
        add("swing", duration: 0.24) { time, _ in
            let opening = sin(Double.pi * min(1, time / 0.24))
            let alpha = Float(0.05 + 0.45 * opening)
            swingSmoothed += alpha * (swingNoise.next() - swingSmoothed)
            return swingSmoothed * 1.5 * Float(opening)
        }

        // Clang métallique (masse sur métal/or) : partiels
        // inharmoniques qui décroissent vite, plus un choc bref.
        var clangNoise = NoiseGenerator(seed: 0xB0B0_0007)
        add("clang", duration: 0.45) { time, _ in
            let env = envelope(time: time, duration: 0.45, decay: 4.5)
            let partials = sine(frequency: 1_244, time: time) * 0.45
                + sine(frequency: 1_867, time: time) * 0.32
                + sine(frequency: 2_513, time: time) * 0.22
                + sine(frequency: 3_401, time: time) * 0.13
            let tick = clangNoise.next()
                * envelope(time: time, duration: 0.45, decay: 18) * 0.25
            return partials * env + tick
        }

        // Prise en main d'un outil lourd : choc sourd descendant
        // + petit clic mécanique.
        add("equip", duration: 0.18) { time, _ in
            let thockFrequency = 190.0 * exp(-7 * time) + 85.0
            let thock = sine(frequency: thockFrequency, time: time) * 0.65
                * envelope(time: time, duration: 0.18, decay: 3.4)
            let click = sine(frequency: 920, time: time) * 0.22
                * envelope(time: time, duration: 0.18, decay: 14)
            return thock + click
        }

        // Clic à vide (munitions épuisées) : sec, sans résonance.
        add("empty", duration: 0.09) { time, _ in
            (sine(frequency: 2_180, time: time) * 0.35
                + sine(frequency: 720, time: time) * 0.25)
                * envelope(time: time, duration: 0.09, decay: 9)
        }

        // Porte : loquet qui claque, grincement de charnière
        // (sinusoïde glissante + souffle filtré) pendant le
        // pivotement (~0,45 s), puis claquement feutré à l'arrivée
        // contre le mur / dans l'encadrement.
        var doorNoise = NoiseGenerator(seed: 0xB0B0_0008)
        var doorSmoothed: Float = 0
        add("door", duration: 0.55) { time, _ in
            doorSmoothed += 0.10 * (doorNoise.next() - doorSmoothed)
            let latch = sine(frequency: 1_640, time: time) * 0.30
                * envelope(time: time, duration: 0.55, decay: 16)
            // Grincement : fréquence qui monte puis redescend.
            let creakPhase = min(1, max(0, (time - 0.03) / 0.40))
            let creakFreq = 320.0 + 260.0 * sin(Double.pi * creakPhase)
            let creakEnv = Float(sin(Double.pi * creakPhase)) * 0.16
            let creak = sine(frequency: creakFreq, time: time)
                * creakEnv
            let breath = doorSmoothed * 0.55
                * Float(sin(Double.pi * creakPhase))
            // Claquement final vers 0,45 s : choc grave bref.
            var thud: Float = 0
            if time >= 0.44 {
                let local = time - 0.44
                thud = sine(frequency: 130, time: local) * 0.55
                    * envelope(time: local, duration: 0.11, decay: 6)
                    + doorNoise.next() * 0.18
                    * envelope(time: local, duration: 0.11, decay: 12)
            }
            return latch + creak + breath + thud
        }

        // Moteur : grondement grave rejoué en boucle courte par le
        // contrôleur, volume selon gaz/vitesse.
        add("engine", duration: 0.30) { time, _ in
            let f = 55.0 + 18.0 * sin(Double.pi * 2 * time / 0.30)
            return (sine(frequency: f, time: time) * 0.55
                    + sine(frequency: f * 2.02, time: time) * 0.25
                    + sine(frequency: f * 3.01, time: time) * 0.12)
                * Float(0.75 + 0.25 * sin(Double.pi * 2 * time / 0.30))
        }

        // Crash véhicule : choc métallique + verre + tôle froissée.
        var crashNoise = NoiseGenerator(seed: 0xB0B0_0009)
        var crashSmoothed: Float = 0
        add("crash", duration: 0.55) { time, _ in
            crashSmoothed += 0.10 * (crashNoise.next() - crashSmoothed)
            let env = envelope(time: time, duration: 0.55, decay: 5.5)
            let metal = sine(frequency: 180, time: time) * 0.45
                + sine(frequency: 920, time: time) * 0.16
                + sine(frequency: 2_100, time: time) * 0.10
            return (crashSmoothed * 2.4 + metal) * env
        }

        // Armement de la charge : double bip électronique.
        add("arm", duration: 0.30,
            generator: noteSequence([(1_567.98, 0, 0.09),
                                     (1_567.98, 0.13, 0.12)]))

        var gunNoise = NoiseGenerator(seed: 0xB0B0_0010)
        var gunSmoothed: Float = 0
        add("gunshot", duration: 0.28) { time, _ in
            gunSmoothed += 0.55 * (gunNoise.next() - gunSmoothed)
            let thump = sine(frequency: 150 * exp(-18 * time) + 55,
                             time: time) * 0.8
            return (gunSmoothed * 2.2 + thump)
                * envelope(time: time, duration: 0.28, decay: 7)
        }
        var heavyNoise = NoiseGenerator(seed: 0xB0B0_0011)
        var heavySmoothed: Float = 0
        add("gunshot-heavy", duration: 0.45) { time, _ in
            heavySmoothed += 0.35 * (heavyNoise.next() - heavySmoothed)
            let thump = sine(frequency: 110 * exp(-12 * time) + 42,
                             time: time) * 1.0
            return (heavySmoothed * 2.6 + thump)
                * envelope(time: time, duration: 0.45, decay: 5)
        }
        var knifeNoise = NoiseGenerator(seed: 0xB0B0_0012)
        var knifePrev: Float = 0
        add("knife", duration: 0.18) { time, _ in
            let white = knifeNoise.next()
            let hiss = white - knifePrev
            knifePrev = white
            let opening = Float(sin(Double.pi * min(1, time / 0.18)))
            return hiss * 0.55 * opening
        }
        add("reload", duration: 0.35,
            generator: noteSequence([(720, 0, 0.06), (480, 0.12, 0.06),
                                     (980, 0.24, 0.08)]))
        // Éclaboussure : bruit filtré descendant + gouttes.
        var splashNoise = NoiseGenerator(seed: 0xB0B0_0013)
        var splashSmoothed: Float = 0
        add("splash", duration: 0.45) { time, _ in
            splashSmoothed += 0.22 * (splashNoise.next() - splashSmoothed)
            let env = envelope(time: time, duration: 0.45, decay: 6)
            let drops = sine(frequency: 900 - time * 900, time: time)
                * 0.12
            return (splashSmoothed * 2.0 + drops) * env
        }
        add("hurt", duration: 0.22) { time, _ in
            sine(frequency: 240 * exp(-6 * time) + 120, time: time)
                * 0.55 * envelope(time: time, duration: 0.22, decay: 4)
        }

        return result
    }

    /// Boucle musicale d'environ 16 s : Am – F – C – G, 4 s par accord.
    /// Arpèges sinusoïdaux calmes + basse ronde, pensée pour boucler sans couture
    /// (chaque note décroît avant la fin de la boucle).
    private static func makeMusicBuffer(format: AVAudioFormat,
                                        sampleRate: Double) -> AVAudioPCMBuffer? {
        // (basse, notes de l'arpège : fondamentale, tierce, quinte, octave)
        let chords: [(bass: Double, notes: [Double])] = [
            (110.00, [220.00, 261.63, 329.63, 440.00]), // Am
            (87.31, [174.61, 220.00, 261.63, 349.23]),  // F
            (65.41, [261.63, 329.63, 392.00, 523.25]),  // C
            (98.00, [196.00, 246.94, 293.66, 392.00]),  // G
        ]
        let barDuration = 4.0
        let totalDuration = barDuration * Double(chords.count) // 16 s
        let pattern = [0, 1, 2, 1, 0, 1, 2, 3] // 8 croches par mesure

        return makeBuffer(format: format, sampleRate: sampleRate,
                          duration: totalDuration) { time, _ in
            let bar = min(chords.count - 1, Int(time / barDuration))
            let chord = chords[bar]
            let barTime = time - Double(bar) * barDuration
            var sample: Float = 0

            // Basse : fondamentale tenue sur la mesure, attaque douce.
            let bassEnv = Float(min(1, barTime / 0.08) * exp(-0.55 * barTime))
            sample += (sine(frequency: chord.bass, time: barTime)
                       + 0.35 * sine(frequency: chord.bass * 2, time: barTime)) * 0.34 * bassEnv

            // Arpège : une note toutes les 0,5 s, décroissance lente.
            let stepDuration = barDuration / Double(pattern.count)
            let step = min(pattern.count - 1, Int(barTime / stepDuration))
            // Inclure la note précédente pour un fondu naturel entre notes.
            for offset in [0, -1] {
                let index = step + offset
                guard index >= 0 else { continue }
                let noteStart = Double(index) * stepDuration
                let local = barTime - noteStart
                guard local >= 0, local < 1.6 else { continue }
                let frequency = chord.notes[pattern[index]]
                let env = Float(min(1, local / 0.02) * exp(-2.4 * local))
                sample += (sine(frequency: frequency, time: local)
                           + 0.22 * sine(frequency: frequency * 2, time: local)) * 0.30 * env
            }

            return sample
        }
    }

    /// Boucle sans couture : le générateur est appelé séquentiellement
    /// (il peut garder un état de filtre), puis la queue est fondue
    /// avec la tête en fondu croisé — le raccord retombe sur des
    /// échantillons adjacents du signal d'origine, sans clic.
    private static func makeLoopBuffer(format: AVAudioFormat,
                                       sampleRate: Double,
                                       duration: Double,
                                       fade: Double,
                                       generator: (Double, Int) -> Float)
        -> AVAudioPCMBuffer? {
        let frameCount = max(1, Int(duration * sampleRate))
        let fadeCount = min(frameCount / 2, Int(fade * sampleRate))
        var raw = [Float](repeating: 0, count: frameCount)
        for frame in 0..<frameCount {
            raw[frame] = generator(Double(frame) / sampleRate, frame)
        }
        if fadeCount > 0 {
            for i in 0..<fadeCount {
                let w = Float(i) / Float(fadeCount)
                let tail = frameCount - fadeCount + i
                raw[tail] = raw[tail] * (1 - w) + raw[i] * w
            }
        }
        guard let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(frameCount)),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        for frame in 0..<frameCount {
            channel[frame] = max(-1, min(1, raw[frame]))
        }
        return buffer
    }

    /// Rafale de vent périodique (cycles entiers sur la boucle, donc
    /// raccord invisible) : 0 = calme, 1 = rafale.
    private static func gust(time: Double, duration: Double,
                             cycles: Double, phase: Double) -> Double {
        let base = 0.5 + 0.5 * sin(2 * Double.pi * cycles * time / duration
                                   + phase
                                   + 1.2 * sin(2 * Double.pi * time / duration))
        return base * base
    }

    /// Les cinq couches d'ambiance. Aucun asset : bruit filtré,
    /// sinusoïdes modulées, événements déterministes (LCG).
    private static func makeAmbienceBuffers(format: AVAudioFormat,
                                            sampleRate: Double)
        -> [String: AVAudioPCMBuffer] {
        var result: [String: AVAudioPCMBuffer] = [:]

        // --- Jour : vent dans les arbres du domaine, feuilles,
        // oiseaux lointains. Boucle 10 s.
        let birdEvents: [(start: Double, base: Double, syllables: Int)] = [
            (1.9, 3_150, 3), (3.2, 2_720, 2), (4.7, 3_580, 4),
            (6.1, 2_940, 2), (7.6, 3_340, 3), (8.9, 2_610, 2),
        ]
        var dayNoise = NoiseGenerator(seed: 0xA0B0_0001)
        var daySmoothed: Float = 0
        var dayPrevious: Float = 0
        result["day"] = makeLoopBuffer(format: format, sampleRate: sampleRate,
                                       duration: 10, fade: 1.5) { time, _ in
            let g = gust(time: time, duration: 10, cycles: 2, phase: 1.3)
            let alpha = Float(0.018 + 0.055 * g)
            let white = dayNoise.next()
            daySmoothed += alpha * (white - daySmoothed)
            let wind = daySmoothed * (0.55 / sqrtf(alpha))
                * Float(0.10 + 0.20 * g)
            // Feuilles : bruit aigu qui suit les rafales.
            let rustleEnv = pow(max(0, sin(2 * Double.pi * 3 * time / 10 + 2.0)), 3)
            let leaves = (white - dayPrevious) * 0.028 * Float(rustleEnv)
            dayPrevious = white
            // Oiseaux : syllabes FM courtes, très en retrait.
            var birds: Float = 0
            for event in birdEvents {
                let local = time - event.start
                guard local >= 0 else { continue }
                let syllable = Int(local / 0.14)
                guard syllable < event.syllables else { continue }
                let inSyllable = local - Double(syllable) * 0.14
                guard inSyllable < 0.09 else { continue }
                let env = sin(Double.pi * inSyllable / 0.09)
                birds += Float(sin(2 * Double.pi * event.base * time
                                   + 2.4 * sin(2 * Double.pi * 26 * inSyllable))
                               * env * env) * 0.040
            }
            return wind + leaves + birds
        }

        // --- Nuit : vent feutré, grillons, chouette lointaine.
        var nightNoise = NoiseGenerator(seed: 0xA0B0_0002)
        var nightSmoothed: Float = 0
        result["night"] = makeLoopBuffer(format: format, sampleRate: sampleRate,
                                         duration: 10, fade: 1.5) { time, _ in
            let g = gust(time: time, duration: 10, cycles: 1, phase: 4.0)
            let alpha = Float(0.012 + 0.030 * g)
            nightSmoothed += alpha * (nightNoise.next() - nightSmoothed)
            let wind = nightSmoothed * (0.55 / sqrtf(alpha))
                * Float(0.07 + 0.11 * g)
            // Deux grillons qui se répondent, portes lentes opposées.
            let gateA = pow(0.5 + 0.5 * sin(2 * Double.pi * 2 * time / 10), 2)
            let gateB = pow(0.5 - 0.5 * sin(2 * Double.pi * 2 * time / 10), 2)
            let pulseA = pow(max(0, sin(2 * Double.pi * 13 * time)), 6)
            let pulseB = pow(max(0, sin(2 * Double.pi * 11 * time + 1.7)), 6)
            let crickets = Float(sin(2 * Double.pi * 4_300 * time)
                                 * pulseA * gateA
                                 + sin(2 * Double.pi * 5_100 * time)
                                 * pulseB * gateB) * 0.013
            // Chouette : deux hou-hou graves et lointains.
            var owl: Float = 0
            for start in [3.4, 8.6] {
                let local = time - start
                for hoot in [0.0, 0.48] {
                    let inHoot = local - hoot
                    guard inHoot >= 0, inHoot < 0.34 else { continue }
                    let env = sin(Double.pi * inHoot / 0.34)
                    owl += Float(sin(2 * Double.pi
                                     * (335 - 28 * inHoot) * inHoot)
                                 * env * env) * 0.045
                }
            }
            return wind + crickets + owl
        }

        // --- Intérieur : tonalité de pièce sourde, l'extérieur ne
        // traverse presque plus. Boucle 6 s.
        var roomNoise = NoiseGenerator(seed: 0xA0B0_0003)
        var roomSmoothed: Float = 0
        result["interior"] = makeLoopBuffer(format: format,
                                            sampleRate: sampleRate,
                                            duration: 6, fade: 1.0) { time, _ in
            roomSmoothed += 0.008 * (roomNoise.next() - roomSmoothed)
            let room = roomSmoothed * 2.6
            let hum = sine(frequency: 50, time: time) * 0.006
                + sine(frequency: 100, time: time) * 0.003
            return room + hum
        }

        // --- Tension d'alarme : bourdon mineur (La – Mi – Si bémol
        // qui frotte) + cœur grave. Le TimePitch accélère le tout
        // quand le chrono s'épuise. Boucle 8 s, 8 battements.
        result["tension"] = makeLoopBuffer(format: format,
                                           sampleRate: sampleRate,
                                           duration: 8, fade: 0.4) { time, _ in
            let tremolo = Float(0.82 + 0.18
                                * sin(2 * Double.pi * 4 * time / 8))
            let drone = (sine(frequency: 55, time: time) * 0.30
                         + sine(frequency: 82.41, time: time) * 0.17
                         + sine(frequency: 110, time: time) * 0.11
                         + sine(frequency: 116.54, time: time) * 0.045)
                * tremolo
            var heart: Float = 0
            let beat = time.truncatingRemainder(dividingBy: 1.0)
            heart += Float(sin(2 * Double.pi * (58 - 20 * beat) * beat)
                           * exp(-17 * beat)) * 0.42
            let echo = (time - 0.22).truncatingRemainder(dividingBy: 1.0)
            if echo >= 0 {
                heart += Float(sin(2 * Double.pi * (54 - 18 * echo) * echo)
                               * exp(-19 * echo)) * 0.26
            }
            return drone + heart
        }

        // --- Feu de proximité : grondement sourd + crépitements
        // aléatoires déterministes. Boucle 4 s.
        var popSeed = NoiseGenerator(seed: 0xA0B0_0004)
        var pops: [(start: Double, amp: Float)] = []
        for _ in 0..<70 {
            let start = Double(popSeed.next() * 0.5 + 0.5) * 3.9
            let amp = Float(popSeed.next() * 0.5 + 0.5) * 0.4 + 0.12
            pops.append((start: start, amp: amp))
        }
        pops.sort { $0.start < $1.start }
        var fireNoise = NoiseGenerator(seed: 0xA0B0_0005)
        var fireSmoothed: Float = 0
        var firePrevious: Float = 0
        var nextPop = 0
        var activePops: [(start: Double, amp: Float)] = []
        result["fire"] = makeLoopBuffer(format: format, sampleRate: sampleRate,
                                        duration: 4, fade: 0.8) { time, _ in
            let white = fireNoise.next()
            fireSmoothed += 0.06 * (white - fireSmoothed)
            let rumble = fireSmoothed * 1.15
            while nextPop < pops.count && pops[nextPop].start <= time {
                activePops.append(pops[nextPop])
                nextPop += 1
            }
            var crackle: Float = 0
            activePops.removeAll { time - $0.start > 0.06 }
            for pop in activePops {
                let local = time - pop.start
                crackle += (white - firePrevious) * pop.amp
                    * Float(exp(-85 * local))
            }
            firePrevious = white
            return rumble + crackle
        }

        return result
    }
}
