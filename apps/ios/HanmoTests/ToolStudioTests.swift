import XCTest
import UIKit
import SwiftUI
import simd
@testable import Hanmo

final class ToolStudioTests: XCTestCase {
    private let laptop = StudioLayout(size: CGSize(width: 669, height: 951),
                                      fold: CGRect(x: 0, y: 453, width: 669, height: 45))

    @MainActor
    func testOnlyTheRestingBrushFollowsTheDiagonal() {
        let brush = StudioItem.brush(BrushKind.presets[1])
        let flat = StudioLayout(size: laptop.bounds.size)
        let home = flat.home(for: brush), inclined = laptop.home(for: brush)
        let orbit = ToolOrbit()
        orbit.reorient(from: home, to: inclined)
        XCTAssertEqual(orbit.camera, inclined)
        XCTAssertNotEqual(home, inclined)
        orbit.camera.turn(dx: 23, dy: 84, twist: 0.8)
        let turned = orbit.camera
        orbit.reorient(from: inclined, to: home)
        XCTAssertEqual(orbit.camera, turned)
        let seal = StudioItem.seal(Seal.builtIn[0])
        XCTAssertEqual(laptop.home(for: seal), flat.home(for: seal))
    }

    func testBothEndsStayAboveTheFoldDuringReset() throws {
        let w = Int(laptop.primary.width), h = Int(laptop.primary.height)
        let usable = laptop.picture.height / CGFloat(h), width = laptop.picture.width / CGFloat(h)
        let center = laptop.picture.midY / CGFloat(h)
        for brush in BrushKind.presets {
            let item = StudioItem.brush(brush)
            let model = try ToolModel(item)
            let home = laptop.home(for: item)
            let whole = ToolModel.Camera(zoom: model.minimum(usable), pitch: 0, yaw: 0)
            for step in 0...8 {
                let view = whole.toward(home, fraction: Double(step) / 8)
                let camera = view.framed(view.zoom, usable: usable, center: center, width: width, edge: .bottom)
                let pose = ToolModel.Pose(finish: .init(), photo: nil, camera: camera)
                let image = try XCTUnwrap(model.picture(pose, width: w, height: h).cgImage)
                let data = try XCTUnwrap(image.dataProvider?.data)
                let pixels = try XCTUnwrap(CFDataGetBytePtr(data))
                var bounds = CGRect.null
                for y in 0..<h {
                    let row = pixels + y * image.bytesPerRow
                    for x in 0..<w where row[x * 4 + 3] > 8 {
                        bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
                withExtendedLifetime(data) {}
                XCTAssertTrue(CGRect(x: 12, y: 56, width: w - 24, height: h - 68).contains(bounds), "\(item.id) \(bounds)")
                if step == 8 {
                    XCTAssertGreaterThan(bounds.width, bounds.height)
                    XCTAssertGreaterThan(bounds.width, 250)
                }
            }
        }
    }

    func testStudioUsesTheWindowAndTheActiveFold() throws {
        let wide = CGSize(width: 951, height: 669)
        let tall = CGSize(width: 669, height: 951)
        for size in [CGSize(width: 466, height: 678), wide, tall, CGSize(width: 320, height: 568)] {
            let flat = StudioLayout(size: size)
            XCTAssertNil(flat.secondary)
            XCTAssertEqual(flat.primary, CGRect(origin: .zero, size: size))
            let insets = EdgeInsets(top: 20, leading: 0, bottom: 16, trailing: 0)
            XCTAssertEqual(flat.viewport(size: size, insets: insets).height, size.height + 36)
        }
        let book = StudioLayout(size: wide, fold: CGRect(x: 440, y: -20, width: 34, height: 720))
        XCTAssertEqual(book.primary, CGRect(x: 0, y: 0, width: 435, height: 669))
        XCTAssertEqual(try XCTUnwrap(book.secondary), CGRect(x: 479, y: 0, width: 472, height: 669))
        XCTAssertEqual(book.bounds, CGRect(origin: .zero, size: wide))
        XCTAssertEqual(book.editor(onPhone: true), book)

        let bend = CGRect(x: 0, y: 421, width: 669, height: 44)
        let laptop = StudioLayout(size: tall, fold: bend)
        XCTAssertEqual(laptop.primary.maxY, bend.minY)
        XCTAssertEqual(try XCTUnwrap(laptop.secondary).minY, bend.maxY)
        let insets = EdgeInsets(top: 20, leading: 0, bottom: 16, trailing: 0)
        XCTAssertEqual(laptop.viewport(size: tall, insets: insets), laptop.primary)
    }

    func testOpenDuoUsesTheShareLayoutOnlyForEditing() throws {
        let shelf = StudioLayout(size: CGSize(width: 951, height: 669))
        XCTAssertNil(shelf.secondary)
        let detail = shelf.editor(onPhone: true)
        let tools = try XCTUnwrap(detail.secondary)
        XCTAssertEqual(tools.width, 951 * 0.36, accuracy: 0.01)
        XCTAssertEqual(detail.primary.maxX, tools.minX)
        XCTAssertEqual(detail.bounds, shelf.bounds)
        XCTAssertEqual(shelf.editor(onPhone: false), shelf)
        let tall = StudioLayout(size: CGSize(width: 669, height: 951))
        XCTAssertEqual(tall.editor(onPhone: true), tall)
    }

    func testStudioKeepsTheControlsAwayFromCamerasAndPartialFolds() throws {
        let size = CGSize(width: 466, height: 678)
        let camera = CGRect(x: 422, y: 32, width: 32, height: 32)
        let cover = StudioLayout(size: size, camera: camera)
        XCTAssertEqual(cover.primary.maxX, camera.minX)
        XCTAssertNil(cover.secondary)
        let edge = CGRect(x: -8, y: 0, width: 44, height: 678)
        let small = StudioLayout(size: size, fold: edge, camera: camera)
        XCTAssertEqual(small.primary.minX, edge.maxX)
        XCTAssertEqual(small.primary.maxX, camera.minX)
        XCTAssertNil(small.secondary)
        let flat = StudioLayout(size: size)
        XCTAssertEqual(StudioLayout(size: size, fold: .zero), flat)
        XCTAssertEqual(StudioLayout(size: size, fold: edge.offsetBy(dx: 500, dy: 0)), flat)
    }

    func testDividedShelfDoesNotReserveAnEmptyBrushSlot() {
        for width in [320.0, 416, 452, 669] {
            let size = CGSize(width: width, height: 610)
            let stones = ToolRowLayout(size: size, brushes: 0, seals: 12)
            let visible = ((width - stones.margin) / stones.sealWidth).truncatingRemainder(dividingBy: 1)
            XCTAssertEqual(visible, 0.40, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(stones.sealWidth, stones.height * 0.46 * 0.5625)
            let pens = ToolRowLayout(size: size, brushes: 4, seals: 0)
            XCTAssertGreaterThanOrEqual(pens.brushWidth, 44)
            XCTAssertGreaterThanOrEqual(pens.margin, 12)
        }
    }

    @MainActor
    func testChangingDisplaysRetainsTheCurrentFaceAndFit() {
        let orbit = ToolOrbit()
        orbit.camera.turn(dx: 80, dy: 140, twist: 0.8)
        let rotation = orbit.camera.rotation
        orbit.camera.zoom = 0.57
        orbit.refit(from: 0.57, to: 0.51)
        XCTAssertEqual(orbit.camera.zoom, 0.51)
        orbit.refit(from: 0.51, to: 0.57)
        XCTAssertEqual(orbit.camera.zoom, 0.57)
        orbit.camera.zoom = 1.64
        orbit.refit(from: 0.57, to: 0.51)
        XCTAssertEqual(orbit.camera.zoom, 1.64)
        XCTAssertEqual(orbit.camera.rotation.vector, rotation.vector)
    }

    func testFlightMatchesTheSavedPortraitAndReturnsByTheShortArc() throws {
        let tools = BrushKind.presets.map(StudioItem.brush) + Seal.builtIn.map(StudioItem.seal)
        for item in tools {
            let model = try ToolModel(item)
            let shelf = model.projection(model.shelfCamera)
            let source = ToolModel.Source(center: 0.54, height: item.isSeal ? 0.32 : 0.57)
            var view = model.shelfCamera
            view.zoom = 1.23
            view.usable = 0.65
            view.center = 0.46
            view.turn(dx: 100 * (4 * .pi - 0.24), dy: 0)
            let detail = model.projection(view)
            let origin = model.projection(view, from: source, progress: 0)
            XCTAssertEqual(origin.center, source.center)
            XCTAssertEqual(origin.scale, shelf.scale * source.height, accuracy: 1e-8)
            XCTAssertEqual(origin.pivot, shelf.pivot, accuracy: 1e-6)
            XCTAssertEqual(abs(simd_dot(origin.rotation.vector, shelf.rotation.vector)), 1, accuracy: 1e-8)
            var last = origin
            for i in 1...120 {
                let travel = CGFloat(i) / 120
                let pose = model.projection(view, from: source, progress: travel)
                XCTAssertFalse(pose.scale < last.scale)
                XCTAssertEqual(pose.scale * pose.pivot, (1 - travel) * origin.scale * origin.pivot
                               + travel * detail.scale * detail.pivot, accuracy: 1e-6)
                XCTAssertLessThan(simd_length(pose.rotation.vector - last.rotation.vector), 0.002)
                last = pose
            }
            XCTAssertEqual(last.scale, detail.scale)
            XCTAssertEqual(last.pivot, detail.pivot)
            XCTAssertEqual(last.center, detail.center)
            // The live first frame, at the same resolution as the on-disk portrait.
            let size = item.isSeal ? (432, 768) : (192, 1024)
            let sameSize = ToolModel.Source(center: 0.5, height: 1)
            let pose = ToolModel.Pose(finish: .init(), photo: nil, camera: view, source: sameSize, progress: 0)
            let first = try model.picture(pose, width: size.0, height: size.1)
            XCTAssertEqual(first.pngData(), try model.gallery(pose).pngData(), item.id)
        }
    }


    func testFreeOrbitAndResetAreContinuousAcrossPolesAndMultipleTurns() {
        let home = ToolModel.Camera()
        var camera = ToolModel.Camera(zoom: 0.51, pitch: 0, yaw: 0)
        camera.turn(dx: 0, dy: .pi * 100)
        XCTAssertEqual(camera.rotation.act(SIMD3(1, 0, 0)).x, -1, accuracy: 1e-9)
        camera.turn(dx: 0, dy: 0, twist: .pi / 2)
        XCTAssertEqual(camera.rotation.act(SIMD3(1, 0, 0)).y, 1, accuracy: 1e-9)
        for _ in 0..<400 { camera.turn(dx: 10, dy: 4, twist: 0.02) }
        var previous = camera
        for step in 1...120 {
            let current = camera.toward(home, fraction: Double(step) / 120)
            XCTAssertEqual(simd_length(current.rotation.vector), 1, accuracy: 1e-8)
            XCTAssertGreaterThan(abs(simd_dot(current.rotation.vector, previous.rotation.vector)), 0.9996)
            XCTAssertGreaterThanOrEqual(current.zoom, previous.zoom)
            XCTAssertLessThanOrEqual(current.zoom, 1)
            previous = current
        }
        XCTAssertEqual(previous, home)
    }

    func testPatternScalePositionAndNeutralStops() {
        for axis in [PatternAxis.size, .position] {
            XCTAssertEqual(axis.value(at: -2, travel: 90), axis.range.lowerBound)
            XCTAssertEqual(axis.value(at: 2, travel: 90), axis.range.upperBound)
            XCTAssertEqual(axis.value(at: axis.fraction(axis.neutral) + 0.02, travel: 90), axis.neutral)
            let readings = (0...100).map { axis.value(at: Double($0) / 100, travel: 90) }
            XCTAssertEqual(readings, readings.sorted())
        }
        XCTAssertEqual(PatternAxis.size.value(at: 2.0 / 3, travel: 90), 2)
        XCTAssertEqual(PatternAxis.size.reading(1), "100%")
        XCTAssertEqual(PatternAxis.position.reading(0.34), "+34%")
    }

    func testCustomGlowIgnoresClearPaddingAndKeepsBlackVisible() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
            bytesPerRow: 32, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let all = CGRect(x: 0, y: 0, width: 8, height: 8)
        context.clear(all)
        XCTAssertNil(ToolFinish.tint(try XCTUnwrap(context.makeImage())))
        func sample() throws -> (CGFloat, CGFloat, CGFloat) {
            let colour = try XCTUnwrap(ToolFinish.tint(try XCTUnwrap(context.makeImage())))
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            XCTAssertTrue(UIColor(colour).getRed(&r, green: &g, blue: &b, alpha: nil))
            return (r, g, b)
        }
        context.setFillColor(red: 0.2, green: 0.7, blue: 0.4, alpha: 0.5)
        context.fill(CGRect(x: 2, y: 0, width: 4, height: 8))
        let (r, g, b) = try sample()
        XCTAssertEqual(r, 0.2, accuracy: 0.03)
        XCTAssertEqual(g, 0.7, accuracy: 0.03)
        XCTAssertEqual(b, 0.4, accuracy: 0.03)
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(all)
        let (black, green, blue) = try sample()
        XCTAssertEqual(black, 0.18, accuracy: 0.001)
        XCTAssertEqual(black, green)
        XCTAssertEqual(black, blue)
        XCTAssertEqual(0.045 * ToolFinish.glowGain, 0.0496125, accuracy: 1e-9)
        XCTAssertEqual(0.21 * ToolFinish.glowGain, 0.231525, accuracy: 1e-9)
    }

    func testShelfShowsPartOfTheNextStoneOnlyWhenItOverflows() {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 402, height: 778),
                     CGSize(width: 768, height: 1024), CGSize(width: 1194, height: 834)] {
            let layout = ToolRowLayout(size: size, brushes: 4, seals: 7)
            let end = layout.margin + layout.brushWidth * 4
            XCTAssertLessThan(end, size.width)
            let visible = ((size.width - end) / layout.sealWidth).truncatingRemainder(dividingBy: 1)
            XCTAssertEqual(visible, 0.40, accuracy: 1e-6)
        }
        let wide = ToolRowLayout(size: CGSize(width: 1440, height: 460), brushes: 4, seals: 7)
        XCTAssertEqual(2 * wide.margin + 4 * wide.brushWidth + 7 * wide.sealWidth, 1440, accuracy: 1e-6)
    }

