import AVFoundation
import Foundation

/// Moteur audio 100 % procédural : aucun asset sonore, tous les tampons
/// sont générés en code au démarrage (bruit filtré, sinusoïdes, arpèges).
///
/// - Catégorie `.ambient` : respecte le commutateur silencieux et se mixe
///   avec l'audio des autres apps.
/// - Un pool de 8 nœuds pour les effets, un nœud dédié pour la musique
///   (boucle d'environ 16 s, progression Am – F – C – G, volume bas).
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
    private var nextNodeIndex = 0
    private var started = false
    private var nodesAttached = false
    private var musicPlaying = false

    /// Tampons d'effets pré-générés, indexés par nom.
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var musicBuffer: AVAudioPCMBuffer?

    // MARK: - Cycle de vie

    init() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return
        }
        self.format = format
        buffers = Self.makeEffectBuffers(format: format, sampleRate: sampleRate)
        musicBuffer = Self.makeMusicBuffer(format: format, sampleRate: sampleRate)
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
        musicNode.volume = 0.15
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
}
