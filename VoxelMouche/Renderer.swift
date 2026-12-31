import Foundation
import Metal
import MetalKit
import simd
import UIKit

// MARK: - Structures GPU (layout identique à Shaders.metal)

/// Uniforms partagés Swift/MSL : que des float4 et un float4x4,
/// alignement 16 des deux côtés, même ordre de champs.
private struct VMUniforms {
    var cameraPosTime: SIMD4<Float> = .zero       // xyz caméra (m), w temps
    var camRightTan: SIMD4<Float> = .zero         // xyz right, w tan(fovY/2)
    var camUpAspect: SIMD4<Float> = .zero         // xyz up, w aspect
    var camForwardDaylight: SIMD4<Float> = .zero  // xyz forward, w daylight
    var sunDirAlarm: SIMD4<Float> = .zero         // xyz vers le soleil, w alarme
    var viewportNearFar: SIMD4<Float> = .zero     // w,h drawable, near, far
    var gridDims: SIMD4<Float> = .zero            // W,H,D voxels, voxelSize
    var misc: SIMD4<Float> = .zero                // x = nb lumières de feu,
                                                  // y = distance de vue (m),
                                                  // z = distance d'ombre (m),
                                                  // w = palier qualité 0/1/2
    var atlasDims: SIMD4<Float> = .zero           // tuiles x,z, couches, sol y
    var viewProj: simd_float4x4 = matrix_identity_float4x4
}

private struct VMRecipeGPU {
    var a: SIMD4<UInt32> = .zero // kind, fill, surface, overlay
    var b: SIMD4<UInt32> = .zero // topLocal+1, rect x0/x1, rect z0/z1
    var c: SIMD4<UInt32> = .zero // kind 2 couches y0..7 packées
    var d: SIMD4<UInt32> = .zero // kind 2 couches y8..15 packées
}

private struct VMBoxInstanceGPU {
    var model: simd_float4x4 = matrix_identity_float4x4
    var color: SIMD4<Float> = SIMD4(1, 1, 1, 1)
    var params: SIMD4<Float> = .zero  // x = émissif, y = 1 si viewmodel
}

private struct VMParticleGPU {
    var posSize: SIMD4<Float> = .zero  // xyz position (m), w taille (m)
    var color: SIMD4<Float> = SIMD4(1, 1, 1, 1)
}

private struct VMConeVertexGPU {
    var position: SIMD4<Float> = SIMD4(0, 0, 0, 1)
    var color: SIMD4<Float> = SIMD4(1, 1, 1, 1)
}

// MARK: - Renderer

/// Rendu Metal de VoxelMouche. N'est PAS le delegate du MTKView :
/// le contrôleur possède la vue et appelle render(...) depuis draw(in:).
///
/// Le monde voxel vit dans une texture 3D r8Uint lue en ray-marching DDA
/// par le fragment shader. Axes de la texture : (width=X, height=Z,
/// depth=Y), parce que la grille CPU est indexée (y*depth+z)*width+x —
/// c'est le seul ordre pour lequel un blit buffer->texture correspond
/// directement à l'ordre mémoire de la grille. Le shader lit donc
/// tex.read(uint3(x, z, y)).
///
/// Deux textures d'occupation r8Uint (briques 8^3, super-briques 32^3,
/// mêmes axes) permettent au shader de sauter le vide d'un coup :
/// sans elles, une carte de 70 m coûterait des centaines de pas DDA
/// par pixel dans le ciel. Elles sont dérivées des compteurs CPU du
/// monde et ré-uploadées uniquement pour les zones sales.
///
/// Qualité adaptative : le temps GPU réel de chaque frame (timestamps
/// du command buffer) ajuste un palier qui borne la distance de vue,
/// la distance d'ombre et le plafond de particules. L'A15 démarre au
/// palier haut, l'A13 de l'iPad 9 au palier moyen ; les deux peuvent
/// monter ou descendre selon la charge mesurée, pas selon un modèle
/// d'appareil codé en dur.
final class Renderer {

    // Capacités des buffers dynamiques préalloués (par frame en vol).
    private static let maxBoxes = 6144  // véhicules voxel fusionnés inclus
    private static let maxViewmodelBoxes = 128
    private static let maxParticles = 8192
    private static let maxConeVertices = 8192
    private static let maxFireLights = 8
    private static let framesInFlight = 3
    private static let nearZ: Float = 0.05
    /// Plan far de projection ; la distance de vue effective (palier
    /// qualité) est toujours inférieure ou égale.
    private static let farZ: Float = 220
    /// Distances de vue / d'ombre par palier qualité (0 bas, 1 moyen,
    /// 2 haut). Le fog du shader se referme exactement à la distance
    /// de vue, donc aucun bord de monde visible quand elle baisse.
    private static let viewDistances: [Float] = [56, 76, 104]
    private static let shadowDistances: [Float] = [10, 13, 16]
    private static let particleCaps = [4096, 6144, 8192]

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let world: World
    private var atlasTexture: MTLTexture
    private let indexTexture: MTLTexture
    private(set) var atlasCapacityBricks = 0
    /// Copie d'atlas en attente d'encodage réussi : jamais perdue
    /// si un staging ou l'encodeur blit échoue une frame.
    private var pendingAtlasCopy: (MTLTexture, Int)? = nil
    private var recipeCapacity = 0
    private var recipeBuffer: MTLBuffer

    private let raymarchPipeline: MTLRenderPipelineState
    private let boxPipeline: MTLRenderPipelineState
    private let particlePipeline: MTLRenderPipelineState
    private let conePipeline: MTLRenderPipelineState

    private let depthAlwaysWrite: MTLDepthStencilState
    private let depthLessEqualWrite: MTLDepthStencilState
    private let depthLessEqualNoWrite: MTLDepthStencilState
    private let depthAlwaysNoWrite: MTLDepthStencilState

