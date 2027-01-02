import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private struct PanelSection<Content: View>: View {
    let title: LocalizedStringKey
    /// The state it is in, at the far end of the heading.
    var note: LocalizedStringKey?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).fontWeight(.semibold)
                if let note {
                    Spacer()
                    Text(note)
                }
            }
            .font(.system(size: 13, design: .serif))
            .foregroundStyle(.secondary)
            .leftOutUnseen()
            content
        }
    }
}

/// The half of a swatch below its diagonal, from the lower left corner to the upper right.
private struct LowerHalf: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// The swatch of a choice that follows light and dark mode: what it is in each, either side of
/// the diagonal. Any other choice is `plain`.
private struct ModeSwatch<Swatch: View>: View {
    let follows: Bool
    @ViewBuilder let swatch: (_ dark: Bool) -> Swatch
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if follows {
                swatch(false).overlay { swatch(true).clipShape(LowerHalf()) }
            } else {
                swatch(scheme == .dark)
            }
        }
        .environment(\.swatch, true)
    }
}

/// The choices of one material, each a piece of it with its name below. The desk, the felt and
/// the tray are all chosen so, in pieces of one size.
private struct SwatchGrid<Item: Identifiable, Swatch: View>: View where Item.ID == String {
    let title: LocalizedStringKey
    let items: [Item]
    @Binding var chosen: String
    let name: (Item) -> String
    let follows: (Item) -> Bool
    @ViewBuilder let swatch: (_ item: Item, _ dark: Bool) -> Swatch

    private static var columns: Int { 4 }

    var body: some View {
        let across = Self.columns
        let rows = (items.count + across - 1) / across
        PanelSection(title: title) {
            VStack(spacing: 12) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(0..<across, id: \.self) { col in
                            let index = row * across + col
                            if index < items.count {
                                let item = items[index]
                                let selected = item.id == chosen
                                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                                Button {
                                    chosen = item.id
                                } label: {
                                    VStack(spacing: 5) {
                                        Color.clear
                                            .aspectRatio(4 / 3, contentMode: .fit)
                                            .overlay { ModeSwatch(follows: follows(item)) { swatch(item, $0) } }
                                            .clipShape(shape)
                                            .overlay(shape.strokeBorder(Color.primary.opacity(selected ? 0.9 : 0.12), lineWidth: selected ? 2.5 : 1))
                                        Text(verbatim: name(item)).font(.system(size: 11, weight: selected ? .semibold : .regular, design: .serif))
                                            // A long name takes a second line: all of them stay one size.
                                            .multilineTextAlignment(.center)
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .top)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            } else {
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .leftOutUnseen()
                }
            }
        }
    }
}

private struct ChoiceChip: View {
    let title: LocalizedStringKey
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(Capsule().fill(selected ? Color.primary.opacity(0.88) : Color.primary.opacity(0.07)))
                .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Rubber

/// The rubber: a round one of a chosen size, or one that empties a guide cell at a touch.
struct EraserPanel: View {
    @ObservedObject var session: DeskSession
    /// The sheet has guides, so there are cells to empty.
    let hasGuides: Bool

    private var mode: EraserMode { hasGuides ? session.eraserMode : .free }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PanelSection(title: "擦除方式") {
                HStack(spacing: 8) {
                    ChoiceChip(title: "自由擦除", selected: mode == .free) { session.eraserMode = .free }
                    ChoiceChip(title: "整格擦除", selected: mode == .cell) { session.eraserMode = .cell }
                        .disabled(!hasGuides)
                        .opacity(hasGuides ? 1 : 0.4)
                }
                Text(hasGuides ? (mode == .cell ? "点一下或划过，整格的字迹一并擦去。" : "像橡皮一样，擦去笔尖划过的地方。")
                               : "整格擦除需要先在纸张设置里开启格线。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if mode == .free {
                PanelSection(title: "橡皮大小") {
                    HStack(spacing: 12) {
                        PanelSlider(title: nil, value: $session.eraserSize.double, range: 0.3...8, low: .dotSmall, high: .dotLarge, named: "橡皮大小")
                        // A hint of the size, not to scale.
                        ZStack {
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.55), lineWidth: 1.5)
                                .background(Circle().fill(Color.primary.opacity(0.08)))
                                .frame(width: 5 + session.eraserSize * 7, height: 5 + session.eraserSize * 7)
                        }
                        .frame(width: 62, height: 62)
                    }
                    Text("\(String(format: "%.1f", session.eraserSize)) 厘米")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(20)
        .panelWidth(340)
    }
}

// MARK: - 特效

/// 特效: things that happen on the sheet without being part of the work. Snow, and moss.
/// A slider of the panels' own: its name and its reading above a broad track, which may be
/// painted with what it sets (色温: the colours of the light from one end to the other).
struct PanelSlider: View {
    /// Its name above the track; without one the track stands alone, under a heading of its own.
    let title: LocalizedStringKey?
    @Binding var value: Double
    let range: ClosedRange<Double>
    var reading: String?
    /// Symbols at the track's two ends, for what less and more of it is.
    var low: Icon?
    var high: Icon?
    /// Words at the two ends, in place of symbols.
    var lowText: LocalizedStringKey?
    var highText: LocalizedStringKey?
    /// What it is called aloud, where it has no title.
    var named: LocalizedStringKey?
    /// What the track is painted with from end to end, in place of a fill up to the value.
    var colours: [Color]?
    /// Where the fill starts from: the middle, for a value that goes either way.
    var origin: Double?
    /// What it goes by, where it is not set to anything between: under the finger, at a tap,
    /// and stepped by VoiceOver alike.
    var step: Double?
    /// When the finger lets go.
    var ended: () -> Void = {}

