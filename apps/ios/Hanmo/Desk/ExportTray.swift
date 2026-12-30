import SwiftUI

/// The side of a shared picture the tray lies along.
enum TraySide: String, CaseIterable, Identifiable {
    case top, bottom, left, right
    var id: Self { self }
    var name: LocalizedStringKey {
        switch self {
        case .top: "上"
        case .bottom: "下"
        case .left: "左"
        case .right: "右"
        }
    }
    /// It stands down a side.
    var upright: Bool { self == .left || self == .right }
    var edge: Edge.Set {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }

    /// A tray so long and so thick, along this side of a picture of `canvas`, `margin` in from its edges.
    func rect(_ tray: CGSize, in canvas: CGSize, margin: CGFloat) -> CGRect {
        CGRect(x: self == .right ? canvas.width - tray.width - margin : margin, y: self == .bottom ? canvas.height - tray.height - margin : margin,
               width: tray.width, height: tray.height)
    }
}

/// What lies in the tray as the picture is made: the dishes as they stand on the desk, still.
struct TrayThings {
    var ink: UIImage?
    var water: UIImage?
    var brush: BrushKind
    var seal: Seal
    /// What the brush in use carries, and its colour.
    var load: Double
    var color: Color
    var paper: PaperKind

    @MainActor
    init(session: DeskSession, paper: PaperKind, seal: Seal = Seal.builtIn[0]) {
        func dish(_ place: Dish.Place) -> Dish { Dish.find(UserDefaults.standard.string(forKey: place.key) ?? place.standard) }
        ink = InkstoneView.still(brush: session.brushState, dish: dish(.ink), pixels: 720)
        water = InkstoneView.still(brush: session.brushState, water: true, dish: dish(.water), pixels: 720)
        brush = session.brush
        self.seal = seal
        load = session.meter.value
        let rgb = session.meter.inkRGB
        color = Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
        self.paper = paper
    }
}

/// 导出: the tray along one side of the picture, with the things in it and nothing else: no names,
/// no gauge and no buttons, which are for using it by.
struct ExportTray: View {
    let side: TraySide
    let size: CGSize
    let things: TrayThings

    /// From the tray's edge to what lies in it, and between the things.
    private static let pad: CGFloat = 22
    private static let gap: CGFloat = 16
    /// Rounder than the tray's own corners: it lies free on the desk here, with no screen to follow.
    private static let corner: CGFloat = 46
    /// How far the handles of the tools at rest lie past the rim, at a scale of 1.
    private static let slide: CGFloat = 46
    /// The longest brush's length in sight, at a scale of 1.
    private static let longest = BrushKind.presets.map { kind -> CGFloat in
        let m = BrushHead.metrics(kind)
        return m.length + m.ferrule + 26
    }.max() ?? 156

    /// How wide the dishes are in a tray so long: with the least room for the tools left over.
    /// Lying flat it is a little thicker, for some of the brushes to lie one under another.
    private static func dish(_ length: CGFloat, upright: Bool) -> CGFloat {
        max(56, min(upright ? 160 : 184, max(112, length * (upright ? 0.18 : 0.19)), (length - 2 * pad - 2 * gap - 130) / 2))
    }
    /// How thick a tray so long is.
    static func thickness(_ length: CGFloat, upright: Bool) -> CGFloat { dish(length, upright: upright) + 2 * pad }

    private var length: CGFloat { side.upright ? size.height : size.width }
    private var dish: CGFloat { Self.dish(length, upright: side.upright) }

    var body: some View {
        Group {
            if side.upright { upright } else { flat }
        }
        .frame(width: size.width, height: size.height)
        .traySurface(reach: EdgeInsets(), against: .all, screen: ScreenCorners(size: size, topLeft: Self.corner, topRight: Self.corner,
                                                                              bottomLeft: Self.corner, bottomRight: Self.corner))
    }

    @ViewBuilder
    private var dishes: some View {
        vessel(things.ink)
        vessel(things.water)
    }

    @ViewBuilder
    private func vessel(_ picture: UIImage?) -> some View {
        if let picture {
            Image(uiImage: picture).resizable().interpolation(.high).dishShade().frame(width: dish, height: dish)
        }
    }