    private let boxBuffer: MTLBuffer
    private let viewmodelBuffer: MTLBuffer
    private let particleBuffer: MTLBuffer
    private let coneBuffer: MTLBuffer

    private let inFlightSemaphore = DispatchSemaphore(value: Renderer.framesInFlight)
    private var frameIndex = 0
    private var frameCount = 0

    /// Palier qualité adaptatif, lu/écrit sous verrou (le handler de
    /// complétion GPU tourne sur une autre file).
    private let qualityLock = NSLock()
    private var qualityTier = 1
    private var gpuTimeEMA: Double = 1.0 / 60.0
    private var lastTierChangeFrame = 0
    /// Palier forcé par le menu dev (-1 = adaptatif automatique).
    private var forcedTier = -1

    init?(mtkView: MTKView, world: World) {
        guard let device = mtkView.device ?? MTLCreateSystemDefaultDevice() else {
            return nil
        }
        if mtkView.device == nil {
            mtkView.device = device
        }
        guard let commandQueue = device.makeCommandQueue() else { return nil }
        guard let library = device.makeDefaultLibrary() else { return nil }
        guard let raymarchVertex = library.makeFunction(name: "raymarchVertex"),
              let raymarchFragment = library.makeFunction(name: "raymarchFragment"),
              let boxVertex = library.makeFunction(name: "boxVertex"),
              let boxFragment = library.makeFunction(name: "boxFragment"),
              let particleVertex = library.makeFunction(name: "particleVertex"),
              let particleFragment = library.makeFunction(name: "particleFragment"),
              let coneVertex = library.makeFunction(name: "coneVertex"),
              let coneFragment = library.makeFunction(name: "coneFragment") else {
            return nil
        }

        let colorFormat = mtkView.colorPixelFormat
        let depthFormat = mtkView.depthStencilPixelFormat
        guard let raymarchPipeline = Renderer.makePipeline(
                device: device, vertex: raymarchVertex, fragment: raymarchFragment,
                colorFormat: colorFormat, depthFormat: depthFormat, blend: false),
              let boxPipeline = Renderer.makePipeline(
                device: device, vertex: boxVertex, fragment: boxFragment,
                colorFormat: colorFormat, depthFormat: depthFormat, blend: true),
              let particlePipeline = Renderer.makePipeline(
                device: device, vertex: particleVertex, fragment: particleFragment,
                colorFormat: colorFormat, depthFormat: depthFormat, blend: true),
              let conePipeline = Renderer.makePipeline(
                device: device, vertex: coneVertex, fragment: coneFragment,
                colorFormat: colorFormat, depthFormat: depthFormat, blend: true) else {
            return nil
        }

        guard let depthAlwaysWrite = Renderer.makeDepthState(
                device: device, compare: .always, write: true),
              let depthLessEqualWrite = Renderer.makeDepthState(
                device: device, compare: .lessEqual, write: true),
              let depthLessEqualNoWrite = Renderer.makeDepthState(
                device: device, compare: .lessEqual, write: false),
              let depthAlwaysNoWrite = Renderer.makeDepthState(
                device: device, compare: .always, write: false) else {
            return nil
        }

        // Atlas de briques 16^3 : tuiles 32 x 16 par couche,
        // capacité par paliers selon les briques allouées.
        let initialCapacity = Renderer.atlasCapacity(
            forAllocated: max(world.allocatedBrickCount,
                              world.maxAllocatedSlot + 1))
        guard let atlasTexture = Renderer.makeAtlasTexture(
                device: device, capacityBricks: initialCapacity)
        else { return nil }
        // Index de briques r16Uint (X, Z, Y) : 0 vide,
        // 1...6000 slot atlas, 8192+recette sentinelle.
        let indexDesc = MTLTextureDescriptor()
        indexDesc.textureType = .type3D
        indexDesc.pixelFormat = .r16Uint
        indexDesc.width = World.brickWidth
        indexDesc.height = World.brickDepth
        indexDesc.depth = World.brickHeight
        indexDesc.mipmapLevelCount = 1
        indexDesc.usage = [.shaderRead, .shaderWrite]
        indexDesc.storageMode = .private
        guard let indexTexture = device.makeTexture(descriptor: indexDesc)
        else { return nil }
        let recipeCapacity = max(64, world.recipes.count)
        guard let recipeBuffer = device.makeBuffer(
                length: recipeCapacity * MemoryLayout<VMRecipeGPU>.stride,
                options: .storageModeShared) else { return nil }

        // Buffers dynamiques préalloués, un jeu par frame en vol.
        guard let boxBuffer = Renderer.makeDynamicBuffer(
                device: device, elementStride: MemoryLayout<VMBoxInstanceGPU>.stride,
                maxElements: Renderer.maxBoxes),
              let viewmodelBuffer = Renderer.makeDynamicBuffer(
                device: device, elementStride: MemoryLayout<VMBoxInstanceGPU>.stride,
                maxElements: Renderer.maxViewmodelBoxes),
              let particleBuffer = Renderer.makeDynamicBuffer(
                device: device, elementStride: MemoryLayout<VMParticleGPU>.stride,
                maxElements: Renderer.maxParticles),
              let coneBuffer = Renderer.makeDynamicBuffer(
                device: device, elementStride: MemoryLayout<VMConeVertexGPU>.stride,
                maxElements: Renderer.maxConeVertices) else {
            return nil
        }

        // Upload initial : atlas, index, recettes.
        self.atlasCapacityBricks = initialCapacity
        self.recipeCapacity = recipeCapacity
        self.device = device
        self.commandQueue = commandQueue
        self.world = world
        self.atlasTexture = atlasTexture
        self.indexTexture = indexTexture
        self.recipeBuffer = recipeBuffer
        // A15 (Apple8) et plus : palier haut d'emblée. A13/A14 :
        // palier moyen, l'adaptation mesurée fera le reste.
        self.qualityTier = device.supportsFamily(.apple8) ? 2 : 1
        self.raymarchPipeline = raymarchPipeline
        self.boxPipeline = boxPipeline
        self.particlePipeline = particlePipeline
        self.conePipeline = conePipeline
        self.depthAlwaysWrite = depthAlwaysWrite
        self.depthLessEqualWrite = depthLessEqualWrite
        self.depthLessEqualNoWrite = depthLessEqualNoWrite
        self.depthAlwaysNoWrite = depthAlwaysNoWrite
        self.boxBuffer = boxBuffer
        self.viewmodelBuffer = viewmodelBuffer
        self.particleBuffer = particleBuffer
        self.coneBuffer = coneBuffer
    }

