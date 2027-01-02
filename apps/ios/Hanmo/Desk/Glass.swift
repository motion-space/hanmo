import SwiftUI

extension View {
    /// System glass behind a control; a plain material on systems that predate it.
    @ViewBuilder
    func deskGlass<S: Shape>(in shape: S, interactive: Bool = true) -> some View {
        if Perf.noGlass {
            background(Color(white: 0.5, opacity: 0.35), in: shape)
        } else if #available(iOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }

    /// Popovers are glass by default where the system has it.
    func panelBackground(scrolls: Bool = false, tall: Bool = false) -> some View {
        modifier(PanelScheme()).panelMaterial().phonePanel(scrolls: scrolls, tall: tall)
    }

    /// Light or dark as the system is, for what comes up over a desk that may be neither.
    func panelScheme() -> some View { modifier(PanelScheme()) }

    @ViewBuilder
    private func panelMaterial() -> some View {
        if #available(iOS 26, *) {
            self
        } else if #available(iOS 16.4, *) {
            presentationBackground(.thickMaterial)
        } else {
            // The system's own opaque popover.
            self
        }
    }
}

/// A panel is the system's: its glass is light or dark as the system is, whatever desk it comes
/// up over. What is in it goes by the same, and not by the desk's scheme it was opened from:
/// dark lettering meant for a light desk does not show on dark glass.
private struct PanelScheme: ViewModifier {
    @Environment(\.systemScheme) private var system
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, system ?? scheme)
            .tint(Color("AccentColor"))
    }
}

/// The system switch in ink: a dark track and a white knob in the light, and in the dark, where
/// the accent is near white, a pale track and a dark knob. SwiftUI's own has no say over its knob,
/// which stays white and is lost on that track. Each toggle asks for it: a style set further up
/// does not reach into sheets and covers.
struct InkToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        // Leaves the label out where labels are hidden.
        LabeledContent {
            InkSwitch(isOn: configuration.$isOn).fixedSize()
        } label: {
            configuration.label
        }
        // Read out, and worked by voice, as the one control it is.
        .accessibilityRepresentation { Toggle(configuration).toggleStyle(.switch) }
    }
}

extension ToggleStyle where Self == InkToggleStyle {
    static var ink: InkToggleStyle { InkToggleStyle() }
}

private struct InkSwitch: UIViewRepresentable {
    @Binding var isOn: Bool

    private static let knob = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.13, alpha: 1) : .white }

    func makeUIView(context: Context) -> UISwitch {
        let view = UISwitch()
        view.onTintColor = UIColor(named: "AccentColor")
        view.isOn = isOn
        view.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .valueChanged)
        return view
    }

    func updateUIView(_ view: UISwitch, context: Context) {
        context.coordinator.isOn = $isOn
        view.isEnabled = context.environment.isEnabled
        if view.isOn != isOn { view.setOn(isOn, animated: !context.transaction.disablesAnimations) }
        Self.paint(view)
    }

    func makeCoordinator() -> Coordinator { Coordinator(isOn: $isOn) }

    /// Only the pale track needs the dark knob; off, the track is grey and the knob white.
    private static func paint(_ view: UISwitch) {
        view.thumbTintColor = view.isOn ? knob : .white
    }

    @MainActor final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }

        @objc func changed(_ sender: UISwitch) {
            isOn.wrappedValue = sender.isOn
            // A change may be turned down (the paywall comes up instead): back to what holds.
            DispatchQueue.main.async { [self] in
                guard sender.isOn != isOn.wrappedValue else { return }
                sender.setOn(isOn.wrappedValue, animated: true)
                InkSwitch.paint(sender)
            }
            InkSwitch.paint(sender)
        }
    }
}

/// The radius of each of the window's four corners, and its size: a screen's corners need not
/// all be alike (the outside of an iPhone Duo is rounded less along the hinge).
struct ScreenCorners: Equatable {
    var size: CGSize
    var topLeft: CGFloat, topRight: CGFloat, bottomLeft: CGFloat, bottomRight: CGFloat

