import ImageIO
import SwiftUI

enum StudioItem: Identifiable, Equatable {
    case brush(BrushKind)
    case seal(Seal)

    var id: String {
        switch self {
        case .brush(let brush): brush.id
        case .seal(let seal): "seal-" + seal.id
        }
    }

    var title: String {
        switch self {
        case .brush(let brush): brush.localizedName
        case .seal(let seal): seal.text
        }
    }

    var isSeal: Bool {
        if case .seal = self { return true }
        return false
    }
}

/// A property of a tool on this device, never part of a recorded stroke or artwork.
struct ToolFinish: Equatable, Codable {
    enum Material: String, Codable, CaseIterable {
        case original, rosewood, jade, lacquer, silver
        var name: String {
            switch self {
            case .original: localized("默认")
            case .rosewood: localized("紫檀")
            case .jade: localized("青玉")
            case .lacquer: localized("黑漆洒金")
            case .silver: localized("拉丝银")
            }
        }
        var shaderID: Float {
            switch self {
            case .original: 0
            case .rosewood: 1
            case .jade: 2
            case .lacquer: 3
            case .silver: 4
            }
        }
    }
    static let zoomRange = 0.5...4.0
    var material = Material.original
    var zoom = 1.0
    /// Position down the shaft, in circumferences.
    var shift = 0.0

    func isOriginal(photo: CGImage?) -> Bool { material == .original && photo == nil }

    /// The two stops share the same gain. The top quarter stays black.
    static let glowGain = 1.1025

    /// Sample once per image. Transparent padding contributes no colour.
    /// Keep a faint neutral reflection even for ink-black artwork.
    static func tint(_ image: CGImage) -> Color? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let sample = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                     bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixel = sample.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        sample.interpolationQuality = .high
        sample.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let a = Double(pixel[3])
        guard a > 0 else { return nil }
        let rgb = SIMD3(Double(pixel[0]), Double(pixel[1]), Double(pixel[2])) / a
        let light = rgb + max(0, 0.18 - rgb.max())
        return Color(red: light.x, green: light.y, blue: light.z)
    }

    /// Decode at the resolution of the wrap, apply EXIF orientation, drop location and
    /// other photo metadata. Retain transparency and never keep the source library URL.
    static func decode(_ data: Data) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1536,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let rgb = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ToolModel.Failure.image }
        // In particular, the skip byte of an opaque JPEG isn't an alpha channel.
        rgb.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let normalized = rgb.makeImage() else { throw ToolModel.Failure.image }
        return normalized
    }
}

/// These two views always describe the same committed finish. Neither needs the photo or the GPU.
struct ToolPreview {
    let desk: UIImage
    let gallery: UIImage
}

