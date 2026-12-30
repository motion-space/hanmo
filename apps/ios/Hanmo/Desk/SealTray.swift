import SwiftUI
import UIKit
import simd

/// 印章: what the desk shows in place of the brush's things while a seal is in the hand. The
/// paste box stands where the inkstone was, the seal's face (to see how the paste has taken)
/// where the water bowl was, how large it prints where the gauge was; which seal it is, is
/// chosen from the panel a second touch on the seal in the rack brings up.

/// What to do next, said over the foot of the sheet.
struct SealTipView: View {
    @ObservedObject var hand: SealHand

    var body: some View {
        ZStack {
            if let tip = hand.tip {
                Text(tip.text)
                    .font(.system(size: 13, weight: .medium))
                    // What to do on the sheet takes two lines in most languages, on a phone.
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(minHeight: 30)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .transition(.opacity)
                    .id(tip)
            }
        }
        .animation(.easeOut(duration: 0.2), value: hand.tip)
        .padding(.horizontal, 12)
        .allowsHitTesting(false)
    }
}

/// 印面: the seal held to show its face, the whole stone lying away behind it. Two pictures
/// of it, bare and with paste on, the second showing through the first where the paste has
/// taken, so a side the paste missed stays stone.
struct SealFaceView: View {
    @ObservedObject var hand: SealHand

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            if SealArt.solid, let art = SealArt.face(of: hand.seal), let face = hand.faceImage {
                // The stone itself, as it is when it leaves for the sheet.
                SealStoneFace(face: face, skin: hand.skin, gold: hand.paste.isGold, corners: art.corners)
                    .frame(width: side / SealStoneView.room, height: side / SealStoneView.room)
                    .shadow(color: .black.opacity(0.2), radius: side * 0.1, x: side * 0.015, y: side * 0.06)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .allowsHitTesting(false)
            } else {
            ZStack(alignment: .topLeading) {
                if let art = SealArt.face(of: hand.seal) {
                    Image(uiImage: art.bare).resizable().interpolation(.high)
                        .frame(width: side, height: side)
                    let letters = art.plain ? SealFaces.picture(hand.seal) : nil
                    if let letters {
                        // What is cut away lies in shadow.
                        Color(red: 0.2, green: 0.23, blue: 0.2).opacity(0.62)
                            .frame(width: side, height: side)
                            .mask(alignment: .topLeading) {
                                Image(uiImage: letters).resizable().interpolation(.high)
                                    .colorInvert().luminanceToAlpha()
                                    .frame(width: letters.size.width, height: letters.size.height)
                                    .projectionEffect(Self.lay(width: letters.size.width, height: letters.size.height,
                                                               on: art.corners.map { CGPoint(x: $0.x * side, y: $0.y * side) }))
                                    .frame(width: side, height: side, alignment: .topLeading)
                            }
                    }
                    if let cover = hand.pasteMap {
                        let frame = CGRect(x: art.pastedFrame.minX * side, y: art.pastedFrame.minY * side,
                                           width: art.pastedFrame.width * side, height: art.pastedFrame.height * side)
                        let n = cover.size.width
                        Image(uiImage: art.pasted).resizable().interpolation(.high)
                            .frame(width: frame.width, height: frame.height)
                            .mask(alignment: .topLeading) {
                                Image(uiImage: cover).resizable().interpolation(.high)
                                    .frame(width: n, height: n)
                                    .projectionEffect(Self.lay(width: n, height: n, on: art.corners.map {
                                        CGPoint(x: $0.x * side - frame.minX, y: $0.y * side - frame.minY)
                                    }))
                                    .frame(width: frame.width, height: frame.height, alignment: .topLeading)
                            }
                            .mask(alignment: .topLeading) {
                                // Paste takes only on what stands.
                                if let letters {
                                    Image(uiImage: letters).resizable().interpolation(.high)
                                        .luminanceToAlpha()
                                        .frame(width: letters.size.width, height: letters.size.height)
                                        .projectionEffect(Self.lay(width: letters.size.width, height: letters.size.height, on: art.corners.map {
                                            CGPoint(x: $0.x * side - frame.minX, y: $0.y * side - frame.minY)
                                        }))
                                        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
                                } else {
                                    Color.black
                                }
                            }
                            .offset(x: frame.minX, y: frame.minY)
                    }
                }
            }
            .frame(width: side, height: side, alignment: .topLeading)
            .shadow(color: .black.opacity(0.2), radius: side * 0.1, x: side * 0.015, y: side * 0.06)
            .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("印面")
    }

