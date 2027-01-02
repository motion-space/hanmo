import StoreKit
import SwiftUI

@main
struct HanmoApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @StateObject private var store = ArtworkStore()
    @StateObject private var pro = ProStore()
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        SampleBaker.runIfAsked()
        #endif
        // Settled before the library is set up, which is what tells a new user from an old one.
        _ = OnboardingView.wanted
        // AirPayment: report purchases that finish outside the buy flow.
        PurchaseReporter.start()
        AlertFields.straighten()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Color("AccentColor"))
                .environmentObject(store)
                .environmentObject(pro)
                // Syncing runs only while it is both paid for and asked for.
                .onChanged(of: pro.cloudOn) { store.setCloud($0) }
                // Coming back to the app: see what the other devices have done meanwhile.
                .onChanged(of: phase) { now in
                    if now == .active {
                        store.sync()
                        Task { await pro.refresh() }
                    }
                }
        }
    }
}

/// Where each work's thumbnail sits on screen, and where the desk's canvas does, so a sheet
/// can fly from one to the other.
final class ThumbnailFrames: ObservableObject {
    var rects: [UUID: CGRect] = [:]
    var canvas: CGRect = .zero
    /// The work whose sheet is in flight; its thumbnail is hidden meanwhile.
    @Published var flying: UUID?
}

extension EnvironmentValues {
    /// Shows the welcome again, over everything.
    @Entry var replayWelcome: () -> Void = {}
    /// Set while a bare page of the welcome lies over the home, to light or dark as that is. The
    /// clock and battery go by the bar of the page shown there, which is then to be so too,
    /// whatever the desk.
    @Entry var underPage: ColorScheme?
    /// Set while a new user is going through the welcome: the works are not laid out under it.
    @Entry var worksHeld = false
}

struct RootView: View {
    @EnvironmentObject private var store: ArtworkStore
    @State private var open: Artwork?
    @StateObject private var frames = ThumbnailFrames()