    func testBrushProfilesAndPortraits() throws {
        let stops = ["xiaokai": 44, "zhongkai": 51, "dakai": 56, "dou": 78]
        for brush in BrushKind.presets {
            let model = try ToolModel(.brush(brush))
            XCTAssertEqual(Int((100 * model.minimum(0.66)).rounded()), stops[brush.id])
            let image = try model.gallery(.init(finish: .init(), photo: nil))
            let portrait = try XCTUnwrap(image.cgImage)
            let w = portrait.width, h = portrait.height
            let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(portrait, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            // A complete tip and cap must fit. Sparse flyaways must never turn into
            // a second broken contour at shelf resolution.
            let rows = (0..<h).filter { bytes[4 * ($0 * w + w / 2) + 3] > 127 }
            let top = try XCTUnwrap(rows.first)
            let bottom = try XCTUnwrap(rows.last)
            XCTAssertGreaterThan(top, 0)
            XCTAssertLessThan(bottom, h - 1)
            XCTAssertGreaterThan(bottom - top, 3 * h / 4)
            for y in (top + 5)..<(top + h / 7) {
                let row = (0..<w).filter { bytes[4 * (y * w + $0) + 3] > 127 }
                if let a = row.first, let b = row.last {
                    XCTAssertEqual(b - a + 1, row.count, "\(brush.id) at row \(y)")
                }
            }
            withExtendedLifetime(context) {}
        }
    }

    @MainActor
    func testColdPreviewAndReset() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ToolFinishStore(root: root)
        let brush = StudioItem.brush(BrushKind.presets[1])
        let model = try ToolModel(brush)
        let source = try XCTUnwrap(UIImage(named: "Jade-feicui")?.pngData())
        let photo = try ToolFinish.decode(source)
        let pose = ToolModel.Pose(finish: .init(zoom: 1.75, shift: 0.1), photo: try model.texture(photo))
        let saved = try await store.save(model, pose: pose, photo: photo)
        let preview = try XCTUnwrap(saved)
        // Both the process-wide cache and the storage actor are new.
        let cold = ToolPictures(store: ToolFinishStore(root: root))
        await cold.loadTray(seal: Seal.builtIn[0])
        let loaded = try XCTUnwrap(cold.previews[brush.id])
        XCTAssertEqual(loaded.gallery.pngData(), preview.gallery.pngData())
        XCTAssertEqual(loaded.desk.pngData(), preview.desk.pngData())
        XCTAssertEqual(cold.previews.count, 1)
        let reset = try await store.save(model, pose: .init(finish: .init(), photo: nil), photo: nil)
        cold.publish(reset, for: brush)
        XCTAssertNil(cold.previews[brush.id])
        let next = ToolPictures(store: ToolFinishStore(root: root))
        await next.loadTray(seal: Seal.builtIn[0])
        XCTAssertNil(next.previews[brush.id])
    }

