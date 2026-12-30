import SwiftUI
import simd

extension ToolModel {
    /// The long axis is X (down the screen), Y is right and Z faces the
    /// viewer. Compose each gesture in screen space, including at the poles.
    struct Camera: Equatable {
        var rotation: simd_quatd
        var zoom: CGFloat
        var usable: CGFloat
        var center: CGFloat
        var availableWidth: CGFloat = 2

        init(zoom: CGFloat = 1, pitch: CGFloat = 0.52, usable: CGFloat = 0.70,
             center: CGFloat = 0.5, yaw: CGFloat = -0.18) {
            self.zoom = zoom
            self.usable = usable
            self.center = center
            rotation = simd_quatd(angle: pitch, axis: SIMD3(0, 1, 0))
                     * simd_quatd(angle: -yaw, axis: SIMD3(1, 0, 0))
        }

        mutating func turn(dx: CGFloat, dy: CGFloat, twist: CGFloat = 0) {
            let axis = SIMD3<Double>(-dx / 100, dy / 100, -twist)
            let angle = simd_length(axis)
            guard angle > 0, angle.isFinite else { return }
            rotation = (simd_quatd(angle: angle, axis: axis / angle) * rotation).normalized
        }

        func framed(_ zoom: CGFloat, usable: CGFloat, center: CGFloat, width: CGFloat) -> Self {
            var lens = self
            lens.zoom = zoom
            lens.usable = usable
            lens.center = center
            lens.availableWidth = max(0.01, width)
            return lens
        }

        /// Spherical interpolation takes the short arc even after many turns.
        /// Zero velocity and acceleration at both ends, independent of frame rate.
        func toward(_ end: Self, fraction: Double) -> Self {
            if fraction <= 0 { return self }
            if fraction >= 1 { return end }
            let t = fraction * fraction * fraction * (10 + fraction * (6 * fraction - 15))
            var result = self
            result.rotation = simd_slerp(rotation, end.rotation, t)
            result.zoom = zoom * pow(end.zoom / zoom, t)
            return result
        }
    }
}

/// The displayed pose is always the starting point of the next gesture. There
/// is no idle display link or second camera running behind the user's fingers.
@MainActor
@Observable
final class ToolOrbit {
    var camera = ToolModel.Camera()
    private var start = ToolModel.Camera()
    private var end = ToolModel.Camera()
    private var began: CFTimeInterval = 0
    private var link: CADisplayLink?

    func stop() {
        link?.invalidate()
        link = nil
    }

    func move(to goal: ToolModel.Camera, animated: Bool) {
        if link != nil && end == goal { return }
        stop()
        guard animated, camera != goal else { camera = goal; return }
        start = camera
        end = goal
        began = CACurrentMediaTime()
        let clock = CADisplayLink(target: self, selector: #selector(tick))
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        link = clock
        clock.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ clock: CADisplayLink) {
        let fraction = (clock.targetTimestamp - began) / 0.42
        camera = start.toward(end, fraction: fraction)
        if fraction >= 1 { stop() }
    }
}

/// A pinch may straddle the stage and the controls. Only a lone finger
/// beginning on the stage can orbit. A twist can also scale at the same time.
struct TurnSurface: UIViewRepresentable {
    let began: () -> Void
    let turn: (CGPoint, CGFloat) -> Void

    final class Surface: UIView, UIGestureRecognizerDelegate {
        var began: (() -> Void)?
        var turn: ((CGPoint, CGFloat) -> Void)?

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func twist(_ gesture: UIRotationGestureRecognizer) {
            guard gesture.state == .began || gesture.state == .changed || gesture.state == .ended else { return }
            let angle = gesture.rotation
            gesture.rotation = 0
            if angle != 0 { turn?(.zero, angle) }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            began?()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard event?.allTouches?.count == 1, let touch = touches.first else { return }
            let p = touch.location(in: self), last = touch.previousLocation(in: self)
            turn?(CGPoint(x: p.x - last.x, y: p.y - last.y), 0)
        }
    }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.isMultipleTouchEnabled = true
        let twist = UIRotationGestureRecognizer(target: surface, action: #selector(Surface.twist))
        twist.delegate = surface
        surface.addGestureRecognizer(twist)
        return surface
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.began = began
        view.turn = turn
    }
}
