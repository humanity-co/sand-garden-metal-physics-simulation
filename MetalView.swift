import AppKit
import MetalKit
import simd

// Must mirror Shaders.metal exactly (layout/order)
struct PointerData {
    var position: SIMD2<Float>
    var velocity: SIMD2<Float>
    var pressure: Float
    var active:   Float
    var time:     Float
    var mode:     Int32        // 0=Water,1=Sand,2=Snow,3=Space
}

enum Environment: Int32, CaseIterable {
    case water  = 0
    case sand   = 1
    case snow   = 2
    case space  = 3

    var label: String {
        switch self {
        case .water: return "Water World"
        case .sand:  return "Zen Sand"
        case .snow:  return "Snow Field"
        case .space: return "Cosmic Dust"
        }
    }

    var clearColor: MTLClearColor {
        switch self {
        case .water: return MTLClearColor(red: 0.00, green: 0.01, blue: 0.05, alpha: 1)
        case .sand:  return MTLClearColor(red: 0.06, green: 0.04, blue: 0.02, alpha: 1)
        case .snow:  return MTLClearColor(red: 0.03, green: 0.05, blue: 0.12, alpha: 1)
        case .space: return MTLClearColor(red: 0.00, green: 0.00, blue: 0.02, alpha: 1)
        }
    }

    var computeKernel: String {
        switch self {
        case .water, .snow: return "updateWaves"
        case .sand:         return "updateSand"
        case .space:        return "updateWaves"   // re-use wave as density disturbance
        }
    }

    var fragmentFunction: String {
        switch self {
        case .water: return "fragmentWater"
        case .sand:  return "fragmentSand"
        case .snow:  return "fragmentSnow"
        case .space: return "fragmentSpace"
        }
    }
}

class MetalView: MTKView, MTKViewDelegate {

    static weak var shared: MetalView?

    // Metal state
    var commandQueue: MTLCommandQueue!
    var shaderLibrary: MTLLibrary!
    var computePipelines: [Environment: MTLComputePipelineState] = [:]
    var renderPipelines:  [Environment: MTLRenderPipelineState]  = [:]

    // Simulation textures (triple-buffered: prev, curr, next)
    var texA: MTLTexture!
    var texB: MTLTexture!
    var texC: MTLTexture!   // "next"

    let simSize = 512         // Reduced for performance — still looks amazing

    // Pointer state
    var pointer = PointerData(position: .zero, velocity: .zero, pressure: 0,
                              active: 0, time: 0, mode: 0)
    var lastPos: SIMD2<Float> = .zero

    // Environment
    var currentEnv: Environment = .water {
        didSet { clearColor = currentEnv.clearColor }
    }

    var startTime: Date = Date()

    // ----------------------------------------------------------------
    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device ?? MTLCreateSystemDefaultDevice())
        MetalView.shared = self
        self.colorPixelFormat = .bgra8Unorm
        self.clearColor       = currentEnv.clearColor
        self.delegate         = self
        self.framebufferOnly  = false
        self.preferredFramesPerSecond = 60
        guard let dev = self.device else { fatalError("No Metal device") }
        commandQueue = dev.makeCommandQueue()
        setupPipelines()
        setupTextures()
    }

    required init(coder: NSCoder) { fatalError() }

    // ----------------------------------------------------------------
    func setupPipelines() {
        guard let dev = self.device else { return }
        do {
            let src = try String(contentsOfFile: "Shaders.metal", encoding: .utf8)
            shaderLibrary = try dev.makeLibrary(source: src, options: nil)
        } catch { fatalError("Shader load error: \(error)") }

        // Build compute pipelines
        for env in Environment.allCases {
            guard let fn = shaderLibrary.makeFunction(name: env.computeKernel) else { continue }
            // Avoid duplicates (water+snow share same kernel)
            if computePipelines[env] == nil {
                let state = try? dev.makeComputePipelineState(function: fn)
                computePipelines[env] = state
            }
        }

        // Build render pipelines
        guard let vert = shaderLibrary.makeFunction(name: "vertexMain") else { return }
        for env in Environment.allCases {
            guard let frag = shaderLibrary.makeFunction(name: env.fragmentFunction) else { continue }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction   = vert
            desc.fragmentFunction = frag
            desc.colorAttachments[0].pixelFormat = self.colorPixelFormat
            renderPipelines[env] = try? dev.makeRenderPipelineState(descriptor: desc)
        }
    }

    func setupTextures() {
        guard let dev = self.device else { return }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float,
                                                            width: simSize, height: simSize, mipmapped: false)
        desc.usage       = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        texA = dev.makeTexture(descriptor: desc)
        texB = dev.makeTexture(descriptor: desc)
        texC = dev.makeTexture(descriptor: desc)
    }

    // ----------------------------------------------------------------
    // Public input interface (called by InputManager)
    func updatePointer(x: CGFloat, y: CGFloat, pressure: CGFloat, active: Bool) {
        let norm = SIMD2<Float>(Float(x / bounds.width), 1.0 - Float(y / bounds.height))
        let vel  = norm - lastPos
        lastPos  = norm
        pointer.position = norm
        pointer.velocity = vel
        pointer.pressure = max(Float(pressure), active ? 0.15 : 0.0)  // minimum push when active
        pointer.active   = active ? 1.0 : 0.0
        pointer.mode     = currentEnv.rawValue
    }

    func deactivatePointer() {
        pointer.active   = 0
        pointer.pressure = 0
    }

    func switchEnvironment(to env: Environment) {
        currentEnv = env
        pointer.mode = env.rawValue
        // Clear textures for fresh start
        guard let dev = device,
              let cb  = commandQueue.makeCommandBuffer(),
              let be  = cb.makeBlitCommandEncoder() else { return }
        be.fill(buffer: dev.makeBuffer(length: 4, options: [])!, range: 0..<4, value: 0)  // no-op placeholder
        be.endEncoding()
        cb.commit()
        // Re-create textures to clear them
        setupTextures()
    }

    // ----------------------------------------------------------------
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        pointer.time = Float(Date().timeIntervalSince(startTime))

        guard let drawable   = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor,
              let cb         = commandQueue.makeCommandBuffer() else { return }

        let env = currentEnv

        // --- COMPUTE PASS ---
        if let computePipeline = computePipelines[env],
           let ce = cb.makeComputeCommandEncoder() {
            ce.setComputePipelineState(computePipeline)
            ce.setTexture(texA, index: 0)
            ce.setTexture(texB, index: 1)
            ce.setTexture(texC, index: 2)
            var ptr = pointer
            ce.setBytes(&ptr, length: MemoryLayout<PointerData>.stride, index: 0)

            let w  = computePipeline.threadExecutionWidth
            let h  = computePipeline.maxTotalThreadsPerThreadgroup / w
            ce.dispatchThreads(MTLSize(width: simSize, height: simSize, depth: 1),
                               threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
            ce.endEncoding()
        }

        // Rotate textures
        let tmp = texB; texB = texA; texA = texC; texC = tmp

        // --- RENDER PASS ---
        if let renderPipeline = renderPipelines[env],
           let re = cb.makeRenderCommandEncoder(descriptor: descriptor) {
            re.setRenderPipelineState(renderPipeline)
            re.setFragmentTexture(texA, index: 0)
            var ptr = pointer
            re.setFragmentBytes(&ptr, length: MemoryLayout<PointerData>.stride, index: 0)
            re.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            re.endEncoding()
        }

        cb.present(drawable)
        cb.commit()
    }
}
