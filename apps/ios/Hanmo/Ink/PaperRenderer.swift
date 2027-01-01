import Accelerate
import Metal
import QuartzCore
import UIKit
import simd

/// One brush footprint. Layout must match `Stamp` in Paper.metal.
struct StampInstance {
    var tipRoot: SIMD4<Float>
    var radii: SIMD4<Float>
    var pigment: SIMD4<Float>
    var misc: SIMD4<Float>
    var extra = SIMD4<Float>()
}

private struct PaperGenUniforms { var a: SIMD4<Float> }
private struct StepUniforms { var a: SIMD4<Float>; var b: SIMD4<Float> }
private struct EraseUniforms { var seg: SIMD4<Float>; var p: SIMD4<Float> }
private struct SealUniforms { var rect: SIMD4<Float>; var turn: SIMD4<Float>; var pigment: SIMD4<Float> }
private struct CompositeUniforms {
    var rect: SIMD4<Float>
    var tint: SIMD4<Float>
    var guide: SIMD4<Float>
    var guideColor: SIMD4<Float>
    var hover: SIMD4<Float>
    var misc: SIMD4<Float>
    var copy: SIMD4<Float>
    var copy2: SIMD4<Float>
    var fineBounds: SIMD4<Float>
    var strokeBounds: SIMD4<Float>
    var guideGrid: SIMD4<Float>
    var guideGap: SIMD4<Float>
    var gold: SIMD4<Float>
    var turn: SIMD4<Float>
    var cast: SIMD4<Float>
}
private struct CastUniforms { var grid: SIMD4<Float>; var blur: SIMD4<Float> }

/// Immutable Metal pipelines and samplers shared across every `PaperRenderer`.
private final class PaperPipelines {
    private static let lock = NSLock()
    private static var cache: [ObjectIdentifier: PaperPipelines] = [:]

    let stampPSO: MTLRenderPipelineState
    let layerPSO: MTLRenderPipelineState
    let transferPSO: MTLRenderPipelineState
    let wetStepPSO: MTLComputePipelineState?
    let stepPSO: MTLRenderPipelineState
    let genPSO: MTLRenderPipelineState
    let compositePSO: MTLRenderPipelineState
    let finePSO: MTLRenderPipelineState
    let mergePSO: MTLRenderPipelineState
    let coverPSO: MTLRenderPipelineState
    let coverFinePSO: MTLRenderPipelineState
    let coverMixedPSO: MTLRenderPipelineState
    let sealFilmPSO: MTLRenderPipelineState?
    let dropAlphaPSO: MTLRenderPipelineState
    let copyPSO: MTLRenderPipelineState
    let erasePSO: MTLRenderPipelineState
    let eraseFinePSO: MTLRenderPipelineState
    let sealCoverPSO: MTLRenderPipelineState?
    let sealFinePSO: MTLRenderPipelineState?
    let sensePSO: MTLRenderPipelineState?
    let castCoverPSO: MTLRenderPipelineState?
    let castBlurPSO: MTLRenderPipelineState?
    let sampler: MTLSamplerState
    let mipSampler: MTLSamplerState
    let emptyFineTex: MTLTexture

    static func shared(for device: MTLDevice) -> PaperPipelines? {
        let key = ObjectIdentifier(device)
        lock.lock()
        if let hit = cache[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        guard let made = PaperPipelines(device: device) else { return nil }
        lock.lock()
        cache[key] = made
        lock.unlock()
        return made
    }

    private init?(device: MTLDevice) {
        guard let library = device.makeDefaultLibrary(),
              let queue = device.makeCommandQueue() else { return nil }

        func pipeline(_ vertex: String, _ fragment: String, _ formats: [MTLPixelFormat], additive: Bool = false, maximum: Bool = false, fading: Bool = false,
                      covering: Bool = false, droppingAlpha: Bool = false, over: Bool = false) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            for (i, format) in formats.enumerated() {
                let a = d.colorAttachments[i]!
                a.pixelFormat = format
                if additive || maximum {
                    a.isBlendingEnabled = true
                    if maximum {
                        a.rgbBlendOperation = .max
                        a.alphaBlendOperation = .max
                    }
                    a.sourceRGBBlendFactor = .one
                    a.destinationRGBBlendFactor = .one
                    a.sourceAlphaBlendFactor = .one
                    a.destinationAlphaBlendFactor = .one
                }
                if fading {
                    a.isBlendingEnabled = true
                    a.sourceRGBBlendFactor = .zero
                    a.sourceAlphaBlendFactor = .zero
                    a.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
                if covering {
                    a.isBlendingEnabled = true
                    a.sourceRGBBlendFactor = .zero
                    a.sourceAlphaBlendFactor = .zero
                    a.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    a.destinationAlphaBlendFactor = .one
                }
                if over {
                    a.isBlendingEnabled = true
                    a.sourceRGBBlendFactor = .one
                    a.sourceAlphaBlendFactor = .zero
                    a.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
                if droppingAlpha {
                    a.isBlendingEnabled = true
                    a.alphaBlendOperation = .min
                    a.sourceRGBBlendFactor = .one
                    a.destinationRGBBlendFactor = .one
                }
            }
            do {
                return try device.makeRenderPipelineState(descriptor: d)
            } catch {
                print("Pipeline \(fragment) failed: \(error)")
                return nil
            }
        }

        wetStepPSO = library.makeFunction(name: "wet_tile_step").flatMap {
            try? device.makeComputePipelineState(function: $0)
        }
        guard let stamp = pipeline("stamp_vert", "stamp_frag", [.rgba16Float, .rgba16Float], additive: true),
              let layerP = pipeline("stamp_vert", "stamp_layer_frag", [.rgba16Float], maximum: true),
              let transfer = pipeline("fs_vert", "transfer_frag", [.rgba16Float, .rgba16Float], additive: true),
              let step = pipeline("fs_vert", "step_frag", [.rgba16Float, .rgba16Float]),
              let gen = pipeline("fs_vert", "papergen_frag", [.rgba8Unorm]),
              let comp = pipeline("fs_vert", "composite_frag", [.bgra8Unorm]),
              let fineP = pipeline("stamp_vert", "stamp_fine_frag", [.rgba16Float], maximum: true),
              let merge = pipeline("fs_vert", "fold_frag", [.rgba16Float], additive: true),
              let cover = pipeline("fs_vert", "cover_frag", [.rgba16Float, .rgba16Float], covering: true),
              let coverFine = pipeline("fs_vert", "cover_fine_frag", [.rgba16Float], covering: true),
              let coverMixed = pipeline("fs_vert", "cover_fine_frag", [.rgba16Float], fading: true),
              let dropAlpha = pipeline("fs_vert", "nothing_frag", [.rgba16Float], droppingAlpha: true),
              let copy = pipeline("fs_vert", "copy_frag", [.rgba16Float]),
              let erase = pipeline("fs_vert", "erase_frag", [.rgba16Float, .rgba16Float], fading: true),
              let eraseFine = pipeline("fs_vert", "erase_fine_frag", [.rgba16Float], fading: true) else { return nil }
        sensePSO = pipeline("snow_fs_vert", "snow_sense_frag", [.r8Unorm])
        castCoverPSO = pipeline("fs_vert", "cast_cover_frag", [.r8Unorm])
        castBlurPSO = pipeline("fs_vert", "cast_blur_frag", [.r8Unorm])
        sealCoverPSO = pipeline("fs_vert", "seal_cover_frag", [.rgba16Float, .rgba16Float], fading: true)
        sealFinePSO = pipeline("fs_vert", "seal_fine_frag", [.rgba16Float], over: true)
        sealFilmPSO = pipeline("fs_vert", "seal_film_frag", [.rgba16Float], additive: true)
        erasePSO = erase
        eraseFinePSO = eraseFine
        finePSO = fineP
        mergePSO = merge
        coverPSO = cover
        coverFinePSO = coverFine
        coverMixedPSO = coverMixed
        dropAlphaPSO = dropAlpha
        copyPSO = copy
        stampPSO = stamp
        layerPSO = layerP
        transferPSO = transfer
        stepPSO = step
        genPSO = gen
        compositePSO = comp

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: sd) else { return nil }
        self.sampler = sampler
        sd.mipFilter = .linear
        guard let mipSampler = device.makeSamplerState(descriptor: sd) else { return nil }
        self.mipSampler = mipSampler

        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 1, height: 1, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .private
        guard let empty = device.makeTexture(descriptor: td) else { return nil }
        if let cb = queue.makeCommandBuffer() {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = empty
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rp.colorAttachments[0].storeAction = .store
            cb.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
            cb.commit()
        }
        emptyFineTex = empty
    }
}

/// Owns the ink/water textures of one sheet and runs the simulation on them.
final class PaperRenderer {
    static func prewarm() {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        _ = PaperPipelines.shared(for: device)
    }

    let device: MTLDevice
    let queue: MTLCommandQueue

    private let stampPSO: MTLRenderPipelineState
    private let layerPSO: MTLRenderPipelineState
    private let transferPSO: MTLRenderPipelineState
    private let wetStepPSO: MTLComputePipelineState?
    private let stepPSO: MTLRenderPipelineState
    private let genPSO: MTLRenderPipelineState
    private let compositePSO: MTLRenderPipelineState
    private let finePSO: MTLRenderPipelineState
    private let mergePSO: MTLRenderPipelineState
    private let coverPSO: MTLRenderPipelineState
    private let coverFinePSO: MTLRenderPipelineState
    /// The same where gold is laid over white or white over gold: the film already there is hidden too.
    private let coverMixedPSO: MTLRenderPipelineState
    private let sealFilmPSO: MTLRenderPipelineState?
    private let dropAlphaPSO: MTLRenderPipelineState
    private let copyPSO: MTLRenderPipelineState
    private let erasePSO: MTLRenderPipelineState
    private let eraseFinePSO: MTLRenderPipelineState
    /// 印章: takes the ink under a seal's print off the sheet, and lays the paste in the detail layer.
    private let sealCoverPSO: MTLRenderPipelineState?
    private let sealFinePSO: MTLRenderPipelineState?
    /// Reads how much ink covers the sheet, coarsely, for whatever lies on the strokes (snow).
    private let sensePSO: MTLRenderPipelineState?
    private let castCoverPSO: MTLRenderPipelineState?
    private let castBlurPSO: MTLRenderPipelineState?
    private let sampler: MTLSamplerState
    /// For the copybook's picture, shown far smaller than it is stored more often than not.
    private let mipSampler: MTLSamplerState
    private let emptyFineTex: MTLTexture
    /// 字帖: where the picture to write over lies. Shown once its picture is set too.
    var copybook: Copybook?
    private var copyTex: MTLTexture?
    var hasCopybookImage: Bool { copyTex != nil }

    private(set) var width = 0
    private(set) var height = 0
    private var wet: [MTLTexture] = []
    private var dry: [MTLTexture] = []
    private var paperTex: MTLTexture?
    /// The stroke in progress (max-blended) and the part of it already put on the sheet.
    private var layer: MTLTexture?
    private var layerDone: MTLTexture?
    private var cur = 0

    typealias Box = (x0: Int, y0: Int, x1: Int, y1: Int)
    private static func union(_ a: Box?, _ b: Box) -> Box {
        guard let a else { return b }
        return (min(a.x0, b.x0), min(a.y0, b.y0), max(a.x1, b.x1), max(a.y1, b.y1))
    }
    private static func intersect(_ a: Box, _ b: Box) -> Box? {
        let x0 = max(a.x0, b.x0), y0 = max(a.y0, b.y0)
        let x1 = min(a.x1, b.x1), y1 = min(a.y1, b.y1)
        return x1 > x0 && y1 > y0 ? (x0, y0, x1, y1) : nil
    }
    private static let fineTileSize = 128
    private struct FinePatch {
        var box: Box
        var tex: MTLTexture
        var bytes: Int { (box.x1 - box.x0) * (box.y1 - box.y0) * 8 }
    }

    // The simulation is too coarse to show a small brush at life size, and making it finer would
    // cost memory by the square and slow the ink's spread. So the pigment that fixes where the
    // hairs touch is kept apart, at the resolution of the screen: `fine` for finished strokes,
    // `fineStroke` (max-blended) for the one being written. Only the part that travels with the
    // water goes through the simulation, and that part is soft by nature.
    private var fine: MTLTexture?
    private var fineStroke: MTLTexture?
    private(set) var fineWidth = 0
    private(set) var fineHeight = 0
    /// Detail px per sim px.
    private var fineScale: Float = 1
    /// Share of the pigment that fixes where it lands.
    private let fixedShare: Float = 0.72
    /// Part of `fineStroke` written to since it was last folded into `fine`.
    private var fineBox: Box?
    /// Part of `fine` that may hold ink.
    private var fineContent: Box?
    /// `fine` tiles backed up on first touch during the open step.
    private var pendingFine: [FinePatch] = []
    private var pendingFineTiles: Set<Int> = []
    /// What lies on the sheet as a film instead of dyeing it: 泥金 and 白墨.
    private struct Films: OptionSet {
        let rawValue: UInt8
        static let gold = Films(rawValue: 1), white = Films(rawValue: 2)
    }
    /// What there may be on the sheet, and what the stroke not yet folded in is of (one at most).
    private var films: Films = []
    private var strokeFilm: Films = []
    /// Which simulation tiles may hold 泥金 gold, so tilting repaints only them.
    private var goldTiles: [Bool] = []
    private var stepHadGoldTiles: [Bool] = []
    /// Whether there is any 泥金 gold on the sheet.
    var hasGold: Bool { films.contains(.gold) }
    /// Simulation-space rectangles covering every tile that may hold gold, coalesced into 2D runs.
    var goldRects: [Box] {
        guard films.contains(.gold), tilesX > 0, goldTiles.count == tilesX * tilesY else { return [] }
        var pending = goldTiles
        if strokeFilm == .gold, let fb = fineBox {
            markTiles(&pending, fineBox: fb)
        }
        var rects: [Box] = []
        for i in pending.indices where pending[i] {
            let x = i % tilesX, y = i / tilesX
            var xEnd = x + 1, yEnd = y + 1
            while xEnd < tilesX, pending[y * tilesX + xEnd] { xEnd += 1 }
            while yEnd < tilesY, (x..<xEnd).allSatisfy({ pending[yEnd * tilesX + $0] }) {
                yEnd += 1
            }
            for row in y..<yEnd {
                for col in x..<xEnd { pending[row * tilesX + col] = false }
            }
            rects.append((x * tileSize, y * tileSize, min(width, xEnd * tileSize), min(height, yEnd * tileSize)))
        }
        return rects
    }

