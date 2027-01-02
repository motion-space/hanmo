import AVFoundation
import Accelerate
import ImageIO
import LinkPresentation
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A sheet to share: what goes into the picture, asked before the system share sheet comes up.
/// The choices are kept between launches.
struct SharePanel: View {
    let canvas: CanvasController
    let title: String
    let hasGuides: Bool
    /// A copybook shows on the sheet.
    var hasCopybook = false
    /// 特效：雪, as large as it is set to on the sheet: nil when it does not snow on it.
    var snowSize: Double?
    /// 特效：青苔 grows on it. It is in the picture, and stands still in a clip.
    var mossy = false
    /// 特效：投影. The ink has a shadow, which is in the picture as the moss is.
    var casting = false
    /// The desk the sheet lies on: what 桌面 draws.
    var desk: DeskMaterial?
    /// The brush in use and the ink: what 托盘 draws. And the paper the pile in it has on top.
    let session: DeskSession
    let paper: PaperKind
    /// The sheet's paper and what is printed on it, for 水印 to be pressed into it.
    let sheet: ExportMark.Sheet
    /// The sheet stands on its corner, a 斗方.
    private var diamond: Bool { sheet.diamond }

    @ExportMarked private var marked
    @State private var anchor = ShareAnchor.Box()
    @AppStorage("shareHideGuides") private var hideGuides = false
    @AppStorage("shareHidePaper") private var hidePaper = false
    @AppStorage("shareHideCopybook") private var hideCopybook = false
    @AppStorage("shareHideEffects") private var hideEffects = false
    @AppStorage("shareFelt") private var showFelt = false
    @AppStorage("shareDesk") private var showDesk = false
    @AppStorage("shareTornEdge") private var tornEdge = true
    @AppStorage("shareTray") private var showTray = false
    @AppStorage("shareTraySide") private var traySide = TraySide.bottom
    @AppStorage("deskLight") private var light = ""
    @AppStorage(DeskLight.Keys.speed) private var lightSpeed = 0.3
    @AppStorage(DeskLight.Keys.wind) private var lightWind = 0.35
    @Environment(\.colorScheme) private var shown
    /// What felt set to 自动 goes by: the system's appearance, not the desk's.
    @Environment(\.systemScheme) private var system
    @AppStorage("shareFormat") private var stored = ClipFormat.image
    @AppStorage("shareSeconds") private var seconds = 3.0
    private var quality = ClipQuality()
    /// How far along a clip is, while one is being made.
    @State private var progress: Double?
    @State private var preview: UIImage?
    @State private var pixels: CGSize?
    @State private var apron: CGFloat = 0
    @State private var things: TrayThings?
    @State private var working = false
    @State private var failed = false
    /// The clip being made. It is stopped when the panel goes, or at a touch of the button.
    @State private var job: Task<Void, Never>?

    private var hasEffects: Bool { snowSize != nil || mossy || casting }
    private var guides: Bool { hasGuides && !hideGuides }
    /// The copybook lies on the paper, and goes with it.
    private var copybook: Bool { hasCopybook && !hideCopybook && !hidePaper }
    private var effects: Bool { (hasEffects || !light.isEmpty) && !hideEffects }
    /// The felt and the desk are under the paper: without the paper there is nothing to lie on them.
    private var felt: Bool { showFelt && !hidePaper }
    private var onDesk: Bool { showDesk && !hidePaper }
    /// The sheet's edge, seen where it lies on something.
    private var edge: ExportSheet.Edge { !tornEdge ? .cut : diamond ? .tornDiamond : .torn }
    /// The tray lies on the desk or the felt: with neither there is nothing for it to lie on.
    private var tray: TraySide? { showTray && (felt || onDesk) ? traySide : nil }
    /// The light across the sheet, and the snow on it, are in the picture.
    private var shadow: Bool { effects && !light.isEmpty && !hidePaper }
    private var snowing: Bool { effects && snowSize != nil }
    /// The light is not set to stand still.
    private var moving: Bool { shadow && DeskLight.moves(light, speed: lightSpeed, wind: lightWind) }
    /// Something in the picture moves: it can be shared as a clip. On paper only.
    private var alive: Bool { (moving || snowing) && !hidePaper }
    private var format: ClipFormat { alive ? stored : .image }

    private func measure(shape: Double) -> (count: Int, side: Int, fps: Int) { quality.measure(format, seconds: seconds, shape: shape) }
    private var proportion: Double? { felt || onDesk ? RatioSetting().current.value : nil }

    /// The canvas's picture of the sheet, with 水印 on it where nothing lies round the sheet to
    /// have it pressed into.
    private func drawn(maxSide: Int = 6000) -> UIImage? {
        let picture = canvas.picture(guides: guides, paper: !hidePaper, copybook: copybook, effects: effects, maxSide: maxSide)
        guard marked, !felt, !onDesk else { return picture }
        return picture.map { ExportMark.signed($0, sheet, clear: hidePaper) }
    }

    /// The sheet's picture as it is shared: by itself, or lying on the felt, on the desk, in
    /// the light across them.
    private func scene(_ sheet: UIImage?) -> UIImage? {
        guard let sheet else { return nil }
        return scene(sheet, light: shadow)
    }

    private func scene(_ sheet: UIImage, light shadow: Bool) -> UIImage {
        guard felt || onDesk || shadow else { return sheet }
        return ExportScene.picture(sheet: sheet, felt: felt, desk: onDesk ? desk : nil, tray: tray, things: things, light: shadow,
                                   edge: edge, marked: marked, ratio: proportion,
                                   scheme: system ?? shown) ?? sheet
    }

    /// 托盘. Put in where there is neither desk nor felt, it brings the desk with it.
    private var trayed: Binding<Bool> {
        Binding(get: { tray != nil }, set: {
            if $0 { prepareTray() }
            showTray = $0
            if $0, !felt, !onDesk { showDesk = true }
        })
    }

    /// `hidden` as a switch for what it hides: on while that shows. Off for good without the paper
    /// where it lies on it.
    private func shows(_ hidden: Binding<Bool>, there: Bool = true) -> Binding<Bool> {
        Binding(get: { there && !hidden.wrappedValue }, set: { hidden.wrappedValue = !$0 })
    }