    private static let knob: CGFloat = 26
    /// Where the value was (0…1) when the finger took the knob.
    @State private var held: Double?
    /// The finger is on the knob. It is the gesture's own, and so goes back by itself when the
    /// drag is taken away (the panel scrolled, the sheet pulled down) and never ends.
    @GestureState private var dragging = false

    /// Sets the value to `part` (0…1) of the way along, on a step where it has them.
    private func set(_ part: Double) {
        var to = range.lowerBound + min(1, max(0, part)) * (range.upperBound - range.lowerBound)
        if let step, step > 0 { to = range.lowerBound + ((to - range.lowerBound) / step).rounded() * step }
        value = min(range.upperBound, max(range.lowerBound, to))
    }
    private var part: Double { (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                HStack {
                    Text(title).font(.system(size: 13))
                    Spacer()
                    if let reading {
                        Text(verbatim: reading).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            GeometryReader { geo in
                let run = max(1, geo.size.width - Self.knob - 4)
                let x = 2 + Self.knob / 2 + run * part
                let from = 2 + Self.knob / 2 + run * ((origin ?? range.lowerBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    if let colours {
                        Capsule().fill(LinearGradient(colors: colours, startPoint: .leading, endPoint: .trailing))
                        Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
                    } else {
                        Capsule().fill(.primary.opacity(0.1))
                        // Filled from where it starts to where it is, and on round the knob: its end
                        // is a ring about the knob, not an edge that shows from behind it.
                        let round = Self.knob / 2 + 2
                        Capsule()
                            .fill(.primary.opacity(0.55))
                            .frame(width: abs(x - from) + (origin == nil ? x - abs(x - from) + round : 2 * round))
                            .offset(x: origin == nil ? 0 : min(x, from) - round)
                        HStack {
                            // The near end is under the fill, unless the fill starts from the middle.
                            if let low { IconView(low, size: 19, inverted: origin == nil) }
                            if let lowText {
                                Text(lowText).foregroundStyle(origin == nil ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary))
                            }
                            Spacer()
                            if let high { IconView(high, size: 19) }
                            if let highText { Text(highText) }
                        }
                        .font(.system(size: 13, weight: .medium, design: .serif))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                    }
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                        .overlay { Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
                        .frame(width: Self.knob, height: Self.knob)
                        // Taken by the knob alone, a finger's width of it: anywhere else on the
                        // track a drag is the panel's to scroll with.
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                        // Measured against the screen, not the knob: the knob moves under the
                        // finger, and a drag measured by what moves chases itself back and forth.
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .updating($dragging) { _, on, _ in on = true }
                            .onChanged { drag in
                                let began = held ?? part
                                held = began
                                set(began + drag.translation.width / run)
                            })
                        .offset(x: x - Self.knob / 2 - 10)
                }
                .contentShape(Rectangle())
                // A tap on the track sends the knob there.
                .onTapGesture { at in
                    set((at.x - 2 - Self.knob / 2) / run)
                    ended()
                }
            }
            .frame(height: Self.knob + 4)
            // Less is to the left whichever way the language reads, as the finger's travel is.
            .environment(\.layoutDirection, .leftToRight)
            // Let go, or taken away: either way the drag is over.
            .onChanged(of: dragging) { on in
                guard !on else { return }
                held = nil
                ended()
            }
            .accessibilityElement()
            .accessibilityLabel(title ?? named ?? "")
            .accessibilityValue(Text(verbatim: reading ?? "\(Int((part * 100).rounded()))%"))
            .accessibilityAdjustableAction { way in
                let step = step ?? (range.upperBound - range.lowerBound) / 20
                value = min(range.upperBound, max(range.lowerBound, value + (way == .increment ? step : -step)))
                ended()
            }
        }
    }
}

/// What 光影 looks like, small: the shadow of `style` across a sheet on a desk.
struct LightThumb: View {
    let style: String

    var body: some View {
        ZStack {
            Color(red: 0.78, green: 0.74, blue: 0.68)
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(red: 0.97, green: 0.96, blue: 0.93))
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
            if let picture = UIImage(named: "Light-\(style)") {
                Color.clear.overlay { Image(uiImage: picture).resizable().scaledToFill() }
                    .blendMode(.multiply)
            }
        }
        .compositingGroup()
        .clipped()
    }
}

/// What 下雪 looks like, small: one stroke on red paper with the snow lying on it, as the app
/// itself drew it, and more coming down.
struct SnowThumb: View {
    /// Flakes: where, how large, and how far out of focus.
    private static let flakes: [(x: Double, y: Double, r: Double, soft: Double)] = [
        (0.09, 0.2, 1.3, 0), (0.22, 0.52, 0.9, 0), (0.3, 0.12, 2.4, 1.2), (0.82, 0.16, 1.2, 0), (0.93, 0.5, 2.2, 1.1),
        (0.12, 0.8, 1.1, 0), (0.84, 0.82, 1.4, 0), (0.72, 0.36, 0.8, 0), (0.05, 0.56, 2.0, 1.0),
    ]

