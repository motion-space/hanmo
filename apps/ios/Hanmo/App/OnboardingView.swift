import CoreMotion
import SwiftUI

/// The first thing a new user sees: "Hanmo" written across a bare page with a brush, begun
/// close up and drawn back from as it goes, the word kept in the middle of the screen all the
/// while. When it is written the sample works come up in grey across the top, behind a rise of
/// the page's own colour, with a line about the app and the way on along the foot. Starting leads on to the
/// desk, to choose what it is made of, then to a sheet on that desk to try the brush and the
/// seal on, and then to that sheet being written again, to be watched and shared. Those are its
/// four steps, the last of them only where there is something to watch; after them someone who has not bought 翰墨 Pro is shown
/// what it is, and from there it is into the app.
///
/// The page is white by day, written on in black, and black in the dark theme, written on in white.
struct OnboardingView: View {
    /// Told whether the page that is up is a bare one, or the desk itself: the clock and battery
    /// go by the bar of the home underneath, which is as light as the desk is.
    let onBare: (Bool) -> Void
    /// Told when the home underneath is to be made ready: it is about to be uncovered.
    let onHome: () -> Void
    let done: () -> Void

    /// The last of the sheet is done with, and the home is being made ready.
    @State private var homing = false
    /// The sample works have come up behind the word: before it is all written.
    @State private var walled = false
    /// The word is written, and the seal is coming down under it.
    @State private var stamping = false
    /// The seal has left its print.
    @State private var printed = false
    /// The word is written and sealed: the line about the app and the way on come up.
    @State private var shown = false
    /// The window's safe area, read as the page comes up and whenever its size changes: never
    /// while the page is being worked out, which asks the window to lay itself out in the
    /// middle of that.
    @State private var safe = EdgeInsets()
    /// The pages, in the order they are come to.
    private enum Page: Int {
        /// The word being written.
        case word
        /// What the desk is made of.
        case desk
        /// A sheet to try the brush and the seal on.
        case trial
        /// What was written there, written again.
        case replay
        /// What Pro is, with a way past it: no step of the welcome's own.
        case pro

        /// The desk itself is what is seen.
        var onDesk: Bool { self == .desk || self == .trial }
    }
    @State private var page = Page.word
    /// What takes the things on the desk over from that page to the next.
    @StateObject private var stage = CrossingStage()
    /// They have been taken over, and lie on the page they went to.
    @State private var landed = false
    /// On the way back to the desk's page, which is not to be seen before its things are there.
    @State private var returning = false
    /// The page after the desk's is up already, unseen under it.
    @State private var under = false
    /// What was written on the sheet, from when that is left until it is in the library.
    @State private var written: OnboardingTrial.Written?
    /// The desk's page has been left, or is about to be.
    @State private var setting = false
    /// The last page has come up: it follows the one before it out by a moment.
    @State private var offered = false
    /// The stone is over its place, about to be pressed.
    @State private var hovering = false
    /// The sample works' thumbnails, put together off to one side: not needed until the
    /// word is written.
    @State private var strip: UIImage?
    /// The first page has been left, or is being: what stands on it goes.
    private var away: Bool { page != .word }
    @State private var leaving = false
    /// One page is being taken up off the next: a picture of it as it was, and the corner
    /// it is taken up by.
    @State private var peel: (page: UIImage, corner: Int)?
    /// The hinge part way open.
    @State private var bent = false
    /// The size the page was last laid out at, for those who ask later.
    @State private var laid = Laid()
    @State private var fitting: Task<Void, Never>?
    private final class Laid { var size = CGSize.zero }
    @EnvironmentObject private var pro: ProStore
    @EnvironmentObject private var store: ArtworkStore
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme

    static let ink = Color(red: 0.035, green: 0.035, blue: 0.04)
    /// The bare page, by day and by night; what is filled on it, and what is written on that.
    static let ground = tone(.white, .black)
    static let fill = tone(UIColor(ink), UIColor(white: 0.96, alpha: 1))
    static let onFill = tone(.white, UIColor(ink))
    /// What lies over the desk, the choices and the marks of the way through.
    static let panel = tone(.white, UIColor(red: 0.11, green: 0.11, blue: 0.118, alpha: 1))

