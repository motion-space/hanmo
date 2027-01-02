import SwiftUI

/// 设置：Pro、作品额度、iCloud 同步。
///
/// Laid out as a stack of soft cards: one inked card for Pro, then a card per subject, each
/// row led by a tile. Ink only, on the desk the gallery lies on.
struct SettingsView: View {
    @EnvironmentObject private var store: ArtworkStore
    @EnvironmentObject private var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// A page of the home's tabs, not a sheet over the gallery: nothing to close, and it lies
    /// on the desk itself.
    var embedded = false

    @State private var paywall: PaywallReason?
    /// The App Store's own sheet for typing in an offer code is up.
    @State private var redeeming = false
    /// How the gallery lays its works out: the row that counts them shows it.
    @AppStorage("galleryWaterfall") private var waterfall = true

    @AppStorage(Theme.key) private var theme = Theme.auto
    @Environment(\.underPage) private var underPage
    @Environment(\.replayWelcome) private var replayWelcome
    /// No app took the letter: the address is shown instead.
    @State private var unsent = false

    @CurrentDesk private var desk
    @EnvironmentObject private var asked: NewSheetAsk
    /// How tall the status bar is, and whether the page has been scrolled up under it.
    @State private var top: CGFloat = 0
    @State private var under = false

    var body: some View {
        NavigationStack {
            // The system's own bar, on both pages: it puts the title, and the ways out and
            // back, where each device has them.
            page
                // As a page of the home it has no title, as the desk's has none: the tab says
                // which page it is. The bar is there only for the button for a new sheet.
                .navigationTitle(embedded ? Text(verbatim: "") : Text("设置"))
                .toolbarTitleDisplayMode(embedded ? .inline : .large)
                .toolbar(embedded && !asked.inBar ? .hidden : .automatic, for: .navigationBar)
                .toolbarBackground(.hidden, for: .navigationBar)
                // Told outright, as the gallery's is: the bar would be late to follow a change of theme.
                .toolbarColorScheme(embedded ? (underPage ?? (desk.isLight ? .light : .dark)) : nil, for: .navigationBar)
                .toolbar {
                    if embedded { NewSheetBarItem() }
                    if !embedded {
                        ToolbarItem(placement: .cancellationAction) {
                            Button {
                                dismiss()
                            } label: {
                                Label("关闭", icon: .xmark)
                            }
                        }
                    }
                }
        }
        // Ink on a pale desk, pale lettering on a dark one, as in the gallery.
        .environment(\.colorScheme, desk.isLight ? .light : .dark)
        .tint(.primary)
        .onAppear { pro.problem = nil }
        // Here and not on its row, which goes away once a code has unlocked Pro.
        .offerCodeRedemption(isPresented: $redeeming) { result in
            Task { await pro.redeemed(result) }
        }
        .sheet(item: $paywall, onDismiss: { pro.problem = nil }) { reason in
            PaywallView(reason: reason)
                // Bought on the way to switching syncing on: switch it on.
                .onDisappear { if reason == .cloud, pro.isPro { pro.cloudWanted = true } }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                proCard
                if let problem = pro.problem, paywall == nil {
                    SettingsFootnote(text: Text(problem).foregroundStyle(.red))
                }

                // Straight to the App Store's sheet. A code buys Pro: with it, there is no use for one.
                if !pro.isPro {
                    SettingsCard {
                        Button {
                            pro.problem = nil
                            redeeming = true
                        } label: {
                            SettingsRow(symbol: .ticket, title: "兑换优惠码") {
                                IconView(.chevronRight, size: 17)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                    }
                    .padding(.top, 28)
                }

                SettingsCard {
                    SettingsRow(symbol: waterfall ? .waterfall : .grid, title: "我的作品") {
                        Text(pro.isPro ? String(localized: "\(store.ownCount) 件") : "\(store.ownCount) / \(ProStore.freeWorks)")
                            .monospacedDigit()
                    }
                }
                .padding(.top, 28)
                SettingsFootnote(text: Text(pro.isPro ? "示例作品不计在内。" : "免费版最多存放 \(ProStore.freeWorks) 件自己的作品。示例作品可以随意修改，不占额度。"))

                SettingsCard {
                    SettingsRow(symbol: theme.icon, title: "主题") {
                        // Only what is chosen turns into the menu; the row stays where it is.
                        Menu {
                            Picker("主题", selection: $theme) {
                                ForEach(Theme.allCases) { Label($0.title, icon: $0.icon).tag($0) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            HStack(spacing: 6) {
                                Text(theme.title)
                                IconView(.chevronUpDown, size: 17)
                            }
                            .foregroundStyle(.secondary)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .accessibilityLabel("主题")
                        .accessibilityValue(Text(theme.title))
                    }
                    SettingsDivider()
                    SettingsRow(symbol: .cloud, title: "iCloud 同步") {
                        Toggle("iCloud 同步", isOn: Binding(get: { pro.cloudOn }, set: { on in
                            if pro.isPro { pro.cloudWanted = on } else if on { paywall = .cloud }
                        }))
                        .labelsHidden()
                        .toggleStyle(.ink)
                    }
                    if pro.cloudOn {
                        SettingsDivider()
                        SettingsRow(symbol: .cloudCheck, title: "状态") {
                            Text(cloudStatus)
                                .multilineTextAlignment(.trailing)
                        }
                        if store.cloudState != .unavailable && store.cloudState != .off {
                            SettingsDivider()
                            Button {
                                store.sync()
                            } label: {
                                SettingsRow(symbol: .sync, title: "立即同步") {
                                    if store.cloudState == .syncing { ProgressView() }
                                }
                            }
                            .buttonStyle(SettingsRowButtonStyle())
                            .disabled(store.cloudState == .syncing)
                        }
                    }
                }
                .padding(.top, 28)
                // Only what has to be done about it: what it is, the row says.
                if pro.cloudOn, store.cloudState == .unavailable {
                    SettingsFootnote(text: Text("请在系统设置里登录 iCloud，并为翰墨打开 iCloud 云盘。"))
                }

                SettingsCard {
                    // To the store's page: the system's own question cannot be had on demand.
                    Button {
                        openURL(ReviewPrompt.writeURL)
                    } label: {
                        SettingsRow(symbol: .star, title: "给翰墨评分") {
                            IconView(.arrowUpRight, size: 17)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                    SettingsDivider()
                    Button {
                        openURL(Support.letter) { if !$0 { unsent = true } }
                    } label: {
                        SettingsRow(symbol: .mail, title: "支持与反馈") {
                            IconView(.arrowUpRight, size: 17)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                    .alert("没有可以发邮件的 App", isPresented: $unsent) {
                        Button("拷贝邮箱地址") { UIPasteboard.general.string = Support.address }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text(verbatim: Support.address)
                    }
                    if embedded {
                        SettingsDivider()
                        Button(action: replayWelcome) {
                            SettingsRow(symbol: .playCircle, title: "重播引导") {
                                IconView(.chevronRight, size: 17)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                    }
                    SettingsDivider()
                    NavigationLink {
                        FontCreditsView()
                    } label: {
                        SettingsRow(symbol: .font, title: "字体信息") {
                            IconView(.chevronRight, size: 17)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                }
                .padding(.top, 28)

                VStack(spacing: 14) {
                    MadeWithAirBuild()
                    (Text("版本") + Text(verbatim: " \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"))
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 36)
            }
            // On the desk the page is a sheet of paper on the felt, so it reads on any desk:
            // over grain or weave its cards and small print would be lost.
            .modifier(OnDesk(on: embedded))
            .padding(.horizontal, embedded ? 0 : 20)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: embedded ? 700 : 560)
            .frame(maxWidth: .infinity)
            .animation(.snappy(duration: 0.3), value: pro.cloudOn)
            .animation(.snappy(duration: 0.3), value: pro.isPro)
            .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < top - 1 } action: { under = $0 }
        }
        // The sheet and the mat run on past the page's end, to the foot of the screen.
        .onDeskSheetRuns(embedded)
        .modifier(StatusVeil(under: embedded && under && !asked.columned, top: top))
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { top = $0 }
        // The sheet lies on the same desk as the gallery behind it.
        .background {
            if embedded { WoodSurface().ignoresSafeArea() } else { Color(.systemGroupedBackground).ignoresSafeArea() }
        }
    }

    /// The dark card that opens the page: an invitation to Pro, or the receipt for it.
    @ViewBuilder
    private var proCard: some View {
        if pro.isPro {
            proCardBody(title: "已解锁 Pro") {
                IconView(.proBadge, size: 34, inverted: true)
                    .foregroundStyle(Color(.systemBackground))
            }
            .accessibilityElement(children: .combine)
        } else {
            Button {
                paywall = .general
            } label: {
                proCardBody(title: "升级到 Pro") {
                    if let price = pro.product?.displayPrice {
                        Text(price)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(Capsule().fill(Color(.systemBackground)))
                    } else {
                        IconView(.chevronRight, size: 18, inverted: true)
                            .foregroundStyle(Color(.systemBackground).opacity(0.5))
                    }
                }
            }
            .buttonStyle(SettingsPressStyle(scale: 0.97))
        }
    }

    private func proCardBody(title: LocalizedStringKey, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 22, weight: .bold, design: .serif))
                    .foregroundStyle(Color(.systemBackground))
                Text("作品不限数量 · 导出书写回放 · iCloud 同步")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(.systemBackground).opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary)
        // Cut into the page, as the icons are: its floor is dished, a little lighter towards the
        // bottom where it faces the light, and dark under its upper wall.
        .overlay {
            LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: Color(.systemBackground).opacity(0.16), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .modifier(InkRipple())
        .overlay {
            RoundedRectangle(cornerRadius: SettingsCard<EmptyView>.radius, style: .continuous)
                .stroke(LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0)], startPoint: .top, endPoint: .center), lineWidth: 6)
                .blur(radius: 3)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: SettingsCard<EmptyView>.radius, style: .continuous))
        // Ink, with pale lettering, in the dark too: turned about it would glare there.
        .environment(\.colorScheme, .light)
        .modifier(CutEdge())
        .contentShape(RoundedRectangle(cornerRadius: SettingsCard<EmptyView>.radius, style: .continuous))
    }

    private var cloudStatus: LocalizedStringKey {
        switch store.cloudState {
        case .off: "正在开启…"
        case .unavailable: "不可用"
        case .syncing: "正在同步…"
        case .waiting: "正在从 iCloud 下载作品…"
        case .idle(let date): "已同步 · \(date.formatted(date: .omitted, time: .shortened))"
        }
    }
}

/// Where a user writes to, and the letter begun for them: its subject says which version, on
/// what system, and nothing else is told.
private enum Support {
    static let address = "cats_juice@outlook.com"

    static var letter: URL {
        let info = Bundle.main.localizedInfoDictionary ?? [:]
        let name = info["CFBundleDisplayName"] as? String ?? "翰墨"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = address
        parts.queryItems = [URLQueryItem(name: "subject", value: "\(name) \(version) (iOS \(UIDevice.current.systemVersion))")]
        return parts.url!
    }
}

/// 字体：whose the fonts in the app are, and on what terms they are used.
private struct FontCreditsView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsCard {
                    // The seal script is another's work, used under a licence that asks for this.
                    Button {
                        openURL(SealScript.creditURL)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: "崇羲篆體")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(.primary)
                                Text("篆书字体：崇羲篆體 © 中央研究院，CC BY-ND 3.0 TW")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 12)
                            IconView(.arrowUpRight, size: 17)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(minHeight: 60)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background { Color(.systemGroupedBackground).ignoresSafeArea() }
        .navigationTitle("字体信息")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

/// The edge of what is cut into the page: the lip below it, lit, and the edge above it in shade.
private struct CutEdge: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: SettingsCard<EmptyView>.radius, style: .continuous)
        content
            // On a dark page there is little light to catch.
            .background { shape.fill(Color.white.opacity(scheme == .dark ? 0.2 : 0.95)).offset(y: scheme == .dark ? 1 : 1.5) }
            .background { shape.fill(Color.black.opacity(scheme == .dark ? 0.6 : 0.28)).offset(y: -1).blur(radius: 0.6) }
    }
}

/// Ripples cross the Pro card from left to right, one after another, as on still ink touched
/// just off its left edge: lettering and all are seen through the moving surface. Nothing
/// moves where motion is turned down, or without shaders.
private struct InkRipple: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var start = Date()
    @State private var visible = true