    /// Plafond de particules du palier qualité courant. Le
    /// contrôleur s'en sert pour dimensionner ses émissions
    /// (fumée, braises, poussière, motes) et son plafond CPU :
    /// la qualité adaptative mesurée pilote donc aussi la matière,
    /// pas seulement la distance de vue.
    /// Statistiques pour le menu dev : palier courant, distance de
    /// vue, temps GPU mesuré (EMA du command buffer).
    var devStats: (tier: Int, forcedTier: Int, viewDistance: Float,
                   gpuMs: Double) {
        qualityLock.lock()
        let tier = qualityTier
        let forced = forcedTier
        let gpu = gpuTimeEMA
        qualityLock.unlock()
        return (tier, forced, Renderer.viewDistances[tier], gpu * 1000)
    }

    /// Force un palier qualité (menu dev) ; -1 rend la main à
    /// l'adaptation automatique mesurée.
    func setForcedTier(_ tier: Int) {
        qualityLock.lock()
        forcedTier = tier
        if tier >= 0 { qualityTier = min(2, max(0, tier)) }
        qualityLock.unlock()
    }

    var particleCap: Int {
        qualityLock.lock()
        let tier = qualityTier
        qualityLock.unlock()
        return Renderer.particleCaps[tier]
    }

    /// Déchargement GPU entre deux maps campagne : draine les
    /// frames en vol, mais garde atlas et recettes à leur
    /// capacité max atteinte. Rétrécir puis regrossir coûtait
    /// une copie + un ré-upload complet à chaque transition.
    func unloadWorldGPU() {
        for _ in 0..<Renderer.framesInFlight {
            inFlightSemaphore.wait()
        }
        pendingAtlasCopy = nil
        for _ in 0..<Renderer.framesInFlight {
            inFlightSemaphore.signal()
        }
    }

    // MARK: - Rendu d'une frame

    func render(in view: MTKView, params: RenderParams, particles: [Particle],
                boxes: [BoxInstance], cones: [ConeMesh],
                viewmodel: [BoxInstance], fireLights: [SIMD4<Float>]) {
        guard let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable else {
            return
        }
        let drawableWidth = Float(view.drawableSize.width)
        let drawableHeight = Float(view.drawableSize.height)
        guard drawableWidth > 0, drawableHeight > 0 else { return }

        inFlightSemaphore.wait()
        frameIndex = (frameIndex + 1) % Renderer.framesInFlight
        let slot = frameIndex

        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            inFlightSemaphore.signal()
            return
        }

        // Upload de la zone modifiée du monde, avant la passe de rendu.
        encodeDirtyUpload(in: commandBuffer)

        // Base caméra.
        let forward = Renderer.normalizedOr(
            forwardVector(yaw: params.yaw, pitch: params.pitch),
            fallback: SIMD3(0, 0, -1))
        var rightRaw = cross(forward, SIMD3<Float>(0, 1, 0))
        if dot(rightRaw, rightRaw) < 1e-6 {
            // Pitch extrême : right déduit du yaw seul.
            rightRaw = SIMD3(cos(params.yaw), 0, sin(params.yaw))
        }
        let right = Renderer.normalizedOr(rightRaw, fallback: SIMD3(1, 0, 0))
        let up = cross(right, forward)

        let aspect = drawableWidth / drawableHeight
        let fovY = clampf(params.fovY, 0.1, 2.8)
        let sunDir = Renderer.normalizedOr(params.sunDirection,
                                           fallback: SIMD3(0, 1, 0))

        // Lumières de feu, plafonnées à 8 (au moins un élément pour setBytes).
        var lights: [SIMD4<Float>] = []
        lights.reserveCapacity(Renderer.maxFireLights)
        for light in fireLights.prefix(Renderer.maxFireLights) {
            lights.append(SIMD4(light.x, light.y, light.z, max(light.w, 0)))
        }
        if lights.isEmpty { lights.append(.zero) }

        var uniforms = VMUniforms()
        uniforms.cameraPosTime = SIMD4(params.cameraPos.x, params.cameraPos.y,
                                       params.cameraPos.z, params.time)
        uniforms.camRightTan = SIMD4(right.x, right.y, right.z, tan(fovY * 0.5))
        uniforms.camUpAspect = SIMD4(up.x, up.y, up.z, aspect)
        uniforms.camForwardDaylight = SIMD4(forward.x, forward.y, forward.z,
                                            clampf(params.daylight, 0, 1))
        uniforms.sunDirAlarm = SIMD4(sunDir.x, sunDir.y, sunDir.z,
                                     params.alarmActive ? 1 : 0)
        uniforms.viewportNearFar = SIMD4(drawableWidth, drawableHeight,
                                         Renderer.nearZ, Renderer.farZ)
        uniforms.gridDims = SIMD4(Float(World.width), Float(World.height),
                                  Float(World.depth), World.voxelSize)
        qualityLock.lock()
        let tier = qualityTier
        qualityLock.unlock()
        frameCount += 1
        uniforms.misc = SIMD4(Float(min(fireLights.count, Renderer.maxFireLights)),
                              Renderer.viewDistances[tier],
                              Renderer.shadowDistances[tier],
                              Float(tier))
        uniforms.atlasDims = SIMD4(Float(World.atlasTilesX),
                                   Float(World.atlasTilesZ),
                                   Float(atlasCapacityBricks
                                         / (World.atlasTilesX
                                            * World.atlasTilesZ)),
                                   Float(World.groundY))
        uniforms.viewProj = Renderer.perspective(fovY: fovY, aspect: aspect,
                                                 near: Renderer.nearZ,
                                                 far: Renderer.farZ)
            * Renderer.viewMatrix(cameraPos: params.cameraPos,
                                  right: right, up: up, forward: forward)

