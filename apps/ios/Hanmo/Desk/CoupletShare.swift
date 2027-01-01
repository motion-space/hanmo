import Metal
import SwiftUI

/// Pictures of a couplet's sheets: the one on the desk from the canvas, the others drawn from
/// their saved ink.
@MainActor
enum CoupletPictures {
    /// A sheet that is not on the desk, at full resolution (or `maxSide`).
    static func picture(_ work: Artwork, store: ArtworkStore, guides: Bool, paper: Bool, maxSide: Int) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        guard let renderer = PaperRenderer(device: device) else { return nil }
        let size = simulationSize(widthCM: work.widthCM, heightCM: work.heightCM)
        let screenPxPerCM = 132.0 * Double(UIScreen.main.nativeScale) / 2.54
        renderer.paper = work.paper
        renderer.resize(width: size.width, height: size.height, detail: Float(screenPxPerCM / size.pxPerCM))
        renderer.pxPerCM = Float(size.pxPerCM)
        renderer.guide = work.guide
        renderer.cast = work.shadow
        if let decor = work.printedDecor {
            renderer.setDecorImage(DecorPainter.image(decor, widthCM: work.widthCM, heightCM: work.heightCM,
                                                      layout: work.guide.layout(widthCM: work.widthCM, heightCM: work.heightCM),
                                                      longSide: min(6144, max(renderer.fineWidth, renderer.fineHeight)),
                                                      diamond: work.couplet?.spec.single == true))
        }
        // Ink written at another size cannot be laid on this one: the sheet goes out blank.
        if work.inkWidth == size.width, work.inkHeight == size.height, let ink = store.loadInk(for: work) {
            renderer.loadInk(ink)
            if let fine = store.loadFine(for: work) { renderer.loadFine(fine) }
        }
        return renderer.image(maxSide: maxSide, guides: guides, bare: !paper)
    }

    /// The sheets hung as they will be on the door, `maxSide` pixels along the longer side.
    /// `marked` has 水印 pressed into the wall at the foot of the doorway, where both lines hang.
    static func hanging(_ pictures: [CoupletRole: UIImage], spec: CoupletSpec, sizes: [CoupletRole: CGSize],
                        paper: Bool, marked: Bool = false, maxSide: CGFloat) -> UIImage? {
        let line = sizes[.upper] ?? sizes[.lower] ?? CGSize(width: spec.sheet(.upper).widthCM, height: spec.sheet(.upper).heightCM)
        let banner = sizes[.banner] ?? CGSize(width: spec.sheet(.banner).widthCM, height: spec.sheet(.banner).heightCM)
        let hanging = CoupletHanging(banner: banner, line: line, rightToLeft: spec.rightToLeft)
        let places = hanging.places.filter { pictures[$0.role] != nil }
        guard !places.isEmpty else { return nil }
        // Only what is chosen is drawn, with a margin round it.
        let used = places.map(\.rect).reduce(places[0].rect) { $0.union($1) }
        let margin = hanging.size.width * 0.03
        let box = used.insetBy(dx: -margin, dy: -margin)
        let k = maxSide / max(box.width, box.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = paper
        return UIGraphicsImageRenderer(size: CGSize(width: (box.width * k).rounded(), height: (box.height * k).rounded()), format: format).image { ctx in
            if paper {
                UIColor(white: 0.95, alpha: 1).setFill()
                ctx.fill(CGRect(origin: .zero, size: ctx.format.bounds.size))
            }
            for place in places {
                let r = place.rect.offsetBy(dx: -box.minX, dy: -box.minY)
                pictures[place.role]?.draw(in: CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k))
            }
            guard marked, pictures[.upper] != nil, pictures[.lower] != nil else { return }
            let door = hanging.door.offsetBy(dx: -box.minX, dy: -box.minY)
            let mark = ExportMark.size(within: door.width * k * 0.6, tall: max(box.width, box.height) * k * 0.03)
            let rect = CGRect(x: door.midX * k - mark.width / 2, y: door.maxY * k - mark.height, width: mark.width, height: mark.height)
            if paper { ExportMark.draw(.paper(lightness: 1), in: rect) } else { ExportMark.drawPlain(in: rect, ctx.cgContext) }
        }
    }
}

/// 分享 for a couplet: which sheets, and whether each goes as its own picture or all hung
/// together in one.
struct CoupletSharePanel: View {
    @EnvironmentObject private var store: ArtworkStore
    let canvas: CanvasController
    /// The sheet on the desk.
    let current: Artwork

    @AppStorage("shareHideGuides") private var hideGuides = false
    @AppStorage("shareHidePaper") private var hidePaper = false
    @AppStorage("coupletShareTogether") private var together = true
    @ExportMarked private var marked
    @State private var chosen: Set<CoupletRole> = Set(CoupletRole.allCases)
    @State private var working = false
    @State private var failed = false
    @State private var anchor = ShareAnchor.Box()
    @State private var preview: UIImage?
    /// The sheets as the preview has them, drawn once for every way they are asked for.
    @State private var drawn: [Look: [CoupletRole: UIImage]] = [:]

    private struct Look: Hashable { var guides, paper: Bool }

    private var spec: CoupletSpec { current.couplet?.spec ?? CoupletSpec() }
    private var sheets: [Artwork] { store.members(of: current) }

