import SceneKit
import SwiftUI
import UIKit

/// 印章: pictures of the seal and its paste as things, rendered ahead of time by
/// design/seal/make_art.py and kept in the app's Seals folder.
enum SealArt {
    private static let lock = NSLock()
    private static var kept: [String: UIImage] = [:]

    static func picture(_ name: String) -> UIImage? {
        lock.lock()
        if let image = kept[name] {
            lock.unlock()
            return image
        }
        lock.unlock()
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Seals"),
              let raw = UIImage(contentsOfFile: url.path) else { return nil }
        let image = raw.preparingForDisplay() ?? raw
        lock.lock()
        kept[name] = image
        lock.unlock()
        return image
    }

    /// The top of a jade seal of this shape (width over height), seen from straight above, as it
    /// is while it is held down on the paper: the stone sloped in on four sides to a flat top,
    /// with a bridge across it for the cord and the cord's tassel lying toward the hand.
    static func top(aspect: Double) -> CGImage? {
        picture(aspect < 0.75 ? "stone-top-tall" : "stone-top")?.cgImage
    }

    /// A seal held to show its face, the whole stone lying away behind it.
    struct Face {
        /// The stone with its face bare.
        let bare: UIImage
        /// The face with paste on it: a piece of the same picture, and where it sits in the
        /// whole, in shares of the whole from its top left.
        let pasted: UIImage
        let pastedFrame: CGRect
        /// Where the corners of the print fall in the picture (the print's top left, top
        /// right, bottom right, bottom left), in the same shares. The face reads backward, so
        /// they do not run the way a picture's corners do.
        let corners: [CGPoint]
        /// Nothing is cut in the face of this picture: it is the stone alone, and what is cut
        /// in the seal is laid over it.
        var plain = false
    }

    static func face(of seal: Seal) -> Face? {
        lock.lock()
        if let kept = faces[seal.id] {
            lock.unlock()
            return kept
        }
        lock.unlock()
        // Only the seals the app comes with have a picture of their own.
        if !seal.made, let own = face(named: seal.id) {
            lock.lock()
            faces[seal.id] = own
            lock.unlock()
            return own
        }
        guard let url = seal.faceURL, let print = UIImage(contentsOfFile: url.path) else { return nil }
        let name = print.size.width < print.size.height * 0.75 ? "blank-tall" : "blank"
        guard var bare = face(named: name) else { return nil }
        bare.plain = true
        lock.lock()
        faces[seal.id] = bare
        lock.unlock()
        return bare
    }

    private static func face(named name: String) -> Face? {
        lock.lock()
        if let kept = faces["#" + name] {
            lock.unlock()
            return kept
        }
        lock.unlock()
        struct Place: Decodable {
            let corners: [[Double]]
            let on: [Double]
        }
        guard let bare = picture("face-\(name)"), let pasted = picture("face-\(name)-on"),
              let url = Bundle.main.url(forResource: "face-\(name)", withExtension: "json", subdirectory: "Seals"),
              let data = try? Data(contentsOf: url), let place = try? JSONDecoder().decode(Place.self, from: data),
              place.corners.count == 4, place.corners.allSatisfy({ $0.count == 2 }), place.on.count == 4 else { return nil }
        let face = Face(bare: bare, pasted: pasted,
                        pastedFrame: CGRect(x: place.on[0], y: place.on[1], width: place.on[2], height: place.on[3]),
                        corners: place.corners.map { CGPoint(x: $0[0], y: $0[1]) })
        lock.lock()
        faces["#" + name] = face
        lock.unlock()
        return face
    }
    private static var faces: [String: Face] = [:]

    /// The seal lying on its side, its face to the left.
    static func side(_ paste: SealPaste) -> UIImage? { picture(paste.isGold ? "stone-side-gold" : "stone-side") }
    static var side: UIImage? { side(.cinnabar) }
    /// 印泥: the paste alone, from above, to lie in a dish (design/desk-dishes).
    static func paste(_ paste: SealPaste) -> UIImage? { picture(paste.isGold ? "paste-gold" : "paste") }
}

extension SealArt {
    /// A picture read into memory, to take colours from.
    final class Pixels {
        let width: Int, height: Int
        private let rgba: [UInt8]

        fileprivate init?(_ image: UIImage) {
            guard let cg = image.cgImage else { return nil }
            let width = cg.width, height = cg.height
            self.width = width
            self.height = height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            rgba = bytes
        }