        // Remplissage des buffers dynamiques du slot courant.
        let boxOffset = slot * Renderer.maxBoxes
            * MemoryLayout<VMBoxInstanceGPU>.stride
        let boxCount = fillBoxes(boxes, into: boxBuffer, offset: boxOffset,
                                 maxCount: Renderer.maxBoxes, viewmodelFlag: 0)
        let viewmodelOffset = slot * Renderer.maxViewmodelBoxes
            * MemoryLayout<VMBoxInstanceGPU>.stride
        let viewmodelCount = fillBoxes(viewmodel, into: viewmodelBuffer,
                                       offset: viewmodelOffset,
                                       maxCount: Renderer.maxViewmodelBoxes,
                                       viewmodelFlag: 1)
        let particleOffset = slot * Renderer.maxParticles
            * MemoryLayout<VMParticleGPU>.stride
        let particleCount = fillParticles(particles, offset: particleOffset,
                                          maxCount: Renderer.particleCaps[tier])
        let coneOffset = slot * Renderer.maxConeVertices
            * MemoryLayout<VMConeVertexGPU>.stride
        let coneVertexCount = fillCones(cones, offset: coneOffset)

        guard let encoder = commandBuffer.makeRenderCommandEncoder(
                descriptor: descriptor) else {
            inFlightSemaphore.signal()
            return
        }
        encoder.setCullMode(.none)