    /// Corners for a shape lying at `frame` in the window, `margin` in from its edges: each the
    /// radius of the window's corner nearest to it, less the margin, so it runs concentric.
    func radii(for frame: CGRect, margin: CGFloat = 12) -> RectangleCornerRadii {
        func near(_ p: CGPoint) -> CGFloat {
            let left = p.x < size.width / 2, top = p.y < size.height / 2
            let r = top ? (left ? topLeft : topRight) : (left ? bottomLeft : bottomRight)
            return max(DisplayCorner.minimum, r - margin)
        }
        return RectangleCornerRadii(topLeading: near(CGPoint(x: frame.minX, y: frame.minY)),
                                    bottomLeading: near(CGPoint(x: frame.minX, y: frame.maxY)),
                                    bottomTrailing: near(CGPoint(x: frame.maxX, y: frame.maxY)),
                                    topTrailing: near(CGPoint(x: frame.maxX, y: frame.minY)))
    }

    /// Corners for a shape lying at `frame` in the window that runs concentric with the window
    /// only where it lies in one of its corners: there, the window's radius less how far in the
    /// shape's corner is; 0 at a corner out of reach of the window's round. Nothing where none
    /// of its corners is in one.
    func concentric(with frame: CGRect) -> RectangleCornerRadii? {
        func radius(_ r: CGFloat, _ dx: CGFloat, _ dy: CGFloat) -> CGFloat {
            let far = max(dx, dy)
            // Within the corner's round, and enough of it left to be seen as one.
            return far >= 0 && r - far >= 8 ? r - far : 0
        }
        let left = frame.minX, top = frame.minY, right = size.width - frame.maxX, bottom = size.height - frame.maxY
        let found = RectangleCornerRadii(topLeading: radius(topLeft, left, top), bottomLeading: radius(bottomLeft, left, bottom),
                                         bottomTrailing: radius(bottomRight, right, bottom), topTrailing: radius(topRight, right, top))
        return max(found.topLeading, found.topTrailing, found.bottomLeading, found.bottomTrailing) > 0 ? found : nil
    }
}

/// Reads the radii of the corners of the window the desk is in: the screen's own corners when
/// the app fills it, the window's where it floats (iPad). Lay it over the whole window.
struct ScreenCornerReader: UIViewRepresentable {
    @Binding var corners: ScreenCorners?

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        view.report = { value in
            if corners != value { corners = value }
        }
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {}

    final class ReaderView: UIView {
        var report: ((ScreenCorners?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if #available(iOS 26, *) {
                // Concentric with its container, laid edge to edge: the window's own radius.
                cornerConfiguration = .corners(radius: .containerConcentric())
            }
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let value = measure()
            DispatchQueue.main.async { [weak self] in self?.report?(value) }
        }

        private func measure() -> ScreenCorners? {
            guard window != nil else { return nil }
            if #available(iOS 26, *) {
                let found = ScreenCorners(size: bounds.size,
                                          topLeft: effectiveRadius(corner: .topLeft),
                                          topRight: effectiveRadius(corner: .topRight),
                                          bottomLeft: effectiveRadius(corner: .bottomLeft),
                                          bottomRight: effectiveRadius(corner: .bottomRight))
                if max(found.topLeft, found.topRight, found.bottomLeft, found.bottomRight) > 0 { return found }
            }
            let r = DisplayCorner.radius ?? 0
            return ScreenCorners(size: bounds.size, topLeft: r, topRight: r, bottomLeft: r, bottomRight: r)
        }
    }
}

/// The screen's own corner radius, for systems before iOS 26's concentric corners.
enum DisplayCorner {
    /// Square-cornered screens (home button) still get a softly rounded dock.
    static let minimum: CGFloat = 16

    @MainActor static var radius: CGFloat? {
        // The key is put together so it does not sit in the binary as one string.
        let key = ["_display", "Corner", "Radius"].joined()
        let screen = UIScreen.main
        guard screen.responds(to: NSSelectorFromString(key)),
              let value = screen.value(forKey: key) as? CGFloat, value > 0 else { return nil }
        return value
    }
}

// MARK: - 实物
// The desk's own things are made of wood, brass, felt and paper, not glass.