    /// The work whose sheet is on its way between the gallery and the desk.
    @State private var hero: Artwork?
    /// The sheet shown on its own while it travels.
    @State private var stage = HeroStage()
    @State private var deskShown = false
    /// The desk has the work's ink on its sheet, which is read while the sheet flies there.
    @State private var laid = false
    /// The flying sheet has come down on the desk, and gives way to the real one once that is laid.
    @State private var landed = false
    /// The sheet is flying to the desk, not back from it.
    @State private var arriving = false
    /// Where desks have had their canvas: where a sheet flies to before its desk is there to
    /// say. The dock stands down the side for a tall sheet and along the bottom for a wide one,
    /// so the canvas is not the same for every work, nor on every screen.
    @State private var rests = DeskRests()
    /// A change of aim waits for the desk to finish what it is saying of its canvas.
    @State private var turnDue = false
    /// The desk has faded in over the gallery.
    @State private var deskOpaque = false
    /// Whether the live sheet on the desk is uncovered beneath the flying hero sheet.
    @State private var sheetRevealed = false
    /// A couplet's desk fades in on its first line without a flying sheet.
    @State private var fadingIn = false
    /// The size of the whole screen, and what it was when the desk last said where its canvas is.
    @State private var screen: CGSize = .zero
    @State private var canvasScreen: CGSize = .zero
    /// The welcome is over everything until a new user has been through it.
    @State private var welcoming = OnboardingView.wanted
    /// It is on one of its bare pages, not on the desk.
    @State private var welcomeBare = true
    /// The works wait for the welcome to be nearly over. Under it they are not seen, and their
    /// sheets' torn edges alone take over a hundred megabytes of textures, just when the welcome
    /// needs the most for itself.
    @State private var worksHeld = OnboardingView.wanted
    @Environment(\.colorScheme) private var scheme

    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            HomeTabs(frames: frames) { present($0) }
                .environment(\.underPage, welcoming && welcomeBare ? scheme : nil)
                .environment(\.worksHeld, worksHeld)
                .environment(\.replayWelcome) { withAnimation(.easeOut(duration: 0.3)) { welcoming = true } }
                // Not while a work is on its way to the desk or back: its desk takes no touches
                // until its ink is down, and a touch would otherwise fall through to the gallery
                // and, say, lay a new sheet that then could not be opened.
                .allowsHitTesting(open == nil && hero == nil)
            if let work = open {
                // The desk and its tools only fade; the sheet is what moves.
                DeskView(artwork: work, shown: deskOpaque, sheetShown: sheetRevealed,
                         onCanvasFrame: { canvasMoved($0, aspect: $1) }, onLaid: { deskLaid() }) { dismiss(work.id) }
                    .id(work.id)
                    // Nothing inside the desk takes part in the flight's animation.
                    .transaction { $0.animation = nil }
                    .opacity(deskShown ? 1 : 0)
                    .allowsHitTesting(deskShown)
                    .zIndex(1)
            }
            // Thumbnails and the canvas say where they are on the screen, so the flight is
            // drawn over the whole of it.
            HeroLayer(stage: stage)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { screen = $0 }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .zIndex(2)
            if welcoming {
                OnboardingView(onBare: { welcomeBare = $0 }, onHome: { worksHeld = false }) {
                    UserDefaults.standard.set(true, forKey: OnboardingView.seenKey)
                    welcoming = false
                    store.welcomed()
                    DeskWarmup.start(shouldPoolVessels: { open == nil })
                }
                // Over the settings, when it is asked for again; it sees to its own going.
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
                .zIndex(3)
            }
        }
        .background { ThemedWindow() }
        .onChanged(of: open?.id) { store.editing = $0 }
        .onChanged(of: scenePhase) { if $0 == .active, !welcoming { DeskWarmup.start(shouldPoolVessels: { open == nil }) } }
        .onAppear {
            Perf.watchMainThread()
            if !welcoming { DeskWarmup.start(shouldPoolVessels: { open == nil }) }
            // Launch argument for UI checks: open (or create) a sheet straight away.
            if ProcessInfo.processInfo.arguments.contains("-openDesk") {
                // `-shotWork <id>` picks the work, for the store screenshots.
                let wanted = UserDefaults.standard.string(forKey: "shotWork").flatMap(UUID.init(uuidString:))
                open = store.works.first { $0.id == wanted } ?? store.works.first ?? store.create(title: "试笔", paperID: "sheng", size: PaperSize.presets[1], guide: GuideConfig())
                deskShown = true
                deskOpaque = true
                sheetRevealed = true
            }
        }
    }

    /// Where the sheet lies on the desk at rest: fitted into the canvas, as the canvas does it.
    private func sheetRect(_ work: Artwork) -> CGRect {
        let aspect = CGFloat(work.widthCM / work.heightCM)
        let pad = PaperCanvasView.restPad
        let box = canvas(for: work, aspect: aspect).insetBy(dx: pad, dy: pad)
        let w = min(box.width, box.height * aspect)
        return CGRect(x: box.midX - w / 2, y: box.midY - w / aspect / 2, width: w, height: w / aspect)
    }

    /// Where the desk has its canvas for this work: as its desk says, if it is the one open;
    /// before that as the desk of a sheet of its shape last said, or of the shape nearest it,
    /// which most likely had its dock on the same side; failing all of those, the whole screen.
    private func canvas(for work: Artwork, aspect: CGFloat) -> CGRect {
        if open?.id == work.id, frames.canvas.width > 1, canvasScreen == screen { return frames.canvas }
        return rests.canvas(on: screen, aspect: aspect) ?? CGRect(origin: .zero, size: screen)
    }

    private func thumbRect(_ work: Artwork) -> CGRect {
        if let rect = frames.rects[work.id], rect.width > 1 { return rect }
        // Not in the gallery yet (just created): a small sheet in the middle.
        let aspect = CGFloat(work.widthCM / work.heightCM)
        let w = min(screen.width, screen.height) * 0.2
        return CGRect(x: screen.width / 2 - w / 2, y: screen.height / 2 - w / aspect / 2, width: w, height: w / aspect)
    }

    /// Launch argument for looking at the transition frame by frame.
    private var slow: Double { ProcessInfo.processInfo.arguments.contains("-slowTransitions") ? 12 : 1 }

    private func present(_ work: Artwork) {
        guard open == nil, hero == nil else { return }
        laid = false
        landed = false
        deskOpaque = false
        deskShown = false
        sheetRevealed = false
        fadingIn = false
        // What the last desk said of its canvas is not this one's.
        frames.canvas = .zero
        let targetID = work.id
        // A couplet is three sheets: the desk fades in directly on its first line.
        if work.couplet != nil {
            fadingIn = true
            open = work
            DispatchQueue.main.async {
                guard open?.id == targetID else { return }
                withAnimation(.easeOut(duration: 0.25 * slow), lasting: 0.25 * slow) {
                    deskShown = true
                } completion: {
                    guard open?.id == targetID else { return }
                    deskOpaque = true
                }
            }
            return
        }
        hero = work
        frames.flying = work.id
        stage.show(store.thumbnail(for: work), tint: UIColor(work.paper.tint.color), at: thumbRect(work), corner: 6)
        arriving = true
        stage.fly(to: sheetRect(work), corner: 0, duration: 0.48 * slow, bounce: 0.12) {
            arriving = false
            landed = true
            // Wherever it was aimed, it lies where the desk now has its sheet.
            if let work = hero { stage.rest(at: sheetRect(work)) }
            uncover()
        }
        open = work
        // Fade the desk scene (surface, four treasures and bar) in right away over the gallery
        // while the sheet is in flight, keeping the desk's live sheet hidden until landing.
        DispatchQueue.main.async {
            guard open?.id == targetID else { return }
            withAnimation(.easeOut(duration: 0.26 * slow), lasting: 0.26 * slow) {
                deskShown = true
            } completion: {
                guard open?.id == targetID else { return }
                deskOpaque = true
                uncover()
            }
        }
    }

    /// The desk says where its canvas is.
    /// `aspect` is the width over the height of the sheet now on it, which is not always that
    /// of the work as it was opened: the sheet may have been changed for another on the desk.
    private func canvasMoved(_ rect: CGRect, aspect: CGFloat) {
        // While it is being laid out the desk speaks of a canvas with no size yet.
        guard rect.width > 1, rect.height > 1 else { return }
        frames.canvas = rect
        canvasScreen = screen
        if open?.couplet == nil { rests.note(rect, on: screen, aspect: aspect) }
        // Down and waiting to give way to the real sheet, which has moved: it moves with it.
        if landed, let work = hero { stage.rest(at: sheetRect(work)) }
        // A flight that set out for somewhere else bends to where the sheet really lies: once,
        // when the desk has said all it has to say in this pass of its layout, not after each
        // word of it, which would shake the sheet about.
        guard arriving, !turnDue else { return }
        turnDue = true
        DispatchQueue.main.async {
            turnDue = false
            if arriving, let work = hero { stage.turn(to: sheetRect(work)) }
        }
    }

    /// The desk says its sheet has the work's ink on it.
    private func deskLaid() {
        laid = true
        if fadingIn {
            fadingIn = false
            sheetRevealed = true
            return
        }
        uncover()
    }

    /// The sheet that flew in fades from over the real one, once it has landed and the real one
    /// has its ink and is all there: until then there is bare paper under it, or the gallery.
    private func uncover() {
        guard landed, laid, deskOpaque else { return }
        landed = false
        sheetRevealed = true
        let expectedID = hero?.id
        // Give PaperCanvasView one display cycle at opacity 1 under the opaque hero image so its
        // Metal drawable is on screen before the hero image begins fading out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            guard hero?.id == expectedID else { return }
            frames.flying = nil
            stage.fade(duration: 0.16) {
                if hero?.id == expectedID { hero = nil }
            }
        }
    }

    private func dismiss(_ id: UUID) {
        guard hero == nil else { return }
        deskOpaque = false
        // The work as saved on the way out: its picture and proportions may have changed.
        guard let work = store.works.first(where: { $0.id == id }), work.couplet == nil else {
            withAnimation(.easeOut(duration: 0.22)) { deskShown = false } completion: {
                open = nil
                askForReview()
            }
            return
        }
        hero = work
        frames.flying = id
        stage.show(store.thumbnail(for: work), tint: UIColor(work.paper.tint.color), at: sheetRect(work), corner: 0)
        sheetRevealed = false
        CATransaction.flush()
        withAnimation(.easeOut(duration: 0.2)) { deskShown = false }
        stage.fly(to: thumbRect(work), corner: 6, duration: 0.46, bounce: 0.1) {
            open = nil
            hero = nil
            stage.hide()
            frames.flying = nil
            askForReview()
        }
    }

    /// Back at the gallery with a sheet put away: the pause in which a rating may be asked for.
    private func askForReview() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            // Still at the gallery, with nothing on its way to the desk.
            guard open == nil, hero == nil, ReviewPrompt.claim() else { return }
            requestReview()
        }
    }
}

