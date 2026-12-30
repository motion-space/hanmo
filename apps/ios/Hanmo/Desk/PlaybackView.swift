import SwiftUI

/// 书写回放：在一张白纸上，按原来的笔顺和节奏把字重新写一遍。Laid out as the page that shares a
/// picture is, with a bar to play it by: what is watched is what goes out as a clip.
struct PlaybackView: View {
    let artwork: Artwork
    let recording: InkRecording
    /// What 托盘 draws, made when it is first asked for.
    let things: () -> TrayThings

    @CurrentDesk private var desk
    @EnvironmentObject private var store: ArtworkStore
    @EnvironmentObject private var pro: ProStore
    @Environment(\.colorScheme) private var shown
    /// What felt set to 自动 goes by: the system's appearance, not the desk's.
    @Environment(\.systemScheme) private var system
    @Environment(\.accessibilityReduceMotion) private var still

    // What is in the picture is set as for sharing one.
    @AppStorage("shareHideGuides") private var hideGuides = false
    @AppStorage("shareHideCopybook") private var hideCopybook = false
    @AppStorage("shareHideEffects") private var hideEffects = false
    @AppStorage("shareFelt") private var showFelt = false
    @AppStorage("shareDesk") private var showDesk = false
    @AppStorage("shareTornEdge") private var tornEdge = true
    @AppStorage("shareTray") private var showTray = false
    @AppStorage("shareTraySide") private var traySide = TraySide.bottom
    @AppStorage("shareRatio") private var ratio = ""
    @AppStorage("deskLight") private var light = ""
    @AppStorage("replayFormat") private var stored = ClipFormat.video
    private var quality = ClipQuality()

    @StateObject private var player = ReplayPlayer()
    /// 封面 of a Live Photo: how far through the writing, 1 for the finished sheet.
    @State private var cover = 1.0
    @StateObject private var covers = CoverFrames()
    /// As fast as was chosen: nil until it is, for the slowest there is.
    @State private var chosen: Double?
    @State private var copybookImage: UIImage?
    /// The bare sheet, and what the picture is made up of about it.
    @State private var blank: UIImage?
    @State private var around: UIImage?
    @State private var laid: ExportScene.Layout?
    @State private var tools: TrayThings?
    @State private var stood: ShapeChange.Side?
    @State private var change: ShapeChange?
    @State private var apron: CGFloat = 0

    @State private var anchor = ShareAnchor.Box()
    @State private var paywall = false
    @State private var progress: Double?
    @State private var job: Task<Void, Never>?
    @State private var failed = false

    init(artwork: Artwork, recording: InkRecording, things: @escaping () -> TrayThings) {
        self.artwork = artwork
        self.recording = recording
        self.things = things
    }

    // MARK: What is in it

    private var scheme: ColorScheme { system ?? shown }
    private var diamond: Bool { artwork.couplet?.spec.single == true }
    private var hasGuides: Bool { artwork.guide.style != .none }
    private var hasCopybook: Bool { artwork.copybook?.isHidden == false && copybookImage != nil }
    private var hasEffects: Bool { artwork.snow != nil || !light.isEmpty }
    private var snow: Double? { hideEffects ? nil : artwork.snow?.size }
    private var lit: Bool { !hideEffects && !light.isEmpty }
    private var onSomething: Bool { showFelt || showDesk }
    private var tray: TraySide? { showTray && onSomething ? traySide : nil }
    private var edge: ExportSheet.Edge { !tornEdge ? .cut : diamond ? .tornDiamond : .torn }
    private var wood: DeskMaterial? { showDesk ? desk : nil }
    private var shaped: Binding<ShareRatio> {
        Binding(get: { ShareRatio.allCases.first { $0.key == ratio } ?? .automatic }, set: { ratio = $0.key })
    }
    private var trayed: Binding<Bool> {
        Binding(get: { tray != nil }, set: {
            showTray = $0
            // It brings the desk with it where there is nothing for it to lie on.
            if $0, !onSomething { showDesk = true }
        })
    }
    private func shows(_ hidden: Binding<Bool>, there: Bool = true) -> Binding<Bool> {
        Binding(get: { there && !hidden.wrappedValue }, set: { hidden.wrappedValue = !$0 })
    }