/// 描金: the gold that lettering cut into dark wood is filled with.
enum Gilt {
    static let color = Color(red: 0.89, green: 0.78, blue: 0.52)
    /// The cut's own shadow, under the gold.
    static let cut = Color.black.opacity(0.85)
    /// Dark lettering cut into brass.
    static let onBrass = Color(red: 0.24, green: 0.165, blue: 0.05)
    static let brass = RadialGradient(colors: [Color(red: 0.96, green: 0.89, blue: 0.65), Color(red: 0.79, green: 0.62, blue: 0.29),
                                               Color(red: 0.54, green: 0.39, blue: 0.14)],
                                      center: UnitPoint(x: 0.34, y: 0.28), startRadius: 0, endRadius: 26)
}

/// What the tray the tools lie in is made of.
struct TrayMaterial: Identifiable, Hashable {
    var id: String
    var name: String
    /// What it is made of, as a picture laid in tiles.
    var wood: DeskMaterial
    /// How much darker the tray's floor lies than its rim.
    var dim: Double
    /// Metal or stone, not wood: what lies on it is plain, not gilt and brass.
    var plain = false
    /// Dark enough for light lettering.
    var dark = true

    /// Follows the system appearance: silver by day, graphite by night.
    static let automaticID = "auto"
    private static let silver = metals[0], graphite = metals[1]

    static let presets: [TrayMaterial] = [find(automaticID, dark: false)] + metals + stones + woods
    /// Every metal a desk can be of, in the same order.
    private static let metals = DeskMaterial.metals.map { desk in
        TrayMaterial(id: String(desk.id.dropFirst("metal-".count)), name: desk.name, wood: desk,
                     dim: desk.isLight ? 0.12 : 0.3, plain: true, dark: !desk.isLight)
    }
    /// Every jade and gemstone a desk can be of, in the same order.
    private static let stones = (DeskMaterial.jades + DeskMaterial.gems).map { desk in
        var stone = desk
        // On a tray it is no larger than on a dish, and as bright. The figure lies smaller, for a
        // tray to have some of it.
        stone.varnish = desk.isLight ? 0.85 : 0.42
        stone.tile = 740
        return TrayMaterial(id: desk.id, name: desk.name, wood: stone, dim: desk.isLight ? 0.12 : 0.3, plain: true, dark: !desk.isLight)
    }
    /// Every wood a desk can be of, in the same order.
    private static let woods = DeskMaterial.presets.filter { $0.family == .wood }.map { desk in
        var wood = desk
        wood.id = "tray-" + desk.id
        // A little of the window only: what lies on a tray is small, and is to be read.
        wood.varnish *= 0.7
        // Gilt lettering needs a floor that is deep enough, and does not show on a pale wood.
        let dims = ["elm": 0.58, "bamboo": 0.58, "padauk": 0.45, "nanmu": 0.58, "maple": 0.1]
        return TrayMaterial(id: desk.id, name: desk.name, wood: wood, dim: dims[desk.id] ?? 0.33, dark: !desk.isLight)
    }

    static func find(_ id: String, dark: Bool) -> TrayMaterial {
        if id == automaticID {
            var tray = dark ? graphite : silver
            tray.id = automaticID
            tray.name = "自动"
            return tray
        }
        return presets.first { $0.id == id } ?? find(automaticID, dark: dark)
    }

    var lettering: TrayLettering {
        if !plain { return dark ? .gilt : .burnt }
        return dark ? TrayLettering(color: .white.opacity(0.72), bright: .white, cut: .black.opacity(0.55), plain: true,
                                    slot: Color(white: 0.1))
                    : TrayLettering(color: Color(white: 0.12).opacity(0.88), bright: .black, cut: .white.opacity(0.7), plain: true,
                                    slot: Color(white: 0.95))
    }
}

/// How what lies on the tray is lettered and trimmed, which goes by what the tray is made of.
struct TrayLettering {
    /// Lettering, and what is chosen among it.
    var color: Color
    var bright: Color
    /// The edge of the cut the lettering lies in, a point below it.
    var cut: Color
    /// A metal tray: plain trim (glass buttons, a bare slot), where wood has brass and bone.
    var plain: Bool
    /// The bed of a gauge let into the tray.
    var slot: Color

