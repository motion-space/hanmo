import Combine
import Metal
import SwiftUI
import UIKit

/// How far a playback has got, apart from the rest of it: it changes all the time, and only the
/// bar under the picture is to be drawn again for it.
@MainActor
final class ReplayClock: ObservableObject {
    /// Seconds into the clip.
    @Published fileprivate(set) var time = 0.0
}

/// 回放, as it is watched: plays the writing over the picture on the share page, by the
/// screen's clock. The sheet and the effect on it are each a layer of their own, for the page to lay
/// over what does not move.
@MainActor
final class ReplayPlayer: NSObject, ObservableObject {
    /// A view that is drawn on by the GPU, all of it at once and at the size it is told.
    final class Pane: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
        var metal: CAMetalLayer { layer as! CAMetalLayer }
        var onWindow: (() -> Void)?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            metal.isOpaque = false
            metal.pixelFormat = .bgra8Unorm
            metal.framebufferOnly = true
            metal.allowsNextDrawableTimeout = true
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?()
        }
    }

    /// The finished sheet stays this long at the end.
    nonisolated static let hold = 2.0
    /// The longest side the sheet is drawn at to be watched, in pixels.
    nonisolated static let sharpest = 2200.0

    @Published private(set) var playing = false
    @Published private(set) var ready = false
    let clock = ReplayClock()
    let sheet = Pane(), effect = Pane()
    /// The picture they lie in, and which one it is of all that were made.
    private weak var board: UIView?
    private var number = 0
    private(set) var stage: WritingStage?
    private(set) var scene: ReplayScene?

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var shown: CFTimeInterval = 0
    private var time = 0.0 { didSet { if time != oldValue { told = false } } }
    private var told = true
    /// Where the bar was dragged to and the writing has not got to yet.
    private var goal: Double?
    /// A finger is on the bar: the writing waits for it.
    private var held = false
    private var stale = true
    private var effectStale = true
    private var frames = 0
    private var visible: (min: SIMD2<Float>, max: SIMD2<Float>) = (.zero, .zero)
    private var place = SIMD4<Float>(0, 0, 1, 1)
    /// The page is busy with a clip: nothing here moves meanwhile.
    @Published var paused = false { didSet { if paused != oldValue { wake() } } }

    /// How many times as fast as it was written.
    @Published private(set) var speed = 1.0
    /// How long the writing takes at that speed, and the clip with the finished sheet at its end.
    var writing: Double { (stage?.player.duration ?? 0) / speed }
    var length: Double { writing + Self.hold }

    // MARK: Setting up

    override init() {
        super.init()
        sheet.onWindow = { [weak self] in self?.windowChanged() }
    }

    private var isAffected: Bool {
        stage?.effect != nil && !effect.isHidden && effect.metal.drawableSize.width > 1
    }

    private var isRestingAmbient: Bool {
        !playing && !held && goal == nil && time >= length - 1e-6 && isAffected && stage?.effect?.pace != nil
    }

    private func windowChanged() {
        guard stage != nil else { return }
        if sheet.window != nil {
            if stale || (effectStale && isAffected) || playing || goal != nil || isRestingAmbient || stage?.effectHasPendingWork == true {
                wake()
            }
        } else {
            link?.isPaused = true
        }
    }

    func open(_ stage: WritingStage, scene: ReplayScene) {
        self.stage = stage
        self.scene = scene
        for pane in [sheet, effect] { pane.metal.device = stage.renderer.device }
        #if DEBUG
        if let probe = ReplayProbe.make() {
            stage.probe = probe
            speed = probe.speed
        }
        #endif
        ready = true
        play()
    }

    func close() {
        link?.invalidate()
        link = nil
        playing = false
    }

    /// Goes on from the same stroke, faster or slower.
    func set(speed new: Double) {
        guard new > 0, new != speed else { return }
        let over = max(0, time - writing), written = time * speed
        speed = new
        time = over > 0 ? writing + min(over, Self.hold) : min(writing, written / new)
        if let goal { self.goal = min(length, goal) }
        tell()
        wake()
    }

    func set(effect wanted: SheetEffect?) {
        stage?.setEffect(wanted)
        // A shadow alone is drawn with the sheet.
        let laid = wanted?.isLaid == true
        effect.isHidden = !laid
        effectStale = laid
        wake()
    }

    func set(edge: ReplayScene.Edge?) {
        scene?.edge = edge
        redraw()
    }

    func set(mark: ReplayScene.Picture?) {
        scene?.set(mark: mark)
        redraw()
    }

    func show(guides: Bool, copybook: Bool) {
        stage?.guides = guides
        stage?.copybook = copybook
        wake()
    }

    /// The sheet's normalized position in the effect texture (place) and in the chosen
    /// picture (inFrame). A new crop changes where particles start even when both textures fit.
    func fit(sheet size: CGSize, picture: CGSize, place: SIMD4<Float>, inFrame: SIMD4<Float>) {
        guard let stage, size.width > 1, picture.width > 1, place.z > 0, place.w > 0, inFrame.z > 0, inFrame.w > 0 else { return }
        let across = SIMD2(Float(stage.renderer.width) / inFrame.z, Float(stage.renderer.height) / inFrame.w)
        visible = (SIMD2(-inFrame.x, -inFrame.y) * across, SIMD2(1 - inFrame.x, 1 - inFrame.y) * across)

        let k = min(1, Self.sharpest / max(size.width, size.height))
        let w = Int((size.width * k).rounded()), h = Int((size.height * k).rounded())
        let past = scene?.edge?.apron ?? .zero
        let own = CGSize(width: (Double(w) * Double(1 + 2 * past.x)).rounded(), height: (Double(h) * Double(1 + 2 * past.y)).rounded())
        let f = min(1, Self.sharpest / max(picture.width, picture.height))
        let all = CGSize(width: (picture.width * f).rounded(), height: (picture.height * f).rounded())
        guard stage.sheet?.width != w || stage.sheet?.height != h || sheet.metal.drawableSize != own || effect.metal.drawableSize != all || self.place != place else { return }
        stage.resize(width: w, height: h)
        sheet.metal.drawableSize = own
        effect.metal.drawableSize = all
        self.place = place
        redraw()
    }

    /// Whether `view` is to have the two layers. Where the page is laid out the other way round a
    /// new picture takes the place of the old, which may be told of a change once more before it
    /// goes: it would take them back, and be gone with them.
    func lies(in view: UIView, number new: Int) -> Bool {
        if board === view { return true }
        guard board == nil || new > number else { return false }
        board = view
        number = new
        return true
    }

    // MARK: Playing

    func play() {
        guard stage != nil else { return }
        if time >= length - 1e-6 { goal = 0 }
        playing = true
        wake()
    }

    func pause() { playing = false }

    /// The bar is dragged to `time`. The writing stays there until it is let go.
    func scrub(to time: Double) {
        held = true
        self.time = min(length, max(0, time))
        goal = self.time
        tell()
        wake()
    }

    func letGo() {
        held = false
        wake()
    }

    private func tell() {
        clock.time = time
        told = true
    }

    private func redraw() {
        stale = true
        effectStale = true
        wake()
    }

    private func wake() {
        guard stage != nil else { return }
        if link == nil {
            // It would hold on to what it calls, and that to it.
            final class Weak: NSObject {
                weak var player: ReplayPlayer?
                @objc func tick(_ link: CADisplayLink) {
                    guard let player else { return link.invalidate() }
                    MainActor.assumeIsolated { player.tick(link) }
                }
            }
            let weak = Weak()
            weak.player = self
            let link = CADisplayLink(target: weak, selector: #selector(Weak.tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        if link?.isPaused == true { last = 0 }
        link?.isPaused = false
    }

    private func tick(_ link: CADisplayLink) {
        guard let stage else { return }
        let now = link.targetTimestamp
        var dt = last > 0 ? min(0.1, max(0, now - last)) : 1.0 / 60
        last = now
        if paused {
            // The sheet is there as it stands, for all that nothing goes on on it.
            if stale, sheet.window != nil { draw(0, active: false, ambient: false) }
            link.isPaused = !stale || sheet.window == nil
            return
        }
        #if DEBUG
        if let probe = stage.probe { dt = probe.frameDT(real: dt) }
        #endif
        var stepped = false
        if let goal {
            // Another tick, if it is far.
            if stage.seek(to: goal * speed, speed: speed, within: 0.009) {
                time = goal
                self.goal = nil
            }
            effectStale = isAffected
        } else if playing, !held {
            stage.step(dt, speed: speed)
            stepped = true
            time = min(length, time + dt)
            if time >= length {
                playing = false
                #if DEBUG
                // The sheet as it was at the end is not of the next round.
                if stage.probe?.loopFinished() == true { return play() }
                #endif
            }
        }
        if !told, now - shown > 0.03 || !playing || held {
            shown = now
            tell()
        }
        let active = stepped || (playing && !held) || goal != nil
        let ambient = !active && isRestingAmbient
        draw((active || ambient) ? dt : 0, active: active, ambient: ambient)
        let pending = isAffected && stage.effectHasPendingWork
        if goal == nil, !active, !ambient, !pending, (!stale && !effectStale) || sheet.window == nil, told {
            link.isPaused = true
        }
    }

    private func draw(_ dt: Double, active: Bool = true, ambient: Bool = false) {
        guard let stage, let scene else { return }
        let affected = isAffected
        if !affected { effectStale = false }
        let pending = affected && stage.effectHasPendingWork
        let drawEffect = affected && (active || ambient || effectStale || pending)
        let nextFrame = frames + 1
        let drying = active && nextFrame % 3 == 0
        let needsSheet = stale || stage.needsPaint(drying: drying)
        guard needsSheet || drawEffect else { return }
        guard let cb = stage.renderer.queue.makeCommandBuffer() else { return }
        frames = nextFrame
        if drawEffect { stage.advanceEffect(dt, visible: visible, into: cb, ambient: ambient) }
        // Drying is slow to the eye: twenty times a second is plenty.
        let changed = needsSheet ? stage.paint(into: cb, drying: drying) : false
        if changed || stale, let picture = stage.sheet {
            if sheet.window != nil, let drawable = sheet.metal.nextDrawable() {
                scene.draw(sheet: picture, into: cb, target: drawable.texture)
                cb.present(drawable)
                stale = false
            } else {
                stale = true
            }
        }
        if drawEffect, effect.window != nil, let drawable = effect.metal.nextDrawable() {
            let target = drawable.texture, w = Float(target.width), h = Float(target.height)
            stage.effect?.encode(into: cb, target: target, rect: SIMD4(place.x * w, place.y * h, place.z * w, place.w * h), clear: true)
            cb.present(drawable)
            effectStale = stage.effectHasPendingWork
        }
        cb.commit()
    }
}
