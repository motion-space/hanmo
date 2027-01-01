import SwiftUI
import UIKit

/// 水印: the app's name in what is shared. It is no label laid over the picture but part of what
/// is in it: pressed into the corner of the felt, as a maker signs a mat; cut into the desk where
/// there is no felt; and where there is only the sheet, pressed into the foot of its paper, which
/// stays as large as it is. What light goes over the picture goes over it too.
enum ExportMark {
    /// How tall the lettering is in the scene's points, where there is the width for it.
    private static let tall: CGFloat = 28
    /// How far in from the sheet's side it is pressed.
    private static let inset: CGFloat = 26.0 / 900

    /// What the mark on a sheet is measured by: its longer side, but on a long, narrow one (a
    /// line of a couplet) no more than its width can carry, or the mark would fill it.
    private static func measure(_ size: CGSize) -> CGFloat { min(max(size.width, size.height), min(size.width, size.height) * 2.6) }

    /// 翰墨 in 思源宋体 (Source Han Serif SC SemiBold, SIL OFL 1.1), to be read at a glance however
    /// small it is: in the brush's hand the first of them is easily taken for another character.
    private static let han: [String] = [
        "M467 -420 L457 -411 C490 -377 504 -325 511 -293 C564 -230 656 -365 467 -420 Z M699 -421 L690 -412 C724 -378 739 -325 746 -293 C801 -232 888 -369 699 -421 Z M73 -570 L73 -239 L85 -239 C118 -239 153 -258 153 -266 L153 -276 L196 -276 L196 -157 L33 -157 L41 -128 L196 -128 L196 85 L212 85 C258 85 286 68 287 63 L287 -128 L410 -128 L457 -52 C467 -57 473 -67 475 -80 C523 -121 564 -157 595 -186 L595 -32 C595 -20 591 -14 578 -14 C562 -14 499 -19 499 -19 L499 -4 C532 2 548 11 558 24 C568 36 572 58 573 84 C666 75 677 39 677 -22 L677 -144 L724 -74 C734 -79 739 -89 741 -102 L829 -191 L829 -33 C829 -21 826 -15 811 -15 C795 -15 725 -20 725 -20 L725 -5 C760 1 778 10 789 23 C799 36 803 58 805 84 C902 75 914 39 914 -24 L914 -470 C931 -473 944 -481 950 -488 L859 -556 L820 -510 L687 -510 L624 -557 L586 -512 L451 -512 L460 -483 L595 -483 L595 -219 C541 -195 488 -173 449 -157 C417 -188 373 -225 373 -225 L323 -157 L287 -157 L287 -276 L330 -276 L330 -257 L343 -257 C370 -257 413 -274 414 -281 L414 -526 L432 -531 L434 -527 C551 -587 652 -686 706 -790 C753 -685 836 -593 931 -534 C936 -569 950 -602 981 -614 L982 -626 C878 -659 778 -724 718 -800 C744 -803 752 -808 755 -819 L631 -848 C604 -753 529 -630 444 -556 L362 -617 L320 -570 L287 -570 L287 -674 L443 -674 C456 -674 466 -679 469 -690 C434 -724 374 -772 374 -772 L322 -703 L287 -703 L287 -807 C312 -811 320 -820 322 -834 L196 -845 L196 -703 L37 -703 L45 -674 L196 -674 L196 -570 L158 -570 L73 -607 Z M704 -482 L829 -482 L829 -229 C767 -197 708 -169 677 -156 L677 -471 C688 -473 698 -478 704 -482 Z M330 -304 L153 -304 L153 -408 L330 -408 Z M330 -436 L153 -436 L153 -542 L330 -542 Z",
        "M1797 -316 L1788 -308 C1832 -274 1887 -214 1906 -165 C1991 -120 2039 -287 1797 -316 Z M1327 -737 L1316 -730 C1346 -695 1383 -639 1392 -594 C1458 -542 1526 -668 1327 -737 Z M1600 -314 L1590 -308 C1615 -277 1646 -225 1652 -182 C1725 -128 1799 -267 1600 -314 Z M1351 -313 L1339 -308 C1357 -274 1375 -223 1376 -181 C1438 -121 1524 -239 1351 -313 Z M1238 -314 L1222 -315 C1213 -279 1168 -243 1136 -229 C1110 -217 1093 -193 1102 -166 C1113 -137 1155 -133 1180 -147 C1218 -169 1253 -229 1238 -314 Z M1301 -517 L1301 -541 L1495 -541 L1495 -459 L1175 -459 L1183 -430 L1495 -430 L1495 -355 L1091 -355 L1100 -326 L1963 -326 C1977 -326 1987 -331 1990 -342 C1955 -374 1898 -418 1898 -418 L1848 -355 L1580 -355 L1580 -430 L1888 -430 C1902 -430 1912 -435 1914 -446 C1888 -470 1850 -501 1834 -514 C1851 -520 1864 -528 1865 -532 L1865 -755 C1878 -758 1888 -764 1892 -770 L1809 -834 L1768 -791 L1308 -791 L1214 -831 L1214 -489 L1226 -489 C1263 -489 1301 -508 1301 -517 Z M1580 -459 L1580 -541 L1775 -541 L1775 -505 L1790 -505 C1798 -505 1806 -506 1815 -508 L1776 -459 Z M1500 -763 L1500 -570 L1301 -570 L1301 -763 Z M1575 -763 L1775 -763 L1775 -699 L1680 -747 C1662 -707 1631 -632 1607 -586 L1617 -577 C1657 -608 1719 -654 1750 -682 C1761 -681 1769 -681 1775 -683 L1775 -570 L1575 -570 Z M1621 -224 L1491 -236 L1491 -132 L1173 -132 L1181 -103 L1491 -103 L1491 12 L1072 12 L1080 41 L1981 41 C1995 41 2004 36 2007 25 C1968 -11 1904 -60 1904 -60 L1847 12 L1586 12 L1586 -103 L1887 -103 C1900 -103 1911 -108 1914 -119 C1876 -154 1812 -202 1812 -202 L1758 -132 L1586 -132 L1586 -198 C1610 -202 1619 -211 1621 -224 Z",
    ]