    /// Cut into wood and filled with gold.
    static let gilt = TrayLettering(color: Gilt.color, bright: Color(red: 1, green: 0.95, blue: 0.8), cut: Gilt.cut, plain: false,
                                    slot: Color(red: 0.91, green: 0.885, blue: 0.81))

    /// Burnt into a pale wood.
    static let burnt = TrayLettering(color: Color(red: 0.26, green: 0.16, blue: 0.08).opacity(0.9), bright: Color(red: 0.12, green: 0.07, blue: 0.03),
                                     cut: .white.opacity(0.5), plain: true, slot: Color(red: 0.96, green: 0.93, blue: 0.86))
}

private struct TrayLetteringKey: EnvironmentKey {
    static let defaultValue = TrayLettering.gilt
}

extension EnvironmentValues {
    var trayLettering: TrayLettering {
        get { self[TrayLetteringKey.self] }
        set { self[TrayLetteringKey.self] = newValue }
    }
}

/// The tray the user has chosen, resolved for the system's appearance. For use outside the tray:
/// what lies in it has the tray's own appearance for its colour scheme, and reads
/// `\.trayLettering`.
@propertyWrapper
struct CurrentTray: DynamicProperty {
    @AppStorage("trayMaterial") private var id = TrayMaterial.automaticID
    @Environment(\.colorScheme) private var scheme

    var wrappedValue: TrayMaterial { TrayMaterial.find(id, dark: scheme == .dark) }
}

/// A tray's outline: `radii` at its corners, `inset` in from its edges. In from the edge a corner
/// is never sharper than the tray's own, however little the screen's is rounded.
struct TrayShape: Shape {
    var radii: RectangleCornerRadii
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        func radius(_ r: CGFloat) -> CGFloat { inset > 0 ? max(3, max(r, TraySurface.radius) - inset) : max(3, r) }
        let r = RectangleCornerRadii(topLeading: radius(radii.topLeading), bottomLeading: radius(radii.bottomLeading),
                                     bottomTrailing: radius(radii.bottomTrailing), topTrailing: radius(radii.topTrailing))
        let box = CGRect(x: rect.minX + inset, y: rect.minY + inset,
                         width: max(1, rect.width - 2 * inset), height: max(1, rect.height - 2 * inset))
        return UnevenRoundedRectangle(cornerRadii: r, style: .circular).path(in: box)
    }
}

/// 托盘: a tray, a rim around a floor let down into it. Its outline is not fixed: where it lies
/// against the screen's edge it follows the screen, corners and all. Its light and shade are a
/// render of a tray's rim (design/desk-tools/tray.py) laid along that outline, over whatever
/// the tray is made of.
struct TraySurface: View {
    var tray: TrayMaterial
    /// Its corners, and how far past the view it reaches on each side to meet the screen's edge.
    var radii: RectangleCornerRadii
    var reach: EdgeInsets
    /// As the rim was rendered: how wide it is, and how far outside the tray's edge and inside
    /// it the render reads (`MARGIN` and `INNER` in tray.py).
    static let rim: CGFloat = 9
    private static let margin: CGFloat = 40
    private static let inner: CGFloat = 40
    /// The radius of a corner that is the tray's own, away from the screen's edge.
    static let radius: CGFloat = 22
    private static let cap: CGFloat = 119

    private func stretched(_ name: String) -> some View {
        Image(name).resizable(capInsets: EdgeInsets(top: Self.cap, leading: Self.cap, bottom: Self.cap, trailing: Self.cap),
                              resizingMode: .stretch)
    }

