import SwiftUI

/// 书写回放：在一张白纸上，按原来的笔顺和节奏把字重新写一遍。Laid out as the page that shares a
/// picture is, with a bar to play it by: what is watched is what goes out as a clip.
struct PlaybackView: View {
    let artwork: Artwork
    let recording: InkRecording
    /// Set where it is a step of the welcome.
    let step: ShareStep?
    /// What 托盘 draws, made when it is first asked for.
    let things: () -> TrayThings

    @CurrentDesk private var desk
    @ExportMarked private var marked
    @EnvironmentObject private var store: ArtworkStore
    @EnvironmentObject private var pro: ProStore
    @Environment(\.colorScheme) private var shown
    /// What felt set to 自动 goes by: the system's appearance, not the desk's.
    @Environment(\.systemScheme) private var system

    // What is in the picture is set as for sharing one.
    @AppStorage("shareHideGuides") private var hideGuides = false
    @AppStorage("shareHideCopybook") private var hideCopybook = false
    /// Session-local so hiding desk light in SharePanel or on a plain work never silently strips a work's snow/moss.
    @State private var hideEffects = false
    @AppStorage("shareFelt") private var showFelt = false
    @AppStorage("shareDesk") private var showDesk = false
    @AppStorage("shareTornEdge") private var tornEdge = true
    @AppStorage("shareTray") private var showTray = false
    @AppStorage("shareTraySide") private var traySide = TraySide.bottom
    @AppStorage("deskLight") private var light = ""
    @AppStorage("replayFormat") private var stored = ClipFormat.video
    /// The share sheet has been up once, on the welcome's page: the way on is then what comes first.
    @State private var shared = false
    private var quality: ClipQuality

    @StateObject private var player = ReplayPlayer()
    /// 封面 of a Live Photo: how far through the writing, 1 for the finished sheet.
    @State private var cover = 1.0
    @StateObject private var covers = CoverFrames()
    /// As fast as was chosen: nil until it is, for the slowest there is.
    @State private var chosen: Double?
    @State private var copybookImage: UIImage?
    /// The bare sheet, and what the picture is made up of about it.
    @State private var blank: UIImage?
    @State private var tools: TrayThings?
    @State private var apron: CGFloat = 0

    @State private var anchor = ShareAnchor.Box()
    @State private var paywall = false
    @State private var progress: Double?
    @State private var job: Task<Void, Never>?
    @State private var failed = false

    init(artwork: Artwork, recording: InkRecording, step: ShareStep? = nil, things: @escaping () -> TrayThings) {
        self.artwork = artwork
        self.recording = recording
        self.step = step
        self.things = things
        self.quality = ClipQuality(prefix: step != nil ? "welcome." : "")
        guard step != nil else { return }
        // The welcome shows all there is, without the guide lines, and as a Live Photo. What is set
        // there is its own, and leaves what a page of a work's own begins with alone.
        func own(_ key: String) -> String { "welcome." + key }
        _hideGuides = AppStorage(wrappedValue: true, own("shareHideGuides"))
        _showFelt = AppStorage(wrappedValue: true, own("shareFelt"))
        _showDesk = AppStorage(wrappedValue: true, own("shareDesk"))
        _showTray = AppStorage(wrappedValue: true, own("shareTray"))
        _tornEdge = AppStorage(wrappedValue: true, own("shareTornEdge"))
        _traySide = AppStorage(wrappedValue: .bottom, own("shareTraySide"))
        _stored = AppStorage(wrappedValue: .live, own("replayFormat"))
    }

    // MARK: What is in it

