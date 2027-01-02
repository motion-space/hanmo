import Metal
import MetalKit
import SwiftUI

/// The desk top and the felt as cached still pictures: the functions in Surfaces.metal have no
/// time parameter, so rendering them once into a cached texture avoids running them across the
/// full screen at 120Hz in the system compositor on every frame. A picture is drawn again only
/// when its size or material changes.
enum SurfacePicture {
    private struct Uniforms {
        var size: SIMD2<Float>
        var scale: Float
        var kind: Float
        var dark: SIMD4<Float>
        var light: SIMD4<Float>
        var p: SIMD4<Float>
    }

    private static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()
    private static let library = device?.makeDefaultLibrary()
    private static let lock = NSLock()
    /// A pipeline that could not be made is remembered as such, not tried again at every redraw.
    private static var pipelines: [String: MTLRenderPipelineState?] = [:]
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // A few full screens' worth: both orientations of the desk, the felt, the swatches.
        cache.totalCostLimit = 160 << 20
        return cache
    }()

    /// Canonical 4:3 swatch size matching `SurfaceTile.corner` (`408×306` px at `@3x`).
    static let swatchSize = CGSize(width: 136, height: 102)

    static func prewarm(scale: CGFloat = 3) {
        for name in ["deskSurfaceFragment", "varnishedWoodFragment", "blastedMetalFragment", "polishedJadeFragment", "feltWoolFragment", "goldInkSwatchFragment"] {
            _ = pipeline(name)
        }
        for material in DeskMaterial.presets where material.picture == nil && material.kind != 3 && material.kind != 5 {
            _ = swatch(material, scale: scale)
        }
        SurfaceTile.prewarmSwatches()
        DishPicture.prewarmSwatches(scale: scale)
    }

    /// `kept`: only if it has been drawn already.
    static func swatch(_ m: DeskMaterial, kept: Bool = false, scale: CGFloat) -> UIImage? {
        desk(m, swatch: true, kept: kept, size: swatchSize, scale: scale)
    }

    /// A desk's or a tray's top in `m`, whichever way that is drawn; nil where it is not, but a
    /// photograph as it is. `kept`: only if it has been drawn already.
    static func desk(_ m: DeskMaterial, swatch: Bool = false, kept: Bool = false, size: CGSize, scale: CGFloat) -> UIImage? {
        // As large on a tray as on a desk, and seen there in part.
        let side = max(300, min(size.width, size.height))
        switch m.kind {
        case 6:
            // A swatch is all in the light: with the whole of it, it would be paler than the tray.
            return metal(m, side: swatch ? size.width * 1.3 : side, light: swatch ? 0.4 : 1, kept: kept, size: size, scale: scale)
        case 7:
            return swatch ? nil : jade(m, side: glossSide(size), kept: kept, size: size, scale: scale)
        default:
            if let name = m.picture {
                return swatch ? nil : varnished(name, gain: m.varnish, side: side, kept: kept, size: size, scale: scale)
            }
            return picture("deskSurfaceFragment", kept: kept, size: size, scale: scale, kind: m.kind, dark: m.dark, light: m.light,
                           p: SIMD4(m.plank, m.rings, m.sheen, m.knots))
        }
    }

    /// How wide the light on polished jade lies, whose bright middle is a quarter of that in from
    /// the upper left. On a tray lying across the screen it is small, and in the tray's corner: any
    /// larger, the first dish would stand in it.
    private static func glossSide(_ size: CGSize) -> CGFloat {
        if size.width > size.height, size.height < 320 { return size.height * 0.75 }
        return max(300, min(size.width, size.height) * 1.1)
    }

    /// Blasted metal, the light in it measured by `side`; `m.sheen` is how strong that is, and `light` how much of it is shown.
    private static func metal(_ m: DeskMaterial, side: CGFloat, light: Float, kept: Bool, size: CGSize, scale: CGFloat) -> UIImage? {
        picture("blastedMetalFragment", kept: kept, size: size, scale: scale, kind: m.kind, dark: m.dark, light: m.light,
                p: SIMD4(Float(side), m.sheen * light, 0, 0))
    }

    private struct JadeUniforms {
        var size: SIMD2<Float>
        var scale: Float
        var tile: Float
        var side: Float
        var gain: Float
    }

    /// Polished jade: the stone's photograph, in light rendered on a polished slab, which lies `side` wide.
    private static func jade(_ m: DeskMaterial, side: CGFloat, kept: Bool, size: CGSize, scale: CGFloat) -> UIImage? {
        guard let name = m.picture else { return nil }
        var uniforms = JadeUniforms(size: SIMD2(Float(size.width), Float(size.height)), scale: Float(scale),
                                    tile: Float(m.tile), side: Float(side), gain: m.varnish)
        return drawn("polishedJadeFragment", key: "\(name) \(m.tile) \(m.varnish) \(side)", kept: kept, size: size, scale: scale) { encoder in
            guard let stone = photograph(name), let gloss = photograph("Jade-gloss") else { return false }
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<JadeUniforms>.stride, index: 0)
            encoder.setFragmentTexture(stone, index: 0)
            encoder.setFragmentTexture(gloss, index: 1)
            return true
        }
    }

    static func felt(_ color: RGB, size: CGSize, scale: CGFloat) -> UIImage? {
        picture("feltWoolFragment", size: size, scale: scale, kind: 0, dark: color, light: color, p: .zero)
    }

    static func goldInk(size: CGSize, scale: CGFloat) -> UIImage? {
        picture("goldInkSwatchFragment", size: size, scale: scale, kind: 0, dark: InkColor.gold.rgb, light: InkColor.gold.rgb, p: .zero)
    }

    private struct WoodUniforms {
        var size: SIMD2<Float>
        var scale: Float
        var tile: Float
        var side: Float
        var gain: Float
    }

    /// The photographs last used, the desk's and the tray's and the light on jade, for when their
    /// size changes.
    private static let photographs: NSCache<NSString, MTLTexture> = {
        let cache = NSCache<NSString, MTLTexture>()
        cache.countLimit = 3
        return cache
    }()

    private static func photograph(_ name: String) -> MTLTexture? {
        if let hit = photographs.object(forKey: name as NSString) { return hit }
        guard let device, let image = UIImage(named: name)?.cgImage,
              let made = try? MTKTextureLoader(device: device).newTexture(cgImage: image, options: [
                .SRGB: false, .generateMipmaps: true, .textureUsage: MTLTextureUsage.shaderRead.rawValue])
        else { return nil }
        photographs.setObject(made, forKey: name as NSString)
        return made
    }

    /// Wood in gloss varnish, the window in it measured by `side`.
    private static func varnished(_ name: String, gain: Float, side: CGFloat, kept: Bool, size: CGSize, scale: CGFloat) -> UIImage? {
        var uniforms = WoodUniforms(size: SIMD2(Float(size.width), Float(size.height)), scale: Float(scale),
                                    tile: Float(DeskMaterial.pictureTile), side: Float(side), gain: gain)
        return drawn("varnishedWoodFragment", key: "\(name) \(gain) \(side)", kept: kept, size: size, scale: scale) { encoder in
            guard let photograph = photograph(name) else { return false }
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<WoodUniforms>.stride, index: 0)
            encoder.setFragmentTexture(photograph, index: 0)
            return true
        }
    }

    private static func picture(_ fragment: String, kept: Bool = false, size: CGSize, scale: CGFloat, kind: Float, dark: RGB, light: RGB, p: SIMD4<Float>) -> UIImage? {
        var uniforms = Uniforms(size: SIMD2(Float(size.width), Float(size.height)), scale: Float(scale), kind: kind,
                                dark: SIMD4(dark.vec, 1), light: SIMD4(light.vec, 1), p: p)
        return drawn(fragment, key: "\(kind) \(dark) \(light) \(p)", kept: kept, size: size, scale: scale) { encoder in
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            return true
        }
    }

    /// `fragment` run once over a picture of `size`. `fill` hands it what it reads, or says that
    /// it cannot. `kept`: only if that has been done already.
    private static func drawn(_ fragment: String, key: String, kept: Bool, size: CGSize, scale: CGFloat, fill: (MTLRenderCommandEncoder) -> Bool) -> UIImage? {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 0, h > 0, w <= 8192, h <= 8192 else { return nil }
        let key = "\(fragment) \(w)x\(h) \(key)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        if kept { return nil }

        guard let device, let queue, let pipeline = pipeline(fragment) else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc), let commands = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        let ready = fill(encoder)
        if ready { encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) }
        encoder.endEncoding()
        guard ready else { return nil }
        commands.commit()
        commands.waitUntilCompleted()
        // Turned away (the app is in the background), the texture holds nothing: that is not kept.
        guard commands.status == .completed else { return nil }

        let byteCount = w * h * 4
        guard let buffer = NSMutableData(length: byteCount) else { return nil }
        texture.getBytes(buffer.mutableBytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: buffer as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let picture = UIImage(cgImage: image, scale: scale, orientation: .up).atLeastOneToAPoint
        cache.setObject(picture, forKey: key, cost: byteCount)
        return picture
    }

    private static func pipeline(_ fragment: String) -> MTLRenderPipelineState? {
        lock.lock()
        if let known = pipelines.index(forKey: fragment) {
            let made = pipelines[known].value
            lock.unlock()
            return made
        }
        lock.unlock()
        guard let device, let library else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "surfaceVertex")
        desc.fragmentFunction = library.makeFunction(name: fragment)
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        let made = try? device.makeRenderPipelineState(descriptor: desc)
        lock.lock()
        pipelines.updateValue(made, forKey: fragment)
        lock.unlock()
        return made
    }
}

extension UIImage {
    /// The same picture, for an `Image` that is stretched to a size of its own: iOS 17 throws on
    /// one with less than a pixel to a point (it reads the scale as a whole number, and 0.8 as
    /// none), which a small GIF's are.
    var atLeastOneToAPoint: UIImage {
        guard scale < 1, let cgImage else { return self }
        return UIImage(cgImage: cgImage, scale: 1, orientation: imageOrientation)
    }
}