    private static func tone(_ day: UIColor, _ night: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? night : day })
    }

    /// How far down the marks of the way through are: in the middle of the bar the last step has
    /// across the top. On an iPhone Duo that bar is a column down the side, and they lie higher.
    static func marks(_ safe: EdgeInsets) -> CGFloat {
        max(safe.top, 20) + (Device.isPhone && safe.trailing > 0 ? 16 : 22)
    }

    /// A tall, narrow phone held upright: not an iPhone Duo, open or shut.
    static func isTall(_ size: CGSize) -> Bool { Device.isPhone && size.height > size.width * 1.7 }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            // Bent open like a book, every page of two sides has them meet at the crease.
            let crease = bent && Device.isPhone && size.width > size.height ? size.width / 2 : nil
            ZStack {
                Self.ground

                opening(size: size)

                Group {
                    VStack(spacing: 22) {
                        Text("蘸墨、落笔、风干，如在案前")
                            .font(.system(size: 16, design: .serif))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button(action: start) {
                            Text("开始书写")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Self.onFill)
                                .frame(minWidth: 220, minHeight: 54)
                                .padding(.horizontal, 28)
                                .background(Capsule().fill(Self.fill))
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, max(safe.bottom, 20) + 27)
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 14)
                    .allowsHitTesting(shown)
                }
                // The first page draws back and goes out of focus as it leaves, and the second
                // comes up into its place from just below: one handing over to the other, rather
                // than two pages fading through each other where they stand.
                .opacity(away ? 0 : 1)
                .scaleEffect(away ? 0.94 : 1)
                .blur(radius: away ? 10 : 0)
                .offset(y: away ? -size.height * 0.05 : 0)
                .allowsHitTesting(!away)

                onDesk
                Crossing(stage: stage).allowsHitTesting(false).zIndex(2)
                replay
                what(size)

                // Where one is on the way through, over each of its four steps.
                StepDots(count: 4, at: min(page.rawValue, 3), back: back)
                    // Not across the crease, but over the side that is looked at.
                    .position(x: page == .word ? size.width / 2 : (crease ?? size.width) / 2, y: Self.marks(safe))
                    .opacity(shown && page != .pro ? 1 : 0)
                    .accessibilityHidden(page == .pro || peel != nil)
                    .allowsHitTesting(page != .word && page != .pro && peel == nil)
                    .zIndex(4)
            }
            // On a tall, narrow phone the tray is rounder, nearer to the screen's own corners.
            .environment(\.trayCorner, Self.isTall(size) ? 30 : TraySurface.radius)
            .environment(\.crease, crease)
            .frame(width: size.width, height: size.height)
            .animation(still ? nil : .spring(duration: 0.45, bounce: 0), value: crease)
            .background { HingeReader(partlyOpen: $bent).allowsHitTesting(false) }
            .onChanged(of: crease) { _ in
                if stage.flying {
                    if stage.goingBack || returning { returned() } else { landed = true; setting = false }
                }
                stage.clear()
            }
            .onChanged(of: size) { now in
                safe = Self.safeArea()
                if stage.flying {
                    if stage.goingBack || returning { returned() } else { landed = true; setting = false }
                }
                // What it keeps for going back lies where things were before the change.
                stage.clear()
                laid.size = now
                fitting?.cancel()
                fitting = Task {
                    Self.fit(laid.size)
                    for delay in [0.1, 0.2, 0.3] {
                        try? await Task.sleep(for: .seconds(delay))
                        guard !Task.isCancelled, !leaving else { return }
                        Self.fit(laid.size)
                    }
                    // Unfolded or turned, the window has its new safe area only once it has settled.
                    safe = Self.safeArea()
                }
            }
        }
        .ignoresSafeArea()
        // The status bar is left alone. Hidden for this page, it comes back as the page goes,
        // and the gallery underneath, laid out without it, drops by its height as it is shown.
        // Faded out as one picture. Left to itself the fade is given to every layer on its
        // own, and the works show through the cover that is meant to be thinning them.
        .compositingGroup()
        .opacity(leaving ? 0 : 1)
        .overlay {
            if let peel {
                PagePeel(page: peel.page, corner: peel.corner, night: scheme == .dark)
                    .ignoresSafeArea()
            }
        }
        .task {
            guard strip == nil else { return }
            strip = await Task.detached(priority: .utility) {
                // And the seal's print, while about it.
                _ = HeroStamp.print
                return SampleWall.strip()
            }.value
        }
        .onChanged(of: page) { onBare(!$0.onDesk) }
        // The swatches of the page that follows are drawn while this one is looked at, and not
        // while the word is being written.
        .onChanged(of: shown) { if $0 { DeskWarmup.start(shouldPoolVessels: { false }) } }
        .onDisappear {
            fitting?.cancel()
            fitting = nil
            stage.clear()
            stage.tools = nil
        }
        .onAppear {
            safe = Self.safeArea()
            onBare(true)
            // The rest of the page waits for the word, which says when it is written.
            if still {
                printed = HeroStamp.print != nil
                withAnimation(.easeOut(duration: 0.3).delay(0.1)) {
                    walled = true
                    shown = true
                }
            }
        }
    }

    /// The two pages on the desk: the choosing of it, and the sheet.
    @ViewBuilder
    private var onDesk: some View {
        // Under the desk's page: it is laid out and drawn there already, for what is on the desk to
        // go straight to its places on it.
        if page == .trial || page == .replay || under {
            OnboardingTrial(safe: safe, stage: stage, up: page == .trial, landed: landed, next: watch)
                .environment(\.vesselPaused, page != .trial)
                .allowsHitTesting(landed && page == .trial && written == nil && peel == nil)
                // Kept, with what is written on it, for as long as one goes back and forth.
                .opacity(page == .word || page == .replay ? 0 : 1)
                .accessibilityHidden(page != .trial || peel != nil)
                .transition(.opacity)
        }

        // Kept under the sheet's page too, as it was left, to be gone back to. Unmounted once
        // replay begins so its warmed swatch panels do not sit in memory alongside PlaybackView.
        if page == .desk || page == .trial {
            OnboardingDesk(safe: safe, stage: stage, next: write)
                .environment(\.vesselPaused, page != .desk)
                .opacity(page == .desk && !returning ? 1 : 0)
                .allowsHitTesting(page == .desk && !setting && !stage.flying && peel == nil)
                .accessibilityHidden(page != .desk || peel != nil)
                .transition(.opacity)
                // Told outright, as what is over it is too: a page on its way out is
                // otherwise put under the one it uncovers, and is gone at once.
                .zIndex(1)
        }
    }

    /// What Pro is, and the way past that.
    @ViewBuilder
    private func what(_ size: CGSize) -> some View {
        if page == .pro {
            PaywallView(notNow: leave)
                // Clear of the marks and the way past, which lie across the top: where
                // the screen is too short to keep the page in the middle, as on the
                // outside of a Duo, its heading would otherwise run under them.
                .padding(.top, max(safe.top, 20) + 34)
                .padding(.bottom, safe.bottom)
                .opacity(offered ? 1 : 0)
                .scaleEffect(offered ? 1 : 0.97)
                .offset(y: offered ? 0 : size.height * 0.06)
                .allowsHitTesting(offered && peel == nil)
                .accessibilityHidden(page != .pro || peel != nil)
                .zIndex(3)
        }

        // The way past what Pro is, in the corner of the screen.
        if page == .pro {
            Button(action: leave) {
                Text("跳过")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .position(x: size.width - max(safe.trailing, 8) - 40,
                      y: max(safe.top, 20) + 30)
            .opacity(offered ? 1 : 0)
            .allowsHitTesting(offered && peel == nil)
            .accessibilityHidden(page != .pro || peel != nil)
            .zIndex(4)
        }
    }

    /// What was written, written again. Made ready under the sheet's page before it is gone over to.
    @ViewBuilder
    private var replay: some View {
        if let written, let recording = written.export.recording, page == .trial || page == .replay {
            let step = ShareStep(marks: Self.marks(safe) + 22, up: page == .replay && peel == nil, ready: turnToReplay, next: offer)
            PlaybackView(artwork: written.artwork, recording: recording, step: step) {
                TrayThings(trial: OnboardingTrial.fresh(written.ink), ink: written.ink, load: written.load, paste: written.paste, paper: written.artwork.paper)
            }
            .opacity(page == .replay ? 1 : 0)
            .allowsHitTesting(page == .replay && peel == nil)
            .accessibilityHidden(page != .replay || peel != nil)
        }
    }

    /// The page itself: the sample works in grey
    /// across the top behind a rise of the page's colour, the word, and the seal's print under the end of
    /// it. Over that, and no part of the picture, the stone while it is being set.
    private func opening(size: CGSize) -> some View {
        // The top of the rise, where it is half way to solid, and how soft its edge is.
        let crest = size.height * 0.27
        let soft = size.height * 0.34
        let radius0 = max(size.width, size.height) * 1.25
        let seal = HeroWriting.place(HeroGlyphs.word.seal, in: size)
        let height = 0.92 * seal.scale
        let ground = Self.ground, night = scheme == .dark
        return ZStack {
            do {
                ZStack {
                    ground
                    // Come up from a little larger, its columns settling one after another.
                    SampleWall(strip: strip, settled: walled)
                        .scaleEffect(walled ? 1 : 1.14)
                        // In grey: they are a ground for the word, not something to look at.
                        // Lifted too: without their colour the red and gold sheets go dark.
                        .saturation(0)
                        .brightness(0.1)
                        // White on black by night, as the word is: their paper would glare.
                        .modifier(Inverted(on: night))
                    // Thinned with the page's colour: they are behind the page, not on it.
                    ground.opacity(night ? 0.6 : 0.5)
                    // Eased at both ends, not a straight ramp: a ramp's two corners read as lines.
                    RadialGradient(stops: [.init(color: ground, location: 0)] + (0...8).map { i in
                                       let t = CGFloat(i) / 8
                                       return .init(color: ground.opacity(1 - t * t * (3 - 2 * t)),
                                                    location: (radius0 - soft * (1 - t)) / radius0)
                                   },
                                   center: UnitPoint(x: 0.5, y: (crest + radius0 - soft / 2) / max(size.height, 1)),
                                   startRadius: 0, endRadius: radius0)
                    // The works are shown and hidden by a cover over the lot. Fading the
                    // stack itself fades each layer of it on its own, the colour that thins the
                    // works with them, and for a moment the works stand there at full strength.
                    ground.opacity(walled && !away ? 0 : 1)
                        .animation(.easeInOut(duration: 0.6), value: away)

                    Group {
                        HeroWriting(size: size, still: still, night: night, left: away, early: {
                            withAnimation(.easeOut(duration: 1.5)) { walled = true }
                        }, written: {
                            // Sealed, and then the rest; or the rest at once, where there is no seal.
                            if HeroStamp.possible { stamping = true } else { withAnimation(.easeOut(duration: 0.8)) { shown = true } }
                        })
                        if let print = HeroStamp.print {
                            // What the stone throws on the page while it is held over it.
                            RoundedRectangle(cornerRadius: height * 0.08)
                                .fill(.black.opacity(0.3))
                                .frame(width: height * print.aspect, height: height)
                                .scaleEffect(hovering ? 1.12 : 1.5)
                                .blur(radius: hovering ? height * 0.12 : height * 0.3)
                                .position(x: seal.at.x + height * 0.05, y: seal.at.y + height * 0.14)
                                .opacity(hovering && !printed ? 1 : 0)
                            Image(decorative: print.image, scale: 1)
                                .resizable()
                                .frame(width: height * print.aspect, height: height)
                                .position(seal.at)
                                .opacity(printed ? 1 : 0)
                        }
                    }
                    // The first page draws back and goes out of focus as it leaves, and the second
                    // comes up into its place from just below: one handing over to the other,
                    // rather than two pages fading through each other where they stand.
                    .opacity(away ? 0 : 1)
                    .scaleEffect(away ? 0.94 : 1)
                    .blur(radius: away ? 10 : 0)
                    .offset(y: away ? -size.height * 0.05 : 0)
                }
                // No bigger than the screen: the columns of works run on below it.
                .frame(width: size.width, height: size.height)
                .clipped()
            }

            if stamping {
                HeroStamp(at: seal.at, height: height, near: {
                    withAnimation(.easeOut(duration: 0.3)) { hovering = true }
                }, struck: {
                    printed = true
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                }, done: {
                    // The stone is gone: the line about the app and the way on.
                    stamping = false
                    withAnimation(.easeOut(duration: 0.8)) { shown = true }
                })
            }
        }
        .allowsHitTesting(false)
    }

    private func start() {
        guard shown, !away, !leaving else { return }
        let took = turn { page = .desk }
        DispatchQueue.main.asyncAfter(deadline: .now() + took + 0.3) {
            if page == .desk { under = true }
        }
    }

    /// From the desk to a sheet on it. It is the same desk: no page is turned, the felt, the
    /// sheet and the tray go from where they lie to where they are written at.
    private func write() {
        guard page == .desk, !setting, !stage.flying, peel == nil, !leaving else { return }
        guard !still else { return fadeOver() }
        setting = true
        // Where it is not up yet, long enough for it to be drawn, still covered by this one.
        let wait = under ? 0 : 0.5
        under = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard page == .desk, !leaving, setting else { return }
            guard stage.cover() else { return fadeOver() }
            stage.fly { landed = true }
            // The pages change places under it once it is on its way.
            DispatchQueue.main.async {
                guard page == .desk, !leaving else { return }
                page = .trial
            }
        }
    }

    /// Without the things going over: where motion is kept down, or they cannot.
    private func fadeOver() {
        setting = true
        // It lies there finished before the one over it goes.
        let wait = under ? 0.05 : 0.5
        under = true
        landed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard page == .desk, !leaving else { return }
            withAnimation(.easeInOut(duration: 0.3)) { page = .trial }
        }
    }

    /// To the step before, never past where one is: from the sheet everything goes back to where
    /// it was set out, and any other page is taken up off the one before it.
    private func back() {
        guard peel == nil, !leaving, !setting || page != .desk, !stage.flying else { return }
        switch page {
        case .trial where landed && written == nil:
            setting = true
            if !still, stage.back(covered: { landed = false }, there: returned) {
                returning = true
                page = .desk
            } else {
                withAnimation(.easeInOut(duration: 0.3)) { page = .desk }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { returned() }
            }
        case .desk:
            turn { page = .word }
        case .replay:
            turn {
                page = .trial
                written = nil
            }
        default:
            break
        }
    }

    private func returned() {
        returning = false
        landed = false
        setting = false
    }

    /// From the sheet to its being written again, once that can be seen. A sheet left blank, or
    /// with nothing but a seal on it, has nothing to watch.
    private func watch(_ sheet: OnboardingTrial.Written?) {
        guard page == .trial, peel == nil, !leaving, written == nil else { return }
        written = sheet
        guard sheet?.export.recording?.isReplayable == true else { return offer() }
    }

    private func turnToReplay() {
        guard page == .trial, written != nil, !leaving else { return }
        // A moment for it to be drawn under this one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard page == .trial, written != nil else { return }
            stage.clear()
            turn { page = .replay }
        }
    }

    /// Past the sheet: what was written on it is the first work in the library. Someone who has
    /// Pro already goes straight in; anyone else is shown what it is first.
    private func offer() {
        guard page == .trial || page == .replay, peel == nil, !leaving, !homing else { return }
        written?.keep(in: store)
        under = false
        stage.clear()
        stage.tools = nil
        homing = true
        if pro.isPro {
            // A moment for the home to be drawn under this one.
            onHome()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: leave)
        } else {
            let took = turn {
                page = .pro
                written = nil
                offered = true
            }
            // Once the sheet's page is gone, and what it was drawn with.
            DispatchQueue.main.asyncAfter(deadline: .now() + took, execute: onHome)
        }
    }

    private func leave() {
        guard !leaving else { return }
        // Ensure the gallery is released even if Skip is tapped before the post-peel timer fires
        // (e.g. under Reduce Motion, where `peel` is nil immediately).
        onHome()
        fitting?.cancel()
        fitting = nil
        onBare(false)
        let took = turn { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + took, execute: done)
    }

    /// From one page to the next: the page that is up is taken off the next like a sheet of
    /// paper, by a corner, any of the four. What is taken up is a picture of the page as it
    /// stood, and the next is already in its place underneath. Says how long it takes.
    @discardableResult
    private func turn(_ change: @escaping () -> Void) -> Double {
        guard peel == nil else { return 0 }
        guard !still, let page = Self.picture() else {
            withAnimation(.easeInOut(duration: 0.3), change)
            return 0.3
        }
        peel = (page, Int.random(in: 0..<4))
        change()
        DispatchQueue.main.asyncAfter(deadline: .now() + PagePeel.takes) { peel = nil }
        return PagePeel.takes
    }

    /// The window as it stands, as a picture.
    private static func picture() -> UIImage? {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            guard let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first else { continue }
            let format = UIGraphicsImageRendererFormat()
            format.scale = min(window.screen.scale, 2)
            format.opaque = true
            return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
        }
        return nil
    }

    /// The window's safe area. The page is laid over the whole screen from above, and is told
    /// of no safe area itself.
    private static func safeArea() -> EdgeInsets {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            guard let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first else { continue }
            let i = window.safeAreaInsets
            return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
        }
        return EdgeInsets()
    }

    /// An iPhone Duo folded shut while the app was started open gives the window its new size, but
    /// everything in it is left laid out at the old one less its safe area, until something
    /// about that area changes. So where the two differ it is changed, and put back.
    private static func fit(_ laid: CGSize) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            guard let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first,
                  let root = window.rootViewController, let view = root.view,
                  abs(view.bounds.width - laid.width) > 1 || abs(view.bounds.height - laid.height) > 1 else { continue }
            let own = root.additionalSafeAreaInsets
            root.additionalSafeAreaInsets.top = own.top + 1
            view.layoutIfNeeded()
            root.additionalSafeAreaInsets = own
        }
    }

    /// Where it is kept that the welcome has been seen through. Raise the number when the welcome
    /// is made anew and everyone should see it again, those who saw the last one too; that one
    /// was kept under "onboarded".
    static let seenKey = "onboarded.v2"

    /// Whether this launch starts with the welcome: for anyone who has not been through it,
    /// someone who had the app before there was one as much as someone new to it. Worked out
    /// once, at launch.
    static let wanted: Bool = {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-onboarding") { return true }
        if args.contains("-openDesk") { return false }
        return !UserDefaults.standard.bool(forKey: seenKey)
    }()
}

