import SwiftUI

/// Whether popovers turn into sheets from the bottom, as they do on an iPhone.
enum Device {
    static let isPhone = UIDevice.current.userInterfaceIdiom == .phone

    /// Minimum clearance on each side of the crease, on the desk and in the studio.
    static let creaseGap: CGFloat = 22

    /// A phone screen as big as a small tablet's: the inside of an iPhone Duo, opened out.
    static func isBigPhoneScreen(_ screen: UIScreen?) -> Bool {
        guard isPhone, let screen else { return false }
        return min(screen.bounds.width, screen.bounds.height) >= 600
    }
}

/// An iPhone writes upright only; the opened-out inside of a Duo turns either way.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard Device.isPhone else { return .all }
        return Device.isBigPhoneScreen(window?.windowScene?.screen) ? .allButUpsideDown : .portrait
    }
}

/// A line under the bar's title, where the system has one (iOS 26 and later).
struct Subtitle: ViewModifier {
    var text: Text?

    func body(content: Content) -> some View {
        if #available(iOS 26, *), let text {
            content.navigationSubtitle(text)
        } else {
            content
        }
    }
}

/// A panel, which is a popover on the iPad, comes up from the bottom on an iPhone: this makes
/// that sheet as tall as the panel, or lets one that scrolls be pulled up.
private struct PhonePanel: ViewModifier {
    var scrolls: Bool
    /// One that scrolls and has much to show comes up most of the way, not half.
    var tall = false
    @State private var height: CGFloat = 420

    func body(content: Content) -> some View {
        if !Device.isPhone {
            content
        } else if scrolls {
            content
                .presentationDetents(tall ? [.fraction(0.78), .large] : [.medium, .large])
                .presentationDragIndicator(.visible)
        } else {
            content
                .padding(.top, 10)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .presentationDetents([.height(height)])
                .presentationDragIndicator(.visible)
        }
    }
}

extension View {
    /// A panel's width: so much in a popover, and in the sheet a phone shows it as, all the sheet
    /// has, up to where a slider would grow too long.
    func panelWidth(_ width: CGFloat) -> some View {
        frame(idealWidth: width, maxWidth: Device.isPhone ? 560 : width)
    }

    func phonePanel(scrolls: Bool = false, tall: Bool = false) -> some View { modifier(PhonePanel(scrolls: scrolls, tall: tall)) }
}

/// Tells whether the device's hinge is part way open, as an iPhone Duo stood up like a laptop:
/// false where there is no hinge, or before iOS 27.1, which first reports it.
struct HingeReader: UIViewRepresentable {
    @Binding var partlyOpen: Bool

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        if #available(iOS 27.1, *) {
            let binding = $partlyOpen
            view.addInteraction(UIHingeInteraction { _, update in
                let now = update.hinge?.status == .partiallyOpen
                if binding.wrappedValue != now { binding.wrappedValue = now }
            })
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// 主题：whether the app is light, dark, or as the system is. The desk's own tone still comes from
/// what it is made of; what is set to 自动 there goes by this.
enum Theme: String, CaseIterable, Identifiable {
    case auto, light, dark

    static let key = "theme"
    static var current: Theme { UserDefaults.standard.string(forKey: key).flatMap(Theme.init) ?? .auto }

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .auto: "自动"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var icon: Icon {
        switch self {
        case .auto: .halfDisc
        case .light: .sunMax
        case .dark: .moon
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .auto: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Puts the window it is in into the chosen theme. The window's own style reaches everything in
/// it, sheets and covers too, and goes back to the system's when none is asked for.
struct ThemedWindow: UIViewRepresentable {
    @AppStorage(Theme.key) private var theme = Theme.auto

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.style = theme.style }

    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified {
            didSet { if style != oldValue { dress(animated: true) } }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            dress(animated: false)
        }

        private func dress(animated: Bool) {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            guard animated else { window.overrideUserInterfaceStyle = style; return }
            UIView.transition(with: window, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                window.overrideUserInterfaceStyle = self.style
            }
        }
    }
}

/// Sets the field of an alert straight. Inside an iPhone Duo the system counts the field's side
/// margin twice, once for the list it stands in and once for the field, and it lies that much
/// too far to the right, up against the alert's edge.
@MainActor
enum AlertFields {
    private static var watch: NSObjectProtocol?

    static func straighten() {
        guard watch == nil else { return }
        // An alert's field takes the keyboard as the alert comes up.
        watch = NotificationCenter.default.addObserver(
            forName: UITextField.textDidBeginEditingNotification, object: nil, queue: .main
        ) { note in
            guard let field = note.object as? UITextField else { return }
            MainActor.assumeIsolated {
                straighten(field)
                // And once the alert has been laid out, which may be after.
                DispatchQueue.main.async { straighten(field) }
            }
        }
    }

    private static func straighten(_ field: UITextField) {
        var cell: UICollectionViewCell?, list: UICollectionView?, inAlert = false
        var next: UIResponder? = field
        while let now = next, !inAlert {
            if cell == nil { cell = now as? UICollectionViewCell }
            if list == nil { list = now as? UICollectionView }
            inAlert = now is UIAlertController
            next = now.next
        }
        // Only where the row is as wide as its list, and so has no margin left to be given.
        guard inAlert, let cell, let list, list.adjustedContentInset.left > 0,
              cell.frame.width >= list.bounds.width - 0.5 else { return }
        list.contentInsetAdjustmentBehavior = .never
        list.contentInset.left = 0
        list.contentInset.right = 0
        list.contentOffset.x = 0
    }
}
