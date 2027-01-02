import SwiftUI

/// The welcome's second page: the desk itself, to be made one's own before anything is written on
/// it. What is chosen is laid out as it will be, a sheet on the felt and the tray with its dishes
/// on the desk, over the same choices the desk's own page has; they are kept as that page keeps
/// them, so the sheet that follows, and every work after it, lies on this desk.
struct OnboardingDesk: View {
    /// The screen's safe area: the welcome this page stands in runs under all of it.
    let safe: EdgeInsets
    /// Told where everything on the page lies: what is on the desk goes over to the next page.
    let stage: CrossingStage
    let next: () -> Void

    @CurrentDesk private var desk
    @Environment(\.crease) private var crease
    @State private var group = DeskGroup.desk

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            // Wider than it is tall, the choices go down the right, the desk beside them.
            let beside = size.width > size.height
            ZStack {
                WoodSurface()
                if beside {
                    let side = crease.map { size.width - $0 } ?? min(440, size.width * 0.46)
                    HStack(spacing: 0) {
                        VStack(spacing: 12) {
                            words
                            preview(CGSize(width: size.width - side - max(safe.leading, 16), height: size.height), beside: true)
                        }
                        .padding(.top, OnboardingView.marks(safe) + 24)
                        .padding(.bottom, max(safe.bottom, 16))
                        .padding(.leading, max(safe.leading, 16))
                        choices(foot: max(safe.bottom, 16))
                            // On an iPhone Duo opened out they run on under the time: it ends above
                            // the first of them, and only the dishes' own switch keeps clear of it.
                            .environment(\.panelHeadInset, Device.isPhone ? max(0, safe.trailing - 20) : 0)
                            .padding(.trailing, Device.isPhone ? 0 : safe.trailing)
                            .frame(width: side)
                            .background(sheet.fill(OnboardingView.panel).shadow(color: .black.opacity(0.18), radius: 16, x: -3))
                            .placed { stage.from.panel = $0 }
                            // Clear of the marks of how far through the welcome this is.
                            .padding(.top, OnboardingView.marks(safe) + 24)
                    }
                } else {
                    VStack(spacing: 0) {
                        words
                            .padding(.top, OnboardingView.marks(safe) + 24)
                            // Clear of the time down the side, where that is where it is.
                            .padding(.horizontal, max(24, safe.leading, safe.trailing))
                        preview(size, beside: false)
                            .frame(height: size.height * 0.34)
                            .padding(.top, 12)
                            .padding(.bottom, 14)
                        choices(foot: max(safe.bottom, 20) + 8)
                            .frame(maxWidth: 640)
                            .frame(maxWidth: .infinity)
                            .background(sheet.fill(OnboardingView.panel).shadow(color: .black.opacity(0.18), radius: 16, y: -3))
                            .placed { stage.from.panel = $0 }
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private var sheet: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
    }

    private var words: some View {
        VStack(spacing: 6) {
            Text("布置你的书桌")
                .font(.system(size: 22, weight: .semibold, design: .serif))
                .foregroundStyle(desk.textColor)
            Text("挑喜欢的材质，以后随时能换")
                .font(.system(size: 14))
                .foregroundStyle(desk.textColor.opacity(0.7))
        }
        .shadow(color: desk.textShadow, radius: 3, y: 1)
        .multilineTextAlignment(.center)
        .placed { stage.from.words = $0 }
    }

    /// The desk as it is chosen so far. `room` is what its dishes are sized to.
    private func preview(_ room: CGSize, beside: Bool) -> some View {
        let dish = min(116, (room.width - 120) / 3, room.height * (room.width > room.height * 0.7 ? 0.14 : 0.095))
        return VStack(spacing: 14) {
            Color.clear
                .overlay {
                    TrialSheet()
                        .aspectRatio(1.45, contentMode: .fit)
                        .placed { stage.from.sheet = $0 }
                        .padding(14)
                }
                .background { FeltMat() }
                .placed { stage.from.felt = $0 }
                .accessibilityHidden(true)
            TrayPreview(vertical: false, dish: dish, placed: { stage.from.dishes[$0] = $1 })
                // The tray is all here, not run off the screen's edge: as deep below as above.
                .padding(.bottom, 8)
                .traySurface(reach: EdgeInsets(), against: [], screen: nil)
                .placed { stage.from.tray = $0 }
        }
        // Over the choices it is no wider than its dishes ask for: on a short, wide screen, where
        // they are small, the tray and the felt would lie mostly empty from edge to edge.
        .frame(maxWidth: beside ? 560 : min(560, dish * 4.9))
        .padding(.horizontal, 16)
    }

    /// The choices run on under the dial and the button to the panel's foot, going out of focus from
    /// about the dial on. `foot` is how far above that foot the button stands.
    private func choices(foot: CGFloat) -> some View {
        ScrollView {
            DeskPanel(group: group, inPanel: true)
                .environment(\.footBlur, FootBlur(reach: foot + Self.button + Self.gap + DialSize.thickness / 2, full: 0))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Self.gap) {
                // Where the dial is: it lies over all of the panel, as its menu opens up over it.
                Color.clear.frame(height: DialSize.thickness).allowsHitTesting(false)
                Button(action: next) {
                    Text("继续")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(OnboardingView.onFill)
                        .frame(minWidth: 220, minHeight: Self.button)
                        .background(Capsule().fill(OnboardingView.fill))
                }
                .buttonStyle(Solid())
            }
            .padding(.top, 10)
            .padding(.bottom, foot)
            .frame(maxWidth: .infinity)
        }
        .modifier(NoFootEdge())
        .coordinateSpace(.named(FootBlur.space))
        .overlay { GroupDial(group: $group).padding(.bottom, foot + Self.button + Self.gap) }
        .clipShape(sheet)
    }

    private static let button: CGFloat = 54
    private static let gap: CGFloat = 14
}

/// How what scrolls blurs more and more toward the foot of the space it scrolls in, `space`. The
/// system's own soft edge does as much, but how far up it reaches differs from one iOS to the next.
struct FootBlur: Equatable {
    static let space = "choices"
    /// How far above the foot it begins, and how far above it is at its full strength.
    let reach: CGFloat
    let full: CGFloat
}

extension EnvironmentValues {
    /// Set where a desk panel's swatches are to blur toward the foot.
    @Entry var footBlur: FootBlur?
    /// Whether the foot blur shader is currently active for this subtree. Toggling this instead of
    /// nilling `footBlur` keeps the view structure intact so switching groups does not rebuild grids.
    @Entry var footBlurActive = true
    /// How much of a desk panel's width, at its right, what stands at its very top leaves free.
    @Entry var panelHeadInset: CGFloat = 0
}

extension View {
    /// Goes out of focus at the foot, where the panel this is in does. Only for what SwiftUI draws
    /// itself: a control of UIKit's, a segmented picker say, cannot be drawn through a shader.
    /// It is drawn aside whole for that, as large as all that is drawn in it, in several textures:
    /// what in it can be out of sight is to be `leftOutUnseen`.
    func blursAtFoot() -> some View { modifier(BlursAtFoot()) }