        /// The colour at x, y, each 0…1 from the top left, 0…255, and how much of it is there.
        func read(_ x: Float, _ y: Float) -> (color: SIMD3<Float>, alpha: Float) {
            let px = min(Float(width) - 1, max(0, x * Float(width) - 0.5)), py = min(Float(height) - 1, max(0, y * Float(height) - 0.5))
            let x0 = Int(px), y0 = Int(py), x1 = min(width - 1, x0 + 1), y1 = min(height - 1, y0 + 1)
            let fx = px - Float(x0), fy = py - Float(y0)
            func at(_ x: Int, _ y: Int) -> SIMD4<Float> {
                let o = (y * width + x) * 4
                return SIMD4(Float(rgba[o]), Float(rgba[o + 1]), Float(rgba[o + 2]), Float(rgba[o + 3]))
            }
            let p = (at(x0, y0) * (1 - fx) + at(x1, y0) * fx) * (1 - fy) + (at(x0, y1) * (1 - fx) + at(x1, y1) * fx) * fy
            // Kept with its colour already thinned by how much of it there is.
            let a = p.w / 255
            return (a > 0.001 ? SIMD3(p.x, p.y, p.z) / a : .zero, a)
        }
    }

    static func pixels(_ image: UIImage) -> Pixels? {
        let key = ObjectIdentifier(image)
        if let kept = read[key] { return kept }
        guard let made = Pixels(image) else { return nil }
        read[key] = made
        return made
    }
    private static var read: [ObjectIdentifier: Pixels] = [:]
}

extension SealArt {
    /// Whether there is a stone with sides to show, rather than pictures of one.
    static let solid = Bundle.main.url(forResource: "stone-model", withExtension: "bin", subdirectory: "Seals") != nil
}

extension SealArt {
    private struct ModelTemplate {
        let places: SCNGeometrySource
        let wrap: SCNGeometrySource
        let element: SCNGeometryElement
        let skin: UIImage
    }

    private static var templates: [String: ModelTemplate] = [:]

    private static func template(named name: String) -> ModelTemplate? {
        lock.lock()
        if let kept = templates[name] {
            lock.unlock()
            return kept
        }
        lock.unlock()
        let step = 5 * MemoryLayout<Float32>.size
        guard let url = Bundle.main.url(forResource: name, withExtension: "bin", subdirectory: "Seals"),
              let data = try? Data(contentsOf: url), data.count >= 4 else { return nil }
        let count = Int(data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard count > 0, data.count >= 4 + count * step, let skin = picture(name) else { return nil }
        let body = data.subdata(in: 4..<(4 + count * step))
        let places = SCNGeometrySource(data: body, semantic: .vertex, vectorCount: count, usesFloatComponents: true,
                                       componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: step)
        let wrap = SCNGeometrySource(data: body, semantic: .texcoord, vectorCount: count, usesFloatComponents: true,
                                     componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 12, dataStride: step)
        var indexData = Data(count: count * MemoryLayout<UInt32>.size)
        indexData.withUnsafeMutableBytes { raw in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt32.self) else { return }
            for i in 0..<count { ptr[i] = UInt32(i) }
        }
        let element = SCNGeometryElement(data: indexData, primitiveType: .triangles, primitiveCount: count / 3,
                                         bytesPerIndex: MemoryLayout<UInt32>.size)
        let built = ModelTemplate(places: places, wrap: wrap, element: element, skin: skin)
        lock.lock()
        templates[name] = built
        lock.unlock()
        return built
    }

    /// Reuse the same Blender triangles and texture in the editor and on the page.
    static func studioMesh(tall: Bool) -> (vertices: Data, image: CGImage)? {
        guard let t = template(named: tall ? "stone-model-tall" : "stone-model"),
              let skin = t.skin.cgImage else { return nil }
        return (t.places.data, skin)
    }

    static func prewarm() {
        _ = side
        _ = template(named: "stone-model")
        if Bundle.main.url(forResource: "stone-model-tall", withExtension: "bin", subdirectory: "Seals") != nil {
            _ = template(named: "stone-model-tall")
        }
    }

    /// The stone as a shape to turn: three corners to a triangle, a picture wrapped round it
    /// with the light already in it.
    static func model(aspect: Double) -> SCNGeometry? {
        let name = aspect < 0.75 ? "stone-model-tall" : "stone-model"
        guard let t = template(named: name) else { return nil }
        let shape = SCNGeometry(sources: [t.places, t.wrap], elements: [t.element])
        let stuff = SCNMaterial()
        stuff.lightingModel = .constant
        stuff.diffuse.contents = t.skin
        stuff.diffuse.mipFilter = .linear
        stuff.shaderModifiers = [.surface: gilding]
        stuff.setValue(Float(0), forKey: "gilt")
        stuff.setValue(Float(0.3), forKey: "pasteReach")
        shape.materials = [stuff]
        return shape
    }