    var body: some View {
        Color(red: 0.72, green: 0.1, blue: 0.08)
            .overlay { Image("SnowThumb").resizable().scaledToFill() }
            .overlay {
                Canvas { context, size in
                    for flake in Self.flakes {
                        let spot = CGRect(x: size.width * flake.x - flake.r, y: size.height * flake.y - flake.r,
                                          width: flake.r * 2, height: flake.r * 2)
                        var layer = context
                        if flake.soft > 0 { layer.addFilter(.blur(radius: flake.soft)) }
                        layer.fill(Path(ellipseIn: spot), with: .color(.white.opacity(flake.soft > 0 ? 0.6 : 0.92)))
                    }
                }
            }
            .clipped()
    }
}

/// What 青苔 looks like, small: the stroke of `SnowThumb` on white, with moss along its top in
/// place of the snow, as the app itself drew it.
struct MossThumb: View {
    var body: some View {
        Color.white
            .overlay { Image("MossThumb").resizable().scaledToFill() }
            .clipped()
    }
}

/// What 投影 looks like, small: a stroke and its shadow, as the app itself drew them.
struct ShadowThumb: View {
    var body: some View {
        Color(red: 0.95, green: 0.93, blue: 0.88)
            .overlay { Image("ShadowThumb").resizable().scaledToFill() }
            .clipped()
    }
}

/// 特效: what there is, each with a picture of what it does and whether it is on; under them,
/// the settings of the one chosen.
struct EffectsPanel: View {
    @ObservedObject var session: DeskSession
    /// The work's snow, nil when it does not snow on it.
    @Binding var snow: SnowEffect?
    /// The work's moss, nil when there is none on it.
    @Binding var moss: MossEffect?
    /// The shadow of the work's ink, nil when it has none.
    @Binding var shadow: CastShadow?
    /// 光影: the light across the desk. The desk's, not the work's.
    @AppStorage("deskLight") private var light = ""
    @AppStorage(DeskLight.Keys.last) private var lastLight = "window"
    @AppStorage(DeskLight.Keys.warmth) private var warmth = DeskLight.daylight
    @AppStorage(DeskLight.Keys.angle) private var angle = 0.0
    @AppStorage(DeskLight.Keys.speed) private var speed = 0.3
    @AppStorage(DeskLight.Keys.wind) private var wind = 0.35
    @AppStorage(DeskLight.Keys.size) private var lightSize = 1.0
    @AppStorage(DeskLight.Keys.slant) private var slant = 0.0
    @AppStorage(DeskLight.Keys.power) private var power = DeskLight.strength

    private enum Effect: Hashable { case snow, moss, shadow, light }
    /// The one whose settings are shown.
    @State private var shown: Effect?

    private var snowing: Binding<Bool> {
        Binding(get: { snow != nil }, set: {
            snow = $0 ? SnowEffect(size: session.snowSize) : nil
        })
    }
    private var mossy: Binding<Bool> {
        Binding(get: { moss != nil }, set: {
            var new = session.moss
            new.fill = nil
            moss = $0 ? new : nil
        })
    }
    private var casting: Binding<Bool> {
        Binding(get: { shadow != nil }, set: { shadow = $0 ? session.shadow : nil })
    }
    private var lit: Binding<Bool> {
        Binding(get: { !light.isEmpty }, set: { light = $0 ? lastLight : "" })
    }

    /// Shows an effect on the sheet without it being the work's yet.
    var preview: (SheetEffect) -> Void = { _ in }
    /// The size under the finger. The work and the desk take it when the slider is let go:
    /// at every step of the way it would have the whole desk laid out again.
    @State private var dragged: Double?
    /// The same of how fast the moss is to grow.
    @State private var draggedSpeed: Double?

    private var size: Binding<Double> {
        Binding(get: { dragged ?? snow?.size ?? session.snowSize }, set: {
            dragged = $0
            if let shown = SheetEffect(snow: $0, moss: moss, cast: shadow) { preview(shown) }
        })
    }
    private var thickness: Binding<Double> {
        Binding(get: { dragged ?? moss?.size ?? session.moss.size }, set: {
            dragged = $0
            var tried = moss ?? session.moss
            tried.size = $0
            if let shown = SheetEffect(snow: snow?.size, moss: tried, cast: shadow) { preview(shown) }
        })
    }
    private var growth: Binding<Double> {
        Binding(get: { draggedSpeed ?? moss?.speed ?? session.moss.speed }, set: { draggedSpeed = $0 })
    }
    /// The shadow under the finger, as `dragged`.
    @State private var draggedShadow: CastShadow?
    private func casts(_ part: WritableKeyPath<CastShadow, Double>) -> Binding<Double> {
        Binding(get: { (draggedShadow ?? shadow ?? session.shadow)[keyPath: part] }, set: {
            var tried = draggedShadow ?? shadow ?? session.shadow
            tried[keyPath: part] = $0
            draggedShadow = tried
            if let shown = SheetEffect(snow: snow?.size, moss: moss, cast: tried) { preview(shown) }
        })
    }
    private func setShadow() {
        guard let draggedShadow else { return }
        shadow = draggedShadow
        session.shadow = draggedShadow
        self.draggedShadow = nil
    }
    /// One of what comes with the moss.
    private func extra(_ name: LocalizedStringKey, _ part: WritableKeyPath<MossEffect, Bool>) -> some View {
        Toggle(isOn: Binding(get: { moss?[keyPath: part] ?? false }, set: {
            moss?[keyPath: part] = $0
            session.moss[keyPath: part] = $0
        })) {
            Text(name).font(.system(size: 14, design: .serif))
        }
        .toggleStyle(.ink)
    }

