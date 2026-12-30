import SwiftUI

struct StudioButton: View {
    let title: LocalizedStringKey
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                IconView(.pencil, size: 20)
                Text(title).font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text(name).font(.system(size: 14, design: .serif)).foregroundStyle(.secondary).lineLimit(1)
                IconView(.chevronRight, size: 16)
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The selected tool on the actual desk, including the offset of the dock. Read
/// its anchor only while presenting the gallery, never on the writing path.
struct DeskToolAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Frames in the gallery's coordinate space. The system already takes the bars
/// out of the proposal. Only a fold actually crossing this window divides it.
struct StudioLayout: Equatable {
    let primary: CGRect
    let secondary: CGRect?
    var bounds: CGRect { primary.union(secondary ?? .null) }
    var stacked: Bool { secondary.map { $0.minY >= primary.maxY } ?? false }

    /// One clear rectangle for the default direction and the zoom stops.
    var picture: CGRect {
        let top: CGFloat = 60, bottom: CGFloat = secondary == nil ? 136 : 16
        return CGRect(x: primary.minX + 16, y: primary.minY + top,
                      width: max(1, primary.width - 32), height: max(1, primary.height - top - bottom))
    }

    /// In laptop position the useful long dimension is the diagonal above
    /// the fold. Only opening and resetting the editor choose this angle.
    func home(for item: StudioItem) -> ToolModel.Camera {
        if item.isSeal { return .init(pitch: 0.31, yaw: 0.56) }
        var pose = ToolModel.Camera()
        if stacked {
            pose.turn(dx: 0, dy: 0, twist: -atan2(picture.width, picture.height))
        }
        return pose
    }

    /// As in the trial and share pages, leave a short, wide display's full
    /// height for the picture. The shelf still gets a single continuous row.
    func editor(onPhone: Bool) -> Self {
        guard secondary == nil, onPhone, primary.width >= 600, primary.width > primary.height else { return self }
        let side = min(400, max(300, primary.width * 0.36))
        let (tools, picture) = primary.divided(atDistance: side, from: .maxXEdge)
        return Self(primary: picture, secondary: tools)
    }

    private init(primary: CGRect, secondary: CGRect) {
        self.primary = primary
        self.secondary = secondary
    }

    /// The normal close-up bleeds under the top and bottom system areas.
    /// Keep a divided viewport within the preview side, including on a turn.
    func viewport(size: CGSize, insets: EdgeInsets) -> CGRect {
        guard primary.minY == 0, primary.maxY == size.height else { return primary }
        return CGRect(x: primary.minX, y: primary.minY - insets.top, width: primary.width,
                      height: primary.height + insets.top + insets.bottom)
    }

    init(_ geo: GeometryProxy) {
        if #available(iOS 27.1, *) {
            self.init(size: geo.size,
                      fold: geo.reservedRegions(kind: .division).first?.frame,
                      camera: geo.reservedRegions(kind: .occlusion).first?.frame)
        } else {
            self.init(size: geo.size)
        }
    }

    init(size: CGSize, fold: CGRect? = nil, camera: CGRect? = nil) {
        var area = CGRect(origin: .zero, size: size)
        // An active camera may intrude on a custom button at either end of the bar.
        if let camera, !area.intersection(camera).isEmpty {
            let edges: [(CGRectEdge, CGFloat)] = [
                (.minXEdge, camera.maxX), (.maxXEdge, size.width - camera.minX),
                (.minYEdge, camera.maxY), (.maxYEdge, size.height - camera.minY)
            ]
            if let (edge, depth) = edges.min(by: { $0.1 < $1.1 }) {
                area = area.divided(atDistance: depth, from: edge).remainder
            }
        }
        guard let fold, !area.intersection(fold).isEmpty else {
            primary = area
            secondary = nil
            return
        }
        let upright = fold.width > fold.height
        let gap = max(Device.creaseGap, (upright ? fold.height : fold.width) / 2)
        let before = area.divided(atDistance: max(0, (upright ? fold.midY - area.minY : fold.midX - area.minX) - gap),
                                  from: upright ? .minYEdge : .minXEdge).slice
        let after = area.divided(atDistance: max(0, (upright ? area.maxY - fold.midY : area.maxX - fold.midX) - gap),
                                 from: upright ? .maxYEdge : .maxXEdge).slice
        // In a resized window the fold may only graze an edge. Keep the two
        // rows together if one side is too small for the editing controls.
        if min(before.width, after.width) < 280 || min(before.height, after.height) < 240 {
            primary = before.width * before.height >= after.width * after.height ? before : after
            secondary = nil
        } else {
            primary = before
            secondary = after
        }
    }
}