    /// The paste crept up from the foot of the stone is red in its picture. With `gilt` at 1 it is
    /// gold, as `SealPaste.gilded` has it; the stone and the rust further up it are left alone.
    private static let gilding = """
    #pragma arguments
    float gilt;
    float pasteReach;
    #pragma body
    if (gilt > 0.5) {
        float up = (scn_node.inverseModelViewTransform * float4(_surface.position, 1.0)).z;
        float3 c = pow(max(_surface.diffuse.rgb, 0.0), float3(1.0 / 2.2));
        float red = smoothstep(0.0, 0.06, c.r - max(c.g, c.b)) * (1.0 - smoothstep(0.67 * pasteReach, pasteReach, up));
        float light = clamp((dot(c, float3(0.5, 0.3, 0.2)) - 0.176) / 0.49, 0.0, 1.0);
        float3 g = mix(float3(0.376, 0.227, 0.047), float3(0.651, 0.439, 0.125), clamp(light / 0.3, 0.0, 1.0));
        g = mix(g, float3(0.839, 0.647, 0.259), clamp((light - 0.3) / 0.25, 0.0, 1.0));
        g = mix(g, float3(0.957, 0.827, 0.486), clamp((light - 0.55) / 0.25, 0.0, 1.0));
        _surface.diffuse.rgb = pow(mix(c, g, red), float3(2.2));
    }
    """
}

/// The stone itself, over everything, while it is away from where its picture is held to show
/// its face: it leaves there as the picture has it, turns to stand on its face under the eye
/// on the sheet, and comes back the same way.
final class SealStoneView: SCNView {
    private let stone = SCNNode()
    private let eye = SCNNode()
    private let lens = SCNCamera()
    private var shown: Bool?
    private var skinShown: UIImage?
    /// The face as it now is, cut and with what paste is on it, on the foot of the stone.
    private let foot = SCNNode()
    private var footShown: UIImage?