    private static let warmColours: [Color] = stride(from: DeskLight.warmths.lowerBound, through: DeskLight.warmths.upperBound, by: 470).map {
        let c = DeskLight.colour(kelvin: $0)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    private func card<Picture: View>(_ effect: Effect, _ name: LocalizedStringKey, on: Bool, @ViewBuilder picture: () -> Picture) -> some View {
        let chosen = (shown ?? .snow) == effect
        return Button { shown = effect } label: {
            VStack(alignment: .leading, spacing: 6) {
                picture()
                    .frame(height: 62)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.14)), lineWidth: chosen ? 2 : 0.5)
                    }
                Text(name)
                    .font(.system(size: 13, weight: chosen ? .semibold : .regular, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            // Whether it is on, to be seen without opening it.
            .overlay(alignment: .topTrailing) {
                Text(on ? "开" : "关")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(on ? .black : .white.opacity(0.85))
                    .background(on ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.4)), in: Capsule())
                    .padding(5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func heading(_ name: LocalizedStringKey, _ about: LocalizedStringKey, on: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: on) {
                Text(name).font(.system(size: 16, weight: .semibold, design: .serif))
            }
            .toggleStyle(.ink)
            Text(about)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var snowSettings: some View {
        heading("下雪", "雪从纸的上方落下，积在笔画上。擦掉笔画，上面的雪也会掉下去。", on: snowing)
        if snow != nil {
            PanelSlider(title: "雪的大小", value: size, range: 0...1, low: .snowflake, high: .cloudSnow) {
                guard let dragged else { return }
                snow?.size = dragged
                session.snowSize = dragged
                self.dragged = nil
            }
        }
    }

    @ViewBuilder
    private var mossSettings: some View {
        heading("青苔", "青苔沿着笔画的上沿慢慢长出来。擦掉笔画，青苔也会脱落；下雪时，苔上会落一层薄雪。", on: mossy)
        if moss != nil {
            PanelSlider(title: "茂密程度", value: thickness, range: 0...1, low: .sprout, high: .sproutLush) {
                guard let dragged else { return }
                moss?.size = dragged
                session.moss.size = dragged
                self.dragged = nil
            }
            PanelSlider(title: "生长速度", value: growth, range: 0...1, low: .tortoise, high: .hare) {
                guard let draggedSpeed else { return }
                moss?.speed = draggedSpeed
                session.moss.speed = draggedSpeed
                self.draggedSpeed = nil
            }
            VStack(spacing: 10) {
                extra("小花", \.flowers)
                extra("露水", \.dew)
                extra("蝴蝶", \.butterflies)
            }
        }
    }

    @ViewBuilder
    private var shadowSettings: some View {
        heading("投影", "字迹在身后的纸上落下影子，像浮在纸面上。", on: casting)
        if shadow != nil {
            let now = draggedShadow ?? shadow ?? session.shadow
            PanelSlider(title: "投影强度", value: casts(\.strength), range: CastShadow.strengths,
                        reading: "\(Int((now.strength * 100).rounded()))%", ended: setShadow)
            PanelSlider(title: "模糊半径", value: casts(\.blur), range: CastShadow.blurs, reading: Self.length(now.blur), ended: setShadow)
            PanelSlider(title: "投影方向", value: casts(\.angle), range: CastShadow.angles, reading: Self.way(now.angle),
                        low: .rotateLeft, high: .rotateRight, step: 1, ended: setShadow)
            PanelSlider(title: "投影距离", value: casts(\.distance), range: CastShadow.distances, reading: Self.length(now.distance), ended: setShadow)
        }
    }

    /// A length on the paper, in the reader's own way of writing it.
    private static func length(_ cm: Double) -> String {
        Measurement(value: cm * 10, unit: UnitLength.millimeters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
    }
    /// A direction as an arrow that points there, and in degrees.
    private static func way(_ angle: Double) -> String {
        let arrows = ["→", "↘", "↓", "↙", "←", "↖", "↑", "↗"]
        return "\(arrows[Int((angle / 45).rounded()) % 8]) \(Int(angle.rounded()))°"
    }

    @ViewBuilder
    private var lightSettings: some View {
        heading("光影", "阳光透过窗子或枝叶落在书案上。是书案上的光，不属于作品；分享时可以一并带上。", on: lit)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), spacing: 10) {
            ForEach(DeskLight.styles) { style in
                let chosen = light == style.id
                Button {
                    light = style.id
                    lastLight = style.id
                } label: {
                    VStack(spacing: 4) {
                        LightThumb(style: style.id)
                            .frame(height: 50)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.14)), lineWidth: chosen ? 2 : 0.5)
                            }
                        Text(style.name)
                            .font(.system(size: 11, weight: chosen ? .semibold : .regular, design: .serif))
                            // A long name takes a second line: all of them stay one size.
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        if !light.isEmpty {
            PanelSlider(title: "光照强度", value: $power, range: 0...1, reading: "\(Int((power * 100).rounded()))%",
                        low: .sunMin, high: .sunMax)
            PanelSlider(title: "色温", value: $warmth, range: DeskLight.warmths,
                        reading: "\(Int((warmth / 100).rounded()) * 100)K", colours: Self.warmColours)
            PanelSlider(title: "尺寸", value: $lightSize, range: DeskLight.sizes, reading: String(format: "%.1f×", lightSize),
                        low: .zoomOut, high: .zoomIn)
            PanelSlider(title: "角度", value: $angle, range: DeskLight.angles, reading: "\(Int(angle.rounded()))°",
                        low: .rotateLeft, high: .rotateRight, origin: 0)
            if DeskLight.isWindow(light) {
                PanelSlider(title: "影长", value: $slant, range: 0...1, low: .sunMax, high: .sunHorizon)
                PanelSlider(title: "移动速度", value: $speed, range: 0...1, low: .tortoise, high: .hare)
            } else {
                PanelSlider(title: "风速", value: $wind, range: 0...1, low: .pause, high: .wind)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PanelSection(title: "特效") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 2), spacing: 12) {
                        card(.snow, "下雪", on: snow != nil) { SnowThumb() }
                        card(.moss, "青苔", on: moss != nil) { MossThumb() }
                        card(.shadow, "投影", on: shadow != nil) { ShadowThumb() }
                        card(.light, "光影", on: !light.isEmpty) { LightThumb(style: light.isEmpty ? lastLight : light) }
                    }
                }
                Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5)
                VStack(alignment: .leading, spacing: 14) {
                    switch shown ?? .snow {
                    case .snow: snowSettings
                    case .moss: mossSettings
                    case .shadow: shadowSettings
                    case .light: lightSettings
                    }
                }
            }
            .padding(20)
        }
        // A popover is as large as this would be; a sheet from the bottom is as wide as the screen.
        .panelWidth(340)
        .frame(idealHeight: 580)
        .animation(.easeOut(duration: 0.2), value: snow != nil)
        .animation(.easeOut(duration: 0.2), value: moss != nil)
        .animation(.easeOut(duration: 0.2), value: shadow != nil)
        .animation(.easeOut(duration: 0.2), value: light)
        .animation(.easeOut(duration: 0.2), value: shown)
        .onAppear {
            // It opens on what is on: the light, if only the light is.
            if shown == nil { shown = snow != nil ? .snow : moss != nil ? .moss : shadow != nil ? .shadow : !light.isEmpty ? .light : .snow }
        }
    }
}