    /// What carries a picture of this size onto the four corners given (top left, top right,
    /// bottom right, bottom left), seen in perspective.
    static func lay(width: CGFloat, height: CGFloat, on q: [CGPoint]) -> ProjectionTransform {
        let dx1 = q[1].x - q[2].x, dx2 = q[3].x - q[2].x, dx3 = q[0].x - q[1].x + q[2].x - q[3].x
        let dy1 = q[1].y - q[2].y, dy2 = q[3].y - q[2].y, dy3 = q[0].y - q[1].y + q[2].y - q[3].y
        let den = dx1 * dy2 - dx2 * dy1
        guard abs(den) > 1e-9, width > 0, height > 0 else { return ProjectionTransform() }
        let g = (dx3 * dy2 - dx2 * dy3) / den, k = (dx1 * dy3 - dx3 * dy1) / den
        var t = CATransform3DIdentity
        t.m11 = (q[1].x - q[0].x + g * q[1].x) / width
        t.m12 = (q[1].y - q[0].y + g * q[1].y) / width
        t.m14 = g / width
        t.m21 = (q[3].x - q[0].x + k * q[3].x) / height
        t.m22 = (q[3].y - q[0].y + k * q[3].y) / height
        t.m24 = k / height
        t.m41 = q[0].x
        t.m42 = q[0].y
        return ProjectionTransform(t)
    }
}

/// 印章设置: how large the seal prints, and the seals to choose from.
struct SealPanel: View {
    @ObservedObject var hand: SealHand
    @ObservedObject private var shelf = SealShelf.shared
    var onPick: () -> Void = {}
    var onEdit: () -> Void
    /// The hand asks to have a seal of its own cut.
    var onMake: () -> Void = {}
    /// The hand is on the size's slider, or has come off it: the sheet shows the print while it is.
    var onSize: (Bool) -> Void = { _ in }

    /// The width the seals are laid out in, four to a row from edge to edge.
    @State private var across: CGFloat = 4 * 58 + 3 * 10
    private var cell: CGFloat { max(44, ((across - 3 * 10) / 4).rounded(.down)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Told at every step: a sheet that has gone still draws the seal's print
            // again only when asked to.
            PanelSlider(title: "印章大小", value: Binding(get: { hand.sizeCM }, set: {
                hand.sizeCM = $0
                onSize(true)
            }), range: SealHand.sizes, reading: String(format: "%.1f cm", hand.sizeCM), low: .zoomOut, high: .zoomIn, step: 0.1) { onSize(false) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { across = $0 }
            Text("印泥").font(.system(size: 15, weight: .semibold))
                .padding(.top, 6)
            HStack(spacing: 12) {
                ForEach(SealPaste.allCases) { paste in
                    Button { hand.paste = paste } label: { PasteSwatch(paste: paste, chosen: paste == hand.paste) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(paste.name))
                        .accessibilityAddTraits(paste == hand.paste ? .isSelected : [])
                }
            }
            StudioButton(title: "编辑章身", name: hand.seal.text, action: onEdit)
            Text("印章").font(.system(size: 15, weight: .semibold))
                .padding(.top, 6)
            // The shelf grows with every seal made: past four rows it scrolls, so the last row
            // and the way to make another are always within reach.
            let rows = (Seal.builtIn.count + shelf.made.count + 1 + 3) / 4
            ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(Seal.builtIn + shelf.made) { seal in
                    Button {
                        hand.seal = seal
                        onPick()
                    } label: { SealThumb(seal: seal, chosen: seal == hand.seal, paste: hand.paste.color, side: cell) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: seal.text))
                        .accessibilityAddTraits(seal == hand.seal ? .isSelected : [])
                        .contextMenu {
                            if seal.made {
                                Button {
                                    // The hand does not go on holding a seal that is gone.
                                    if hand.seal == seal { hand.seal = Seal.builtIn[0] }
                                    shelf.remove(seal)
                                } label: { Label("删除这方印", icon: .trash) }
                            }
                        }
                }
                Button(action: onMake) {
                    IconView(.plus, size: 23)
                        .foregroundStyle(.secondary)
                        .frame(width: cell, height: cell)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("制印")
            }
            }
            .frame(height: CGFloat(min(rows, 4)) * cell + CGFloat(min(rows, 4) - 1) * 10 + (rows > 4 ? 24 : 0))
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(20)
        .panelWidth(4 * 58 + 3 * 10 + 40)
    }
}