/// Where the desk had its canvas for sheets of each shape, on screens of each size. Kept from
/// one launch to the next, so that the first sheet opened flies straight to where it will lie.
struct DeskRests {
    private static let key = "deskRests"
    /// By screen ("834x1210"), then by the sheet's width over its height, to a hundredth.
    private var kept: [String: [String: [Double]]]

    init() {
        kept = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String: [Double]]] ?? [:]
    }

    private static func name(_ screen: CGSize) -> String { "\(Int(screen.width))x\(Int(screen.height))" }

    func canvas(on screen: CGSize, aspect: CGFloat) -> CGRect? {
        guard let here = kept[Self.name(screen)], aspect > 0 else { return nil }
        let nearest = here.min { a, b in
            abs(log((Double(a.key) ?? 1) / aspect)) < abs(log((Double(b.key) ?? 1) / aspect))
        }
        guard let r = nearest?.value, r.count == 4 else { return nil }
        return CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
    }

    mutating func note(_ canvas: CGRect, on screen: CGSize, aspect: CGFloat) {
        guard screen.width > 1, aspect > 0 else { return }
        let value = [canvas.minX, canvas.minY, canvas.width, canvas.height].map(Double.init)
        let shape = String(format: "%.2f", aspect)
        guard kept[Self.name(screen)]?[shape] != value else { return }
        kept[Self.name(screen), default: [:]][shape] = value
        UserDefaults.standard.set(kept, forKey: Self.key)
    }
}