// MARK: - 字帖

/// 字帖: a picture under the ink to write over, how strongly it shows and where it lies.
struct CopybookPanel: View {
    @Binding var copybook: Copybook?
    /// The width at which the picture lies whole on the sheet.
    let fittingWidth: (Copybook) -> Double
    /// Called with a picture picked from the photo library or from files.
    let onPick: (UIImage) -> Void
    /// Moves it about by hand on the sheet.
    let onPlace: () -> Void
    let onRemove: () -> Void

    @State private var pickingPhoto = false
    @State private var pickingFile = false
    @State private var photo: PhotosPickerItem?
    @State private var reading = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let c = copybook {
                settings(c)
            } else {
                PanelSection(title: "字帖") {
                    Text("选一张图片铺在纸上，照着它写。图片可以随意移动、缩放、旋转，深浅可调。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        wideButton(reading ? "正在读取…" : "从相册选择", primary: true) { pickingPhoto = true }
                        wideButton("从文件选择", primary: false) { pickingFile = true }
                    }
                    .disabled(reading)
                }
            }
            if failed {
                Text("这张图片读不出来，换一张试试。")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .panelWidth(340)
        .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            take(try? Data(contentsOf: url))
        }
        .onChanged(of: photo) { item in
            guard let item else { return }
            reading = true
            failed = false
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                reading = false
                photo = nil
                take(data)
            }
        }
    }

    private func take(_ data: Data?) {
        if let data, let image = UIImage(data: data) {
            failed = false
            onPick(image)
        } else {
            failed = true
        }
    }

    private func wideButton(_ title: LocalizedStringKey, primary: Bool, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 12).fill(destructive ? Color.red : Color.primary.opacity(primary ? 0.88 : 0.1)))
                .foregroundStyle(destructive ? Color.white : primary ? Color(.systemBackground) : Color.primary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func settings(_ c: Copybook) -> some View {
        // Each of these writes the whole copybook back, so the sheet follows the sliders.
        let opacity = Binding(get: { c.opacity }, set: { v in change { $0.opacity = v; $0.hidden = nil } })
        // Sizes are picked by ratio: each step along the slider grows it by the same share.
        let size = Binding(get: { log2(c.width) }, set: { v in change { $0.width = pow(2, v) } })
        let degrees = Binding(get: { c.rotation * 180 / .pi }, set: { v in
            // Upright and the quarter turns are easy to land on.
            let near = (v / 90).rounded() * 90
            let d = abs(v - near) < 3 ? near : v.rounded()
            change { $0.rotation = d * .pi / 180 }
        })
        PanelSection(title: "字帖") {
            Toggle("显示字帖", isOn: Binding(get: { !c.isHidden }, set: { v in change { $0.hidden = v ? nil : true } }))
                .toggleStyle(.ink)
                .font(.system(size: 15))
                .padding(.vertical, 6)
                .padding(.horizontal, 14)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
        PanelSection(title: "深浅　\(Int((c.opacity * 100).rounded()))%") {
            PanelSlider(title: nil, value: opacity.double, range: 0.05...1, low: .dropOutline, high: .inkDrop, named: "深浅")
        }
        PanelSection(title: "大小　纸宽的 \(Int((c.width * 100).rounded()))%") {
            PanelSlider(title: nil, value: size.double, range: -4...2, low: .zoomOut, high: .zoomIn, named: "大小")
        }
        PanelSection(title: "旋转　\(Int((c.rotation * 180 / .pi).rounded()))°") {
            PanelSlider(title: nil, value: degrees.double, range: -180...180, low: .rotateLeft, high: .rotateRight, named: "旋转", origin: 0)
        }
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                wideButton("在纸上摆放", primary: true, action: onPlace)
                wideButton("放回正中", primary: false) {
                    change {
                        $0.cx = 0.5
                        $0.cy = 0.5
                        $0.rotation = 0
                        $0.hidden = nil
                        $0.width = fittingWidth($0)
                    }
                }
            }
            HStack(spacing: 10) {
                Menu {
                    Button("从相册选择") { pickingPhoto = true }
                    Button("从文件选择") { pickingFile = true }
                } label: {
                    Text(reading ? "正在读取…" : "换一张图片")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.1)))
                        .foregroundStyle(Color.primary)
                }
                .disabled(reading)
                wideButton("移除字帖", primary: false, destructive: true, action: onRemove)
            }
        }
        Text("字帖铺在纸面与墨迹之间。分享图片时可以选择不带字帖。")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func change(_ edit: (inout Copybook) -> Void) {
        guard var c = copybook else { return }
        edit(&c)
        copybook = c.clamped()
    }
}

