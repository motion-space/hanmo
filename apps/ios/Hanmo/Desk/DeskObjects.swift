import SwiftUI

// MARK: - Surfaces

/// The appearance the system is in. The desk's own views are told a scheme that follows the desk
/// (light on a light desk, for what is written on it to show), so what is to follow the system,
/// as felt and a tray set to 自动 do, asks for this one. Nil where nothing has said: the scheme
/// there is the system's own.
private struct SystemSchemeKey: EnvironmentKey {
    static let defaultValue: ColorScheme? = nil
}

/// A swatch is being drawn: a small corner of a surface, in a panel.
private struct SwatchKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var systemScheme: ColorScheme? {
        get { self[SystemSchemeKey.self] }
        set { self[SystemSchemeKey.self] = newValue }
    }
    var swatch: Bool {
        get { self[SwatchKey.self] }
        set { self[SwatchKey.self] = newValue }
    }
    /// Set inside a non-lazy scrolling gallery so off-screen cards drop their `RenderedEdge`
    /// shader textures until they scroll near the viewport.
    @Entry var deferTornEdge = false
}

/// A surface's picture laid in tiles over whatever it is given, one tile `width` points wide.
/// A swatch shows only the corner of it, and has a small picture of just that corner
/// (`<name>-swatch`, design/desk-surfaces/make.py): a panel of swatches does not have every
/// large picture there is opened to show a thumb's width of each.
struct SurfaceTile: View {
    let name: String
    let width: CGFloat
    @Environment(\.swatch) private var swatch
    /// How much of the surface the small picture is of, in points (`SWATCH` in make.py).
    private static let corner = CGSize(width: 136, height: 102)

    private nonisolated(unsafe) static let swatchCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        return c
    }()

    nonisolated static func prewarmSwatches() {
        var names: Set<String> = ["Desk-linen", "Desk-matte", "Felt"]
        for m in DeskMaterial.presets {
            if let picture = m.picture { names.insert(picture) }
        }
        for name in names {
            _ = preparedSwatch(name)
        }
    }

    nonisolated private static func preparedSwatch(_ name: String) -> UIImage? {
        let key = (name + "-swatch") as NSString
        if let hit = swatchCache.object(forKey: key) { return hit }
        guard let raw = UIImage(named: key as String) else { return nil }
        let decoded = raw.preparingForDisplay() ?? raw
        swatchCache.setObject(decoded, forKey: key)
        return decoded
    }

    var body: some View {
        if swatch, let small = Self.preparedSwatch(name) {
            Color.clear
                .overlay(alignment: .topLeading) {
                    // At its own size where the swatch is no larger, and grown to cover one that is.
                    Image(uiImage: small).resizable()
                        .aspectRatio(Self.corner.width / Self.corner.height, contentMode: .fill)
                        .frame(minWidth: Self.corner.width, minHeight: Self.corner.height)
                }
                .clipped()
        } else if let picture = UIImage(named: name)?.cgImage {
            Self.tiled(picture, width: width)
        }
    }

    /// `picture` over and over, each `width` points wide. Not an `ImagePaint`: iOS 17 lays that
    /// down once and draws its edges out over the rest.
    static func tiled(_ picture: CGImage, width: CGFloat) -> some View {
        Image(decorative: picture, scale: CGFloat(picture.width) / max(1, width)).resizable(resizingMode: .tile)
    }
}

