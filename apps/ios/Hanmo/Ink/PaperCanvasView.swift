import MetalKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass
import simd

/// Bridge between SwiftUI and the canvas view.
@MainActor
final class CanvasController: ObservableObject {
    fileprivate(set) weak var view: PaperCanvasView?
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var isZoomed = false
    /// The writing on the sheet can be played back from a blank sheet.
    @Published var canReplay = false
    /// Playback: seconds played and in all, and whether it is running.
    @Published var playhead: Double = 0
    @Published var playLength: Double = 0
    @Published var isPlaying = false
    var onStrokeEnd: (() -> Void)?
    /// 印章: the stone has left where it is held to show its face, for the sheet, and is not
    /// yet back. Its picture is there the rest of the time.
    @Published fileprivate(set) var sealAway = false
    /// The pen is writing with a brush that has no ink left on it.
    var onDry: (() -> Void)?
    @Published fileprivate(set) var hasDrawingTouch = false
    /// 字帖: the copybook is being placed, so the pen moves it about instead of writing.
    @Published fileprivate(set) var placingCopybook = false
    /// The copybook was moved, sized or turned by hand on the sheet.
    var onCopybook: ((Copybook) -> Void)?

    func setCopybook(_ copybook: Copybook?) { view?.setCopybook(copybook) }
    func setCopybookImage(_ image: UIImage?) { view?.setCopybookImage(image) }
    var hasCopybookImage: Bool { view?.renderer?.hasCopybookImage ?? false }
    func setPlacingCopybook(_ on: Bool) { view?.setPlacingCopybook(on) }

    func undo() { view?.undo() }
    func redo() { view?.redo() }
    func clear() { view?.clearSheet() }
    func resetZoom() { view?.resetZoom(animated: true) }
    /// Eases the sheet back to rest and returns once it is there; at once if it already was.
    func unzoom() async {
        guard let view, isZoomed else { return }
        let duration = view.resetZoom(animated: true)
        if duration > 0 { try? await Task.sleep(for: .seconds(duration)) }
    }
    /// Draws the whole sheet again, e.g. after it was hidden.
    func redraw() { view?.redraw() }
    func setPaper(_ paper: PaperKind) { view?.setPaper(paper) }
    func setGuide(_ guide: GuideConfig) { view?.setGuide(guide) }
    func setDecor(_ decor: Decor?, widthCM: Double, heightCM: Double, diamond: Bool = false) {
        view?.setDecor(decor, widthCM: widthCM, heightCM: heightCM, diamond: diamond)
    }
    func setEvaporation(_ value: Float) { view?.renderer?.evaporation = value }
    /// nil puts the brush back in the hand.
    func setRubber(_ rubber: Rubber?) { view?.setRubber(rubber) }
    /// 印章: the seal in the hand, which the pen and the fingers then press on the sheet instead
    /// of writing; nil puts it down. Call again when the hand takes up another seal.
    func setSeal(_ hand: SealHand?) { view?.setSeal(hand) }
    /// Where the seal is held to show its face, in the window: its picture is there, and the
    /// stone itself leaves from there for the sheet, and comes back to it.
    func setSealHome(_ frame: CGRect) { view?.setSealHome(frame) }
    func setDeskUp(_ up: Bool) { view?.setDeskUp(up) }
    /// Shows what the seal would print, at the size it now has, while that size is being set.
    func previewSeal(_ on: Bool) { view?.previewSeal(on) }
    /// 特效：雪. Snow falls on the sheet and settles on the strokes; `size` 0…1 is how big the
    /// flakes are and how deep it can lie, nil stops it. It is never part of the work.
    /// `settled` 0…1 is how full the drifts start, where it starts to snow on a sheet that
    /// had been snowed on before.
    func setSnow(_ size: Double?, settled: Double = 0) { view?.setSnow(size, settled: settled) }
    /// How full the drifts on the sheet are, 0…1; nil when it does not snow.
    var snowFill: Double? { view?.snow.flatMap { $0.on ? $0.fill : nil } }
    /// The sheet as the gallery shows it: with its snow, if it snows.
    func thumbnail() -> UIImage? { picture(guides: true, effects: true, maxSide: 900) }
    /// `recording` is how the ink being loaded was written, if it was recorded.
    func layOut(widthCM: Double, heightCM: Double, ink: Data?, fine: Data? = nil, recording: InkRecording? = nil) {
        view?.layOut(widthCM: widthCM, heightCM: heightCM, ink: ink, fine: fine, recording: recording)
    }

    /// Settled ink layers, how they were written, and a thumbnail, for saving.
    func export() -> (ink: Data, fine: Data?, recording: InkRecording?, width: Int, height: Int, thumbnail: UIImage?)? {
        guard let view, let renderer = view.renderer, let ink = renderer.inkData() else { return nil }
        let fine = renderer.fineData()
        view.syncHistory()
        return (ink, fine, view.recorder.recording, renderer.width, renderer.height, thumbnail())
    }

    /// Where the sheet lies on screen, in window coordinates.
    var sheetFrame: CGRect? {
        guard let view, view.window != nil else { return nil }
        let r = view.sheetRect
        return r.isEmpty ? nil : view.convert(r, to: nil)
    }

    /// How what is on the sheet now was written.
    var recording: InkRecording? { view?.recorder.recording }

    // MARK: Playback

    /// Turns the canvas into a player: the pen no longer writes, fingers still zoom.
    func play(_ recording: InkRecording) { view?.play(recording) }
    func pause() { view?.setPaused(true) }
    func resume() {
        if let view, playLength > 0, playhead >= playLength {
            view.restart()
        } else {
            view?.setPaused(false)
        }
    }
    func restart() { view?.restart() }
    func setSpeed(_ speed: Double) { view?.playbackSpeed = speed }

    /// The sheet as a picture, by default at the full resolution it was written in.
    /// `paper: false` gives the ink alone on a transparent ground.
    /// `effects` lays whatever lies on the strokes (snow) over it, as it lies now.
    func picture(guides: Bool, paper: Bool = true, copybook: Bool = true, effects: Bool = false, maxSide: Int = 6000) -> UIImage? {
        guard let view, let renderer = view.renderer,
              let image = renderer.image(maxSide: maxSide, guides: guides, bare: !paper, copybook: copybook) else { return nil }
        guard effects, let base = image.cgImage,
              let layer = view.snow, layer.on,
              let snow = layer.still(width: base.width, height: base.height, queue: renderer.queue) else { return image }
        // The sheet without its paper is straight alpha and the snow premultiplied: they are
        // put together here rather than blended on the GPU.
        let space = CGColorSpaceCreateDeviceRGB()
        let alphaInfo: CGImageAlphaInfo = (!paper || renderer.diamond) ? .premultipliedFirst : .noneSkipFirst
        let info = CGBitmapInfo.byteOrder32Little.rawValue | alphaInfo.rawValue
        guard let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: base.width * 4,
                                  space: space, bitmapInfo: info) else { return image }
        let all = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        ctx.interpolationQuality = .none
        ctx.draw(base, in: all)
        ctx.draw(snow, in: all)
        return ctx.makeImage().map { UIImage(cgImage: $0) } ?? image
    }
}

/// What the pen rubs out with: a round rubber of a given size on the paper, or whole guide cells.
enum Rubber: Equatable {
    case free(diameterCM: Double)
    case cell
}

struct PaperCanvas: UIViewRepresentable {
    let controller: CanvasController
    let brush: BrushState
    /// What lies over the edges of the canvas (the bar, the dock): the sheet rests clear of
    /// it, and only goes under it when zoomed or slid.
    var insets = EdgeInsets()

    func makeUIView(context: Context) -> PaperCanvasView {
        let view = PaperCanvasView(brush: brush)
        view.controller = controller
        controller.view = view
        view.restInsets = insets
        return view
    }

    func updateUIView(_ view: PaperCanvasView, context: Context) { view.restInsets = insets }
}

final class PaperCanvasView: MTKView, MTKViewDelegate {
    private(set) var renderer: PaperRenderer?
    private let engine: StrokeEngine
    weak var controller: CanvasController?
    /// The part of the view the sheet is fitted into when not zoomed; the rest is covered.
    var restInsets = EdgeInsets() {
        didSet {
            guard restInsets != oldValue else { return }
            clampPan()
            syncController()
            wake()
        }
    }
    /// Keeps step with the undo history, so the writing can be played back.
    let recorder = InkRecorder()
    private var strokeTag = 0
    /// Set while the canvas plays a recording instead of taking the pen.
    private var player: InkPlayer?
    private var playbackPaused = false
    var playbackSpeed: Double = 1
    private var lastPlayheadSync: CFTimeInterval = 0
    #if DEBUG
    private lazy var probe = ReplayProbe.make()
    #endif

