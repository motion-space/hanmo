import MetalKit
import SwiftUI
import simd

/// An immutable set of GPU inputs for one tool. Only the editor holds one.
final class ToolModel {
    enum Failure: Error { case resource, image, render }
    let kind: StudioItem
    let device: MTLDevice
    let samples: Int
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private let buffer: MTLBuffer
    private let count: Int
    private let atlas: MTLTexture
    private let mask: MTLTexture?
    private let shape: BrushShape?
    private let faceWidth: Float

    /// The vertex layout and dimensions of a turned brush, from brush_models.py.
    private struct BrushShape {
        let indexOffset: Int
        let count: Int
        let length, lip, shaft, radius, tip, collar: Float

        init(_ data: Data) throws {
            guard data.count >= 48, data.prefix(4) == Data("HMB2".utf8) else { throw Failure.resource }
            func read<T>(_ byte: Int) -> T { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: byte, as: T.self) } }
            let vertices = Int(read(4) as UInt32)
            indexOffset = 48 + vertices * 16
            count = Int(read(8) as UInt32)
            length = read(12)
            lip = read(16)
            shaft = read(20)
            radius = read(24)
            let end: Float = read(28)
            tip = read(32)
            collar = read(36)
            guard (1...65535).contains(vertices), count > 0, count.isMultiple(of: 3), indexOffset + count * 2 == data.count,
                  length.isFinite, length > end, end > shaft, shaft > lip, lip > tip, tip > 0,
                  collar.isFinite, collar > 0, radius.isFinite, radius > 0
            else { throw Failure.resource }
        }
    }

    init(_ kind: StudioItem) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { throw Failure.resource }
        let data: Data, material: CGImage
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [.SRGB: false, .generateMipmaps: true,
                                                        .textureUsage: MTLTextureUsage.shaderRead.rawValue]
        switch kind {
        case .brush(let brush):
            guard let url = Bundle.main.url(forResource: brush.id, withExtension: "brush", subdirectory: "BrushModels"),
                  let surface = Bundle.main.url(forResource: brush.id, withExtension: "jpg", subdirectory: "BrushModels"),
                  let image = UIImage(contentsOfFile: surface.path)?.cgImage else { throw Failure.resource }
            data = try Data(contentsOf: url, options: .mappedIfSafe)
            let mesh = try BrushShape(data)
            shape = mesh
            count = mesh.count
            material = image
            mask = nil
            faceWidth = 0
        case .seal(let seal):
            guard let url = seal.faceURL, let face = UIImage(contentsOfFile: url.path)?.cgImage else { throw Failure.resource }
            let tall = Double(face.width) / Double(face.height) < 0.75
            guard let stone = SealArt.studioMesh(tall: tall) else { throw Failure.resource }
            data = stone.vertices
            count = data.count / 20
            shape = nil
            material = stone.image
            mask = try loader.newTexture(cgImage: face, options: options)
            faceWidth = tall ? 0.5 : 1
        }
        guard let buffer = data.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else {
            throw Failure.resource
        }
        atlas = try loader.newTexture(cgImage: material, options: options)
        let spec = MTLRenderPipelineDescriptor()
        let shader = kind.isSeal ? "studioStone" : "brushModel"
        spec.vertexFunction = library.makeFunction(name: shader + "Vertex")
        spec.fragmentFunction = library.makeFunction(name: shader + "Fragment")
        spec.colorAttachments[0].pixelFormat = .bgra8Unorm
        spec.depthAttachmentPixelFormat = .depth32Float
        samples = [4, 2, 1].first(where: device.supportsTextureSampleCount) ?? 1
        spec.rasterSampleCount = samples
        let z = MTLDepthStencilDescriptor()
        z.depthCompareFunction = .less
        z.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: z) else { throw Failure.resource }
        self.pipeline = try device.makeRenderPipelineState(descriptor: spec)
        self.device = device
        self.queue = queue
        self.kind = kind
        self.buffer = buffer
        self.depth = depth
    }

    func swatch(_ material: ToolFinish.Material) -> UIImage? {
        let name = material == .original ? (kind.isSeal ? "seal" : kind.id) : material.rawValue
        return UIImage(named: "BrushModels/swatch-\(name).png")
    }

    func texture(_ picture: CGImage) throws -> MTLTexture {
        try MTKTextureLoader(device: device).newTexture(cgImage: picture, options: [
            .SRGB: false, .generateMipmaps: true, .textureUsage: MTLTextureUsage.shaderRead.rawValue
        ])
    }

    private func framing(_ usable: CGFloat) -> CGFloat { min(1, usable / 0.78) }

    func minimum(_ usable: CGFloat) -> CGFloat {
        guard let m = shape else {
            return max(0.01, min(0.99, floor(100 * usable / (framing(usable) * 0.255 * 3.52)) / 100))
        }
        let usable = usable / framing(usable)
        let fit = usable * CGFloat(m.lip - m.tip) / (0.315 * CGFloat(m.length - m.tip + 2 * m.collar))
        return max(0.01, min(0.99, floor(100 * fit) / 100))
    }

    /// Position and size of the actual image on the shelf, relative to the fixed
    /// Metal strip. Horizontal travel is a layer translation, not a new buffer.
    struct Source: Equatable {
        var center: CGFloat
        var height: CGFloat
    }

    var shelfCamera: Camera {
        kind.isSeal ? Camera(zoom: 1.15, pitch: 0.24, usable: 0.92, yaw: 0.58)
                    : Camera(zoom: 0, pitch: 0, usable: 0.99, yaw: 0)
    }

    struct Projection {
        var center, scale, pivot, perspective: CGFloat
        var rotation: simd_quatd

        // Camera X points down the screen, Y to the right, and Z towards the viewer.
        var roll: CGFloat {
            let axis = rotation.act(SIMD3(1, 0, 0))
            return -atan2(axis.y, axis.x)
        }
    }

    /// Project both endpoints with the same camera that generated the saved still.
    /// Interpolate the projected pivot, so the tip does not dip before moving up.
    func projection(_ camera: Camera, from source: Source? = nil, progress: CGFloat = 1) -> Projection {
        func optics(_ c: Camera) -> Projection {
            let lower = minimum(c.usable)
            let zoom = max(lower, min(2, c.zoom))
            let close = min(1, (zoom - lower) / (1 - lower))
            // At the wide stop, fit a sideways tool between the left and right
            // edges as well. Release this correction when inspecting a detail.
            let axis = c.rotation.act(SIMD3(1, 0, 0))
            let sideways = abs(axis.y)
            let span = shape == nil ? hypot(sideways, 0.52) : min(1, sideways + 0.12)
            let fit = min(1, c.availableWidth / max(0.01, c.usable * span))
            let scale = framing(c.usable) * zoom * (fit + (1 - fit) * close)
            guard let m = shape else {
                return Projection(center: c.center, scale: 0.255 * scale, pivot: 0, perspective: 0,
                                  rotation: c.rotation)
            }
            let middle = CGFloat(m.length + m.tip) * 0.5
            let perspective = close * 0.72 / CGFloat(m.length)
            if c.edge == .bottom {
                // Centre the projected ends by moving the pivot towards the
                // nearer end. Solve a/(1 + az) = b/(1 - bz) for the distances
                // from the pivot to the tip and cap, where a + b is constant.
                let half = CGFloat(m.length - m.tip) * 0.5
                let depth = 2 * half * perspective * axis.z
                let shift = half * depth / (1 + hypot(1, depth))
                let near = half - abs(shift), radius = CGFloat(m.collar)
                let w = 1 - (near * abs(axis.z) + radius) * perspective
                let limit = 0.5 * w * min(c.usable / (near * abs(axis.x) + radius),
                                          c.availableWidth / (near * sideways + radius))
                // At 100% both ends must be visible. A deliberate pinch past
                // that point can still magnify any part of the brush.
                let fitted = min(scale * 0.315 / CGFloat(m.lip - m.tip), limit * max(1, zoom))
                return Projection(center: c.center, scale: fitted, pivot: middle + shift,
                                  perspective: perspective, rotation: c.rotation)
            }
            return Projection(center: c.center, scale: scale * 0.315 / CGFloat(m.lip - m.tip),
                              pivot: middle + (CGFloat(m.lip) - middle) * close,
                              perspective: perspective, rotation: c.rotation)
        }
        let end = optics(camera)
        guard let source, progress < 1 else { return end }
        let start = optics(shelfCamera)
        let p = max(0, progress)
        let a = (1 - p) * source.height * start.scale, b = p * end.scale
        return Projection(center: source.center * (1 - p) + end.center * p, scale: a + b,
                          pivot: (a * start.pivot + b * end.pivot) / max(1e-9, a + b),
                          perspective: end.perspective * p,
                          rotation: simd_slerp(start.rotation, end.rotation, p))
    }


    struct Pose {
        var finish: ToolFinish
        var photo: MTLTexture?
        var camera = Camera()
        var source: Source?
        var progress: CGFloat = 1
        /// Height of the viewport in units of the rotating render target.
        var stripScale: CGFloat?
    }

    private struct Uniforms {
        var frame, rotation, turn, optics, pattern, surface, previousPattern: SIMD4<Float>
    }

    enum Output: Int { case editor, tray, skin }

    @discardableResult
    func draw(_ pose: Pose, pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable? = nil,
              output: Output = .editor, previous: Pose? = nil, blend: CGFloat = 1,
              onFrame: (() -> Void)? = nil) -> MTLCommandBuffer? {
        guard let target = pass.colorAttachments[0].texture,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let image = pose.photo ?? atlas, camera = pose.camera
        func pattern(_ p: Pose) -> SIMD4<Float> {
            let texture = p.photo ?? atlas
            return SIMD4(Float(p.finish.zoom), Float(p.finish.shift), Float(texture.width) / Float(texture.height),
                         p.photo == nil ? 0 : 1)
        }
        let lens = projection(camera, from: pose.source, progress: pose.progress)
        let pixels: Float = output == .tray ? 6 : Float(target.height) * Float(lens.scale * (pose.stripScale ?? 1))
        let frame = SIMD4(2 * pixels / Float(target.width), 2 * pixels / Float(target.height),
                          pose.stripScale == nil ? Float(1 - 2 * lens.center) : 0, Float(output.rawValue))
        let roll = pose.stripScale == nil ? 0 : Float(lens.roll)
        let rotation = output == .editor ? SIMD4<Float>(lens.rotation.vector) : SIMD4<Float>(0, 0, 0, 1)
        let shaft = shape?.shaft ?? 0, radius = shape?.radius ?? 1
        // This plane is in eye coordinates, before the strip is rolled. Fade
        // only into an interior boundary, never into a physical screen edge.
        var edge = SIMD2<Float>.zero
        if output == .editor {
            switch camera.edge {
            case .bottom: edge.x = Float(lens.scale / max(0.01, 1 - lens.center))
            case .right(let distance): edge.y = Float(lens.scale / max(0.01, distance))
            case nil: break
            }
        }
        var uniforms = Uniforms(frame: frame, rotation: rotation,
                                turn: SIMD4(cos(roll), sin(roll), shaft, 1 / (2 * .pi * radius)),
                                optics: SIMD4(output == .editor ? Float(lens.pivot) : 0,
                                              output == .editor ? Float(lens.perspective) : 0, edge.x, edge.y),
                                pattern: pattern(pose),
                                surface: SIMD4(pose.finish.material.shaderID, faceWidth,
                                               previous?.finish.material.shaderID ?? 0, previous == nil ? 1 : Float(blend)),
                                previousPattern: previous.map(pattern) ?? .zero)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBuffer(buffer, offset: shape == nil ? 0 : 48, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentTexture(image, index: 0)
        encoder.setFragmentTexture(atlas, index: 1)
        encoder.setFragmentTexture(previous?.photo ?? atlas, index: 3)
        if let shape {
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint16,
                                          indexBuffer: buffer, indexBufferOffset: shape.indexOffset)
        } else {
            encoder.setFragmentTexture(mask, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count)
        }
        encoder.endEncoding()
        if let drawable { commands.present(drawable) }
        if let onFrame {
            commands.addCompletedHandler { _ in DispatchQueue.main.async { onFrame() } }
        }
        commands.commit()
        return commands
    }

    /// For stills made at save time. The still, the existing Cycles tuft and its live
    /// ink mask share the same orthographic camera. No 3D work on the writing path.
    func picture(_ pose: Pose, width: Int, height: Int, output: Output = .editor) throws -> UIImage {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = .renderTarget
        desc.storageMode = .shared
        let pass = MTLRenderPassDescriptor()
        guard let target = device.makeTexture(descriptor: desc) else { throw Failure.render }
        #if targetEnvironment(simulator)
        desc.storageMode = .private
        #else
        desc.storageMode = .memoryless
        #endif
        if samples > 1 {
            desc.textureType = .type2DMultisample
            desc.sampleCount = samples
            pass.colorAttachments[0].texture = device.makeTexture(descriptor: desc)
            pass.colorAttachments[0].resolveTexture = target
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].storeAction = .store
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        desc.pixelFormat = .depth32Float
        pass.depthAttachment.texture = device.makeTexture(descriptor: desc)
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        guard pass.depthAttachment.texture != nil,
              let commands = draw(pose, pass: pass, output: output) else { throw Failure.render }
        commands.waitUntilCompleted()
        guard commands.status == .completed, let data = NSMutableData(length: width * height * 4) else { throw Failure.render }
        target.getBytes(data.mutableBytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: flags),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw Failure.render }
        return UIImage(cgImage: image)
    }

    func gallery(_ pose: Pose) throws -> UIImage {
        var p = pose
        p.camera = shelfCamera
        p.source = nil
        p.stripScale = nil
        return try picture(p, width: kind.isSeal ? 432 : 192, height: kind.isSeal ? 768 : 1024)
    }

    func trayPicture(_ pose: Pose) throws -> UIImage {
        if kind.isSeal {
            // The desk lays the live paste over the foot of this picture.
            return try picture(pose, width: 572, height: 252, output: .tray)
        }
        guard let original = UIImage(named: "Brush-\(kind.id)")?.cgImage else { throw Failure.resource }
        let wrap = try picture(pose, width: original.width, height: original.height, output: .tray)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: wrap.size, format: format).image { _ in
            UIImage(cgImage: original).draw(at: .zero)
            wrap.draw(at: .zero)
        }
    }
}