// MARK: - Pencil

/// How the Pencil is read: pressure response and stabilising. Kept between launches. They are
/// the brush's, and are set where the brush is chosen.
struct PenSettings: View {
    @ObservedObject var session: DeskSession

    var body: some View {
        Group {
            PanelSection(title: "压感灵敏度") {
                PanelSlider(title: nil, value: $session.pressure.double, range: 0...1, low: .touchFirm, high: .touchLight, named: "压感灵敏度")
                Text("越灵敏，越轻的力就能把笔按开；偏沉稳时要用力才会写粗。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PanelSection(title: "防抖强度") {
                PanelSlider(title: nil, value: $session.stabilizer.double, range: 0...1, low: .lineShaky, high: .lineSteady, named: "防抖强度")
                Text("越强，线条越平滑、手抖越不明显，但笔迹会略微慢于手；写小字或快速转折时宜调低。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 笔

struct BrushPanel: View {
    @ObservedObject var session: DeskSession

    var body: some View {
        // There is more of it than half a phone's screen is tall.
        ScrollView { choices }
            .scrollBounceBehavior(.basedOnSize)
            .panelWidth(340)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 18) {
            PanelSection(title: "毛笔") {
                ForEach(BrushKind.presets) { kind in
                    let selected = kind.id == session.brush.id
                    Button {
                        session.brush = kind
                    } label: {
                        HStack(spacing: 12) {
                            // The name on the left and the brush on the right, as they lie on the tray.
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(kind.localizedName).font(.system(size: 16, weight: .semibold, design: .serif))
                                    if selected { IconView(.checkmark, size: 16) }
                                }
                                Text(kind.localizedDetail).font(.system(size: 12)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            BrushHead(kind: kind)
                                .frame(width: 104, height: 38)
                                .shadow(color: .black.opacity(0.3), radius: 2, x: 1, y: 2)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(selected ? 0.08 : 0)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            PanelSection(title: "粗细　最宽约 \(String(format: "%.1f", session.brush.widthCM * session.brushScale)) 厘米") {
                PanelSlider(title: nil, value: $session.brushScale.double, range: 0.5...1.8, low: .dotSmall, high: .dotLarge, named: "粗细")
            }
            Text("用力下压笔画变粗；放倒笔杆可出侧锋；行笔快、墨少时出飞白。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            PenSettings(session: session)
        }
        .padding(20)
    }
}

// MARK: - 墨

/// Swirled liquid satin gold paste (泥金) with suspended gold-powder glints and meniscus light.
private struct GoldInkSwatch: View {
    @Environment(\.displayScale) private var displayScale
    let diameter: CGFloat

    var body: some View {
        let size = CGSize(width: diameter, height: diameter)
        Group {
            if let picture = SurfacePicture.goldInk(size: size, scale: displayScale) {
                Image(uiImage: picture)
                    .resizable()
                    .interpolation(.high)
                    .clipShape(Circle())
            } else if #available(iOS 17, *), Compat.shaderEffects {
                Circle()
                    .fill(InkColor.gold.rgb.color)
                    .colorEffect(ShaderLibrary.goldInkSwatch(.float2(size)))
            } else {
                Circle().fill(InkColor.gold.rgb.color)
            }
        }
        .overlay(
            Circle().strokeBorder(
                LinearGradient(colors: [Color(red: 1.0, green: 0.96, blue: 0.78).opacity(0.42),
                                        Color(red: 0.35, green: 0.20, blue: 0.02).opacity(0.22)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.75)
        )
    }
}

struct InkPanel: View {
    @ObservedObject var session: DeskSession

    private var custom: Binding<Color> {
        Binding(
            get: { session.ink.color.rgb.color },
            set: { session.ink.color = InkColor(id: "custom", name: "自调", rgb: RGB($0)) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PanelSection(title: "墨色") {
                // Five to a row and no names under them: the first and the last stand on the lines
                // the headings and the sliders keep. The one in use draws in to leave room for its
                // ring, so that every one is the same size across.
                let cells: [InkColor?] = InkColor.presets.map { $0 } + [nil]
                let across = 5
                let size: CGFloat = 46
                VStack(spacing: 12) {
                    ForEach(0..<(cells.count + across - 1) / across, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<across, id: \.self) { column in
                                let at = row * across + column
                                if column > 0 { Spacer(minLength: 0) }
                                Group {
                                    if at >= cells.count {
                                        Color.clear
                                    } else if let ink = cells[at] {
                                        let selected = ink.id == session.ink.color.id
                                        Button {
                                            session.ink.color = ink
                                        } label: {
                                            let dot = selected ? size - 10 : size
                                            Group {
                                                if ink.isGold {
                                                    GoldInkSwatch(diameter: dot)
                                                } else {
                                                    Circle().fill(ink.rgb.color)
                                                        // White on the panel's white has an edge of its own.
                                                        .overlay { if ink.isWhite { Circle().strokeBorder(Color.primary.opacity(0.16), lineWidth: 1) } }
                                                }
                                            }
                                            .frame(width: dot, height: dot)
                                            .frame(width: size, height: size)
                                            .overlay {
                                                if selected { Circle().strokeBorder(Color.primary.opacity(0.9), lineWidth: 2.5) }
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(Text(ink.localizedName))
                                        .accessibilityAddTraits(selected ? .isSelected : [])
                                    } else {
                                        ColorPicker("自调墨色", selection: custom, supportsOpacity: false)
                                            .labelsHidden()
                                            // The system's well is 28 across: brought up to the colours beside it.
                                            .scaleEffect(size / 28)
                                    }
                                }
                                .frame(width: size, height: size)
                            }
                        }
                    }
                }
            }
            PanelSection(title: "浓淡") {
                PanelSlider(title: nil, value: $session.ink.concentration.double, range: 0...1, low: .dropOutline, high: .inkDrop, named: "浓淡")
            }
            PanelSection(title: "墨水持久度", note: session.inkLocked ? "墨量已锁定" : nil) {
                PanelSlider(title: nil, value: $session.endurance, range: 0...1, low: .lineFading, high: .lock, named: "墨水持久度")
                    // The lock falls shut with a knock, and comes open with a lighter one.
                    .sensoryFeedback(trigger: session.inkLocked) { _, locked in
                        locked ? .impact(weight: .heavy, intensity: 1) : .impact(weight: .light, intensity: 0.7)
                    }
            }
            PanelSection(title: "风干速度") {
                PanelSlider(title: nil, value: $session.ink.drying.double, range: 0...1, low: .tortoise, high: .hare, named: "风干速度")
                Text("干得越慢，墨在纸上洇开的时间越长。换墨后需重新蘸墨，笔上旧墨会与新墨相混，可先在笔洗里洗笔。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .panelWidth(340)
    }
}

// MARK: - 书桌

/// Sizes to the active group's natural height while keeping all four groups mounted in place so
/// turning `GroupDial` crossfades cached layers instead of tearing down and rebuilding grids.
private struct ActiveGroupLayout: Layout {
    var active: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.indices.contains(active) else { return .zero }
        return subviews[active].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let childProposal = ProposedViewSize(width: bounds.width, height: nil)
        for subview in subviews {
            // Of its own height, not told one: given a height, its stacks would share that out
            // among the sections, and the swatches of the long ones be shrunk to fit.
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: childProposal)
        }
    }
}

/// Zero-blur circular drop shadow matching `.shadow(color: .black.opacity(0.3), radius: 1.5, x: 1, y: 2)`
/// without forcing CoreAnimation to rasterize an offscreen alpha-silhouette shadow for each dish.
private struct DishSwatchShadow: View {
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let spread: CGFloat = 3.2
            let total = side + spread * 2
            let inner = max(0, (side * 0.5 - 1.2) / max(1, total * 0.5))
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: .black.opacity(0.30), location: inner),
                            .init(color: .black.opacity(0.14), location: min(1, inner + (1 - inner) * 0.48)),
                            .init(color: .clear, location: 1),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: total * 0.5
                    )
                )
                .frame(width: total, height: total)
                .position(x: geo.size.width * 0.5 + 1, y: geo.size.height * 0.5 + 2)
        }
        .allowsHitTesting(false)
    }
}

private struct DeskTopChoices: View {
    @AppStorage("deskMaterial") private var materialID = DeskMaterial.automaticID

    private static let families: [(family: DeskMaterial.Family, items: [DeskMaterial])] =
        DeskMaterial.Family.allCases.map { f in (f, DeskMaterial.presets.filter { $0.family == f }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(Self.families, id: \.family) { entry in
                SwatchGrid(title: entry.family.name, items: entry.items, chosen: $materialID,
                           name: \.localizedName, follows: { DeskMaterial.follows($0.id) }) { material, dark in
                    WoodSurface(material: DeskMaterial.find(material.id, dark: dark))
                }
            }
        }
    }
}

private struct FeltChoices: View {
    @AppStorage("feltColor") private var feltID = FeltColor.automaticID

    var body: some View {
        SwatchGrid(title: "羊毛毡", items: FeltColor.presets, chosen: $feltID,
                   name: { localized($0.name) }, follows: { $0.id == FeltColor.automaticID }) { felt, dark in
            FeltFill(color: FeltColor.find(felt.id, dark: dark).rgb)
        }
    }
}

private struct TrayChoices: View {
    @AppStorage("trayMaterial") private var trayID = TrayMaterial.automaticID

    private static let families: [(family: DeskMaterial.Family, items: [TrayMaterial])] =
        [DeskMaterial.Family.metal, .jade, .gem, .wood].map { f in (f, TrayMaterial.presets.filter { $0.wood.family == f }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(Self.families, id: \.family) { entry in
                SwatchGrid(title: entry.family.name, items: entry.items, chosen: $trayID,
                           name: { localized($0.name) }, follows: { $0.id == TrayMaterial.automaticID }) { tray, dark in
                    WoodSurface(material: TrayMaterial.find(tray.id, dark: dark).wood)
                }
            }
        }
    }
}

private struct DishesChoices: View {
    let inPanel: Bool
    @AppStorage(Dish.Place.ink.key) private var inkDish = Dish.Place.ink.standard
    @AppStorage(Dish.Place.water.key) private var waterDish = Dish.Place.water.standard
    @AppStorage(Dish.Place.paste.key) private var pasteDish = Dish.Place.paste.standard
    /// Which of the three dishes is being chosen.
    @State private var place = Dish.Place.ink
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.panelHeadInset) private var headInset

    private static let dishNames: [String: String] = Dictionary(uniqueKeysWithValues: Dish.presets.map { ($0.id, localized($0.name)) })

    var body: some View {
        let across = inPanel || sizeClass == .compact ? 4 : 6
        let rows = (Dish.presets.count + across - 1) / across
        let chosen = dishBinding(place)
        VStack(spacing: 14) {
            Picker("盘", selection: $place) {
                ForEach(Dish.Place.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.trailing, headInset)
            // Four across where it is narrow, a popover or a phone: six leave a name no room.
            VStack(spacing: 10) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(0..<across, id: \.self) { col in
                            let index = row * across + col
                            if index < Dish.presets.count {
                                let dish = Dish.presets[index]
                                let selected = dish.id == chosen.wrappedValue
                                let label = Self.dishNames[dish.id] ?? dish.name
                                Button {
                                    chosen.wrappedValue = dish.id
                                } label: {
                                    VStack(spacing: 4) {
                                        DishPicture(dish: dish)
                                            .environment(\.swatch, true)
                                            .background { DishSwatchShadow() }
                                            .padding(3)
                                            .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.9 : 0), lineWidth: 2))
                                        // All of one size: a long name goes onto a second line rather than
                                        // being shrunk to fit beside names that are not.
                                        Text(verbatim: label).font(.system(size: 10, weight: selected ? .semibold : .regular, design: .serif))
                                            .multilineTextAlignment(.center)
                                            .lineLimit(2...3)
                                            .frame(maxWidth: .infinity)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .top)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(verbatim: label))
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            } else {
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .leftOutUnseen()
                }
            }
            .blursAtFoot()
        }
    }

    private func dishBinding(_ place: Dish.Place) -> Binding<String> {
        switch place {
        case .ink: $inkDish
        case .water: $waterDish
        case .paste: $pasteDish
        }
    }
}

struct DeskPanel: View {
    /// The group shown. Which it is, is chosen with a `GroupDial` beside the panel.
    let group: DeskGroup
    /// In a popover or a sheet, not on a page of its own.
    var inPanel = false
    @State private var warmed = false
    /// The group that was just dialled away from: keeps its foot blur active until its fade-out
    /// finishes so its bottom edge does not snap sharp mid-transition.
    @State private var fadingOut: DeskGroup?
    @State private var fadeTask: Task<Void, Never>?

    var body: some View {
        // One laid over the other while it fades into it, kept warm as independent child views so
        // dialling across groups only flips layer opacity without diffing any swatch grid.
        ActiveGroupLayout(active: group.rawValue) {
            ForEach(DeskGroup.allCases) { item in
                Group {
                    if warmed || item == group {
                        switch item {
                        case .desk: DeskTopChoices().blursAtFoot()
                        case .felt: FeltChoices().blursAtFoot()
                        case .tray: TrayChoices().blursAtFoot()
                        case .dishes: DishesChoices(inPanel: inPanel)
                        }
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
                .environment(\.footBlurActive, item == group || item == fadingOut)
                .opacity(item == group ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: group)
                .allowsHitTesting(item == group)
                .accessibilityHidden(item != group)
            }
        }
        .padding(20)
        .onChange(of: group) { old, _ in
            fadeTask?.cancel()
            fadingOut = old
            fadeTask = Task {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                fadingOut = nil
            }
        }
        .onDisappear {
            fadeTask?.cancel()
            fadeTask = nil
            fadingOut = nil
        }
        .task {
            guard !warmed else { return }
            await Task.yield()
            warmed = true
        }
    }
}

/// The panel as a popover or a sheet, the groups turned through at its foot. A group taller than
/// it scrolls.
struct DeskPopover: View {
    @State private var group = DeskGroup.desk
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ScrollView {
            DeskPanel(group: group, inPanel: true)
                // Clear of a sheet's grabber, and of the dial.
                .padding(.top, sizeClass == .compact ? 12 : 0)
                .padding(.bottom, DialSize.thickness + 14)
        }
        .overlay { GroupDial(group: $group).padding(.bottom, 14) }
        .panelWidth(380)
        // As tall for one group as for another.
        .frame(idealHeight: 470)
        .panelBackground(scrolls: true)
    }
}

extension Binding where Value: BinaryFloatingPoint {
    /// The same value as a Double, for a control that sets one.
    var double: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Value($0) })
    }
}