/// Publish the recipe, normalized photo and both stills in one atomic directory replacement.
actor ToolFinishStore {
    static let shared = ToolFinishStore()
    private let root: URL

    init(root: URL = URL.applicationSupportDirectory.appending(path: "ToolFinishes")) {
        self.root = root
    }

    func read(_ kind: StudioItem) throws -> (ToolFinish, CGImage?) {
        let folder = root.appending(path: kind.id)
        guard FileManager.default.fileExists(atPath: folder.path) else { return (ToolFinish(), nil) }
        let data = try Data(contentsOf: folder.appending(path: "finish.json"))
        let finish = try JSONDecoder().decode(ToolFinish.self, from: data)
        guard ToolFinish.zoomRange.contains(finish.zoom), (-1...1).contains(finish.shift)
        else { throw ToolModel.Failure.image }
        let photo = folder.appending(path: "photo.png")
        guard FileManager.default.fileExists(atPath: photo.path) else { return (finish, nil) }
        return (finish, try ToolFinish.decode(Data(contentsOf: photo)))
    }

    func preview(_ kind: StudioItem) -> ToolPreview? {
        let folder = root.appending(path: kind.id)
        guard let desk = UIImage(contentsOfFile: folder.appending(path: "desk.png").path),
              let gallery = UIImage(contentsOfFile: folder.appending(path: "gallery.png").path) else { return nil }
        return ToolPreview(desk: desk.preparingForDisplay() ?? desk, gallery: gallery.preparingForDisplay() ?? gallery)
    }

    func skin(_ seal: Seal) -> UIImage? {
        let url = root.appending(path: StudioItem.seal(seal).id).appending(path: "skin.jpg")
        return UIImage(contentsOfFile: url.path)?.preparingForDisplay()
    }

    func remove(_ kind: StudioItem) throws {
        let folder = root.appending(path: kind.id)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    func save(_ model: ToolModel, pose: ToolModel.Pose, photo: CGImage?) throws -> ToolPreview? {
        let folder = root.appending(path: model.kind.id)
        let files = FileManager.default
        if pose.finish.isOriginal(photo: photo) {
            try remove(model.kind)
            return nil
        }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let picture = try model.trayPicture(pose)
        let portrait = try model.gallery(pose)
        guard let png = picture.pngData(), let gallery = portrait.pngData() else { throw ToolModel.Failure.image }
        var contents = [
            "finish.json": FileWrapper(regularFileWithContents: try JSONEncoder().encode(pose.finish)),
            "gallery.png": FileWrapper(regularFileWithContents: gallery),
            "desk.png": FileWrapper(regularFileWithContents: png)
        ]
        if case .seal(let seal) = model.kind {
            // The SceneKit stone consumes exactly its own UV map and still owns gilding
            // and the stamped face. Fill island margins from the original jade bake.
            let paint = try model.picture(pose, width: 1024, height: 1024, output: .skin)
            guard let url = seal.faceURL, let face = UIImage(contentsOfFile: url.path),
                  let base = SealArt.studioMesh(tall: face.size.width < 0.75 * face.size.height) else { throw ToolModel.Failure.resource }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let skin = UIGraphicsImageRenderer(size: paint.size, format: format).image { _ in
                UIImage(cgImage: base.image).draw(in: CGRect(origin: .zero, size: paint.size))
                paint.draw(at: .zero)
            }
            guard let bytes = skin.jpegData(compressionQuality: 0.94) else { throw ToolModel.Failure.image }
            contents["skin.jpg"] = FileWrapper(regularFileWithContents: bytes)
        }
        if let photo {
            guard let bytes = UIImage(cgImage: photo).pngData() else { throw ToolModel.Failure.image }
            contents["photo.png"] = FileWrapper(regularFileWithContents: bytes)
        }
        try FileWrapper(directoryWithFileWrappers: contents).write(to: folder, options: .atomic, originalContentsURL: nil)
        return ToolPreview(desk: picture, gallery: portrait)
    }
}

/// Preload the four brushes alongside the sheet. ImageRenderer (used for sharing
/// and replay) draws synchronously, so a task on the rendered child would be too late.
@MainActor
final class ToolPictures: ObservableObject {
    static let shared = ToolPictures()
    private let store: ToolFinishStore
    private(set) var updates: [String: Int] = [:]
    @Published private(set) var previews: [String: ToolPreview] = [:]
    private var loaded = Set<String>()

    init(store: ToolFinishStore = .shared) { self.store = store }

    func loadTray(seal: Seal) async {
        for brush in BrushKind.presets { await load(.brush(brush)) }
        await load(.seal(seal))
    }

    func load(_ kind: StudioItem) async {
        guard !loaded.contains(kind.id) else { return }
        let preview = await store.preview(kind)
        // An edit or a reset may have been committed while the old PNG was decoding.
        guard loaded.insert(kind.id).inserted, let preview else { return }
        previews[kind.id] = preview
    }

    func publish(_ preview: ToolPreview?, for kind: StudioItem) {
        loaded.insert(kind.id)
        updates[kind.id, default: 0] += 1
        previews[kind.id] = preview
    }
}