private extension SealHand.Tip {
    var text: LocalizedStringKey {
        switch self {
        case .pat: "先到印泥上按一下"
        case .uneven: "有一边没沾上，换个位置再按一下"
        case .thick: "泥太厚了，盖出来会糊"
        case .ready: "在纸上轻按可拖动调整位置，放稳后用力按下"
        case .press: "已放稳，用力按下"
        case .bare: "印面上没有泥，先去印泥上按一下"
        case .pale: "印色偏淡：按得太轻，或者太短"
        }
    }
}

/// A paste to choose, out of the picture of it in its dish.
private struct PasteSwatch: View {
    let paste: SealPaste
    let chosen: Bool

    var body: some View {
        let size: CGFloat = 46
        // As the ink's colours are: the one in use draws in to leave room for its ring.
        let dot = chosen ? size - 10 : size
        Group {
            if let picture = SealArt.paste(paste) {
                Image(uiImage: picture).resizable().interpolation(.high).scaleEffect(1.04).clipShape(Circle())
            } else {
                Circle().fill(paste.color)
            }
        }
        .frame(width: dot, height: dot)
        .frame(width: size, height: size)
        .overlay {
            if chosen { Circle().strokeBorder(Color.primary.opacity(0.9), lineWidth: 2.5) }
        }
        .contentShape(Circle())
    }
}

/// A seal as it prints, small, for choosing among them.
private struct SealThumb: View {
    let seal: Seal
    let chosen: Bool
    let paste: Color
    var side: CGFloat = 58

    private var face: UIImage? { SealFaces.picture(seal) }

    var body: some View {
        Group {
            if let face {
                paste
                    .aspectRatio(face.size.width / max(face.size.height, 1), contentMode: .fit)
                    .mask { Image(uiImage: face).resizable().interpolation(.high).luminanceToAlpha() }
            }
        }
        .frame(width: side - 14, height: side - 14)
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(red: 0.96, green: 0.94, blue: 0.89)))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(chosen ? paste : Color.primary.opacity(0.12), lineWidth: chosen ? 2 : 1)
        }
    }
}

/// 印泥: a dish of paste, cinnabar or gold. Each pat of a finger or the pen on it coats the
/// seal's face, and leaves the face pressed into the paste: deeper the harder the pat, a little
/// askew as a hand sets it down, and closing over slowly afterward.
struct SealDish: View {
    @ObservedObject var hand: SealHand
    /// What the dish is made of.
    var dish = Dish.standard
    @State private var down = false
    @State private var dents: [Dent] = []

    /// One mark in the paste.
    struct Dent: Identifiable {
        let id = UUID()
        let seal: Seal
        /// From the middle of the dish, in points.
        let at: CGSize
        let turn: Angle
        /// 0…1. Light while the seal is still on the paste; set by the pat when it lifts.
        var depth: Double
        /// When the seal came off it, and the paste began to close.
        var lifted: Date?

        /// How much of it is left to see.
        func showing(at now: Date) -> Double {
            let full = 0.4 + 0.6 * depth
            guard let lifted else { return full }
            // It stands a moment as the seal left it, then creeps back, slowly at first.
            let t = min(1, max(0, (now.timeIntervalSince(lifted) - 0.6) / SealDish.heal))
            return full * (1 - t * t * (3 - 2 * t))
        }
    }

