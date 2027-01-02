import SwiftUI

/// What the desk top is made of.
struct DeskMaterial: Identifiable, Hashable {
    var id: String
    var name: String
    var localizedName: String { localized(name) }
    /// 0 timber, 1 bamboo, 2 stone (see `deskSurface` in Surfaces.metal), 3 painted, 4 concrete,
    /// 5 linen laid over the desk, 6 blasted metal, 7 polished jade or gemstone.
    var kind: Float
    var dark: RGB
    var light: RGB
    var plank: Float = 200
    var rings: Float = 5.5
    var sheen: Float = 0.5
    var knots: Float = 0.12
    /// A photograph of the real thing, in the asset catalog, laid in tiles: the desk is this
    /// picture where it has one, and `dark` and `light` only say how deep it is, for what is
    /// lettered on it.
    var picture: String?
    /// How strongly a varnished top gives back the window: 0 is bare wood.
    var varnish: Float = 0
    /// How wide one tile of the picture lies, in points.
    static let pictureTile: CGFloat = 900
    var tile: CGFloat = pictureTile
    /// Polished as jade is, and not jade: it is sorted apart.
    var gem = false

    /// What the tops are sorted under where one is chosen.
    enum Family: CaseIterable {
        case plain, cloth, metal, jade, gem, wood, stone

        var name: LocalizedStringKey {
            switch self {
            case .plain: "素色"
            case .metal: "金属"
            case .jade: "玉石"
            case .gem: "宝石"
            case .wood: "木质"
            case .stone: "石质"
            case .cloth: "布艺"
            }
        }
    }
    var family: Family {
        switch kind {
        case 3: .plain
        case 2, 4: .stone
        case 5: .cloth
        case 6: .metal
        case 7: gem ? .gem : .jade
        default: .wood
        }
    }

    /// Pale tops need dark lettering.
    var isLight: Bool {
        // Metal and jade are lighter than their colour, for the light they give back.
        (dark.r + dark.g + dark.b + light.r + light.g + light.b) / 6 > (kind >= 6 ? 0.5 : 0.56)
    }
    /// Colour for lettering that sits straight on the desk.
    var textColor: Color {
        // 墨色: ink on a light desk, and on a dark one the white of paper, not a cream.
        isLight ? Color(red: 0.1, green: 0.1, blue: 0.11) : Color(red: 0.93, green: 0.93, blue: 0.92)
    }
    var textShadow: Color { isLight ? .clear : .black.opacity(0.6) }

    /// Follows the system appearance: a white top by day, charcoal by night.
    static let automaticID = "auto"
    private static let automaticDark = DeskMaterial(id: automaticID, name: "默认", kind: 3,
                                                    dark: RGB(0.105, 0.107, 0.112), light: RGB(0.125, 0.127, 0.132), sheen: 0.3)

    /// Linen that follows the system appearance: undyed flax by day, charcoal by night.
    static let linenID = "linen"
    private static let linenDark = DeskMaterial(id: linenID, name: "亚麻", kind: 5,
                                                dark: RGB(0.185, 0.185, 0.19), light: RGB(0.2, 0.2, 0.205), sheen: 0)
    /// Metal that follows the system appearance: silver by day, graphite by night.
    static let metalID = "metal"
    private static func automaticMetal(dark: Bool) -> DeskMaterial {
        var metal = metals[dark ? 1 : 0]
        metal.id = metalID
        metal.name = "自动"
        return metal
    }
    /// Whether the choice is one thing by day and another by night.
    static func follows(_ id: String) -> Bool { id == automaticID || id == linenID || id == metalID }

    /// Every wood is finished in the same gloss varnish. In a very dark one the window is as
    /// bright, but would grey so much of it that it no longer looked dark: there it is held back.
    private static let gloss: Float = 0.36
    private static let glossOnDark: Float = 0.24