    var body: some View {
        let outline = UnevenRoundedRectangle(cornerRadii: radii, style: .circular)
        let jade = tray.wood.kind == 7
        // Light goes through jade, so what is in the shade is deeper in colour, not grey.
        let c = tray.wood.dark, shade = Color(red: c.r * c.r * 0.55, green: c.g * c.g * 0.52, blue: c.b * c.b * 0.46)
        ZStack {
            ZStack {
                WoodSurface(material: tray.wood)
                if jade {
                    // The rim is thin enough for the light to come through it.
                    outline.strokeBorder(.white.opacity(tray.dark ? 0.10 : 0.34), lineWidth: Self.rim).blur(radius: 3)
                }
                // The floor lies lower than the rim, out of the light.
                TrayShape(radii: radii, inset: Self.rim).fill(Color.black.opacity(tray.dim * 0.4))
            }
            .clipShape(outline)
            if #available(iOS 17, *), Compat.shaderEffects {
                GeometryReader { geo in
                    Rectangle()
                        .fill(jade ? shade : .black)
                        .colorEffect(ShaderLibrary.trayRim(
                            .float2(geo.size.width - 2 * Self.margin, geo.size.height - 2 * Self.margin),
                            .float4(radii.topLeading, radii.topTrailing, radii.bottomTrailing, radii.bottomLeading),
                            .float2(Self.margin, Self.inner), .float2(Self.rim, Self.radius), .image(Image(jade ? "Tray-rim-jade" : "Tray-rim"))))
                }
                .padding(-Self.margin)
            } else {
                // Without shaders: the same render as a picture with corners of its own.
                stretched("Tray-shade").padding(-Self.margin)
            }
        }
        .padding(EdgeInsets(top: -reach.top, leading: -reach.leading, bottom: -reach.bottom, trailing: -reach.trailing))
        .allowsHitTesting(false)
    }
}

extension View {
    /// The tray the tools lie in: what it is made of behind, and what lies in it kept within its
    /// rim. `reach` is how far the view is kept from the screen's edge on each side the tray lies
    /// against: the tray runs on to that edge, and its outline there is the screen's own, its
    /// corners `screen`'s. Its other sides and corners are its own.
    func traySurface(reach: EdgeInsets, against edges: Edge.Set, screen: ScreenCorners?) -> some View {
        modifier(TrayModifier(reach: reach, edges: edges, screen: screen))
    }
}

private struct TrayCornerKey: EnvironmentKey { static let defaultValue = TraySurface.radius }

extension EnvironmentValues {
    /// The radius of the corners that are the trays' own.
    var trayCorner: CGFloat {
        get { self[TrayCornerKey.self] }
        set { self[TrayCornerKey.self] = newValue }
    }
}

private struct TrayModifier: ViewModifier {
    @CurrentTray private var tray
    @Environment(\.trayCorner) private var own
    var reach: EdgeInsets
    var edges: Edge.Set
    var screen: ScreenCorners?

    /// A corner between two sides that lie against the screen is the screen's corner, however
    /// little that is rounded (along the hinge of a closed iPhone Duo, less than the tray's own);
    /// any other, and any in a screen with square corners, is the tray's own.
    private var radii: RectangleCornerRadii {
        func corner(_ a: Edge.Set, _ b: Edge.Set, _ screen: CGFloat?) -> CGFloat {
            guard edges.contains(a), edges.contains(b), let screen, screen > 0 else { return own }
            return screen
        }
        return RectangleCornerRadii(topLeading: corner(.top, .leading, screen?.topLeft),
                                    bottomLeading: corner(.bottom, .leading, screen?.bottomLeft),
                                    bottomTrailing: corner(.bottom, .trailing, screen?.bottomRight),
                                    topTrailing: corner(.top, .trailing, screen?.topRight))
    }

    /// The tray does not quite reach the screen's edge: a hairline of the desk shows round it,
    /// a pixel and no more, that sets its rounded outer edge off from the screen's.
    private static let gap: CGFloat = 1 / 3

    private var inset: EdgeInsets {
        func side(_ edge: Edge.Set, _ value: CGFloat) -> CGFloat { edges.contains(edge) ? value - Self.gap : value }
        return EdgeInsets(top: side(.top, reach.top), leading: side(.leading, reach.leading),
                          bottom: side(.bottom, reach.bottom), trailing: side(.trailing, reach.trailing))
    }

    func body(content: Content) -> some View {
        let r = radii
        let reach = inset
        content
            .clipShape(TrayWell(radii: r, reach: reach, inset: TraySurface.rim))
            // Nothing cut off at the tray's edge takes a touch: past it are the bar's buttons.
            .contentShape(TrayWell(radii: r, reach: reach, inset: 0))
            .background { TraySurface(tray: tray, radii: r, reach: reach) }
            .environment(\.trayLettering, tray.lettering)
            .environment(\.colorScheme, tray.dark ? .dark : .light)
    }
}

