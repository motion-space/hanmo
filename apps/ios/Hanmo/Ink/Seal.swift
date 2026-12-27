import Accelerate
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
    private(set) lazy var ghost: CGImage? = {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let c = Seal.pasteColor
        for i in 0..<(width * height) {
            // Premultiplied.
            let a = Float(mask[i]) / 255 * 0.32
            rgba[i * 4] = UInt8(c.x * a * 255)
            rgba[i * 4 + 1] = UInt8(c.y * a * 255)
            rgba[i * 4 + 2] = UInt8(c.z * a * 255)
            rgba[i * 4 + 3] = UInt8(a * 255)
        }
        return Self.image(rgba: rgba, width: width, height: height)
    }()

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

    /// Three passes of a box come close enough to a Gaussian (exact Float arithmetic).
    static func blurred(_ source: [UInt8], width w: Int, height h: Int, radius r: Int) -> [UInt8] {
        guard w > 0, h > 0, source.count == w * h, r > 0 else { return source }
        let count = w * h
        var a = [Float](repeating: 0, count: count)
        for i in 0..<count { a[i] = Float(source[i]) }
        var b = [Float](repeating: 0, count: count)
        let invN = 1.0 / Float(2 * r + 1)
        let n = Float(2 * r + 1)
        _ = invN
        for _ in 0..<3 {
            for y in 0..<h {
                let row = y * w
                var sum: Float = 0
                for x in -r...r { sum += a[row + min(w - 1, max(0, x))] }
                for x in 0..<w {
                    b[row + x] = sum / n
                    sum += a[row + min(w - 1, x + r + 1)] - a[row + max(0, x - r)]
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
        var out = [UInt8](repeating: 0, count: count)
        for i in 0..<count { out[i] = UInt8(min(255, max(0, a[i]))) }
        return out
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
        #if DEBUG
        radius = r
        tolerance = Float(touch.majorRadiusTolerance)
        low = min(low, r)
        high = max(high, r)
        #endif
    }

    #if DEBUG
    private var radius: Float = 0
    private var tolerance: Float = 0
    private var low = Float.infinity
    private var high: Float = 0
    private var peak: Float = 0

    /// The same, as a row of `SealProbe`'s trace: radius, tolerance, base radius, ratio, pressure,
    /// whether it has come to rest.
    var traced: String {
        String(format: "%.2f,%.2f,%.2f,%.3f,%.3f,%d", radius, tolerance, base.squareRoot(),
               base > 0 ? patch / base : 0, value, settled == nil ? 0 : 1)
    }

    /// What is being read of the hand, for setting the numbers above by a real screen.
    @MainActor var readout: String {
        let light = Self.usualPatch ?? 0
        return String(format: """
            半径 %.2f ±%.2f　本次 %.2f–%.2f
            惯常放稳 %.2f　本次基准 %.2f%@　面积比 %.2f
            压力 %.2f　峰值 %.2f　来源 %@
            已见档位 %d　可读 %@
            """, radius, tolerance, low.isFinite ? low : 0, high,
            light.squareRoot(), base.squareRoot(), settled == nil ? "（未稳）" : "", base > 0 ? patch / base : 0,
            value, peak, "\(source)", Self.patches.count, Self.reads ? "是" : "否")
    }
    #endif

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
        #if DEBUG
        peak = max(peak, value)
        #endif
        return value
    }
}

#if DEBUG
/// Shows `SealPress.readout` at the top of the window, where it stays after the hand has gone.
@MainActor
enum SealProbe {
    private static let label: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        label.isUserInteractionEnabled = false
        return label
    }()

    /// Every frame of every press, kept in the app's Documents as seal-trace.csv: what the
    /// screen really gives, to set the rules by.
    private static var rows = ["t,touch,x,y,radius,tolerance,base,ratio,pressure,settled,planted,carried"]
    private static var touch = 0

    static func began() { touch += 1 }

    static func trace(_ now: TimeInterval, at: CGPoint, press: SealPress, planted: Bool, carried: Bool) {
        rows.append(String(format: "%.4f,%d,%.1f,%.1f,", now, touch, at.x, at.y) + press.traced + ",\(planted ? 1 : 0),\(carried ? 1 : 0)")
    }

    static func ended() {
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? rows.joined(separator: "\n").write(to: folder.appendingPathComponent("seal-trace.csv"), atomically: true, encoding: .utf8)
    }

    static func show(_ text: String, in view: UIView) {
        guard let window = view.window else { return }
        if label.superview !== window { window.addSubview(label) }
        window.bringSubviewToFront(label)
        label.text = text
        let size = label.sizeThatFits(CGSize(width: window.bounds.width - 24, height: .greatestFiniteMagnitude))
        label.frame = CGRect(x: (window.bounds.width - size.width) / 2, y: window.safeAreaInsets.top + 6,
                             width: size.width, height: size.height)
    }
}
#endif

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
    /// Where the paste lies on the face, as the print would have it: white where there is a
    /// full coat, clear where there is none.
    @Published private(set) var pasteMap: UIImage?
    @Published var tip: Tip? = .pat

    /// Paste on the face: 1 is a full coat, past that it is too thick.
    private var paste = [Float](repeating: 0, count: SealGrid.count)

    init(trial: Bool = false) {
        self.trial = trial
        // The welcome's sheet has the seal out from the start; a desk reads it when it is
        // first taken up.
        if trial { load() }
    }

    /// The seal taken in the hand: its face is read, if it has not been yet, and what to do
    /// with it next is said again, by whether there is paste on it.
    func takeUp() {
        if !loaded { load() }
        tip = pasteMean < 0.15 ? .pat : .ready
    }

    private func load() {
        loaded = true
        cut = SealFace(seal)
        paste = [Float](repeating: 0, count: SealGrid.count)
        tip = .pat
        drawFace()
    }

    var pasteMean: Float { paste.reduce(0, +) / Float(paste.count) }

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
                var v = paste[j * n + i]
                if v < 1 { v += (1 - v) * min(1, max(0, amount * side * blotch)) }
                if v > 0.9 { v += 0.04 * side * blotch }
                paste[j * n + i] = min(1.6, v)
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
        for i in paste.indices { paste[i] *= 1 - 0.6 * (1 - exp(-1.7 * stamping.weight[i])) }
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
                let rawM = face.mask[i], rawS = face.soft[i]
                if rawM == 0 && rawS == 0 { continue }
                let m = Float(rawM) / 255
                if m > 0.5 { standing += 1 }
                let u = (Float(x) + 0.5) / Float(w)
                // Where the rocked face left the paper is no ruled line: stone, paste and paper
                // all give a little, so the print wanders off and thins out before it ends.
                let wu = u + 0.09 * (SealNoise.value(u * 3.1, v * 3.1, seed &+ 5) - 0.5)
                let wv = v + 0.09 * (SealNoise.value(u * 3.1, v * 3.1, seed &+ 6) - 0.5)
                let on = SealGrid.read(paste, u, v), down = SealGrid.read(weight, wu, wv)
                let part = down / most + 0.2 * (SealNoise.value(u * 6, v * 6, seed &+ 7) - 0.5)
                let touch = min(1, max(0, (part - 0.03) / 0.42))
                let dep = min(1, on) * (1 - exp(-1.7 * down)) * touch * touch * (3 - 2 * touch)
                if dep <= 0.01 { continue }
                // Paste laid on too thick squeezes out past the cut edge once the weight comes down.
                let flood = min(1, max(0, (on - 1.05) / 0.4)) * min(1, max(0, (down - 0.5) / 1.5))
                let soft = Float(rawS) / 255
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
        let side = 120
        let k = Float(side) / Float(max(face.width, face.height))
        let w = max(1, Int(Float(face.width) * k)), h = max(1, Int(Float(face.height) * k))
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        // As it looks on the stone, in the shade of the hand: deeper than on the paper.
        let red = Seal.pasteColor * 255 * 0.8
        for y in 0..<h {
            let v = (Float(y) + 0.5) / Float(h)
            for x in 0..<w {
                // Mirrored: this is the stone itself, not its print.
                let u = 1 - (Float(x) + 0.5) / Float(w)
                let m = face.mask[min(face.height - 1, Int(v * Float(face.height))) * face.width + min(face.width - 1, Int(u * Float(face.width)))]
                let stands = m > 127
                let on = SealGrid.read(paste, u, v)
                let stone: SIMD3<Float> = stands ? SIMD3(150, 141, 120) : SIMD3(66, 62, 52)
                let t: Float = stands ? min(1, on * 1.15) : 0
                let thick: Float = stands ? 1 - 0.3 * min(1, max(0, (on - 1.05) / 0.4)) : 1
                let c = (stone + (red - stone) * t) * thick
                let o = (y * w + x) * 4
                rgba[o] = UInt8(c.x)
                rgba[o + 1] = UInt8(c.y)
                rgba[o + 2] = UInt8(c.z)
            }
        }
        faceImage = SealFace.image(rgba: rgba, width: w, height: h).map { UIImage(cgImage: $0) }
        let n = SealGrid.side
        var cover = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<(n * n) {
            let a = UInt8(255 * min(1, max(0, paste[i] * 1.15)))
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