/// The desk top, in whichever material is chosen (or a given one, for swatches).
struct WoodSurface: View {
    @CurrentDesk private var current
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.swatch) private var swatch
    var material: DeskMaterial?
    /// How light the painted surface's picture is over all (`MATTE` in
    /// design/desk-surfaces/make.py prints it), and how wide one tile of it lies, in points.
    private static let matteLight = 0.9706
    private static let matteTile: CGFloat = 640
    /// How wide one tile of the linen's picture lies.
    private static let linenTile: CGFloat = 300

    /// What a picture of the desk top is of.
    private struct Request: Equatable {
        var material: DeskMaterial
        var swatch: Bool
        var size: CGSize
        var scale: CGFloat
        /// Nothing can be drawn from the background: asked again once the app is back.
        var background: Bool

        func matches(_ other: Request) -> Bool {
            material == other.material && swatch == other.swatch && size == other.size && scale == other.scale
        }
    }
    @State private var drawn: (request: Request, picture: UIImage)?
    /// The size a picture was last asked for in: another one now is a size on its way to a third.
    @State private var asked: CGSize?

    var body: some View {
        let m = material ?? current
        if m.kind == 5, UIImage(named: "Desk-linen") != nil {
            // Linen is a melange: pale yarns and dyed ones woven in at random. Its picture
            // says which yarn is where; the dyed one is the cloth's colour, deepened, the
            // pale one that colour bleached most of the way to white.
            let c = RGB((m.dark.r + m.light.r) / 2, (m.dark.g + m.light.g) / 2, (m.dark.b + m.light.b) / 2)
            let deep = Color(red: c.r * 0.74, green: c.g * 0.72, blue: c.b * 0.68)
            let pale: (Double) -> Double = { $0 + (1 - $0) * 0.45 + 0.1 * $0 }
            let tile = SurfaceTile(name: "Desk-linen", width: Self.linenTile)
            Group {
                if #available(iOS 17, *), Compat.shaderEffects {
                    tile.colorEffect(ShaderLibrary.duotone(.color(deep), .color(Color(red: min(1, pale(c.r)), green: min(1, pale(c.g)), blue: min(1, pale(c.b))))))
                } else {
                    tile.colorMultiply(Color(red: min(1, c.r / 0.5), green: min(1, c.g / 0.5), blue: min(1, c.b / 0.5)))
                }
            }
            .overlay(LinearGradient(colors: [.white.opacity(0.04), .clear, .black.opacity(0.07)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing))
        } else if m.kind == 3, UIImage(named: "Desk-matte") != nil {
            // A plain top is painted: a photograph of a painted surface, in the top's colour.
            let c = RGB((m.dark.r + m.light.r) / 2, (m.dark.g + m.light.g) / 2, (m.dark.b + m.light.b) / 2)
            SurfaceTile(name: "Desk-matte", width: Self.matteTile)
                .colorMultiply(Color(red: min(1, c.r / Self.matteLight), green: min(1, c.g / Self.matteLight),
                                     blue: min(1, c.b / Self.matteLight)))
                .overlay(LinearGradient(colors: [.white.opacity(0.05), .clear, .black.opacity(0.07)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing))
        } else if swatch {
            swatchSurface(m)
        } else {
            GeometryReader { geo in
                let request = Request(material: m, swatch: false, size: geo.size, scale: displayScale, background: scenePhase == .background)
                surface(request)
                    .task(id: request) { await draw(request) }
            }
        }
    }

    @ViewBuilder
    private func swatchSurface(_ m: DeskMaterial) -> some View {
        if let name = m.picture {
            let tile = SurfaceTile(name: name, width: m.tile)
            if m.kind == 7 {
                tile.overlay(LinearGradient(colors: [.white.opacity(0.28), .clear, .black.opacity(0.06)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                tile.overlay {
                    EllipticalGradient(colors: [Color(white: 0.7), Color(white: 0.52), Color(white: 0.34)],
                                       center: UnitPoint(x: 0.15, y: 0), startRadiusFraction: 0, endRadiusFraction: 1.15)
                        .blendMode(.softLight)
                }
                .compositingGroup()
            }
        } else {
            DrawnSwatch(material: m)
        }
    }

    /// The still picture once there is one of this size. Until then the last one of the same
    /// material, stretched; or what the picture is made from, without its light.
    @ViewBuilder
    private func surface(_ r: Request) -> some View {
        let m = r.material
        if let picture = picture(for: r) {
            Image(uiImage: picture).resizable()
        } else if let name = m.picture {
            // As large on every screen: the grain of a wood is as wide on a phone as on a tablet.
            let tile = SurfaceTile(name: name, width: m.tile)
            if m.kind == 7 {
                // The stone, and only a breath of the light.
                tile.overlay(LinearGradient(colors: [.white.opacity(0.28), .clear, .black.opacity(0.06)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                // In the varnish's light, which falls from the upper left and dies away across the
                // top, without the window.
                tile.overlay {
                    EllipticalGradient(colors: [Color(white: 0.7), Color(white: 0.52), Color(white: 0.34)],
                                       center: UnitPoint(x: 0.15, y: 0), startRadiusFraction: 0, endRadiusFraction: 1.15)
                        .blendMode(.softLight)
                }
                .compositingGroup()
            }
        } else if m.kind < 6, #available(iOS 17, *), Compat.shaderEffects {
            // The live shader looks the same, and costs the main thread nothing.
            Rectangle()
                .fill(m.dark.color)
                .colorEffect(ShaderLibrary.deskSurface(.float2(r.size), .float(m.kind), .color(m.dark.color), .color(m.light.color),
                                                       .float4(m.plank, m.rings, m.sheen, m.knots)))
        } else {
            Rectangle().fill(m.light.color)
        }
    }

    private func picture(for r: Request) -> UIImage? {
        if let drawn, drawn.request.matches(r) { return drawn.picture }
        if let kept = SurfacePicture.desk(r.material, swatch: r.swatch, kept: true, size: r.size, scale: r.scale) { return kept }
        // Without shader effects there is nothing to show meanwhile: drawn here and now.
        if !Compat.shaderEffects { return SurfacePicture.desk(r.material, swatch: r.swatch, size: r.size, scale: r.scale) }
        if r.material.kind >= 6 || r.material.picture != nil, let drawn, drawn.request.material == r.material { return drawn.picture }
        return nil
    }

    /// Draws the picture off the main thread, once the size has stopped changing.
    private func draw(_ r: Request) async {
        guard !r.background, r.size.width > 0, r.size.height > 0 else { return }
        if let drawn, drawn.request.matches(r) { return }
        if let asked, asked != r.size, SurfacePicture.desk(r.material, swatch: r.swatch, kept: true, size: r.size, scale: r.scale) == nil {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
        }
        asked = r.size
        let picture = await Task.detached(priority: .userInitiated) {
            SurfacePicture.desk(r.material, swatch: r.swatch, size: r.size, scale: r.scale)
        }.value
        guard !Task.isCancelled, let picture else { return }
        drawn = (r, picture)
    }
}

/// A swatch of a material that has no photograph: its picture, kept or drawn off the main thread,
/// and its plain colour until there is one.
private struct DrawnSwatch: View {
    let material: DeskMaterial
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase

    private struct Request: Equatable {
        var material: DeskMaterial
        var scale: CGFloat
        /// Nothing can be drawn from the background: asked again once the app is back.
        var background: Bool
    }
    /// Held here too: the cache may be emptied while the swatch is on screen.
    @State private var drawn: (material: DeskMaterial, scale: CGFloat, picture: UIImage)?

    var body: some View {
        let request = Request(material: material, scale: displayScale, background: scenePhase == .background)
        Group {
            if let picture = picture(for: request) {
                Image(uiImage: picture).resizable()
            } else {
                Rectangle().fill(material.light.color)
            }
        }
        .task(id: request) { await draw(request) }
    }

    private func picture(for r: Request) -> UIImage? {
        if let drawn, drawn.material == r.material, drawn.scale == r.scale { return drawn.picture }
        return SurfacePicture.swatch(r.material, kept: true, scale: r.scale)
    }

    private func draw(_ r: Request) async {
        if let picture = picture(for: r) {
            if drawn?.picture !== picture { drawn = (r.material, r.scale, picture) }
            return
        }
        guard !r.background else { return }
        let picture = await Task.detached(priority: .userInitiated) {
            SurfacePicture.swatch(r.material, scale: r.scale)
        }.value
        guard !Task.isCancelled, let picture else { return }
        drawn = (r.material, r.scale, picture)
    }
}

/// 毛毡: a mat of felt a few points thick, cut by hand. Its ragged, frayed edge, where that
/// lifts off the desk and the shadow under it are a render of a mat (design/desk-tools/felt.py)
/// laid round this one, whatever its size.
struct FeltMat: View {
    @CurrentFelt private var felt

    /// How round its corners are cut, where it lies by the corners of a screen that has round
    /// ones; square as the render's otherwise.
    var radii: RectangleCornerRadii?
    /// How far up the wool's picture is moved: for a mat that carries on another's.
    var shift: CGFloat = 0

    var body: some View {
        let fill = FeltFill(color: felt.rgb).padding(.top, -shift)
        if #available(iOS 17, *), Compat.shaderEffects, UIImage(named: "Felt-mask") != nil {
            fill
                // The edge strays a little out past where the mat is taken to end.
                .padding(-4)
                .mask { RenderedEdge(picture: "Felt-mask", radii: radii) }
                .overlay { RenderedEdge(picture: "Felt-shade", radii: radii) }
        } else {
            let shape = RoundedRectangle(cornerRadius: 5)
            fill
                .clipShape(shape)
                // Thick enough to catch the light along its top edge and to shade its lower one.
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.2), .clear, .black.opacity(0.35)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
                .compositingGroup()
                .shadow(color: .black.opacity(0.5), radius: 10, x: 4, y: 8)
                .shadow(color: .black.opacity(0.5), radius: 1.5, x: 1, y: 2)
        }
    }
}

/// One mat of felt of any height. A layer over some 2700 points tall is not drawn at all, so a
/// longer mat is laid in lengths, each a mat with its ends cut off where the next takes it up.
/// Each is drawn in bands, and only those on the screen or about to be: a band is drawn by way of
/// several textures of its size, and a whole gallery's felt at once took 400 MB on an iPad.
struct LongFeltMat: View, Equatable {
    /// Laid anew only for this: a picture given to a shader is never the same as the last, so felt
    /// gone over again is drawn again, whatever it was that changed in the page it is in.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.radius == b.radius && a.whole == b.whole }

    /// How round its two upper corners are cut; square as the render's where 0.
    var radius: CGFloat = 0
    /// Laid in the one length however tall, as a `FeltMat` is, and only drawn in bands.
    var whole = false

    /// The rendered edge's corner, and what lies between two of them, which is read over and over
    /// along a side, every other time the other way round (`feltEdge` in Surfaces.metal): two
    /// lengths meet where both are at the start of it, and the edge runs on without a step.
    private static let corner: CGFloat = 56
    private static let between: CGFloat = 260 - 2 * corner
    private static let run: CGFloat = 8 * between
    /// Room for the edge's own straying and the shadow it throws.
    private static let margin: CGFloat = 30

    @State private var near = Bands.first
    @CurrentFelt private var felt

    private struct Length: Identifiable {
        let id: Int
        /// Where the mat it is cut from begins and how tall that is, and what is kept of it.
        var top, height, from, to: CGFloat
        /// It is cut from the first of them, which has the head's corners.
        var first = false
    }

    private func lengths(_ height: CGFloat) -> [Length] {
        // What the head's corner takes of the side, before the edge begins to repeat.
        let head = radius > 0 ? radius : Self.corner
        var cut: CGFloat = 0
        var all: [Length] = []
        while !whole, height - cut > Self.run * 1.5 {
            let first = all.isEmpty
            let next = first ? head + Self.run : cut + Self.run
            let top = first ? 0 : cut - Self.corner
            all.append(Length(id: all.count, top: top, height: (first ? head : Self.corner) + Self.run + Self.between + Self.corner,
                              from: first ? -Self.margin : cut, to: next))
            cut = next
        }
        let top = all.isEmpty ? 0 : cut - Self.corner
        all.append(Length(id: all.count, top: top, height: height - top,
                          from: all.isEmpty ? -Self.margin : cut, to: height + Self.margin))
        return all
    }

    /// The bands of every length that are on the screen or near it.
    private func bands(_ height: CGFloat) -> [Length] {
        var all: [Length] = []
        var id = 0
        for part in lengths(height) {
            for cut in Bands.cuts(from: part.from, to: part.to) {
                if cut.upperBound >= near.lowerBound, cut.lowerBound <= near.upperBound {
                    all.append(Length(id: id, top: part.top, height: part.height, from: cut.lowerBound, to: cut.upperBound, first: part.id == 0))
                }
                id += 1
            }
        }
        return all
    }

    var body: some View {
        GeometryReader { geo in
            if #available(iOS 17, *), Compat.shaderEffects, UIImage(named: "Felt-mask") != nil {
                ForEach(bands(geo.size.height)) { part in
                    let radii = part.first && radius > 0 ? RectangleCornerRadii(topLeading: radius, topTrailing: radius) : nil
                    band(part, of: geo.size, radii)
                }
            } else {
                ForEach(lengths(geo.size.height)) { part in
                    let radii = part.id == 0 && radius > 0 ? RectangleCornerRadii(topLeading: radius, topTrailing: radius) : nil
                    FeltMat(radii: radii, shift: part.top.truncatingRemainder(dividingBy: FeltFill.tile))
                        .frame(width: geo.size.width, height: part.height)
                        .clipShape(Band(top: part.from - part.top, bottom: part.to - part.top, out: Self.margin))
                        .offset(y: part.top)
                }
            }
        }
        .modifier(Bands.Near(near: $near))
        .allowsHitTesting(false)
    }

    /// One band, as `FeltMat` has it, and nothing drawn of the length it is cut from but this.
    @available(iOS 17, *)
    private func band(_ part: Length, of size: CGSize, _ radii: RectangleCornerRadii?) -> some View {
        // The wool runs a little out past where the mat is taken to end, and its picture is laid
        // over and over from there.
        EdgeBand(picture: "Felt", size: CGSize(width: size.width, height: part.height), top: part.top, from: part.from, to: part.to,
                 foot: size.height, out: 4, tile: FeltFill.tile, radii: radii) { FeltFill(color: felt.rgb) }
    }

    private struct Band: Shape {
        let top, bottom, out: CGFloat
        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX - out, y: rect.minY + top, width: rect.width + 2 * out, height: bottom - top))
        }
    }
}