    private var scheme: ColorScheme { system ?? shown }
    private var diamond: Bool { artwork.couplet?.spec.single == true }
    private var hasGuides: Bool { artwork.guide.style != .none }
    private var hasCopybook: Bool { artwork.copybook?.isHidden == false && copybookImage != nil }
    private var hasEffects: Bool { artwork.effect != nil || hasLight }
    /// On the welcome's page there is one to try: none has been set yet.
    private var hasLight: Bool { step != nil || !light.isEmpty }
    private var effect: SheetEffect? { hideEffects ? nil : artwork.effect }
    private var lit: Bool { !hideEffects && hasLight }
    private var onSomething: Bool { showFelt || showDesk }
    private var tray: TraySide? { showTray && onSomething ? traySide : nil }
    private var edge: ExportSheet.Edge { !tornEdge ? .cut : diamond ? .tornDiamond : .torn }
    private var wood: DeskMaterial? { showDesk ? desk : nil }
    private var trayed: Binding<Bool> {
        Binding(get: { tray != nil }, set: {
            if $0 { prepareTray() }
            showTray = $0
            // It brings the desk with it where there is nothing for it to lie on.
            if $0, !onSomething { showDesk = true }
        })
    }
    private func shows(_ hidden: Binding<Bool>, there: Bool = true) -> Binding<Bool> {
        Binding(get: { there && !hidden.wrappedValue }, set: { hidden.wrappedValue = !$0 })
    }

    /// The automatic layout is independent of the dial.
    private var layout: ExportScene.Layout {
        let size = simulationSize(widthCM: artwork.widthCM, heightCM: artwork.heightCM)
        return ExportScene.layout(pixels: CGSize(width: size.width, height: size.height), felt: showFelt, desk: showDesk, tray: tools == nil ? nil : tray, ratio: nil)
    }

    // MARK: How long

    /// How long the writing takes as it was written, the long pauses shortened.
    private var duration: Double { player.stage?.player.duration ?? 0 }
    private func speeds(_ format: ClipFormat) -> [Double] { ReplayClip.speeds(duration: duration, format: format) }
    /// The speed it goes at: the chosen one, where a clip of this kind is not too long at it.
    private func pace(_ format: ClipFormat) -> Double { max(chosen ?? 0, speeds(format)[0]) }
    private func length(_ format: ClipFormat) -> Double { duration / pace(format) + ReplayPlayer.hold }
    private var formats: [ClipFormat] { length(.live) <= ReplayClip.liveMost ? [.video, .gif, .live] : [.video, .gif] }
    private var format: ClipFormat { formats.contains(stored) ? stored : .video }
    private var speed: Double { pace(format) }
    private var speeding: Binding<Double> {
        Binding(get: { Double(speeds(format).firstIndex { $0 >= speed } ?? 0) }, set: {
            let speeds = speeds(format)
            chosen = speeds[min(speeds.count - 1, max(0, Int($0.rounded())))]
        })
    }
    private static func times(_ speed: Double) -> String { speed == speed.rounded() ? "\(Int(speed))×" : "\(speed)×" }

    /// Where the cover is taken from; the picture goes there with it, and stops for it to be seen.
    private var covering: Binding<Double> {
        Binding(get: { cover }, set: {
            cover = $0
            player.pause()
            player.scrub(to: $0 >= 1 ? player.length : $0 * player.writing)
        })
    }

    /// The clip's size, for a picture of this shape.
    private func size(_ canvas: CGSize) -> (width: Int, height: Int, fps: Int) {
        let (_, side, fps) = quality.measure(format, seconds: length(format), shape: Double(min(canvas.width, canvas.height) / max(canvas.width, canvas.height)))
        let fit = CGFloat(side) / max(canvas.width, canvas.height)
        // Even sizes, which a video's encoder wants.
        return (max(2, Int((canvas.width * fit / 2).rounded()) * 2), max(2, Int((canvas.height * fit / 2).rounded()) * 2), fps)
    }

    // MARK: The page