    /// Every metal a desk or a tray can be of: aluminium, plain or anodised.
    static let metals = [
        DeskMaterial(id: "metal-silver", name: "银色", kind: 6, dark: RGB(0.78, 0.79, 0.80), light: RGB(0.815, 0.822, 0.832), sheen: 0.30),
        DeskMaterial(id: "metal-graphite", name: "深空灰", kind: 6, dark: RGB(0.19, 0.195, 0.205), light: RGB(0.215, 0.220, 0.233), sheen: 1.15),
        anodised("starlight", "星光色", RGB(0.850, 0.822, 0.765), sheen: 0.3),
        anodised("champagne", "香槟金", RGB(0.800, 0.705, 0.560), sheen: 0.3),
        anodised("rose", "玫瑰金", RGB(0.800, 0.680, 0.645), sheen: 0.3),
        anodised("titanium", "原色钛", RGB(0.610, 0.582, 0.545), sheen: 0.4),
        anodised("mist-blue", "雾蓝", RGB(0.555, 0.620, 0.690), sheen: 0.4),
        anodised("sage", "苍绿", RGB(0.510, 0.565, 0.515), sheen: 0.4),
        anodised("bronze", "古铜", RGB(0.350, 0.250, 0.185), sheen: 0.8),
        anodised("midnight", "午夜蓝", RGB(0.125, 0.147, 0.195), sheen: 1.3),
        anodised("black", "曜石黑", RGB(0.085, 0.086, 0.091), sheen: 1.8),
    ]
    private static func anodised(_ id: String, _ name: String, _ colour: RGB, sheen: Float) -> DeskMaterial {
        DeskMaterial(id: "metal-" + id, name: name, kind: 6, dark: colour, light: colour, sheen: sheen)
    }

    /// Every jade a desk or a tray can be of, with its colour over all as design/desk-jade/make.py
    /// prints it (the white one, design/desk-gems/make.py).
    static let jades = [
        jade("white", "白玉", RGB(0.880, 0.894, 0.896)),
        jade("mutton", "羊脂白玉", RGB(0.870, 0.860, 0.806)),
        jade("celadon", "青白玉", RGB(0.681, 0.758, 0.699)),
        jade("xiuyu", "岫玉", RGB(0.627, 0.708, 0.449)),
        jade("feicui", "翡翠", RGB(0.406, 0.661, 0.518)),
        jade("violet", "紫罗兰翡翠", RGB(0.733, 0.681, 0.792)),
        jade("sugar", "糖玉", RGB(0.788, 0.697, 0.576)),
        jade("spinach", "碧玉", RGB(0.130, 0.269, 0.178)),
        jade("ink", "墨玉", RGB(0.148, 0.164, 0.156)),
    ]
    private static func jade(_ id: String, _ name: String, _ colour: RGB) -> DeskMaterial {
        // On a desk the window is wide, and names lie in it: it is held back, more so where they are white.
        DeskMaterial(id: "jade-" + id, name: name, kind: 7, dark: colour, light: colour, picture: "Jade-" + id,
                     varnish: colour.g > 0.5 ? 0.55 : 0.26)
    }

    /// Every gemstone a desk or a tray can be of, with its colour over all as
    /// design/desk-gems/make.py prints it.
    static let gems = [
        gem("cinnabar", "朱砂", RGB(0.625, 0.105, 0.075)),
        gem("turquoise", "绿松石", RGB(0.401, 0.664, 0.689)),
        gem("beeswax", "蜜蜡", RGB(0.844, 0.654, 0.278)),
    ]
    private static func gem(_ id: String, _ name: String, _ colour: RGB) -> DeskMaterial {
        var stone = jade(id, name, colour)
        stone.id = "gem-" + id
        stone.picture = "Gem-" + id
        stone.gem = true
        return stone
    }

