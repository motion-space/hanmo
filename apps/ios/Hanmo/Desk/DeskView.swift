import SwiftUI

/// The writing desk seen from above: felt and paper on the left, the four treasures on the right.
struct DeskView: View {
    @EnvironmentObject private var store: ArtworkStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var artwork: Artwork
    /// The desk has faded in and is all there, and not yet on its way out.
    var shown = true
    /// Whether the live sheet itself is uncovered (hidden while the hero sheet is in flight).
    var sheetShown = true
    /// Where the canvas sits on screen, for the zoom out of and back into the gallery.
    /// Also the width over the height of the sheet now on the desk: the dock stands where that
    /// leaves the sheet most room, so where the canvas is goes with the sheet's shape.
    var onCanvasFrame: (CGRect, CGFloat) -> Void = { _, _ in }
    /// The work's ink is on the sheet: the desk is as it was left.
    var onLaid: () -> Void = {}
    let onClose: () -> Void

    @StateObject private var session = DeskSession()
    @CurrentDesk private var desk
    /// The system's own appearance: inside the desk the scheme follows the desk instead.
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @StateObject private var canvas = CanvasController()

    private enum Panel: Identifiable {
        case brush, ink, paper, desk, eraser, copybook, effects, seal
        var id: Self { self }
    }
    @State private var panel: Panel?
    /// 印章: a seal is in the hand, and the paste box and its face stand on the dock
    /// where the inkstone and the water bowl were.
    @State private var sealing = false
    @StateObject private var sealHand = SealHand()
    /// 制印: the sheet a seal of one's own is cut on.
    @State private var makingSeal = false
    @State private var wantsSealMaker = false
    @State private var studio: StudioItem?
    @State private var sharing = false
    /// The work's ink has been read and put on the sheet.
    @State private var laid = false
    @State private var dirty = false
    @State private var saveTask: Task<Void, Never>?
    @State private var confirmingClear = false
    /// Asking before a sample goes back to how it came, and then putting it back.
    @State private var confirmingReset = false
    @State private var resetting = false
    /// The writing being played back over the desk.
    @State private var replay: InkRecording?
    /// The old sheet being thrown away and the new one unrolled; the live sheet hides meanwhile.
    @State private var swap: PaperSwap?
    @State private var sheetHidden = false
    /// The "dip the brush" notice, shown for a while after the pen writes with a dry brush.
    @State private var dryShown = false
    @State private var dryTask: Task<Void, Never>?
    /// Where the dock lies on screen, for the basket to stand on in portrait.
    @State private var dockFrame: CGRect = .zero
    @CurrentTray private var tray
    @AppStorage(Dish.Place.ink.key) private var inkDish = Dish.Place.ink.standard
    @AppStorage(Dish.Place.water.key) private var waterDish = Dish.Place.water.standard
    @AppStorage(Dish.Place.paste.key) private var pasteDish = Dish.Place.paste.standard
    /// The radii of the screen's (or the window's) corners, once read: the dock's corners run
    /// concentric with the nearest of them, its margin in.
    @State private var screenCorners: ScreenCorners?
    /// The dock's corners, each concentric with the screen corner nearest to it.
    private var dockRadii: RectangleCornerRadii? { screenCorners?.radii(for: dockFrame) }
    @State private var canvasFrame: CGRect = .zero
    /// Where the sheet lies at rest, on screen: the canvas less what covers it.
    private var restFrame: CGRect {
        let i = sheetInsets
        return CGRect(x: canvasFrame.minX + i.leading, y: canvasFrame.minY + i.top,
                      width: max(1, canvasFrame.width - i.leading - i.trailing),
                      height: max(1, canvasFrame.height - i.top - i.bottom))
    }
    /// What the bars cover of the desk: the top bar, and on an iPhone Duo the column down the
    /// right that holds the status bar.
    @State private var bars = EdgeInsets()
    /// How much of the top the dock keeps clear of at rest: all the bar, none where the desk draws
    /// its own buttons. The dock is laid over the bar, so the bar does not take its touches.
    private var topClearance: CGFloat { ownBar ? 0 : bars.top }
    /// A phone screen with the system's column down the right, as both screens of an iPhone Duo
    /// have but for the inside held upright: there the system stands the bar's buttons in the
    /// column, under the status bar, and the top of the desk is free. The canvas runs under the
    /// column.
    private var ownBar: Bool { Device.isPhone && !tall && bars.trailing > 0 }
    /// What is kept clear along the top where nothing of the bar's is there.
    private static let topButtonsBottom: CGFloat = 4

    private var sheetAspect: CGFloat { CGFloat(artwork.widthCM / max(artwork.heightCM, 0.01)) }

    private var inkColor: Color { session.ink.color.rgb.color }

    /// What the canvas rubs out with, nil while writing. Whole cells need guides on the sheet.
    private var rubber: Rubber? {
        guard session.erasing else { return nil }
        return session.eraserMode == .cell && artwork.guide.style != .none ? .cell : .free(diameterCM: session.eraserSize)
    }

    /// 特效：雪, how big it falls, nil when it does not. It holds off while the writing is
    /// played back over the desk, where nobody would see it.
    private var snow: Double? { replay == nil ? artwork.snow?.size : nil }

    private var compact: Bool { sizeClass == .compact }
    /// A phone's bar has not the room for the work's title and the buttons both: with a title
    /// of three characters iOS 27 already puts the buttons away in an overflow menu of its own,
    /// and the desk's menu inside that. So there the bar has no title, and the work is renamed
    /// from the menu.
    private var titleless: Bool { compact && !tall && !ownBar }
    @State private var renaming = false
    @State private var newTitle = ""

    /// The size of the whole desk, bars and all.
    @State private var deskSize: CGSize = .zero
    /// The inside of an iPhone Duo held upright: the sheet above, and below it one big dock with
    /// every button the bar would hold but the way back.
    private var tall: Bool { Device.isPhone && !compact && deskSize.height > deskSize.width }
    /// What the bar's own buttons are carved into: the tray, or the desk.
    private var barGround: IconGround {
        (tall ? !tray.dark : desk.isLight) ? .light : .dark
    }
    /// The hinge part way open.
    @State private var hingeBent = false
    /// The Duo upright and bent at the hinge, which runs across the middle of the screen: the
    /// sheet keeps to the half above the crease and the dock takes the whole half below it.
    private var folded: Bool { tall && hingeBent }