    var body: some View {
        let layout = layout
        SharePage(preview: blank, working: job != nil, progress: progress,
                  cancel: job.map { job in { job.cancel() } }, failed: failed,
                  scene: PreviewScene(base: layout, desk: wood, things: tools, marked: marked, scheme: scheme, apron: apron, player: player,
                                      effectArea: effect?.isLaid == true ? layout.effectArea : nil),
                  motion: ClipMotion(light: lit, snow: nil, seconds: 1, fps: 30, sheet: layout.size, canvas: layout.canvas,
                                     alone: !onSomething, endless: true, sample: step != nil),
                  transport: ReplayBar(player: player, clock: player.clock),
                  canShape: onSomething, step: step, shared: shared, anchor: anchor, share: share) {
            ShareCard {
                PanelSlider(title: "播放速度", value: speeding, range: 0...Double(max(1, speeds(format).count - 1)), reading: Self.times(speed),
                            low: .tortoise, high: .hare, step: 1)
                    .sensoryFeedback(.selection, trigger: speed)
            }
            ShareCard {
                SquareRow {
                    ShareSwitch("网格线", icon: .guideCell, on: shows($hideGuides, there: hasGuides))
                        .disabled(!hasGuides)
                    if hasCopybook {
                        ShareSwitch("字帖", icon: .photo, on: shows($hideCopybook))
                    }
                    ShareSwitch("特效", icon: .sparkles, on: shows($hideEffects, there: hasEffects))
                        .disabled(!hasEffects)
                    ShareSwitch("毛毡", icon: .felt, on: $showFelt)
                    ShareSwitch("桌面", icon: .desk, on: $showDesk)
                    ShareSwitch("托盘", icon: .tray, on: trayed)
                }
                if tray != nil {
                    Picker("托盘", selection: $traySide) {
                        ForEach(TraySide.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                if onSomething {
                    Toggle(isOn: $tornEdge) { Text("纸张毛边").font(.system(size: 13)) }
                        .toggleStyle(.ink)
                        // The switch stands a little out past its own bounds.
                        .padding(.trailing, 3)
                }
                ExportMarkRow()
            }
            ShareCard {
                Picker("格式", selection: Binding(get: { format }, set: { stored = $0 })) {
                    ForEach(formats) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if format == .live {
                    CoverStrip(part: covering, images: covers.images, blank: blank, shape: artwork.widthCM / artwork.heightCM) { player.letGo() }
                        .task(id: [hideGuides, hideCopybook, hideEffects, blank == nil]) {
                            guard blank != nil else { return }
                            await covers.make(artwork, recording: recording, copybookImage: copybookImage, guides: !hideGuides, copybook: !hideCopybook, effect: effect)
                        }
                } else {
                    ClipQualityRows(format: format, seconds: length(format), layout: layout, replay: true,
                                    welcome: step != nil, quality: quality)
                }
            }
        }
        .task {
            if step != nil {
                let shared = $shared
                anchor.opened = { withAnimation(.snappy(duration: 0.35)) { shared.wrappedValue = true } }
            }
            await open()
        }
        .onDisappear {
            anchor.opened = nil
            job?.cancel()
            player.close()
        }
        .onChanged(of: speed) { player.set(speed: $0) }
        .onChanged(of: effect) { player.set(effect: $0) }
        .onChanged(of: hideGuides) { _ in player.show(guides: !hideGuides, copybook: !hideCopybook) }
        .onChanged(of: hideCopybook) { _ in player.show(guides: !hideGuides, copybook: !hideCopybook) }
        .onChanged(of: onSomething) { _ in refresh() }
        .onChanged(of: tornEdge) { _ in refresh() }
        .onChanged(of: marked) { _ in refresh() }
        // Left with nothing to lie on, the tray is put away, and does not come back by itself.
        .onChanged(of: onSomething) { if !$0 { showTray = false } }
        .onChanged(of: tray) { if $0 != nil { prepareTray() } }
        .onChanged(of: waits) { player.paused = $0 }
        .animation(.easeOut(duration: 0.2), value: onSomething)
        .animation(.easeOut(duration: 0.2), value: tray == nil)
        .animation(.easeOut(duration: 0.2), value: format)
        .sheet(isPresented: $paywall) { PaywallView(reason: .export) }
    }

    /// Nothing goes on in it while a clip is made, or before it has been come to.
    private var waits: Bool { job != nil || step?.up == false }

    private func open() async {
        guard player.stage == nil else { return }
        copybookImage = store.loadCopybook(for: artwork)
        guard let made = await ReplayClip.sheet(for: artwork, copybookImage: copybookImage, longest: ReplayPlayer.sharpest), !Task.isCancelled,
              let scene = ReplayScene(device: made.renderer.device, diamond: diamond) else {
            if !Task.isCancelled {
                failed = true
                step?.ready()
            }
            return
        }
        guard let blankImage = made.renderer.image(maxSide: 1400, guides: false, copybook: false) else {
            if !Task.isCancelled {
                player.close()
                failed = true
                step?.ready()
            }
            return
        }
        blank = blankImage
        let stage = WritingStage(renderer: made.renderer, pxPerCM: made.pxPerCM, recording: recording, canGoBack: true)
        player.paused = waits
        player.open(stage, scene: scene)
        player.show(guides: !hideGuides, copybook: !hideCopybook)
        player.set(speed: speed)
        player.set(effect: effect)
        refresh()
        step?.ready()
    }

    private func prepareTray() {
        if tools == nil { tools = things() }
    }

    private func refresh() {
        guard let blank else { return }
        if tray != nil { prepareTray() }
        let layout = layout
        let pair = onSomething ? ExportScene.edges(blank, layout.size, edge: edge, scale: 1.5) : nil
        player.set(edge: player.stage.flatMap { stage in pair?.textures(stage.renderer.device) })
        player.set(mark: mark(layout, scale: 1.5))
        apron = pair == nil ? 0 : ExportSheet.apron
    }

    /// 水印 for the sheet itself, which is written on under it: only where nothing lies round it.
    private func mark(_ layout: ExportScene.Layout, scale: CGFloat) -> ReplayScene.Picture? {
        guard marked, !onSomething else { return nil }
        let size = CGSize(width: layout.size.width * scale, height: layout.size.height * scale)
        let (picture, at) = ExportMark.overlay(on: ExportMark.Sheet(artwork), size)
        return .init(picture: picture, place: SIMD4(Float(at.minX / size.width), Float(at.minY / size.height),
                                                    Float(at.width / size.width), Float(at.height / size.height)))
    }

    // MARK: Taking it away

    private func share() {
        // Watching is free; taking the clip away is Pro.
        guard pro.isPro else {
            player.pause()
            paywall = true
            return
        }
        guard let blank else { return }
        failed = false
        progress = 0
        let base = layout, choice = RatioSetting(welcome: step != nil).current
        let layout = onSomething && choice != .automatic ? base.withRatio(choice) : base
        let format = format, size = size(layout.canvas), scale = CGFloat(size.width) / layout.canvas.width
        job = Task {
            // Let the page show that it is working before the pieces are drawn.
            try? await Task.sleep(for: .milliseconds(30))
            Clip.sweep()
            let folder = Clip.folder()
            let clip = ReplayClip(artwork: artwork, recording: recording, copybookImage: copybookImage, speed: speed, seconds: length(format),
                                  fps: size.fps, cover: cover < 1 ? cover * duration / speed : nil, width: size.width, height: size.height, guides: !hideGuides, copybook: !hideCopybook,
                                  effect: effect, light: !lit ? nil : step == nil ? DeskLight.Setting() : DeskLight.Setting(trial: DeskLight.sample), layout: layout,
                                  ground: ExportScene.empty(layout, desk: wood, things: tools, marked: marked, scale: scale, scheme: scheme),
                                  mark: mark(layout, scale: scale),
                                  edge: onSomething ? ExportScene.edges(blank, layout.size, edge: edge, scale: scale) : nil)
            let made = await clip.make(format, in: folder) { progress = $0 }
            // Given up, or the page gone: nothing more of it is shown or handed on.
            let stopped = Task.isCancelled
            progress = nil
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
    }
}

/// Plays and stops it, and where it has got to: dragged, the writing goes there.
struct ReplayBar: View {
    static let height: CGFloat = 44

    @ObservedObject var player: ReplayPlayer
    @ObservedObject var clock: ReplayClock

    var body: some View {
        HStack(spacing: 10) {
            Button {
                if player.playing { player.pause() } else { player.play() }
            } label: {
                IconView(player.playing ? .pause : .play, size: 24)
                    .frame(width: Self.height, height: Self.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(player.playing ? "暂停" : "播放")

            PanelSlider(title: nil, value: Binding(get: { clock.time }, set: { player.scrub(to: $0) }), range: 0...max(0.1, player.length),
                        reading: Self.text(clock.time), named: "播放进度", ended: { player.letGo() })

            Text(verbatim: "\(Self.text(clock.time)) / \(Self.text(player.length))")
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .frame(maxWidth: 460)
        .frame(height: Self.height)
        .disabled(!player.ready || player.paused)
    }

    private static func text(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
