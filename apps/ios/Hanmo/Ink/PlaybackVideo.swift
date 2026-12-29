import AVFoundation
import CoreVideo
import Metal
import UIKit

/// Writes a recording out as a video: the same playback as on screen, but on a sheet of its own
/// and a clock of its own, frame by frame and as fast as the GPU allows.
final class PlaybackVideo: @unchecked Sendable {
    enum Quality: String, CaseIterable, Identifiable {
        case hd = "1080p"
        case uhd = "4K"
        var id: Self { self }
        /// Long side of the picture, in pixels.
        var longSide: Int { self == .hd ? 1920 : 3840 }
    }

    enum Failure: Error { case setup, writing }

    private let recording: InkRecording
    private let artwork: Artwork
    private let speed: Double
    private let quality: Quality
    private let fps: Int32 = 30
    /// The finished sheet stays on screen this long at the end.
    private let hold = 2.0

    private let lock = NSLock()
    private var cancelled = false

    init(recording: InkRecording, artwork: Artwork, speed: Double, quality: Quality) {
        self.recording = recording
        self.artwork = artwork
        self.speed = speed
        self.quality = quality
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// Renders the whole video to `url`. `progress` is called with 0…1 from the rendering thread.
    /// Returns false if it was cancelled.
    func render(to url: URL, progress: @escaping (Double) -> Void) throws -> Bool {
        guard let device = MTLCreateSystemDefaultDevice(), let renderer = PaperRenderer(device: device) else { throw Failure.setup }

        // The sheet, as the desk lays it out.
        let sim = simulationSize(widthCM: artwork.widthCM, heightCM: artwork.heightCM, maxSide: Double(renderer.maxTextureSide))
        guard let scaledRecording = recording.scaled(width: sim.width, height: sim.height) else { throw Failure.setup }
        let fit = Double(quality.longSide) / Double(max(sim.width, sim.height))
        // Even sizes, which the encoder wants.
        let w = max(2, Int((Double(sim.width) * fit / 2).rounded()) * 2)
        let h = max(2, Int((Double(sim.height) * fit / 2).rounded()) * 2)
        let diamond = artwork.couplet?.spec.single == true
        renderer.paper = artwork.paper
        renderer.guide = artwork.guide
        guard renderer.resize(width: sim.width, height: sim.height, detail: Float(max(1, fit))) else { throw Failure.setup }
        renderer.diamond = diamond
        if let decor = artwork.printedDecor {
            let side = min(6144, max(renderer.fineWidth, renderer.fineHeight))
            let decorImage = DecorPainter.image(decor, widthCM: artwork.widthCM, heightCM: artwork.heightCM,
                                                layout: artwork.guide.layout(widthCM: artwork.widthCM, heightCM: artwork.heightCM),
                                                longSide: side, diamond: diamond)
            renderer.setDecorImage(decorImage)
        }

        let engine = StrokeEngine(brush: BrushState())
        engine.paper = artwork.paper
        engine.pxPerCM = Float(sim.pxPerCM)
        renderer.pxPerCM = Float(sim.pxPerCM)
        let player = InkPlayer(recording: scaledRecording)

        // Output.
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        var completed = false
        defer {
            if !completed {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: url)
            }
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: w * h * 6,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        guard writer.canAdd(input) else { throw Failure.setup }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.writing }
        writer.startSession(atSourceTime: .zero)

        var rawCache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &rawCache) == kCVReturnSuccess,
              let textureCache = rawCache else { throw Failure.setup }

        let safeSpeed = max(0.01, speed)
        let frameTime = 1.0 / Double(fps)
        let playFrames = Int((player.duration / safeSpeed / frameTime).rounded(.up))
        let total = playFrames + Int(hold / frameTime)
        // Several small steps a frame, as the screen's 120 Hz would take them.
        let substeps = max(1, Int((120 * frameTime * max(1, safeSpeed)).rounded(.up)))
        var clock: Double = 0

        for index in 0..<total {
            while !input.isReadyForMoreMediaData {
                if isCancelled { return false }
                if writer.status == .failed || writer.status == .cancelled {
                    throw writer.error ?? Failure.writing
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            if isCancelled { return false }

            guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? Failure.writing }
            var pixelBuffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
                  let buffer = pixelBuffer else { throw Failure.writing }
            var cvTexture: CVMetalTexture?
            guard CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, buffer, nil, .bgra8Unorm, w, h, 0, &cvTexture) == kCVReturnSuccess,
                  let cvTexture,
                  let frame = CVMetalTextureGetTexture(cvTexture),
                  let cb = renderer.queue.makeCommandBuffer() else {
                throw Failure.writing
            }

            let dt = frameTime / Double(substeps)
            for _ in 0..<substeps {
                clock += dt
                if !player.isFinished || player.clock < player.duration {
                    _ = player.advance(dt: dt * safeSpeed, engine: engine, renderer: renderer, into: cb, now: clock)
                }
                engine.withPendingStamps { pending in
                    guard !pending.contact.isEmpty || !pending.seep.isEmpty else { return }
                    renderer.encodeStamps(contact: pending.contact, seep: pending.seep, bounds: (pending.min, pending.max), into: cb, now: clock)
                }
                renderer.encodeSimulation(into: cb, dt: dt, now: clock)
            }

            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = frame
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            renderer.encodeComposite(into: cb, pass: pass, rect: SIMD4(0, 0, Float(w), Float(h)), shadow: false)
            cb.commit()
            cb.waitUntilCompleted()
            guard cb.status == .completed else { throw Failure.writing }

            while !input.isReadyForMoreMediaData {
                if isCancelled { return false }
                if writer.status == .failed || writer.status == .cancelled {
                    throw writer.error ?? Failure.writing
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            if isCancelled { return false }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps)) else {
                throw writer.error ?? Failure.writing
            }
            if index % 15 == 0 { CVMetalTextureCacheFlush(textureCache, 0) }
            if index % 5 == 0 { progress(Double(index + 1) / Double(total)) }
        }

        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if isCancelled { return false }
        guard writer.status == .completed else { throw writer.error ?? Failure.writing }
        completed = true
        progress(1)
        return true
    }
}