/// What is too tall to be drawn all at once, and is drawn in bands: only those on the screen or
/// about to be. Cut out of the same sheet, they are the same picture to the last thread.
enum Bands {
    /// How tall one is.
    private static let tall: CGFloat = 296
    /// How far off the screen one is laid already, scrolled toward.
    private static let ahead: CGFloat = 700
    /// What is laid before it is known where the screen is.
    static let first: ClosedRange<CGFloat> = -30...1600

    static func cuts(from: CGFloat, to: CGFloat) -> [ClosedRange<CGFloat>] {
        var all: [ClosedRange<CGFloat>] = []
        var from = from
        // The first begins above the sheet, with its edge: cut level with the others all the same.
        var next = max(0, from) + tall
        while from < to {
            // None so narrow that it is only a sliver.
            let end = to - next < tall / 2 ? to : next
            all.append(from...end)
            from = end
            next = end + tall
        }
        return all
    }

    /// Tells what of a view is on the screen or near it, in steps of a band: it is not laid anew
    /// for every point it is scrolled.
    struct Near: ViewModifier {
        @Binding var near: ClosedRange<CGFloat>

        func body(content: Content) -> some View {
            content.onGeometryChange(for: ClosedRange<CGFloat>.self) { geo in
                // All of it, where it is in nothing that scrolls.
                guard let seen = geo.bounds(of: .scrollView) else { return 0...max(0, geo.size.height) }
                let low = ((seen.minY - ahead) / tall).rounded(.down) * tall
                return low...max(low, ((seen.maxY + ahead) / tall).rounded(.up) * tall)
            } action: { near = $0 }
        }
    }
}

/// One band of a sheet with a rendered edge, and nothing drawn of the sheet but this.
@available(iOS 17, *)
private struct EdgeBand<Fill: View>: View {
    /// Whose edge: "Felt" or "Page".
    let picture: String
    /// The sheet's, and where its top is, where the band begins and ends, and where all of it does.
    let size: CGSize
    let top, from, to, foot: CGFloat
    /// How far past the sheet's end its fill runs, and how tall the picture is that the fill lays
    /// over and over.
    let out, tile: CGFloat
    let radii: RectangleCornerRadii?
    var corner: CGFloat = RenderedEdge.feltCorner
    @ViewBuilder let fill: Fill

    var body: some View {
        let margin = RenderedEdge.margin
        let laid = -out + max(0, ((from + out) / tile).rounded(.down)) * tile
        Color.clear
            .frame(width: size.width + 2 * margin, height: to - from)
            .overlay(alignment: .topLeading) {
                fill
                    .frame(width: size.width + 2 * out, height: max(0, min(to, foot + out) - laid))
                    .offset(x: margin - out, y: laid - from)
            }
            .clipped()
            .mask { edge("-mask") }
            .overlay { edge("-shade") }
            .offset(x: -margin, y: from)
    }

    private func edge(_ part: String) -> some View {
        RenderedEdge.band(picture + part, of: size, radii: radii, corner: corner, down: from - top)
    }
}

/// A rendered edge, laid round a sheet of any size: the outline (`-mask`), or the light and
/// shade and the shadow thrown (`-shade`). The felt's and the page's are rendered alike.
@available(iOS 17, *)
struct RenderedEdge: View {
    let picture: String
    var radii: RectangleCornerRadii?
    /// How much larger than it was rendered: a sheet seen from nearer has a coarser edge.
    var scale: CGFloat = 1

    /// The render's: the desk kept round the sheet, the sheet's side, and how much of a side is
    /// its corner (`MARGIN` and `SIDE` in felt.py).
    static let margin: CGFloat = 30
    static let side: CGFloat = 260
    static let feltCorner: CGFloat = 56
    var corner: CGFloat = Self.feltCorner
    /// The page's: its render has a flaw by one corner that reaches further than that.
    static let page: CGFloat = 70

    /// A band of the edge of a mat of a size, `down` from the mat's top, with the margin at either side.
    static func band(_ picture: String, of size: CGSize, radii: RectangleCornerRadii?, corner: CGFloat, down: CGFloat) -> some View {
        let shape = Shader.Argument.float3(margin, side, corner), down = Shader.Argument.float(down + margin)
        let shader = if let r = radii {
            ShaderLibrary.feltEdgeBand(.float2(size), shape, .float4(r.topLeading, r.topTrailing, r.bottomTrailing, r.bottomLeading),
                                       down, .image(Image(picture)))
        } else {
            ShaderLibrary.feltEdgeSquareBand(.float2(size), shape, down, .image(Image(picture)))
        }
        return Rectangle().fill(.black).colorEffect(shader)
    }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width - 2 * Self.margin * scale, height: geo.size.height - 2 * Self.margin * scale)
            let shape = Shader.Argument.float3(Self.margin * scale, Self.side * scale, corner * scale)
            if let r = radii {
                Rectangle()
                    .fill(.black)
                    .colorEffect(ShaderLibrary.feltEdgeRound(
                        .float2(size), shape, .float4(r.topLeading, r.topTrailing, r.bottomTrailing, r.bottomLeading),
                        .image(Image(picture))))
            } else {
                Rectangle()
                    .fill(.black)
                    .colorEffect(ShaderLibrary.feltEdge(.float2(size), shape, .image(Image(picture))))
            }
        }
        .padding(-Self.margin * scale)
    }
}

/// A picture of a sheet of paper, given the edge the pages of the home have, and the shadow that
/// comes with it: a work in the gallery.
struct TornEdge: ViewModifier {
    var radius: CGFloat = 5
    var scale: CGFloat = 1
    /// The light and shade of it laid on again, this strongly: an edge that lifts more.
    var lift = 0.0

    @Environment(\.deferTornEdge) private var deferEdge
    @State private var near = false

    /// The edge strays in and out: drawn this far in, it takes a little off the picture all
    /// round and never runs out past it.
    private static let inset: CGFloat = 0.8
    private static let ahead: CGFloat = 400

    func body(content: Content) -> some View {
        let active = !deferEdge || near
        Group {
            if active, #available(iOS 17, *), Compat.shaderEffects, UIImage(named: "Page-mask") != nil {
                let radii = RectangleCornerRadii(topLeading: radius, bottomLeading: radius, bottomTrailing: radius, topTrailing: radius)
                content
                    .mask { RenderedEdge(picture: "Page-mask", radii: radii, scale: scale, corner: RenderedEdge.page).padding(Self.inset * scale) }
                    .overlay { RenderedEdge(picture: "Page-shade", radii: radii, scale: scale, corner: RenderedEdge.page).padding(Self.inset * scale).allowsHitTesting(false) }
                    .overlay {
                        if lift > 0 { RenderedEdge(picture: "Page-shade", radii: radii, scale: scale, corner: RenderedEdge.page).padding(Self.inset * scale).opacity(lift).allowsHitTesting(false) }
                    }
            } else {
                content
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
            }
        }
        .modifier(ScrollNear(enabled: deferEdge, ahead: Self.ahead, near: $near))
    }
}

/// The same edge on a square sheet hung by its corner, a 斗方: only cut, with no shade.
struct TornDiamond: ViewModifier {
    var scale: CGFloat = 1

    @Environment(\.deferTornEdge) private var deferEdge
    @State private var near = false

    func body(content: Content) -> some View {
        let active = !deferEdge || near
        Group {
            if active, #available(iOS 17, *), Compat.shaderEffects, UIImage(named: "Page-mask") != nil {
                content.mask {
                    GeometryReader { geo in
                        let side = min(geo.size.width, geo.size.height) / 2.0.squareRoot()
                        RenderedEdge(picture: "Page-mask", radii: RectangleCornerRadii(topLeading: 2, bottomLeading: 2, bottomTrailing: 2, topTrailing: 2), scale: scale, corner: RenderedEdge.page)
                            .frame(width: side - 1.6 * scale, height: side - 1.6 * scale)
                            .rotationEffect(.degrees(45))
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            } else {
                content.clipShape(PaperOutline(diamond: true))
            }
        }
        .modifier(ScrollNear(enabled: deferEdge, ahead: 400, near: $near))
    }
}

/// Tracks whether a view lies within `ahead` points of its enclosing scroll view's visible bounds.
private struct ScrollNear: ViewModifier {
    let enabled: Bool
    let ahead: CGFloat
    @Binding var near: Bool

    func body(content: Content) -> some View {
        if enabled {
            let ahead = ahead
            content.onGeometryChange(for: Bool.self) { geo in
                guard let seen = geo.bounds(of: .scrollView) else { return true }
                return seen.maxY > -ahead && seen.minY < geo.size.height + ahead
            } action: { near = $0 }
        } else {
            content
        }
    }
}

/// The paper a page of the home is written on, its edge torn a little rough
/// (design/desk-tools/page.py). White, or dyed dark.
private struct PagePaper: View {
    let dark: Bool
    /// How round its corners are.
    let radius: CGFloat
    @State private var near = Bands.first