    /// Lying along the top or the foot: the dishes, the paper where there is room for it, and the
    /// tools stood side by side at the right end, their heads up and their handles over the rim
    /// at the foot. There is all the length for them here, and no need to pile them at one end.
    private var flat: some View {
        let left = size.width - 2 * Self.pad - 2 * dish - 2 * Self.gap
        let tall = size.height - 14
        let scale = min(1.25, max(0.55, tall / Self.longest))
        // As many brushes as leave the dishes their room: all of them, in any tray but a short one.
        let count = (1...BrushKind.presets.count).last { BrushDock.height(scale: scale, count: $0) <= left - Self.gap } ?? 1
        let close = BrushDock.height(scale: scale, count: count), between = CGFloat(count + 1)
        // Further apart than on the desk's rest, and the more so the longer the tray is, once the
        // paper has its room; never past what there is.
        let spare = left - close - 2 * Self.gap - dish * 1.6
        let apart = max(0, min(max(6 * scale, min(22 * scale, spare / between)), (left - Self.gap - close) / between))
        let tools = close + apart * between
        // Where the tray is thicker than the longest brush, more of the handles is in sight.
        let out = min(Self.slide * scale * 0.9, max(0, tall - Self.longest * scale))
        let long = Self.longest * scale + Self.slide * scale
        let paper = left - tools - 2 * Self.gap
        return ZStack(alignment: .bottomTrailing) {
            HStack(spacing: Self.gap) {
                dishes
                if paper >= 110 {
                    // Wide sheets, put in from the foot as the tools are: the rim cuts them off there.
                    pile.frame(width: min(paper, dish * 2.4), height: dish * 1.3 + 2 * Self.pad)
                        .offset(y: -8)
                        .frame(height: dish, alignment: .top)
                        .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0).frame(width: tools)
            }
            .padding(.horizontal, Self.pad)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            rest(count: count, scale: scale, out: out, apart: apart, stood: true)
                .frame(width: long, alignment: .trailing)
                .rotationEffect(.degrees(90))
                .frame(width: tools, height: long)
                .padding(.trailing, Self.pad)
        }
    }

    /// Standing down a side: the dishes, the tools under them, and the paper at the foot.
    private var upright: some View {
        let scale = Self.scale(across: size.width - 26, room: .infinity)
        let below = size.height - 2 * Self.pad - 2 * dish - 2 * Self.gap - 8
        let paper = dish * 0.95
        // The paper stays away where it would leave but a brush or two.
        let papered = below - paper - Self.gap >= BrushDock.height(scale: scale, count: 2)
        let room = papered ? below - paper - Self.gap : below
        return VStack(spacing: Self.gap) {
            dishes
            Spacer(minLength: 0)
            rest(count: BrushDock.count(fitting: room, scale: scale), scale: scale)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Spacer(minLength: 0)
            if papered { pile.frame(width: dish, height: paper) }
        }
        .padding(.vertical, Self.pad)
    }

    /// As large as the tools can be with the longest of them in sight, and three brushes where
    /// that does not make them too small; one at the least.
    private static func scale(across: CGFloat, room: CGFloat) -> CGFloat {
        var scale = min(1.25, max(0.55, across / longest))
        while scale > 0.8, BrushDock.height(scale: scale, count: 3) > room { scale -= 0.05 }
        while scale > 0.55, BrushDock.height(scale: scale, count: 1) > room { scale -= 0.05 }
        return scale
    }

    private var pile: some View { PaperStack(paper: things.paper, lettering: false) }

    /// The brushes with the one in use among them, the rubber and the seal, as on the desk's rest:
    /// the tray's rim cuts their handles off.
    /// `stood`: they are turned a quarter round after, heads up, and their shadows are thrown
    /// for that, to fall down and to the right as all the others do.
    private func rest(count: Int, scale: CGFloat, out: CGFloat = 0, apart: CGFloat = 0, stood: Bool = false) -> some View {
        let fall: CGSize = stood ? CGSize(width: 3, height: -2) : CGSize(width: 2, height: 3)
        let all = BrushKind.presets, shown = min(max(1, count), all.count)
        let current = all.firstIndex { $0.id == things.brush.id } ?? 0
        let start = min(max(0, current - shown / 2), all.count - shown)
        let slide = Self.slide * scale
        return VStack(alignment: .trailing, spacing: 6 * scale + apart) {
            ForEach(all[start..<start + shown]) { kind in
                let m = BrushHead.metrics(kind, scale: scale), inUse = kind.id == things.brush.id
                BrushHead(kind: kind, ink: things.color, load: inUse ? things.load : 0, scale: scale)
                    .frame(width: m.length + m.ferrule + 26 * scale + slide, height: m.diameter + 8)
                    .shadow(color: .black.opacity(0.6), radius: 2.5, x: fall.width, y: fall.height)
                    .frame(height: max(30, m.diameter + 10))
                    .offset(x: slide - out)
            }
            let r = RubberBlock.metrics(scale: scale)
            RubberBlock()
                .frame(width: r.bare + 66 * scale + slide, height: r.thickness + 8)
                .shadow(color: .black.opacity(0.6), radius: 2.5, x: fall.width, y: fall.height)
                .frame(height: max(30, r.thickness + 10))
                .offset(x: slide - out)
            let s = SealStone.metrics(scale: scale)
            let stone = s.thickness * 1.24 * (SealArt.side.map { $0.size.width / max($0.size.height, 1) } ?? 2.27)
            SealStone(selected: things.seal, scale: scale)
                .frame(width: stone, height: s.thickness + 8)
                .shadow(color: .black.opacity(0.6), radius: 2.5, x: fall.width, y: fall.height)
                .frame(height: max(30, s.thickness + 10))
                .offset(x: stone * 0.2 - min(out, stone * 0.2))
        }
        .fixedSize()
    }
}