    /// 翰墨, and Hanmo after it in the brush's hand, in a measure of their own.
    private static let lettering: (paths: [CGPath], box: CGRect) = {
        func bounds(_ paths: [CGPath]) -> CGRect { paths.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) } }
        let han = HeroGlyphs.paths(Self.han), latin = HeroGlyphs.paths(HeroGlyphs.latin.outlines)
        let a = bounds(han), b = bounds(latin)
        // The one as large as the other, on the same foot.
        let k = a.height / b.height
        var move = CGAffineTransform(translationX: a.maxX + a.height * 0.3 - b.minX * k, y: a.maxY - b.maxY * k).scaledBy(x: k, y: k)
        let all = han + latin.compactMap { $0.copy(using: &move) }
        // A little round them, for the lit lip.
        return (all, bounds(all).insetBy(dx: -a.height * 0.06, dy: -a.height * 0.06))
    }()
    private static var aspect: CGFloat { lettering.box.width / lettering.box.height }

    /// How large it is where there is so much width for it.
    static func size(within width: CGFloat, tall: CGFloat = tall) -> CGSize {
        let w = min(tall * aspect, max(1, width))
        return CGSize(width: w, height: w / aspect)
    }

    /// What it is pressed into, as far as the light and shade of it go. The lettering is wide and
    /// low, and what it is cut by is measured by its width: so half as deep as an icon's.
    enum Ground {
        case felt(light: Bool), desk(light: Bool), paper(lightness: CGFloat)

        fileprivate var carving: IconGround {
            var ground: IconGround
            switch self {
            case .felt(let light): ground = light ? .feltLight : .feltDark
            case .desk(let light): ground = light ? .light : .dark
            // A deep colour has less light to give back at the lip than a pale one, and is to be
            // pressed the darker for it.
            case .paper(let lightness): ground = lightness > 0.2 ? IconGround(hollow: 0.45 + 0.25 * (1 - lightness), shade: 0.45, lip: 0.25 + 0.65 * lightness) : .dark
            }
            // Small as it is, it is to be read in a dark ground too.
            if ground.pale > 0 { ground.pale = max(ground.pale, 0.52) }
            ground.depth *= 0.5
            // Characters of many strokes: a wide lip would fill what is between them.
            ground.lipDepth *= 0.35
            return ground
        }
    }

    /// The lettering pressed into `ground`, `width` pixels across.
    static func pressed(_ ground: Ground, width: Int) -> CGImage? {
        guard width > 0, let square = IconArt.engraved(lettering.paths, box: lettering.box, pixels: width, on: ground.carving) else { return nil }
        // It comes in the middle of a square.
        let h = CGFloat(width) / aspect
        return square.cropping(to: CGRect(x: 0, y: ((CGFloat(width) - h) / 2).rounded(.down), width: CGFloat(width), height: h.rounded(.up)))
    }

    /// The lettering in one grey, to be read on anything: for a picture that is see-through, and
    /// lies on nothing it could be pressed into.
    private static func plain(in rect: CGRect, _ context: CGContext) {
        let box = lettering.box, k = rect.width / box.width
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: k, y: k)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.setFillColor(UIColor(white: 0.5, alpha: 1).cgColor)
        for path in lettering.paths {
            context.addPath(path)
            context.fillPath()
        }
        context.restoreGState()
    }

    // MARK: A sheet by itself

    /// What there is to know of a sheet by itself, for the mark to be pressed into it.
    struct Sheet {
        let paper: PaperKind
        let decor: Decor?
        /// It stands on its corner, a 斗方: beside it the picture is empty, and the mark goes there.
        let diamond: Bool

        init(_ work: Artwork) {
            paper = work.paper
            decor = work.printedDecor
            diamond = work.couplet?.spec.single == true
        }

        fileprivate var ground: Ground {
            let tint = paper.tint.vec
            return .paper(lightness: CGFloat(tint.x * 0.3 + tint.y * 0.59 + tint.z * 0.11))
        }
    }

    /// Where the mark goes on a sheet so large: in the lower right corner, or in the middle of the
    /// foot where there are pieces printed in the corners; inside the border, if there is one.
    static func place(on sheet: Sheet, _ size: CGSize) -> CGRect {
        let long = measure(size), short = min(size.width, size.height)
        let decor = sheet.diamond ? nil : sheet.decor
        let clear = decor?.edge == nil ? 0 : short * DecorPainter.edgeReach
        let inset = clear + long * inset
        let mark = Self.size(within: (size.width - 2 * inset) * (sheet.diamond ? 0.4 : 1), tall: long * tall / 900)
        // Close over a border: there is little room between that and the writing.
        let lift = decor?.edge == nil ? inset : clear + long * Self.inset * 0.3
        var at = CGPoint(x: size.width - inset - mark.width, y: size.height - lift - mark.height)
        if decor?.corner != nil {
            if decor?.ends == nil {
                at.x = (size.width - mark.width) / 2
            } else {
                // The middle is taken too: over the piece in the corner.
                at.y -= short * DecorPainter.cornerReach(edge: decor?.edge != nil) - clear
            }
        }
        return CGRect(origin: at, size: mark)
    }

    /// The mark by itself, for a sheet that is `size` pixels large, and where it goes on it.
    static func overlay(on sheet: Sheet, _ size: CGSize) -> (picture: UIImage, place: CGRect) {
        let place = place(on: sheet, size), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let own = CGRect(x: 0, y: 0, width: max(1, place.width.rounded()), height: max(1, place.height.rounded()))
        let picture = UIGraphicsImageRenderer(size: own.size, format: format).image { context in
            if sheet.diamond { plain(in: own, context.cgContext) } else { draw(sheet.ground, in: own) }
        }
        return (picture, place)
    }

    /// `picture`, which is of `sheet` alone, with the mark on it. `clear` where it is of the ink
    /// without the paper.
    static func signed(_ picture: UIImage, _ sheet: Sheet, clear: Bool = false) -> UIImage {
        let size = CGSize(width: picture.size.width * picture.scale, height: picture.size.height * picture.scale)
        guard size.width > 0, size.height > 0 else { return picture }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !clear && !sheet.diamond
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            picture.draw(in: CGRect(origin: .zero, size: size))
            let place = place(on: sheet, size)
            if clear || sheet.diamond { plain(in: place, context.cgContext) } else { draw(sheet.ground, in: place) }
        }
    }

    /// The lettering pressed into what is drawn already, in the current context of UIKit's.
    static func draw(_ ground: Ground, in rect: CGRect) {
        pressed(ground, width: Int(rect.width.rounded())).map { UIImage(cgImage: $0).draw(in: rect) }
    }

    /// The same for a picture that is see-through.
    static func drawPlain(in rect: CGRect, _ context: CGContext) { plain(in: rect, context) }
}