    /// Darker than the dark felt it lies on, and as warm as the white one.
    private static let night = Color(red: 0.112, green: 0.108, blue: 0.102)

    var body: some View {
        if #available(iOS 17, *), Compat.shaderEffects, UIImage(named: "Page-mask") != nil {
            let radii = RectangleCornerRadii(topLeading: radius, bottomLeading: radius, bottomTrailing: radius, topTrailing: radius)
            GeometryReader { geo in
                ForEach(Array(Bands.cuts(from: -RenderedEdge.margin, to: geo.size.height + RenderedEdge.margin).enumerated()), id: \.offset) { _, cut in
                    if cut.upperBound >= near.lowerBound, cut.lowerBound <= near.upperBound {
                        // The edge strays a little out past where the sheet is taken to end.
                        EdgeBand(picture: "Page", size: geo.size, top: 0, from: cut.lowerBound, to: cut.upperBound, foot: geo.size.height,
                                 out: 2, tile: Self.tile, radii: radii) { sheet }
                    }
                }
            }
            .modifier(Bands.Near(near: $near))
        } else {
            sheet
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .shadow(color: .black.opacity(dark ? 0.5 : 0.3), radius: 5, y: 3)
        }
    }

    /// How tall the picture of its tooth lies.
    private static let tile: CGFloat = UIImage(named: "Desk-matte").map { $0.size.height * 0.22 } ?? 256

    private var sheet: some View {
        let paper = PaperKind.presets[0]
        return ZStack {
            Rectangle().fill(dark ? Self.night : paper.tint.color)
            // The tooth of the paper, as on the sheets in the tray.
            if let tooth = UIImage(named: "Desk-matte"), let picture = tooth.cgImage {
                SurfaceTile.tiled(picture, width: tooth.size.width * 0.22)
                    .blendMode(.multiply)
                    .opacity(0.35 + 0.6 * paper.grain)
            }
        }
        .compositingGroup()
    }
}

/// A page of the home laid out as the desk is: a sheet of paper for the page, on the mat of
/// felt, on the desk. The sheet is white by day and dyed dark in the dark theme, whatever the desk.
///
/// On a narrow screen the mat is wider than the screen and runs off it on every side but the
/// top, where its edge shows: the page keeps the width it had.
struct OnDeskSheet: ViewModifier {
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.colorScheme) private var scheme
    @Environment(\.systemScheme) private var system
    /// How far past the page's end the sheet runs: enough for a short page to reach the foot of
    /// the tallest screen, and a long one pulled up past its end. No more than that: the mat is
    /// one layer, and one over some 2700 points tall (8192 pixels) is not drawn at all.
    private static let run: CGFloat = 700
    private static let maxCachedPageHeight: CGFloat = 1800
    /// High-water page height for the current width so switching to shorter groups does not
    /// resize and re-render the full-page `PagePaper` and `FeltMat` edge shaders.
    @State private var sheetSize = CGSize.zero

    func body(content: Content) -> some View {
        let narrow = width == .compact, dark = (system ?? scheme) == .dark
        let topPad: CGFloat = narrow ? 16 : 44
        let bottomPad: CGFloat = narrow ? 22 : 44
        let fixedHeight = sheetSize.height > 0 ? sheetSize.height : nil
        content
            .environment(\.colorScheme, dark ? .dark : .light)
            .padding(narrow ? 12 : 18)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { now in
                guard now.height <= Self.maxCachedPageHeight else {
                    if sheetSize != .zero { sheetSize = .zero }
                    return
                }
                if abs(now.width - sheetSize.width) > 1 {
                    sheetSize = now
                } else if now.height > sheetSize.height {
                    sheetSize.height = now.height
                }
            }
            .background(alignment: .top) {
                // Round as the cards on it are, about the same centres.
                PagePaper(dark: dark, radius: narrow ? 36 : 42)
                    // The sheet runs off the foot of the screen, and the mat with it: only their
                    // heads are seen.
                    .frame(height: fixedHeight.map { $0 + Self.run })
                    .padding(.bottom, fixedHeight == nil ? -Self.run : 0)
            }
            // Where there is room the mat shows well out round the sheet.
            .padding(.horizontal, narrow ? 8 : 64)
            .padding(.top, topPad)
            .padding(.bottom, bottomPad)
            .background(alignment: .top) {
                LongFeltMat(whole: true).equatable()
                    .padding(.horizontal, narrow ? -60 : 0)
                    .frame(height: fixedHeight.map { $0 + topPad + bottomPad + Self.run + 100 })
                    .padding(.bottom, fixedHeight == nil ? -Self.run - 100 : 0)
            }
            .padding(.horizontal, narrow ? 0 : 14)
    }
}

/// Softens what runs up under the status bar on a page that has no bar of its own for the
/// system to do it: the time would be lost among it.
struct StatusVeil: ViewModifier {
    /// The page has been scrolled up under it.
    let under: Bool
    /// How tall the status bar is.
    let top: CGFloat

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            Rectangle().fill(.regularMaterial)
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                .frame(height: top + 16)
                .offset(y: -top)
                .opacity(under ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: under)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// For a page laid out as a sheet on the desk: the sheet and the mat run on past the page's
    /// end, to the foot of the screen, and the bar there does not fade them out into the desk.
    @ViewBuilder
    func onDeskSheetRuns(_ on: Bool = true) -> some View {
        if #available(iOS 26, *) {
            scrollClipDisabled(on).scrollEdgeEffectHidden(on, for: .bottom)
        } else {
            scrollClipDisabled(on)
        }
    }
}

/// The felt under the sheet: it is zoomed and moved as the sheet is, about its own middle, which
/// is the middle of where the sheet lies at rest.
struct FeltUnderSheet: View {
    @ObservedObject var view: SheetView
    var radii: RectangleCornerRadii?

    var body: some View {
        FeltMat(radii: radii)
            .scaleEffect(view.zoom)
            .offset(x: view.pan.x, y: view.pan.y)
    }
}

/// Felted wool of one colour, filling whatever it is given.
struct FeltFill: View {
    var color: RGB
    @Environment(\.displayScale) private var displayScale
    /// How light the felt's picture is over all (`FELT` in design/desk-surfaces/make.py): the
    /// colour is divided by it, for the felt to come out the colour chosen.
    private static let light = 0.8
    /// How wide one tile of the picture lies, in points.
    static let tile: CGFloat = 460

    var body: some View {
        if UIImage(named: "Felt") != nil {
            // A picture of grey felt, dyed.
            SurfaceTile(name: "Felt", width: Self.tile)
                .colorMultiply(Color(red: min(1, Double(color.r) / Self.light), green: min(1, Double(color.g) / Self.light),
                                     blue: min(1, Double(color.b) / Self.light)))
        } else {
            GeometryReader { geo in
                if #available(iOS 17, *), Compat.shaderEffects {
                    Rectangle()
                        .fill(color.color)
                        // The colour goes in as an argument: a shader whose arguments have not changed
                        // is not run again, so changing only the fill would leave the old felt showing.
                        .colorEffect(ShaderLibrary.feltWool(.float2(geo.size), .color(color.color)))
                } else if let picture = SurfacePicture.felt(color, size: geo.size, scale: displayScale) {
                    Image(uiImage: picture).resizable()
                } else {
                    Rectangle().fill(color.color)
                }
            }
        }
    }
}

/// 特效：光影. Sunlight across the desk and all that lies on it: the shadow of a window's bars,
/// or of bamboo outside it. Only light: nothing of it is part of the work.
/// It is alive: the sun goes over, so a window's light creeps across the desk and back, and the
/// wind stirs the bamboo. How warm the light is, which way the window's falls and how fast it
/// goes, and how hard it blows are set in 特效.
struct DeskLight: View {
    @AppStorage("deskLight") private var keptKind = ""
    @AppStorage(Keys.warmth) private var keptWarmth = DeskLight.daylight
    @AppStorage(Keys.angle) private var keptAngle = 0.0
    @AppStorage(Keys.speed) private var speed = 0.3
    @AppStorage(Keys.wind) private var keptWind = 0.35
    @AppStorage(Keys.size) private var keptSize = 1.0
    @AppStorage(Keys.slant) private var slant = 0.0
    /// 光照强度, 0…1: how deep the shade is, and how much brighter than the desk the sun on it.
    @AppStorage(Keys.power) private var keptPower = DeskLight.strength
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var clock = Clock()
    /// 导出: the light as it is so far through a clip of so many seconds (`part`, 0…1), and not
    /// as the clock has it: a clip's frames are drawn one by one, each at its own time. A clip
    /// plays round and round, so over it the light goes out and comes back to where it began.
    var at: (part: Double, seconds: Double)?
    /// It stands still: the desk is covered, and nothing of it is seen to move.
    var paused = false
    /// Shown for trying it: this light in this wind, and the rest of it as it is before anything
    /// is set, whatever the desk's own is set to.
    var trial: (kind: String, wind: Double)?
    /// The one there is to try: bamboo, in as much wind as there is.
    static let sample = (kind: "leaves", wind: 1.0)

