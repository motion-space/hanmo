import PhotosUI
import SwiftUI

/// A draft lives only for this presentation. Going back or a failed save never
/// changes the picture on the rest, the active brush or the load of ink in its hairs.
struct ToolEditor: View {
    let kind: StudioItem
    @Namespace private var tabs
    @State private var section = Section.material
    private var home: ToolModel.Camera { layout.home(for: kind) }
    let layout: StudioLayout
    let origin: CGRect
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
    @State private var wrap: Wrap?
    @State private var orbit = ToolOrbit()
    @GestureState private var pinch: CGFloat?
    @State private var turning = false
    private var inspecting: Bool { turning || pinch != nil }
    private var canInspect: Bool { started && !leaving && !reading && !saving }
    @State private var pickingPhoto = false
    @State private var options = false
    @State private var pickingFile = false
    @State private var selection: PhotosPickerItem?
    @State private var reading = false
    @State private var saving = false
    @State private var initial = ToolFinish()
    @State private var initialWrap: Wrap?
    @State private var problem: LocalizedStringKey?
    @State private var request: Task<Void, Never>?

    /// Make texture and reflection together, off the main thread. Cancelling
    /// restores both without keeping a second decoded copy of the photo.
    private struct Wrap {
        let texture: MTLTexture
        let tint: Color?

        init(_ image: CGImage, model: ToolModel) throws {
            texture = try model.texture(image)
            tint = ToolFinish.tint(image)
        }
    }

    private var hasChanges: Bool { finish != initial || wrap?.texture !== initialWrap?.texture }