/// The sheet in flight between the gallery and the desk: a picture of it, moved by Core
/// Animation. Once a flight is handed over it is drawn outside the app, so it goes on smoothly
/// while the main thread is busy laying the desk, which a SwiftUI animation would not.
@MainActor
final class HeroStage {
    fileprivate let view = UIImageView()
    /// Counts the legs of the flights, so that one turned in the air lands once, at its end.
    private var flight = 0
    /// Where the sheet is heading, or lies.
    private var aim = CGRect.zero
    private var landing: (() -> Void)?
    private(set) var flying = false
    private var plan: (corner: CGFloat, duration: Double, bounce: Double)?

    init() {
        view.isHidden = true
        view.contentMode = .scaleToFill
        view.clipsToBounds = true
        view.layer.cornerCurve = .continuous
    }

    /// `rect` is on the screen, as thumbnails and the canvas say where they are.
    private func place(_ rect: CGRect) -> CGRect {
        view.superview?.convert(rect, from: nil) ?? rect
    }

    func show(_ image: UIImage?, tint: UIColor, at rect: CGRect, corner: CGFloat) {
        view.layer.removeAllAnimations()
        view.image = image
        view.backgroundColor = image == nil ? tint : .clear
        aim = place(rect)
        view.frame = aim
        view.layer.cornerRadius = corner
        view.alpha = 1
        view.isHidden = false
    }

