import PhotosUI
import SwiftUI

/// A draft lives only for this presentation. Going back or a failed save never
/// changes the picture on the rest, the active brush or the load of ink in its hairs.
struct ToolEditor: View {
    let kind: StudioItem
    @Namespace private var tabs
    @State private var section = Section.material
    private var home: ToolModel.Camera {
        kind.isSeal ? .init(pitch: 0.31, yaw: 0.56) : .init()
    }
    let origin: CGRect
    let space: Namespace.ID
    let onReady: () -> Void
    let onExit: () -> Void
    @State private var started = false
    @State private var leaving = false
    @State private var progress: CGFloat = 0
    @GestureState private var pulling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var scale
    @State private var model: ToolModel?
    @State private var finish = ToolFinish()
    @State private var revision = 0
    @State private var photo: CGImage?
    @State private var photoTint: Color?
    @State private var texture: MTLTexture?
    @State private var camera = ToolModel.Camera()
    @State private var placing = false
    @State private var pickingPhoto = false
    @State private var options = false
    @State private var pickingFile = false
    @State private var selection: PhotosPickerItem?
    @State private var reading = false
    @State private var saving = false
    @State private var initial = ToolFinish()
    @State private var initialTexture: MTLTexture?
    @State private var replacedPhoto = false
    @State private var problem: LocalizedStringKey?
    @State private var request: Task<Void, Never>?
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        GeometryReader { geo in content(geo) }
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled(saving)
        .persistentSystemOverlays(.hidden)
        .task {
            guard model == nil else { return }
            camera = home
            await prepare()
            // A drawable may be unavailable in the background. Keep the
            // controls reachable even if the device cannot present a frame.
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled, model != nil { begin() }
        }
        .onChanged(of: pulling) { active in
            if !active && started && !leaving && progress < 1 {
                withAnimation(motion) { progress = 1 }
            }
        }
        .onDisappear { if !pickingFile && !pickingPhoto { request?.cancel() } }
        .photosPicker(isPresented: $pickingPhoto, selection: $selection, matching: .images)
        .onChanged(of: selection) { item in
            guard let item else { return }
            selection = nil
            take { try await item.loadTransferable(type: Data.self) }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result {
                take {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url, options: .mappedIfSafe)
                }
            } else if case .failure = result { problem = "这张图片读不出来，换一张试试。" }
        }
    }

    // One mounted viewport on both legs of the transition. The first live
    // frame coincides with the shelf photograph. Release it only after landing.
    private var motion: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .interpolatingSpring(stiffness: 300, damping: 35)
    }

    private func begin() {
        guard !started, !leaving else { return }
        started = true
        onReady()
        withAnimation(motion) { progress = 1 }
    }

    private func leave(saved: Bool = false) {
        guard !leaving, saved || !saving else { return }
        leaving = true
        request?.cancel()
        if !started { onExit(); return }
        if !saved, finish != initial || texture !== initialTexture {
            changeFinish {
                finish = initial
                texture = initialTexture
            }
        }
        withAnimation(motion, completionCriteria: .removed) {
            progress = 0
        } completion: {
            onExit()
        }
    }

    /// Only the leading edge navigates. Across the rest of the glass a
    /// horizontal gesture belongs entirely to the object, even at high zoom.
    private func backGesture(width: CGFloat) -> some Gesture {
        let reach = min(width * 0.72, 360)
        return DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($pulling) { _, state, _ in state = true }
            .onChanged { drag in
                guard started, !leaving, !saving, !reading, pinch == 1 else { return }
                progress = 1 - min(1, max(0, drag.translation.width / max(1, reach)))
            }
            .onEnded { drag in
                guard !leaving, progress < 1 else { return }
                if progress < 0.55 || drag.predictedEndTranslation.width > reach * 0.62 {
                    leave()
                } else {
                    withAnimation(motion) { progress = 1 }
                }
            }
    }


    /// The view and the finish have separate state. Looking at the back must never
    /// change the way the saved brush lies on its rest.
    private func content(_ geo: GeometryProxy) -> some View {
        let fullHeight = max(1, geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
        let top = geo.safeAreaInsets.top + 60
        let bottom = geo.safeAreaInsets.bottom + 136
        let usable = max(0.12, (fullHeight - top - bottom) / fullHeight)
        let lower = model?.minimum(usable) ?? 0.2
        let start = camera.zoom == 0 ? lower : max(lower, camera.zoom)
        let zoom = min(2, max(lower, start * (reading || saving ? 1 : pinch)))
        let centered = (fullHeight + top - bottom) / (2 * fullHeight)
        let shown = ToolModel.Camera(zoom: zoom, pitch: camera.pitch,
                                      usable: usable, center: centered, yaw: camera.yaw)
        let reveal: CGFloat = model == nil && problem != nil ? 1 : progress
        return ZStack {
            LinearGradient(stops: [.init(color: .black, location: 0.24),
                                   .init(color: tint.opacity(0.045), location: 0.55),
                                   .init(color: tint.opacity(0.21), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .background(.black).ignoresSafeArea()
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.26), value: tint)
                .opacity(reveal)
            if let model {
                stage(model, shown, lower: lower)
                    .ignoresSafeArea().disabled(!started || reading || saving || leaving)
            } else if problem != nil {
                Button("重试") { Task { await prepare() } }
            }
            VStack(spacing: 0) {
                HStack {
                    Button { leave() } label: { glyph(.chevronLeft) }
                        .accessibilityLabel("取消")
                        .accessibilityAction(.escape) { leave() }
                        .disabled(saving)
                    Spacer()
                    Text(kind.title).lineLimit(1).font(.system(size: 18, weight: .semibold, design: .serif))
                    Spacer()
                    Button(action: save) {
                        ZStack {
                            Circle().fill(.white)
                            if saving || reading {
                                ProgressView().tint(.black)
                            } else {
                                glyph(.checkmark).foregroundStyle(.black)
                            }
                        }.frame(width: 44, height: 44)
                    }
                    .disabled(model == nil || reading || saving)
                    .accessibilityLabel("完成")
                }
                .padding(.horizontal, 16).padding(.top, 8)
                .offset(y: reduceMotion ? 0 : -12 * (1 - reveal))
                Spacer(minLength: 4)
                if let problem {
                    Text(problem).font(.footnote).multilineTextAlignment(.center)
                        .padding(12).background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 16))
                        .padding(.horizontal, 16).padding(.bottom, 8)
                }
                if model != nil {
                    tools(zoom, lower: lower).disabled(reading || saving).padding(.bottom, 12)
                        .offset(y: reduceMotion ? 0 : 30 * (1 - reveal))
                }
            }
            .buttonStyle(.plain)
            .opacity(reveal)
            .allowsHitTesting(!leaving && reveal == 1)
            .accessibilityHidden(leaving || reveal == 0)
        }
        .overlay(alignment: .leading) {
            if !reduceMotion {
                Color.clear.frame(width: 24).contentShape(Rectangle())
                    .gesture(backGesture(width: geo.size.width))
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
        .contentShape(Rectangle())
        // The fingers can straddle the moving model, the dark surround and the controls.
        // Recognise this pinch across the presentation, not in the narrow Metal strip.
        .simultaneousGesture(MagnifyGesture()
            .updating($pinch) { move, zoom, _ in zoom = move.magnification }
            .onEnded { move in
                guard started && !pulling && !leaving && !reading && !saving else { return }
                let zoom = max(lower, camera.zoom) * move.magnification
                camera.zoom = zoom <= lower ? 0 : min(2, zoom)
            })
    }

    private func stage(_ model: ToolModel, _ cameraNow: ToolModel.Camera, lower: CGFloat) -> some View {
        GeometryReader { geo in
            let height = geo.size.height
            let region = geo.frame(in: .named(space))
            let source = ToolModel.Source(center: (origin.midY - region.minY) / max(1, height),
                                          height: origin.height / max(1, height))
            let amount = reduceMotion ? 1 : progress
            let pose = ToolModel.Pose(finish: finish, photo: texture, camera: cameraNow,
                                      source: source, progress: amount)
            ToolViewport(model: model, pose: pose, revision: revision, onReady: begin)
                .frame(width: min(geo.size.width, ceil(height * (kind.isSeal ? 0.94 : 0.27))), height: height)
                .offset(x: (origin.midX - region.midX) * (1 - amount))
                .opacity(reduceMotion ? progress : 1)
                .frame(maxWidth: .infinity)
                .overlay {
                    TurnSurface { delta in
                        guard pinch == 1, !pulling, !leaving, started, !reading, !saving else { return }
                        camera.yaw = (camera.yaw + delta.x / 84).remainder(dividingBy: 2 * .pi)
                        camera.pitch = min(.pi / 2, max(-.pi / 2, camera.pitch + delta.y / 125))
                    }
                }
                .onTapGesture(count: 2) { changeView(lower) }
                .accessibilityElement()
                .accessibilityLabel(Text(kind.title))
                .accessibilityValue(Text(verbatim: "\(Int((cameraNow.zoom * 100).rounded()))%"))
                .accessibilityAdjustableAction { way in camera.yaw += way == .increment ? .pi / 8 : -.pi / 8 }
                .accessibilityAction(named: kind.isSeal ? "印钮" : "查看笔尖") { camera.pitch = .pi / 2 }
                .accessibilityAction(named: kind.isSeal ? "印面" : "查看笔尾") { camera.pitch = -.pi / 2 }
        }
    }

    private func changeView(_ lower: CGFloat) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0)) {
            camera = camera.zoom <= lower ? home : .init(zoom: 0, pitch: 0, yaw: kind.isSeal ? 0.56 : 0)
        }
    }

    private func glyph(_ icon: Icon) -> some View {
        Image(uiImage: IconStore.flat(icon, size: 22, scale: scale))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func changeFinish(_ apply: () -> Void) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.19)) {
            apply()
            revision += 1
        }
    }

    private var picker: some View {
        Button { options = true } label: { glyph(.photo) }
            .accessibilityLabel(photo == nil ? "图片" : "换一张图片")
            .confirmationDialog("图片", isPresented: $options, titleVisibility: .hidden) {
                Button("从相册选择") { pickingPhoto = true }
                Button("从文件选择") { pickingFile = true }
                if photo != nil {
                    Button("放回正中") { finish.zoom = 1; finish.shift = 0 }
                    Button("移除贴图", role: .destructive) {
                        changeFinish {
                            photo = nil
                            photoTint = nil
                            texture = nil
                            finish.zoom = 1
                            finish.shift = 0
                            problem = nil
                        }
                    }
                }
            }
    }

    private enum Section: String, CaseIterable {
        case material = "材质", photo = "贴图", view = "视角"
    }

    private var tint: Color {
        if let photoTint { return photoTint }
        switch finish.material {
        case .original:
            if case .brush(let brush) = kind { return brush.handle.color }
            return Color(red: 0.60, green: 0.61, blue: 0.48)
        case .rosewood: return Color(red: 0.78, green: 0.32, blue: 0.15)
        case .jade: return Color(red: 0.38, green: 0.79, blue: 0.65)
        case .lacquer: return Color(red: 0.32, green: 0.25, blue: 0.17)
        case .silver: return Color(red: 0.71, green: 0.76, blue: 0.82)
        }
    }

    private var control: Color { Color(white: 0.145) }

    private func tools(_ zoom: CGFloat, lower: CGFloat) -> some View {
        VStack(spacing: 8) {
            Group {
                switch section {
                case .material:
                    HStack(spacing: 4) {
                        ForEach(ToolFinish.Material.allCases, id: \.self) { material in swatch(material) }
                    }
                case .photo:
                    photoTools
                case .view:
                    HStack(spacing: 8) {
                        Button { changeView(lower) } label: {
                            Text(verbatim: "\(Int((zoom * 100).rounded()))%")
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .contentTransition(.numericText(value: zoom * 100))
                                .frame(width: 56, height: 44).contentShape(Capsule())
                        }.accessibilityLabel(zoom <= lower ? "查看细节" : "查看全貌")
                        PanelSlider(title: nil, value: Binding(get: { zoom }, set: { camera.zoom = $0 <= lower ? 0 : $0 }),
                                    range: lower...2, reading: "\(Int((zoom * 100).rounded()))%", named: "视角")
                            .frame(maxWidth: 144, minHeight: 44)
                        Button { withAnimation(reduceMotion ? nil : .spring(duration: 0.32)) { camera = home } } label: {
                            glyph(.restore)
                        }.accessibilityLabel("放回正中")
                    }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(control, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 0.5))

            HStack(spacing: 0) {
                ForEach(Section.allCases, id: \.self) { tab in
                    let chosen = section == tab
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.24, bounce: 0)) { section = tab }
                    } label: {
                        Text(localized(tab.rawValue)).font(.system(size: 14, weight: chosen ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(chosen ? 1 : 0.68))
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background {
                                if chosen {
                                    Capsule().fill(.white.opacity(0.15))
                                        .matchedGeometryEffect(id: "selected", in: tabs)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(4).background(control, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 0.5))
        }
        .frame(maxWidth: 312)
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var photoTools: some View {
        HStack(spacing: 4) {
            if photo == nil {
                Button { pickingPhoto = true } label: {
                    Label("从相册选择", icon: .photo, size: 20).frame(maxWidth: .infinity, minHeight: 44)
                }
                Button { pickingFile = true } label: {
                    Label("从文件选择", icon: .folder, size: 20).frame(maxWidth: .infinity, minHeight: 44)
                }
            } else {
                picker
                Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { placing.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text(placing ? "位置" : "大小")
                        IconView(.swap, size: 16)
                    }.frame(minWidth: 56, minHeight: 44)
                }
                PanelSlider(title: nil, value: placing ? $finish.shift : $finish.zoom,
                            range: placing ? -1...1 : ToolFinish.zoomRange,
                            named: placing ? "贴图位置" : "贴图大小", origin: placing ? 0 : nil)
                    .id(placing).frame(maxWidth: 156, minHeight: 44).padding(.trailing, 12)
            }
        }
        .font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
    }

    private func swatch(_ material: ToolFinish.Material) -> some View {
        let selected = finish.material == material
        return Button {
            guard !selected else { return }
            changeFinish {
                finish.material = material
                problem = nil
            }
        } label: {
            Image(uiImage: model?.swatch(material) ?? UIImage())
                .resizable().scaledToFill().frame(width: 30, height: 30).clipShape(Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.13), lineWidth: 0.5))
                .padding(4)
                .overlay {
                    if selected {
                        Circle().strokeBorder(.white, lineWidth: 1.5)
                            .matchedGeometryEffect(id: "material", in: tabs)
                    }
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text(material.name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func prepare() async {
        problem = nil
        do {
            let brush = try await Task.detached(priority: .userInitiated) { [kind] in try ToolModel(kind) }.value
            do {
                let (saved, image) = try await ToolFinishStore.shared.read(kind)
                if let image {
                    texture = try await Task.detached(priority: .userInitiated) { try brush.texture(image) }.value
                }
                finish = saved
                initial = saved
                photo = image
                photoTint = image.flatMap(ToolFinish.tint)
                initialTexture = texture
            } catch {
                problem = "这张图片读不出来，换一张试试。"
            }
            model = brush
        } catch {
            problem = "图片生成失败，请再试一次。"
        }
    }

    private func take(_ data: @escaping @Sendable () async throws -> Data?) {
        guard let model, !reading, !saving, !leaving else { return }
        reading = true
        problem = nil
        request = Task {
            defer { reading = false }
            do {
                guard let bytes = try await data() else { throw ToolModel.Failure.image }
                try Task.checkCancellation()
                let (image, surface) = try await Task.detached(priority: .userInitiated) {
                    let picture = try ToolFinish.decode(bytes)
                    return (picture, try model.texture(picture))
                }.value
                try Task.checkCancellation()
                changeFinish {
                    finish = ToolFinish(material: finish.material)
                    placing = false
                    replacedPhoto = true
                    photo = image
                    photoTint = ToolFinish.tint(image)
                    texture = surface
                }
            } catch {
                if !Task.isCancelled { problem = "这张图片读不出来，换一张试试。" }
            }
        }
    }

    private func save() {
        guard let model, !reading, !saving, !leaving else { return }
        guard finish != initial || (initialTexture != nil) != (photo != nil) || (photo != nil && replacedPhoto) else { leave(saved: true); return }
        saving = true
        let pose = ToolModel.Pose(finish: finish, photo: texture)
        Task {
            do {
                let still = try await ToolFinishStore.shared.save(model, pose: pose, photo: photo)
                ToolPictures.shared.publish(still, for: kind)
                leave(saved: true)
            } catch {
                problem = "没能保存，请检查设备的存储空间"
                saving = false
            }
        }
    }
}

/// SwiftUI drag translations include the first finger of a pinch. Reserve a
/// single contact for orbiting so the camera never spins while zooming.
private struct TurnSurface: UIViewRepresentable {
    let turn: (CGPoint) -> Void

    final class Surface: UIView {
        var turn: ((CGPoint) -> Void)?
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            // A second contact can start over the control bar. Count the event's
            // contacts, not just the subset whose hit target is this surface.
            guard event?.allTouches?.count == 1, let touch = touches.first else { return }
            let at = touch.location(in: self), prev = touch.previousLocation(in: self)
            turn?(CGPoint(x: at.x - prev.x, y: at.y - prev.y))
        }
    }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.isMultipleTouchEnabled = true
        return surface
    }

    func updateUIView(_ view: Surface, context: Context) { view.turn = turn }
}