    /// Where the sheet lies in the picture, as it is set.
    private var layout: ExportScene.Layout {
        let size = simulationSize(widthCM: artwork.widthCM, heightCM: artwork.heightCM)
        return ExportScene.layout(pixels: CGSize(width: size.width, height: size.height), felt: showFelt, desk: showDesk, tray: tray,
                                  ratio: onSomething ? shaped.wrappedValue.value : nil)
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
    private var size: (width: Int, height: Int, fps: Int) {
        let canvas = layout.canvas
        let (_, side, fps) = quality.measure(format, seconds: length(format), shape: Double(min(canvas.width, canvas.height) / max(canvas.width, canvas.height)))
        let fit = CGFloat(side) / max(canvas.width, canvas.height)
        // Even sizes, which a video's encoder wants.
        return (max(2, Int((canvas.width * fit / 2).rounded()) * 2), max(2, Int((canvas.height * fit / 2).rounded()) * 2), fps)
    }

    // MARK: The page

    var body: some View {
        SharePage(preview: around, working: job != nil, progress: progress,
                  cancel: job.map { job in { job.cancel() } }, failed: failed,
                  change: change, motion: motion,
                  live: laid.map { LiveSheet(player: player, layout: $0, apron: apron) },
                  transport: ReplayBar(player: player, clock: player.clock),
                  ratio: onSomething ? shaped : nil, anchor: anchor, share: share) {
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
                        // The switch stands a little out past its own bounds.
                        .padding(.trailing, 3)
                }
            }
            ShareCard {
                Picker("格式", selection: Binding(get: { format }, set: { stored = $0 })) {
                    ForEach(formats) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if format == .live {
                    CoverStrip(part: covering, images: covers.images, blank: blank, shape: artwork.widthCM / artwork.heightCM) { player.letGo() }
                        .task(id: [hideGuides, hideCopybook, blank == nil]) {
                            guard blank != nil else { return }
                            await covers.make(artwork, recording: recording, copybookImage: copybookImage, guides: !hideGuides, copybook: !hideCopybook)
                        }
                } else {
                    ClipQualityRows(format: format, side: max(size.width, size.height))
                }
            }
        }
        .task { await open() }
        .onDisappear {
            job?.cancel()
            player.close()
        }
        .onChanged(of: speed) { player.set(speed: $0) }
        .onChanged(of: snow) { player.set(snow: $0) }
        .onChanged(of: hideGuides) { _ in player.show(guides: !hideGuides, copybook: !hideCopybook) }
        .onChanged(of: hideCopybook) { _ in player.show(guides: !hideGuides, copybook: !hideCopybook) }
        .onChanged(of: showFelt) { _ in refresh() }
        .onChanged(of: showDesk) { _ in refresh() }
        .onChanged(of: tornEdge) { _ in refresh() }
        // Left with nothing to lie on, the tray is put away, and does not come back by itself.
        .onChanged(of: onSomething) { if !$0 { showTray = false } }
        .onChanged(of: tray) { _ in reshape() }
        .onChanged(of: ratio) { _ in reshape() }
        .onChanged(of: job != nil) { player.paused = $0 }
        .animation(.easeOut(duration: 0.2), value: onSomething)
        .animation(.easeOut(duration: 0.2), value: tray == nil)
        .animation(.easeOut(duration: 0.2), value: format)
        .sheet(isPresented: $paywall) { PaywallView(reason: .export) }
    }

    /// The light, going as it does on the desk.
    private var motion: ClipMotion? {
        laid.map { ClipMotion(light: lit, snow: nil, seconds: 1, fps: 30, sheet: $0.size, canvas: $0.canvas, alone: !onSomething, endless: true) }
    }

    private func open() async {
        guard player.stage == nil else { return }
        // Replay can open straight from the gallery, without laying out a desk first.
        await ToolPictures.shared.loadTray(seal: Seal.builtIn[0])
        guard !Task.isCancelled else { return }
        copybookImage = store.loadCopybook(for: artwork)
        guard let made = await ReplayClip.sheet(for: artwork, copybookImage: copybookImage, longest: ReplayPlayer.sharpest), !Task.isCancelled,
              let scene = ReplayScene(device: made.renderer.device, diamond: diamond) else {
            if !Task.isCancelled { failed = true }
            return
        }
        blank = made.renderer.image(maxSide: 1400, guides: false, copybook: false)
        let stage = WritingStage(renderer: made.renderer, pxPerCM: made.pxPerCM, recording: recording, canGoBack: true)
        player.open(stage, scene: scene)
        player.show(guides: !hideGuides, copybook: !hideCopybook)
        player.set(speed: speed)
        player.set(snow: snow)
        refresh()
    }

    private func refresh() {
        guard let blank else { return }
        change = nil
        stood = nil
        if tray != nil, tools == nil { tools = things() }
        let layout = layout
        let pair = onSomething ? ExportScene.edges(blank, layout.size, edge: edge, scale: 1.5) : nil
        player.set(edge: player.stage.flatMap { stage in pair?.textures(stage.renderer.device) })
        apron = pair == nil ? 0 : ExportSheet.apron
        around = pictured(layout)
        laid = layout
    }

    /// The picture without the sheet, or the bare sheet where there is nothing else.
    private func pictured(_ layout: ExportScene.Layout) -> UIImage? {
        onSomething ? ExportScene.empty(layout, desk: wood, things: tools, scale: 1.5, scheme: scheme) : blank
    }

    /// Goes over to another shape, or to the tray elsewhere, from the one it has.
    private func reshape() {
        if tray != nil, tools == nil { tools = things() }
        let next = layout
        guard onSomething, !still, let blank, let laid, laid.felt == next.felt, laid.desk == next.desk, let after = pictured(next),
              let before = stood ?? ExportScene.side(laid, desk: wood, things: tools, scheme: scheme),
              let end = ExportScene.side(next, desk: wood, things: tools, scheme: scheme) else { return refresh() }
        let start = change.map { ($0.size(at: Date()), $0.middle(at: Date())) } ?? (laid.canvas, laid.middle)
        let going = ShapeChange(from: before, to: end, start: start, picture: blank, sheet: next.size, apron: apron)
        change = going
        stood = end
        around = after
        self.laid = next
        Task {
            while change?.clock === going.clock, !going.clock.over { try? await Task.sleep(for: .milliseconds(100)) }
            if change?.clock === going.clock { change = nil }
        }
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
        let format = format, size = size, layout = layout, scale = CGFloat(size.width) / layout.canvas.width
        job = Task {
            // Let the page show that it is working before the pieces are drawn.
            try? await Task.sleep(for: .milliseconds(30))
            Clip.sweep()
            let folder = Clip.folder()
            let clip = ReplayClip(artwork: artwork, recording: recording, copybookImage: copybookImage, speed: speed, seconds: length(format),
                                  fps: size.fps, cover: cover < 1 ? cover * duration / speed : nil, width: size.width, height: size.height, guides: !hideGuides, copybook: !hideCopybook,
                                  snow: snow, light: lit ? DeskLight.Setting() : nil, layout: layout,
                                  ground: ExportScene.empty(layout, desk: wood, things: tools, scale: scale, scheme: scheme),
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