        // 1. Ray-marching voxel plein écran (écrit la profondeur).
        encoder.setRenderPipelineState(raymarchPipeline)
        encoder.setDepthStencilState(depthAlwaysWrite)
        encoder.setVertexBytes(&uniforms,
                               length: MemoryLayout<VMUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms,
                                 length: MemoryLayout<VMUniforms>.stride, index: 0)
        lights.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress {
                encoder.setFragmentBytes(base,
                                         length: lights.count
                                             * MemoryLayout<SIMD4<Float>>.stride,
                                         index: 1)
            }
        }
        encoder.setFragmentTexture(atlasTexture, index: 0)
        encoder.setFragmentTexture(indexTexture, index: 1)
        encoder.setFragmentBuffer(recipeBuffer, offset: 0, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // 2. Cônes de vision des caméras.
        if coneVertexCount > 0 {
            encoder.setRenderPipelineState(conePipeline)
            encoder.setDepthStencilState(depthLessEqualNoWrite)
            encoder.setVertexBytes(&uniforms,
                                   length: MemoryLayout<VMUniforms>.stride, index: 0)
            encoder.setVertexBuffer(coneBuffer, offset: coneOffset, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0,
                                   vertexCount: coneVertexCount)
        }

        // 3. Boîtes instanciées du monde.
        if boxCount > 0 {
            encoder.setRenderPipelineState(boxPipeline)
            encoder.setDepthStencilState(depthLessEqualWrite)
            encoder.setVertexBytes(&uniforms,
                                   length: MemoryLayout<VMUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms,
                                     length: MemoryLayout<VMUniforms>.stride, index: 0)
            encoder.setVertexBuffer(boxBuffer, offset: boxOffset, index: 1)
            lights.withUnsafeBufferPointer { buffer in
                if let base = buffer.baseAddress {
                    encoder.setFragmentBytes(base,
                                             length: lights.count
                                                 * MemoryLayout<SIMD4<Float>>.stride,
                                             index: 1)
                }
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36,
                                   instanceCount: boxCount)
        }

        // 4. Particules billboard.
        if particleCount > 0 {
            encoder.setRenderPipelineState(particlePipeline)
            encoder.setDepthStencilState(depthLessEqualNoWrite)
            encoder.setVertexBytes(&uniforms,
                                   length: MemoryLayout<VMUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms,
                                     length: MemoryLayout<VMUniforms>.stride, index: 0)
            encoder.setVertexBuffer(particleBuffer, offset: particleOffset, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                                   instanceCount: particleCount)
        }

        // 5. Viewmodel (outil en main) : toujours visible, dessiné en dernier.
        if viewmodelCount > 0 {
            encoder.setRenderPipelineState(boxPipeline)
            encoder.setDepthStencilState(depthAlwaysNoWrite)
            encoder.setVertexBytes(&uniforms,
                                   length: MemoryLayout<VMUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms,
                                     length: MemoryLayout<VMUniforms>.stride, index: 0)
            encoder.setVertexBuffer(viewmodelBuffer, offset: viewmodelOffset, index: 1)
            lights.withUnsafeBufferPointer { buffer in
                if let base = buffer.baseAddress {
                    encoder.setFragmentBytes(base,
                                             length: lights.count
                                                 * MemoryLayout<SIMD4<Float>>.stride,
                                             index: 1)
                }
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36,
                                   instanceCount: viewmodelCount)
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        let semaphore = inFlightSemaphore
        let lock = qualityLock
        let frame = frameCount
        commandBuffer.addCompletedHandler { [weak self] buffer in
            semaphore.signal()
            guard let self = self else { return }
            let gpuTime = buffer.gpuEndTime - buffer.gpuStartTime
            if gpuTime <= 0 || gpuTime > 0.25 { return }
            lock.lock()
            self.gpuTimeEMA = self.gpuTimeEMA * 0.92 + gpuTime * 0.08
            // Changement de palier au plus toutes les 90 frames, avec
            // hystérésis : descente si la frame GPU dépasse ~19 ms,
            // remontée seulement sous ~10,5 ms.
            if self.forcedTier >= 0 {
                self.qualityTier = self.forcedTier
            } else if frame - self.lastTierChangeFrame >= 90 {
                if self.gpuTimeEMA > 0.019 && self.qualityTier > 0 {
                    self.qualityTier -= 1
                    self.lastTierChangeFrame = frame
                } else if self.gpuTimeEMA < 0.0105 && self.qualityTier < 2 {
                    self.qualityTier += 1
                    self.lastTierChangeFrame = frame
                }
            }
            lock.unlock()
        }
        commandBuffer.commit()
    }

    // MARK: - Upload atlas / index / recettes

    static func atlasCapacity(forAllocated allocated: Int) -> Int {
        let perLayer = World.atlasTilesX * World.atlasTilesZ
        let layers = max(4, min(World.atlasMaxLayers,
                                (allocated + perLayer - 1) / perLayer))
        return layers * perLayer
    }

    private static func makeAtlasTexture(device: MTLDevice,
                                         capacityBricks: Int)
        -> MTLTexture? {
        let layers = capacityBricks
            / (World.atlasTilesX * World.atlasTilesZ)
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .r8Uint
        desc.width = World.atlasTilesX * World.brickSize
        desc.height = World.atlasTilesZ * World.brickSize
        desc.depth = layers * World.brickSize
        desc.mipmapLevelCount = 1
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        return device.makeTexture(descriptor: desc)
    }

    /// Upload des briques sales (4 Kio chacune), de l'index si
    /// nécessaire et des recettes. Invariant central : la
    /// capacité atlas couvre le slot maximal résident, même si
    /// compaction/éviction ont rendu les slots creux. Aucun
    /// dirty n'est effacé sans encodage réussi.
    private func encodeDirtyUpload(in commandBuffer: MTLCommandBuffer) {
        // Recettes d'abord : si le buffer ne peut pas grandir,
        // on ne touche ni atlas ni dirty, retry frame suivante.
        if world.recipes.count > recipeCapacity {
            let capacity = max(world.recipes.count, recipeCapacity * 2)
            guard let buffer = device.makeBuffer(
                    length: capacity
                        * MemoryLayout<VMRecipeGPU>.stride,
                    options: .storageModeShared) else { return }
            recipeBuffer = buffer
            recipeCapacity = capacity
            world.markRecipesDirty()
        }
        // Atlas : croissance par copie GPU. Capacité fondée sur
        // maxAllocatedSlot + 1, pas sur le seul compteur : après
        // éviction, 2 500 briques peuvent vivre aux slots
        // 0...5999 et un atlas de 2 560 rendait les bâtiments
        // invisibles jusqu'au premier dégât.
        let neededCapacity = Renderer.atlasCapacity(
            forAllocated: max(world.allocatedBrickCount,
                              world.maxAllocatedSlot + 1))
        if neededCapacity > atlasCapacityBricks {
            guard let texture = Renderer.makeAtlasTexture(
                    device: device, capacityBricks: neededCapacity)
            else { return }
            let oldCapacity = atlasCapacityBricks
            pendingAtlasCopy = (atlasTexture, oldCapacity)
            atlasTexture = texture
            atlasCapacityBricks = neededCapacity
            // Copie GPU de l'ancien atlas : seuls les slots
            // au-delà de l'ancienne capacité sont ré-uploadés.
            world.markDirtySlots(fromSlot: oldCapacity)
        }
        let recipesDone = world.dirtyRecipes
        let fullIndex = world.dirtyIndex
        // Budget frame borné : chargement 1 024 briques/frame,
        // arrière-plan en jeu budget réduit par le contrôleur.
        // Tri par distance au focus (spawn puis joueur) : la zone
        // proche est complète avant le spawn, le lointain suit
        // sans jamais bloquer le chargement ni le frame.
        let brickBudget = max(64, world.uploadBudgetBricks)
        let focus = world.uploadFocus
        func dist2(_ bi: Int) -> Float {
            let c = world.brickCenterMeters(bi)
            let dx = c.x - focus.x
            let dz = c.z - focus.z
            return dx * dx + dz * dz
        }
        let dirtySorted = world.dirtyBrickIndices
            .filter { world.allocatedSlot($0) != nil }
            .sorted {
                let da = dist2($0), db = dist2($1)
                if da != db { return da < db }
                return $0 < $1
            }
        let dirtyBricks = Array(dirtySorted.prefix(brickBudget))
        let budgeted = Set(dirtyBricks)
        let remainingAllocatedDirty = dirtySorted.dropFirst(
            dirtyBricks.count).contains {
                world.allocatedSlot($0) != nil
            }
        // Index complet dès que la zone proche est dans l'atlas :
        // le sol sentinelle et les bâtiments proches sont
        // visibles au spawn, les slots lointains se remplissent
        // en arrière-plan sous le HLOD. Avant cela, index
        // partiel des seules briques budgétées/non allouées.
        _ = remainingAllocatedDirty
        let publishFullIndex = fullIndex
            && !world.hasPendingNearUpload(radius: 104)
        let dirtyIndexBricks = publishFullIndex
            ? world.dirtyIndexBricks
            : world.dirtyIndexBricks.filter {
                budgeted.contains($0) || world.allocatedSlot($0) == nil
            }
        // Briques allouées sales hors budget frame : leur index
        // est masqué à 0 dans la publication complète, mais
        // elles doivent RESTER en file dirtyIndexBricks pour
        // être republiées quand leur atlas partira. Les effacer
        // ici les rendait invisibles pour toujours (CPU solide,
        // GPU index 0) dans les quartiers lointains.
        let maskedIndexBricks = Set(
            world.dirtyBrickIndices.filter {
                world.allocatedSlot($0) != nil
                    && !budgeted.contains($0)
            })
        if dirtyBricks.isEmpty && !fullIndex && dirtyIndexBricks.isEmpty
            && !recipesDone && pendingAtlasCopy == nil {
            return
        }
        // Stagings alloués avant tout encodage : un échec
        // conserve dirty + copie atlas pour la frame suivante.
        var indexStaging: MTLBuffer? = nil
        var indexCodes: [UInt16] = []
        if publishFullIndex || dirtyIndexBricks.count > 8192 {
            indexCodes = [UInt16](repeating: 0, count: World.brickCount)
            for bi in 0..<World.brickCount {
                // Jamais d'index pointant sur un slot atlas pas
                // encore uploadé : masqué à 0, publié quand son
                // atlas partira (entrée index conservée en file).
                if maskedIndexBricks.contains(bi) {
                    indexCodes[bi] = 0
                } else {
                    indexCodes[bi] = world.gpuIndexCode(bi)
                }
            }
            guard let staging = device.makeBuffer(
                    length: indexCodes.count * 2,
                    options: .storageModeShared) else { return }
            indexStaging = staging
        } else if !dirtyIndexBricks.isEmpty {
            guard let staging = device.makeBuffer(
                    length: dirtyIndexBricks.count * 2,
                    options: .storageModeShared) else { return }
            indexStaging = staging
        }
        let allocatedDirty = dirtyBricks.filter {
            world.allocatedSlot($0) != nil
                && world.allocatedBrickData($0) != nil
        }
        var atlasStaging: MTLBuffer? = nil
        if !allocatedDirty.isEmpty {
            guard let staging = device.makeBuffer(
                    length: allocatedDirty.count
                        * World.brickVoxelCount,
                    options: .storageModeShared) else { return }
            atlasStaging = staging
        }
        guard let blit = commandBuffer.makeBlitCommandEncoder() else {
            return
        }
        if recipesDone {
            let pointer = recipeBuffer.contents()
                .bindMemory(to: VMRecipeGPU.self,
                            capacity: recipeCapacity)
            for i in 0..<recipeCapacity {
                if i < world.recipes.count {
                    let r = world.recipes[i]
                    func packed(_ base: Int) -> UInt32 {
                        var v: UInt32 = 0
                        for k in 0..<4 {
                            let ly = base + k
                            let m = ly < r.layerMats.count
                                ? r.layerMats[ly] : Mat.air
                            v |= UInt32(m) << UInt32(k * 8)
                        }
                        return v
                    }
                    pointer[i] = VMRecipeGPU(
                        a: SIMD4(UInt32(r.kind), UInt32(r.fillMat),
                                 UInt32(r.surfaceMat),
                                 UInt32(r.overlayMat)),
                        b: SIMD4(UInt32(Int(r.topLocal) + 1),
                                 UInt32(r.rectX0) | (UInt32(r.rectX1) << 8),
                                 UInt32(r.rectZ0) | (UInt32(r.rectZ1) << 8),
                                 0),
                        c: SIMD4(packed(0), packed(4), 0, 0),
                        d: SIMD4(packed(8), packed(12), 0, 0))
                } else {
                    pointer[i] = VMRecipeGPU()
                }
            }
        }
        if let (oldAtlas, copyBricks) = pendingAtlasCopy {
            let layers = copyBricks
                / (World.atlasTilesX * World.atlasTilesZ)
            if layers > 0 {
                blit.copy(from: oldAtlas, sourceSlice: 0,
                          sourceLevel: 0,
                          sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                          sourceSize: MTLSize(
                              width: World.atlasTilesX * World.brickSize,
                              height: World.atlasTilesZ * World.brickSize,
                              depth: layers * World.brickSize),
                          to: atlasTexture, destinationSlice: 0,
                          destinationLevel: 0,
                          destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            }
        }
        if let staging = indexStaging {
            if !indexCodes.isEmpty {
                indexCodes.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        staging.contents().copyMemory(
                            from: base, byteCount: indexCodes.count * 2)
                    }
                }
                blit.copy(from: staging, sourceOffset: 0,
                          sourceBytesPerRow: World.brickWidth * 2,
                          sourceBytesPerImage: World.brickWidth
                              * World.brickDepth * 2,
                          sourceSize: MTLSize(width: World.brickWidth,
                                              height: World.brickDepth,
                                              depth: World.brickHeight),
                          to: indexTexture, destinationSlice: 0,
                          destinationLevel: 0,
                          destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            } else {
                let list = Array(dirtyIndexBricks)
                let ptr = staging.contents()
                    .bindMemory(to: UInt16.self, capacity: list.count)
                for (i, bi) in list.enumerated() {
                    ptr[i] = world.gpuIndexCode(bi)
                }
                for (i, bi) in list.enumerated() {
                    let c = world.brickCoords(bi)
                    blit.copy(from: staging, sourceOffset: i * 2,
                              sourceBytesPerRow: 2,
                              sourceBytesPerImage: 2,
                              sourceSize: MTLSize(width: 1, height: 1,
                                                  depth: 1),
                              to: indexTexture, destinationSlice: 0,
                              destinationLevel: 0,
                              destinationOrigin: MTLOrigin(
                                  x: c.0, y: c.2, z: c.1))
                }
            }
        }
        if let staging = atlasStaging {
            var offset = 0
            for bi in allocatedDirty {
                guard let slot = world.allocatedSlot(bi),
                      let data = world.allocatedBrickData(bi)
                else { continue }
                data.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        staging.contents().advanced(by: offset)
                            .copyMemory(from: base,
                                        byteCount: data.count)
                    }
                }
                let perLayer = World.atlasTilesX * World.atlasTilesZ
                let layer = slot / perLayer
                let inLayer = slot % perLayer
                let tileX = inLayer % World.atlasTilesX
                let tileZ = inLayer / World.atlasTilesX
                blit.copy(from: staging, sourceOffset: offset,
                          sourceBytesPerRow: World.brickSize,
                          sourceBytesPerImage: World.brickSize
                              * World.brickSize,
                          sourceSize: MTLSize(width: World.brickSize,
                                              height: World.brickSize,
                                              depth: World.brickSize),
                          to: atlasTexture, destinationSlice: 0,
                          destinationLevel: 0,
                          destinationOrigin: MTLOrigin(
                              x: tileX * World.brickSize,
                              y: tileZ * World.brickSize,
                              z: layer * World.brickSize))
                offset += World.brickVoxelCount
            }
        }
        blit.endEncoding()
        pendingAtlasCopy = nil
        _ = indexStaging
        _ = atlasStaging
        world.clearDirty(
            bricks: Set(dirtyBricks).union(
                world.dirtyBrickIndices.filter {
                    world.allocatedSlot($0) == nil
                }),
                         indexBricks: dirtyIndexBricks
                             .subtracting(maskedIndexBricks),
                         fullIndex: publishFullIndex,
                         recipesDone: recipesDone)
    }

    // MARK: - Remplissage des buffers dynamiques

    private func fillBoxes(_ boxes: [BoxInstance], into buffer: MTLBuffer,
                           offset: Int, maxCount: Int,
                           viewmodelFlag: Float) -> Int {
        let count = min(boxes.count, maxCount)
        guard count > 0 else { return 0 }
        let pointer = buffer.contents().advanced(by: offset)
            .bindMemory(to: VMBoxInstanceGPU.self, capacity: count)
        for i in 0..<count {
            let box = boxes[i]
            var gpu = VMBoxInstanceGPU()
            if let basis = box.basis {
                gpu.model = Renderer.modelMatrix(center: box.center,
                                                 size: box.size, basis: basis)
            } else {
                gpu.model = Renderer.modelMatrix(center: box.center, size: box.size,
                                                 yaw: box.yaw, pitch: box.pitch)
            }
            gpu.color = box.color
            // params.z = matériau texturé (-1 = couleur unie),
            // params.w = graine du motif (stable par morceau).
            gpu.params = SIMD4(box.emissive, viewmodelFlag,
                               box.textureMaterial, box.textureSeed)
            pointer[i] = gpu
        }
        return count
    }

    private func fillParticles(_ particles: [Particle], offset: Int,
                               maxCount: Int) -> Int {
        let pointer = particleBuffer.contents().advanced(by: offset)
            .bindMemory(to: VMParticleGPU.self, capacity: Renderer.maxParticles)
        // Au-delà du plafond du palier, échantillonner régulièrement
        // dans tout le tableau plutôt que prendre les premières :
        // les particules récentes (le feu qu'on regarde) restent
        // représentées au lieu d'être évincées par les anciennes.
        let stride = particles.count > maxCount
            ? Double(particles.count) / Double(maxCount) : 1.0
        var count = 0
        var cursor = 0.0
        while count < maxCount && Int(cursor) < particles.count {
            let particle = particles[Int(cursor)]
            cursor += stride
            guard particle.life > 0, particle.size > 0 else { continue }
            let lifeRatio = particle.maxLife > 0
                ? clampf(particle.life / particle.maxLife, 0, 1) : 0
            // Courbe matière : apparition douce (pas de pop), plateau,
            // extinction sur le dernier tiers de vie. La fumée et la
            // poussière naissent et meurent en fondu, les éclats
            // restent francs presque jusqu'au bout.
            let fadeIn = clampf((1 - lifeRatio) * 6, 0, 1)
            let fadeOut = clampf(lifeRatio * 2.8, 0, 1)
            var gpu = VMParticleGPU()
            gpu.posSize = SIMD4(particle.pos.x, particle.pos.y, particle.pos.z,
                                particle.size)
            gpu.color = SIMD4(particle.color.x, particle.color.y,
                              particle.color.z,
                              particle.color.w * min(fadeIn, fadeOut))
            pointer[count] = gpu
            count += 1
        }
        return count
    }

    /// Éventail de 20 segments par cône : surface latérale + base,
    /// 20 * 3 * 2 = 120 sommets par cône.
    private func fillCones(_ cones: [ConeMesh], offset: Int) -> Int {
        let segments = 20
        let verticesPerCone = segments * 6
        var vertices: [VMConeVertexGPU] = []
        vertices.reserveCapacity(min(cones.count, 64) * verticesPerCone)

        for cone in cones {
            if vertices.count + verticesPerCone > Renderer.maxConeVertices {
                break
            }
            let direction = Renderer.normalizedOr(cone.direction,
                                                  fallback: SIMD3(0, 0, -1))
            let helper: SIMD3<Float> = abs(direction.y) < 0.9
                ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let tangent = Renderer.normalizedOr(cross(helper, direction),
                                                fallback: SIMD3(1, 0, 0))
            let bitangent = cross(direction, tangent)
            let baseCenter = cone.apex + direction * cone.length

            var ring: [SIMD3<Float>] = []
            ring.reserveCapacity(segments)
            for i in 0..<segments {
                let angle = Float(i) / Float(segments) * 2 * Float.pi
                let offsetVec = tangent * (cos(angle) * cone.radius)
                    + bitangent * (sin(angle) * cone.radius)
                ring.append(baseCenter + offsetVec)
            }

            func vertex(_ pos: SIMD3<Float>) -> VMConeVertexGPU {
                var v = VMConeVertexGPU()
                v.position = SIMD4(pos.x, pos.y, pos.z, 1)
                v.color = cone.color
                return v
            }
            for i in 0..<segments {
                let a = ring[i]
                let b = ring[(i + 1) % segments]
                // Surface latérale.
                vertices.append(vertex(cone.apex))
                vertices.append(vertex(a))
                vertices.append(vertex(b))
                // Base.
                vertices.append(vertex(baseCenter))
                vertices.append(vertex(b))
                vertices.append(vertex(a))
            }
        }

        guard !vertices.isEmpty else { return 0 }
        let pointer = coneBuffer.contents().advanced(by: offset)
            .bindMemory(to: VMConeVertexGPU.self, capacity: vertices.count)
        for i in 0..<vertices.count {
            pointer[i] = vertices[i]
        }
        return vertices.count
    }

    // MARK: - Fabriques Metal

    private static func makePipeline(device: MTLDevice,
                                     vertex: MTLFunction,
                                     fragment: MTLFunction,
                                     colorFormat: MTLPixelFormat,
                                     depthFormat: MTLPixelFormat,
                                     blend: Bool) -> MTLRenderPipelineState? {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = colorFormat
        descriptor.depthAttachmentPixelFormat = depthFormat
        if blend, let attachment = descriptor.colorAttachments[0] {
            attachment.isBlendingEnabled = true
            attachment.rgbBlendOperation = .add
            attachment.alphaBlendOperation = .add
            attachment.sourceRGBBlendFactor = .sourceAlpha
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.sourceAlphaBlendFactor = .sourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            return nil
        }
    }

    private static func makeDepthState(device: MTLDevice,
                                       compare: MTLCompareFunction,
                                       write: Bool) -> MTLDepthStencilState? {
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = compare
        descriptor.isDepthWriteEnabled = write
        return device.makeDepthStencilState(descriptor: descriptor)
    }

    private static func makeDynamicBuffer(device: MTLDevice,
                                          elementStride: Int,
                                          maxElements: Int) -> MTLBuffer? {
        let length = elementStride * maxElements * Renderer.framesInFlight
        return device.makeBuffer(length: length, options: .storageModeShared)
    }

    // MARK: - Maths (simd, matrices colonne-major)

    private static func normalizedOr(_ v: SIMD3<Float>,
                                     fallback: SIMD3<Float>) -> SIMD3<Float> {
        let lengthSquared = dot(v, v)
        guard lengthSquared > 1e-12 else { return fallback }
        return v / sqrt(lengthSquared)
    }

    /// Vue : caméra à l'origine regardant -Z en view space.
    /// Lignes de la rotation = right, up, -forward.
    private static func viewMatrix(cameraPos: SIMD3<Float>, right: SIMD3<Float>,
                                   up: SIMD3<Float>,
                                   forward: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4(right.x, up.x, -forward.x, 0)
        m.columns.1 = SIMD4(right.y, up.y, -forward.y, 0)
        m.columns.2 = SIMD4(right.z, up.z, -forward.z, 0)
        m.columns.3 = SIMD4(-dot(right, cameraPos), -dot(up, cameraPos),
                            dot(forward, cameraPos), 1)
        return m
    }

    /// Perspective Metal, z NDC 0..1.
    private static func perspective(fovY: Float, aspect: Float,
                                    near: Float, far: Float) -> simd_float4x4 {
        let f = 1 / tan(fovY * 0.5)
        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4(f / aspect, 0, 0, 0)
        m.columns.1 = SIMD4(0, f, 0, 0)
        m.columns.2 = SIMD4(0, 0, far / (near - far), -1)
        m.columns.3 = SIMD4(0, 0, near * far / (near - far), 0)
        return m
    }

    /// Modèle boîte : T(center) * Ry(yaw) * Rx(pitch) * S(size).
    private static func modelMatrix(center: SIMD3<Float>, size: SIMD3<Float>,
                                    yaw: Float, pitch: Float) -> simd_float4x4 {
        let cy = cos(yaw)
        let sy = sin(yaw)
        var ry = matrix_identity_float4x4
        ry.columns.0 = SIMD4(cy, 0, -sy, 0)
        ry.columns.1 = SIMD4(0, 1, 0, 0)
        ry.columns.2 = SIMD4(sy, 0, cy, 0)
        ry.columns.3 = SIMD4(0, 0, 0, 1)

        let cp = cos(pitch)
        let sp = sin(pitch)
        var rx = matrix_identity_float4x4
        rx.columns.0 = SIMD4(1, 0, 0, 0)
        rx.columns.1 = SIMD4(0, cp, sp, 0)
        rx.columns.2 = SIMD4(0, -sp, cp, 0)
        rx.columns.3 = SIMD4(0, 0, 0, 1)

        var m = ry * rx
        m.columns.0 *= size.x
        m.columns.1 *= size.y
        m.columns.2 *= size.z
        m.columns.3 = SIMD4(center.x, center.y, center.z, 1)
        return m
    }

    /// Modèle boîte à base explicite : T(center) * basis * S(size).
    /// Le viewmodel fournit une base de groupe unique (caméra ×
    /// animation × rotation locale de la pièce), donc toutes ses pièces
    /// partagent exactement la même rotation rigide.
    private static func modelMatrix(center: SIMD3<Float>, size: SIMD3<Float>,
                                    basis: simd_float3x3) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        let cx = basis.columns.0 * size.x
        let cy = basis.columns.1 * size.y
        let cz = basis.columns.2 * size.z
        m.columns.0 = SIMD4(cx.x, cx.y, cx.z, 0)
        m.columns.1 = SIMD4(cy.x, cy.y, cy.z, 0)
        m.columns.2 = SIMD4(cz.x, cz.y, cz.z, 0)
        m.columns.3 = SIMD4(center.x, center.y, center.z, 1)
        return m
    }
}