    private var kind: String { trial?.kind ?? keptKind }
    private var wind: Double { trial?.wind ?? keptWind }
    private var warmth: Double { trial == nil ? keptWarmth : Self.daylight }
    private var angle: Double { trial == nil ? keptAngle : 0 }
    private var size: Double { trial == nil ? keptSize : 1 }
    private var power: Double { trial == nil ? keptPower : Self.strength }

    /// What throws the shadow: a window of one make or another, or a tree in leaf. Each is a
    /// picture, `Light-<id>` (design/desk-light/render.py).
    struct Style: Identifiable {
        let id: String
        let name: LocalizedStringKey
        let window: Bool
    }
    static let styles = [
        Style(id: "window", name: "格子窗", window: true), Style(id: "window-tian", name: "田字窗", window: true),
        Style(id: "blinds", name: "百叶窗", window: true), Style(id: "leaves", name: "竹叶", window: false),
        Style(id: "maple", name: "枫叶", window: false), Style(id: "broadleaf", name: "阔叶", window: false),
    ]
    static func isWindow(_ id: String) -> Bool { styles.first { $0.id == id }?.window ?? true }

    /// Below this a window's light stands still, and the air about leaves.
    static let stirs = 0.01
    /// How fast the sun goes over (a window's light) and the wind blows (leaves), by what
    /// 移动速度 and 风速 are set to: nothing where they are set to stand still. The desk and a
    /// clip of it go by the same.
    static func rates(window: Bool, speed: Double, wind: Double) -> (drift: Double, flutter: Double) {
        (window && speed > stirs ? 0.03 + 0.5 * speed : 0, !window && wind > stirs ? 0.5 + 2.2 * wind : 0)
    }
    /// Whether the light of `kind` moves at all, as it is set.
    static func moves(_ kind: String, speed: Double, wind: Double) -> Bool {
        let rates = rates(window: isWindow(kind), speed: speed, wind: wind)
        return !kind.isEmpty && (rates.drift > 0 || rates.flutter > 0)
    }

    enum Keys {
        static let warmth = "deskLightWarmth", angle = "deskLightAngle", speed = "deskLightSpeed", wind = "deskLightWind"
        static let size = "deskLightSize", slant = "deskLightSlant", last = "deskLightLast", power = "deskLightPower"
    }
    static let sizes: ClosedRange<Double> = 0.5...2
    static let angles: ClosedRange<Double> = -45...45

    /// How far the sun has gone over and the wind has blown: each runs on at its own rate, and a
    /// change of rate carries on from where it is, without a jump.
    private final class Clock {
        var last: Date?
        var drift = 0.0, flutter = 0.0
        func run(to date: Date, drift: Double, flutter: Double) {
            let passed = last.map { min(0.1, max(0, date.timeIntervalSince($0))) } ?? 0
            last = date
            self.drift += passed * drift
            self.flutter += passed * flutter
        }
    }

    /// The light's colour temperature, in kelvin: from a low evening sun to an overcast sky.
    static let warmths: ClosedRange<Double> = 2800...7500
    static let daylight = 5200.0
    /// How strong the light is until 光照强度 is set: enough to tell sun from shade, without the
    /// sun washing out a pale sheet.
    static let strength = 0.1

    /// The colour of a black body at `kelvin`, its brightest channel 1 (Tanner Helland's fit).
    static func colour(kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let t = kelvin / 100
        let r = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let g = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let b = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
        let c = [r, g, b].map { min(255, max(0, $0)) / 255 }
        let top = c.max() ?? 1
        return (c[0] / top, c[1] / top, c[2] / top)
    }

    /// What the light multiplies the desk by where it falls, and what the shade takes from the
    /// sky: the one as warm as the sun is, half way from white, the other its opposite.
    static func tints(kelvin: Double) -> (lit: SIMD3<Double>, shade: SIMD3<Double>) {
        let c = colour(kelvin: kelvin), white = colour(kelvin: 6600)
        func part(_ v: Double, _ w: Double) -> Double { min(1, 1 + 0.5 * (v / w - 1)) }
        let lit = (part(c.r, white.r), part(c.g, white.g), part(c.b, white.b))
        let top = max(lit.0, lit.1, lit.2)
        let sun = (lit.0 / top, lit.1 / top, lit.2 / top)
        // The shade is lit by the sky, bluer the warmer the sun.
        let sky = (1 / sun.0, 1 / sun.1, 1 / sun.2), most = max(sky.0, sky.1, sky.2)
        func half(_ v: Double) -> Double { 1 + 0.5 * (v / most - 1) }
        return (SIMD3(sun.0, sun.1, sun.2), SIMD3(half(sky.0), half(sky.1), half(sky.2)))
    }

    /// The light as it is set now, for what draws it without this view.
    struct Setting {
        let kind: String
        let warmth, angle, speed, wind, size, slant, power: Double

        init() {
            func value(_ key: String, _ standard: Double) -> Double { UserDefaults.standard.object(forKey: key) as? Double ?? standard }
            kind = UserDefaults.standard.string(forKey: "deskLight") ?? ""
            warmth = value(Keys.warmth, DeskLight.daylight)
            angle = value(Keys.angle, 0)
            speed = value(Keys.speed, 0.3)
            wind = value(Keys.wind, 0.35)
            size = value(Keys.size, 1)
            slant = value(Keys.slant, 0)
            power = value(Keys.power, DeskLight.strength)
        }

        /// As `trial` shows it.
        init(trial: (kind: String, wind: Double)) {
            kind = trial.kind
            wind = trial.wind
            warmth = DeskLight.daylight
            angle = 0
            speed = 0.3
            size = 1
            slant = 0
            power = DeskLight.strength
        }
    }

    /// Whether a light so strong leaves the desk brighter anywhere than it is without it (above
    /// power ≈ 0.124): where the sun falls full, by `lightShade` and `lightGain` in Surfaces.metal.
    /// Keep the coefficients (0.84, 0.16, 0.5, 1.1) in sync with Surfaces.metal.
    static func lifts(power: Double) -> Bool {
        (0.84 + 0.16 * min(1, max(0, power / 0.5))) * (1 + 1.1 * power) > 1
    }

    @available(iOS 17, *)
    private func lit(_ picture: UIImage, window: Bool, drift: Double, flutter: Double, wind: Double, loop: Double = 0) -> some View {
        let tints = Self.tints(kelvin: warmth)
        func colour(_ c: SIMD3<Double>) -> Color { Color(red: c.x, green: c.y, blue: c.z) }
        return GeometryReader { geo in
            // The light laid on the desk, shade and sun in one; and over it, only where the sun
            // is strong enough to leave the desk brighter than it is, what lifts it that far.
            // Each is a whole screen drawn again every frame, so the second is not laid for nothing.
            ForEach(Self.lifts(power: power) ? [false, true] : [false], id: \.self) { lift in
                Rectangle()
                    .fill(.white)
                    .colorEffect(ShaderLibrary.deskLight(
                        .float2(geo.size),
                        .float4(angle * .pi / 180, drift, flutter, wind),
                        .float4(size, window ? slant : 0, window ? 1 : 0, lift ? -1 - power : power),
                        .float(loop),
                        .color(colour(tints.lit)), .color(colour(tints.shade)), .image(Image(uiImage: picture))))
                    .blendMode(lift ? .colorDodge : .multiply)
            }
        }
    }

    var body: some View {
        if !kind.isEmpty, let picture = UIImage(named: "Light-\(kind)") {
            Group {
                if #available(iOS 17, *), Compat.shaderEffects {
                    let window = Self.isWindow(kind)
                    let rates = Self.rates(window: window, speed: speed, wind: wind)
                    let moving = !still && (rates.drift > 0 || rates.flutter > 0)
                    if let at {
                        // The window's light goes out and back once, at the pace it goes on the
                        // desk. The leaves' wind is told how far through the clip is
                        // and how much of it blows in one: every sway of theirs is then made to
                        // come round a whole number of times (`loop`, in the shader).
                        lit(picture, window: window, drift: rates.drift * at.seconds / 4 * sin(2 * .pi * at.part),
                            flutter: at.part, wind: rates.flutter > 0 ? wind : 0, loop: rates.flutter * at.seconds)
                    } else {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving || paused)) { context in
                            let _ = clock.run(to: context.date, drift: moving ? rates.drift : 0, flutter: moving ? rates.flutter : 0)
                            lit(picture, window: window, drift: clock.drift, flutter: clock.flutter, wind: window || still ? 0 : wind)
                        }
                    }
                } else {
                    Color.clear.overlay {
                        Image(uiImage: picture).resizable().scaledToFill().scaleEffect(1.08)
                    }
                    .clipped()
                    .blendMode(.multiply)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Lettering on the tray, cut into its wood and filled with gold.
struct DeskLabel: View {
    @Environment(\.trayLettering) private var lettering
    let text: LocalizedStringKey
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .serif))
            .tracking(2)
            .foregroundStyle(lettering.color.opacity(0.85))
            .shadow(color: lettering.cut, radius: 0, y: 1)
    }
}

