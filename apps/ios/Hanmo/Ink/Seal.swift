import SwiftUI
import UIKit
import simd

/// 印章: a seal that can be pressed on the sheet. Its face is a picture in the app's Seals
/// folder, white where the stone is left standing and carries the paste.
struct Seal: Identifiable, Equatable, Codable {
    let id: String
    /// What is cut into it, as it reads.
    let text: String
    /// 白文: the letters are cut in and print white on red. Otherwise 朱文, red letters.
    let white: Bool
    /// The long side of its face on the paper.
    var sizeCM: Double = 2.8
    /// One the hand has had cut, kept on its shelf; the others come with the app.
    var made = false

    /// Where the picture of its face is.
    var faceURL: URL? {
        made ? SealShelf.folder.appendingPathComponent("\(id).png")
             : Bundle.main.url(forResource: id, withExtension: "png", subdirectory: "Seals")
    }

    static let builtIn: [Seal] = [
        Seal(id: "hanmo", text: "翰墨之印", white: true),
        Seal(id: "changle", text: "長樂未央", white: false),
        Seal(id: "xinhua", text: "心畫", white: false),
        Seal(id: "bingxin", text: "一片冰心", white: false),
        Seal(id: "ningjing", text: "寧靜致遠", white: true),
        Seal(id: "jixiang", text: "吉祥", white: true),
        Seal(id: "ruyi", text: "如意", white: false),
    ]

    /// 朱砂印泥, as the ink layers keep colour: how much of red, green and blue a full coat takes
    /// out of the light.
    static let paste = SIMD3<Float>(0.33, 1.9, 2.3)
    static let pasteColor = SIMD3<Float>(0.73, 0.16, 0.11)
}

/// 印泥: what the seal is inked with.
enum SealPaste: String, CaseIterable, Identifiable {
    case cinnabar, gold

    var id: String { rawValue }
    var name: LocalizedStringKey { self == .gold ? "金印泥" : "朱砂印泥" }
    var isGold: Bool { self == .gold }

    /// What a full coat takes out of the light, as recordings keep it. Gold is laid as a film
    /// whatever this says; an app from before it prints it in this yellow.
    var pigment: SIMD3<Float> { isGold ? InkColor.goldPigment : Seal.paste }
    /// The colour of a print, where one is only drawn.
    var tint: SIMD3<Float> { isGold ? SIMD3(0.80, 0.60, 0.20) : Seal.pasteColor }
    var color: Color { Color(red: Double(tint.x), green: Double(tint.y), blue: Double(tint.z)) }

    /// The pictures of the seal and its paste are of cinnabar. In gold each keeps its light and
    /// shade, on gold's own scale from brown shadow to pale highlight. Colours are 0…255.
    static func gilded(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let light = min(1, max(0, (0.5 * c.x + 0.3 * c.y + 0.2 * c.z - 45) / 125))
        let stops: [(Float, SIMD3<Float>)] = [(0, SIMD3(96, 58, 12)), (0.3, SIMD3(166, 112, 32)), (0.55, SIMD3(214, 165, 66)),
                                              (0.8, SIMD3(244, 211, 124)), (1, SIMD3(255, 243, 205))]
        for (a, b) in zip(stops, stops.dropFirst()) where light <= b.0 {
            return a.1 + (b.1 - a.1) * ((light - a.0) / (b.0 - a.0))
        }
        return stops[stops.count - 1].1
    }
}

/// A seal's face, read into memory: what stands and what is cut away.
final class SealFace {
    let seal: Seal
    let width: Int
    let height: Int
    /// 255 where the stone stands.
    let mask: [UInt8]
    /// The same, blurred: where paste laid on too thick is squeezed out to.
    let soft: [UInt8]

    init?(_ seal: Seal) {
        guard let url = seal.faceURL,
              let image = UIImage(contentsOfFile: url.path)?.cgImage,
              let bytes = Self.gray(image) else { return nil }
        self.seal = seal
        width = image.width
        height = image.height
        mask = bytes
        soft = Self.blurred(bytes, width: image.width, height: image.height, radius: max(1, image.width / 128))
    }