    private func markTiles(_ tiles: inout [Bool], simBox box: Box) {
        guard tilesX > 0, tiles.count == tilesX * tilesY, box.x1 > box.x0, box.y1 > box.y0 else { return }
        let tx0 = max(0, box.x0 / tileSize), ty0 = max(0, box.y0 / tileSize)
        let tx1 = min(tilesX - 1, (box.x1 - 1) / tileSize), ty1 = min(tilesY - 1, (box.y1 - 1) / tileSize)
        guard tx1 >= tx0, ty1 >= ty0 else { return }
        for ty in ty0...ty1 {
            for tx in tx0...tx1 { tiles[ty * tilesX + tx] = true }
        }
    }

    private func markTiles(_ tiles: inout [Bool], fineBox fb: Box) {
        let s = max(fineScale, 1e-4)
        let sim: Box = (Int(Float(fb.x0) / s), Int(Float(fb.y0) / s),
                        Int((Float(fb.x1) / s).rounded(.up)), Int((Float(fb.y1) / s).rounded(.up)))
        markTiles(&tiles, simBox: sim)
    }

    /// What one history step puts back: the sheet as it was, inside the area the step touched.
    private struct UndoEntry {
        var x: Int, y: Int, w: Int, h: Int
        var wet: MTLTexture, dry: MTLTexture
        var finePatches: [FinePatch] = []
        var films: Films = []
        var goldTiles: [Bool] = []
        /// The caller's name for the step, handed back when it is undone or redone.
        var tag = 0
        var bytes: Int {
            w * h * 16 + finePatches.reduce(0) { $0 + $1.bytes }
        }
    }
    private var undoStack: [UndoEntry] = []
    private var redoStack: [UndoEntry] = []
    private var undoBytes = 0
    /// How much of the history is kept: so many steps, and so many bytes of what they put back.
    var maxUndoSteps = 200
    var undoBudget = 480 << 20
    /// The sheet as it was when the step in progress began.
    private var base: (wet: MTLTexture, dry: MTLTexture)?
    // Tiles that may differ from the previous stroke-start snapshot.
    private var baseDirtyTiles: [Bool] = []
    private var stepOpen = false
    private var stepBox: Box?
    private var stepTag = 0
    private var stepHadFilms: Films = []

    /// The sheet in tiles, each with the simulation age until which it may still hold water (0 = dry).
    /// The simulation only runs in the wet ones, so a page of writing costs what the last few
    /// strokes cost, not the whole sheet.
    private let tileSize = 96
    private var tilesX = 0
    private var tilesY = 0
    private var tileUntil: [Double] = []
    // One word per 16×16 group. The GPU expands this footprint when water
    // reaches a group edge, so untouched parts of a wet tile cost no texel I/O.
    private var inkGroups: MTLBuffer?
    private var groupsWide: Int { (width + 15) / 16 }
    private var liveCount = 0
    private var simClock: Double = 0
    private var simAge: Double = 0
    /// Water laid by one stroke does not pile up on itself (its footprints are merged), but it
    /// does on what earlier strokes left: each tile remembers how long it still had to dry when
    /// the stroke now being written first reached it.
    private var tileCarry: [Double] = []
    private var tileStroke: [Int] = []
    private var strokeID = 0
    /// 240 steps a second keeps the explicit 8-neighbour capillary stencil strictly below its CFL limit.
    private let stepDT: Double = 1.0 / 240.0
    /// A slow frame catches up by at most a thirtieth of a second of steps.
    private let maxSteps: Int = 8

    var paper = PaperKind.presets[0]
    var guide = GuideConfig()
    /// Simulation pixels to the centimetre, for guides measured in centimetres.
    var pxPerCM: Float = 40
    /// Where the guide cells lie, nil without guides.
    var guideLayout: GuideLayout? {
        guard guide.style != .none, width > 0, height > 0, pxPerCM > 0 else { return nil }
        return guide.layout(widthCM: Double(Float(width) / pxPerCM), heightCM: Double(Float(height) / pxPerCM))
    }
    /// Water evaporation per second.
    var evaporation: Float = 0.25
    /// 投影 of the ink on the paper behind it, nil for none.
    var cast: CastShadow? {
        didSet {
            guard cast == nil else { return }
            castMaps = nil
            castBoxes = []
        }
    }
    /// The ink's shape on a grid over the sheet: as it is, blurred across, and blurred both ways.
    private struct CastMaps {
        let cover: MTLTexture
        var half: MTLTexture?
        var soft: MTLTexture?
        /// What it was blurred by, in sheet pixels.
        var sigma: Float
        /// None of it is up to date.
        var whole = true
        /// `cover` is up to date, only `half`/`soft` need re-blurring.
        var reblur = false
    }
    private var castMaps: CastMaps?
    /// Where the ink has changed since.
    private var castBoxes: [Box] = []
    private var castTick = 0
    /// Brush-tip hover shadow: uv.xy, height, strength.
    var hover = SIMD4<Float>(repeating: 0)

