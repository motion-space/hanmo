import SwiftUI

/// The same distances halve or double the texture. Its offset runs linearly
/// about zero. The stored finish always keeps the original physical values.
enum PatternAxis {
    case size, position

    var range: ClosedRange<Double> { self == .size ? ToolFinish.zoomRange : -1...1 }
    var neutral: Double { self == .size ? 1 : 0 }

    func fraction(_ value: Double) -> Double {
        self == .size ? (log2(value) + 1) / 3 : (value + 1) / 2
    }

    func value(at fraction: Double, travel: Double) -> Double {
        let position = min(1, max(0, fraction))
        if abs(position - self.fraction(neutral)) * max(1, travel) <= 3 { return neutral }
        return self == .size ? exp2(3 * position - 1) : 2 * position - 1
    }

    func reading(_ value: Double) -> String {
        let number = Int((value * 100).rounded())
        return (self == .position && number > 0 ? "+" : "") + "\(number)%"
    }
}

/// Both controls stay mounted. A drag beginning on the label or knob keeps
/// its grab point. A tap on the rail positions the mark directly.
struct PatternSlider: View {
    let axis: PatternAxis
    @Binding var value: Double
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var dragging = false
    @State private var grab: Double?

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 8
            let run = max(1, geo.size.width - 2 * inset)
            let x = inset + run * axis.fraction(value)
            let from = axis == .size ? inset : geo.size.width / 2
            let home = inset + run * axis.fraction(axis.neutral)
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(axis == .size ? "大小" : "位置")
                    Spacer(minLength: 0)
                    Text(verbatim: axis.reading(value))
                        .monospacedDigit().foregroundStyle(.white.opacity(dragging ? 1 : 0.75))
                }
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.76)
                .frame(height: 22)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.20)).frame(height: 4)
                    Capsule().fill(.white.opacity(0.72))
                        .frame(width: abs(x - from), height: 4).offset(x: min(x, from) - inset)
                    Capsule().fill(.white.opacity(0.65))
                        .frame(width: 2, height: 8).offset(x: home - inset - 1)
                    Circle().fill(.white).frame(width: 14, height: 14)
                        .shadow(color: .black.opacity(0.20), radius: 2, y: 1)
                        .scaleEffect(dragging && !reduced ? 1.22 : 1)
                        .animation(.easeOut(duration: 0.12), value: dragging)
                        .offset(x: x - inset - 7)
                }
                .frame(height: 20)
                .padding(.horizontal, inset)
            }
            .frame(width: geo.size.width, height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, held, _ in held = true }
                .onChanged { drag in
                    let start = drag.startLocation
                    if grab == nil {
                        let relative = start.y < 22 || abs(start.x - x) <= 12
                        grab = relative ? axis.fraction(value) : (start.x - inset) / run
                        if relative && drag.translation.width == 0 { return }
                    }
                    guard let grab else { return }
                    value = axis.value(at: grab + drag.translation.width / run, travel: run)
                })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = axis.neutral })
        }
        .frame(height: 44)
        .environment(\.layoutDirection, .leftToRight)
        .onChanged(of: dragging) { if !$0 { grab = nil } }
        .sensoryFeedback(.selection, trigger: value == axis.neutral) { !($0) && $1 && dragging }
        .accessibilityElement()
        .accessibilityLabel(axis == .size ? "贴图大小" : "贴图位置")
        .accessibilityValue(Text(verbatim: axis.reading(value)))
        .accessibilityAdjustableAction { direction in
            let next = value + (direction == .increment ? 0.01 : -0.01)
            value = min(axis.range.upperBound, max(axis.range.lowerBound, (next * 100).rounded() / 100))
        }
        .accessibilityAction(named: axis == .size ? "默认" : "放回正中") { value = axis.neutral }
    }
}