    /// Width over height.
    var aspect: Double { Double(width) / Double(max(1, height)) }

    /// What the seal would leave, faint: shown on the sheet while it is held above it.
    func ghost(_ paste: SealPaste) -> CGImage? {
        if let kept = ghosts[paste] { return kept }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let c = paste.tint
        for i in 0..<(width * height) {
            // Premultiplied.
            let a = Float(mask[i]) / 255 * 0.32
            rgba[i * 4] = UInt8(c.x * a * 255)
            rgba[i * 4 + 1] = UInt8(c.y * a * 255)
            rgba[i * 4 + 2] = UInt8(c.z * a * 255)
            rgba[i * 4 + 3] = UInt8(a * 255)
        }
        let image = Self.image(rgba: rgba, width: width, height: height)
        ghosts[paste] = image
        return image
    }
    private var ghosts: [SealPaste: CGImage] = [:]

    static func gray(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? bytes : nil
    }

    static func image(rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Three passes of a box come close enough to a Gaussian.
    static func blurred(_ source: [UInt8], width w: Int, height h: Int, radius r: Int) -> [UInt8] {
        var a = source.map { Float($0) }, b = a
        let n = Float(2 * r + 1)
        for _ in 0..<3 {
            for y in 0..<h {
                var sum: Float = 0
                for x in -r...r { sum += a[y * w + min(w - 1, max(0, x))] }
                for x in 0..<w {
                    b[y * w + x] = sum / n
                    sum += a[y * w + min(w - 1, x + r + 1)] - a[y * w + max(0, x - r)]
                }
            }
            for x in 0..<w {
                var sum: Float = 0
                for y in -r...r { sum += b[min(h - 1, max(0, y)) * w + x] }
                for y in 0..<h {
                    a[y * w + x] = sum / n
                    sum += b[min(h - 1, y + r + 1) * w + x] - b[max(0, y - r) * w + x]
                }
            }
        }
        return a.map { UInt8(min(255, max(0, $0))) }
    }
}

// MARK: - Pressure

/// How hard the hand is pressing, 0…1, from whatever it gives: a pen's force, or the patch of a
/// finger on the glass, which spreads as it presses. How long it has stayed says nothing: a
/// finger resting lightly is not pressing. A screen that cannot tell one patch from another
/// takes every touch for a middling press.
struct SealPress {
    enum Source { case pen, patch, flat }
    /// What a touch counts for where the screen has nothing to read.
    static let flat: Float = 0.5

    /// The patches fingers have lately come to rest at, in square points, and the middle one of
    /// them: what a finger lying there looks like on this screen, under this hand. A screen
    /// gives only four or five sizes of patch, a finger's width apart, so a finger at rest is
    /// one of them and pressing is the next one up.
    @MainActor private static var rests: [Float] = []
    @MainActor static var usualPatch: Float? {
        rests.isEmpty ? nil : rests.sorted()[rests.count / 2]
    }
    /// Different patch sizes seen. A screen that reports only one or two has nothing to read.
    @MainActor private static var patches: Set<Int> = []
    /// This screen has been seen to tell patches apart, which is kept between launches, so the
    /// first touches of a launch are read by their patch too.
    @MainActor private static var reads = UserDefaults.standard.bool(forKey: "seal.readsPatch") {
        didSet { if reads, !oldValue { UserDefaults.standard.set(true, forKey: "seal.readsPatch") } }
    }
    /// How much wider than a finger at rest the patch is at full pressure.
    static let span: Float = 1.14
    /// A finger that comes down and presses in one go never rests: it is pressing when it
    /// covers this many times what one usually rests at.
    static let firm: Float = 1.5
    /// A finger is at rest when its patch has kept within this much of itself for this long. As
    /// it lands it is on the glass by its tip alone, and the patch grows many times over before
    /// the hand has pressed at all: that is not yet a patch to measure against.
    static let still: Float = 0.15
    static let rest: TimeInterval = 0.15