/// The mark in the felt or the desk that lies round a sheet.
struct PressedMark: View {
    let ground: ExportMark.Ground
    let size: CGSize
    @Environment(\.displayScale) private var scale

    var body: some View {
        if let picture = ExportMark.pressed(ground, width: Int((size.width * scale).rounded())) {
            Image(decorative: picture, scale: scale).resizable().frame(width: size.width, height: size.height)
        }
    }
}

/// Whether what is shared bears the mark: always, but with Pro, where it can be left off.
@propertyWrapper
struct ExportMarked: DynamicProperty {
    @AppStorage("shareMark") private var wanted = true
    @EnvironmentObject private var pro: ProStore

    var wrappedValue: Bool {
        get { !pro.isPro || wanted }
        nonmutating set { wanted = newValue }
    }
}

/// 水印 as a row of the page's settings. Without Pro it stays on, and turning it off leads to Pro:
/// once that is bought, the mark is off as was asked.
struct ExportMarkRow: View {
    @ExportMarked private var marked
    @EnvironmentObject private var pro: ProStore
    @State private var paywall = false

    var body: some View {
        Toggle(isOn: Binding(get: { marked }, set: { if pro.isPro { marked = $0 } else { paywall = true } })) {
            HStack(spacing: 6) {
                Text("水印").font(.system(size: 13))
                if !pro.isPro {
                    Text(verbatim: "Pro")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.1)))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.ink)
        // The switch stands a little out past its own bounds.
        .padding(.trailing, 3)
        .onChanged(of: pro.isPro) { if $0, paywall { marked = false } }
        .sheet(isPresented: $paywall) { PaywallView(reason: .mark) }
    }
}