private struct Inverted: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.colorInvert() } else { content }
    }
}

/// How far through the welcome one is: a mark for every page, the one being looked at drawn
/// out long. Drawn to the right, as a page is to go back, it gives way to the mark before it and
/// the welcome goes a step back; the other way it only gives a little.
private struct StepDots: View {
    let count: Int
    let at: Int
    let back: () -> Void
    /// How far the long mark has been pulled: 1 is all the way to the one before, and a little
    /// under nothing is against its stop the other way.
    @GestureState private var pull: CGFloat = 0

    var body: some View {
        Marks(count: count, at: at, pull: pull)
            .frame(width: CGFloat(count) * 12 + 8, height: 6)
            // On a ground of its own: the first page has the sample works behind it up here.
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(OnboardingView.panel.opacity(0.82)))
            // More to take hold of than is seen.
            .padding(12)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .updating($pull) { drag, state, _ in
                    guard at > 0 else { return }
                    let x = drag.translation.width
                    let now = x > 0 ? min(1, x / 44) : max(-0.2, x / 200)
                    if (now > 0.5) != (state > 0.5) { UISelectionFeedbackGenerator().selectionChanged() }
                    state = now
                }
                .onEnded { drag in
                    guard at > 0 else { return }
                    let x = drag.translation.width
                    let now = x > 0 ? min(1, x / 44) : max(-0.2, x / 200)
                    if now > 0.5 || (now > 0 && drag.predictedEndTranslation.width > 60) { back() }
                })
            .accessibilityElement()
            .accessibilityValue(Text(verbatim: "\(at + 1) / \(count)"))
            .accessibilityAdjustableAction { if $0 == .decrement { back() } }
    }

    /// Moved by the system, as everything else is that moves while the page is changed.
    private struct Marks: UIViewRepresentable {
        let count: Int
        let at: Int
        let pull: CGFloat

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            for _ in 0..<count {
                let mark = UIView()
                mark.backgroundColor = UIColor(OnboardingView.fill)
                mark.layer.cornerRadius = 3
                view.addSubview(mark)
            }
            lay(view)
            return view
        }

        func updateUIView(_ view: UIView, context: Context) {
            // Under the finger as it goes, and by itself once let go.
            if pull != 0 { lay(view) } else { UIView.animate(springDuration: 0.45, bounce: 0.15) { lay(view) } }
        }

        private func lay(_ view: UIView) {
            let part = max(0, pull)
            var x: CGFloat = min(0, pull) * -15
            for (i, mark) in view.subviews.enumerated() {
                // How much of the long mark this one is.
                let long: CGFloat = i == at ? 1 - part : i == at - 1 ? part : 0
                let wide = 6 + 14 * long
                mark.frame = CGRect(x: x, y: 0, width: wide, height: 6)
                mark.alpha = 0.16 + 0.69 * long
                x += wide + 6
            }
        }
    }
}