/// Count full objects at the current size. If the collection overflows,
/// leave the leading part of the next stone visible, including the carving.
/// Only the column spacing changes. The art keeps its original aspect.
struct ToolRowLayout {
    let height, brushWidth, sealWidth, margin, sealAnchor: CGFloat

    init(size: CGSize, brushes: Int, seals: Int) {
        let width = max(1, size.width)
        // A row of seals on its own has no long brush to line up with.
        height = brushes == 0 ? min(width, size.height)
            : max(100, min(size.height * 0.64, size.height - 136, width * 1.4))
        let pad = max(12, min(44, width * 0.044))
        let stone = max(68, height * 0.46 * 0.5625 + (brushes == 0 ? 0 : 12))
        let count = CGFloat(brushes)
        let normal = seals == 0 ? max(64, min((width - 2 * pad) / max(1, count), height * 0.36))
            : max(64, height * 0.20)
        let row = normal * count + stone * CGFloat(seals)
        if row + 2 * pad <= width || seals == 0 {
            sealWidth = stone
            margin = max(pad, (width - row) / 2)
            brushWidth = normal
            sealAnchor = 0.5
        } else {
            // At the edge, 40% of the last cell shows. The image itself has
            // transparent margins, so about a third of the stone is visible.
            let visible: CGFloat = 0.40
            let slots = (width - pad - count * normal) / stone - visible
            let whole = max(0, min(CGFloat(seals - 1), slots.rounded(brushes == 0 ? .down : .toNearestOrAwayFromZero)))
            sealWidth = brushes == 0 ? (width - pad) / (whole + visible) : stone
            margin = pad
            brushWidth = brushes == 0 ? 0 : max(48, (width - pad - (whole + visible) * sealWidth) / count)
            // Entering from a seal should give the same cue around the selected seal.
            let after = (width / (2 * sealWidth) + 0.5 - visible).rounded()
            sealAnchor = min(1, max(0, (width - (after + visible) * sealWidth) / max(1, width - sealWidth)))
        }
    }
}