    var body: some View {
        SharePage(preview: preview, clear: hidePaper, working: working, progress: progress,
                  cancel: job.map { job in { job.cancel() } }, failed: failed,
                  scene: placed.map { PreviewScene(base: $0, desk: onDesk ? desk : nil, things: things, marked: marked,
                                                   scheme: system ?? shown, apron: apron) },
                  motion: motion, canShape: felt || onDesk, anchor: anchor, share: share) {
            ShareCard {
                SquareRow {
                    ShareSwitch("网格线", icon: .guideCell, on: shows($hideGuides, there: hasGuides))
                        .disabled(!hasGuides)
                    ShareSwitch("背景", icon: .paper, on: shows($hidePaper))
                    if hasCopybook {
                        ShareSwitch("字帖", icon: .photo, on: shows($hideCopybook, there: !hidePaper))
                            .disabled(hidePaper)
                    }
                    ShareSwitch("特效", icon: .sparkles, on: shows($hideEffects, there: hasEffects || !light.isEmpty))
                        .disabled(!hasEffects && light.isEmpty)
                    ShareSwitch("毛毡", icon: .felt, on: hidePaper ? .constant(false) : $showFelt)
                        .disabled(hidePaper)
                    ShareSwitch("桌面", icon: .desk, on: hidePaper ? .constant(false) : $showDesk)
                        .disabled(hidePaper)
                    ShareSwitch("托盘", icon: .tray, on: trayed)
                        .disabled(hidePaper)
                }
                if tray != nil {
                    Picker("托盘", selection: $traySide) {
                        ForEach(TraySide.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                if felt || onDesk {
                    Toggle(isOn: $tornEdge) { Text("纸张毛边").font(.system(size: 13)) }
                        .toggleStyle(.ink)
                        // The switch stands a little out past its own bounds.
                        .padding(.trailing, 3)
                }
                ExportMarkRow()
            }
            if alive { formats }
        }
        .onAppear(perform: refresh)
        // A clip is for this panel to hand on: with the panel gone it is given up, not left to
        // go on drawing over the writing and bring up a share sheet out of nowhere.
        .onDisappear { job?.cancel() }
        .onChanged(of: hideGuides) { _ in refresh() }
        .onChanged(of: hidePaper) { _ in refresh() }
        .onChanged(of: hideCopybook) { _ in refresh() }
        .onChanged(of: hideEffects) { _ in refresh() }
        .onChanged(of: showFelt) { _ in refresh() }
        .onChanged(of: showDesk) { _ in refresh() }
        .onChanged(of: tornEdge) { _ in refresh() }
        .onChanged(of: marked) { _ in refresh() }
        // Left with nothing to lie on, the tray is put away, and does not come back by itself.
        .onChanged(of: felt || onDesk) { if !$0, !hidePaper { showTray = false } }
        .onChanged(of: tray) { if $0 != nil { prepareTray() } }
        .animation(.easeOut(duration: 0.2), value: felt || onDesk)
        .animation(.easeOut(duration: 0.2), value: tray == nil)
        .animation(.easeOut(duration: 0.2), value: format)
    }

    /// Something moves: a picture of it, or a clip, and of what size.
    private var formats: some View {
        ShareCard {
            Picker("格式", selection: $stored) {
                ForEach(ClipFormat.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if format != .image {
                PanelSlider(title: "时长", value: $seconds, range: 2...5, reading: String(format: "%.1fs", seconds),
                            low: .minus, high: .plus, step: 0.5)
            }
            if format == .gif || format == .video {
                ClipQualityRows(format: format, seconds: seconds, layout: placed)
            }
        }
    }

    /// A few seconds of it, in `format`: drawn frame by frame and written out as it goes, into
    /// `folder`, which is this clip's alone.
    private func clip(in folder: URL) async -> ClipMade {
        let format = format, seconds = seconds
        let ratio = proportion
        // What does not move, drawn once: the snow and the light go over it frame by frame.
        guard let sheet = drawn(maxSide: quality.side(format)) else { return .failed }
        let still = scene(sheet, light: false)
        let pixels = CGSize(width: still.size.width * still.scale, height: still.size.height * still.scale)
        guard pixels.width > 0, pixels.height > 0 else { return .failed }
        let (count, side, fps) = measure(shape: Double(min(pixels.width, pixels.height) / max(pixels.width, pixels.height)))
        let fit = CGFloat(side) / max(pixels.width, pixels.height)
        var width = max(2, Int((pixels.width * fit).rounded())), height = max(2, Int((pixels.height * fit).rounded()))
        // Even sizes, which a video's encoder wants: drawn so, not scaled to it after.
        if format != .gif { (width, height) = (max(2, width / 2 * 2), max(2, height / 2 * 2)) }
        // How much of the picture's longer side the sheet's shorter one is: the snow is as
        // large to the sheet as it is on the desk.
        let sheetPixels = CGSize(width: sheet.size.width * sheet.scale, height: sheet.size.height * sheet.scale)
        let layout = ExportScene.layout(pixels: sheetPixels, felt: felt, desk: onDesk, tray: tray, ratio: ratio)
        let short = Double(min(layout.size.width, layout.size.height) / max(layout.canvas.width, layout.canvas.height, 1))
        progress = 0
        func frames(_ each: (Int, CGImage) async -> Bool) async -> Bool {
            await Clip.frames(still: still, light: shadow, snow: snowing ? snowSize : nil, sheetShort: short, seconds: seconds,
                              count: count, width: width, height: height, scheme: system ?? shown,
                              each: each, progress: { progress = $0 })
        }
        switch format {
        case .gif:
            guard let writer = GifWriter(url: Clip.file(in: folder, title, "gif"), frames: count, seconds: seconds) else { return .failed }
            guard await frames({ writer.add($1, at: $0); return true }) else { return .failed }
            // Packing it is the long part, and is not the main thread's to wait for.
            progress = nil
            guard await writer.finish(), !Task.isCancelled else { return .failed }
            return .file(writer.url)
        case .video:
            guard let writer = MovieWriter(url: Clip.file(in: folder, title, "mp4"), width: width, height: height, fps: fps) else { return .failed }
            guard await frames({ await writer.add($1, at: $0) }) else {
                writer.cancel()
                return .failed
            }
            guard await writer.finish(frames: count), !Task.isCancelled else { return .failed }
            return .file(writer.url)
        case .live:
            let name = UUID().uuidString, picture = Clip.file(in: folder, title, "jpg")
            guard let writer = MovieWriter(url: Clip.file(in: folder, title, "mov"), width: width, height: height, fps: fps, live: name) else { return .failed }
            var kept = false
            guard await frames({ i, frame in
                if i == 0 { kept = LivePhoto.still(frame, name: name, to: picture) }
                return await writer.add(frame, at: i)
            }), kept else {
                writer.cancel()
                return .failed
            }
            guard await writer.finish(frames: count), !Task.isCancelled else { return .failed }
            progress = nil
            return await LivePhoto.whole(still: picture, clip: writer.url).map { .live($0) } ?? .failed
        case .image:
            return .failed
        }
    }

    private var motion: ClipMotion? {
        guard let placed else { return nil }
        let lively = format != .image
        return ClipMotion(light: shadow, snow: lively && snowing ? snowSize : nil, seconds: seconds,
                          fps: quality.fps(format),
                          sheet: placed.size, canvas: placed.canvas, alone: !felt && !onDesk, frozen: !lively)
    }

    private func prepareTray() {
        if things == nil { things = TrayThings(session: session, paper: paper) }
    }

    /// Only the sheet and its own edge are drawn together. Neither depends on the picture's shape.
    private func refresh() {
        if tray != nil { prepareTray() }
        let bare = drawn(maxSide: 1400)
        pixels = bare.map { CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) }
        if felt || onDesk, let bare, let placed, let edged = ExportScene.sheet(bare, placed.size, edge: edge) {
            preview = edged
            apron = ExportSheet.apron
        } else {
            preview = bare
            apron = 0
        }
    }

    private var placed: ExportScene.Layout? {
        pixels.map { ExportScene.layout(pixels: $0, felt: felt, desk: onDesk, tray: things == nil ? nil : tray, ratio: nil) }
    }

    private func share() {
        failed = false
        working = true
        if format != .image {
            job = Task {
                Clip.sweep()
                let folder = Clip.folder()
                let made = await clip(in: folder)
                // Given up, or the panel gone: nothing more of it is shown or handed on.
                let stopped = Task.isCancelled
                progress = nil
                working = false
                job = nil
                switch made {
                case .file(let url) where !stopped:
                    anchor.present(url)
                    return
                case .live(let photo) where !stopped:
                    anchor.present([photo])
                    return
                case .failed where !stopped:
                    failed = true
                    ReviewPrompt.trouble()
                default:
                    break
                }
                // Nothing is left that reads from it.
                try? FileManager.default.removeItem(at: folder)
            }
            return
        }
        let title = title
        Task {
            // Let the button show that it is working before the sheet is drawn.
            try? await Task.sleep(for: .milliseconds(30))
            // Drawing the sheet is quick; packing it into a PNG is the slow part and is kept
            // off the main thread.
            let image = scene(drawn())
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                guard let data = image?.pngData() else { return nil }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let url = dir.appendingPathComponent(Clip.name(title) + ".png")
                do {
                    try data.write(to: url, options: .atomic)
                    return url
                } catch {
                    return nil
                }
            }.value
            working = false
            if let url {
                anchor.present(url)
            } else {
                failed = true
                ReviewPrompt.trouble()
            }
        }
    }
}

/// 画质: how large a clip is and how many frames it has, each kind of clip its own.
struct ClipQuality: DynamicProperty {
    @AppStorage("shareGifSide") fileprivate var gifSide = 720
    @AppStorage("shareGifFPS") fileprivate var gifFPS = 15
    @AppStorage("shareVideoSide") fileprivate var videoSide = 1080
    @AppStorage("shareVideoFPS") fileprivate var videoFPS = 30

    init(prefix: String = "") {
        _gifSide = AppStorage(wrappedValue: 720, prefix + "shareGifSide")
        _gifFPS = AppStorage(wrappedValue: 15, prefix + "shareGifFPS")
        _videoSide = AppStorage(wrappedValue: 1080, prefix + "shareVideoSide")
        _videoFPS = AppStorage(wrappedValue: 30, prefix + "shareVideoFPS")
    }

    /// Three sizes of clip, each a longer side in pixels and so many frames a second.
    fileprivate static let gifPresets = [(480, 12), (720, 15), (1080, 20)], videoPresets = [(720, 24), (1080, 30), (1440, 30)]
    fileprivate static let gifSides = [360, 480, 720, 1080], gifRates = [8, 10, 12, 15, 20, 25]
    fileprivate static let videoSides = [720, 1080, 1440, 2160], videoRates = [24, 30, 60]
    /// A Live Photo's clip is what the camera's is.
    private static let live = (side: 1080, fps: 30)
    /// The most pixels a GIF is given, all its frames together: every one of them is kept until
    /// the last is in, and a long, large one would take more memory than there is to have.
    private static let gifBudget = 72_000_000.0

    /// The longer side it is set to, in pixels, and the frames a second.
    func side(_ format: ClipFormat) -> Int { format == .live ? Self.live.side : format == .gif ? gifSide : videoSide }
    func fps(_ format: ClipFormat) -> Int { format == .live ? Self.live.fps : format == .gif ? gifFPS : videoFPS }

    /// How many frames a clip has, and the longer side it comes out at: for a GIF, no more
    /// than its frames together have the room for. `shape` is its shorter side to its longer.
    func measure(_ format: ClipFormat, seconds: Double, shape: Double) -> (count: Int, side: Int, fps: Int) {
        let fps = fps(format), count = max(2, Int((seconds * Double(fps)).rounded()))
        var side = side(format)
        if format == .gif { side = min(side, Int((Self.gifBudget / (Double(count) * max(0.05, shape))).squareRoot())) }
        return (count, side, fps)
    }
}

/// 画质 of a GIF or a video: one of three, or each thing by itself.
struct ClipQualityRows: View {
    let format: ClipFormat
    let seconds: Double
    let layout: ExportScene.Layout?
    var replay = false
    var welcome = false
    var quality = ClipQuality()
    @State private var detailed = false

    /// Only a GIF's pixel budget depends on the shape. Playback rounds to even pixels.
    private func reading(_ ratio: ShareRatio) -> Text {
        var shape = 1.0
        if let layout {
            let aspect = (layout.desk || layout.felt ? ratio.value : nil) ?? layout.canvas.width / layout.canvas.height
            shape = min(aspect, 1 / aspect)
        }
        let (_, side, fps) = quality.measure(format, seconds: seconds, shape: shape)
        return Text(verbatim: "\(replay ? (side + 1) / 2 * 2 : side)p · \(fps)fps")
    }

    private var sides: Binding<Int> { format == .gif ? quality.$gifSide : quality.$videoSide }
    private var rates: Binding<Int> { format == .gif ? quality.$gifFPS : quality.$videoFPS }
    /// Which of the three it is set to, -1 when to none of them.
    private var preset: Binding<Int> {
        let presets = format == .gif ? ClipQuality.gifPresets : ClipQuality.videoPresets
        return Binding(get: { presets.firstIndex { $0.0 == sides.wrappedValue && $0.1 == rates.wrappedValue } ?? -1 },
                       set: { i in
                           guard presets.indices.contains(i) else { return }
                           sides.wrappedValue = presets[i].0
                           rates.wrappedValue = presets[i].1
                       })
    }

    var body: some View {
        HStack {
            Text("画质").font(.system(size: 13))
            Spacer()
            Group {
                if format == .gif {
                    WithRatio(setting: RatioSetting(welcome: welcome)) { reading($0.wrappedValue) }
                } else {
                    reading(.automatic)
                }
            }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        Picker("画质", selection: preset) {
            Text("小").tag(0)
            Text("标准").tag(1)
            Text("高清").tag(2)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        DisclosureGroup("详细设置", isExpanded: $detailed.animation(.easeOut(duration: 0.2))) {
            VStack(spacing: 0) {
                choice("分辨率", sides, format == .gif ? ClipQuality.gifSides : ClipQuality.videoSides) { "\($0)p" }
                choice("帧率", rates, format == .gif ? ClipQuality.gifRates : ClipQuality.videoRates) { "\($0) fps" }
            }
            .padding(.top, 4)
        }
        .font(.system(size: 13))
        .tint(.primary)
    }

    private func choice(_ title: LocalizedStringKey, _ value: Binding<Int>, _ among: [Int], _ name: @escaping (Int) -> String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: value) {
                ForEach(among, id: \.self) { Text(verbatim: name($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }
}

/// The sheet in a picture of it, lying on the felt or the desk (`laid`) or by itself.
struct ExportSheet: View {
    /// Cut straight, or as paper is: torn a little rough, and lifting along its edge.
    enum Edge { case cut, torn, tornDiamond }

    let picture: UIImage
    let size: CGSize
    let edge: Edge
    let laid: Bool

    /// Coarser than on the works of the home: the sheet is seen from nearer.
    private static let scale: CGFloat = 2.2
    /// How far the shadow of a torn edge reaches.
    static let apron: CGFloat = 70

    var body: some View {
        let sheet = Image(uiImage: picture).resizable().frame(width: size.width, height: size.height)
        switch laid ? edge : .cut {
        case .cut: sheet.shadow(color: .black.opacity(laid ? 0.3 : 0), radius: 5, y: 3)
        case .torn: sheet.modifier(TornEdge(radius: 3, scale: Self.scale, lift: 0.7))
        case .tornDiamond: sheet.modifier(TornDiamond(scale: Self.scale)).shadow(color: .black.opacity(0.3), radius: 5, y: 3)
        }
    }
}

/// 导出: the sheet as it lies on the desk, drawn again for a picture: the desk, the felt on it,
/// the sheet, and 光影 across them all, each only if asked for.
struct ExportScene: View {
    /// Nil for what is round it alone.
    let sheet: UIImage?
    let layout: Layout
    var desk: DeskMaterial?
    var things: TrayThings?
    var light = false
    var edge = ExportSheet.Edge.cut
    /// 水印 is pressed into the felt, or the desk.
    var marked = false

    @AppStorage("feltColor") private var feltID = FeltColor.automaticID
    @Environment(\.colorScheme) private var scheme

    /// How long the sheet's longer side is in the scene: about what it is on a large screen,
    /// for the felt's fibres and the desk's grain to be to it what they are there.
    private static let long: CGFloat = 900
    /// The felt round the sheet, and the desk round the felt.
    private static let feltPad: CGFloat = 46
    private static let deskPad: CGFloat = 44
    /// The longest side a picture is made with.
    private static let most: CGFloat = 6000

    var body: some View {
        ZStack {
            if let desk {
                WoodSurface(material: desk)
            }
            if layout.felt {
                if desk != nil {
                    FeltMat().padding(Self.deskPad).padding(layout.tray?.side.edge ?? [], layout.band)
                } else {
                    // No desk for it to lie on: felt to every edge.
                    FeltFill(color: FeltColor.find(feltID, dark: scheme == .dark).rgb)
                }
            }
            if marked, let ground = markGround {
                let rect = layout.mark
                PressedMark(ground: ground, size: rect.size).position(x: rect.midX, y: rect.midY)
            }
            if let sheet {
                ExportSheet(picture: sheet, size: layout.size, edge: edge, laid: layout.felt || desk != nil).position(layout.middle)
            }
            if let (side, size) = layout.tray, let things {
                let rect = side.rect(size, in: layout.canvas, margin: layout.margin)
                ExportTray(side: side, size: size, things: things).position(x: rect.midX, y: rect.midY)
            }
            // Over all of it: with no felt and no desk the sheet is all of it.
            if light { DeskLight() }
        }
        .frame(width: layout.canvas.width, height: layout.canvas.height)
        .clipped()
    }

    /// What there is for the mark to be pressed into, and whether that is light.
    private var markGround: ExportMark.Ground? {
        Self.markGround(felt: layout.felt, desk: desk, feltID: feltID, scheme: scheme)
    }

    static func markGround(felt: Bool, desk: DeskMaterial?, feltID: String, scheme: ColorScheme) -> ExportMark.Ground? {
        guard felt else { return desk.map { .desk(light: $0.isLight) } }
        // Camel is dark for lettering, yet light enough for a hollow in it to show as one.
        let felt = FeltColor.find(feltID, dark: scheme == .dark).rgb
        return .felt(light: (felt.r + felt.g + felt.b) / 3 > 0.4)
    }

    /// Where everything goes: the sheet's size and the whole picture's, in the scene's points, and
    /// how many pixels a point of it is.
    struct Layout {
        let pixels: CGSize
        var size: CGSize
        var canvas: CGSize
        var scale: CGFloat
        var felt: Bool
        var desk: Bool
        /// The tray, and how large it is: it runs along the whole of its side.
        var tray: (side: TraySide, size: CGSize)?

        /// How much of the desk, or of the felt, shows round the tray: as much as round the felt.
        var margin: CGFloat { ExportScene.margin(desk: desk) }
        /// How much of the picture the tray takes, with what shows past it.
        var band: CGFloat { tray.map { ($0.side.upright ? $0.size.width : $0.size.height) + margin } ?? 0 }
        /// The middle of the sheet: of what the tray leaves.
        var middle: CGPoint {
            var at = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            switch tray?.side {
            case .top: at.y += band / 2
            case .bottom: at.y -= band / 2
            case .left: at.x += band / 2
            case .right: at.x -= band / 2
            case nil: break
            }
            return at
        }
        /// The area the sheet lies on, clear of the tray and the exposed desk round the felt.
        var ground: CGRect {
            var room = CGRect(origin: .zero, size: canvas)
            switch tray?.side {
            case .top: room = room.divided(atDistance: band, from: .minYEdge).remainder
            case .bottom: room = room.divided(atDistance: band, from: .maxYEdge).remainder
            case .left: room = room.divided(atDistance: band, from: .minXEdge).remainder
            case .right: room = room.divided(atDistance: band, from: .maxXEdge).remainder
            case nil: break
            }
            if felt, desk { room = room.insetBy(dx: ExportScene.deskPad, dy: ExportScene.deskPad) }
            return room
        }

        /// In the lower right corner of the felt, or of the desk without any, clear of the tray.
        var mark: CGRect {
            let room = ground
            let pad = felt ? ExportScene.feltPad : ExportScene.deskPad
            let own = ExportMark.size(within: room.width - 2 * pad)
            return CGRect(x: room.maxX - pad - own.width, y: room.maxY - pad / 2 - own.height / 2, width: own.width, height: own.height)
        }
        /// Where the sheet lies in the picture: its corner and its size, 0…1.
        var place: SIMD4<Float> {
            SIMD4(Float((middle.x - size.width / 2) / canvas.width), Float((middle.y - size.height / 2) / canvas.height),
                  Float(size.width / canvas.width), Float(size.height / canvas.height))
        }
    }

    static func margin(desk: Bool) -> CGFloat { desk ? deskPad : feltPad }

    /// The layout for a sheet of so many pixels. `ratio` is how wide the picture is to its height,
    /// nil for whatever the sheet and what is round it come to.
    static func layout(pixels: CGSize, felt: Bool, desk: Bool, tray: TraySide? = nil, ratio: Double?) -> Layout {
        let scale = max(pixels.width, pixels.height) / long
        let size = CGSize(width: pixels.width / scale, height: pixels.height / scale)
        let pad = (felt ? feltPad : 0) + (desk ? deskPad : 0)
        let round = CGSize(width: size.width + 2 * pad, height: size.height + 2 * pad)
        var canvas = round, across = CGSize.zero
        let margin = margin(desk: desk)
        // A tray is as thick as its length asks, and the picture's shape can ask for a longer one:
        // the two settle in a few turns.
        for _ in 0..<(tray == nil ? 1 : 12) {
            if let tray {
                across = tray.upright ? CGSize(width: ExportTray.thickness(canvas.height - 2 * margin, upright: true), height: 0)
                                      : CGSize(width: 0, height: ExportTray.thickness(canvas.width - 2 * margin, upright: false))
                canvas = CGSize(width: round.width + (tray.upright ? across.width + margin : 0), height: round.height + (tray.upright ? 0 : across.height + margin))
            }
            if let ratio, ratio > 0 {
                // The smallest picture of that shape with all of it inside.
                if canvas.width / canvas.height < ratio { canvas.width = canvas.height * ratio } else { canvas.height = canvas.width / ratio }
            }
        }
        if let tray { across = tray.upright ? CGSize(width: across.width, height: canvas.height - 2 * margin) : CGSize(width: canvas.width - 2 * margin, height: across.height) }
        return Layout(pixels: pixels, size: size, canvas: canvas, scale: min(scale, most / max(canvas.width, canvas.height)), felt: felt, desk: desk,
                      tray: tray.map { ($0, across) })
    }

    /// Wood, metal and jade are drawn by a view a moment after it is shown, which a picture of it
    /// does not wait for: drawn beforehand, they are there at once.
    @MainActor
    static func ready(_ material: DeskMaterial, _ size: CGSize, _ scale: CGFloat) {
        guard material.kind >= 6 || material.picture != nil else { return }
        _ = SurfacePicture.desk(material, size: size, scale: scale)
    }

    @MainActor
    private static func readyTray(_ size: CGSize, _ scale: CGFloat, _ scheme: ColorScheme) {
        let id = UserDefaults.standard.string(forKey: "trayMaterial") ?? TrayMaterial.automaticID
        ready(TrayMaterial.find(id, dark: scheme == .dark).wood, size, scale)
    }

    /// The sheet alone, with its edge and the shadow it throws.
    @MainActor
    static func sheet(_ picture: UIImage, _ size: CGSize, edge: ExportSheet.Edge) -> UIImage? {
        let renderer = ImageRenderer(content: ExportSheet(picture: picture, size: size, edge: edge, laid: true).padding(ExportSheet.apron))
        renderer.scale = 1.5
        return renderer.uiImage
    }

    /// All that lies round the sheet, the tray too, unlit and without it, `scale` pixels to a point.
    @MainActor
    static func empty(_ layout: Layout, desk: DeskMaterial?, things: TrayThings?, marked: Bool, scale: CGFloat, scheme: ColorScheme) -> UIImage? {
        guard layout.felt || desk != nil else { return nil }
        if let desk { ready(desk, layout.canvas, scale) }
        if let tray = layout.tray { readyTray(tray.size, scale, scheme) }
        let renderer = ImageRenderer(content: ExportScene(sheet: nil, layout: layout, desk: desk, things: things, marked: marked).environment(\.colorScheme, scheme))
        renderer.scale = scale
        renderer.isOpaque = true
        return renderer.uiImage
    }

    /// The sheet's edge and its shadow, round a white sheet and a black one: what any other comes
    /// out as lies between the two.
    struct EdgePair {
        let white: UIImage, black: UIImage
        let size: CGSize

        func textures(_ device: MTLDevice) -> ReplayScene.Edge? {
            guard let white = ReplayScene.texture(white, device: device), let black = ReplayScene.texture(black, device: device) else { return nil }
            return .init(white: white, black: black, apron: SIMD2(Float(ExportSheet.apron / size.width), Float(ExportSheet.apron / size.height)))
        }
    }

    /// `blank` is the bare sheet, for the shape it has.
    @MainActor
    static func edges(_ blank: UIImage, _ size: CGSize, edge: ExportSheet.Edge, scale: CGFloat) -> EdgePair? {
        func drawn(_ colour: UIColor) -> UIImage? {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let all = CGRect(x: 0, y: 0, width: blank.size.width * blank.scale, height: blank.size.height * blank.scale)
            let sheet = UIGraphicsImageRenderer(size: all.size, format: format).image { context in
                blank.draw(in: all)
                colour.setFill()
                context.fill(all, blendMode: .sourceIn)
            }
            let renderer = ImageRenderer(content: ExportSheet(picture: sheet, size: size, edge: edge, laid: true).padding(ExportSheet.apron))
            renderer.scale = scale
            return renderer.uiImage
        }
        guard let white = drawn(.white), let black = drawn(.black) else { return nil }
        return EdgePair(white: white, black: black, size: size)
    }

    /// The picture of it.
    @MainActor
    static func picture(sheet: UIImage, felt: Bool, desk: DeskMaterial?, tray: TraySide? = nil, things: TrayThings? = nil, light: Bool,
                        edge: ExportSheet.Edge = .cut, marked: Bool = false, ratio: Double?, scheme: ColorScheme) -> UIImage? {
        let pixels = CGSize(width: sheet.size.width * sheet.scale, height: sheet.size.height * sheet.scale)
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let layout = layout(pixels: pixels, felt: felt, desk: desk != nil, tray: tray, ratio: ratio), scale = layout.scale
        if let desk { ready(desk, layout.canvas, scale) }
        if let tray = layout.tray { readyTray(tray.size, scale, scheme) }
        func drawn(_ sheet: UIImage, opaque: Bool) -> UIImage? {
            let renderer = ImageRenderer(content: ExportScene(sheet: sheet, layout: layout, desk: desk, things: things, light: light, edge: edge, marked: marked)
                .environment(\.colorScheme, scheme))
            renderer.scale = scale
            renderer.isOpaque = opaque
            return renderer.uiImage
        }
        // The sheet by itself in the light, and not all of the picture is sheet (a 斗方 stands on
        // its corner): the light is laid over every pixel of the picture, and would fill what
        // is not sheet with its own grey. So the sheet is lit with nothing of it see-through,
        // and what was not there is taken out again after, to the pixel as it was.
        if light, !felt, desk == nil, let whole = filled(sheet), let lit = drawn(whole, opaque: true) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let all = CGRect(origin: .zero, size: pixels)
            return UIGraphicsImageRenderer(size: pixels, format: format).image { _ in
                lit.draw(in: all)
                sheet.draw(in: all, blendMode: .destinationIn, alpha: 1)
            }
        }
        return drawn(sheet, opaque: felt || desk != nil)
    }

    /// `sheet` with nothing of it see-through: every pixel its own colour, in full. Nil for a
    /// sheet that is all there already.
    private static func filled(_ sheet: UIImage) -> UIImage? {
        guard let image = sheet.cgImage, ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var buffer = vImage_Buffer(data: data, height: vImagePixelCount(image.height), width: vImagePixelCount(image.width),
                                   rowBytes: context.bytesPerRow)
        vImageUnpremultiplyData_RGBA8888(&buffer, &buffer, vImage_Flags(kvImageNoFlags))
        // The last of the four is how much of it is there.
        vImageOverwriteChannelsWithScalar_ARGB8888(255, &buffer, &buffer, 0x1, vImage_Flags(kvImageNoFlags))
        return context.makeImage().map { UIImage(cgImage: $0, scale: sheet.scale, orientation: .up) }
    }
}

/// 导出: snow coming down over a clip. Not the desk's own snow, which falls by the desk's
/// clock: these flakes are where the time says, and after `loop` seconds are back where they
/// began, for a clip that plays round and round.
struct SnowFall: View {
    /// How far through the clip it is, 0…1, and how long the clip is.
    let part: Double
    let seconds: Double
    /// 雪的大小, 0…1, as it is set on the sheet.
    var size = 0.45
    /// The sheet's shorter side, in the points this is drawn in: the flakes are as large to
    /// the sheet as the desk's are.
    var short: CGFloat = 600

    private struct Flake {
        var x, y, big, falls, sway, turns, phase, alpha: Double
    }
    /// As many as there ever are in the air: fewer of them are used, the larger they are.
    private static let flakes: [Flake] = {
        var state: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        return (0..<SnowLook.count(size: 0)).map { _ in
            let big = next()
            return Flake(x: next(), y: next(), big: big, falls: 0.16 + 0.3 * big + 0.08 * next(),
                         sway: 0.006 + 0.02 * next(), turns: Double(1 + Int(next() * 3)), phase: next() * 2 * .pi,
                         alpha: 0.55 + 0.4 * next())
        }
    }()

    var body: some View {
        Canvas { context, area in
            let depth = SnowLook.depth(short: Float(short), size: size)
            for flake in Self.flakes.prefix(SnowLook.count(size: size)) {
                // Down the picture a whole number of times in a loop, to end where it began.
                let times = max(1, (flake.falls * SnowLook.haste(size: size) * seconds).rounded())
                let y = (flake.y + times * part).truncatingRemainder(dividingBy: 1)
                let x = flake.x + flake.sway * sin(2 * .pi * flake.turns * part + flake.phase)
                // Drawn soft to its rim, so a little larger than the flake it stands for.
                let r = 1.5 * CGFloat(SnowLook.radius(depth: depth, big: Float(flake.big)))
                let at = CGRect(x: x * area.width - r, y: y * (area.height + 4 * r) - 2 * r - r, width: 2 * r, height: 2 * r)
                context.fill(Path(ellipseIn: at), with: .radialGradient(
                    Gradient(colors: [.white.opacity(flake.alpha), .white.opacity(flake.alpha * 0.6), .white.opacity(0)]),
                    center: CGPoint(x: at.midX, y: at.midY), startRadius: 0, endRadius: r))
            }
        }
        .allowsHitTesting(false)
    }
}

/// 导出: a few seconds of the sheet with its effects alive (the light going over, the leaves
/// stirring, the snow coming down), as a GIF, a video, or a Live Photo.
enum ClipFormat: String, CaseIterable, Identifiable {
    case image, gif, video, live
    var id: Self { self }
    var name: LocalizedStringKey {
        switch self {
        case .image: "图片"
        case .gif: "GIF"
        case .video: "视频"
        case .live: "实况"
        }
    }
}

@MainActor
enum Clip {
    /// The frames of a clip, one after another: what does not move is drawn once, and over it
    /// at each frame's time the snow, and the light across all of it as on the desk. `snow` is
    /// how large it is set, nil for none; `sheetShort` how much of the picture's longer side
    /// the sheet's shorter one is. The clip ends where it began, to play round and round.
    /// False when a frame could not be made or taken, or the task was given up.
    static func frames(still: UIImage, light: Bool, snow: Double?, sheetShort: Double, seconds: Double, count: Int,
                       width: Int, height: Int, scheme: ColorScheme,
                       each: (Int, CGImage) async -> Bool, progress: (Double) -> Void) async -> Bool {
        guard width > 0, height > 0, count > 0 else { return false }
        // Drawn in points as large as the scene's own, for the light to be to it what it is there.
        let scale = CGFloat(max(width, height)) / 900
        let size = CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        let still = still.atLeastOneToAPoint
        for i in 0..<count {
            guard !Task.isCancelled else { return false }
            let part = Double(i) / Double(count)
            let frame: CGImage? = autoreleasepool {
                let renderer = ImageRenderer(content: ZStack {
                    Image(uiImage: still).resizable()
                    if let snow { SnowFall(part: part, seconds: seconds, size: snow, short: 900 * sheetShort) }
                    if light { DeskLight(at: (part, seconds)) }
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .environment(\.colorScheme, scheme))
                renderer.scale = scale
                renderer.isOpaque = true
                guard var image = renderer.cgImage else { return nil }
                // A hair over a whole pixel is rounded up to one more, which is empty: a dark line at the side.
                if image.width > width || image.height > height {
                    image = image.cropping(to: CGRect(x: 0, y: 0, width: width, height: height)) ?? image
                }
                return image
            }
            guard let frame else { return false }
            guard await each(i, frame) else { return false }
            progress(Double(i + 1) / Double(count))
            await Task.yield()
        }
        return !Task.isCancelled
    }

    private static var exports: URL { FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true) }

    /// A file's name from a work's title: nothing in it that a path would read as its own.
    nonisolated static func name(_ title: String) -> String {
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.allSatisfy({ $0 == "." }) ? "翰墨" : name
    }

    /// A folder for one clip's files and no other's: two clips of one work, made one after the
    /// other, do not write over each other.
    static func folder() -> URL {
        let folder = exports.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func file(in folder: URL, _ title: String, _ ext: String) -> URL {
        folder.appendingPathComponent(name(title) + "." + ext)
    }

    /// Clears away the clips of an hour ago and more: whatever was sharing them has done.
    static func sweep() {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .creationDateKey]
        for item in (try? FileManager.default.contentsOfDirectory(at: exports, includingPropertiesForKeys: Array(keys))) ?? [] {
            guard let values = try? item.resourceValues(forKeys: keys), values.isDirectory == true,
                  let made = values.creationDate, made.timeIntervalSinceNow < -3600 else { continue }
            try? FileManager.default.removeItem(at: item)
        }
    }
}

/// A GIF, a frame at a time.
final class GifWriter: @unchecked Sendable {
    private let destination: CGImageDestination
    private let frames: Int
    private let seconds: Double
    let url: URL

    init?(url: URL, frames: Int, seconds: Double) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil) else { return nil }
        self.destination = destination
        self.url = url
        self.frames = frames
        self.seconds = seconds
        // Round and round, without end.
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    }

    /// When frame `index` comes on, in the hundredths of a second a GIF keeps time in. Each
    /// frame stays until the next comes on, so that for all the rounding the clip is as long
    /// as was asked.
    private func tick(_ index: Int) -> Int { Int((Double(index) * seconds * 100 / Double(max(1, frames))).rounded()) }

    func add(_ frame: CGImage, at index: Int) {
        let delay = Double(max(1, tick(index + 1) - tick(index))) / 100
        CGImageDestinationAddImage(destination, frame, [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
    }

    /// Packs the frames into the file: seconds of work for a long clip, done off the main thread.
    func finish() async -> Bool {
        await Task.detached(priority: .userInitiated) { CGImageDestinationFinalize(self.destination) }.value
    }
}

/// A video, a frame at a time. `live` makes it the moving half of a Live Photo, which carries
/// the name it shares with its still and says which of its frames that still is.
final class MovieWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var still: AVAssetWriterInputMetadataAdaptor?
    private let fps: Int
    private let width: Int, height: Int
    let url: URL

    /// `still` is which frame a Live Photo's still is.
    init?(url: URL, width: Int, height: Int, fps: Int, live: String? = nil, still at: Int = 0) {
        // Even sizes, which the encoder wants.
        self.width = max(2, width / 2 * 2)
        self.height = max(2, height / 2 * 2)
        self.fps = fps
        self.url = url
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: live == nil ? .mp4 : .mov) else { return nil }
        self.writer = writer
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: self.width, AVVideoHeightKey: self.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(2_000_000, self.width * self.height * 6)],
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: self.width, kCVPixelBufferHeightKey as String: self.height,
            kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        if let live {
            let name = AVMutableMetadataItem()
            name.keySpace = .quickTimeMetadata
            name.key = "com.apple.quicktime.content.identifier" as NSString
            name.value = live as NSString
            name.dataType = "com.apple.metadata.datatype.UTF-8"
            writer.metadata = [name]
            let spec: [String: Any] = [
                kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/com.apple.quicktime.still-image-time",
                kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: "com.apple.metadata.datatype.int8",
            ]
            var format: CMFormatDescription?
            CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
                                                                         metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &format)
            let track = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: format)
            if writer.canAdd(track) {
                writer.add(track)
                still = AVAssetWriterInputMetadataAdaptor(assetWriterInput: track)
            }
        }
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        if let still {
            let item = AVMutableMetadataItem()
            item.keySpace = .quickTimeMetadata
            item.key = "com.apple.quicktime.still-image-time" as NSString
            item.value = 0 as NSNumber
            item.dataType = "com.apple.metadata.datatype.int8"
            still.append(AVTimedMetadataGroup(items: [item], timeRange: CMTimeRange(start: CMTime(value: CMTimeValue(at), timescale: CMTimeScale(fps)),
                                                                                      duration: CMTime(value: 1, timescale: 600))))
        }
    }

    /// Gives the clip up, and what there is of its file.
    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
    }

    /// Room for another frame, once the writer has it.
    private func room() async -> CVPixelBuffer? {
        var waited = 0
        while !input.isReadyForMoreMediaData {
            guard waited < 2000, writer.status == .writing, !Task.isCancelled else { return nil }
            try? await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        guard let pool = adaptor.pixelBufferPool else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        return made
    }

    /// A frame for the GPU to draw straight into.
    struct Frame {
        fileprivate let buffer: CVPixelBuffer
        fileprivate let held: CVMetalTexture
        let texture: MTLTexture

        /// What is drawn in it.
        var image: CGImage? {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            return MovieWriter.context(buffer)?.makeImage()
        }
    }
    private var textures: CVMetalTextureCache?

    func frame(_ device: MTLDevice) async -> Frame? {
        if textures == nil { CVMetalTextureCacheCreate(nil, nil, device, [kCVMetalTextureUsage as String: MTLTextureUsage([.renderTarget, .shaderRead]).rawValue] as CFDictionary, &textures) }
        guard let textures, let buffer = await room() else { return nil }
        var made: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, textures, buffer, [kCVMetalTextureUsage as String: MTLTextureUsage([.renderTarget, .shaderRead]).rawValue] as CFDictionary,
                                                  .bgra8Unorm, width, height, 0, &made)
        guard let made, let texture = CVMetalTextureGetTexture(made) else { return nil }
        return Frame(buffer: buffer, held: made, texture: texture)
    }

    func add(_ frame: Frame, at index: Int) -> Bool {
        adaptor.append(frame.buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
    }

    private static func context(_ buffer: CVPixelBuffer) -> CGContext? {
        CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
    }

    func add(_ frame: CGImage, at index: Int) async -> Bool {
        guard let buffer = await room() else { return false }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = Self.context(buffer) else { return false }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        return adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
    }

    func finish(frames: Int) async -> Bool {
        input.markAsFinished()
        still?.assetWriterInput.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(fps)))
        await writer.finishWriting()
        return writer.status == .completed
    }
}