/// "Hanmo" being written, as `HeroScript` has it. It is begun close up, the first stroke of
/// the H filling the screen, and drawn back from as the brush goes on, so that the whole word
/// is there at its proper size as the last stroke ends; and whatever is written so far is
/// kept in the middle of the screen, the page sliding under the brush.
private struct HeroWriting: View {
    let size: CGSize
    let still: Bool
    /// Written in white, on a black page.
    let night: Bool
    /// The page is no longer looked at: the ink that is still running is let be.
    let left: Bool
    /// The word is getting on for half written, and the page has been drawn back from.
    let early: () -> Void
    /// The word is written.
    let written: () -> Void
    @State private var kept = HeroScript.Kept()
    @State private var clock = Clock()
    @State private var runs = HeroScript.Runs()
    @State private var gravity = HeroGravity()
    @State private var done = false

    /// The writing's own time. It goes on by what each frame took and no more than a frame
    /// should: while the app is starting a frame can be most of a second late, and by the
    /// wall's clock the first stroke would be over before it was ever seen.
    private final class Clock {
        private var last: Date?
        /// A wait before the brush comes down: the page is drawn from the moment the app is
        /// started, but for most of a second the system is still showing its own picture of
        /// the app coming forward, over whatever is drawn.
        private(set) var time = -1.0
        /// How much the last frame added to it.
        private(set) var step = 0.0
        var told = false
        var toldEarly = false