    private var isPencil = false
    private var force: Float = 0
    private var patch: Float = 0
    /// This touch's own patch where it first came to rest: what it is measured against, so a
    /// finger laid down and left alone is not pressing, however broad it lies.
    private var settled: Float?
    /// The patch it is waiting on to hold still, and since when.
    private var held: (patch: Float, since: TimeInterval) = (0, 0)
    /// The hand has been moving the seal about, which flattens the finger as it goes: nothing
    /// read before it next comes to rest says how hard it presses.
    private var carried = false
    private var base: Float = 0
    /// The pressure as the patch has it this moment, which `value` follows a little behind: a
    /// patch that has gone up a size has done so, and there is nothing to wait for.
    private(set) var aim: Float = 0
    private(set) var value: Float = 0
    private(set) var source = Source.flat

    @MainActor
    mutating func begin(_ touch: UITouch) {
        isPencil = touch.type == .pencil
        value = 0
        aim = 0
        settled = nil
        carried = false
        held = (0, touch.timestamp)
        feed(touch)
    }

    @MainActor
    mutating func feed(_ touch: UITouch) {
        force = touch.maximumPossibleForce > 0 ? Float(touch.force / touch.maximumPossibleForce) : 0
        let r = Float(touch.majorRadius)
        patch = r * r
        if !isPencil, r > 0 {
            Self.patches.insert(Int((r * 4).rounded()))
            if Self.patches.count >= 3 { Self.reads = true }
        }
    }

    /// The finger has come to rest, so that pressing can be told from lying there. A pen
    /// says how hard it presses from the first, and has nothing to wait for.
    var rested: Bool { source == .patch && settled != nil }

    /// How far the patch reaches from its middle, in points.
    var reach: Float { patch.squareRoot() }

    /// The hand has moved the seal: it is not pressing, and is measured afresh from where it
    /// next comes to rest.
    mutating func carry(now: TimeInterval) {
        settled = nil
        carried = true
        held = (patch, now)
        value = 0
        aim = 0
    }

    /// Moves on by `dt` and returns the pressure now. `now` is on the clock touches are stamped with.
    @MainActor
    mutating func step(dt: Float, now: TimeInterval) -> Float {
        let target: Float
        if isPencil {
            source = .pen
            target = min(1, force * 1.6)
        } else if patch > 0, Self.reads {
            source = .patch
            if settled == nil {
                if abs(patch - held.patch) > held.patch * Self.still {
                    held = (patch, now)
                } else if now - held.since >= Self.rest {
                    settled = patch
                    Self.rests = Array((Self.rests + [patch]).suffix(8))
                }
            }
            // Until it rests, and for one that never does, there is the usual rest to go by.
            let hard = carried ? .infinity : Self.usualPatch.map { $0 * Self.firm } ?? .infinity
            base = min(settled ?? .infinity, hard)
            if !base.isFinite { base = 0 }
            target = base > 0 ? min(1, max(0, (patch / base - 1) / Self.span)) : 0
        } else {
            source = .flat
            target = Self.flat
        }
        aim = target
        value += (target - value) * (1 - exp(-dt / 0.06))
        return value
    }
}

// MARK: - Stamping

/// The seal's face is followed on a grid: how much paste lies on each part of it, and how much
/// weight came down through each part.
enum SealGrid {
    static let side = 24
    static let count = side * side

    /// Bilinear read at u, v in 0…1.
    static func read(_ g: [Float], _ u: Float, _ v: Float) -> Float {
        let n = Float(side)
        let x = min(n - 1, max(0, u * n - 0.5)), y = min(n - 1, max(0, v * n - 0.5))
        let x0 = Int(x), y0 = Int(y), x1 = min(side - 1, x0 + 1), y1 = min(side - 1, y0 + 1)
        let fx = x - Float(x0), fy = y - Float(y0)
        return (g[y0 * side + x0] * (1 - fx) + g[y0 * side + x1] * fx) * (1 - fy)
             + (g[y1 * side + x0] * (1 - fx) + g[y1 * side + x1] * fx) * fy
    }
}

/// One press of the seal on the paper, from coming down to lifting off.
struct SealStamping {
    /// Weight through the face, where it was pressed home. It stays there however far the hand
    /// goes after: the hand can rock it, not slide it.
    var weight = [Float](repeating: 0, count: SealGrid.count)
    var peak: Float = 0
    var sum: Float = 0
    var time: Float = 0