/// What a clip came to be: a file to hand on, or a Live Photo, which is two that go as one.
enum ClipMade { case file(URL), live(LivePhoto.Item), failed }

/// A Live Photo is a still and a clip that carry one name: put together from their two files, it
/// can be shared, sent and saved as one.
enum LivePhoto {
    static func still(_ frame: CGImage, name: String, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, frame, [
            kCGImagePropertyMakerAppleDictionary: ["17": name], kCGImageDestinationLossyCompressionQuality: 0.92,
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    /// It, for the share sheet, which does not know by itself what to show of one at its top.
    final class Item: NSObject, UIActivityItemSource {
        private let photo: PHLivePhoto
        fileprivate let still: URL, clip: URL

        init(_ photo: PHLivePhoto, still: URL, clip: URL) {
            self.photo = photo
            self.still = still
            self.clip = clip
        }

        func activityViewControllerPlaceholderItem(_ sheet: UIActivityViewController) -> Any { photo }
        func activityViewController(_ sheet: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? { photo }
        func activityViewControllerLinkMetadata(_ sheet: UIActivityViewController) -> LPLinkMetadata? {
            let about = LPLinkMetadata()
            about.title = still.deletingPathExtension().lastPathComponent
            about.imageProvider = NSItemProvider(contentsOf: still)
            about.iconProvider = NSItemProvider(contentsOf: still)
            return about
        }
    }

    /// The two as one. The files are to stay where they are for as long as it is used.
    static func whole(still: URL, clip: URL) async -> Item? {
        let photo: PHLivePhoto? = await withCheckedContinuation { done in
            var told = false
            PHLivePhoto.request(withResourceFileURLs: [still, clip], placeholderImage: nil, targetSize: .zero, contentMode: .aspectFit) { photo, info in
                // It comes in a rough form first, and then as it is.
                guard !told, info[PHLivePhotoInfoIsDegradedKey] as? Bool != true else { return }
                told = true
                done.resume(returning: info[PHLivePhotoInfoErrorKey] == nil ? photo : nil)
            }
        }
        return photo.map { Item($0, still: still, clip: clip) }
    }

    /// 存储实况照片 in the share sheet. The system's own asks to see the whole photo library before
    /// it saves one; this only asks to add to it, as saving a picture or a video does.
    final class Save: UIActivity {
        static let type = UIActivity.ActivityType("so.oooo.hanmo.saveLivePhoto")
        private let item: Item
        /// What came of it, once it has been tried.
        private(set) var refused = false

        init(_ item: Item) { self.item = item }

        override class var activityCategory: UIActivity.Category { .action }
        override var activityType: UIActivity.ActivityType? { Self.type }
        override var activityTitle: String? { String(localized: "存储实况照片") }
        override var activityImage: UIImage? { UIImage(systemName: "square.and.arrow.down") }
        override func canPerform(withActivityItems items: [Any]) -> Bool { true }

        override func perform() {
            let still = item.still, clip = item.clip
            Task { @MainActor in
                let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard access == .authorized || access == .limited else {
                    refused = true
                    activityDidFinish(false)
                    return
                }
                do {
                    try await Self.add(still: still, clip: clip)
                    activityDidFinish(true)
                } catch {
                    refused = true
                    activityDidFinish(false)
                }
            }
        }

        /// Off the main actor: the library runs the changes on a queue of its own.
        private nonisolated static func add(still: URL, clip: URL) async throws {
            try await PHPhotoLibrary.shared().performChanges {
                let new = PHAssetCreationRequest.forAsset()
                new.addResource(with: .photo, fileURL: still, options: nil)
                new.addResource(with: .pairedVideo, fileURL: clip, options: nil)
            }
        }
    }
}

/// The grey squares that stand for "nothing here".
struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let side: CGFloat = 10
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.97)))
            for row in 0...Int(size.height / side) {
                for col in 0...Int(size.width / side) where (row + col) % 2 == 1 {
                    context.fill(Path(CGRect(x: CGFloat(col) * side, y: CGFloat(row) * side, width: side, height: side)),
                                 with: .color(Color(white: 0.84)))
                }
            }
        }
    }
}

