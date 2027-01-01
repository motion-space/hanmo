import CoreGraphics
import Metal
import UIKit
import simd

/// 特效 of a work: what happens on its strokes, or behind them, without being part of its ink: snow,
/// moss, a shadow, or any of them together.
struct SheetEffect: Equatable {
    /// 0…1: how big the snow falls; nil for none.
    var snow: Double?
    /// How the moss is set to grow; nil for none.
    var moss: MossEffect?

    /// 投影 of the ink; nil for none. It is drawn with the sheet, under its ink: see `PaperRenderer.cast`.
    var cast: CastShadow?

    /// Something lies on the sheet, for `SheetEffects` to draw over it.
    var isLaid: Bool { snow != nil || moss != nil }

    /// Nil where there is nothing.
    init?(snow: Double?, moss: MossEffect?, cast: CastShadow?) {
        guard snow != nil || moss != nil || cast != nil else { return nil }
        self.cast = cast
        self.snow = snow
        self.moss = moss
        // How far it has grown is no part of how it is set.
        self.moss?.fill = nil
    }

    /// How deep the snow lies and how far the moss has grown, 0…1: kept with the work.
    struct Fill: Equatable {
        var snow: Double?
        var moss: Double?

        /// By more than is worth a new picture of the work.
        func differs(from other: Fill) -> Bool {
            abs((snow ?? 0) - (other.snow ?? 0)) > 0.02 || abs((moss ?? 0) - (other.moss ?? 0)) > 0.02
        }
    }
}

/// Draws the effects of one sheet over its finished picture, one on the other: the snow that lies,
/// the moss standing up out of it with a dusting of its own, the butterflies on the moss, and the
/// snow in the air before them all. The sheet's ink never knows of any of it.
final class SheetEffects {
    typealias Box = PaperRenderer.Box

    private let device: MTLDevice
    private var snow: SnowLayer?
    private var moss: MossLayer?
    private var butterflies: ButterflyLayer?
    private var width = 0, height = 0
    private var blankSheet = false
    /// How many times faster the moss grows than on the desk.
    var haste: Float = 1
    /// In a playback: how many times as fast as it was written it goes.
    var times: Float = 1
    /// In a playback: the seconds left until all of it is to be there. Nil on the desk, where it takes its time.
    var due: Double?
    /// In a playback: the picture may be much wider than the sheet, and is snowed on all over.
    var wide = false
    private var sinceDusted = 0.0
    private var dust: Float = 0

    init(device: MTLDevice) { self.device = device }

    /// Turns on what is wanted, and lets the rest go: it takes a few frames to. What is new to the
    /// sheet has already come as far as `settled`.
    func set(_ wanted: SheetEffect?, settled: SheetEffect.Fill = .init()) {
        if let size = wanted?.snow {
            if snow == nil {
                snow = SnowLayer(device: device, size: size)
                if width > 0 { snow?.layOut(width: width, height: height, settled: Float(settled.snow ?? 0), blank: blankSheet && (settled.snow ?? 0) <= 0) }
                dust = Self.dusting(settled.snow ?? 0)
                if moss?.frost == 0 { moss?.frost = dust }
            }
            snow?.on = true
            snow?.size = size
        } else {
            snow?.on = false
        }
        if let look = wanted?.moss {
            if moss == nil {
                moss = MossLayer(device: device, look: look)
                if width > 0 { moss?.layOut(width: width, height: height, settled: Float(settled.moss ?? 0)) }
                moss?.frost = snow == nil ? 0 : dust
            }
            moss?.haste = haste
            moss?.on = true
            moss?.look = look
        } else {
            moss?.on = false
        }
        if wanted?.moss?.butterflies == true {
            if butterflies == nil { butterflies = ButterflyLayer(device: device) }
            butterflies?.on = true
        } else {
            butterflies?.on = false
        }
    }

    /// A little snow already shows on the moss.
    private static func dusting(_ fill: Double) -> Float { Float(min(1, 1.5 * fill)) }

