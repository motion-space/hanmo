import MetalKit
import SwiftUI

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

    /// 100% frames the tuft and socket. At the lower stop the camera centres
    /// on the whole brush. The limiting view is broadside, including both rims.
    struct Camera: Equatable {
        var zoom: CGFloat = 1
        var pitch: CGFloat = 0.52
        var usable: CGFloat = 0.70
        var center: CGFloat = 0.5
        var yaw: CGFloat = -0.18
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

    struct Pose {
        var finish: ToolFinish
        var photo: MTLTexture?
        var camera = Camera()
    }

    private struct Uniforms {
        var frame, turn, pitch, pattern, surface: SIMD4<Float>
    }

    enum Output: Int { case editor, tray, skin }

    @discardableResult
    func draw(_ pose: Pose, pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable? = nil,
              output: Output = .editor) -> MTLCommandBuffer? {
        guard let target = pass.colorAttachments[0].texture,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let f = pose.finish, image = pose.photo ?? atlas, camera = pose.camera
        let lower = minimum(camera.usable)
        let zoom = max(lower, min(2, camera.zoom))
        let close = Float(min(1, (zoom - lower) / (1 - lower)))
        let factor = output == .editor ? Float(framing(camera.usable)) : 1
        let pivot: Float, pixels: Float
        if let m = shape {
            pivot = (m.length + m.tip) * 0.5 * (1 - close) + m.lip * close
            pixels = output == .tray ? 6 : Float(target.height) * factor * 0.315 * Float(zoom) / (m.lip - m.tip)
        } else {
            pivot = 0
            pixels = Float(target.height) * factor * 0.255 * Float(zoom)
        }
        let frame = SIMD4(2 * pixels / Float(target.width), 2 * pixels / Float(target.height),
                          Float(1 - 2 * camera.center), Float(output.rawValue))
        let a = output == .editor ? Float(camera.yaw) : 0
        let tilt = output == .editor ? Float(camera.pitch) : 0
        let shaft = shape?.shaft ?? 0, radius = shape?.radius ?? 1, length = shape?.length ?? 1
        var uniforms = Uniforms(frame: frame, turn: SIMD4(cos(a), sin(a), shaft, 1 / (2 * .pi * radius)),
                                pitch: SIMD4(cos(tilt), sin(tilt), output == .editor ? pivot : 0, output == .editor ? close * 0.72 / length : 0),
                                pattern: SIMD4(Float(f.zoom), Float(f.shift), Float(image.width) / Float(image.height),
                                               pose.photo == nil ? 0 : 1),
                                surface: SIMD4(f.material.shaderID, faceWidth, 0, 0))
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBuffer(buffer, offset: shape == nil ? 0 : 48, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentTexture(image, index: 0)
        encoder.setFragmentTexture(atlas, index: 1)
        if let shape {
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint16,
                                          indexBuffer: buffer, indexBufferOffset: shape.indexOffset)
        } else {
            encoder.setFragmentTexture(mask, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count)
        }
        encoder.endEncoding()
        if let drawable { commands.present(drawable) }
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
        if kind.isSeal {
            p.camera = .init(zoom: 1.15, pitch: 0.24, usable: 0.92, yaw: 0.58)
            return try picture(p, width: 432, height: 768)
        }
        p.camera = .init(zoom: 0, pitch: 0, usable: 0.99, yaw: 0)
        return try picture(p, width: 192, height: 1024)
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
struct ToolViewport: UIViewRepresentable, Animatable {
    let model: ToolModel
    var pose: ToolModel.Pose

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(pose.camera.zoom, .init(pose.camera.pitch, pose.camera.yaw)) }
        set {
            pose.camera.zoom = newValue.first
            pose.camera.pitch = newValue.second.first
            pose.camera.yaw = newValue.second.second
        }
    }

    final class Viewport: MTKView {
        var model: ToolModel?
        var pose: ToolModel.Pose?

        override func draw(_ rect: CGRect) {
            guard let model, let pose, let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
            model.draw(pose, pass: pass, drawable: drawable)
        }
    }

    func makeUIView(context: Context) -> Viewport {
        let view = Viewport(frame: .zero, device: model.device)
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
           old.camera == pose.camera, old.photo === pose.photo { return }
        view.model = model
        view.pose = pose
        view.setNeedsDisplay()
    }
}