    var body: some View {
        NavigationStack {
            deskLayout
                .background { WoodSurface().ignoresSafeArea() }
                // Where the bars are, which the layout itself runs under.
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { bars = $0 }
                .background {
                    if compact {
                        Color.clear.popover(isPresented: panelBinding(.copybook)) { copybookPanel }
                        Color.clear.popover(isPresented: panelBinding(.desk)) { DeskPopover() }
                        Color.clear.popover(isPresented: panelBinding(.effects)) { effectsPanel }
                        Color.clear.modifier(clearConfirmation)
                        Color.clear.modifier(resetConfirmation)
                    }
                }
                // The desk runs on under the bar.
                .toolbarBackground(.hidden, for: .navigationBar)
                .modifier(DeskTitle(title: $artwork.title, hidden: titleless || tall, onLight: desk.isLight))
                .navigationBarTitleDisplayMode(.inline)
                .toolbarRole(.editor)
                .toolbarTitleMenu {
                    // Only a sample has a menu here; any other work's title is renamed at a tap, as before.
                    if store.isSample(artwork), !titleless, !tall {
                        RenameButton()
                        Button { confirmingReset = true } label: {
                            Label("恢复范例", icon: .restore)
                        }
                    }
                }
                .toolbar { toolbar }
                .toolbarColorScheme(desk.isLight ? .light : .dark, for: .navigationBar)
                .tint(desk.textColor)
                .environment(\.colorScheme, desk.isLight ? .light : .dark)
                // What follows the system (felt and a tray set to 自动) still can.
                .environment(\.systemScheme, systemScheme)
        }
        .overlay {
            dockLayer
                .accessibilityElement(children: .contain)
                .accessibilityHidden(studio != nil)
        }
        // Over the tray as well: the old sheet is lifted clear of it all.
        .overlay { if let swap { PaperSwapOverlay(swap: swap).id(swap.id) } }
        // 特效：光影 falls on everything on the desk, the tray and what lies in it too.
        // Under the page that shares, none of the desk is seen: its light waits, and takes no
        // frames from what goes on there.
        .overlay { DeskLight(paused: sharing || replay != nil || studio != nil) }
        .overlay { if resetting { resetCover } }
        .overlay(alignment: .top) {
            coupletSwitcher
                .padding(.top, (ownBar ? Self.topButtonsBottom : bars.top) + 6)
                .ignoresSafeArea()
        }
        .task { await lay() }
        .onChanged(of: artwork.paperID) { _ in
            canvas.setPaper(artwork.paper)
            markDirty()
        }
        .onChanged(of: artwork.guide) { guide in
            canvas.setGuide(guide)
            if artwork.printedDecor != nil { setDecor() }
            markDirty()
        }
        .onChanged(of: artwork.printedDecor) { _ in
            setDecor()
            markDirty()
        }
        .onChanged(of: artwork.title) { _ in markDirty() }
        .onChanged(of: artwork.copybook) { copybook in
            canvas.setCopybook(copybook)
            markDirty()
        }
        .onChanged(of: rubber) { canvas.setRubber($0) }
        .onChanged(of: studio != nil) { canvas.view?.coveredByStudio = $0 }
        .onChanged(of: shown) { canvas.setDeskUp($0) }
        .onChanged(of: sheetShown) { if $0 { canvas.redraw() } }
        .onChanged(of: sealing) { on in
            if on { sealHand.takeUp() }
            canvas.setSeal(on ? sealHand : nil)
        }
        .onChanged(of: sealHand.skin) { _ in if sealing { canvas.refreshSealSkin() } }
        .onChanged(of: sealHand.seal) { _ in if sealing { canvas.setSeal(sealHand) } }
        .onChanged(of: sealHand.paste) { _ in if sealing { canvas.setSeal(sealHand) } }
        .onChanged(of: snow) { canvas.setSnow($0, settled: artwork.snow?.fill ?? 0) }
        .onChanged(of: artwork.snow?.size) { _ in markDirty() }
        // A panel hangs on a button of one layout: when the desk turns or folds into another, it
        // closes rather than open again later from somewhere else.
        .onChanged(of: tall) { _ in panel = nil }
        .onChanged(of: compact) { _ in panel = nil }
        .onChanged(of: ownBar) { _ in panel = nil }
        .onChanged(of: session.ink.drying) { _ in canvas.setEvaporation(session.ink.evaporation) }
        .onChanged(of: scenePhase) { phase in
            if phase != .active { save() }
        }
        .alert("重命名", isPresented: $renaming) {
            TextField("名称", text: $newTitle)
            Button("取消", role: .cancel) {}
            Button("好") {
                let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { artwork.title = title }
            }
        }
        .sheet(isPresented: $makingSeal) {
            SealMakerView { sealHand.seal = $0 }
        }
        .fullScreenCover(isPresented: Binding(get: { replay != nil }, set: { if !$0 { replay = nil } })) {
            if let replay {
                PlaybackView(artwork: artwork, recording: replay, things: { TrayThings(session: session, paper: artwork.paper, seal: sealHand.seal) })
            }
        }
        .fullScreenCover(isPresented: $sharing) { sharePage }
        .allowsHitTesting(studio == nil)
        .accessibilityHidden(studio != nil)
        .overlayPreferenceValue(DeskToolAnchor.self) { anchor in
            if let studio {
                GeometryReader { geo in
                    ToolGallery(initial: studio, dock: anchor.map { geo[$0] }) {
                        self.studio = nil
                        sealHand.refreshSkin()
                    }
                }
                .transition(.identity)
            }
        }
        .persistentSystemOverlays(.hidden)
        // Not before the work's own ink is on the sheet.
        .allowsHitTesting(laid)
    }

    // MARK: Pieces

    /// The canvas over the whole screen. At rest the sheet lies clear of the bar and the dock;
    /// zoomed, it runs on under both.
    private var deskLayout: some View {
        ZStack {
            feltMat
            sheet
        }
        // The desk runs on under the bar and over the home indicator, and under the column down
        // the side where there is one.
        .ignoresSafeArea(.container, edges: ownBar ? .all : [.top, .bottom])
        // A keyboard comes up only over a sheet (制印): the desk under it stays as it is.
        .ignoresSafeArea(.keyboard)
    }