    /// Still to be drawn.
    var isLive: Bool { snow?.isLive == true || moss?.isLive == true || butterflies?.isLive == true }
    /// True while an async grid build or ink readback is still in flight.
    var hasPendingWork: Bool { snow?.hasPendingWork == true || moss?.hasPendingWork == true }
    /// How often it wants to be drawn now, in frames a second; nil while nothing of it moves.
    var pace: Int? {
        var best: Int?
        if snow?.isLive == true { best = 60 }
        if let mp = moss?.pace { best = best.map { max($0, mp) } ?? mp }
        if let bp = butterflies?.pace { best = best.map { max($0, bp) } ?? bp }
        return best
    }
    var fill: SheetEffect.Fill {
        .init(snow: snow.flatMap { $0.on ? $0.fill : nil }, moss: moss.flatMap { $0.on ? $0.fill : nil })
    }

    /// Another sheet, or the same one bare.
    func layOut(width: Int, height: Int, settled: SheetEffect.Fill = .init(), blank: Bool = false) {
        (self.width, self.height) = (width, height)
        blankSheet = blank
        snow?.layOut(width: width, height: height, settled: Float(settled.snow ?? 0), blank: blank && (settled.snow ?? 0) <= 0)
        moss?.layOut(width: width, height: height, settled: Float(settled.moss ?? 0))
        butterflies?.leave()
        dust = snow == nil ? 0 : Self.dusting(settled.snow ?? 0)
        moss?.frost = snow == nil ? 0 : dust
    }

    /// Resets lying snow and moss cleanly when playback rewinds to a blank sheet or clears it.
    func resetBlank(keepAir: Bool = true) {
        guard width > 0, height > 0 else { return }
        blankSheet = true
        snow?.resetBlank(keepAir: keepAir)
        moss?.layOut(width: width, height: height, settled: 0)
        butterflies?.leave()
        dust = 0
        moss?.frost = 0
    }

    /// Synchronously rewinds lying snow and moss to match an undone sheet during backward scrub,
    /// without shedding erase-clumps or leaving ghost drifts from undone future strokes.
    func rewind(capFill: Float, renderer: PaperRenderer) {
        guard width > 0, height > 0 else { return }
        blankSheet = false
        snow?.rewind(capFill: capFill, renderer: renderer)
        moss?.rewind(capFill: capFill, renderer: renderer)
        butterflies?.leave()
        dust = snow == nil ? 0 : Self.dusting(Double(capFill))
        moss?.frost = snow == nil ? 0 : dust
    }

    /// The ink inside `box` (sheet pixels) may have changed; nil for the whole sheet. `byHand`
    /// where someone is at it there now. `urgent` bypasses the snow sense throttle (e.g. scrub back).
    func inkChanged(_ box: Box? = nil, byHand: Bool = false, urgent: Bool = false) {
        blankSheet = false
        snow?.inkChanged(box, urgent: urgent)
        moss?.inkChanged(box)
        if byHand, let box { butterflies?.startle(box) }
    }

    /// Moves it on by `dt` seconds. `visible` is the part of the sheet's plane on screen, in sheet pixels.
    /// Pass `sync: true` in offline export (`ReplayClip`, `CoverFrames`) for deterministic ink sensing.
    func advance(dt: Double, now: Double, visible: (min: SIMD2<Float>, max: SIMD2<Float>),
                 renderer: PaperRenderer, into cb: MTLCommandBuffer, sync: Bool = false) {
        guard width > 0 else { return }
        snow?.times = times
        snow?.due = due
        snow?.wide = wide
        moss?.times = times
        moss?.due = due
        snow?.advance(dt: dt, now: now, visible: visible, renderer: renderer, into: cb, sync: sync)
        if let moss {
            sinceDusted += dt
            if sinceDusted > (due == nil ? 0.5 : 0.1) {
                sinceDusted = 0
                dust = snow.map { $0.on ? Self.dusting($0.roughFill) : 0 } ?? 0
            }
            // In a playback it is no later than what lies on the ink.
            moss.dust(to: dust, dt: due == nil ? dt : dt * 4)
            moss.advance(dt: dt, now: now, renderer: renderer, into: cb, sync: sync)
        }
        butterflies?.advance(dt: dt, visible: visible, short: Float(min(width, height)), moss: moss)
        if snow?.isLive == false { snow = nil }
        if moss?.isLive == false { moss = nil }
        if butterflies?.isLive == false { butterflies = nil }
    }