    /// A row of something that `blursAtFoot`: not drawn while none of it, nor of its blur, is on the
    /// screen. All the swatches drawn each time took enough memory for the system to kill the app
    /// on a 3 GB iPad.
    func leftOutUnseen() -> some View { modifier(LeftOutUnseen()) }
}

private struct LeftOutUnseen: ViewModifier {
    @Environment(\.footBlur) private var blur
    @Environment(\.footBlurActive) private var active

    func body(content: Content) -> some View {
        if blur != nil, Compat.shaderEffects {
            let active = active
            content.visualEffect { view, proxy in
                guard active else { return view.opacity(0) }
                let seen = proxy.bounds(of: .named(FootBlur.space))
                // Further than the blur carries anything.
                let out = BlursAtFoot.radius * 2
                let shown = seen.map { $0.maxY > -out && $0.minY < proxy.size.height + out } ?? true
                return view.opacity(shown ? 1 : 0)
            }
        } else {
            content
        }
    }
}

private struct BlursAtFoot: ViewModifier {
    static let radius: CGFloat = 18
    @Environment(\.footBlur) private var blur
    @Environment(\.footBlurActive) private var active

    func body(content: Content) -> some View {
        if let blur, Compat.shaderEffects {
            let radius = Self.radius
            let active = active
            content.visualEffect { view, proxy in
                // Where the foot is, in what is scrolled.
                let end = proxy.bounds(of: .named(FootBlur.space))?.maxY ?? .greatestFiniteMagnitude
                let from = Shader.Argument.float(end - blur.reach), to = Shader.Argument.float(end - blur.full)
                return view
                    .layerEffect(
                        ShaderLibrary.footBlur(.float2(1, 0), from, to, .float(radius), .float(0)),
                        maxSampleOffset: CGSize(width: radius, height: 0),
                        isEnabled: active
                    )
                    .layerEffect(
                        ShaderLibrary.footBlur(.float2(0, 1), from, to, .float(radius), .float(0.45)),
                        maxSampleOffset: CGSize(width: 0, height: radius),
                        isEnabled: active
                    )
            }
        } else {
            content
        }
    }
}

/// Without the system's own effect at the foot, where there is one.
private struct NoFootEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            content
        }
    }
}