    /// Leaning the hand this many points rocks the seal fully to that side.
    static let lean: Float = 20

    /// How far the seal is rocked, −1…1 each way, for a hand `offset` points from where it came down.
    static func tilt(_ offset: SIMD2<Float>) -> SIMD2<Float> {
        simd_clamp(offset / lean, SIMD2(repeating: -1), SIMD2(repeating: 1))
    }

    mutating func press(_ p: Float, dt: Float, offset: SIMD2<Float>) {
        let t = Self.tilt(offset)
        let n = SealGrid.side
        for j in 0..<n {
            for i in 0..<n {
                let c = SIMD2((Float(i) + 0.5) / Float(n) * 2 - 1, (Float(j) + 0.5) / Float(n) * 2 - 1)
                // A little less weight at the corners than in the middle, and more on the side
                // the hand leans to: that is what rocking the seal is for.
                let f = max(0, (1 - 0.24 * simd_dot(c, c)) * (1 + 0.62 * simd_dot(t, c)))
                weight[j * n + i] += p * dt * 2.4 * f
            }
        }
        peak = max(peak, p)
        sum += p * dt
        time += dt
    }
}

/// What a press left on the paper: how thick the paste lies, 0…255, over the seal's face.
struct SealPrint {
    var width: Int
    var height: Int
    var cover: [UInt8]

    var png: Data? {
        guard let provider = CGDataProvider(data: Data(cover) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image).pngData()
    }

    init(width: Int, height: Int, cover: [UInt8]) {
        self.width = width
        self.height = height
        self.cover = cover
    }

    init?(png: Data) {
        guard let image = UIImage(data: png)?.cgImage, let bytes = SealFace.gray(image) else { return nil }
        width = image.width
        height = image.height
        cover = bytes
    }
}

/// The seal in the hand: which one, and the paste on its face.
@MainActor
final class SealHand: ObservableObject {
    /// What to tell the hand after a pat or a press.
    enum Tip: Equatable { case pat, uneven, thick, ready, press, bare, pale }

    @Published var seal: Seal = Seal.builtIn[0] {
        didSet {
            guard seal != oldValue else { return }
            load()
        }
    }
    /// What is in the dish. The face is wiped when it is changed: the two do not mix. Kept from
    /// one sitting to the next.
    @Published var paste: SealPaste = SealHand.keptPaste {
        didSet {
            guard paste != oldValue else { return }
            if !trial { UserDefaults.standard.set(paste.rawValue, forKey: SealHand.pasteKey) }
            if loaded { load() }
        }
    }
    static let pasteKey = "seal.paste"
    private static var keptPaste: SealPaste { UserDefaults.standard.string(forKey: pasteKey).flatMap(SealPaste.init) ?? .cinnabar }

    /// Takes up the paste chosen on another desk since this hand was made.
    func recall() {
        if !trial { paste = Self.keptPaste }
    }

    /// How long the longer side of the print is on the sheet. Any seal in the hand is cut to
    /// this size; kept from one sitting to the next.
    @Published var sizeCM: Double = SealHand.keptSize {
        didSet { if !trial { UserDefaults.standard.set(sizeCM, forKey: SealHand.sizeKey) } }
    }
    /// A hand that is only trying a seal out, on the welcome's sheet: the size it is given
    /// there is not what the desk's is kept at.
    private let trial: Bool
    static let sizes: ClosedRange<Double> = 1.2...6
    private static let sizeKey = "seal.sizeCM"
    private static var keptSize: Double {
        let kept = UserDefaults.standard.double(forKey: sizeKey)
        return kept > 0 ? min(max(kept, sizes.lowerBound), sizes.upperBound) : 2.8
    }

    /// Read when it is first wanted: a desk is laid many times for each time a seal is taken up.
    private var loaded = false
    private var cut: SealFace?
    var face: SealFace? {
        if !loaded { load() }
        return cut
    }
    /// The face turned up to the eye: stone where it is bare, red where the paste has taken.
    @Published private(set) var faceImage: UIImage?
    @Published private(set) var skin: UIImage?
    private var skinLoad: Task<Void, Never>?
    private var skinVersion: Int?