        func tick(_ date: Date) -> Double {
            step = last.map { min(1.0 / 30, max(0, date.timeIntervalSince($0))) } ?? 0
            time += step
            last = date
            return time
        }
    }

    /// Where a point of the writing is on the screen once the word is written, and how many
    /// points of the screen one of its measures is there.
    static func place(_ point: CGPoint, in size: CGSize) -> (at: CGPoint, scale: CGFloat) {
        let view = Track.over(size).view(at: .infinity)
        return (CGPoint(x: size.width / 2 + (point.x - view.middle.x) * view.scale,
                        y: size.height * 0.46 + (point.y - view.middle.y) * view.scale), view.scale)
    }

    private static let script = HeroScript.shared
    /// How many times its proper size the writing is begun at.
    private static let close: CGFloat = 6

    var body: some View {
        let track = Track.over(size)
        TimelineView(.animation(paused: done || still || left)) { line in
            let time = still ? .infinity : clock.tick(line.date)
            let _ = tell(time)
            // The ink that runs, runs down the page as it is held.
            let _ = still ? () : Self.script.run(runs, to: time, by: clock.step, down: gravity.down)
            let view = track.view(at: time)
            Canvas(rendersAsynchronously: false) { context, size in
                context.withCGContext { cg in
                    cg.translateBy(x: size.width / 2, y: size.height * 0.46)
                    cg.scaleBy(x: view.scale, y: view.scale)
                    cg.translateBy(x: -view.middle.x, y: -view.middle.y)
                    Self.script.draw(in: cg, at: time, color: (0.035, 0.035, 0.04), keeping: kept, runs: still ? nil : runs)
                }
            }
            // Ink on paper is made of the flat drawing: cockled, grainy, shining where wet.
            .layerEffect(ShaderLibrary.heroInk(.float2(size.width / 2, size.height * 0.46), .float(view.scale),
                                               .float2(view.middle.x, view.middle.y), .float(night ? 1 : 0)),
                         maxSampleOffset: CGSize(width: 24, height: 24))
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: HeroGlyphs.word.name))
        .accessibilityAddTraits(.isHeader)
        .allowsHitTesting(false)
        .onAppear { if !still { gravity.start() } }
        .onDisappear { gravity.stop() }
        .onChanged(of: done || left) { if $0 { gravity.stop() } }
    }

    /// Says when the word is written, and stops the page being drawn again once the last of
    /// the ink has stopped running. Not while the page is being worked out.
    private func tell(_ time: Double) {
        if time >= Self.script.duration * 0.42, !clock.toldEarly, time.isFinite {
            clock.toldEarly = true
            DispatchQueue.main.async(execute: early)
        }
        if time >= Self.script.duration + 0.15, !clock.told, time.isFinite {
            clock.told = true
            DispatchQueue.main.async(execute: written)
        }
        // On a page lying flat the ink only creeps: it is not waited for for ever.
        if runs.finished || time >= Self.script.settles * 4, !done, time.isFinite {
            DispatchQueue.main.async { done = true }
        }
    }

    /// Where the page is looked at from, moment by moment: worked out once for a size of
    /// screen, and smoothed, since what is written grows by jumps where the brush is lifted
    /// and set down somewhere else.
    private final class Track {
        private var scales: [CGFloat] = []
        private var middles: [CGPoint] = []
        private static let rate = 120.0
        private static var made: [String: Track] = [:]

        static func over(_ size: CGSize) -> Track {
            let key = "\(Int(size.width))x\(Int(size.height))"
            if let track = made[key] { return track }
            let track = Track(size)
            made = [key: track]
            return track
        }

        private init(_ size: CGSize) {
            let script = HeroWriting.script
            guard let whole = script.written.last, size.width > 1, size.height > 1 else { return }
            // The word at its proper size: most of the way across a narrow screen, no wider
            // than is comfortable on a broad one.
            let proper = min(0.8 * size.width / whole.width, 0.3 * size.height / whole.height, HeroGlyphs.word.most)
            let count = Int((script.duration + 2.2) * Self.rate)
            var scales = [CGFloat](repeating: proper, count: count)
            var middles = [CGPoint](repeating: CGPoint(x: whole.midX, y: whole.midY), count: count)
            for n in 0..<count {
                let time = Double(n) / Self.rate
                guard time < script.duration else { continue }
                let box = script.written[max(0, min(script.written.count - 1, script.reached(at: time) - 1))]
                let part = CGFloat(time / script.duration)
                // Drawn back from steadily, and never so close that what is written runs off.
                // Quickly: it is nearly at its proper size well before the word is half written.
                let near = proper * (1 + (HeroWriting.close - 1) * pow(1 - min(1, part / CGFloat(HeroScript.drawnBack)), 2.6))
                let fits = min(0.7 * size.width / max(box.width, 0.01), 0.46 * size.height / max(box.height, 0.01))
                scales[n] = pow(pow(near, -4) + pow(fits, -4), -0.25)
                middles[n] = CGPoint(x: box.midX, y: box.midY)
            }
            // Smoothed forwards and then back, which leaves it in step with the brush, and
            // heavily: the page glides under the brush and never follows its turns.
            let keep = CGFloat(exp(-1 / (Self.rate * 0.3)))
            func smooth(_ values: inout [CGFloat]) {
                for n in 1..<values.count { values[n] = values[n - 1] * keep + values[n] * (1 - keep) }
                for n in stride(from: values.count - 2, through: 0, by: -1) { values[n] = values[n + 1] * keep + values[n] * (1 - keep) }
            }
            var logs = scales.map { log($0) }, xs = middles.map(\.x), ys = middles.map(\.y)
            for _ in 0..<2 {
                smooth(&logs)
                smooth(&xs)
                smooth(&ys)
            }
            self.scales = logs.map { exp($0) }
            self.middles = zip(xs, ys).map { CGPoint(x: $0, y: $1) }
        }

        func view(at time: Double) -> (scale: CGFloat, middle: CGPoint) {
            guard let last = scales.indices.last else { return (1, .zero) }
            let at = max(0, time) * Self.rate
            guard at < Double(last) else { return (scales[last], middles[last]) }
            let n = Int(at), f = CGFloat(at - Double(n))
            return (scales[n] + (scales[n + 1] - scales[n]) * f,
                    CGPoint(x: middles[n].x + (middles[n + 1].x - middles[n].x) * f, y: middles[n].y + (middles[n + 1].y - middles[n].y) * f))
        }
    }
}