/// Only the strip occupied by the brush has a depth buffer. MetalKit coalesces touch
/// updates at display cadence and sleeps between them, even on a ProMotion screen.
/// Keep interpolation on the SwiftUI view. A representable can get just
/// the final value while its surrounding layer animates across the screen.
struct ToolViewport: View, Animatable {
    let model: ToolModel
    var pose: ToolModel.Pose
    let size: CGSize
    let revision: Int
    let onReady: () -> Void
    private(set) var blend: CGFloat = 1

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(pose.progress, CGFloat(revision) - 1 + blend) }
        set {
            pose.progress = newValue.first
            blend = min(1, max(0, newValue.second - CGFloat(revision) + 1))
        }
    }

    var body: some View {
        // Keep one depth buffer through a full turn. Project into a narrow
        // strip aligned with the shaft, then place it around the optical pivot.
        if model.kind.isSeal {
            MetalToolView(model: model, pose: pose, revision: revision, blend: blend, onReady: onReady)
        } else {
            let lens = model.projection(pose.camera, from: pose.source, progress: pose.progress)
            let length = ceil(hypot(size.width, size.height * (1 + abs(2 * pose.camera.center - 1))))
            let live = strip(length: length)
            MetalToolView(model: model, pose: live, revision: revision, blend: blend, onReady: onReady)
                .frame(width: ceil(size.height * 0.27), height: length)
                .rotationEffect(.radians(lens.roll))
                .offset(y: (lens.center - 0.5) * size.height)
        }
    }

    private func strip(length: CGFloat) -> ToolModel.Pose {
        var active = pose
        active.stripScale = size.height / max(1, length)
        return active
    }
}