    /// Seconds from one ripple setting out to the next.
    private static let period = 4.2

    func body(content: Content) -> some View {
        if Compat.shaderEffects, !reduceMotion {
            TimelineView(.animation(paused: !visible)) { context in
                let t = context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: Self.period)
                let visible = visible
                content.visualEffect { view, proxy in
                    view.layerEffect(
                        ShaderLibrary.inkRipple(.float2(proxy.size), .float2(-proxy.size.width * 0.12, proxy.size.height * 0.5),
                                                .float(t), .float(5), .float(13), .float(3.2), .float(230)),
                        maxSampleOffset: CGSize(width: 8, height: 8),
                        isEnabled: visible)
                }
            }
            .onGeometryChange(for: Bool.self) { geo in
                guard let seen = geo.bounds(of: .scrollView) else { return true }
                return seen.maxY > 0 && seen.minY < geo.size.height
            } action: { visible = $0 }
        } else {
            content
        }
    }
}

/// The page as a sheet on the felt, where it is one of the home's.
private struct OnDesk: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.modifier(OnDeskSheet()) } else { content }
    }
}

/// One soft card holding a few rows.
private struct SettingsCard<Content: View>: View {
    static var radius: CGFloat { 24 }

    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            // A wash of the lettering's colour, so a card shows on any desk.
            .background(Color.primary.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    }
}

/// A row: a tile, a title, and whatever sits at the trailing edge.
private struct SettingsRow<Trailing: View>: View {
    let symbol: Icon
    let title: LocalizedStringKey
    @ViewBuilder var trailing: Trailing
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 14) {
            // A tile cut into the row, and the icon carved in the bottom of it.
            CarvedButton(icon: symbol, size: 36, ground: scheme == .dark ? .dark : .glass, corner: 0.32, fill: 0.64, seat: scheme == .dark ? .dark : .light)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
            trailing
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        }
        // The tile is as far from the card's left edge as from its top and bottom, and its corners
        // are the card's, drawn in by that much.
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

/// The hairline between rows, starting where the titles do.
private struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color(.separator).opacity(0.6))
            .frame(height: 1 / UIScreen.main.scale)
            .padding(.leading, 62)
    }
}

/// The small print under a card.
private struct SettingsFootnote: View {
    let text: Text

    var body: some View {
        text
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 10)
    }
}

/// A row that can be pressed darkens under the finger.
private struct SettingsRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.06 : 0))
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// A card or a round button gives a little under the finger.
private struct SettingsPressStyle: ButtonStyle {
    let scale: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