    var body: some View {
        GeometryReader { geo in content(geo) }
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled(saving)
        .persistentSystemOverlays(.hidden)
        .task {
            guard model == nil else { return }
            orbit.camera = home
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
        .onChange(of: home) { old, new in orbit.reorient(from: old, to: new) }
        .onDisappear {
            orbit.stop()
            if !pickingFile && !pickingPhoto { request?.cancel() }
        }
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
        orbit.stop()
        request?.cancel()
        if !started { onExit(); return }
        if !saved, hasChanges {
            changeFinish {
                finish = initial
                wrap = initialWrap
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
                guard canInspect, !inspecting else { return }
                orbit.stop()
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
        let panes = layout.editor(onPhone: Device.isPhone)
        let preview = panes.primary
        let controls = panes.secondary ?? preview
        let separate = panes.secondary != nil
        let frame = panes.viewport(size: geo.size, insets: geo.safeAreaInsets)
        let fullHeight = max(1, frame.height)
        let picture = panes.picture
        let usable = max(0.12, picture.height / fullHeight)
        let lower = model?.minimum(usable) ?? 0.2
        let zoom = min(2, max(lower, max(lower, orbit.camera.zoom) * (canInspect ? pinch ?? 1 : 1)))
        let edge: ToolModel.Camera.Edge? = separate ? (panes.stacked ? .bottom : .right(frame.width / (2 * fullHeight))) : nil
        let shown = orbit.camera.framed(zoom, usable: usable, center: (picture.midY - frame.minY) / fullHeight,
                                        width: picture.width / fullHeight, edge: edge)
        let reveal: CGFloat = model == nil && problem != nil ? 1 : progress
        return ZStack {
            LinearGradient(stops: [.init(color: .black, location: 0.24),
                                   .init(color: tint.opacity(0.045 * ToolFinish.glowGain), location: 0.55),
                                   .init(color: tint.opacity(0.21 * ToolFinish.glowGain), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .background(.black).ignoresSafeArea()
                .animation(reduceMotion ? nil : .smooth(duration: 0.30), value: tint)
                .opacity(reveal)
            if let model {
                stage(model, shown, in: frame, lower: lower)
                    .disabled(!started || reading || saving || leaving)
            } else if problem != nil {
                Button("重试") { Task { await prepare() } }
                    .position(x: preview.midX, y: preview.midY)
            }
            ZStack {
                HStack {
                    Button { leave() } label: { glyph(.chevronLeft) }
                        .accessibilityLabel("取消")
                        .accessibilityAction(.escape) { leave() }
                        .disabled(saving)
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
                // The actions stay on the outer edges. Keep the title with
                // the object, never over the fold between it and the controls.
                .padding(.horizontal, 16)
                .frame(width: panes.bounds.width)
                .overlay(alignment: .leading) {
                    Text(kind.title).lineLimit(1).font(.system(size: 18, weight: .semibold, design: .serif))
                        .padding(.horizontal, 68).frame(width: preview.width)
                        .allowsHitTesting(false)
                }
                .offset(y: reduceMotion ? 0 : -12 * (1 - reveal))
                .position(x: panes.bounds.midX, y: preview.minY + 30)
                VStack(spacing: 0) {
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
                .frame(width: controls.width, height: controls.height, alignment: separate ? .center : .bottom)
                .position(x: controls.midX, y: controls.midY)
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
        // One finger of a pinch may start on a control. Recognise distance
        // across the entire presentation, including the safe-area margins.
        .simultaneousGesture(MagnifyGesture()
            .updating($pinch) { move, scale, _ in scale = move.magnification }
            .onEnded { move in
                guard canInspect, !pulling else { return }
                orbit.camera.zoom = min(2, max(lower, max(lower, orbit.camera.zoom) * move.magnification))
            })
        .onChanged(of: pinch != nil) { if $0 { orbit.stop() } }
        .onChange(of: lower) { old, new in
            orbit.refit(from: old, to: new)
        }
    }

    /// Move the whole viewport between the rack and the inspection area. A seal
    /// can start in the other half of the display, outside the Metal surface.
    private func stage(_ model: ToolModel, _ cameraNow: ToolModel.Camera, in frame: CGRect, lower: CGFloat) -> some View {
        let amount = reduceMotion ? 1 : progress
        let source = ToolModel.Source(center: 0.5, height: origin.height / max(1, frame.height))
        let pose = ToolModel.Pose(finish: finish, photo: wrap?.texture, camera: cameraNow,
                                  source: source, progress: amount)
        return ToolViewport(model: model, pose: pose, size: frame.size, revision: revision, onReady: begin)
            .frame(width: frame.width, height: frame.height)
            .clipped()
            .position(x: frame.midX + (origin.midX - frame.midX) * (1 - amount),
                      y: frame.midY + (origin.midY - frame.midY) * (1 - amount))
            .opacity(reduceMotion ? progress : 1)
            .overlay {
                // In the laptop pose the free space around the controls works
                // like a trackpad. Do not make the user reach over the fold.
                TurnSurface(turning: $turning, began: orbit.stop) { delta, twist in
                    guard canInspect, !pulling, pinch == nil || twist != 0 else { return }
                    orbit.camera.turn(dx: delta.x, dy: delta.y, twist: twist)
                }
            }
            .onTapGesture(count: 2) { changeView(lower) }
            .accessibilityElement()
            .accessibilityLabel(Text(kind.title))
            .accessibilityValue(Text(verbatim: "\(Int((cameraNow.zoom * 100).rounded()))%"))
            .accessibilityAdjustableAction { way in
                orbit.stop()
                orbit.camera.turn(dx: way == .increment ? 12.5 * .pi : -12.5 * .pi, dy: 0)
            }
            .accessibilityAction(named: kind.isSeal ? "印钮" : "查看笔尖") {
                aim(.init(zoom: cameraNow.zoom, pitch: .pi / 2, yaw: 0))
            }
            .accessibilityAction(named: kind.isSeal ? "印面" : "查看笔尾") {
                aim(.init(zoom: cameraNow.zoom, pitch: -.pi / 2, yaw: 0))
            }
    }

    private func aim(_ target: ToolModel.Camera) {
        orbit.move(to: target, animated: !reduceMotion)
    }

    private func changeView(_ lower: CGFloat) {
        aim(orbit.camera.zoom <= lower ? home : .init(zoom: lower, pitch: 0, yaw: kind.isSeal ? 0.56 : 0))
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
                    Button("放回正中") { finish.shift = 0 }
                    Button("移除贴图", role: .destructive) {
                        changeFinish {
                            photo = nil
                            wrap = nil
                            finish.zoom = 1
                            finish.shift = 0
                            problem = nil
                        }
                    }
                }
            }
    }

    private enum Section: String, CaseIterable {
        case material = "材质", photo = "贴图"
    }

    private var tint: Color {
        if let tint = wrap?.tint { return tint }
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
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(control, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 0.5))
            .modifier(AdjustmentVisibility(amount: inspecting ? 0 : 1, reduced: reduceMotion))
            .animation(reduceMotion ? nil : .smooth(duration: inspecting ? 0.18 : 0.30), value: inspecting)
            .allowsHitTesting(!inspecting)
            .accessibilityHidden(inspecting)

            HStack(spacing: 8) {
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
                HStack(spacing: 0) {
                    Button { changeView(lower) } label: {
                        Text(verbatim: "\(Int((zoom * 100).rounded()))%")
                            .font(.system(size: 14, weight: .medium).monospacedDigit())
                            .frame(width: 56, height: 44).contentShape(Capsule())
                    }
                    .accessibilityLabel(zoom <= lower ? "查看细节" : "查看全貌")
                    .accessibilityValue(Text(verbatim: "\(Int((zoom * 100).rounded()))%"))
                    .accessibilityIdentifier("studio.fit")
                    Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 16)
                    Button { aim(home) } label: { glyph(.restore) }
                        .accessibilityLabel("重置视角")
                        .accessibilityIdentifier("studio.reset")
                }
                .padding(4).background(control, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 0.5))
            }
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
                HStack(spacing: 16) {
                    PatternSlider(axis: .size, value: $finish.zoom)
                    PatternSlider(axis: .position, value: $finish.shift)
                }
                .padding(.leading, 4).padding(.trailing, 12)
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
                    wrap = try await Task.detached(priority: .userInitiated) { try Wrap(image, model: brush) }.value
                }
                finish = saved
                initial = saved
                photo = image
                initialWrap = wrap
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
                    return (picture, try Wrap(picture, model: model))
                }.value
                try Task.checkCancellation()
                changeFinish {
                    finish = ToolFinish(material: finish.material)
                    photo = image
                    wrap = surface
                }
            } catch {
                if !Task.isCancelled { problem = "这张图片读不出来，换一张试试。" }
            }
        }
    }

    private func save() {
        guard let model, !reading, !saving, !leaving else { return }
        guard hasChanges else { leave(saved: true); return }
        saving = true
        let pose = ToolModel.Pose(finish: finish, photo: wrap?.texture)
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

/// A single presentation value drives the small slide and the fade. On a
/// quick re-grab they reverse together, without changing the camera layout.
private struct AdjustmentVisibility: ViewModifier, Animatable {
    var amount: CGFloat
    let reduced: Bool
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        content
            .offset(y: reduced ? 0 : 6 * (1 - amount))
            .opacity(amount)
    }
}