// MARK: - Brushes

/// The head of a brush lying on its side, tip to the left; the handle runs off the right edge.
struct BrushHead: View {
    let kind: BrushKind
    /// Ink on the tuft: colour and how much the brush is carrying (0…1).
    var ink: Color = .black
    var load: Double = 0
    var scale: CGFloat = 1

    private var picture: String { "Brush-\(kind.id)" }

    /// Drawn size of the tuft and ferrule, in points.
    static func metrics(_ kind: BrushKind, scale: CGFloat = 1) -> (length: CGFloat, diameter: CGFloat, ferrule: CGFloat) {
        let diameterCM = 0.35 + 0.45 * pow(kind.widthCM, 0.9)
        let d = (9 + 11 * diameterCM) * scale
        return ((30 + 11 * kind.tuftCM) * scale, d, kind.widthCM > 3 ? d * 0.9 : max(7, d * 0.5))
    }

    var body: some View {
        Image(decorative: picture)
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .overlay {
                if load > 0.02 {
                    wetTuft
                }
            }
    }

    /// The Ink render has the same framing as Dry. Its alpha stops at the horn, and
    /// mid-grey leaves the live ink colour unchanged while the wet hairs catch the light.
    private var wetTuft: some View {
        let relief = Image(decorative: picture + "-ink")
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
        let length = Self.metrics(kind, scale: scale).length
        let reach = min(1, 0.22 + 0.78 * load)
        let fade = 0.22
        return ink
            .overlay { relief.blendMode(.hardLight) }
            .compositingGroup()
            .mask { relief }
            .mask(alignment: .leading) {
                LinearGradient(colors: [.white, .clear],
                               startPoint: UnitPoint(x: reach / (reach + fade), y: 0.5),
                               endPoint: .trailing)
                    .frame(width: (reach + fade) * length)
            }
    }
}

/// Feeds the brush in use from `LoadMeter`, so dipping or writing does not re-evaluate `BrushDock`.
/// The brushes at rest are the same view, dry: were they another, a brush taken up or put back
/// would fade into itself on its way instead of just sliding.
private struct LiveBrushHead: View {
    let kind: BrushKind
    let inUse: Bool
    @ObservedObject var meter: LoadMeter
    let scale: CGFloat

    var body: some View {
        let rgb = meter.inkRGB
        BrushHead(kind: kind,
                  ink: Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z)),
                  load: inUse ? meter.value : 0,
                  scale: scale)
    }
}

/// 印章: a jade seal lying after the brushes, its face to the left and red, or gold, with paste. Along it:
/// the maker's lines and a spray of plum cut into its side, a band of scrolls round its shoulder,
/// and the bridge its cord runs through. The picture is rendered ahead of time.
struct SealStone: View {
    var scale: CGFloat = 1
    /// What its face is inked with: the paste in the hand's dish, unless told.
    var paste: SealPaste?
    @AppStorage(SealHand.pasteKey) private var kept = SealPaste.cinnabar

    /// How far the paste has crept up the stone from its face, and the stone's thickness, in points.
    static func metrics(scale: CGFloat = 1) -> (bare: CGFloat, thickness: CGFloat) { (24 * scale, 30 * scale) }

    var body: some View {
        if let picture = SealArt.side(paste ?? kept) {
            // The picture has a little room round the stone, for the tassel's spread.
            let height = Self.metrics(scale: scale).thickness * 1.24
            Color.clear.overlay(alignment: .leading) {
                Image(uiImage: picture)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: height * picture.size.width / max(picture.size.height, 1), height: height)
            }
        }
    }
}

/// A block rubber lying among the brushes, its rubbing end to the left; the paper sleeve runs off
/// the right edge.
struct RubberBlock: View {
    /// Drawn size of the bare end and the block's thickness, in points.
    static func metrics(scale: CGFloat = 1) -> (bare: CGFloat, thickness: CGFloat) { (24 * scale, 21 * scale) }

    var body: some View {
        Image(decorative: "Eraser")
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
    }
}

/// The brushes, laid so that only their heads reach in from the edge of the screen, and the rubber
/// and the seal after them. The one in use is drawn further out.
struct BrushDock: View {
    @Environment(\.trayLettering) private var lettering
    @CurrentDesk private var desk
    @ObservedObject var session: DeskSession
    let meter: LoadMeter
    var scale: CGFloat = 1.4
    /// How many of the brushes lie on the rest, where there is not the room for them all: the one
    /// in use is always among them, and the others are a touch away, in its panel.
    var count = BrushKind.presets.count
    /// The dock's left edge, in the window: the brush in use comes out no further than leaves
    /// its name on the dock, where the dock is narrower than the brush is long.
    var leading: CGFloat?
    /// 印章: the seal is in the hand, and everything else back on the rest.
    var sealing = false
    /// Whether there is the room to write each tool's name beside it.
    var named = true
    /// How far the rest runs on past the tray's rim, out of sight: the brushes lose that much
    /// handle, the stone, short as it is, is not pushed out with them.
    var tucked: CGFloat = 0
    let onPick: (BrushKind) -> Void
    let onRubber: () -> Void
    let onSeal: () -> Void
    /// The settings of the brush in use and of the rubber, each shown level with its own row.
    var brushPanel: Binding<Bool> = .constant(false)
    var brushChoices: AnyView?
    var rubberPanel: Binding<Bool> = .constant(false)
    var rubberChoices: AnyView?
    /// The seals to choose from, shown from the seal itself.
    var sealPanel: Binding<Bool> = .constant(false)
    /// The side of these panels their arrow is on.
    var arrowEdge: Edge = .trailing
    /// Where the dock ends, in the window, for a panel that opens past it: see `restPopover`.
    var panelEnd: CGFloat?
    var sealChoices: (() -> AnyView)?

    private var slide: CGFloat { 46 * scale }

    /// The first of the brushes shown, of those there are: it moves only when the brush in use
    /// would otherwise be left out.
    @State private var first: Int?
    /// Where each brush's row starts, in the window, drawn out as far as it goes.
    @State private var rowStart: [String: CGFloat] = [:]
    /// How far down the window each brush's row lies, and the rubber's.
    @State private var rowSpan: [String: ClosedRange<CGFloat>] = [:]
    private static let rubberRow = "rubber"
    /// The brush its panel was opened from: another picked there does not move the panel.
    @State private var panelBrush: String?

    private static func span(_ geo: GeometryProxy) -> ClosedRange<CGFloat> {
        let frame = geo.frame(in: .global)
        return frame.minY.rounded()...max(frame.minY, frame.maxY).rounded()
    }

    /// How far back the brush in use stays, for its name to keep clear of the dock's edge.
    private func held(_ id: String) -> CGFloat {
        guard let leading, let start = rowStart[id] else { return 0 }
        // Its name is set bolder, and so wider, than on the rest: on the narrowest dock it lies
        // a little further back than the others for that.
        return min(slide + 14, max(0, leading + 6 - start))
    }

    /// How tall the rest stands with `count` brushes on it, the rubber and the seal after them:
    /// with its thickest brushes, so that it is no taller whichever are shown.
    static func height(scale: CGFloat, count: Int) -> CGFloat {
        let brushes = BrushKind.presets.suffix(max(1, count)).map { max(30, BrushHead.metrics($0, scale: scale).diameter + 10) }
        let rows = brushes + [max(30, RubberBlock.metrics(scale: scale).thickness + 10), max(30, SealStone.metrics(scale: scale).thickness + 10)]
        return rows.reduce(0, +) + CGFloat(rows.count - 1) * 6 * scale
    }

    /// How many brushes a rest no taller than `room` holds: all of them where they fit, and one
    /// at the least.
    static func count(fitting room: CGFloat, scale: CGFloat) -> Int {
        (1...BrushKind.presets.count).last { height(scale: scale, count: $0) <= room } ?? 1
    }

    /// Where the brushes shown start, for the one in use to be among them.
    private var start: Int {
        let all = BrushKind.presets
        let shown = min(max(1, count), all.count)
        let current = all.firstIndex { $0.id == session.brush.id } ?? 0
        // Until one is picked: the brush in use and those around it.
        let from = min(max(0, first ?? current - shown / 2), all.count - shown)
        return min(max(from, current - shown + 1), current)
    }

    private var shown: ArraySlice<BrushKind> {
        let all = BrushKind.presets
        return all[start..<start + min(max(1, count), all.count)]
    }

    var body: some View {
        offEdgeRest
        // Each on a view of its own: two popovers on one view do not both present.
        .restPopover(isPresented: brushPanel, arrowEdge: arrowEdge, end: panelEnd,
                     beside: rowSpan[panelBrush ?? session.brush.id]) { brushChoices }
        .restPopover(isPresented: rubberPanel, arrowEdge: arrowEdge, end: panelEnd,
                     beside: rowSpan[Self.rubberRow]) { rubberChoices }
        .onChanged(of: brushPanel.wrappedValue) { panelBrush = $0 ? session.brush.id : nil }
    }