    /// Draws it over the picture already in `target`; `rect` is where the sheet lies in it.
    /// When `clear` is true, clears `target` to transparent in the same render pass instead of
    /// opening a separate clear pass beforehand.
    func encode(into cb: MTLCommandBuffer, target: MTLTexture, rect: SIMD4<Float>, clear: Bool = false) {
        let hasLayers = snow != nil || moss != nil || butterflies != nil
        guard hasLayers || clear else { return }
        let tw = target.width, th = target.height
        if hasLayers { moss?.prepare(into: cb, targetWidth: tw, targetHeight: th, rect: rect) }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = clear ? .clear : .load
        if clear { rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0) }
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        if hasLayers {
            if moss != nil || butterflies != nil {
                snow?.draw(into: enc, targetWidth: tw, targetHeight: th, rect: rect, lying: true, air: false)
                moss?.draw(into: enc, targetWidth: tw, targetHeight: th, rect: rect)
                butterflies?.draw(into: enc, targetWidth: tw, targetHeight: th, rect: rect, sheet: SIMD2(Float(width), Float(height)))
                snow?.draw(into: enc, targetWidth: tw, targetHeight: th, rect: rect, lying: false, air: true)
            } else {
                snow?.draw(into: enc, targetWidth: tw, targetHeight: th, rect: rect)
            }
        }
        enc.endEncoding()
    }

    /// What lies on the sheet, on a clear ground (premultiplied), to be laid over a picture of it.
    /// What is in the air is left out.
    func still(width: Int, height: Int, queue: MTLCommandQueue) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let fallen = snow.flatMap { $0.on ? $0.still(width: width, height: height, queue: queue) : nil }
        guard (moss?.on == true) || (butterflies?.on == true), let cb = queue.makeCommandBuffer() else { return fallen }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let target = device.makeTexture(descriptor: d) else { return fallen }
        let rect = SIMD4<Float>(0, 0, Float(width), Float(height))
        moss?.prepare(into: cb, targetWidth: width, targetHeight: height, rect: rect, still: true)
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.colorAttachments[0].storeAction = .store
        if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
            if moss?.on == true { moss?.draw(into: enc, targetWidth: width, targetHeight: height, rect: rect, still: true) }
            if butterflies?.on == true { butterflies?.draw(into: enc, targetWidth: width, targetHeight: height, rect: rect, sheet: SIMD2(Float(self.width), Float(self.height)), still: true) }
            enc.endEncoding()
        }
        cb.commit()
        cb.waitUntilCompleted()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
              let bytes = ctx.data else { return fallen }
        target.getBytes(bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let grown = ctx.makeImage(), let fallen else { return ctx.makeImage() }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.clear(all)
        ctx.draw(fallen, in: all)
        ctx.draw(grown, in: all)
        return ctx.makeImage()
    }
}

/// What the layers that draw pictures share.
enum EffectKit {
    /// A picture out of the assets, premultiplied, with its smaller sizes.
    static func atlas(_ name: String, device: MTLDevice) -> MTLTexture? {
        guard let image = UIImage(named: name)?.cgImage else { return nil }
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: true)
        // Down to where a tile is 8 across: past that they run into one another.
        d.mipmapLevelCount = 6
        d.usage = .shaderRead
        guard let bytes = ctx.data, let texture = device.makeTexture(descriptor: d),
              let cb = device.makeCommandQueue()?.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        return texture
    }

    static func pipeline(_ vertex: String, _ fragment: String, library: MTLLibrary, device: MTLDevice) -> MTLRenderPipelineState? {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: vertex)
        d.fragmentFunction = library.makeFunction(name: fragment)
        let a = d.colorAttachments[0]!
        a.pixelFormat = .bgra8Unorm
        // Premultiplied, like the picture under it.
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .one
        a.sourceAlphaBlendFactor = .one
        a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try? device.makeRenderPipelineState(descriptor: d)
    }

    static func sampler(_ device: MTLDevice) -> MTLSamplerState? {
        let s = MTLSamplerDescriptor()
        s.minFilter = .linear
        s.magFilter = .linear
        s.mipFilter = .linear
        return device.makeSamplerState(descriptor: s)
    }
}