/// Smaller while it is held rather than paler: the choices go off as they were the moment it
/// was let go, and a paler button would show what is under it all the way out.
private struct Solid: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A bare sheet with the one cell on it that the next page has, ruled as the sheet there is
/// (`style` 3 in Paper.metal): it takes this one's place.
struct TrialSheet: View {
    var ruled = true
    var paper = PaperKind.presets[0]

    /// How large the cell on a sheet of a size is.
    static func cell(in size: CGSize) -> CGFloat { min(size.width, size.height) * 0.82 }

    var body: some View {
        Rectangle()
            .fill(paper.tint.color)
            .overlay {
                if ruled {
                    GeometryReader { geo in
                        let side = Self.cell(in: geo.size)
                        Cell(paper: paper).frame(width: side, height: side).position(x: geo.size.width / 2, y: geo.size.height / 2)
                    }
                }
            }
            .modifier(TornEdge(radius: 3, scale: 0.6))
    }

    struct Cell: View {
        var paper = PaperKind.presets[0]
        var body: some View {
            GeometryReader { geo in
                let cell = CGRect(origin: .zero, size: geo.size)
                let color = paper.guide.color
                let line = cell.width * 0.0115, dash = cell.width * 0.0225
                Path(cell).stroke(color.opacity(0.55), lineWidth: line)
                Path { path in
                    path.move(to: CGPoint(x: cell.midX, y: cell.minY))
                    path.addLine(to: CGPoint(x: cell.midX, y: cell.maxY))
                    path.move(to: CGPoint(x: cell.minX, y: cell.midY))
                    path.addLine(to: CGPoint(x: cell.maxX, y: cell.midY))
                }
                .stroke(color.opacity(0.33), style: StrokeStyle(lineWidth: line * 0.6, dash: [dash, dash], dashPhase: dash))
                // The slanting ones are broken as far across as those are along.
                Path { path in
                    path.move(to: CGPoint(x: cell.minX, y: cell.minY))
                    path.addLine(to: CGPoint(x: cell.maxX, y: cell.maxY))
                    path.move(to: CGPoint(x: cell.minX, y: cell.maxY))
                    path.addLine(to: CGPoint(x: cell.maxX, y: cell.minY))
                }
                .stroke(color.opacity(0.33), style: StrokeStyle(lineWidth: line * 0.6, dash: [dash * 1.414, dash * 1.414], dashPhase: dash * 1.414))
            }
        }
    }
}

extension View {
    /// Says where in the window it lies, whenever that changes.
    func placed(_ tell: @escaping (CGRect) -> Void) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tell($0) }
    }
}