    /// How long the paste takes to close over a mark.
    fileprivate static let heal: TimeInterval = 7

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            // The dish's rim comes as far out in the view as the inkstone's does.
            let across = side * 0.95
            let paste = across * CGFloat(dish.pool)
            // The paste lies in the dish's hollow, which is not quite at its middle.
            let well = CGSize(width: CGFloat(dish.well.x) * across / 2, height: CGFloat(dish.well.y) * across / 2)
            ZStack {
                PasteDish(dish: dish, kind: hand.paste, across: across, paste: paste, well: well)
                TimelineView(.animation(paused: dents.isEmpty)) { clock in
                    ZStack {
                        ForEach(dents) { dent in
                            SealDent(seal: dent.seal, gold: hand.paste.isGold, height: paste * 0.44)
                                .opacity(dent.showing(at: clock.date))
                                .rotationEffect(dent.turn)
                                .offset(dent.at)
                        }
                    }
                }
                .frame(width: paste * 0.96, height: paste * 0.96)
                .clipShape(Circle())
                .offset(well)
                .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .shadow(color: .black.opacity(0.4), radius: 6, x: 2, y: 5)
            .scaleEffect(down ? 0.97 : 1)
            .animation(.easeOut(duration: 0.08), value: down)
            // Over what shrinks at the touch, not in it: before iOS 18 a view inside is taken out
            // of the window and put back as the shrinking begins, and never hears the touch end.
            .overlay {
                PatReader { unit in
                    down = true
                    // Kept well inside the paste, wherever in the dish the touch landed.
                    let reach = paste * 0.18
                    let at = CGSize(width: CGFloat(unit.x) * reach, height: CGFloat(unit.y) * reach)
                    dents.append(Dent(seal: hand.seal, at: at, turn: .degrees(.random(in: -9...9)), depth: 0.25))
                    if dents.count > 4 { dents.removeFirst(dents.count - 4) }
                } onUp: { pat in
                    down = false
                    guard let last = dents.last?.id, let i = dents.firstIndex(where: { $0.id == last }) else { return }
                    guard let pat else {
                        dents.remove(at: i)
                        return
                    }
                    hand.pat(pressure: pat.pressure, lean: pat.lean)
                    dents[i].depth = Double(min(1, max(0, pat.pressure.isFinite ? pat.pressure : 0.5)))
                    dents[i].lifted = Date()
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(Self.heal + 1))
                        dents.removeAll { $0.id == last }
                    }
                }
            }
        }
        .contentShape(Circle())
        .accessibilityElement()
        .accessibilityLabel("印泥")
        .accessibilityHint("轻点一下，给印面上泥")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { hand.pat(pressure: 0.5, lean: .zero) }
    }
}

/// A seal's face pressed into the paste, as it looks from above: the whole face sunk a little,
/// what stands proud on the seal sunk further, read backward as the face itself is. Lit from
/// the upper left like the dish, so each hollow is dark on that side and bright on the other.
private struct SealDent: View {
    let seal: Seal
    let gold: Bool
    let height: CGFloat

    var body: some View {
        if let face = SealFaces.picture(seal) {
            let aspect = face.size.width / max(face.size.height, 1)
            let cut = Image(uiImage: face).resizable().interpolation(.high).luminanceToAlpha()
            let lift = max(0.7, height * 0.036)
            let bright = gold ? Color(red: 1, green: 0.95, blue: 0.74) : Color(red: 1, green: 0.61, blue: 0.54)
            let shade = gold ? Color(red: 0.24, green: 0.13, blue: 0) : Color(red: 0.13, green: 0, blue: 0)
            ZStack {
                RoundedRectangle(cornerRadius: height * 0.06)
                    .fill(bright.opacity(0.7)).offset(x: lift, y: lift)
                RoundedRectangle(cornerRadius: height * 0.06)
                    .fill(shade.opacity(0.85)).offset(x: -lift, y: -lift)
                RoundedRectangle(cornerRadius: height * 0.06)
                    .fill(gold ? Color(red: 0.62, green: 0.43, blue: 0.13) : Color(red: 0.47, green: 0.03, blue: 0.02))
                bright.opacity(0.75).mask { cut }.offset(x: lift * 0.8, y: lift * 0.8)
                shade.opacity(0.9).mask { cut }.offset(x: -lift * 0.8, y: -lift * 0.8)
                (gold ? Color(red: 0.43, green: 0.27, blue: 0.06) : Color(red: 0.27, green: 0.008, blue: 0.006)).mask { cut }
            }
            .frame(width: height * aspect, height: height)
            .scaleEffect(x: -1, y: 1)
            .blur(radius: 0.25)
        }
    }
}