    init() {
        super.init(frame: .zero, options: nil)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        antialiasingMode = .multisampling4X
        let scene = SCNScene()
        scene.rootNode.addChildNode(stone)
        // It looks out from under the stone: turned over, so that seen from there it reads as
        // it was drawn, and a hair below the stone's own foot.
        foot.simdOrientation = simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0))
        foot.simdPosition = SIMD3(0, 0, -0.004)
        stone.addChildNode(foot)
        // Flat on: a point of the scene is a point of the screen, wherever on it the stone is.
        lens.usesOrthographicProjection = true
        lens.zNear = 1
        lens.zFar = 8000
        eye.camera = lens
        eye.position = SCNVector3(0, 0, 4000)
        scene.rootNode.addChildNode(eye)
        self.scene = scene
        pointOfView = eye
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        lens.orthographicScale = Double(max(bounds.height, 1) / 2)
        rest()
    }

    /// Where the corners of its face fall when this view only holds it to show its face and
    /// it goes nowhere: in shares of a square in the middle of the view, `room` of the view
    /// across, with the rest left for the stone to run out into.
    var resting: [CGPoint]? {
        didSet { rest() }
    }
    static let room: CGFloat = 0.7

    private func rest() {
        guard let resting, bounds.width > 1 else { return }
        let side = min(bounds.width, bounds.height) * Self.room
        let from = CGPoint(x: bounds.midX - side / 2, y: bounds.midY - side / 2)
        pose(corners: resting.map { CGPoint(x: from.x + $0.x * side, y: from.y + $0.y * side) },
             at: .zero, height: 1, tilt: .zero, down: 0, fly: 0)
    }

    /// Whether there is a stone of this shape to show.
    @discardableResult
    func take(aspect: Double, skin: UIImage? = nil) -> Bool {
        let tall = aspect < 0.75
        if shown != tall || skin !== skinShown {
            stone.geometry = SealArt.model(aspect: aspect)
            skinShown = skin
            if let skin {
                stone.geometry?.firstMaterial?.diffuse.contents = skin
                stone.geometry?.firstMaterial?.setValue(Float(0.042), forKey: "pasteReach")
            }
            shown = tall
            let plane = SCNPlane(width: tall ? 0.5 : 1, height: 1)
            let stuff = SCNMaterial()
            stuff.lightingModel = .constant
            stuff.diffuse.contents = footShown
            plane.materials = [stuff]
            foot.geometry = plane
            rest()
        }
        return stone.geometry != nil
    }

    /// The face to show under the stone: `SealHand.faceImage`, and whether the paste is gold.
    func show(face: UIImage?, gold: Bool) {
        stone.geometry?.firstMaterial?.setValue(Float(gold ? 1 : 0), forKey: "gilt")
        guard face !== footShown else { return }
        footShown = face
        foot.geometry?.firstMaterial?.diffuse.contents = face
    }

    /// How the stone is held where its picture shows its face: turned, sized and placed so
    /// that the four corners of its face fall on `corners` (the print's top left, top right,
    /// bottom right, bottom left, in this view's points), the stone running away up to the
    /// right behind it. The picture was taken from far off, so it is as good as flat.
    private func held(corners c: [CGPoint]) -> (turn: simd_quatf, at: SIMD3<Float>, scale: Float)? {
        guard c.count == 4, let wide = (foot.geometry as? SCNPlane).map({ Float($0.width) }), wide > 0 else { return nil }
        func place(_ p: CGPoint) -> SIMD2<Float> {
            SIMD2(Float(p.x - bounds.width / 2), Float(bounds.height / 2 - p.y))
        }
        let q = c.map(place)
        // Where a step along the face's width and one up it go on the screen.
        let a = ((q[1] - q[0]) + (q[2] - q[3])) / 2 / wide
        let b = ((q[0] - q[3]) + (q[1] - q[2])) / 2
        // And how far each goes toward the eye, which the picture does not show: both steps
        // are as long as each other and square to each other.
        let aa = simd_dot(a, a), bb = simd_dot(b, b), ab = simd_dot(a, b)
        let u = ((bb - aa) + ((bb - aa) * (bb - aa) + 4 * ab * ab).squareRoot()) / 2
        let scale = (aa + u).squareRoot()
        guard scale > 1e-3 else { return nil }
        var best: (turn: simd_quatf, at: SIMD3<Float>, scale: Float)?
        for sign: Float in [1, -1] {
            let za = sign * max(0, u).squareRoot()
            let zb = abs(za) > 1e-6 ? -ab / za : sign * max(0, aa - bb).squareRoot()
            let x = SIMD3(a.x, a.y, za) / scale, y = SIMD3(b.x, b.y, zb) / scale
            let z = simd_cross(x, y)
            // Of the two ways round, the one with the stone going off to the right.
            guard best == nil || z.x > 0 else { continue }
            let middle = (q[0] + q[1] + q[2] + q[3]) / 4
            best = (simd_quatf(simd_float3x3(simd_normalize(x), simd_normalize(simd_cross(z, x)), simd_normalize(z))),
                    SIMD3(middle.x, middle.y, 0), scale)
        }
        return best
    }

    /// `corners` is where the corners of its face fall where it is held (see `held`) and `at`
    /// where it stands when it has gone, its face `height` high there, all in this view's
    /// points. `fly` 0…1 is how far it has come from the one to the other. `down` 0…1 is how
    /// far it is pressed in; `tilt` which way it is rocked, x to the right and y down the
    /// screen, each -1…1.
    func pose(corners: [CGPoint], at: CGPoint, height: CGFloat, tilt: SIMD2<Float>, down: Float, fly: Float) {
        guard let held = held(corners: corners) else { return }
        let e = fly * fly * (3 - 2 * fly)
        // It turns about the middle of its face, its head going the way of the lean.
        let standing = simd_quatf(angle: tilt.y * 0.08, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: tilt.x * 0.08, axis: SIMD3(0, 1, 0))
        let to = SIMD3(Float(at.x - bounds.width / 2), Float(bounds.height / 2 - at.y), 0)
        let standingScale = Float(height) * (1 - 0.05 * down)
        // Up toward the eye on the way, as a hand carries it.
        let lift = 1 + 0.25 * sin(.pi * e)
        stone.simdOrientation = simd_slerp(held.turn, standing, e)
        stone.simdPosition = simd_mix(held.at, to, SIMD3(repeating: e))
        stone.simdScale = SIMD3(repeating: (held.scale + (standingScale - held.scale) * e) * lift)
    }
}

/// The stone held to show its face, where it stays: the same stone that goes to the sheet, as
/// it is before it sets out, so that nothing changes when it does.
struct SealStoneFace: UIViewRepresentable {
    let face: UIImage
    let skin: UIImage?
    let gold: Bool
    let corners: [CGPoint]

    func makeUIView(context: Context) -> SealStoneView { SealStoneView() }

    func updateUIView(_ view: SealStoneView, context: Context) {
        view.take(aspect: Double(face.size.width / max(1, face.size.height)), skin: skin)
        view.show(face: face, gold: gold)
        if view.resting != corners { view.resting = corners }
    }
}
