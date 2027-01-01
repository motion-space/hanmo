import MetalKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass
import simd

/// Where the sheet has gone from rest: `zoom` times as large about `center`, in the canvas, and
/// moved by `pan`.
@MainActor
final class SheetView: ObservableObject {
    @Published fileprivate(set) var zoom: CGFloat = 1
    @Published fileprivate(set) var pan: CGPoint = .zero

    fileprivate func set(zoom: CGFloat, pan: CGPoint) {
        if self.zoom != zoom { self.zoom = zoom }
        if self.pan != pan { self.pan = pan }
    }
}

/// Bridge between SwiftUI and the canvas view.
@MainActor
final class CanvasController: ObservableObject {
    fileprivate(set) weak var view: PaperCanvasView?
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var isZoomed = false
    /// How far the sheet is zoomed and moved from where it lies at rest, for what lies under it
    /// to go with it. Kept apart from the rest: it changes with every frame of a pinch.
    let sheetView = SheetView()
    /// The writing on the sheet can be played back from a blank sheet.
    @Published var canReplay = false
    var onStrokeEnd: (() -> Void)?
    /// 印章: the stone has left where it is held to show its face, for the sheet, and is not
    /// yet back. Its picture is there the rest of the time.
    @Published fileprivate(set) var sealAway = false
    /// The pen is writing with a brush that has no ink left on it.
    var onDry: (() -> Void)?
    var hasDrawingTouch: Bool { view?.hasDrawingTouch == true }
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
    /// 特效 of the work: snow settles on the strokes, or moss grows on them; nil stops it. It is
    /// never part of the ink. `settled` is how far it had come when the sheet was put away.
    func setEffect(_ effect: SheetEffect?, settled: SheetEffect.Fill = .init()) { view?.setEffect(effect, settled: settled) }
    /// How deep the snow lies and how far the moss has grown.
    var effectFill: SheetEffect.Fill { view?.effect?.fill ?? .init() }
    /// The sheet as the gallery shows it: with the snow or the moss on it.
    func thumbnail() -> UIImage? { picture(guides: true, effects: true, maxSide: 900) }
    /// `recording` is how the ink being loaded was written, if it was recorded.
    func layOut(widthCM: Double, heightCM: Double, ink: Data?, fine: Data? = nil, recording: InkRecording? = nil,
                settled: SheetEffect.Fill = .init()) {
        view?.layOut(widthCM: widthCM, heightCM: heightCM, ink: ink, fine: fine, recording: recording, settled: settled)
    }
    func adopt(renderer: PaperRenderer, pxPerCM: Float, recording: InkRecording?, blank: Bool,
               effect: SheetEffect?, settled: SheetEffect.Fill) {
        view?.adopt(renderer: renderer, pxPerCM: pxPerCM, recording: recording, blank: blank,
                    effect: effect, settled: settled)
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

    /// The sheet as a picture, by default at the full resolution it was written in.
    /// `paper: false` gives the ink alone on a transparent ground.
    /// `effects` lays whatever lies on the strokes (snow, moss) over it, as it lies now.
    /// `cast` has the ink's shadow in it: as `effects`, unless it is said.
    /// `lying` gives the sheet as it is seen on the desk, its edge torn and clear past that.
    func picture(guides: Bool, paper: Bool = true, copybook: Bool = true, effects: Bool = false, cast: Bool? = nil, lying: Bool = false, maxSide: Int = 6000) -> UIImage? {
        guard let view, let renderer = view.renderer,
              let image = renderer.image(maxSide: maxSide, guides: guides, bare: !paper, copybook: copybook, cast: cast ?? effects, lying: lying) else { return nil }
        guard effects, let base = image.cgImage,
              let layer = view.effect,
              let laid = layer.still(width: base.width, height: base.height, queue: renderer.queue) else { return image }
        // The sheet without its paper is straight alpha and what lies on it premultiplied: they are
        // put together here rather than blended on the GPU.
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo.byteOrder32Little.rawValue | (paper && !lying ? CGImageAlphaInfo.noneSkipFirst : CGImageAlphaInfo.premultipliedFirst).rawValue
        guard let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: base.width * 4,
                                  space: space, bitmapInfo: info) else { return image }
        let all = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        ctx.interpolationQuality = .none
        ctx.draw(base, in: all)
        ctx.draw(laid, in: all)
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
        view.lightPaused = context.environment.vesselPaused
        return view
    }