    func refreshSkin() {
        guard !trial, loaded else { return }
        let version = ToolPictures.shared.updates[StudioItem.seal(seal).id, default: 0]
        guard version != skinVersion else { return }
        skinVersion = version
        skinLoad?.cancel()
        skinLoad = Task { [weak self, seal] in
            let result = await ToolFinishStore.shared.skin(seal)
            guard !Task.isCancelled, let self, self.seal == seal else { return }
            skin = result
        }
    }
    /// Where the paste lies on the face, as the print would have it: white where there is a
    /// full coat, clear where there is none.
    @Published private(set) var pasteMap: UIImage?
    @Published var tip: Tip? = .pat

    /// Paste on the face: 1 is a full coat, past that it is too thick.
    private var coat = [Float](repeating: 0, count: SealGrid.count)

    init(trial: Bool = false) {
        self.trial = trial
        if trial { paste = .cinnabar }
        // The welcome's sheet has the seal out from the start; a desk reads it when it is
        // first taken up.
        if trial { load() }
    }

    /// The seal taken in the hand: its face is read, if it has not been yet, and what to do
    /// with it next is said again, by whether there is paste on it.
    func takeUp() {
        if !loaded { load() } else { refreshSkin() }
        tip = pasteMean < 0.15 ? .pat : .ready
    }

    private func load() {
        loaded = true
        skin = nil
        skinVersion = nil
        refreshSkin()
        cut = SealFace(seal)
        coat = [Float](repeating: 0, count: SealGrid.count)
        tip = .pat
        drawFace()
    }

    var pasteMean: Float { coat.reduce(0, +) / Float(coat.count) }

    /// What was being said before the hand was told to press.
    private var tipBefore: Tip?

    /// The seal has come to rest on the sheet, with paste on it and a finger whose weight can
    /// now be told: all that is left is to press. Or it has been taken up or moved on again.
    func steady(_ on: Bool) {
        if on {
            guard tip == .ready || tip == nil, pasteMean >= 0.15 else { return }
            tipBefore = tip
            tip = .press
        } else if tip == .press {
            tip = tipBefore
        }
    }

    /// It has been pressed home: there is nothing more to say until it lifts.
    func pressedHome() {
        if tip == .press { tip = nil }
    }

    /// One pat on the dish. It coats the face, as it does on a real dish; where it lands
    /// (`lean`, −1…1 each way) only decides how even the coat is. Patting on and on piles the
    /// paste up too thick.
    func pat(pressure: Float, lean: SIMD2<Float>) {
        if !loaded { load() }
        let amount = 0.85 + 0.15 * pressure
        let seed = UInt32.random(in: 0..<1_000_000)
        let n = SealGrid.side
        for j in 0..<n {
            for i in 0..<n {
                let c = SIMD2((Float(i) + 0.5) / Float(n) * 2 - 1, (Float(j) + 0.5) / Float(n) * 2 - 1)
                let side = max(0, 1 + 0.3 * simd_dot(lean, c))
                let blotch = 0.82 + 0.3 * SealNoise.value(Float(i) / 5, Float(j) / 5, seed)
                var v = coat[j * n + i]
                if v < 1 { v += (1 - v) * min(1, max(0, amount * side * blotch)) }
                if v > 0.9 { v += 0.04 * side * blotch }
                coat[j * n + i] = min(1.6, v)
            }
        }
        let mean = pasteMean
        tip = mean < 0.75 ? .uneven : mean > 1.1 ? .thick : .ready
        drawFace()
    }

    /// The seal lifted off the paper: what it left, less paste on its face, and a word about
    /// how it came out.
    func lift(_ stamping: SealStamping) -> SealPrint? {
        guard let face else { return nil }
        let had = pasteMean
        let (print, laid) = imprint(face, stamping.weight, seed: UInt32.random(in: 0..<1_000_000))
        // The paper took its share.
        for i in coat.indices { coat[i] *= 1 - 0.6 * (1 - exp(-1.7 * stamping.weight[i])) }
        tip = had < 0.15 ? .bare : laid < 0.55 ? .pale : nil
        drawFace()
        return print
    }