/// The sample works in columns, each starting somewhere else in the set so neighbours never
/// line up. Nothing in it moves.
private struct SampleWall: View {
    /// The samples' thumbnails as one picture. Handed in, not loaded here: under a layer
    /// effect a view is only drawn, and nothing it would do on appearing is done.
    let strip: UIImage?
    /// The columns are where they belong. Before that each is some way above it, one more
    /// than the next, so that as they come down they pass each other.
    let settled: Bool

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 14
            let count = max(3, Int(geo.size.width / 190))
            let width = (geo.size.width - gap * CGFloat(count - 1)) / CGFloat(count)
            HStack(alignment: .top, spacing: gap) {
                ForEach(0..<count, id: \.self) { c in
                    if let strip {
                        let round = width * strip.size.height / max(strip.size.width, 1)
                        let lead = (CGFloat(c) * 0.37).truncatingRemainder(dividingBy: 1)
                        VStack(spacing: 0) {
                            ForEach(0..<(2 + Int(geo.size.height / max(round, 1))), id: \.self) { _ in
                                Image(uiImage: strip).resizable().frame(width: width, height: round)
                            }
                        }
                        .offset(y: -lead * round - (settled ? 0 : 36 + 90 * (CGFloat(c) * 0.618).truncatingRemainder(dividingBy: 1)))
                        .frame(width: width, height: geo.size.height, alignment: .top)
                        .clipped()
                    } else {
                        Color.clear.frame(width: width)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// The thumbnails the samples were baked with, one under the other with their corners
    /// rounded, drawn once into a single picture. They come straight from the app: the library
    /// need not have been set up yet.
    nonisolated static func strip() -> UIImage? {
        guard let samples = Bundle.main.url(forResource: "SampleWorks", withExtension: nil) else { return nil }
        let dirs = (try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []
        let pictures = dirs.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { dir -> UIImage? in
            guard let image = UIImage(contentsOfFile: dir.appendingPathComponent("thumb.jpg").path),
                  image.size.width > 0, image.size.height > 0 else { return nil }
            return image
        }
        guard !pictures.isEmpty else { return nil }
        // As wide as a column is on the widest screens, so it is only ever scaled down.
        let width: CGFloat = 220, gap: CGFloat = 14
        let heights = pictures.map { (width * $0.size.height / $0.size.width).rounded() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        let size = CGSize(width: width, height: heights.reduce(0) { $0 + $1 + gap })
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            var y: CGFloat = 0
            for (picture, height) in zip(pictures, heights) {
                let rect = CGRect(x: 0, y: y, width: width, height: height)
                context.cgContext.saveGState()
                UIBezierPath(roundedRect: rect, cornerRadius: 7).addClip()
                picture.draw(in: rect)
                context.cgContext.restoreGState()
                y += height + gap
            }
        }
    }
}

/// Which way is down on the screen, from how the device is held.
private final class HeroGravity {
    private let manager = CMMotionManager()
    /// x to the right and y to the top, in g: of the screen as it is turned, or before iOS 27 of
    /// the device. Nothing until told.
    private var pull: SIMD2<Double>?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.followScreen()
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            self?.pull = SIMD2(motion.gravity.x, motion.gravity.y)
        }
    }

    func stop() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
    }

    /// On the screen as it is turned: x to the right, y down.
    var down: CGPoint {
        // Down the page, where there is nothing to tell how it is held.
        guard let pull else { return CGPoint(x: 0, y: 1) }
        if CMMotionManager.followsScreen { return CGPoint(x: pull.x, y: -pull.y) }
        var turned = UIInterfaceOrientation.portrait
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            turned = scene.interfaceOrientation
            break
        }
        switch turned {
        case .portraitUpsideDown: return CGPoint(x: -pull.x, y: pull.y)
        case .landscapeRight: return CGPoint(x: -pull.y, y: -pull.x)
        case .landscapeLeft: return CGPoint(x: pull.y, y: pull.x)
        default: return CGPoint(x: pull.x, y: -pull.y)
        }
    }
}

/// A picture of a page, taken up off what is under it by a corner and rolled away across it.
private struct PagePeel: View {
    let page: UIImage
    /// 0 top left, 1 top right, 2 bottom left, 3 bottom right.
    let corner: Int
    /// Its back is dark, as its face is.
    let night: Bool
    @State private var began = Date()

    static let takes = 1.05

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            TimelineView(.animation) { line in
                let t = min(1, max(0, line.date.timeIntervalSince(began) / Self.takes))
                // Slow to come away, then quicker, and easing off as it goes over the edge.
                let progress = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
                Rectangle()
                    .fill(night ? Color(red: 0.2, green: 0.2, blue: 0.21) : Color(red: 0.972, green: 0.966, blue: 0.952))
                    .frame(width: size.width, height: size.height)
                    .colorEffect(ShaderLibrary.pagePeel(.float2(size.width, size.height),
                                                        .float2(corner % 2 == 0 ? 0 : size.width, corner < 2 ? 0 : size.height),
                                                        .float(progress), .image(Image(uiImage: page))))
            }
        }
        .contentShape(Rectangle())
        .onAppear { began = Date() }
    }
}