    static let presets: [DeskMaterial] = [automaticMetal(dark: false)] + metals + jades + gems + [
        DeskMaterial(id: automaticID, name: "默认", kind: 3, dark: RGB(0.93, 0.93, 0.92), light: RGB(0.955, 0.955, 0.95), sheen: 0.04),
        DeskMaterial(id: "white", name: "纯白", kind: 3, dark: RGB(0.93, 0.93, 0.92), light: RGB(0.955, 0.955, 0.95), sheen: 0.04),
        DeskMaterial(id: "mist", name: "雾灰", kind: 3, dark: RGB(0.74, 0.745, 0.75), light: RGB(0.78, 0.785, 0.79), sheen: 0.06),
        DeskMaterial(id: "black", name: "哑光黑", kind: 3, dark: RGB(0.085, 0.087, 0.092), light: RGB(0.105, 0.107, 0.112), sheen: 0.35),
        DeskMaterial(id: "maple", name: "浅枫木", kind: 0, dark: RGB(0.74, 0.62, 0.46), light: RGB(0.89, 0.80, 0.65),
                     plank: 4000, rings: 3.2, sheen: 0.12, knots: 0, picture: "Desk-maple", varnish: gloss),
        DeskMaterial(id: "concrete", name: "水泥", kind: 4, dark: RGB(0.29, 0.29, 0.285), light: RGB(0.45, 0.45, 0.44), sheen: 0.12),
        DeskMaterial(id: "walnut", name: "黑胡桃木", kind: 0, dark: RGB(0.150, 0.100, 0.075), light: RGB(0.300, 0.210, 0.170),
                     picture: "Desk-walnut", varnish: gloss),
        DeskMaterial(id: "nanmu", name: "金丝楠木", kind: 0, dark: RGB(0.420, 0.285, 0.125), light: RGB(0.690, 0.515, 0.265),
                     plank: 4000, sheen: 0.5, knots: 0, picture: "Desk-nanmu", varnish: gloss),
        DeskMaterial(id: "purpleheart", name: "紫苏木", kind: 0, dark: RGB(0.190, 0.095, 0.110), light: RGB(0.360, 0.195, 0.220),
                     plank: 4000, sheen: 0.5, knots: 0, picture: "Desk-purpleheart", varnish: glossOnDark),
        DeskMaterial(id: "wenge", name: "鸡翅木", kind: 0, dark: RGB(0.110, 0.075, 0.050), light: RGB(0.340, 0.235, 0.170),
                     plank: 4000, rings: 9, sheen: 0.4, knots: 0, picture: "Desk-wenge", varnish: glossOnDark),
        DeskMaterial(id: "padauk", name: "非洲花梨", kind: 0, dark: RGB(0.330, 0.130, 0.070), light: RGB(0.530, 0.240, 0.140),
                     plank: 4000, sheen: 0.5, knots: 0, picture: "Desk-padauk", varnish: gloss),
        DeskMaterial(id: "blackwood", name: "黑酸枝", kind: 0, dark: RGB(0.090, 0.050, 0.047), light: RGB(0.240, 0.148, 0.139),
                     plank: 4000, rings: 8, sheen: 0.7, knots: 0, picture: "Desk-blackwood", varnish: glossOnDark),
        DeskMaterial(id: "rosewood", name: "紫檀", kind: 0, dark: RGB(0.115, 0.038, 0.034), light: RGB(0.335, 0.115, 0.080),
                     plank: 4000, rings: 9, sheen: 0.8, knots: 0, picture: "Desk-rosewood", varnish: glossOnDark),
        DeskMaterial(id: "elm", name: "老榆木", kind: 0, dark: RGB(0.300, 0.205, 0.120), light: RGB(0.560, 0.420, 0.270),
                     plank: 250, rings: 3.6, sheen: 0.3, knots: 0.3, picture: "Desk-elm", varnish: gloss),
        DeskMaterial(id: "ebony", name: "乌木", kind: 0, dark: RGB(0.036, 0.032, 0.030), light: RGB(0.135, 0.115, 0.100),
                     plank: 320, rings: 7.5, sheen: 0.9, knots: 0.04, picture: "Desk-ebony", varnish: glossOnDark),
        DeskMaterial(id: "bamboo", name: "碳化竹", kind: 1, dark: RGB(0.270, 0.170, 0.085), light: RGB(0.520, 0.375, 0.200), sheen: 0.45, picture: "Desk-bamboo", varnish: gloss),
        DeskMaterial(id: "slate", name: "青石", kind: 2, dark: RGB(0.105, 0.125, 0.135), light: RGB(0.265, 0.295, 0.305), sheen: 0.3),
        DeskMaterial(id: linenID, name: "亚麻", kind: 5, dark: RGB(0.82, 0.8, 0.76), light: RGB(0.84, 0.82, 0.78), sheen: 0),
        DeskMaterial(id: "linen-grey", name: "亚麻灰", kind: 5, dark: RGB(0.6, 0.605, 0.615), light: RGB(0.62, 0.625, 0.635), sheen: 0),
        DeskMaterial(id: "linen-cream", name: "亚麻奶白", kind: 5, dark: RGB(0.93, 0.915, 0.87), light: RGB(0.945, 0.93, 0.885), sheen: 0),
        DeskMaterial(id: "linen-beige", name: "亚麻米色", kind: 5, dark: RGB(0.79, 0.715, 0.6), light: RGB(0.81, 0.735, 0.62), sheen: 0),
    ]