struct ToolGallery: View {
    let initial: StudioItem
    let dock: CGRect?
    let close: () -> Void
    @ObservedObject private var shelf = SealShelf.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.displayScale) private var scale
    @Namespace private var space
    @State private var selection: StudioItem?
    @State private var origin: CGRect = .zero
    @State private var onShelf = false
    @State private var lifted = false

    private var motion: Animation {
        reduced ? .easeOut(duration: 0.14) : .interpolatingSpring(stiffness: 300, damping: 35)
    }

    var body: some View {
        GeometryReader { geo in
            let layout = StudioLayout(geo)
            ZStack(alignment: .topLeading) {
                Color(white: 0.055).ignoresSafeArea().opacity(onShelf ? 1 : 0)
                collection(layout)
                    .allowsHitTesting(onShelf && selection == nil)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(selection != nil)
                if let tool = selection {
                    // Keep the editor mounted across folds. In particular, do not
                    // restart a photo import or re-read the last saved finish.
                    ToolEditor(kind: tool, layout: layout, origin: origin, onReady: {
                        lifted = true
                    }, onExit: {
                        lifted = false
                        selection = nil
                    })
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .transition(.identity)
                }
            }
            .coordinateSpace(name: space)
        }
        .environment(\.colorScheme, .dark)
        .persistentSystemOverlays(.hidden)
    }

    private func putAway() {
        guard onShelf, selection == nil else { return }
        withAnimation(motion, completionCriteria: .removed) {
            onShelf = false
        } completion: {
            close()
        }
    }

    private func collection(_ layout: StudioLayout) -> some View {
        let brushes = BrushKind.presets.map(StudioItem.brush)
        let seals = (Seal.builtIn + shelf.made).map(StudioItem.seal)
        let split = layout.secondary != nil
        return ZStack(alignment: .topLeading) {
            rack(brushes, split ? [] : seals, in: layout.primary, split: split)
            if let other = layout.secondary {
                rack([], seals, in: other, split: true)
            }
        }
        .onAppear {
            guard !onShelf else { return }
            withAnimation(motion) { onShelf = true }
        }
    }

    private func rack(_ brushes: [StudioItem], _ seals: [StudioItem], in area: CGRect, split: Bool) -> some View {
        let row = ToolRowLayout(size: area.size, brushes: brushes.count, seals: seals.count)
        let title: LocalizedStringKey = brushes.isEmpty ? "印章" : seals.isEmpty ? "毛笔" : "笔与印"
        return ZStack(alignment: .top) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .bottom, spacing: 0) {
                        ForEach(brushes + seals) { item in
                            portrait(item, height: row.height * item.displayHeight,
                                     width: item.isSeal ? row.sealWidth : row.brushWidth)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, row.margin)
                }
                .scrollClipDisabled(!split)
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(selection != nil)
                .frame(height: row.height * (brushes.isEmpty ? 0.46 : 1) + 48)
                .frame(maxHeight: .infinity)
                .onChange(of: area, initial: true) { _, _ in
                    let target = selection ?? initial
                    guard target.isSeal ? !seals.isEmpty : !brushes.isEmpty else { return }
                    if selection != nil || target.isSeal {
                        reader.scrollTo(target.id, anchor: UnitPoint(x: target.isSeal ? row.sealAnchor : 0.5, y: 0.5))
                    }
                }
            }
            Text(title).font(.system(size: 18, weight: .semibold, design: .serif))
                .frame(height: 44).padding(.top, 8)
                .opacity(onShelf ? 1 : 0)
        }
        .overlay(alignment: .topLeading) {
            if !brushes.isEmpty {
                Button(action: putAway) {
                    Image(uiImage: IconStore.flat(.xmark, size: 22, scale: scale))
                        .frame(width: 44, height: 44).contentShape(Circle())
                }
                .accessibilityLabel("关闭")
                .accessibilityIdentifier("studio.close")
                .accessibilityAction(.escape, putAway)
                .buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 8)
                .opacity(onShelf ? 1 : 0)
            }
        }
        .frame(width: area.width, height: area.height)
        .position(x: area.midX, y: area.midY)
    }

    @ObservedObject private var library = ToolPictures.shared

    private func portrait(_ tool: StudioItem, height: CGFloat, width: CGFloat) -> some View {
        let selected = tool.id == selection?.id
        let source = tool.id == initial.id && !reduced ? dock : nil
        let visible = onShelf || source != nil
        return GeometryReader { item in
            let rect = item.frame(in: .named(space))
            let frame = CGRect(origin: rect.origin, size: CGSize(width: width, height: height))
            Button {
                guard selection == nil, onShelf else { return }
                origin = frame
                selection = tool
            } label: {
                VStack(spacing: 16) {
                    ZStack {
                        if let image = library.previews[tool.id]?.gallery ?? tool.stockImage {
                            Image(uiImage: image).resizable().interpolation(.high)
                                .frame(width: height * image.size.width / max(1, image.size.height), height: height)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: width, height: height)
                    .modifier(FromDesk(frame: frame, dock: onShelf ? nil : source, seal: tool.isSeal))
                    .opacity(visible && !(selected && lifted) ? 1 : 0)
                    Text(tool.title).font(.system(size: 14, design: .serif)).foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(width: width, height: 20)
                        .opacity(onShelf ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(tool.title))
            .accessibilityIdentifier("studio." + tool.id)
            .onGeometryChange(for: CGRect?.self) { proxy in
                selected ? CGRect(origin: proxy.frame(in: .named(space)).origin, size: frame.size) : nil
            } action: {
                if let rect = $0, selected { origin = rect }
            }
        }
        .frame(width: width, height: height + 36)
        .task(id: tool.id) { await library.load(tool) }
    }
}

/// Turn around the end that actually shows above the rim, where the tip or
/// the foot of the seal lies. Moving the item's artwork leaves its slot intact.
private struct FromDesk: ViewModifier {
    let frame: CGRect
    let dock: CGRect?
    let seal: Bool

    func body(content: Content) -> some View {
        let anchor: UnitPoint = seal ? .bottom : .top
        let scale = dock.map { min(1, $0.width * (seal ? 0.84 : 2) / max(frame.height, 1)) } ?? 1
        let dx = dock.map { $0.minX - frame.midX } ?? 0
        let dy = dock.map { $0.midY - (seal ? frame.maxY : frame.minY) } ?? 0
        content.scaleEffect(scale, anchor: anchor)
            .rotationEffect(.degrees(dock == nil ? 0 : (seal ? 90 : -90)), anchor: anchor)
            .offset(x: dx, y: dy)
    }
}

extension StudioItem {
    var displayHeight: CGFloat {
        switch self {
        case .brush(let brush):
            switch brush.id {
            case "xiaokai": 0.82
            case "zhongkai": 0.92
            case "dou": 0.79
            default: 1
            }
        case .seal: 0.46
        }
    }

    @MainActor var stockImage: UIImage? {
        let name: String
        switch self {
        case .brush: name = id
        case .seal(let seal):
            guard let face = SealFaces.picture(seal) else { return nil }
            name = face.size.width < 0.75 * face.size.height ? "tall" : "square"
        }
        return UIImage(named: "BrushModels/gallery-\(name).png")
    }
}