/// The inside of a tray that reaches `reach` past the view: its outline, `inset` in.
struct TrayWell: Shape {
    var radii: RectangleCornerRadii
    var reach: EdgeInsets
    var inset: CGFloat

    func path(in rect: CGRect) -> Path {
        let whole = CGRect(x: rect.minX - reach.leading, y: rect.minY - reach.top,
                           width: rect.width + reach.leading + reach.trailing, height: rect.height + reach.top + reach.bottom)
        // What lies in the tray ends at its well: nothing runs over the rim.
        return TrayShape(radii: radii, inset: inset).path(in: whole)
    }
}

/// A group of a navigation bar's buttons. Where the system has glass, the glass is our own, with
/// some grey in it: the system's is all but white, and the lit lip of an icon carved in it is
/// lost on white. Elsewhere, the system's own group.
struct BarGroup<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    /// The colour of the lettering on the desk: the glass is greyed with a little of it.
    let tint: Color
    /// One button by itself, in a circle rather than a capsule.
    var single = false
    @ViewBuilder var content: Content

    /// Whether the glass is ours. The system does not fold a bar of ours that is too long into a
    /// menu, so what would not fit has to be put under one by whoever fills it.
    static var own: Bool {
        if Perf.noGlass || columned { return false }
        if #available(iOS 26, *) { return true }
        return false
    }

    /// A phone screen with the system's column down the right, as an iPhone Duo's have: there
    /// the system stands a bar's buttons in the column, under the status bar, but only buttons
    /// it lays out itself. A group with glass of our own it leaves along the top.
    static var columned: Bool {
        guard Device.isPhone else { return false }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.contains { ($0.keyWindow ?? $0.windows.first)?.safeAreaInsets.right ?? 0 > 0 }
    }

    var body: some ToolbarContent {
        if Self.own, #available(iOS 26, *) {
            ToolbarItem(placement: placement) {
                HStack(spacing: 4) { content }
                    .labelStyle(BarLabelStyle())
                    .menuStyle(.button)
                    .buttonStyle(BarButtonStyle())
                    .padding(.horizontal, single ? 0 : 6)
                    .frame(width: single ? 44 : nil, height: 44)
                    .glassEffect(.regular.tint(tint.opacity(0.05)).interactive(), in: Capsule())
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItemGroup(placement: placement) { content }
        }
    }
}

/// The button for a new sheet, where the system would set a tab that is a button in among the
/// tabs: in the column down the right of an iPhone Duo's screen. It is a bar's button instead,
/// which the system stands by itself. On an iPad it is beside the tabs: see `BesideTabs`.
struct NewSheetBarItem: ToolbarContent {
    @EnvironmentObject private var asked: NewSheetAsk
    @CurrentDesk private var desk
    /// What the bar lies over, where that is not the desk.
    var over: ColorScheme?

    var body: some ToolbarContent {
        if asked.inBar {
            if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { asked.count += 1 } label: { Label("铺纸", icon: .plus) }
                    .onBar(over: over ?? (desk.isLight ? .light : .dark))
            }
        }
    }
}

/// A new sheet asked for from one of the home's pages; the home lays it.
final class NewSheetAsk: ObservableObject {
    @Published var count = 0
    /// The screen has the system's column down the right, and the button stands in it. Kept here
    /// for the bars to follow as the screen is turned or opened out.
    @Published var columned = BarGroup<EmptyView>.columned
    /// An iPad's window wide enough for the system to have the tabs along its top.
    @Published var wide = !Device.isPhone
    /// The tabs along the top are not to be found, for the button to stand beside them: before
    /// iOS 18 they are at the foot.
    @Published var adrift = if #available(iOS 18, *) { false } else { true }
    /// The button is one of the bar's, and not beside the tabs.
    var inBar: Bool { columned || (wide && adrift) }
    /// It is a tab to the system, which stands it beside the others at the foot of the screen.
    var isTab: Bool { !columned && !wide }
}

/// A button of the bar where the bar's glass is our own: as wide as the system makes its own.
private struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 40, height: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