    private var offEdgeRest: some View {
        ZStack(alignment: .trailing) {
            // As wide as with every brush on it, so that the ones shown lie where they would
            // among the rest, whichever they are.
            ForEach(BrushKind.presets) { kind in
                let m = BrushHead.metrics(kind, scale: scale)
                HStack(spacing: 9) {
                    if named {
                        Text(kind.localizedName)
                            .font(.system(size: 11, weight: .bold, design: .serif))
                            .tracking(1)
                            .fixedSize()
                    }
                    Color.clear.frame(width: m.length + m.ferrule + 26 * scale + slide)
                }
                .padding(.leading, named ? 10 : 0)
                .frame(height: 0)
                .hidden()
                .accessibilityHidden(true)
            }
            rest
        }
    }

    private var rest: some View {
        VStack(alignment: .trailing, spacing: 6 * scale) {
            ForEach(shown) { kind in
                // With the rubber in the hand, every brush is back on the rest.
                let selected = kind.id == session.brush.id && !session.erasing && !sealing
                let m = BrushHead.metrics(kind, scale: scale)
                Button {
                    onPick(kind)
                } label: {
                    HStack(spacing: 9) {
                        if named {
                            Text(kind.localizedName)
                                .font(.system(size: 11, weight: selected ? .bold : .regular, design: .serif))
                                .tracking(1)
                                .foregroundStyle(selected ? lettering.bright : lettering.color.opacity(0.8))
                                .shadow(color: lettering.cut, radius: 0, y: 1)
                                .fixedSize()
                                // The brush in use stands for the ones put away: a touch brings them up.
                                .overlay(alignment: .leading) {
                                    if selected, count < BrushKind.presets.count {
                                        IconView(.chevronUpDown, size: 10)
                                            .foregroundStyle(lettering.color.opacity(0.8))
                                            .offset(x: -13)
                                            .transition(.opacity)
                                    }
                                }
                        }
                        LiveBrushHead(kind: kind, inUse: selected, meter: meter, scale: scale)
                            .frame(width: m.length + m.ferrule + 26 * scale + slide, height: m.diameter + 8)
                            .shadow(color: .black.opacity(selected ? 0.5 : 0.6), radius: selected ? 7 : 2.5, x: selected ? 5 : 2, y: selected ? 10 : 3)
                    }
                    .frame(height: max(30, m.diameter + 10))
                    .padding(.leading, named ? 10 : 0)
                    .fixedSize()
                    .contentShape(Rectangle())
                    // The ink fading off a brush put back goes along with it, not left hanging where it was.
                    .geometryGroup()
                    .offset(x: selected ? held(kind.id) : slide)
                }
                .buttonStyle(.plain)
                // The button's own frame: where the row lies before it is slid either way.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX.rounded() } action: { rowStart[kind.id] = $0 }
                .onGeometryChange(for: ClosedRange<CGFloat>.self) { Self.span($0) } action: { rowSpan[kind.id] = $0 }
                .accessibilityLabel("毛笔 \(kind.localizedName)")
                .transition(.opacity)
            }
            rubber
            seal
        }
        .onAppear { first = start }
        .onChanged(of: session.brush.id) { _ in first = start }
        .onChanged(of: count) { _ in first = start }
        .animation(.spring(duration: 0.35, bounce: 0.25), value: count)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: session.brush.id)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: session.erasing)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: sealing)
    }
}

extension View {
    /// A popover for something on the brush rest, hung on a view behind it. What lies on the rest
    /// runs on past the dock's edge, unseen: `end` is where that edge is, in the window, so a
    /// panel opening that way stands against the dock and not off the end of a hidden handle.
    /// `beside`: how far down the window the row lies that the arrow points at; nil for all of it.
    func restPopover<Content: View>(isPresented: Binding<Bool>, arrowEdge: Edge, end: CGFloat?,
                                    beside: ClosedRange<CGFloat>? = nil,
                                    @ViewBuilder content: @escaping () -> Content) -> some View {
        background {
            GeometryReader { geo in
                let frame = geo.frame(in: .global)
                Color.clear
                    .frame(width: end.map { min(frame.width, max(1, $0 - frame.minX)) } ?? frame.width,
                           height: beside.map { max(1, $0.upperBound - $0.lowerBound) } ?? frame.height)
                    .popover(isPresented: isPresented, arrowEdge: arrowEdge, content: content)
                    .padding(.top, beside.map { $0.lowerBound - frame.minY } ?? 0)
            }
        }
    }
}

private extension BrushDock {
    var seal: some View {
        let selected = sealing
        let m = SealStone.metrics(scale: scale)
        // Where the tray's rim cuts the tools off, the stone at rest lies against it as they
        // do, its knob past the rim: drawn whole and short of the edge it looks taken up.
        let drawn = m.thickness * 1.24 * (SealArt.side.map { $0.size.width / max($0.size.height, 1) } ?? 2.27)
        let back = named ? slide * 0.55 : (m.bare + 43 * scale + slide) - drawn * 0.8 + 12 - tucked
        return Button(action: onSeal) {
            HStack(spacing: 9) {
                if named {
                    Text("印章")
                        .font(.system(size: 11, weight: selected ? .bold : .regular, design: .serif))
                        .tracking(1)
                        .foregroundStyle(selected ? lettering.bright : lettering.color.opacity(0.8))
                        .shadow(color: lettering.cut, radius: 0, y: 1)
                        .fixedSize()
                }
                SealStone(scale: scale)
                    // Its head runs off the end of the rest, as the brushes' handles do.
                    .frame(width: m.bare + 43 * scale + slide, height: m.thickness + 8)
                    .shadow(color: .black.opacity(selected ? 0.5 : 0.6), radius: selected ? 7 : 2.5, x: selected ? 5 : 2, y: selected ? 10 : 3)
            }
            .frame(height: max(30, m.thickness + 10))
            .padding(.leading, named ? 10 : 0)
            .fixedSize()
            .contentShape(Rectangle())
            // Shorter than a brush, it has less far to go back to leave as much of itself showing.
            .offset(x: selected ? 0 : back)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("印章")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .restPopover(isPresented: sealPanel, arrowEdge: arrowEdge, end: panelEnd) { sealChoices?() }
    }

    var rubber: some View {
        let selected = session.erasing && !sealing
        let m = RubberBlock.metrics(scale: scale)
        return Button(action: onRubber) {
            HStack(spacing: 9) {
                if named {
                    Text("橡皮")
                        .font(.system(size: 11, weight: selected ? .bold : .regular, design: .serif))
                        .tracking(1)
                        .foregroundStyle(selected ? lettering.bright : lettering.color.opacity(0.8))
                        .shadow(color: lettering.cut, radius: 0, y: 1)
                        .fixedSize()
                }
                RubberBlock()
                    .frame(width: m.bare + 66 * scale + slide, height: m.thickness + 8)
                    .shadow(color: .black.opacity(selected ? 0.5 : 0.6), radius: selected ? 7 : 2.5, x: selected ? 5 : 2, y: selected ? 10 : 3)
            }
            .frame(height: max(30, m.thickness + 10))
            .padding(.leading, named ? 10 : 0)
            .fixedSize()
            .contentShape(Rectangle())
            .offset(x: selected ? 0 : slide)
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: ClosedRange<CGFloat>.self) { Self.span($0) } action: { rowSpan[Self.rubberRow] = $0 }
        .accessibilityLabel(selected ? "橡皮：擦除方式、大小" : "橡皮")
    }
}

// MARK: - Paper

/// 含墨: how much ink the brush is carrying, as a line round the rim of the ink dish, from the
/// bottom round by the left to the right. It is fed straight from the meter.
struct LoadRing: View {
    @Environment(\.trayLettering) private var lettering
    @ObservedObject var meter: LoadMeter
    let color: Color
    private static let sweep = 0.75

    var body: some View {
        ZStack {
            // A groove in the tray, for the line to lie in.
            Circle().trim(from: 0, to: Self.sweep)
                .stroke(Color.black.opacity(0.14), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            Circle().trim(from: 0, to: Self.sweep)
                .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 0.5, lineCap: .round))
                .padding(-2.2)
            Circle().trim(from: 0, to: Self.sweep * min(1, max(0, meter.value)))
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .opacity(meter.value > 0.01 ? 1 : 0)
            // Past this mark the brush is over-full and will blot.
            Circle().trim(from: Self.sweep * 0.8 - 0.002, to: Self.sweep * 0.8 + 0.002)
                .stroke(Color(red: 0.72, green: 0.15, blue: 0.11), lineWidth: 5.5)
        }
        .rotationEffect(.degrees(90))
        .animation(.easeOut(duration: 0.2), value: meter.value)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("含墨")
        .accessibilityValue(Text(verbatim: "\(Int((meter.value * 100).rounded()))%"))
    }
}

// MARK: - Paper stack

/// 纸: the papers there are, laid one on another, each its own colour and tooth, the one in use
/// on top. The pile takes whatever room it is given, wide or tall: its sheets are that shape.
struct PaperStack: View {
    let paper: PaperKind
    /// Written on the top sheet under the paper's name: its size.
    var caption: String?
    /// Where on the top sheet that is written: at its top where the rest of it is out of sight.
    var lettered: Alignment = .center
    /// Whether anything is written on it at all.
    var lettering = true