    static func find(_ id: String, dark: Bool) -> DeskMaterial {
        if id == automaticID, dark { return automaticDark }
        if id == linenID, dark { return linenDark }
        if id == metalID { return automaticMetal(dark: dark) }
        return presets.first { $0.id == id } ?? find(automaticID, dark: dark)
    }
}

/// The desk the user has chosen, resolved for the current appearance.
@propertyWrapper
struct CurrentDesk: DynamicProperty {
    @AppStorage("deskMaterial") private var id = DeskMaterial.automaticID
    @Environment(\.colorScheme) private var scheme

    var wrappedValue: DeskMaterial { DeskMaterial.find(id, dark: scheme == .dark) }
    var projectedValue: Binding<String> { $id }
}

/// 毛毡的颜色
struct FeltColor: Identifiable, Hashable {
    var id: String
    var name: String
    var rgb: RGB

    /// Pale felt needs dark lettering.
    var isLight: Bool { (rgb.r + rgb.g + rgb.b) / 3 > 0.5 }
    /// Colour for lettering that sits straight on the felt: the desk's two.
    var textColor: Color {
        isLight ? Color(red: 0.1, green: 0.1, blue: 0.11) : Color(red: 0.93, green: 0.93, blue: 0.92)
    }

    /// Follows the system appearance: light grey by day, dark grey by night.
    static let automaticID = "auto"
    private static let light = RGB(0.76, 0.76, 0.75), dark = RGB(0.2, 0.2, 0.21)

    static let presets: [FeltColor] = [
        FeltColor(id: automaticID, name: "自动", rgb: light),
        FeltColor(id: "light", name: "浅灰", rgb: light),
        FeltColor(id: "dark", name: "深灰", rgb: dark),
        FeltColor(id: "slate", name: "青灰", rgb: RGB(0.25, 0.27, 0.30)),
        FeltColor(id: "ink", name: "墨黑", rgb: RGB(0.11, 0.11, 0.12)),
        FeltColor(id: "navy", name: "藏青", rgb: RGB(0.12, 0.17, 0.29)),
        FeltColor(id: "pine", name: "松绿", rgb: RGB(0.14, 0.24, 0.19)),
        FeltColor(id: "camel", name: "驼色", rgb: RGB(0.55, 0.45, 0.33)),
        FeltColor(id: "wine", name: "绛红", rgb: RGB(0.36, 0.12, 0.13)),
        FeltColor(id: "cream", name: "米白", rgb: RGB(0.80, 0.77, 0.70)),
    ]

    static func find(_ id: String, dark: Bool) -> FeltColor {
        if id == automaticID, dark { return FeltColor(id: automaticID, name: "自动", rgb: Self.dark) }
        return presets.first { $0.id == id } ?? presets[0]
    }
}

/// The felt the user has chosen, resolved for the system's appearance.
@propertyWrapper
struct CurrentFelt: DynamicProperty {
    @AppStorage("feltColor") private var id = FeltColor.automaticID
    @Environment(\.colorScheme) private var scheme
    @Environment(\.systemScheme) private var system

    var wrappedValue: FeltColor { FeltColor.find(id, dark: (system ?? scheme) == .dark) }
}

