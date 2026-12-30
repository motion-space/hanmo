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

/// The row stays mounted at its original scroll position while a tool is being edited.
/// Only the item that comes forward needs live geometry and a depth buffer.
struct ToolGallery: View {
    let initial: StudioItem
    @ObservedObject private var shelf = SealShelf.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.displayScale) private var scale
    @Namespace private var space
    @State private var anchor = UnitPoint.center
    @State private var selection: StudioItem?
    @State private var positioned = false
    @State private var expanded = false

    var body: some View {
        ZStack {
            collection
                .allowsHitTesting(selection == nil)
                .accessibilityHidden(selection != nil)
            if let tool = selection {
                ToolEditor(kind: tool, onExit: { present(nil) }, onReady: {
                    withAnimation(motion) { expanded = true }
                })
                .allowsHitTesting(expanded)
                .scaleEffect(expanded || reduced ? 1 : 0.32, anchor: anchor)
                .opacity(expanded ? 1 : 0)
                .transition(reduced ? .opacity : .scale(scale: 0.32, anchor: anchor).combined(with: .opacity))
                .zIndex(1)
            }
        }
        .coordinateSpace(name: space)
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
    }

    private var motion: Animation {
        reduced ? .easeOut(duration: 0.13) : .interpolatingSpring(stiffness: 300, damping: 35)
    }

    private func present(_ tool: StudioItem?) {
        if let tool {
            expanded = false
            selection = tool
        } else {
            withAnimation(motion) { selection = nil }
        }
    }

    var collection: some View {
        GeometryReader { geo in
            let height = max(100, min(geo.size.height * 0.64, geo.size.height - 136))
            let gap = max(8, min(36, geo.size.width * 0.032))
            let tools = BrushKind.presets.map(StudioItem.brush) + (Seal.builtIn + shelf.made).map(StudioItem.seal)
            ZStack(alignment: .topLeading) {
                Color(white: 0.055).ignoresSafeArea()
                // As on the reference's touch timeline, leave momentum and edge
                // resistance to the platform. Only a deliberate lift opens an item.
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .bottom, spacing: gap) {
                            ForEach(tools) { tool in
                                ToolPortrait(tool: tool, height: height)
                                    .accessibilityHidden(true)
                                    .overlay {
                                        GeometryReader { item in
                                            Button {
                                                let rect = item.frame(in: .named(space))
                                                anchor = UnitPoint(x: rect.midX / max(1, geo.size.width), y: rect.midY / max(1, geo.size.height))
                                                present(tool)
                                            } label: {
                                                Color.clear.contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(Text(tool.title))
                                            .accessibilityIdentifier("studio." + tool.id)
                                        }
                                    }
                                    .id(tool.id)
                            }
                        }
                        .padding(.horizontal, max(24, geo.size.width * 0.08))
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: height + 48)
                    .frame(maxHeight: .infinity)
                    .onAppear {
                        guard !positioned else { return }
                        positioned = true
                        reader.scrollTo(initial.id, anchor: .center)
                    }
                }
                HStack {
                    Button { dismiss() } label: {
                        Image(uiImage: IconStore.flat(.xmark, size: 22, scale: scale))
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .accessibilityLabel("关闭")
                    Spacer()
                    Text("笔与印").font(.system(size: 18, weight: .semibold, design: .serif))
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 8)
            }
        }
    }
}

struct ToolPortrait: View {
    let tool: StudioItem
    let height: CGFloat
    @ObservedObject private var library = ToolPictures.shared

    var body: some View {
        let h = height * tool.displayHeight
        let w = max(56, h * (tool.isSeal ? 0.56 : 0.1875))
        VStack(spacing: 16) {
            if let picture = library.previews[tool.id]?.gallery ?? tool.stockImage {
                Image(uiImage: picture).resizable().interpolation(.high).scaledToFit()
                    .frame(width: w, height: h, alignment: .bottom)
            }
            Text(tool.title).font(.system(size: 14, design: .serif)).foregroundStyle(.white.opacity(0.82))
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: w, height: 20)
        }
        .task(id: tool.id) { await library.load(tool) }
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