    /// How each sheet under the top one lies askew: its turn in degrees, and how far it is
    /// pushed off, as a share of the room left round the pile.
    private static let askew: [(turn: Double, x: CGFloat, y: CGFloat)] = [(-6.5, -0.7, 0.55), (5, 0.75, -0.5), (-3.2, -0.45, -0.6), (2.4, 0.5, 0.45)]

    var body: some View {
        GeometryReader { geo in
            // Room round the pile for the sheets that lie askew, and for their shadows.
            let room = min(16, min(geo.size.width, geo.size.height) * 0.16)
            let under = PaperKind.presets.filter { $0.id != paper.id }.suffix(Self.askew.count)
            ZStack {
                ForEach(Array(under.enumerated()), id: \.element.id) { i, kind in
                    let lie = Self.askew[i % Self.askew.count]
                    PaperSheet(paper: kind, variant: i + 1)
                        .rotationEffect(.degrees(lie.turn))
                        .offset(x: lie.x * room * 0.6, y: lie.y * room * 0.6)
                }
                PaperSheet(paper: paper, top: true)
                    .overlay(alignment: lettered) {
                        if lettering { VStack(spacing: 3) {
                            Text(paper.localizedName)
                                .font(.system(size: 13, weight: .medium, design: .serif))
                            if let caption {
                                Text(verbatim: caption)
                                    .font(.system(size: 10, weight: .regular, design: .serif))
                                    .tracking(1)
                                    .opacity(0.8)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 10)
                        .foregroundStyle(paper.lettering) }
                    }
            }
            .padding(room)
            .animation(.spring(duration: 0.35, bounce: 0.2), value: paper.id)
        }
    }
}

/// One sheet of a paper: its colour, the tooth of its surface and the gold on it where it is
/// flecked. Its creases, its buckling, its lifted corners and the shadow under them are a render
/// of a sheet (design/desk-tools/paper.py), stretched to the sheet's shape and laid over.
private struct PaperSheet: View {
    let paper: PaperKind
    var top = false
    /// Which of the rendered sheets it is: no two in a pile lie creased alike.
    var variant = 0

    /// How much larger the render is than the sheet in it, for the shadow round it.
    private static let room: CGFloat = 124.0 / 100
    private static let renders = 3

    var body: some View {
        let name = "Sheet-\(variant % Self.renders)"
        // Every other one the other way up, so that more than three lie differently.
        let turned = (variant / Self.renders) % 2 == 1
        ZStack {
            Rectangle().fill(paper.tint.color)
            // The tooth: a photographed rough surface, stronger on the coarser papers.
            if let tooth = UIImage(named: "Desk-matte"), let picture = tooth.cgImage {
                SurfaceTile.tiled(picture, width: tooth.size.width * 0.22)
                    .blendMode(.multiply)
                    .opacity(0.35 + 0.6 * paper.grain)
            }
            if paper.flecks > 0 {
                Canvas { context, size in
                    var seed: UInt64 = 0x9E3779B97F4A7C15
                    func next() -> CGFloat {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        return CGFloat(seed >> 40) / CGFloat(1 << 24)
                    }
                    let count = Int(size.width * size.height / 90)
                    for _ in 0..<count {
                        let r = 0.4 + 1.1 * next() * next()
                        let dot = CGRect(x: next() * size.width, y: next() * size.height, width: r * 2, height: r * 1.6)
                        context.fill(Path(ellipseIn: dot), with: .color(Color(red: 0.96, green: 0.8, blue: 0.42).opacity(0.5 + 0.5 * next())))
                    }
                }
            }
        }
        .compositingGroup()
        .mask { Image(decorative: name + "-mask").resizable().scaleEffect(Self.room) }
        .overlay {
            Image(decorative: name + "-shade").resizable().scaleEffect(Self.room)
                // The sheets under the top one lie in its shade a little.
                .opacity(top ? 1 : 0.85)
        }
        .scaleEffect(x: turned ? -1 : 1, y: turned ? -1 : 1)
    }
}

// MARK: - Ink stick, water bowl

/// 墨锭
struct InkStick: View {
    let color: Color

    /// Lying on its side: the maker's name along it, a seal of the ink's colour at the end.
    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.05), Color(white: 0.11)], startPoint: .top, endPoint: .bottom))
            .overlay(
                HStack(spacing: 4) {
                    Text(verbatim: "翰").font(.system(size: 13, weight: .bold, design: .serif))
                    Text(verbatim: "墨").font(.system(size: 13, weight: .bold, design: .serif))
                    Spacer(minLength: 2)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color(red: 0.85, green: 0.7, blue: 0.35).opacity(0.8), lineWidth: 1))
                        .frame(width: 16, height: 16)
                }
                .foregroundStyle(Color(red: 0.86, green: 0.71, blue: 0.36))
                .padding(.horizontal, 10)
            )
            .shadow(color: .black.opacity(0.45), radius: 3, x: 2, y: 3)
    }
}

/// How much ink the brush is carrying.
/// The gauge fed straight from the meter, so only it follows the brush emptying.
struct LiveLoadGauge: View {
    @ObservedObject var meter: LoadMeter
    let color: Color
    var vertical = false

    var body: some View { LoadGauge(load: meter.value, color: color, vertical: vertical) }
}

struct LoadGauge: View {
    @CurrentDesk private var desk
    let load: Double
    let color: Color
    /// Standing up, filling from the bottom, with the label written down above it.
    var vertical = false

    var body: some View {
        if vertical { column } else { row }
    }

    private var column: some View {
        VStack(spacing: 6) {
            // Two characters stand one over the other; a word in another script lies across.
            VStack(spacing: 2) {
                let label = String(localized: "含墨")
                if label.count <= 2, label.unicodeScalars.allSatisfy({ $0.value >= 0x2E80 }) {
                    ForEach(Array(label.enumerated()), id: \.offset) { DeskLabel(text: LocalizedStringKey(String($0.element))) }
                } else {
                    DeskLabel(text: "含墨")
                }
            }
            .fixedSize()
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    GaugeSlot()
                    Capsule()
                        .fill(color)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                        .frame(height: max(0, geo.size.height * load))
                    // Above this mark the brush is over-full and will blot.
                    Rectangle()
                        .fill(Color(red: 0.62, green: 0.13, blue: 0.1).opacity(0.9))
                        .frame(height: 1)
                        .offset(y: -geo.size.height * 0.8)
                }
            }
            .frame(width: 12)
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            // On one line however narrow the dock: the bar gives way instead.
            DeskLabel(text: "含墨").fixedSize()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    GaugeSlot()
                    Capsule()
                        .fill(color)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                        .frame(width: max(0, geo.size.width * load))
                    // Above this mark the brush is over-full and will blot.
                    Rectangle()
                        .fill(Color(red: 0.62, green: 0.13, blue: 0.1).opacity(0.9))
                        .frame(width: 1)
                        .offset(x: geo.size.width * 0.8)
                }
            }
            .frame(height: 12)
        }
    }
}

/// The slot the gauge's ink stands in: bone, rimmed in brass, let into the tray.
struct GaugeSlot: View {
    @Environment(\.trayLettering) private var lettering

    var body: some View {
        Capsule()
            .fill(lettering.slot.shadow(.inner(color: .black.opacity(lettering.plain ? 0.3 : 0.55), radius: 2, x: 1, y: 2)))
            // In wood the slot is lined with brass; in metal it is only milled.
            .overlay(Capsule().strokeBorder(Color(red: 0.69, green: 0.54, blue: 0.24).opacity(lettering.plain ? 0 : 1), lineWidth: 1.5).padding(-1.5))
            .shadow(color: lettering.plain ? .white.opacity(0.25) : .black.opacity(0.6), radius: 0.5, y: 1)
    }
}

struct DeskButton: View {
    @CurrentDesk private var desk
    let symbol: Icon
    let label: LocalizedStringKey
    var enabled = true
    /// Shown filled in: the tool this button stands for is the one in use.
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            IconView(symbol, size: 21, inverted: active)
                .frame(width: 44, height: 44)
                .background { if active { Circle().fill(Color.primary.opacity(0.86)) } }
                .contentShape(Circle())
                .deskGlass(in: Circle(), interactive: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        // Glass picks its tone from the colour scheme: dark glass on a dark desk.
        .environment(\.colorScheme, desk.isLight ? .light : .dark)
        .accessibilityLabel(label)
    }
}

/// The look of a `DeskButton`, for controls that are not plain buttons (a share link, a menu).
struct DeskGlyph: View {
    @CurrentDesk private var desk
    let symbol: Icon

    var body: some View {
        IconView(symbol, size: 21)
            .foregroundStyle(.primary.opacity(0.9))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .deskGlass(in: Circle())
            .environment(\.colorScheme, desk.isLight ? .light : .dark)
    }
}