/// 盘: what a dish on the tray is made of. The inkstone, the water bowl and the dish of seal
/// paste are each one of these, chosen apart.
struct Dish: Identifiable, Hashable {
    var id: String
    var name: String
    var family: Family
    /// How far out the ink or water reaches, of the way from the middle to the rim: a little
    /// up the wall from the floor's edge. The paste lies as far.
    var pool: Float
    /// Where the middle of that pool lies from the middle of the dish, in dish radii, right
    /// and down: the dishes were pictured a little from one side, and the hollow of a
    /// thick-rimmed one shows off-centre.
    var well = SIMD2<Float>(0, 0)

    /// A picture of it from above, lit from the upper left, its rim at the picture's edge
    /// (see design/desk-dishes).
    var picture: String { "Dish-\(id)" }

    /// What the dishes are sorted under where one is chosen, by how they are made.
    enum Family: CaseIterable {
        case glaze, effect, painted, border, stone

        var name: LocalizedStringKey {
            switch self {
            case .glaze: "单色釉"
            case .effect: "花釉"
            case .painted: "彩绘"
            case .border: "边饰"
            case .stone: "陶石"
            }
        }
    }

    static let standard = Dish(id: "ivory", name: "象牙白瓷", family: .glaze, pool: 0.74)
    /// Family by family, in the order they are shown.
    static let presets: [Dish] = [
        standard,
        Dish(id: "ru", name: "汝窑天青", family: .glaze, pool: 0.78),
        Dish(id: "longquan", name: "龙泉梅子青", family: .glaze, pool: 0.78),
        Dish(id: "persimmon", name: "柿红釉", family: .glaze, pool: 0.79),
        Dish(id: "rouge", name: "胭脂粉", family: .glaze, pool: 0.80),
        Dish(id: "lemon", name: "柠檬黄", family: .glaze, pool: 0.80),
        Dish(id: "douqing", name: "豆青", family: .glaze, pool: 0.80),
        Dish(id: "jilan", name: "祭蓝", family: .glaze, pool: 0.80),
        Dish(id: "aubergine", name: "茄皮紫", family: .glaze, pool: 0.80),
        Dish(id: "langyao", name: "郎窑红", family: .glaze, pool: 0.80),

        Dish(id: "crackle", name: "开片青瓷", family: .effect, pool: 0.78),
        Dish(id: "tenmoku", name: "天目釉", family: .effect, pool: 0.80),
        Dish(id: "jun", name: "钧瓷窑变", family: .effect, pool: 0.82),
        Dish(id: "hare", name: "银兔毫", family: .effect, pool: 0.86),
        Dish(id: "shino", name: "志野釉", family: .effect, pool: 0.78),
        Dish(id: "oilspot", name: "油滴天目", family: .effect, pool: 0.82),
        Dish(id: "ge", name: "金丝铁线", family: .effect, pool: 0.84),
        Dish(id: "peacock", name: "孔雀蓝", family: .effect, pool: 0.82),
        Dish(id: "peachbloom", name: "桃花釉", family: .effect, pool: 0.84),
        Dish(id: "leaf", name: "木叶天目", family: .effect, pool: 0.82),
        Dish(id: "snowflake", name: "雪花结晶", family: .effect, pool: 0.84),

        Dish(id: "bamboo", name: "青花竹纹瓷", family: .painted, pool: 0.78),
        Dish(id: "plum", name: "釉彩红梅", family: .painted, pool: 0.82),
        Dish(id: "landscape", name: "青花山水", family: .painted, pool: 0.82),
        Dish(id: "goldfish", name: "描金游鱼", family: .painted, pool: 0.82),
        Dish(id: "lotus", name: "清荷蜻蜓", family: .painted, pool: 0.80),
        Dish(id: "swallow", name: "柳枝春燕", family: .painted, pool: 0.80),
        Dish(id: "orchid", name: "墨兰", family: .painted, pool: 0.80),
        Dish(id: "crane", name: "祥云仙鹤", family: .painted, pool: 0.80),
        Dish(id: "kaki", name: "柿柿如意", family: .painted, pool: 0.80),
        Dish(id: "sparrow", name: "稻穗麻雀", family: .painted, pool: 0.80),

        Dish(id: "fret", name: "青花回纹", family: .border, pool: 0.80),
        Dish(id: "ruyi", name: "朱红如意", family: .border, pool: 0.80),
        Dish(id: "starry", name: "星月描金", family: .border, pool: 0.79),
        Dish(id: "petal", name: "青瓷莲瓣", family: .border, pool: 0.78),
        Dish(id: "nacre", name: "黑漆螺钿", family: .border, pool: 0.79),
        Dish(id: "wheat", name: "金色麦穗", family: .border, pool: 0.78),

        Dish(id: "zisha", name: "紫砂", family: .stone, pool: 0.84),
        Dish(id: "bluestone", name: "青黑石", family: .stone, pool: 0.81, well: SIMD2(0.025, 0.02)),
        Dish(id: "jade", name: "羊脂白玉", family: .stone, pool: 0.84),
        Dish(id: "taohe", name: "洮河青石", family: .stone, pool: 0.81, well: SIMD2(0.025, 0.02)),
        Dish(id: "duanni", name: "黄金段泥", family: .stone, pool: 0.82),
    ]