private struct MetalToolView: UIViewRepresentable {
    let model: ToolModel
    let pose: ToolModel.Pose
    let revision: Int
    let blend: CGFloat
    let onReady: () -> Void

    final class Viewport: MTKView {
        var model: ToolModel?
        var pose: ToolModel.Pose?
        var onFirstFrame: (() -> Void)?
        var revision = 0
        var previous: ToolModel.Pose?
        var blend: CGFloat = 1

        override func draw(_ rect: CGRect) {
            guard let model, let pose, let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
            // Keep the still until the GPU finishes the matching first frame.
            if model.draw(pose, pass: pass, drawable: drawable, previous: previous,
                          blend: blend, onFrame: onFirstFrame) != nil {
                onFirstFrame = nil
            }
        }
    }

    func makeUIView(context: Context) -> Viewport {
        let view = Viewport(frame: .zero, device: model.device)
        view.onFirstFrame = onReady
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = model.samples
        #if !targetEnvironment(simulator)
        view.depthStencilStorageMode = .memoryless
        #endif
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Viewport, context: Context) {
        if view.model === model, let old = view.pose, old.finish == pose.finish,
           old.camera == pose.camera, old.source == pose.source, old.progress == pose.progress, old.stripScale == pose.stripScale,
           old.photo === pose.photo, view.revision == revision, view.blend == blend { return }
        // Blend only surface changes, in the same draw as the moving mesh.
        // Continuous slider edits never allocate a second material or lag the finger.
        if view.revision != revision {
            view.previous = view.pose
            view.revision = revision
        }
        view.blend = blend
        if blend == 1 { view.previous = nil }
        view.model = model
        view.pose = pose
        view.setNeedsDisplay()
    }
}