    /// 毛毡: the felt the sheet lies on, over all of the desk the bar and the tray leave free.
    /// It goes where the sheet goes when that is zoomed or moved.
    private var feltMat: some View {
        let rest = restFrame, origin = canvasFrame.origin
        let margin: CGFloat = 14
        // Where a corner of it lies in a corner of the screen it is cut round as the screen is,
        // concentric with it; its other corners are square.
        let radii = screenCorners?.concentric(with: rest.insetBy(dx: margin, dy: margin))
        return FeltUnderSheet(view: canvas.sheetView, radii: radii)
            .frame(width: max(1, rest.width - 2 * margin), height: max(1, rest.height - 2 * margin))
            .position(x: rest.midX - origin.x, y: rest.midY - origin.y)
            // The felt stays while a sheet is changed: only the sheet is taken off it.
            .opacity(canvasFrame.width > 1 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The dock, floating over the canvas and over the navigation bar too: where it runs up
    /// beside the title, the bar would otherwise take the touches meant for the inkstone.
    private var dockLayer: some View {
        GeometryReader { geo in
            let landscape = !compact && !tall && dockDownTheSide(in: geo.size)
            // With the column down the right, the dock down the side goes to the left instead.
            let onLeft = landscape && ownBar
            ZStack(alignment: landscape ? (onLeft ? .leading : .trailing) : .bottom) {
                Color.clear.allowsHitTesting(false)
                Group {
                    if tall {
                        tallDock(width: geo.size.width, height: folded ? geo.size.height / 2 - Device.creaseGap : nil)
                    } else if compact {
                        phoneDock(size: geo.size)
                    } else {
                        dock(landscape: landscape, onLeft: onLeft, size: CGSize(width: geo.size.width, height: geo.size.height - topClearance))
                            .padding(.top, landscape ? topClearance : 0)
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { dockFrame = $0 }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { deskSize = $0 }
        // Before iOS 18 a UIKit view in SwiftUI takes every touch within its frame, whatever its
        // own `isUserInteractionEnabled` says: these two cover the sheet, and would keep the
        // brush off it.
        .background { HingeReader(partlyOpen: $hingeBent).allowsHitTesting(false) }
        .background { ScreenCornerReader(corners: $screenCorners).ignoresSafeArea().allowsHitTesting(false) }
        .animation(.spring(duration: 0.45, bounce: 0.12), value: folded)
        // Beside the column down the right, the dock along the bottom runs on under it, to the
        // screen's edge.
        .ignoresSafeArea(.container, edges: ownBar ? .all : [.top, .bottom])
        // A keyboard comes up only over a sheet (制印): the desk under it stays as it is.
        .ignoresSafeArea(.keyboard)
    }

    /// The Duo's upright dock: the bar's buttons along its top, then the inkstone and the water
    /// bowl, large, side by side over the paper, and the brushes down the right.
    /// `height`, when the hinge is bent: the whole of the half below the crease, the bowls and
    /// the brushes grown into it.
    private func tallDock(width: CGFloat, height: CGFloat? = nil) -> some View {
        let padding: CGFloat = 20
        let brushWidth: CGFloat = height == nil ? 230 : 200
        let left = width - 12 - 2 * padding - brushWidth - 16
        // Lying flat the tray is no taller than it needs to be, and the sheet above has the
        // rest: the dishes are smaller than the width would let them be, and less of the paper
        // shows above the rim. Folded, the tray has the half below the crease whatever is in it.
        let bowl = min(height == nil ? 172 : 240, (left - 18) / 2)
        // The brushes stand about as tall as the bowls and the paper beside them do,
        // or as the half below the crease leaves them: fewer of them rather than a taller dock.
        let paper: CGFloat = height == nil ? 72 : 96
        let beside = bowl + 16 + paper
        let room = max(beside * Self.brushOverhang, height.map { $0 - 12 - 2 * padding - 40 - 2 * 18 } ?? 0)
        let brushes = BrushDock.count(fitting: room, scale: dockScale)
        let folded = height != nil
        return VStack(spacing: 18) {
            tallButtons
            // Folded, the tray has the half below the crease: the dishes and the tools lie in
            // the middle of what the paper leaves, and the paper still at the lower rim.
            HStack(alignment: folded ? .center : .top, spacing: 16) {
                VStack(spacing: 16) {
                    if folded { Spacer(minLength: 0) }
                    HStack(spacing: 18) {
                        inkstone(side: bowl, rim: 4, ring: true)
                        waterBowl(side: bowl, rim: 4)
                    }
                    if folded { Spacer(minLength: 0) }
                    // A pile of whole sheets, as on the small screen: it lies over the tray's
                    // lower rim, which cuts it off as the far rim does the handles. What shows
                    // is its top, where the paper's name is.
                    let pile = min(360, (bowl * 2 + 18) * 0.8)
                    Color.clear
                        .frame(width: pile, height: paper)
                        .overlay(alignment: .top) { paperPile.frame(width: pile, height: max(pile * 0.62, paper + padding + 44)) }
                }
                .frame(width: left)
                brushDock(count: brushes)
                    .frame(width: brushWidth, alignment: .leading)
                    .padding(.trailing, -padding)
                    .touchesInside()
            }
            .frame(maxHeight: folded ? .infinity : nil)
        }
        .padding(padding)
        .frame(width: width - 12, height: height.map { $0 - 12 })
        .traySurface(reach: EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 0), against: [.leading, .bottom, .trailing], screen: screenCorners)
        .padding([.leading, .bottom], 12)
    }

    /// The bar's buttons, on the Duo's upright dock: undo and redo to the left, the rest to
    /// the right, each opening its panel from where it stands.
    private var tallButtons: some View {
        HStack(spacing: 0) {
            undoButtons(width: 46)
            Spacer(minLength: 8)
            otherButtons(width: 46)
        }
        .padding(.top, -4)
        // The tray runs 12 past the dock's own side at the left and not at the right: as far in
        // from its rim at either end.
        .padding(.leading, -12)
    }

    /// Undo and redo.
    @ViewBuilder
    private func undoButtons(width: CGFloat) -> some View {
        tallButton("撤销", .undo, enabled: canvas.canUndo, width: width) {
            canvas.undo()
            markDirty()
        }
        tallButton("重做", .redo, enabled: canvas.canRedo, width: width) {
            canvas.redo()
            markDirty()
        }
    }

    /// The rest of the bar's buttons, drawn by the desk itself (on the Duo's upright dock): each opens its panel from where it stands. Only one
    /// layout shows them at a time.
    @ViewBuilder
    private func otherButtons(width: CGFloat) -> some View {
        menuButtons(width: width)
        tallButton("分享或保存图片", .share, width: width) { sharing = true }
        // The same under one button, by name, as on every other layout. What it opens comes from
        // the button of its own beside it.
        moreMenu {
            IconView(.ellipsis, size: 25, carved: barGround)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("更多")
        }
        .buttonStyle(.plain)
    }

    /// All that is in the menu, laid out: there is room for it here. Each opens its panel, or
    /// asks its question, from where it stands.
    @ViewBuilder
    private func menuButtons(width: CGFloat) -> some View {
        tallButton("书写回放", .playCircle, enabled: canvas.canReplay, width: width) {
            save()
            replay = canvas.recording
        }
        tallButton("换一张新纸", .newSheet, width: width) { askForNewSheet() }
            .modifier(clearConfirmation)
        if store.isSample(artwork) {
            tallButton("恢复范例", .restore, width: width) { confirmingReset = true }
                .modifier(resetConfirmation)
        }
        tallButton("字帖", .photo, width: width) { panel = .copybook }
            .popover(isPresented: panelBinding(.copybook)) { copybookPanel }
        tallButton("特效", .sparkles, width: width) { panel = .effects }
            .popover(isPresented: panelBinding(.effects)) { effectsPanel }
        tallButton("桌面", .desk, width: width) { panel = .desk }
            .popover(isPresented: panelBinding(.desk)) { DeskPopover() }
    }

    private var effectsPanel: some View {
        EffectsPanel(session: session, snow: $artwork.snow, preview: { canvas.setSnow($0) }).panelBackground(scrolls: true)
    }

    private func tallButton(_ label: LocalizedStringKey, _ symbol: Icon, enabled: Bool = true, width: CGFloat = 46, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IconView(symbol, size: 25, carved: barGround)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// Whether the dock goes down the right rather than along the bottom: whichever leaves the
    /// sheet, fitted as it is when not zoomed, the larger on screen.
    private func dockDownTheSide(in size: CGSize) -> Bool {
        let aspect = CGFloat(artwork.widthCM / max(artwork.heightCM, 0.01))
        // The desk's own buttons along the top float over the sheet: they take no room from it.
        let height = size.height - topClearance
        // How much each dock takes, as dock(landscape:size:) lays it out, margins included.
        let sideBowl = sideBowl(height: size.height - topClearance)
        // Too short a screen for the dock down the side: along the bottom it goes.
        guard sideBowl >= 64 else { return false }
        let side = sideBowl + 52 + (ownBar ? 12 : 0)
        let across = size.width - 12 - 28 - 250 - 24 - 6 * 12 - 10
        let bottomBowl = max(72, min(170, across / 2.7))
        let bottom = max(bottomBowl + 64, bottomBowl + 30 + 28, BrushDock.height(scale: dockScale, count: bottomBrushes(bowl: bottomBowl)) + 28) + 12
        /// The sheet's area fitted into a free space, as clear of its edges as the canvas keeps it.
        func shown(_ w: CGFloat, _ h: CGFloat) -> CGFloat {
            let fw = max(0, min(w - 2 * PaperCanvasView.restPad, (h - 2 * PaperCanvasView.restPad) * aspect))
            return fw * fw / aspect
        }
        // The sheet at rest keeps clear of the column down the right, which the dock runs under.
        let width = size.width - (ownBar ? bars.trailing : 0)
        return shown(width - side, height) > shown(width, height - bottom)
    }

    /// The bowls' size down the side, in a space `height` tall: a sixth of it, or less where the
    /// two bowls, the gauge, the brushes, the paper (about 0.7 of a bowl, and its label) and the
    /// gaps, padding and margins would not fit otherwise.
    private func sideBowl(height: CGFloat) -> CGFloat {
        min(176, height * 0.165, sideBowl(height: height, brushes: sideBrushes(height: height)))
    }

    /// The bowls' size down the side with so many brushes on the rest, were the height all that
    /// held them back.
    private func sideBowl(height: CGFloat, brushes: Int) -> CGFloat {
        let fixed: CGFloat = 24 + 28 + 22 + 6 * 10 + 20
        return (height - fixed - BrushDock.height(scale: dockScale, count: brushes)) / 2.71
    }

    /// How many brushes lie on the rest down the side: as many as leave the bowls near enough
    /// the size they would have with the room to spare.
    private func sideBrushes(height: CGFloat) -> Int {
        let wanted = min(176, height * 0.165) * 0.85
        return (1...BrushKind.presets.count).last { sideBowl(height: height, brushes: $0) >= wanted } ?? 1
    }

    /// How many brushes lie on the rest along the bottom: as many as stand about as tall as
    /// the bowls make the dock, so that the sheet above keeps the room.
    private func bottomBrushes(bowl: CGFloat) -> Int {
        BrushDock.count(fitting: (bowl + 64 - 28) * Self.brushOverhang, scale: dockScale)
    }

    /// How much taller than what lies beside them the brushes may stand before one is put away.
    private static let brushOverhang: CGFloat = 1.08

    /// Bigger brushes where the screen has the room.
    private var dockScale: CGFloat {
        compact ? 0.8 : UIScreen.main.bounds.height > 950 || UIScreen.main.bounds.width > 1300 ? 1.3 : 1.1
    }

    /// What covers the canvas's edges, in screen terms (leading is the left edge): the bar
    /// where it takes the top, and the dock along the bottom or down one side.
    private var sheetInsets: EdgeInsets {
        // The canvas runs under the column down the right, but the sheet at rest keeps clear of
        // it: only zoomed does it reach in there.
        // A couplet's sheets also keep clear of the switcher between them, under the bar.
        let switching = artwork.couplet.map { !$0.spec.single } ?? false
        let top = switching ? (ownBar ? Self.topButtonsBottom : bars.top) + 50 : topClearance
        var insets = EdgeInsets(top: top, leading: 0, bottom: 0, trailing: ownBar ? bars.trailing : 0)
        let canvas = canvasFrame, dock = dockFrame
        guard canvas.width > 1, dock.width > 1 else { return insets }
        if dock.width < canvas.width * 0.6 {
            // Down one side.
            if dock.midX > canvas.midX { insets.trailing = canvas.maxX - dock.minX } else { insets.leading = dock.maxX - canvas.minX }
        } else {
            insets.bottom = canvas.maxY - dock.minY
        }
        // Bent at the hinge: the sheet stays above the crease, clear of it.
        if folded { insets.bottom = max(insets.bottom, canvas.maxY - (canvas.minY + deskSize.height / 2 - Device.creaseGap)) }
        return insets
    }

    /// The narrow bar's extra buttons. Their panels, which come up from the bottom here, and the
    /// question before a new sheet are hung on the desk, as the buttons may sit in a menu.
    @ViewBuilder
    private var narrowButtons: some View {
        Button { askForNewSheet() } label: { menuLabel("换一张新纸", .newSheet) }
        if store.isSample(artwork) {
            Button { confirmingReset = true } label: { menuLabel("恢复范例", .restore) }
        }
        Button { panel = .copybook } label: { menuLabel("字帖", .photo) }
        Button { panel = .effects } label: { menuLabel("特效", .sparkles) }
        Button { panel = .desk } label: { menuLabel("桌面", .desk) }
    }

    private var replayButton: some View {
        Button {
            save()
            replay = canvas.recording
        } label: {
            menuLabel("书写回放", .playCircle)
        }
        .disabled(!canvas.canReplay)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // On the Duo held upright the buttons are on the dock instead; only the way back stays,
        // beside the title.
        if tall {
            BarGroup(placement: .topBarLeading, tint: desk.textColor, single: true) { backButton }
            if #available(iOS 26, *) {
                ToolbarItem(placement: .topBarLeading) { nameButton }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { nameButton }
            }
        } else {
            BarGroup(placement: .topBarLeading, tint: desk.textColor) { leadingButtons }
            BarGroup(placement: .topBarTrailing, tint: desk.textColor) { trailingButtons }
        }
    }

    /// The work's title beside the way back, on the Duo held upright: our own, as the system's
    /// sets the arrow of its menu on a disc. A sample's opens the menu; any other's is renamed.
    @ViewBuilder
    private var nameButton: some View {
        let sample = store.isSample(artwork)
        let rename = {
            newTitle = artwork.title
            renaming = true
        }
        // The bar squeezes what can be squeezed, to a bare ellipsis: the name is as wide as it
        // is written, and cut short only past what the bar has room for.
        let font = UIFont.preferredFont(forTextStyle: .headline)
        let written = (artwork.title as NSString).size(withAttributes: [.font: font]).width
        let name = HStack(spacing: 4) {
            Text(artwork.title)
                .font(Font(font))
                .lineLimit(1)
                .frame(width: min(300, written.rounded(.up) + 1), alignment: .leading)
            if sample { IconView(.chevronDown, size: 18).opacity(0.6) }
        }
        .foregroundStyle(desk.textColor)
        .fixedSize()
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        if sample {
            Menu {
                Button(action: rename) { menuLabel("重命名", .pencil) }
                Button { confirmingReset = true } label: { menuLabel("恢复范例", .restore) }
            } label: {
                name
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
        } else {
            Button(action: rename) { name }.buttonStyle(.plain)
        }
    }

    private var backButton: some View {
        Button {
            save()
            onClose()
        } label: {
            Label("返回作品集", icon: .chevronLeft)
        }
    }

    @ViewBuilder
    private var leadingButtons: some View {
        Group {
            backButton
            Button {
                canvas.undo()
                markDirty()
            } label: {
                Label("撤销", icon: .undo)
            }
            .disabled(!canvas.canUndo)
            Button {
                canvas.redo()
                markDirty()
            } label: {
                Label("重做", icon: .redo)
            }
            .disabled(!canvas.canRedo)
        }
    }

    @ViewBuilder
    private var trailingButtons: some View {
        Group {
            Button { sharing = true } label: {
                Label("分享或保存图片", icon: .share)
            }
            // Everything else under one button of our own, in one flat list, on every device.
            // Left to the system, what does not fit a narrow bar goes into its overflow menu,
            // and a menu of ours put there with the rest is a menu to open inside the menu.
            moreMenu { Label("更多", icon: .ellipsis) }
                // On a narrow screen the panels come up from the bottom, hung on the desk.
                .modifier(MorePanels(hung: !compact, desk: self))
        }
    }

    /// A title for the menu, on one line. The system's menu folds a title too long for it onto
    /// as many lines as it takes and heeds no line limit, so one that would not fit is cut short
    /// here, with an ellipsis, before the menu has it.
    private func menuLabel(_ name: String, _ symbol: Icon) -> Label<Text, CarvedIcon> {
        let font = UIFont.preferredFont(forTextStyle: .body)
        // What a menu's row has for its title beside a symbol, at the text size it is drawn in.
        let room = 150 * font.pointSize / 17
        func fits(_ text: String) -> Bool { (text as NSString).size(withAttributes: [.font: font]).width <= room }
        var title = localized(name)
        if !fits(title) {
            while title.count > 1, !fits(title + "…") { title.removeLast() }
            title = title.trimmingCharacters(in: .whitespaces) + "…"
        }
        return Label(verbatim: title, icon: symbol)
    }

    /// The menu the rest of the bar's buttons are under.
    private func moreMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            if titleless {
                Button {
                    newTitle = artwork.title
                    renaming = true
                } label: {
                    menuLabel("重命名", .pencil)
                }
                .menuRows()
            }
            Group {
                replayButton
                narrowButtons
            }
            .menuRows()
        } label: {
            label()
        }
    }

    /// The panels the menu's buttons open, and the questions two of them ask, coming from the
    /// menu's own button where they are not hung on the desk.
    private struct MorePanels: ViewModifier {
        let hung: Bool
        let desk: DeskView

        func body(content: Content) -> some View {
            if hung {
                content
                    .popover(isPresented: desk.panelBinding(.copybook)) { desk.copybookPanel }
                    .popover(isPresented: desk.panelBinding(.effects)) { desk.effectsPanel }
                    .popover(isPresented: desk.panelBinding(.desk)) { DeskPopover() }
                    .modifier(desk.clearConfirmation)
                    .modifier(desk.resetConfirmation)
            } else {
                content
            }
        }
    }

    @ViewBuilder
    private var sharePage: some View {
        if let part = artwork.couplet, !part.spec.single {
            CoupletSharePanel(canvas: canvas, current: artwork)
        } else {
            SharePanel(canvas: canvas, title: artwork.title, hasGuides: artwork.guide.style != .none,
                       hasCopybook: artwork.copybook?.isHidden == false && canvas.hasCopybookImage,
                       snowSize: artwork.snow?.size, desk: desk, session: session, paper: artwork.paper, seal: sealHand.seal,
                       diamond: artwork.couplet?.spec.single == true)
        }
    }

    private var copybookPanel: some View {
        CopybookPanel(copybook: $artwork.copybook,
                      fittingWidth: { Copybook.fittingWidth(aspect: $0.aspect, sheetWidthCM: artwork.widthCM, sheetHeightCM: artwork.heightCM) },
                      onPick: takeCopybook,
                      onPlace: {
                          artwork.copybook?.hidden = nil
                          canvas.setCopybook(artwork.copybook)
                          panel = nil
                          canvas.setPlacingCopybook(true)
                      },
                      onRemove: {
                          canvas.setPlacingCopybook(false)
                          canvas.setCopybookImage(nil)
                          store.saveCopybook(nil, for: artwork)
                          artwork.copybook = nil
                      })
        .panelBackground()
    }

    /// Asks before the sheet is thrown away for a fresh one.
    private var clearConfirmation: some ViewModifier { ClearConfirmation(shown: $confirmingClear) { layNewSheet() } }

    /// Asks before a sample goes back to how it came. Like the one above it hangs on the button
    /// that asks, or on the desk where that button sits in a menu: on an iPad the question comes
    /// up as a popover, and one hung on the whole desk has nowhere to show.
    private var resetConfirmation: some ViewModifier { ResetConfirmation(shown: $confirmingReset, reset: resetSample) }

    private var sheet: some View {
        let insets = sheetInsets
        return PaperCanvas(controller: canvas, brush: session.brushState, insets: insets)
            .opacity(sheetShown && !sheetHidden ? 1 : 0)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                canvasFrame = $0
                onCanvasFrame(restFrame, sheetAspect)
            }
            .onChanged(of: restFrame) { onCanvasFrame($0, sheetAspect) }
            .overlay(alignment: .bottom) { if canvas.placingCopybook { placingBar.padding(.bottom, insets.bottom) } }
            .overlay(alignment: .bottom) {
                if sealing, !canvas.placingCopybook {
                    SealTipView(hand: sealHand)
                        .environment(\.colorScheme, desk.isLight ? .light : .dark)
                        .padding(.bottom, insets.bottom + 14)
                        .padding(.leading, insets.leading)
                        .padding(.trailing, insets.trailing)
                        .transition(.opacity)
                }
            }
            .animation(.spring(duration: 0.3), value: sealing)
            .overlay(alignment: .top) {
                if dryShown || store.lastSaveError != nil {
                    notice(dryShown ? "笔上已经没有墨了，先去蘸墨吧" : "没能保存，请检查设备的存储空间")
                        // Below the desk's own buttons along the top, which float over the sheet.
                        .padding(.top, insets.top + (ownBar ? Self.topButtonsBottom + 10 : 16))
                        .padding(.leading, insets.leading)
                        .padding(.trailing, insets.trailing)
                        .transition(.opacity.combined(with: .offset(y: -10)))
                }
            }
            .animation(.spring(duration: 0.3), value: dryShown)
            .animation(.spring(duration: 0.3), value: store.lastSaveError != nil)
    }

    /// Tells the writer the brush has no ink left on it, or that the work could not be saved. It
    /// takes no touches, so the pen can go on over it.
    private func notice(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold, design: .serif))
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minHeight: 40)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
            .environment(\.colorScheme, desk.isLight ? .light : .dark)
            .padding(.horizontal, 12)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isStaticText)
    }

    private func showDry() {
        dryShown = true
        dryTask?.cancel()
        dryTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled { dryShown = false }
        }
    }

    /// While the copybook is being placed: what the hand can do, and the way out.
    private var placingBar: some View {
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                Text("拖动移动 · 拖四角缩放 · 拖上方圆点旋转 · 双指缩放旋转")
                Text("拖动移动 · 四角缩放 · 圆点旋转")
                EmptyView()
            }
            .font(.system(size: 13))
            .lineLimit(1)
            Button {
                canvas.setPlacingCopybook(false)
            } label: {
                Text("完成")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .background(Capsule().fill(Color.primary.opacity(0.88)))
                    .foregroundStyle(Color(.systemBackground))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 52)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
        .environment(\.colorScheme, desk.isLight ? .light : .dark)
        .padding(.horizontal, 12)
        .padding(.bottom, 18)
    }

    /// Takes a picked picture as the work's copybook: upright, no larger than it need be, laid
    /// whole on the sheet and ready to be placed by hand.
    private func takeCopybook(_ image: UIImage) {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let k = min(1, 2400 / max(pixels.width, pixels.height, 1))
        let size = CGSize(width: max(1, (pixels.width * k).rounded()), height: max(1, (pixels.height * k).rounded()))
        let opaque = image.cgImage.map { [.none, .noneSkipFirst, .noneSkipLast].contains($0.alphaInfo) } ?? true
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        format.preferredRange = .standard
        let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        // A photograph stays a JPEG; anything else may be see-through.
        guard let data = opaque ? upright.jpegData(compressionQuality: 0.9) : upright.pngData() else { return }
        store.saveCopybook(data, for: artwork)
        canvas.setCopybookImage(upright)
        let copybook = Copybook.fit(pixelWidth: Int(size.width), pixelHeight: Int(size.height),
                                    sheetWidthCM: artwork.widthCM, sheetHeightCM: artwork.heightCM)
        artwork.copybook = copybook
        canvas.setCopybook(copybook)
        panel = nil
        canvas.setPlacingCopybook(true)
    }

    /// A small button sitting on the rim of a bowl: a bead of glass on any tray, with what it does
    /// carved in it.
    private func rimButton(_ symbol: Icon, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IconView(symbol, size: 18)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
                .deskGlass(in: Circle())
        }
        .buttonStyle(.plain)
        // Glass takes its tone from the colour scheme, and the carving its ground: dark on a
        // dark tray.
        .environment(\.colorScheme, tray.dark ? .dark : .light)
        .accessibilityLabel(label)
    }

    /// A point just off a rim button, on the side a panel with its arrow on `edge` opens to.
    private static func clear(of edge: Edge) -> UnitPoint {
        let gap = 0.15
        switch edge {
        case .bottom: return UnitPoint(x: 0.5, y: -gap)
        case .top: return UnitPoint(x: 0.5, y: 1 + gap)
        case .leading: return UnitPoint(x: 1 + gap, y: 0.5)
        case .trailing: return UnitPoint(x: -gap, y: 0.5)
        }
    }

    /// 砚台，右下角换墨色。
    /// With a seal in the hand the paste box stands in its place.
    /// `arrowEdge`: the side of the ink's panel its arrow is on, as for the brushes'. The panel
    /// opens the other way: up, by default, from a tray along the bottom of the screen.
    @ViewBuilder
    private func inkstone(side: CGFloat, rim: CGFloat, arrowEdge: Edge = .bottom, ring: Bool = false) -> some View {
        if sealing {
            SealDish(hand: sealHand, dish: Dish.find(pasteDish)).frame(width: side, height: side)
        } else {
            InkstoneCanvas(brush: session.brushState, ink: session.ink, brushKind: session.brush, dish: Dish.find(inkDish))
                .dishShade()
                .frame(width: side, height: side)
                .overlay {
                    // 含墨, round the dish, where there is no bar for it.
                    if ring { LoadRing(meter: session.meter, color: inkColor).padding(2) }
                }
                .overlay(alignment: .bottomTrailing) {
                    rimButton(.inkDrop, label: "墨：颜色、浓淡、风干速度") { panel = .ink }
                        // The system's popover, whose arrow comes right up to what it hangs on:
                        // hung on a point a little way off the button, it stands clear of it.
                        .popover(isPresented: panelBinding(.ink), attachmentAnchor: .point(Self.clear(of: arrowEdge)), arrowEdge: arrowEdge) {
                            InkPanel(session: session).panelBackground()
                        }
                        .offset(x: rim, y: 4)
                }
        }
    }

    /// 含墨. A seal carries none: its place is kept, so that nothing on the tray moves as the
    /// seal is taken up.
    private func gauge(vertical: Bool = false) -> some View {
        LiveLoadGauge(meter: session.meter, color: inkColor, vertical: vertical)
            .opacity(sealing ? 0 : 1)
            .accessibilityHidden(sealing)
    }

    /// 清水盂：把笔伸进去涮动洗笔，水浑了点右下角换水。
    /// With a seal in the hand its face lies in the bowl's place.
    @ViewBuilder
    private func waterBowl(side: CGFloat, rim: CGFloat) -> some View {
        if sealing {
            SealFaceView(hand: sealHand).frame(width: side, height: side)
                // The stone itself is shown from here while it is away at the sheet.
                .opacity(canvas.sealAway ? 0 : 1)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { canvas.setSealHome($0) }
        } else {
            InkstoneCanvas(brush: session.brushState, ink: session.ink, brushKind: session.brush, water: true, epoch: session.waterEpoch, dish: Dish.find(waterDish))
                .dishShade()
                .frame(width: side, height: side)
                .overlay(alignment: .bottomTrailing) {
                    rimButton(.sync, label: "换一盂清水") { session.changeWater() }
                        .offset(x: rim, y: 4)
                }
        }
    }

    /// The tools, in a wooden tray: down the right in landscape (the left, `onLeft`,
    /// where the system's column takes the right), along the bottom in portrait. Inkstone and
    /// water bowl are the same size; the paper settings come last.
    private func dock(landscape: Bool, onLeft: Bool = false, size: CGSize) -> some View {
        let spacing: CGFloat = landscape ? 10 : 12
        let stack = landscape ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        // Along the bottom everything has to fit across the screen, so the bowls take what the
        // gauge, the brushes and the paper leave: two bowls, the paper at about 0.7 of a bowl,
        // the gauge, the brush heads, the six gaps and the dock's padding and margins.
        // On a phone (the Duo, open or on its side) what the brush carries is a line round the
        // ink dish, as on its small screen, and there is no bar for it.
        let ringed = Device.isPhone
        let barred = !ringed
        let heads: CGFloat = 250
        let gaugeWidth: CGFloat = barred ? 24 : 0
        let gaps: CGFloat = barred ? 6 : 5
        let across = size.width - 12 - 28 - heads - gaugeWidth - gaps * spacing - 10
        let bowl: CGFloat = landscape ? sideBowl(height: size.height) : max(72, min(170, across / 2.7))
        // Where the bowls are as large as they get and there is room to spare, the tools lie
        // a little further into the tray, and some of each handle shows. Only some: they still
        // run off the tray's edge, the one in use too, drawn out as it is, and the rim cuts
        // every one of them off.
        let brushWidth = heads + (ringed ? min(28, max(0, across - bowl * 2.7 - 24)) : 0)
        return stack {
            // In landscape the dock is wider than a bowl by 12 a side, and the gauge below fills
            // it: the rim buttons reach out to the gauge's right end.
            inkstone(side: bowl, rim: landscape ? 12 : 4, arrowEdge: onLeft ? .leading : landscape ? .top : .bottom, ring: ringed)
            waterBowl(side: bowl, rim: landscape ? 12 : 4)
            if barred {
                gauge(vertical: !landscape)
                    .frame(width: landscape ? nil : gaugeWidth, height: landscape ? nil : bowl)
                    .padding(.top, landscape ? 6 : 0)
            }
            Spacer(minLength: 0)
            if landscape {
                brushDock(count: sideBrushes(height: size.height), margin: onLeft ? 12 : 0, arrowEdge: onLeft ? .leading : .trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, -14)
                    .touchesInside()
                Spacer(minLength: 0)
                paperCorner(landscape: true).frame(width: bowl)
            } else {
                // The paper before the brushes, which lie against the right end as they do in
                // landscape: only the heads, the handles running off the dock's edge.
                paperCorner(landscape: false).frame(height: bowl + 30)
                Spacer(minLength: 0)
                brushDock(count: bottomBrushes(bowl: bowl))
                    .frame(width: brushWidth, alignment: .leading)
                    .padding(.trailing, -14)
                    .touchesInside()
            }
        }
        .padding(14)
        // Along the bottom the dock is as tall as its tallest piece (the brushes can stand taller
        // than a small bowl), and no wider than the screen.
        .frame(width: landscape ? bowl + 52 : nil)
        .frame(minHeight: landscape ? nil : bowl + 64)
        .fixedSize(horizontal: false, vertical: !landscape)
        .frame(maxWidth: landscape ? nil : size.width - 12)
        // The tray lies against the screen's edge and follows it. Down the side its top is its
        // own, and stops under the bar's buttons.
        .traySurface(reach: landscape ? EdgeInsets(top: ownBar ? 12 : 0, leading: onLeft ? 12 : 0, bottom: 12, trailing: 0)
                                      : EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 0),
                     against: landscape ? (ownBar ? [onLeft ? .leading : .trailing, .top, .bottom] : [onLeft ? .leading : .trailing, .bottom])
                                        : [.leading, .bottom, .trailing],
                     screen: screenCorners)
        .padding(landscape ? EdgeInsets(top: 12, leading: onLeft ? 12 : 0, bottom: 12, trailing: 0)
                           : EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 0))
    }

    /// The iPhone's dock, along the bottom, laid out as the iPad's is. Down the right the tools,
    /// one under another, their heads to the left and their handles run to the tray's edge: no
    /// names, for want of room. To their left the two dishes, the ink dish with how much the
    /// brush carries as a line round it, and under them the pile of paper, in all the room left.
    private func phoneDock(size: CGSize) -> some View {
        // What lies in the tray keeps as far from its rim on every side: the tray runs on to
        // the screen's edge, 12 past this view on the left and below.
        let inside = size.width - 12 - 6 - 18
        // With no names to make room for, the tools are drawn larger than on a narrow dock
        // elsewhere, and their column is as wide as the longest of them drawn out.
        let scale: CGFloat = 1.15
        let longest = BrushKind.presets.map { kind -> CGFloat in
            let m = BrushHead.metrics(kind, scale: scale)
            return m.length + m.ferrule + 26 * scale
        }.max() ?? 150
        // The dishes are what the tray is for: the tools lie further off its right edge than
        // their length asks, a good part of each handle out of sight, and the paper is a low
        // pile under the dishes, so that the dishes have all the room that can be found.
        let hidden = 30 * scale
        let tools = min(inside * 0.42, longest + 14 * scale - hidden)
        // The tools' column runs on through the tray's own margin to the screen's edge, so
        // that much more of the tray's width is the dishes'.
        let left = inside - tools - 10 + 18
        let paper: CGFloat = 50
        let bowl = min(112, (left - 10) / 2)
        // A few points over, where that is all a second brush wants.
        let brushes = BrushDock.count(fitting: bowl + 6 + paper + 16, scale: scale)
        let height = max(BrushDock.height(scale: scale, count: brushes), bowl + 6 + paper)
        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    inkstone(side: bowl, rim: 2, ring: true)
                    waterBowl(side: bowl, rim: 2)
                }
                // A pile of whole sheets, not a strip of one: it lies half out of the tray, over
                // its lower rim, which cuts it off as the far rim does the tools' handles. What
                // shows is its top, where the paper's name is written.
                Color.clear
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .top) { paperPile.frame(width: min(left * 0.74, 160), height: 132) }
            }
            .frame(width: 2 * bowl + 10)
            // As far from the tray's left edge as from its top: what room is over lies between
            // the dishes and the tools, whose tips would else touch the water bowl.
            .frame(width: left, alignment: .leading)
            brushDock(count: brushes, named: false, scale: scale, tucked: hidden)
                .frame(width: tools + hidden, alignment: .trailing)
                // Out past the screen's edge: the tray's well cuts the handles off at its rim.
                .padding(.trailing, -18 - hidden)
                .touchesInside()
        }
        .frame(height: height)
        .padding(EdgeInsets(top: 18, leading: 6, bottom: 6, trailing: 18))
        .frame(width: size.width - 12)
        .traySurface(reach: EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 0), against: [.leading, .bottom, .trailing], screen: screenCorners)
        .padding([.leading, .bottom], 12)
    }

    /// `margin`: how far in from the layer's left edge the dock itself starts.
    /// `arrowEdge`: the side of a panel its arrow is on. The panel opens the other way, so it is
    /// the trailing one but where the dock is down the left, and the panels open to the right.
    private func brushDock(count: Int, margin: CGFloat = 12, arrowEdge: Edge = .trailing, named: Bool = true, scale: CGFloat? = nil, tucked: CGFloat = 0) -> some View {
        // Opening to the right, a panel stands off the dock's edge.
        let panelEnd = arrowEdge == .leading && dockFrame.width > 1 ? dockFrame.maxX : nil
        var dock = BrushDock(session: session, meter: session.meter, scale: scale ?? dockScale, count: count, sealing: sealing) { kind in
            if sealing {
                // Taking a brush puts the seal down.
                sealing = false
                session.erasing = false
                session.brush = kind
            } else if session.erasing {
                session.erasing = false
                session.brush = kind
            } else if session.brush.id == kind.id {
                panel = .brush
            } else {
                session.brush = kind
            }
        } onRubber: {
            // The first touch picks the rubber up; a touch while it is in the hand opens its
            // settings. Taking a brush from the rest puts it down.
            if sealing {
                sealing = false
                session.erasing = true
            } else if session.erasing { panel = .eraser } else { session.erasing = true }
        } onSeal: {
            // The seal is a tool like the rest: taking it up puts the brush or the rubber down,
            // and taking one of them puts it down. A touch while it is in the hand brings up the
            // seals to choose from.
            if sealing {
                panel = .seal
            } else {
                canvas.setPlacingCopybook(false)
                sealing = true
            }
        }
        dock.selectedSeal = sealHand.seal
        dock.presenting = studio
        dock.sealPanel = panelBinding(.seal)
        dock.named = named
        dock.tucked = tucked
        dock.arrowEdge = arrowEdge
        dock.panelEnd = panelEnd
        dock.leading = dockFrame.width > 1 ? dockFrame.minX + margin : nil
        dock.sealChoices = {
            AnyView(SealPanel(hand: sealHand, onPick: { panel = nil }, onEdit: {
                studio = .seal(sealHand.seal)
                panel = nil
            }, onMake: {
                wantsSealMaker = true
                panel = nil
            }, onSize: { canvas.previewSeal($0) }).panelBackground().onDisappear {
                // Only once the panel has gone: a sheet does not come up over one that is leaving.
                guard wantsSealMaker else { return }
                wantsSealMaker = false
                makingSeal = true
            })
        }
        dock.brushPanel = panelBinding(.brush)
        dock.brushChoices = AnyView(BrushPanel(session: session) {
            studio = .brush(session.brush)
            panel = nil
        }.panelBackground(scrolls: true))
        dock.rubberPanel = panelBinding(.eraser)
        dock.rubberChoices = AnyView(EraserPanel(session: session, hasGuides: artwork.guide.style != .none).panelBackground())
        return dock
    }

    /// The pile of paper, in whatever room it is given: its size is written on the top sheet.
    private var paperPile: some View {
        Button {
            panel = .paper
        } label: {
            PaperStack(paper: artwork.paper, caption: "\(Int(artwork.widthCM))×\(Int(artwork.heightCM))", lettered: .top)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("纸：纸质、尺寸、辅助线")
        .modifier(PaperChoiceSheet(shown: panelBinding(.paper)) { paperChoices })
    }

    private func paperCorner(landscape: Bool) -> some View {
        Button {
            panel = .paper
        } label: {
            VStack(spacing: 4) {
                // A sheet in the proportions of writing paper: lying across the upright dock,
                // standing in the one along the bottom.
                PaperStack(paper: artwork.paper)
                    .aspectRatio(landscape ? 2.0.squareRoot() : 1 / 2.0.squareRoot(), contentMode: .fit)
                DeskLabel(text: "\(Int(artwork.widthCM))×\(Int(artwork.heightCM))")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("纸：纸质、尺寸、辅助线")
        .modifier(PaperChoiceSheet(shown: panelBinding(.paper)) { paperChoices })
    }

    /// What the sheet of paper to write on is chosen from.
    @ViewBuilder
    private var paperChoices: some View {
            if let part = artwork.couplet {
                ChangeCoupletView(current: part.spec) { spec in
                    panel = nil
                    changeCouplet(spec)
                }
                .sheetEditorSizing()
            } else {
            ChangeSheetView(current: SheetSpec(artwork)) { spec, resized in
                panel = nil
                artwork.paperID = spec.paperID
                artwork.guide = spec.guide
                artwork.decor = spec.decor?.isEmpty == true ? nil : spec.decor
                guard resized else { return }
                changeSheet(resized: true) {
                    artwork.widthCM = spec.widthCM
                    artwork.heightCM = spec.heightCM
                    canvas.layOut(widthCM: spec.widthCM, heightCM: spec.heightCM, ink: nil)
                    setDecor()
                }
            }
            .sheetEditorSizing()
            }
    }

    // MARK: 恢复范例

    /// A sample work back as it came with the app, on the desk as it is: its ink is written again
    /// from the recording first, which takes a moment.
    private func resetSample() {
        guard !resetting else { return }
        resetting = true
        panel = nil
        saveTask?.cancel()
        dirty = false
        canvas.setPlacingCopybook(false)
        Task {
            if let fresh = await store.resetSample(artwork) {
                artwork = fresh
                open()
                canvas.resetZoom()
            }
            // The changes to the work above are not edits to be saved: let them pass first.
            try? await Task.sleep(for: .milliseconds(300))
            dirty = false
            saveTask?.cancel()
            resetting = false
        }
    }

    private var resetCover: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView(value: store.preparing[artwork.id] ?? 0)
                    .frame(width: 180)
                Text("正在恢复范例…")
                    .font(.system(size: 14, weight: .medium))
            }
            .padding(22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        .environment(\.colorScheme, .dark)
    }

    /// The decoration printed under the ink, drawn for the sheet as it is now laid.
    private func setDecor() {
        canvas.setDecor(artwork.printedDecor, widthCM: artwork.widthCM, heightCM: artwork.heightCM,
                        diamond: artwork.couplet?.spec.single == true)
    }

    /// New paper or guides for every sheet of the couplet; their sizes stay.
    private func changeCouplet(_ spec: CoupletSpec) {
        var others: [Artwork] = []
        for var sheet in store.members(of: artwork) where sheet.id != artwork.id {
            sheet.paperID = spec.paperID
            sheet.guide.style = spec.style
            sheet.couplet?.spec = spec
            store.update(sheet)
            others.append(sheet)
        }
        // The other two sheets' pictures in the gallery, drawn again from their ink.
        Task {
            for sheet in others {
                try? await Task.sleep(for: .milliseconds(50))
                if let image = CoupletPictures.picture(sheet, store: store, guides: true, paper: true, maxSide: 900) {
                    store.saveThumbnail(image, for: sheet)
                }
            }
        }
        artwork.couplet?.spec = spec
        artwork.paperID = spec.paperID
        artwork.guide.style = spec.style
    }

    /// The couplet's other sheets: the one on the desk is put away and `role` laid in its place.
    private func switchSheet(to role: CoupletRole) {
        guard artwork.couplet?.role != role, swap == nil,
              let next = store.members(of: artwork).first(where: { $0.couplet?.role == role }) else { return }
        save()
        panel = nil
        canvas.setPlacingCopybook(false)
        artwork = next
        open()
        canvas.resetZoom()
        dirty = false
        saveTask?.cancel()
    }

    /// 上联, 下联, 横批: which of the couplet's sheets is on the desk.
    @ViewBuilder
    private var coupletSwitcher: some View {
        if let part = artwork.couplet, !part.spec.single {
            HStack(spacing: 2) {
                ForEach([CoupletRole.banner, .upper, .lower], id: \.self) { role in
                    let on = part.role == role
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { switchSheet(to: role) }
                    } label: {
                        Text(role.localizedName)
                            .font(.system(size: 14, weight: on ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background { if on { Capsule().fill(.white.opacity(desk.isLight ? 0.9 : 0.18)) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(3)
            .deskGlass(in: Capsule(), interactive: false)
            .foregroundStyle(desk.textColor)
            .environment(\.colorScheme, desk.isLight ? .light : .dark)
        }
    }

    /// 换一张新纸: asked the first time after the app is started, and done at once from then on.
    private func askForNewSheet() {
        if PaperSwap.confirmed { layNewSheet() } else { confirmingClear = true }
    }

    private func layNewSheet() { changeSheet { canvas.clear() } }

    /// Lays a new sheet with `lay`, the old one torn off over it.
    /// A zoomed sheet first eases back to rest, so it is the whole sheet that is taken off.
    /// `resized` when the new one is of another size, chosen in a panel that is still to go away.
    private func changeSheet(resized: Bool = false, _ lay: @escaping () -> Void) {
        guard canvas.isZoomed, !reduceMotion, swap == nil else { tearOffSheet(resized: resized, lay); return }
        Task {
            await canvas.unzoom()
            tearOffSheet(resized: resized, lay)
        }
    }

    private func tearOffSheet(resized: Bool, _ lay: @escaping () -> Void) {
        let scale = UIScreen.main.scale
        guard !reduceMotion, Compat.shaderEffects, swap == nil, let from = canvas.sheetFrame,
              let old = canvas.picture(guides: true, effects: true, lying: true, maxSide: Int(max(from.width, from.height) * scale)) else {
            lay()
            canvas.resetZoom()
            markDirty()
            return
        }
        let next = PaperSwap(old: old, from: from, tint: artwork.paper.tint)
        swap = next
        Task {
            // The old sheet's picture is up first, then the sheet under it is changed: the
            // emptied sheet is never seen before the old one comes off it.
            try? await Task.sleep(for: .seconds(0.05))
            // One of another size would show round the old one: it comes in as that goes.
            sheetHidden = resized
            lay()
            canvas.resetZoom()
            markDirty()
            if resized {
                try? await Task.sleep(for: .seconds(0.4))
                withAnimation(.easeOut(duration: 0.25)) { sheetHidden = false }
                canvas.redraw()
            }
            try? await Task.sleep(for: .seconds(0.04))
            swap?.start = Date()
            try? await Task.sleep(for: .seconds(PaperSwap.takes))
            if swap?.id == next.id { swap = nil }
        }
    }

    /// Whether `which` is open, for the popover hung on one view; `shown` false leaves it to another.
    private func panelBinding(_ which: Panel, shown: Bool = true) -> Binding<Bool> {
        Binding(get: { shown && panel == which }, set: { if !$0, panel == which { panel = nil } })
    }

    // MARK: Loading & saving

    /// The work the desk opens with. Disk decompression, recording scaling, decoration painting
    /// and Metal texture setup all run concurrently off the main thread so the desk scene can fade
    /// in smoothly right as the sheet takes flight.
    private func lay() async {
        let active = NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification)
        let work = artwork
        async let previews: Void = ToolPictures.shared.loadTray(seal: sealHand.seal)
        let source = store.sheetSource(for: work)
        let paper = work.paper
        let guide = work.guide
        let decor = work.printedDecor
        let diamond = work.couplet?.spec.single == true
        let copybook = work.copybook
        let evaporation = session.ink.evaporation
        let screenPxPerCM = 132.0 * Double(UIScreen.main.nativeScale) / 2.54
        let sim = simulationSize(widthCM: work.widthCM, heightCM: work.heightCM)

        let payloads = await Task.detached(priority: .userInitiated) { () -> (ink: Data?, fine: Data?, recording: InkRecording?, copybookImage: UIImage?) in
            async let copyImg: UIImage? = source.hasCopybook ? ArtworkStore.readCopybook(source.copybookURL) : nil
            if let pending = source.pending {
                let scaled = pending.ink != nil ? pending.recording?.scaled(width: sim.width, height: sim.height) : nil
                return await (pending.ink, pending.fine, scaled, copyImg)
            }
            async let ink = ArtworkStore.readInk(source.inkURL, bytes: source.inkBytes)
            async let fine = ArtworkStore.readFine(source.fineURL)
            async let rec = ArtworkStore.readRecording(source.strokesURL)?.scaled(width: sim.width, height: sim.height)
            return await (ink, fine, rec, copyImg)
        }.value

        await previews
        guard !Task.isCancelled else { return }
        if UIApplication.shared.applicationState == .background {
            for await _ in active { break }
        }
        guard !Task.isCancelled else { return }

        if let device = canvas.view?.device ?? MTLCreateSystemDefaultDevice(),
           let built = await Task.detached(priority: .userInitiated, operation: {
               await PaperRenderer.prepare(
                   device: device, paper: paper, guide: guide, evaporation: evaporation,
                   widthCM: work.widthCM, heightCM: work.heightCM, screenPxPerCM: screenPxPerCM,
                   ink: payloads.ink, fine: payloads.fine, decor: decor, diamond: diamond,
                   copybook: copybook, copybookImage: payloads.copybookImage
               )
           }).value {
            guard !Task.isCancelled else { return }
            if UIApplication.shared.applicationState != .background {
                adoptPrepared(built.renderer, pxPerCM: built.pxPerCM, recording: payloads.recording, blank: payloads.ink == nil)
                laid = true
                onLaid()
                return
            }
        }

        // Fallback if the app entered the background mid-GPU setup: wait for foreground and lay synchronously.
        if UIApplication.shared.applicationState == .background {
            for await _ in active { break }
        }
        guard !Task.isCancelled else { return }
        open((payloads.ink, payloads.fine, payloads.recording))
        laid = true
        onLaid()
    }

    private func adoptPrepared(_ renderer: PaperRenderer, pxPerCM: Float, recording: InkRecording?, blank: Bool) {
        canvas.adopt(renderer: renderer, pxPerCM: pxPerCM, recording: recording, blank: blank,
                     snow: snow, settled: artwork.snow?.fill ?? 0)
        canvas.onCopybook = { artwork.copybook = $0 }
        canvas.onStrokeEnd = { markDirty() }
        canvas.onDry = { showDry() }
        if ProcessInfo.processInfo.arguments.contains("-demo") { canvas.view?.runDemo() }
        #if DEBUG
        showForScreenshot()
        #endif
    }

    /// Puts `artwork` on the desk, with its ink as given or else read here and now.
    private func open(_ sheet: (ink: Data?, fine: Data?, recording: InkRecording?)? = nil) {
        let sheet = sheet ?? (store.loadInk(for: artwork), store.loadFine(for: artwork), store.loadRecording(for: artwork))
        canvas.setPaper(artwork.paper)
        canvas.setGuide(artwork.guide)
        canvas.setEvaporation(session.ink.evaporation)
        canvas.layOut(widthCM: artwork.widthCM, heightCM: artwork.heightCM, ink: sheet.ink,
                      fine: sheet.fine, recording: sheet.recording)
        setDecor()
        // The snow lies again as deep as it had grown when the work was put away.
        canvas.setSnow(snow, settled: artwork.snow?.fill ?? 0)
        canvas.setCopybook(artwork.copybook)
        canvas.setCopybookImage(store.loadCopybook(for: artwork))
        canvas.onCopybook = { artwork.copybook = $0 }
        canvas.onStrokeEnd = { markDirty() }
        canvas.onDry = { showDry() }
        if ProcessInfo.processInfo.arguments.contains("-demo") { canvas.view?.runDemo() }
        #if DEBUG
        showForScreenshot()
        #endif
    }

    #if DEBUG
    /// Store screenshots (marketing/appstore): `-shotPanel <name>` opens a panel and
    /// `-shotReplay YES` starts the replay, once the desk has settled.
    private func showForScreenshot() {
        let defaults = UserDefaults.standard
        let wanted: Panel? = switch defaults.string(forKey: "shotPanel") {
        case "brush": .brush
        case "ink": .ink
        case "paper": .paper
        case "desk": .desk
        case "copybook": .copybook
        case "effects": .effects
        default: nil
        }
        let replaying = defaults.bool(forKey: "shotReplay")
        let shared = defaults.string(forKey: "shotPanel") == "share"
        guard wanted != nil || replaying || shared else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if let wanted { panel = wanted }
            if replaying { replay = canvas.recording }
            if shared { sharing = true }
        }
    }
    #endif

    private func markDirty() {
        // The demo writes over whichever work is open: that is never to be kept.
        if ProcessInfo.processInfo.arguments.contains("-demo") { return }
        if resetting { return }
        dirty = true
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(10))
            // Export settles the ink and closes the undo step. A long stroke can still
            // be down when the preceding edit's timer fires. A cancelled or dry stroke
            // may never mark the work dirty again, so keep the pending save alive.
            while !Task.isCancelled && canvas.hasDrawingTouch {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if !Task.isCancelled { save() }
        }
    }

    private func save() {
        saveTask?.cancel()
        // Whatever is on the desk while a sample is put back is not to be kept.
        if resetting { return }
        // Nor a sheet still bare, its ink not yet read: that would be saved over the ink.
        guard laid else { return }
        // How deep the snow lies now goes with the work, and into its thumbnail.
        let fill = artwork.snow != nil ? canvas.snowFill : nil
        let settled = fill != nil && abs((fill ?? 0) - (artwork.snow?.fill ?? 0)) > 0.02
        if let fill { artwork.snow?.fill = fill }
        guard dirty, let export = canvas.export() else {
            if dirty {
                store.update(artwork)
            } else if settled {
                // Only the snow has changed since the ink was saved: a new picture, the same ink.
                if let thumbnail = canvas.thumbnail() { store.saveThumbnail(thumbnail, for: artwork) }
                store.update(artwork)
            }
            return
        }
        dirty = false
        artwork.inkWidth = export.width
        artwork.inkHeight = export.height
        store.saveInk(export.ink, fine: export.fine, recording: export.recording, thumbnail: export.thumbnail, for: artwork)
        artwork.replayable = export.recording?.isReplayable ?? false
    }
}

private extension View {
    /// Takes touches only inside its own frame. The brushes run on past the dock's edge, cut off
    /// there, but where they are cut off is not where they stop taking touches: on the opened-out
    /// Duo held sideways the bar's buttons stand in a column just past the dock, and a finger
    /// meant for them would pick up a brush instead.
    func touchesInside() -> some View { contentShape(Rectangle()) }
}

/// "Put the sample back as it was?"
private struct ResetConfirmation: ViewModifier {
    @Binding var shown: Bool
    let reset: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog("恢复成范例原样？", isPresented: $shown, titleVisibility: .visible) {
            Button("恢复范例", role: .destructive, action: reset)
            Button("取消", role: .cancel) {}
        } message: {
            Text("纸张、尺寸、格子、装饰和字迹都回到范例原来的样子，之后写的和改的都会丢掉。")
        }
    }
}

/// "Lay a new sheet? The writing will be lost."
private struct ClearConfirmation: ViewModifier {
    @Binding var shown: Bool
    let clear: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog("换一张新纸？当前字迹会被清空", isPresented: $shown, titleVisibility: .visible) {
            Button("换新纸", role: .destructive) {
                PaperSwap.confirmed = true
                clear()
            }
            Button("取消", role: .cancel) {}
        }
    }
}

/// The sheet the paper is chosen from, hung on whatever stands for the paper in the tray.
private struct PaperChoiceSheet<Choices: View>: ViewModifier {
    @Binding var shown: Bool
    @ViewBuilder var choices: () -> Choices

    init(shown: Binding<Bool>, @ViewBuilder choices: @escaping () -> Choices) {
        _shown = shown
        self.choices = choices
    }

    func body(content: Content) -> some View {
        content.sheet(isPresented: $shown) { choices() }
    }
}


/// The work's title in the bar, renamed there at a tap; or no title at all, where the bar has
/// not the room for one.
private struct DeskTitle: ViewModifier {
    @Binding var title: String
    let hidden: Bool
    /// The desk under the bar is a light one.
    let onLight: Bool

    func body(content: Content) -> some View {
        // Set from a view behind the desk, not on the desk itself: with the two ways round the
        // desk, turning or folding the device would build it, and its canvas, again without the
        // sheet.
        content.background {
            if hidden {
                Color.clear.navigationTitle("")
            } else {
                Color.clear.navigationTitle($title)
            }
        }
        .background {
            if #unavailable(iOS 18) { BarTone(style: onLight ? .light : .dark).allowsHitTesting(false) }
        }
    }
}

/// Tells the navigation bar over it whether it is on something light or dark. For iOS 17, where
/// `toolbarColorScheme` does not reach the title of a bar whose background is hidden, and leaves
/// it black on a dark desk.
private struct BarTone: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ probe: Probe, context: Context) { probe.style = style }

    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified {
            didSet { if style != oldValue { dress() } }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            dress()
        }

        private func dress(retry: Bool = true) {
            guard window != nil else { return }
            var responder: UIResponder? = self
            while let r = responder {
                if let bar = (r as? UINavigationController)?.navigationBar ?? (r as? UIViewController)?.navigationController?.navigationBar {
                    bar.overrideUserInterfaceStyle = style
                    return
                }
                responder = r.next
            }
            if retry {
                DispatchQueue.main.async { [weak self] in self?.dress(retry: false) }
            }
        }
    }
}