    func testFinishRoundTrip() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ToolFinishStore(root: root)
        let source = try XCTUnwrap(UIImage(named: "Jade-feicui")?.jpegData(compressionQuality: 0.8))
        let image = try ToolFinish.decode(source)
        XCTAssertLessThanOrEqual(max(image.width, image.height), 1536)
        XCTAssertThrowsError(try ToolFinish.decode(Data([10, 20, 30])))
        for kind in BrushKind.presets.map(StudioItem.brush) + Seal.builtIn.map(StudioItem.seal) {
            let model = try ToolModel(kind)
            if kind.isSeal { XCTAssertLessThan(model.minimum(0.66), 0.9) }
            let wrap = ToolFinish(material: .silver, zoom: 1.25, shift: -0.4)
            let pose = ToolModel.Pose(finish: wrap, photo: try model.texture(image))
            let saved = try await store.save(model, pose: pose, photo: image)
            XCTAssertNotNil(saved)
            let (finish, restored) = try await ToolFinishStore(root: root).read(kind)
            XCTAssertEqual(finish, wrap)
            XCTAssertEqual(restored?.width, image.width)
            if case .seal(let seal) = kind {
                let skin = await store.skin(seal)
                XCTAssertNotNil(skin)
            }
            let plain = ToolModel.Pose(finish: .init(material: .rosewood), photo: nil)
            _ = try await store.save(model, pose: plain, photo: nil)
            let (material, removed) = try await store.read(kind)
            XCTAssertEqual(material, plain.finish)
            XCTAssertNil(removed)
            _ = try await store.save(model, pose: .init(finish: .init(), photo: nil), photo: nil)
            let thumbnail = await store.preview(kind)
            XCTAssertNil(thumbnail)
        }
    }
}