    var body: some View {
        SharePage(preview: preview, clear: hidePaper, working: working, failed: failed, anchor: anchor, share: share) {
            ShareCard {
                HStack(spacing: 8) {
                    ShareSwitch("网格线", icon: .guideCell, on: Binding(get: { !hideGuides }, set: { hideGuides = !$0 }))
                        .frame(width: 56, height: 56)
                    ShareSwitch("背景", icon: .paper, on: Binding(get: { !hidePaper }, set: { hidePaper = !$0 }))
                        .frame(width: 56, height: 56)
                }
                ExportMarkRow()
            }
            ShareCard {
                Picker("导出方式", selection: $together) {
                    Text("拼成一张").tag(true)
                    Text("分张导出").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                HStack(spacing: 8) {
                    ForEach([CoupletRole.banner, .upper, .lower], id: \.self) { role in
                        let on = chosen.contains(role)
                        Button {
                            if on { if chosen.count > 1 { chosen.remove(role) } } else { chosen.insert(role) }
                        } label: {
                            HStack(spacing: 5) {
                                IconView(on ? .checkCircleFill : .circle, size: 16)
                                Text(verbatim: role.localizedName)
                            }
                                .font(.system(size: 13, weight: on ? .semibold : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .padding(.horizontal, 3)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(Color.primary.opacity(on ? 0.1 : 0.04), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
        .onAppear(perform: refresh)
        .onChanged(of: hideGuides) { _ in refresh() }
        .onChanged(of: hidePaper) { _ in refresh() }
        .onChanged(of: together) { _ in refresh() }
        .onChanged(of: marked) { _ in refresh() }
        .onChanged(of: chosen) { _ in refresh() }
    }

    private func refresh() {
        let look = Look(guides: !hideGuides, paper: !hidePaper)
        var sizes: [CoupletRole: CGSize] = [:], pictures = drawn[look] ?? [:]
        for sheet in sheets {
            guard let role = sheet.couplet?.role else { continue }
            sizes[role] = CGSize(width: sheet.widthCM, height: sheet.heightCM)
            guard pictures[role] == nil else { continue }
            pictures[role] = sheet.id == current.id
                ? canvas.picture(guides: look.guides, paper: look.paper, cast: true, maxSide: 900)
                : CoupletPictures.picture(sheet, store: store, guides: look.guides, paper: look.paper, maxSide: 900)
        }
        drawn[look] = pictures
        // Each for itself, they are shown where they hang, with nothing drawn behind them.
        var hung = pictures.filter { chosen.contains($0.key) }
        if marked { hung = signed(hung, paper: look.paper) }
        preview = CoupletPictures.hanging(hung, spec: spec, sizes: sizes, paper: look.paper && together, marked: marked && together, maxSide: 1400)
    }

    /// The sheets with 水印 on them: each on its own, or the last of those hung together, where the
    /// doorway does not have it.
    private func signed(_ pictures: [CoupletRole: UIImage], paper: Bool) -> [CoupletRole: UIImage] {
        var signed = pictures
        if together, pictures[.upper] != nil, pictures[.lower] != nil { return pictures }
        let last = [CoupletRole.lower, .upper, .banner].first { pictures[$0] != nil }
        for sheet in sheets {
            guard let role = sheet.couplet?.role, !together || role == last, let picture = pictures[role] else { continue }
            signed[role] = ExportMark.signed(picture, ExportMark.Sheet(sheet), clear: !paper)
        }
        return signed
    }

    private func share() {
        failed = false
        working = true
        let guides = !hideGuides, paper = !hidePaper, together = together, marked = marked, title = current.title
        let roles = [CoupletRole.banner, .upper, .lower].filter(chosen.contains)
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            var pictures: [CoupletRole: UIImage] = [:]
            var sizes: [CoupletRole: CGSize] = [:]
            for sheet in sheets {
                guard let role = sheet.couplet?.role else { continue }
                sizes[role] = CGSize(width: sheet.widthCM, height: sheet.heightCM)
                guard roles.contains(role) else { continue }
                pictures[role] = sheet.id == current.id
                    ? canvas.picture(guides: guides, paper: paper, cast: true)
                    : CoupletPictures.picture(sheet, store: store, guides: guides, paper: paper, maxSide: 6000)
                await Task.yield()
            }
            var files: [(String, UIImage)] = []
            if marked { pictures = signed(pictures, paper: paper) }
            if together {
                if let image = CoupletPictures.hanging(pictures, spec: spec, sizes: sizes, paper: paper, marked: marked, maxSide: 6000) {
                    files.append((title, image))
                }
            } else {
                for role in roles { if let image = pictures[role] { files.append(("\(title) \(role.localizedName)", image)) } }
            }
            let urls = await Task.detached(priority: .userInitiated) { () -> [URL] in
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                return files.compactMap { name, image in
                    let name = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
                    let url = dir.appendingPathComponent((name.isEmpty ? "翰墨" : name) + ".png")
                    guard let data = image.pngData(), (try? data.write(to: url, options: .atomic)) != nil else { return nil }
                    return url
                }
            }.value
            working = false
            if urls.isEmpty || urls.count < files.count || files.isEmpty {
                failed = true
                ReviewPrompt.trouble()
            } else {
                anchor.present(urls)
            }
        }
    }
}