    static func find(_ id: String) -> Dish { presets.first { $0.id == id } ?? standard }

    /// The three dishes on the tray.
    enum Place: String, CaseIterable, Identifiable {
        case ink, water, paste
        var id: String { rawValue }
        /// Where the choice for it is kept.
        var key: String { "dish.\(rawValue)" }
        /// What it is until one is chosen.
        var standard: String {
            switch self {
            case .ink: "crackle"
            case .water: "jade"
            case .paste: "persimmon"
            }
        }
        var name: LocalizedStringKey {
            switch self {
            case .ink: "墨盘"
            case .water: "清水盘"
            case .paste: "印泥盘"
            }
        }
    }
}

/// A dish seen from above, empty.
struct DishPicture: View {
    let dish: Dish
    @Environment(\.swatch) private var isSwatch
    @Environment(\.displayScale) private var scale

    private nonisolated static let swatchSide: CGFloat = 96
    private nonisolated(unsafe) static let swatchCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        // Room for every dish, or opening the panel would draw them all again.
        c.countLimit = Dish.presets.count + 8
        return c
    }()

    nonisolated static func prewarmSwatches(scale: CGFloat = 3) {
        for dish in Dish.presets {
            _ = circularSwatch(for: dish, scale: scale)
        }
    }

    nonisolated static func circularSwatch(for dish: Dish, scale: CGFloat) -> UIImage? {
        let s = max(1, scale)
        let key = "\(dish.id)@\(Int((s * 100).rounded()))" as NSString
        if let hit = swatchCache.object(forKey: key) { return hit }
        guard let source = UIImage(named: dish.picture) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        format.opaque = false
        let rect = CGRect(x: 0, y: 0, width: swatchSide, height: swatchSide)
        let rendered = UIGraphicsImageRenderer(size: rect.size, format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .high
            ctx.cgContext.addEllipse(in: rect)
            ctx.cgContext.clip()
            source.draw(in: rect)
        }
        let prepared = rendered.preparingForDisplay() ?? rendered
        swatchCache.setObject(prepared, forKey: key)
        return prepared
    }

    var body: some View {
        if isSwatch, let thumb = Self.circularSwatch(for: dish, scale: scale) {
            Image(uiImage: thumb)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
        } else {
            Image(dish.picture).resizable().interpolation(.high)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(Circle())
        }
    }
}

/// The shade a dish throws on what it stands on: dark and close where it touches, and wide and
/// faint away from the light. The dish's own picture has only a hairline of it.
private struct DishShade: ViewModifier {
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                ZStack {
                    Circle().fill(.black.opacity(0.30)).frame(width: side * 0.92, height: side * 0.92)
                        .blur(radius: side * 0.055).offset(x: side * 0.035, y: side * 0.065)
                    Circle().fill(.black.opacity(0.42)).frame(width: side * 0.93, height: side * 0.93)
                        .blur(radius: side * 0.014).offset(x: side * 0.010, y: side * 0.020)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func dishShade() -> some View { modifier(DishShade()) }
}