    var canUndo: Bool { (stepOpen && stepBox != nil) || !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isWet: Bool { liveCount > 0 }

    init?(device: MTLDevice) {
        guard let queue = device.makeCommandQueue(),
              let pipes = PaperPipelines.shared(for: device) else { return nil }
        self.device = device
        self.queue = queue
        wetStepPSO = pipes.wetStepPSO
        stampPSO = pipes.stampPSO
        layerPSO = pipes.layerPSO
        transferPSO = pipes.transferPSO
        stepPSO = pipes.stepPSO
        genPSO = pipes.genPSO
        compositePSO = pipes.compositePSO
        finePSO = pipes.finePSO
        mergePSO = pipes.mergePSO
        coverPSO = pipes.coverPSO
        coverFinePSO = pipes.coverFinePSO
        coverMixedPSO = pipes.coverMixedPSO
        sealFilmPSO = pipes.sealFilmPSO
        dropAlphaPSO = pipes.dropAlphaPSO
        copyPSO = pipes.copyPSO
        erasePSO = pipes.erasePSO
        eraseFinePSO = pipes.eraseFinePSO
        sensePSO = pipes.sensePSO
        castCoverPSO = pipes.castCoverPSO
        castBlurPSO = pipes.castBlurPSO
        sealCoverPSO = pipes.sealCoverPSO
        sealFinePSO = pipes.sealFinePSO
        sampler = pipes.sampler
        mipSampler = pipes.mipSampler
        emptyFineTex = pipes.emptyFineTex
    }

    // MARK: Copybook

    /// The copybook's picture, or nil to take it away. It outlives the sheet.
    func setCopybookImage(_ image: UIImage?) {
        copyTex = nil
        guard let cg = image?.cgImage else { return }
        copyTex = imageTexture(cg, maxSide: 2400)
    }

    // MARK: Decoration

    /// 装饰: printed on the paper, under the guides, the copybook and the ink. Covers the sheet.
    private var decorTex: MTLTexture?
    /// A 斗方: only the square stood on its corner inside the sheet is paper.
    var diamond = false
    func setDecorImage(_ image: UIImage?) {
        decorTex = image?.cgImage.flatMap { imageTexture($0, maxSide: 8192) }
    }

    /// A premultiplied, mipmapped texture of a picture, no more than `maxSide` along either side.
    private func imageTexture(_ cg: CGImage, maxSide: Int, mipmapsInto batchCB: MTLCommandBuffer? = nil) -> MTLTexture? {
        let side = max(cg.width, cg.height)
        // Fast path: `UIGraphicsImageRenderer` already produces premultiplied 32-bit sRGB pixels
        // at the target size, so upload straight from its backing buffer without a second bitmap copy.
        if side <= maxSide, cg.width > 0, cg.height > 0,
           cg.bitsPerComponent == 8, cg.bitsPerPixel == 32,
           cg.colorSpace?.model == .rgb {
            let order = cg.bitmapInfo.intersection(.byteOrderMask)
            let directFormat: MTLPixelFormat? = if order == .byteOrder32Little, cg.alphaInfo == .premultipliedFirst {
                .bgra8Unorm
            } else if (order == .byteOrderDefault || order == .byteOrder32Big), cg.alphaInfo == .premultipliedLast {
                .rgba8Unorm
            } else {
                nil
            }
            if let directFormat,
               let cfData = cg.dataProvider?.data,
               CFDataGetLength(cfData) >= cg.bytesPerRow * cg.height,
               let ptr = CFDataGetBytePtr(cfData) {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: directFormat, width: cg.width, height: cg.height, mipmapped: true)
                d.usage = [.shaderRead, .renderTarget]
                if let tex = device.makeTexture(descriptor: d) {
                    tex.replace(region: MTLRegionMake2D(0, 0, cg.width, cg.height), mipmapLevel: 0, withBytes: ptr, bytesPerRow: cg.bytesPerRow)
                    if let batchCB {
                        if let blit = batchCB.makeBlitCommandEncoder() {
                            blit.generateMipmaps(for: tex)
                            blit.endEncoding()
                        }
                    } else if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
                        blit.generateMipmaps(for: tex)
                        blit.endEncoding()
                        cb.commit()
                    }
                    return tex
                }
            }
        }
        let k = min(1, Double(maxSide) / Double(max(1, side)))
        let w = max(1, Int((Double(cg.width) * k).rounded())), h = max(1, Int((Double(cg.height) * k).rounded()))
        // Premultiplied RGBA, top row first, in the screen's own colours.
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let bytes = ctx.data else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = [.shaderRead, .renderTarget]
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: ctx.bytesPerRow)
        if let batchCB {
            if let blit = batchCB.makeBlitCommandEncoder() {
                blit.generateMipmaps(for: tex)
                blit.endEncoding()
            }
        } else if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
        }
        return tex
    }

    // MARK: Sheet setup

    private var maxTextureSide: Int {
        #if targetEnvironment(simulator)
        return 8192
        #else
        return device.supportsFamily(.apple3) ? 16384 : 8192
        #endif
    }

    private func makeTexture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, storage: MTLStorageMode = .shared, writable: Bool = false) -> MTLTexture? {
        let side = maxTextureSide
        let cw = max(1, min(side, w)), ch = max(1, min(side, h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: cw, height: ch, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        if writable { d.usage.insert(.shaderWrite) }
        d.storageMode = storage
        return device.makeTexture(descriptor: d)
    }

    /// Allocates the sheet's core simulation, detail and paper textures without blocking the
    /// calling thread. Stroke-only scratch layers (`fineStroke`, `layer`, `layerDone` — ~195 MB
    /// on a full sheet) are created lazily on first stroke so opening a work to view is lighter.
    private func allocateSheet(width rawW: Int, height rawH: Int, detail: Float = 1) -> Bool {
        let maxSideInt = maxTextureSide
        let rw = max(1, rawW), rh = max(1, rawH)
        let fit = min(1.0, Double(maxSideInt) / Double(max(rw, rh)))
        let w = max(1, min(maxSideInt, Int((Double(rw) * fit).rounded())))
        let h = max(1, min(maxSideInt, Int((Double(rh) * fit).rounded())))
        // 16 Mpx of RGBA16F is 128 MB, and there are two such textures.
        let cap = (16_000_000 / Float(max(1, w * h))).squareRoot()
        // Nor longer on a side than a texture may be: a couplet's lines run nearly two metres.
        let maxSide = Float(maxSideInt)
        let sideCap = maxSide / Float(max(w, h))
        let newFineScale = min(sideCap, max(1, min(detail, cap)))
        let newFineWidth = max(1, min(maxSideInt, Int((Float(w) * newFineScale).rounded())))
        let newFineHeight = max(1, min(maxSideInt, Int((Float(h) * newFineScale).rounded())))
        let newGroupsLen = ((w + 15) / 16) * ((h + 15) / 16) * 4
        guard let f = makeTexture(.rgba16Float, newFineWidth, newFineHeight),
              let w0 = makeTexture(.rgba16Float, w, h, storage: .private, writable: true),
              let w1 = makeTexture(.rgba16Float, w, h, storage: .private, writable: true),
              let d0 = makeTexture(.rgba16Float, w, h, writable: true),
              let d1 = makeTexture(.rgba16Float, w, h, writable: true),
              let pt = makeTexture(.rgba8Unorm, w, h, storage: .private),
              let newInkGroups = device.makeBuffer(length: newGroupsLen, options: .storageModePrivate) else {
            return false
        }
        width = w
        height = h
        fineScale = newFineScale
        fineWidth = newFineWidth
        fineHeight = newFineHeight
        fine = f
        fineStroke = nil
        fineBox = nil
        fineContent = nil
        pendingFine = []
        pendingFineTiles = []
        redoStack = []
        wet = [w0, w1]
        dry = [d0, d1]
        paperTex = pt
        layer = nil
        layerDone = nil
        undoStack = []
        undoBytes = 0
        base = nil
        stepOpen = false
        stepBox = nil
        stepHadFilms = []
        films = []
        strokeFilm = []
        cur = 0
        tilesX = (w + tileSize - 1) / tileSize
        tilesY = (h + tileSize - 1) / tileSize
        tileUntil = Array(repeating: 0, count: tilesX * tilesY)
        tileCarry = Array(repeating: 0, count: tileUntil.count)
        tileStroke = Array(repeating: -1, count: tileUntil.count)
        baseDirtyTiles = Array(repeating: true, count: tileUntil.count)
        goldTiles = Array(repeating: false, count: tileUntil.count)
        stepHadGoldTiles = []
        inkGroups = newInkGroups
        castMaps = nil
        liveCount = 0
        simClock = 0
        simAge = 0
        return true
    }

    private func ensureStrokeTextures(clearingInto cb: MTLCommandBuffer, clearLayers: Bool = true) {
        if layer == nil || layerDone == nil {
            layer = makeTexture(.rgba16Float, width, height, storage: .private)
            layerDone = makeTexture(.rgba16Float, width, height, storage: .private)
            if clearLayers {
                for tex in [layer, layerDone].compactMap({ $0 }) { encodeClear(tex, into: cb) }
            }
        }
        if fineStroke == nil, !Perf.noFine, fineWidth > 0, fineHeight > 0,
           let fs = makeTexture(.rgba16Float, fineWidth, fineHeight, storage: .private) {
            fineStroke = fs
            encodeClear(fs, into: cb)
        }
    }

    @discardableResult
    private static func waitGPU(_ cb: MTLCommandBuffer) async -> Bool {
        await withCheckedContinuation { cont in
            cb.addCompletedHandler { done in cont.resume(returning: done.status == .completed) }
            cb.commit()
        }
    }

    /// Builds and fully populates a sheet off the main thread without blocking any thread on
    /// `waitUntilCompleted()`, ready to be handed straight to `PaperCanvasView`.
    static func prepare(device: MTLDevice, paper: PaperKind, guide: GuideConfig, evaporation: Float,
                        widthCM: Double, heightCM: Double, screenPxPerCM: Double,
                        ink: Data?, fine: Data?, decor: Decor?, diamond: Bool,
                        copybook: Copybook?, copybookImage: UIImage?) async -> (renderer: PaperRenderer, pxPerCM: Float)? {
        let size = simulationSize(widthCM: widthCM, heightCM: heightCM)
        let detail = Float(screenPxPerCM / size.pxPerCM)
        guard let renderer = PaperRenderer(device: device) else { return nil }
        renderer.paper = paper
        renderer.guide = guide
        renderer.evaporation = evaporation
        renderer.pxPerCM = Float(size.pxPerCM)
        renderer.diamond = diamond
        renderer.copybook = copybook
        guard renderer.allocateSheet(width: size.width, height: size.height, detail: detail) else { return nil }

        let validInk = (ink?.count == renderer.width * renderer.height * 8) ? ink : nil
        var clearTask: Task<Bool, Never>?
        if let cb1 = renderer.queue.makeCommandBuffer() {
            for i in 0..<renderer.wet.count {
                let rp = MTLRenderPassDescriptor()
                rp.colorAttachments[0].texture = renderer.wet[i]
                rp.colorAttachments[0].loadAction = .clear
                rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                rp.colorAttachments[0].storeAction = .store
                if validInk == nil {
                    rp.colorAttachments[1].texture = renderer.dry[i]
                    rp.colorAttachments[1].loadAction = .clear
                    rp.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                    rp.colorAttachments[1].storeAction = .store
                }
                cb1.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
            }
            if let fineTex = renderer.fine { renderer.encodeClear(fineTex, into: cb1) }
            if let inkGroups = renderer.inkGroups, let blit = cb1.makeBlitCommandEncoder() {
                blit.fill(buffer: inkGroups, range: 0..<inkGroups.length, value: 0)
                blit.endEncoding()
            }
            renderer.encodePaperGen(into: cb1)
            clearTask = Task { await waitGPU(cb1) }
        }

        // While the GPU clears wet/fine and synthesizes the paper fibres, populate dry[0] and
        // rasterize any printed decoration on the CPU in parallel.
        if let validInk {
            validInk.withUnsafeBytes { raw in
                renderer.dry[0].replace(region: MTLRegionMake2D(0, 0, renderer.width, renderer.height),
                                        mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: renderer.width * 8)
            }
        }
        let decorImage: UIImage? = if let decor, !decor.isEmpty {
            DecorPainter.image(decor, widthCM: widthCM, heightCM: heightCM,
                               layout: guide.layout(widthCM: widthCM, heightCM: heightCM),
                               longSide: min(6144, max(renderer.fineWidth, renderer.fineHeight)),
                               diamond: diamond)
        } else {
            nil
        }

        let cleared = await (clearTask?.value ?? false)
        if !cleared || Task.isCancelled { return nil }

        guard let cb2 = renderer.queue.makeCommandBuffer() else { return nil }
        if validInk != nil, let blit = cb2.makeBlitCommandEncoder() {
            blit.copy(from: renderer.dry[0], to: renderer.dry[1])
            blit.endEncoding()
        }
        if let fine {
            renderer.encodeLoadFine(fine, into: cb2)
        }
        if let cg = decorImage?.cgImage {
            renderer.decorTex = renderer.imageTexture(cg, maxSide: 8192, mipmapsInto: cb2)
        }
        if let cg = copybookImage?.cgImage {
            renderer.copyTex = renderer.imageTexture(cg, maxSide: 2400, mipmapsInto: cb2)
        }
        guard await waitGPU(cb2) else { return nil }
        return (renderer, Float(size.pxPerCM))
    }

    /// Lays out a fresh, blank sheet. `detail` is how many times finer than the simulation the
    /// crisp layer should be (the screen's own resolution, memory allowing).
    /// Returns false without disturbing the existing sheet if any Metal allocation fails.
    @discardableResult
    func resize(width rawW: Int, height rawH: Int, detail: Float = 1) -> Bool {
        guard allocateSheet(width: rawW, height: rawH, detail: detail) else { return false }
        clear()
        regeneratePaper()
        return true
    }

    func clear() {
        guard let cb = queue.makeCommandBuffer() else { return }
        for i in 0..<wet.count {
            let rp = MTLRenderPassDescriptor()
            for (slot, tex) in [wet[i], dry[i]].enumerated() {
                rp.colorAttachments[slot].texture = tex
                rp.colorAttachments[slot].loadAction = .clear
                rp.colorAttachments[slot].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                rp.colorAttachments[slot].storeAction = .store
            }
            cb.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
        }
        for tex in [fine, fineStroke].compactMap({ $0 }) { encodeClear(tex, into: cb) }
        if let inkGroups, let blit = cb.makeBlitCommandEncoder() {
            blit.fill(buffer: inkGroups, range: 0..<inkGroups.length, value: 0)
            blit.endEncoding()
        } else {
            inkGroups = nil
        }

        fineBox = nil
        fineContent = nil
        films = []
        strokeFilm = []
        cb.commit()
        cb.waitUntilCompleted()
        baseDirtyTiles = Array(repeating: true, count: tileUntil.count)
        goldTiles = Array(repeating: false, count: tileUntil.count)
        for i in tileUntil.indices { tileUntil[i] = 0 }
        liveCount = 0
        simClock = 0
        strokeID += 1
        castStale(nil)
    }

    private func tileRect(_ tx0: Int, _ ty: Int, _ tx1: Int) -> Box {
        (tx0 * tileSize, ty * tileSize, min(width, tx1 * tileSize), min(height, (ty + 1) * tileSize))
    }

    /// Also wake the one-pixel perimeter: new water can cross a group boundary
    /// on the very first simulation step after a stamp or a history restore.
    private func markInkGroups(_ blit: MTLBlitCommandEncoder, _ box: Box) {
        guard let inkGroups else { return }
        let x0 = max(0, box.x0 - 1) / 16, x1 = min(width - 1, box.x1) / 16
        let y0 = max(0, box.y0 - 1) / 16, y1 = min(height - 1, box.y1) / 16
        for y in y0...y1 {
            let start = (y * groupsWide + x0) * 4
            blit.fill(buffer: inkGroups, range: start..<(start + (x1 - x0 + 1) * 4), value: 1)
        }
    }

    /// Keeps the tiles under `box` simulating until `untilAge` (in simulation seconds).
    private func markLive(_ box: Box, until untilAge: Double) {
        guard tilesX > 0, box.x1 > box.x0, box.y1 > box.y0 else { return }
        if liveCount == 0 { simClock = 0 }
        let tx0 = max(0, box.x0 / tileSize), ty0 = max(0, box.y0 / tileSize)
        let tx1 = min(tilesX - 1, (box.x1 - 1) / tileSize), ty1 = min(tilesY - 1, (box.y1 - 1) / tileSize)
        guard tx1 >= tx0, ty1 >= ty0 else { return }
        for ty in ty0...ty1 {
            for tx in tx0...tx1 {
                let i = ty * tilesX + tx
                baseDirtyTiles[i] = true
                if tileUntil[i] == 0 { liveCount += 1 }
                tileUntil[i] = max(tileUntil[i], untilAge)
            }
        }
    }

    /// Keeps the tiles under `box` simulating for the `drying` seconds this stroke's water needs,
    /// on top of whatever earlier strokes left there still wet: water from crossing strokes adds up.
    private func markWet(_ box: Box, drying: Double) {
        guard tilesX > 0, box.x1 > box.x0, box.y1 > box.y0 else { return }
        if liveCount == 0 { simClock = 0 }
        let tx0 = max(0, box.x0 / tileSize), ty0 = max(0, box.y0 / tileSize)
        let tx1 = min(tilesX - 1, (box.x1 - 1) / tileSize), ty1 = min(tilesY - 1, (box.y1 - 1) / tileSize)
        guard tx1 >= tx0, ty1 >= ty0 else { return }
        let longest = dryingTime
        for ty in ty0...ty1 {
            for tx in tx0...tx1 {
                let i = ty * tilesX + tx
                baseDirtyTiles[i] = true
                if tileStroke[i] != strokeID {
                    tileStroke[i] = strokeID
                    tileCarry[i] = max(0, tileUntil[i] - simAge)
                }
                if tileUntil[i] == 0 { liveCount += 1 }
                tileUntil[i] = max(tileUntil[i], simAge + min(longest, tileCarry[i] + drying))
            }
        }
    }

    /// The wet tiles, as one rectangle per run along each row.
    /// Tiles that dried out in the last simulation call; they want one last redraw.
    private(set) var retiredRects: [Box] = []
    var wetRects: [Box] { liveRects() }

    private func liveRects() -> [Box] {
        var rects: [Box] = []
        for ty in 0..<tilesY {
            var tx = 0
            while tx < tilesX {
                guard tileUntil[ty * tilesX + tx] > 0 else {
                    tx += 1
                    continue
                }
                let start = tx
                while tx < tilesX, tileUntil[ty * tilesX + tx] > 0 { tx += 1 }
                rects.append(tileRect(start, ty, tx))
            }
        }
        return rects
    }

    private func encodeClear(_ tex: MTLTexture, into cb: MTLCommandBuffer) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = tex
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.colorAttachments[0].storeAction = .store
        cb.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
    }

    private func encodePaperGen(into cb: MTLCommandBuffer) {
        guard let paperTex else { return }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = paperTex
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        var seed: Float = 0
        for ch in paper.id.unicodeScalars { seed = (seed * 31 + Float(ch.value)).truncatingRemainder(dividingBy: 97) }
        var u = PaperGenUniforms(a: SIMD4(seed, Float(paper.fiber), 3.0, Float(paper.flecks)))
        enc.setRenderPipelineState(genPSO)
        enc.setFragmentBytes(&u, length: MemoryLayout<PaperGenUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Builds the fibre structure of the current paper kind.
    func regeneratePaper() {
        guard let cb = queue.makeCommandBuffer() else { return }
        encodePaperGen(into: cb)
        cb.commit()
    }

    // MARK: Undo

    private func copyBox(_ blit: MTLBlitCommandEncoder, from: MTLTexture, at origin: (Int, Int), size: (Int, Int),
                         to: MTLTexture, at target: (Int, Int)) {
        blit.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: origin.0, y: origin.1, z: 0),
                  sourceSize: MTLSize(width: size.0, height: size.1, depth: 1),
                  to: to, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: target.0, y: target.1, z: 0))
    }

    private func snapshot(_ blit: MTLBlitCommandEncoder, of tex: MTLTexture, _ box: Box) -> MTLTexture? {
        let w = box.x1 - box.x0, h = box.y1 - box.y0
        guard let copy = makeTexture(.rgba16Float, w, h, storage: .private) else { return nil }
        copyBox(blit, from: tex, at: (box.x0, box.y0), size: (w, h), to: copy, at: (0, 0))
        return copy
    }

    /// Throws the whole history away. The sheet stays as it is.
    func forgetHistory() {
        closeStep()
        undoStack.removeAll()
        redoStack.removeAll()
        undoBytes = 0
    }

    private func clearRedo() {
        for e in redoStack { undoBytes -= e.bytes }
        redoStack.removeAll()
    }

    private func trimHistory(preservingRedoTop: Bool) {
        while undoStack.count > maxUndoSteps {
            undoBytes -= undoStack.removeFirst().bytes
        }
        while undoBytes > undoBudget {
            if undoStack.count > (preservingRedoTop ? 0 : 1) {
                undoBytes -= undoStack.removeFirst().bytes
            } else if redoStack.count > (preservingRedoTop ? 1 : 0) {
                undoBytes -= redoStack.removeFirst().bytes
            } else {
                break
            }
        }
    }

    /// Keeps what the detail layer holds inside `box`, tile by tile, before the open step writes
    /// to it directly. Only where there is ink to lose, unless `beyondContent`: what lays ink down
    /// where there was none (a seal) needs the bare sheet kept too, to be taken back to it.
    private func backupFineRegion(_ blit: MTLBlitCommandEncoder, _ box: Box, beyondContent: Bool = false) {
        guard let fine, let content = beyondContent ? (0, 0, fineWidth, fineHeight) : fineContent,
              let hit = Self.intersect(box, content) else { return }
        let ts = Self.fineTileSize
        let cols = max(1, (fineWidth + ts - 1) / ts)
        let rows = max(1, (fineHeight + ts - 1) / ts)
        let tx0 = max(0, hit.x0 / ts), ty0 = max(0, hit.y0 / ts)
        let tx1 = min(cols - 1, (hit.x1 - 1) / ts), ty1 = min(rows - 1, (hit.y1 - 1) / ts)
        guard tx1 >= tx0, ty1 >= ty0 else { return }
        for ty in ty0...ty1 {
            for tx in tx0...tx1 {
                if pendingFineTiles.contains(ty * cols + tx) { continue }
                var xEnd = tx + 1
                while xEnd <= tx1, !pendingFineTiles.contains(ty * cols + xEnd) { xEnd += 1 }
                var yEnd = ty + 1
                while yEnd <= ty1, (tx..<xEnd).allSatisfy({ !pendingFineTiles.contains(yEnd * cols + $0) }) {
                    yEnd += 1
                }
                let rawTile: Box = (tx * ts, ty * ts, min(fineWidth, xEnd * ts), min(fineHeight, yEnd * ts))
                guard let tb = Self.intersect(rawTile, content), let snap = snapshot(blit, of: fine, tb) else { continue }
                for r in ty..<yEnd {
                    for c in tx..<xEnd { pendingFineTiles.insert(r * cols + c) }
                }
                pendingFine.append(FinePatch(box: tb, tex: snap))
            }
        }
    }

    /// Files the step in progress as a history entry (what the sheet looked like before it,
    /// inside the area it touched) and folds the finished stroke's detail into the sheet.
    /// Safe to call at any time; after it, the whole history is in the stacks.
    private func closeStep() {
        defer {
            stepOpen = false
            stepBox = nil
            pendingFine = []
            pendingFineTiles = []
        }
        guard let cb = queue.makeCommandBuffer() else { return }
        var entry: UndoEntry?
        if let blit = cb.makeBlitCommandEncoder() {
            if stepOpen, let box = stepBox, let base, box.x1 > box.x0, box.y1 > box.y0,
               let wetSnap = snapshot(blit, of: base.wet, box),
               let drySnap = snapshot(blit, of: base.dry, box) {
                var e = UndoEntry(x: box.x0, y: box.y0, w: box.x1 - box.x0, h: box.y1 - box.y0,
                                  wet: wetSnap, dry: drySnap, films: stepHadFilms, goldTiles: stepHadGoldTiles, tag: stepTag)
                var fineOK = true
                if !pendingFine.isEmpty {
                    e.finePatches = pendingFine
                } else if let fb = fineBox, let fine {
                    if let fineSnap = snapshot(blit, of: fine, fb) {
                        e.finePatches = [FinePatch(box: fb, tex: fineSnap)]
                    } else {
                        fineOK = false
                    }
                }
                if fineOK { entry = e }
            }
            blit.endEncoding()
        }
        if let fb = fineBox, let fine, let fineStroke {
            var sign = foldSign
            if !strokeFilm.isEmpty { encodeCover(into: cb, under: fineStroke, fine: fine, fb) }
            if strokeFilm == .gold { markTiles(&goldTiles, fineBox: fb) }
            strokeFilm = []
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = fine
            rp.colorAttachments[0].loadAction = .load
            rp.colorAttachments[0].storeAction = .store
            if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
                enc.setScissorRect(MTLScissorRect(x: fb.x0, y: fb.y0, width: fb.x1 - fb.x0, height: fb.y1 - fb.y0))
                enc.setRenderPipelineState(mergePSO)
                enc.setFragmentBytes(&sign, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                enc.setFragmentTexture(fineStroke, index: 0)
                enc.setFragmentSamplerState(sampler, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
            encodeClear(fineStroke, into: cb)
            fineContent = Self.union(fineContent, fb)
            fineBox = nil
        }
        cb.commit()
        if let entry {
            clearRedo()
            undoStack.append(entry)
            undoBytes += entry.bytes
            trimHistory(preservingRedoTop: false)
        }
    }

    /// Takes the ink under the finished stroke's gold off the sheet, inside `fb` of the detail layer.
    private func encodeCover(into cb: MTLCommandBuffer, under stroke: MTLTexture, fine: MTLTexture, _ fb: Box) {
        func pass(_ targets: [MTLTexture], _ pso: MTLRenderPipelineState, _ box: Box) {
            let rp = MTLRenderPassDescriptor()
            for (slot, tex) in targets.enumerated() {
                rp.colorAttachments[slot].texture = tex
                rp.colorAttachments[slot].loadAction = .load
                rp.colorAttachments[slot].storeAction = .store
            }
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
            enc.setScissorRect(MTLScissorRect(x: box.x0, y: box.y0, width: box.x1 - box.x0, height: box.y1 - box.y0))
            enc.setRenderPipelineState(pso)
            enc.setFragmentTexture(stroke, index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        let box: Box = (Int(Float(fb.x0) / fineScale), Int(Float(fb.y0) / fineScale),
                        min(width, Int((Float(fb.x1) / fineScale).rounded(.up))), min(height, Int((Float(fb.y1) / fineScale).rounded(.up))))
        if box.x1 > box.x0, box.y1 > box.y0 {
            for i in 0..<2 { pass([wet[i], dry[i]], coverPSO, box) }
            // Written directly, so the undo base has to look at these tiles again.
            for y in (box.y0 / tileSize)...((box.y1 - 1) / tileSize) {
                for x in (box.x0 / tileSize)...((box.x1 - 1) / tileSize) { baseDirtyTiles[y * tilesX + x] = true }
            }
        }
        pass([fine], coverFine, fb)
    }

    /// Folded in, the stroke's film counts as gold below zero and as white above it.
    private var foldSign: SIMD4<Float> { SIMD4(1, 1, 1, strokeFilm == .white ? 1 : -1) }

    /// The stroke's film hides the ink under it; laid over the other film, it hides that as well.
    private var coverFine: MTLRenderPipelineState {
        films.subtracting(strokeFilm).isEmpty ? coverFinePSO : coverMixedPSO
    }

    /// All pixels outside these tiles are already correct in the reusable base.
    /// Coalesce neighbouring tiles so a local stroke is only two short blits.
    private func refreshUndoBase(_ blit: MTLBlitCommandEncoder, wetBase: MTLTexture, dryBase: MTLTexture) {
        let dirtyCount = baseDirtyTiles.reduce(0) { $0 + ($1 ? 1 : 0) }
        if dirtyCount * 2 >= baseDirtyTiles.count {
            blit.copy(from: wet[cur], to: wetBase)
            blit.copy(from: dry[cur], to: dryBase)
        } else if dirtyCount > 0 {
            for i in baseDirtyTiles.indices where baseDirtyTiles[i] {
                let x = i % tilesX, y = i / tilesX
                var xEnd = x + 1, yEnd = y + 1
                while xEnd < tilesX, baseDirtyTiles[y * tilesX + xEnd] { xEnd += 1 }
                while yEnd < tilesY, (x..<xEnd).allSatisfy({ baseDirtyTiles[yEnd * tilesX + $0] }) {
                    yEnd += 1
                }
                for row in y..<yEnd {
                    for col in x..<xEnd { baseDirtyTiles[row * tilesX + col] = false }
                }
                let origin = (x * tileSize, y * tileSize)
                let size = (min(width, xEnd * tileSize) - origin.0, min(height, yEnd * tileSize) - origin.1)
                copyBox(blit, from: wet[cur], at: origin, size: size, to: wetBase, at: origin)
                copyBox(blit, from: dry[cur], at: origin, size: size, to: dryBase, at: origin)
            }
        }
        // Older wet tiles may continue diffusing while the new stroke is elsewhere.
        for i in tileUntil.indices { baseDirtyTiles[i] = tileUntil[i] > 0 }
    }

    /// Call before anything that should be undoable as one step (a stroke, clearing the sheet).
    /// `tag` names the step; `undo` and `redo` hand it back.
    func beginUndoStep(wholeSheet: Bool = false, tag: Int = 0) {
        guard !wet.isEmpty else { return }
        closeStep()
        clearRedo()
        guard let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return }
        if base == nil,
           let bw = makeTexture(.rgba16Float, width, height, storage: .private),
           let bd = makeTexture(.rgba16Float, width, height, storage: .private) {
            base = (bw, bd)
        }
        if let base { refreshUndoBase(blit, wetBase: base.wet, dryBase: base.dry) }
        if wholeSheet, let fine, let content = fineContent, let snap = snapshot(blit, of: fine, content) {
            pendingFine = [FinePatch(box: content, tex: snap)]
            let ts = Self.fineTileSize
            let total = max(1, (fineWidth + ts - 1) / ts) * max(1, (fineHeight + ts - 1) / ts)
            pendingFineTiles = Set(0..<total)
        }
        blit.endEncoding()
        cb.commit()
        stepOpen = true
        stepTag = tag
        stepHadFilms = films
        stepHadGoldTiles = goldTiles
        stepBox = wholeSheet ? (0, 0, width, height) : nil
    }

    /// Takes back the step in progress (a cancelled stroke) without touching older ones.
    func abandonStep(now: CFTimeInterval = 0) {
        guard stepOpen else { return }
        if let cb = queue.makeCommandBuffer() {
            if let blit = cb.makeBlitCommandEncoder() {
                if let box = stepBox, let base, box.x1 > box.x0, box.y1 > box.y0 {
                    let size = (box.x1 - box.x0, box.y1 - box.y0)
                    markInkGroups(blit, box)
                    for i in 0..<2 {
                        copyBox(blit, from: base.wet, at: (box.x0, box.y0), size: size, to: wet[i], at: (box.x0, box.y0))
                        copyBox(blit, from: base.dry, at: (box.x0, box.y0), size: size, to: dry[i], at: (box.x0, box.y0))
                    }
                    markLive(box, until: simAge + dryingTime)
                }
                if !pendingFine.isEmpty, let fine {
                    for p in pendingFine {
                        let fb = p.box
                        copyBox(blit, from: p.tex, at: (0, 0), size: (fb.x1 - fb.x0, fb.y1 - fb.y0), to: fine, at: (fb.x0, fb.y0))
                        fineContent = Self.union(fineContent, fb)
                    }
                }
                blit.endEncoding()
            }
            if fineBox != nil, let fineStroke { encodeClear(fineStroke, into: cb) }
            for tex in [layer, layerDone].compactMap({ $0 }) { encodeClear(tex, into: cb) }
            cb.commit()
        }
        pendingFine = []
        pendingFineTiles = []
        fineBox = nil
        strokeFilm = []
        castStale(nil)
        films = stepHadFilms
        if stepHadGoldTiles.count == tileUntil.count { goldTiles = stepHadGoldTiles }
        stepOpen = false
        stepBox = nil
    }

    /// Puts an entry's contents on the sheet and returns the entry that would put back what was
    /// there, so undo and redo are the same move in opposite directions.
    private func exchange(_ entry: UndoEntry) -> UndoEntry? {
        guard let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return nil }
        let box: Box = (entry.x, entry.y, entry.x + entry.w, entry.y + entry.h)
        guard let wetSnap = makeTexture(.rgba16Float, entry.w, entry.h, storage: .private),
              let drySnap = makeTexture(.rgba16Float, entry.w, entry.h, storage: .private) else {
            blit.endEncoding()
            return nil
        }
        var invPatches: [FinePatch] = []
        if !entry.finePatches.isEmpty {
            guard fine != nil else {
                blit.endEncoding()
                return nil
            }
            invPatches.reserveCapacity(entry.finePatches.count)
            for p in entry.finePatches {
                let pw = p.box.x1 - p.box.x0, ph = p.box.y1 - p.box.y0
                guard let snap = makeTexture(.rgba16Float, pw, ph, storage: .private) else {
                    blit.endEncoding()
                    return nil
                }
                invPatches.append(FinePatch(box: p.box, tex: snap))
            }
        }
        copyBox(blit, from: wet[cur], at: (box.x0, box.y0), size: (entry.w, entry.h), to: wetSnap, at: (0, 0))
        copyBox(blit, from: dry[cur], at: (box.x0, box.y0), size: (entry.w, entry.h), to: drySnap, at: (0, 0))
        if let fine {
            for i in invPatches.indices {
                let b = invPatches[i].box
                copyBox(blit, from: fine, at: (b.x0, b.y0), size: (b.x1 - b.x0, b.y1 - b.y0), to: invPatches[i].tex, at: (0, 0))
            }
        }
        markInkGroups(blit, box)
        for i in 0..<2 {
            copyBox(blit, from: entry.wet, at: (0, 0), size: (entry.w, entry.h), to: wet[i], at: (entry.x, entry.y))
            copyBox(blit, from: entry.dry, at: (0, 0), size: (entry.w, entry.h), to: dry[i], at: (entry.x, entry.y))
        }
        if let fine {
            for p in entry.finePatches {
                let b = p.box
                copyBox(blit, from: p.tex, at: (0, 0), size: (b.x1 - b.x0, b.y1 - b.y0), to: fine, at: (b.x0, b.y0))
                fineContent = Self.union(fineContent, b)
            }
        }
        blit.endEncoding()
        cb.commit()
        let inverse = UndoEntry(x: entry.x, y: entry.y, w: entry.w, h: entry.h,
                                wet: wetSnap, dry: drySnap, finePatches: invPatches, films: films, goldTiles: goldTiles, tag: entry.tag)
        films = entry.films
        if entry.goldTiles.count == tileUntil.count { goldTiles = entry.goldTiles }
        castStale(box)
        // The restored area may still have been wet.
        markLive(box, until: simAge + dryingTime)
        return inverse
    }

    /// Returns the tag of the step taken back.
    @discardableResult
    func undo(now: CFTimeInterval = 0) -> Int? {
        closeStep()
        guard let entry = undoStack.last, let inverse = exchange(entry) else { return nil }
        _ = undoStack.popLast()
        undoBytes += inverse.bytes - entry.bytes
        redoStack.append(inverse)
        trimHistory(preservingRedoTop: true)
        return entry.tag
    }

    /// Returns the tag of the step brought back.
    @discardableResult
    func redo(now: CFTimeInterval = 0) -> Int? {
        guard let entry = redoStack.last, let inverse = exchange(entry) else { return nil }
        _ = redoStack.popLast()
        undoBytes += inverse.bytes - entry.bytes
        undoStack.append(inverse)
        trimHistory(preservingRedoTop: false)
        return entry.tag
    }

    // MARK: Rubbing out

    /// Sheet pixels of the guide cell under `point`, or nil off the grid or without guides.
    func guideCell(at point: SIMD2<Float>) -> Box? {
        guard let layout = guideLayout else { return nil }
        // The same arithmetic as the guides in the composite shader.
        let size = SIMD2(Double(width), Double(height))
        guard let c = layout.cell(at: SIMD2<Double>(point) / size) else { return nil }
        let r = layout.rect(col: c.col, row: c.row)
        return (Int((r.minX * size.x).rounded()), Int((r.minY * size.y).rounded()),
                Int((r.maxX * size.x).rounded()), Int((r.maxY * size.y).rounded()))
    }

    /// Rubs out along the path from `a` to `b` (sheet pixels). Returns the area that changed.
    /// Wants an undo step open; a whole drag of the rubber is one step.
    @discardableResult
    func erase(from a: SIMD2<Float>, to b: SIMD2<Float>, radius: Float) -> Box? {
        let lo = simd_min(a, b) - radius - 1, hi = simd_max(a, b) + radius + 1
        let box: Box = (max(0, Int(lo.x.rounded(.down))), max(0, Int(lo.y.rounded(.down))),
                        min(width, Int(hi.x.rounded(.up))), min(height, Int(hi.y.rounded(.up))))
        return wipe(box) { scale in
            EraseUniforms(seg: SIMD4(a.x, a.y, b.x, b.y) * scale, p: SIMD4(radius * scale, max(1.2, min(radius * 0.25, 2.5) * scale), 0, 0))
        }
    }

    /// Rubs out everything inside `box` (sheet pixels).
    @discardableResult
    func erase(box: Box) -> Box? {
        wipe((max(0, box.x0), max(0, box.y0), min(width, box.x1), min(height, box.y1))) { _ in
            EraseUniforms(seg: .zero, p: SIMD4(0, 0, 1, 0))
        }
    }

    private func wipe(_ box: Box, uniforms: (Float) -> EraseUniforms) -> Box? {
        guard !wet.isEmpty, box.x1 > box.x0, box.y1 > box.y0, let cb = queue.makeCommandBuffer() else { return nil }
        let fb: Box = (max(0, Int(Float(box.x0) * fineScale)), max(0, Int(Float(box.y0) * fineScale)),
                       min(fineWidth, Int((Float(box.x1) * fineScale).rounded(.up))), min(fineHeight, Int((Float(box.y1) * fineScale).rounded(.up))))
        if stepOpen, fb.x1 > fb.x0, fb.y1 > fb.y0, let blit = cb.makeBlitCommandEncoder() {
            backupFineRegion(blit, fb)
            blit.endEncoding()
        }
        for i in 0..<2 {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = wet[i]
            rp.colorAttachments[1].texture = dry[i]
            for slot in 0..<2 {
                rp.colorAttachments[slot].loadAction = .load
                rp.colorAttachments[slot].storeAction = .store
            }
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { continue }
            var u = uniforms(1)
            enc.setRenderPipelineState(erasePSO)
            enc.setScissorRect(MTLScissorRect(x: box.x0, y: box.y0, width: box.x1 - box.x0, height: box.y1 - box.y0))
            enc.setFragmentBytes(&u, length: MemoryLayout<EraseUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        if let fine, fb.x1 > fb.x0, fb.y1 > fb.y0 {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = fine
            rp.colorAttachments[0].loadAction = .load
            rp.colorAttachments[0].storeAction = .store
            if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
                var u = uniforms(fineScale)
                enc.setRenderPipelineState(eraseFinePSO)
                enc.setScissorRect(MTLScissorRect(x: fb.x0, y: fb.y0, width: fb.x1 - fb.x0, height: fb.y1 - fb.y0))
                enc.setFragmentBytes(&u, length: MemoryLayout<EraseUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
        }
        cb.commit()
        castStale(box)
        // Rubbing writes both pairs directly, including tiles that have already dried.
        for y in (box.y0 / tileSize)...((box.y1 - 1) / tileSize) {
            for x in (box.x0 / tileSize)...((box.x1 - 1) / tileSize) { baseDirtyTiles[y * tilesX + x] = true }
        }
        if stepOpen { stepBox = Self.union(stepBox, box) }
        return box
    }

    // MARK: Seals

    /// Lays a seal's print on the sheet: `cover` is how thick the paste lies over the seal's
    /// face, 0…255, `center` and `size` where the face came down in sheet pixels, turned by
    /// `rotation`. `gold` paste is laid as a film of gold, whatever its `pigment`. Returns the area
    /// that changed. Wants an undo step open to be undoable.
    @discardableResult
    func printSeal(cover: [UInt8], width cw: Int, height ch: Int, center: SIMD2<Float>, size: SIMD2<Float>,
                   rotation: Float = 0, pigment: SIMD3<Float>, gold: Bool = false) -> Box? {
        guard !wet.isEmpty, let sealCoverPSO, let sealFinePSO, cw > 0, ch > 0, cover.count == cw * ch,
              let cb = queue.makeCommandBuffer() else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: cw, height: ch, mipmapped: false)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        cover.withUnsafeBytes { tex.replace(region: MTLRegionMake2D(0, 0, cw, ch), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: cw) }

        // Turned, its corners reach further out.
        let c = abs(cos(rotation)), s = abs(sin(rotation))
        let reach = SIMD2(size.x * c + size.y * s, size.x * s + size.y * c) / 2 + 1
        let box: Box = (max(0, Int((center.x - reach.x).rounded(.down))), max(0, Int((center.y - reach.y).rounded(.down))),
                        min(width, Int((center.x + reach.x).rounded(.up))), min(height, Int((center.y + reach.y).rounded(.up))))
        guard box.x1 > box.x0, box.y1 > box.y0 else { return nil }
        let fb: Box = (max(0, Int(Float(box.x0) * fineScale)), max(0, Int(Float(box.y0) * fineScale)),
                       min(fineWidth, Int((Float(box.x1) * fineScale).rounded(.up))), min(fineHeight, Int((Float(box.y1) * fineScale).rounded(.up))))
        // The detail layer is written directly, so what it held is kept first, as for the rubber.
        if stepOpen, fb.x1 > fb.x0, fb.y1 > fb.y0, let blit = cb.makeBlitCommandEncoder() {
            backupFineRegion(blit, fb, beyondContent: true)
            blit.endEncoding()
        }
        // Gold lies as a film. So does cinnabar on black paper, as its own white ground with the red
        // on it: on any other the red alone is thick enough to be seen as it is.
        let film: Films = gold ? .gold : paper.isDark ? .white : []
        let sign: Float = film == .gold ? -1 : film == .white ? 1 : 0
        let pigment = gold ? .zero : pigment
        func uniforms(_ scale: Float) -> SealUniforms {
            SealUniforms(rect: SIMD4(center.x, center.y, size.x / 2, size.y / 2) * scale,
                         turn: SIMD4(cos(rotation), sin(rotation), 0, 0), pigment: SIMD4(pigment, sign))
        }
        func draw(_ enc: MTLRenderCommandEncoder, _ pso: MTLRenderPipelineState, _ area: Box, scale: Float) {
            var u = uniforms(scale)
            enc.setRenderPipelineState(pso)
            enc.setScissorRect(MTLScissorRect(x: area.x0, y: area.y0, width: area.x1 - area.x0, height: area.y1 - area.y0))
            enc.setFragmentBytes(&u, length: MemoryLayout<SealUniforms>.stride, index: 0)
            enc.setFragmentTexture(tex, index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        for i in 0..<2 {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = wet[i]
            rp.colorAttachments[1].texture = dry[i]
            for slot in 0..<2 {
                rp.colorAttachments[slot].loadAction = .load
                rp.colorAttachments[slot].storeAction = .store
            }
            if let enc = cb.makeRenderCommandEncoder(descriptor: rp) { draw(enc, sealCoverPSO, box, scale: 1) }
        }
        if let fine, fb.x1 > fb.x0, fb.y1 > fb.y0 {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = fine
            rp.colorAttachments[0].loadAction = .load
            rp.colorAttachments[0].storeAction = .store
            if let enc = cb.makeRenderCommandEncoder(descriptor: rp) { draw(enc, sealFinePSO, fb, scale: fineScale) }
            if !film.isEmpty, let sealFilmPSO {
                if let enc = cb.makeRenderCommandEncoder(descriptor: rp) { draw(enc, sealFilmPSO, fb, scale: fineScale) }
                films.formUnion(film)
                if film.contains(.gold) { markTiles(&goldTiles, simBox: box) }
            }
            fineContent = Self.union(fineContent, fb)
        }
        cb.commit()
        castStale(box)
        for y in (box.y0 / tileSize)...((box.y1 - 1) / tileSize) {
            for x in (box.x0 / tileSize)...((box.x1 - 1) / tileSize) { baseDirtyTiles[y * tilesX + x] = true }
        }
        if stepOpen { stepBox = Self.union(stepBox, box) }
        return box
    }

    // MARK: Per-frame encoding

    /// Starts a fresh stroke layer.
    func beginStroke() {
        strokeID += 1
        // Without an undo step open (the demo), the last stroke's detail still has to be folded in.
        if !stepOpen { closeStep() }
        guard width > 0, height > 0, let cb = queue.makeCommandBuffer() else { return }
        let hadLayers = layer != nil && layerDone != nil
        ensureStrokeTextures(clearingInto: cb, clearLayers: false)
        guard let layer, let layerDone else { return }
        for tex in [layer, layerDone] {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = tex
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rp.colorAttachments[0].storeAction = .store
            cb.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
        }
        _ = hadLayers
        cb.commit()
    }

    private func stampBuffer(for stamps: [StampInstance]) -> MTLBuffer? {
        let length = MemoryLayout<StampInstance>.stride * stamps.count
        guard length > 4096 else { return nil }
        return device.makeBuffer(bytes: stamps, length: length, options: .storageModeShared)
    }

    private func drawStamps(_ enc: MTLRenderCommandEncoder, _ stamps: [StampInstance], buffer: MTLBuffer?, pso: MTLRenderPipelineState) {
        guard let paperTex, !stamps.isEmpty else { return }
        let length = MemoryLayout<StampInstance>.stride * stamps.count
        var size = SIMD4<Float>(Float(width), Float(height), 0, 0)
        enc.setRenderPipelineState(pso)
        if let buffer {
            enc.setVertexBuffer(buffer, offset: 0, index: 0)
            enc.setFragmentBuffer(buffer, offset: 0, index: 0)
        } else {
            guard length <= 4096 else { return }
            stamps.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                enc.setVertexBytes(base, length: length, index: 0)
                enc.setFragmentBytes(base, length: length, index: 0)
            }
        }
        enc.setVertexBytes(&size, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        enc.setFragmentTexture(paperTex, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: stamps.count)
    }

    private func dryingTimeFor(_ peakWater: Float) -> Double {
        Double(min(120, max(0.18, min(3, peakWater)) / max(0.7 * evaporation, 0.007))) + 0.4
    }

    private var dryingTime: Double { dryingTimeFor(3) }

    /// `contact` are footprints of the moving brush (coverage), `seep` is ink soaking out of a
    /// resting one (accumulates).
    func encodeStamps(contact: [StampInstance], seep: [StampInstance], bounds: (min: SIMD2<Float>, max: SIMD2<Float>),
                      into cb: MTLCommandBuffer, now: CFTimeInterval = 0) {
        guard !(contact.isEmpty && seep.isEmpty), width > 0, height > 0 else { return }
        if layer == nil || layerDone == nil || (fineStroke == nil && !Perf.noFine) {
            ensureStrokeTextures(clearingInto: cb, clearLayers: true)
        }
        guard let layer, let layerDone else { return }
        let bx0 = max(0, Int(bounds.min.x.rounded(.down)) - 12), by0 = max(0, Int(bounds.min.y.rounded(.down)) - 12)
        let bx1 = min(width, Int(bounds.max.x.rounded(.down)) + 13), by1 = min(height, Int(bounds.max.y.rounded(.down)) + 13)
        guard bx1 > bx0, by1 > by0 else { return }

        castStale((bx0 - 12, by0 - 12, bx1 + 12, by1 + 12))

        if !contact.isEmpty {
            if let film = contact.first(where: { $0.extra.y > 0 }) {
                strokeFilm = film.extra.z > 0.5 ? .white : .gold
                films.formUnion(strokeFilm)
            }
            let contactBuf = stampBuffer(for: contact)
            let lp = MTLRenderPassDescriptor()
            lp.colorAttachments[0].texture = layer
            lp.colorAttachments[0].loadAction = .load
            lp.colorAttachments[0].storeAction = .store
            if let enc = cb.makeRenderCommandEncoder(descriptor: lp) {
                drawStamps(enc, contact, buffer: contactBuf, pso: layerPSO)
                enc.endEncoding()
            }
            if let fineStroke, !Perf.noFine {
                let fp = MTLRenderPassDescriptor()
                fp.colorAttachments[0].texture = fineStroke
                fp.colorAttachments[0].loadAction = .load
                fp.colorAttachments[0].storeAction = .store
                if let enc = cb.makeRenderCommandEncoder(descriptor: fp) {
                    var u = SIMD4<Float>(fineScale, fixedShare, Float(width), Float(height))
                    enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                    enc.setFragmentSamplerState(sampler, index: 0)
                    drawStamps(enc, contact, buffer: contactBuf, pso: finePSO)
                    enc.endEncoding()
                }
                // The footprints reach a little past the path the engine reports.
                let pad: Float = 12
                let fx0 = max(0, Int((bounds.min.x - pad) * fineScale)), fy0 = max(0, Int((bounds.min.y - pad) * fineScale))
                let fx1 = min(fineWidth, Int((bounds.max.x + pad) * fineScale) + 1), fy1 = min(fineHeight, Int((bounds.max.y + pad) * fineScale) + 1)
                if fx1 > fx0, fy1 > fy0 { fineBox = Self.union(fineBox, (fx0, fy0, fx1, fy1)) }
            }
        }

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = wet[cur]
        rp.colorAttachments[1].texture = dry[cur]
        for i in 0..<2 {
            rp.colorAttachments[i].loadAction = .load
            rp.colorAttachments[i].storeAction = .store
        }
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        if !contact.isEmpty {
            var u = SIMD4<Float>(fineStroke == nil ? fixedShare : 0, 1 - fixedShare, 0, 0)
            enc.setScissorRect(MTLScissorRect(x: bx0, y: by0, width: bx1 - bx0, height: by1 - by0))
            enc.setRenderPipelineState(transferPSO)
            enc.setFragmentTexture(layer, index: 0)
            enc.setFragmentTexture(layerDone, index: 1)
            enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: width, height: height))
        }
        if !seep.isEmpty { drawStamps(enc, seep, buffer: stampBuffer(for: seep), pso: stampPSO) }
        enc.endEncoding()

        if let blit = cb.makeBlitCommandEncoder() {
            if !contact.isEmpty {
                blit.copy(from: layer, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: bx0, y: by0, z: 0),
                          sourceSize: MTLSize(width: bx1 - bx0, height: by1 - by0, depth: 1),
                          to: layerDone, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: bx0, y: by0, z: 0))
            }
            markInkGroups(blit, (bx0, by0, bx1, by1))
            blit.endEncoding()
        } else {
            inkGroups = nil
        }

        // Leave room for the ink to creep outwards.
        let pad: Float = 110
        let x0 = max(0, Int(bounds.min.x - pad)), y0 = max(0, Int(bounds.min.y - pad))
        let x1 = min(width, Int(bounds.max.x + pad)), y1 = min(height, Int(bounds.max.y + pad))
        guard x1 > x0, y1 > y0 else { return }
        var peakWater: Float = 0.22
        for s in contact { peakWater = max(peakWater, s.pigment.w) }
        if !seep.isEmpty { peakWater = 3 }
        markWet((x0, y0, x1, y1), drying: dryingTimeFor(peakWater))
        if stepOpen { stepBox = Self.union(stepBox, (x0, y0, x1, y1)) }
    }

    private func stepUniforms(settle: Bool) -> StepUniforms {
        let absorb = Float(paper.absorbency)
        let dt = Float(stepDT)
        return StepUniforms(
            a: SIMD4(0.085 * pow(absorb, 1.15), 0.8, 0.28, evaporation * dt),
            b: SIMD4((0.2 + 1.4 * evaporation) * dt, settle ? 1 : 0, 3.0, 0))
    }

    private func encodeStep(_ cb: MTLCommandBuffer, settle: Bool, rects: [Box]?) {
        guard let paperTex else { return }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = wet[1 - cur]
        rp.colorAttachments[1].texture = dry[1 - cur]
        for i in 0..<2 {
            rp.colorAttachments[i].loadAction = rects == nil ? .dontCare : .load
            rp.colorAttachments[i].storeAction = .store
        }
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        var u = stepUniforms(settle: settle)
        enc.setRenderPipelineState(stepPSO)
        enc.setFragmentTexture(wet[cur], index: 0)
        enc.setFragmentTexture(dry[cur], index: 1)
        enc.setFragmentTexture(paperTex, index: 2)
        enc.setFragmentBytes(&u, length: MemoryLayout<StepUniforms>.stride, index: 0)
        if let rects {
            for box in rects {
                enc.setScissorRect(MTLScissorRect(x: box.x0, y: box.y0, width: box.x1 - box.x0, height: box.y1 - box.y0))
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        } else {
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        enc.endEncoding()
    }

    /// Advances capillary flow and drying by `dt` seconds of wall time.
    func encodeSimulation(into cb: MTLCommandBuffer, dt: Double, now: CFTimeInterval = 0) {
        retiredRects = []
        guard liveCount > 0 else { return }
        simClock += min(max(0, dt), 0.05)
        var steps = 0
        while simClock >= stepDT, steps < maxSteps {
            simClock -= stepDT
            simAge += stepDT
            steps += 1
        }
        if steps == maxSteps { simClock = 0 }
        // Wet ink creeps, slowly: its shadow follows it a few times a second, and once more when it is dry.
        castTick += 1
        if let cast, cast.strength > 0, castTick % 6 == 0 { for box in liveRects() { castStale(box) } }
        if steps > 0 {
            if !encodeWetTiles(into: cb, steps: steps) {
                // Raster steps do not grow the group mask. Keep using this path
                // until resize creates a fresh mask for a blank sheet.
                inkGroups = nil
                let rects = liveRects()
                for _ in 0..<steps {
                    encodeStep(cb, settle: false, rects: rects)
                    cur = 1 - cur
                }
            }
        }
        // Tiles whose simulation age has reached drying settle any remaining dampness and sync
        // both ping-pong buffers so retired tiles never freeze wet or flicker.
        var retired: [Box] = []
        for ty in 0..<tilesY {
            for tx in 0..<tilesX {
                let i = ty * tilesX + tx
                if tileUntil[i] > 0, simAge >= tileUntil[i] {
                    tileUntil[i] = 0
                    baseDirtyTiles[i] = true
                    liveCount -= 1
                    retired.append(tileRect(tx, ty, tx + 1))
                }
            }
        }
        if !retired.isEmpty {
            encodeStep(cb, settle: true, rects: retired)
            if let blit = cb.makeBlitCommandEncoder() {
                for b in retired {
                    let size = (b.x1 - b.x0, b.y1 - b.y0)
                    copyBox(blit, from: wet[1 - cur], at: (b.x0, b.y0), size: size, to: wet[cur], at: (b.x0, b.y0))
                    copyBox(blit, from: dry[1 - cur], at: (b.x0, b.y0), size: size, to: dry[cur], at: (b.x0, b.y0))
                }
                blit.endEncoding()
            }
        }
        retiredRects = retired
        for box in retired { castStale(box) }
    }

    private func encodeWetTiles(into cb: MTLCommandBuffer, steps: Int) -> Bool {
        guard let wetStepPSO, let inkGroups else { return false }
        var origins: [SIMD2<UInt16>] = []
        origins.reserveCapacity(liveCount)
        for i in tileUntil.indices where tileUntil[i] > 0 {
            origins.append(SIMD2(UInt16((i % tilesX) * tileSize), UInt16((i / tilesX) * tileSize)))
        }
        // Each 96×96 wet tile is dispatched as 6×6 groups. Group Z indexes
        // the tile list, so distant wet islands share a single dispatch.
        guard let enc = cb.makeComputeCommandEncoder(dispatchType: .serial) else { return false }
        defer { enc.endEncoding() }
        enc.setComputePipelineState(wetStepPSO)
        enc.setBuffer(inkGroups, offset: 0, index: 2)
        let length = origins.count * MemoryLayout<SIMD2<UInt16>>.stride
        if length <= 4096 {
            enc.setBytes(origins, length: length, index: 1)
        } else {
            guard let buffer = device.makeBuffer(bytes: origins, length: length) else { return false }
            enc.setBuffer(buffer, offset: 0, index: 1)
        }
        var u = stepUniforms(settle: false)
        enc.setBytes(&u, length: MemoryLayout<StepUniforms>.stride, index: 0)
        enc.setTexture(paperTex, index: 2)
        let groups = MTLSize(width: tileSize / 16, height: tileSize / 16, depth: origins.count)
        let threads = MTLSize(width: 16, height: 16, depth: 1)
        for _ in 0..<steps {
            enc.setTexture(wet[cur], index: 0)
            enc.setTexture(dry[cur], index: 1)
            enc.setTexture(wet[1 - cur], index: 3)
            enc.setTexture(dry[1 - cur], index: 4)
            enc.dispatchThreadgroups(groups, threadsPerThreadgroup: threads)
            cur = 1 - cur
        }
        return true
    }

    /// `turn`: how the sheet is turned under the lights its gold mirrors, see `DeskMotion.turn`.
    func encodeComposite(into cb: MTLCommandBuffer, pass: MTLRenderPassDescriptor, rect: SIMD4<Float>, shadow: Bool, guides: Bool = true,
                         bare: Bool = false, copybook showCopybook: Bool = true, cast showCast: Bool = true,
                         turn: SIMD4<Float> = SIMD4(0, 0, 0, 1), scissors: [MTLScissorRect]? = nil) {
        // Brought up to date first: it is drawn in passes of its own.
        let castTex = showCast ? encodeCast(into: cb) : nil
        guard let paperTex, let fine, let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let strokeTex = fineStroke ?? emptyFineTex
        let gold = paper.flecks > 0
        let layout = guideLayout
        let shown: Copybook? = showCopybook && copyTex != nil && copybook?.isHidden == false ? copybook : nil
        // Include every tap of the minification filter and the adjacent texel
        // used by bilinear interpolation. Outside this box the layer is zero.
        func sampleBounds(_ box: Box?) -> SIMD4<Float> {
            guard let b = box else { return SIMD4(1, 1, -1, -1) }
            let w = Float(fineWidth), h = Float(fineHeight)
            let dx = 1 / w + 0.5 / rect.z, dy = 1 / h + 0.5 / rect.w
            return SIMD4(Float(b.x0) / w - dx, Float(b.y0) / h - dy,
                         Float(b.x1) / w + dx, Float(b.y1) / h + dy)
        }
        var u = CompositeUniforms(
            rect: rect,
            tint: SIMD4(paper.tint.vec, Float(paper.fiber)),
            guide: SIMD4(layout == nil ? 0 : guide.style.shaderIndex, Float(layout?.rows ?? 1), Float(layout?.cols ?? 1), 0),
            guideColor: SIMD4(paper.guide.vec, gold ? 0.75 : 0.55),
            hover: hover,
            misc: SIMD4(Float(paper.flecks), bare ? 2 : (shadow ? 1 : 0), Float(width) / Float(max(height, 1)), guides ? 1 : 0),
            copy: shown.map { SIMD4(Float($0.cx), Float($0.cy), Float($0.width), Float($0.width * $0.aspect)) } ?? SIMD4(0, 0, 1, 1),
            copy2: shown.map { SIMD4(Float(cos($0.rotation)), Float(sin($0.rotation)), Float($0.opacity), 0) } ?? SIMD4(1, 0, 0, 0),
            fineBounds: sampleBounds(fineContent), strokeBounds: sampleBounds(fineBox),
            guideGrid: layout.map { SIMD4(Float($0.origin.x), Float($0.origin.y), Float($0.cell.x), Float($0.cell.y)) } ?? SIMD4(0, 0, 1, 1),
            guideGap: SIMD4(Float(layout?.gap.x ?? 0), Float(layout?.gap.y ?? 0), decorTex == nil ? 0 : 1, diamond ? 1 : 0),
            gold: SIMD4(films.isEmpty ? 0 : 1, Float(width) / max(pxPerCM, 1), Float(height) / max(pxPerCM, 1), strokeFilm == .white ? 1 : 0),
            turn: turn,
            cast: castTex == nil ? .zero : SIMD4(castOffset.x / Float(width), castOffset.y / Float(height), Float(cast?.strength ?? 0), 0))
        enc.setRenderPipelineState(compositePSO)
        enc.setFragmentTexture(wet[cur], index: 0)
        enc.setFragmentTexture(dry[cur], index: 1)
        enc.setFragmentTexture(paperTex, index: 2)
        enc.setFragmentTexture(fine, index: 3)
        enc.setFragmentTexture(strokeTex, index: 4)
        enc.setFragmentTexture(shown != nil ? copyTex : paperTex, index: 5)
        enc.setFragmentTexture(decorTex ?? paperTex, index: 6)
        enc.setFragmentTexture(castTex ?? paperTex, index: 7)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.setFragmentSamplerState(mipSampler, index: 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<CompositeUniforms>.stride, index: 0)
        if let scissors {
            // Only these parts of the picture have changed.
            for scissor in scissors {
                enc.setScissorRect(scissor)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        } else {
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        enc.endEncoding()
    }

    // MARK: 投影

    /// How far the shadow falls from the ink, in sheet pixels.
    private var castOffset: SIMD2<Float> {
        guard let cast else { return .zero }
        let turn = cast.angle * .pi / 180
        return SIMD2(Float(cos(turn)), Float(sin(turn))) * Float(cast.distance) * pxPerCM
    }
    /// The blur's sigma in sheet pixels: half its radius, as elsewhere.
    private var castSigma: Float { Float(max(0, cast?.blur ?? 0)) * pxPerCM / 2 }

    /// Collapses overlapping or touching scissor rects so no pixel is shaded twice.
    /// Returns nil when the merged area is already at least `wholeArea`, signalling a full redraw.
    static func mergeScissors(_ input: [MTLScissorRect], wholeArea: Int? = nil) -> [MTLScissorRect]? {
        guard !input.isEmpty else { return [] }
        guard input.count > 1 else {
            if let wholeArea, input[0].width * input[0].height >= wholeArea { return nil }
            return input
        }
        var rects = input
        var merged = true
        while merged {
            merged = false
            var i = 0
            while i < rects.count {
                var a = rects[i]
                var j = i + 1
                while j < rects.count {
                    let b = rects[j]
                    let ax1 = a.x + a.width, ay1 = a.y + a.height
                    let bx1 = b.x + b.width, by1 = b.y + b.height
                    if a.x <= bx1 && b.x <= ax1 && a.y <= by1 && b.y <= ay1 {
                        let x0 = min(a.x, b.x), y0 = min(a.y, b.y)
                        let x1 = max(ax1, bx1), y1 = max(ay1, by1)
                        a = MTLScissorRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                        rects[i] = a
                        rects.remove(at: j)
                        merged = true
                    } else {
                        j += 1
                    }
                }
                i += 1
            }
        }
        if let wholeArea, rects.reduce(0, { $0 + $1.width * $1.height }) >= wholeArea { return nil }
        return rects
    }

    /// The ink inside `box` has changed, and its shadow with it; nil for all of the sheet's.
    private func castStale(_ box: Box?) {
        guard castMaps != nil, castMaps?.whole != true else { return }
        // Many small places are more trouble than the sheet itself.
        if let box, castBoxes.count < 64 { castBoxes.append(box) } else { castMaps?.whole = true }
    }

    /// What has to be drawn again where the ink inside `box` has changed: with its shadow, if it has one.
    func reach(of box: Box) -> Box {
        guard let cast, cast.strength > 0 else { return box }
        let off = castOffset, spread = 3 * castSigma + 4
        return (min(box.x0, Int((Float(box.x0) + off.x - spread).rounded(.down))), min(box.y0, Int((Float(box.y0) + off.y - spread).rounded(.down))),
                max(box.x1, Int((Float(box.x1) + off.x + spread).rounded(.up))), max(box.y1, Int((Float(box.y1) + off.y + spread).rounded(.up))))
    }

    /// Brings the blurred shape of the ink up to date where the ink has changed. Nil without a shadow.
    private func encodeCast(into cb: MTLCommandBuffer) -> MTLTexture? {
        guard let cast, cast.strength > 0, let castCoverPSO, let castBlurPSO, !wet.isEmpty, let fine else { return nil }
        // Quantize the grid stride to powers of two (1…16) so dragging the blur slider does not
        // reallocate GPU textures on every frame, while keeping the blur kernel compact.
        let sigma = castSigma, needsBlur = sigma >= 0.25
        let rawCell = max(1, sigma / 2.5)
        var cell: Float = 1
        while cell < 16 && cell < rawCell { cell *= 2 }
        let gw = max(1, Int((Float(width) / cell).rounded(.up))), gh = max(1, Int((Float(height) / cell).rounded(.up)))
        if castMaps?.cover.width != gw || castMaps?.cover.height != gh {
            guard let cover = makeTexture(.r8Unorm, gw, gh, storage: .private) else {
                castMaps = nil
                return nil
            }
            castMaps = CastMaps(cover: cover, sigma: sigma)
        } else if castMaps?.sigma != sigma {
            castMaps?.sigma = sigma
            castMaps?.reblur = true
        }
        if needsBlur, castMaps?.half == nil || castMaps?.soft == nil {
            guard let half = makeTexture(.r8Unorm, gw, gh, storage: .private),
                  let soft = makeTexture(.r8Unorm, gw, gh, storage: .private) else {
                castMaps = nil
                return nil
            }
            castMaps?.half = half
            castMaps?.soft = soft
            castMaps?.reblur = true
        }
        guard let maps = castMaps else { return nil }
        let size = SIMD2(Float(gw), Float(gh)), scale = size / SIMD2(Float(width), Float(height))
        let sigmas = sigma * scale
        let reach = SIMD2(Int((3 * sigmas.x).rounded(.up)), Int((3 * sigmas.y).rounded(.up)))
        let fullGrid = [MTLScissorRect(x: 0, y: 0, width: gw, height: gh)]
        /// The cells under the changed ink, and as many more round them, merged to avoid overdraw.
        func cells(_ more: SIMD2<Int>, full: Bool) -> [MTLScissorRect] {
            if full { return fullGrid }
            let raw: [MTLScissorRect] = castBoxes.compactMap { b in
                let x0 = max(0, Int(Float(b.x0) * scale.x) - 1 - more.x), y0 = max(0, Int(Float(b.y0) * scale.y) - 1 - more.y)
                let x1 = min(gw, Int(Float(b.x1) * scale.x) + 2 + more.x), y1 = min(gh, Int(Float(b.y1) * scale.y) + 2 + more.y)
                return x1 > x0 && y1 > y0 ? MTLScissorRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : nil
            }
            return Self.mergeScissors(raw, wholeArea: gw * gh) ?? fullGrid
        }
        func pass(_ pso: MTLRenderPipelineState, to target: MTLTexture, from sources: [MTLTexture], blur: SIMD4<Float>, _ areas: [MTLScissorRect]) {
            let isWhole = areas.count == 1 && areas[0].x == 0 && areas[0].y == 0 && areas[0].width == gw && areas[0].height == gh
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = target
            rp.colorAttachments[0].loadAction = isWhole ? .dontCare : .load
            rp.colorAttachments[0].storeAction = .store
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
            var u = CastUniforms(grid: SIMD4(size.x, size.y, 1 / size.x, 1 / size.y), blur: blur)
            enc.setRenderPipelineState(pso)
            for (i, source) in sources.enumerated() { enc.setFragmentTexture(source, index: i) }
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<CastUniforms>.stride, index: 0)
            for area in areas {
                enc.setScissorRect(area)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            enc.endEncoding()
        }
        let changed = cells(.zero, full: maps.whole)
        if !changed.isEmpty {
            pass(castCoverPSO, to: maps.cover, from: [wet[cur], dry[cur], fine, fineStroke ?? emptyFineTex], blur: .zero, changed)
        }
        let result: MTLTexture
        if needsBlur, let half = maps.half, let soft = maps.soft {
            let blurWhole = maps.whole || maps.reblur
            if blurWhole || !changed.isEmpty {
                pass(castBlurPSO, to: half, from: [maps.cover], blur: SIMD4(1 / size.x, 0, sigmas.x, Float(reach.x)), cells(SIMD2(reach.x, 0), full: blurWhole))
                pass(castBlurPSO, to: soft, from: [half], blur: SIMD4(0, 1 / size.y, sigmas.y, Float(reach.y)), cells(reach, full: blurWhole))
            }
            result = soft
        } else {
            result = maps.cover
        }
        castMaps?.whole = false
        castMaps?.reblur = false
        castBoxes.removeAll(keepingCapacity: true)
        return result
    }

    /// Draws the ink's cover into `target`, a coarse grid laid over the whole sheet, inside
    /// `scissor` (grid cells). Nothing on the sheet changes.
    func encodeInkCover(into cb: MTLCommandBuffer, target: MTLTexture, scissor: MTLScissorRect) {
        guard let sensePSO, !wet.isEmpty, let fine else { return }
        let strokeTex = fineStroke ?? emptyFineTex
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .load
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        var grid = SIMD4(Float(target.width), Float(target.height), 0, 0)
        enc.setRenderPipelineState(sensePSO)
        enc.setScissorRect(scissor)
        enc.setFragmentTexture(wet[cur], index: 0)
        enc.setFragmentTexture(dry[cur], index: 1)
        enc.setFragmentTexture(fine, index: 2)
        enc.setFragmentTexture(strokeTex, index: 3)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.setFragmentBytes(&grid, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    // MARK: Saving & loading

    /// The whole ink layer with everything settled, as raw RGBA16F. Does not disturb the live sheet.
    func inkData() -> Data? {
        // Only fold un-stepped strokes (e.g. demo); keep any open user undo step intact.
        if !stepOpen { closeStep() }
        guard !wet.isEmpty, let cb = queue.makeCommandBuffer() else { return nil }
        // Settle into the spare pair; the next simulation step overwrites it anyway.
        encodeStep(cb, settle: true, rects: nil)
        if stepOpen, let fb = fineBox, !strokeFilm.isEmpty, let fineStroke {
            let box: Box = (max(0, Int(Float(fb.x0) / fineScale)), max(0, Int(Float(fb.y0) / fineScale)),
                            min(width, Int((Float(fb.x1) / fineScale).rounded(.up))), min(height, Int((Float(fb.y1) / fineScale).rounded(.up))))
            if box.x1 > box.x0, box.y1 > box.y0 {
                let rp = MTLRenderPassDescriptor()
                rp.colorAttachments[0].texture = wet[1 - cur]
                rp.colorAttachments[1].texture = dry[1 - cur]
                for slot in 0..<2 {
                    rp.colorAttachments[slot].loadAction = .load
                    rp.colorAttachments[slot].storeAction = .store
                }
                if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
                    enc.setScissorRect(MTLScissorRect(x: box.x0, y: box.y0, width: box.x1 - box.x0, height: box.y1 - box.y0))
                    enc.setRenderPipelineState(coverPSO)
                    enc.setFragmentTexture(fineStroke, index: 0)
                    enc.setFragmentSamplerState(sampler, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    enc.endEncoding()
                }
            }
        }
        cb.commit()
        cb.waitUntilCompleted()
        let rowBytes = width * 8
        var data = Data(count: rowBytes * height)
        data.withUnsafeMutableBytes { raw in
            dry[1 - cur].getBytes(raw.baseAddress!, bytesPerRow: rowBytes,
                                  from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        // Outside the live box both pairs must stay identical: put the spare pair back.
        if let cb2 = queue.makeCommandBuffer(), let blit = cb2.makeBlitCommandEncoder() {
            blit.copy(from: wet[cur], to: wet[1 - cur])
            blit.copy(from: dry[cur], to: dry[1 - cur])
            blit.endEncoding()
            cb2.commit()
        }
        return data
    }

    func loadInk(_ data: Data) {
        guard data.count == width * height * 8, dry.count >= 2 else { return }
        castStale(nil)
        baseDirtyTiles = Array(repeating: true, count: tileUntil.count)
        data.withUnsafeBytes { raw in
            dry[0].replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                           withBytes: raw.baseAddress!, bytesPerRow: width * 8)
        }
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.copy(from: dry[0], to: dry[1])
            blit.endEncoding()
            cb.commit()
        } else {
            data.withUnsafeBytes { raw in
                dry[1].replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                               withBytes: raw.baseAddress!, bytesPerRow: width * 8)
            }
        }
    }

    private static let fineMagic: Int32 = 0x31464D48 // "HMF1"
    /// The same with 白墨 on the sheet: what is above zero in alpha is its thickness. Only such
    /// sheets are written so, and every other can still be read by an app from before it.
    private static let fineMagicWhite: Int32 = 0x32464D48 // "HMF2"

    /// The detail layer: a header (magic, full size, box) and the raw RGBA16F inside the box that
    /// holds ink. Most of a sheet is blank, so the box keeps this far smaller than the texture.
    func fineData() -> Data? {
        if !stepOpen { closeStep() }
        guard let fine, let cb = queue.makeCommandBuffer() else { return nil }
        let box = fineBox.map { Self.union(fineContent, $0) } ?? fineContent ?? (0, 0, 0, 0)
        let w = box.x1 - box.x0, h = box.y1 - box.y0
        let header: [Int32] = [films.contains(.white) ? Self.fineMagicWhite : Self.fineMagic, Int32(fineWidth), Int32(fineHeight), Int32(box.x0), Int32(box.y0), Int32(w), Int32(h)]
        var data = header.withUnsafeBufferPointer { Data(buffer: $0) }
        guard w > 0, h > 0 else {
            cb.commit()
            return data
        }
        var mergedPatch: (box: Box, tex: MTLTexture)?
        if stepOpen, let fb = fineBox {
            let fw = fb.x1 - fb.x0, fh = fb.y1 - fb.y0
            guard fw > 0, fh > 0, let fineStroke,
                  let temp = makeTexture(.rgba16Float, fw, fh),
                  let blit = cb.makeBlitCommandEncoder() else {
                return nil
            }
            copyBox(blit, from: fine, at: (fb.x0, fb.y0), size: (fw, fh), to: temp, at: (0, 0))
            blit.endEncoding()
            let vp = MTLViewport(originX: Double(-fb.x0), originY: Double(-fb.y0),
                                 width: Double(fineWidth), height: Double(fineHeight), znear: 0, zfar: 1)
            if !strokeFilm.isEmpty {
                let cp = MTLRenderPassDescriptor()
                cp.colorAttachments[0].texture = temp
                cp.colorAttachments[0].loadAction = .load
                cp.colorAttachments[0].storeAction = .store
                guard let enc = cb.makeRenderCommandEncoder(descriptor: cp) else { return nil }
                enc.setViewport(vp)
                enc.setRenderPipelineState(coverFine)
                enc.setFragmentTexture(fineStroke, index: 0)
                enc.setFragmentSamplerState(sampler, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
            let mp = MTLRenderPassDescriptor()
            mp.colorAttachments[0].texture = temp
            mp.colorAttachments[0].loadAction = .load
            mp.colorAttachments[0].storeAction = .store
            guard let enc = cb.makeRenderCommandEncoder(descriptor: mp) else { return nil }
            enc.setViewport(vp)
            enc.setRenderPipelineState(mergePSO)
            var sign = foldSign
            enc.setFragmentBytes(&sign, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            enc.setFragmentTexture(fineStroke, index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            mergedPatch = (fb, temp)
        }
        cb.commit()
        cb.waitUntilCompleted()
        let offset = data.count
        data.count += w * h * 8
        data.withUnsafeMutableBytes { raw in
            let dst = raw.baseAddress! + offset
            fine.getBytes(dst, bytesPerRow: w * 8,
                          from: MTLRegionMake2D(box.x0, box.y0, w, h), mipmapLevel: 0)
            if let patch = mergedPatch {
                let fb = patch.box
                let patchOffset = ((fb.y0 - box.y0) * w + (fb.x0 - box.x0)) * 8
                patch.tex.getBytes(dst + patchOffset, bytesPerRow: w * 8,
                                   from: MTLRegionMake2D(0, 0, fb.x1 - fb.x0, fb.y1 - fb.y0), mipmapLevel: 0)
            }
        }
        return data
    }

    func loadFine(_ data: Data) {
        guard let cb = queue.makeCommandBuffer() else { return }
        let needsWait = encodeLoadFine(data, into: cb)
        cb.commit()
        if needsWait { cb.waitUntilCompleted() }
    }

    /// Loads `fine` data, encoding any rescale or legacy-alpha cleanup into `cb`.
    /// Returns true if `cb` holds a rescale pass that synchronous callers must wait on.
    @discardableResult
    private func encodeLoadFine(_ data: Data, into cb: MTLCommandBuffer) -> Bool {
        let headerBytes = 7 * MemoryLayout<Int32>.size
        guard let fine, data.count >= headerBytes else { return false }
        castStale(nil)
        let header = data.withUnsafeBytes { raw in (0..<7).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Int32.self) } }
        let fullW = Int(header[1]), fullH = Int(header[2]), x = Int(header[3]), y = Int(header[4]), w = Int(header[5]), h = Int(header[6])
        let maxSide = maxTextureSide
        guard header[0] == Self.fineMagic || header[0] == Self.fineMagicWhite, w > 0, h > 0, fullW > 0, fullH > 0,
              w <= 16384, h <= 16384, x >= 0, y >= 0, x + w <= fullW, y + h <= fullH,
              data.count == headerBytes + w * h * 8 else { return false }
        var legacyAlpha = false
        var rescaled = false
        data.withUnsafeBytes { raw in
            let pixels = raw.baseAddress! + headerBytes
            let scan = Self.analyzeFineAlpha(pixels, count: w * h)
            films = scan.hasGold ? .gold : []
            goldTiles = Array(repeating: false, count: tileUntil.count)
            if scan.hasGold {
                markGoldTiles(from: pixels, rect: (x, y, x + w, y + h), fullSize: (fullW, fullH))
            }
            if header[0] == Self.fineMagicWhite {
                if scan.hasPositiveAlpha { films.insert(.white) }
            } else {
                legacyAlpha = scan.hasPositiveAlpha
            }
            if fullW == fineWidth, fullH == fineHeight {
                fine.replace(region: MTLRegionMake2D(x, y, w, h), mipmapLevel: 0, withBytes: pixels, bytesPerRow: w * 8)
                fineContent = (x, y, x + w, y + h)
                return
            }
            // Saved on a screen of another resolution: rescale into this one's.
            guard w <= maxSide, h <= maxSide, let source = makeTexture(.rgba16Float, w, h) else { return }
            source.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: pixels, bytesPerRow: w * 8)
            let sx = Double(fineWidth) / Double(fullW), sy = Double(fineHeight) / Double(fullH)
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = fine
            rp.colorAttachments[0].loadAction = .load
            rp.colorAttachments[0].storeAction = .store
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
            enc.setViewport(MTLViewport(originX: Double(x) * sx, originY: Double(y) * sy, width: Double(w) * sx, height: Double(h) * sy, znear: 0, zfar: 1))
            enc.setRenderPipelineState(copyPSO)
            enc.setFragmentTexture(source, index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            fineContent = (max(0, Int(Double(x) * sx)), max(0, Int(Double(y) * sy)),
                           min(fineWidth, Int((Double(x + w) * sx).rounded(.up))), min(fineHeight, Int((Double(y + h) * sy).rounded(.up))))
            rescaled = true
        }
        if legacyAlpha {
            encodeDropOldAlpha(into: cb, box: fineContent)
        }
        return rescaled
    }

    /// Scans RGBA16F alpha half-floats in one allocation-free pass:
    /// - negative non-zero half (`raw > 0x8000`) means 泥金 gold thickness (`-thickness`);
    /// - positive non-zero half (`0 < raw < 0x8000`) means 白墨 in an "HMF2" file, and nothing in a
    ///   legacy pre-gold one.
    private static func analyzeFineAlpha(_ pixels: UnsafeRawPointer, count: Int) -> (hasGold: Bool, hasPositiveAlpha: Bool) {
        var foundGold = false
        var foundPositive = false
        let alpha = pixels + 6
        if Int(bitPattern: alpha) % MemoryLayout<UInt16>.alignment == 0 {
            let halves = alpha.assumingMemoryBound(to: UInt16.self)
            for i in 0..<count {
                let a = halves[i &* 4]
                if a == 0 { continue }
                if a > 0x8000 {
                    foundGold = true
                    if foundPositive { return (true, true) }
                } else if a < 0x8000 {
                    foundPositive = true
                    if foundGold { return (true, true) }
                }
            }
        } else {
            for i in 0..<count {
                let a = alpha.loadUnaligned(fromByteOffset: i &* 8, as: UInt16.self)
                if a == 0 { continue }
                if a > 0x8000 {
                    foundGold = true
                    if foundPositive { return (true, true) }
                } else if a < 0x8000 {
                    foundPositive = true
                    if foundGold { return (true, true) }
                }
            }
        }
        return (foundGold, foundPositive)
    }

    /// Marks simulation tiles that contain at least one 泥金 gold pixel (`alpha < 0`), breaking out
    /// of each tile on the first hit. Only called when loading a work that actually has gold.
    private func markGoldTiles(from pixels: UnsafeRawPointer, rect: Box, fullSize: (Int, Int)) {
        guard tilesX > 0, goldTiles.count == tilesX * tilesY, fullSize.0 > 0, fullSize.1 > 0 else { return }
        let w = rect.x1 - rect.x0, h = rect.y1 - rect.y0
        guard w > 0, h > 0 else { return }
        let sx = Double(width) / Double(fullSize.0), sy = Double(height) / Double(fullSize.1)
        let tx0 = max(0, Int(Double(rect.x0) * sx) / tileSize)
        let ty0 = max(0, Int(Double(rect.y0) * sy) / tileSize)
        let tx1 = min(tilesX - 1, max(0, Int((Double(rect.x1) * sx).rounded(.up)) - 1) / tileSize)
        let ty1 = min(tilesY - 1, max(0, Int((Double(rect.y1) * sy).rounded(.up)) - 1) / tileSize)
        guard tx1 >= tx0, ty1 >= ty0 else { return }
        let alpha = pixels + 6
        let aligned = Int(bitPattern: alpha) % MemoryLayout<UInt16>.alignment == 0
        let halves = aligned ? alpha.assumingMemoryBound(to: UInt16.self) : nil
        for ty in ty0...ty1 {
            let py0 = max(0, Int(Double(ty * tileSize) / sy) - rect.y0)
            let py1 = min(h, Int((Double((ty + 1) * tileSize) / sy).rounded(.up)) - rect.y0)
            guard py1 > py0 else { continue }
            for tx in tx0...tx1 {
                let px0 = max(0, Int(Double(tx * tileSize) / sx) - rect.x0)
                let px1 = min(w, Int((Double((tx + 1) * tileSize) / sx).rounded(.up)) - rect.x0)
                guard px1 > px0 else { continue }
                var found = false
                for py in py0..<py1 where !found {
                    let row = py &* w
                    if let halves {
                        for px in px0..<px1 {
                            if halves[(row &+ px) &* 4] > 0x8000 { found = true; break }
                        }
                    } else {
                        for px in px0..<px1 {
                            if alpha.loadUnaligned(fromByteOffset: (row &+ px) &* 8, as: UInt16.self) > 0x8000 {
                                found = true; break
                            }
                        }
                    }
                }
                if found { goldTiles[ty * tilesX + tx] = true }
            }
        }
    }

    /// Files from before there was gold hold the strokes' cover, above zero, where gold now goes.
    private func encodeDropOldAlpha(into cb: MTLCommandBuffer, box: Box?) {
        guard let fine else { return }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = fine
        rp.colorAttachments[0].loadAction = .load
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        if let b = box, b.x1 > b.x0, b.y1 > b.y0 {
            enc.setScissorRect(MTLScissorRect(x: max(0, b.x0), y: max(0, b.y0),
                                              width: min(fineWidth, b.x1) - max(0, b.x0),
                                              height: min(fineHeight, b.y1) - max(0, b.y0)))
        }
        enc.setRenderPipelineState(dropAlphaPSO)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Renders the sheet (paper, guides and ink) to an image, at most `maxSide` on its long side
    /// and never larger than the detail it holds. `bare` leaves the paper out: ink (and guides,
    /// if asked for) on a transparent ground.
    func image(maxSide: Int, guides: Bool = true, bare: Bool = false, copybook: Bool = true, cast: Bool = true, lying: Bool = false) -> UIImage? {
        guard !wet.isEmpty, let cb = queue.makeCommandBuffer() else { return nil }
        let scale = min(1, Double(min(maxSide, maxTextureSide)) / Double(max(1, max(fineWidth, fineHeight))))
        let w = max(1, Int(Double(fineWidth) * scale)), h = max(1, Int(Double(fineHeight) * scale))
        guard let target = makeTexture(.bgra8Unorm, w, h) else { return nil }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .store
        let savedHover = hover
        hover = .zero
        encodeComposite(into: cb, pass: rp, rect: SIMD4(0, 0, Float(w), Float(h)), shadow: lying, guides: guides, bare: bare, copybook: copybook, cast: cast)
        hover = savedHover
        cb.commit()
        cb.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        target.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let alphaInfo: CGImageAlphaInfo = bare ? .first : (diamond || lying ? .premultipliedFirst : .noneSkipFirst)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | alphaInfo.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