    /// The face, through the paste that was on it and the weight that came down, on to the
    /// paper's tooth. Also how much of the standing stone printed, 0…1.
    private func imprint(_ face: SealFace, _ weight: [Float], seed: UInt32) -> (print: SealPrint, laid: Float) {
        let w = face.width, h = face.height
        var cover = [UInt8](repeating: 0, count: w * h)
        var laid: Float = 0, standing: Float = 0
        // A face of any size prints with the same grain.
        let k = 384 / Float(max(w, h))
        let most = max(weight.max() ?? 0, 1e-4)
        for y in 0..<h {
            let v = (Float(y) + 0.5) / Float(h)
            for x in 0..<w {
                let i = y * w + x
                let m = Float(face.mask[i]) / 255
                if m > 0.5 { standing += 1 }
                let u = (Float(x) + 0.5) / Float(w)
                // Where the rocked face left the paper is no ruled line: stone, paste and paper
                // all give a little, so the print wanders off and thins out before it ends.
                let wu = u + 0.09 * (SealNoise.value(u * 3.1, v * 3.1, seed &+ 5) - 0.5)
                let wv = v + 0.09 * (SealNoise.value(u * 3.1, v * 3.1, seed &+ 6) - 0.5)
                let on = SealGrid.read(coat, u, v), down = SealGrid.read(weight, wu, wv)
                let part = down / most + 0.2 * (SealNoise.value(u * 6, v * 6, seed &+ 7) - 0.5)
                let touch = min(1, max(0, (part - 0.03) / 0.42))
                let dep = min(1, on) * (1 - exp(-1.7 * down)) * touch * touch * (3 - 2 * touch)
                if dep <= 0.01 { continue }
                // Paste laid on too thick squeezes out past the cut edge once the weight comes down.
                let flood = min(1, max(0, (on - 1.05) / 0.4)) * min(1, max(0, (down - 0.5) / 1.5))
                let soft = Float(face.soft[i]) / 255
                let edge = min(1, max(0, (m * (1 - flood) + soft * 1.5 * flood - 0.5 + 0.35 * flood) * 6 + 0.5))
                if edge <= 0 { continue }
                let fx = Float(x) * k, fy = Float(y) * k
                let tooth = 0.6 * SealNoise.value(fx / 2.2, fy / 2.2, seed) + 0.4 * SealNoise.value(fx / 9, fy / 3.5, seed &+ 1)
                let a = min(1, max(0, (dep * 1.3 - tooth * 0.62) / 0.2)) * edge
                if a <= 0 { continue }
                if m > 0.5 { laid += a }
                // Thicker where more came off the stone.
                let body = 0.84 + 0.16 * dep + 0.1 * (SealNoise.value(fx / 14, fy / 14, seed &+ 2) - 0.5)
                cover[i] = UInt8(min(255, max(0, a * body * 255)))
            }
        }
        return (SealPrint(width: w, height: h, cover: cover), standing > 0 ? laid / standing : 0)
    }

