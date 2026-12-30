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

/// Count full objects at the current size. If the collection overflows,
/// leave the leading part of the next stone visible, including the carving.
/// Only the column spacing changes. The art keeps its original aspect.
struct ToolRowLayout {
    let height, brushWidth, sealWidth, margin, sealAnchor: CGFloat

    init(size: CGSize, brushes: Int, seals: Int) {
        let width = max(1, size.width)
        height = max(100, min(size.height * 0.64, size.height - 136, width * 1.4))
        let pad = max(12, min(44, width * 0.044))
        sealWidth = max(68, height * 0.46 * 0.5625 + 12)
        let count = CGFloat(max(1, brushes))
        let normal = max(64, height * 0.20)
        let row = normal * count + sealWidth * CGFloat(seals)
        if row + 2 * pad <= width || seals == 0 {
            margin = max(pad, (width - row) / 2)
            brushWidth = normal
            sealAnchor = 0.5
        } else {
            // At the edge, 40% of the last cell shows. The image itself has
            // transparent margins, so about a third of the stone is visible.
            let visible: CGFloat = 0.40
            let whole = max(0, min(CGFloat(seals - 1), ((width - pad - count * normal) / sealWidth - visible).rounded()))
            margin = pad
            brushWidth = max(48, (width - pad - (whole + visible) * sealWidth) / count)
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
        ZStack {
            Color(white: 0.055).ignoresSafeArea().opacity(onShelf ? 1 : 0)
            collection
                .allowsHitTesting(onShelf && selection == nil)
                .accessibilityElement(children: .contain)
                .accessibilityHidden(selection != nil)
            if let tool = selection {
                ToolEditor(kind: tool, origin: origin, space: space, onReady: {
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

    private var collection: some View {
        GeometryReader { geo in
            let brushes = BrushKind.presets
            let seals = Seal.builtIn + shelf.made
            let tools = brushes.map(StudioItem.brush) + seals.map(StudioItem.seal)
            let row = ToolRowLayout(size: geo.size, brushes: brushes.count, seals: seals.count)
            ZStack(alignment: .topLeading) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .bottom, spacing: 0) {
                            ForEach(tools) { item in
                                portrait(item, height: row.height * item.displayHeight,
                                         width: item.isSeal ? row.sealWidth : row.brushWidth)
                                    .id(item.id)
                            }
                        }
                        .padding(.horizontal, row.margin)
                    }
                    .scrollClipDisabled()
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDisabled(selection != nil)
                    .frame(height: row.height + 48)
                    .frame(maxHeight: .infinity)
                    .onAppear {
                        guard !onShelf else { return }
                        if initial.isSeal {
                            reader.scrollTo(initial.id, anchor: UnitPoint(x: row.sealAnchor, y: 0.5))
                        }
                        withAnimation(motion) { onShelf = true }
                    }
                    .onChanged(of: geo.size) { _ in
                        if let selection { reader.scrollTo(selection.id, anchor: .center) }
                    }
                }
                HStack {
                    Button(action: putAway) {
                        Image(uiImage: IconStore.flat(.xmark, size: 22, scale: scale))
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .accessibilityLabel("关闭")
                    .accessibilityIdentifier("studio.close")
                    .accessibilityAction(.escape, putAway)
                    Spacer()
                    Text("笔与印").font(.system(size: 18, weight: .semibold, design: .serif))
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 8)
                .opacity(onShelf ? 1 : 0)
            }
        }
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