/// The faces of the seals, read from the bundle once each.
@MainActor
enum SealFaces {
    private static var kept: [String: UIImage] = [:]

    static func picture(_ seal: Seal) -> UIImage? {
        if let image = kept[seal.id] { return image }
        guard let url = seal.faceURL, let image = UIImage(contentsOfFile: url.path) else { return nil }
        kept[seal.id] = image
        return image
    }

    static func forget(_ seal: Seal) { kept[seal.id] = nil }
}

/// 印泥盘: the chosen dish with paste kneaded smooth in it, seen from above. Both are
/// pictures made ahead of time; the marks seals leave in the paste are drawn over them.
private struct PasteDish: View {
    let dish: Dish
    let kind: SealPaste
    /// How wide the dish is, and the paste in it.
    let across: CGFloat
    let paste: CGFloat
    /// Where the paste's middle lies from the dish's.
    let well: CGSize

    var body: some View {
        ZStack {
            DishPicture(dish: dish).frame(width: across, height: across)
            if let picture = SealArt.paste(kind) {
                Image(uiImage: picture).resizable().interpolation(.high)
                    .frame(width: paste, height: paste)
                    // The wall's shadow on it, from the upper left, and its own on the floor.
                    .overlay {
                        Circle().strokeBorder(
                            LinearGradient(colors: [.black.opacity(0.4), .clear, .white.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: paste * 0.05)
                            .blur(radius: paste * 0.02)
                            .clipShape(Circle())
                    }
                    .shadow(color: .black.opacity(0.3), radius: paste * 0.012, x: paste * 0.006, y: paste * 0.01)
                    .offset(well)
            }
        }
    }
}

/// Reads a pat with its pressure, which SwiftUI's gestures do not give: a finger's patch on the
/// glass or the pen's force. `onDown` gets where in the dish it landed, −1…1 each way from its
/// middle; `onUp` the pressure, 0…1, and that place again, or nil when the system took the
/// touch away.
private struct PatReader: UIViewRepresentable {
    var onDown: (SIMD2<Float>) -> Void
    var onUp: ((pressure: Float, lean: SIMD2<Float>)?) -> Void

    func makeUIView(context: Context) -> Pad {
        let pad = Pad()
        pad.backgroundColor = .clear
        return pad
    }

    func updateUIView(_ pad: Pad, context: Context) {
        pad.onDown = onDown
        pad.onUp = onUp
    }

    final class Pad: UIView {
        var onDown: (SIMD2<Float>) -> Void = { _ in }
        var onUp: ((pressure: Float, lean: SIMD2<Float>)?) -> Void = { _ in }
        private var touch: UITouch?
        private var press = SealPress()
        private var began: TimeInterval = 0
        private var peak: Float = 0
        private lazy var haptics = SealHaptics(view: self)

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            // One whose end never came, the view having left the window under it, holds up no more.
            if let old = touch, event?.allTouches?.contains(old) != true || old.phase == .ended || old.phase == .cancelled {
                touch = nil
                onUp(nil)
            }
            guard touch == nil, let first = touches.first else { return }
            touch = first
            began = first.timestamp
            peak = 0
            press.begin(first)
            haptics.knock(.pat, at: first.location(in: self))
            onDown(place(first))
        }

        private func place(_ t: UITouch) -> SIMD2<Float> {
            let p = t.location(in: self)
            let half = max(1, min(bounds.width, bounds.height) / 2)
            let lean = SIMD2(Float((p.x - bounds.midX) / half), Float((p.y - bounds.midY) / half)) * 1.6
            return simd_clamp(lean, SIMD2(repeating: -1), SIMD2(repeating: 1))
        }

        private func read(_ t: UITouch) {
            press.feed(t)
            // A pat is over in a moment: read the pressure as it stands, not eased in.
            peak = max(peak, press.step(dt: 1, now: t.timestamp))
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let touch, touches.contains(touch) { read(touch) }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let t = touch, touches.contains(t) else { return }
            read(t)
            touch = nil
            onUp((peak, place(t)))
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let t = touch, touches.contains(t) else { return }
            touch = nil
            onUp(nil)
        }
    }
}