    private func drawFace() {
        guard let face else {
            faceImage = nil
            pasteMap = nil
            return
        }
        // The foot of the stone itself, for when it is turned in the hand: cut out of the
        // pictures of the seal held to show its face, laid flat again, so that it is the face
        // those pictures have and no other.
        guard let art = SealArt.face(of: face.seal), let bare = SealArt.pixels(art.bare),
              let pasted = SealArt.pixels(art.pasted), art.corners.count == 4 else {
            faceImage = nil
            pasteMap = nil
            return
        }
        let side = 256
        let k = Float(side) / Float(max(face.width, face.height))
        let w = max(1, Int(Float(face.width) * k)), h = max(1, Int(Float(face.height) * k))
        // Where a place on the print (u across, v down, each 0…1) falls in the picture, in
        // shares of it: the print's corners are seen in perspective.
        let q = art.corners.map { SIMD2(Float($0.x), Float($0.y)) }
        let d1 = q[1] - q[2], d2 = q[3] - q[2], d3 = q[0] - q[1] + q[2] - q[3]
        let den = d1.x * d2.y - d2.x * d1.y
        let g = abs(den) > 1e-9 ? (d3.x * d2.y - d2.x * d3.y) / den : 0
        let e = abs(den) > 1e-9 ? (d1.x * d3.y - d3.x * d1.y) / den : 0
        let across = q[1] - q[0] + g * q[1], down = q[3] - q[0] + e * q[3]
        let frame = art.pastedFrame
        let shade = SIMD3<Float>(0.2, 0.23, 0.2) * 255
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let v = (Float(y) + 0.5) / Float(h)
            for x in 0..<w {
                // Mirrored: this is the stone itself, not its print.
                let u = 1 - (Float(x) + 0.5) / Float(w)
                let at = (across * u + down * v + q[0]) / (g * u + e * v + 1)
                var c = bare.read(at.x, at.y).color
                let mx = min(Float(face.width) - 1, max(0, u * Float(face.width) - 0.5))
                let my = min(Float(face.height) - 1, max(0, v * Float(face.height) - 0.5))
                let x0 = Int(mx), y0 = Int(my), x1 = min(face.width - 1, x0 + 1), y1 = min(face.height - 1, y0 + 1)
                let fx = mx - Float(x0), fy = my - Float(y0)
                func m(_ x: Int, _ y: Int) -> Float { Float(face.mask[y * face.width + x]) / 255 }
                let stands = (m(x0, y0) * (1 - fx) + m(x1, y0) * fx) * (1 - fy) + (m(x0, y1) * (1 - fx) + m(x1, y1) * fx) * fy
                // Nothing is cut in this picture: what is cut in the seal lies in shadow.
                if art.plain { c += (shade - c) * 0.62 * (1 - stands) }
                // Paste takes only on what stands.
                let on = min(1, max(0, SealGrid.read(coat, u, v) * 1.15)) * (art.plain ? stands : 1)
                if on > 0 {
                    let red = pasted.read((at.x - Float(frame.minX)) / Float(frame.width), (at.y - Float(frame.minY)) / Float(frame.height))
                    let colour = paste.isGold ? SealPaste.gilded(red.color) : red.color
                    c += (colour - c) * on * red.alpha
                }
                let o = (y * w + x) * 4
                rgba[o] = UInt8(min(255, max(0, c.x)))
                rgba[o + 1] = UInt8(min(255, max(0, c.y)))
                rgba[o + 2] = UInt8(min(255, max(0, c.z)))
            }
        }
        faceImage = SealFace.image(rgba: rgba, width: w, height: h).map { UIImage(cgImage: $0) }
        let n = SealGrid.side
        var cover = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<(n * n) {
            let a = UInt8(255 * min(1, max(0, coat[i] * 1.15)))
            cover[i * 4] = a
            cover[i * 4 + 1] = a
            cover[i * 4 + 2] = a
            cover[i * 4 + 3] = a
        }
        pasteMap = SealFace.image(rgba: cover, width: n, height: n).map { UIImage(cgImage: $0) }
    }
}

/// Smooth noise for the paper's tooth and the paste's blotches.
enum SealNoise {
    private static func hash(_ x: Int, _ y: Int, _ s: UInt32) -> Float {
        var n = UInt32(truncatingIfNeeded: x) &* 374_761_393 ^ UInt32(truncatingIfNeeded: y) &* 668_265_263 ^ s &* 1_274_126_177
        n = (n ^ (n >> 13)) &* 1_274_126_177
        return Float(n ^ (n >> 16)) / 4_294_967_296
    }

    static func value(_ x: Float, _ y: Float, _ seed: UInt32) -> Float {
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
        let fx = x - Float(x0), fy = y - Float(y0)
        let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
        return (hash(x0, y0, seed) * (1 - sx) + hash(x0 + 1, y0, seed) * sx) * (1 - sy)
             + (hash(x0, y0 + 1, seed) * (1 - sx) + hash(x0 + 1, y0 + 1, seed) * sx) * sy
    }
}