    private var zoom: CGFloat = 1
    private var pan: CGPoint = .zero
    /// The sheet easing back to rest: where it set out from, and when.
    private var zoomBack: (zoom: CGFloat, pan: CGPoint, start: CFTimeInterval)?
    private static let zoomBackDuration: CFTimeInterval = 0.35
    private var drawingTouch: UITouch? {
        // Writing jolts the device too; the vessels stay asleep through it.
        didSet {
            let active = drawingTouch != nil
            DeskMotion.shared.writing = active
            if controller?.hasDrawingTouch != active {
                controller?.hasDrawingTouch = active
            }
        }
    }
    private var lastStrokeSample: BrushSample?
    private var pencilSeen = false
    private var strokeHasSnapshot = false
    private var demo: DemoPlayer?
    private var lastFrame: CFTimeInterval = 0
    private var lastActivity: CFTimeInterval = 0
    /// Last time a finger, the pen or a gesture asked for a redraw.
    private var lastInput: CFTimeInterval = 0
    private var lastPinchPoint: CGPoint = .zero
    /// The finished picture, kept between frames so that only what changed is drawn again.
    private var cache: MTLTexture?
    private var scissorGrid: [UInt8] = []
    private var needsFull = true
    private var drawnHover = SIMD4<Float>(repeating: 0)
    private var frameCount = 0
    private var rubber: Rubber?
    /// Where the rubber last was, in sheet pixels, and the last cell it emptied.
    private var rubbedAt: SIMD2<Float>?
    private var rubbedCell: PaperRenderer.Box?
    /// Areas rubbed out since the last frame.
    private var rubbedBoxes: [PaperRenderer.Box] = []
    /// 特效：雪, while it snows and until it has melted away after.
    private(set) var snow: SnowLayer?
    /// Outline of the rubber under the pen.
    private let cursor = CAShapeLayer()

    /// 印章: the seal in the hand, nil while writing.
    private var sealHand: SealHand?
    /// Where the middle of its face is on the sheet, in sheet pixels: where it is coming down,
    /// or where a hovering pen holds it over the paper.
    private var sealAt: SIMD2<Float>?
    /// A pen is hovering with the seal: only then is there anything to show before it comes down.
    private var sealHovering = false
    /// A touch on the sheet while the seal is in the hand: moving it about, or pressing it down.
    private struct SealJob {
        var touch: UITouch
        var down: CGPoint
        var at: CGPoint
        var from: SIMD2<Float>
        var began: TimeInterval
        var press = SealPress()
        var stamping = SealStamping()
        /// Pressed home, which is where it stays: until then it goes where the hand takes it
        /// and leaves nothing, and from then the hand can only rock it.
        var planted = false
        /// Where the hand last stood, and when it left there, if it has: it is carrying the
        /// seal while it keeps leaving where it stood.
        var stood: CGPoint?
        var moved: TimeInterval?
        /// Where the hand has just been, back as far as `pressTook`.
        var trail: [(at: TimeInterval, point: CGPoint)] = []
        /// How far its patch has reached at the most since it was pressed home.
        var reach: Float = 0
    }
    /// A hand is carrying the seal when it is this many points from where it stood. A finger
    /// pressing down rolls from its tip on to its pad, which takes the middle of its patch
    /// some twenty points towards the wrist before the patch is seen to grow, and fifty by the
    /// time it has: under this much, that is all it may be.
    private static let carryFar: CGFloat = 32
    /// A hand that has been carrying the seal must have stood this long before it can press it home.
    private static let carryPause: TimeInterval = 0.2
    /// How long a press takes to show in the patch: where the hand was this long before it
    /// did is where it stood to press.
    private static let pressTook: TimeInterval = 0.12
    private var sealJob: SealJob?
    /// What the seal would leave, faint, where it is held; and the top of the stone as it comes down.
    private let sealGhost = CALayer()
    private let sealStone = CALayer()
    /// The stone as a thing with sides, over its shadow; made when a seal is first taken up.
    private var sealModel: SealStoneView?
    /// How far the stone has come from where it is held to where it is going, 0…1.
    private var sealFly: Float = 0
    /// Where it is held to show its face, in the window.
    private var sealHome = CGRect.zero
    /// The desk the canvas lies on is up: faded in, and not on its way out.
    private var deskUp = false
    /// How much longer the stone stays where it is held once it is back, and how long it has
    /// been showing since it left, in seconds: it fades out over the one and in over the other.
    private var sealLinger = 0.0
    private var sealShown = 0.0
    static let sealFade = 0.12
    /// The shape of the seal last taken up: which stone it is.
    private var sealShape = 1.0
    private var sealSolid = false
    /// What the stone is in: as wide as the window.
    private let sealHolder = UIView()
    /// Where it last stood on the sheet, and how.
    private var sealPressed: (at: CGPoint, height: CGFloat, down: Float, tilt: SIMD2<Float>) = (.zero, 1, 0, .zero)
    /// What the hand feels of it: see `SealHaptics`.
    private lazy var sealHaptics = SealHaptics(view: self)

    /// What a touch on the sheet does to the copybook while it is being placed.
    private enum Grip { case move, size, turn }
    private var placing = false
    /// The single touch holding the copybook, where it last was and what it took hold of.
    private var holdTouch: UITouch?
    private var holdAt: CGPoint = .zero
    private var grip = Grip.move
    /// How far it has been turned by hand, before settling on a quarter turn.
    private var rawTurn = 0.0
    private var turning: UIRotationGestureRecognizer?
    /// The copybook's outline, and the handles on its corners and above its top edge.
    private let frameLayer = CAShapeLayer()
    private let handleLayer = CAShapeLayer()

    init(brush: BrushState) {
        engine = StrokeEngine(brush: brush)
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        if let device { renderer = PaperRenderer(device: device) }
        delegate = self
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: Perf.opaque ? 1 : 0)
        isOpaque = Perf.opaque
        backgroundColor = Perf.opaque ? .black : .clear
        // The cached picture is copied straight into the drawable.
        framebufferOnly = false
        preferredFramesPerSecond = 120
        isMultipleTouchEnabled = true

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pinch.delegate = self
        addGestureRecognizer(pinch)