/// Sits behind the share button so the system share sheet has a view to point at.
struct ShareAnchor: UIViewRepresentable {
    @MainActor
    final class Box {
        /// Every view made for this anchor. SwiftUI may build more than one, and a view put
        /// behind a bar button is not always the one on screen: on iPadOS 27 it never reaches a
        /// window at all.
        private let views = NSHashTable<UIView>.weakObjects()

        /// Where the panel that asked for the share was pointing, taken while it goes away.
        private var source: (item: UIPopoverPresentationControllerSourceItem?, view: UIView?, rect: CGRect)?

        /// Told each time the share sheet has come up, whatever is then done with it.
        var opened: (() -> Void)?

        fileprivate func add(_ view: UIView) { views.add(view) }

        /// The anchor's view that is in a window now.
        private var shownView: UIView? {
            views.allObjects.first { $0.window != nil && !$0.isHidden }
        }

        /// Brings up the system share sheet for `url`, once whatever is on top has gone away.
        func present(_ url: URL, attempt: Int = 0) { present([url], attempt: attempt) }

        /// The share sheet for several files at once, or for a Live Photo.
        func present(_ items: [Any], attempt: Int = 0) {
            if attempt == 0 { source = nil }
            let view = shownView
            guard let window = view?.window ?? Self.keyWindow else { return }
            // The controller the button belongs to, so that inside a full-screen cover the sheet
            // goes over the cover, not the screen under it.
            var responder: UIResponder? = view
            while let r = responder, !(r is UIViewController) { responder = r.next }
            guard let base = (responder as? UIViewController) ?? window.rootViewController else { return }

            var top = base
            while let next = top.presentedViewController { top = next }
            if top !== base {
                // The panel the button opened is still going away. It knows where the button
                // is, which the anchor may not.
                if source == nil, let popover = top.presentationController as? UIPopoverPresentationController {
                    source = (popover.sourceItem, popover.sourceView, popover.sourceRect)
                }
                if attempt < 30 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self.present(items, attempt: attempt + 1) }
                    return
                }
            }