    func updateUIView(_ view: PaperCanvasView, context: Context) {
        view.restInsets = insets
        view.lightPaused = context.environment.vesselPaused
    }
}

/// Reuses the single 3D seal scene (`SCNView`) between desk sessions so opening a work does not
/// spin up a fresh full-window 4× MSAA SceneKit renderer every time.
@MainActor
private enum SharedSealStone {
    private static var cached: SealStoneView?
    private static var watchingMemory = false

    static func acquire() -> SealStoneView {
        if !watchingMemory {
            watchingMemory = true
            NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { cached = nil }
            }
        }
        let model = cached ?? SealStoneView()
        cached = nil
        model.isHidden = true
        return model
    }

    static func release(_ model: SealStoneView) {
        model.removeFromSuperview()
        model.isHidden = true
        if cached == nil { cached = model }
    }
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
    private var zoom: CGFloat = 1
    private var pan: CGPoint = .zero
    /// The sheet easing back to rest: where it set out from, and when.
    private var zoomBack: (zoom: CGFloat, pan: CGPoint, start: CFTimeInterval)?
    private static let zoomBackDuration: CFTimeInterval = 0.35
    private var drawingTouch: UITouch? {
        // Writing jolts the device too; the vessels stay asleep through it.
        didSet { DeskMotion.shared.writing = drawingTouch != nil }
    }
    fileprivate var hasDrawingTouch: Bool { drawingTouch != nil }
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
    private var needsFull = true
    /// How the sheet is turned under the lights its gold mirrors, as it was last drawn, and
    /// whether that has changed since. Held still while a hand is on the sheet.
    private var turn = SIMD4<Float>(0, 0, 0, 1)
    private var turnMoved = false
    private var turnedAt: CFTimeInterval = 0
    /// Under another page: the device's motion is not followed.
    var lightPaused = false {
        didSet { if lightPaused != oldValue { followLight() } }
    }
    private var drawnHover = SIMD4<Float>(repeating: 0)
    private var frameCount = 0
    private var rubber: Rubber?
    /// Where the rubber last was, in sheet pixels, and the last cell it emptied.
    private var rubbedAt: SIMD2<Float>?
    private var rubbedCell: PaperRenderer.Box?
    /// Areas rubbed out since the last frame.
    private var rubbedBoxes: [PaperRenderer.Box] = []
    /// 特效 on the strokes, while it is on and until it has gone after.
    private(set) var effect: SheetEffects?
    /// It was there, and it moved, when the view was last drawn.
    private var hadEffect = false, effectMoved = false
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
    private var sealJob: SealJob? {
        didSet { DeskMotion.shared.sealing = sealJob != nil }
    }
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
    /// How much longer the stone stays where it is held once it is back, in seconds.
    private var sealLinger = 0.0
    /// How many frames the stone has been drawn over the one that is held, before it sets out.
    private var sealWarm = 0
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
        // Stay asleep while the desk mounts and the sheet is being prepared in the background.
        isPaused = true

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

    func layOut(widthCM: Double, heightCM: Double, ink: Data?, fine: Data? = nil, recording: InkRecording? = nil,
                settled: SheetEffect.Fill = .init()) {
        guard let renderer else { return }
        let size = simulationSize(widthCM: widthCM, heightCM: heightCM)
        // An iPad shows 132 points to the inch: at life size a centimetre is this many pixels.
        let screenPxPerCM = 132.0 * Double(UIScreen.main.nativeScale) / 2.54
        renderer.resize(width: size.width, height: size.height, detail: Float(screenPxPerCM / size.pxPerCM))
        if let ink { renderer.loadInk(ink) }
        if let fine { renderer.loadFine(fine) }
        recorder.reset(width: size.width, height: size.height, continuing: recording, blank: ink == nil)
        effect?.layOut(width: size.width, height: size.height, settled: settled)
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

    /// Takes a `PaperRenderer` that was already allocated and populated off the main thread.
    func adopt(renderer newRenderer: PaperRenderer, pxPerCM: Float, recording: InkRecording?, blank: Bool,
               effect wanted: SheetEffect?, settled: SheetEffect.Fill) {
        renderer = newRenderer
        engine.paper = newRenderer.paper
        engine.pxPerCM = pxPerCM
        recorder.reset(width: newRenderer.width, height: newRenderer.height, continuing: recording, blank: blank)
        newRenderer.cast = wanted?.cast
        effect = wanted?.isLaid == true ? SheetEffects(device: newRenderer.device) : nil
        effect?.layOut(width: newRenderer.width, height: newRenderer.height)
        effect?.set(wanted, settled: settled)
        zoomBack = nil
        zoom = 1
        pan = .zero
        sealAt = nil
        if sealHand != nil { setSeal(sealHand) }
        controller?.placingCopybook = isPlacing
        syncController()
        wake(full: true)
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
        if on { takeBack() }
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
        controller?.onCopybook?(c)
        wake()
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
        guard isPlacing, g.state == .changed else { return }
        let point = g.location(in: self), angle = Double(g.rotation)
        g.rotation = 0
        place { center, _, rotation in
            let dx = center.x - point.x, dy = center.y - point.y
            center = CGPoint(x: point.x + dx * cos(angle) - dy * sin(angle), y: point.y + dx * sin(angle) + dy * cos(angle))
            rotation += angle
        }
    }

    func undo() {
        takeBack()
        flushStamps()
        if let tag = renderer?.undo(now: CACurrentMediaTime()) { recorder.undid(tag) }
        effect?.inkChanged()
        syncController()
        wake()
    }

    func redo() {
        takeBack()
        flushStamps()
        if let tag = renderer?.redo(now: CACurrentMediaTime()) { recorder.redid(tag) }
        effect?.inkChanged()
        syncController()
        wake()
    }

    func syncHistory() { syncController() }

    func redraw() { wake() }

    func clearSheet() {
        flushStamps()
        renderer?.beginUndoStep(wholeSheet: true, tag: recorder.clear())
        renderer?.clear()
        // What lies on the old sheet goes with it, rather than drop onto the new one.
        if let renderer { effect?.layOut(width: renderer.width, height: renderer.height, blank: true) }
        syncController()
        wake()
    }

    func setEffect(_ wanted: SheetEffect?, settled: SheetEffect.Fill = .init()) {
        let recast = renderer?.cast != wanted?.cast
        renderer?.cast = wanted?.cast
        if effect == nil, wanted?.isLaid == true, let renderer {
            effect = SheetEffects(device: renderer.device)
            if renderer.width > 0 { effect?.layOut(width: renderer.width, height: renderer.height) }
        }
        // What is no longer wanted goes over the next few frames.
        effect?.set(wanted, settled: settled)
        // The shadow is part of the sheet's own picture.
        wake(full: recast)
    }

    func setRubber(_ rubber: Rubber?) {
        guard self.rubber != rubber else { return }
        self.rubber = rubber
        cursor.isHidden = true
        renderer?.hover = .zero
        wake(full: false)
    }

    // MARK: Seals

    func setSeal(_ hand: SealHand?) {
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
        sealGhost.contents = hand.flatMap { $0.face?.ghost($0.paste) }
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
        guard sealHand != nil, let at = sealAt, let size = sealSize, let renderer, renderer.width > 0 else {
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
            let model = SharedSealStone.acquire()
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
        guard sealSolid, sealHome.width > 1, window != nil,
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
            // The stone drawn here is a frame or two in coming. Until it has, it stays where
            // the one that is held there is, and that one stays too: the place is never empty.
            if sealWarm < 4 {
                sealWarm += 1
            } else {
                sealFly = min(1, sealFly + Float(dt / 0.28))
            }
        } else if sealFly > 0 {
            sealFly = max(0, sealFly - Float(dt / 0.36))
        }
        // Its picture takes its place once it is back, and is a frame or two in coming: the
        // stone stays that long, so the place is never empty.
        let away = pressing || sealFly > 0
        saySealAway(away && sealWarm >= 4)
        if away {
            sealLinger = 0.12
        } else if sealLinger > 0 {
            sealLinger = max(0, sealLinger - dt)
        } else {
            model.isHidden = true
            sealWarm = 0
            return
        }
        let all = window?.bounds ?? .zero
        if sealHolder.frame != all { sealHolder.frame = all }
        if model.frame != all { model.frame = all }
        model.show(face: hand.faceImage, gold: hand.paste.isGold)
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
        followLight()
        if let window {
            // Back from under a full-screen cover (the playback) with the seal still in the hand:
            // the stone was given up on the way out, and nothing asks for it again.
            if sealModel == nil {
                guard sealHand != nil else { return }
                readyStone()
            }
            window.addSubview(sealHolder)
            flyStone(dt: 0)
        } else {
            sealHolder.removeFromSuperview()
            if let model = sealModel {
                sealModel = nil
                sealFly = 0
                sealLinger = 0
                sealWarm = 0
                saySealAway(false)
                SharedSealStone.release(model)
            }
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
        sealJob = job
        placeSeal(down: job.planted ? p : min(p, SealHaptics.sinkAt), tilt: SealStamping.tilt(offset))
    }

    /// The seal lifts off: its print goes on the sheet, as one step of the history.
    private func endSeal() {
        guard let job = sealJob else { return }
        sealJob = nil
        sealHand?.steady(false)
        // A touch that was gone before any weight came down was not a press.
        guard job.stamping.sum > 0.01, let hand = sealHand, let renderer, let at = sealAt, let size = sealSize else {
            sealHaptics.end(printed: false, at: job.at)
            placeSeal()
            wake(full: false)
            return
        }
        // A bare seal leaves nothing, and nothing is not a step to undo.
        guard let print = hand.lift(job.stamping), print.cover.contains(where: { $0 > 0 }), let png = print.png else {
            sealHaptics.end(printed: false, at: job.at)
            placeSeal()
            return
        }
        let pigment = hand.paste.pigment, gold = hand.paste.isGold
        let op = InkRecording.Seal(x: at.x, y: at.y, width: size.x, height: size.y, rotation: 0, duration: job.stamping.time,
                                   pigment: [pigment.x, pigment.y, pigment.z], print: png, gold: gold ? true : nil)
        flushStamps()
        renderer.beginUndoStep(tag: recorder.sealed([op]))
        if let box = renderer.printSeal(cover: print.cover, width: print.width, height: print.height,
                                        center: at, size: size, pigment: pigment, gold: gold) {
            rubbedBoxes.append(box)
        }
        sealHaptics.end(printed: true, at: job.at)
        effect?.inkChanged()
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
        rub(at: sheetPoint(touch.preciseLocation(in: self)), time: touch.timestamp)
    }

    private func rub(at p: SIMD2<Float>, time: TimeInterval) {
        guard let rubber, let renderer else { return }
        switch rubber {
        case .free(let diameter):
            let radius = Float(diameter) / 2 * engine.pxPerCM
            if let box = renderer.erase(from: rubbedAt ?? p, to: p, radius: radius) { rubbedBoxes.append(box) }
            recorder.erased(at: p, time: time)
            rubbedAt = p
        case .cell:
            guard let cell = renderer.guideCell(at: p) else { return }
            if let last = rubbedCell, last == cell { return }
            rubbedCell = cell
            if let box = renderer.erase(box: cell) { rubbedBoxes.append(box) }
            recorder.erased(cell: cell, time: time)
        }
    }

    /// Tells what lies under the sheet where it now is, at every step of a pinch or a slide and
    /// of the way back: the felt goes with the sheet as one thing, not after it.
    private func syncSheet() {
        controller?.sheetView.set(zoom: zoom, pan: pan)
    }

    private func syncController() {
        guard let controller else { return }
        let canUndo = renderer?.canUndo ?? false
        let canRedo = renderer?.canRedo ?? false
        let isZoomed = abs(zoom - 1) > 0.01 || pan != .zero
        let canReplay = recorder.isReplayable
        if controller.canUndo != canUndo { controller.canUndo = canUndo }
        if controller.canRedo != canRedo { controller.canRedo = canRedo }
        if controller.isZoomed != isZoomed { controller.isZoomed = isZoomed }
        controller.sheetView.set(zoom: zoom, pan: pan)
        if controller.canReplay != canReplay { controller.canReplay = canReplay }
    }

    /// Writes the reference strokes on a fresh sheet.
    func runDemo() {
        guard let renderer, renderer.width > 0 else { return }
        renderer.clear()
        demo = DemoPlayer(strokes: ProcessInfo.processInfo.arguments.contains("-demoDry") ? DemoStroke.drySuite : DemoStroke.suite, renderer: renderer, sheetSize: SIMD2(Float(renderer.width), Float(renderer.height)))
        wake()
    }

    // MARK: View transform

    /// How clear of the edges of the desk left free the sheet lies at rest: the felt under it shows around it.
    static let restPad: CGFloat = 30

    /// Sheet rectangle in view points.
    var sheetRect: CGRect {
        guard let renderer, renderer.width > 0 else { return .zero }
        let pad = Self.restPad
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
        syncSheet()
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
        guard !placing else { return }
        // What the first finger may have begun to write goes first: it is no step of its own.
        takeBack()
        guard renderer?.canUndo == true else { return }
        undo()
        controller?.onStrokeEnd?()
    }

    @objc private func handleRedoTap() {
        guard !placing else { return }
        takeBack()
        guard renderer?.canRedo == true else { return }
        redo()
        controller?.onStrokeEnd?()
    }

    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        let point = g.location(in: self)
        if isPlacing {
            // The copybook grows and shrinks about the fingers; the sheet stays put.
            guard g.state == .changed else { return }
            let k = g.scale
            g.scale = 1
            place { center, width, _ in
                center = CGPoint(x: point.x + (center.x - point.x) * k, y: point.y + (center.y - point.y) * k)
                width *= k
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
            syncSheet()
            wake()
        default:
            clampPan()
            syncController()
            wake()
        }
    }

    @objc private func handleSlide(_ g: UIPanGestureRecognizer) {
        if isPlacing {
            guard g.state == .changed else { return }
            let d = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            place { center, _, _ in
                center.x += d.x
                center.y += d.y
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
            syncSheet()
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

    /// Whether the Pencil in hand feels pressure, learnt from how it writes and kept between
    /// launches, so only the first stroke with a new kind of Pencil is taken for the other.
    private var forceSense = PencilForceSense(isFlat: PencilForceSense.savedIsFlat) {
        didSet {
            guard forceSense.isFlat != oldValue.isFlat else { return }
            UserDefaults.standard.set(forceSense.isFlat, forKey: PencilForceSense.savedKey)
        }
    }
    /// How the stroke in progress takes its Pencil: one stroke is written one way throughout.
    private var strokeFeelsForce = true

    private func sample(_ touch: UITouch) -> BrushSample {
        let isPencil = touch.type == .pencil
        let p = sheetPoint(touch.preciseLocation(in: self))
        let az = touch.azimuthUnitVector(in: self)
        let force = touch.maximumPossibleForce > 0 ? Float(touch.force / touch.maximumPossibleForce) : 0
        // A Pencil with no force sensor is written with like a finger, by speed and by
        // lingering, but still leans as a Pencil does.
        return BrushSample(position: p, force: force, altitude: Float(touch.altitudeAngle),
                           azimuth: isPencil ? SIMD2(Float(az.dx), Float(az.dy)) : .zero,
                           time: touch.timestamp, isPencil: isPencil && strokeFeelsForce)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Another finger joined a finger stroke: that is a pinch starting, not a dry brush.
        if let drawingTouch, drawingTouch.type != .pencil {
            dropPendingDry()
            // Hardly begun, it was the first of several fingers all along.
            if strokeReach < Self.fingerSlop, (touches.first?.timestamp ?? 0) - strokeBegan < 0.3 { takeBack() }
        }
        dropWaiting()
        guard drawingTouch == nil, let renderer, renderer.width > 0 else { return }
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
        if touch.type == .pencil {
            pencilSeen = true
            forceSense.begin(time: touch.timestamp,
                             maxForce: Float(touch.maximumPossibleForce),
                             expectsForceUpdates: touch.estimatedPropertiesExpectingUpdates.contains(.force))
            strokeFeelsForce = !forceSense.isFlat
        }
        // Fingers only write when they are alone on the sheet; two fingers zoom.
        if touch.type != .pencil, (event?.allTouches?.count ?? 1) > 1 { return }
        let first = sample(touch)
        if touch.type == .pencil {
            startWriting(touch, samples: [first])
        } else {
            wait(for: touch, first: first)
        }
    }

    // MARK: A finger's first moment

    /// A finger on the sheet that may yet be the first of several, and what it has done so far.
    /// Nothing is written, and the history not touched, until it proves to be alone.
    private var waiting: (touch: UITouch, at: CGPoint, samples: [BrushSample], timer: DispatchWorkItem)?
    /// How long a finger is waited on: a little over what the fingers of a tap may land apart.
    private static let fingerWait: TimeInterval = 0.1
    /// A finger that has gone this far, in points, is writing.
    private static let fingerSlop: CGFloat = 6
    /// When and where the stroke in progress began, how far from there it has been, and how much
    /// ink the brush held.
    private var strokeBegan: TimeInterval = 0
    private var strokeFrom: CGPoint = .zero
    private var strokeReach: CGFloat = 0
    private var strokeLoad: Float = 0

    private func wait(for touch: UITouch, first: BrushSample) {
        let timer = DispatchWorkItem { [weak self] in self?.endWait() }
        waiting = (touch, touch.location(in: self), [first], timer)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fingerWait, execute: timer)
    }

    private func dropWaiting() {
        waiting?.timer.cancel()
        waiting = nil
    }

    /// The finger is writing: it starts from where it landed, with all it has done since.
    private func endWait() {
        guard let held = waiting else { return }
        dropWaiting()
        // Something else has the sheet by now.
        guard drawingTouch == nil, sealHand == nil, !isPlacing else { return }
        startWriting(held.touch, samples: held.samples, from: held.at)
    }

    private func startWriting(_ touch: UITouch, samples: [BrushSample], from start: CGPoint? = nil) {
        guard let renderer, let first = samples.first else { return }
        flushStamps()
        drawingTouch = touch
        strokeBegan = first.time
        strokeFrom = start ?? touch.location(in: self)
        strokeReach = 0
        strokeLoad = engine.brush.load
        renderer.hover.w = 0
        if let rubber {
            let radius: Float = if case .free(let diameter) = rubber { Float(diameter) / 2 * engine.pxPerCM } else { 0 }
            renderer.beginUndoStep(tag: recorder.beginErase(radius: radius, time: first.time))
            rubbedAt = nil
            rubbedCell = nil
            for s in samples { rub(at: s.position, time: s.time) }
            showCursor(at: touch.location(in: self))
            wake(full: false)
            return
        }
        // A dry brush leaves no mark, so there is nothing to undo.
        strokeHasSnapshot = engine.brush.load > 0.003
        if !strokeHasSnapshot { reportDry(for: touch) }
        let seed = Float.random(in: 0...1)
        if strokeHasSnapshot {
            renderer.beginUndoStep(tag: recorder.beginStroke(brush: engine.brush, paper: engine.paper,
                                                             evaporation: renderer.evaporation, seed: seed, first: first))
        }
        renderer.beginStroke()
        engine.begin(first, seed: seed)
        if touch.type != .pencil {
            // The frames that went by while it was waited on: the brush has stood there since.
            var clock = first.time
            func tick(to time: TimeInterval) {
                while time - clock > 1.0 / 60.0 {
                    clock += 1.0 / 60.0
                    engine.tick(dt: 1.0 / 60.0, now: clock)
                }
            }
            for s in samples.dropFirst() {
                tick(to: s.time)
                engine.move(s)
                if strokeHasSnapshot { recorder.add(s) }
            }
            tick(to: ProcessInfo.processInfo.systemUptime)
        }
        wake(full: false)
    }

    /// Takes back what is being written or rubbed out, as if it had never begun.
    private func takeBack() {
        dropWaiting()
        guard drawingTouch != nil else { return }
        drawingTouch = nil
        dropPendingDry()
        if rubber != nil {
            showCursor(at: nil)
            recorder.abandon()
            renderer?.abandonStep(now: CACurrentMediaTime())
        } else {
            engine.cancel()
            engine.brush.load = strokeLoad
            recorder.abandon()
            if strokeHasSnapshot { renderer?.abandonStep(now: CACurrentMediaTime()) }
        }
        effect?.inkChanged()
        syncController()
        wake()
    }

    /// Lays down what the brush has left since the last frame, now. Before the history moves on it
    /// has to be on the sheet: drawn after, it would belong to no step, and never come off again.
    private func flushStamps() {
        guard engine.hasPendingStamps, let renderer, renderer.width > 0, let cb = renderer.queue.makeCommandBuffer() else { return }
        engine.withPendingStamps { pending in
            renderer.encodeStamps(contact: pending.contact, seep: pending.seep, bounds: (min: pending.min, max: pending.max),
                                  into: cb, now: CACurrentMediaTime())
            rubbedBoxes.append((Int(pending.min.x) - 24, Int(pending.min.y) - 24, Int(pending.max.x) + 24, Int(pending.max.y) + 24))
        }
        cb.commit()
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
        if let held = waiting, touches.contains(held.touch) {
            waiting?.samples += (event?.coalescedTouches(for: held.touch) ?? [held.touch]).map { sample($0) }
            let p = held.touch.location(in: self)
            if hypot(p.x - held.at.x, p.y - held.at.y) > Self.fingerSlop { endWait() }
            return
        }
        guard let touch = drawingTouch, touches.contains(touch) else { return }
        let point = touch.location(in: self)
        strokeReach = max(strokeReach, hypot(point.x - strokeFrom.x, point.y - strokeFrom.y))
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
            if t.type == .pencil {
                forceSense.feed(force: s.force, position: s.position, time: s.time,
                                pxPerCM: engine.pxPerCM,
                                expectsForceUpdates: t.estimatedPropertiesExpectingUpdates.contains(.force))
            }
            engine.move(s)
            if strokeHasSnapshot { recorder.add(s) }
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
        if let touch = holdTouch, touches.contains(touch) { holdTouch = nil }
        if let job = sealJob, touches.contains(job.touch) {
            endSeal()
            return
        }
        // Lifted alone: a dot.
        if let held = waiting, touches.contains(held.touch) { endWait() }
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
        engine.move(last)
        engine.end()
        if strokeHasSnapshot {
            recorder.add(last)
            recorder.finish()
        }
        drawingTouch = nil
        syncController()
        if strokeHasSnapshot { controller?.onStrokeEnd?() }
        wake(full: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = holdTouch, touches.contains(touch) { holdTouch = nil }
        if let job = sealJob, touches.contains(job.touch) {
            sealJob = nil
            placeSeal()
            return
        }
        if let held = waiting, touches.contains(held.touch) { dropWaiting() }
        // A second finger arrived (pinch) or the palm was rejected: take the stroke back.
        if let touch = drawingTouch, touches.contains(touch) { takeBack() }
    }

    // MARK: Rendering

    /// `full` when anything but the brush changed the picture: the whole view is drawn again,
    /// not just where the ink is moving.
    private func wake(full: Bool = true) {
        if full { needsFull = true }
        guard let renderer, renderer.width > 0 else { return }
        // Whatever woke the view wants an answer at once, not at the drying rate.
        if preferredFramesPerSecond != 120 { preferredFramesPerSecond = 120 }
        lastActivity = CACurrentMediaTime()
        lastInput = lastActivity
        if isPaused {
            lastFrame = 0
            isPaused = false
        }
    }

    /// The device's motion is followed only while there is gold in sight to show it.
    private func followLight() {
        if window != nil, !lightPaused, renderer?.hasGold == true {
            DeskMotion.shared.attach(self)
            // Coming back after resetting to rest while hidden: repaint once so the cache matches.
            if turnMoved, isPaused {
                preferredFramesPerSecond = 60
                lastFrame = 0
                isPaused = false
            }
        } else {
            DeskMotion.shared.detach(self)
            // Whatever is drawn next is lit as at rest, without waking a hidden or goldless view.
            if turn.w != 1 {
                turn = SIMD4(0, 0, 0, 1)
                if renderer?.hasGold == true { turnMoved = true }
            }
        }
    }

    /// The device has been turned: only the gold is drawn again, at a rate of its own.
    func setTurn(_ new: SIMD4<Float>) {
        guard drawingTouch == nil, sealJob == nil, let renderer, renderer.width > 0 else { return }
        turn = new
        turnMoved = true
        turnedAt = CACurrentMediaTime()
        lastActivity = turnedAt
        if isPaused {
            preferredFramesPerSecond = 60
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
        let dt = lastFrame > 0 ? min(0.1, now - lastFrame) : 1.0 / 60.0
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
        if engine.isActive { engine.tick(dt: Float(dt), now: uptime) }
        let stampBounds = engine.withPendingStamps { pending -> (min: SIMD2<Float>, max: SIMD2<Float>)? in
            guard !pending.contact.isEmpty || !pending.seep.isEmpty else { return nil }
            let bounds = (min: pending.min, max: pending.max)
            renderer.encodeStamps(contact: pending.contact, seep: pending.seep, bounds: bounds, into: cb, now: now)
            return bounds
        }
        if !Perf.noSim { renderer.encodeSimulation(into: cb, dt: dt, now: now) }
        if let gone = self.effect, !gone.isLive { self.effect = nil }
        let effect = self.effect
        // What is taken off for good is drawn over once more, by nothing.
        let cleared = hadEffect && effect == nil
        hadEffect = effect != nil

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
            boxes += renderer.retiredRects
            boxes += rubbedBoxes
            // Drying is slow to the eye: 15 to 20 times a second is plenty.
            if frameCount % (preferredFramesPerSecond > 60 ? 6 : 2) == 0, !Perf.noDamp { boxes += renderer.wetRects }
            // Where the ink changes its shadow does, a little way off.
            boxes = boxes.map(renderer.reach)
            if turnMoved { boxes += renderer.goldRects }
            if renderer.hover != drawnHover {
                for h in [drawnHover, renderer.hover] where h.w > 0 {
                    let cx = Int(h.x * Float(renderer.width)), cy = Int(h.y * Float(renderer.height))
                    let reach = Int(0.15 * Float(renderer.height)) + 4
                    boxes.append((cx - reach, cy - reach, cx + reach, cy + reach))
                }
            }
        }
        turnMoved = false
        drawnHover = renderer.hover
        if let effect {
            // Where the ink changed, the effect looks again at what it lies on. Wet ink creeps,
            // slowly: a few looks a second do.
            if let b = stampBounds { effect.inkChanged((Int(b.min.x) - 24, Int(b.min.y) - 24, Int(b.max.x) + 24, Int(b.max.y) + 24), byHand: true) }
            for box in rubbedBoxes { effect.inkChanged(box, byHand: true) }
            for box in renderer.retiredRects { effect.inkChanged(box) }
            if frameCount % 20 == 0 { for box in renderer.wetRects { effect.inkChanged(box) } }
            let r = sheetRect
            let kx = CGFloat(renderer.width) / max(r.width, 1), ky = CGFloat(renderer.height) / max(r.height, 1)
            effect.advance(dt: dt, now: now,
                         visible: (SIMD2(Float(-r.minX * kx), Float(-r.minY * ky)),
                                   SIMD2(Float((bounds.width - r.minX) * kx), Float((bounds.height - r.minY) * ky))),
                         renderer: renderer, into: cb)
        }
        rubbedBoxes.removeAll(keepingCapacity: true)
        let sx = rect.z / Float(renderer.width), sy = rect.w / Float(renderer.height)
        var scissors: [MTLScissorRect] = boxes.compactMap { b in
            let x0 = max(0, Int((rect.x + Float(b.x0) * sx).rounded(.down)) - 2), y0 = max(0, Int((rect.y + Float(b.y0) * sy).rounded(.down)) - 2)
            let x1 = min(dw, Int((rect.x + Float(b.x1) * sx).rounded(.up)) + 2), y1 = min(dh, Int((rect.y + Float(b.y1) * sy).rounded(.up)) + 2)
            return x1 > x0 && y1 > y0 ? MTLScissorRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : nil
        }
        if scissors.count > 1 {
            // Drop any rect wholly covered by another so overlapping wet and gold areas are not shaded twice.
            var kept: [MTLScissorRect] = []
            kept.reserveCapacity(scissors.count)
            for (i, a) in scissors.enumerated() {
                let ax1 = a.x + a.width, ay1 = a.y + a.height
                let covered = scissors.enumerated().contains { j, b in
                    if i == j { return false }
                    let bx1 = b.x + b.width, by1 = b.y + b.height
                    if b.x <= a.x && b.y <= a.y && bx1 >= ax1 && by1 >= ay1 {
                        return (b.x < a.x || b.y < a.y || bx1 > ax1 || by1 > ay1) || j < i
                    }
                    return false
                }
                if !covered { kept.append(a) }
            }
            scissors = kept
        }
        // Nothing on screen changed: the simulation still moves on, but there is no picture to
        // draw or present, and what is on screen stays.
        let repainted = needsFull || !scissors.isEmpty
        // The effect is drawn over the kept picture, which itself stays as it was, whenever
        // something of it moves.
        let changed = repainted || cleared || effect?.pace != nil || effectMoved
        effectMoved = effect?.pace != nil
        if repainted {
            let cp = MTLRenderPassDescriptor()
            cp.colorAttachments[0].texture = cache
            cp.colorAttachments[0].loadAction = needsFull ? .dontCare : .load
            cp.colorAttachments[0].storeAction = .store
            renderer.encodeComposite(into: cb, pass: cp, rect: rect, shadow: true, turn: turn, scissors: needsFull ? nil : scissors)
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
            effect?.encode(into: cb, target: drawable.texture, rect: rect)
            cb.present(drawable)
        } else if repainted {
            // No drawable this time: draw it all again on the next frame.
            needsFull = true
        }
        Perf.track("paper", cb)
        cb.commit()
        // Gold may just have come on to the sheet, or gone from it.
        followLight()

        // Stop the display link once the ink has dried and nothing is moving.
        if engine.isActive || renderer.isWet { lastActivity = now }
        // Full rate only while the brush is down; drying ink does not need it.
        // Full rate while something is being moved by hand; drying alone gets by on 30.
        var rate = engine.isActive || renderer.hover.w > 0 || now - lastInput < 0.3 ? 120 : 30
        if let pace = effect?.pace {
            lastActivity = now
            rate = max(rate, pace)
        }
        if now - turnedAt < 0.2 { rate = max(rate, 60) }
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
