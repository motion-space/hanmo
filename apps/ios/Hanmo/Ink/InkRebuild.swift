import Metal
import UIKit

/// Thread-safe background state observer so background GPU work can abort without touching `@MainActor`.
private final class BackgroundMonitor: @unchecked Sendable {
    static let shared = BackgroundMonitor()

    private let lock = NSLock()
    private var background = false

    private init() {
        let readInitial = {
            MainActor.assumeIsolated {
                UIApplication.shared.applicationState == .background
            }
        }
        if Thread.isMainThread {
            background = readInitial()
        } else {
            DispatchQueue.main.sync { background = readInitial() }
        }
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.set(true)
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.set(false)
        }
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.set(false)
        }
    }

    private func set(_ value: Bool) {
        lock.lock()
        background = value
        lock.unlock()
    }

    var isBackground: Bool {
        lock.lock()
        defer { lock.unlock() }
        return background
    }
}

/// Writes a recording onto a blank sheet of its own, off screen and as fast as the GPU allows,
/// and hands back the settled ink. This is how the sample works get their ink: only the
/// recordings come with the app, and the ink is written the first time a sample is opened.
enum InkRebuild {
    struct Result {
        var ink: Data
        var fine: Data?
        var width: Int
        var height: Int
        var renderer: PaperRenderer
    }

    /// `detail` is the display layer's resolution over the simulation's, as `PaperRenderer.resize`
    /// takes it. `progress` is told how far along it is, 0…1, now and then.
    static func run(_ recording: InkRecording, paper: PaperKind, guide: GuideConfig, widthCM: Double, heightCM: Double,
                    detail: Float, renderer existingRenderer: PaperRenderer? = nil, abortIfBackground: Bool = false,
                    progress: ((Double) -> Void)? = nil) -> Result? {
        if abortIfBackground, BackgroundMonitor.shared.isBackground { return nil }
        guard let renderer = existingRenderer ?? MTLCreateSystemDefaultDevice().flatMap({ PaperRenderer(device: $0) }) else {
            return nil
        }
        let size = simulationSize(widthCM: widthCM, heightCM: heightCM, maxSide: Double(renderer.maxTextureSide))
        renderer.paper = paper
        renderer.guide = guide
        renderer.copybook = nil
        renderer.setCopybookImage(nil)
        renderer.setDecorImage(nil)
        renderer.diamond = false
        guard renderer.resize(width: size.width, height: size.height, detail: detail) else { return nil }
        let engine = StrokeEngine(brush: BrushState())
        engine.paper = paper
        engine.pxPerCM = Float(size.pxPerCM)
        renderer.pxPerCM = Float(size.pxPerCM)
        let scaled = recording.scaled(width: size.width, height: size.height) ?? recording
        let player = InkPlayer(recording: scaled)
        var clock: Double = 0
        var frames = 0

        let maxInflight = 3
        let inflight = DispatchSemaphore(value: maxInflight)
        let batchLimit = 20
        var batchCB: MTLCommandBuffer?
        var batchSteps = 0

        func flushBatch() {
            guard let cb = batchCB else { return }
            batchCB = nil
            batchSteps = 0
            cb.addCompletedHandler { _ in inflight.signal() }
            cb.commit()
        }

        func drainInflight() {
            flushBatch()
            for _ in 0..<maxInflight { inflight.wait() }
            for _ in 0..<maxInflight { inflight.signal() }
        }

        func ensureCB() -> MTLCommandBuffer? {
            if let cb = batchCB { return cb }
            inflight.wait()
            guard let cb = renderer.queue.makeCommandBuffer() else {
                inflight.signal()
                return nil
            }
            batchCB = cb
            batchSteps = 0
            return cb
        }

        func step(_ dt: Double) -> Bool {
            if abortIfBackground, BackgroundMonitor.shared.isBackground { return false }
            guard let cb = ensureCB() else { return false }
            if !player.isFinished || player.clock < player.duration {
                _ = player.advance(dt: dt, engine: engine, renderer: renderer, into: cb, now: clock)
            }
            engine.withPendingStamps { pending in
                guard !pending.contact.isEmpty || !pending.seep.isEmpty else { return }
                renderer.encodeStamps(contact: pending.contact, seep: pending.seep, bounds: (pending.min, pending.max), into: cb, now: clock)
            }
            renderer.encodeSimulation(into: cb, dt: dt, now: clock)
            clock += dt
            frames += 1
            batchSteps += 1
            if batchSteps >= batchLimit { flushBatch() }
            return true
        }

        // Drying takes the last fifth of the bar.
        let playDT = 1.0 / 120.0
        while !player.isFinished || player.clock < player.duration {
            if !renderer.isWet, !engine.isActive, !engine.hasPendingStamps, player.isIdleBetweenOps,
               let wake = player.nextWakeTime, wake > player.clock + playDT {
                let jump = wake - player.clock
                player.fastForwardIdle(to: wake)
                clock += jump
                if player.clock >= player.duration, player.isFinished { break }
            }
            guard step(playDT) else {
                drainInflight()
                return nil
            }
            if frames % 120 == 0 { progress?(0.8 * player.clock / max(player.duration, 0.01)) }
        }
        // Let every last drop settle and dry (step <= 1/30s so capillary steps are never dropped).
        let dryDT = 1.0 / 30.0
        var waited = 0.0
        while renderer.isWet, waited < 150 {
            guard step(dryDT) else {
                drainInflight()
                return nil
            }
            waited += dryDT
            if frames % 60 == 0 { progress?(0.8 + 0.2 * min(1, waited / 30)) }
        }
        drainInflight()
        if abortIfBackground, BackgroundMonitor.shared.isBackground { return nil }
        guard let ink = renderer.inkData() else { return nil }
        progress?(1)
        return Result(ink: ink, fine: renderer.fineData(), width: renderer.width, height: renderer.height, renderer: renderer)
    }
}