    func fly(to rect: CGRect, corner: CGFloat, duration: Double, bounce: Double, landed: @escaping () -> Void) {
        plan = (corner, duration, bounce)
        landing = landed
        flying = true
        head(for: place(rect))
        // Sent now, not when the main thread next comes to rest: that may be after the desk is laid.
        CATransaction.flush()
    }

    /// Somewhere else to come down, the flight already on its way: it bends towards it, and
    /// lands when this last leg of it is over, not when the first would have been.
    func turn(to rect: CGRect) {
        let frame = place(rect)
        guard flying, Self.apart(frame, aim) else { return }
        head(for: frame)
    }

    /// Sets off for `frame` from wherever the sheet now is. Each leg has its number, and only
    /// the last one's end is the landing.
    private func head(for frame: CGRect) {
        guard let plan else { return }
        flight += 1
        let mine = flight
        aim = frame
        UIView.animate(springDuration: plan.duration, bounce: plan.bounce, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.view.frame = frame
            self.view.layer.cornerRadius = plan.corner
        }
        // By the clock rather than the animation's own word, which a turn in the air cuts short.
        DispatchQueue.main.asyncAfter(deadline: .now() + plan.duration) { [weak self] in
            guard let self, self.flight == mine else { return }
            self.flying = false
            let landed = self.landing
            self.landing = nil
            landed?()
        }
    }

    private static func apart(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) > 0.5 || abs(a.minY - b.minY) > 0.5 || abs(a.width - b.width) > 0.5 || abs(a.height - b.height) > 0.5
    }

    /// Down, and exactly here, whatever it was last heading for.
    func rest(at rect: CGRect) {
        let frame = place(rect)
        guard !flying, Self.apart(frame, aim) else { return }
        aim = frame
        view.layer.removeAllAnimations()
        view.frame = frame
    }

    func fade(duration: Double, done: @escaping () -> Void) {
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.view.alpha = 0
        } completion: { _ in
            self.hide()
            done()
        }
    }

    func hide() {
        view.isHidden = true
        view.image = nil
    }
}

private struct HeroLayer: UIViewRepresentable {
    let stage: HeroStage

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.isUserInteractionEnabled = false
        host.addSubview(stage.view)
        return host
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// Warms Metal shaders, 3D seal assets, decoded brush images and vessel textures on a background
/// priority after the gallery is on screen so opening the first work does not stall on cold setup.
enum DeskWarmup {
    private static var started = false

    @MainActor
    static func start(shouldPoolVessels: @escaping @MainActor () -> Bool = { true }) {
        guard !started else { return }
        started = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard UIApplication.shared.applicationState == .active else {
                started = false
                return
            }
            let displayScale = UIScreen.main.scale
            await Task.detached(priority: .utility) {
                SurfacePicture.prewarm(scale: displayScale)
                DialSize.prewarm(scale: displayScale)
                PaperRenderer.prewarm()
                InkstoneView.prewarmPipelines()
                SnowLayer.prewarm()
                MossLayer.prewarm()
                ButterflyLayer.prewarm()
                SealArt.prewarm()
                for kind in BrushKind.presets {
                    _ = UIImage(named: "Brush-\(kind.id)")?.preparingForDisplay()
                    _ = UIImage(named: "Brush-\(kind.id)-ink")?.preparingForDisplay()
                }
                _ = UIImage(named: "Eraser")?.preparingForDisplay()
            }.value
            if UIApplication.shared.applicationState == .active, shouldPoolVessels() {
                InkstonePool.prewarm()
            }
        }
    }
}