            let save = items.lazy.compactMap { $0 as? LivePhoto.Item }.first.map(LivePhoto.Save.init)
            let sheet = UIActivityViewController(activityItems: items, applicationActivities: save.map { [$0] })
            if save != nil { sheet.excludedActivityTypes = [.saveToCameraRoll] }
            // Saved, sent or copied, not just closed: one of the good moments a rating is asked after.
            sheet.completionWithItemsHandler = { [weak window] activity, completed, _, _ in
                Task { @MainActor in
                    if completed { ReviewPrompt.shared() }
                    guard let window else { return }
                    if completed, activity == .saveToCameraRoll || activity == LivePhoto.Save.type {
                        SavedToast.show(.saved, in: window)
                    } else if save?.refused == true {
                        SavedToast.show(.refused, in: window)
                    }
                }
            }
            if let popover = sheet.popoverPresentationController {
                if let view {
                    popover.sourceView = view
                    popover.sourceRect = view.bounds
                } else if let source, source.item != nil || source.view?.window != nil {
                    if let item = source.item {
                        popover.sourceItem = item
                    } else {
                        popover.sourceView = source.view
                        popover.sourceRect = source.rect
                    }
                } else {
                    // Nothing to point at: the top corner, where the bar keeps the button.
                    popover.sourceView = window
                    popover.sourceRect = CGRect(x: window.bounds.maxX - 60, y: window.safeAreaInsets.top, width: 1, height: 1)
                }
            }
            // It is made, and here to be taken: felt as well as seen.
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            top.present(sheet, animated: true) { [weak self] in self?.opened?() }
        }

        private static var keyWindow: UIWindow? {
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first
        }
    }

    let anchor: Box

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.add(view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { anchor.add(view) }
}