        // Two fingers also slide the sheet about, with or without pinching.
        let slide = UIPanGestureRecognizer(target: self, action: #selector(handleSlide(_:)))
        slide.minimumNumberOfTouches = 2
        slide.maximumNumberOfTouches = 2
        slide.allowedTouchTypes = pinch.allowedTouchTypes
        slide.delegate = self
        addGestureRecognizer(slide)

        // Two fingers tapped together take the last stroke back; three bring it back.
        // The system tap is too forgiving: a short pinch passes for one.
        for (fingers, action) in [(2, #selector(handleUndoTap)), (3, #selector(handleRedoTap))] {
            let tap = FingerTapRecognizer(fingers: fingers, target: self, action: action)
            tap.allowedTouchTypes = pinch.allowedTouchTypes
            tap.delegate = self
            addGestureRecognizer(tap)
        }

        // Two fingers turn the copybook while it is being placed; otherwise this stays out of the way.
        let turn = UIRotationGestureRecognizer(target: self, action: #selector(handleTurn(_:)))
        turn.allowedTouchTypes = pinch.allowedTouchTypes
        turn.delegate = self
        turn.isEnabled = false
        addGestureRecognizer(turn)
        turning = turn

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))

        let overlay = UIView()
        overlay.isUserInteractionEnabled = false
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(overlay)
        cursor.fillColor = UIColor.white.withAlphaComponent(0.22).cgColor
        cursor.strokeColor = UIColor.black.withAlphaComponent(0.5).cgColor
        cursor.lineWidth = 1.5
        cursor.isHidden = true
        overlay.layer.addSublayer(cursor)
        let blue = UIColor.systemBlue.cgColor
        frameLayer.fillColor = nil
        frameLayer.strokeColor = blue
        frameLayer.lineWidth = 1.5
        frameLayer.isHidden = true
        handleLayer.fillColor = UIColor.white.cgColor
        handleLayer.strokeColor = blue
        handleLayer.lineWidth = 1.5
        handleLayer.shadowOpacity = 0.25
        handleLayer.shadowRadius = 1.5
        handleLayer.shadowOffset = CGSize(width: 0, height: 1)
        handleLayer.isHidden = true
        overlay.layer.addSublayer(frameLayer)
        overlay.layer.addSublayer(handleLayer)
        sealGhost.isHidden = true
        sealGhost.shadowOpacity = 0.22
        sealGhost.shadowRadius = 8
        sealGhost.shadowOffset = CGSize(width: 0, height: 8)
        sealStone.isHidden = true
        sealStone.shadowOpacity = 0.5
        sealStone.shadowRadius = 5
        sealStone.shadowOffset = CGSize(width: 2, height: 4)
        overlay.layer.addSublayer(sealGhost)
        overlay.layer.addSublayer(sealStone)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    // MARK: Sheet configuration

    func layOut(widthCM: Double, heightCM: Double, ink: Data?, fine: Data? = nil, recording: InkRecording? = nil) {
        guard let renderer else { return }
        if let touch = drawingTouch { touchesCancelled([touch], with: nil) }
        holdTouch = nil
        sealJob = nil
        if let demo {
            demo.restore(engine: engine)
            self.demo = nil
            engine.cancel()
        }
        let size = simulationSize(widthCM: widthCM, heightCM: heightCM, maxSide: Double(renderer.maxTextureSide))
        // An iPad shows 132 points to the inch: at life size a centimetre is this many pixels.
        let screenPxPerCM = 132.0 * Double(UIScreen.main.nativeScale) / 2.54
        renderer.resize(width: size.width, height: size.height, detail: Float(screenPxPerCM / size.pxPerCM))
        if let ink { renderer.loadInk(ink) }
        if let fine { renderer.loadFine(fine) }
        recorder.reset(width: size.width, height: size.height, continuing: recording, blank: ink == nil)
        snow?.layOut(width: size.width, height: size.height)
        engine.pxPerCM = Float(size.pxPerCM)
        renderer.pxPerCM = Float(size.pxPerCM)
        zoomBack = nil
        zoom = 1
        pan = .zero
        // A seal in the hand starts over on the new sheet.
        sealAt = nil
        if sealHand != nil { setSeal(sealHand) }
        syncController()
        wake()
    }

    func setPaper(_ paper: PaperKind) {
        guard let renderer, renderer.paper != paper else { return }
        renderer.paper = paper
        engine.paper = paper
        renderer.regeneratePaper()
        wake()
    }

    func setGuide(_ guide: GuideConfig) {
        renderer?.guide = guide
        wake()
    }

    /// 装饰 printed on the sheet, drawn for its size and its cells.
    /// `diamond`: a 斗方, the paper a square stood on its corner inside the sheet.
    func setDecor(_ decor: Decor?, widthCM: Double, heightCM: Double, diamond: Bool = false) {
        guard let renderer else { return }
        let side = min(6144, max(renderer.fineWidth, renderer.fineHeight))
        let image = decor.flatMap {
            DecorPainter.image($0, widthCM: widthCM, heightCM: heightCM,
                               layout: renderer.guide.layout(widthCM: widthCM, heightCM: heightCM), longSide: side, diamond: diamond)
        }
        renderer.diamond = diamond
        renderer.setDecorImage(image)
        redraw()
    }

    // MARK: Copybook

    func setCopybook(_ copybook: Copybook?) {
        guard let renderer, renderer.copybook != copybook else { return }
        renderer.copybook = copybook
        if copybook == nil { setPlacingCopybook(false) }
        controller?.placingCopybook = isPlacing
        wake()
    }

    func setCopybookImage(_ image: UIImage?) {
        renderer?.setCopybookImage(image)
        controller?.placingCopybook = isPlacing
        wake()
    }

    private var isPlacing: Bool { placing && renderer?.copybook != nil && renderer?.hasCopybookImage == true }

    func setPlacingCopybook(_ on: Bool) {
        guard placing != on else { return }
        if on, let touch = drawingTouch { touchesCancelled([touch], with: nil) }
        if !on, holdTouch != nil { commitCopybook() }
        placing = on
        holdTouch = nil
        turning?.isEnabled = on
        if on {
            renderer?.hover = .zero
            showCursor(at: nil)
        }
        controller?.placingCopybook = isPlacing
        showCopybookFrame()
        wake()
    }

    /// Where the copybook lies in the view: its centre, size and turn, its corners from the top
    /// left clockwise, and the handle that turns it, standing off its top edge.
    private var copybookFrame: (center: CGPoint, size: CGSize, corners: [CGPoint], knob: CGPoint)? {
        guard let renderer, renderer.width > 0, let c = renderer.copybook else { return nil }
        let sr = sheetRect
        let center = CGPoint(x: sr.minX + c.cx * sr.width, y: sr.minY + c.cy * sr.height)
        let w = c.width * sr.width, h = w * c.aspect
        let cs = cos(c.rotation), sn = sin(c.rotation)
        let at = { (x: CGFloat, y: CGFloat) in CGPoint(x: center.x + x * cs - y * sn, y: center.y + x * sn + y * cs) }
        return (center, CGSize(width: w, height: h),
                [at(-w / 2, -h / 2), at(w / 2, -h / 2), at(w / 2, h / 2), at(-w / 2, h / 2)], at(0, -h / 2 - 30))
    }

    /// Draws the outline and handles where the copybook lies now, or hides them.
    private func showCopybookFrame() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard isPlacing, let f = copybookFrame else {
            frameLayer.isHidden = true
            handleLayer.isHidden = true
            return
        }
        let outline = CGMutablePath()
        outline.addLines(between: f.corners)
        outline.closeSubpath()
        outline.move(to: CGPoint(x: (f.corners[0].x + f.corners[1].x) / 2, y: (f.corners[0].y + f.corners[1].y) / 2))
        outline.addLine(to: f.knob)
        frameLayer.path = outline
        let handles = CGMutablePath()
        for p in f.corners { handles.addEllipse(in: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)) }
        handles.addEllipse(in: CGRect(x: f.knob.x - 8, y: f.knob.y - 8, width: 16, height: 16))
        handleLayer.path = handles
        frameLayer.isHidden = false
        handleLayer.isHidden = false
    }

    /// Changes where the copybook lies: `change` is handed its centre in the view, its width
    /// (as a share of the sheet's) and its turn.
    private func place(_ change: (inout CGPoint, inout Double, inout Double) -> Void) {
        guard let renderer, var c = renderer.copybook else { return }
        let sr = sheetRect
        guard sr.width > 0 else { return }
        var center = CGPoint(x: sr.minX + c.cx * sr.width, y: sr.minY + c.cy * sr.height)
        var width = c.width, rotation = c.rotation
        change(&center, &width, &rotation)
        c.cx = (center.x - sr.minX) / sr.width
        c.cy = (center.y - sr.minY) / sr.height
        c.width = width
        c.rotation = rotation
        c = c.clamped()
        renderer.copybook = c
        wake()
    }

    private func commitCopybook() {
        if let c = renderer?.copybook { controller?.onCopybook?(c) }
    }

    /// Within three degrees of a quarter turn, a turn by hand settles on it.
    private func snapped(_ angle: Double) -> Double {
        let quarter = Double.pi / 2
        let near = (angle / quarter).rounded() * quarter
        return abs(angle - near) < 3 * .pi / 180 ? near : angle
    }

    private func gripFor(_ p: CGPoint, finger: Bool) -> Grip {
        guard let f = copybookFrame else { return .move }
        let reach: CGFloat = finger ? 30 : 20
        if hypot(p.x - f.knob.x, p.y - f.knob.y) <= reach { return .turn }
        if f.corners.contains(where: { hypot(p.x - $0.x, p.y - $0.y) <= reach }) { return .size }
        return .move
    }

    /// One finger or the pen on the copybook: a corner sizes it, the knob turns it, anywhere else moves it.
    private func drag(to p: CGPoint) {
        let prev = holdAt
        holdAt = p
        place { center, width, rotation in
            switch grip {
            case .move:
                center.x += p.x - prev.x
                center.y += p.y - prev.y
            case .size:
                let d0 = hypot(prev.x - center.x, prev.y - center.y)
                if d0 > 4 { width *= hypot(p.x - center.x, p.y - center.y) / d0 }
            case .turn:
                rawTurn += atan2(p.y - center.y, p.x - center.x) - atan2(prev.y - center.y, prev.x - center.x)
                rotation = snapped(rawTurn)
            }
        }
    }

    @objc private func handleTurn(_ g: UIRotationGestureRecognizer) {
        guard isPlacing else { return }
        switch g.state {
        case .changed:
            let point = g.location(in: self), angle = Double(g.rotation)
            g.rotation = 0
            place { center, _, rotation in
                let dx = center.x - point.x, dy = center.y - point.y
                center = CGPoint(x: point.x + dx * cos(angle) - dy * sin(angle), y: point.y + dx * sin(angle) + dy * cos(angle))
                rotation += angle
            }
        case .ended, .cancelled:
            commitCopybook()
        default:
            break
        }
    }

    func undo() {
        guard player == nil, drawingTouch == nil, sealJob == nil, !isPlacing else { return }
        if let tag = renderer?.undo(now: CACurrentMediaTime()) { recorder.undid(tag) }
        snow?.inkChanged()
        syncController()
        wake()
    }

    func redo() {
        guard player == nil, drawingTouch == nil, sealJob == nil, !isPlacing else { return }
        if let tag = renderer?.redo(now: CACurrentMediaTime()) { recorder.redid(tag) }
        snow?.inkChanged()
        syncController()
        wake()
    }

    func syncHistory() { syncController() }

    func redraw() { wake() }

    func clearSheet() {
        guard player == nil else { return }
        if let touch = drawingTouch { touchesCancelled([touch], with: nil) }
        if let demo {
            demo.restore(engine: engine)
            self.demo = nil
            engine.cancel()
        }
        renderer?.beginUndoStep(wholeSheet: true, tag: recorder.clear())
        renderer?.clear()
        snow?.inkChanged()
        syncController()
        wake()
    }

    func setSnow(_ size: Double?, settled: Double = 0) {
        guard let size else {
            // It melts over the next few frames, then the layer goes.
            snow?.on = false
            wake(full: false)
            return
        }
        if let snow {
            snow.on = true
            snow.size = size
        } else if let renderer, let layer = SnowLayer(device: renderer.device, size: size) {
            if renderer.width > 0 { layer.layOut(width: renderer.width, height: renderer.height, settled: Float(settled)) }
            snow = layer
        }
        wake(full: false)
    }

    func setRubber(_ rubber: Rubber?) {
        guard self.rubber != rubber else { return }
        if let touch = drawingTouch { touchesCancelled([touch], with: nil) }
        self.rubber = rubber
        cursor.isHidden = true
        renderer?.hover = .zero
        wake(full: false)
    }

    // MARK: Seals

    func setSeal(_ hand: SealHand?) {
        if let touch = drawingTouch { touchesCancelled([touch], with: nil) }
        sealHand = hand
        sealJob = nil
        sealHaptics.end(printed: false, at: .zero)
        if hand != nil { SealHaptics.ready() } else { SealHaptics.rest() }
        cursor.isHidden = true
        renderer?.hover = .zero
        sealAt = nil
        sealHovering = false
        sealSizing = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sealGhost.contents = hand?.face?.ghost
        if let face = hand?.face {
            sealShape = face.aspect
            readyStone()
            // The picture of it from above stands in where there is no shape to turn.
            sealStone.contents = sealSolid ? nil : SealArt.top(aspect: face.aspect)
        } else {
            sealStone.contents = nil
        }
        CATransaction.commit()
        placeSeal()
        flyStone(dt: 0)
        wake(full: false)
    }

    /// While its size is being set the seal's print shows in the middle of what can be seen of
    /// the sheet, so the hand can judge it against the writing.
    func previewSeal(_ on: Bool) {
        guard sealHand != nil, sealJob == nil else { return }
        if on, let renderer, renderer.width > 0, let size = sealSize {
            let middle = sheetRect.intersection(bounds)
            let q = sheetPoint(CGPoint(x: middle.midX, y: middle.midY))
            sealAt = sealCenter(q, size: size, in: renderer)
        }
        sealSizing = on
        placeSeal()
    }
    private var sealSizing = false

    /// The face's size on the sheet, in sheet pixels.
    private var sealSize: SIMD2<Float>? {
        guard let hand = sealHand, let face = hand.face else { return nil }
        let long = Float(hand.sizeCM) * engine.pxPerCM
        return face.aspect >= 1 ? SIMD2(long, long / Float(face.aspect)) : SIMD2(long * Float(face.aspect), long)
    }

    /// Puts the seal's layers where it is on the sheet, which may have been zoomed or slid.
    /// `down` 0…1 is how far it is pressed in, `tilt` how it is rocked.
    private func placeSeal(down: Float = 0, tilt: SIMD2<Float> = .zero) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard sealHand != nil, player == nil, let at = sealAt, let size = sealSize, let renderer, renderer.width > 0 else {
            sealGhost.isHidden = true
            sealStone.isHidden = true
            return
        }
        let r = sheetRect
        let k = r.width / CGFloat(renderer.width)
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(size.x) * k, height: CGFloat(size.y) * k)
        let center = CGPoint(x: r.minX + CGFloat(at.x) * k, y: r.minY + CGFloat(at.y) * k)
        let pressing = sealJob != nil
        for layer in [sealGhost, sealStone] {
            layer.bounds = bounds
            layer.position = center
        }
        // A finger gives no warning of where it will land, so there is nothing to show until it
        // does; a pen that hovers does, and under it goes what the seal would leave.
        sealGhost.isHidden = pressing || !(sealHovering || sealSizing)
        sealStone.isHidden = !pressing
        var t = CATransform3DIdentity
        t.m34 = -1 / 500
        t = CATransform3DRotate(t, CGFloat(-tilt.y) * 0.12, 1, 0, 0)
        t = CATransform3DRotate(t, CGFloat(tilt.x) * 0.12, 0, 1, 0)
        let s = CGFloat(1 - 0.05 * down)
        sealStone.transform = CATransform3DScale(t, s, s, 1)
        sealStone.shadowPath = sealStone.contents == nil ? CGPath(rect: bounds, transform: nil) : nil
        if pressing {
            sealPressed = (center, bounds.height, down, tilt)
        }
    }

    /// Makes the stone, once, and gives it the shape now in use.
    private func readyStone() {
        if sealModel == nil {
            let model = SealStoneView()
            model.isHidden = true
            if let window {
                window.addSubview(sealHolder)
            }
            sealModel = model
            sealHolder.isUserInteractionEnabled = false
            sealHolder.addSubview(model)
        }
        sealSolid = sealModel?.take(aspect: sealShape) ?? false
    }

    /// The dock is told whether the stone is away, and so whether to show its picture.
    private func saySealAway(_ away: Bool) {
        if let controller, controller.sealAway != away { controller.sealAway = away }
    }

    /// A picture of the seal is held to show its face, by the paste. The stone itself is shown
    /// only when it leaves there for the sheet, when it is pressed, and on its way back. This
    /// moves it on by `dt` and puts it where it now is.
    private func flyStone(dt: Double) {
        guard let model = sealModel else {
            saySealAway(false)
            return
        }
        guard player == nil, sealSolid, sealHome.width > 1, window != nil,
              let hand = sealHand, let art = SealArt.face(of: hand.seal) else {
            model.isHidden = true
            sealFly = 0
            sealLinger = 0
            saySealAway(false)
            return
        }
        let pressing = sealJob != nil
        // A frame that was long in coming (the first after the view wakes, or the one in which
        // the print was made) moves the stone no further than an ordinary one: it does not jump.
        let dt = min(dt, 1.0 / 60)
        if pressing {
            sealFly = min(1, sealFly + Float(dt / 0.28))
        } else if sealFly > 0 {
            sealFly = max(0, sealFly - Float(dt / 0.36))
        }
        // Its picture takes its place once it is back, and is a frame or two in coming: the
        // stone stays that long, so the place is never empty.
        var away = pressing || sealFly > 0
        #if DEBUG
        // To set the stone against its picture: SEAL_STONE_HOME keeps it shown where it is held.
        if ProcessInfo.processInfo.environment["SEAL_STONE_HOME"] != nil { away = true }
        #endif
        saySealAway(away)
        // The picture is taken from nearer than the stone is drawn from, so the two are not
        // quite alike: the one fades into the other, both ways.
        if away {
            sealLinger = Self.sealFade
            sealShown = min(Self.sealFade, sealShown + dt)
        } else if sealLinger > 0 {
            sealLinger = max(0, sealLinger - dt)
            sealShown = 0
        } else {
            model.isHidden = true
            sealShown = 0
            return
        }
        model.alpha = away ? CGFloat(sealShown / Self.sealFade) : CGFloat(sealLinger / Self.sealFade)
        let all = window?.bounds ?? .zero
        if sealHolder.frame != all { sealHolder.frame = all }
        if model.frame != all { model.frame = all }
        model.show(face: hand.faceImage)
        // The picture is square, in the middle of what it was given.
        let side = min(sealHome.width, sealHome.height)
        let home = model.convert(CGRect(x: sealHome.midX - side / 2, y: sealHome.midY - side / 2, width: side, height: side), from: nil)
        let corners = art.corners.map { CGPoint(x: home.minX + $0.x * side, y: home.minY + $0.y * side) }
        let p = sealPressed
        model.pose(corners: corners, at: convert(p.at, to: model), height: p.height,
                   tilt: pressing ? p.tilt : .zero, down: pressing ? p.down : 0, fly: sealFly)
        model.isHidden = false
        // Its shadow on the sheet only once it is nearly there.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sealStone.opacity = max(0, (sealFly - 0.7) / 0.3)
        CATransaction.commit()
        // Still on its way: the view must not go to sleep under it.
        if (away && (sealFly < 1 || !pressing)) || (!away && sealLinger > 0) {
            lastActivity = CACurrentMediaTime()
            // And at its full rate: left to itself the view slows a third of a second after
            // the last touch, which is while the stone is still coming home.
            lastInput = lastActivity
            if isPaused {
                lastFrame = 0
                isPaused = false
            }
        }
    }

    func setSealHome(_ frame: CGRect) {
        sealHome = frame
        flyStone(dt: 0)
    }

    /// The desk has faded in and is all there, or is on its way out again. The stone is in the
    /// window, where the desk's fading does not reach it: it comes with the desk and goes with it.
    func setDeskUp(_ up: Bool) {
        guard deskUp != up else { return }
        deskUp = up
        UIView.animate(withDuration: up ? 0.3 : 0.16, delay: 0, options: [.beginFromCurrentState]) {
            self.sealHolder.alpha = up ? 1 : 0
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            if let touch = drawingTouch {
                touchesCancelled([touch], with: nil)
            }
            DeskMotion.shared.writing = false
        }
        guard sealModel != nil else { return }
        if let window {
            window.addSubview(sealHolder)
            flyStone(dt: 0)
        } else {
            sealHolder.removeFromSuperview()
        }
    }

    /// The seal comes down where the hand does.
    private func beginSeal(_ touch: UITouch) {
        guard let renderer, let size = sealSize else { return }
        let p = touch.location(in: self)
        sealAt = sealCenter(sheetPoint(p), size: size, in: renderer)
        var job = SealJob(touch: touch, down: p, at: p, from: sealAt ?? .zero, began: touch.timestamp)
        job.press.begin(touch)
        sealJob = job
        sealHaptics.begin(at: p)
        #if DEBUG
        SealProbe.began()
        #endif
        placeSeal()
        wake(full: false)
    }

    /// The whole face stays on the sheet.
    private func sealCenter(_ q: SIMD2<Float>, size: SIMD2<Float>, in renderer: PaperRenderer) -> SIMD2<Float> {
        simd_clamp(q, size / 2, SIMD2(Float(renderer.width), Float(renderer.height)) - size / 2)
    }

    /// A pen hovering with the seal shows where it would print; nil when it has gone.
    private func hoverSeal(at point: CGPoint?) {
        guard sealJob == nil else { return }
        if let point, let renderer, renderer.width > 0, let size = sealSize {
            sealAt = sealCenter(sheetPoint(point), size: size, in: renderer)
            sealHovering = true
        } else {
            sealHovering = false
        }
        placeSeal()
    }

    /// Moves the press on by a frame.
    private func stepSeal(dt: Double) {
        guard var job = sealJob else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let p = job.press.step(dt: Float(dt), now: now)
        if !job.planted {
            job.trail.append((now, job.at))
            job.trail.removeAll { now - $0.at > Self.pressTook }
            let stood = job.stood ?? job.at
            if job.press.aim >= SealHaptics.sinkAt, job.moved.map({ now - $0 >= Self.carryPause }) ?? true {
                job.planted = true
                job.reach = job.press.reach
                sealHand?.pressedHome()
                // It goes down where the hand stood to press, not where pressing has rolled the finger to.
                if let from = job.trail.first?.point, let renderer, let size = sealSize {
                    sealAt = sealCenter(sheetPoint(from), size: size, in: renderer)
                }
            } else {
                if hypot(job.at.x - stood.x, job.at.y - stood.y) > Self.carryFar {
                    job.stood = job.at
                    job.moved = now
                    job.press.carry(now: now)
                } else {
                    job.stood = stood
                }
                // Held lightly, it is carried about the sheet.
                if let renderer, let size = sealSize {
                    sealAt = sealCenter(sheetPoint(job.at), size: size, in: renderer)
                }
                // Once it has stood long enough to be pressed, the hand is told so.
                sealHand?.steady(job.press.rested && (job.moved.map { now - $0 >= Self.carryPause } ?? true))
            }
            job.down = job.at
        } else if job.press.reach > job.reach {
            // Pressing harder rolls the finger further: that is not the hand rocking the seal.
            job.reach = job.press.reach
            job.down = job.at
        }
        let offset = job.planted ? SIMD2(Float(job.at.x - job.down.x), Float(job.at.y - job.down.y)) : .zero
        if job.planted { job.stamping.press(p, dt: Float(dt), offset: offset) }
        sealHaptics.press(job.planted ? max(p, job.press.aim) : 0, at: job.at)
        #if DEBUG
        SealProbe.show(job.press.readout, in: self)
        SealProbe.trace(now, at: job.at, press: job.press, planted: job.planted, carried: job.moved == now)
        #endif
        sealJob = job
        placeSeal(down: job.planted ? p : min(p, SealHaptics.sinkAt), tilt: SealStamping.tilt(offset))
    }

    /// The seal lifts off: its print goes on the sheet, as one step of the history.
    private func endSeal() {
        guard let job = sealJob else { return }
        sealJob = nil
        sealHand?.steady(false)
        #if DEBUG
        SealProbe.ended()
        #endif
        // A touch that was gone before any weight came down was not a press.
        guard job.stamping.sum > 0.01, let hand = sealHand, let renderer, let at = sealAt, let size = sealSize else {
            sealHaptics.end(printed: false, at: job.at)
            placeSeal()
            wake(full: false)
            return
        }
        let pigment = Seal.paste
        // A bare seal leaves nothing, and nothing is not a step to undo.
        guard let print = hand.lift(job.stamping), print.cover.contains(where: { $0 > 0 }), let png = print.png else {
            sealHaptics.end(printed: false, at: job.at)
            placeSeal()
            return
        }
        let op = InkRecording.Seal(x: at.x, y: at.y, width: size.x, height: size.y, rotation: 0, duration: job.stamping.time,
                                   pigment: [pigment.x, pigment.y, pigment.z], print: png)
        renderer.beginUndoStep(tag: recorder.sealed([op]))
        if let box = renderer.printSeal(cover: print.cover, width: print.width, height: print.height,
                                        center: at, size: size, pigment: pigment) {
            rubbedBoxes.append(box)
        }
        sealHaptics.end(printed: true, at: job.at)
        snow?.inkChanged()
        syncController()
        controller?.onStrokeEnd?()
        wake(full: false)
    }

    // MARK: Rubbing out

    /// Shows the rubber's outline at a view point, or hides it with nil.
    private func showCursor(at point: CGPoint?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let point, let rubber, let renderer, renderer.width > 0 else {
            cursor.isHidden = true
            return
        }
        let r = sheetRect
        let k = r.width / CGFloat(renderer.width)
        switch rubber {
        case .free(let diameter):
            let radius = CGFloat(diameter) / 2 * CGFloat(engine.pxPerCM) * k
            cursor.path = CGPath(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2), transform: nil)
            cursor.isHidden = false
        case .cell:
            guard let cell = renderer.guideCell(at: sheetPoint(point)) else {
                cursor.isHidden = true
                return
            }
            cursor.path = CGPath(rect: CGRect(x: r.minX + CGFloat(cell.x0) * k, y: r.minY + CGFloat(cell.y0) * k,
                                              width: CGFloat(cell.x1 - cell.x0) * k, height: CGFloat(cell.y1 - cell.y0) * k), transform: nil)
            cursor.isHidden = false
        }
    }

    private func rub(_ touch: UITouch) {
        guard let rubber, let renderer else { return }
        let p = sheetPoint(touch.preciseLocation(in: self))
        switch rubber {
        case .free(let diameter):
            let radius = Float(diameter) / 2 * engine.pxPerCM
            if let box = renderer.erase(from: rubbedAt ?? p, to: p, radius: radius) { rubbedBoxes.append(box) }
            recorder.erased(at: p, time: touch.timestamp)
            rubbedAt = p
        case .cell:
            guard let cell = renderer.guideCell(at: p) else { return }
            if let last = rubbedCell, last == cell { return }
            rubbedCell = cell
            if let box = renderer.erase(box: cell) { rubbedBoxes.append(box) }
            recorder.erased(cell: cell, time: touch.timestamp)
        }
    }

    private func syncController() {
        guard let controller else { return }
        let canUndo = renderer?.canUndo ?? false
        let canRedo = renderer?.canRedo ?? false
        let isZoomed = abs(zoom - 1) > 0.01 || pan != .zero
        let canReplay = player == nil && recorder.isReplayable
        let activeTouch = drawingTouch != nil
        if controller.canUndo != canUndo { controller.canUndo = canUndo }
        if controller.canRedo != canRedo { controller.canRedo = canRedo }
        if controller.isZoomed != isZoomed { controller.isZoomed = isZoomed }
        if controller.canReplay != canReplay { controller.canReplay = canReplay }
        if controller.hasDrawingTouch != activeTouch { controller.hasDrawingTouch = activeTouch }
    }

    // MARK: Playback

    func play(_ recording: InkRecording) {
        guard let renderer, renderer.width > 0 else { return }
        if let touch = drawingTouch { touchesCancelled([touch], with: nil) }
        holdTouch = nil
        sealJob = nil
        if let demo {
            demo.restore(engine: engine)
            self.demo = nil
        }
        engine.cancel()
        renderer.clear()
        player = InkPlayer(recording: recording)
        playbackPaused = false
        #if DEBUG
        if let probe {
            playbackSpeed = probe.speed
            print("REPLAYPROBE play ops=\(recording.ops.count) duration=\(player?.duration ?? 0)")
        }
        #endif
        controller?.playLength = player?.duration ?? 0
        syncPlayhead()
        wake()
    }

    func restart() {
        guard let recording = player?.recording else { return }
        engine.cancel()
        play(recording)
    }

    func setPaused(_ paused: Bool) {
        playbackPaused = paused
        syncPlayhead()
        if !paused { wake() }
    }

    private func syncPlayhead() {
        guard let player else { return }
        let playing = !playbackPaused && player.clock < player.duration
        if controller?.isPlaying != playing { controller?.isPlaying = playing }
        controller?.playhead = player.clock
    }

    /// Writes the reference strokes on a fresh sheet.
    func runDemo() {
        guard let renderer, renderer.width > 0 else { return }
        if let touch = drawingTouch { touchesCancelled([touch], with: nil) }
        demo?.restore(engine: engine)
        demo = nil
        engine.cancel()
        renderer.clear()
        demo = DemoPlayer(strokes: ProcessInfo.processInfo.arguments.contains("-demoDry") ? DemoStroke.drySuite : DemoStroke.suite, renderer: renderer, sheetSize: SIMD2(Float(renderer.width), Float(renderer.height)))
        wake()
    }

    // MARK: View transform

    /// Sheet rectangle in view points.
    var sheetRect: CGRect {
        guard let renderer, renderer.width > 0 else { return .zero }
        let pad: CGFloat = 16
        let pw = CGFloat(renderer.width), ph = CGFloat(renderer.height)
        let rest = restRect
        let fit = max(0.0001, min((rest.width - 2 * pad) / pw, (rest.height - 2 * pad) / ph))
        let size = CGSize(width: pw * fit * zoom, height: ph * fit * zoom)
        return CGRect(x: rest.midX - size.width / 2 + pan.x, y: rest.midY - size.height / 2 + pan.y,
                      width: size.width, height: size.height)
    }

    /// The uncovered part of the view, where the sheet lies at rest.
    var restRect: CGRect {
        let i = restInsets
        return CGRect(x: i.leading, y: i.top,
                      width: max(1, bounds.width - i.leading - i.trailing),
                      height: max(1, bounds.height - i.top - i.bottom))
    }

    private func sheetPoint(_ p: CGPoint) -> SIMD2<Float> {
        guard let renderer else { return .zero }
        let r = sheetRect
        return SIMD2(Float((p.x - r.minX) / r.width) * Float(renderer.width),
                     Float((p.y - r.minY) / r.height) * Float(renderer.height))
    }

    private func clampPan() {
        let r = sheetRect
        let keep: CGFloat = 80
        let dx = max(keep - r.maxX, min(0, bounds.width - keep - r.minX))
        let dy = max(keep - r.maxY, min(0, bounds.height - keep - r.minY))
        pan.x += dx
        pan.y += dy
        if zoom <= 1.001 { pan = .zero }
    }

    /// Returns how long the sheet takes to get back to rest, 0 when it is there at once.
    @discardableResult
    func resetZoom(animated: Bool) -> CFTimeInterval {
        let zoomed = abs(zoom - 1) > 0.01 || pan != .zero
        guard animated, zoomed, window != nil, !UIAccessibility.isReduceMotionEnabled else {
            zoomBack = nil
            zoom = 1
            pan = .zero
            syncController()
            wake()
            return 0
        }
        zoomBack = (zoom, pan, CACurrentMediaTime())
        wake()
        return Self.zoomBackDuration
    }

    /// Moves the sheet a frame further back to rest.
    private func stepZoomBack(now: CFTimeInterval) {
        guard let back = zoomBack else { return }
        let t = min(1, max(0, (now - back.start) / Self.zoomBackDuration))
        let e = CGFloat(1 - pow(1 - t, 3))
        zoom = back.zoom + (1 - back.zoom) * e
        pan = CGPoint(x: back.pan.x * (1 - e), y: back.pan.y * (1 - e))
        needsFull = true
        lastActivity = now
        lastInput = now
        if t >= 1 {
            zoomBack = nil
            zoom = 1
            pan = .zero
            syncController()
        }
    }

    @objc private func handleUndoTap() {
        guard player == nil, drawingTouch == nil, sealJob == nil, !isPlacing, renderer?.canUndo == true else { return }
        undo()
        controller?.onStrokeEnd?()
    }

    @objc private func handleRedoTap() {
        guard player == nil, drawingTouch == nil, sealJob == nil, !isPlacing, renderer?.canRedo == true else { return }
        redo()
        controller?.onStrokeEnd?()
    }

    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        let point = g.location(in: self)
        if isPlacing {
            // The copybook grows and shrinks about the fingers; the sheet stays put.
            switch g.state {
            case .changed:
                let k = g.scale
                g.scale = 1
                place { center, width, _ in
                    center = CGPoint(x: point.x + (center.x - point.x) * k, y: point.y + (center.y - point.y) * k)
                    width *= k
                }
            case .ended, .cancelled:
                commitCopybook()
            default:
                break
            }
            return
        }
        switch g.state {
        case .began:
            // The fingers take the sheet from wherever it was easing back to.
            zoomBack = nil
            lastPinchPoint = point
        case .changed:
            let before = sheetRect
            let anchor = CGPoint(x: (point.x - before.minX) / before.width, y: (point.y - before.minY) / before.height)
            zoom = min(6, max(1, zoom * g.scale))
            g.scale = 1
            let after = sheetRect
            // Keep the sheet point under the fingers where it was.
            pan.x += point.x - (after.minX + anchor.x * after.width)
            pan.y += point.y - (after.minY + anchor.y * after.height)
            lastPinchPoint = point
            clampPan()
            wake()
        default:
            clampPan()
            syncController()
            wake()
        }
    }

    @objc private func handleSlide(_ g: UIPanGestureRecognizer) {
        if isPlacing {
            switch g.state {
            case .changed:
                let d = g.translation(in: self)
                g.setTranslation(.zero, in: self)
                place { center, _, _ in
                    center.x += d.x
                    center.y += d.y
                }
            case .ended, .cancelled:
                commitCopybook()
            default:
                break
            }
            return
        }
        switch g.state {
        case .began:
            zoomBack = nil
        case .changed:
            let d = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            pan.x += d.x
            pan.y += d.y
            clampPan()
            wake()
        case .ended, .cancelled:
            clampPan()
            syncController()
            wake()
        default:
            break
        }
    }

    // MARK: Hover

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        guard let renderer, renderer.width > 0, !isPlacing else { return }
        if sealHand != nil {
            let hovering = g.state == .began || g.state == .changed
            hoverSeal(at: hovering ? g.location(in: self) : nil)
            return
        }
        if rubber != nil {
            // The rubber shows its outline instead of the tip's shadow.
            let hovering = g.state == .began || g.state == .changed
            showCursor(at: hovering && drawingTouch == nil ? g.location(in: self) : nil)
            return
        }
        switch g.state {
        case .began, .changed:
            let p = sheetPoint(g.location(in: self))
            // A pencil's height above the glass is reported from iOS 16.1 on.
            var height: Float = 0
            if #available(iOS 16.1, *) { height = Float(g.zOffset) }
            renderer.hover = SIMD4(p.x / Float(renderer.width), p.y / Float(renderer.height), height, drawingTouch == nil ? 1 : 0)
        default:
            renderer.hover = .zero
        }
        wake(full: false)
    }

    // MARK: Touches

    private func sample(_ touch: UITouch) -> BrushSample {
        let isPencil = touch.type == .pencil
        let p = sheetPoint(touch.preciseLocation(in: self))
        let az = touch.azimuthUnitVector(in: self)
        let force = touch.maximumPossibleForce > 0 ? Float(touch.force / touch.maximumPossibleForce) : 0
        return BrushSample(position: p, force: force, altitude: Float(touch.altitudeAngle),
                           azimuth: isPencil ? SIMD2(Float(az.dx), Float(az.dy)) : .zero,
                           time: touch.timestamp, isPencil: isPencil)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Another finger joined a finger stroke: that is a pinch starting, not a dry brush.
        if let drawingTouch, drawingTouch.type != .pencil { dropPendingDry() }
        guard player == nil, drawingTouch == nil, let renderer, renderer.width > 0 else { return }
        if sealHand != nil {
            // A second finger means a pinch or a slide: the seal is let go of, and nothing printed.
            if (event?.allTouches?.count ?? 1) > 1 {
                sealJob = nil
                placeSeal()
            } else if sealJob == nil, !isPlacing, let touch = touches.first {
                beginSeal(touch)
            }
            return
        }
        if isPlacing {
            // Alone on the sheet, a finger or the pen takes hold of the copybook; two fingers
            // are left to the pinch, the turn and the slide.
            guard holdTouch == nil, (event?.allTouches?.count ?? 1) == 1, let touch = touches.first else { return }
            holdTouch = touch
            holdAt = touch.location(in: self)
            grip = gripFor(holdAt, finger: touch.type != .pencil)
            rawTurn = renderer.copybook?.rotation ?? 0
            return
        }
        guard let touch = touches.first(where: { $0.type == .pencil }) ?? (pencilSeen ? nil : touches.first) else { return }
        if touch.type == .pencil { pencilSeen = true }
        // Fingers only write when they are alone on the sheet; two fingers zoom.
        if touch.type != .pencil, (event?.allTouches?.count ?? 1) > 1 { return }
        drawingTouch = touch
        renderer.hover.w = 0
        if let rubber {
            let radius: Float = if case .free(let diameter) = rubber { Float(diameter) / 2 * engine.pxPerCM } else { 0 }
            renderer.beginUndoStep(tag: recorder.beginErase(radius: radius, time: touch.timestamp))
            rubbedAt = nil
            rubbedCell = nil
            rub(touch)
            showCursor(at: touch.location(in: self))
            wake(full: false)
            return
        }
        // A dry brush leaves no mark, so there is nothing to undo.
        strokeHasSnapshot = engine.brush.load > 0.003
        if !strokeHasSnapshot { reportDry(for: touch) }
        let first = sample(touch)
        let seed = Float.random(in: 0...1)
        if strokeHasSnapshot {
            renderer.beginUndoStep(tag: recorder.beginStroke(brush: engine.brush, paper: engine.paper,
                                                             evaporation: renderer.evaporation, seed: seed, first: first))
        }
        renderer.beginStroke()
        engine.begin(first, seed: seed)
        lastStrokeSample = first
        wake(full: false)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = holdTouch, touches.contains(touch) {
            let p = touch.location(in: self)
            // Joined by a second finger: the gestures have it from here.
            if (event?.allTouches?.count ?? 1) > 1 { holdAt = p } else { drag(to: p) }
            return
        }
        if var job = sealJob, touches.contains(job.touch) {
            job.at = job.touch.location(in: self)
            job.press.feed(job.touch)
            sealJob = job
            wake(full: false)
            return
        }
        guard let touch = drawingTouch, touches.contains(touch) else { return }
        let began = CACurrentMediaTime()
        defer { Perf.time("touch", since: began) }
        if rubber != nil {
            for t in event?.coalescedTouches(for: touch) ?? [touch] { rub(t) }
            showCursor(at: touch.location(in: self))
            wake(full: false)
            return
        }
        for t in event?.coalescedTouches(for: touch) ?? [touch] {
            let s = sample(t)
            engine.move(s)
            if strokeHasSnapshot { recorder.add(s) }
            lastStrokeSample = s
        }
        // Ran dry partway through and still writing.
        if engine.brush.load <= 0.003 {
            // A second finger on the glass means a pinch is on its way, not writing.
            if touch.type != .pencil, (event?.allTouches?.count ?? 1) > 1 { dropPendingDry() } else { reportDry(for: touch) }
        }
        wake(full: false)
    }

    /// When the dry brush was last reported, so a dry stroke does not report every touch.
    private var dryReportedAt: TimeInterval = -.infinity

    private func reportDry() {
        let now = CACurrentMediaTime()
        guard now - dryReportedAt > 0.5 else { return }
        dryReportedAt = now
        controller?.onDry?()
    }

    /// A dry finger stroke waiting to be reported.
    private var pendingDry: DispatchWorkItem?

    /// The pen is reported at once. A finger may only be the first of a pinch, so it is reported
    /// once it has gone on alone for a moment, or lifted without a second finger joining it.
    private func reportDry(for touch: UITouch) {
        if touch.type == .pencil { reportDry(); return }
        guard pendingDry == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingDry = nil
            if self.drawingTouch === touch { self.reportDry() }
        }
        pendingDry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func dropPendingDry() {
        pendingDry?.cancel()
        pendingDry = nil
    }

    /// The finger lifted on its own: it was writing after all.
    private func flushPendingDry() {
        guard pendingDry != nil else { return }
        dropPendingDry()
        reportDry()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = holdTouch, touches.contains(touch) {
            holdTouch = nil
            commitCopybook()
        }
        if let job = sealJob, touches.contains(job.touch) {
            endSeal()
            return
        }
        guard let touch = drawingTouch, touches.contains(touch) else { return }
        if rubber != nil {
            rub(touch)
            recorder.finish()
            drawingTouch = nil
            // A finger takes the outline away with it; a hovering pen brings it back.
            showCursor(at: nil)
            syncController()
            if renderer?.canUndo == true { controller?.onStrokeEnd?() }
            wake(full: false)
            return
        }
        flushPendingDry()
        let last = sample(touch)
        let isDuplicate = if let prev = lastStrokeSample {
            abs(last.time - prev.time) <= 1e-5
                && simd_length_squared(last.position - prev.position) <= 1e-6
                && abs(last.force - prev.force) <= 1e-4
        } else {
            false
        }
        if !isDuplicate {
            engine.move(last)
            if strokeHasSnapshot { recorder.add(last) }
        }
        engine.end()
        if strokeHasSnapshot { recorder.finish() }
        lastStrokeSample = nil
        drawingTouch = nil
        syncController()
        if strokeHasSnapshot { controller?.onStrokeEnd?() }
        wake(full: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = holdTouch, touches.contains(touch) {
            holdTouch = nil
            commitCopybook()
        }
        if let job = sealJob, touches.contains(job.touch) {
            sealJob = nil
            placeSeal()
            return
        }
        guard let touch = drawingTouch, touches.contains(touch) else { return }
        if rubber != nil {
            drawingTouch = nil
            showCursor(at: nil)
            recorder.abandon()
            renderer?.abandonStep(now: CACurrentMediaTime())
            snow?.inkChanged()
            syncController()
            wake()
            return
        }
        // A second finger arrived (pinch) or the palm was rejected: take the stroke back.
        dropPendingDry()
        engine.cancel()
        recorder.abandon()
        lastStrokeSample = nil
        drawingTouch = nil
        if strokeHasSnapshot { renderer?.abandonStep(now: CACurrentMediaTime()) }
        snow?.inkChanged()
        syncController()
        wake()
    }

    private func coalesceScissors(from boxes: [PaperRenderer.Box], rect: SIMD4<Float>,
                                  simW: Int, simH: Int, dw: Int, dh: Int) -> [MTLScissorRect] {
        guard !boxes.isEmpty, dw > 0, dh > 0, simW > 0, simH > 0 else { return [] }
        let sx = rect.z / Float(simW), sy = rect.w / Float(simH)
        var rawRects: [(x0: Int, y0: Int, x1: Int, y1: Int)] = []
        rawRects.reserveCapacity(boxes.count)
        for b in boxes {
            let x0 = max(0, Int((rect.x + Float(b.x0) * sx).rounded(.down)) - 2)
            let y0 = max(0, Int((rect.y + Float(b.y0) * sy).rounded(.down)) - 2)
            let x1 = min(dw, Int((rect.x + Float(b.x1) * sx).rounded(.up)) + 2)
            let y1 = min(dh, Int((rect.y + Float(b.y1) * sy).rounded(.up)) + 2)
            if x1 > x0, y1 > y0 { rawRects.append((x0, y0, x1, y1)) }
        }
        guard !rawRects.isEmpty else { return [] }
        if rawRects.count == 1 {
            let r = rawRects[0]
            return [MTLScissorRect(x: r.x0, y: r.y0, width: r.x1 - r.x0, height: r.y1 - r.y0)]
        }

        let cell = 32
        let cols = (dw + cell - 1) / cell
        let rows = (dh + cell - 1) / cell
        let total = cols * rows
        if scissorGrid.count < total {
            scissorGrid = [UInt8](repeating: 0, count: total)
        }
        var minTX = cols, maxTX = -1, minTY = rows, maxTY = -1
        for r in rawRects {
            let tx0 = r.x0 / cell, ty0 = r.y0 / cell
            let tx1 = (r.x1 - 1) / cell, ty1 = (r.y1 - 1) / cell
            if tx0 < minTX { minTX = tx0 }
            if tx1 > maxTX { maxTX = tx1 }
            if ty0 < minTY { minTY = ty0 }
            if ty1 > maxTY { maxTY = ty1 }
            for ty in ty0...ty1 {
                let rowBase = ty * cols
                for tx in tx0...tx1 {
                    scissorGrid[rowBase + tx] = 1
                }
            }
        }
        guard maxTX >= minTX, maxTY >= minTY else { return [] }

        var out: [MTLScissorRect] = []
        for ty in minTY...maxTY {
            var tx = minTX
            while tx <= maxTX {
                guard scissorGrid[ty * cols + tx] != 0 else {
                    tx += 1
                    continue
                }
                var xEnd = tx + 1
                while xEnd <= maxTX, scissorGrid[ty * cols + xEnd] != 0 {
                    xEnd += 1
                }
                var yEnd = ty + 1
                while yEnd <= maxTY {
                    let nextBase = yEnd * cols
                    var matches = true
                    for c in tx..<xEnd where scissorGrid[nextBase + c] == 0 {
                        matches = false
                        break
                    }
                    if !matches { break }
                    yEnd += 1
                }
                for r in ty..<yEnd {
                    let rowBase = r * cols
                    for c in tx..<xEnd {
                        scissorGrid[rowBase + c] = 0
                    }
                }
                let px0 = tx * cell, py0 = ty * cell
                let px1 = min(dw, xEnd * cell), py1 = min(dh, yEnd * cell)
                out.append(MTLScissorRect(x: px0, y: py0, width: px1 - px0, height: py1 - py0))
                tx = xEnd
            }
        }
        return out
    }

    /// `full` when anything but the brush changed the picture: the whole view is drawn again,
    /// not just where the ink is moving.
    private func wake(full: Bool = true) {
        if full { needsFull = true }
        // Whatever woke the view wants an answer at once, not at the drying rate.
        if preferredFramesPerSecond != 120 { preferredFramesPerSecond = 120 }
        lastActivity = CACurrentMediaTime()
        lastInput = lastActivity
        if isPaused {
            lastFrame = 0
            isPaused = false
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        wake()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        wake()
    }

    func draw(in view: MTKView) {
        guard let renderer, renderer.width > 0, let cb = renderer.queue.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        var dt = lastFrame > 0 ? min(0.1, now - lastFrame) : 1.0 / 60.0
        #if DEBUG
        if let probe, player != nil { dt = probe.frameDT(real: dt) }
        #endif
        defer { Perf.time("draw", since: now) }
        lastFrame = now
        stepZoomBack(now: now)
        // The copybook's frame follows it, and the sheet as it is zoomed and slid about.
        if placing { showCopybookFrame() }
        if sealJob != nil {
            stepSeal(dt: dt)
            lastActivity = now
            lastInput = now
        } else if sealHand != nil {
            placeSeal()
        }
        flyStone(dt: dt)

        let uptime = ProcessInfo.processInfo.systemUptime
        if let demo {
            demo.advance(engine: engine, now: uptime)
            lastActivity = now
            if demo.isFinished { self.demo = nil }
        }
        if let player {
            if !playbackPaused, !player.isFinished || player.clock < player.duration {
                // The player ticks the engine itself, on its own clock.
                let result = player.advance(dt: dt * playbackSpeed, engine: engine, renderer: renderer, into: cb, now: now)
                rubbedBoxes += result.rubbed
                if result.cleared { needsFull = true }
                lastActivity = now
                lastInput = now
            }
            if now - lastPlayheadSync > 0.1 || playbackPaused || player.clock >= player.duration {
                lastPlayheadSync = now
                syncPlayhead()
            }
        } else if engine.isActive {
            engine.tick(dt: Float(dt), now: uptime)
        }
        let stampBounds = engine.withPendingStamps { pending -> (min: SIMD2<Float>, max: SIMD2<Float>)? in
            guard !pending.contact.isEmpty || !pending.seep.isEmpty else { return nil }
            let bounds = (min: pending.min, max: pending.max)
            renderer.encodeStamps(contact: pending.contact, seep: pending.seep, bounds: bounds, into: cb, now: now)
            return bounds
        }
        var simRetired: [PaperRenderer.Box] = []
        if !Perf.noSim, !(player != nil && playbackPaused) {
            renderer.encodeSimulation(into: cb, dt: dt, now: now)
            simRetired = renderer.retiredRects
        }
        if let fallen = self.snow, !fallen.isLive { self.snow = nil }
        let snow = player == nil ? self.snow : nil

        let scale = drawableSize.width / max(bounds.width, 1)
        let r = sheetRect
        let rect = SIMD4(Float(r.minX * scale), Float(r.minY * scale), Float(r.width * scale), Float(r.height * scale))
        let dw = Int(drawableSize.width), dh = Int(drawableSize.height)
        if cache == nil || cache?.width != dw || cache?.height != dh {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: colorPixelFormat, width: max(1, dw), height: max(1, dh), mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            cache = device?.makeTexture(descriptor: d)
            needsFull = true
        }
        guard let cache else {
            cb.commit()
            return
        }

        // Shading the whole view is by far the dearest thing here, so between full redraws
        // only the places that changed are shaded: under the brush, where ink is still wet,
        // and under the shadow of the hovering tip.
        frameCount += 1
        var boxes: [PaperRenderer.Box] = []
        if !needsFull {
            if let b = stampBounds {
                boxes.append((Int(b.min.x) - 24, Int(b.min.y) - 24, Int(b.max.x) + 24, Int(b.max.y) + 24))
            }
            boxes += simRetired
            boxes += rubbedBoxes
            // Drying is slow to the eye: 15 to 20 times a second is plenty.
            if frameCount % (preferredFramesPerSecond > 60 ? 6 : 2) == 0, !Perf.noDamp { boxes += renderer.wetRects }
            if renderer.hover != drawnHover {
                for h in [drawnHover, renderer.hover] where h.w > 0 {
                    let cx = Int(h.x * Float(renderer.width)), cy = Int(h.y * Float(renderer.height))
                    let reach = Int(0.15 * Float(renderer.height)) + 4
                    boxes.append((cx - reach, cy - reach, cx + reach, cy + reach))
                }
            }
        }
        drawnHover = renderer.hover
        if let snow {
            // Where the ink changed, the snow looks again at what it lies on. Wet ink creeps,
            // slowly: a few looks a second do.
            if let b = stampBounds { snow.inkChanged((Int(b.min.x) - 24, Int(b.min.y) - 24, Int(b.max.x) + 24, Int(b.max.y) + 24)) }
            for box in rubbedBoxes + simRetired { snow.inkChanged(box) }
            if frameCount % 20 == 0 { for box in renderer.wetRects { snow.inkChanged(box) } }
            let r = sheetRect
            let kx = CGFloat(renderer.width) / max(r.width, 1), ky = CGFloat(renderer.height) / max(r.height, 1)
            snow.advance(dt: dt, now: now,
                         visible: (SIMD2(Float(-r.minX * kx), Float(-r.minY * ky)),
                                   SIMD2(Float((bounds.width - r.minX) * kx), Float((bounds.height - r.minY) * ky))),
                         renderer: renderer, into: cb)
        }
        rubbedBoxes.removeAll(keepingCapacity: true)
        let scissors = coalesceScissors(from: boxes, rect: rect, simW: renderer.width, simH: renderer.height, dw: dw, dh: dh)
        // Nothing on screen changed: the simulation still moves on, but there is no picture to
        // draw or present, and what is on screen stays.
        let repainted = needsFull || !scissors.isEmpty
        // The snow is drawn over the kept picture each frame, which itself stays as it was.
        let changed = repainted || snow != nil
        if repainted {
            let cp = MTLRenderPassDescriptor()
            cp.colorAttachments[0].texture = cache
            cp.colorAttachments[0].loadAction = needsFull ? .dontCare : .load
            cp.colorAttachments[0].storeAction = .store
            renderer.encodeComposite(into: cb, pass: cp, rect: rect, shadow: true, scissors: needsFull ? nil : scissors)
            #if DEBUG
            if let probe, player != nil { probe.capture(cb: cb, renderer: renderer, cache: cache, rect: rect) }
            #endif
        }
        needsFull = false
        let asked = CACurrentMediaTime()
        let drawable = changed ? currentDrawable : nil
        Perf.time("wait", since: asked)
        if changed, let drawable {
            if let blit = cb.makeBlitCommandEncoder() {
                blit.copy(from: cache, to: drawable.texture)
                blit.endEncoding()
            }
            snow?.encode(into: cb, target: drawable.texture, rect: rect)
            cb.present(drawable)
        } else if repainted {
            // No drawable this time: draw it all again on the next frame.
            needsFull = true
        }
        Perf.track("paper", cb)
        #if DEBUG
        if let probe, let player { probe.schedule(cb: cb, clock: player.clock, op: player.opIndex) }
        #endif
        cb.commit()
        #if DEBUG
        if let probe, let player, player.isFinished, player.clock >= player.duration, probe.loopFinished() { restart() }
        #endif

        // Stop the display link once the ink has dried and nothing is moving.
        if engine.isActive || renderer.isWet { lastActivity = now }
        // Full rate only while the brush is down; drying ink does not need it.
        // Full rate while something is being moved by hand; drying alone gets by on 30.
        var rate = engine.isActive || renderer.hover.w > 0 || now - lastInput < 0.3 ? 120 : 30
        if snow != nil {
            // Falling snow keeps the view drawing, at a rate that shows it falling smoothly.
            lastActivity = now
            rate = max(rate, 60)
        }
        if preferredFramesPerSecond != rate { preferredFramesPerSecond = rate }
        if now - lastActivity > 0.4, !Perf.awake { isPaused = true }
    }
}

extension PaperCanvasView: UIGestureRecognizerDelegate {
    /// Pinching and sliding happen in the same two-finger movement.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// A strict tap with several fingers: they land together, stay put, and lift together almost at
/// once. Anything held, moved, staggered or joined by another finger is not a tap.
final class FingerTapRecognizer: UIGestureRecognizer {
    let fingers: Int
    /// The fingers must all land within this of the first one, and all lift within this of each other.
    var spread: TimeInterval = 0.08
    /// From the first finger down to the last one up.
    var maxDuration: TimeInterval = 0.22
    /// How far a finger may drift, in points.
    var slop: CGFloat = 10

    private var starts: [ObjectIdentifier: CGPoint] = [:]
    private var lifted = 0
    private var firstDown: TimeInterval = 0
    private var firstUp: TimeInterval = 0

    init(fingers: Int, target: Any?, action: Selector?) {
        self.fingers = fingers
        super.init(target: target, action: action)
        cancelsTouchesInView = true
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible else { return }
        for touch in touches {
            if starts.isEmpty { firstDown = touch.timestamp }
            // A finger landing late, after one already lifted, or one too many.
            if lifted > 0 || starts.count >= fingers || touch.timestamp - firstDown > spread {
                state = .failed
                return
            }
            starts[ObjectIdentifier(touch)] = touch.location(in: view)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible else { return }
        for touch in touches {
            guard let start = starts[ObjectIdentifier(touch)] else { continue }
            let p = touch.location(in: view)
            if hypot(p.x - start.x, p.y - start.y) > slop || touch.timestamp - firstDown > maxDuration {
                state = .failed
                return
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible else { return }
        for touch in touches {
            guard let start = starts[ObjectIdentifier(touch)] else { continue }
            let p = touch.location(in: view)
            let t = touch.timestamp
            if lifted == 0 { firstUp = t }
            lifted += 1
            // Lifting before every finger is down, holding on, drifting, or lifting one by one.
            if starts.count < fingers || t - firstDown > maxDuration || t - firstUp > spread
                || hypot(p.x - start.x, p.y - start.y) > slop {
                state = .failed
                return
            }
        }
        if lifted == fingers { state = .recognized }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func reset() {
        super.reset()
        starts = [:]
        lifted = 0
        firstDown = 0
        firstUp = 0
    }
}
